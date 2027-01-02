-- One account for each store, step 1 of 2 (the owner and the financial manager agreed on the principle, 2026-12-26; building started on the owner's word, 2027-01-01). راجعت قرارات المالك.
-- Today every purchase, use, sale cost, waste and count difference of every store sits on ONE account, 1131, and goods sent from a store to another have no entry.
-- In the chart 1131 takes postings and has balances, so it cannot become a group and cannot have children (account_hierarchy_guard). The account of a store is therefore its SISTER: under the
-- same group as 1131, as every treasury has its own account beside 1111. 1131 keeps its history and stays for goods on the way and what has no store; the total of the group does not change.
-- This file builds the structure and leaves it OFF. It posts no entry, adds no account to the chart, and changes no balance, price or quantity:
--   1. store_accounts (empty) and the switch (off; nothing in this file turns it on);
--   2. stock_entry_stores: which store an entry on 1131 belongs to, read from the movement or document that made it;
--   3. two triggers that do nothing while the switch is off: a new line on 1131 goes to the account of its store, and a transfer between two stores gets its entry;
--   4. store_accounts_preview: the opening balance each store would take. All of them + goods on the way + entries whose store cannot be read = account 1131 today.
-- Step 2, a separate change after the opening entry and an approved count of every store: the accounts, the split entry, the readers that ask for 1131 by its code, the switch.
-- Rollback: supabase/rollbacks/20270103230000_store_accounts.rollback.sql · Live dry-run: tests/store-accounts-live-rollback.sql
begin;
set local lock_timeout = '5s';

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

notify pgrst, 'reload schema';
commit;
