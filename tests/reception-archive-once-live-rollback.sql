-- Live dry-run for 20261214980000_reception_archive_check_once.sql (reception screen data, archive check once; owner 2026-12-14
-- «دوّر على الاستقبال» / «جهّز التصليح»). Run as postgres. Nothing is kept: the whole run ends in ROLLBACK, and every read runs inside its own
-- sub-block that is rolled back as soon as the read returns. Every read starts from the same data. The migration body is copied verbatim
-- between the markers (tests/reception-archive-once-sql.cjs checks it). Output: ONE table (step, ok, ms, detail): ms / md5 / counts only,
-- no patient data. Real accounts: the owner (bd5a528f…) and the first plain reception member of the live Sono workspace, each as their own JWT.
-- track_functions is on for this transaction only, to count the archive checks of each read.
-- Expected: every ok = true (last row «all checks»): same screen data before / after for both, and after the change each read checks archive
-- access once (has_archive_access calls = 1) instead of once per patient.
begin;
set local statement_timeout = '120s';
set local lock_timeout = '3s';
set local track_functions = 'all';
create temp table s3_res(n serial, step text, ok boolean, ms numeric, detail text) on commit drop;
create temp table s3_v(label text primary key, v jsonb, calls bigint) on commit drop;
create temp table s3_body(sql text) on commit drop;
grant all on s3_res, s3_v to public; grant usage on sequence s3_res_n_seq to public;
insert into s3_body values ($s3body$
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.speed3_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.bridge_snapshot(uuid,date,date)') is null then raise exception 'bridge_snapshot مش موجودة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.speed3_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.speed3_saved_defs enable row level security;
revoke all on clinic_reception.speed3_saved_defs from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure); n int;
  a text := 'from (select public.has_archive_access() or public.has_archive_review_access() ok) acc';
  b text := 'from (select public.has_archive_access() or public.has_archive_review_access() ok offset 0) acc';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل archive_check_once اتغيرت — لقيتها % مرة', n; end if;
  insert into clinic_reception.speed3_saved_defs(name, oid, def) values ('archive_check_once', 'clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure, d);
  execute replace(d, a, b);
end $$;
-- <<< body <<<
$s3body$);
create function pg_temp.s3_ws() returns uuid language sql as $f$
  select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1 $f$;
create function pg_temp.s3_archive_calls() returns bigint language sql as $f$
  select coalesce(sum(calls), 0) from pg_stat_xact_user_functions where schemaname = 'public' and funcname = 'has_archive_access' $f$;
-- One read inside a sub-block that is always rolled back. p_change: apply the migration body first. The read-time sync runs once first
-- (so the timed read is the ordinary next opening).
create function pg_temp.s3_call(p_who text, p_label text, p_change boolean) returns void language plpgsql as $f$
declare u uuid; ws uuid := pg_temp.s3_ws(); v jsonb; t0 timestamptz; ms numeric; c0 bigint; c1 bigint; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_who = 'owner' then select a.user_id into u from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  else select a.user_id into u from public.admins a
     where a.active and a.role = 'reception' and a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id
                        and e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
       and exists (select 1 from clinic_reception.members m where m.admin_id = a.id and m.workspace_id = ws)
     order by a.created_at limit 1;
  end if;
  if u is null then raise exception 'no % account to test with', p_who; end if;
  begin
    if p_change then execute (select sql from s3_body); end if;
    perform clinic_reception.sync_catalog_for_read(ws);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u::text, true);
    c0 := pg_temp.s3_archive_calls();
    t0 := clock_timestamp();
    perform set_config('role', 'authenticated', true);
    v := public.clinic_reception_snapshot(ws, d, d);
    ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
    perform set_config('role', 'postgres', true);
    c1 := pg_temp.s3_archive_calls();
    raise exception 's3_undo';
  exception when others then
    if sqlerrm <> 's3_undo' then raise; end if;
  end;
  insert into s3_res(step, ms, detail) values (p_label, ms, 'archive checks ' || (c1 - c0) || ', patients ' || coalesce(jsonb_array_length(v->'patients'), 0)
    || ', md5 ' || md5(v::text) || ', bytes ' || pg_column_size(v));
  insert into s3_v values (p_label, v, c1 - c0);
end $f$;
-- before: each read twice (the second is the control); after: the change applied inside each sub-block, then rolled back with it
select pg_temp.s3_call('reception', 'before: reception snapshot', false);
select pg_temp.s3_call('reception', 'before: reception snapshot (again)', false);
select pg_temp.s3_call('owner', 'before: owner snapshot', false);
select pg_temp.s3_call('owner', 'before: owner snapshot (again)', false);
select pg_temp.s3_call('reception', 'after: reception snapshot', true);
select pg_temp.s3_call('reception', 'after: reception snapshot (again)', true);
select pg_temp.s3_call('owner', 'after: owner snapshot', true);
select pg_temp.s3_call('owner', 'after: owner snapshot (again)', true);
-- The screen's lists come in the order the rows happen to be stored (no order asked), so ok when the same entries are there (every list
-- sorted); the detail names lists that differ only in order.
create function pg_temp.s3_canon(j jsonb) returns jsonb language plpgsql immutable as $f$
declare r jsonb;
begin
  if jsonb_typeof(j) = 'object' then
    select coalesce(jsonb_object_agg(k, pg_temp.s3_canon(v)), '{}') into r from jsonb_each(j) e(k, v); return r;
  elsif jsonb_typeof(j) = 'array' then
    select coalesce(jsonb_agg(c order by c::text), '[]') into r from (select pg_temp.s3_canon(e) c from jsonb_array_elements(j) e) s; return r;
  end if;
  return j;
end $f$;
insert into s3_res(step, ok, detail)
select 'same result: ' || x.b, pg_temp.s3_canon(va.v) = pg_temp.s3_canon(vb.v), case when va.v = vb.v then 'byte-identical' else concat_ws('; ',
         'order only: ' || (select string_agg(k, ', ' order by k) from jsonb_object_keys(va.v || vb.v) k
                             where va.v->k is distinct from vb.v->k and pg_temp.s3_canon(va.v->k) = pg_temp.s3_canon(vb.v->k)),
         'FAIL entries differ: ' || (select string_agg(k, ', ' order by k) from jsonb_object_keys(va.v || vb.v) k
                             where pg_temp.s3_canon(va.v->k) is distinct from pg_temp.s3_canon(vb.v->k))) end
  from (values (1, 'before: reception snapshot', 'before: reception snapshot (again)'), (2, 'before: owner snapshot', 'before: owner snapshot (again)'),
               (3, 'before: reception snapshot (again)', 'after: reception snapshot'), (4, 'before: reception snapshot (again)', 'after: reception snapshot (again)'),
               (5, 'before: owner snapshot (again)', 'after: owner snapshot'), (6, 'before: owner snapshot (again)', 'after: owner snapshot (again)')) x(o, a, b)
  join s3_v va on va.label = x.a join s3_v vb on vb.label = x.b order by x.o;
insert into s3_res(step, ok, detail)
select 'archive checked once per read after the change: ' || label, calls = 1, calls || ' calls' from s3_v where label like 'after:%' order by label;
insert into s3_res(step, ok, ms, detail)
select 'reception speed (avg of 2)', null, round(avg(ms) filter (where step like 'after: reception%'), 1),
       'before ' || round(avg(ms) filter (where step like 'before: reception%'), 1) || ' ms' from s3_res where step like '%: reception snapshot%';
insert into s3_res(step, ok, ms, detail)
select 'owner speed (avg of 2)', null, round(avg(ms) filter (where step like 'after: owner%'), 1),
       'before ' || round(avg(ms) filter (where step like 'before: owner%'), 1) || ' ms' from s3_res where step like '%: owner snapshot%';
insert into s3_res(step, ok, detail) select 'all checks', bool_and(ok), count(*) filter (where ok is false)::text || ' failed' from s3_res where ok is not null;
select step, ok, ms, detail from s3_res order by n;
rollback;
