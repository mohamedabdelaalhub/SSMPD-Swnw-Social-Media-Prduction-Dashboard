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
                            from clinic_finance.desk_payable(p.doctor_key, array[clinic_finance.ws_branch(p.workspace_id)]) x), '[]'::jsonb),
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
    if exists (select 1 from clinic_finance.doctor_payouts where doctor_key = p.doctor_key and status = 'pending' and branch_id = clinic_finance.ws_branch(ws)) then raise exception 'فيه طلب صرف معلّق للدكتور ده؛ مستني الاعتماد'; end if;
    select s.finance_shift_id into fin_shift from clinic_reception.shifts s join clinic_finance.shifts f on f.id = s.finance_shift_id and f.status = 'open'
     where s.workspace_id = ws and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1;
    if fin_shift is null then raise exception 'افتح وردية الخزينة الأول علشان تصرف من الكاش'; end if;
    if (select fs.branch_id from clinic_finance.shifts fs where fs.id = fin_shift) is distinct from clinic_finance.ws_branch(ws) then raise exception 'وردية الخزينة بتاعتك تخص فرع تاني غير فرع الاستقبال ده — كل فرع بيصرف من خزنته'; end if;
    select coalesce(sum(x.fee), 0), coalesce(jsonb_agg(x.invoice_id order by x.invoice_id), '[]'::jsonb) into gross, ids from clinic_finance.desk_payable(p.doctor_key, array[clinic_finance.ws_branch(p.workspace_id)]) x;
    if gross <= 0 then raise exception 'مفيش مبلغ مستحق للصرف دلوقتي (الأتعاب بتتصرف بعد ما الفواتير تتدفع بالكامل)'; end if;
    if gross > clinic_finance.doctor_payable_now(p.doctor_key, array[clinic_finance.ws_branch(p.workspace_id)]) then raise exception 'المبلغ أكبر من رصيد الطبيب المتاح؛ كلّم المحاسب'; end if;
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
    values (p.doctor_key, gross, 0, 'cash', fin_shift, 'صرف استقبال — ' || p.name || ' — ' || to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') || ' — ' || right(p_token::text, 8),
            coalesce((select min(i.created_at at time zone 'Africa/Cairo')::date from clinic_finance.invoices i where i.id in (select (jsonb_array_elements_text(ids))::uuid)), current_date),
            (now() at time zone 'Africa/Cairo')::date,
            jsonb_build_object('doctor_key', p.doctor_key, 'gross', gross, 'tax_pct', 0, 'withholding_pct', 0, 'withheld', 0, 'net', gross, 'method', 'cash',
                               'shift_id', fin_shift, 'invoice_ids', ids, 'channel', 'reception_desk', 'provider_id', p.id), me, p_token)
    returning * into q;
    insert into clinic_finance.doctor_payout_invoices(payout_id, invoice_id, doctor_key, fee)
      select q.id, x.invoice_id, p.doctor_key, x.fee from clinic_finance.desk_payable(p.doctor_key, array[clinic_finance.ws_branch(p.workspace_id)]) x where x.src = 'finance';
    insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee)
      select q.id, x.invoice_id, p.doctor_key, x.fee from clinic_finance.desk_payable(p.doctor_key, array[clinic_finance.ws_branch(p.workspace_id)]) x where x.src = 'reception';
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
    if q.gross > clinic_finance.doctor_payable_now(q.doctor_key, array[q.branch_id]) then raise exception 'رصيد الطبيب المتاح أقل من المبلغ (المتاح %)؛ ارفض الطلب أو عدّل المبلغ', clinic_finance.doctor_payable_now(q.doctor_key, array[q.branch_id]); end if;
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
end $function$
