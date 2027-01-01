-- live dry-run of 20261229840000_nursing_my_use: everything is undone at the end. Invented people and an invented item; no real person is signed in and no live name or figure is printed.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.nursing_my_use()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.stores_ops(timestamptz, timestamptz, uuid[])') is null or to_regprocedure('clinic_reception.stores_services(timestamptz, timestamptz, uuid[])') is null
    then raise exception 'محتاج 20261227190000_head_nurse_stores الأول'; end if;
end $$;

create function public.nursing_my_use() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); today date := (now() at time zone 'Africa/Cairo')::date; br uuid[]; t1 timestamptz; t2 timestamptz;
begin
  if me is null or not (public.has_role('nursing') or public.has_role('head_nursing') or public.has_role('doctor_assistant') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي للتمريض' using errcode = '42501'; end if;
  br := public.branch_read_ids();
  t1 := (today - 1)::timestamp at time zone 'Africa/Cairo'; t2 := (today + 1)::timestamp at time zone 'Africa/Cairo';
  return (
    with ops as materialized (select o.*, (o.at at time zone 'Africa/Cairo')::date d from clinic_reception.stores_ops(t1, t2, br) o where o.actor = me and o.kind <> 'transfer'),
    sv as materialized (select s.*, (s.at at time zone 'Africa/Cairo')::date d from clinic_reception.stores_services(t1, t2, br) s where s.nurse = me)
    select jsonb_build_object('today', today, 'days', jsonb_agg(jsonb_build_object('day', x.d,
        'items', coalesce((select jsonb_agg(jsonb_build_object('item', z.item, 'unit', z.unit, 'used', z.used, 'wasted', z.wasted) order by z.item, z.unit)
          from (select o.item, o.unit, coalesce(sum(o.quantity) filter (where o.kind = 'issue'), 0) - coalesce(sum(o.quantity) filter (where o.kind = 'back'), 0) used,
                       coalesce(sum(o.quantity) filter (where o.kind in ('waste', 'expired')), 0) wasted from ops o where o.d = x.d group by o.item, o.unit) z), '[]'),
        'moves', coalesce((select jsonb_agg(jsonb_build_object('at', o.at, 'kind', o.kind, 'item', o.item, 'unit', o.unit, 'quantity', o.quantity, 'store', o.store) order by o.at desc, o.item) from ops o where o.d = x.d), '[]'),
        'services', (select count(*) from sv s where s.d = x.d),
        'missing', coalesce((select jsonb_agg(jsonb_build_object('service', s.name, 'file_no', s.file_no, 'at', s.at) order by s.at) from sv s where s.d = x.d and not s.recorded), '[]')) order by x.d desc))
      from (values (today), (today - 1)) x(d));
end $$;
revoke all on function public.nursing_my_use() from public, anon;
grant execute on function public.nursing_my_use() to authenticated;
-- <<< body <<<

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text) on commit drop;
insert into _w(k, role) values ('nurse', 'nursing'), ('nurse2', 'nursing'), ('head', 'head_nursing'), ('desk', 'reception'), ('accountant', 'accountant'), ('off', 'nursing');
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$
declare x uuid;
begin
  select u into x from _w where k = p_k;
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true);
end $$;
create function pg_temp.call(p_k text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.act(p_k);
  begin v := public.nursing_my_use(); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;

do $t$
declare d date := (now() at time zone 'Africa/Cairo')::date; t0 timestamptz := d::timestamp at time zone 'Africa/Cairo'; v jsonb; r record; it uuid; loc uuid; l uuid; n0 bigint;
begin
  if exists (select 1 from pg_constraint where conrelid = 'public.admins'::regclass and confrelid = to_regclass('auth.users')) then   -- live only: an account needs its sign-in row
    execute 'insert into auth.users(id, aud, role, email, created_at, updated_at) select u, ''authenticated'', ''authenticated'', k || ''-'' || left(a::text, 8) || ''@invalid.test'', now(), now() from _w';
  end if;
  insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k, k || '-' || left(a::text, 8) || '@invalid.test', role, k <> 'off' from _w;
  for r in select k from _w where k in ('nurse', 'head') loop insert into _r select 1, not (pg_temp.call(r.k) ? 'error'), 'opens: ' || r.k || coalesce(' ' || (pg_temp.call(r.k)->>'error'), ''); end loop;
  for r in select k from _w where k in ('desk', 'accountant', 'off') loop insert into _r select 2, pg_temp.call(r.k)->>'state' = '42501', 'refused: ' || r.k; end loop;
  v := pg_temp.call('nurse');
  insert into _r select 3, (v->>'today')::date = d and jsonb_array_length(v->'days') = 2 and (v#>>'{days,0,day}')::date = d and (v#>>'{days,1,day}')::date = d - 1 and v#>'{days,0,moves}' = '[]' and v#>'{days,1,moves}' = '[]', 'today then yesterday; a new nurse has nothing';

  select i.id into loc from public.inventory_locations i where i.active and i.branch_id is null order by i.id limit 1;
  if loc is null then select i.id into loc from public.inventory_locations i where i.active order by i.id limit 1; end if;
  perform pg_temp.act('head');
  insert into public.inventory_items(name, category, base_unit, created_by) values ('صنف تجربة rollback', 'مستلزمات', 'قطعة', pg_temp.w('head')) returning id into it;
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (it, 'RB-1', d + 300, 50, 0, pg_temp.w('head')) returning id into l;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, note, created_by, occurred_at) values
    (it, loc, l, 'opening_balance', 50, 0, 'تجربة (rollback)', pg_temp.w('head'), t0 - interval '3 days'),
    (it, loc, l, 'issue', -5, 0, 'تجربة', pg_temp.w('nurse'), t0), (it, loc, l, 'return', 2, 0, 'تجربة', pg_temp.w('nurse'), t0 + interval '1 second'), (it, loc, l, 'waste', -1, 0, 'تجربة', pg_temp.w('nurse'), t0 + interval '2 seconds'),
    (it, loc, l, 'issue', -7, 0, 'تجربة', pg_temp.w('nurse'), t0 - interval '1 second'), (it, loc, l, 'issue', -9, 0, 'تجربة', pg_temp.w('nurse'), t0 - interval '1 day 1 second'),
    (it, loc, l, 'issue', -4, 0, 'تجربة', pg_temp.w('nurse2'), t0);
  select count(*) into n0 from public.inventory_movements;
  v := pg_temp.call('nurse');
  insert into _r values (4, v#>'{days,0,items}' = '[{"item":"صنف تجربة rollback","unit":"قطعة","used":3,"wasted":1}]' and jsonb_array_length(v#>'{days,0,moves}') = 3, 'today from midnight: 5 used less 2 returned, 1 wasted'),
    (5, v#>'{days,1,items}' = '[{"item":"صنف تجربة rollback","unit":"قطعة","used":7,"wasted":0}]', 'a second before midnight is yesterday, and two days ago is out');
  v := pg_temp.call('nurse2');
  insert into _r values (6, (v#>>'{days,0,items,0,used}')::numeric = 4 and jsonb_array_length(v#>'{days,0,moves}') = 1 and v#>'{days,1,moves}' = '[]', 'the other nurse sees only what she recorded');
  insert into _r values (7, pg_temp.call('head')#>'{days,0,moves}' = '[]', 'the head nurse too reads her own rows here');
  insert into _r values (8, v::text !~* '"[a-z_]*(cost|price|amount|value|profit)[a-z_]*":', 'no money key');
  insert into _r select 9, count(*) = n0, 'reading writes nothing' from public.inventory_movements;
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 10, not has_function_privilege('anon', 'public.nursing_my_use()', 'execute') and has_function_privilege('authenticated', 'public.nursing_my_use()', 'execute'), 'signed-in people only';

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.nursing_my_use()') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.nursing_my_use();
-- <<< rollback <<<
insert into _r select 11, to_regprocedure('public.nursing_my_use()') is null and to_regprocedure('public.nursing_stores(text, jsonb)') is not null, 'the way back takes this function only';
select n, what as "check", ok, '' as detail from _r order by n;
rollback;
