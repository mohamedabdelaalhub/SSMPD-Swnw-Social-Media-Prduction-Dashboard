// ci:fast
// «غلط في الفلوس» (owner approved mockup fix-visit-money-options @ afcfcba7, 2026-11-29) — migration 20261129230000.
// PGlite with the REAL server functions, live workspace, real roles: reception (collect) REQUESTS, financial_manager APPROVES.
//  * receipt 600 but the patient paid 360 → «تصحيح مبلغ إيصال»: nothing changes until approval; then the receipt = 360, the visit
//    owes 240 again, the drawer's expected cash −240, the shift movements show the receipt at 360 and NO fake «out» row.
//  * receipt 300 but the patient paid 360 → +60 to the drawer, +60 patient credit.
//  * maker ≠ checker, a reception member without review right is refused, a second pending fix on the same receipt is refused,
//    a rejected request changes nothing, a package receipt / bigger-than-possible difference is refused.
//  * «الخدمة بسعر غلط + رجّعتهم كاش»: credit_note with refund_now → one approval = credit + an approved refund from the drawer.
//  * public.clinic_reception_receipt_fix_context lists the visit's receipts / services / credit for the reception member only.
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/reception-bridge.cjs'), { randomUUID } = require('crypto');
(async () => {
  const b = await boot([]); const { db, as, owner, call, fin, id, key } = b;
  const mig = n => fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(x => x.startsWith(n)), 'utf8');
  try {
    await db.exec('reset role');
    await db.exec(`create schema if not exists storage; create table if not exists storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
      create table if not exists storage.objects(bucket_id text,name text); alter table storage.objects enable row level security;
      create schema if not exists auth; create or replace function auth.uid() returns uuid language sql stable as $f$select public.my_admin_id()$f$;
      create or replace function storage.foldername(n text) returns text[] language sql immutable as $f$select string_to_array(n,'/')$f$;`);
    for (const n of ['20261119030000', '20261115240000', '20261116130000']) await db.exec(mig(n));
    // the real treasury layer (main / collection registers + cash_line_guard); no main treasury yet → phase A drawers may pay
    if (!(await db.query("select to_regprocedure('clinic_finance.cash_line_guard()') r")).rows[0].r) for (const n of ['20261017212113', '20261018205000', '20261019001000']) await db.exec(mig(n));
    if (!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r) await db.exec(mig('20261116150000'));
    const M = mig('20261129230000'); await db.exec(M);
    await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

    await owner("insert into admins(id,name,role) values($1,'Rec2','reception')", [id(8)]);
    await owner("insert into clinic_reception.settings(id) values(true) on conflict do nothing"); await owner("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
    const ws = (await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('live','live',$1) returning id", [id(1)]))[0].id;
    for (const m of [4, 8]) await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(m), ['book', 'collect', 'view']]);
    // the financial manager's review right: on the live server it comes from clinic_finance.allowed('review') (proven in tests/receipt-amount-fix-live-rollback.sql);
    // this harness predates that access layer, so it is given as the workspace 'review' capability here.
    await owner("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,$3)", [ws, id(3), ['review', 'view']]);
    // the reception drawer of id(4): finance shift with 1,000 cash, reception register «both», open reception shift
    const freg = (await owner("insert into clinic_finance.registers(name,petty_limit,created_by) values('rec-drawer',1000,$1) returning id", [id(1)]))[0].id;
    const fsh = (await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,gen_random_uuid(),0) returning id", [freg, id(4)]))[0].id;
    await as(4); await db.exec('reset role'); await db.query("select clinic_finance.post('fund',gen_random_uuid(),'كاش أول اليوم (اختبار)',$1,'1111','1112',1000)", [fsh]);
    const rreg = (await owner("insert into clinic_reception.registers(workspace_id,name,direction) values($1,'rec-drawer','both') returning id", [ws]))[0].id;
    const rsh = (await owner("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,status,finance_shift_id) values($1,$2,$3,'open',$4) returning id", [ws, rreg, id(4), fsh]))[0].id;
    const cash = async () => Number((await owner('select clinic_finance.shift_cash($1) c', [fsh]))[0].c);
    const prov = (await owner("insert into clinic_reception.providers(workspace_id,name,department,branch) values($1,'د. تجريبي','عيادة','حدائق الأهرام') returning id", [ws]))[0].id;
    const svc = (await owner("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes) values($1,'K1','كشف تجريبي','عيادة',600,15) returning id", [ws]))[0].id;
    const pat = (await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F-T1','مريضة تجريبية','01000000000',$2) returning id", [ws, id(1)]))[0].id;
    const ap = (await owner("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,now(),now()+interval '15 min','arrived',$5) returning id", [ws, pat, prov, svc, id(4)]))[0].id;
    const visit = (await owner("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4) returning id", [ws, ap, pat, id(4)]))[0].id;
    const inv = async amount => (await owner("insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,kind,amount,description) values($1,$2,$3,'service',$4,'كشف تجريبي') returning id", [ws, pat, visit, amount]))[0].id;
    const cmd = (a, p) => call('clinic_reception_command', [ws, a, p, randomUUID()]);
    const due = async i => +(await owner('select clinic_reception.due($1) d', [i]))[0].d;
    const credit = async () => +(await owner("select -clinic_reception.balance($1,'2150','patient_id',$2::text) c", [ws, pat]))[0].c;
    const payment = async ref => (await owner("select * from clinic_reception.payments where workspace_id=$1 and reference=$2", [ws, ref]))[0];
    const balanced = async () => assert.equal((await owner('select entry_id from clinic_reception.journal_lines group by entry_id having sum(debit-credit)<>0')).length, 0, 'every entry balanced');

    // ---- 1) receipt written 600, the patient paid 360
    const i1 = await inv(600);
    await as(4); await cmd('collect', { patient_id: pat, method: 'cash', amount: '600', reference: 'DRAWER-1', shift_id: rsh, invoice_id: i1 });
    const p1 = await payment('DRAWER-1'); assert.equal(+p1.amount, 600); assert.equal(await due(i1), 0); assert.equal(await cash(), 1600);
    const ctx = await call('clinic_reception_receipt_fix_context', [ws, ap]);
    assert.equal(ctx.receipts.length, 1); assert.equal(+ctx.receipts[0].amount, 600); assert.equal(ctx.receipts[0].shift_open, true); assert.equal(ctx.my_shift_id, rsh);
    assert.equal(ctx.invoices.length, 1); assert.equal(+ctx.invoices[0].due, 0);
    const req = { kind: 'receipt_amount_fix', subject_id: p1.id, amount: '0', amount_to: '360', reason: 'تصحيح مبلغ إيصال: المريض دفع 360', evidence: p1.receipt_no || 'DRAWER-1', remaining: 'due' };
    await assert.rejects(() => cmd('request', { ...req, amount_to: '600' }), /نفس المكتوب/);
    await assert.rejects(() => cmd('request', { ...req, amount_to: 'abc' }), /اكتب المبلغ/);
    const q1 = await cmd('request', req);
    const r1 = (await owner('select * from clinic_reception.requests where id=$1', [q1.id || q1]))[0];
    assert.equal(r1.kind, 'receipt_amount_fix'); assert.equal(+r1.amount, 240); assert.equal(r1.payload.direction, 'down'); assert.equal(+r1.payload.amount_from, 600);
    assert.equal(+(await payment('DRAWER-1')).amount, 600, 'nothing changes before approval'); assert.equal(await cash(), 1600);
    await assert.rejects(() => cmd('request', req), /مستني المراجعة/, 'one pending fix per receipt');
    // maker ≠ checker; a reception member has no review right
    await assert.rejects(() => cmd('request_review', { id: r1.id, approve: true, note: 'تمام' }), /مراجع|صلاحية|review/i);
    await as(8); await assert.rejects(() => cmd('request_review', { id: r1.id, approve: true, note: 'تمام' }), /صلاحية|مراجع|review|access/i);
    // even a reception member WITH the workspace 'review' capability may not decide this kind (finance reviewer only)
    await owner("update clinic_reception.members set capabilities=array['book','collect','view','review'] where workspace_id=$1 and admin_id=$2", [ws, id(8)]);
    await as(8); await assert.rejects(() => cmd('request_review', { id: r1.id, approve: true, note: 'تمام' }), /للمدير المالي أو الإدارة بس/);
    await as(8); await assert.rejects(() => cmd('request_review', { id: r1.id, approve: false, note: 'لأ' }), /للمدير المالي أو الإدارة بس/, 'nor reject it');
    await owner("update clinic_reception.members set capabilities=array['book','collect','view'] where workspace_id=$1 and admin_id=$2", [ws, id(8)]);
    await as(8); await assert.rejects(() => call('clinic_reception_receipt_fix_context', [randomUUID(), ap]));
    // financial manager approves
    await as(3); await assert.rejects(() => cmd('request_review', { id: r1.id, approve: true, note: '' }), /سبب القرار/);
    const ok = await cmd('request_review', { id: r1.id, approve: true, note: 'راجعت الدرج' });
    assert.equal(+(await payment('DRAWER-1')).amount, 360, 'receipt = the real amount'); assert.equal((await payment('DRAWER-1')).receipt_no, p1.receipt_no, 'same receipt number');
    assert.equal(await due(i1), 240, 'the visit owes the rest again'); assert.equal(await cash(), 1360, 'drawer expected cash −240');
    assert.equal((await owner("select status from clinic_reception.requests where id=$1", [r1.id]))[0].status, 'approved');
    assert.equal((await owner("select count(*)::int n from clinic_reception.journal where source='receipt_amount_fix_ar'"))[0].n, 1);
    assert.equal((await owner("select count(*)::int n from clinic_reception.journal where source='refund'"))[0].n, 0, 'NOT a refund');
    await balanced();
    await as(4); const mv = await fin('shift_movements', [fsh, null, null, null, null]);
    { const rows = mv.movements; assert.ok(rows.some(r => r.direction === 'in' && +r.amount === 360), 'receipt row shows 360');
      assert.ok(!rows.some(r => r.direction === 'out' && Math.abs(+r.amount) === 240), 'no fake «out» row for the correction'); }
    await as(3); await assert.rejects(() => cmd('request_review', { id: r1.id, approve: true, note: 'تاني' }), /مراجع/, 'decided once');

    // ---- 2) receipt written 300, the patient paid 360 → +60 to the drawer, +60 credit
    const i2 = await inv(300);
    await as(4); await cmd('collect', { patient_id: pat, method: 'cash', amount: '300', reference: 'DRAWER-2', shift_id: rsh, invoice_id: i2 });
    const p2 = await payment('DRAWER-2'); const c0 = await cash();
    const q2 = await cmd('request', { ...req, subject_id: p2.id, amount_to: '360', evidence: p2.receipt_no || 'DRAWER-2' });
    await as(3); await cmd('request_review', { id: q2.id || q2, approve: true, note: 'المريض دفع أكتر' });
    assert.equal(+(await payment('DRAWER-2')).amount, 360); assert.equal(+(await payment('DRAWER-2')).credit_amount, 60);
    assert.equal(await cash(), c0 + 60); assert.equal(await credit(), 60, 'the extra is the patient credit'); await balanced();

    // ---- 3) rejected → nothing changes
    const i3 = await inv(200); await as(4); await cmd('collect', { patient_id: pat, method: 'cash', amount: '200', reference: 'DRAWER-3', shift_id: rsh, invoice_id: i3 });
    const p3 = await payment('DRAWER-3'); const c1 = await cash();
    const q3 = await cmd('request', { ...req, subject_id: p3.id, amount_to: '150', evidence: 'DRAWER-3' });
    await as(3); await cmd('request_review', { id: q3.id || q3, approve: false, note: 'الدرج مطابق' });
    assert.equal(+(await payment('DRAWER-3')).amount, 200); assert.equal(await cash(), c1); assert.equal(await due(i3), 0);
    // more than the receipt can give back (only 200 allocated, no credit on it) is refused at request time
    await as(4); await assert.rejects(() => cmd('request', { ...req, subject_id: p3.id, amount_to: '0' }), /ما دفعش خالص/);

    // ---- 4) «الخدمة بسعر غلط»: paid 600 for a service whose right price is 360, the cashier handed 240 back from the drawer
    const i4 = await inv(600); await as(4); await cmd('collect', { patient_id: pat, method: 'cash', amount: '600', reference: 'DRAWER-4', shift_id: rsh, invoice_id: i4 });
    const cr0 = await credit(), c2 = await cash();
    const q4 = await cmd('request', { kind: 'credit_note', subject_id: i4, amount: '240', reason: 'السعر الصح 360 (تعاقد)', evidence: 'تعاقد', refund_now: { amount: '240', shift_id: rsh, reference: 'كاش من الدرج' } });
    await as(3); const r4 = await cmd('request_review', { id: q4.id || q4, approve: true, note: 'التعاقد صح' });
    assert.equal(await credit(), cr0, 'credit given then handed back → patient credit unchanged'); assert.equal(await cash(), c2 - 240, 'drawer −240 (the cash really left)');
    const rf = (await owner("select * from clinic_reception.requests where kind='refund' and payload->>'from_request'=$1", [String(q4.id || q4)]))[0];
    assert.ok(rf && rf.status === 'approved' && +rf.amount === 240, 'approved refund recorded with the credit note'); await balanced();
    // refund_now on a receive-only drawer is refused when filed
    await owner("update clinic_reception.registers set direction='receive' where id=$1", [rreg]);
    await as(4); await assert.rejects(() => cmd('request', { kind: 'credit_note', subject_id: i4, amount: '10', reason: 'اختبار', evidence: 'x1', refund_now: { amount: '10', shift_id: rsh } }), /للاستلام بس/);
    await owner("update clinic_reception.registers set direction='both' where id=$1", [rreg]);

    // ---- 5) closed shift → refused (explain it in the shift review)
    const i5 = await inv(100); await as(4); await cmd('collect', { patient_id: pat, method: 'cash', amount: '100', reference: 'DRAWER-5', shift_id: rsh, invoice_id: i5 });
    const p5 = await payment('DRAWER-5'); await owner("update clinic_reception.shifts set status='submitted' where id=$1", [rsh]);
    await as(4); await assert.rejects(() => cmd('request', { ...req, subject_id: p5.id, amount_to: '80', evidence: 'DRAWER-5' }), /اتقفلت/);

    // ---- 6) WITH a main treasury: the reception drawer of id(8) is a «collection» register («استلام فقط»).
    //      cash_line_guard keeps refusing cash OUT of it, except the receipt-fix lines (narrow exception) — and «رجّعتهم كاش» is refused.
    await owner("update clinic_reception.shifts set status='open' where id=$1", [rsh]);
    const chart = (a, p) => fin('ledger_command', [a, p, key()]), treasury = (a, p) => fin('treasury_command', [a, p, key()]);
    await as(1); let parent = null; for (let level = 1; level <= 5; level++) { const ac = await chart('account_create', { code: '01' + '01'.repeat(level - 1), name: 'مستوى ' + level, kind: 'asset', parent_code: parent, is_postable: level === 5 }); parent = ac.code; }
    await chart('account_create', { code: '0101010102', name: 'خزينة استقبال', kind: 'asset', parent_code: '01010101' });
    const mainReg = await treasury('register_save', { name: 'الخزينة الرئيسية', treasury_kind: 'main', account_code: parent, assigned_to: id(3), limit: 1000 });
    const sub = await treasury('register_save', { name: 'rec8', treasury_kind: 'collection', account_code: '0101010102', assigned_to: id(8), parent_register_id: mainReg.id });
    assert.equal(sub.operation_mode, 'receive');
    await as(8); const fsh8 = await call('clinic_booking_shift', ['open', { register_id: sub.id }, key()]);
    const rreg8 = (await owner("insert into clinic_reception.registers(workspace_id,name,direction) values($1,'rec8','both') returning id", [ws]))[0].id;
    const rsh8 = (await owner("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,status,finance_shift_id) values($1,$2,$3,'open',$4) returning id", [ws, rreg8, id(8), fsh8]))[0].id;
    const cash8 = async () => Number((await owner('select clinic_finance.shift_cash($1) c', [fsh8]))[0].c);
    const i6 = await inv(600); await as(8); await cmd('collect', { patient_id: pat, method: 'cash', amount: '600', reference: 'DRAWER-8', shift_id: rsh8, invoice_id: i6, confirm_duplicate: true });
    const p6 = await payment('DRAWER-8'); const k0 = await cash8(); assert.equal(k0, 600, 'collection drawer holds the 600');
    const ctx8 = await call('clinic_reception_receipt_fix_context', [ws, ap]); assert.equal(ctx8.my_shift_can_pay, false, 'collection drawer cannot pay');
    const q6 = await cmd('request', { ...req, subject_id: p6.id, amount_to: '360', evidence: 'DRAWER-8' });
    await as(3); await cmd('request_review', { id: q6.id || q6, approve: true, note: 'راجعت الدرج' });
    assert.equal(+(await payment('DRAWER-8')).amount, 360); assert.equal(await cash8(), 360, 'the receipt fix leaves the «استلام فقط» drawer (narrow guard exception)'); await balanced();
    // the guard still refuses any other cash out of the collection drawer
    await as(8); await db.exec('reset role');
    await assert.rejects(() => db.query("select clinic_finance.post('expense',gen_random_uuid(),'اختبار صرف',$1,'5299','1111',10)", [fsh8]), /للاستلام فقط|الرئيسية فقط/);
    await as(8); await assert.rejects(() => cmd('request', { kind: 'credit_note', subject_id: i6, amount: '100', reason: 'اختبار', evidence: 'x2', refund_now: { amount: '100', shift_id: rsh8 } }), /للاستلام بس/, '«رجّعتهم كاش» refused on a collection drawer');

    console.log('PASS receipt_amount_fix: 600→360 after FM approval (receipt 360, visit owes 240, drawer −240, not a refund, no fake out row); 300→360 (+60 credit); reject = no change; maker≠checker + reception refused; closed shift refused; credit_note + refund_now in one approval; with a main treasury the fix works on a «استلام فقط» drawer while other cash-out and «رجّعتهم كاش» stay refused.');
  } finally { await db.close(); }
})().catch(e => { console.error(e); process.exit(1); });
