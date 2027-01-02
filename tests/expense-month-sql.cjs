// ci:fast
// 20270101500000 «عن شهر» / «يتخصم من إيراد شهر» (owner 2027-01-01) on the server's own request, review, payroll and income-report bodies. The work day is 5 January 2027.
//   a) before the file: December's rent approved in January lowers January (the fault); b) an old page sends no months: as before; c) December carries it, the bank moves once on the real day,
//   the accrual is 30,000 at 31 December and 0 in January; d) for December from January; e) several months, piastres; f) the approver changes the months, log, never his own request;
//   g) salaries and depreciation go to their month; h) a template's request goes to its month; i) closed months and closing; j) wrong months, other roles; k) the report's two lines; l) HR payroll;
//   m) the live dry-run carries the same text; re-run refused; exact rollback.
const fs = require('fs'), assert = require('node:assert/strict'), { makeMonths, MIG, RB, SONO, SA, FM, ACC, REC } = require('./helpers/expense-month-db.cjs');
const cut = (s, a, z) => s.slice(s.indexOf(a), s.indexOf(z));
(async () => {
  const LIVE = fs.readFileSync('tests/expense-month-live-rollback.sql', 'utf8');
  assert.ok(LIVE.includes(cut(MIG, '-- >>> body >>>', '-- <<< body <<<')), 'the live dry-run carries the exact migration'); assert.equal(LIVE.split(cut(RB, '-- >>> rollback >>>', '-- <<< rollback <<<')).length, 3, 'and the exact rollback, twice');
  assert.match(LIVE, /\nrollback;\s*$/); assert.doesNotMatch(LIVE, /^commit;/m);

  const f = await makeMonths({ mig: false }), { db, rows, one, ask, old, charge, review, net, lines, tok, cmd, day, income } = f;
  await income('2026-12-10', 120000); let i = await ask({ month_for: '2026-12' }); await old(i);
  assert.deepEqual([await net('2026-12'), await net('2027-01')], [120000, -30000], 'a) the fault');
  const shape = async () => JSON.stringify(await rows(`select 'f' k, oid::regprocedure::text a, md5(pg_get_functiondef(oid)) b from pg_proc where pronamespace::regnamespace::text in ('public', 'clinic_finance') and prokind = 'f'
    union all select 't', tgrelid::regclass::text, pg_get_triggerdef(oid) from pg_trigger where not tgisinternal union all select 'r', oid::regclass::text, '' from pg_class where relkind = 'r' and relnamespace = 'clinic_finance'::regnamespace union all select 'a', code, kind from clinic_finance.accounts order by 1, 2, 3`));
  const before = await shape(); await db.exec(MIG); await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB); assert.equal(await shape(), before, 'm) exact rollback'); await db.exec(MIG);

  // b) a page opened before the release
  i = await ask(); await old(i); assert.equal((await lines(i)).length, 2); assert.equal(await net('2027-01'), -60000);

  // c) December, approved on the old review button
  const DEC = { month_for: '2026-12', month_to: null, month_charge: '2026-12' };
  i = await ask(DEC); let p = await charge(FM, 'preview', { id: i }); assert.deepEqual(p.months, [{ month: '2026-12', before: 120000, after: 90000 }]); assert.deepEqual([p.month_for, p.month_charge, p.now, p.mine, p.problem], ['2026-12', '2026-12', '2027-01', false, null]);
  await old(i); assert.deepEqual([await net('2026-12'), await net('2027-01')], [90000, -60000]);
  assert.deepEqual(await lines(i), [['expense_month', '2026-12-31', '5225', 30000], ['expense_month', '2026-12-31', '2136', -30000], ['expense_month_out', '2027-01-05', '2136', 30000], ['expense_month_out', '2027-01-05', '5225', -30000],
    ['general_expense', '2027-01-05', '5225', 30000], ['general_expense', '2027-01-05', '1112', -30000]]);
  const sheet = async d => (await f.as(FM, 'select public.report_balance_sheet($1::date, null) v', [d]))[0].v, acc = async d => ((await sheet(d)).rows.find(r => r.account === '2136') || { balance: 0 }).balance;
  assert.deepEqual([await acc('2026-12-31'), await acc('2027-01-05'), (await sheet('2026-12-31')).totals.difference], [30000, 0, 0], 'owed at the end of December, settled in January');

  // d) for December, from January's revenue · e) January to March, then November to February
  i = await ask({ ...DEC, month_charge: '2027-01', amount: 100 }); await review(i); assert.equal((await lines(i)).length, 2); assert.deepEqual([await net('2026-12'), await net('2027-01')], [90000, -60100]);
  i = await ask({ month_for: '2027-01', month_to: '2027-03', amount: 100 }); await review(i); assert.deepEqual([await net('2027-01'), await net('2027-02'), await net('2027-03')], [-60133.33, -33.33, -33.34]);
  assert.deepEqual((await lines(i)).filter(x => x[0] === 'expense_month').map(x => x.slice(1)), [['2027-02-01', '5225', 33.33], ['2027-02-01', '1144', -33.33], ['2027-03-01', '5225', 33.34], ['2027-03-01', '1144', -33.34]]);
  i = await ask({ month_for: '2026-11', month_to: '2027-02', amount: 0.03 }); await review(i); assert.deepEqual([await net('2026-11'), await net('2027-02')], [0, -33.36], 'a few piastres stay whole, on the last month');
  i = await ask({ month_for: '2026-11', month_to: '2027-02', amount: 4000 }); p = await charge(FM, 'preview', { id: i }); assert.deepEqual(p.months.map(m => [m.month, +(m.before - m.after).toFixed(2)]), [['2026-11', 1000], ['2026-12', 1000], ['2027-01', 1000], ['2027-02', 1000]]);
  await review(i, { approve: false }); assert.deepEqual(await lines(i), [], 'a refusal posts nothing');

  // f) the approver
  i = await ask({ ...DEC, amount: 500 }); p = await charge(FM, 'preview', { id: i, month_for: '2026-12', month_charge: '2026-11' }); assert.deepEqual(p.months, [{ month: '2026-11', before: 0, after: -500 }]);
  await review(i, { month_for: '2026-12', month_charge: '2026-11' }); assert.deepEqual([await net('2026-11'), await net('2026-12')], [-500, 90000]);
  assert.deepEqual(await one(`select detail->'to'->>'month_charge' from clinic_finance.audit where action = 'expense_month_changed' and entity_id = '${i}'`), '2026-11-01'); const n0 = (await lines(i)).length; await review(i, { month_for: '2026-12', month_charge: '2026-12' }); assert.equal((await lines(i)).length, n0, 'pressed twice: posted once'); await assert.rejects(review(i, { approve: false }), /سبق اتخاذ قرار/);
  i = await ask(DEC, FM); assert.equal((await charge(FM, 'preview', { id: i })).mine, true); await assert.rejects(review(i, { month_for: '2026-12', month_charge: '2026-11' }), /طلبك بنفسك/); assert.equal(await one(`select count(*)::int from clinic_finance.expense_month_choices where request_id = '${i}'`), 0);
  await review(i, { approve: false }, SA);
  i = await ask({ amount: 50 }); await review(i, { month_for: '2026-12' }); assert.equal(await net('2026-12'), 89950, 'the approver may set the month of an old page’s request');

  // g) salaries: their own month without a choice, the chosen one with it; the tax stays on its day
  const biz = async (x, who = ACC) => cmd(who, 'request', x, tok()), ok = async id => cmd(FM, 'review', { id, approve: true, note: 'تمام' }, tok());
  const con = await biz({ kind: 'employment', subject: 'EMP-1', reference: 'C-1', note: 'عقد تجربة', employee_name: 'موظف تجربة', base: 6000, from: '2026-01-01', to: '2027-12-31' }); await ok(con);
  const pay = (m, r, x = {}) => biz({ kind: 'payroll', subject: 'EMP-1', contract_id: con, month: m + '-01', tax: 100, salary_deduction: 200, reference: r, note: 'مرتب', ...x });
  i = await pay('2026-12', 'P-12'); p = await charge(FM, 'preview', { source: 'business', id: i }); assert.deepEqual([p.kind, p.month_charge, p.months[0].before - p.months[0].after], ['payroll', '2026-12', 5800]); await ok(i); assert.equal(await net('2026-12'), 84150);
  assert.deepEqual([...new Set((await lines(i)).map(x => x[0] + ' ' + x[1]))].sort(), ['payroll_attendance_deduction 2026-12-31', 'payroll_gross 2026-12-31', 'payroll_tax 2027-01-05']);
  const jan = await net('2027-01'); i = await pay('2026-11', 'P-11', { month_charge: '2026-12' }); await review(i, { source: 'business', month_charge: '2027-01', token: tok() }); assert.deepEqual([await net('2027-01'), await net('2026-12')], [jan - 5800, 84150]);
  await assert.rejects(pay('2026-10', 'P-10', { month_charge: '2020-01' }), /الشهر بعيد/);
  const A = await f.asset('جهاز', 1200, 0, 12, '2026-12-01'); i = await biz({ kind: 'depreciation', subject: 'جهاز', asset_id: A, month: '2026-12-01', reference: 'D-1', note: 'إهلاك' }); await assert.rejects(review(i, { source: 'business', month_charge: '2027-01' }), /على شهره/); await ok(i);
  assert.deepEqual((await lines(i)).map(x => x[1]), ['2026-12-31', '2026-12-31'], 'depreciation goes to its month');

  // h) a recurring template's request carries its month
  i = tok(); await f.as(ACC, `insert into clinic_finance.requests(id, kind, amount, reason, evidence, payload, created_by, token, branch_id) values ($1, 'general_expense', 70, 'من قالب', 'T-1', '{"kind":"general_expense","category":"rent","method":"bank","source":"recurring","month":"2026-12-01"}', $2, gen_random_uuid(), $3)`, [i, ACC, SONO]);
  const dec = await net('2026-12'); await old(i); assert.equal(await net('2026-12'), dec - 70);

  // j) wrong months and other roles
  for (const [x, re] of [[{ month_charge: '2026-12' }, /عن شهر إيه/], [{ month_for: '2026-13' }, /مش مكتوب صح/], [{ month_for: '2025-10' }, /بعيد/], [{ month_for: '2026-12', month_charge: '2028-03' }, /بعيد/], [{ month_for: '2026-12', month_to: '2026-12' }, /راجع الشهور/],
    [{ month_for: '2026-12', month_to: '2027-12' }, /راجع الشهور/], [{ month_for: '2026-12', month_to: '2027-02', month_charge: '2026-12' }, /بتتقسم/]]) await assert.rejects(ask(x), re, JSON.stringify(x));
  i = await ask(DEC); for (const a of ['preview', 'review']) for (const who of [ACC, REC, null]) await assert.rejects(charge(who, a, { id: i, approve: true, note: 'مستند' }), /صلاحية/); await assert.rejects(charge(FM, 'x', {}), /إجراء غير معروف/); await assert.rejects(charge(FM, 'preview', { id: tok() }), /غير موجود/);

  // i) closing December waits for what would be charged to it; then December is closed for good
  const close = d => f.as(FM, `insert into clinic_finance.periods(closed_through, created_by) values ($1, '${FM}')`, [d]);
  await assert.rejects(close('2026-12-31'), /هيتخصم من ديسمبر 2026/); await close('2026-11-30'); await review(i, { approve: false });
  const late = await ask({ ...DEC, month_charge: '2027-01', amount: 40 }); await close('2026-12-31'); const shut = await net('2026-12');
  await assert.rejects(ask(DEC), /ديسمبر 2026 اتقفلت/); await assert.rejects(ask({ month_for: '2026-12', month_to: '2027-02' }), /اتقفلت/); await assert.rejects(review(late, { month_for: '2026-12', month_charge: '2026-12' }), /اتقفلت/);
  p = await charge(FM, 'preview', { id: late, month_for: '2026-12', month_charge: '2026-12' }); assert.match(p.problem, /اتقفلت/); assert.equal(p.months, null); await review(late);
  i = await pay('2026-10', 'P-10'); await ok(i); assert.equal((await lines(i))[0][1], '2027-01-05', 'without a choice a closed month is left alone'); assert.equal(await net('2026-12'), shut, 'December did not move');
  await db.exec('delete from clinic_finance.periods');

  // k) the two lines of the income report: December carries the rent, the 50, the salary, the depreciation and the template's 70
  const d12 = await charge(FM, 'report', { from: '2026-12-01', to: '2026-12-31' }), d01 = await charge(FM, 'report', { from: '2027-01-01', to: '2027-01-31' }); assert.deepEqual(d12.out, []); assert.deepEqual(d12.in, [{ month: '2027-01', amount: 30000 + 50 + 5800 + 100 + 70 }]);
  assert.deepEqual(d01.in, []); assert.deepEqual(d01.out.map(x => x.month), ['2026-11', '2026-12', '2027-02', '2027-03']); await assert.rejects(charge(REC, 'report', { from: '2026-12-01', to: '2026-12-31' }), /صلاحية/);

  // l) the HR payroll screen: the request and its month in one step, once
  await db.query('insert into public.em_calc values ($1, $2)', ['EMP-1', con]); const t = tok(), hr = { person: tok(), month: '2026-09', month_charge: '2026-12', payload: { reference: 'HR-1', note: 'مراجعة الشهر' }, token: t };
  const h1 = await charge(ACC, 'hr_payroll', hr), h2 = await charge(ACC, 'hr_payroll', hr); assert.equal(h1.id, h2.id); assert.equal((await charge(FM, 'preview', { source: 'business', id: h1.id })).month_charge, '2026-12');
  await assert.rejects(charge(ACC, 'hr_payroll', { ...hr, token: null }), /رقم العملية/); await assert.rejects(charge(ACC, 'hr_payroll', { ...hr, month: '2026-08', month_charge: '2020-01', token: tok(), payload: { reference: 'HR-2', note: 'مراجعة' } }), /بعيد/); await assert.rejects(charge(REC, 'hr_payroll', hr), /صلاحية/);
  assert.equal(await one(`select count(*)::int from clinic_finance.business_requests where payload->>'month' = '2026-08-01'`), 0, 'a refused month leaves no request');

  assert.equal(await one('select count(*)::int from (select entry_id from clinic_finance.lines group by 1 having sum(debit) <> sum(credit)) x'), 0);
  assert.equal(await one(`select count(*)::int from clinic_finance.entries e join clinic_finance.expense_months m on m.id = e.source_id join clinic_finance.requests r on r.id = m.request_id where e.branch_id <> r.branch_id`), 0);
  await assert.rejects(db.exec(RB), /الرجوع ممنوع/); await db.exec('rollback').catch(() => {});
  console.log('expense month SQL: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
