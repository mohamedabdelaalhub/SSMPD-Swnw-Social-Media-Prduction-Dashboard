-- The finance of a hospital in two parts
-- A dry run of 20270103610000_hospital_finance_parts.sql on the live server, where 20270103600000 (approvals and claims) is already applied. Invented accounts (@invalid.test) only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint parts_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select h from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.proname <> 'hospital_finance_home'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and c.relname <> 'finance_parts'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid where not t.tgisinternal and c.relname <> 'finance_parts') q) z;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('case_file.finance_parts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital_claims.is_on(uuid)') is null then raise exception 'طبّق 20270103600000 الأول'; end if;
end $$;

create table case_file.finance_parts (
  branch_id uuid primary key references case_file.branches(branch_id),
  parts_on boolean not null default false                                      -- THE switch
);
alter table case_file.finance_parts enable row level security;
revoke all on case_file.finance_parts from public, anon, authenticated;

-- the branches where the split is on, with the screens of «حسابات المرضى» that this person may open now: the same questions the screens' own doors ask.
--   files = the case file · pay, bill, leave = the three sides of the bill and the leave permit · approvals, claims = the payers. An empty list = this person has the general accounts only, if he has them
create function public.hospital_finance_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar, 'items', (select coalesce(jsonb_agg(x.k order by x.n), '[]') from (values
        (1, 'files', i.inpatient_on and hospital.has_duty(b.branch_id, array['patient_accounts', 'hospital_cash'])),
        (2, 'pay', s.bill and hospital.has_duty(b.branch_id, array['patient_accounts', 'hospital_cash', 'hospital_reception'])),
        (3, 'bill', s.bill and (hospital.has_duty(b.branch_id, array['patient_accounts', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (4, 'approvals', s.claims and (hospital.has_duty(b.branch_id, array['theatre_approvals', 'patient_accounts', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (5, 'claims', s.claims and (hospital.has_duty(b.branch_id, array['patient_accounts', 'claim_reviewer', 'hospital_cash', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (6, 'leave', s.bill and hospital.has_duty(b.branch_id, array['patient_accounts', 'patient_accounts_head']))) x(n, k, ok) where x.ok)) order by l.sort, l.name_ar), '[]')
    from case_file.finance_parts b join case_file.branches c on c.branch_id = b.branch_id and c.case_on join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id
      cross join lateral (select hospital_bill.is_on(b.branch_id) bill, hospital_claims.is_on(b.branch_id) claims) s
    where b.parts_on and i.inpatient_on and public.can_see_branch(b.branch_id));
end $$;
revoke all on function public.hospital_finance_home() from public, anon;
grant execute on function public.hospital_finance_home() to authenticated;
-- grant-decision: public.hospital_finance_home

-- the first hospital: its row, switched OFF
insert into case_file.finance_parts(branch_id, parts_on) values ('b0000000-0000-4000-8000-000000000002', false);

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.proname <> 'hospital_finance_home'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and c.relname <> 'finance_parts'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid where not t.tgisinternal and c.relname <> 'finance_parts') q) z;
insert into dry(step, ok, actual) select 'the table: row security, the wall, no client right', c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select'), null from pg_class c where c.oid = 'case_file.finance_parts'::regclass;
insert into dry(step, ok, actual) select 'the function is closed to visitors', has_function_privilege('authenticated', 'public.hospital_finance_home()', 'execute') and not has_function_privilege('anon', 'public.hospital_finance_home()', 'execute'), null;
insert into dry(step, ok, actual) select 'switched off', not bool_or(parts_on), count(*)::text from case_file.finance_parts;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 6);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hf-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hf-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 6 on conflict do nothing;   -- 6 stays a clinic account
-- the caller and the other settings of this trial, kept to this transaction
create function pg_temp.me(p int) returns void language plpgsql as $$ declare v uuid := (select u from tp where n = p); begin
  execute format('set local "request.jwt.claim.sub" = %L', coalesce(v::text, '')); execute format('set local "request.jwt.claims" = %L', case when v is null then '' else jsonb_build_object('sub', v, 'role', 'authenticated')::text end); set local "ssmpd.ro" = ''; end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default 'P0001') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; m text := ''; i int; r jsonb;
begin
  for i in 1..6 loop perform pg_temp.me(i); if public.hospital_finance_home() <> '[]' then m := m || i; end if; end loop; insert into dry(step, ok, actual) values ('off: nothing for anybody', m = '', m);
  perform pg_temp.me(null); update case_file.branches set case_on = true where branch_id = z; update hospital_bill.branches set bill_on = true where branch_id = z; update hospital_claims.branches set claims_on = true where branch_id = z; update case_file.finance_parts set parts_on = true where branch_id = z;
  perform pg_temp.duty(1, 'patient_accounts'), pg_temp.duty(2, 'hospital_cash'), pg_temp.duty(3, 'theatre_approvals'), pg_temp.duty(4, 'claim_reviewer');
  perform pg_temp.me(1); r := public.hospital_finance_home(); insert into dry(step, ok, actual) values ('patient accounts: the six screens', r #> '{0,items}' = '["files","pay","bill","approvals","claims","leave"]', (r #> '{0,items}')::text);
  perform pg_temp.me(2); r := public.hospital_finance_home(); insert into dry(step, ok, actual) values ('the cash: three of them', r #> '{0,items}' = '["files","pay","claims"]', (r #> '{0,items}')::text);
  perform pg_temp.me(3); r := public.hospital_finance_home(); insert into dry(step, ok, actual) values ('the office of approvals: one', r #> '{0,items}' = '["approvals"]', (r #> '{0,items}')::text);
  perform pg_temp.me(5); r := public.hospital_finance_home(); insert into dry(step, ok, actual) values ('without a duty: none of them', r #> '{0,items}' = '[]', r::text);
  perform pg_temp.me(6); r := public.hospital_finance_home(); insert into dry(step, ok, actual) values ('a clinic account does not see the hospital', r = '[]', r::text); perform pg_temp.me(null);
end $$;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.hospital_finance_home();
drop table case_file.finance_parts;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.proname <> 'hospital_finance_home'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and c.relname <> 'finance_parts'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid where not t.tgisinternal and c.relname <> 'finance_parts') q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
