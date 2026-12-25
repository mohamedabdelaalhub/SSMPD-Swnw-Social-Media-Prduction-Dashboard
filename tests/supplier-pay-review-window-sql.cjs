// ci:fast
// 20261224150000 — a supplier payment REQUEST above the supplier's balance (minus what his other pending payments hold) is refused with the numbers; the
// approval's refusals (supplier balance, cash) hold numbers, the cash ones only for who may see them; clinic_review_inbox() gains main_shifts beside an
// unchanged open_shifts. PGlite: the REAL bodies of the four patched functions, of cash_limit and of the request wrapper, over small stand-ins.
// Checked before the migration too, so every check is seen failing first. Then the live dry-run file as written, the exact rollback and the guards.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', NAME = '20261224150000_supplier_pay_review_window';
const M = R(MG + NAME + '.sql'), RB = R('supabase/rollbacks/' + NAME + '.rollback.sql'), L = R('tests/supplier-pay-review-window-live-rollback.sql');
const between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file');
assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L), 'the live file ends in rollback');
const { STAND, U } = require('./fixtures/supplier-pay-stand.cjs');
const SIGS = ['clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 'clinic_finance.post(text,uuid,text,uuid,text,text,numeric)', 'public.clinic_review_inbox()'];
let k = 5000;
(async () => {
  const fresh = async () => { const db = new PGlite(); await db.exec(STAND); return db; };
  const q = async (db, s, a) => (await db.query(s, a || [])).rows;
  const as = async (db, n, s, a) => { await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [U(900 + n)]); try { return Object.values((await q(db, s, a))[0])[0]; } catch (e) { return { error: e.message }; } finally { await db.query(`select set_config('request.jwt.claim.sub', '', false)`); } };
  const pay = (db, n, sup, p) => as(db, n, 'select public.clinic_finance_supplier_pay($1,$2::jsonb)', ['request', JSON.stringify({ supplier_id: sup, method: 'bank', reference: 'T-' + ++k, note: 'تجربة', token: U(k), ...p })]);
  const amount = (db, n, sup, a, o) => pay(db, n, sup, { mode: 'amount', amount: a, ...o });
  const review = (db, n, id) => as(db, n, 'select public.clinic_finance_supplier_command($1,$2::jsonb,gen_random_uuid())', ['review', JSON.stringify({ id, approve: true, note: 'تجربة' })]);
  const inbox = (db, n) => as(db, n, 'select public.clinic_review_inbox()');
  const defs = db => q(db, `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p where p.oid = any($1::regprocedure[]::oid[]) order by 1`, [`{${SIGS.map(s => '"' + s + '"').join(',')}}`]);

  // ---------- before the migration: the bugs are there ----------
  { const db = await fresh();
    const r = await amount(db, 3, U(40), 500); assert.ok(r.id, 'before: a request on a supplier with balance 0 is accepted: ' + r.error);
    assert.equal((await review(db, 2, r.id)).error, 'السداد يتجاوز رصيد المورد', 'before: the approval refuses without a number');
    assert.equal((await inbox(db, 2)).main_shifts, undefined, 'before: the inbox knows nothing of the main treasury shift'); }

  const db = await fresh(), before = await defs(db), old = await inbox(db, 2); assert.equal(before.length, 4); await db.exec(M);
  // ---------- the request ----------
  let r = await amount(db, 3, U(40), 500);
  assert.match(r.error || '', /^السداد يتجاوز رصيد المورد: رصيد «مورد تجربة» عندنا 0\.00، والمطلوب 500\.00، ناقص 500\.00\. لو فيه فاتورة لسه مفتوحة/, 'balance 0 → refused with numbers');
  r = await pay(db, 3, U(40), { invoices: [{ id: U(50), amount: 200 }] }); assert.match(r.error || '', /عندنا 0\.00، والمطلوب 200\.00، ناقص 200\.00/, 'invoices picked by hand: refused too');
  r = await amount(db, 3, U(40), 500, { wht: { kind: 'supplies', tax_no: '123456789' } }); assert.match(r.error || '', /ناقص 500\.00/, 'with withholding too');
  assert.equal((await q(db, 'select count(*)::int n from clinic_finance.supplier_actions'))[0].n, 0, 'nothing saved');
  // two pending payments of one supplier (balance 500, open invoices 900)
  const p1 = await amount(db, 3, U(41), 300); assert.ok(p1.id, 'inside the balance: ' + p1.error);
  r = await amount(db, 3, U(41), 250); assert.match(r.error || '', /عندنا 500\.00، منه 300\.00 محجوز لطلبات سداد تانية مستنية الاعتماد، والمطلوب 250\.00، ناقص 50\.00/, 'the second counts what the first holds');
  const p2 = await amount(db, 3, U(41), 200); assert.ok(p2.id, 'exactly what is free passes: ' + p2.error);
  assert.ok((await amount(db, 3, U(42), 1234.5)).id, 'another supplier is not touched');
  // ---------- the approval ----------
  await db.exec(`insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(41)}', -250, 'x')`);
  assert.equal((await review(db, 2, p1.id)).error, 'السداد يتجاوز رصيد المورد: رصيد «مورد تاني تجربة» عندنا 250.00، والمطلوب 300.00، ناقص 50.00.', 'approval refusal: three numbers');
  assert.equal(await review(db, 2, p2.id), p2.id, 'a covered one is approved: only the balance counts at approval, not the other pending ones');
  // ---------- cash ----------
  const cash = (n, sh, a) => as(db, n, `select clinic_finance.post('deposit', gen_random_uuid(), 'x', $1::uuid, '1112', '1111', $2::numeric)`, [sh, a]), OLD = 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا';
  assert.equal((await cash(2, U(21), 2000)).error, 'الكاش المتاح لا يكفي للصرف: المتاح في «الخزينة الرئيسية تجربة» 750.00، والمطلوب 2,000.00، ناقص 1,250.00. الرصيد الدفتري 1,050.00، بس المتاح محسوب من آخر جرد يوم 20/12/2026.', 'both figures and the count date');
  assert.match((await cash(3, U(21), 800)).error, /750\.00/, 'the finance view reads the main treasury figure');
  assert.equal((await cash(2, U(22), 100)).error, 'الكاش المتاح لا يكفي للصرف: المتاح في «درج تجربة» 30.00، والمطلوب 100.00، ناقص 70.00.', 'a reviewer, a drawer: no count, no book sentence');
  assert.equal((await cash(4, U(22), 100)).error, OLD, 'the cashier: no figure'); assert.equal((await cash(4, U(21), 2000)).error, OLD); assert.equal((await cash(3, U(22), 100)).error, OLD, 'an accountant without review: no drawer figure');
  assert.equal(typeof (await cash(2, U(21), 750)), 'string', 'exactly what is available passes'); await db.exec(`delete from clinic_finance.lines where credit = 750; delete from clinic_finance.entries where source = 'deposit'`);
  // ---------- the inbox ----------
  let v = await inbox(db, 2); const { main_shifts, ...rest } = v; assert.deepEqual(rest, old, 'every old key, open_shifts included, is as it was');
  assert.equal(main_shifts.length, 1); const m = main_shifts[0]; assert.deepEqual([m.id, m.register, m.cashier, m.available, m.book, new Date(m.counted_at).toISOString()], [U(21), 'الخزينة الرئيسية تجربة', 'مدير تجربة', 750, 1050, '2026-12-20T08:00:00.000Z']);
  assert.equal((await inbox(db, 3)).main_shifts[0].available, 750, 'the finance view');
  for (const n of [4, 5]) assert.deepEqual((await inbox(db, n)).main_shifts, [{ id: U(21) }], 'no finance view, or another branch: open, without a figure');
  await db.exec(`update clinic_finance.shifts set status='submitted', closed_at=now(), counted=750, close_event_no=99 where id='${U(21)}'`); assert.deepEqual((await inbox(db, 2)).main_shifts, [], 'closed → not listed');
  // ---------- rights, second run, rollback ----------
  assert.deepEqual((await defs(db)).map(x => x.a), before.map(x => x.a), 'rights of the four functions unchanged');
  assert.equal((await q(db, `select relrowsecurity r from pg_class where oid = 'clinic_finance.supplier_review_saved_defs'::regclass`))[0].r, true);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB); assert.deepEqual(await defs(db), before, 'rollback: byte for byte'); await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');
  await db.exec(M); await db.exec((await q(db, `select replace(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure), 'month_depreciation wrapper', 'newer') d`))[0].d);
  await assert.rejects(db.exec(RB), /اتغيّرت بعد الملف ده/, 'a newer body stops the rollback'); await db.exec('rollback');
  // an anchor that is not there exactly once stops everything
  { const d2 = await fresh(); await d2.exec((await q(d2, `select replace(pg_get_functiondef('${SIGS[1]}'::regprocedure), 'السداد يتجاوز رصيد المورد', 'نص تاني') d`))[0].d);
    await assert.rejects(d2.exec(M), /نقطة التعديل في clinic_finance\.supplier_command_pre_opening\(text,jsonb,uuid\) لقيتها 0 مرة/); await d2.exec('rollback'); assert.equal((await q(d2, `select to_regclass('clinic_finance.supplier_review_saved_defs') x`))[0].x, null); }
  // the live dry-run file, as written
  { const d3 = await fresh(), rows = (await d3.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 17);
    assert.equal((await q(d3, `select to_regclass('clinic_finance.supplier_review_saved_defs') x`))[0].x, null, 'nothing is kept'); }
  console.log('PASS supplier-pay-review-window-sql: request above the balance refused with numbers (amount, picked invoices, withholding), two pending payments, approval and cash refusals with numbers by permission, main_shifts beside unchanged keys, live file 16/16, exact rollback, guards');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
