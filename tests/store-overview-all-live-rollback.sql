-- live dry-run of 20261228150000_store_overview_all: everything is undone at the end. Invented people only; no real person is signed in.
-- It compares, store by store, the new row with today's snapshot of the same store for the same invented person, and says only right or wrong and how long a read took: never a name or a live figure.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_stores_overview()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_location_can(uuid,text)') is null or to_regprocedure('clinic_reception.can_see_cost()') is null
     or to_regprocedure('public.inventory_workspace_snapshot(uuid)') is null then raise exception 'مكونات المخزون مش موجودة'; end if;
end $$;

create function public.inventory_stores_overview() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); see boolean; today date := (now() at time zone 'Africa/Cairo')::date; stores jsonb; near jsonb; pending bigint; active_items bigint;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not exists (select 1 from public.inventory_locations l where public.inventory_location_can(l.id, 'view')) then
    raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using errcode = '42501'; end if;
  see := clinic_reception.can_see_cost();

  with loc as materialized (
    select l.id, l.name, l.kind, b.name branch_name, public.inventory_location_can(l.id, 'manage') manage
      from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id
     where l.active and public.inventory_location_can(l.id, 'view')),
  bal as materialized (   -- the same balance and the same average cost as inventory_location_balance / inventory_location_cost
    select m.location_id, m.item_id, sum(m.quantity_delta) q, greatest(0, coalesce(sum(m.quantity_delta * m.unit_cost) / nullif(sum(m.quantity_delta), 0), 0)) cost
      from public.inventory_movements m join loc on loc.id = m.location_id join public.inventory_items i on i.id = m.item_id and i.active
     group by m.location_id, m.item_id),
  stock as (select location_id, count(*) filter (where q > 0) in_stock, round(sum(q * cost), 2) value from bal group by location_id),
  low as (   -- only an item the store has or had (a movement of it there), so a store that never held anything shows none
    select bal.location_id id, count(*) n from bal join public.inventory_items i on i.id = bal.item_id
     where i.minimum_quantity > 0 and bal.q <= i.minimum_quantity group by bal.location_id),
  lot as (
    select m.location_id, m.item_id, t.expiry_date
      from public.inventory_movements m join loc on loc.id = m.location_id join public.inventory_items i on i.id = m.item_id and i.active
      join public.inventory_lots t on t.id = m.lot_id and t.item_id = m.item_id
     where t.expiry_date is not null group by m.location_id, m.item_id, t.id, t.expiry_date having sum(m.quantity_delta) > 0),
  soon as (select location_id, item_id, min(expiry_date) expiry from lot group by location_id, item_id having min(expiry_date) <= today + 30),
  rows as (
    select loc.*, coalesce(stock.in_stock, 0) in_stock, coalesce(low.n, 0) low, (select count(*) from soon where soon.location_id = loc.id) expiring,
           (select count(*) from (select s.status, s.assigned_to from public.inventory_count_sessions s where s.location_id = loc.id and (loc.manage or s.assigned_to = me)
                                   order by s.created_at desc limit 150) c where c.status = 'open') counts,
           case when loc.manage and see then coalesce(stock.value, 0) end value,
           case when loc.manage and see then (select round(coalesce(sum(p.profit_amount) filter (where p.movement_type = 'sale'), 0), 2)
             from (select m.movement_type, m.profit_amount from public.inventory_movements m where m.location_id = loc.id order by m.created_at desc limit 500) p) end profit
      from loc left join stock on stock.location_id = loc.id left join low on low.id = loc.id)
  select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'kind', r.kind, 'branch_name', r.branch_name, 'in_stock', r.in_stock, 'low', r.low, 'expiring', r.expiring,
                                      'counts', r.counts, 'value', r.value, 'profit', r.profit) order by r.kind, r.name),
         (select coalesce(jsonb_agg(jsonb_build_object('item_id', x.item_id, 'expiry_date', x.expiry) order by x.expiry, x.item_id), '[]')
            from (select item_id, min(expiry) expiry from soon group by item_id) x)
    into stores, near from rows r;

  -- requests belong to no store: everyone's for whoever manages a store, else the person's own (the same 250 the screen receives)
  select count(*) into pending from (
    select r.status, r.staff_supply from public.inventory_requests r
     where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))
     order by r.requested_at desc limit 250) q where q.status = 'pending' and not q.staff_supply;
  select count(*) into active_items from public.inventory_items where active;

  return jsonb_build_object('today', today, 'can_see_cost', see, 'items', active_items, 'pending', pending, 'stores', stores, 'expiry', near,
    'total', (select jsonb_build_object('low', sum((s->>'low')::int), 'expiring', sum((s->>'expiring')::int), 'counts', sum((s->>'counts')::int),
        'value', sum((s->>'value')::numeric), 'profit', sum((s->>'profit')::numeric), 'cost_stores', count(s->>'value')) from jsonb_array_elements(stores) s));
end $$;
revoke all on function public.inventory_stores_overview() from public, anon;
grant execute on function public.inventory_stores_overview() to authenticated;
-- <<< body <<<

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text) on commit drop;
insert into _w(k, role) values ('owner', 'super_admin'), ('general', 'general_manager'), ('cost', 'accountant'), ('keeper', 'nursing'), ('nurse', 'nursing'), ('none', 'accountant'), ('off', 'super_admin');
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
  begin v := public.inventory_stores_overview(); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;
-- the figures of today's screen, from the snapshot it receives; «low» only for the items the store has or had (its row in the balances)
create function pg_temp.screen(p_k text, p_store uuid) returns jsonb language plpgsql as $$
declare d jsonb; today date := (now() at time zone 'Africa/Cairo')::date; money boolean; v jsonb;
begin
  perform pg_temp.act(p_k); d := public.inventory_workspace_snapshot(p_store); perform pg_temp.act(null);
  money := (d->>'can_manage')::boolean and coalesce((d->>'can_see_cost')::boolean, true);
  select jsonb_build_object('in_stock', count(*) filter (where (i->>'on_hand')::numeric > 0),
      'low', count(*) filter (where (i->>'minimum_quantity')::numeric > 0 and (i->>'on_hand')::numeric <= (i->>'minimum_quantity')::numeric
                                    and exists (select 1 from jsonb_array_elements(d->'balances') b where b->>'location_id' = p_store::text and b->>'item_id' = i->>'id')),
      'expiring', (select count(*) from (select l->>'item_id' i, min((l->>'expiry_date')::date) e from jsonb_array_elements(d->'lots') l where l->>'expiry_date' is not null and (l->>'remaining')::numeric > 0 group by 1) z
                    where z.e - today <= 30 and z.i in (select y->>'id' from jsonb_array_elements(d->'items') y)),
      'counts', (select count(*) from jsonb_array_elements(d->'counts') c where c->>'status' = 'open' and ((d->>'can_manage')::boolean or c->>'assigned_to' = d->>'me')),
      'value', case when money then round(coalesce(sum((i->>'on_hand')::numeric * coalesce((i->>'current_average_cost')::numeric, 0)), 0), 2) end,
      'profit', case when money then (select round(coalesce(sum((m->>'profit_amount')::numeric), 0), 2) from jsonb_array_elements(d->'movements') m where m->>'movement_type' = 'sale') end)
    into v from jsonb_array_elements(d->'items') i;
  return v || jsonb_build_object('pending', (select count(*) from jsonb_array_elements(d->'requests') r where r->>'status' = 'pending' and not coalesce((r->>'staff_supply')::boolean, false)));
end $$;

do $t$
declare r record; s jsonb; v jsonb; t jsonb; ok boolean; val numeric; prof numeric; low int; ex int; cn int; pend int; st uuid[]; t0 timestamptz; ms numeric; n int;
begin
  -- an invented account first: admins.user_id points at auth.users
  insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'soa-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
  insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k || ' (rollback)', 'soa-' || left(u::text, 8) || '@invalid.test', role, k <> 'off' from _w;
  select array_agg(id order by kind, name) into st from public.inventory_locations where active;
  if cardinality(st) < 2 then raise exception 'fewer than two stores'; end if;
  insert into public.inventory_location_staff(location_id, admin_id, responsibility) values
    (st[1], pg_temp.w('cost'), 'storekeeper'), (st[2], pg_temp.w('cost'), 'receiver'), (st[1], pg_temp.w('keeper'), 'manager'), (st[2], pg_temp.w('keeper'), 'storekeeper'), (st[2], pg_temp.w('nurse'), 'receiver');

  t0 := clock_timestamp(); v := pg_temp.call('owner'); ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into _r values (1, not (v ? 'error') and jsonb_array_length(v->'stores') = cardinality(st), 'the owner reads every working store, in ' || ms || ' ms' || coalesce(' ' || (v->>'error'), ''));

  for r in select k from _w where k in ('owner', 'general', 'cost', 'keeper', 'nurse') loop
    v := pg_temp.call(r.k); ok := not (v ? 'error'); val := null; prof := null; low := 0; ex := 0; cn := 0; pend := 0; n := 0;
    for s in select * from jsonb_array_elements(coalesce(v->'stores', '[]')) loop
      t := pg_temp.screen(r.k, (s->>'id')::uuid); n := n + 1;
      ok := ok and jsonb_build_object('in_stock', s->'in_stock', 'low', s->'low', 'expiring', s->'expiring', 'counts', s->'counts') = t - 'value' - 'profit' - 'pending'
        and (s->>'value')::numeric is not distinct from (t->>'value')::numeric and (s->>'profit')::numeric is not distinct from (t->>'profit')::numeric;
      low := low + (t->>'low')::int; ex := ex + (t->>'expiring')::int; cn := cn + (t->>'counts')::int; pend := greatest(pend, (t->>'pending')::int);
      if t->>'value' is not null then val := coalesce(val, 0) + (t->>'value')::numeric; prof := coalesce(prof, 0) + (t->>'profit')::numeric; end if;
    end loop;
    insert into _r values (2, ok and n > 0, 'each row = the screen of that store today: ' || r.k),
      (3, (v->'total'->>'value')::numeric is not distinct from val and (v->'total'->>'profit')::numeric is not distinct from prof and (v->'total'->>'low')::int = low and (v->'total'->>'expiring')::int = ex
          and (v->'total'->>'counts')::int = cn and (v->>'pending')::int = pend, 'the total = the sum of the rows, the requests once: ' || r.k);
  end loop;

  v := pg_temp.call('cost');
  insert into _r values (4, jsonb_array_length(v->'stores') = 2 and (select count(*) from jsonb_array_elements(v->'stores') z where z->>'value' is not null) = 1, 'two stores only, the cost in the managed one only');
  for r in select k from _w where k in ('keeper', 'nurse') loop v := pg_temp.call(r.k);
    insert into _r select 5, bool_and(z->>'value' is null and z->>'profit' is null) and v->'total'->>'value' is null and v->'total'->>'profit' is null, 'no cost right: no money: ' || r.k from jsonb_array_elements(v->'stores') z; end loop;
  for r in select k from _w where k in ('none', 'off') loop insert into _r values (6, pg_temp.call(r.k)->>'state' = '42501', 'refused: ' || r.k); end loop;
  insert into _r values (7, not has_function_privilege('anon', 'public.inventory_stores_overview()', 'execute') and has_function_privilege('authenticated', 'public.inventory_stores_overview()', 'execute'), 'signed-in people only');
end $t$;

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.inventory_stores_overview()') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.inventory_stores_overview();
-- <<< rollback <<<
insert into _r select 8, not exists (
  (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f')
  union all
  (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f' except select sig, h, acl from _before)),
  'no other function changed, and the rollback is exact';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n, what;
rollback;
