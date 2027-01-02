// ci:fast
// 20270104490000 on PGlite (check I-F12): a day case past its limit is marked, and where the hospital chose it the accounts turn it into a stay counted from the entry; within its limit it stays what it is.
const { way, boot, assert, id } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('day_case_over_limit');
  const db = await boot('day_case_over_limit'), D = n => `2026-12-${n}T`; for (const n of [21, 22]) await db.call(1, 'case_file_setup_act', 'assign', { duty: 'patient_accounts', admin_id: id(n) });
  const s = await db.admit(1, 1, D(20) + '13:00'), other = await db.admit(2, 2, D(20) + '13:00'); await db.q(`update inpatient.stays set kind = 'day_case', expected_end = started_at + interval '5 hours' where id = '${s}'`);
  const file = async k => { await db.me(21); return (await db.board_()).files.find(f => f.stay_id === k); }, act = (p, no) => no ? db.no(21, 'case_file_act', 'to_stay', p, no) : db.call(21, 'case_file_act', 'to_stay', p), live = async a => { await db.me(21); return (await db.one(a)).lines.filter(l => l.source === 'day' && !l.reversed && !l.reverses).map(l => l.name); };
  await db.at(D(20) + '20:00'); let f = await file(s); const A = f.id; assert.deepEqual([f.over, f.may_stay], [false, false]); await act({ account: A, reason: 'سبب تجريبي' }, /غير مفعّل/); await db.choose('day_case_stay'); await act({ account: A, reason: 'سبب تجريبي' }, /بعد تجاوز مدتها/); assert.equal((await file(other)).over, false); assert.deepEqual(await live(A), ['حالة نهارية']);
  await db.at(D(22) + '15:00'); f = await file(s); assert.equal(f.over, true); assert.equal((await file(other)).over, false, 'a stay has no such limit'); assert.ok((await db.val(`select hospital.exit_open('${s}')`)).items.some(i => /نهارية/.test(i.t) && !i.money), 'the exit permit shows it, and it is no debt');
  await act({ account: A, reason: '' }, /سبب التحويل/); await act({ account: A, reason: 'بقي المريض للملاحظة' }); assert.deepEqual(await live(A), ['يوم إقامة', 'يوم إقامة', 'يوم إقامة']); f = await file(s); assert.deepEqual([f.kind, f.over, f.sums.days], ['stay', false, 3]); await act({ account: A, reason: 'مرة ثانية' }, /بعد تجاوز مدتها/);
  assert.equal(await db.val(`select count(*)::int from case_file.lines where account_id = '${A}' and name ~ 'نهارية'`), 2, 'the old line and its opposite'); assert.equal(await db.val(`select reason from case_file.audit where account_id = '${A}' and action = 'to_stay'`), 'بقي المريض للملاحظة'); assert.ok(!(await db.val(`select hospital.exit_open('${s}')`)).items.some(i => /نهارية/.test(i.t)));
  await assert.rejects(() => db.call(23, 'case_file_act', 'to_stay', { account: A, reason: 'سبب تجريبي' }), /./);
  console.log('day-case-over-limit-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
