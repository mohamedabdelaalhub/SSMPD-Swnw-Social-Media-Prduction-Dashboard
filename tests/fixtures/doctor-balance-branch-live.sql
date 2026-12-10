-- The 30 LIVE function bodies 20261210140000_doctor_balance_per_branch.sql is built on (read 2026-12-10 through the mailbox; the
-- migration checks md5(prosrc) of each). Used by tests/doctor-balance-per-branch-sql.cjs.
CREATE OR REPLACE FUNCTION clinic_finance.legacy_doctor_balance(p_key text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$select coalesce((select sum(delta) from clinic_finance.doctor_accruals where doctor_key=p_key),0)-coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key=p_key and status='approved'),0)+coalesce((select sum(credit-debit) from clinic_finance.opening_details where account='2120' and subject=p_key),0)$function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_balance(p_key text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$select clinic_finance.legacy_doctor_balance(p_key)+coalesce((select sum(l.credit-l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id join clinic_reception.workspaces w on w.id=j.workspace_id join clinic_reception.providers p on p.id=nullif(j.dimensions->>'provider_id','')::uuid and p.workspace_id=w.id where w.mode='live' and p.doctor_key=p_key and l.account in ('2120','1194')),0)$function$;

CREATE OR REPLACE FUNCTION clinic_finance.desk_rx_fees(p_doctor text)
 RETURNS TABLE(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamp with time zone, paid boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select i.id, 'RX-' || i.invoice_no, i.description, i.amount, f.fee, i.created_at,
         clinic_reception.due(i.id) <= 0 and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id and c.paid + c.contractual < c.amount)
  from (select nullif(j.dimensions->>'invoice_id', '')::uuid inv, sum(l.credit - l.debit) fee
          from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
          join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
          join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
         where nullif(j.dimensions->>'invoice_id', '') is not null
         group by 1 having sum(l.credit - l.debit) > 0) f
  join clinic_reception.invoices i on i.id = f.inv and i.finance_invoice_id is null
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_held_fees_before_rx(p_key text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      select coalesce((select sum(a.earned) from clinic_finance.doctor_allocations a where a.doctor_key = p_key and a.earned > 0 and not clinic_finance.invoice_fully_paid(a.invoice_id)), 0)
           + coalesce((select sum(x.earned) from clinic_finance.doctor_extra_allocations x where x.doctor_key = p_key and x.earned > 0 and not clinic_finance.invoice_fully_paid(x.invoice_id)), 0)
    $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_held_fees(p_key text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_finance.doctor_held_fees_before_rx(p_key)
       + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_key) r where not r.paid), 0)
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.desk_held(p_doctor text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce((select sum(f.fee) from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
    join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided where not clinic_finance.invoice_fully_paid(i.id)), 0)
  + coalesce((select sum(r.fee) from clinic_finance.desk_rx_fees(p_doctor) r where not r.paid), 0)
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.desk_payable(p_doctor text)
 RETURNS TABLE(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamp with time zone, src text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with fin as (
    select i.id, i.reference, i.description, i.amount, f.fee, i.created_at
    from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
    join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided
    where clinic_finance.invoice_fully_paid(i.id)
      and not exists (select 1 from clinic_reception.invoices ri join clinic_reception.visits rv on rv.id = ri.visit_id where ri.finance_invoice_id = i.id and rv.status <> 'completed')
      and not exists (select 1 from clinic_finance.doctor_payout_invoices k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                      where k.doctor_key = p_doctor and k.invoice_id = i.id and q.status in ('pending','approved'))),
  rx as (
    select r.invoice_id, r.reference, r.description, r.amount, r.created_at,
           r.fee - coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                             where k.doctor_key = p_doctor and k.rx_invoice_id = r.invoice_id and q.status in ('pending','approved')), 0) fee
    from clinic_finance.desk_rx_fees(p_doctor) r where r.paid),
  -- fees already paid through the accounting payout screen consume the newest reception lines first
  cap as (select greatest(0, clinic_finance.doctor_balance(p_doctor) - clinic_finance.desk_held(p_doctor) - coalesce((select sum(fee) from fin), 0)) c),
  rxo as (select rx.*, sum(rx.fee) over (order by rx.created_at desc, rx.invoice_id) cum from rx where rx.fee > 0)
  select id, reference, description, amount, fee, created_at, 'finance' from fin
  union all
  select rxo.invoice_id, rxo.reference, rxo.description, rxo.amount, least(rxo.fee, cap.c - (rxo.cum - rxo.fee)), rxo.created_at, 'reception'
  from rxo, cap where cap.c - (rxo.cum - rxo.fee) > 0
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_payable_now(p_key text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select greatest(0, clinic_finance.doctor_balance(p_key) - clinic_finance.doctor_held_fees(p_key))
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.rx_dues(p_doctor text)
 RETURNS TABLE(invoice_id uuid, reference text, created_at timestamp with time zone, fee numeric, left_fee numeric, paid boolean, pending boolean, approved numeric, patient_open numeric, insurer_open numeric, insurer text, patient_ref text, service text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select r.invoice_id, r.reference, r.created_at, r.fee,
         r.fee - coalesce(lk.pending_fee, 0) - coalesce(lk.approved_fee, 0),
         r.paid, coalesce(lk.pending_fee, 0) > 0, coalesce(lk.approved_fee, 0),
         greatest(0, clinic_reception.due(r.invoice_id)),
         coalesce((select sum(c.amount - c.paid - c.contractual) from clinic_reception.claims c where c.invoice_id = r.invoice_id and c.paid + c.contractual < c.amount), 0),
         (select e.name from clinic_reception.claims c join clinic_reception.entities e on e.id = c.entity_id where c.invoice_id = r.invoice_id limit 1),
         (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = r.invoice_id),
         coalesce((select o.snapshot->>'name' from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where i.id = r.invoice_id), r.description)
  from clinic_finance.desk_rx_fees(p_doctor) r
  left join lateral (select sum(k.fee) filter (where q.status = 'pending') pending_fee, sum(k.fee) filter (where q.status = 'approved') approved_fee
                       from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                      where k.doctor_key = p_doctor and k.rx_invoice_id = r.invoice_id) lk on true
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.desk_overpaid_cases(p_doctor text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', x.inv, 'reference', 'RX-' || i.invoice_no, 'created_at', i.created_at,
           'case', (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.patients pt where pt.id = i.patient_id),
           'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.description),
           'paid', x.paid, 'fee_now', greatest(x.fee_now, 0), 'overpaid', x.paid - greatest(x.fee_now, 0), 'voided_at', v.at,
           'paid_at', x.paid_at, 'reason', v.reason) order by v.at nulls last, i.created_at), '[]'::jsonb)
  from (select k.rx_invoice_id inv, sum(k.fee) paid, max(q.created_at) paid_at,
               coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
                          where j.dimensions->>'invoice_id' = k.rx_invoice_id::text), 0) fee_now
          from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status = 'approved'
         where k.doctor_key = p_doctor group by k.rx_invoice_id) x
  join clinic_reception.invoices i on i.id = x.inv
  left join lateral (select j.created_at at, (select r.reason from clinic_reception.requests r where r.id::text = j.dimensions->>'request_id') reason
                       from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                      where j.dimensions->>'invoice_id' = x.inv::text order by j.created_at desc limit 1) v on true
  where x.paid - greatest(x.fee_now, 0) > 0
$function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_debts(p_doctor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_debts jsonb := '[]'::jsonb; v_rem numeric[] := '{}'; v_at timestamptz[] := '{}'; v_case uuid[] := '{}'; v_logs jsonb[] := '{}'; v_n int; k int; v_take numeric;
  v_left numeric; x record; ac record; v_fifo numeric := 0; v_owed numeric; v_gap numeric; v_out jsonb := '[]'::jsonb; v_total numeric := 0;
begin
  if p_doctor is null or btrim(p_doctor) = '' then return jsonb_build_object('debts', '[]'::jsonb, 'total', 0, 'remaining', 0); end if;
  select coalesce(jsonb_agg(d order by (d->>'at')::timestamptz, d->>'id'), '[]'::jsonb) into v_debts from (
    -- (A) every explicit 1194 debt row of his providers
    select jsonb_build_object('id', j.id, 'at', j.created_at, 'amount', l.debit, 'source', j.source,
             'kind', case when j.source = 'doctor_receivable_refund' then 'refund' when j.source = 'doctor_receivable_correction' then 'correction'
                          when j.source = 'doctor_receivable_doctor_credit_note' then 'credit_after_payout' else 'other' end,
             'invoice_id', coalesce(nullif(j.dimensions->>'invoice_id', '')::uuid, rq.subject_id),
             'reference', clinic_reception.refund_rx(coalesce(nullif(j.dimensions->>'invoice_id', '')::uuid, rq.subject_id)),
             'request_id', coalesce(nullif(j.dimensions->>'request_id', '')::uuid, rq.id),
             'reason_kind', coalesce(st.reason_kind, j.dimensions->>'reason_kind'), 'reason_label', case when st.id is not null then clinic_reception.refund_reason_label(st.reason_kind) end,
             'reason', coalesce(st.reason, rq.reason, j.description), 'description', j.description,
             'settlement', case when st.id is not null then jsonb_build_object('paid_at', st.paid_at, 'paid_by_name', clinic_reception.admin_name(st.paid_by),
                                  'channel', st.channel, 'timing', st.timing, 'amount', st.amount) end) d
      from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194' and l.debit > 0
      join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
      join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
      left join clinic_reception.refund_settlements st on st.id = j.source_id and j.source = 'doctor_receivable_refund'
      left join clinic_reception.requests rq on rq.id = coalesce(st.request_id, case when j.source <> 'doctor_receivable_refund' then j.source_id end)
    union all
    -- (B) a void / credit note on a case whose fee had already been paid out, with no 1194 row (netted through doctor_balance)
    select jsonb_build_object('id', z.request_id, 'at', z.at, 'amount', z.debt, 'source', z.kind,
             'kind', case when z.kind = 'service_void' then 'void_after_payout' else 'credit_after_payout' end,
             'invoice_id', z.invoice_id, 'reference', clinic_reception.refund_rx(z.invoice_id), 'request_id', z.request_id,
             'reason_kind', null, 'reason_label', null, 'reason', z.reason, 'description', null, 'settlement', null) d
      from (select q.id request_id, q.kind, q.reason, i.id invoice_id, rv.at, rv.rev,
                   least(rv.rev, greatest(0, po.paid_out - greatest(0, coalesce(o.doctor_fee, 0) - coalesce(pr.prior, 0) - rv.rev))) debt
              from clinic_reception.requests q
              join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = 'live'
              join clinic_reception.invoices i on i.id = q.subject_id
              join clinic_reception.orders o on o.id = i.order_id
              join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key = p_doctor
              cross join lateral (select coalesce(sum(l.debit), 0) rev, min(j.created_at) at from clinic_reception.journal j
                                    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                                   where j.workspace_id = q.workspace_id and j.source_id = q.id and j.source in ('service_void_doctor', 'doctor_credit_note')) rv
              cross join lateral (select coalesce(sum(k.fee), 0) paid_out from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id
                                   where k.rx_invoice_id = i.id and k.doctor_key = p_doctor and dp.status = 'approved') po
              cross join lateral (select coalesce(sum(l.debit), 0) prior from clinic_reception.journal j
                                    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                                   where j.workspace_id = q.workspace_id and j.source in ('service_void_doctor', 'doctor_credit_note')
                                     and j.dimensions->>'invoice_id' = i.id::text and j.source_id <> q.id and j.created_at < rv.at) pr
             where q.status = 'approved' and q.kind in ('service_void', 'credit_note') and rv.rev > 0 and po.paid_out > 0
               and not exists (select 1 from clinic_reception.journal j2 join clinic_reception.journal_lines l2 on l2.entry_id = j2.id and l2.account = '1194' and l2.debit > 0
                                where j2.workspace_id = q.workspace_id and (j2.source_id = q.id or j2.dimensions->>'request_id' = q.id::text))) z
     where z.debt > 0) t;
  v_n := jsonb_array_length(v_debts);
  if v_n = 0 then return jsonb_build_object('debts', '[]'::jsonb, 'total', 0, 'remaining', 0); end if;
  for k in 0 .. v_n - 1 loop
    v_rem := v_rem || (v_debts->k->>'amount')::numeric; v_at := v_at || (v_debts->k->>'at')::timestamptz; v_logs := v_logs || '[]'::jsonb;
    v_case := v_case || nullif(v_debts->k->>'invoice_id', '')::uuid;
    v_total := v_total + (v_debts->k->>'amount')::numeric;
  end loop;
  -- his later fees pay the debts back, oldest debt first
  for ac in select j.id, j.created_at, l.credit amount, j.source, coalesce(i1.id, i2.id) invoice_id
              from clinic_reception.journal j
              join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.credit > 0
              join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
              join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
              left join clinic_reception.invoices i1 on i1.id = nullif(j.dimensions->>'invoice_id', '')::uuid
              left join clinic_reception.invoices i2 on i2.order_id = j.source_id
             where j.source in ('doctor_fee', 'referral_fee', 'home_nurse_fee') and j.created_at >= v_at[1]
             order by j.created_at, j.id loop
    v_left := ac.amount;
    for k in 1 .. v_n loop
      exit when v_left <= 0;
      -- a later fee pays the debt back; never the debt's own case fee (same timestamp inside one transaction / clock tick)
      continue when v_rem[k] <= 0 or v_at[k] > ac.created_at or ac.invoice_id is not distinct from v_case[k];
      v_take := least(v_left, v_rem[k]); v_rem[k] := v_rem[k] - v_take; v_left := v_left - v_take;
      v_logs[k] := v_logs[k] || jsonb_build_array(jsonb_build_object('kind', 'fee', 'amount', v_take, 'at', ac.created_at, 'invoice_id', ac.invoice_id,
                     'reference', clinic_reception.refund_rx(ac.invoice_id),
                     'service', (select coalesce(o.snapshot->>'name', i.description) from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id where i.id = ac.invoice_id),
                     'fee', ac.amount, 'left', v_rem[k]));
    end loop;
  end loop;
  -- what doctor_balance already took from dues that were not paid out yet (the books net the debt at once)
  for k in 1 .. v_n loop v_fifo := v_fifo + v_rem[k]; end loop;
  v_owed := greatest(0, -clinic_finance.doctor_balance(p_doctor));
  v_gap := v_fifo - v_owed;
  if v_gap > 0 then
    for k in 1 .. v_n loop
      exit when v_gap <= 0;
      continue when v_rem[k] <= 0;
      v_take := least(v_gap, v_rem[k]); v_rem[k] := v_rem[k] - v_take; v_gap := v_gap - v_take;
      v_logs[k] := v_logs[k] || jsonb_build_array(jsonb_build_object('kind', 'earlier_dues', 'amount', v_take, 'at', v_at[k], 'invoice_id', null, 'reference', null,
                     'service', null, 'fee', null, 'left', v_rem[k]));
    end loop;
  end if;
  v_fifo := 0;
  for k in 1 .. v_n loop
    v_out := v_out || jsonb_build_array((v_debts->(k - 1)) || jsonb_build_object('remaining', v_rem[k], 'deductions', v_logs[k],
               'case', (select pt.name from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = nullif(v_debts->(k - 1)->>'invoice_id', '')::uuid),
               'service', (select coalesce(o.snapshot->>'name', i.description) from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id
                            where i.id = nullif(v_debts->(k - 1)->>'invoice_id', '')::uuid)));
    v_fifo := v_fifo + v_rem[k];
  end loop;
  return jsonb_build_object('debts', v_out, 'total', v_total, 'remaining', v_fifo);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_payout_before_review(p_action text, p_payload jsonb, p_token uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); ws uuid; day date; p clinic_reception.providers%rowtype; q clinic_finance.doctor_payouts%rowtype; d clinic_finance.desk_payouts%rowtype;
  fin_shift uuid; v uuid; gross numeric; inv record; note text; newg numeric; payable numeric; ids jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  ws := nullif(p_payload->>'workspace_id', '')::uuid;

  if p_action = 'board' then
    perform clinic_reception.access(ws, 'book');
    day := coalesce(nullif(p_payload->>'day', '')::date, (now() at time zone 'Africa/Cairo')::date);
    return jsonb_build_object('approver', clinic_finance.desk_approver(), 'day', day, 'doctors', coalesce((
      select jsonb_agg(clinic_finance.desk_row(pr, day) order by pr.name) from clinic_reception.providers pr
       where pr.workspace_id = ws and pr.active
         and exists (select 1 from clinic_reception.appointments a where a.provider_id = pr.id and a.status not in ('cancelled')
                     and (a.starts_at at time zone 'Africa/Cairo')::date = day)), '[]'::jsonb));

  elsif p_action = 'detail' then
    -- 20261209510000: desk approvers (FM / GM / super_admin) may READ the detail without reception «book» access
    if not clinic_finance.desk_approver() then perform clinic_reception.access(ws, 'book'); end if;
    select * into p from clinic_reception.providers where id = (p_payload->>'provider_id')::uuid and workspace_id = ws;
    if not found then raise exception 'الطبيب غير موجود'; end if;
    return clinic_finance.desk_row(p, coalesce(nullif(p_payload->>'day', '')::date, (now() at time zone 'Africa/Cairo')::date)) || jsonb_build_object(
      'invoices', coalesce((select jsonb_agg(jsonb_build_object('invoice_id', x.invoice_id, 'reference', x.reference, 'description', x.description, 'amount', x.amount, 'fee', x.fee, 'created_at', x.created_at) order by x.created_at)
                            from clinic_finance.desk_payable(p.doctor_key) x), '[]'::jsonb),
      'payouts', coalesce((select jsonb_agg(clinic_finance.desk_payout_json(q2) order by q2.created_at desc) from (
                            select q3.* from clinic_finance.doctor_payouts q3 join clinic_finance.desk_payouts d3 on d3.payout_id = q3.id
                             where d3.provider_id = p.id order by q3.created_at desc limit 10) q2), '[]'::jsonb));

  elsif p_action = 'request' then
    perform clinic_finance.lock_day();
    perform clinic_reception.access(ws, 'book');
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into q from clinic_finance.doctor_payouts where created_by = me and token = p_token;
    if found then return clinic_finance.desk_payout_json(q); end if;
    select * into p from clinic_reception.providers where id = (p_payload->>'provider_id')::uuid and workspace_id = ws and active;
    if not found or p.doctor_key is null then raise exception 'الطبيب مش مربوط بعقد أتعاب في الحسابات؛ كلّم المحاسب'; end if;
    perform pg_advisory_xact_lock(hashtext('doctor_payout_invoices'), hashtext(p.doctor_key));
    if exists (select 1 from clinic_finance.doctor_payouts where doctor_key = p.doctor_key and status = 'pending') then raise exception 'فيه طلب صرف معلّق للدكتور ده؛ مستني الاعتماد'; end if;
    select s.finance_shift_id into fin_shift from clinic_reception.shifts s join clinic_finance.shifts f on f.id = s.finance_shift_id and f.status = 'open'
     where s.workspace_id = ws and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1;
    if fin_shift is null then raise exception 'افتح وردية الخزينة الأول علشان تصرف من الكاش'; end if;
    select coalesce(sum(x.fee), 0), coalesce(jsonb_agg(x.invoice_id order by x.invoice_id), '[]'::jsonb) into gross, ids from clinic_finance.desk_payable(p.doctor_key) x;
    if gross <= 0 then raise exception 'مفيش مبلغ مستحق للصرف دلوقتي (الأتعاب بتتصرف بعد ما الفواتير تتدفع بالكامل)'; end if;
    if gross > clinic_finance.doctor_payable_now(p.doctor_key) then raise exception 'المبلغ أكبر من رصيد الطبيب المتاح؛ كلّم المحاسب'; end if;
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
    values (p.doctor_key, gross, 0, 'cash', fin_shift, 'صرف استقبال — ' || p.name || ' — ' || to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') || ' — ' || right(p_token::text, 8),
            coalesce((select min(i.created_at at time zone 'Africa/Cairo')::date from clinic_finance.invoices i where i.id in (select (jsonb_array_elements_text(ids))::uuid)), current_date),
            (now() at time zone 'Africa/Cairo')::date,
            jsonb_build_object('doctor_key', p.doctor_key, 'gross', gross, 'tax_pct', 0, 'withholding_pct', 0, 'withheld', 0, 'net', gross, 'method', 'cash',
                               'shift_id', fin_shift, 'invoice_ids', ids, 'channel', 'reception_desk', 'provider_id', p.id), me, p_token)
    returning * into q;
    insert into clinic_finance.doctor_payout_invoices(payout_id, invoice_id, doctor_key, fee)
      select q.id, x.invoice_id, p.doctor_key, x.fee from clinic_finance.desk_payable(p.doctor_key) x where x.src = 'finance';
    insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee)
      select q.id, x.invoice_id, p.doctor_key, x.fee from clinic_finance.desk_payable(p.doctor_key) x where x.src = 'reception';
    insert into clinic_finance.desk_payouts(payout_id, workspace_id, provider_id, requested_by, computed_gross) values (q.id, ws, p.id, me, gross);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_request', q.id,
      jsonb_build_object('doctor_key', p.doctor_key, 'provider_id', p.id, 'gross', gross, 'invoice_count', jsonb_array_length(ids), 'shift_id', fin_shift));
    return clinic_finance.desk_payout_json(q);

  elsif p_action in ('approve', 'reject') then
    perform clinic_finance.lock_day();
    if not clinic_finance.desk_approver() then raise exception 'اعتماد صرف حساب الطبيب للمدير المالي أو المدير العام أو السوبر أدمن أو صاحب الصلاحية' using errcode = '42501'; end if;
    select * into q from clinic_finance.doctor_payouts where id = (p_payload->>'id')::uuid for update;
    if not found or not exists (select 1 from clinic_finance.desk_payouts where payout_id = q.id) then raise exception 'الطلب غير موجود'; end if;
    if q.status <> 'pending' then return clinic_finance.desk_payout_json(q); end if;   -- already decided (idempotent replay)
    if q.created_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي عامله؛ لازم حد تاني'; end if;
    note := trim(coalesce(p_payload->>'note', ''));
    if p_action = 'reject' then
      if length(note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.doctor_payouts set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = note where id = q.id returning * into q;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_reject', q.id, jsonb_build_object('note', note));
      return clinic_finance.desk_payout_json(q);
    end if;
    newg := nullif(p_payload->>'gross', '')::numeric;
    if newg is not null and newg <> q.gross then
      if length(note) < 3 then raise exception 'اكتب سبب تعديل المبلغ'; end if;
      if newg <= 0 or newg <> round(newg, 2) or newg::text in ('NaN','Infinity','-Infinity') then raise exception 'المبلغ غير صالح'; end if;
      select coalesce(sum(k.fee), 0) + coalesce((select sum(r.fee) from clinic_finance.desk_payout_rx r where r.payout_id = q.id), 0) into payable from clinic_finance.doctor_payout_invoices k where k.payout_id = q.id;
      if newg > payable then raise exception 'المبلغ المعدّل أكبر من أتعاب الفواتير المشمولة (%)', payable; end if;
      update clinic_finance.desk_payouts set adjusted_by = me, adjust_note = note where payout_id = q.id;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_adjust', q.id, jsonb_build_object('from', q.gross, 'to', newg, 'note', note));
      update clinic_finance.doctor_payouts set gross = newg, payload = payload || jsonb_build_object('gross', newg, 'net', newg, 'adjusted_from', q.gross) where id = q.id returning * into q;
    end if;
    if q.gross > clinic_finance.doctor_payable_now(q.doctor_key) then raise exception 'رصيد الطبيب المتاح أقل من المبلغ (المتاح %)؛ ارفض الطلب أو عدّل المبلغ', clinic_finance.doctor_payable_now(q.doctor_key); end if;
    if not exists (select 1 from clinic_finance.shifts where id = q.shift_id and status = 'open') then raise exception 'وردية الاستقبال اللي هيتصرف منها اتقفلت؛ ارفض الطلب وخلي الاستقبال يطلبه تاني من ورديته الجديدة'; end if;
    if clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then
      perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference, q.shift_id, '2120', '1111', q.gross - q.withheld);
    else
      perform clinic_finance.float_doctor_pay(q.id);   -- owner 2026-12-06: no cash in the shift → from the drawer float
    end if;
    update clinic_finance.doctor_payouts set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = coalesce(nullif(note, ''), 'اعتماد صرف من الاستقبال') where id = q.id returning * into q;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_approve', q.id, jsonb_build_object('gross', q.gross, 'shift_id', q.shift_id));
    return clinic_finance.desk_payout_json(q);

  elsif p_action = 'pending_list' then
    if not clinic_finance.desk_approver() then return jsonb_build_object('approver', false, 'items', '[]'::jsonb); end if;
    return jsonb_build_object('approver', true, 'me', me, 'items', coalesce((select jsonb_agg(clinic_finance.desk_payout_json(q2) order by q2.created_at)
      from clinic_finance.doctor_payouts q2 join clinic_finance.desk_payouts d2 on d2.payout_id = q2.id where q2.status = 'pending'), '[]'::jsonb));

  elsif p_action in ('handover', 'receipt') then
    select * into d from clinic_finance.desk_payouts where payout_id = (p_payload->>'id')::uuid for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    perform clinic_reception.access(d.workspace_id, 'book');
    select * into q from clinic_finance.doctor_payouts where id = d.payout_id;
    if q.status <> 'approved' then raise exception 'الصرف لسه ما اتعتمدش'; end if;
    if p_action = 'handover' then
      if d.handed_at is null then
        update clinic_finance.desk_payouts set handed_at = now(), handed_by = me where payout_id = d.payout_id;
        insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_handover', q.id, jsonb_build_object('gross', q.gross));
      end if;
    else
      if coalesce(p_payload->>'path', '') !~ ('^' || d.payout_id::text || '/[A-Za-z0-9._-]{1,120}$') then raise exception 'مسار الإيصال غير صالح'; end if;
      update clinic_finance.desk_payouts set receipt_path = p_payload->>'path', receipt_by = me, receipt_at = now() where payout_id = d.payout_id;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_receipt', q.id, jsonb_build_object('path', p_payload->>'path'));
    end if;
    return clinic_finance.desk_payout_json(q);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.desk_row(p clinic_reception.providers, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare day0 timestamptz := p_day::timestamp at time zone 'Africa/Cairo'; payable numeric; held numeric; pend record; paid numeric; waiting_handover record;
begin
  if p.doctor_key is null then
    return jsonb_build_object('provider_id', p.id, 'name', p.name, 'linked', false, 'state', 'unlinked');
  end if;
  select coalesce(sum(x.fee), 0) into payable from clinic_finance.desk_payable(p.doctor_key) x;
  held := clinic_finance.desk_held(p.doctor_key);
  select q.id, q.gross, q.created_at into pend from clinic_finance.doctor_payouts q where q.doctor_key = p.doctor_key and q.status = 'pending' order by q.created_at desc limit 1;
  select q.id, q.gross, q.reviewed_at into waiting_handover from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts dp on dp.payout_id = q.id
   where q.doctor_key = p.doctor_key and q.status = 'approved' and dp.handed_at is null order by q.reviewed_at desc limit 1;
  select coalesce(sum(q.gross), 0) into paid from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts dp on dp.payout_id = q.id
   where q.doctor_key = p.doctor_key and q.status = 'approved' and dp.handed_at >= day0;
  return jsonb_build_object('provider_id', p.id, 'name', p.name, 'linked', true, 'doctor_key', p.doctor_key,
    'payable', payable, 'held', held, 'paid_today', paid,
    'pending', case when pend.id is null then null else jsonb_build_object('id', pend.id, 'gross', pend.gross, 'created_at', pend.created_at) end,
    'approved', case when waiting_handover.id is null then null else jsonb_build_object('id', waiting_handover.id, 'gross', waiting_handover.gross, 'approved_at', waiting_handover.reviewed_at) end,
    'state', case when pend.id is not null then 'pending'
                  when waiting_handover.id is not null then 'approved'
                  when paid > 0 and (payable > 0 or held > 0) then 'partial'
                  when paid > 0 then 'paid'
                  when payable > 0 then 'ready'
                  else 'nothing' end);
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare out jsonb; k text;
begin
  out := clinic_finance.doctor_payout_before_held_cases(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    if k is null then
      out := out || jsonb_build_object('held_cases', '[]'::jsonb, 'overpaid_cases', '[]'::jsonb, 'overpaid_total', 0, 'not_today', '[]'::jsonb);
    else
      out := out || jsonb_build_object('held_cases', clinic_finance.desk_held_cases(k), 'overpaid_cases', clinic_finance.desk_overpaid_cases(k),
               'not_today', clinic_finance.desk_not_today(k),
               'limit', jsonb_build_object('balance', clinic_finance.doctor_balance(k), 'held', clinic_finance.desk_held(k),
                 'finance', coalesce((select sum(x.fee) from clinic_finance.desk_payable(k) x where x.src = 'finance'), 0),
                 'cap', greatest(0, clinic_finance.doctor_balance(k) - clinic_finance.desk_held(k))));
      out := out || jsonb_build_object('overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(out->'overpaid_cases') e), 0));
    end if;
  end if;
  return out;
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_command_before_fixed(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid; r clinic_finance.doctor_payouts%rowtype; v uuid; mode text;
  gross numeric; tp numeric; wp numeric; tax_amt numeric; wh_amt numeric; pend numeric; pay numeric; bal numeric; held numeric; approve boolean;
begin
  if p_action = 'payout' then
    perform clinic_finance.lock_day();
    me := clinic_finance.require_access('create');
    select * into r from clinic_finance.doctor_payouts where created_by = me and token = p_token;
    if found then return clinic_finance.doctor_command_before_payout2(p_action, p_payload, p_token); end if;   -- idempotent replay: the base compares the payload
    if length(trim(coalesce(p_payload->>'doctor_key', ''))) < 2 then raise exception 'اختر الطبيب'; end if;
    if nullif(p_payload->>'tax_pct', '') is null or nullif(p_payload->>'withholding_pct', '') is null then raise exception 'حدد نسبة الضريبة ونسبة الاستقطاع (اكتب 0 إن لم تنطبق)'; end if;
    gross := (p_payload->>'gross')::numeric; tp := (p_payload->>'tax_pct')::numeric; wp := (p_payload->>'withholding_pct')::numeric;
    if gross is null or gross <= 0 or gross::text in ('NaN', 'Infinity', '-Infinity') or gross <> round(gross, 2) then raise exception 'راجع مبالغ التسوية ومرجع السداد'; end if;
    if tp::text in ('NaN', 'Infinity', '-Infinity') or wp::text in ('NaN', 'Infinity', '-Infinity') or tp < 0 or wp < 0 or tp > 100 or wp > 100 or tp + wp > 100 or tp <> round(tp, 2) or wp <> round(wp, 2) then
      raise exception 'نسبة الضريبة والاستقطاع يجب أن تكون بين 0 و100 ومجموعهما لا يتجاوز 100 بحد أقصى خانتين عشريتين';
    end if;
    tax_amt := round(gross * tp / 100, 2); wh_amt := round(gross * wp / 100, 2);
    if (p_payload->>'withheld')::numeric is distinct from tax_amt + wh_amt then raise exception 'مبلغ الاستقطاع لا يطابق النسب المدخلة (المتوقع %)', tax_amt + wh_amt; end if;
    if nullif(p_payload->>'net', '') is not null and (p_payload->>'net')::numeric is distinct from gross - tax_amt - wh_amt then raise exception 'صافي الصرف لا يطابق المبلغ والنسب'; end if;
    bal := clinic_finance.doctor_balance(p_payload->>'doctor_key'); held := clinic_finance.doctor_held_fees(p_payload->>'doctor_key'); pay := greatest(0, bal - held);
    pend := coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q where q.doctor_key = p_payload->>'doctor_key' and q.status = 'pending'), 0);
    if gross + pend > pay then raise exception 'المبلغ يتجاوز المستحق للصرف الآن (المتاح % — الفواتير غير المسددة كاملة تحجز أتعابها)', greatest(0, pay - pend); end if;
    v := clinic_finance.doctor_command_before_payout2(p_action, p_payload, p_token);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_payout_terms', v, jsonb_build_object(
      'doctor_key', p_payload->>'doctor_key', 'gross', gross, 'tax_pct', tp, 'withholding_pct', wp, 'tax_amount', tax_amt, 'withholding_amount', wh_amt,
      'withheld', tax_amt + wh_amt, 'net', gross - tax_amt - wh_amt, 'balance', bal, 'held_fees', held, 'payable_now', pay, 'pending_before', pend));
    return v;
  elsif p_action = 'payout_review' then
    perform clinic_finance.lock_day();
    me := clinic_finance.require_access('review');
    mode := clinic_finance.payout_review_mode();
    if mode is null then raise exception 'مراجعة صرف مستحقات الأطباء للمدير المالي فقط' using errcode = '42501'; end if;
    approve := (p_payload->>'approve')::boolean;
    select * into r from clinic_finance.doctor_payouts where id = (p_payload->>'id')::uuid;
    if found and r.status = 'pending' and r.created_by <> me and approve is true then
      pay := clinic_finance.doctor_payable_now(r.doctor_key);
      if r.gross > pay then raise exception 'المستحق للصرف الآن أقل من مبلغ التسوية (المتاح %)؛ ارفضها أو أعد إنشاءها بعد سداد الفواتير', pay; end if;
    end if;
    v := clinic_finance.doctor_command_before_payout2(p_action, p_payload, p_token);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_payout_review_gate', v, jsonb_build_object(
      'review_mode', mode, 'approve', approve, 'gross', r.gross, 'payable_now_at_review', pay));
    return v;
  end if;
  return clinic_finance.doctor_command_before_payout2(p_action, p_payload, p_token);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.float_doctor_pay(p_payout uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare q clinic_finance.doctor_payouts%rowtype; f clinic_finance.drawer_floats%rowtype; amt numeric; bal numeric; v uuid; e uuid;
begin
  select * into q from clinic_finance.doctor_payouts where id = p_payout and status = 'pending';
  if not found or not exists (select 1 from clinic_finance.desk_payouts where payout_id = q.id) then raise exception 'طلب الصرف مش موجود'; end if;
  select * into f from clinic_finance.drawer_floats where active order by created_at limit 1 for update;
  amt := q.gross - q.withheld; bal := case when f.id is null then 0 else clinic_finance.float_balance(f.id) end;
  if f.id is null or bal < amt then
    raise exception 'الكاش اللي في وردية الاستقبال (%) والعهدة (%) أقل من مبلغ الصرف', clinic_finance.shift_cash(q.shift_id), bal; end if;
  insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, shift_id, status, post_review, reviewed_by, reviewed_at, review_note,
                                         payout_id, created_by, token)
    values (f.id, 'spend', amt, 'doctor_fee', 'مستحقات طبيب', '2120', left(q.reference, 500), q.shift_id, 'posted', 'ok', public.my_admin_id(), now(),
            'اتعتمد قبل الصرف (صرف حساب الطبيب)', q.id, q.created_by, gen_random_uuid())
    returning id into v;
  e := clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب من عهدة الدرج — ' || q.reference, null, '2120', f.account_code, amt);
  update clinic_finance.float_moves set entry_id = e where id = v;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (public.my_admin_id(), 'float_doctor_fee', v, jsonb_build_object('payout', q.id, 'amount', amt));
  return v;
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_statement(p_doctor text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_name text; v_balance numeric; v_paid_out numeric; v_opening numeric; v_pending numeric; v_now numeric; v_acc numeric; v_inv jsonb;
begin
  perform clinic_finance.require_access('create');
  if p_doctor is null or btrim(p_doctor) = '' then raise exception 'حدد الطبيب'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'راجع فترة الكشف'; end if;
  select max(doctor_name) into v_name from clinic_finance.doctor_contracts where doctor_key = p_doctor;
  return (
  with acc as (select invoice_id, sum(delta) fee from clinic_finance.doctor_accruals where doctor_key = p_doctor group by invoice_id),
  base as (
    select i.id, i.reference, i.patient_ref, i.description, i.created_at, i.amount, i.voided, acc.fee,
      coalesce((select sum(x.amount) from clinic_finance.requests x where x.invoice_id = i.id and x.kind = 'refund' and x.status = 'approved'), 0) refund,
      coalesce((select sum(x.amount) from clinic_finance.insurance_actions x join clinic_finance.insurance_claims c on c.id = x.claim_id where c.invoice_id = i.id and x.kind = 'contractual' and x.status = 'approved'), 0) adj,
      coalesce((select sum(amount) from clinic_finance.payments where invoice_id = i.id), 0) paid_patient,
      coalesce((select sum(x.amount) from clinic_finance.insurance_actions x join clinic_finance.insurance_claims c on c.id = x.claim_id where c.invoice_id = i.id and x.kind = 'payment' and x.status = 'approved'), 0) paid_ins,
      (select string_agg(distinct c.insurer, '، ') from clinic_finance.insurance_claims c where c.invoice_id = i.id) insurer
    from acc join clinic_finance.invoices i on i.id = acc.invoice_id),
  calc as (select *, case when voided then 0 else greatest(0, amount - refund - adj) end net, greatest(0, paid_patient - refund + paid_ins) collected from base),
  st as (select *, case when voided then 'void' when collected >= net - 0.005 then 'paid' when insurer is not null then 'insurance' else 'credit' end status from calc),
  totals as (
    select coalesce(sum(fee), 0) acc_total, coalesce(sum(fee) filter (where status = 'paid'), 0) now_total, coalesce(sum(fee) filter (where status <> 'paid' and fee > 0), 0) pending_total from st),
  listed as (
    select jsonb_agg(jsonb_build_object(
      'invoice_id', s.id, 'reference', s.reference, 'patient_ref', s.patient_ref, 'date', (s.created_at at time zone 'Africa/Cairo')::date, 'amount', s.amount, 'net', s.net, 'collected', s.collected,
      'status', s.status, 'insurer', s.insurer, 'fee', round(s.fee, 2),
      'lines', coalesce((select jsonb_agg(jsonb_build_object('service_code', l.service_code, 'service_name', l.service_name, 'amount', l.amount, 'rate', (l.terms->>'rate')::numeric, 'fee_kind', (select c.fee_kind from clinic_finance.doctor_contracts c where c.id = l.contract_id), 'fixed_amount', (select c.fixed_amount from clinic_finance.doctor_contracts c where c.id = l.contract_id),
                    'fee_estimate', case when (select c.fee_kind from clinic_finance.doctor_contracts c where c.id = l.contract_id) = 'fixed' then round((select c.fixed_amount from clinic_finance.doctor_contracts c where c.id = l.contract_id), 2) else round(greatest(0, l.amount - coalesce(l.line_deduction, 0)) * coalesce((l.terms->>'rate')::numeric, 0) / 100, 2) end) order by l.line_no)
                  from clinic_finance.doctor_allocation_lines l join clinic_finance.doctor_allocations a on a.invoice_id = l.invoice_id and a.doctor_key = p_doctor where l.invoice_id = s.id), '[]'::jsonb)
    ) order by s.created_at desc, s.id) j
    from (select * from st where (created_at at time zone 'Africa/Cairo')::date between p_from and p_to order by created_at desc limit 500) s)
  select jsonb_build_object(
    'doctor_key', p_doctor, 'doctor_name', v_name, 'from', p_from, 'to', p_to,
    'summary', jsonb_build_object(
      'accrued', round(t.acc_total, 2), 'payable_invoices', round(t.now_total, 2), 'pending', round(t.pending_total, 2),
      'paid_out', coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = 'approved'), 0),
      'other_credits', round(clinic_finance.doctor_balance(p_doctor) - (select coalesce(sum(delta), 0) from clinic_finance.doctor_accruals where doctor_key = p_doctor) + coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = 'approved'), 0), 2),
      'balance', clinic_finance.doctor_balance(p_doctor),
      'available_to_pay', greatest(0, clinic_finance.doctor_balance(p_doctor) - t.pending_total)),
    'invoices', coalesce((select j from listed), '[]'::jsonb))
  from totals t);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_statement_detail(p_doctor text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare base jsonb; v_invoices jsonb; v_active boolean; v_uncovered jsonb := null;
begin
  base := clinic_finance.doctor_statement(p_doctor, p_from, p_to);   -- performs the access check and validates the input
  select coalesce(jsonb_agg(inv.v || jsonb_build_object('claim_amount', round(x.claim, 2), 'patient_open', round(x.patient_open, 2), 'insurer_open', round(x.insurer_open, 2)) order by inv.ord), '[]'::jsonb) into v_invoices
  from jsonb_array_elements(coalesce(base->'invoices', '[]'::jsonb)) with ordinality inv(v, ord)
  left join lateral (
    select c.claim,
      greatest(0, greatest(0, i.amount - c.claim) - greatest(0, c.paid_patient - c.refund)) patient_open,
      greatest(0, c.claim - c.adj - c.paid_ins) insurer_open
    from clinic_finance.invoices i
    cross join lateral (select
      coalesce((select sum(k.amount) from clinic_finance.insurance_claims k where k.invoice_id = i.id), 0) claim,
      coalesce((select sum(a.amount) from clinic_finance.insurance_actions a join clinic_finance.insurance_claims k on k.id = a.claim_id where k.invoice_id = i.id and a.kind = 'contractual' and a.status = 'approved'), 0) adj,
      coalesce((select sum(a.amount) from clinic_finance.insurance_actions a join clinic_finance.insurance_claims k on k.id = a.claim_id where k.invoice_id = i.id and a.kind = 'payment' and a.status = 'approved'), 0) paid_ins,
      coalesce((select sum(amount) from clinic_finance.payments where invoice_id = i.id), 0) paid_patient,
      coalesce((select sum(r.amount) from clinic_finance.requests r where r.invoice_id = i.id and r.kind = 'refund' and r.status = 'approved'), 0) refund) c
    where i.id = (inv.v->>'invoice_id')::uuid) x on true;

  select exists(select 1 from clinic_finance.doctor_contracts where doctor_key = p_doctor and status = 'active') into v_active;
  if to_regclass('clinic_reception.orders') is not null and to_regclass('clinic_reception.providers') is not null and to_regclass('clinic_reception.services') is not null and to_regclass('clinic_reception.workspaces') is not null then
    select coalesce(jsonb_agg(jsonb_build_object('order_id', u.id, 'date', u.d, 'service_code', u.code, 'service_name', u.name, 'department', u.department, 'amount', u.amount,
        'reason', case when exists(select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and (c.service_scope = u.code or c.service_scope = 'قسم:' || u.department) and c.valid_from > u.d) then 'starts_later'
                       when exists(select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and (c.service_scope = u.code or c.service_scope = 'قسم:' || u.department) and c.valid_to < u.d) then 'expired'
                       when exists(select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'pending' and (c.service_scope = u.code or c.service_scope = 'قسم:' || u.department)) then 'pending'
                       else 'none' end) order by u.d desc, u.id), '[]'::jsonb) into v_uncovered
    from (select o.id, (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date d, s.code, s.name, s.department, round(o.price * o.quantity * (1 - o.discount / 100), 2) amount
          from clinic_reception.orders o
          join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key = p_doctor
          join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
          join clinic_reception.services s on s.id = o.service_id
          where o.status = 'completed' and (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date between p_from and p_to
            and not exists(select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and (c.service_scope = s.code or c.service_scope = 'قسم:' || s.department)
                           and c.valid_from <= (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date and c.valid_to >= (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date)
          order by 2 desc limit 200) u;
  end if;
  return jsonb_set(base, '{invoices}', v_invoices) || jsonb_build_object('has_active_contract', v_active, 'uncovered', v_uncovered);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_dues_before_rx(p_doctor text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d jsonb; v_inv jsonb; v_pending numeric; v_now numeric; v_sum jsonb;
begin
  d := clinic_finance.doctor_statement_detail(p_doctor, p_from, p_to);   -- access check (create) + input validation + statement fields
  select coalesce(jsonb_agg(x.v || jsonb_build_object('dues_status', x.st, 'selectable', x.st = 'payable', 'payout_id', x.pid) order by x.ord), '[]'::jsonb) into v_inv
  from (
    select inv.ord, inv.v, l.payout_id pid,
      case when l.status = 'approved' then 'paid_out' when l.status = 'pending' then 'requested'
           when inv.v->>'status' = 'paid' then 'payable'
           when inv.v->>'status' = 'insurance' then case when coalesce((inv.v->>'patient_open')::numeric, 0) > 0 and coalesce((inv.v->>'insurer_open')::numeric, 0) > 0 then 'waiting_both'
                                                          when coalesce((inv.v->>'patient_open')::numeric, 0) > 0 then 'waiting_patient' else 'waiting_insurer' end
           else 'waiting_patient' end st
    from jsonb_array_elements(coalesce(d->'invoices', '[]'::jsonb)) with ordinality inv(v, ord)
    left join lateral (select k.payout_id, q.status from clinic_finance.doctor_payout_invoices k join clinic_finance.doctor_payouts q on q.id = k.payout_id
                       where k.doctor_key = p_doctor and k.invoice_id = (inv.v->>'invoice_id')::uuid and q.status in ('pending', 'approved') order by q.created_at desc limit 1) l on true
    where inv.v->>'status' <> 'void' and coalesce((inv.v->>'fee')::numeric, 0) > 0) x;
  v_pending := coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key = p_doctor and status = 'pending'), 0);
  v_now := clinic_finance.doctor_payable_now(p_doctor);
  select jsonb_build_object(
    'payable_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'payable'), 0),
    'requested_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'requested'), 0),
    'paid_out_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'paid_out'), 0),
    'waiting_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' like 'waiting%'), 0),
    'payable_now', v_now, 'pending_payouts', v_pending, 'available_now', greatest(0, v_now - v_pending)) into v_sum
  from jsonb_array_elements(v_inv) i;
  return jsonb_set(d, '{invoices}', v_inv) || jsonb_build_object('dues', v_sum);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_dues_before_overpaid(p_doctor text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d jsonb; rx jsonb; v_inv jsonb; v_sum jsonb;
begin
  d := clinic_finance.doctor_dues_before_rx(p_doctor, p_from, p_to);   -- access check + validation + finance invoices, unchanged
  select coalesce(jsonb_agg(jsonb_build_object(
      'invoice_id', x.invoice_id, 'source', 'reception', 'reference', x.reference, 'patient_ref', x.patient_ref,
      'date', to_char(x.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'lines', jsonb_build_array(jsonb_build_object('service_name', x.service)),
      'fee', case when x.st in ('payable', 'waiting_patient', 'waiting_insurer', 'waiting_both') then x.left_fee else x.fee end,
      'patient_open', x.patient_open, 'insurer_open', x.insurer_open, 'insurer', x.insurer,
      'dues_status', x.st, 'selectable', x.st = 'payable') order by x.created_at), '[]'::jsonb) into rx
  from (select q.*, case when q.left_fee <= 0 and q.pending then 'requested' when q.left_fee <= 0 then 'paid_out'
                         when q.paid then 'payable'
                         when q.patient_open > 0 and q.insurer_open > 0 then 'waiting_both'
                         when q.insurer_open > 0 then 'waiting_insurer' else 'waiting_patient' end st
          from clinic_finance.rx_dues(p_doctor) q
         where (q.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) x;
  v_inv := coalesce(d->'invoices', '[]'::jsonb) || rx;
  select jsonb_build_object(
    'payable_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'payable'), 0),
    'requested_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'requested'), 0),
    'paid_out_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' = 'paid_out'), 0),
    'waiting_total', coalesce(sum((i->>'fee')::numeric) filter (where i->>'dues_status' like 'waiting%'), 0),
    'reception_count', jsonb_array_length(rx)) into v_sum
  from jsonb_array_elements(v_inv) i;
  return jsonb_set(d, '{invoices}', v_inv) || jsonb_build_object('dues', coalesce(d->'dues', '{}'::jsonb) || v_sum);
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare d jsonb; ov jsonb; du jsonb; cap numeric;
begin
  d := clinic_finance.doctor_dues_before_overpaid(p_doctor, p_from, p_to);   -- access check + every line as before
  if jsonb_typeof(d) <> 'object' then return d; end if;
  ov := clinic_finance.desk_overpaid_cases(p_doctor);
  d := d || jsonb_build_object('overpaid_cases', ov, 'overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(ov) e), 0));
  du := coalesce(d->'dues', '{}'::jsonb);
  if du ? 'available_now' then
    cap := greatest(0, clinic_finance.doctor_balance(p_doctor) - clinic_finance.desk_held(p_doctor) - coalesce((du->>'pending_payouts')::numeric, 0));
    d := d || jsonb_build_object('dues', du || jsonb_build_object('available_now_before', du->'available_now',
           'available_now', least((du->>'available_now')::numeric, cap), 'held_all', clinic_finance.desk_held(p_doctor)));
  end if;
  return d;
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if not (clinic_finance.allowed('create') or clinic_finance.allowed('review')) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  return (
  with keys as (
    select doctor_key from clinic_finance.doctor_contracts
    union select doctor_key from clinic_finance.doctor_accruals
    union select doctor_key from clinic_finance.doctor_payouts
    union select doctor_key from clinic_finance.doctor_allocations),
  acc as (select doctor_key, invoice_id, sum(delta) fee from clinic_finance.doctor_accruals where invoice_id is not null group by doctor_key, invoice_id),
  base as (
    select acc.doctor_key, i.id, i.amount, i.voided, acc.fee,
      coalesce((select sum(x.amount) from clinic_finance.requests x where x.invoice_id = i.id and x.kind = 'refund' and x.status = 'approved'), 0) refund,
      coalesce((select sum(x.amount) from clinic_finance.insurance_actions x join clinic_finance.insurance_claims c on c.id = x.claim_id where c.invoice_id = i.id and x.kind = 'contractual' and x.status = 'approved'), 0) adj,
      coalesce((select sum(amount) from clinic_finance.payments where invoice_id = i.id), 0) paid_patient,
      coalesce((select sum(x.amount) from clinic_finance.insurance_actions x join clinic_finance.insurance_claims c on c.id = x.claim_id where c.invoice_id = i.id and x.kind = 'payment' and x.status = 'approved'), 0) paid_ins
    from acc join clinic_finance.invoices i on i.id = acc.invoice_id),
  calc as (select *, case when voided then 0 else greatest(0, amount - refund - adj) end net, greatest(0, paid_patient - refund + paid_ins) collected from base),
  st as (select *, case when voided then 'void' when collected >= net - 0.005 then 'paid' else 'waiting' end status from calc),
  per as (
    select doctor_key, coalesce(sum(fee), 0) accrued, coalesce(sum(fee) filter (where status <> 'paid' and fee > 0), 0) waiting, count(*) filter (where status <> 'paid' and fee > 0) waiting_invoices
    from st group by doctor_key),
  pay as (
    select doctor_key, coalesce(sum(gross) filter (where status = 'approved'), 0) paid_out, coalesce(sum(gross) filter (where status = 'pending'), 0) pending_payouts, count(*) cnt from clinic_finance.doctor_payouts group by doctor_key),
  nm as (select doctor_key, max(doctor_name) doctor_name, bool_or(status = 'active') has_active from clinic_finance.doctor_contracts group by doctor_key),
  rows as (
    select k.doctor_key, coalesce(nm.doctor_name, k.doctor_key) doctor_name, coalesce(nm.has_active, false) has_active,
      coalesce(per.accrued, 0) accrued, coalesce(per.waiting, 0) waiting, coalesce(per.waiting_invoices, 0) waiting_invoices,
      coalesce(pay.paid_out, 0) paid_out, coalesce(pay.pending_payouts, 0) pending_payouts, coalesce(pay.cnt, 0) payout_count,
      clinic_finance.doctor_balance(k.doctor_key) balance,
      exists(select 1 from clinic_finance.doctor_accruals a where a.doctor_key = k.doctor_key) or exists(select 1 from clinic_finance.doctor_allocations a where a.doctor_key = k.doctor_key) has_accruals
    from keys k left join nm on nm.doctor_key = k.doctor_key left join per on per.doctor_key = k.doctor_key left join pay on pay.doctor_key = k.doctor_key)
  select jsonb_build_object('generated_at', now(), 'doctors', coalesce(jsonb_agg(jsonb_build_object(
      'doctor_key', r.doctor_key, 'doctor_name', r.doctor_name, 'has_active_contract', r.has_active,
      'accrued', round(r.accrued, 2), 'paid_out', round(r.paid_out, 2), 'balance', round(r.balance, 2),
      'waiting', round(r.waiting, 2), 'waiting_invoices', r.waiting_invoices,
      'payable_now', round(greatest(0, r.balance - r.waiting), 2), 'pending_payouts', round(r.pending_payouts, 2))
    order by greatest(0, r.balance - r.waiting) desc, r.doctor_name, r.doctor_key), '[]'::jsonb))
  from rows r
  where r.has_accruals or r.payout_count > 0 or r.balance <> 0 or r.pending_payouts > 0);
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_payable(p_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare mode text; result jsonb;
begin
  if not (clinic_finance.allowed('create') or clinic_finance.allowed('review')) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  mode := clinic_finance.payout_review_mode();
  select jsonb_build_object('can_review_payouts', mode is not null, 'review_mode', mode, 'doctors', coalesce(jsonb_agg(jsonb_build_object(
      'doctor_key', d.doctor_key, 'doctor_name', d.doctor_name, 'balance', d.balance, 'held_fees', d.held, 'payable_now', greatest(0, d.balance - d.held),
      'pending', d.pending, 'available_now', greatest(0, greatest(0, d.balance - d.held) - d.pending)) order by d.doctor_name), '[]'::jsonb)) into result
  from (select k.doctor_key, k.doctor_name, clinic_finance.doctor_balance(k.doctor_key) balance, clinic_finance.doctor_held_fees(k.doctor_key) held,
          coalesce((select sum(gross) from clinic_finance.doctor_payouts q where q.doctor_key = k.doctor_key and q.status = 'pending'), 0) pending
        from (select doctor_key, max(doctor_name) doctor_name from clinic_finance.doctor_contracts where status = 'active' and (p_key is null or doctor_key = p_key) group by doctor_key) k) d;
  if p_key is not null then
    result := result || jsonb_build_object('held_invoices', coalesce((select jsonb_agg(jsonb_build_object('invoice_id', a.invoice_id, 'invoice_reference', i.reference, 'fee', a.earned) order by i.reference)
      from clinic_finance.doctor_allocations a join clinic_finance.invoices i on i.id = a.invoice_id
      where a.doctor_key = p_key and a.earned > 0 and not clinic_finance.invoice_fully_paid(a.invoice_id)), '[]'::jsonb));
  end if;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION public.report_doctor_dues_before_balances(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb;
begin
  perform public.report_require('doctor_dues');
  if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'راجع الفترة'; end if;
  with mv as (
    select pr.id provider_id, pr.name, pr.doctor_key, j.source, j.source_id, (j.created_at at time zone 'Africa/Cairo')::date as day,
           l.credit, l.debit, j.description
      from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
      join public.report_workspaces(p_branch) ws on ws.workspace_id = j.workspace_id
      join clinic_reception.providers pr on pr.id = nullif(j.dimensions->>'provider_id', '')::uuid and pr.workspace_id = j.workspace_id
     where (j.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
       and (p_provider is null or pr.id = p_provider)),
  fin as (
    select q.doctor_key, sum(q.gross) paid from clinic_finance.doctor_payouts q
     where q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date between p_from and p_to group by q.doctor_key),
  docs as (
    select pr.id, pr.name, pr.doctor_key from clinic_reception.providers pr
      join public.report_workspaces(p_branch) ws on ws.workspace_id = pr.workspace_id
     where (p_provider is null or pr.id = p_provider)),
  per as (
    select d.id, d.name, d.doctor_key,
           coalesce((select sum(credit) from mv where mv.provider_id = d.id), 0) accrued,
           coalesce((select sum(debit) from mv where mv.provider_id = d.id and mv.source <> 'doctor_payout'), 0) adjustments,
           coalesce((select sum(debit) from mv where mv.provider_id = d.id and mv.source = 'doctor_payout'), 0)
             + coalesce((select paid from fin where fin.doctor_key = d.doctor_key), 0) paid,
           case when d.doctor_key is not null then clinic_finance.doctor_balance(d.doctor_key) end balance
      from docs d)
  select jsonb_build_object(
    'rows', coalesce((select jsonb_agg(jsonb_build_object('provider_id', id, 'doctor', name, 'doctor_key', doctor_key, 'accrued', accrued,
              'adjustments', adjustments, 'paid', paid, 'balance', balance) order by accrued desc, name)
              from per where accrued > 0 or adjustments > 0 or paid > 0 or coalesce(balance, 0) <> 0), '[]'::jsonb),
    'lines', case when p_provider is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('day', mv.day, 'source', mv.source,
              'description', mv.description, 'service', s.name, 'net_revenue', round(o.price * o.quantity * (1 - o.discount / 100), 2),
              'credit', mv.credit, 'debit', mv.debit) order by mv.day, mv.source)
              from mv left join clinic_reception.orders o on o.id = mv.source_id and mv.source = 'doctor_fee'
                      left join clinic_reception.services s on s.id = o.service_id), '[]'::jsonb) end,
    'totals', (select jsonb_build_object('accrued', coalesce(sum(accrued), 0), 'adjustments', coalesce(sum(adjustments), 0),
              'paid', coalesce(sum(paid), 0), 'balance', coalesce(sum(balance), 0)) from per),
    'options', jsonb_build_object('doctors', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from docs), '[]'::jsonb)))
    into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.report_doctor_dues(p_from date, p_to date, p_branch uuid DEFAULT NULL::uuid, p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb; v_rows jsonb;
begin
  v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);
  with r as (
    select e.rw, e.ord, nullif(e.rw->>'doctor_key', '') dk, (e.rw->>'balance')::numeric bal,
           coalesce((e.rw->>'accrued')::numeric, 0) - coalesce((e.rw->>'adjustments')::numeric, 0) - coalesce((e.rw->>'paid')::numeric, 0) movement
      from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality e(rw, ord)),
  c as (
    select r.*, case when r.dk is null or r.bal is null then null else round(r.bal
             - coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                           join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                          where p.doctor_key = r.dk and (j.created_at at time zone 'Africa/Cairo')::date > p_to), 0)
             + coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                          where q.doctor_key = r.dk and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date > p_to), 0), 2) end closing
      from r)
  select coalesce(jsonb_agg(c.rw || jsonb_build_object('closing_balance', c.closing, 'opening_balance', round(c.closing - c.movement, 2)) order by c.ord), '[]'::jsonb)
    into v_rows from c;
  return v || jsonb_build_object('rows', v_rows,
    'totals', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object(
      'opening_balance', coalesce((select sum((x->>'opening_balance')::numeric) from jsonb_array_elements(v_rows) x), 0),
      'closing_balance', coalesce((select sum((x->>'closing_balance')::numeric) from jsonb_array_elements(v_rows) x), 0)));
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_reception_doctor_debts(p_workspace uuid, p_provider uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_prov clinic_reception.providers%rowtype;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if public.money_scope() = 'none' then raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501'; end if;
  if not clinic_reception.correction_staff() then perform clinic_reception.access(p_workspace, 'book'); end if;
  select * into v_prov from clinic_reception.providers where id = p_provider and workspace_id = p_workspace;
  if not found then raise exception 'الطبيب غير موجود'; end if;
  return clinic_finance.doctor_debts(v_prov.doctor_key) || jsonb_build_object('provider_id', v_prov.id, 'name', v_prov.name);
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_statement(p_doctor_key text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin return clinic_finance.with_patient_names(clinic_finance.doctor_statement_pre_names(p_doctor_key, p_from, p_to)); end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_statement_detail(p_doctor_key text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin return clinic_finance.with_patient_names(clinic_finance.doctor_statement_detail_pre_names(p_doctor_key, p_from, p_to)); end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_dues(p_doctor_key text, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_finance.doctor_dues(p_doctor_key, p_from, p_to)
$function$;

CREATE OR REPLACE FUNCTION public.hr_offboarding_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  c clinic_people.offboarding_cases%rowtype; p clinic_people.people%rowtype; l clinic_people.offboarding_lines%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  r text; d date; amt numeric; net jsonb; tid uuid; key text; n integer; bal numeric; due numeric; adv numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;

  if p_action = 'open' then
    if not clinic_people.manage() then raise exception 'فتح إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if rid is not null then select id into v from clinic_people.offboarding_cases where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = nullif(p_payload->>'person_id', '')::uuid for update;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if exists(select 1 from clinic_people.offboarding_cases where person_id = p.id and status not in ('completed', 'cancelled')) then raise exception 'يوجد إجراء إنهاء خدمة مفتوح لهذا الشخص'; end if;
    r := p_payload->>'reason'; if r not in ('resignation', 'termination', 'contract_end', 'other') then raise exception 'اختر سبب إنهاء الخدمة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    insert into clinic_people.offboarding_cases(request_id, person_id, last_day, reason, reason_note, created_by) values (rid, p.id, d, r, trim(coalesce(p_payload->>'reason_note', '')), me) returning id, to_jsonb(offboarding_cases.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_open', v, null, afterj);
    return v;
  end if;

  select * into c from clinic_people.offboarding_cases where id = v for update;
  if not found then raise exception 'الإجراء غير موجود'; end if;
  prior := to_jsonb(c);
  select * into p from clinic_people.people where id = c.person_id;

  if p_action = 'cancel' then
    if not clinic_people.manage() then raise exception 'إلغاء إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُلغى بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    update clinic_people.offboarding_cases set status = 'cancelled', cancel_reason = trim(p_payload->>'reason'), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'change_last_day' then
    if not clinic_people.manage() then raise exception 'تعديل آخر يوم لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُعدَّل آخر يوم بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    update clinic_people.offboarding_cases set last_day = d, status = 'requested', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'load_defaults' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    -- replace only the lines the system generated; manual lines and resolutions of manual lines are kept
    delete from clinic_people.offboarding_lines where case_id = c.id and source <> 'manual';
    key := p.doctor_key;
    if key is not null then
      bal := greatest(0, coalesce(clinic_finance.doctor_balance(key), 0));
      if bal > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_to_him', 'doctor_balance', 'رصيد الطبيب المستحق (حساب الطبيب)', bal, me); end if;
    end if;
    if p.finance_subject is not null then
      due := greatest(0, coalesce(clinic_finance.employee_due(p.finance_subject), 0));
      if due > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_to_him', 'payroll', 'صافي مرتبات مستحقة لم تُصرف', due, me); end if;
      adv := greatest(0, coalesce(clinic_finance.employee_advance(p.finance_subject), 0));
      if adv > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_on_him', 'advance', 'سلف غير مستردة', adv, me); end if;
    end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, ref_id, resolution, created_by)
      select c.id, 'custody', 'custody', i.item_name || ' (' || i.code || ')' || case when i.status = 'with_holder' then '' when i.status = 'lost' then ' — مفقودة' else ' — تالفة' end, i.value, i.id, 'pending', me
      from clinic_people.custody_items i where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged');
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'add_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    r := p_payload->>'kind'; if r not in ('due_to_him', 'due_on_him', 'custody', 'document') then raise exception 'نوع البند غير معروف'; end if;
    amt := coalesce(nullif(p_payload->>'amount', '')::numeric, 0);
    if amt < 0 or amt >= 100000000 or amt <> round(amt, 2) then raise exception 'راجع المبلغ'; end if;
    if length(trim(coalesce(p_payload->>'label', ''))) < 2 then raise exception 'اكتب وصف البند'; end if;
    if r = 'document' then amt := 0; end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, resolution, created_by)
      values (c.id, r, 'manual', trim(p_payload->>'label'), amt, case when r in ('custody', 'document') then 'pending' else 'counted' end, me);
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'remove_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    delete from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id and source = 'manual';
    if not found then raise exception 'يُحذف البند اليدوي فقط؛ للبند التلقائي استخدم «تحميل البيانات» من جديد'; end if;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'resolve_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    select * into l from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id for update;
    if not found or l.kind not in ('custody', 'document') then raise exception 'البند لا يحتاج معالجة'; end if;
    r := p_payload->>'resolution';
    if r not in ('returned', 'deducted', 'waived') or (r = 'deducted' and l.kind = 'document') then raise exception 'اختر معالجة صحيحة للبند'; end if;
    if r = 'deducted' and l.amount <= 0 then raise exception 'لا تُخصم عهدة بلا قيمة'; end if;
    if r = 'waived' and length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب التنازل'; end if;
    update clinic_people.offboarding_lines set resolution = r, resolution_note = trim(coalesce(p_payload->>'note', '')) where id = l.id;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'submit_sheet' then
    perform clinic_finance.require_access('create');
    if c.status <> 'requested' then raise exception 'الكشف مرسل أو مغلق'; end if;
    if not exists(select 1 from clinic_people.offboarding_lines where case_id = c.id) then raise exception 'حمّل بيانات الكشف أو أضف بندًا قبل الإرسال'; end if;
    update clinic_people.offboarding_cases set status = 'sheet_ready', sheet_by = me, sheet_at = now(), return_note = '', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'return_sheet' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب إعادة الكشف'; end if;
    update clinic_people.offboarding_cases set status = 'requested', return_note = trim(p_payload->>'note'), sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'approve' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if c.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الكشف تغير؛ أعد تحميله قبل الاعتماد'; end if;
    if me = c.created_by or me = c.sheet_by then raise exception 'لا يعتمد المخالصة من فتح الإجراء أو أعدّ الكشف'; end if;
    if exists(select 1 from clinic_people.offboarding_lines where case_id = c.id and resolution = 'pending') then raise exception 'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد'; end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'settlement' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للمخالصة'; end if;
    net := clinic_people.offboarding_net(c.id);
    update clinic_people.offboarding_cases set status = 'approved', approved_by = me, approved_at = now(), net_to_him = (net->>'to_him')::numeric, net_on_him = (net->>'on_him')::numeric, net_amount = (net->>'net')::numeric,
      settlement_template_id = tid, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'upload_signed' then
    if not clinic_people.manage() then raise exception 'رفع المخالصة الموقعة لإدارة الموارد البشرية'; end if;
    if c.status <> 'approved' then raise exception 'ارفع الملف بعد اعتماد المخالصة'; end if;
    if coalesce(p_payload->>'url', '') !~ '^https://' or length(p_payload->>'url') > 2000 then raise exception 'رابط الملف الموقع غير صحيح (يبدأ بـ https://)'; end if;
    update clinic_people.offboarding_cases set status = 'signed', signed_url = p_payload->>'url', signed_by = me, signed_at = now(), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'record_payment' then
    perform clinic_finance.require_access('create');
    if c.status not in ('approved', 'signed') then raise exception 'سجّل الصرف بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reference', ''))) < 2 then raise exception 'اكتب مرجع صرف صافي المخالصة'; end if;
    d := coalesce(nullif(p_payload->>'paid_on', '')::date, today);
    update clinic_people.offboarding_cases set payment_reference = trim(p_payload->>'reference'), paid_on = d, paid_by = me, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'issue_certificate' then
    if not clinic_people.manage() then raise exception 'شهادة الخبرة لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'لا تصدر الشهادة قبل اعتماد المخالصة'; end if;
    if c.signed_url is null then
      -- HARD BLOCK: the certificate unlocks only after the signed settlement file; the single exception is the owner role with a recorded reason
      if not public.has_role('super_admin') then raise exception 'لا تصدر شهادة الخبرة قبل رفع المخالصة الموقعة'; end if;
      if length(trim(coalesce(p_payload->>'override_reason', ''))) < 5 then raise exception 'استثناء المالك يحتاج سببًا مكتوبًا'; end if;
    end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'certificate' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للشهادة'; end if;
    update clinic_people.offboarding_cases set cert_issued_at = coalesce(cert_issued_at, now()), cert_issued_by = coalesce(cert_issued_by, me), cert_template_id = tid,
      cert_override_reason = case when c.signed_url is null then trim(p_payload->>'override_reason') else cert_override_reason end,
      cert_override_by = case when c.signed_url is null then me else cert_override_by end, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'stop_insurance' then
    if not clinic_people.manage() then raise exception 'إيقاف التأمينات لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'أوقف التأمينات بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d > today + 31 then raise exception 'راجع تاريخ إيقاف التأمينات'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(d, started_on), stop_reference = trim(coalesce(p_payload->>'reference', '')),
      notification_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    get diagnostics n = row_count;
    update clinic_people.offboarding_cases set insurance_stopped_on = d, insurance_reference = trim(coalesce(p_payload->>'reference', '')), insurance_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('stopped_enrollments', n);

  elsif p_action = 'complete' then
    if not clinic_people.manage() then raise exception 'إغلاق ملف الموظف لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed') then raise exception 'أغلق الملف بعد اعتماد المخالصة'; end if;
    if c.signed_url is null and c.cert_override_reason is null then raise exception 'ارفع المخالصة الموقعة أولًا (أو استثناء مسجّل من المالك)'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) > 0 then raise exception 'سجّل صرف صافي المخالصة قبل إغلاق الملف'; end if;
    key := coalesce(p.doctor_key, p.code);
    update clinic_finance.doctor_contracts set valid_to = c.last_day where status = 'active' and doctor_key = key and valid_from <= c.last_day and valid_to > c.last_day;
    get diagnostics n = row_count;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(c.last_day, started_on), stop_reference = 'أُوقف عند إغلاق ملف الموظف', revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    update clinic_people.people set status = 'ended', end_date = c.last_day where id = c.person_id;
    update clinic_people.offboarding_cases set status = 'completed', completed_at = now(), completed_by = me, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('contracts_closed', n);
    if c.last_day <= today and p.admin_id is not null then
      update public.admins set active = false where id = p.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
    end if;

  else
    raise exception 'إجراء غير متاح';
  end if;

  select to_jsonb(x) || coalesce(afterj, '{}'::jsonb) into afterj from clinic_people.offboarding_cases x where id = c.id;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_' || p_action, c.id, prior, afterj);
  return c.id;
end $function$;

