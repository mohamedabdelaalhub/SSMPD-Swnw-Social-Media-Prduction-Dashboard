-- 20261227140000_supplier_one_list — one table of a supplier's charges and credits, behind both the balance and the list of debts that can be paid
-- (item 5 of the owner's plan of 2026-12-27). Until now the balance read the supplier's movements and the list read invoices, the opening balance and devices on credit only,
-- so an urgent purchase or a debt from the reception was in the balance and could not be paid, and a payment nobody linked left its invoice open.
-- After it, for every supplier: sum of the open debts + what waiting requests hold = what we owe. No balance moves: the file checks every supplier and stops if one would.
-- Needs 20261224400000, 20261224470000 and 20261224480000. Nothing is posted and no record is changed.
-- Rollback: supabase/rollbacks/20261227140000_supplier_one_list.rollback.sql — live dry-run: tests/supplier-one-list-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.supplier_ledger_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is null then raise exception 'طبّق 20261224480000 الأول'; end if;
  foreach t in array array['clinic_finance.supplier_line_rows()', 'clinic_finance.supplier_free_rows()', 'clinic_finance.supplier_credit_rows()', 'clinic_finance.supplier_open_lines(uuid)', 'clinic_finance.supplier_offset_rows()',
      'clinic_finance.legacy_supplier_balance(uuid)', 'clinic_finance.supplier_balance(uuid)', 'clinic_finance.supplier_page(uuid)', 'clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %: طبّق 20261224400000 و20261224470000 و20261224480000 الأول', t; end if;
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
      if n <> r.n then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.ord, f.fn, n; end if;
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
notify pgrst, 'reload schema';
commit;
