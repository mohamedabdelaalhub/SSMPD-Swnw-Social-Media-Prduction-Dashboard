-- One page per supplier (owner 2026-12-24 «موافق، ابني صفحة المورد و«اللي علينا واللي لينا»»; drawings approved the same day).
--   public.clinic_finance_supplier_page(action, payload): list / page (read only) and save / file_add / file_remove (the new fields only, each with an audit row).
--   * The official balance is clinic_finance.supplier_balance. What is left on the invoices and the opening balance, less the payments no invoice knows, is
--     shown beside it; whatever else moves the balance (a refund, a charge, a rounding) comes back in «other» with its lines, never hidden.
--   * New, optional: credit days, address, bank account (clinic_finance.supplier_profiles, not the store's supplier table: its rows are readable by the store),
--     and files in the existing private bucket payment-proofs under suppliers/ (no public link). A due date exists only when the credit days are set.
--   * Who: the finance view, and a person who sees the main branch, as the suppliers list today. The bank account: only who may ask for a supplier payment.
--   * «Held» = what waiting requests take: payment requests, and drawer requests not paid yet. It is read through the functions «طلب سداد مورد» reads
--     (supplier_invoice_rows, supplier_opening_reserved, drawer_row_merge), so the page is right with or without 20261224390000 (a drawer payment names its invoice).
-- Nothing existing is changed: no table altered, no function replaced, nothing posted.
-- Rollback: supabase/rollbacks/20261224400000_supplier_page.rollback.sql — live dry-run: tests/supplier-page-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.supplier_profiles') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_finance.supplier_balance(uuid)', 'clinic_finance.supplier_invoice_rows()', 'clinic_finance.supplier_action_rows()', 'clinic_finance.supplier_statement_rows(uuid)',
      'clinic_finance.supplier_opening_open(uuid)', 'clinic_finance.supplier_opening_reserved(uuid)', 'clinic_finance.supplier_wht_amount(uuid)', 'clinic_finance.sees_default_branch()', 'clinic_finance.drawer_row_merge(jsonb)',
      'clinic_finance.allowed(text)', 'clinic_finance.require_access(text)', 'public.inventory_location_can(uuid,text)', 'public.inventory_can_manage()', 'public.inventory_save_supplier(uuid,text,text,text,boolean)', 'public.is_supervisor()'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
  if to_regclass('clinic_finance.drawer_requests') is null or to_regclass('clinic_finance.supplier_cheques') is null or to_regclass('clinic_finance.supplier_return_batches') is null then
    raise exception 'مكونات حسابات الموردين ناقصة'; end if;
  if not exists (select 1 from storage.buckets where id = 'payment-proofs' and not public) then raise exception 'مخزن الصور الخاص مش موجود'; end if;
end $$;
-- >>> body >>>
create table clinic_finance.supplier_profiles(
  supplier_id uuid primary key references public.inventory_suppliers(id),
  credit_days int check (credit_days between 0 and 365),
  address text not null default '' check (length(address) <= 300),
  bank_name text not null default '' check (length(bank_name) <= 120),
  bank_holder text not null default '' check (length(bank_holder) <= 160),
  bank_account text not null default '' check (length(bank_account) <= 40),
  revision int not null default 1,
  updated_by uuid not null references public.admins(id),
  updated_at timestamptz not null default now());
alter table clinic_finance.supplier_profiles enable row level security;
revoke all on clinic_finance.supplier_profiles from public, anon, authenticated;

create table clinic_finance.supplier_files(
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid not null references public.inventory_suppliers(id),
  receipt_id uuid references clinic_finance.supplier_receipts(id),
  kind text not null check (kind in ('invoice', 'contract', 'register', 'tax_card', 'other')),
  name text not null check (length(btrim(name)) between 1 and 200),
  path text not null unique,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  removed_by uuid references public.admins(id),
  removed_at timestamptz,
  check ((kind = 'invoice') = (receipt_id is not null)));
create index supplier_files_supplier on clinic_finance.supplier_files(supplier_id) where removed_at is null;
alter table clinic_finance.supplier_files enable row level security;
revoke all on clinic_finance.supplier_files from public, anon, authenticated;

-- may this person write here? A read-only account reads what finance reads and writes nothing, so no button is offered to it.
create function clinic_finance.supplier_page_writer() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(clinic_finance.allowed('create'), false) and not coalesce(public.is_supervisor(), false) $$;
revoke all on function clinic_finance.supplier_page_writer() from public, anon, authenticated;

-- every line we may owe on: each invoice and each approved opening balance we owe. left_ = value − returns − paid (waiting requests are not taken off)
-- an invoice settled by an entry that is not a supplier payment: source supplier_platform_offset, source_id = the receipt (2111 against 2112, once so far). It counts only with the
-- supplier movement that names the entry, which is what the balance reads; once somebody links that movement by hand, the link says it and this row goes.
create function clinic_finance.supplier_offset_rows() returns table(receipt_id uuid, event_id uuid, at timestamptz, amount numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.id, e.id, e.created_at, -e.amount
    from clinic_finance.entries n join clinic_finance.supplier_receipts r on r.id = n.source_id
    join clinic_finance.supplier_events e on e.supplier_id = r.supplier_id and e.movement_id is null and e.amount < 0 and position(n.id::text in e.description) > 0
   where n.source = 'supplier_platform_offset' and -e.amount = (select sum(l.debit) from clinic_finance.lines l where l.entry_id = n.id and l.account = '2111')
     and not exists (select 1 from clinic_finance.supplier_payment_invoices z where z.event_id = e.id)
$$;
revoke all on function clinic_finance.supplier_offset_rows() from public, anon, authenticated;

create function clinic_finance.supplier_line_rows() returns table(supplier_id uuid, id uuid, kind text, reference text, day date, total numeric, returns numeric,
  paid numeric, reserved numeric, left_ numeric, no text, has_doc boolean, document_url text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select i.supplier_id, i.id, 'invoice', i.reference, i.invoice_date, i.total, i.returns, i.paid + coalesce(f.amount, 0), i.reserved, i.remaining - coalesce(f.amount, 0), i.no, i.has_doc, i.document_url
    from clinic_finance.supplier_invoice_rows() i left join clinic_finance.supplier_offset_rows() f on f.receipt_id = i.id
  union all
  select o.supplier_id, o.id, 'opening', 'رصيد افتتاحي', (o.payload->>'as_of')::date, o.amount, 0, o.amount - x.op - x.rs, x.rs, x.op + x.rs, null, false, ''
    from clinic_finance.supplier_actions o
    cross join lateral (select clinic_finance.supplier_opening_open(o.id) op, clinic_finance.supplier_opening_reserved(o.id) rs) x
   where o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
$$;
revoke all on function clinic_finance.supplier_line_rows() from public, anon, authenticated;

-- what was paid and no invoice knows: a payment never linked, or the part of it that was not. The same payments «اربط بالفواتير» lists, except an opening
-- balance the supplier owes us (it is not a payment: it comes back in «other»).
create function clinic_finance.supplier_free_rows() returns table(supplier_id uuid, kind text, id uuid, at timestamptz, label text, method text, full_amount numeric, amount numeric, can_link boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.supplier_id, 'action', a.id, coalesce(a.reviewed_at, a.created_at), a.reference, a.method, a.amount, a.amount - x.s, x.s = 0
    from clinic_finance.supplier_actions a left join clinic_finance.supplier_cheques c on c.action_id = a.id
    cross join lateral (select coalesce(sum(z.amount), 0) s from clinic_finance.supplier_payment_invoices z where z.action_id = a.id) x
   where a.kind = 'supplier_payment' and a.status = 'approved' and coalesce(c.status, 'open') <> 'bounced' and a.amount > x.s
  union all
  select e.supplier_id, 'event', e.id, e.created_at, e.description, null, -e.amount, -e.amount - x.s, x.s = 0
    from clinic_finance.supplier_events e
    cross join lateral (select coalesce(sum(z.amount), 0) s from clinic_finance.supplier_payment_invoices z where z.event_id = e.id) x
   where e.movement_id is null and e.amount < 0 and e.description not like 'مرتجع للمورد%' and e.description not like 'رصيد افتتاحي%' and -e.amount > x.s
     and not exists (select 1 from clinic_finance.supplier_offset_rows() f where f.event_id = e.id)
$$;
revoke all on function clinic_finance.supplier_free_rows() from public, anon, authenticated;

-- one row per supplier. balance = lines − free + other, always
create function clinic_finance.supplier_list_rows() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (select (now() at time zone 'Africa/Cairo')::date today),
  ln as (
    select l.supplier_id, sum(l.left_) lines, sum(l.left_) filter (where t.today - l.day <= 30) a30, sum(l.left_) filter (where t.today - l.day between 31 and 45) a45,
           sum(l.left_) filter (where t.today - l.day > 45) a99, max(t.today - l.day) filter (where l.left_ > 0) oldest,
           sum(l.left_) filter (where l.left_ > 0 and l.day + p.credit_days < t.today) late, count(*) filter (where l.left_ > 0) n, string_agg(l.reference, ' ' order by l.day) refs
      from clinic_finance.supplier_line_rows() l cross join t left join clinic_finance.supplier_profiles p on p.supplier_id = l.supplier_id group by l.supplier_id),
  fr as (select f.supplier_id, sum(f.amount) free, count(*) filter (where f.can_link) can_link from clinic_finance.supplier_free_rows() f group by f.supplier_id),
  pend as (
    select z.supplier_id, sum(z.pay) pay, count(*) n from (
      select a.supplier_id, case when a.kind = 'supplier_payment' then a.amount end pay from clinic_finance.supplier_actions a where a.status = 'pending' and a.supplier_id is not null
      union all
      select d.supplier_id, d.amount from clinic_finance.drawer_requests d where d.kind = 'supplier' and d.status in ('pending', 'first_ok', 'approved')) z group by z.supplier_id),
  lastp as (
    select distinct on (z.supplier_id) z.supplier_id, z.at, z.amount from (
      select a.supplier_id, coalesce(a.reviewed_at, a.created_at) at, a.amount from clinic_finance.supplier_actions a left join clinic_finance.supplier_cheques c on c.action_id = a.id
       where a.kind = 'supplier_payment' and a.status = 'approved' and coalesce(c.status, 'open') <> 'bounced'
      union all
      select e.supplier_id, e.created_at, -e.amount from clinic_finance.supplier_events e
       where e.movement_id is null and e.amount < 0 and e.description not like 'مرتجع للمورد%' and e.description not like 'رصيد افتتاحي%') z
     order by z.supplier_id, z.at desc)
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'active', s.active, 'balance', b.v, 'lines', coalesce(ln.lines, 0), 'a30', coalesce(ln.a30, 0), 'a45', coalesce(ln.a45, 0),
           'a99', coalesce(ln.a99, 0), 'oldest', ln.oldest, 'late', coalesce(ln.late, 0), 'open_count', coalesce(ln.n, 0), 'free', coalesce(fr.free, 0), 'can_link', coalesce(fr.can_link, 0),
           'other', b.v - coalesce(ln.lines, 0) + coalesce(fr.free, 0), 'pending_pay', coalesce(pend.pay, 0), 'pending', coalesce(pend.n, 0),
           'last_at', lastp.at, 'last_amount', lastp.amount, 'refs', coalesce(ln.refs, '')) order by s.name), '[]'::jsonb)
    from public.inventory_suppliers s cross join lateral (select coalesce(clinic_finance.supplier_balance(s.id), 0) v) b
    left join ln on ln.supplier_id = s.id left join fr on fr.supplier_id = s.id left join pend on pend.supplier_id = s.id left join lastp on lastp.supplier_id = s.id
   where s.active or b.v <> 0 or ln.supplier_id is not null or fr.supplier_id is not null or lastp.supplier_id is not null
$$;
revoke all on function clinic_finance.supplier_list_rows() from public, anon, authenticated;

create function clinic_finance.supplier_page(p_supplier uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s public.inventory_suppliers%rowtype; pr clinic_finance.supplier_profiles%rowtype; today date := (now() at time zone 'Africa/Cairo')::date; me uuid := public.my_admin_id();
  w boolean := clinic_finance.supplier_page_writer(); bal numeric; lines_ numeric; free_ numeric; other_ numeric; other_rows jsonb; explained numeric; res jsonb;
begin
  select * into s from public.inventory_suppliers where id = p_supplier;
  if not found then raise exception 'المورد مش موجود'; end if;
  select * into pr from clinic_finance.supplier_profiles where supplier_id = s.id;
  bal := coalesce(clinic_finance.supplier_balance(s.id), 0);
  select coalesce(sum(l.left_), 0) into lines_ from clinic_finance.supplier_line_rows() l where l.supplier_id = s.id;
  select coalesce(sum(f.amount), 0) into free_ from clinic_finance.supplier_free_rows() f where f.supplier_id = s.id;
  other_ := bal - lines_ + free_;
  -- what else moved the balance, line by line: everything of the statement that is not an invoice, a return, a payment, a bounced cheque or the opening balance already in the lines
  select coalesce(jsonb_agg(jsonb_build_object('day', x.day, 'label', x.label, 'amount', x.debit - x.credit) order by x.at), '[]'::jsonb), coalesce(sum(x.debit - x.credit), 0)
    into other_rows, explained
    from clinic_finance.supplier_statement_rows(s.id) x
   where (x.kind in ('refund', 'reception', 'adjust')
       or (x.kind = 'charge' and x.label not like 'شيك مرتد%' and not exists (select 1 from clinic_finance.supplier_actions o where o.supplier_id = s.id and o.kind = 'supplier_opening'
             and o.status = 'approved' and o.payload->>'direction' = 'payable' and x.label = 'رصيد افتتاحي — ' || o.reference))
       or (x.kind = 'unlinked' and exists (select 1 from clinic_finance.supplier_events e where e.id = x.ref and e.description like 'رصيد افتتاحي%')));
  if other_ <> explained then other_rows := other_rows || jsonb_build_array(jsonb_build_object('day', today, 'label', 'فرق مالوش تفصيل', 'amount', other_ - explained)); end if;

  res := jsonb_build_object('today', today, 'balance', bal, 'lines', lines_, 'free_total', free_, 'other', other_, 'other_rows', other_rows,
    'can_create', w, 'can_review', coalesce(clinic_finance.allowed('review'), false) and w,
    'can_invoice', w and s.active and coalesce(public.inventory_location_can('00000000-0000-4000-8000-000000000001', 'manage'), false),
    'can_return', w and exists (select 1 from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = r.order_id
         and m.movement_type = 'receipt' and m.created_at = r.created_at where r.supplier_id = s.id and public.inventory_location_can(m.location_id, 'manage')),
    'supplier', jsonb_build_object('id', s.id, 'name', s.name, 'active', s.active, 'phone', coalesce(s.phone, ''), 'notes', coalesce(s.notes, ''), 'tax_no', coalesce(s.tax_registration_no, ''),
      'address', coalesce(pr.address, ''), 'credit_days', pr.credit_days, 'revision', coalesce(pr.revision, 0), 'can_bank', w,
      'bank', case when w then jsonb_build_object('name', coalesce(pr.bank_name, ''), 'holder', coalesce(pr.bank_holder, ''), 'account', coalesce(pr.bank_account, '')) end));

  -- the invoices and the opening balance: open ones, oldest first; settled ones with when, how and by which payment
  res := res || jsonb_build_object(
    'open', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'reference', l.reference, 'day', l.day, 'age', today - l.day, 'due', l.day + pr.credit_days,
                'late', coalesce(today - (l.day + pr.credit_days), 0), 'total', l.total, 'returns', l.returns, 'paid', l.paid, 'reserved', l.reserved, 'left', l.left_) order by l.day, l.no), '[]'::jsonb)
               from clinic_finance.supplier_line_rows() l where l.supplier_id = s.id and l.left_ <> 0),
    'settled', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'reference', l.reference, 'day', l.day, 'total', l.total, 'returns', l.returns, 'paid', l.paid,
                   'at', coalesce(f.at, p.at), 'method', p.method, 'no', p.no, 'ref', p.ref, 'payments', coalesce(p.n, 0), 'platforms', f.at is not null) order by coalesce(f.at, p.at, l.day::timestamptz) desc, l.no desc), '[]'::jsonb)
                  from clinic_finance.supplier_line_rows() l left join clinic_finance.supplier_offset_rows() f on f.receipt_id = l.id
                  left join lateral (select coalesce(a.reviewed_at, a.created_at, e.created_at) at, a.method, ar.no, coalesce(a.reference, e.description) ref, count(*) over () n
                      from clinic_finance.supplier_payment_invoices z left join clinic_finance.supplier_actions a on a.id = z.action_id left join clinic_finance.supplier_events e on e.id = z.event_id
                      left join clinic_finance.supplier_cheques c on c.action_id = z.action_id left join clinic_finance.supplier_action_rows() ar on ar.id = z.action_id
                     where coalesce(z.receipt_id, z.opening_id) = l.id and (z.event_id is not null or (a.status = 'approved' and coalesce(c.status, 'open') <> 'bounced'))
                     order by 1 desc limit 1) p on true
                 where l.supplier_id = s.id and l.left_ = 0 and l.total > 0),
    'free', (select coalesce(jsonb_agg(jsonb_build_object('kind', f.kind, 'id', f.id, 'at', f.at, 'label', f.label, 'method', f.method, 'full', f.full_amount, 'amount', f.amount,
                'can_link', f.can_link) order by f.at desc), '[]'::jsonb) from clinic_finance.supplier_free_rows() f where f.supplier_id = s.id),
    'payments', (select coalesce(jsonb_agg(q.j order by q.at desc), '[]'::jsonb) from (
        select coalesce(a.reviewed_at, a.created_at) at, jsonb_build_object('id', a.id, 'at', coalesce(a.reviewed_at, a.created_at), 'method', a.method, 'reference', a.reference, 'amount', a.amount,
                 'no', ar.no, 'voucher', true, 'wht', clinic_finance.supplier_wht_amount(a.id), 'cheque', c.cheque_no, 'bounced', coalesce(c.status = 'bounced', false), 'for', x.refs) j
          from clinic_finance.supplier_actions a left join clinic_finance.supplier_cheques c on c.action_id = a.id left join clinic_finance.supplier_action_rows() ar on ar.id = a.id
          join lateral (select string_agg(coalesce(r.reference, 'الرصيد الافتتاحي'), '، ' order by r.invoice_date, r.reference) refs, count(*) n
                          from clinic_finance.supplier_payment_invoices z left join clinic_finance.supplier_receipts r on r.id = z.receipt_id where z.action_id = a.id) x on x.n > 0
         where a.supplier_id = s.id and a.kind = 'supplier_payment' and a.status = 'approved'
        union all
        select e.created_at, jsonb_build_object('id', e.id, 'at', e.created_at, 'method', null, 'reference', e.description, 'amount', -e.amount, 'no', null, 'voucher', false, 'wht', 0,
                 'cheque', null, 'bounced', false, 'for', x.refs)
          from clinic_finance.supplier_events e
          join lateral (select string_agg(coalesce(r.reference, 'الرصيد الافتتاحي'), '، ' order by r.invoice_date, r.reference) refs, count(*) n
                          from clinic_finance.supplier_payment_invoices z left join clinic_finance.supplier_receipts r on r.id = z.receipt_id where z.event_id = e.id) x on x.n > 0
         where e.supplier_id = s.id) q));

  -- requests: every waiting one, and the refused ones of the last 180 days with the reason
  res := res || jsonb_build_object('requests', (select coalesce(jsonb_agg(q.j order by q.waiting desc, q.at desc), '[]'::jsonb) from (
      select a.status = 'pending' waiting, a.created_at at, jsonb_build_object('id', a.id, 'kind', a.kind, 'status', a.status, 'amount', a.amount, 'at', a.created_at, 'mine', a.created_by = me,
               'for', (select string_agg(coalesce(r.reference, 'الرصيد الافتتاحي'), '، ' order by r.invoice_date, r.reference) from clinic_finance.supplier_payment_invoices z
                         left join clinic_finance.supplier_receipts r on r.id = z.receipt_id where z.action_id = a.id),
               'reason', case when a.status = 'rejected' then nullif(btrim(coalesce(a.review_note, '')), '') end) j
        from clinic_finance.supplier_actions a where a.supplier_id = s.id and a.kind in ('supplier_payment', 'supplier_refund', 'supplier_opening')
         and (a.status = 'pending' or (a.status = 'rejected' and a.created_at > now() - interval '180 days'))
      union all
      select g.status = 'pending', g.at, jsonb_build_object('id', g.id, 'kind', 'supplier_return', 'status', g.status, 'amount', g.amount, 'at', g.at, 'mine', g.mine, 'for', g.refs, 'reason', g.reason, 'batch', g.batch)
        from (select min(a.id::text) id, a.status, min(a.created_at) at, bool_or(a.created_by = me) mine, bool_or(a.payload ? 'batch') batch, sum(round(a.quantity * m.unit_cost, 2)) amount, string_agg(distinct r.reference, '، ') refs,
                     case when a.status = 'rejected' then nullif(btrim(coalesce(max(a.review_note), '')), '') end reason
                from clinic_finance.supplier_actions a join public.inventory_movements m on m.id = a.movement_id
                left join clinic_finance.supplier_receipts r on r.order_id = m.reference_id and m.reference_type = 'purchase' and r.created_at = m.created_at
               where a.supplier_id = s.id and a.kind = 'supplier_return' and (a.status = 'pending' or (a.status = 'rejected' and a.created_at > now() - interval '180 days'))
               group by coalesce(a.payload->>'batch', a.id::text), a.status) g
      union all
      select d.status in ('pending', 'first_ok', 'approved'), d.requested_at, jsonb_build_object('id', d.id, 'kind', 'drawer', 'status', case when d.status in ('pending', 'first_ok') then 'pending' else d.status end,
               'amount', d.amount, 'at', d.requested_at, 'mine', d.requested_by = me,
               'for', (select string_agg(x->>'reference', '، ') from jsonb_array_elements(coalesce(clinic_finance.drawer_row_merge(jsonb_build_object('id', d.id, 'kind', 'supplier'))->'invoices', '[]'::jsonb)) x), 'reason', case when d.status = 'rejected' then nullif(btrim(coalesce(d.review_note, '')), '') end)
        from clinic_finance.drawer_requests d where d.supplier_id = s.id and d.kind = 'supplier'
         and (d.status in ('pending', 'first_ok', 'approved') or (d.status = 'rejected' and d.requested_at > now() - interval '180 days'))) q));

  res := res || jsonb_build_object(
    'returns', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'no', g.no, 'at', g.at, 'amount', g.amount, 'for', g.refs) order by g.at desc), '[]'::jsonb) from (
        select min(a.id::text) id, a.no, min(coalesce(a.reviewed_at, a.created_at)) at, sum(a.amount) amount, string_agg(distinct r.reference, '، ') refs
          from clinic_finance.supplier_action_rows() a left join public.inventory_movements m on m.id = a.movement_id
          left join clinic_finance.supplier_receipts r on r.order_id = m.reference_id and m.reference_type = 'purchase' and r.created_at = m.created_at
         where a.supplier_id = s.id and a.kind = 'supplier_return' and a.status = 'approved' group by a.no) g),
    'cheques', (select coalesce(jsonb_agg(jsonb_build_object('id', c.action_id, 'no', c.cheque_no, 'bank', c.bank_name, 'due_date', c.due_date, 'amount', a.amount, 'status', c.status,
                   'waiting', a.status = 'pending', 'settled_at', c.settled_at) order by (c.status = 'open') desc, c.due_date desc), '[]'::jsonb)
                  from clinic_finance.supplier_cheques c join clinic_finance.supplier_actions a on a.id = c.action_id where a.supplier_id = s.id and c.status <> 'void'),
    'notices', (select coalesce(jsonb_agg(jsonb_build_object('id', n.action_id, 'no', n.notice_no, 'at', n.issued_at, 'rate', n.rate, 'base', n.base, 'amount', n.amount) order by n.issued_at desc), '[]'::jsonb)
                  from clinic_finance.supplier_wht n where n.supplier_id = s.id and n.notice_no is not null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.name, 'unit', i.base_unit, 'day', q.day, 'price', q.unit_cost, 'before', q.before) order by q.day desc, i.name), '[]'::jsonb) from (
        select m.item_id, (m.created_at at time zone 'Africa/Cairo')::date as day, m.unit_cost, lead(m.unit_cost) over (partition by m.item_id order by m.created_at desc, m.id) before,
               row_number() over (partition by m.item_id order by m.created_at desc, m.id) n
          from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = r.order_id and m.movement_type = 'receipt'
           and m.created_at = r.created_at where r.supplier_id = s.id) q join public.inventory_items i on i.id = q.item_id where q.n = 1),
    'files', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'name', f.name, 'path', f.path, 'receipt_id', f.receipt_id, 'at', f.created_at) order by f.created_at desc), '[]'::jsonb)
                from clinic_finance.supplier_files f where f.supplier_id = s.id and f.removed_at is null),
    'invoice_docs', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'reference', l.reference, 'day', l.day, 'url', case when l.has_doc then l.document_url end) order by l.day desc, l.no desc), '[]'::jsonb)
                from clinic_finance.supplier_line_rows() l where l.supplier_id = s.id and l.kind = 'invoice'));
  return res;
end $$;
revoke all on function clinic_finance.supplier_page(uuid) from public, anon, authenticated;

create function public.clinic_finance_supplier_page(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; pr clinic_finance.supplier_profiles%rowtype; f clinic_finance.supplier_files%rowtype; days int; v jsonb; acct text; rc uuid; k text; pth text;
begin
  p := coalesce(p, '{}');
  -- who may add suppliers, whatever store is selected (staff request 30): the check public.inventory_save_supplier makes, and the names it lets them read. No finance figure here
  if p_action = 'rights' then
    if public.my_admin_id() is null or not coalesce(public.inventory_can_manage(), false) or public.is_supervisor() then return jsonb_build_object('can_add', false); end if;
    return jsonb_build_object('can_add', true, 'suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'phone', s.phone, 'notes', s.notes, 'active', s.active) order by s.name), '[]') from public.inventory_suppliers s));
  end if;
  me := clinic_finance.require_access('view');
  if not clinic_finance.sees_default_branch() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;

  if p_action = 'list' then
    v := clinic_finance.supplier_list_rows();
    return jsonb_build_object('today', (now() at time zone 'Africa/Cairo')::date, 'suppliers', v,
      'owed', (select coalesce(sum((x->>'balance')::numeric), 0) from jsonb_array_elements(v) x where (x->>'balance')::numeric > 0),
      'owed_to_us', (select coalesce(-sum((x->>'balance')::numeric), 0) from jsonb_array_elements(v) x where (x->>'balance')::numeric < 0));
  end if;

  sup := nullif(p->>'supplier_id', '')::uuid;
  if p_action = 'page' then return clinic_finance.supplier_page(sup); end if;

  if p_action not in ('save', 'file_add', 'file_remove') then raise exception 'إجراء غير معروف'; end if;
  me := clinic_finance.require_access('create');
  if not exists (select 1 from public.inventory_suppliers where id = sup) then raise exception 'المورد مش موجود'; end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-page:' || sup, 0));

  if p_action = 'save' then
    select * into pr from clinic_finance.supplier_profiles where supplier_id = sup;
    if coalesce(pr.revision, 0) <> coalesce((p->>'revision')::int, 0) then raise exception 'حد تاني عدّل بيانات المورد دلوقتي. حدّث الصفحة وجرّب تاني.'; end if;
    if coalesce(btrim(p->>'credit_days'), '') !~ '^[0-9]{0,3}$' then raise exception 'مهلة السداد بالأيام: رقم من 0 لحد 365'; end if;
    days := nullif(btrim(p->>'credit_days'), '')::int;
    if days > 365 then raise exception 'مهلة السداد بالأيام: رقم من 0 لحد 365'; end if;
    acct := upper(regexp_replace(coalesce(p->>'bank_account', ''), '[[:space:]-]', '', 'g'));
    if acct !~ '^[A-Z0-9]{0,40}$' then raise exception 'رقم الحساب: أرقام وحروف إنجليزي بس'; end if;
    if length(btrim(coalesce(p->>'address', ''))) > 300 or length(btrim(coalesce(p->>'bank_name', ''))) > 120 or length(btrim(coalesce(p->>'bank_holder', ''))) > 160 then raise exception 'النص أطول من المسموح'; end if;
    insert into clinic_finance.supplier_profiles(supplier_id, credit_days, address, bank_name, bank_holder, bank_account, updated_by)
      values (sup, days, btrim(coalesce(p->>'address', '')), btrim(coalesce(p->>'bank_name', '')), btrim(coalesce(p->>'bank_holder', '')), acct, me)
      on conflict (supplier_id) do update set credit_days = excluded.credit_days, address = excluded.address, bank_name = excluded.bank_name, bank_holder = excluded.bank_holder,
        bank_account = excluded.bank_account, revision = clinic_finance.supplier_profiles.revision + 1, updated_by = me, updated_at = now();
    -- the audit says the account changed and its last 4 only: the log has more readers than the account
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_data_update', sup, jsonb_build_object(
      'credit_days', jsonb_build_array(pr.credit_days, days), 'address_changed', coalesce(pr.address, '') <> btrim(coalesce(p->>'address', '')),
      'bank_changed', (coalesce(pr.bank_name, ''), coalesce(pr.bank_holder, ''), coalesce(pr.bank_account, '')) is distinct from (btrim(coalesce(p->>'bank_name', '')), btrim(coalesce(p->>'bank_holder', '')), acct),
      'account_end', jsonb_build_array(right(coalesce(pr.bank_account, ''), 4), right(acct, 4))));

  elsif p_action = 'file_add' then
    k := p->>'kind'; pth := coalesce(p->>'path', ''); rc := nullif(p->>'receipt_id', '')::uuid;
    if k is null or k not in ('invoice', 'contract', 'register', 'tax_card', 'other') then raise exception 'اختار نوع المستند'; end if;
    if (k = 'invoice') <> (rc is not null) or (rc is not null and not exists (select 1 from clinic_finance.supplier_receipts where id = rc and supplier_id = sup)) then raise exception 'الفاتورة مش للمورد ده'; end if;
    if pth !~ ('^suppliers/' || sup || '/' || me || '/[A-Za-z0-9._-]{8,80}$') or not exists (select 1 from storage.objects o where o.bucket_id = 'payment-proofs' and o.name = pth) then
      raise exception 'الملف ما اترفعش. جرّب تاني.'; end if;
    insert into clinic_finance.supplier_files(supplier_id, receipt_id, kind, name, path, created_by)
      values (sup, rc, k, left(coalesce(nullif(btrim(p->>'name'), ''), 'مستند'), 200), pth, me) returning * into f;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_file_create', sup, jsonb_build_object('file', f.id, 'kind', k, 'receipt_id', rc));

  else
    update clinic_finance.supplier_files set removed_by = me, removed_at = now() where id = nullif(p->>'id', '')::uuid and supplier_id = sup and removed_at is null returning * into f;
    if not found then raise exception 'المستند مش موجود'; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_file_cancel', sup, jsonb_build_object('file', f.id, 'kind', f.kind, 'receipt_id', f.receipt_id));
  end if;
  return clinic_finance.supplier_page(sup);
end $$;
revoke all on function public.clinic_finance_supplier_page(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_page(text, jsonb) to authenticated;

-- suppliers/<supplier>/<who uploads>/<file> in the private bucket: written by who may write here, into his own folder; read by who may open the supplier's page
create function public.supplier_file_allowed(p_name text, p_write boolean) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if p_name !~ '^suppliers/[0-9a-f-]{36}/[0-9a-f-]{36}/[A-Za-z0-9._-]{8,80}$' or not coalesce(clinic_finance.allowed('view'), false) or not clinic_finance.sees_default_branch() then return false; end if;
  if p_write then return clinic_finance.supplier_page_writer() and split_part(p_name, '/', 3) = public.my_admin_id()::text
    and exists (select 1 from public.inventory_suppliers s where s.id::text = split_part(p_name, '/', 2)); end if;
  -- the upload itself reads the new row back before it is registered: his own folder is readable to him
  return split_part(p_name, '/', 3) = public.my_admin_id()::text or exists (select 1 from clinic_finance.supplier_files f where f.path = p_name and f.removed_at is null);
end $$;
revoke all on function public.supplier_file_allowed(text, boolean) from public, anon;
grant execute on function public.supplier_file_allowed(text, boolean) to authenticated;
create policy supplier_files_insert on storage.objects for insert to authenticated with check (bucket_id = 'payment-proofs' and public.supplier_file_allowed(name, true));
create policy supplier_files_select on storage.objects for select to authenticated using (bucket_id = 'payment-proofs' and public.supplier_file_allowed(name, false));
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
