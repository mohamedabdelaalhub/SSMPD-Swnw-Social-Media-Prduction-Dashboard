-- Owner 2026-12-05 (relayed by main chat 7): «صلّح صرف د.إلهام» + «اتصرف لها 200 من الدرج زي ماسا» + «وحسابها 225».
-- Live 2026-12-05 ~21:50Z (read-only):
--   desk payout 802cbb7e… EMP-000037: approved 300, cash, shift dd48c476 (open), handed_at NULL; finance entry doctor_payment
--   Dr 2120 300 / Cr 1123 300 on that shift; desk_payout_rx → RX-300 (b0ca3092…), whose order 1dcff3e8… the owner VOIDED at 22:25
--   (service_void_doctor 2120 −300). The case was re-booked as Vezeeta 19:00 → RX-303 (feb2cd18…, order 51261c96…, 600, credit
--   applied, due 0), doctor_fee 225. doctor_balance 235 / held 300 / payable_now 235; shift_cash 3400.
-- This script (one transaction, owner's account):
--   1. the payout becomes 200: finance entry 'doctor_payment_reduce' Dr 1111 (→ the shift's cash account) / Cr 2120 100 on the SAME shift
--      — the 100 not handed out goes back to the shift cash; doctor_payouts.gross 300 → 200 (payload gross/net, adjusted_from 300);
--      desk_payouts.adjust_note / adjusted_by; audit 'desk_payout_adjust'.
--   2. the payout line moves from the voided RX-300 to RX-303 with fee 200 → RX-303 keeps 25 payable in «صرف الحساب».
--   3. marked handed («اتسلّم») by the requester (Zeina), audit 'desk_payout_handover' — the 200 left the drawer.
-- Stops if anything differs from the above (status, amounts, links, RX-303 not executed / not paid, shift closed, already corrected).
-- Prints BEFORE / AFTER: her doctor_balance (2120+1194), desk_held, payable_now, RX-303 payable, shift cash.
-- Expected: shift cash +100 (3400 → 3500 at the time of reading; main chat compares with Masa after Zeina's remaining entries),
-- doctor_balance +100 (her RX-303 25 + RX-305 10 + the older RX-11 300 not paid yet), RX-303 payable 25.
-- ENDS IN ROLLBACK — main chat changes the last line to COMMIT with the owner's words.
begin;
set local lock_timeout = '5s';
do $$
declare
  pid constant uuid := '802cbb7e-bcba-4647-a0a4-c2b8910d0175';
  old_inv constant uuid := 'b0ca3092-b289-41ad-ab7f-fa2f2ed6b8a4';
  new_inv constant uuid := 'feb2cd18-dc58-46dd-998f-f3aa1a0d8a64';
  shift constant uuid := 'dd48c476-52e6-4fc5-b07e-9b47f8af3d08';
  owner_adm constant uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  owner_u uuid; q clinic_finance.doctor_payouts%rowtype; d clinic_finance.desk_payouts%rowtype; o record;
  b_bal numeric; b_held numeric; b_now numeric; b_cash numeric; b_pay numeric;
  note constant text := 'تصحيح بأمر المالك 2026-12-05: الحالة اتلغت (RX-300) واتسجلت فيزيتا (RX-303، نسبتها 225)؛ اتصرف لها 200 من الدرج — الـ100 رجعت للوردية والـ25 الباقية مستحقة';
begin
  owner_u := (select user_id from public.admins where id = owner_adm and active and role = 'super_admin');
  if owner_u is null then raise exception 'حساب المالك مش موجود'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_u::text, true);

  select * into q from clinic_finance.doctor_payouts where id = pid for update;
  select * into d from clinic_finance.desk_payouts where payout_id = pid for update;
  if q.status <> 'approved' or q.gross <> 300 or q.withheld <> 0 or q.method <> 'cash' or q.doctor_key <> 'EMP-000037' or q.shift_id <> shift then
    raise exception 'الصرف اتغير (status %, gross %) — راجع', q.status, q.gross; end if;
  if d.handed_at is not null then raise exception 'الصرف اتعلّم «اتسلّم» قبل كده — راجع'; end if;
  if (select count(*) from clinic_finance.desk_payout_rx where payout_id = pid) <> 1
     or not exists (select 1 from clinic_finance.desk_payout_rx where payout_id = pid and rx_invoice_id = old_inv and fee = 300) then
    raise exception 'سطر الصرف مش مربوط بـRX-300 بـ300 — راجع'; end if;
  if exists (select 1 from clinic_finance.entries where source = 'doctor_payment_reduce' and source_id = pid) then raise exception 'اتصلح قبل كده'; end if;
  if (select status from clinic_reception.orders where id = '1dcff3e8-5b1a-4ad4-8dfd-2ee03d5af0da') <> 'cancelled' then raise exception 'RX-300 لسه مش ملغي'; end if;
  select i.invoice_no, clinic_reception.due(i.id) due, o2.status, o2.doctor_fee, p.doctor_key into o
    from clinic_reception.invoices i join clinic_reception.orders o2 on o2.id = i.order_id join clinic_reception.providers p on p.id = o2.provider_id where i.id = new_inv;
  if o.invoice_no is distinct from 303 or o.status <> 'completed' or o.doctor_fee <> 225 or o.doctor_key <> 'EMP-000037' or o.due <> 0 then
    raise exception 'RX-303 مش جاهزة (رقم %, حالة %, نسبة %, باقي %) — شغّل بعد ما زيارة 9:00 تتنفّذ وتتقفل', o.invoice_no, o.status, o.doctor_fee, o.due; end if;
  if exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts p2 on p2.id = x.payout_id
              where x.rx_invoice_id = new_inv and p2.status in ('pending', 'approved')) then raise exception 'RX-303 عليها صرف تاني — راجع'; end if;
  if (select status from clinic_finance.shifts where id = shift) <> 'open' then raise exception 'الوردية اتقفلت — راجع'; end if;

  b_bal := clinic_finance.doctor_balance('EMP-000037'); b_held := clinic_finance.desk_held('EMP-000037'); b_now := clinic_finance.doctor_payable_now('EMP-000037');
  b_cash := clinic_finance.shift_cash(shift);
  raise notice 'BEFORE: doctor_balance %, desk_held %, payable_now %, shift_cash %', b_bal, b_held, b_now, b_cash;

  -- 1. 300 → 200: 100 back to the shift
  perform clinic_finance.post('doctor_payment_reduce', pid, 'تخفيض صرف مستحقات طبيب 300 → 200 — ' || q.reference, shift, '1111', '2120', 100);
  update clinic_finance.doctor_payouts set gross = 200, payload = payload || jsonb_build_object('gross', 200, 'net', 200, 'adjusted_from', 300, 'invoice_ids', jsonb_build_array(new_inv))
   where id = pid;
  update clinic_finance.desk_payouts set adjusted_by = owner_adm, adjust_note = note where payout_id = pid;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (owner_adm, 'desk_payout_adjust', pid,
    jsonb_build_object('from', 300, 'to', 200, 'note', note, 'from_invoice', old_inv, 'to_invoice', new_inv, 'after_approval', true));
  -- 2. the line follows the case: RX-300 (void) → RX-303, fee 200 (25 stays payable)
  update clinic_finance.desk_payout_rx set rx_invoice_id = new_inv, fee = 200 where payout_id = pid and rx_invoice_id = old_inv;
  -- 3. handed out (200 from the drawer)
  update clinic_finance.desk_payouts set handed_at = now(), handed_by = d.requested_by where payout_id = pid;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (owner_adm, 'desk_payout_handover', pid, jsonb_build_object('gross', 200, 'by', d.requested_by, 'recorded_by_fix', true));

  raise notice 'AFTER: doctor_balance % (Δ %), desk_held %, payable_now %, shift_cash % (Δ %)',
    clinic_finance.doctor_balance('EMP-000037'), clinic_finance.doctor_balance('EMP-000037') - b_bal, clinic_finance.desk_held('EMP-000037'),
    clinic_finance.doctor_payable_now('EMP-000037'), clinic_finance.shift_cash(shift), clinic_finance.shift_cash(shift) - b_cash;
  select coalesce(sum(fee), 0) into b_pay from clinic_finance.desk_payable('EMP-000037') where invoice_id = new_inv;
  raise notice 'AFTER: RX-303 payable in «صرف الحساب» = % (expected 25)', b_pay;
  if clinic_finance.shift_cash(shift) - b_cash <> 100 then raise exception 'CHECK: الوردية ما زادتش 100'; end if;
  if clinic_finance.doctor_balance('EMP-000037') - b_bal <> 100 then raise exception 'CHECK: رصيد الدكتورة ما زادش 100'; end if;
  raise notice 'CHECKS OK';
end $$;
select 'AFTER' phase, q.gross, q.status, d.handed_at is not null handed, d.adjust_note, (select jsonb_agg(to_jsonb(x)) from clinic_finance.desk_payout_rx x where x.payout_id = q.id) rx
  from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id = q.id where q.id = '802cbb7e-bcba-4647-a0a4-c2b8910d0175';
rollback;   -- change to COMMIT to apply (main chat, with the owner's words)
