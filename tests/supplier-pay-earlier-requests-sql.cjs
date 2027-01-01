// ci:fast
// 20261224380000 — clinic_finance_supplier_pay('context') also says which invoices were already asked for (waiting, or refused and why), what the waiting
// payments hold of the supplier's balance, and how an old unlinked payment was paid. Every old key stays as it was. PGlite, the REAL bodies
// (tests/fixtures/supplier-pay-stand.cjs) + 20261224150000. Checked before the migration too; then the live dry-run file as written, rollback, guards.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { STAND, U } = require('./fixtures/supplier-pay-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224380000_supplier_pay_earlier_requests';
const PREV = R(MG + '20261224150000_supplier_pay_review_window.sql'), M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/supplier-pay-earlier-requests-live-rollback.sql');
const between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file');
assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L), 'the live file ends in rollback');
const FN = 'clinic_finance.supplier_pay_before_wht(text,jsonb)';
(async () => {
  const fresh = async () => { const db = new PGlite(); await db.exec(STAND); await db.exec(PREV); return db; };
  const q = async (db, s, a) => (await db.query(s, a || [])).rows;
  const as = async (db, n, s, a) => { await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [U(900 + n)]); try { return Object.values((await q(db, s, a))[0])[0]; } catch (e) { return { error: e.message }; } finally { await db.query(`select set_config('request.jwt.claim.sub', '', false)`); } };
  const ctx = (db, n, sup) => as(db, n, 'select public.clinic_finance_supplier_pay($1,$2::jsonb)', ['context', JSON.stringify({ supplier_id: sup })]);
  const def = async db => (await q(db, `select pg_get_functiondef(p.oid) d, p.proacl::text a from pg_proc p where p.oid = $1::regprocedure`, [FN]))[0];
  let k = 7000;
  const pay = (db, sup, invoices) => as(db, 3, 'select public.clinic_finance_supplier_pay($1,$2::jsonb)', ['request', JSON.stringify({ supplier_id: sup, method: 'bank', reference: 'T-' + ++k, note: 'تجربة', token: U(k), invoices })]);
  const review = (db, id, approve, note) => as(db, 2, 'select public.clinic_finance_supplier_command($1,$2::jsonb,gen_random_uuid())', ['review', JSON.stringify({ id, approve, note })]);
  const at = (db, id, day) => db.query(`update clinic_finance.supplier_actions set created_at = $2 where id = $1`, [id, day]);

  const db = await fresh(), before = await def(db);
  await db.exec(`insert into clinic_finance.supplier_actions(id, kind, supplier_id, amount, method, reference, note, payload, token, created_by, status, reviewed_at) values ('${U(60)}','supplier_payment','${U(42)}',150,'cash','OLD-1','x','{"kind":"supplier_payment","invoices":[]}',gen_random_uuid(),'${U(3)}','approved','2026-12-01 12:00+02')`);
  const a1 = await pay(db, U(42), [{ id: U(54), amount: 300 }]); assert.ok(a1.id, a1.error); await at(db, a1.id, '2026-12-18 12:00+02'); await review(db, a1.id, false, 'السعر غلط');
  const a2 = await pay(db, U(42), [{ id: U(54), amount: 250 }]); assert.ok(a2.id, a2.error); await at(db, a2.id, '2026-12-21 12:00+02');
  const old = await ctx(db, 3, U(42)); assert.equal(old.requests, undefined, 'before: nothing about the earlier requests'); assert.equal(old.unlinked[0].method, undefined);
  await db.exec(M);
  let c = await ctx(db, 3, U(42)); { const { held, requests, ...rest } = c; assert.deepEqual({ ...rest, unlinked: rest.unlinked.map(({ method, ...u }) => u) }, old, 'every old key as it was'); assert.equal(held, 250); assert.equal(c.unlinked[0].method, 'cash'); }
  assert.deepEqual(c.requests.map(r => [r.invoice_id, r.reference, r.kind, r.status, r.amount, r.reason]), [[U(54), 'T-E', 'invoice', 'rejected', 300, 'السعر غلط'], [U(54), 'T-E', 'invoice', 'pending', 250, null]]);
  // refused twice: the last one only; approved after it: gone
  await review(db, a2.id, false, 'الفاتورة مش مرفقة'); c = await ctx(db, 3, U(42)); assert.deepEqual(c.requests.map(r => r.reason), ['الفاتورة مش مرفقة']); assert.equal(c.held, 0);
  const a3 = await pay(db, U(42), [{ id: U(54), amount: 100 }]); await review(db, a3.id, true, 'تمام'); assert.deepEqual((await ctx(db, 3, U(42))).requests, [], 'paid after the refusal');
  // an invoice wholly held is not in invoices any more: the waiting request names it
  const a4 = await pay(db, U(41), [{ id: U(52), amount: 500 }]); assert.ok(a4.id, a4.error); c = await ctx(db, 3, U(41));
  assert.deepEqual(c.invoices.map(i => i.reference), ['T-D']); assert.deepEqual(c.requests.map(r => [r.reference, r.status]), [['T-C', 'pending']]); assert.equal(c.held, 500);
  assert.deepEqual((await ctx(db, 3, null)).requests, [], 'no supplier chosen'); assert.ok((await ctx(db, 4, U(41))).error, 'reception is refused as before');
  // rights, second run, rollback, a newer body, a missing anchor
  assert.equal((await def(db)).a, before.a); assert.equal((await q(db, `select has_function_privilege('authenticated', 'clinic_finance.supplier_pay_requests(uuid)', 'execute') x`))[0].x, false);
  assert.equal((await q(db, `select relrowsecurity r from pg_class where oid = 'clinic_finance.supplier_earlier_saved_defs'::regclass`))[0].r, true);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback'); await db.exec(RB); assert.deepEqual(await def(db), before, 'rollback: byte for byte');
  await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback'); await db.exec(M); await db.exec((await def(db)).d.replace('اختار المورد', 'اختار مورد')); await assert.rejects(db.exec(RB), /اتغيّرت بعد الملف ده/); await db.exec('rollback');
  { const d2 = await fresh(); await d2.exec((await def(d2)).d.replace("'label', a.reference)", "'label',  a.reference)")); await assert.rejects(d2.exec(M), /نقطة التعديل 1 في .* لقيتها 0 مرة/); await d2.exec('rollback'); assert.equal((await q(d2, `select to_regclass('clinic_finance.supplier_earlier_saved_defs') x`))[0].x, null); }
  { const d3 = await fresh(), rows = (await d3.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 11);
    assert.equal((await q(d3, `select to_regclass('clinic_finance.supplier_earlier_saved_defs') x`))[0].x, null, 'nothing is kept'); }
  console.log('PASS supplier-pay-earlier-requests-sql: earlier requests (waiting, last refused with its reason, gone once paid), held, method; old keys unchanged; live file 10/10; exact rollback; guards');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
