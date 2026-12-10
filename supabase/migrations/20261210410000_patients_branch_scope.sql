-- Patient archive per branch — step A5: who reads which branch's patients (owner 2026-12-10: «كل فرع ليه أرشيف لوحده، وموظف زمزم ما
-- يشوفش مرضى سونو», «الارشيف للاتنين الفرعين والملاك», «يتسجل من اول وجديد», «المدير المالي ملوش علاقة ب ارشيف المرضي»).
-- Needs A1 (20261210400000_patients_branch: patients.branch_id).
-- 1) public.patient_branch_ids() — the patient branches the signed-in person may read now (null = no branch limit):
--      no admin (service / cron / a patient-portal account) → null (their own policies still apply);
--      super_admin (the owners) → every branch with «كل الفروع», else only the picked branch;
--      financial_manager (not super_admin) → none: no patient archive at all (owner's explicit order — rule 11, see the PR);
--      everyone else → their own branch(es) (my_branch_ids), narrowed by the picked branch.
--    public.patient_branch_ok(branch) / public.patient_in_scope(patient) read it.
-- 2) RESTRICTIVE RLS policy «patients_branch_scope» on public.patients and on every public.patient_* table that has a patient_id column
--    (listed at apply time, kept in public.patients_branch_scope_tables for the rollback). Restrictive = it narrows every existing
--    permissive policy without touching them. Today every patient is Sono and every staff account sees Sono → no visible change for them;
--    the financial manager loses the archive (ordered).
-- 3) The SECURITY DEFINER searches that bypass RLS are narrowed by exact anchored patches (count checked, previous bodies saved):
--    search_patients_basic, psychology_lookup, patient_phone_peers (no cross-branch phone hint — only an owner with «كل الفروع»),
--    clinic_reception_patient_lookup (only the workspace's own branch: a Sono workspace never finds a Zamzam patient).
-- Rollback: supabase/rollbacks/20261210410000_patients_branch_scope.rollback.sql — live dry-run: tests/patients-branch-scope-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.patients_branch_scope_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210400000_patients_branch الأول'; end if;
  if to_regprocedure('public.active_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.has_role(text)') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table public.patients_branch_scope_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
create table public.patients_branch_scope_tables (table_name text primary key);
alter table public.patients_branch_scope_saved_defs enable row level security;
alter table public.patients_branch_scope_tables enable row level security;
revoke all on public.patients_branch_scope_saved_defs, public.patients_branch_scope_tables from public, anon, authenticated;
insert into public.patients_branch_scope_saved_defs(name, def) values
  ('search_patients_basic', pg_get_functiondef('public.search_patients_basic(text)'::regprocedure)),
  ('psychology_lookup', pg_get_functiondef('public.psychology_lookup(text)'::regprocedure)),
  ('patient_phone_peers', pg_get_functiondef('public.patient_phone_peers(text,uuid)'::regprocedure)),
  ('clinic_reception_patient_lookup', pg_get_functiondef('public.clinic_reception_patient_lookup(uuid,text)'::regprocedure));

create function public.patient_branch_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when public.my_admin_id() is null then null
    when public.has_role('super_admin') then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    when public.has_role('financial_manager') then '{}'::uuid[]
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id())
  end $$;
create function public.patient_branch_ok(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select ids is null or p_branch = any(ids) from (select public.patient_branch_ids() ids) s $$;
create function public.patient_in_scope(p_patient uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.patients p where p.id = p_patient and public.patient_branch_ok(p.branch_id)) $$;
revoke all on function public.patient_branch_ids(), public.patient_branch_ok(uuid), public.patient_in_scope(uuid) from public, anon;
grant execute on function public.patient_branch_ids(), public.patient_branch_ok(uuid), public.patient_in_scope(uuid) to authenticated;

create policy patients_branch_scope on public.patients as restrictive for all to authenticated
  using ((select public.patient_branch_ids()) is null or branch_id = any((select public.patient_branch_ids())::uuid[]))
  with check ((select public.patient_branch_ids()) is null or branch_id = any((select public.patient_branch_ids())::uuid[]));
insert into public.patients_branch_scope_tables values ('patients');

do $$ declare t text; begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'patient\_%' and c.relrowsecurity
              and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'patient_id' and a.atttypid = 'uuid'::regtype and not a.attisdropped)
            order by 1 loop
    execute format('create policy patients_branch_scope on public.%I as restrictive for all to authenticated
      using ((select public.patient_branch_ids()) is null or patient_id is null or public.patient_in_scope(patient_id))
      with check ((select public.patient_branch_ids()) is null or patient_id is null or public.patient_in_scope(patient_id))', t);
    insert into public.patients_branch_scope_tables values (t);
  end loop;
end $$;

do $$
declare d text; n int;
  procedure_list text[][] := array[
    ['public.search_patients_basic(text)',
     $a$    where p.full_name ilike '%'||p_term||'%' or p.phone ilike '%'||p_term||'%' or p.patient_code ilike '%'||p_term||'%'$a$,
     $b$    where public.patient_branch_ok(p.branch_id) and (p.full_name ilike '%'||p_term||'%' or p.phone ilike '%'||p_term||'%' or p.patient_code ilike '%'||p_term||'%')$b$],
    ['public.psychology_lookup(text)',
     $a$from(select * from public.patients where patient_code=trim(p_query) or (length(psychcare.phone(p_query))>=8 and psychcare.phone(phone)=psychcare.phone(p_query)) order by$a$,
     $b$from(select * from public.patients where public.patient_branch_ok(branch_id) and (patient_code=trim(p_query) or (length(psychcare.phone(p_query))>=8 and psychcare.phone(phone)=psychcare.phone(p_query))) order by$b$],
    ['public.patient_phone_peers(text,uuid)',
     $a$from public.patients x where x.status = 'active' and x.id is distinct from p_exclude$a$,
     $b$from public.patients x where x.status = 'active' and public.patient_branch_ok(x.branch_id) and x.id is distinct from p_exclude$b$],
    ['public.clinic_reception_patient_lookup(uuid,text)',
     $a$     where p.status = 'active'
$a$,
     $b$     where p.status = 'active'
       and p.branch_id = coalesce((select w.branch_id from clinic_reception.workspaces w where w.id = p_workspace), public.default_branch_id())
$b$]];
  i int;
begin
  for i in 1 .. array_length(procedure_list, 1) loop
    d := pg_get_functiondef(procedure_list[i][1]::regprocedure);
    n := (length(d) - length(replace(d, procedure_list[i][2], ''))) / length(procedure_list[i][2]);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة) — راجع', procedure_list[i][1], n; end if;
    execute replace(d, procedure_list[i][2], procedure_list[i][3]);
  end loop;
end $$;
commit;
