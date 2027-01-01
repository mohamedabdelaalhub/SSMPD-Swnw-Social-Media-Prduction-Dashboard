-- live dry-run of 20270103230000_store_accounts: everything is undone at the end. Invented people, stores, item and amounts; no real person is signed in.
-- One row per check, all PASS expected, and the last row counts them. No name and no live figure is printed. The switch is turned on here only, inside the transaction, to prove what it does.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public') and p.prokind = 'f';
create temp table _trg on commit drop as select tgrelid::regclass::text || ' ' || tgname t from pg_trigger where not tgisinternal;
create temp table _was on commit drop as select (select count(*) from clinic_finance.entries) entries, (select count(*) from clinic_finance.accounts) accounts,
  (select md5(coalesce(string_agg(md5(l::text), '' order by l.id), '')) from clinic_finance.lines l) lines, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1131') stock,
  (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where clinic_finance.is_cash_account(account)) cash, (select md5(coalesce(string_agg(md5(s::text), '' order by s.id), '')) from clinic_finance.shifts s) shifts;
create temp table _line on commit drop as select id from clinic_finance.lines;

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.store_accounts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_stores(text, jsonb)') is null or to_regclass('clinic_finance.stock_opening_moves') is null or to_regprocedure('public.branch_read_ids()') is null then
    raise exception 'يلزم تطبيق شاشة المخازن (20270103210000) والرصيد الافتتاحي (20261226160000) أولًا'; end if;
  if not exists (select 1 from clinic_finance.accounts where code = '1131') then raise exception 'الحساب 1131 غير موجود'; end if;
end $$;

-- the account of each store, beside 1131 under the same group. EMPTY: nothing is added to the chart of accounts by this file
create table clinic_finance.store_accounts(
  location_id uuid primary key references public.inventory_locations(id),
  account text not null unique references clinic_finance.accounts(code) check (account like '1131_%'),
  created_by uuid references public.admins(id), created_at timestamptz not null default now());
create function clinic_finance.store_account_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from clinic_finance.accounts a join clinic_finance.account_config c on c.code = a.code where a.code = new.account and a.kind = 'asset' and c.active and not c.archived and c.is_postable and c.is_system
       and c.parent_code is not distinct from (select m.parent_code from clinic_finance.account_config m where m.code = '1131')) then
    raise exception 'حساب المخزن حساب أصل للحركة تحت نفس مجموعة حساب المخزون 1131'; end if;
  return new;
end $$;
revoke all on function clinic_finance.store_account_guard() from public, anon, authenticated;
create trigger store_account_guard before insert or update on clinic_finance.store_accounts for each row execute function clinic_finance.store_account_guard();
-- THE SWITCH, one row, off. No function here turns it on: the change that posts the opening split (after the count) does
create table clinic_finance.store_accounts_switch(only_row boolean primary key default true check (only_row), enabled boolean not null default false, updated_at timestamptz not null default now());
insert into clinic_finance.store_accounts_switch default values;
alter table clinic_finance.store_accounts enable row level security;
alter table clinic_finance.store_accounts_switch enable row level security;
revoke all on clinic_finance.store_accounts, clinic_finance.store_accounts_switch from public, anon, authenticated;

-- 1131 itself or the account of a store
create function clinic_finance.is_stock_account(p_code text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_code = '1131' or exists (select 1 from clinic_finance.store_accounts a where a.account = p_code) $$;
revoke all on function clinic_finance.is_stock_account(text) from public, anon, authenticated;

-- which store an entry on 1131 belongs to, from the movement or document that made it. No row = no store can be read from it (a manual entry, a loss on the way).
-- share = the part of each store; more than one store only for the opening entry of the stock
create function clinic_finance.stock_entry_stores(p_source text, p_id uuid) returns table(location_id uuid, share numeric) language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare j clinic_reception.journal%rowtype; loc uuid;
begin
  if p_source in ('inventory_purchase', 'inventory_usage', 'inventory_count', 'inventory_waste') then
    select m.location_id into loc from public.inventory_movements m where m.id = p_id;
  elsif p_source in ('supplier_return_credit', 'supplier_return_variance', 'patient_stock_return') then
    select m.location_id into loc from clinic_finance.supplier_actions a join public.inventory_movements m on m.id = a.movement_id where a.id = p_id;
  elsif p_source = 'stock_cost' then
    select b.location_id into loc from clinic_finance.bill_items b where b.id = p_id;
  elsif p_source in ('pharmacy_purchase', 'asset_classification') then
    select m.location_id into loc from public.inventory_movements m where m.reference_type = p_source and m.reference_id = p_id limit 1;
  elsif p_source = 'stock_opening' then
    return query select m.location_id, sum(c.amount) from clinic_finance.stock_opening_moves c join public.inventory_movements m on m.id = c.movement_id where c.opening_id = p_id group by m.location_id;
    return;
  elsif p_source like 'reception\_%' then
    select x.* into j from clinic_reception.journal x where x.id = p_id;
    select l.inventory_location_id into loc from clinic_reception.locations l where l.id = clinic_finance.try_uuid(j.dimensions->>'location_id');
    if loc is null and j.source in ('stock_cost', 'stock_cost_reversal', 'supply_stock_return') then
      select l.inventory_location_id into loc from clinic_reception.movements m join clinic_reception.locations l on l.id = m.location_id where m.id = j.source_id;
    end if;
  end if;
  if loc is not null then return query select loc, 1::numeric; end if;
end $$;
revoke all on function clinic_finance.stock_entry_stores(text, uuid) from public, anon, authenticated;

-- today's 1131 (and the accounts of the stores), every line in one place: a store, or null when none can be read. Cents of a divided line go to its largest store
create function clinic_finance.stock_lines_by_store(p_branches uuid[]) returns table(location_id uuid, source text, amount numeric, line_id uuid) language sql stable security definer set search_path = pg_catalog, public as $$
  with ln as (select l.id, l.account, e.source, e.source_id, l.debit - l.credit amount from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
               where clinic_finance.is_stock_account(l.account) and (p_branches is null or coalesce(e.branch_id, public.default_branch_id()) = any(p_branches))),
  parts as (select ln.id, ln.source, ln.amount, s.location_id, round(ln.amount * s.share / nullif(sum(s.share) over (partition by ln.id), 0), 2) part,
                   row_number() over (partition by ln.id order by abs(s.share) desc, s.location_id) rank
              from ln left join lateral (select a.location_id, 1::numeric share from clinic_finance.store_accounts a where a.account = ln.account
                     union all select x.location_id, x.share from clinic_finance.stock_entry_stores(ln.source, ln.source_id) x where ln.account = '1131') s on true)
  select p.location_id, p.source, case when p.location_id is null then p.amount when p.rank = 1 then p.amount - coalesce((select sum(o.part) from parts o where o.id = p.id and o.rank > 1), 0) else p.part end, p.id from parts p $$;
revoke all on function clinic_finance.stock_lines_by_store(uuid[]) from public, anon, authenticated;

-- a new line on 1131 goes to the account of its store: only when the switch is on and exactly one store is known
create function clinic_finance.store_account_line() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_finance.entries%rowtype; code text;
begin
  if not coalesce((select s.enabled from clinic_finance.store_accounts_switch s), false) then return new; end if;
  select * into e from clinic_finance.entries where id = new.entry_id;
  select min(a.account) into code from clinic_finance.stock_entry_stores(e.source, e.source_id) s join clinic_finance.store_accounts a on a.location_id = s.location_id having count(*) = 1;
  if code is not null then new.account := code; end if;
  return new;
end $$;
revoke all on function clinic_finance.store_account_line() from public, anon, authenticated;
create trigger store_account_line before insert on clinic_finance.lines for each row when (new.account = '1131') execute function clinic_finance.store_account_line();

-- goods between two stores have no entry today, because the account is one. With the switch on: out of the store into 1131 (on the way), and from 1131 into the other store
create function clinic_finance.store_transfer_entry() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare code text; v numeric := round(abs(new.quantity_delta * new.unit_cost), 2);
begin
  if v = 0 or not coalesce((select s.enabled from clinic_finance.store_accounts_switch s), false) then return null; end if;
  select a.account into code from clinic_finance.store_accounts a where a.location_id = new.location_id;
  if code is not null then
    perform clinic_finance.post('store_transfer', new.id, case when new.quantity_delta < 0 then 'خروج أصناف من مخزن إلى مخزن آخر' else 'استلام أصناف من مخزن آخر' end, null,
      case when new.quantity_delta < 0 then '1131' else code end, case when new.quantity_delta < 0 then code else '1131' end, v);
  end if;
  return null;
end $$;
revoke all on function clinic_finance.store_transfer_entry() from public, anon, authenticated;
create trigger store_transfer_entry after insert on public.inventory_movements for each row when (new.movement_type in ('transfer_out', 'transfer_in')) execute function clinic_finance.store_transfer_entry();

-- THE PREVIEW. Reads only. Who: the financial manager, the general manager, the super admin, in the branch they work in.
-- opening = what the books hold today for the store (its lines on 1131, plus what came from other stores less what left for them); all of them + on the way + unread = account 1131
create function public.store_accounts_preview() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); br uuid[] := public.branch_read_ids(); home uuid := public.default_branch_id(); r jsonb;
begin
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) or not (public.inventory_is_manager() or public.has_role('financial_manager')) then
    raise exception 'معاينة حسابات المخازن للمدير المالي والمدير العام' using errcode = '42501'; end if;
  with st as materialized (select l.id, l.name, l.active, l.created_at, l.kind = 'central' central from public.inventory_locations l where br is null or coalesce(l.branch_id, home) = any(br)),
  bk as materialized (select case when exists (select 1 from st where st.id = x.location_id) then x.location_id end id, x.source, x.amount from clinic_finance.stock_lines_by_store(br) x),
  lot as materialized (select m.location_id, m.item_id, sum(m.quantity_delta) q, case when sum(m.quantity_delta) > 0 then greatest(0, sum(m.quantity_delta * m.unit_cost)) else 0 end v
           from public.inventory_movements m where m.location_id in (select id from st) group by m.location_id, m.item_id, m.lot_id having sum(m.quantity_delta) <> 0),
  tr as (select m.location_id id, round(sum(m.quantity_delta * m.unit_cost), 2) v from public.inventory_movements m where m.location_id in (select id from st) and m.movement_type in ('transfer_out', 'transfer_in')
           and not exists (select 1 from clinic_finance.entries e where e.source = 'store_transfer' and e.source_id = m.id) group by m.location_id),
  op as (select m.location_id id, round(sum(m.quantity_delta * m.unit_cost), 2) v from public.inventory_movements m where m.location_id in (select id from st) and m.movement_type = 'opening_balance'
           and not exists (select 1 from clinic_finance.stock_opening_moves c where c.movement_id = m.id) group by m.location_id),
  ro as (select st.*, a.account, row_number() over (order by st.central desc, st.created_at, st.id) rank,
           coalesce((select sum(bk.amount) from bk where bk.id = st.id), 0) + coalesce((select tr.v from tr where tr.id = st.id), 0) opening,
           coalesce((select op.v from op where op.id = st.id), 0) waiting, coalesce((select round(sum(lot.v), 2) from lot where lot.location_id = st.id), 0) goods,
           (select count(distinct lot.item_id) from lot where lot.location_id = st.id) items, (select count(*) from lot where lot.location_id = st.id and lot.q < 0) below,
           (select count(*) from lot where lot.location_id = st.id and lot.q > 0 and lot.v = 0) no_cost,
           (select max(c.approved_at) from public.inventory_count_sessions c where c.location_id = st.id and c.status = 'approved') counted,
           (select count(*) from public.inventory_count_sessions c where c.location_id = st.id and c.status in ('open', 'submitted')) counting,
           (select coalesce(jsonb_agg(distinct d.name), '[]') from public.inventory_location_staff f join public.admins d on d.id = f.admin_id and d.active where f.location_id = st.id and f.responsibility in ('storekeeper', 'counter', 'senior_nursing', 'manager')) counters,
           (select coalesce(jsonb_agg(distinct d.name), '[]') from public.inventory_location_staff f join public.admins d on d.id = f.admin_id and d.active where f.location_id = st.id and f.responsibility = 'manager') approvers
           from st left join clinic_finance.store_accounts a on a.location_id = st.id),
  tot as (select coalesce((select sum(ro.opening) from ro), 0) stores, coalesce((select sum(bk.amount) from bk where bk.id is null and bk.source = 'store_transfer'), 0) - coalesce((select sum(tr.v) from tr), 0) moving,
           coalesce((select sum(bk.amount) from bk where bk.id is null and bk.source <> 'store_transfer'), 0) unread,
           (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where clinic_finance.is_stock_account(l.account) and (br is null or coalesce(e.branch_id, home) = any(br))) ledger)
  select jsonb_build_object('on', (select s.enabled from clinic_finance.store_accounts_switch s), 'at', now(),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', ro.id, 'name', ro.name, 'active', ro.active, 'account', coalesce(ro.account, (select f.code from (select g.code, row_number() over (order by g.code) k from (select '1131' || lpad(x::text, 2, '0') code from generate_series(1, 99) x) g
          where not exists (select 1 from clinic_finance.accounts z where z.code = g.code)) f where f.k = ro.rank)), 'opening', ro.opening, 'waiting', ro.waiting, 'goods', ro.goods,
        'difference', ro.goods - ro.opening - ro.waiting, 'items', ro.items, 'below_zero', ro.below, 'no_cost', ro.no_cost, 'counted_at', ro.counted, 'counting', ro.counting > 0, 'counters', ro.counters, 'approvers', ro.approvers) order by ro.rank), '[]') from ro),
    'moving', tot.moving, 'unread', tot.unread,
    'unread_from', (select coalesce(jsonb_agg(jsonb_build_object('source', u.source, 'entries', u.n, 'amount', u.v) order by u.source), '[]') from (select bk.source, count(*) n, sum(bk.amount) v from bk where bk.id is null and bk.source <> 'store_transfer' group by bk.source) u),
    'total', tot.stores + tot.moving + tot.unread, 'ledger', tot.ledger, 'difference', tot.stores + tot.moving + tot.unread - tot.ledger,
    -- what must be finished before the accounts can be separated
    'needs', jsonb_build_object('opening_entry', (select coalesce(sum(ro.waiting), 0) from ro) <> 0, 'count', (select count(*) from ro where ro.items > 0 and ro.counted is null), 'approver', (select count(*) from ro where ro.items > 0 and jsonb_array_length(ro.approvers) = 0),
      'below_zero', (select coalesce(sum(ro.below), 0) from ro), 'no_cost', (select coalesce(sum(ro.no_cost), 0) from ro), 'moving', abs(tot.moving) >= 0.01, 'unread', tot.unread <> 0)) into r from tot;
  return r;
end $$;
revoke all on function public.store_accounts_preview() from public, anon;
grant execute on function public.store_accounts_preview() to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r select 1, (select count(*) from clinic_finance.entries) = entries and (select count(*) from clinic_finance.accounts) = accounts and not exists (select 1 from clinic_finance.store_accounts) and not (select enabled from clinic_finance.store_accounts_switch),
  'applying adds no entry and no account, and the switch is off' from _was;
create temp table _w(k text primary key, id uuid default gen_random_uuid(), u uuid default gen_random_uuid()) on commit drop;
insert into _w(k) values ('desk'), ('accountant'), ('manager'), ('general');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'sac-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'sac-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || case k when 'desk' then 'استقبال' when 'accountant' then 'محاسب' when 'manager' then 'مالي' else 'مدير' end,
  case k when 'general' then 'general_manager' when 'manager' then 'financial_manager' when 'accountant' then 'accountant' else 'reception' end, true from _w;
insert into public.admin_active_branch(admin_id, branch_id) select id, public.default_branch_id() from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.sign(p text) returns void language plpgsql as $f$ declare s text; begin select u::text into s from _w where k = p;
  perform set_config('request.jwt.claims', case when s is null then '' else jsonb_build_object('sub', s, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(s, ''), true); end $f$;
create function pg_temp.look(p text) returns jsonb language plpgsql as $f$ declare v jsonb; m text; home text := current_user; begin
  perform pg_temp.sign(p); perform set_config('role', 'authenticated', true);
  begin v := public.store_accounts_preview(); exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform pg_temp.sign('general'); return v; end $f$;
create function pg_temp.store(v jsonb, p uuid) returns jsonb language sql as $f$ select e from jsonb_array_elements(v->'stores') e where e->>'id' = p::text $f$;
-- what the books say, counted another way: the stock accounts of this branch
create function pg_temp.book() returns numeric language sql as $f$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
  where (l.account = '1131' or l.account in (select account from clinic_finance.store_accounts)) and e.branch_id = public.default_branch_id() $f$;
create function pg_temp.even(v jsonb) returns boolean language sql as $f$ select not v ? 'error' and (v->>'difference')::numeric = 0 and (v->>'ledger')::numeric = pg_temp.book()
  and (select coalesce(sum((e->>'opening')::numeric), 0) from jsonb_array_elements(v->'stores') e) + (v->>'moving')::numeric + (v->>'unread')::numeric = pg_temp.book() $f$;

do $t$
declare v jsonb; x jsonb; y jsonb; a uuid; b uuid; it uuid := gen_random_uuid(); tr uuid := gen_random_uuid(); e0 int; t0 timestamptz; m0 numeric; c1 text; c2 text; big numeric; k1 boolean; k2 boolean;
begin
  t0 := clock_timestamp(); v := pg_temp.look('manager');
  insert into _r values (2, pg_temp.even(v), 'the financial manager: the opening balances, the goods on the way and the unread entries add up to account 1131, difference 0 (' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms) ' || coalesce(v->>'error', ''));
  insert into _r values (3, jsonb_array_length(v->'stores') = (select count(*) from public.inventory_locations l where coalesce(l.branch_id, public.default_branch_id()) = public.default_branch_id())
    and (select count(distinct e->>'account') from jsonb_array_elements(v->'stores') e) = jsonb_array_length(v->'stores') and not exists (select 1 from jsonb_array_elements(v->'stores') e join clinic_finance.accounts c on c.code = e->>'account'), 'every store of the branch once, each with a free code of its own');
  insert into _r values (4, pg_temp.look('desk') ? 'error' and pg_temp.look('accountant') ? 'error' and not pg_temp.look('general') ? 'error', 'the reception and the accountant are refused, the general manager reads');
  insert into public.inventory_locations(branch_id, name, kind) values (public.default_branch_id(), 'مخزن تجربة أ ' || left(it::text, 8), 'substore') returning id into a;
  insert into public.inventory_locations(branch_id, name, kind) values (public.default_branch_id(), 'مخزن تجربة ب ' || left(it::text, 8), 'substore') returning id into b;
  insert into public.inventory_items(id, name, base_unit, created_by) values (it, 'صنف تجربة ' || left(it::text, 8), 'قطعة', pg_temp.w('general'));
  m0 := (v->>'moving')::numeric; e0 := (select count(*) from clinic_finance.entries);

  -- off: as today, every line on 1131; the preview knows the store
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, note, created_by) values (it, a, 'count_adjustment', 20, 5, 'تجربة', pg_temp.w('general'));
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, note, created_by) values (it, a, 'issue', -2, 5, 'تجربة', pg_temp.w('general')), (it, a, 'waste', -1, 5, 'تجربة', pg_temp.w('general'));
  v := pg_temp.look('manager'); x := pg_temp.store(v, a);
  insert into _r values (5, (select count(*) from clinic_finance.entries) = e0 + 3 and (select count(*) from clinic_finance.lines l where l.account = '1131' and l.id not in (select id from _line)) = 3, 'switch off: a count difference, a use and a waste are posted on 1131 as today');
  insert into _r values (6, pg_temp.even(v) and (x->>'opening')::numeric = 85 and (x->>'goods')::numeric = 85 and (x->>'difference')::numeric = 0 and (x->>'items')::int = 1, 'and the preview gives them to their store: 100 less 10 less 5 = 85, equal to its goods');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by) values (it, a, 'transfer_out', -6, 5, 'transfer', tr, pg_temp.w('general'));
  v := pg_temp.look('manager');
  insert into _r values (7, pg_temp.even(v) and (pg_temp.store(v, a)->>'opening')::numeric = 55 and (v->>'moving')::numeric = m0 + 30 and (select count(*) from clinic_finance.entries) = e0 + 3, 'goods that left for another store: on the way in the preview, and no entry, as today');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by) values (it, b, 'transfer_in', 6, 5, 'transfer', tr, pg_temp.w('general'));
  v := pg_temp.look('manager');
  insert into _r values (8, pg_temp.even(v) and (pg_temp.store(v, b)->>'opening')::numeric = 30 and (v->>'moving')::numeric = m0, 'and when they arrive they are in the other store');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, b, 'opening_balance', 4, 5, 'import', 'تجربة', pg_temp.w('general'));
  v := pg_temp.look('manager'); x := pg_temp.store(v, b);
  insert into _r values (9, pg_temp.even(v) and (x->>'opening')::numeric = 30 and (x->>'waiting')::numeric = 20 and (x->>'goods')::numeric = 50 and (x->>'difference')::numeric = 0 and (v#>>'{needs,opening_entry}')::boolean, 'an opening quantity that is not in the books yet is shown as waiting, and the list of needs says so');
  insert into _r values (10, (x->>'counted_at') is null and jsonb_array_length(x->'approvers') = 0 and (v#>>'{needs,count}')::int >= 2 and (v#>>'{needs,approver}')::int >= 2, 'a store that was never counted and has nobody to approve its count is in the needs');
  insert into _r select 11, (select md5(coalesce(string_agg(md5(l::text), '' order by l.id), '')) from clinic_finance.lines l where l.id in (select id from _line)) = w.lines
    and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where clinic_finance.is_cash_account(account)) = w.cash and (select md5(coalesce(string_agg(md5(s::text), '' order by s.id), '')) from clinic_finance.shifts s) = w.shifts,
    'no line that existed changed; cash and every drawer and shift are the same' from _was w;

  -- on, inside this transaction only
  c1 := pg_temp.store(v, a)->>'account'; c2 := x->>'account';
  insert into clinic_finance.accounts(code, name, kind) values (c1, 'مخزون تجربة أ', 'asset'), (c2, 'مخزون تجربة ب', 'asset');
  -- as on the server: 1131 takes postings, so a child under it is refused, and a store's account goes beside it under the same group
  insert into clinic_finance.account_config(code, parent_code, is_system) select c, m.parent_code, true from clinic_finance.account_config m, unnest(array[c1, c2]) c where m.code = '1131' on conflict (code) do update set parent_code = excluded.parent_code, is_system = true;
  begin update clinic_finance.account_config set parent_code = '1131' where code = c1; k1 := false; exception when others then k1 := true; end;
  begin insert into clinic_finance.store_accounts(location_id, account) values (a, '3199'); k2 := false; exception when others then k2 := true; end;
  insert into _r values (18, k1 and k2 and (select count(*) from clinic_finance.account_config c where c.code in (c1, c2) and c.is_postable and c.parent_code is not distinct from (select m.parent_code from clinic_finance.account_config m where m.code = '1131' and m.is_postable)) = 2,
    '1131 stays a posting account: a child under it is refused, the accounts of the stores go beside it under the same group, and no other account is accepted');
  insert into clinic_finance.store_accounts(location_id, account) values (a, c1), (b, c2); update clinic_finance.store_accounts_switch set enabled = true; big := (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1131');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, note, created_by) values (it, a, 'issue', -1, 5, 'تجربة', pg_temp.w('general')), (it, b, 'count_adjustment', 2, 5, 'تجربة', pg_temp.w('general'));
  insert into _r values (12, (select sum(debit - credit) from clinic_finance.lines where account = c1) = -5 and (select sum(debit - credit) from clinic_finance.lines where account = c2) = 10 and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1131') = big, 'switch on: each new line goes to the account of its own store, and 1131 does not move');
  tr := gen_random_uuid();
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by) values (it, a, 'transfer_out', -2, 5, 'transfer', tr, pg_temp.w('general'));
  v := pg_temp.look('manager');
  insert into _r values (13, pg_temp.even(v) and (select sum(debit - credit) from clinic_finance.lines where account = c1) = -15 and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1131') = big + 10 and (v->>'moving')::numeric = m0 + 10, 'a transfer has its entry: out of the store, on the way');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by) values (it, b, 'transfer_in', 2, 5, 'transfer', tr, pg_temp.w('general'));
  v := pg_temp.look('manager');
  insert into _r values (14, pg_temp.even(v) and (select sum(debit - credit) from clinic_finance.lines where account = c2) = 20 and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1131') = big and (v->>'moving')::numeric = m0
    and (pg_temp.store(v, a)->>'difference')::numeric = 0 and (pg_temp.store(v, b)->>'difference')::numeric = 0, 'and into the other store when it arrives; each store still equals its goods');
  insert into _r values (15, not exists (select 1 from clinic_finance.lines l where l.id not in (select id from _line) group by l.entry_id having sum(l.debit) <> sum(l.credit)), 'every new entry is balanced');
  insert into _r values (16, not has_function_privilege('anon', 'public.store_accounts_preview()', 'execute') and not has_table_privilege('authenticated', 'clinic_finance.store_accounts_switch', 'update') and not has_table_privilege('authenticated', 'clinic_finance.store_accounts', 'insert')
    and not has_function_privilege('authenticated', 'clinic_finance.stock_lines_by_store(uuid[])', 'execute'), 'nobody can turn it on or add an account of a store from a screen');
  delete from clinic_finance.store_accounts; update clinic_finance.store_accounts_switch set enabled = false;
end $t$;

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.store_accounts') is null then raise exception 'الملف غير مطبّق'; end if;
  if (select enabled from clinic_finance.store_accounts_switch) or exists (select 1 from clinic_finance.store_accounts) then raise exception 'حسابات المخازن مستخدمة بالفعل: لا يمكن التراجع بهذا الملف'; end if;
end $$;
drop function public.store_accounts_preview();
drop trigger store_transfer_entry on public.inventory_movements;
drop trigger store_account_line on clinic_finance.lines;
drop function clinic_finance.store_transfer_entry();
drop function clinic_finance.store_account_line();
drop function clinic_finance.stock_lines_by_store(uuid[]);
drop function clinic_finance.stock_entry_stores(text, uuid);
drop function clinic_finance.is_stock_account(text);
drop table clinic_finance.store_accounts_switch;
drop table clinic_finance.store_accounts;
drop function clinic_finance.store_account_guard();
-- <<< rollback <<<
insert into _r select 17, not exists (select 1 from _before b left join pg_proc p on p.oid = to_regprocedure(b.sig) where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.h or (select array_agg(x::text order by x::text) from unnest(p.proacl) x) is distinct from b.acl)
  and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public') and p.prokind = 'f' and p.oid::regprocedure::text not in (select sig from _before))
  and not exists (select 1 from pg_trigger where not tgisinternal and tgrelid::regclass::text || ' ' || tgname not in (select t from _trg)) and to_regclass('clinic_finance.store_accounts') is null, 'the rollback is exact: functions, rights and triggers as before';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r union all select 100, case when count(*) = 18 and bool_and(ok) then 'PASS' else 'FAIL' end, 'checks: ' || count(*) || ' of 18' from _r order by 1;
rollback;
