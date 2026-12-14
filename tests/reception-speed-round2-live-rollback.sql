-- Live dry-run for 20261214970000_reception_speed_round2.sql (reception screen data, second speed-up; owner 2026-12-14 «دوّر عليه» / «جهّزه»).
-- Run as postgres. Nothing is kept: the whole run ends in ROLLBACK, and every read runs inside its own sub-block that is rolled back as soon
-- as the read returns, so a lock taken by a read (the reception workspace row, the mirrored rows, the three changed functions while the
-- change is in place) is let go right after that read. Every read starts from the same data. The migration body is copied verbatim between
-- the markers (tests/reception-speed-round2-sql.cjs checks it). Output: ONE table (step, ok, ms, detail): ms / md5 / counts only, no patient
-- data. Real accounts: the owner (bd5a528f…) and the first plain reception member of the live Sono workspace, each as their own JWT.
-- Expected: every ok = true (last row «all checks»): both screens hold the same entries before / after, the mirror leaves every row exactly as
-- before, and a second mirror run after the change writes nothing.
begin;
set local statement_timeout = '120s';
set local lock_timeout = '3s';
create temp table s2_res(n serial, step text, ok boolean, ms numeric, detail text) on commit drop;
create temp table s2_v(label text primary key, v jsonb) on commit drop;
create temp table s2_body(sql text) on commit drop;
grant all on s2_res, s2_v to public; grant usage on sequence s2_res_n_seq to public;
insert into s2_body values ($s2body$
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.speed2_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.bridge_snapshot(uuid,date,date)') is null or to_regprocedure('clinic_reception.snapshot_before_closures(uuid,date,date)') is null
     or to_regprocedure('clinic_reception.sync_native_links(uuid)') is null or to_regprocedure('clinic_reception.has_provider_service_scope(uuid,text,date)') is null
     or to_regprocedure('clinic_reception.provider_restricted_departments(uuid)') is null or to_regprocedure('clinic_reception.is_basic_service(text,text)') is null
    then raise exception 'دوال الاستقبال ناقصة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.speed2_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.speed2_saved_defs enable row level security;
revoke all on clinic_reception.speed2_saved_defs from public, anon, authenticated;

create function pg_temp.speed2_patch(p_name text, p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn); n int; i int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(d) - length(replace(d, p_pairs[2 * i - 1], ''))) / length(p_pairs[2 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % رقم % في % اتغيرت — لقيتها % مرة', p_name, i, p_fn, n; end if;
  end loop;
  insert into clinic_reception.speed2_saved_defs(name, oid, def) values (p_name, p_fn, d);
  for i in 1 .. array_length(p_pairs, 1) / 2 loop d := replace(d, p_pairs[2 * i - 1], p_pairs[2 * i]); end loop;
  execute d;
end $f$;

-- 1. patients' archive link
select pg_temp.speed2_patch('patients_archive_link', 'clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure, array[
  $a$v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(x||jsonb_build_object('archive_patient_id',case when public.has_archive_access() or public.has_archive_review_access() then (select p.patient_id from clinic_reception.patients p where p.id=(x->>'id')::uuid and p.workspace_id=p_workspace) end)),'[]') from jsonb_array_elements(v->'patients') x),$a$,
  $b$v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(e.x||jsonb_build_object('archive_patient_id',case when acc.ok then p.patient_id end) order by e.n),'[]') from (select public.has_archive_access() or public.has_archive_review_access() ok) acc cross join jsonb_array_elements(v->'patients') with ordinality e(x,n) left join clinic_reception.patients p on p.id=case when acc.ok then (e.x->>'id')::uuid end and p.workspace_id=p_workspace),$b$]);

-- 2. doctors' allowed services: the scope rule's own first checks before the full rule (clinic_reception.provider_serves_code_before_er_nursing:
--    an inactive doctor or an empty code is never allowed; a basic service is; in a restricted department the scope row itself allows it; else the
--    doctor's own or extra department does; a unit with no doctor key is allowed by its scope rows) — every other row runs the full rule as before
select pg_temp.speed2_patch('provider_scopes', 'clinic_reception.snapshot_before_closures(uuid,date,date)'::regprocedure, array[
  E'   join clinic_reception.providers p on p.id=scope.provider_id and p.workspace_id=p_workspace\n   where clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)\n',
  E'   join clinic_reception.providers p on p.id=scope.provider_id and p.workspace_id=p_workspace\n'
  || E'   left join lateral (select s.department,s.name,s.active from clinic_reception.services s where s.workspace_id=p.workspace_id and s.code=scope.service_code order by s.active desc,s.version desc limit 1) sv on true\n'
  || E'   where (p.active and nullif(btrim(coalesce(scope.service_code,\'\')),\'\') is not null and (\n'
  || E'     (sv.department is not null and (p.department=sv.department\n'
  || E'        or (sv.active and clinic_reception.is_basic_service(sv.department,sv.name))\n'
  || E'        or sv.department=any(clinic_reception.provider_restricted_departments(scope.provider_id))\n'
  || E'        or exists(select 1 from clinic_reception.provider_departments pd where pd.provider_id=scope.provider_id and pd.department=sv.department)))\n'
  || E'     or p.doctor_key is null))\n'
  || E'     or clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)\n']);

-- 3. mirror: write only what differs; each shift's cash once
select pg_temp.speed2_patch('native_mirror', 'clinic_reception.sync_native_links(uuid)'::regprocedure, array[
  $a$ update clinic_reception.patients r set file_no=p.patient_code,name=p.full_name,phone=coalesce(p.phone,''),gender=p.gender from public.patients p where r.workspace_id=p_workspace and r.patient_id=p.id;$a$,
  $b$ update clinic_reception.patients r set file_no=p.patient_code,name=p.full_name,phone=coalesce(p.phone,''),gender=p.gender from public.patients p where r.workspace_id=p_workspace and r.patient_id=p.id
  and (r.file_no,r.name,r.phone,r.gender) is distinct from (p.patient_code,p.full_name,case when nullif(btrim(coalesce(p.phone,'')),'') is null and nullif(btrim(coalesce(r.phone,'')),'') is not null then r.phone else coalesce(p.phone,'') end,p.gender);$b$,
  $a$ update clinic_reception.items r set name=i.name,unit=i.base_unit,markup=i.markup_percent,track_expiry=i.track_lots from public.inventory_items i where r.workspace_id=p_workspace and r.inventory_item_id=i.id;$a$,
  $b$ update clinic_reception.items r set name=i.name,unit=i.base_unit,markup=i.markup_percent,track_expiry=i.track_lots from public.inventory_items i where r.workspace_id=p_workspace and r.inventory_item_id=i.id
  and ((r.name,r.unit,r.markup,r.track_expiry) is distinct from (i.name,i.base_unit,i.markup_percent,i.track_lots)
       or (i.pricing_kind='fixed' and i.fixed_sale_price is not null and r.sale_price is distinct from i.fixed_sale_price));$b$,
  $a$ update clinic_reception.registers mapped set name=r.name,direction=r.operation_mode from clinic_finance.registers r where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id;$a$,
  $b$ update clinic_reception.registers mapped set name=r.name,direction=r.operation_mode from clinic_finance.registers r where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id
  and (mapped.name,mapped.direction) is distinct from (r.name,r.operation_mode);$b$,
  E' expected=clinic_finance.shift_cash(f.id),\n difference=f.counted-clinic_finance.shift_cash(f.id)\n from clinic_finance.shifts f where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id;',
  E' expected=c.cash,\n difference=f.counted-c.cash\n from clinic_finance.shifts f cross join lateral (select clinic_finance.shift_cash(f.id) cash offset 0) c where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id\n'
  || E'  and (mapped.status,mapped.closed_at,mapped.counted,mapped.reviewed_by,mapped.review_note,mapped.expected,mapped.difference)\n'
  || E'      is distinct from (f.status,f.closed_at,f.counted,f.reviewed_by,f.review_note,c.cash,f.counted-c.cash);']);
-- <<< body <<<
$s2body$);
-- The mirrored rows of the workspace, as one md5 (the inventory items' updated_at only as set / not set: the price mirror stamps now()).
create function pg_temp.s2_state(ws uuid) returns text language sql as $f$
  select md5(string_agg(t, '|' order by t)) from (
    select 'p' || to_jsonb(x)::text t from clinic_reception.patients x where x.workspace_id = ws
    union all select 'i' || to_jsonb(x)::text from clinic_reception.items x where x.workspace_id = ws
    union all select 'r' || to_jsonb(x)::text from clinic_reception.registers x where x.workspace_id = ws
    union all select 's' || to_jsonb(x)::text from clinic_reception.shifts x where x.workspace_id = ws
    union all select 'l' || to_jsonb(x)::text from clinic_reception.locations x where x.workspace_id = ws
    union all select 'u' || to_jsonb(x)::text from clinic_reception.suppliers x where x.workspace_id = ws
    union all select 'v' || (to_jsonb(x) - 'updated_at')::text || (to_jsonb(x)->>'updated_at' is not null)::text from public.inventory_items x) z $f$;
-- where each mirrored row is stored now (a row that is written moves)
create function pg_temp.s2_places(ws uuid) returns text language sql as $f$
  select md5(string_agg(t, '|' order by t)) from (
    select 'p' || id || ctid t from clinic_reception.patients where workspace_id = ws union all select 'i' || id || ctid from clinic_reception.items where workspace_id = ws
    union all select 'r' || id || ctid from clinic_reception.registers where workspace_id = ws union all select 's' || id || ctid from clinic_reception.shifts where workspace_id = ws) z $f$;
create function pg_temp.s2_ws() returns uuid language sql as $f$
  select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1 $f$;
-- One read inside a sub-block that is always rolled back. p_change: apply the migration body first. p_warm: run the read-time sync once
-- before the timed read (so the timed read is the ordinary next opening).
create function pg_temp.s2_call(p_who text, p_label text, p_change boolean default false, p_warm boolean default false) returns void language plpgsql as $f$
declare u uuid; ws uuid := pg_temp.s2_ws(); v jsonb; t0 timestamptz; ms numeric; d date := (now() at time zone 'Africa/Cairo')::date;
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
    if p_change then execute (select sql from s2_body); end if;
    if p_warm then perform clinic_reception.sync_catalog_for_read(ws); end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u::text, true);
    t0 := clock_timestamp();
    perform set_config('role', 'authenticated', true);
    v := public.clinic_reception_snapshot(ws, d, d);
    ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
    perform set_config('role', 'postgres', true);
    raise exception 's2_undo';
  exception when others then
    if sqlerrm <> 's2_undo' then raise; end if;
  end;
  insert into s2_res(step, ms, detail) values (p_label, ms, 'md5 ' || md5(v::text) || ', bytes ' || pg_column_size(v));
  insert into s2_v values (p_label, v);
end $f$;
-- The mirror alone (as postgres): run it, time it, the rows' md5; then run it again and say whether it moved any row.
create function pg_temp.s2_mirror(p_label text, p_change boolean) returns void language plpgsql as $f$
declare ws uuid := pg_temp.s2_ws(); t0 timestamptz; ms1 numeric; ms2 numeric; st text; p1 text; p2 text;
begin
  begin
    if p_change then execute (select sql from s2_body); end if;
    t0 := clock_timestamp(); perform clinic_reception.sync_native_links(ws); ms1 := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
    st := pg_temp.s2_state(ws); p1 := pg_temp.s2_places(ws);
    t0 := clock_timestamp(); perform clinic_reception.sync_native_links(ws); ms2 := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
    p2 := pg_temp.s2_places(ws);
    raise exception 's2_undo';
  exception when others then
    if sqlerrm <> 's2_undo' then raise; end if;
  end;
  insert into s2_res(step, ms, detail) values (p_label, ms1, 'rows md5 ' || st || '; second run ' || ms2 || ' ms, ' || case when p1 = p2 then 'wrote nothing' else 'rewrote rows' end);
  insert into s2_v values (p_label, jsonb_build_object('state', st, 'wrote_again', p1 <> p2));
end $f$;
-- before: each read twice (the second is the control)
select pg_temp.s2_mirror('before: mirror', false);
select pg_temp.s2_call('reception', 'before: reception snapshot', false, true);
select pg_temp.s2_call('reception', 'before: reception snapshot (again)', false, true);
select pg_temp.s2_call('owner', 'before: owner snapshot', false, true);
select pg_temp.s2_call('owner', 'before: owner snapshot (again)', false, true);
-- after: the change applied inside each sub-block, then rolled back with it
select pg_temp.s2_mirror('after: mirror', true);
select pg_temp.s2_call('reception', 'after: reception snapshot', true, true);
select pg_temp.s2_call('reception', 'after: reception snapshot (again)', true, true);
select pg_temp.s2_call('owner', 'after: owner snapshot', true, true);
-- The screen's lists come in the order the rows happen to be stored (no order asked), and every read's mirror moves rows, so two reads of
-- the unchanged code already list some entries in another order (first live run: before vs before (again) differed in items / patients /
-- shifts, same bytes). So: ok when the same entries are there (every list sorted); the detail names lists that differ only in order.
create function pg_temp.s2_canon(j jsonb) returns jsonb language plpgsql immutable as $f$
declare r jsonb;
begin
  if jsonb_typeof(j) = 'object' then
    select coalesce(jsonb_object_agg(k, pg_temp.s2_canon(v)), '{}') into r from jsonb_each(j) e(k, v); return r;
  elsif jsonb_typeof(j) = 'array' then
    select coalesce(jsonb_agg(c order by c::text), '[]') into r from (select pg_temp.s2_canon(e) c from jsonb_array_elements(j) e) s; return r;
  end if;
  return j;
end $f$;
insert into s2_res(step, ok, detail)
select 'same result: ' || x.b, pg_temp.s2_canon(va.v) = pg_temp.s2_canon(vb.v), case when va.v = vb.v then 'byte-identical' else concat_ws('; ',
         'order only: ' || (select string_agg(k, ', ' order by k) from jsonb_object_keys(va.v || vb.v) k
                             where va.v->k is distinct from vb.v->k and pg_temp.s2_canon(va.v->k) = pg_temp.s2_canon(vb.v->k)),
         'FAIL entries differ: ' || (select string_agg(k, ', ' order by k) from jsonb_object_keys(va.v || vb.v) k
                             where pg_temp.s2_canon(va.v->k) is distinct from pg_temp.s2_canon(vb.v->k))) end
  from (values (1, 'before: reception snapshot', 'before: reception snapshot (again)'), (2, 'before: owner snapshot', 'before: owner snapshot (again)'),
               (3, 'before: reception snapshot (again)', 'after: reception snapshot'), (4, 'before: reception snapshot (again)', 'after: reception snapshot (again)'),
               (5, 'before: owner snapshot (again)', 'after: owner snapshot')) x(o, a, b)
  join s2_v va on va.label = x.a join s2_v vb on vb.label = x.b order by x.o;
insert into s2_res(step, ok, detail)
select 'mirror: rows end exactly as before', a.v->'state' = b.v->'state', case when a.v->'state' = b.v->'state' then 'identical' else 'FAIL rows differ' end
  from s2_v a, s2_v b where a.label = 'before: mirror' and b.label = 'after: mirror';
insert into s2_res(step, ok, detail)
select 'mirror: second run after the change writes nothing', not (v->>'wrote_again')::boolean, v->>'wrote_again' from s2_v where label = 'after: mirror';
insert into s2_res(step, ok, detail) select 'all checks', bool_and(ok), count(*) filter (where ok is false)::text || ' failed' from s2_res where ok is not null;
select step, ok, ms, detail from s2_res order by n;
rollback;
