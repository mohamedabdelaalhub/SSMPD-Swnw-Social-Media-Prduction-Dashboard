-- Owner 2026-11-29 (via main chat 7): «موافق على خانة الدرجة العلمية لكل طبيب في ملفه، وتظهر وقت الحجز. والدرجات بنفس تقسيم النقابة».
-- The Doctors' Syndicate prices a consultation by the doctor's academic grade (lists 2023–2026, «الدرجة العلمية»):
--   consultant           أستاذ / استشاري
--   assistant_professor  أستاذ مساعد
--   specialist           مدرس / أخصائي
-- Today the grade is only implied by the doctor's graded fee agreement (0001371 أخصائي / 0001372 استشاري, 20261117130000). This adds
-- an explicit grade per reception doctor, shown at booking. It does NOT change any price, scope or agreement by itself; the syndicate
-- consultation prices per grade come in a later step.
--   clinic_reception.doctor_grades(provider_id pk, workspace_id, grade, set_by, set_at)
--   public.clinic_reception_doctor_grades(workspace)                       → {can_edit, doctors:[{provider_id,name,department,grade,set_at}]}
--   public.clinic_reception_set_doctor_grade(workspace, provider, grade|null) → audited in clinic_reception.audit ('doctor_grade')
-- Who can set it: the reception workspace managers (access 'manage'), HR (clinic_people.manage()), accountants / financial manager /
-- general manager / super admin. Reading: anyone who can view the workspace, plus those editors.
-- Rollback: supabase/rollbacks/20261129210000_doctor_academic_grade.rollback.sql
begin;
create table if not exists clinic_reception.doctor_grades(
  provider_id uuid primary key references clinic_reception.providers(id) on delete cascade,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  grade text not null check (grade in ('consultant', 'assistant_professor', 'specialist')),
  set_by uuid not null references public.admins(id), set_at timestamptz not null default now());
alter table clinic_reception.doctor_grades enable row level security;
revoke all on clinic_reception.doctor_grades from public, anon, authenticated;

create or replace function clinic_reception.can_set_doctor_grade(p_workspace uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare hr boolean;
begin
  if public.my_admin_id() is null then return false; end if;
  if public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant') then return true; end if;
  if to_regnamespace('clinic_people') is not null and to_regprocedure('clinic_people.manage()') is not null then
    execute 'select clinic_people.manage()' into hr; if hr then return true; end if;
  end if;
  begin perform clinic_reception.access(p_workspace, 'manage'); return true; exception when others then return false; end;
end $$;
revoke all on function clinic_reception.can_set_doctor_grade(uuid) from public, anon, authenticated;

create or replace function public.clinic_reception_doctor_grades(p_workspace uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare can boolean := clinic_reception.can_set_doctor_grade(p_workspace);
begin
  if not can then perform clinic_reception.access(p_workspace, 'view'); end if;
  return jsonb_build_object('can_edit', can, 'doctors', coalesce((
    select jsonb_agg(jsonb_build_object('provider_id', p.id, 'name', p.name, 'department', p.department, 'grade', g.grade, 'set_at', g.set_at)
           order by p.department, p.name)
      from clinic_reception.providers p left join clinic_reception.doctor_grades g on g.provider_id = p.id
     where p.workspace_id = p_workspace and p.active), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_doctor_grades(uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_grades(uuid) to authenticated;

create or replace function public.clinic_reception_set_doctor_grade(p_workspace uuid, p_provider uuid, p_grade text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); old text; g text := nullif(btrim(coalesce(p_grade, '')), '');
begin
  if not clinic_reception.can_set_doctor_grade(p_workspace) then
    raise exception 'تسجيل الدرجة العلمية للطبيب لمدير الاستقبال أو شؤون الموظفين أو الحسابات'; end if;
  if not exists (select 1 from clinic_reception.providers where id = p_provider and workspace_id = p_workspace) then raise exception 'الطبيب مش موجود'; end if;
  if g is not null and g not in ('consultant', 'assistant_professor', 'specialist') then raise exception 'اختار الدرجة: أستاذ / استشاري، أستاذ مساعد، أو مدرس / أخصائي'; end if;
  select grade into old from clinic_reception.doctor_grades where provider_id = p_provider;
  if g is null then delete from clinic_reception.doctor_grades where provider_id = p_provider;
  else insert into clinic_reception.doctor_grades(provider_id, workspace_id, grade, set_by) values (p_provider, p_workspace, g, me)
       on conflict (provider_id) do update set grade = excluded.grade, set_by = excluded.set_by, set_at = now();
  end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'doctor_grade', p_provider, jsonb_build_object('old', old, 'new', g));
  return jsonb_build_object('provider_id', p_provider, 'grade', g);
end $$;
revoke all on function public.clinic_reception_set_doctor_grade(uuid, uuid, text) from public, anon;
grant execute on function public.clinic_reception_set_doctor_grade(uuid, uuid, text) to authenticated;
commit;
