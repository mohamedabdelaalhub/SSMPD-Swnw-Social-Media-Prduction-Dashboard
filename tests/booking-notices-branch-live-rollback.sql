-- Live dry-run for 20261210470000_booking_notices_branch.sql (booking notifications per branch; owner «ليه اشعارات الحجوزات في سونو بتظهر
-- في زمزم»). ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/booking-notices-branch-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / md5 only. Real accounts: the first active
-- super_admin and a plain reception account (docs/LIVE-TESTS.md snippet).
-- Expected: every ok = true (last row «all checks»): app_toasts_feed byte-identical (md5) for reception and for the owner with «كل الفروع»;
-- the owner with Zamzam picked gets no Sono booking notice; body patched; with a temp Sono + temp Zamzam notice (fixture): the owner with
-- «كل الفروع» sees both, with Zamzam picked only Zamzam's, with Sono picked only Sono's; reception sees Sono's and NOT Zamzam's.
begin;
create temp table bn_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table bn_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table bn_before(label text, sig text, bookings int) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; r record; v jsonb;
begin
  insert into bn_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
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
  insert into bn_people values ('reception', rec_admin, rec_uid);
  if (select count(*) from bn_people) <> 2 then raise exception 'no super_admin to test with'; end if;
  for r in select * from bn_people loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label = 'super_admin' then delete from public.admin_active_branch where admin_id = r.admin_id; end if;
    v := public.app_toasts_feed();
    insert into bn_before values (r.label, md5(v::text), jsonb_array_length(coalesce(v->'bookings', '[]')));
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.booking_notices_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.app_toasts_feed()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'workspaces' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch (branch_read_ids) الأول'; end if;
end $$;

create table public.booking_notices_branch_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.booking_notices_branch_saved_defs enable row level security;
revoke all on public.booking_notices_branch_saved_defs from public, anon, authenticated;
insert into public.booking_notices_branch_saved_defs(name, def) values ('app_toasts_feed', pg_get_functiondef('public.app_toasts_feed()'::regprocedure));

create function public.workspace_in_scope(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w, (select public.branch_read_ids() ids) s
                  where w.id = p_workspace and (s.ids is null or coalesce(w.branch_id, public.default_branch_id()) = any(s.ids))) $$;
revoke all on function public.workspace_in_scope(uuid) from public, anon;
grant execute on function public.workspace_in_scope(uuid) to authenticated;

do $$
declare d text := pg_get_functiondef('public.app_toasts_feed()'::regprocedure); n int;
  a text := '          and public.booking_notice_visible(b.doctor_key)
';
  b text := '          and public.booking_notice_visible(b.doctor_key)
          and public.workspace_in_scope(b.workspace_id)
';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في app_toasts_feed اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
-- <<< body <<<
do $t$
declare r record; b bn_before%rowtype; v jsonb; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  for r in select * from bn_people order by label loop
    select * into b from bn_before where label = r.label;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    v := public.app_toasts_feed();
    insert into bn_res(step, ok, detail) values (r.label || ': feed byte-identical (md5)', md5(v::text) = b.sig, jsonb_array_length(coalesce(v->'bookings', '[]')) || ' / ' || b.bookings || ' bookings');
    if r.label = 'super_admin' then
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, zm);
      v := public.app_toasts_feed();
      insert into bn_res(step, ok, detail) values ('owner with Zamzam picked: no Sono booking notice',
        not exists (select 1 from jsonb_array_elements(coalesce(v->'bookings', '[]')) e join public.booking_notices n on n.id = (e->>'id')::uuid
                     join clinic_reception.workspaces w on w.id = n.workspace_id where coalesce(w.branch_id, public.default_branch_id()) <> zm),
        jsonb_array_length(coalesce(v->'bookings', '[]'))::text);
      delete from public.admin_active_branch where admin_id = r.admin_id;
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into bn_res(step, ok, detail) values ('body patched', pg_get_functiondef('public.app_toasts_feed()'::regprocedure) like '%workspace_in_scope(b.workspace_id)%', '');
end $t$;
-- Fixture (the live feed may hold 0 bookings, which would prove nothing): one temp Sono notice on the live Sono workspace + one temp Zamzam
-- notice on a temp Zamzam trial workspace, both 23 h 58 min old (oldest first in the feed, so the «limit 50» never drops them), nobody's.
do $f$
declare r record; v jsonb; zm constant uuid := 'b0000000-0000-4000-8000-000000000002'; ws_s uuid; ws_z uuid; n_s uuid; n_z uuid; zowner uuid;
  ids text[];
begin
  select w.id into ws_s from clinic_reception.workspaces w where w.mode = 'live' and coalesce(w.branch_id, public.default_branch_id()) = public.default_branch_id() limit 1;
  select xa.id into zowner from public.admins xa where not exists (select 1 from clinic_reception.workspaces w where w.owner_id = xa.id and w.mode = 'trial') order by xa.created_at, xa.id limit 1;
  if ws_s is null or zowner is null then raise exception 'fixture: no live Sono workspace / free trial owner'; end if;
  insert into clinic_reception.workspaces(name, mode, owner_id, branch_id) values ('bn-test-zamzam', 'trial', zowner, zm) returning id into ws_z;
  insert into public.booking_notices(appointment_id, workspace_id, source_key, source_label, created_at)
    values (gen_random_uuid(), ws_s, 'bn_test', 'bn_test', now() - interval '23 hours 58 minutes') returning id into n_s;
  insert into public.booking_notices(appointment_id, workspace_id, source_key, source_label, created_at)
    values (gen_random_uuid(), ws_z, 'bn_test', 'bn_test', now() - interval '23 hours 58 minutes') returning id into n_z;
  for r in select * from bn_people order by label loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    if r.label = 'super_admin' then
      delete from public.admin_active_branch where admin_id = r.admin_id;
      ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.app_toasts_feed()->'bookings', '[]')) e);
      insert into bn_res(step, ok, detail) values ('fixture: owner «كل الفروع» sees the Sono notice AND the Zamzam notice',
        n_s::text = any(ids) and n_z::text = any(ids), cardinality(ids) || ' bookings');
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, zm);
      ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.app_toasts_feed()->'bookings', '[]')) e);
      insert into bn_res(step, ok, detail) values ('fixture: owner with Zamzam picked sees the Zamzam notice, NOT the Sono one',
        n_z::text = any(ids) and not (n_s::text = any(ids)), cardinality(ids) || ' bookings');
      delete from public.admin_active_branch where admin_id = r.admin_id;
      insert into public.admin_active_branch(admin_id, branch_id) values (r.admin_id, public.default_branch_id());
      ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.app_toasts_feed()->'bookings', '[]')) e);
      insert into bn_res(step, ok, detail) values ('fixture: owner with Sono picked sees the Sono notice, NOT the Zamzam one',
        n_s::text = any(ids) and not (n_z::text = any(ids)), cardinality(ids) || ' bookings');
      delete from public.admin_active_branch where admin_id = r.admin_id;
    else
      ids := array(select e->>'id' from jsonb_array_elements(coalesce(public.app_toasts_feed()->'bookings', '[]')) e);
      insert into bn_res(step, ok, detail) values ('fixture: reception (Sono) sees the Sono notice, NOT the Zamzam one',
        n_s::text = any(ids) and not (n_z::text = any(ids)), cardinality(ids) || ' bookings');
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;
select n, step, ok, left(detail, 200) detail from bn_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from bn_res
order by 1;
rollback;
