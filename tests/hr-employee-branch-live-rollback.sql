-- Live dry-run for 20261210520000_hr_employee_branch.sql (HR branch link H1 — owner 2026-12-10: owners, FM and the HR manager may move
-- a person between branches, audited; one primary branch per person). ONE transaction ending in ROLLBACK, run as postgres. The migration
-- body and the rollback body are copied verbatim between the markers (tests/hr-employee-branch-sql.cjs checks both).
-- Real accounts: first super_admin (no «Admin Test»), first financial_manager, the general_manager, a plain accountant, and a plain
-- reception account made «HR manager» (has_hr_access = true, admin_branches = Sono) inside the transaction; anon / authenticated grants.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. people: every column but branch_id byte-identical (md5), every person on Sono, no people trigger ran (updated_at untouched);
--   B. inserts: the HR manager's new person → Sono; with admin_branches = Zamzam only → Zamzam; into Zamzam while Sono-only → refused;
--      the REAL hr_save_employee (insert full_name + created_by, then UPDATE in the same call) creates in Zamzam / Sono and edits a
--      file without touching its branch; no signed-in person → Sono without error;
--   C. a plain UPDATE of branch_id refused (even as super_admin); an offboarding update (status / end_date) and a notes update still work;
--   D. hr_set_employee_branch: GM / accountant refused; HR manager Sono → Zamzam refused while Sono-only; FM moves a temp person
--      Sono → Zamzam with a log row (who / from / to / reason); no reason → refused; the flag is cleared; anon has no EXECUTE;
--   E. hr_employee_branch: SA sees the branch + 1 log row + can_move; accountant refused;
--   F. the rollback refuses after a move, and after undoing the temp move it drops everything (column gone).
begin;
create temp table fd_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fd_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fd_tmp(k text primary key, id uuid) on commit drop;
-- each call runs in its OWN statement (fd_r) and is checked in the next one, so the check sees what the call changed
create temp table fd_r(n serial, r text) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; acc_admin uuid; acc_uid uuid;
begin
  insert into fd_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fd_people select 'fm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  insert into fd_people select 'gm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner'))
     and not xa.has_hr_access order by xa.created_at, xa.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null and not xr_a.has_hr_access
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  insert into fd_people values ('accountant', acc_admin, acc_uid);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  insert into fd_people values ('hr', rec_admin, rec_uid);
  if (select count(*) from fd_people) <> 5 then raise exception 'missing a test account'; end if;
  set local session_replication_role = replica;
  update public.admins set has_hr_access = true where id = rec_admin;
  set local session_replication_role = origin;
  delete from public.admin_branches where admin_id in (select admin_id from fd_people where label in ('hr','gm','accountant'));
  insert into public.admin_branches(admin_id, branch_id) select admin_id, public.default_branch_id() from fd_people where label in ('hr','gm','accountant');
end $p$;
create function pg_temp.fd_sign(p_label text) returns void language plpgsql as $f$
declare u uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'none' then return; end if;
  select fp.user_id into u from fd_people fp where fp.label = p_label;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.fd_try(p_label text, p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  perform pg_temp.fd_sign(p_label);
  begin
    if p_sql ~* '^\s*(select|with)' then execute p_sql into v; else execute p_sql; end if;
    perform pg_temp.fd_sign('none'); return coalesce(v::text, 'OK');
  exception when others then perform pg_temp.fd_sign('none'); return 'ERR ' || sqlstate || ' ' || sqlerrm; end;
end $f$;
create temp table fd_before on commit drop as select md5(string_agg((to_jsonb(p))::text, '|' order by p.id)) m, count(*) n, max(p.updated_at) mu from clinic_people.people p;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id')
     or to_regclass('clinic_people.people_branch_log') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regclass('clinic_finance.branch_list') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'admins' and column_name = 'has_hr_access')
    then raise exception 'عمود صلاحية الموارد البشرية (has_hr_access) مش موجود — راجع'; end if;
end $$;

alter table clinic_people.people add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table clinic_people.people alter column branch_id set default public.default_branch_id();
create index people_branch_idx on clinic_people.people(branch_id);
comment on column clinic_people.people.branch_id is 'الفرع الأساسي للموظف — مرتبه كله عليه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ النقل من hr_set_employee_branch بس';

create table clinic_people.people_branch_log (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references clinic_people.people(id),
  from_branch uuid not null references public.inventory_branches(id),
  to_branch uuid not null references public.inventory_branches(id),
  reason text not null check (length(btrim(reason)) between 3 and 500),
  changed_by uuid not null references public.admins(id),
  changed_at timestamptz not null default now(),
  check (from_branch <> to_branch));
create index people_branch_log_person_idx on clinic_people.people_branch_log(person_id, changed_at desc);
alter table clinic_people.people_branch_log enable row level security;
revoke all on clinic_people.people_branch_log from public, anon, authenticated;

create function clinic_people.people_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id
       and coalesce(current_setting('clinic_people.branch_move', true), '') is distinct from new.id::text then
      raise exception 'فرع الموظف بيتغير من زرار «نقل لفرع تاني» في ملفه بس' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_people.people_branch_stamp() from public, anon, authenticated;
-- «people_aa_…» sorts before zz_nurse_contracts_auto(_upd), so they see the final branch
create trigger people_aa_branch_stamp before insert or update of branch_id on clinic_people.people
  for each row execute function clinic_people.people_branch_stamp();

-- may the signed-in person move people between branches at all (owner: owners, FM, HR manager)
create function clinic_people.branch_mover() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')
    or exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.active and a.has_hr_access)) $$;
revoke all on function clinic_people.branch_mover() from public, anon, authenticated;

create function public.hr_employee_branch(p_person uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pr clinic_people.people%rowtype; mover boolean := clinic_people.branch_mover(); all_ boolean := public.sees_all_branches();
  mine uuid[] := public.my_branch_ids();
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  select * into pr from clinic_people.people where id = p_person;
  if not found or not (mover or clinic_people.manage() or coalesce(pr.admin_id = me, false)) then raise exception 'الموظف غير موجود' using errcode = '42501'; end if;
  return jsonb_build_object('person_id', pr.id, 'branch_id', pr.branch_id,
    'branch_name', (select b.name_ar from clinic_finance.branch_list b where b.id = pr.branch_id),
    'can_move', mover and (all_ or pr.branch_id = any(mine)),
    'branches', case when mover and (all_ or pr.branch_id = any(mine)) then (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb)
        from clinic_finance.branch_list b where b.active and (all_ or b.id = any(mine))) else '[]'::jsonb end,
    'log', (select coalesce(jsonb_agg(jsonb_build_object('from', (select b.name_ar from clinic_finance.branch_list b where b.id = l.from_branch),
        'to', (select b.name_ar from clinic_finance.branch_list b where b.id = l.to_branch), 'reason', l.reason,
        'by', (select a.name from public.admins a where a.id = l.changed_by), 'at', l.changed_at) order by l.changed_at desc), '[]'::jsonb)
      from (select * from clinic_people.people_branch_log where person_id = pr.id order by changed_at desc limit 20) l));
end $$;

create function public.hr_set_employee_branch(p_person uuid, p_branch uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pr clinic_people.people%rowtype; all_ boolean := public.sees_all_branches(); mine uuid[] := public.my_branch_ids();
  lid uuid; v_name text;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_people.branch_mover() then
    raise exception 'نقل الموظف بين الفروع للملاك والمدير المالي ومدير الموارد البشرية بس' using errcode = '42501'; end if;
  select b.name_ar into v_name from clinic_finance.branch_list b where b.id = p_branch and b.active;
  if v_name is null then raise exception 'اختار الفرع'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'اكتب سبب النقل'; end if;
  if length(btrim(p_reason)) > 500 then raise exception 'السبب طويل أوي'; end if;
  select * into pr from clinic_people.people where id = p_person for update;
  if not found then raise exception 'الموظف غير موجود'; end if;
  if not all_ and not (pr.branch_id = any(mine) and p_branch = any(mine)) then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  if pr.branch_id = p_branch then raise exception 'الموظف على الفرع ده فعلاً'; end if;
  insert into clinic_people.people_branch_log(person_id, from_branch, to_branch, reason, changed_by)
    values (pr.id, pr.branch_id, p_branch, btrim(p_reason), me) returning id into lid;
  perform set_config('clinic_people.branch_move', pr.id::text, true);
  update clinic_people.people set branch_id = p_branch where id = pr.id;
  perform set_config('clinic_people.branch_move', '', true);
  return jsonb_build_object('person_id', pr.id, 'branch_id', p_branch, 'branch_name', v_name, 'log_id', lid);
end $$;

revoke all on function public.hr_employee_branch(uuid), public.hr_set_employee_branch(uuid, uuid, text) from public, anon;
grant execute on function public.hr_employee_branch(uuid), public.hr_set_employee_branch(uuid, uuid, text) to authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
-- A
insert into fd_res(step, ok, detail)
select 'A every other column byte-identical, no people trigger ran', b.m = a.m and b.n = a.n and b.mu is not distinct from a.mu, b.m || ' / ' || a.m
  from fd_before b, (select md5(string_agg((to_jsonb(p) - 'branch_id')::text, '|' order by p.id)) m, count(*) n, max(p.updated_at) mu from clinic_people.people p) a;
insert into fd_res(step, ok, detail)
select 'A every person on Sono', count(*) filter (where branch_id is distinct from public.default_branch_id()) = 0, count(*)::text from clinic_people.people;
-- B
insert into fd_r(r) select pg_temp.fd_try('hr', $q$insert into clinic_people.people(full_name, created_by) values ('اختبار مؤقت فرع سونو', (select admin_id from fd_people where label = 'hr'))$q$);
insert into fd_res(step, ok, detail) select 'B HR manager new person → Sono', r = 'OK' and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع سونو') = public.default_branch_id(), r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('hr', $q$insert into clinic_people.people(full_name, created_by, branch_id) values ('اختبار مؤقت فرع ممنوع', (select admin_id from fd_people where label = 'hr'), 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_res(step, ok, detail) select 'B Sono-only HR manager into Zamzam refused', r like 'ERR 42501%ليس لديك صلاحية على هذا الفرع%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
update public.admin_branches set branch_id = 'b0000000-0000-4000-8000-000000000002' where admin_id = (select admin_id from fd_people where label = 'hr');
insert into fd_r(r) select pg_temp.fd_try('hr', $q$insert into clinic_people.people(full_name, created_by) values ('اختبار مؤقت فرع زمزم', (select admin_id from fd_people where label = 'hr'))$q$);
insert into fd_res(step, ok, detail) select 'B Zamzam-only HR manager new person → Zamzam', r = 'OK' and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع زمزم') = 'b0000000-0000-4000-8000-000000000002'::uuid, r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('hr', $q$select public.hr_save_employee(jsonb_build_object('full_name', 'اختبار مؤقت فرع حفظ زمزم', 'kind', 'employee', 'department', 'اختبار'), 'none')$q$);
insert into fd_res(step, ok, detail) select 'B hr_save_employee (create, Zamzam-only HR manager) → Zamzam', r like '{%' and (select p.branch_id from clinic_people.people p where p.id = (r::jsonb->>'person_id')::uuid) = 'b0000000-0000-4000-8000-000000000002'::uuid, r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
update public.admin_branches set branch_id = public.default_branch_id() where admin_id = (select admin_id from fd_people where label = 'hr');
insert into fd_r(r) select pg_temp.fd_try('hr', $q$select public.hr_save_employee(jsonb_build_object('full_name', 'اختبار مؤقت فرع حفظ سونو', 'kind', 'employee', 'department', 'اختبار'), 'none')$q$);
insert into fd_res(step, ok, detail) select 'B hr_save_employee (create, Sono HR manager) → Sono, insert + update in one call not blocked', r like '{%' and (select p.branch_id from clinic_people.people p where p.id = (r::jsonb->>'person_id')::uuid) = public.default_branch_id()
    and (select p.department from clinic_people.people p where p.id = (r::jsonb->>'person_id')::uuid) = 'اختبار', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_tmp select 'saved', p.id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع حفظ سونو';
-- the person every C / D / E step works on: the Sono file made by the REAL hr_save_employee above (fails loudly if it is missing)
insert into fd_tmp select 'p', p.id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع حفظ سونو';
insert into fd_res(step, ok, detail) select 'B the temp Sono file exists for the next steps', exists (select 1 from fd_tmp where k = 'p' and id is not null), null;
insert into fd_r(r) select pg_temp.fd_try('hr', format($q$select public.hr_save_employee(jsonb_build_object('id', %L, 'revision', %s, 'full_name', 'اختبار مؤقت فرع حفظ سونو', 'kind', 'employee', 'department', 'اختبار تعديل'), 'none')$q$,
      (select id from fd_tmp where k = 'saved'), (select p.revision from clinic_people.people p where p.id = (select id from fd_tmp where k = 'saved'))));
insert into fd_res(step, ok, detail) select 'B hr_save_employee (edit an existing file) works, branch unchanged', r like '{%' and (select p.department from clinic_people.people p where p.id = (select id from fd_tmp where k = 'saved')) = 'اختبار تعديل'
    and (select p.branch_id from clinic_people.people p where p.id = (select id from fd_tmp where k = 'saved')) = public.default_branch_id(), r || ' | expected department «اختبار تعديل» + Sono; now: ' || coalesce((select p.department || ' / ' || p.branch_id from clinic_people.people p where p.id = (select id from fd_tmp where k = 'saved')), '∅')
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('none', $q$insert into clinic_people.people(full_name, created_by) values ('اختبار مؤقت فرع خدمة', (select admin_id from fd_people where label = 'hr'))$q$);
insert into fd_res(step, ok, detail) select 'B a creator with no admin_branches row and no signed-in person → Sono without error',
  (select fd_r.r from fd_r order by fd_r.n desc limit 1) = 'OK'
  and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع خدمة') = public.default_branch_id(), null;
-- C
insert into fd_r(r) select pg_temp.fd_try('sa', format($q$with u as (update clinic_people.people set branch_id = 'b0000000-0000-4000-8000-000000000002' where id = %L returning 1) select jsonb_build_object('rows', count(*)) from u$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'C plain UPDATE of branch_id refused (super_admin)', r like 'ERR 42501%نقل لفرع تاني%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('none', format($q$with u as (update clinic_people.people set branch_id = 'b0000000-0000-4000-8000-000000000002' where id = %L returning 1) select jsonb_build_object('rows', count(*)) from u$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'C plain UPDATE of branch_id refused (no signed-in person)', r like 'ERR 42501%نقل لفرع تاني%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('hr', format($q$with u as (update clinic_people.people set status = 'ended', end_date = current_date where id = %L returning 1) select jsonb_build_object('rows', count(*)) from u$q$, (select id from fd_tmp where k = 'saved')));
insert into fd_res(step, ok, detail) select 'C offboarding-style update (status / end_date) still works (1 row)', r = '{"rows": 1}', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('none', format($q$with u as (update clinic_people.people set notes = 'اختبار مؤقت' where id = %L returning 1) select jsonb_build_object('rows', count(*)) from u$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'C other columns still update (1 row)', r = '{"rows": 1}', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
-- D
insert into fd_res(step, ok, detail)
select 'D ' || l || ' move refused', r like 'ERR 42501%للملاك والمدير المالي ومدير الموارد البشرية بس%', r
  from unnest(array['gm','accountant']) l, lateral (select pg_temp.fd_try(l, format($q$select public.hr_set_employee_branch(%L, 'b0000000-0000-4000-8000-000000000002', 'اختبار مؤقت')$q$, (select id from fd_tmp where k = 'p'))) r) x;
insert into fd_r(r) select pg_temp.fd_try('hr', format($q$select public.hr_set_employee_branch(%L, 'b0000000-0000-4000-8000-000000000002', 'اختبار مؤقت')$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'D Sono-only HR manager move to Zamzam refused', r like 'ERR 42501%ليس لديك صلاحية على هذا الفرع%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('fm', format($q$select public.hr_set_employee_branch(%L, 'b0000000-0000-4000-8000-000000000002', '')$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'D no reason refused', r like 'ERR %اكتب سبب النقل%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('fm', format($q$select public.hr_set_employee_branch(%L, 'b0000000-0000-4000-8000-000000000002', 'اختبار مؤقت نقل')$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'D FM moves the temp person Sono → Zamzam', r like '{%' and (select p.branch_id from clinic_people.people p where p.id = (select id from fd_tmp where k = 'p')) = 'b0000000-0000-4000-8000-000000000002'::uuid, r || ' | expected Zamzam; now: ' || coalesce((select p.branch_id::text from clinic_people.people p where p.id = (select id from fd_tmp where k = 'p')), '∅')
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_res(step, ok, detail) select 'D the move is logged (who / from / to / reason)',
  exists (select 1 from clinic_people.people_branch_log l where l.person_id = (select id from fd_tmp where k = 'p') and l.changed_by = (select admin_id from fd_people where label = 'fm')
            and l.from_branch = public.default_branch_id() and l.to_branch = 'b0000000-0000-4000-8000-000000000002'::uuid and l.reason = 'اختبار مؤقت نقل'), null;
insert into fd_res(step, ok, detail) select 'D the move flag is cleared', coalesce(current_setting('clinic_people.branch_move', true), '') = '', current_setting('clinic_people.branch_move', true);
insert into fd_res(step, ok, detail) select 'D grants: anon no EXECUTE, authenticated EXECUTE',
  not has_function_privilege('anon', 'public.hr_set_employee_branch(uuid,uuid,text)', 'execute') and not has_function_privilege('anon', 'public.hr_employee_branch(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.hr_set_employee_branch(uuid,uuid,text)', 'execute') and has_function_privilege('authenticated', 'public.hr_employee_branch(uuid)', 'execute')
  and not has_table_privilege('authenticated', 'clinic_people.people_branch_log', 'select'), null;
-- E
insert into fd_r(r) select pg_temp.fd_try('sa', format($q$select public.hr_employee_branch(%L)$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'E SA reads the branch, the log and can_move', r like '{%' and (r::jsonb->>'branch_id') = 'b0000000-0000-4000-8000-000000000002'
    and jsonb_array_length(r::jsonb->'log') = 1 and (r::jsonb->>'can_move')::boolean and jsonb_array_length(r::jsonb->'branches') >= 2, left(r, 300)
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
insert into fd_r(r) select pg_temp.fd_try('accountant', format($q$select public.hr_employee_branch(%L)$q$, (select id from fd_tmp where k = 'p')));
insert into fd_res(step, ok, detail) select 'E accountant refused', r like 'ERR 42501%الموظف غير موجود%', r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
-- F
insert into fd_r(r) select pg_temp.fd_try('none', $q$do $r$ begin
    if exists (select 1 from clinic_people.people where branch_id is distinct from public.default_branch_id()) or exists (select 1 from clinic_people.people_branch_log)
      then raise exception 'فيه موظفين اتنقلوا لفرع تاني — الرجوع هيضيّع النقل ده، راجع المالك الأول'; end if; end $r$$q$);
insert into fd_res(step, ok, detail) select 'F rollback refuses after a move', r like 'ERR %اتنقلوا لفرع تاني%' and exists (select 1 from clinic_people.people_branch_log), r
  from (select fd_r.r from fd_r order by fd_r.n desc limit 1) x;
set local session_replication_role = replica;
delete from clinic_people.people where full_name like 'اختبار مؤقت فرع%';
set local session_replication_role = origin;
delete from clinic_people.people_branch_log;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_people.people_branch_log') is null then raise exception 'الملف ده مش متطبق'; end if;
  if exists (select 1 from clinic_people.people where branch_id is distinct from public.default_branch_id())
     or exists (select 1 from clinic_people.people_branch_log)
    then raise exception 'فيه موظفين اتنقلوا لفرع تاني — الرجوع هيضيّع النقل ده، راجع المالك الأول'; end if;
end $$;
drop function public.hr_set_employee_branch(uuid, uuid, text);
drop function public.hr_employee_branch(uuid);
drop trigger people_aa_branch_stamp on clinic_people.people;
drop function clinic_people.people_branch_stamp();
drop function clinic_people.branch_mover();
drop table clinic_people.people_branch_log;
drop index clinic_people.people_branch_idx;
alter table clinic_people.people drop column branch_id;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into fd_res(step, ok, detail) select 'F rollback dropped the column, the log and the RPCs',
  not exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id')
  and to_regclass('clinic_people.people_branch_log') is null and to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') is null, null;
insert into fd_res(step, ok, detail)
select 'F after the rollback people byte-identical to before', b.m = a.m and b.n = a.n, b.m || ' / ' || a.m
  from fd_before b, (select md5(string_agg((to_jsonb(p))::text, '|' order by p.id)) m, count(*) n from clinic_people.people p) a;
select n, step, ok, detail from fd_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fd_res;
rollback;
