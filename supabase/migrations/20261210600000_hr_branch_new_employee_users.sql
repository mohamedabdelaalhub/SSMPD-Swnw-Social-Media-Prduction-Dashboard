-- HR branch — H1 follow-up (owner 2026-12-10, relayed by main chat 8): «وعند تسجيل موظف جديد نحط اوبشن الفروع بحيث اختار الفرع اللي
-- هيبقي تابع ليه الموظف، وكمان عايز تصنيف الفروع في المستخدمين بحيث يبقي كل فرع ليه زرار جواه الموظفين».
-- + (same day) «فيه اوبشن في الموارد البشرية انه عند تسجيل عقد موظف جديد يعمل اوبشن اسم مستخدم جديد للموظف محتاجين نتأكد انه هيعمل مستخدم
-- حسب الفرع». NEW functions + ONE new trigger on public.hr_account_jobs; NO existing function body, table column or grant changes.
--   1) public.hr_new_employee_branches() — read for the new-employee form: can_pick (= clinic_people.branch_mover(): owners, FM, an active
--      HR manager with has_hr_access), the branches the caller may pick (all for owners / FM, else theirs) and the default = the caller's
--      current branch (public.write_branch_id(), else their first branch). Anyone else who manages HR gets can_pick = false (form unchanged).
--   2) public.hr_save_employee_in_branch(p_payload, p_mode, p_role, p_request_id, p_branch) — create a NEW file in the picked branch, in ONE
--      transaction: p_branch null → exactly public.hr_save_employee(...) (byte-identical path); else create-only (no payload id), picker
--      rights + the branch must be active and visible to the caller → public.hr_save_employee(...) → if the person's stamped branch differs,
--      public.hr_set_employee_branch(person, branch, 'فرع الموظف عند تسجيله') (H1's audited move: people_branch_log row, same checks).
--      After the move, the login made by this same call follows the branch (4). A retried request (same p_request_id) changes nothing twice.
--   3) public.admin_users_branches() — read for «المستخدمون والصلاحيات» (super_admin only, like the screen): the finance branches and, per
--      login, the branches it works in (admin_branches, else the default branch — exactly public.my_branch_ids()' rule), whether it sees
--      every branch (super_admin / financial_manager, main or extra role) and the branch of its HR file (people.branch_id) if any.
--   4) a NEW login made for an employee follows the employee's branch, on EVERY path that makes one: «إنشاء مستخدم وإرسال دعوة تلقائيًا»
--      in the HR file (public.hr_save_employee mode «new» → public.hr_account_jobs row; the edge function hr-staff-account only sends the
--      invite later and is NOT changed). AFTER INSERT trigger hr_account_jobs_branch → clinic_people.login_follow_branch(admin, person's
--      branch): when that branch is not the default one, the login has no admin_branches yet, and it was created in THIS transaction
--      (admins.created_at = now(), no auth user yet) → admin_branches = {branch} + admin_active_branch = branch. A Sono employee's login is
--      left exactly as before (no row = the default branch). An existing login is never re-scoped here (that stays with the owners).
-- Rollback: supabase/rollbacks/20261210600000_hr_branch_new_employee_users.rollback.sql
-- Live dry-run: tests/hr-branch-new-employee-users-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is not null
     or to_regprocedure('public.hr_new_employee_branches()') is not null or to_regprocedure('public.admin_users_branches()') is not null
     or to_regprocedure('clinic_people.login_follow_branch(uuid,uuid)') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') is null or to_regprocedure('clinic_people.branch_mover()') is null
     or to_regprocedure('public.hr_save_employee(jsonb,text,text,uuid)') is null or to_regprocedure('public.write_branch_id()') is null
     or to_regclass('public.hr_account_jobs') is null or to_regclass('public.admin_active_branch') is null
    then raise exception 'طبّق 20261210520000 (فرع الموظف) الأول'; end if;
end $$;

-- 4) a brand-new login follows its employee's branch (never an existing login, never the default branch)
create function clinic_people.login_follow_branch(p_admin uuid, p_branch uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_admin is null or p_branch is null or p_branch = public.default_branch_id() then return; end if;
  if not exists (select 1 from clinic_finance.branch_list b where b.id = p_branch and b.active) then return; end if;
  if exists (select 1 from public.admin_branches ab where ab.admin_id = p_admin) then return; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.created_at = now() and a.user_id is null) then return; end if;
  insert into public.admin_branches(admin_id, branch_id) values (p_admin, p_branch);
  insert into public.admin_active_branch(admin_id, branch_id) values (p_admin, p_branch)
    on conflict (admin_id) do update set branch_id = excluded.branch_id, updated_at = now();
end $$;
revoke all on function clinic_people.login_follow_branch(uuid, uuid) from public, anon, authenticated;

create function clinic_people.hr_account_jobs_branch() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_people.login_follow_branch(new.admin_id, (select p.branch_id from clinic_people.people p where p.id = new.person_id));
  return new;
end $$;
revoke all on function clinic_people.hr_account_jobs_branch() from public, anon, authenticated;
create trigger hr_account_jobs_branch after insert on public.hr_account_jobs for each row execute function clinic_people.hr_account_jobs_branch();

create function public.hr_new_employee_branches() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); mover boolean; all_ boolean := public.sees_all_branches(); mine uuid[] := public.my_branch_ids();
  lst jsonb; d uuid;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية' using errcode = '42501'; end if;
  mover := clinic_people.branch_mover();
  if not mover then return jsonb_build_object('can_pick', false, 'branches', '[]'::jsonb, 'default_branch_id', null); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb) into lst
    from clinic_finance.branch_list b where b.active and (all_ or b.id = any(mine));
  d := public.write_branch_id();
  if d is null or not exists (select 1 from jsonb_array_elements(lst) x where (x->>'id')::uuid = d) then d := (lst->0->>'id')::uuid; end if;
  return jsonb_build_object('can_pick', jsonb_array_length(lst) > 0, 'branches', lst, 'default_branch_id', d);
end $$;

create function public.hr_save_employee_in_branch(p_payload jsonb, p_mode text default 'existing', p_role text default null,
  p_request_id uuid default gen_random_uuid(), p_branch uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r jsonb; pid uuid; cur uuid; aid uuid; v_name text;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_branch is null then return public.hr_save_employee(p_payload, p_mode, p_role, p_request_id); end if;
  if nullif(p_payload->>'id', '') is not null then raise exception 'فرع الموظف الموجود بيتغير من «نقل لفرع تاني» في ملفه'; end if;
  if not clinic_people.branch_mover() then
    raise exception 'اختيار فرع الموظف للملاك والمدير المالي ومدير الموارد البشرية بس' using errcode = '42501'; end if;
  select b.name_ar into v_name from clinic_finance.branch_list b where b.id = p_branch and b.active;
  if v_name is null then raise exception 'اختار الفرع'; end if;
  if not (public.sees_all_branches() or p_branch = any(public.my_branch_ids())) then
    raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  r := public.hr_save_employee(p_payload, p_mode, p_role, p_request_id);
  pid := (r->>'person_id')::uuid;
  select p.branch_id, p.admin_id into cur, aid from clinic_people.people p where p.id = pid;
  if not found then raise exception 'الموظف غير موجود'; end if;
  if cur is distinct from p_branch then perform public.hr_set_employee_branch(pid, p_branch, 'فرع الموظف عند تسجيله'); end if;
  if p_mode = 'new' and aid is not null then perform clinic_people.login_follow_branch(aid, p_branch); end if;
  return r || jsonb_build_object('branch_id', p_branch, 'branch_name', v_name);
end $$;

create function public.admin_users_branches() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d uuid := public.default_branch_id();
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not public.has_role('super_admin') then raise exception 'ليس لديك صلاحية' using errcode = '42501'; end if;
  return jsonb_build_object('default_branch_id', d,
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb)
                   from clinic_finance.branch_list b where b.active),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('admin_id', a.id,
        'branch_ids', coalesce((select jsonb_agg(ab.branch_id order by b.sort) from public.admin_branches ab
                                  join clinic_finance.branch_list b on b.id = ab.branch_id and b.active where ab.admin_id = a.id), jsonb_build_array(d)),
        'explicit', exists (select 1 from public.admin_branches ab where ab.admin_id = a.id),
        'sees_all', a.role in ('super_admin', 'financial_manager')
                    or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'financial_manager')),
        'person_branch_id', (select p.branch_id from clinic_people.people p where p.admin_id = a.id order by p.code limit 1))), '[]'::jsonb)
      from public.admins a));
end $$;

revoke all on function public.hr_new_employee_branches(), public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid),
  public.admin_users_branches() from public, anon;
grant execute on function public.hr_new_employee_branches(), public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid),
  public.admin_users_branches() to authenticated;
notify pgrst, 'reload schema';
commit;
