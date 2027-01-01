// ci:fast
// 20270101390000 on PGlite (check I-F10): a test of a patient who is on a bed reaches his account whatever source was pressed, with the payer of his stay; «الداخلي» for somebody who is not on a bed is refused.
const { way, boot, assert, id, ZM, patient } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('inside_patient_tests_to_account');
  const db = await boot('inside_patient_tests_to_account'), D = '2026-12-28T'; await db.lab(); await db.call(1, 'case_file_setup_act', 'assign', { duty: 'patient_accounts', admin_id: id(22) });
  const s1 = await db.admit(1, 1, D + '07:00'); await db.q(`update inpatient.stays set payer = 'insurance' where id = '${s1}'`); await db.at(D + '09:00'); const got = async o => (await db.q(`select source, payer, priority from lab_rad.orders where id = '${o}'`))[0];
  assert.deepEqual(await got(await db.ask(1, 'F-1', { source: 'clinics', payer: 'cash' })), { source: 'inpatient', payer: 'insurance', priority: 'inpatient' }); assert.deepEqual(await got(await db.ask(1, 'F-2', { source: 'emergency', payer: 'cash' })), { source: 'emergency', payer: 'insurance', priority: 'emergency' }); assert.deepEqual(await got(await db.ask(1, 'X-1', { source: 'clinics' })), { source: 'inpatient', payer: 'insurance', priority: 'inpatient' });
  await db.me(22); await db.board_(); assert.equal(await db.val(`select count(*)::int from case_file.lines l join case_file.accounts a on a.id = l.account_id where a.stay_id = '${s1}' and l.source in ('lab', 'radiology')`), 3);
  // not on a bed
  await assert.rejects(() => db.ask(2, 'F-1', { source: 'inpatient' }), /ليس على سرير/); assert.deepEqual(await got(await db.ask(2, 'F-1', { source: 'clinics' })), { source: 'clinics', payer: 'cash', priority: 'normal' }); await db.ask(2, 'F-2', { source: 'emergency' });
  await db.me(24); const find = async n => (await db.val(`select public.lab_rad_patients('${ZM}', (select patient_code from public.patients where id = '${patient(n)}'))`)).find(x => x.id === patient(n)); assert.equal((await find(1)).inside.payer, 'insurance'); assert.ok((await find(1)).inside.place); assert.equal((await find(2)).inside, null);
  // after he left he is a patient of the clinics again
  await db.at(D + '12:00'); await db.q(`update inpatient.stay_beds set ended_at = public.tnow() where stay_id = '${s1}'`); await db.q(`update inpatient.stays set ended_at = public.tnow() where id = '${s1}'`); await db.q(`update lab_rad.orders set status = 'closed', close_reason = 'اختبار'`); assert.equal((await got(await db.ask(1, 'F-1', { source: 'clinics' }))).source, 'clinics');
  // a branch without beds keeps its words
  await db.q(`update inpatient.settings set inpatient_on = false where branch_id = '${ZM}'`); assert.equal((await got(await db.ask(3, 'F-1', { source: 'inpatient' }))).source, 'inpatient');
  console.log('inside-patient-tests-to-account-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
