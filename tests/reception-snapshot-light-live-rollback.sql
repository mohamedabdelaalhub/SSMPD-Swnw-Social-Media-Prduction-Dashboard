-- Live dry-run of 20261210970000_reception_snapshot_light — ONE transaction ending in ROLLBACK (nothing stays, no message is sent).
-- For up to 3 real viewers of the live Sono workspace (a plain reception member, the owner, a customer_service member if any), as
-- their own JWT (role authenticated): public.clinic_reception_snapshot(ws, today, today) BEFORE and AFTER the migration body, then:
--   keys: after = before + outbox_older; every key except services / outbox identical to before (as a set of rows — jsonb_agg without
--   ORDER BY may return rows in another order after the functions are replaced); a key that already differs between two snapshots
--   taken one after the other BEFORE the change is time-dependent (live counters, a limit with ties) and is reported, not failed —
--   04b lists for each such key which rows / fields changed; services: same ids, every column identical except pricing_evidence, whose «source» is
--   identical; outbox: after ⊆ before, every draft kept, |after| + outbox_older = |before|, and the «تحميل رسائل أقدم» pages
--   (public.clinic_reception_outbox_more) give back exactly the rest; plus bytes / ms before and after.
-- Output: one table (check / viewer / ok / detail) + «999 all checks». Ids / counts / bytes / ms only.
begin;
set local statement_timeout = '300s';
create temp table sl_res(n serial, chk text, viewer text, ok boolean, detail text) on commit drop;
create temp table sl_before(viewer text primary key, uid uuid, v jsonb, ms numeric, v2 jsonb) on commit drop;
-- comparison helpers (called only while the role is back to postgres)
create function pg_temp.clinic_reception_sl_same(a jsonb, b jsonb) returns boolean language sql immutable as $f$
  select case when jsonb_typeof(a) = 'array' and jsonb_typeof(b) = 'array'
    then jsonb_array_length(a) = jsonb_array_length(b)
         and not exists (select 1 from (select e, count(*) n from jsonb_array_elements(a) e group by e) x
                          full join (select e, count(*) n from jsonb_array_elements(b) e group by e) y on x.e = y.e
                          where x.n is distinct from y.n)
    else a is not distinct from b end $f$;
create function pg_temp.clinic_reception_sl_diff(a jsonb, b jsonb) returns text language sql immutable as $f$
  select case when jsonb_typeof(a) = 'array' and jsonb_typeof(b) = 'array' then
    'rows ' || jsonb_array_length(a) || '->' || jsonb_array_length(b)
    || '; only before ' || (select count(*) from jsonb_array_elements(a) x where not exists (select 1 from jsonb_array_elements(b) y where y->>'id' = x->>'id'))
    || '; only after ' || (select count(*) from jsonb_array_elements(b) y where not exists (select 1 from jsonb_array_elements(a) x where x->>'id' = y->>'id'))
    || '; same id other content ' || (select count(*) from jsonb_array_elements(a) x join jsonb_array_elements(b) y on y->>'id' = x->>'id' where x <> y)
    || '; fields ' || coalesce((select string_agg(distinct f.key, ',') from jsonb_array_elements(a) x join jsonb_array_elements(b) y on y->>'id' = x->>'id' and x <> y,
                                lateral jsonb_each(case when jsonb_typeof(x) = 'object' then x else '{}' end) f
                               where jsonb_typeof(y) = 'object' and y->f.key is distinct from f.value), '-')
    || '; same rows other order ' || (jsonb_array_length(a) = jsonb_array_length(b) and pg_temp.clinic_reception_sl_same(a, b))::text
  when jsonb_typeof(a) = 'object' and jsonb_typeof(b) = 'object' then
    'object keys differing: ' || coalesce((select string_agg(k, ',') from (select key k from jsonb_each(a) union select key from jsonb_each(b)) z where a->k is distinct from b->k), '-')
  else coalesce(jsonb_typeof(a), 'null') || ' ' || left(coalesce(a::text, ''), 60) || ' -> ' || coalesce(jsonb_typeof(b), 'null') || ' ' || left(coalesce(b::text, ''), 60) end $f$;
do $pre$
declare ws uuid; d date := (now() at time zone 'Africa/Cairo')::date; p record; v jsonb; v2 jsonb; t0 timestamptz; ms numeric; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  for p in
    (select 'reception' who, xr_a.id, xr_a.user_id from public.admins xr_a
      where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
        and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
        and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
      order by xr_a.created_at limit 1)
    union all
    (select 'owner', a.id, a.user_id from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.user_id is not null)
    union all
    (select 'customer_service', a.id, a.user_id from public.admins a
      where a.active and a.role = 'customer_service' and a.user_id is not null
        and exists (select 1 from clinic_reception.members m where m.admin_id = a.id and m.workspace_id = ws)
      order by a.created_at limit 1)
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    v := null; v2 := null; err := null; t0 := clock_timestamp();
    begin
      perform set_config('role', 'authenticated', true);
      v := public.clinic_reception_snapshot(ws, d, d);
      ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
      v2 := public.clinic_reception_snapshot(ws, d, d);   -- calibration: what differs between two calls with no change at all
      perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
    if err is null then insert into sl_before values (p.who, p.user_id, v, ms, v2);
    else insert into sl_res(chk, viewer, ok, detail) values ('00 before snapshot', p.who, false, err); end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

create table clinic_reception.snapshot_light_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.snapshot_light_saved_defs enable row level security;
revoke all on clinic_reception.snapshot_light_saved_defs from public, anon, authenticated;

-- a service row as the snapshot sends it: every column, pricing_evidence without its nested objects / arrays
create function clinic_reception.snapshot_light_service(p jsonb) returns jsonb
language sql immutable set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(p->'pricing_evidence') = 'object'
    then p || jsonb_build_object('pricing_evidence', coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(p->'pricing_evidence') k
                                                              where jsonb_typeof(k.value) not in ('object', 'array')), '{}'::jsonb))
    else p end
$$;
revoke all on function clinic_reception.snapshot_light_service(jsonb) from public, anon, authenticated;

-- which outbox rows the snapshot carries: every message about an appointment in the period, every message created from 14 days
-- before the period start, and every draft (still needs «اعتماد المسودة») whose appointment is not older than that. The rest —
-- history and drafts for appointments long past — is «older» (the «تحميل رسائل أقدم» pages; a paged draft keeps its button).
create function clinic_reception.outbox_in_snapshot(p_workspace uuid, p_status text, p_created timestamptz, p_appointment uuid, p_from date, p_to date)
returns boolean language sql stable set search_path = pg_catalog, public as $$
  select p_created >= ((coalesce(p_from, date '2000-01-01') - 14)::timestamp at time zone 'Africa/Cairo')
      or exists (select 1 from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace
                  and ((a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
                       or (p_status = 'draft' and a.starts_at >= ((coalesce(p_from, date '2000-01-01') - 14)::timestamp at time zone 'Africa/Cairo'))))
$$;
revoke all on function clinic_reception.outbox_in_snapshot(uuid, text, timestamptz, uuid, date, date) from public, anon, authenticated;

do $$
declare d text; n int;
  sa text := '''services'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.services x where workspace_id=p_workspace and active)';
  sb text := '''services'',(select coalesce(jsonb_agg(clinic_reception.snapshot_light_service(to_jsonb(x))),''[]'') from clinic_reception.services x where workspace_id=p_workspace and active)';
  oa text := '''outbox'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.outbox x where workspace_id=p_workspace),';
  ob text := '''outbox'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.outbox x where workspace_id=p_workspace and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),'
          || '''outbox_older'',(select count(*) from clinic_reception.outbox x where workspace_id=p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),';
begin
  d := pg_get_functiondef('clinic_reception.workspace_snapshot(uuid,date,date)'::regprocedure);
  n := (length(d) - length(replace(d, sa, ''))) / length(sa);
  if n <> 1 then raise exception 'workspace_snapshot services anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.snapshot_light_saved_defs values ('clinic_reception.workspace_snapshot(uuid,date,date)', d);
  execute replace(d, sa, sb);

  d := pg_get_functiondef('clinic_reception.controls_snapshot(uuid,date,date)'::regprocedure);
  n := (length(d) - length(replace(d, oa, ''))) / length(oa);
  if n <> 1 then raise exception 'controls_snapshot outbox anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.snapshot_light_saved_defs values ('clinic_reception.controls_snapshot(uuid,date,date)', d);
  execute replace(d, oa, ob);
end $$;

-- «تحميل رسائل أقدم»: the messages the snapshot left out (clinic_reception.outbox_in_snapshot false), newest first
create function public.clinic_reception_outbox_more(p_workspace uuid, p_from date, p_to date, p_offset integer default 0, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); lim int := least(greatest(coalesce(p_limit, 200), 1), 500);
  off int := greatest(coalesce(p_offset, 0), 0); total bigint; rows jsonb;
begin
  select count(*) into total from clinic_reception.outbox x
   where x.workspace_id = p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace, x.status, x.created_at, x.appointment_id, p_from, p_to);
  select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc, q.id), '[]'::jsonb) into rows from (
    select x.* from clinic_reception.outbox x
     where x.workspace_id = p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace, x.status, x.created_at, x.appointment_id, p_from, p_to)
     order by x.created_at desc, x.id offset off limit lim) q;
  return jsonb_build_object('rows', rows, 'total', total, 'remaining', greatest(total - off - jsonb_array_length(rows), 0));
end $$;
revoke all on function public.clinic_reception_outbox_more(uuid, date, date, integer, integer) from public, anon;
grant execute on function public.clinic_reception_outbox_more(uuid, date, date, integer, integer) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; d date := (now() at time zone 'Africa/Cairo')::date; b record; v jsonb; t0 timestamptz; ms numeric; err text;
  extra text[]; missing text[]; diffk text[]; volk text[]; bad int; nb int; na int; older int; drafts_lost int; paged jsonb := '[]'; pg jsonb; off int;
  pg_err text; rest_ok boolean;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  for b in select * from sl_before order by viewer loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', b.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', b.uid::text, true);
    v := null; err := null; paged := '[]'; pg_err := null; t0 := clock_timestamp();
    begin
      perform set_config('role', 'authenticated', true);
      v := public.clinic_reception_snapshot(ws, d, d);
      ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
      off := 0;
      loop
        pg := public.clinic_reception_outbox_more(ws, d, d, off, 500);
        paged := paged || coalesce(pg->'rows', '[]');
        off := off + jsonb_array_length(coalesce(pg->'rows', '[]'));
        exit when coalesce((pg->>'remaining')::int, 0) = 0 or jsonb_array_length(coalesce(pg->'rows', '[]')) = 0 or off > 20000;
      end loop;
      perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
    if err is not null then insert into sl_res(chk, viewer, ok, detail) values ('01 after snapshot + pages', b.viewer, false, err); continue; end if;
    insert into sl_res(chk, viewer, ok, detail) values ('02 size / time', b.viewer, octet_length(v::text) < octet_length(b.v::text),
      'bytes ' || octet_length(b.v::text) || ' -> ' || octet_length(v::text) || '; ms ' || b.ms || ' -> ' || ms);
    select array_agg(k) into extra from jsonb_object_keys(v) k where not b.v ? k;
    select array_agg(k) into missing from jsonb_object_keys(b.v) k where not v ? k;
    insert into sl_res(chk, viewer, ok, detail) values ('03 keys = before + outbox_older', b.viewer,
      coalesce(missing, '{}') = '{}' and coalesce(extra, '{}') <@ array['outbox_older'] and (not b.v ? 'outbox' or v ? 'outbox_older'),
      'missing ' || coalesce(array_to_string(missing, ','), '-') || '; extra ' || coalesce(array_to_string(extra, ','), '-'));
    -- 04: every other key the same set of rows as before; keys that differ already between two calls before the change are «volatile»
    select array_agg(k) into diffk from jsonb_object_keys(b.v) k
     where k not in ('services', 'outbox') and not pg_temp.clinic_reception_sl_same(v->k, b.v->k) and pg_temp.clinic_reception_sl_same(b.v2->k, b.v->k);
    select array_agg(k) into volk from jsonb_object_keys(b.v) k where k not in ('services', 'outbox') and not pg_temp.clinic_reception_sl_same(b.v2->k, b.v->k);
    insert into sl_res(chk, viewer, ok, detail) values ('04 every other key identical (as a set)', b.viewer, diffk is null,
      coalesce('changed: ' || array_to_string(diffk, ','), 'all identical') || '; volatile before the change: ' || coalesce(array_to_string(volk, ','), 'none'));
    -- 04b: for every key that differs before → after (volatile or not), what exactly differs (rows by id, fields) — info only
    insert into sl_res(chk, viewer, ok, detail)
    select '04b diff ' || k, b.viewer, true, pg_temp.clinic_reception_sl_diff(b.v->k, v->k) || ' | calib: ' || pg_temp.clinic_reception_sl_diff(b.v->k, b.v2->k)
      from jsonb_object_keys(b.v) k where k not in ('services', 'outbox') and not pg_temp.clinic_reception_sl_same(v->k, b.v->k);
    select count(*) into bad from jsonb_array_elements(coalesce(b.v->'services', '[]')) o
     where not exists (select 1 from jsonb_array_elements(coalesce(v->'services', '[]')) a
                        where a->>'id' = o->>'id' and (a - 'pricing_evidence') = (o - 'pricing_evidence')
                          and (a->'pricing_evidence'->'source') is not distinct from (o->'pricing_evidence'->'source'));
    insert into sl_res(chk, viewer, ok, detail) values ('05 services same rows/columns, «عرض» source same', b.viewer,
      bad = 0 and jsonb_array_length(coalesce(v->'services', '[]')) = jsonb_array_length(coalesce(b.v->'services', '[]')),
      'services ' || jsonb_array_length(coalesce(b.v->'services', '[]')) || ' -> ' || jsonb_array_length(coalesce(v->'services', '[]')) || '; mismatched ' || bad ||
      '; bytes ' || octet_length(coalesce(b.v->'services', '[]')::text) || ' -> ' || octet_length(coalesce(v->'services', '[]')::text));
    if b.v ? 'outbox' then
      nb := jsonb_array_length(b.v->'outbox'); na := jsonb_array_length(coalesce(v->'outbox', '[]')); older := coalesce((v->>'outbox_older')::int, -1);
      select count(*) into bad from jsonb_array_elements(coalesce(v->'outbox', '[]')) a where not b.v->'outbox' @> jsonb_build_array(a);
      select count(*) into drafts_lost from jsonb_array_elements(b.v->'outbox') o where o->>'status' = 'draft' and not coalesce(v->'outbox', '[]') @> jsonb_build_array(o);
      insert into sl_res(chk, viewer, ok, detail) values ('06 outbox subset + every draft + count', b.viewer,
        bad = 0 and drafts_lost = 0 and na + older = nb, 'outbox ' || nb || ' -> ' || na || ' + older ' || older || '; foreign ' || bad || '; drafts lost ' || drafts_lost);
      select coalesce(bool_and(x), true) and jsonb_array_length(paged) = older
             and (select count(*) from jsonb_array_elements(coalesce(v->'outbox', '[]') || paged)) = (select count(distinct e->>'id') from jsonb_array_elements(coalesce(v->'outbox', '[]') || paged) e)
        into rest_ok
        from (select b.v->'outbox' @> jsonb_build_array(p) x from jsonb_array_elements(paged) p) q;
      insert into sl_res(chk, viewer, ok, detail) values ('07 «تحميل رسائل أقدم» = exactly the rest', b.viewer, rest_ok,
        'paged ' || jsonb_array_length(paged) || ' (older ' || older || ')');
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into sl_res(chk, viewer, ok, detail) values ('08 viewers tested', '-', (select count(*) from sl_before) >= 2, (select string_agg(viewer, ',') from sl_before));
  insert into sl_res(chk, viewer, ok, detail)
  select '09 anon cannot call outbox_more', '-', not has_function_privilege('anon', 'public.clinic_reception_outbox_more(uuid,date,date,integer,integer)', 'execute'), '';
end $post$;
select chk, viewer, ok, detail from sl_res order by chk, viewer;
select '999 all checks' chk, bool_and(ok) ok, count(*) n from sl_res;
rollback;
