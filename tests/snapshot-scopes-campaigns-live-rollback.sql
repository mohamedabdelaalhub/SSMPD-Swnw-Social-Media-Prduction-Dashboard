-- Live dry-run of 20261223260000_snapshot_scopes_campaigns_once — ONE transaction ending in ROLLBACK. It takes NO lock on the workspace row: inside this
-- transaction only, the read-time sync is replaced by an empty function, for the «before» and the «after» alike (rolled back with the rest).
-- Compares the whole snapshot, byte for byte, for up to 4 accounts of different roles and 2 ranges. Prints md5s,
-- counts and times only — no names. Run it when reception is quiet: about 16 snapshots, nobody waits for it.
begin;
set transaction isolation level repeatable read;
set local lock_timeout = '3s';
set local statement_timeout = '90s';
create temp table so_ctx on commit drop as select w.id ws, clinic_reception.today() d from clinic_reception.workspaces w where w.mode = 'live'
  order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc limit 1;
create temp table so_who on commit drop as select distinct on (a.role) a.role, a.id admin_id, a.user_id from public.admins a, so_ctx c
  where a.active and a.user_id is not null and a.role in ('reception', 'super_admin', 'general_manager', 'financial_manager')
    and (a.role <> 'reception' or exists (select 1 from clinic_reception.members m where m.workspace_id = c.ws and m.admin_id = a.id)) order by a.role, a.id;
create temp table so_out(step text, role text, d1 date, d2 date, body text, ms numeric) on commit drop;
create temp table so_camp(step text, d date, r text) on commit drop;
create temp table so_acl on commit drop as select p.oid, coalesce(p.proacl::text, '') a, p.prosecdef s, p.proconfig::text c, p.provolatile v from pg_proc p
  where p.oid in ('clinic_reception.snapshot_before_closures(uuid,date,date)'::regprocedure, 'clinic_reception.desk_campaigns_for(uuid,date)'::regprocedure);
create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $x$ begin return; end $x$;
create function pg_temp.so_run(p_step text) returns void language plpgsql as $f$
declare w record; r record; c record; j jsonb; t0 timestamptz;
begin
  select * into c from so_ctx;
  for w in select * from so_who order by role loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.admin_id::text, true);
    for r in select c.d d1, c.d d2 union all select c.d - 6, c.d loop
      t0 := clock_timestamp();
      begin j := public.clinic_reception_snapshot(c.ws, r.d1, r.d2); exception when others then j := jsonb_build_object('refused', sqlerrm); end;
      insert into so_out values (p_step, w.role, r.d1, r.d2, j::text, extract(epoch from clock_timestamp() - t0) * 1000);
    end loop;
  end loop;
  insert into so_camp select p_step, c.d + g, clinic_reception.desk_campaigns_for(c.ws, c.d + g)::text from generate_series(-5, 30, 5) g;
end $f$;
select pg_temp.so_run('before');
-- >>> body >>>
create table clinic_reception.snapshot_once_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.snapshot_once_saved_defs enable row level security;
revoke all on clinic_reception.snapshot_once_saved_defs from public, anon, authenticated;
do $do$
declare r record; d text; n int; i int;
begin
  for r in select * from (values
    ('clinic_reception.snapshot_before_closures(uuid,date,date)', array[
$o1$     or clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)
$o1$, $n1$     or (p.active and nullif(btrim(coalesce(scope.service_code,'')),'') is not null and exists(select 1 from one_contract oc where oc.provider_id=scope.provider_id and oc.service_code=scope.service_code))
     or ((sv.department is null or p.department='التمريض' or exists(select 1 from clinic_reception.services ph where ph.workspace_id=p.workspace_id and ph.placeholder and ph.code=scope.service_code))
         and clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from))
$n1$,
$o2$ return result||jsonb_build_object('provider_service_scopes',coalesce((
  select jsonb_object_agg(provider_id,codes)
$o2$, $n2$ return result||jsonb_build_object('provider_service_scopes',coalesce((
  with one_contract as materialized (
   -- the contract part of the scope rule (has_provider_service_scope_contract), once for all doctors: exactly one active matching contract
   select k.provider_id,k.service_code from clinic_reception.provider_service_scopes k
   join clinic_reception.providers p on p.id=k.provider_id and p.active and p.workspace_id=p_workspace
   join clinic_finance.doctor_contracts c on c.doctor_key=p.doctor_key and c.service_scope=k.service_code
   where c.status='active' and p_from between c.valid_from and c.valid_to and c.basis='performed' and c.base_scope='service' and c.deduction in ('none','cost')
   group by k.provider_id,k.service_code having count(*)=1)
  select jsonb_object_agg(provider_id,codes)
$n2$]),
    ('clinic_reception.desk_campaigns_for(uuid,date)', array[
$c1$s.workspace_id = p_workspace and s.active
                                 and clinic_reception.desk_campaign_service_out(c.code, s.id) is null$c1$, $m1$s.workspace_id = p_workspace and s.active and btrim(coalesce(s.department, '')) = any(c.department_names)
                                 and clinic_reception.desk_campaign_service_out(c.code, s.id) is null$m1$,
$c2$s.workspace_id = p_workspace and s.active and c.may_replace_offer and clinic_reception.service_is_offer(s.id)$c2$, $m2$s.workspace_id = p_workspace and s.active and btrim(coalesce(s.department, '')) = any(c.department_names) and c.may_replace_offer and clinic_reception.service_is_offer(s.id)$m2$])) x(fn, pairs)
  loop
    if to_regprocedure(r.fn) is null then raise exception 'مش موجودة: %', r.fn; end if;
    d := pg_get_functiondef(r.fn::regprocedure);
    insert into clinic_reception.snapshot_once_saved_defs(name, def) values (r.fn, d);
    for i in 1 .. array_length(r.pairs, 1) / 2 loop
      n := (length(d) - length(replace(d, r.pairs[2 * i - 1], ''))) / length(r.pairs[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, r.fn, n; end if;
      d := replace(d, r.pairs[2 * i - 1], r.pairs[2 * i]);
    end loop;
    execute d;
    update clinic_reception.snapshot_once_saved_defs set new_md5 = (select md5(prosrc) from pg_proc where oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;
-- <<< body <<<
select pg_temp.so_run('after');
create temp table so_res(n serial, chk text, ok boolean, detail text) on commit drop;
insert into so_res(chk, ok, detail) select '01 the whole snapshot identical, byte for byte', count(*) >= 2 and bool_and(a.body = b.body) and bool_or(a.body not like '{"refused"%'),
  count(*) || ' snapshots · roles ' || string_agg(distinct a.role, ', ') || ' · different ' || count(*) filter (where a.body <> b.body) || ' · refused ' || count(*) filter (where a.body like '{"refused"%')
  from so_out a join so_out b on b.step = 'after' and (b.role, b.d1, b.d2) = (a.role, a.d1, a.d2) where a.step = 'before';
insert into so_res(chk, ok, detail) select '01b INFO keys that differ (names only)', true, coalesce(string_agg(distinct k.key, ', '), 'none')
  from so_out a join so_out b on b.step = 'after' and (b.role, b.d1, b.d2) = (a.role, a.d1, a.d2) and a.body <> b.body
  cross join lateral jsonb_each(a.body::jsonb || b.body::jsonb) k where a.step = 'before' and (a.body::jsonb -> k.key) is distinct from (b.body::jsonb -> k.key);
insert into so_res(chk, ok, detail) select '02 the scopes in the snapshot = the full rule on every scope row', bool_and(coalesce(x.k, '{}'::jsonb) = coalesce(t.k, '{}'::jsonb)), count(*) || ' ranges'
  from (select distinct d1, (body::jsonb->'provider_service_scopes') - (select coalesce(array_agg(p.id::text), '{}') from clinic_reception.providers p where p.department = 'التمريض') k from so_out where step = 'after' and role = 'super_admin') x
  cross join lateral (select jsonb_object_agg(q.provider_id, q.codes) k from (select s.provider_id, jsonb_agg(s.service_code order by s.service_code) codes from clinic_reception.provider_service_scopes s
      join clinic_reception.providers p on p.id = s.provider_id and p.workspace_id = (select ws from so_ctx) and p.department <> 'التمريض' where clinic_reception.has_provider_service_scope(s.provider_id, s.service_code, x.d1) group by 1) q) t;
insert into so_res(chk, ok, detail) select '03 campaigns identical on 8 days', bool_and(a.r = b.r) and count(*) = 8, count(*) || ' days · with campaigns ' || count(*) filter (where a.r <> '[]')
  from so_camp a join so_camp b on b.step = 'after' and b.d = a.d where a.step = 'before';
insert into so_res(chk, ok, detail) select '04 grants and settings unchanged', bool_and((g.a, g.s, g.c, g.v) is not distinct from (coalesce(p.proacl::text, ''), p.prosecdef, p.proconfig::text, p.provolatile)), count(*) || ' functions' from so_acl g join pg_proc p on p.oid = g.oid;
insert into so_res(chk, ok, detail) select '05 INFO average time of one snapshot, without the sync', true, string_agg(step || ' ' || ms || ' ms', ' · ' order by step desc) from (select step, round(avg(ms)) ms from so_out where body not like '{"refused"%' group by step) q;
insert into so_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' rows' from so_res;
select n, chk, ok, detail from so_res order by n;
rollback;
