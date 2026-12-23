-- Live dry-run of 20261223260000_snapshot_scopes_campaigns_once — ONE transaction ending in ROLLBACK. It takes NO lock on the workspace row: inside this
-- transaction only, the read-time sync is replaced by an empty function, for the «before» and the «after» alike (rolled back with the rest).
-- Second version (the run of 2026-12-23 21:28Z took 142 s and stopped on two wrong comparisons):
--   01 rows are compared, whatever their order: several lists have no ORDER BY. Every row and every value must still be the same.
--   02 the doctors' scopes are compared where the rule is applied (snapshot_before_closures). In the final snapshot two later layers add codes on
--      purpose (every service of a doctor's extra departments, 20261121170000; the ER services of nursing, 20261203010000), so it never equals the rule.
-- Prints counts and times only — no names, no codes. Run it when reception is quiet. Expected well under a minute: 4 snapshots; 02c stops at 20 s.
begin;
set transaction isolation level repeatable read;
set local lock_timeout = '3s';
set local statement_timeout = '45s';
create temp table so_ctx on commit drop as select w.id ws, clinic_reception.today() d from clinic_reception.workspaces w where w.mode = 'live'
  order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc limit 1;
create temp table so_who on commit drop as select distinct on (a.role) a.role, a.id admin_id, a.user_id from public.admins a, so_ctx c
  where a.active and a.user_id is not null and a.role in ('reception', 'super_admin')
    and (a.role <> 'reception' or exists (select 1 from clinic_reception.members m where m.workspace_id = c.ws and m.admin_id = a.id)) order by a.role, a.id;
create temp table so_out(step text, role text, body jsonb, ms numeric) on commit drop;
create temp table so_camp(step text, d date, r text) on commit drop;
create temp table so_scope(step text, d date, r jsonb, ms numeric) on commit drop;
create temp table so_acl on commit drop as select p.oid, coalesce(p.proacl::text, '') a, p.prosecdef s, p.proconfig::text c, p.provolatile v from pg_proc p
  where p.oid in ('clinic_reception.snapshot_before_closures(uuid,date,date)'::regprocedure, 'clinic_reception.desk_campaigns_for(uuid,date)'::regprocedure);
create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $x$ begin return; end $x$;
create function pg_temp.so_run(p_step text) returns void language plpgsql as $f$
declare w record; c record; j jsonb; t0 timestamptz; src text; i int; g date; mark constant text := $k$return result||jsonb_build_object('provider_service_scopes'$k$;
begin
  select * into c from so_ctx;
  for w in select * from so_who order by role loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.admin_id::text, true);
    t0 := clock_timestamp();
    begin j := public.clinic_reception_snapshot(c.ws, c.d, c.d); exception when others then j := jsonb_build_object('refused', sqlerrm); end;
    insert into so_out values (p_step, w.role, j, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  -- the scope part alone: the live function's own text, from its last «return»
  select prosrc into src from pg_proc where oid = 'clinic_reception.snapshot_before_closures(uuid,date,date)'::regprocedure;
  i := position(mark in src); if i = 0 or position(mark in substr(src, i + 1)) > 0 then raise exception 'سطر نطاق الأطباء مش موجود مرة واحدة'; end if;
  execute format('create or replace function pg_temp.so_scopes(p_workspace uuid, p_from date, p_to date) returns jsonb language plpgsql stable set search_path = pg_catalog, public as %L',
    'declare result jsonb := ''{}''; begin ' || substr(src, i));
  foreach g in array array[c.d, c.d - 6, date '2027-01-16'] loop
    t0 := clock_timestamp(); execute 'select pg_temp.so_scopes($1, $2, $2)->''provider_service_scopes''' into j using c.ws, g;
    insert into so_scope values (p_step, g, j, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  insert into so_camp select p_step, x, clinic_reception.desk_campaigns_for(c.ws, x)::text from unnest(array[c.d, c.d + 10, date '2027-01-15', date '2027-01-16']) x;
end $f$;
-- a list without its order: same rows, same values, same number of times
create function pg_temp.so_norm(j jsonb) returns jsonb language sql immutable as $f$
  select case when jsonb_typeof(j) = 'array' then (select jsonb_agg(e order by e::text) from jsonb_array_elements(j) e) else j end $f$;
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
create temp table so_keys on commit drop as select a.role, k.key, (a.body->k.key) is not distinct from (b.body->k.key) same_text, pg_temp.so_norm(a.body->k.key) is not distinct from pg_temp.so_norm(b.body->k.key) same_rows,
    (a.body ? k.key) and (b.body ? k.key) both_have from so_out a join so_out b on b.step = 'after' and b.role = a.role cross join lateral (select jsonb_object_keys(a.body) key union select jsonb_object_keys(b.body)) k where a.step = 'before';
insert into so_res(chk, ok, detail) select '01 the whole snapshot: every key has the same rows and values', bool_and(same_rows and both_have) and not exists (select 1 from so_out where body ? 'refused') and count(distinct role) = 2,
  count(distinct role) || ' roles · ' || count(*) || ' keys · different ' || count(*) filter (where not (same_rows and both_have)) || coalesce(' (' || string_agg(distinct key, ', ') filter (where not (same_rows and both_have)) || ')', '') from so_keys;
insert into so_res(chk, ok, detail) select '01b INFO keys with the same rows in another order', true, coalesce(string_agg(distinct key, ', ') filter (where same_rows and not same_text), 'none') from so_keys;
insert into so_res(chk, ok, detail) select '02 the doctors'' scopes before = after, 3 days', bool_and(a.r is not distinct from b.r) and count(*) = 3, string_agg(a.d || ': ' || (select count(*) from jsonb_each(a.r) x, jsonb_array_elements(x.value)) || ' allowed', ' · ' order by a.d)
    || ' · ' || round(sum(a.ms)) || ' ms → ' || round(sum(b.ms)) || ' ms' from so_scope a join so_scope b on b.step = 'after' and b.d = a.d where a.step = 'before';
-- the full rule, row by row, for today: every difference is counted by the part of the rule that allows it
do $do$
declare r record; c record; t0 timestamptz := clock_timestamp(); a jsonb; n int := 0; total int; yes boolean; miss jsonb := '{}'; extra jsonb := '{}'; k text;
begin
  select * into c from so_ctx; select x.r into a from so_scope x where step = 'after' and x.d = c.d;
  select count(*) into total from clinic_reception.provider_service_scopes s join clinic_reception.providers p on p.id = s.provider_id and p.workspace_id = c.ws;
  for r in select s.provider_id, s.service_code, p.active, p.department, p.doctor_key from clinic_reception.provider_service_scopes s join clinic_reception.providers p on p.id = s.provider_id and p.workspace_id = c.ws order by md5(s.provider_id::text || s.service_code) loop
    exit when clock_timestamp() - t0 > interval '20 seconds';
    n := n + 1; yes := coalesce(clinic_reception.has_provider_service_scope(r.provider_id, r.service_code, c.d), false);
    if yes is distinct from coalesce((a->(r.provider_id::text)) ? r.service_code, false) then
      select case when not r.active then 'inactive doctor' when v.code is null then 'no service row' when v.placeholder then 'placeholder' when v.active and clinic_reception.is_basic_service(v.department, v.name) then 'basic service'
          when v.department = any(clinic_reception.provider_restricted_departments(r.provider_id)) then 'restricted' when v.department = r.department then 'own department'
          when exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = r.provider_id and pd.department = v.department) then 'extra department'
          when r.doctor_key is null then 'unit without a doctor' when clinic_reception.has_provider_service_scope_contract(r.provider_id, r.service_code, c.d) then 'contract' else 'other' end
        into k from (select 1) o left join lateral (select s.code, s.placeholder, s.active, s.department, s.name from clinic_reception.services s where s.workspace_id = c.ws and s.code = r.service_code order by s.active desc, s.version desc limit 1) v on true;
      if yes then miss := miss || jsonb_build_object(k, coalesce((miss->>k)::int, 0) + 1); else extra := extra || jsonb_build_object(k, coalesce((extra->>k)::int, 0) + 1); end if;
    end if;
  end loop;
  insert into so_res(chk, ok, detail) values ('02b the scopes = the full rule on every row checked, today', miss = '{}' and extra = '{}' and n > 0, 'missing ' || miss::text || ' · extra ' || extra::text);
  insert into so_res(chk, ok, detail) values ('02c INFO rows checked by 02b' , true, n || ' of ' || total || case when n < total then ' (stopped at 20 s; random order)' else '' end || ' · ' || round(extract(epoch from clock_timestamp() - t0)::numeric, 1) || ' s');
end $do$;
insert into so_res(chk, ok, detail) select '03 campaigns identical on 4 days', bool_and(a.r = b.r) and count(*) = 4, count(*) || ' days · with campaigns ' || count(*) filter (where a.r <> '[]')
  from so_camp a join so_camp b on b.step = 'after' and b.d = a.d where a.step = 'before';
insert into so_res(chk, ok, detail) select '04 grants and settings unchanged', bool_and((g.a, g.s, g.c, g.v) is not distinct from (coalesce(p.proacl::text, ''), p.prosecdef, p.proconfig::text, p.provolatile)), count(*) || ' functions' from so_acl g join pg_proc p on p.oid = g.oid;
insert into so_res(chk, ok, detail) select '05 INFO average time of one snapshot, without the sync · the whole run', true, (select string_agg(step || ' ' || ms || ' ms', ' · ' order by step desc) from (select step, round(avg(ms)) ms from so_out group by step) q) || ' · run ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s';
insert into so_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' rows' from so_res;
select n, chk, ok, detail from so_res order by n;
rollback;
