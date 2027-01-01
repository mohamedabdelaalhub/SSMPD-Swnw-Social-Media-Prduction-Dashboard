-- LIVE dry-run of 20270103302000_supplier_one_list (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres after 20261224400000 and 20261224480000 are applied, after closing:
-- the approvals hold the finance day lock until the rollback. Throwaway people, suppliers, item, invoice and drawer only. Prints t/f rows. Expected: every row t.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table sol_res(chk text, ok boolean, detail text) on commit drop;
create temp table sol_ctx(k text primary key, v uuid) on commit drop;
create temp table sol_keep(k text primary key, j jsonb) on commit drop;
-- the books as they were before this run (everything made here carries now()): ledger, journal, every drawer and safe, and the shifts that are open
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select 'ledger ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now()),
  (select 'journal ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select 'drawers ' || coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and l.account in (select g.account_code from clinic_finance.registers g)),
  (select 'open shifts ' || count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and s.opened_at < now())) $f$;
create temp table _books on commit drop as select pg_temp.books() b;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.as_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join sol_ctx c on c.v = a.id where c.k = p_who); v jsonb; m text; h text; home text := current_user;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute format('select public.%I($1, $2)', p_fn) into v using p_action, p;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', m, 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.defs() returns jsonb language sql as $f$
  select jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), ''))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') and ((p.proname ~ 'supplier' or p.proname in ('drawer_set_invoices', 'drawer_row_merge', 'clinic_finance_drawer_request'))) $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; sh uuid; e uuid; it uuid; o uuid; i int; loc uuid; begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['boss', 'super_admin'], ['acc', 'accountant'], ['cash', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'sol-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'sol-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة موردين ' || translate(left(u::text, 8), '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), r[2], true) returning id into a;
    insert into sol_ctx values (r[1], a);
  end loop;
  insert into sol_ctx values ('cashuser', u);
  select x.branch_id into b from clinic_finance.registers x where x.treasury_kind = 'main' order by x.created_at limit 1;
  insert into public.admin_branches(admin_id, branch_id) values (a, b) on conflict do nothing;
  select x.id into g from clinic_finance.registers x where x.assigned_to = a and x.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values ('درج تجربة (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.created_at limit 1), b) returning id into g;
  end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into sh; insert into sol_ctx values ('shift', sh);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', sh, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2000, 0), (e, '4110', 0, 2000);
  -- a supplier with one received invoice of 300
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select v from sol_ctx where k = 'maker')), true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط')) returning id into s; insert into sol_ctx values ('sup', s);
  insert into public.inventory_items(name, created_by) values ('صنف تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), a) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central';
  for i in 2 .. 2 loop
    insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', a, 'مورد تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط')) returning id into o;
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, case i when 1 then 500 else 300 end, 'purchase', o, a, loc);
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (s, o, 'T-INV-' || i, '{}', a, gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 3 + i) returning id into e;
    insert into sol_ctx values ('inv' || i, e);
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', u::text || '/drw-dryrun.jpg');
end $$;
create function pg_temp.id_(p text) returns text language sql as $f$ select v::text from sol_ctx where k = p $f$;
create function pg_temp.ask(p_amount numeric, p_inv jsonb default null) returns jsonb language sql as $f$
  select pg_temp.as_('cash', 'clinic_finance_drawer_request', 'request', jsonb_strip_nulls(jsonb_build_object('kind', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'amount', p_amount, 'reason', 'تجربة سداد صيانة',
    'evidence', pg_temp.id_('cashuser') || '/drw-dryrun.jpg', 'token', gen_random_uuid(), 'invoices', p_inv))) $f$;
create function pg_temp.inv(p text, p_amount numeric) returns jsonb language sql as $f$ select jsonb_build_object('id', pg_temp.id_(p), 'amount', p_amount) $f$;
create function pg_temp.inv_open(p text) returns numeric language sql as $f$ select clinic_finance.supplier_invoice_open(pg_temp.id_(p)::uuid) $f$;

-- «مصروف أو أصل ثابت»، آجل على المورد: asked by one person, approved by another, through the real function
create function pg_temp.credit(p_key text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; v jsonb; begin
  r := pg_temp.as_('maker', 'clinic_finance_asset_choice', 'request', p || jsonb_build_object('funding', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'token', gen_random_uuid()));
  if r ? 'error' then return r; end if;
  insert into sol_ctx values (p_key, (r->>'id')::uuid);
  v := pg_temp.as_('boss', 'clinic_finance_asset_choice', 'review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'تجربة اعتماد'));
  return v;
end $f$;
create function pg_temp.lines(p_req text default null) returns jsonb language sql as $f$
  select pg_temp.as_('acc', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'request_id', p_req)) $f$;
create function pg_temp.left_(p text) returns numeric language sql as $f$ select coalesce((select (l->>'open')::numeric from jsonb_array_elements(pg_temp.lines()->'lines') l where l->>'id' = pg_temp.id_(p)), 0) $f$;
create function pg_temp.bal() returns numeric language sql as $f$ select clinic_finance.supplier_balance(pg_temp.id_('sup')::uuid) $f$;
create function pg_temp.pay(p_inv jsonb, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'method', 'bank', 'reference', 'T-BANK', 'note', 'تجربة سداد', 'token', gen_random_uuid(), 'invoices', p_inv) || p_more) $f$;


create function pg_temp.page(p text default 'sup') returns jsonb language sql as $f$ select pg_temp.as_('maker', 'clinic_finance_supplier_page', 'page', jsonb_build_object('supplier_id', pg_temp.id_(p))) $f$;
create function pg_temp.row_(p jsonb, p_list text, p_key text) returns jsonb language sql as $f$ select l from jsonb_array_elements(p->p_list) l where l->>'id' = pg_temp.id_(p_key) $f$;
create function pg_temp.sum_open(p text default 'sup') returns numeric language sql as $f$ select coalesce(sum(o.open), 0) from clinic_finance.supplier_open_lines(pg_temp.id_(p)::uuid) o $f$;
create function pg_temp.approve(p_id text) returns text language plpgsql as $f$ declare m text := 'ok'; begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.id_('boss')::uuid), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', p_id, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid()); exception when others then m := sqlerrm; end;
  perform set_config('request.jwt.claim.sub', '', true); return m;
end $f$;
-- open debts + what waiting requests hold = what we owe
create function pg_temp.agrees(p uuid) returns boolean language plpgsql as $f$ declare o numeric; h numeric; b numeric; begin
  select coalesce(sum(x.open), 0) into o from clinic_finance.supplier_open_lines(p) x; select coalesce(sum(x.amount), 0) into h from clinic_finance.supplier_ledger(p) x where x.side = 'held';
  b := clinic_finance.supplier_balance(p); return o = greatest(b - h, 0);
end $f$;
do $$ declare e uuid; s uuid; r jsonb; begin
  insert into sol_keep values ('defs', pg_temp.defs());
  -- an urgent purchase of 150 on the supplier's account, and an old payment of 100 nobody linked; a second supplier who owes us 80
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (pg_temp.id_('sup')::uuid, 150, 'شراء عاجل تجربة') returning id into e; insert into sol_ctx values ('urgent', e);
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (pg_temp.id_('sup')::uuid, -100, 'سداد قديم تجربة') returning id into e; insert into sol_ctx values ('old', e);
  insert into public.inventory_suppliers(name) values ('مورد تجربة ثان ' || translate(left(gen_random_uuid()::text, 8), '0123456789abcdef', 'ابتثجحخدذرزسشصضط')) returning id into s; insert into sol_ctx values ('sup2', s);
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (s, -80, 'رصيد افتتاحي — تجربة');
  insert into sol_res values ('01 before: we owe 350 and the list says 300 (the fault)', pg_temp.bal() = 350 and pg_temp.sum_open() = 300, pg_temp.bal() || ' / ' || pg_temp.sum_open());
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('urgent', 150)));
  insert into sol_res values ('02 before: the urgent purchase cannot be paid (the fault)', r->>'error' = 'الفاتورة مش للمورد ده', r::text);
end $$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.supplier_ledger_saved_defs') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is null then raise exception 'طبّق أولًا 20261224480000'; end if;
  foreach t in array array['clinic_finance.supplier_line_rows()', 'clinic_finance.supplier_free_rows()', 'clinic_finance.supplier_credit_rows()', 'clinic_finance.supplier_open_lines(uuid)', 'clinic_finance.supplier_offset_rows()',
      'clinic_finance.legacy_supplier_balance(uuid)', 'clinic_finance.supplier_balance(uuid)', 'clinic_finance.supplier_page(uuid)', 'clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %: طبّق أولًا 20261224400000 و20261224470000 و20261224480000', t; end if;
  end loop;
end $$;
create table clinic_finance.supplier_ledger_saved_defs(ord serial, name text primary key, def text not null, acl aclitem[], new_md5 text);
alter table clinic_finance.supplier_ledger_saved_defs enable row level security;
revoke all on clinic_finance.supplier_ledger_saved_defs from public, anon, authenticated;
create temp table supplier_ledger_before on commit drop as select s.id, clinic_finance.supplier_balance(s.id) v from public.inventory_suppliers s;

-- The one table: every charge of a supplier, every credit, and what waiting requests hold.
--   side 'charge': one debt. line_id is the debt itself (an invoice, the opening balance, a device or maintenance on credit, an urgent purchase, …)
--   side 'credit': money or goods that settled. line_id = the debt it was put on; null = nobody said which one
--   side 'held'  : asked for and not decided yet. It is not in the balance
-- balance = charges − credits. A cheque that came back cancels its own payment, so neither is here.
create function clinic_finance.supplier_ledger(p_supplier uuid default null) returns table(supplier_id uuid, side text, line_id uuid, kind text, title text, reference text, label text, day date,
  at timestamptz, amount numeric, source text, source_id uuid)
language sql stable security definer set search_path = pg_catalog, public as $$
  with ev as (
    select e.*, r.id receipt, r.reference rref, r.invoice_date, r.created_at rat
      from clinic_finance.supplier_events e left join public.inventory_movements m on m.id = e.movement_id and m.reference_type = 'purchase' and m.movement_type = 'receipt'
      left join lateral (select z.* from clinic_finance.supplier_receipts z where z.order_id = m.reference_id and z.created_at = m.created_at and z.supplier_id = e.supplier_id order by z.id limit 1) r on true
     where p_supplier is null or e.supplier_id = p_supplier),
  act as (
    select a.*, coalesce(c.status, 'open') = 'bounced' bounced, coalesce(a.reviewed_at, a.created_at) done
      from clinic_finance.supplier_actions a left join clinic_finance.supplier_cheques c on c.action_id = a.id
     where a.supplier_id is not null and a.status in ('approved', 'pending') and (p_supplier is null or a.supplier_id = p_supplier)),
  lk as (select z.action_id, z.event_id, coalesce(z.receipt_id, z.opening_id, z.choice_id) target, z.amount from clinic_finance.supplier_payment_invoices z),
  back as (   -- goods returned: on the invoice they came with
    select a.supplier_id, a.id, a.done, round(a.quantity * m.unit_cost, 2) amount, e.id ev, e.receipt from act a join public.inventory_movements m on m.id = a.movement_id left join ev e on e.movement_id = a.movement_id
     where a.kind = 'supplier_return' and a.status = 'approved'),
  rec as (
    select s.inventory_supplier_id supplier_id, j.id, j.created_at, j.description, sum(l.credit - l.debit) v
      from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id join clinic_reception.workspaces w on w.id = j.workspace_id
      join clinic_reception.suppliers s on s.id = nullif(j.dimensions->>'supplier_id', '')::uuid and s.workspace_id = w.id
     where w.mode = 'live' and l.account = '2111' and s.inventory_supplier_id is not null and (p_supplier is null or s.inventory_supplier_id = p_supplier) group by s.inventory_supplier_id, j.id, j.created_at, j.description),
  opn as (select a.* from act a where a.kind = 'supplier_opening' and a.status = 'approved' and a.payload->>'direction' = 'payable'),
  ch as (select c.*, coalesce(c.reviewed_at, c.created_at) done from clinic_finance.asset_classifications c where c.funding = 'supplier' and c.status = 'approved' and (p_supplier is null or c.supplier_id = p_supplier)),
  charge as (
    -- an invoice: the goods received on it
    select e.supplier_id, e.receipt id, 'invoice' kind, null::text title, min(e.rref) reference, min(e.rref) label, min(coalesce(e.invoice_date, (e.rat at time zone 'Africa/Cairo')::date)) as day, min(e.rat) at, sum(e.amount) amount
      from ev e where e.receipt is not null group by e.supplier_id, e.receipt
    union all
    select o.supplier_id, o.id, 'opening', null, 'رصيد افتتاحي', 'رصيد افتتاحي', (o.payload->>'as_of')::date, o.created_at, o.amount from opn o
    union all
    select c.supplier_id, c.id, c.choice, c.name, c.supplier_ref, c.name || ' — فاتورة ' || c.supplier_ref, (c.done at time zone 'Africa/Cairo')::date, c.done, c.cost from ch c
    union all
    -- any other debt: an urgent pharmacy purchase, an old opening entry
    select e.supplier_id, e.id, 'charge', e.description, null, e.description, (e.created_at at time zone 'Africa/Cairo')::date, e.created_at, e.amount from ev e
     where e.receipt is null and e.amount > 0 and e.description not like 'شيك مرتد — %' and not exists (select 1 from opn o where o.supplier_id = e.supplier_id and e.description = 'رصيد افتتاحي — ' || o.reference)
       and not (e.movement_id is null and (e.description like 'أصل ثابت على الحساب — %' or e.description like 'مصروف على الحساب — %'))
    union all
    select r.supplier_id, r.id, 'reception', r.description, null, 'من الاستقبال — ' || r.description, (r.created_at at time zone 'Africa/Cairo')::date, r.created_at, r.v from rec r where r.v > 0
    union all
    -- the supplier gave money back: that much of what we had with them is used
    select a.supplier_id, a.id, 'refund', 'تحصيل رصيد من المورد (' || a.reference || ')', null, 'تحصيل رصيد من المورد (' || a.reference || ')', (a.done at time zone 'Africa/Cairo')::date, a.done, a.amount from act a where a.kind = 'supplier_refund' and a.status = 'approved'),
  paid as (
    select a.supplier_id, 'action'::text source, a.id, a.done, a.reference label, a.amount from act a where a.kind = 'supplier_payment' and a.status = 'approved' and not a.bounced
    union all
    select e.supplier_id, case when e.description like 'رصيد افتتاحي%' then 'opening' else 'event' end, e.id, e.created_at, e.description, -e.amount from ev e where e.amount < 0 and e.description not like 'مرتجع للمورد%'),
  put as (   -- a payment on a debt somebody named, or the entry that settled one invoice against the platforms
    select p.supplier_id, p.source, p.id, p.done, p.label, k.target, k.amount from paid p join lk k on k.action_id = p.id or k.event_id = p.id
    union all
    select p.supplier_id, p.source, p.id, p.done, p.label, f.receipt_id, f.amount from paid p join clinic_finance.supplier_offset_rows() f on f.event_id = p.id)
  select c.supplier_id, 'charge', c.id, c.kind, c.title, c.reference, c.label, c.day, c.at, c.amount, c.kind, c.id from charge c
  union all
  select b.supplier_id, 'credit', coalesce(b.receipt, b.ev), 'return', null, null, 'مرتجع', (b.done at time zone 'Africa/Cairo')::date, b.done, b.amount, 'action', b.id from back b
  union all
  select p.supplier_id, 'credit', p.target, 'payment', null, null, p.label, (p.done at time zone 'Africa/Cairo')::date, p.done, p.amount, p.source, p.id from put p
  union all
  select p.supplier_id, 'credit', null, 'free', null, null, p.label, (p.done at time zone 'Africa/Cairo')::date, p.done, p.amount - x.s, p.source, p.id
    from paid p cross join lateral (select coalesce(sum(u.amount), 0) s from put u where u.source = p.source and u.id = p.id) x where p.amount <> x.s
  union all
  select r.supplier_id, 'credit', null, 'free', null, null, 'من الاستقبال — ' || r.description, (r.created_at at time zone 'Africa/Cairo')::date, r.created_at, -r.v, 'reception', r.id from rec r where r.v < 0
  union all
  select a.supplier_id, 'held', k.target, 'request', null, null, a.reference, (a.created_at at time zone 'Africa/Cairo')::date, a.created_at, k.amount, 'action', a.id
    from act a join lk k on k.action_id = a.id where a.kind = 'supplier_payment' and a.status = 'pending'
  union all
  select a.supplier_id, 'held', null, 'request', null, null, a.reference, (a.created_at at time zone 'Africa/Cairo')::date, a.created_at, a.amount - x.s, 'action', a.id
    from act a cross join lateral (select coalesce(sum(k.amount), 0) s from lk k where k.action_id = a.id) x where a.kind = 'supplier_payment' and a.status = 'pending' and a.amount <> x.s
  union all
  select q.supplier_id, 'held', coalesce(i.receipt_id, i.opening_id, i.choice_id), 'drawer', null, null, q.reason, (q.requested_at at time zone 'Africa/Cairo')::date, q.requested_at, i.amount, 'drawer', q.id
    from clinic_finance.drawer_request_invoices i join clinic_finance.drawer_requests q on q.id = i.request_id
   where q.status in ('pending', 'first_ok', 'approved') and q.supplier_id is not null and (p_supplier is null or q.supplier_id = p_supplier)
$$;
revoke all on function clinic_finance.supplier_ledger(uuid) from public, anon, authenticated;

-- one row per debt, from the ledger. left_ = the debt − what was put on it; open = what a new request may still take. Money nobody put on a debt, and anything taken over a debt's value,
-- goes to the oldest first, so for every supplier: sum(open) = what we owe − what waiting requests hold, and never below zero
create function clinic_finance.supplier_debts(p_supplier uuid default null) returns table(supplier_id uuid, id uuid, kind text, title text, reference text, label text, day date, at timestamptz, total numeric,
  returns numeric, paid numeric, reserved numeric, left_ numeric, open numeric, ord bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  with g as materialized (select * from clinic_finance.supplier_ledger(p_supplier)),
  c as (select g.supplier_id, g.line_id id, g.kind, g.title, g.reference, g.label, g.day, g.at, g.amount from g where g.side = 'charge'),
  t as (select g.supplier_id, g.line_id id, coalesce(sum(g.amount) filter (where g.side = 'credit' and g.kind = 'return'), 0) ret, coalesce(sum(g.amount) filter (where g.side = 'credit' and g.kind <> 'return'), 0) pd,
               coalesce(sum(g.amount) filter (where g.side = 'held'), 0) hd from g where g.side <> 'charge' and g.line_id is not null group by g.supplier_id, g.line_id),
  l as (
    select c.*, coalesce(t.ret, 0) ret, coalesce(t.pd, 0) pd, coalesce(t.hd, 0) hd, c.amount - coalesce(t.ret, 0) - coalesce(t.pd, 0) - coalesce(t.hd, 0) raw,
           row_number() over (partition by c.supplier_id order by case c.kind when 'refund' then 0 when 'opening' then 1 else 2 end, c.day, c.at, c.id) o
      from c left join t on t.supplier_id = c.supplier_id and t.id = c.id),
  spare as (   -- what no debt took: free money, a part taken over a debt's value, and money put on a debt that is not here
    select u.supplier_id, sum(u.v) v from (
      select g.supplier_id, g.amount v from g where g.side <> 'charge' and not exists (select 1 from c where c.supplier_id = g.supplier_id and c.id = g.line_id)
      union all select l.supplier_id, -l.raw from l where l.raw < 0) u group by u.supplier_id),
  run as (select l.*, greatest(l.raw, 0) avail, sum(greatest(l.raw, 0)) over (partition by l.supplier_id order by l.o) cum, coalesce(s.v, 0) spare from l left join spare s on s.supplier_id = l.supplier_id)
  select r.supplier_id, r.id, r.kind, r.title, r.reference, r.label, r.day, r.at, r.amount, r.ret, r.pd, r.hd, r.amount - r.ret - r.pd, least(r.avail, greatest(r.cum - r.spare, 0)), r.o from run r
$$;
revoke all on function clinic_finance.supplier_debts(uuid) from public, anon, authenticated;

create function clinic_finance.supplier_debt_open(p_supplier uuid, p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select d.open from clinic_finance.supplier_debts(p_supplier) d where d.id = p_id), 0) $$;
revoke all on function clinic_finance.supplier_debt_open(uuid, uuid) from public, anon, authenticated;

insert into clinic_finance.supplier_ledger_saved_defs(name, def, acl) select f, pg_get_functiondef(to_regprocedure(f)), (select p.proacl from pg_proc p where p.oid = to_regprocedure(f)) from unnest(array['clinic_finance.legacy_supplier_balance(uuid)', 'clinic_finance.supplier_balance(uuid)',
  'clinic_finance.supplier_open_lines(uuid)', 'clinic_finance.supplier_credit_rows()', 'clinic_finance.supplier_credit_of(uuid)', 'clinic_finance.supplier_credit_label(uuid)', 'clinic_finance.supplier_line_rows()',
  'clinic_finance.supplier_free_rows()', 'clinic_finance.supplier_page(uuid)', 'clinic_finance.supplier_statement_rows(uuid)', 'clinic_finance.supplier_pay_before_wht(text,jsonb)', 'public.clinic_finance_supplier_pay(text,jsonb)',
  'clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 'clinic_finance.drawer_row_merge(jsonb)', 'public.clinic_finance_drawer_request(text,jsonb)']) with ordinality t(f, o) order by o;

-- the balance and the list of debts read the same rows now. A replaced function keeps the rights it has
-- grant-decision: clinic_finance.supplier_balance
-- grant-decision: clinic_finance.supplier_open_lines
-- grant-decision: clinic_finance.supplier_credit_rows
-- grant-decision: clinic_finance.supplier_credit_of
-- grant-decision: clinic_finance.supplier_credit_label
-- grant-decision: clinic_finance.supplier_line_rows
-- grant-decision: clinic_finance.supplier_free_rows
create or replace function clinic_finance.supplier_balance(p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(case g.side when 'charge' then g.amount when 'credit' then -g.amount else 0 end), 0) from clinic_finance.supplier_ledger(p_id) g where p_id is not null $$;
drop function clinic_finance.legacy_supplier_balance(uuid);   -- the old formula: nothing else read it, and it is kept for the rollback

create or replace function clinic_finance.supplier_open_lines(p_supplier uuid) returns table(id uuid, kind text, reference text, day date, open numeric, ord bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  select d.id, d.kind, case d.kind when 'opening' then 'رصيد افتتاحي (حتى ' || to_char(d.day, 'DD/MM/YYYY') || ')' else d.label end, d.day, d.open, row_number() over (order by d.ord)
    from clinic_finance.supplier_debts(p_supplier) d where p_supplier is not null and d.open > 0 $$;

-- every debt that is neither an invoice of the store nor the opening balance. paid and reserved are what was put on it by name
create or replace function clinic_finance.supplier_credit_rows() returns table(id uuid, supplier_id uuid, kind text, title text, reference text, label text, day date, at timestamptz, total numeric, paid numeric, reserved numeric, open numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select d.id, d.supplier_id, d.kind, d.title, d.reference, d.label, d.day, d.at, d.total, d.returns + d.paid, d.reserved, d.left_ - d.reserved from clinic_finance.supplier_debts(null) d where d.kind not in ('invoice', 'opening') $$;
create or replace function clinic_finance.supplier_credit_of(p_id uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select k.supplier_id from clinic_finance.supplier_credit_rows() k where k.id = p_id $$;
create or replace function clinic_finance.supplier_credit_label(p_id uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select k.label from clinic_finance.supplier_credit_rows() k where p_id is not null and k.id = p_id $$;

-- a payment may name any of those debts, so choice_id is no longer only a device or maintenance choice: a check on insert takes the place of the foreign key
create function clinic_finance.supplier_choice_check() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.choice_id is not null and clinic_finance.supplier_credit_of(new.choice_id) is null then raise exception 'هذا الدين غير مسجل على أي مورد' using errcode = '23503'; end if;
  return new;
end $$;
revoke all on function clinic_finance.supplier_choice_check() from public, anon, authenticated;
do $$ declare t text; begin
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('alter table clinic_finance.%I drop constraint %I', t, t || '_choice_id_fkey');
    execute format('create trigger supplier_choice_check before insert or update of choice_id on clinic_finance.%I for each row execute function clinic_finance.supplier_choice_check()', t);
  end loop;
end $$;

create or replace function clinic_finance.supplier_line_rows() returns table(supplier_id uuid, id uuid, kind text, reference text, day date, total numeric, returns numeric, paid numeric, reserved numeric, left_ numeric, no text, has_doc boolean, document_url text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select d.supplier_id, d.id, d.kind, d.label, d.day, d.total, d.returns, d.paid, d.reserved, d.left_, i.no, coalesce(i.has_doc, false), coalesce(i.document_url, '')
    from clinic_finance.supplier_debts(null) d left join clinic_finance.supplier_invoice_rows() i on i.id = d.id and d.kind = 'invoice' $$;
create or replace function clinic_finance.supplier_free_rows() returns table(supplier_id uuid, kind text, id uuid, at timestamptz, label text, method text, full_amount numeric, amount numeric, can_link boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  select g.supplier_id, case g.source when 'action' then 'action' else 'event' end, g.source_id, g.at, g.label, a.method, coalesce(a.amount, -e.amount, g.amount), g.amount,
         g.source in ('action', 'event') and not exists (select 1 from clinic_finance.supplier_payment_invoices z where g.source_id in (z.action_id, z.event_id))
    from clinic_finance.supplier_ledger(null) g left join clinic_finance.supplier_actions a on g.source = 'action' and a.id = g.source_id left join clinic_finance.supplier_events e on g.source in ('event', 'opening') and e.id = g.source_id
   where g.side = 'credit' and g.line_id is null $$;

do $do$
declare f record; r record; d text; n int;
begin
  create temp table supplier_ledger_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into supplier_ledger_patch(fn, n, a, b) values
    -- everything that moves the balance is a line or free money now, so nothing is left for «other»
    ('clinic_finance.supplier_page(uuid)', 1, $a$if other_ <> explained then$a$, $b$if other_ = 0 then other_rows := '[]'::jsonb; elsif other_ <> explained then$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$left join clinic_finance.asset_classifications ch on ch.id = a.choice_id$a$, $b$left join clinic_finance.supplier_credit_rows() ch on ch.id = a.choice_id$b$),
    -- the most a request may take from one debt
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$      if part > cap then raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)'$a$, $b$      cap := clinic_finance.supplier_debt_open(sup, rid);
      if part > cap then raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)'$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$    return r || jsonb_build_object('open_total',$a$, $b$    r := jsonb_set(r, '{invoices}', (select coalesce(jsonb_agg(e || jsonb_build_object('can_pay', coalesce(l.open, 0)) order by o), '[]')
                                         from jsonb_array_elements(coalesce(r->'invoices', '[]')) with ordinality t(e, o) left join clinic_finance.supplier_open_lines(sup) l on l.id = (e->>'id')::uuid));
    return r || jsonb_build_object('open_total',$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$    if part > coalesce(left_, 0) then$a$, $b$    left_ := clinic_finance.supplier_debt_open(q.supplier_id, target);
    if part > coalesce(left_, 0) then$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$left join clinic_finance.asset_classifications ch on ch.id = i.choice_id$a$, $b$left join lateral (select k.id, k.title as name, k.kind as choice, coalesce(k.reference, k.title) as supplier_ref from clinic_finance.supplier_credit_rows() k where k.id = i.choice_id) ch on true$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$from (select v.id, 'invoice'::text kind, null::text title, v.reference, coalesce(v.invoice_date, (v.received_at at time zone 'Africa/Cairo')::date) as day, v.remaining - v.reserved as open
                      from clinic_finance.supplier_invoice_rows() v where v.supplier_id = sup
                    union all
                    select a.id, 'opening', null, 'رصيد افتتاحي', (a.payload->>'as_of')::date, clinic_finance.supplier_opening_open(a.id)
                      from clinic_finance.supplier_actions a where clinic_finance.supplier_opening_of(a.id) = sup
                    union all
                    select k.id, k.kind, k.title, k.reference, k.day, k.open from clinic_finance.supplier_credit_rows() k where k.supplier_id = sup) z) l$a$, $b$from clinic_finance.supplier_debts(sup) z) l$b$);
  for f in select p.fn from supplier_ledger_patch p group by p.fn loop
    d := pg_get_functiondef(to_regprocedure(f.fn));
    for r in select * from supplier_ledger_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % وُجدت % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  drop table supplier_ledger_patch;
end $do$;
update clinic_finance.supplier_ledger_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(s.name));

-- nobody's balance moves, and the two sides agree for every supplier. If not, nothing of this file stays
do $$ declare r record; begin
  for r in select b.id, b.v old_, clinic_finance.supplier_balance(b.id) new_, (select coalesce(sum(o.open), 0) from clinic_finance.supplier_open_lines(b.id) o) open_,
                  (select coalesce(sum(g.amount), 0) from clinic_finance.supplier_ledger(b.id) g where g.side = 'held') held from supplier_ledger_before b loop
    if r.new_ is distinct from r.old_ then raise exception 'سيتغيّر رصيد مورد (%): لا يمكن التطبيق', r.id; end if;
    if r.open_ <> greatest(r.new_ - r.held, 0) then raise exception 'المفتوح غير مطابق للرصيد لمورد (%)', r.id; end if;
  end loop;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare p jsonb; r jsonb; x jsonb; m text; n int; begin
  p := pg_temp.page(); x := pg_temp.row_(p, 'open', 'urgent');
  insert into sol_res values ('03 the balance did not move, every debt is in one list, and the list equals the balance', pg_temp.bal() = 350 and pg_temp.sum_open() = 350 and (x->>'left')::numeric = 150
    and (p->>'other')::numeric = 0 and p->'other_rows' = '[]' and (p->>'free_total')::numeric = 100, coalesce(p->>'error', p->>'other_rows'));
  r := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'context', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into sol_res values ('04 the payment window: the invoice shows 300 for linking and 200 for paying, because 100 was paid before', (r->>'open_total')::numeric = 350
    and exists (select 1 from jsonb_array_elements(r->'invoices') i where i->>'id' = pg_temp.id_('inv2') and (i->>'open')::numeric = 300 and (i->>'can_pay')::numeric = 200), coalesce(r->>'error', r->>'invoices'));
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('inv2', 250)));
  insert into sol_res values ('05 more than what is left is refused', r->>'error' like 'المبلغ أكبر من الباقي%', r::text);
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('urgent', 150)), '{"reference": "T-SOL-1"}');
  insert into sol_res values ('06 the urgent purchase is asked for: held, the two sides still agree', r ? 'id' and pg_temp.sum_open() = 200 and pg_temp.agrees(pg_temp.id_('sup')::uuid), r::text);
  m := pg_temp.approve(r->>'id'); p := pg_temp.page();
  insert into sol_res values ('07 approved: it is settled, 200 left, the payment and the statement say for what', m = 'ok' and pg_temp.bal() = 200 and pg_temp.sum_open() = 200 and pg_temp.row_(p, 'settled', 'urgent') is not null
    and p#>>'{payments,0,for}' = 'شراء عاجل تجربة' and exists (select 1 from clinic_finance.supplier_statement_rows(pg_temp.id_('sup')::uuid) z where z.label like 'سداد على فواتير شراء عاجل تجربة%'), m || ' ' || (p->>'payments'));
  r := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'link_old', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'kind', 'event', 'id', pg_temp.id_('old'), 'invoices', jsonb_build_array(pg_temp.inv('inv2', 100))));
  insert into sol_res values ('08 the old payment is linked to its invoice: nothing else moves', r->>'linked' is not null and pg_temp.bal() = 200 and pg_temp.sum_open() = 200 and (pg_temp.page()->>'free_total')::numeric = 0, r::text);
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('inv2', 200)), jsonb_build_object('method', 'cheque', 'reference', 'T-SOL-2', 'cheque', jsonb_build_object('no', 'T-SOL-9', 'bank', 'بنك تجربة', 'due_date', (now() at time zone 'Africa/Cairo')::date, 'payee', 'مورد تجربة')));
  m := pg_temp.approve(r->>'id');
  insert into sol_res values ('09 paid by cheque: nothing left', m = 'ok' and pg_temp.bal() = 0 and pg_temp.sum_open() = 0, m || r::text);
  r := pg_temp.as_('boss', 'clinic_finance_supplier_pay', 'cheque_bounce', jsonb_build_object('id', r->>'id', 'note', 'رصيد غير كاف'));
  insert into sol_res values ('10 the cheque came back: the invoice is open again with 200, once', pg_temp.bal() = 200 and pg_temp.sum_open() = 200 and (pg_temp.row_(pg_temp.page(), 'open', 'inv2')->>'left')::numeric = 200, r::text);
  r := pg_temp.ask(120, jsonb_build_array(pg_temp.inv('inv2', 120)));
  insert into sol_res values ('11 asked for from the drawer: held once, and the drawer offers what is left', r ? 'id' and pg_temp.sum_open() = 80 and pg_temp.agrees(pg_temp.id_('sup')::uuid) and pg_temp.left_('inv2') = 80, coalesce(r->>'error', '') || pg_temp.left_('inv2'));
  insert into sol_res values ('12 a supplier who owes us: no open debt, nothing to pay', clinic_finance.supplier_balance(pg_temp.id_('sup2')::uuid) = -80 and pg_temp.sum_open('sup2') = 0 and (pg_temp.page('sup2')->>'free_total')::numeric = 80, '');
  begin insert into clinic_finance.supplier_payment_invoices(event_id, choice_id, amount, created_by) values (pg_temp.id_('old')::uuid, gen_random_uuid(), 1, pg_temp.id_('maker')::uuid); m := 'accepted'; exception when others then m := sqlerrm; end;
  insert into sol_res values ('13 a payment cannot name a debt that does not exist', m = 'هذا الدين غير مسجل على أي مورد', m);
  select count(*) into n from public.inventory_suppliers v where not pg_temp.agrees(v.id);
  insert into sol_res values ('14 every real supplier: open debts + held = what we owe', n = 0, n || ' differ');
  select count(*) into n from jsonb_array_elements(clinic_finance.supplier_list_rows()) z where (z->>'other')::numeric <> 0 or (z->>'balance')::numeric <> clinic_finance.supplier_balance((z->>'id')::uuid);
  insert into sol_res values ('15 the suppliers list reads the same numbers, with nothing unexplained', n = 0, n || ' differ');
  select count(*) into n from public.inventory_suppliers v where (select coalesce(sum(z.debit - z.credit), 0) from clinic_finance.supplier_statement_rows(v.id) z) <> clinic_finance.supplier_balance(v.id);
  insert into sol_res values ('16 every statement still ends at the balance', n = 0, n || ' differ');
end $$;
insert into sol_res select '17 what was in the books before is untouched: ledger, journal, drawers and safes, open shifts', pg_temp.books() = b, b || ' -> ' || pg_temp.books() from _books;
-- a debt this file made payable was paid by name: the rollback refuses until that link is gone. Here the link goes, to show the exact way back
delete from clinic_finance.supplier_payment_invoices where choice_id = pg_temp.id_('urgent')::uuid;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; t text; begin
  if to_regclass('clinic_finance.supplier_ledger_saved_defs') is null then raise exception 'الملف 20270103302000 غير مطبّق'; end if;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('select 1 from clinic_finance.%I z where z.choice_id is not null and not exists (select 1 from clinic_finance.asset_classifications c where c.id = z.choice_id) limit 1', t) into r;
    if r is not null then raise exception 'يوجد سداد مسجّل على دين ليس جهازًا ولا صيانة: تراجع عنه أولًا'; end if;
  end loop;
  for r in select * from clinic_finance.supplier_ledger_saved_defs where new_md5 is not null loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% تغيّرت بعد هذا الملف: تراجع عن الأحدث أولًا', r.name; end if;
  end loop;
  for r in select * from clinic_finance.supplier_ledger_saved_defs order by ord loop execute r.def; end loop;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('drop trigger supplier_choice_check on clinic_finance.%I', t);
    execute format('alter table clinic_finance.%I add constraint %I foreign key (choice_id) references clinic_finance.asset_classifications(id)', t, t || '_choice_id_fkey');
  end loop;
  -- the old formula comes back with exactly the rights it had
  if (select d.acl from clinic_finance.supplier_ledger_saved_defs d where d.name = 'clinic_finance.legacy_supplier_balance(uuid)') is not null then
  for r in select distinct x.grantee::regrole::text who from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x where p.oid = to_regprocedure('clinic_finance.legacy_supplier_balance(uuid)') and x.grantee not in (0, p.proowner) loop
    execute 'revoke all on function clinic_finance.legacy_supplier_balance(uuid) from ' || r.who; end loop;
  revoke all on function clinic_finance.legacy_supplier_balance(uuid) from public, anon, authenticated;
  for r in select case when x.grantee = 0 then 'public' else x.grantee::regrole::text end who from clinic_finance.supplier_ledger_saved_defs d, aclexplode(d.acl) x where d.name = 'clinic_finance.legacy_supplier_balance(uuid)' loop
    execute 'grant execute on function clinic_finance.legacy_supplier_balance(uuid) to ' || r.who; end loop;
  end if;
end $$;
drop function clinic_finance.supplier_choice_check();
drop function clinic_finance.supplier_debt_open(uuid, uuid);
drop function clinic_finance.supplier_debts(uuid);
drop function clinic_finance.supplier_ledger(uuid);
drop table clinic_finance.supplier_ledger_saved_defs;
-- <<< rollback <<<
insert into sol_res select '18 the rollback gives every body back byte for byte, same rights', (select j from sol_keep where k = 'defs') = pg_temp.defs(), coalesce((select string_agg(coalesce(a.key, b.key), ' ') from jsonb_each_text((select j from sol_keep where k = 'defs')) a full join jsonb_each_text(pg_temp.defs()) b on a.key = b.key where a.value is distinct from b.value), '');
select chk, ok, detail from sol_res union all select '99 all', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from sol_res order by 1;
rollback;
