-- One case, owner report 2026-12-05 (relayed by main chat 7): «صرف د.إلهام قدري طلع غلط 300».
-- RX-300 (order 1dcff3e8…, «كشف أطفال — استشاري» 600, EMP-000037, agreement 50%) came from Vezeeta, but the appointment was created by
-- «الحجز التلقائي» with source 'unknown', so the platform cut (25% = 150) was not taken off before the split: fee 300 instead of
-- (600 − 150) × 50% = 225 (rule 20261126200000_platform_doctor_fee, owner 2026-11-26). The desk payout 802cbb7e… (300) was requested
-- at the full amount (no lower amount / reason reached the server) and approved by the general manager at 19:35Z; it is already posted
-- (2120 → 1111), so the payout itself is NOT touched.
-- What this does (exactly the 2026-11-26 platform-fix logic, for this one order):
--   1. appointment source 'unknown' → 'vezeeta' (evidence 'patient'), one clinic_reception.audit row 'source_fix';
--      → the Vezeeta month-end line (25% expense, #899) now includes this visit.
--   2. diff = fee 300 − 225 = 75: the part the doctor still has unpaid in 2120 (liability) → Dr 2120 / Cr 5111 'doctor_fee_platform';
--      the rest (already paid out) → Dr 1194 / Cr 5111 'doctor_receivable_platform' — a debt the post() wrapper nets off her NEXT doctor_fee.
--      Reception journal + the clinic_finance mirror, actor = a real super admin (not «Admin Test»).
--   3. orders.doctor_fee 300 → 225 and one row in clinic_finance.platform_fee_fixes.
-- Patient name is not used anywhere. ENDS IN ROLLBACK — main chat changes the last line to COMMIT only with the owner's words.
begin;
set local lock_timeout = '5s';

do $$
declare
  o_id constant uuid := '1dcff3e8-5b1a-4ad4-8dfd-2ee03d5af0da';
  inv_id constant uuid := 'b0ca3092-b289-41ad-ab7f-fa2f2ed6b8a4';
  actor uuid; o record; ap record; cut numeric; diff numeric; liability numeric; recv numeric; dims jsonb; paid boolean; v uuid; e uuid;
  bal_2120_before numeric; bal_1194_before numeric;
begin
  select a.id into actor from public.admins a where a.active and coalesce(a.name, '') <> 'Admin Test' and a.role = 'super_admin'
   order by (a.name like '%عبدالعال%') desc, a.id limit 1;
  if actor is null then raise exception 'مفيش سوبر أدمن حقيقي يتسجل باسمه التصحيح'; end if;

  select o2.*, v2.visit_no, v2.appointment_id, ag.rate, s.name service into o
    from clinic_reception.orders o2 join clinic_reception.visits v2 on v2.id = o2.visit_id
    join clinic_reception.doctor_agreements ag on ag.id = o2.agreement_id join clinic_reception.services s on s.id = o2.service_id
   where o2.id = o_id;
  if not found or o.status <> 'completed' or o.doctor_fee <> 300 or o.net_revenue <> 600 or o.rate <> 50 then
    raise exception 'الحالة اتغيرت (fee %, net %, rate %) — راجع قبل التطبيق', o.doctor_fee, o.net_revenue, o.rate; end if;
  if exists (select 1 from clinic_finance.platform_fee_fixes where order_id = o_id) then raise exception 'اتصلحت قبل كده'; end if;
  select * into ap from clinic_reception.appointments where id = o.appointment_id for update;
  if ap.source is distinct from 'unknown' then raise exception 'مصدر الحجز مش unknown (%) — راجع', ap.source; end if;

  -- 1. source → vezeeta
  update clinic_reception.appointments set source = 'vezeeta', source_evidence = 'patient' where id = ap.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (o.workspace_id, actor, 'source_fix', ap.id, jsonb_build_object('from', 'unknown', 'to', 'vezeeta', 'order_id', o_id,
          'why', 'بلاغ الاستقبال 2026-12-05: الحالة من فيزيتا والحجز التلقائي سجّلها unknown'));

  -- 2. the fee difference (2026-11-26 logic)
  cut := clinic_reception.platform_cut(o_id, o.net_revenue);
  if cut <> 150 then raise exception 'نسبة المنصة طلعت % مش 150 — راجع', cut; end if;
  diff := least(o.doctor_fee, round(cut * o.rate / 100, 2));                       -- 75
  select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'doctor_fee' and j.source_id = o_id;
  if dims is null then raise exception 'قيد أتعاب الطبيب مش موجود'; end if;
  bal_2120_before := -clinic_reception.balance(o.workspace_id, '2120', 'provider_id', dims->>'provider_id');
  bal_1194_before := clinic_reception.balance(o.workspace_id, '1194', 'provider_id', dims->>'provider_id');
  liability := bal_2120_before;
  paid := exists (select 1 from clinic_finance.desk_payout_rx x where x.rx_invoice_id = inv_id);
  recv := greatest(0, diff - greatest(liability, 0));
  if diff - recv > 0 then
    insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
      values (o.workspace_id, 'doctor_fee_platform', o_id, 'تصحيح أتعاب المنفّذ — نسبة المنصة تتخصم الأول (فيزيتا)', dims, actor) returning id into v;
    insert into clinic_reception.journal_lines values (v, '2120', diff - recv, 0), (v, '5111', 0, diff - recv);
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('reception_doctor_fee_platform', v, 'تصحيح أتعاب المنفّذ — نسبة المنصة تتخصم الأول (فيزيتا)', null, actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, clinic_reception.account('2120'), diff - recv, 0), (e, clinic_reception.account('5111'), 0, diff - recv);
    update clinic_reception.journal set finance_entry_id = e where id = v;
  end if;
  if recv > 0 then
    insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
      values (o.workspace_id, 'doctor_receivable_platform', o_id, 'مبلغ مستحق من الطبيب بعد تصحيح أتعاب سبق صرفها (فيزيتا)', dims, actor) returning id into v;
    insert into clinic_reception.journal_lines values (v, '1194', recv, 0), (v, '5111', 0, recv);
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('reception_doctor_receivable_platform', v, 'مبلغ مستحق من الطبيب بعد تصحيح أتعاب سبق صرفها (فيزيتا)', null, actor) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, clinic_reception.account('1194'), recv, 0), (e, clinic_reception.account('5111'), 0, recv);
    update clinic_reception.journal set finance_entry_id = e where id = v;
  end if;

  -- 3. the order and the fix log
  update clinic_reception.orders set doctor_fee = o.doctor_fee - diff where id = o_id;
  insert into clinic_finance.platform_fee_fixes(order_id, workspace_id, visit_no, source, service, performer, net, platform_cut, referral, rate, old_fee, new_fee, paid_out, receivable)
    values (o_id, o.workspace_id, o.visit_no, 'vezeeta', o.service, 'doctor', o.net_revenue, cut, 0, o.rate, o.doctor_fee, o.doctor_fee - diff, paid, recv);

  raise notice 'RX-300: source unknown -> vezeeta; platform cut %; fee % -> %; diff %: from unpaid 2120 % , owed back (1194) %; paid out already: %',
    cut, o.doctor_fee, o.doctor_fee - diff, diff, diff - recv, recv, paid;
  raise notice 'EMP-000037 balances: 2120 % -> %, 1194 % -> %', bal_2120_before,
    -clinic_reception.balance(o.workspace_id, '2120', 'provider_id', dims->>'provider_id'), bal_1194_before,
    clinic_reception.balance(o.workspace_id, '1194', 'provider_id', dims->>'provider_id');
  -- checks (expected: fee 225, diff 75 fully booked, payout untouched)
  if (select doctor_fee from clinic_reception.orders where id = o_id) <> 225 then raise exception 'CHECK: fee مش 225'; end if;
  if (select gross from clinic_finance.doctor_payouts where id = '802cbb7e-bcba-4647-a0a4-c2b8910d0175') <> 300 then raise exception 'CHECK: الصرف اتلمس'; end if;
  if (-clinic_reception.balance(o.workspace_id, '2120', 'provider_id', dims->>'provider_id')) - bal_2120_before
     - (clinic_reception.balance(o.workspace_id, '1194', 'provider_id', dims->>'provider_id') - bal_1194_before) <> -75 then raise exception 'CHECK: الفرق مش 75'; end if;
  raise notice 'CHECKS OK';
end $$;

rollback;   -- change to COMMIT to apply (main chat, with the owner's words)
