-- Live dry run of 20261217020000_supplier_pay_opening (the opening balance payable in «طلب سداد مورد»). Ends in ROLLBACK: nothing kept.
-- Self-contained: a throwaway supplier whose opening balance (1,000 payable) is requested and approved through the REAL
-- clinic_finance_supplier_command 'supplier_opening' path, then paid from it. Throwaway logins: super admin (maker), general manager
-- (checker), reception. Failures first. Expected: every row of so_result PASS.
begin;
create temp table so_result(n serial, step text, ok boolean, note text);
grant all on so_result to authenticated;
grant usage, select on sequence so_result_n_seq to authenticated;
-- >>> body >>>
do $$
begin
  if to_regprocedure('clinic_finance.supplier_opening_open(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_supplier_pay(text,jsonb)') is null or to_regclass('clinic_finance.supplier_payment_invoices') is null then
    raise exception 'طبّق سداد المورد بالفواتير (20261216420000) الأول'; end if;
  if to_regprocedure('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)') is null then raise exception 'طبّق الرصيد الافتتاحي للمورد (20261216830000) الأول'; end if;
end $$;

create table clinic_finance.supplier_pay_opening_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.supplier_pay_opening_saved_defs enable row level security;
revoke all on clinic_finance.supplier_pay_opening_saved_defs from public, anon, authenticated;
insert into clinic_finance.supplier_pay_opening_saved_defs
  select s, pg_get_functiondef(s::regprocedure) from unnest(array['public.clinic_finance_supplier_pay(text,jsonb)', 'clinic_finance.supplier_statement_rows(uuid)',
    'public.clinic_finance_supplier_invoices(text,jsonb)']) s;

alter table clinic_finance.supplier_payment_invoices alter column receipt_id drop not null;
alter table clinic_finance.supplier_payment_invoices add column opening_id uuid references clinic_finance.supplier_actions(id);
alter table clinic_finance.supplier_payment_invoices add constraint supplier_payment_invoices_one_target check (num_nonnulls(receipt_id, opening_id) = 1);
create unique index supplier_payment_invoices_action_opening on clinic_finance.supplier_payment_invoices(action_id, opening_id) where opening_id is not null;
create unique index supplier_payment_invoices_event_opening on clinic_finance.supplier_payment_invoices(event_id, opening_id) where opening_id is not null;

-- the supplier of an approved payable opening (null otherwise)
create function clinic_finance.supplier_opening_of(p_id uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select supplier_id from clinic_finance.supplier_actions where id = p_id and kind = 'supplier_opening' and status = 'approved' and payload->>'direction' = 'payable'
$$;
revoke all on function clinic_finance.supplier_opening_of(uuid) from public, anon, authenticated;
-- pending requests on it
create function clinic_finance.supplier_opening_reserved(p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(a.amount), 0) from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions x on x.id = a.action_id
   where a.opening_id = p_id and x.status = 'pending'
$$;
revoke all on function clinic_finance.supplier_opening_reserved(uuid) from public, anon, authenticated;
-- what is still free on it for a new payment
create function clinic_finance.supplier_opening_open(p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select o.amount - coalesce((select sum(a.amount) from clinic_finance.supplier_payment_invoices a
                                left join clinic_finance.supplier_actions x on x.id = a.action_id left join clinic_finance.supplier_cheques c on c.action_id = a.action_id
                               where a.opening_id = o.id and (a.event_id is not null or x.status = 'pending' or (x.status = 'approved' and coalesce(c.status, 'open') <> 'bounced'))), 0)
    from clinic_finance.supplier_actions o where o.id = p_id and o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
$$;
revoke all on function clinic_finance.supplier_opening_open(uuid) from public, anon, authenticated;

create or replace function clinic_finance.supplier_statement_rows(p_supplier uuid) returns table(at timestamptz, day date, kind text, label text, doc text,
  ref uuid, debit numeric, credit numeric, linked boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with inv_mv as (
    select m.id from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase'
       and m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at
     where r.supplier_id = p_supplier),
  inv_ev as (select coalesce(sum(e.amount), 0) v from clinic_finance.supplier_events e where e.supplier_id = p_supplier and e.movement_id in (select id from inv_mv)),
  inv_val as (select coalesce(sum(i.total), 0) v from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier),
  lnk as (
    select a.action_id, a.event_id, string_agg(coalesce(r.reference, 'رصيد افتتاحي'), '، ' order by coalesce(r.invoice_date, (op.payload->>'as_of')::date), r.reference) refs
      from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_receipts r on r.id = a.receipt_id
      left join clinic_finance.supplier_actions op on op.id = a.opening_id
     where coalesce(r.supplier_id, op.supplier_id) = p_supplier group by a.action_id, a.event_id)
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

create or replace function public.clinic_finance_supplier_pay(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; amt numeric := 0; x jsonb; rid uuid; part numeric; v uuid; m text; chq jsonb; tok uuid; note text; cap numeric; pcap numeric;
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
                     from clinic_finance.supplier_invoice_rows() i where i.supplier_id = sup and i.remaining - i.reserved > 0)
                   || (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'no', null, 'kind', 'opening', 'reference', 'رصيد افتتاحي (حتى ' || to_char((o.payload->>'as_of')::date, 'DD/MM/YYYY') || ')',
                         'invoice_date', o.payload->>'as_of', 'total', o.amount, 'returns', 0, 'paid', o.amount - clinic_finance.supplier_opening_open(o.id) - clinic_finance.supplier_opening_reserved(o.id),
                         'reserved', clinic_finance.supplier_opening_reserved(o.id), 'open', clinic_finance.supplier_opening_open(o.id))), '[]')
                       from clinic_finance.supplier_actions o
                      where o.supplier_id = sup and o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
                        and clinic_finance.supplier_opening_open(o.id) > 0),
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
      if exists (select 1 from clinic_finance.supplier_receipts where id = rid and supplier_id = sup) then cap := clinic_finance.supplier_invoice_open(rid);
      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);
      else raise exception 'الفاتورة مش للمورد ده'; end if;
      if part > cap then raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)', coalesce((select reference from clinic_finance.supplier_receipts where id = rid), 'رصيد افتتاحي'), greatest(cap, 0); end if;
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
    insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, amount, created_by)
      select v, r.id, case when r.id is null then (e->>'id')::uuid end, (e->>'amount')::numeric, me
        from jsonb_array_elements(p->'invoices') e left join clinic_finance.supplier_receipts r on r.id = (e->>'id')::uuid;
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
    pcap := cap;
    if jsonb_typeof(p->'invoices') is distinct from 'array' or jsonb_array_length(p->'invoices') = 0 then raise exception 'اختار فاتورة واحدة على الأقل'; end if;
    if (select count(distinct e->>'id') from jsonb_array_elements(p->'invoices') e) <> jsonb_array_length(p->'invoices') then raise exception 'الفاتورة متكررة'; end if;
    for x in select * from jsonb_array_elements(p->'invoices') loop
      rid := nullif(x->>'id', '')::uuid; part := nullif(x->>'amount', '')::numeric;
      if part is null or part <= 0 or part::text in ('NaN', 'Infinity', '-Infinity') or part <> round(part, 2) then raise exception 'راجع المبلغ من كل فاتورة'; end if;
      if exists (select 1 from clinic_finance.supplier_receipts where id = rid and supplier_id = sup) then cap := clinic_finance.supplier_invoice_open(rid);
      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);
      else raise exception 'الفاتورة مش للمورد ده'; end if;
      if part > cap then raise exception 'المبلغ أكبر من الباقي على الفاتورة'; end if;
      amt := amt + part;
    end loop;
    if amt > pcap then raise exception 'المربوط (% جنيه) أكبر من مبلغ السداد (% جنيه)', amt, pcap; end if;
    insert into clinic_finance.supplier_payment_invoices(action_id, event_id, receipt_id, opening_id, amount, created_by)
      select case when p->>'kind' = 'action' then ra.id end, case when p->>'kind' = 'event' then ev.id end, r.id, case when r.id is null then (e->>'id')::uuid end,
             (e->>'amount')::numeric, me
        from jsonb_array_elements(p->'invoices') e left join clinic_finance.supplier_receipts r on r.id = (e->>'id')::uuid;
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

-- the voucher also lists what a payment settled on an opening balance
do $$
declare d text; n int;
  a text := $a$'cheque', (select jsonb_build_object('no', c.cheque_no$a$;
  b text := $b$'openings', (select coalesce(jsonb_agg(jsonb_build_object('reference', 'رصيد افتتاحي (حتى ' || to_char((o.payload->>'as_of')::date, 'DD/MM/YYYY') || ')',
                     'total', o.amount, 'this', a.amount)), '[]')
                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions o on o.id = a.opening_id where a.action_id = act.id),
        'cheque', (select jsonb_build_object('no', c.cheque_no$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'clinic_finance_supplier_invoices voucher anchor found % times (expected 1, md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_supplier_invoices(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_invoices(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
do $$
declare mk_u uuid := gen_random_uuid(); ck_u uuid := gen_random_uuid(); rc_u uuid := gen_random_uuid();
        sup uuid; other uuid; ob uuid; nfix text; ctx jsonb; op jsonb; r jsonb; s jsonb; v jsonb; nt text; nt2 text; nt3 text; bal0 numeric;
        today date := (now() at time zone 'Africa/Cairo')::date;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (mk_u, 'authenticated', 'authenticated', 'so-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', now(), now()),
    (ck_u, 'authenticated', 'authenticated', 'so-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', now(), now()),
    (rc_u, 'authenticated', 'authenticated', 'so-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (mk_u, 'so-mk-dryrun-' || left(mk_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'super_admin', true),
    (ck_u, 'so-ck-dryrun-' || left(ck_u::text, 8) || '@invalid.test', 'تجربة معتمد (rollback)', 'general_manager', true),
    (rc_u, 'so-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true);
  -- 00 fixture: a throwaway supplier + its approved opening (real path)
  begin
    insert into public.inventory_suppliers(name, active) values ('مورد تجربة رصيد (rollback) ' || left(mk_u::text, 8), true) returning id into sup;
    insert into public.inventory_suppliers(name, active) values ('مورد تجربة تاني (rollback) ' || left(mk_u::text, 8), true) returning id into other;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', mk_u::text, true);
    execute 'set local role authenticated';
    ob := public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_opening', 'supplier_id', sup, 'direction', 'payable', 'amount', 1000,
      'as_of', today, 'reference', 'DRY-OB', 'note', 'تجربة رصيد (rollback)'), gen_random_uuid());
    execute 'reset role';
    perform set_config('request.jwt.claims', jsonb_build_object('sub', ck_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', ck_u::text, true);
    execute 'set local role authenticated';
    perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', ob, 'approve', true, 'note', 'معتمد تجربة'), null);
    execute 'reset role';
    nfix := null;
  exception when others then nfix := sqlerrm; begin execute 'reset role'; exception when others then null; end;
  end;
  insert into so_result(step, ok, note) values ('00 fixture: a throwaway supplier with an approved 1,000 payable opening (real supplier_opening path)',
    nfix is null and clinic_finance.supplier_balance(sup) = 1000, coalesce(nfix, clinic_finance.supplier_balance(sup)::text));
  if nfix is not null then return; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', sup)); nt := 'ALLOWED'; exception when others then nt := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  insert into so_result(step, ok, note) values ('01 reception: refused', nt like '42501%', nt);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_u::text, true);
  execute 'set local role authenticated';
  ctx := public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', sup));
  select o into op from jsonb_array_elements(ctx->'invoices') o where o->>'kind' = 'opening';
  begin perform public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', sup, 'method', 'bank', 'reference', 'DRY-BIG', 'note', 'تجربة',
    'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', ob, 'amount', 1000.01)))); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  begin perform public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', other, 'method', 'bank', 'reference', 'DRY-OTHER', 'note', 'تجربة',
    'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', ob, 'amount', 1)))); nt2 := 'ALLOWED'; exception when others then nt2 := sqlerrm; end;
  r := public.clinic_finance_supplier_pay('request', jsonb_build_object('supplier_id', sup, 'method', 'bank', 'reference', 'DRY-TRX-' || left(mk_u::text, 6),
    'note', 'تجربة سداد من الرصيد الافتتاحي (rollback)', 'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', ob, 'amount', 70))));
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'اعتماد نفسي'), null); nt3 := 'ALLOWED'; exception when others then nt3 := sqlerrm; end;
  op := op || jsonb_build_object('after', (select o from jsonb_array_elements(public.clinic_finance_supplier_pay('context', jsonb_build_object('supplier_id', sup))->'invoices') o where o->>'kind' = 'opening'));
  execute 'reset role';
  insert into so_result(step, ok, note) values ('02 refused: over the opening, another supplier''s opening, the maker approving',
    nt like '%أكبر من الباقي%' and nt2 like '%مش للمورد ده%' and nt3 <> 'ALLOWED', nt || ' | ' || nt2 || ' | ' || nt3);
  insert into so_result(step, ok, note) values ('03 the opening is listed (1,000 left), a 70 request reserves it (930 left)',
    op is not null and (op->>'open')::numeric = 1000 and (op->'after'->>'open')::numeric = 930 and (op->'after'->>'reserved')::numeric = 70, op::text);

  bal0 := clinic_finance.supplier_balance(sup);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ck_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ck_u::text, true);
  execute 'set local role authenticated';
  perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'معتمد تجربة'), null);
  s := public.clinic_finance_supplier_invoices('statement', jsonb_build_object('supplier_id', sup));
  v := public.clinic_finance_supplier_invoices('print_voucher', jsonb_build_object('id', r->>'id'));
  execute 'reset role';
  insert into so_result(step, ok, note) values ('04 approved: 2111/1112 for 70, supplier balance 1,000 → 930',
    (select count(*) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'supplier_payment' and e.source_id = (r->>'id')::uuid
      and ((l.account = '2111' and l.debit = 70) or (l.account = '1112' and l.credit = 70))) = 2 and clinic_finance.supplier_balance(sup) = bal0 - 70 and bal0 = 1000, null);
  insert into so_result(step, ok, note) values ('05 statement closing = balance; the payment is labelled on the opening, not unlinked',
    (s->>'closing')::numeric = (s->>'balance')::numeric and (s->>'unlinked_paid')::numeric = 0
      and exists (select 1 from jsonb_array_elements(s->'rows') x where x->>'kind' = 'payment' and x->>'label' like 'سداد على فواتير رصيد افتتاحي%'), s::text);
  insert into so_result(step, ok, note) values ('06 the voucher lists the opening', jsonb_array_length(v->'openings') = 1 and (v->'openings'->0->>'this')::numeric = 70, v->>'openings');
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from so_result order by n;
rollback;
