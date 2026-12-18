-- Live dry run of 20261216410000_supplier_invoices_view («فواتير الموردين» step A, read-only). Ends in ROLLBACK: nothing is kept.
-- The migration body verbatim, then the checks as throwaway logins (super admin, financial manager, accountant, reception — created
-- here and rolled back). Expected: every row of si_result PASS (rows marked INFO only report).
begin;
create temp table si_result(n serial, step text, ok boolean, note text);
grant all on si_result to authenticated;
grant usage, select on sequence si_result_n_seq to authenticated;
-- >>> body >>>
do $$
begin
  if to_regprocedure('public.clinic_finance_supplier_invoices(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.supplier_balance(uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regclass('clinic_finance.supplier_receipts') is null or to_regclass('clinic_finance.supplier_actions') is null
     or to_regclass('clinic_finance.supplier_events') is null or to_regclass('clinic_reception.journal_lines') is null then
    raise exception 'مكونات حسابات الموردين مش موجودة';
  end if;
end $$;

-- one supplier invoice per receipt, with its value, approved / pending returns and what is left on it
create function clinic_finance.supplier_invoice_rows() returns table(id uuid, no text, supplier_id uuid, supplier text, reference text,
  invoice_date date, received_at timestamptz, order_id uuid, pr_no text, total numeric, returns numeric, pending_returns numeric,
  remaining numeric, has_doc boolean, document_url text, received_by text)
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
  tot as (select mv.rid, sum(mv.v) v from mv group by mv.rid)
  select rc.id, 'GRN-' || to_char(rc.created_at at time zone 'Africa/Cairo', 'YYYY') || '-' || lpad(rc.n::text, 6, '0'),
         rc.supplier_id, s.name, rc.reference, coalesce(rc.invoice_date, (rc.created_at at time zone 'Africa/Cairo')::date), rc.created_at,
         rc.order_id, (select 'PR-' || to_char(pr.requested_at at time zone 'Africa/Cairo', 'YYYY') || '-' || lpad(pr.n::text, 6, '0') from pr where pr.id = rc.order_id),
         coalesce(tot.v, 0), coalesce(rt.ok, 0), coalesce(rt.pend, 0), coalesce(tot.v, 0) - coalesce(rt.ok, 0),
         coalesce(rc.document_url, '') <> '', coalesce(rc.document_url, ''), ad.name
    from rc join public.inventory_suppliers s on s.id = rc.supplier_id
    left join tot on tot.rid = rc.id left join rt on rt.rid = rc.id left join public.admins ad on ad.id = rc.created_by
$$;
revoke all on function clinic_finance.supplier_invoice_rows() from public, anon, authenticated;

-- approved supplier payments (voucher SP-…) and returns (debit note DN-… once approved)
create function clinic_finance.supplier_action_rows() returns table(id uuid, kind text, no text, supplier_id uuid, movement_id uuid,
  quantity numeric, amount numeric, method text, reference text, note text, status text, created_at timestamptz, reviewed_at timestamptz,
  created_by text, reviewed_by text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id, a.kind,
         case when a.status = 'approved' and a.kind in ('supplier_payment', 'supplier_return') then
           case a.kind when 'supplier_payment' then 'SP-' else 'DN-' end || to_char(coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo', 'YYYY') || '-' ||
           lpad((row_number() over (partition by a.kind, a.status = 'approved', extract(year from coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo')
                                     order by coalesce(a.reviewed_at, a.created_at), a.id))::text, 6, '0') end,
         a.supplier_id, a.movement_id, a.quantity,
         case when a.kind = 'supplier_return' then round(a.quantity * coalesce(m.unit_cost, 0), 2) else a.amount end,
         a.method, a.reference, a.note, a.status, a.created_at, a.reviewed_at, c.name, r.name
    from clinic_finance.supplier_actions a
    left join public.inventory_movements m on m.id = a.movement_id
    left join public.admins c on c.id = a.created_by left join public.admins r on r.id = a.reviewed_by
   where a.kind in ('supplier_payment', 'supplier_refund', 'supplier_return')
$$;
revoke all on function clinic_finance.supplier_action_rows() from public, anon, authenticated;

-- every movement of a supplier's balance, in order (the same sources as clinic_finance.supplier_balance)
create function clinic_finance.supplier_statement_rows(p_supplier uuid) returns table(at timestamptz, day date, kind text, label text, doc text,
  ref uuid, debit numeric, credit numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with inv_mv as (
    select m.id from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase'
       and m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at
     where r.supplier_id = p_supplier),
  inv_ev as (select coalesce(sum(e.amount), 0) v from clinic_finance.supplier_events e where e.supplier_id = p_supplier and e.movement_id in (select id from inv_mv)),
  inv_val as (select coalesce(sum(i.total), 0) v from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier)
  select i.received_at, i.invoice_date, 'invoice', 'فاتورة مورد ' || i.reference, i.no, i.id, i.total, 0::numeric
    from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier
  union all
  -- an invoice line whose cost was not charged (or charged differently) keeps the statement equal to the official balance
  select now(), (now() at time zone 'Africa/Cairo')::date, 'adjust', 'فرق تقريب في قيم الفواتير', null, null,
         greatest((select v from inv_ev) - (select v from inv_val), 0), greatest((select v from inv_val) - (select v from inv_ev), 0)
   where (select v from inv_ev) <> (select v from inv_val)
  union all
  select e.created_at, (e.created_at at time zone 'Africa/Cairo')::date,
         case when e.amount >= 0 then 'charge' when e.description like 'مرتجع للمورد%' then 'return' else 'unlinked' end,
         case when e.amount < 0 and e.description not like 'مرتجع للمورد%' then 'سداد قديم غير مربوط — ' || e.description else e.description end,
         null, e.id, greatest(e.amount, 0), greatest(-e.amount, 0)
    from clinic_finance.supplier_events e
   where e.supplier_id = p_supplier and (e.movement_id is null or e.movement_id not in (select id from inv_mv))
  union all
  select coalesce(a.reviewed_at, a.created_at), (coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo')::date,
         case when a.kind = 'supplier_payment' then 'payment' else 'refund' end,
         case when a.kind = 'supplier_payment' then 'سداد قديم غير مربوط' else 'تحصيل رصيد من المورد' end
           || ' (' || coalesce(case a.method when 'cash' then 'نقدي' when 'bank' then 'تحويل بنكي' when 'instapay' then 'إنستاباي' else a.method end, '—')
           || ' ' || a.reference || ')',
         a.no, a.id, case when a.kind = 'supplier_refund' then a.amount else 0 end, case when a.kind = 'supplier_payment' then a.amount else 0 end
    from clinic_finance.supplier_action_rows() a
   where a.supplier_id = p_supplier and a.status = 'approved' and a.kind in ('supplier_payment', 'supplier_refund')
  union all
  select j.created_at, (j.created_at at time zone 'Africa/Cairo')::date, 'reception', 'من الاستقبال — ' || j.description, null, j.id,
         sum(l.credit), sum(l.debit)
    from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
    join clinic_reception.workspaces w on w.id = j.workspace_id
    join clinic_reception.suppliers s on s.id = nullif(j.dimensions->>'supplier_id', '')::uuid and s.workspace_id = w.id
   where w.mode = 'live' and s.inventory_supplier_id = p_supplier and l.account = '2111'
   group by j.id, j.created_at, j.description
$$;
revoke all on function clinic_finance.supplier_statement_rows(uuid) from public, anon, authenticated;

create function public.clinic_finance_supplier_invoices(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; rid uuid; res jsonb; v_from date; v_to date; v_open numeric; rq public.inventory_requests%rowtype; act record;
begin
  me := clinic_finance.require_access('view');
  p := coalesce(p, '{}');

  if p_action = 'list' then
    sup := nullif(p->>'supplier_id', '')::uuid;
    return jsonb_build_object(
      'suppliers', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'balance', clinic_finance.supplier_balance(s.id)) order by s.name), '[]')
                      from public.inventory_suppliers s
                     where s.active or exists (select 1 from clinic_finance.supplier_receipts x where x.supplier_id = s.id)),
      'invoices', (select coalesce(jsonb_agg(to_jsonb(i) order by i.invoice_date desc, i.no desc), '[]')
                     from clinic_finance.supplier_invoice_rows() i where sup is null or i.supplier_id = sup),
      'unlinked_paid', (select coalesce(sum(credit), 0) from public.inventory_suppliers s, clinic_finance.supplier_statement_rows(s.id) x
                         where (sup is null or s.id = sup) and x.kind in ('payment', 'unlinked')));

  elsif p_action in ('detail', 'print_grn') then
    rid := nullif(p->>'id', '')::uuid;
    select to_jsonb(i) into res from clinic_finance.supplier_invoice_rows() i where i.id = rid;
    if res is null then raise exception 'الفاتورة مش موجودة'; end if;
    return res || jsonb_build_object(
      'location', (select l.name from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase'
                     and m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at
                     join public.inventory_locations l on l.id = m.location_id where r.id = rid limit 1),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('movement_id', m.id, 'item', it.name, 'unit', it.base_unit, 'quantity', m.quantity_delta,
                   'unit_cost', m.unit_cost, 'total', round(m.quantity_delta * m.unit_cost, 2), 'lot', coalesce(lt.lot_number, ''), 'expiry', lt.expiry_date,
                   'requested', (select q.quantity from public.inventory_request_lines q where q.request_id = r.order_id and q.item_id = m.item_id),
                   'returned', (select coalesce(sum(a.quantity), 0) from clinic_finance.supplier_actions a
                                 where a.movement_id = m.id and a.kind = 'supplier_return' and a.status = 'approved')) order by it.name, m.id), '[]')
                  from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type = 'purchase' and m.reference_id = r.order_id
                   and m.movement_type = 'receipt' and m.created_at = r.created_at
                  join public.inventory_items it on it.id = m.item_id left join public.inventory_lots lt on lt.id = m.lot_id
                 where r.id = rid),
      'returns', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'no', a.no, 'status', a.status, 'item', it.name, 'quantity', a.quantity,
                     'amount', a.amount, 'note', a.note, 'at', coalesce(a.reviewed_at, a.created_at)) order by a.created_at), '[]')
                    from clinic_finance.supplier_action_rows() a join public.inventory_movements m on m.id = a.movement_id
                    join public.inventory_items it on it.id = m.item_id
                    join clinic_finance.supplier_receipts r on r.id = rid and m.reference_type = 'purchase' and m.reference_id = r.order_id
                     and m.movement_type = 'receipt' and m.created_at = r.created_at
                   where a.kind = 'supplier_return' and a.status <> 'rejected'));

  elsif p_action = 'statement' then
    sup := nullif(p->>'supplier_id', '')::uuid;
    if not exists (select 1 from public.inventory_suppliers where id = sup) then raise exception 'اختار المورد'; end if;
    v_from := coalesce(nullif(p->>'from', '')::date, date '2000-01-01');
    v_to := coalesce(nullif(p->>'to', '')::date, (now() at time zone 'Africa/Cairo')::date);
    if v_to < v_from then raise exception 'راجع الفترة'; end if;
    select coalesce(sum(debit - credit), 0) into v_open from clinic_finance.supplier_statement_rows(sup) where day < v_from;
    return jsonb_build_object(
      'supplier', (select name from public.inventory_suppliers where id = sup), 'from', v_from, 'to', v_to, 'opening', v_open,
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('day', x.day, 'kind', x.kind, 'label', x.label, 'doc', x.doc, 'ref', x.ref,
                  'debit', x.debit, 'credit', x.credit, 'balance', v_open + x.run) order by x.at, x.ord), '[]')
                 from (select s.*, row_number() over (order by s.at, s.kind, s.ref) ord,
                              sum(s.debit - s.credit) over (order by s.at, s.kind, s.ref rows unbounded preceding) run
                         from clinic_finance.supplier_statement_rows(sup) s where s.day between v_from and v_to) x),
      'closing', v_open + (select coalesce(sum(debit - credit), 0) from clinic_finance.supplier_statement_rows(sup) where day between v_from and v_to),
      'balance', clinic_finance.supplier_balance(sup),
      'unlinked_paid', (select coalesce(sum(credit), 0) from clinic_finance.supplier_statement_rows(sup) where kind in ('payment', 'unlinked')),
      'invoices', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'no', i.no, 'reference', i.reference, 'invoice_date', i.invoice_date,
                      'total', i.total, 'returns', i.returns, 'remaining', i.remaining) order by i.invoice_date, i.no), '[]')
                     from clinic_finance.supplier_invoice_rows() i where i.supplier_id = sup));

  elsif p_action = 'print_pr' then
    select * into rq from public.inventory_requests where id = nullif(p->>'order_id', '')::uuid and request_type = 'purchase';
    if not found then raise exception 'طلب الشراء مش موجود'; end if;
    return jsonb_build_object(
      'no', (select x.no from (select q.id, 'PR-' || to_char(q.requested_at at time zone 'Africa/Cairo', 'YYYY') || '-' ||
               lpad((row_number() over (partition by extract(year from q.requested_at at time zone 'Africa/Cairo') order by q.requested_at, q.id))::text, 6, '0') no
               from public.inventory_requests q where q.request_type = 'purchase') x where x.id = rq.id),
      'supplier', rq.supplier_name, 'status', rq.status, 'note', rq.note, 'review_note', rq.review_note, 'requested_at', rq.requested_at,
      'reviewed_at', rq.reviewed_at,
      'requester', (select name from public.admins where id = rq.requester_id), 'reviewer', (select name from public.admins where id = rq.reviewer_id),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('item', it.name, 'unit', it.base_unit, 'quantity', q.quantity, 'package_cost', q.package_cost,
                   'units_per_pack', it.units_per_pack, 'received', q.received_quantity,
                   'total', round(q.quantity * q.package_cost / it.units_per_pack, 2)) order by it.name), '[]')
                  from public.inventory_request_lines q join public.inventory_items it on it.id = q.item_id where q.request_id = rq.id));

  elsif p_action in ('print_voucher', 'print_dn') then
    select * into act from clinic_finance.supplier_action_rows() a
     where a.id = nullif(p->>'id', '')::uuid and a.status = 'approved'
       and a.kind = case when p_action = 'print_voucher' then 'supplier_payment' else 'supplier_return' end;
    if not found then raise exception 'المستند مش موجود أو لسه ما اتعتمدش'; end if;
    res := jsonb_build_object('no', act.no, 'supplier', (select name from public.inventory_suppliers where id = act.supplier_id),
      'amount', act.amount, 'method', act.method, 'reference', act.reference, 'note', act.note, 'at', coalesce(act.reviewed_at, act.created_at),
      'created_by', act.created_by, 'reviewed_by', act.reviewed_by, 'quantity', act.quantity);
    if p_action = 'print_voucher' then
      return res || jsonb_build_object(
        'balance_after', (select coalesce(sum(debit - credit), 0) from clinic_finance.supplier_statement_rows(act.supplier_id)
                           where at <= coalesce(act.reviewed_at, act.created_at)),
        'invoices', '[]'::jsonb);
    end if;
    return res || (select jsonb_build_object('item', it.name, 'unit', it.base_unit, 'unit_cost', m.unit_cost, 'received', m.quantity_delta,
                     'invoice', to_jsonb(i), 'reason', act.note)
                     from public.inventory_movements m join public.inventory_items it on it.id = m.item_id
                     left join clinic_finance.supplier_receipts r on m.reference_type = 'purchase' and m.reference_id = r.order_id and m.created_at = r.created_at
                     left join clinic_finance.supplier_invoice_rows() i on i.id = r.id
                    where m.id = act.movement_id);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_supplier_invoices(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_invoices(text, jsonb) to authenticated;
-- <<< body <<<
do $$
declare su_u uuid := gen_random_uuid(); fm_u uuid := gen_random_uuid(); ac_u uuid := gen_random_uuid(); rc_u uuid := gen_random_uuid();
        su uuid; u uuid; acts jsonb; r jsonb; s jsonb; x jsonb; nt text; bad text := ''; n int;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su_u, 'authenticated', 'authenticated', 'si-su-dryrun-' || left(su_u::text, 8) || '@invalid.test', now(), now()),
    (fm_u, 'authenticated', 'authenticated', 'si-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', now(), now()),
    (ac_u, 'authenticated', 'authenticated', 'si-ac-dryrun-' || left(ac_u::text, 8) || '@invalid.test', now(), now()),
    (rc_u, 'authenticated', 'authenticated', 'si-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su_u, 'si-su-dryrun-' || left(su_u::text, 8) || '@invalid.test', 'تجربة سوبر أدمن (rollback)', 'super_admin', true),
    (fm_u, 'si-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true),
    (ac_u, 'si-ac-dryrun-' || left(ac_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true),
    (rc_u, 'si-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true);

  -- 01 reception is refused (no finance access)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_supplier_invoices('list', '{}'); nt := 'ALLOWED'; exception when others then nt := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  insert into si_result(step, ok, note) values ('01 reception: refused', nt like '42501%', nt);

  -- 02 financial manager / accountant (fresh logins: depends on their accounting grant — INFO only)
  foreach u in array array[fm_u, ac_u] loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_finance_supplier_invoices('list', '{}'); nt := 'allowed, ' || jsonb_array_length(r->'invoices') || ' invoices';
    exception when others then nt := sqlstate || ' ' || sqlerrm; end;
    execute 'reset role';
    insert into si_result(step, ok, note) values ('02 INFO ' || case when u = fm_u then 'financial manager' else 'accountant' end, true, nt);
  end loop;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', su_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su_u::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_supplier_invoices('list', '{}');
  execute 'reset role';
  insert into si_result(step, ok, note) values ('03 super admin: one invoice per supplier receipt',
    jsonb_array_length(r->'invoices') = (select count(*) from clinic_finance.supplier_receipts), jsonb_array_length(r->'invoices') || ' invoices');
  insert into si_result(step, ok, note) values ('04 invoice values = what the supplier was charged for them (supplier_events of their movements)',
    (select coalesce(sum((i->>'total')::numeric), 0) from jsonb_array_elements(r->'invoices') i)
      = (select coalesce(sum(e.amount), 0) from clinic_finance.supplier_events e join public.inventory_movements m on m.id = e.movement_id
           join clinic_finance.supplier_receipts sr on m.reference_type = 'purchase' and m.reference_id = sr.order_id and m.movement_type = 'receipt' and m.created_at = sr.created_at),
    (select string_agg((i->>'no') || ' ' || (i->>'reference') || ' = ' || (i->>'total'), ' | ') from jsonb_array_elements(r->'invoices') i));
  insert into si_result(step, ok, note) values ('05 invoice value = the saved invoice_total where one was saved',
    not exists (select 1 from jsonb_array_elements(r->'invoices') i join clinic_finance.supplier_receipts sr on sr.id = (i->>'id')::uuid
                 where sr.invoice_total is not null and sr.invoice_total <> (i->>'total')::numeric), null);

  -- 06/07 every supplier: statement closing = official balance, no rounding-gap row; detail + prints open
  execute 'set local role authenticated';
  for x in select * from jsonb_array_elements(r->'suppliers') loop
    s := public.clinic_finance_supplier_invoices('statement', jsonb_build_object('supplier_id', x->>'id'));
    if (s->>'closing')::numeric <> (s->>'balance')::numeric or (x->>'balance')::numeric <> (s->>'balance')::numeric then
      bad := bad || (x->>'name') || ': ' || (s->>'closing') || ' vs ' || (s->>'balance') || '; '; end if;
    if exists (select 1 from jsonb_array_elements(s->'rows') q where q->>'kind' = 'adjust') then bad := bad || (x->>'name') || ': rounding row; '; end if;
  end loop;
  execute 'reset role';
  insert into si_result(step, ok, note) values ('06 every supplier: statement closing = official supplier balance', bad = '', nullif(bad, ''));
  bad := ''; n := 0;
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'k', case when a.kind = 'supplier_payment' then 'print_voucher' else 'print_dn' end)), '[]') into acts
    from clinic_finance.supplier_action_rows() a where a.status = 'approved' and a.kind in ('supplier_payment', 'supplier_return');
  execute 'set local role authenticated';
  for x in select * from jsonb_array_elements(r->'invoices') loop
    s := public.clinic_finance_supplier_invoices('detail', jsonb_build_object('id', x->>'id'));
    if (select coalesce(sum((l->>'total')::numeric), 0) from jsonb_array_elements(s->'lines') l) <> (x->>'total')::numeric
       or jsonb_array_length(s->'lines') = 0 then bad := bad || (x->>'no') || ' lines; '; end if;
    s := public.clinic_finance_supplier_invoices('print_pr', jsonb_build_object('order_id', x->>'order_id'));
    if jsonb_array_length(s->'lines') = 0 or s->>'no' !~ '^PR-[0-9]{4}-[0-9]{6}$' then bad := bad || (x->>'no') || ' pr; '; end if;
    if x->>'no' !~ '^GRN-[0-9]{4}-[0-9]{6}$' then bad := bad || (x->>'no') || ' no; '; end if;
    n := n + 1;
  end loop;
  for x in select * from jsonb_array_elements(acts) loop
    s := public.clinic_finance_supplier_invoices(x->>'k', jsonb_build_object('id', x->>'id'));
    if s->>'no' is null then bad := bad || (x->>'k') || ' ' || (x->>'id') || '; '; end if; n := n + 1;
  end loop;
  begin perform public.clinic_finance_supplier_invoices('nope', '{}'); nt := 'ALLOWED'; exception when others then nt := sqlerrm; end;
  execute 'reset role';
  insert into si_result(step, ok, note) values ('07 every invoice opens (lines sum = value), its purchase request prints, numbers well formed, every approved voucher / debit note prints',
    bad = '', coalesce(nullif(bad, ''), n || ' documents'));
  insert into si_result(step, ok, note) values ('08 unknown action refused', nt = 'إجراء غير معروف', nt);
  insert into si_result(step, ok, note) values ('09 read-only: no row written by the RPC (supplier tables unchanged in this transaction)',
    not exists (select 1 from clinic_finance.supplier_actions where created_at = now()) and not exists (select 1 from clinic_finance.supplier_events where created_at = now()), null);
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from si_result order by n;
rollback;
