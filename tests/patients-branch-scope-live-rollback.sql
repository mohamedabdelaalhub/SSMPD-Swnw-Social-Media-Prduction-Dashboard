-- Live dry-run for 20261210410000_patients_branch_scope.sql (patient archive per branch — step A5; owner «كل فرع ليه أرشيف لوحده»,
-- «الارشيف للاتنين الفرعين والملاك», «المدير المالي ملوش علاقة ب ارشيف المرضي»). Needs A1 (20261210400000) applied first.
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/patients-branch-scope-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts only, no patient names or phones.
-- Real accounts: the first active super_admin, the first active financial_manager (primary role), and a plain reception account
-- (docs/LIVE-TESTS.md snippet). Reads are made under RLS as each person (SET ROLE authenticated + their JWT claims).
-- Expected: every ok = true (last row «all checks»):
--   reception: the same number of patients and visits as before (Sono numbers byte-identical: md5 of the ids they can read);
--   one test Zamzam patient (fake 0199999990x phone, rolled back): hidden from reception (archive, search, phone peers), seen by the
--   owner with «كل الفروع», hidden from the owner with Sono picked; the financial manager reads 0 patients; the 4 searches patched.
begin;
create temp table ps_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table ps_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table ps_before(label text, n bigint, sig text, visits bigint) on commit drop;
grant all on ps_res, ps_people, ps_before to authenticated;
grant usage on sequence ps_res_n_seq to authenticated;
do $p$
declare rec_admin uuid; rec_uid uuid; r record; n bigint; s text; v bigint;
begin
  insert into ps_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into ps_people select 'financial_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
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
  insert into ps_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from ps_people) <> 3 then raise exception 'missing a super_admin or a financial_manager to test with'; end if;
  for r in select * from ps_people loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    perform set_config('role', 'authenticated', true);
    select count(*), md5(coalesce(string_agg(p.id::text, ',' order by p.id), '')) into n, s from public.patients p;
    select count(*) into v from public.patient_visits;
    perform set_config('role', 'postgres', true);
    insert into ps_before values (r.label, n, s, v);
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $p$;
-- >>> body >>>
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
-- <<< body <<<
do $t$
declare r record; b ps_before%rowtype; n bigint; s text; v bigint; zid uuid; k int;
  zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; sono constant uuid := '00000000-0000-4000-8000-000000000002';
begin
  -- one Zamzam test patient (service context: no signed-in person), rolled back with everything else
  insert into public.patients(full_name, phone, age, branch_id) values ('اختبار فرع زمزم', '01999999904', 30, zm) returning id into zid;
  for r in select * from ps_people order by label loop
    select * into b from ps_before where label = r.label;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label = 'super_admin' then
      delete from public.admin_active_branch where admin_id = r.admin_id;
      perform set_config('role', 'authenticated', true);
      select count(*) into n from public.patients p where p.id = zid;
      perform set_config('role', 'postgres', true);
      insert into ps_res(step, ok, detail) values ('owner «كل الفروع»: sees the Zamzam patient', n = 1, n::text);
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, sono);
      perform set_config('role', 'authenticated', true);
      select count(*) into n from public.patients p where p.id = zid;
      select count(*) into k from public.search_patients_basic('01999999904');
      perform set_config('role', 'postgres', true);
      insert into ps_res(step, ok, detail) values ('owner with Sono picked: Zamzam patient hidden (archive + search)', n = 0 and k = 0, n || ' / ' || k);
    elsif r.label = 'financial_manager' then
      perform set_config('role', 'authenticated', true);
      select count(*) into n from public.patients; select count(*) into v from public.patient_visits;
      perform set_config('role', 'postgres', true);
      insert into ps_res(step, ok, detail) values ('financial manager: no patient archive (patients, visits)', n = 0 and v = 0, n || ' / ' || v || ' (before ' || b.n || ' / ' || b.visits || ')');
    else
      perform set_config('role', 'authenticated', true);
      select count(*), md5(coalesce(string_agg(p.id::text, ',' order by p.id), '')) into n, s from public.patients p;
      select count(*) into v from public.patient_visits;
      perform set_config('role', 'postgres', true);
      insert into ps_res(step, ok, detail) values ('reception: same Sono patients (count + md5 of ids)', n = b.n and s = b.sig, n || ' / ' || b.n);
      insert into ps_res(step, ok, detail) values ('reception: same visits', v = b.visits, v || ' / ' || b.visits);
      perform set_config('role', 'authenticated', true);
      select count(*) into n from public.patients p where p.id = zid;
      select count(*) into k from public.search_patients_basic('01999999904');
      select jsonb_array_length(public.patient_phone_peers('01999999904')) into v;
      perform set_config('role', 'postgres', true);
      insert into ps_res(step, ok, detail) values ('reception: Zamzam patient hidden (archive, search, phone peers)', n = 0 and k = 0 and v = 0, n || ' / ' || k || ' / ' || v);
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into k from pg_proc where proname in ('search_patients_basic','psychology_lookup','patient_phone_peers','clinic_reception_patient_lookup')
    and pronamespace = 'public'::regnamespace and (prosrc like '%patient_branch_ok%' or prosrc like '%w.branch_id%');
  insert into ps_res(step, ok, detail) values ('4 searches narrowed', k = 4, k::text);
  select count(*) into k from public.patients_branch_scope_tables;
  insert into ps_res(step, ok, detail) values ('restrictive policy on patients + patient_* tables', k >= 2, k || ' tables');
end $t$;
select n, step, ok, left(detail, 200) detail from ps_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from ps_res
order by 1;
rollback;
