// ci:fast
// RCM phase 1a — «دفع مؤقت لحد الموافقة» + approval cases + bank-only refund + patient bank accounts (20261213100000, PGlite,
// check_function_bodies on): the REAL migration and rollback over stand-ins of the live pieces (payer_contract_check / set_payer /
// payer_quote / clinic_reception_command / review_operation with their real contracts, clinic_reception.post, due, credit_free,
// doctor_reduction, check_money_reference, Vault + pgcrypto).
//   - booking with payer_pending: saved without approval no / photo; without the flag the old hard gate still refuses; no quote while pending
//   - 'order_payer' pending: flag set before the inner body, no quote, a case per order
//   - 15 days: record on day 15 works, day 16 → late_rejected from the server with no journal row; temporary cash refused after the deadline
//   - maker ≠ checker: the recorder cannot confirm / reject; accountant confirms → approval_conversion request
//   - FM approval required; recorder / confirmer refused; FM-confirmed → only the super admin approves
//   - after-service conversion: claim J, payer_credit, contractual C − P, invoice 1122 = 0, patient credit X, doctor fee pro-rata + 1194 debt
//   - before-service conversion: pending cleared, contract quote made, nothing posted
//   - refund by request ≤ X, one open per case, FM approves, accountant pays from the bank (Dr 2150 / Cr 1112) with a saved active account,
//     approver cannot pay, duplicate reference refused
//   - bank accounts: no key → clear refusal; IBAN mod-97; maker ≠ checker; duplicate (other spacing / case) → the existing one; another
//     file refused; reception refused; no direct table access; reveal = accountant only, logged; FM masked
//   - customer service sees cases without money; rollback refused once used, else restores the saved bodies; live test carries the body
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
const MIG = fs.readFileSync('supabase/migrations/20261213100000_rcm_approval_cases.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261213100000_rcm_approval_cases.rollback.sql', 'utf8');
const LIVE = fs.readFileSync('tests/approval-cases-live-rollback.sql', 'utf8');
// fix 20261213200000 (found by the 1b live dry-run step 07): approval_case_json VOLATILE so «ابدأ» sees the case it just inserted
const MIG2 = fs.readFileSync('supabase/migrations/20261213200000_rcm_approval_case_json_volatile.sql', 'utf8');
const RB2 = fs.readFileSync('supabase/rollbacks/20261213200000_rcm_approval_case_json_volatile.rollback.sql', 'utf8');
const LIVE_UI = fs.readFileSync('tests/approval-cases-ui-live-rollback.sql', 'utf8');
// 20261213300000 (finance screen, rule 9): last_refund.approved_by_me so the approver never sees «سجّل التحويل البنكي»
const MIG3 = fs.readFileSync('supabase/migrations/20261213300000_rcm_case_json_refund_me.sql', 'utf8');
const RB3 = fs.readFileSync('supabase/rollbacks/20261213300000_rcm_case_json_refund_me.rollback.sql', 'utf8');
const LIVE_FIN = fs.readFileSync('tests/approval-cases-finance-live-rollback.sql', 'utf8');
const { U, WS, BR, REC, REC2, ACC, FM, FM2, SUP, CS, ACC2, PAT, PAT2, SVC, CONS, SVC5, SVC4, PROV, CON, ENT, STUBS, SEED, boot, as, one, val, err, execErr, tok, rpc, rpcErr, bank, bankErr, journalCount, scenario } = require('./helpers/approval-cases-pglite.cjs');

(async () => {
  const db = await boot();
  await db.exec(MIG);
  assert.match(await execErr(db, MIG), /تم تطبيق هذا الملف من قبل/);
  // before the fix: «ابدأ» on a booking with no active case answers NULL (STABLE json in the same statement as the insert)
  { await as(db, REC); const ap0 = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by, payer_kind, payer_contract_id, payer_pending) values ($1,$2,$3,$4,$5,'contract',$6,true) returning id`, [WS, PAT2, SVC, PROV, REC, CON])).id;
    assert.equal(await rpc(db, 'start', { appointment_id: ap0 }), null, 'reproduces the live step 07 bug');
    await db.exec(`delete from clinic_reception.approval_case_events; delete from clinic_reception.approval_cases; delete from clinic_reception.audit; delete from clinic_reception.commands; delete from clinic_reception.appointments where id = '${ap0}'`); }
  await db.exec(MIG2); await db.exec(MIG3);
  assert.match(await execErr(db, MIG3), /تم تطبيق هذا الملف من قبل/);
  assert.equal(await val(db, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 'v');

  // ---------- the hard gate stays the default; pending booking saves without approval no / photo
  await as(db, REC);
  const apStrict = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by) values ($1,$2,$3,$4,$5) returning id`, [WS, PAT, SVC, PROV, REC])).id;
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apStrict, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-1' }), REC]), /رقم موافقة التغطية/);
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apStrict, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_pending: true }), REC]), /الكوبون/);
  const A = await scenario(db, { daysAgo: 15 });
  assert.ok(A.caseId, 'pending booking starts a case');
  let ap = await one(db, `select payer_pending, payer_kind, payer_auth_ref, payer_proof_path from clinic_reception.appointments where id = $1`, [A.ap]);
  assert.deepEqual([ap.payer_pending, ap.payer_kind, ap.payer_auth_ref, ap.payer_proof_path], [true, 'contract', null, null]);
  assert.equal(A.quote, null, 'no contract quote while pending (covers payer_arrival + order_payer)');
  assert.equal(await val(db, `select price from clinic_reception.orders where id = $1`, [A.ord]), '1500');
  // consultation never needs the approval: pending flag ignored → the old (consult) path
  const apCons = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by) values ($1,$2,$3,$4,$5) returning id`, [WS, PAT, CONS, PROV, REC])).id;
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apCons, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-1', payer_pending: true }), REC]), /موافقة التغطية/);

  // ---------- link the temporary cash, view as reception and as customer service
  let r = await rpc(db, 'link_payment', { case_id: A.caseId, payment_id: A.pay });
  assert.equal(r.temp_paid, 1500); assert.equal(r.status, 'cash_temporary');
  assert.match(await rpcErr(db, 'link_payment', { case_id: A.caseId, payment_id: A.pay }), /حالة تانية/);
  assert.equal(r.days_passed, 15); assert.equal(r.days_left, 0); assert.equal(r.bucket, '13-15'); assert.equal(r.alert_accountant, true); assert.equal(r.alert_fm, true);
  await as(db, CS);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.temp_paid, undefined, 'customer service: no amounts'); assert.equal(r.status, 'cash_temporary');
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId }), /مش مسموح/);

  // ---------- record on day 15 (inclusive) works; recorder cannot confirm
  await as(db, REC);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'M', coverage_percent: 80, proof_path: 'approvals/a1.jpg' }), /قصير/);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 120, proof_path: 'approvals/a1.jpg' }), /بين 0 و100/);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 80, proof_path: 'approvals/missing.jpg' }), /ارفع صورة/);
  r = await rpc(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.status, 'recorded');
  assert.deepEqual([r.cash_amount, r.contract_amount, r.payer_share, r.patient_share, r.contractual_diff, r.difference_for_patient], ['1500.00', '1000.00', '800.00', '200.00', '500.00', 1300].map((x, i) => i < 5 ? Number(x) : x));
  assert.equal(r.can_confirm, false, 'the recorder never sees confirm');
  assert.equal(r.recorded.role_label, 'استقبال'); assert.equal(r.recorded.name, 'منى سالم');
  await as(db, REC);
  assert.match(await rpcErr(db, 'confirm', { case_id: A.caseId }), /مفيش صلاحية|تأكيد الموافقة/);
  // a reception user who is ALSO an accountant still cannot confirm what he recorded
  await db.exec(`insert into public.admin_extra_roles values ('${REC}', 'accountant')`);
  assert.match(await rpcErr(db, 'confirm', { case_id: A.caseId }), /شخص تاني/);
  assert.match(await rpcErr(db, 'reject', { case_id: A.caseId, reason: 'غلط' }), /شخص تاني/);
  await db.exec(`delete from public.admin_extra_roles where admin_id = '${REC}'`);

  // ---------- day 16 → late_rejected from the server, nothing posted
  const L = await scenario(db, { daysAgo: 16 });
  const j0 = await journalCount(db);
  r = await rpc(db, 'record', { case_id: L.caseId, auth_ref: 'LATE-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.status, 'late_rejected'); assert.equal(r.late_auth_ref, 'LATE-1'); assert.equal(r.bucket, '15+');
  assert.equal(await journalCount(db), j0, 'late approval posts nothing');
  assert.match(await rpcErr(db, 'request_refund', { case_id: L.caseId, amount: 10 }), /بعد اعتماد/);
  const L2 = await scenario(db, { daysAgo: 20, paid: 0 });
  const pL2 = (await one(db, `insert into clinic_reception.payments(workspace_id, patient_id, method, amount) values ($1, $2, 'cash', 100) returning id`, [WS, PAT])).id;
  assert.match(await rpcErr(db, 'link_payment', { case_id: L2.caseId, payment_id: pL2 }), /المهلة خلصت/);

  // ---------- accountant confirms → request; FM approves (recorder / confirmer refused)
  await as(db, ACC);
  r = await rpc(db, 'confirm', { case_id: A.caseId });
  assert.equal(r.status, 'confirmed'); assert.equal(r.confirmed.role_label, 'محاسب'); assert.equal(r.confirmed.name, 'أحمد علي');
  const reqA = r.pending_request.id;
  assert.equal(await val(db, `select kind from clinic_reception.requests where id = $1`, [reqA]), 'approval_conversion');
  assert.match(await rpcErr(db, 'decide', { request_id: reqA, approve: true }), /للمدير المالي بس/);
  await as(db, REC);
  assert.match(await err(db, `select clinic_reception.review_operation($1, $2::jsonb, $3)`, [WS, JSON.stringify({ id: reqA, approve: 'true' }), REC]), /للمدير المالي أو الإدارة بس/);
  await as(db, FM);
  assert.match(await err(db, `select clinic_reception.review_operation($1, $2::jsonb, $3)`, [WS, JSON.stringify({ id: reqA, approve: 'true' }), ACC]), /شخص تاني/);
  // legacy kinds still go to the saved body
  const legacy = await one(db, `insert into clinic_reception.requests(workspace_id, kind, amount, payload, reason, evidence, created_by) values ($1, 'refund', 1, '{}', 'x', 'x', $2) returning id`, [WS, REC]);
  assert.deepEqual((await one(db, `select clinic_reception.review_operation($1, $2::jsonb, $3) r`, [WS, JSON.stringify({ id: legacy.id, approve: 'true' }), FM])).r, { legacy_review: true });
  const jBefore = await journalCount(db);
  r = await rpc(db, 'decide', { request_id: reqA, approve: true });
  assert.equal(r.status, 'approved'); assert.equal(r.conversion.mode, 'after_service');
  assert.equal(Number(r.conversion.credit), 1300); assert.equal(Number(r.conversion.doctor_fee_cut), 150);
  // ledger: invoice 1122 back to 0, patient credit 1300, claim 800 on 1123, contractual 500 on 4191, doctor −150 / debt 150
  const bal = async (acc, dim, v) => Number(await val(db, `select clinic_reception.balance($1, $2, $3, $4)`, [WS, acc, dim, v]));
  assert.equal(await bal('1122', 'invoice_id', A.inv), 0);
  assert.equal(await bal('2150', 'patient_id', PAT) <= -1300, true);
  assert.equal(Number(await val(db, `select sum(l.debit - l.credit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'approval_case_id' = $1 and l.account = '1123'`, [A.caseId])), 800);
  assert.equal(Number(await val(db, `select sum(l.debit - l.credit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'approval_case_id' = $1 and l.account = '4191'`, [A.caseId])), 500);
  assert.equal(Number(await val(db, `select amount from clinic_reception.claims where invoice_id = $1`, [A.inv])), 800);
  assert.equal(await val(db, `select authorization_ref from clinic_reception.claims where invoice_id = $1`, [A.inv]), 'MN-55');
  assert.ok(await journalCount(db) > jBefore);
  // debt: the fee had been paid out → 1194 for the cut
  const B = await scenario(db, { daysAgo: 3 });
  await db.query(`insert into clinic_finance.desk_payout_rx values ($1, $2, 'dr-samir', 450)`, [U(901), B.inv]);
  await rpc(db, 'link_payment', { case_id: B.caseId, payment_id: B.pay });
  await rpc(db, 'record', { case_id: B.caseId, auth_ref: 'MN-56', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  // ---------- FM-confirmed → only the super admin
  await as(db, FM);
  r = await rpc(db, 'confirm', { case_id: B.caseId });
  assert.equal(r.confirmed.role_label, 'مدير مالي'); assert.equal(r.routed_to_super, true);
  assert.equal(r.fm_readonly_note, 'محوّل للسوبر أدمن لأنك أنت اللي أكّدت'); assert.equal(r.hide_details, true);
  assert.match(await rpcErr(db, 'decide', { case_id: B.caseId, approve: true }), /شخص تاني/);
  await as(db, FM2);
  assert.match(await rpcErr(db, 'decide', { case_id: B.caseId, approve: true }), /للسوبر أدمن بس/);
  await as(db, SUP);
  r = await rpc(db, 'decide', { case_id: B.caseId, approve: true });
  assert.equal(Number(r.conversion.doctor_debt), 150);
  assert.equal(Number(await val(db, `select sum(l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.source = 'approval_doctor_debt' and j.source_id = $1 and l.account = '1194'`, [B.caseId])), 150);

  // ---------- FM rejects a conversion → back to the reception with the reason
  const R1 = await scenario(db, { daysAgo: 2, patient: PAT2 });
  await rpc(db, 'record', { case_id: R1.caseId, auth_ref: 'X-1', coverage_percent: 50, proof_path: 'approvals/a1.jpg' });
  await as(db, ACC); await rpc(db, 'confirm', { case_id: R1.caseId });
  await as(db, FM);
  assert.match(await rpcErr(db, 'decide', { case_id: R1.caseId, approve: false }), /سبب الرفض/);
  await rpc(db, 'decide', { case_id: R1.caseId, approve: false, note: 'النسبة غلط' });
  assert.equal(await val(db, `select status from clinic_reception.approval_cases where id = $1`, [R1.caseId]), 'cash_temporary');

  // ---------- before-service conversion: quote made at approval, nothing posted
  const P = await scenario(db, { patient: PAT2, paid: 1500 });
  await rpc(db, 'link_payment', { case_id: P.caseId, payment_id: P.pay });
  r = await rpc(db, 'record', { case_id: P.caseId, auth_ref: 'PRE-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.performed_on, null); assert.equal(r.days_left, null);
  await as(db, ACC2); await rpc(db, 'confirm', { case_id: P.caseId });
  await as(db, FM);
  const jP = await journalCount(db);
  r = await rpc(db, 'decide', { case_id: P.caseId, approve: true });
  assert.equal(r.conversion.mode, 'before_service'); assert.equal(Number(r.conversion.credit_estimate), 1300);
  assert.equal(await journalCount(db), jP, 'before the service nothing is posted');
  ap = await one(db, `select payer_pending, payer_auth_ref, payer_coverage_percent from clinic_reception.appointments where id = $1`, [P.ap]);
  assert.deepEqual([ap.payer_pending, ap.payer_auth_ref, Number(ap.payer_coverage_percent)], [false, 'PRE-1', 80]);
  assert.equal(Number(await val(db, `select price from clinic_reception.orders where id = $1`, [P.ord])), 1000);
  assert.equal(await val(db, `select authorization_ref from clinic_reception.order_quotes where order_id = $1`, [P.ord]), 'PRE-1');

  // ---------- 'order_payer' pending through clinic_reception_command
  await as(db, REC);
  const apO = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by, payer_kind) values ($1,$2,$3,$4,$5,'cash') returning id`, [WS, PAT2, SVC, PROV, REC])).id;
  const visO = (await one(db, `insert into clinic_reception.visits(workspace_id, appointment_id, patient_id) values ($1,$2,$3) returning id`, [WS, apO, PAT2])).id;
  const ordO = (await one(db, `insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price) values ($1,$2,$3,$4,1500) returning id`, [WS, visO, SVC, PROV])).id;
  r = (await one(db, `select public.clinic_reception_command($1, 'order_payer', $2::jsonb, $3) r`, [WS, JSON.stringify({ order_id: ordO, payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-9', payer_pending: true, payer_coverage_percent: '' }), tok()])).r;
  assert.equal(r.payer_pending, true); assert.ok(r.approval_case_id);
  assert.equal(await val(db, `select count(*)::int from clinic_reception.order_quotes where order_id = $1`, [ordO]), 0);
  assert.equal((await one(db, `select public.clinic_reception_command($1, 'book', '{}'::jsonb, $2) r`, [WS, tok()])).r.legacy_action, 'book', 'other actions untouched');

  // ---------- owner 2026-12-13: contract price above cash → patient pays the extra; partial approval → patient pays the difference
  const approve = async (cs, rec) => { await as(db, REC); const rr = await rpc(db, 'record', rec); await as(db, ACC2); await rpc(db, 'confirm', { case_id: cs });
    await as(db, FM); return { rec: rr, dec: await rpc(db, 'decide', { case_id: cs, approve: true }) }; };
  const pbal = async () => Number(await val(db, `select -clinic_reception.balance($1, '2150', 'patient_id', $2)`, [WS, PAT2]));
  // (a) paid 500, contract 600, payer 80% → J 480, S 120: invoice raised by 100, claim 480, credit back 380, doctor 150 → +30
  let credit0 = await pbal();
  const UA = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 500, fee: 150 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: UA.caseId, payment_id: UA.pay });
  let ua = await approve(UA.caseId, { case_id: UA.caseId, auth_ref: 'UP-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([Number(ua.rec.contract_amount), Number(ua.rec.payer_share), Number(ua.rec.patient_share), Number(ua.rec.contractual_diff), ua.rec.difference_for_patient, ua.rec.patient_owes],
    [600, 480, 120, -100, 380, 0]);
  assert.deepEqual([Number(ua.dec.conversion.uplift), Number(ua.dec.conversion.payer_ar), Number(ua.dec.conversion.payer_credit), Number(ua.dec.conversion.credit), Number(ua.dec.conversion.patient_due), Number(ua.dec.conversion.doctor_fee_cut)],
    [100, 100, 380, 380, 0, -30]);
  assert.equal(Number(await val(db, `select clinic_reception.balance($1, '1122', 'invoice_id', $2)`, [WS, UA.inv])), 0);
  assert.equal(Number(await val(db, `select sum(l.credit - l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'invoice_id' = $1 and l.account in ('4110', '4191')`, [UA.inv])), 600, 'revenue = contract price 600');
  assert.equal(Number(await val(db, `select sum(l.credit - l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'invoice_id' = $1 and l.account = '2120'`, [UA.inv])), 180, 'doctor 150 → 180');
  assert.equal(Math.round((await pbal() - credit0) * 100) / 100, 380);
  // (a2) same, payer approves 0 → the patient owes the extra 100 (invoice due, normal «تحصيل المتبقي»), nothing to refund
  const UB = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 500, fee: 0 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: UB.caseId, payment_id: UB.pay });
  let ub = await approve(UB.caseId, { case_id: UB.caseId, auth_ref: 'UP-2', approved_amount: 0, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([ub.rec.patient_owes, Number(ub.dec.conversion.patient_due), Number(ub.dec.conversion.credit)], [100, 100, 0]);
  assert.equal(Number(await val(db, `select clinic_reception.due($1)`, [UB.inv])), 100);
  await as(db, REC); assert.match(await rpcErr(db, 'request_refund', { case_id: UB.caseId, amount: 1 }), /أكبر من الفرق/);
  // (b) paid 500, contract 400, the payer APPROVED only 200 (copay) → S 200: credit back 300 (100 price difference + 200), doctor cut 150×100/500
  const PB = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC4, cash: 500, paid: 500, fee: 150 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: PB.caseId, payment_id: PB.pay });
  assert.match(await rpcErr(db, 'record', { case_id: PB.caseId, auth_ref: 'CP-1', approved_amount: 450, proof_path: 'approvals/a1.jpg' }), /أكبر من سعر العقد/);
  let pb = await approve(PB.caseId, { case_id: PB.caseId, auth_ref: 'CP-1', approved_amount: 200, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([Number(pb.rec.payer_share), Number(pb.rec.patient_share), Number(pb.rec.coverage_percent), pb.rec.difference_for_patient], [200, 200, 50, 300]);
  assert.deepEqual([Number(pb.dec.conversion.payer_credit), Number(pb.dec.conversion.contractual_credit), Number(pb.dec.conversion.credit), Number(pb.dec.conversion.doctor_fee_cut)], [200, 100, 300, 30]);
  assert.equal(Number(await val(db, `select amount from clinic_reception.claims where invoice_id = $1`, [PB.inv])), 200);
  // (b2) partial pay: paid 100 of 500, contract 600, approved 100 → S 500, owes 400 (due), no refund
  const PC = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 100, fee: 0 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: PC.caseId, payment_id: PC.pay });
  let pc = await approve(PC.caseId, { case_id: PC.caseId, auth_ref: 'CP-2', approved_amount: 100, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([pc.rec.patient_owes, Number(pc.dec.conversion.patient_due), Number(pc.dec.conversion.credit)], [400, 400, 0]);
  assert.equal(Number(await val(db, `select clinic_reception.balance($1, '1122', 'invoice_id', $2)`, [WS, PC.inv])), 400);

  // ---------- refund by request (≤ X, one open), FM approves
  await as(db, REC);
  assert.match(await rpcErr(db, 'request_refund', { case_id: A.caseId, amount: 5000 }), /أكبر من الفرق/);
  r = await rpc(db, 'request_refund', { case_id: A.caseId, amount: 1000 });
  assert.equal(r.status, 'refund_requested'); assert.equal(Number(r.credit_remaining), 300);
  assert.match(await rpcErr(db, 'request_refund', { case_id: A.caseId, amount: 100 }), /بعد اعتماد|طلب رد مفتوح/);
  await as(db, FM);
  r = await rpc(db, 'decide', { case_id: A.caseId, approve: true });
  const refundId = r.refund_id;
  assert.equal((await rpc(db, 'view', { case_id: A.caseId })).last_refund.approved_by_me, true, 'the approver sees approved_by_me');
  await as(db, ACC); assert.equal((await rpc(db, 'view', { case_id: A.caseId })).last_refund.approved_by_me, false); await as(db, FM);
  assert.equal(await val(db, `select status from clinic_reception.approval_cases where id = $1`, [A.caseId]), 'refund_approved');

  // ---------- bank accounts
  await as(db, ACC);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'parent' }), /مفتاح تشفير/);
  await db.exec(`insert into vault.decrypted_secrets values ('rcm_patient_bank_key', '${'k'.repeat(64)}')`);
  assert.equal(await val(db, `select clinic_finance.iban_valid('eg38 0019 0005 0000 0000 2631 8000 2')`), true);
  assert.equal(await val(db, `select clinic_finance.iban_valid('GB82WEST12345698765432')`), true);
  assert.equal(await val(db, `select clinic_finance.iban_valid('EG380019000500000000263180003')`), false);
  assert.equal(await val(db, `select clinic_finance.iban_valid('EG38001900050000000026318')`), false);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180003', relationship: 'parent' }), /الـIBAN غلط/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '12-ab', iban: 'EG380019000500000000263180002', relationship: 'parent' }), /أرقام بس/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002' }), /يبقى إيه للمريض/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'other' }), /اكتب صاحب الحساب/);
  let acc = await bank(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'parent' });
  assert.equal(acc.status, 'pending'); assert.equal(acc.last4, '7890'); assert.equal(acc.holder_hint, 'مح***'); assert.equal(acc.iban, undefined);
  const raw = await one(db, `select holder_name_enc::text h, account_no_enc::text a, iban_enc::text i, iban_hash from clinic_finance.patient_bank_accounts where id = $1`, [acc.id]);
  assert.ok(!raw.a.includes('1234567890') && !raw.i.includes('EG38') && !raw.h.includes('محمد'), 'stored encrypted');
  const dup = await bank(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'eg38 0019 0005 0000 0000 2631 8000 2', relationship: 'parent' });
  assert.equal(dup.existing, true); assert.equal(dup.id, acc.id);
  // owner 2026-12-13: the same IBAN may serve another file, with its own (non-family allowed) relationship
  const shared = await bank(db, 'propose', { patient_id: PAT2, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'employer' });
  assert.equal(shared.existing, false); assert.equal(shared.relationship, 'employer'); assert.equal(shared.shared_with_files, 1); assert.notEqual(shared.id, acc.id);
  const other = await bank(db, 'propose', { patient_id: PAT2, holder_name: 'شركة النور', bank_name: 'بنك مصر', account_no: '55443322', iban: 'GB82WEST12345698765432', relationship: 'other', relationship_note: 'كفيل العمل' });
  assert.equal(other.relationship_note, 'كفيل العمل');
  assert.match(await bankErr(db, 'approve', { id: acc.id }), /شخص تاني/);
  // the refund cannot go to a pending account
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' }), /مستني اعتماد شخص تاني/);
  await as(db, FM);
  acc = await bank(db, 'approve', { id: acc.id });
  assert.equal(acc.status, 'active');
  assert.match(await bankErr(db, 'reveal', { id: acc.id }), /سبب الإظهار/);
  const full = await bank(db, 'reveal', { id: acc.id, reason: 'تحويل رد الفرق' });
  assert.deepEqual([full.holder_name, full.account_no, full.iban], ['محمد أحمد', '1234567890', 'EG380019000500000000263180002']);
  assert.equal(await val(db, `select count(*)::int from clinic_finance.patient_bank_account_log where account_id = $1 and action = 'reveal' and actor_id = $2 and reason = 'تحويل رد الفرق'`, [acc.id, FM]), 1);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.bank_account.last4, '7890'); assert.equal(r.bank_account.account_no, undefined, 'the case view is always masked');
  await as(db, REC);
  assert.match(await bankErr(db, 'search', {}), /مفيش صلاحية/);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.bank_account, undefined, 'reception never sees the bank account');
  await as(db, CS); assert.match(await bankErr(db, 'search', {}), /مفيش صلاحية/);
  await db.exec(`set role authenticated`);
  assert.match(await err(db, `select * from clinic_finance.patient_bank_accounts`), /permission denied/);
  assert.match(await err(db, `select * from clinic_reception.approval_cases`), /permission denied/);
  assert.match(await err(db, `select clinic_finance.rcm_bank_decrypt('\\x00'::bytea)`), /permission denied/);
  await db.exec(`reset role`);
  await as(db, ACC);
  assert.match(await bankErr(db, 'reveal', { id: acc.id, reason: 'تحويل' }), /للمدير المالي أو السوبر أدمن بس/, 'the accountant never sees the full number');
  await as(db, SUP); assert.equal((await bank(db, 'reveal', { id: acc.id, reason: 'مراجعة المالك' })).iban, 'EG380019000500000000263180002', 'super admin reveals too');
  assert.equal(await val(db, `select count(*)::int from clinic_finance.patient_bank_account_log where account_id = $1 and action = 'reveal' and actor_id = $2`, [acc.id, SUP]), 1);
  await as(db, ACC);
  const s = await bank(db, 'search', { q: 'P-2026-000101' });
  assert.equal(s.rows.length, 1); assert.equal(s.rows[0].account_no, undefined);

  // ---------- pay the refund from the bank
  await as(db, FM);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' }), /شخص تاني/);
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'T' }), /رقم عملية التحويل/);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001', transferred_on: '2099-01-01' }), /المستقبل/);
  r = await rpc(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' });
  assert.equal(r.status, 'paid'); assert.equal(r.bank_last4, '7890'); assert.equal(r.case.status, 'refunded');
  const lines = (await db.query(`select l.account, l.debit, l.credit from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.source = 'approval_refund' and j.source_id = $1 order by l.debit desc`, [refundId])).rows;
  assert.deepEqual(lines.map(x => [x.account, Number(x.debit), Number(x.credit)]), [['2150', 1000, 0], ['1112', 0, 1000]]);
  assert.ok(!(await val(db, `select string_agg(description, ' ') from clinic_reception.journal where source = 'approval_refund'`)).includes('1234567890'), 'only the last 4 in the ledger');
  // a second refund with the same reference is refused
  await as(db, REC); await rpc(db, 'request_refund', { case_id: A.caseId, amount: 300 });
  await as(db, FM); const r2 = await rpc(db, 'decide', { case_id: A.caseId, approve: true });
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: r2.refund_id, bank_account_id: acc.id, reference: 'TRX-1001' }), /اتسجّل في تحويل تاني|مستخدم قبل كده/);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-9' }), /اتسجّل قبل كده|ما اتعتمدش/);

  // ---------- finance list: branch-scoped, role + name, summary
  await as(db, FM);
  const fl = (await one(db, `select public.clinic_finance_approval_cases(null, null) r`)).r;
  assert.ok(fl.rows.length >= 5); assert.ok(fl.summary.late_rejected >= 1);
  await as(db, REC);
  assert.match(await err(db, `select public.clinic_finance_approval_cases(null, null)`), /للحسابات بس/);

  // ---------- fix 20261213200000: after the accountant rejects, «ابدأ» answers the NEW case and «إلغاء الحالة» finds it (live step 07)
  { await as(db, REC); const Z = await scenario(db, { patient: PAT2, paid: 0 });
    await rpc(db, 'record', { case_id: Z.caseId, auth_ref: 'Z-1', approved_amount: 1, proof_path: 'approvals/a1.jpg' });
    await as(db, ACC); assert.equal((await rpc(db, 'reject', { case_id: Z.caseId, reason: 'TEST' })).status, 'rejected_cash');
    await as(db, REC); const st = await rpc(db, 'start', { appointment_id: Z.ap });
    assert.ok(st && st.id && st.id !== Z.caseId, 'a new case'); assert.equal(st.status, 'cash_temporary');
    assert.equal((await rpc(db, 'cancel', { case_id: st.id, reason: 'TEST cancel' })).status, 'cancelled'); }
  // ---------- idempotent token
  await as(db, REC);
  const t1 = tok();
  const C2 = await scenario(db, { daysAgo: 1, patient: PAT2 });
  const x1 = (await one(db, `select public.clinic_reception_approval($1, 'cancel', $2::jsonb, $3) r`, [WS, JSON.stringify({ case_id: C2.caseId, reason: 'الحجز اتلغى' }), t1])).r;
  const x2 = (await one(db, `select public.clinic_reception_approval($1, 'cancel', $2::jsonb, $3) r`, [WS, JSON.stringify({ case_id: C2.caseId, reason: 'الحجز اتلغى' }), t1])).r;
  assert.equal(x1.status, 'cancelled'); assert.deepEqual(x1, x2);

  // ---------- rollback refused once used
  assert.match(await execErr(db, RB), /الميزة اتستخدمت/);

  // ---------- fresh database: apply + rollback restores the saved bodies
  const db2 = await boot();
  const before = await val(db2, `select string_agg(p.proname || md5(pg_get_functiondef(p.oid)), ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                 where n.nspname in ('clinic_reception', 'public') and p.proname in ('payer_contract_check', 'set_payer', 'payer_quote', 'clinic_reception_command', 'review_operation', 'money_request_kind')`);
  const ck = await val(db2, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'requests_kind_check'`);
  await db2.exec(MIG);
  assert.equal(await val(db2, `select clinic_reception.money_request_kind('approval_refund')`), true);
  await db2.exec(MIG2); await db2.exec(MIG3);
  assert.match(await val(db2, `select pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure)`), /approved_by_me/);
  await db2.exec(RB3);
  assert.doesNotMatch(await val(db2, `select pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure)`), /approved_by_me/);
  assert.equal(await val(db2, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 'v');
  await db2.exec(RB2);
  assert.equal(await val(db2, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 's', 'RB2 → stable again');
  await db2.exec(RB);
  assert.equal(await val(db2, `select string_agg(p.proname || md5(pg_get_functiondef(p.oid)), ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                               where n.nspname in ('clinic_reception', 'public') and p.proname in ('payer_contract_check', 'set_payer', 'payer_quote', 'clinic_reception_command', 'review_operation', 'money_request_kind')`), before);
  assert.equal(await val(db2, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'requests_kind_check'`), ck);
  assert.equal(await val(db2, `select to_regclass('clinic_reception.approval_cases')::text`), null);
  assert.equal(await val(db2, `select count(*)::int from information_schema.columns where table_name = 'appointments' and column_name = 'payer_pending'`), 0);
  await db2.exec(MIG);   // re-apply after rollback works

  // ---------- the live dry-run carries the migration body verbatim and ends in ROLLBACK
  const body = MIG.split('-- >>> body (copied verbatim into tests/approval-cases-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE.includes(body), 'live test has the body verbatim');
  const body2 = MIG2.split('-- >>> body (copied verbatim into tests/approval-cases-ui-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE_UI.includes(body2), 'the 1b live test carries the fix body verbatim');
  const body3 = MIG3.split('-- >>> body (copied verbatim into tests/approval-cases-finance-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE_FIN.includes(body3), 'the 1c/1d live test carries 20261213300000 verbatim'); assert.match(LIVE_FIN.trim(), /rollback;$/i);
  for (const [i, dd] of [...LIVE_FIN.split('-- <<< body end <<<')[1].matchAll(/do \$\$([\s\S]*?)\$\$;/g)].map(m => m[1]).entries())
    await db2.exec('create function pg_temp.fin_do_' + i + '() returns void language plpgsql as $lv$' + dd + '$lv$;'); assert.match(LIVE_UI.trim(), /rollback;$/i);
  assert.match(LIVE.trim(), /rollback;$/i);
  assert.ok(!/\bcommit\s*;/i.test(LIVE), 'no commit in the live test');
  const liveTail = LIVE.split('-- <<< body end <<<')[1];
  const doBodies = [...liveTail.matchAll(/do \$\$([\s\S]*?)\$\$;/g)].map(m => m[1]);
  assert.ok(doBodies.length >= 1, 'live DO block found');
  for (const [i, d] of doBodies.entries()) await db2.exec('create function pg_temp.live_do_' + i + '() returns void language plpgsql as $lv$' + d + '$lv$;');  // compiles

  console.log('PASS approval cases (mig 20261213100000, PGlite): pending booking + order_payer without the gate (gate stays default, consult untouched, no quote while pending), temporary cash link, day 15 ok / day 16 late_rejected with no posting, recorder never confirms, accountant confirms → FM approves (maker ≠ checker, FM-confirmed → super admin only, FM reject → back to reception), after-service conversion (claim 800, contractual 500, 1122 = 0, credit 1300, doctor −150 + 1194 debt), before-service conversion (quote, nothing posted), P > C uplift (patient pays the extra, doctor up), partial approval / copay (J approved, patient pays the difference, refund shrinks or becomes a due), refund ≤ X / one open / bank only Dr 2150 Cr 1112 / approver cannot pay / duplicate ref refused, bank accounts (no key refused, mod-97, encrypted, maker ≠ checker, dedupe, other file refused, reception/CS refused, no table access, reveal financial manager + super admin, logged, accountant masked, shared IBAN with mandatory relationship), CS no amounts, idempotent, rollback refused when used / restores bodies, live body verbatim; fix 20261213200000 (start after reject answers the new case, cancel finds it; rollback → stable); 20261213300000 approved_by_me (+ rollback).');
})().catch(e => { console.error(e); process.exit(1); });
