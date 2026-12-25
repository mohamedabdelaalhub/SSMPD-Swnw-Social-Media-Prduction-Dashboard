// ci:fast
// 20261224130000 (owner 2026-12-24): a cashier spends without approval while the TOTAL of the shift stays within 1000 (drawer + float together);
// beyond it the spend is sent for approval, not refused for its size; «فلوس لله» without a receipt; exact rollback. The harness and the real
// bodies come from tests/spend-approval-over-1000-sql.cjs (its set-up part), then the 20261215900000 rename as on the live server.
const fs = require('fs'), assert = require('node:assert/strict');
const SRC = fs.readFileSync('tests/spend-approval-over-1000-sql.cjs', 'utf8');
const a = SRC.indexOf('(async()=>{const db=new PGlite()'), b = SRC.indexOf('  // before: 1500 leaves the drawer at once');
assert(a > 0 && b > a);
const setup = SRC.slice(a, b);
const RUN = async ({ db, q, one, as, call, sa, flt, entries, spendR, spendI, spendM, rec, mig, def, ids, randomUUID }) => {
  const { U1, U2, U3, S1, S5, SI, RR, RI, FL, U5, R5, RM } = ids;
  await db.exec(mig('20261214230000'));
  await db.exec(`alter function public.clinic_finance_shift_expense(text, jsonb) rename to shift_expense_before_transport; alter function public.shift_expense_before_transport(text, jsonb) set schema clinic_finance;
    create function public.clinic_finance_shift_expense(p_action text, p jsonb default '{}') returns jsonb language sql security definer as $$ select clinic_finance.shift_expense_before_transport(p_action, p) $$;`);
  await q('update clinic_finance.registers set shift_expense_allowance = 500, shift_expense_max = 300 where id in ($1,$2)', [RR, R5]);
  await q('update clinic_finance.registers set shift_expense_allowance = 0 where id = $1', [RM]);
  const SIGS = ['clinic_finance.shift_expense_before_transport(text,jsonb)', 'public.clinic_finance_drawer_float(text,jsonb,uuid)', 'public.clinic_finance_spend_approval(text,jsonb)', 'clinic_finance.shift_expense_items()'];
  const before = {}; for (const s of SIGS) before[s] = await def(s);
  const limits = () => q('select id, shift_expense_allowance a, shift_expense_max m from clinic_finance.registers order by id').then(r => JSON.stringify(r.rows));
  const lim0 = await limits();
  // today: 350 is refused for its size
  await as(U1); await assert.rejects(() => spendR({ amount: '350' }), /حد المصروف الواحد/);

  const MIG = mig('20261224130000'); await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  assert.equal(+(await one('select shift_expense_allowance a from clinic_finance.registers where id = $1', [RM])).a, 0, 'a drawer that was off stays off');
  assert.equal(await limits(), lim0, "no drawer's own limit is touched");
  // a drawer with a smaller limit of its own: above it the spend waits, it is not refused
  await as(U1); { const s = await call('status', {}); assert.equal(+s.free_left, 500); const w = await spendR({ amount: '301' }); assert.equal(w.pending, true); await sa('cancel', { id: w.id }); }
  await q('update clinic_finance.registers set shift_expense_allowance = 2000, shift_expense_max = 2000 where id in ($1,$2)', [RR, R5]); await q('update clinic_finance.drawer_floats set per_spend_max = 1000');
  const left = async () => +(await call('status', {})).free_left, cash = async () => +(await one('select clinic_finance.shift_cash($1) c', [S1])).c;
  assert.equal(await left(), 1000); const c0 = await cash();
  let r = await spendR({ amount: '600' }); assert(!r.pending); assert.equal(+r.left, 400); assert.equal((await entries(r.id)).length, 2);
  // the total, not one spend: 401 waits, nothing leaves the drawer; 400 goes
  const big = await spendR({ amount: '401' }); assert.equal(big.pending, true); assert.equal((await entries(big.id)).length, 0); assert.equal(await cash(), c0 - 600);
  r = await spendR({ amount: '400' }); assert(!r.pending); assert.equal(await left(), 0);
  r = await spendR({ amount: '1' }); assert.equal(r.pending, true); await sa('cancel', { id: r.id });
  // a large one: request → another person approves → the same posting; it does not use up anybody's 1000
  const huge = await spendR({ amount: '3000' }); assert.equal(huge.pending, true);
  await assert.rejects(() => sa('approve', { id: huge.id }), /للمدير المالي/);
  await as(U2); r = await sa('approve', { id: huge.id }); assert.equal(r.status, 'approved'); assert.equal((await entries(huge.id)).length, 2);
  await sa('reject', { id: big.id, note: 'مش لازم' });
  assert.equal(+(await one('select clinic_finance.shift_spent_free($1) v', [S1])).v, 1000);
  // more than the drawer holds is still refused
  await as(U1); await assert.rejects(() => spendR({ amount: '999999' }), /أقل من المبلغ/);
  // the receipt: required, except tips and «فلوس لله» with a written reason
  await as(U3); await assert.rejects(() => spendI({ receipt_path: '' }), /صوّر الإيصال/);
  await assert.rejects(() => spendI({ item: 'charity', receipt_path: '', reason: 'لله' }), /اكتب السبب/);
  r = await spendI({ item: 'charity', amount: '50', receipt_path: '', reason: 'صدقة لعامل النظافة' }); assert(!r.pending); assert.equal((await entries(r.id))[0].account, '5216');
  // the intermediate drawer: the same 1000 in total
  r = await spendI({ amount: '950' }); assert(!r.pending); r = await spendI({ amount: '10' }); assert.equal(r.pending, true); await sa('cancel', { id: r.id });
  // the float and the drawer share the 1000
  await as(U5); let f = await flt('spend', { item: 'cleaning', amount: '700', reason: 'مستلزمات تجربة', receipt_path: rec(U5) }); assert(!f.pending, '700 from the float');
  f = await flt('spend', { item: 'cleaning', amount: '301', reason: 'مستلزمات تجربة', receipt_path: rec(U5) }); assert.equal(f.pending, true);
  assert.equal(+(await flt('status')).shift.free_left, 300);
  await as(U2); f = await sa('approve', { id: f.id }); assert.equal(f.status, 'approved'); await as(U5); assert.equal(+(await flt('status')).shift.free_left, 300, 'an approved spend does not use the shift up');
  // main treasury: every spend waits, as today
  await as(U2); r = await spendM({ amount: '5' }); assert.equal(r.pending, true);

  await db.exec(fs.readFileSync('supabase/rollbacks/20261224130000_shift_spend_1000_total.rollback.sql', 'utf8'));
  for (const s of SIGS) assert.equal(await def(s), before[s], 'rollback ' + s); 
  await as(U1); await assert.rejects(() => spendR({ amount: '2001' }), /حد المصروف الواحد/);
  console.log('PASS shift spend: 1000 for the whole shift (drawer + float) without approval, beyond it a request, approved ones do not count, cash still checked, «فلوس لله» without a receipt, exact rollback');
};
const code = setup + '\n await RUN({db,q,one,as,call,sa,flt,entries,spendR,spendI,spendM,rec,mig,def,randomUUID,ids:{U1,U2,U3,U5,S1,S5,SI,RR,RI,R5,RM,FL}});process.exit(0);}catch(e){console.error(e);process.exit(1);}})()';
new Function('require', 'process', 'console', 'RUN', "const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');" + code)(require, process, console, RUN);
