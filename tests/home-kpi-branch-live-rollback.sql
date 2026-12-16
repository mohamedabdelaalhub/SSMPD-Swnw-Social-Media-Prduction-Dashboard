-- Live dry-run for 20261210480000_home_kpi_branch.sql (bell 🔔 staff-KPI alerts per branch; owner «ليه اشعارات الحجوزات في سونو بتظهر في
-- زمزم»). ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/home-kpi-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / md5 only. Real accounts: the first active
-- super_admin (with «كل الفروع» and with Sono picked) and the first active general_manager when there is one.
-- Expected: every ok = true (last row «all checks»): personal_home_inbox byte-identical (md5) for the owner («كل الفروع» / Sono) and the GM;
-- the owner with Zamzam picked gets no Sono-staff «kpi» item; with a temp Zamzam-staff alert + a temp Sono-staff alert (fixture): the owner
-- with «كل الفروع» sees both, with Zamzam picked only Zamzam's, with Sono picked only Sono's; body patched in exactly one function.
begin;
create temp table hk_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table hk_people(label text, admin_id uuid, user_id uuid, pick uuid) on commit drop;
create temp table hk_before(label text, sig text, kpis int) on commit drop;
do $p$
declare r record; v jsonb; sono uuid := public.default_branch_id(); sa record;
begin
  select xa.id, xa.user_id into sa from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if sa.id is null then raise exception 'no super_admin to test with'; end if;
  insert into hk_people values ('1 owner all branches', sa.id, sa.user_id, null), ('2 owner Sono picked', sa.id, sa.user_id, sono);
  insert into hk_people select '3 general_manager', xa.id, xa.user_id, null from public.admins xa
   where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
  for r in select * from hk_people order by label loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label like '%owner%' then
      delete from public.admin_active_branch where admin_id = r.admin_id;
      if r.pick is not null then insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, r.pick); end if;
    end if;
    v := public.personal_home_inbox();
    insert into hk_before values (r.label, md5(v::text), (select count(*) from jsonb_array_elements(coalesce(v->'notices', '[]')) e where e->>'type' = 'kpi'));
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.home_kpi_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regclass('public.admin_branches') is null or to_regclass('public.staff_kpi_alerts') is null
    then raise exception 'محتاج 20261210460000_leads_branch (branch_read_ids) الأول'; end if;
end $$;

create table public.home_kpi_branch_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table public.home_kpi_branch_saved_defs enable row level security;
revoke all on public.home_kpi_branch_saved_defs from public, anon, authenticated;

create function public.staff_in_scope(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select s.ids is null or exists (select 1 from unnest(coalesce(nullif((select array_agg(ab.branch_id) from public.admin_branches ab where ab.admin_id = p_admin), '{}'),
                                                                array[public.default_branch_id()])) x where x = any(s.ids))
    from (select public.branch_read_ids() ids) s $$;
revoke all on function public.staff_in_scope(uuid) from public, anon;
grant execute on function public.staff_in_scope(uuid) to authenticated;

do $$
declare a constant text := 'from public.staff_kpi_alerts a where a.created_at > now()-interval ''21 days'' order by';
  b constant text := 'from public.staff_kpi_alerts a where a.created_at > now()-interval ''21 days'' and public.staff_in_scope(a.admin_id) order by';
  f regprocedure; d text; n int;
begin
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname not in ('pg_catalog', 'information_schema') and p.prosrc like '%' || a || '%';
  if n <> 1 then raise exception 'نقطة التعديل (تنبيهات الموظفين في الجرس) اتغيرت — لقيتها في % دالة', n; end if;
  d := pg_get_functiondef(f);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة) — راجع', f, n; end if;
  insert into public.home_kpi_branch_saved_defs(name, oid, def) values ('kpi_inbox', f, d);
  execute replace(d, a, b);
end $$;
-- <<< body <<<
do $t$
declare r record; b hk_before%rowtype; v jsonb; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  for r in select * from hk_people order by label loop
    select * into b from hk_before where label = r.label;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label like '%owner%' then
      delete from public.admin_active_branch where admin_id = r.admin_id;
      if r.pick is not null then insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, r.pick); end if;
    end if;
    v := public.personal_home_inbox();
    insert into hk_res(step, ok, detail) values (r.label || ': bell byte-identical (md5)', md5(v::text) = b.sig,
      (select count(*) from jsonb_array_elements(coalesce(v->'notices', '[]')) e where e->>'type' = 'kpi') || ' / ' || b.kpis || ' kpi items');
    if r.label = '1 owner all branches' then
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, zm);
      v := public.personal_home_inbox();
      insert into hk_res(step, ok, detail) values ('owner with Zamzam picked: no Sono-staff kpi item',
        not exists (select 1 from jsonb_array_elements(coalesce(v->'notices', '[]')) e join public.staff_kpi_alerts a on a.id = (e->>'id')::uuid
                     where e->>'type' = 'kpi' and not exists (select 1 from public.admin_branches ab where ab.admin_id = a.admin_id and ab.branch_id = zm)),
        (select count(*) from jsonb_array_elements(coalesce(v->'notices', '[]')) e where e->>'type' = 'kpi') || ' kpi items');
      delete from public.admin_active_branch where admin_id = r.admin_id;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into hk_res(step, ok, detail) values ('body patched in exactly one function',
    (select count(*) from pg_proc where prosrc like '%public.staff_in_scope(a.admin_id)%') = 1, (select oid::text from public.home_kpi_branch_saved_defs));
end $t$;
-- Fixture (proves the filter with rows that surely exist): a temp Zamzam staff member (an active admin with no branch row, given Zamzam) and a
-- Sono staff member (another such admin), one new alert each (newest → inside «limit 20» and the bell's 80).
do $f$
declare sa record; zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; st_z uuid; st_s uuid; k_z uuid; k_s uuid; ids text[];
begin
  select admin_id, user_id into sa from hk_people where label = '1 owner all branches';
  select xa.id into st_z from public.admins xa where xa.active and xa.role <> 'super_admin' and not exists (select 1 from public.admin_branches ab where ab.admin_id = xa.id) order by xa.created_at, xa.id limit 1;
  select xa.id into st_s from public.admins xa where xa.active and xa.role <> 'super_admin' and xa.id <> st_z and not exists (select 1 from public.admin_branches ab where ab.admin_id = xa.id) order by xa.created_at, xa.id limit 1;
  if st_z is null or st_s is null then raise exception 'fixture: need two plain staff without a branch row'; end if;
  insert into public.admin_branches(admin_id, branch_id) values (st_z, zm);
  insert into public.staff_kpi_alerts(admin_id, kpi, period_end, message) values (st_z, 'hk_test', current_date, 'hk_test') returning id into k_z;
  insert into public.staff_kpi_alerts(admin_id, kpi, period_end, message) values (st_s, 'hk_test', current_date, 'hk_test') returning id into k_s;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa.user_id::text, true);
  delete from public.admin_active_branch where admin_id = sa.admin_id;
  ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.personal_home_inbox()->'notices', '[]')) e where e->>'type' = 'kpi');
  insert into hk_res(step, ok, detail) values ('fixture: owner «كل الفروع» sees the Zamzam-staff AND the Sono-staff alert', k_z::text = any(ids) and k_s::text = any(ids), cardinality(ids) || ' kpi items');
  insert into public.admin_active_branch(admin_id, branch_id) values (sa.admin_id, zm);
  ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.personal_home_inbox()->'notices', '[]')) e where e->>'type' = 'kpi');
  insert into hk_res(step, ok, detail) values ('fixture: owner with Zamzam picked sees the Zamzam-staff alert, NOT the Sono one', k_z::text = any(ids) and not (k_s::text = any(ids)), cardinality(ids) || ' kpi items');
  delete from public.admin_active_branch where admin_id = sa.admin_id;
  insert into public.admin_active_branch(admin_id, branch_id) values (sa.admin_id, public.default_branch_id());
  ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.personal_home_inbox()->'notices', '[]')) e where e->>'type' = 'kpi');
  insert into hk_res(step, ok, detail) values ('fixture: owner with Sono picked sees the Sono-staff alert, NOT the Zamzam one', k_s::text = any(ids) and not (k_z::text = any(ids)), cardinality(ids) || ' kpi items');
  delete from public.admin_active_branch where admin_id = sa.admin_id;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
select n, step, ok, left(detail, 200) detail from hk_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from hk_res
order by 1;
rollback;
