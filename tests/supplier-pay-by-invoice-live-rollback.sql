-- Live dry run of 20261216420000_supplier_pay_by_invoice_cheques (step B). Ends in ROLLBACK: nothing is kept.
-- Needs step A (20261216410000) applied first — if it is not, run its body first in the same transaction.
-- Throwaway logins (created here, rolled back): a super admin as the maker and a general manager as the checker (maker ≠ checker).
-- Uses the live suppliers' real invoices; every payment / cheque below is rolled back. Expected: every row of sp_result PASS.
begin;
create temp table sp_result(n serial, step text, ok boolean, note text);
grant all on sp_result to authenticated;
grant usage, select on sequence sp_result_n_seq to authenticated;
-- >>> body >>>
do $$
begin
  if to_regclass('clinic_finance.supplier_payment_invoices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_supplier_invoices(text,jsonb)') is null or to_regprocedure('clinic_finance.supplier_invoice_rows()') is null then
    raise exception 'طبّق فواتير الموردين (20261216410000) الأول'; end if;
  if to_regprocedure('public.clinic_finance_supplier_command(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null then
    raise exception 'مكونات سداد الموردين مش موجودة'; end if;
  if exists (select 1 from clinic_finance.accounts where code = '2113') then raise exception 'الحساب 2113 مستخدم قبل كده — راجع قبل التطبيق'; end if;
  if pg_get_constraintdef((select oid from pg_constraint where conname = 'supplier_actions_method_check' and conrelid = 'clinic_finance.supplier_actions'::regclass))
     <> $c$CHECK ((method = ANY (ARRAY['cash'::text, 'bank'::text, 'instapay'::text])))$c$ then
    raise exception 'طرق سداد الموردين اتغيرت — راجع قبل التطبيق'; end if;
end $$;

create table clinic_finance.supplier_pay_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.supplier_pay_saved_defs enable row level security;
revoke all on clinic_finance.supplier_pay_saved_defs from public, anon, authenticated;
insert into clinic_finance.supplier_pay_saved_defs
  select s, pg_get_functiondef(s::regprocedure) from unnest(array['public.clinic_finance_supplier_command(text,jsonb,uuid)',
    'public.clinic_finance_supplier_invoices(text,jsonb)', 'clinic_finance.supplier_invoice_rows()', 'clinic_finance.supplier_statement_rows(uuid)']) s;

insert into clinic_finance.accounts(code, name, kind) values ('2113', 'شيكات تحت الصرف', 'liability');
alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check check (method in ('cash', 'bank', 'instapay', 'cheque'));

-- which invoice(s) a payment settles: a payment request (action) or a legacy payment event linked later
create table clinic_finance.supplier_payment_invoices(
  id uuid primary key default gen_random_uuid(),
  action_id uuid references clinic_finance.supplier_actions(id),
  event_id uuid references clinic_finance.supplier_events(id),
  receipt_id uuid not null references clinic_finance.supplier_receipts(id),
  amount numeric(14,2) not null check (amount > 0),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  check (num_nonnulls(action_id, event_id) = 1),
  unique (action_id, receipt_id), unique (event_id, receipt_id));
create index supplier_payment_invoices_receipt on clinic_finance.supplier_payment_invoices(receipt_id);
alter table clinic_finance.supplier_payment_invoices enable row level security;
revoke all on clinic_finance.supplier_payment_invoices from public, anon, authenticated;

create table clinic_finance.supplier_cheques(
  action_id uuid primary key references clinic_finance.supplier_actions(id),
  cheque_no text not null check (length(btrim(cheque_no)) between 2 and 40),
  bank_name text not null check (length(btrim(bank_name)) between 2 and 120),
  due_date date not null,
  payee text not null check (length(btrim(payee)) between 2 and 160),
  status text not null default 'open' check (status in ('open', 'cleared', 'bounced', 'void')),
  settled_at timestamptz, settled_by uuid references public.admins(id), settle_note text);
create unique index supplier_cheque_no on clinic_finance.supplier_cheques(lower(btrim(bank_name)), btrim(cheque_no)) where status <> 'void';
alter table clinic_finance.supplier_cheques enable row level security;
revoke all on clinic_finance.supplier_cheques from public, anon, authenticated;

-- a rejected payment request frees its cheque number
create function clinic_finance.supplier_cheque_void() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  update clinic_finance.supplier_cheques set status = 'void' where action_id = new.id and status = 'open';
  return null;
end $$;
revoke all on function clinic_finance.supplier_cheque_void() from public, anon, authenticated;
create trigger trg_supplier_cheque_void after update of status on clinic_finance.supplier_actions
  for each row when (new.status = 'rejected' and old.status is distinct from 'rejected') execute function clinic_finance.supplier_cheque_void();

-- 1. supplier_command: supplier payments only through the invoice request; a cheque posts to 2113
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$if coalesce(p_payload->>'method','') not in ('cash','bank','instapay') then raise exception 'حدد طريقة السداد';end if;$a$,
          $b$if k='supplier_payment' and coalesce(current_setting('clinic_finance.supplier_pay',true),'')<>'on' then raise exception 'سداد المورد بقى من «طلب سداد مورد» — لازم تختار الفواتير';end if;if coalesce(p_payload->>'method','') not in ('cash','bank','instapay') and not (k='supplier_payment' and p_payload->>'method'='cheque') then raise exception 'حدد طريقة السداد';end if;$b$],
    array[$a$perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' else '1112' end,r.amount);$a$,
          $b$perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' when r.method='cheque' then '2113' else '1112' end,r.amount);$b$]];
begin
  d := pg_get_functiondef('public.clinic_finance_supplier_command(text,jsonb,uuid)'::regprocedure); p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_finance_supplier_command anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;
revoke all on function public.clinic_finance_supplier_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_supplier_command(text, jsonb, uuid) to authenticated;

-- 2. step A's invoice rows: + paid (approved, not bounced, or a linked legacy payment) and reserved (pending requests)
drop function clinic_finance.supplier_invoice_rows();
create function clinic_finance.supplier_invoice_rows() returns table(id uuid, no text, supplier_id uuid, supplier text, reference text,
  invoice_date date, received_at timestamptz, order_id uuid, pr_no text, total numeric, returns numeric, pending_returns numeric,
  remaining numeric, has_doc boolean, document_url text, received_by text, paid numeric, reserved numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with rc as (
    select r.*, row_number() over (partition by extract(year from r.created_at at time zone 'Africa/Cairo') order by r.created_at, r.id) n
      from clinic_finance.supplier_receipts r),
  pr as (
    select q.id, q.requested_at, row_number() over (partition by extract(year from q.requested_at at time zone 'Africa/Cairo') order by q.requested_at, q.id) n
      from public.inventory_requests q where q.request_type = 'purchase'),
  mv as (
    select rc.id rid, m.id mid, m.unit_cost, round(m.quantity_delta * m.unit_cost, 2) v
      from rc join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = rc.order_id
       and m.movement_type = 'receipt' and m.created_at = rc.created_at),
  rt as (
    select mv.rid, sum(round(a.quantity * mv.unit_cost, 2)) filter (where a.status = 'approved') ok,
           sum(round(a.quantity * mv.unit_cost, 2)) filter (where a.status = 'pending') pend
      from mv join clinic_finance.supplier_actions a on a.movement_id = mv.mid and a.kind = 'supplier_return' group by mv.rid),
  tot as (select mv.rid, sum(mv.v) v from mv group by mv.rid),
  pay as (
    select a.receipt_id rid,
           sum(a.amount) filter (where a.event_id is not null or (x.status = 'approved' and coalesce(c.status, 'open') <> 'bounced')) paid,
           sum(a.amount) filter (where x.status = 'pending') reserved
      from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_actions x on x.id = a.action_id
      left join clinic_finance.supplier_cheques c on c.action_id = a.action_id group by a.receipt_id)
  select rc.id, 'GRN-' || to_char(rc.created_at at time zone 'Africa/Cairo', 'YYYY') || '-' || lpad(rc.n::text, 6, '0'),
         rc.supplier_id, s.name, rc.reference, coalesce(rc.invoice_date, (rc.created_at at time zone 'Africa/Cairo')::date), rc.created_at,
         rc.order_id, (select 'PR-' || to_char(pr.requested_at at time zone 'Africa/Cairo', 'YYYY') || '-' || lpad(pr.n::text, 6, '0') from pr where pr.id = rc.order_id),
         coalesce(tot.v, 0), coalesce(rt.ok, 0), coalesce(rt.pend, 0), coalesce(tot.v, 0) - coalesce(rt.ok, 0) - coalesce(pay.paid, 0),
         coalesce(rc.document_url, '') <> '', coalesce(rc.document_url, ''), ad.name, coalesce(pay.paid, 0), coalesce(pay.reserved, 0)
    from rc join public.inventory_suppliers s on s.id = rc.supplier_id
    left join tot on tot.rid = rc.id left join rt on rt.rid = rc.id left join pay on pay.rid = rc.id
    left join public.admins ad on ad.id = rc.created_by
$$;
revoke all on function clinic_finance.supplier_invoice_rows() from public, anon, authenticated;

-- 3. step A's statement rows: + linked (a payment tied to invoices is labelled with them), cheque method
drop function clinic_finance.supplier_statement_rows(uuid);
create function clinic_finance.supplier_statement_rows(p_supplier uuid) returns table(at timestamptz, day date, kind text, label text, doc text,
  ref uuid, debit numeric, credit numeric, linked boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with inv_mv as (
    select m.id from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase'
       and m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at
     where r.supplier_id = p_supplier),
  inv_ev as (select coalesce(sum(e.amount), 0) v from clinic_finance.supplier_events e where e.supplier_id = p_supplier and e.movement_id in (select id from inv_mv)),
  inv_val as (select coalesce(sum(i.total), 0) v from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier),
  lnk as (
    select a.action_id, a.event_id, string_agg(r.reference, '، ' order by r.invoice_date, r.reference) refs
      from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_receipts r on r.id = a.receipt_id
     where r.supplier_id = p_supplier group by a.action_id, a.event_id)
  select i.received_at, i.invoice_date, 'invoice', 'فاتورة مورد ' || i.reference, i.no, i.id, i.total, 0::numeric, false
    from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier
  union all
  select now(), (now() at time zone 'Africa/Cairo')::date, 'adjust', 'فرق تقريب في قيم الفواتير', null, null,
         greatest((select v from inv_ev) - (select v from inv_val), 0), greatest((select v from inv_val) - (select v from inv_ev), 0), false
   where (select v from inv_ev) <> (select v from inv_val)
  union all
  select e.created_at, (e.created_at at time zone 'Africa/Cairo')::date,
         case when e.amount >= 0 then 'charge' when e.description like 'مرتجع للمورد%' then 'return' else 'unlinked' end,
         case when e.amount < 0 and e.description not like 'مرتجع للمورد%' then
                coalesce('سداد على فواتير ' || l.refs, 'سداد قديم غير مربوط') || ' — ' || e.description else e.description end,
         null, e.id, greatest(e.amount, 0), greatest(-e.amount, 0), l.refs is not null
    from clinic_finance.supplier_events e left join lnk l on l.event_id = e.id
   where e.supplier_id = p_supplier and (e.movement_id is null or e.movement_id not in (select id from inv_mv))
  union all
  select coalesce(a.reviewed_at, a.created_at), (coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo')::date,
         case when a.kind = 'supplier_payment' then 'payment' else 'refund' end,
         case when a.kind = 'supplier_payment' then coalesce('سداد على فواتير ' || l.refs, 'سداد قديم غير مربوط') else 'تحصيل رصيد من المورد' end
           || ' (' || coalesce(case a.method when 'cash' then 'نقدي' when 'bank' then 'تحويل بنكي' when 'instapay' then 'إنستاباي' when 'cheque' then 'شيك' else a.method end, '—')
           || ' ' || a.reference || ')',
         a.no, a.id, case when a.kind = 'supplier_refund' then a.amount else 0 end, case when a.kind = 'supplier_payment' then a.amount else 0 end,
         l.refs is not null
    from clinic_finance.supplier_action_rows() a left join lnk l on l.action_id = a.id
   where a.supplier_id = p_supplier and a.status = 'approved' and a.kind in ('supplier_payment', 'supplier_refund')
  union all
  select j.created_at, (j.created_at at time zone 'Africa/Cairo')::date, 'reception', 'من الاستقبال — ' || j.description, null, j.id,
         sum(l.credit), sum(l.debit), false
    from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
    join clinic_reception.workspaces w on w.id = j.workspace_id
    join clinic_reception.suppliers s on s.id = nullif(j.dimensions->>'supplier_id', '')::uuid and s.workspace_id = w.id
   where w.mode = 'live' and s.inventory_supplier_id = p_supplier and l.account = '2111'
   group by j.id, j.created_at, j.description
$$;
revoke all on function clinic_finance.supplier_statement_rows(uuid) from public, anon, authenticated;

-- 4. step A's RPC: unlinked = not tied to invoices; the voucher lists its invoices and cheque
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$where (sup is null or s.id = sup) and x.kind in ('payment', 'unlinked')));$a$,
          $b$where (sup is null or s.id = sup) and x.kind in ('payment', 'unlinked') and not x.linked));$b$],
    array[$a$clinic_finance.supplier_statement_rows(sup) where kind in ('payment', 'unlinked')),$a$,
          $b$clinic_finance.supplier_statement_rows(sup) where kind in ('payment', 'unlinked') and not linked),$b$],
    array[$a$'debit', x.debit, 'credit', x.credit, 'balance', v_open + x.run)$a$,
          $b$'debit', x.debit, 'credit', x.credit, 'balance', v_open + x.run, 'linked', x.linked)$b$],
    array[$a$'invoices', '[]'::jsonb);$a$,
          $b$'invoices', (select coalesce(jsonb_agg(jsonb_build_object('reference', i.reference, 'no', i.no, 'invoice_date', i.invoice_date, 'total', i.total,
               'returns', i.returns, 'this', a.amount, 'before', b.before, 'remaining', i.total - i.returns - b.before - a.amount) order by i.invoice_date, i.no), '[]')
               from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_invoice_rows() i on i.id = a.receipt_id
               cross join lateral (select coalesce(sum(z.amount), 0) before from clinic_finance.supplier_payment_invoices z
                 left join clinic_finance.supplier_actions y on y.id = z.action_id left join clinic_finance.supplier_cheques yc on yc.action_id = z.action_id
                where z.receipt_id = a.receipt_id and z.id <> a.id and (z.event_id is not null or (y.status = 'approved' and coalesce(yc.status, 'open') <> 'bounced'
                  and coalesce(y.reviewed_at, y.created_at) < coalesce(act.reviewed_at, act.created_at)))) b
              where a.action_id = act.id),
        'cheque', (select jsonb_build_object('no', c.cheque_no, 'bank', c.bank_name, 'due_date', c.due_date, 'payee', c.payee, 'status', c.status)
                     from clinic_finance.supplier_cheques c where c.action_id = act.id));$b$]];
begin
  d := pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure); p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_finance_supplier_invoices anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;
revoke all on function public.clinic_finance_supplier_invoices(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_invoices(text, jsonb) to authenticated;

-- what is still free on an invoice for a new payment (after returns, payments and pending requests)
create function clinic_finance.supplier_invoice_open(p_receipt uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select i.remaining - i.reserved from clinic_finance.supplier_invoice_rows() i where i.id = p_receipt
$$;
revoke all on function clinic_finance.supplier_invoice_open(uuid) from public, anon, authenticated;

-- 5. the payment request by invoice, linking old payments, the cheques under clearance
create function public.clinic_finance_supplier_pay(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; amt numeric := 0; x jsonb; rid uuid; part numeric; v uuid; m text; chq jsonb; tok uuid; note text; cap numeric;
  ra clinic_finance.supplier_actions%rowtype; cq clinic_finance.supplier_cheques%rowtype; ev clinic_finance.supplier_events%rowtype; today date;
begin
  p := coalesce(p, '{}');
  today := (now() at time zone 'Africa/Cairo')::date;

  if p_action = 'context' then
    me := clinic_finance.require_access('view');
    sup := nullif(p->>'supplier_id', '')::uuid;
    return jsonb_build_object(
      'suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'balance', clinic_finance.supplier_balance(s.id)) order by s.name), '[]')
                      from public.inventory_suppliers s where s.active),
      'invoices', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'no', i.no, 'reference', i.reference, 'invoice_date', i.invoice_date, 'total', i.total,
                     'returns', i.returns, 'paid', i.paid, 'reserved', i.reserved, 'open', i.remaining - i.reserved) order by i.invoice_date, i.no), '[]')
                     from clinic_finance.supplier_invoice_rows() i where i.supplier_id = sup and i.remaining - i.reserved > 0),
      'unlinked', (select coalesce(jsonb_agg(u order by u->>'at'), '[]') from (
                     select jsonb_build_object('kind', 'action', 'id', a.id, 'amount', a.amount, 'at', coalesce(a.reviewed_at, a.created_at), 'label', a.reference) u
                       from clinic_finance.supplier_actions a
                      where a.supplier_id = sup and a.kind = 'supplier_payment' and a.status = 'approved'
                        and not exists (select 1 from clinic_finance.supplier_payment_invoices z where z.action_id = a.id)
                     union all
                     select jsonb_build_object('kind', 'event', 'id', e.id, 'amount', -e.amount, 'at', e.created_at, 'label', e.description)
                       from clinic_finance.supplier_events e
                      where e.supplier_id = sup and e.movement_id is null and e.amount < 0 and e.description not like 'مرتجع للمورد%'
                        and not exists (select 1 from clinic_finance.supplier_payment_invoices z where z.event_id = e.id)) q),
      'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'));

  elsif p_action = 'request' then
    me := clinic_finance.require_access('create');
    tok := nullif(p->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    perform pg_advisory_xact_lock(hashtextextended('supplier-pay:' || me || ':' || tok, 0));
    select * into ra from clinic_finance.supplier_actions where created_by = me and token = tok;
    if found then return jsonb_build_object('id', ra.id, 'amount', ra.amount, 'repeat', true); end if;
    sup := nullif(p->>'supplier_id', '')::uuid; m := coalesce(p->>'method', '');
    if not exists (select 1 from public.inventory_suppliers where id = sup and active) then raise exception 'اختار المورد'; end if;
    if m not in ('cash', 'bank', 'instapay', 'cheque') then raise exception 'حدد طريقة السداد'; end if;
    if jsonb_typeof(p->'invoices') is distinct from 'array' or jsonb_array_length(p->'invoices') = 0 then raise exception 'اختار فاتورة واحدة على الأقل'; end if;
    if (select count(distinct e->>'id') from jsonb_array_elements(p->'invoices') e) <> jsonb_array_length(p->'invoices') then raise exception 'الفاتورة متكررة في الطلب'; end if;
    perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
    for x in select * from jsonb_array_elements(p->'invoices') loop
      rid := nullif(x->>'id', '')::uuid; part := nullif(x->>'amount', '')::numeric;
      if part is null or part <= 0 or part::text in ('NaN', 'Infinity', '-Infinity') or part <> round(part, 2) then raise exception 'راجع المبلغ من كل فاتورة'; end if;
      if not exists (select 1 from clinic_finance.supplier_receipts where id = rid and supplier_id = sup) then raise exception 'الفاتورة مش للمورد ده'; end if;
      cap := clinic_finance.supplier_invoice_open(rid);
      if part > cap then raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)', (select reference from clinic_finance.supplier_receipts where id = rid), greatest(cap, 0); end if;
      amt := amt + part;
    end loop;
    if m = 'cheque' then
      chq := p->'cheque';
      if jsonb_typeof(chq) is distinct from 'object' or length(btrim(coalesce(chq->>'no', ''))) < 2 or length(btrim(coalesce(chq->>'bank', ''))) < 2
         or nullif(chq->>'due_date', '') is null or length(btrim(coalesce(chq->>'payee', ''))) < 2 then
        raise exception 'اكتب رقم الشيك والحساب المسحوب عليه وتاريخ الاستحقاق واسم المستفيد'; end if;
      perform (chq->>'due_date')::date;
      if exists (select 1 from clinic_finance.supplier_cheques where status <> 'void' and lower(btrim(bank_name)) = lower(btrim(chq->>'bank')) and btrim(cheque_no) = btrim(chq->>'no')) then
        raise exception 'الشيك رقم % على نفس الحساب متسجل قبل كده', btrim(chq->>'no'); end if;
    else chq := null;
    end if;
    perform set_config('clinic_finance.supplier_pay', 'on', true);
    v := public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_payment', 'supplier_id', sup, 'amount', amt, 'method', m,
      'shift_id', nullif(p->>'shift_id', ''), 'reference', case when m = 'cheque' and length(btrim(coalesce(p->>'reference', ''))) < 2 then 'شيك ' || btrim(chq->>'no') else p->>'reference' end,
      'note', p->>'note', 'invoices', p->'invoices', 'cheque', chq), tok);
    perform set_config('clinic_finance.supplier_pay', '', true);
    insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, amount, created_by)
      select v, (e->>'id')::uuid, (e->>'amount')::numeric, me from jsonb_array_elements(p->'invoices') e;
    if m = 'cheque' then
      insert into clinic_finance.supplier_cheques(action_id, cheque_no, bank_name, due_date, payee)
        values (v, btrim(chq->>'no'), btrim(chq->>'bank'), (chq->>'due_date')::date, btrim(chq->>'payee'));
    end if;
    return jsonb_build_object('id', v, 'amount', amt);

  elsif p_action = 'link_old' then
    me := clinic_finance.require_access('create');
    sup := nullif(p->>'supplier_id', '')::uuid;
    perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || coalesce(sup::text, ''), 0));
    if p->>'kind' = 'action' then
      select * into ra from clinic_finance.supplier_actions where id = nullif(p->>'id', '')::uuid and supplier_id = sup and kind = 'supplier_payment' and status = 'approved';
      if not found then raise exception 'السداد مش موجود'; end if; cap := ra.amount;
      if exists (select 1 from clinic_finance.supplier_payment_invoices where action_id = ra.id) then raise exception 'السداد ده اتربط بفواتير قبل كده'; end if;
    elsif p->>'kind' = 'event' then
      select * into ev from clinic_finance.supplier_events where id = nullif(p->>'id', '')::uuid and supplier_id = sup and movement_id is null and amount < 0
        and description not like 'مرتجع للمورد%';
      if not found then raise exception 'السداد مش موجود'; end if; cap := -ev.amount;
      if exists (select 1 from clinic_finance.supplier_payment_invoices where event_id = ev.id) then raise exception 'السداد ده اتربط بفواتير قبل كده'; end if;
    else raise exception 'اختار السداد'; end if;
    if jsonb_typeof(p->'invoices') is distinct from 'array' or jsonb_array_length(p->'invoices') = 0 then raise exception 'اختار فاتورة واحدة على الأقل'; end if;
    if (select count(distinct e->>'id') from jsonb_array_elements(p->'invoices') e) <> jsonb_array_length(p->'invoices') then raise exception 'الفاتورة متكررة'; end if;
    for x in select * from jsonb_array_elements(p->'invoices') loop
      rid := nullif(x->>'id', '')::uuid; part := nullif(x->>'amount', '')::numeric;
      if part is null or part <= 0 or part::text in ('NaN', 'Infinity', '-Infinity') or part <> round(part, 2) then raise exception 'راجع المبلغ من كل فاتورة'; end if;
      if not exists (select 1 from clinic_finance.supplier_receipts where id = rid and supplier_id = sup) then raise exception 'الفاتورة مش للمورد ده'; end if;
      if part > clinic_finance.supplier_invoice_open(rid) then raise exception 'المبلغ أكبر من الباقي على الفاتورة'; end if;
      amt := amt + part;
    end loop;
    if amt > cap then raise exception 'المربوط (% جنيه) أكبر من مبلغ السداد (% جنيه)', amt, cap; end if;
    insert into clinic_finance.supplier_payment_invoices(action_id, event_id, receipt_id, amount, created_by)
      select case when p->>'kind' = 'action' then ra.id end, case when p->>'kind' = 'event' then ev.id end, (e->>'id')::uuid, (e->>'amount')::numeric, me
        from jsonb_array_elements(p->'invoices') e;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_payment_link', coalesce(ra.id, ev.id), jsonb_build_object('invoices', p->'invoices'));
    return jsonb_build_object('linked', amt);

  elsif p_action = 'cheques' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('today', today, 'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'),
      'cheques', (select coalesce(jsonb_agg(jsonb_build_object('id', ch.action_id, 'no', ch.cheque_no, 'bank', ch.bank_name, 'due_date', ch.due_date,
                    'payee', ch.payee, 'status', ch.status, 'request_status', a.status, 'amount', a.amount, 'supplier', s.name, 'voucher', ar.no,
                    'due', ch.due_date <= today, 'settled_at', ch.settled_at, 'settle_note', ch.settle_note)
                    order by (ch.status = 'open' and a.status = 'approved') desc, ch.due_date, ch.cheque_no), '[]')
                    from clinic_finance.supplier_cheques ch join clinic_finance.supplier_actions a on a.id = ch.action_id
                    join public.inventory_suppliers s on s.id = a.supplier_id
                    left join clinic_finance.supplier_action_rows() ar on ar.id = a.id
                   where ch.status <> 'void' and (ch.status = 'open' or ch.settled_at > now() - interval '60 days')));

  elsif p_action in ('cheque_clear', 'cheque_bounce') then
    me := clinic_finance.require_access(case when p_action = 'cheque_bounce' then 'review' else 'create' end);
    note := btrim(coalesce(p->>'note', ''));
    if length(note) < 3 then raise exception 'اكتب ملاحظة (3 حروف على الأقل)'; end if;
    select * into cq from clinic_finance.supplier_cheques where action_id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'الشيك مش موجود'; end if;
    select * into ra from clinic_finance.supplier_actions where id = cq.action_id;
    if ra.status <> 'approved' or cq.status <> 'open' then raise exception 'الشيك ده مش تحت الصرف'; end if;
    if cq.due_date > today then raise exception 'الشيك لسه ميعاده ما جاش (%)', to_char(cq.due_date, 'DD/MM/YYYY'); end if;
    if p_action = 'cheque_clear' then
      perform clinic_finance.post('supplier_cheque_clear', cq.action_id, 'صرف شيك مورد ' || cq.cheque_no || ' — ' || cq.bank_name, null, '2113', '1112', ra.amount);
    else
      perform clinic_finance.post('supplier_cheque_bounce', cq.action_id, 'شيك مورد مرتد ' || cq.cheque_no || ' — ' || note, null, '2113', '2111', ra.amount);
      insert into clinic_finance.supplier_events(supplier_id, amount, description) values (ra.supplier_id, ra.amount, 'شيك مرتد — رقم ' || cq.cheque_no || ' — ' || note);
    end if;
    update clinic_finance.supplier_cheques set status = case when p_action = 'cheque_clear' then 'cleared' else 'bounced' end,
      settled_at = now(), settled_by = me, settle_note = note where action_id = cq.action_id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_' || p_action, cq.action_id, jsonb_build_object('note', note));
    return jsonb_build_object('id', cq.action_id, 'status', case when p_action = 'cheque_clear' then 'cleared' else 'bounced' end);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_supplier_pay(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_pay(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
do $$
declare mk_u uuid := gen_random_uuid(); ck_u uuid := gen_random_uuid(); rc_u uuid := gen_random_uuid();
        inv record; leg record; r jsonb; s jsonb; nt text; p1 uuid; q1 uuid; q2 uuid; bal0 numeric; bad text := ''; x jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (mk_u, 'authenticated', 'authenticated', 'sp-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', now(), now()),
    (ck_u, 'authenticated', 'authenticated', 'sp-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', now(), now()),
    (rc_u, 'authenticated', 'authenticated', 'sp-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (mk_u, 'sp-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', 'تجربة مقدم طلب (rollback)', 'super_admin', true),
    (ck_u, 'sp-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', 'تجربة معتمد (rollback)', 'general_manager', true),
    (rc_u, 'sp-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true);
  -- an invoice with at least 20 left, of an active supplier whose balance covers 20
  select i.* into inv from clinic_finance.supplier_invoice_rows() i join public.inventory_suppliers su on su.id = i.supplier_id and su.active
   where i.remaining - i.reserved >= 20 and clinic_finance.supplier_balance(i.supplier_id) >= 20 order by i.received_at limit 1;
  insert into sp_result(step, ok, note) values ('00 an open invoice to test on', inv.id is not null, coalesce(inv.supplier || ' ' || inv.reference || ' left ' || inv.remaining, 'none'));
  if inv.id is null then return; end if;
  bal0 := clinic_finance.supplier_balance(inv.supplier_id);

  -- 01 reception refused; 02 the old direct request refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', inv.supplier_id)); nt := 'ALLOWED'; exception when others then nt := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  insert into sp_result(step, ok, note) values ('01 reception: refused', nt like '42501%', nt);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_payment', 'supplier_id', inv.supplier_id, 'amount', 1, 'method', 'bank', 'reference', 'DRY-OLD', 'note', 'تجربة'), gen_random_uuid()); nt := 'ALLOWED';
  exception when others then nt := sqlerrm; end;
  insert into sp_result(step, ok, note) values ('02 the old direct supplier_payment request is refused', nt like '%لازم تختار الفواتير%', nt);
  -- 03 bank request on the invoice (maker), over-the-left refused
  begin perform public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', inv.supplier_id, 'method', 'bank', 'reference', 'DRY-BIG', 'note', 'تجربة',
    'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', inv.id, 'amount', inv.remaining + 1)))); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  r := public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', inv.supplier_id, 'method', 'bank', 'reference', 'DRY-TRX-' || left(mk_u::text, 6), 'note', 'تجربة سداد (rollback)',
    'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', inv.id, 'amount', 10))));
  p1 := (r->>'id')::uuid;
  q1 := (public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', inv.supplier_id, 'method', 'cheque', 'note', 'تجربة شيك (rollback)', 'token', gen_random_uuid(),
    'invoices', jsonb_build_array(jsonb_build_object('id', inv.id, 'amount', 5)), 'cheque', jsonb_build_object('no', 'DRY1' || left(mk_u::text, 6), 'bank', 'بنك تجربة', 'due_date', today, 'payee', inv.supplier)))->>'id')::uuid;
  q2 := (public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', inv.supplier_id, 'method', 'cheque', 'note', 'تجربة شيك (rollback)', 'token', gen_random_uuid(),
    'invoices', jsonb_build_array(jsonb_build_object('id', inv.id, 'amount', 5)), 'cheque', jsonb_build_object('no', 'DRY2' || left(mk_u::text, 6), 'bank', 'بنك تجربة', 'due_date', today, 'payee', inv.supplier)))->>'id')::uuid;
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', p1, 'approve', true, 'note', 'اعتماد نفسي'), null); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  execute 'reset role';
  insert into sp_result(step, ok, note) values ('03 requests saved (bank 10 + 2 cheques of 5), over-the-left refused, the maker cannot approve',
    p1 is not null and q1 is not null and q2 is not null and nt <> 'ALLOWED', nt);
  insert into sp_result(step, ok, note) values ('04 pending requests reserve the invoice', clinic_finance.supplier_invoice_open(inv.id) = inv.remaining - inv.reserved - 20, clinic_finance.supplier_invoice_open(inv.id)::text);

  -- checker approves the three, clears one cheque, bounces the other
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ck_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ck_u::text, true);
  execute 'set local role authenticated';
  perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', p1, 'approve', true, 'note', 'معتمد تجربة'), null);
  perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', q1, 'approve', true, 'note', 'معتمد تجربة'), null);
  perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', q2, 'approve', true, 'note', 'معتمد تجربة'), null);
  r := public.clinic_finance_supplier_pay('cheques', '{}');
  perform public.clinic_finance_supplier_pay('cheque_clear', jsonb_build_object('id', q1, 'note', 'تجربة صرف'));
  perform public.clinic_finance_supplier_pay('cheque_bounce', jsonb_build_object('id', q2, 'note', 'تجربة ارتداد'));
  s := public.clinic_finance_supplier_invoices('print_voucher', jsonb_build_object('id', q1));
  execute 'reset role';
  insert into sp_result(step, ok, note) values ('05 postings: bank 2111/1112, cheques 2111/2113, clear 2113/1112, bounce 2113/2111',
    (select count(*) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
      where (e.source, e.source_id, l.account, l.debit, l.credit) in (('supplier_payment', p1, '2111', 10, 0), ('supplier_payment', p1, '1112', 0, 10),
        ('supplier_payment', q1, '2113', 0, 5), ('supplier_payment', q2, '2113', 0, 5), ('supplier_cheque_clear', q1, '2113', 5, 0), ('supplier_cheque_clear', q1, '1112', 0, 5),
        ('supplier_cheque_bounce', q2, '2113', 5, 0), ('supplier_cheque_bounce', q2, '2111', 0, 5))) = 8, null);
  insert into sp_result(step, ok, note) values ('06 the cheques list had both as due today',
    (select count(*) from jsonb_array_elements(r->'cheques') c where c->>'id' in (q1::text, q2::text) and (c->>'due')::boolean) = 2, null);
  insert into sp_result(step, ok, note) values ('07 supplier balance: −10 −5 −5 +5 (bounce)', clinic_finance.supplier_balance(inv.supplier_id) = bal0 - 15,
    bal0 || ' → ' || clinic_finance.supplier_balance(inv.supplier_id));
  select i.* into leg from clinic_finance.supplier_invoice_rows() i where i.id = inv.id;
  insert into sp_result(step, ok, note) values ('08 invoice paid +15 (bounced cheque not counted)', leg.paid = inv.paid + 15 and leg.remaining = inv.remaining - 15, leg.paid || ' / ' || leg.remaining);
  insert into sp_result(step, ok, note) values ('09 voucher lists the invoice and the cheque', jsonb_array_length(s->'invoices') = 1 and s->'cheque'->>'status' = 'cleared', s::text);
  -- 10 statement closing == balance for every supplier
  execute 'set local role authenticated';
  for x in select * from jsonb_array_elements(public.clinic_finance_supplier_invoices('list', '{}')->'suppliers') loop
    s := public.clinic_finance_supplier_invoices('statement', jsonb_build_object('supplier_id', x->>'id'));
    if (s->>'closing')::numeric <> (s->>'balance')::numeric then bad := bad || (x->>'name') || ' '; end if;
  end loop;
  execute 'reset role';
  insert into sp_result(step, ok, note) values ('10 every supplier: statement closing = official balance', bad = '', nullif(bad, ''));
  -- 11 link an old unlinked payment (if any) as the maker
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_u::text, true);
  execute 'set local role authenticated';
  bad := 'no unlinked payment with an open invoice';
  for x in select jsonb_build_object('s', su.id, 'u', u) from public.inventory_suppliers su,
             jsonb_array_elements(public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', su.id))->'unlinked') u limit 1 loop
    r := public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', x->>'s'));
    if jsonb_array_length(r->'invoices') > 0 then
      perform public.clinic_finance_supplier_pay('link_old', jsonb_build_object('supplier_id', x->>'s', 'kind', x->'u'->>'kind', 'id', x->'u'->>'id',
        'invoices', jsonb_build_array(jsonb_build_object('id', r->'invoices'->0->>'id', 'amount', least((x->'u'->>'amount')::numeric, (r->'invoices'->0->>'open')::numeric)))));
      bad := 'linked ' || (x->'u'->>'label');
    end if;
  end loop;
  execute 'reset role';
  insert into sp_result(step, ok, note) values ('11 INFO link an old payment once', true, bad);
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from sp_result order by n;
rollback;
