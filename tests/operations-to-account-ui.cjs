// The lines of a closed operation in the patient's open account, in the real page at 390 and 1280 with the real migrations behind it: they arrive when the file is opened, in their groups, «بلا سعر»,
// and do not count; accounts set the price of one and a second person approves it. SHOTS=<folder> saves pictures. Every name and amount is invented.
const assert = require('node:assert/strict'), fs = require('fs'), { boot, mig, ZM, id } = require('./helpers/case-file-db.cjs'), { open, run } = require('./helpers/hospital-page.cjs'), { closedOperation } = require('./helpers/closed-operation.cjs');
run('operations-to-account-ui', async (browser, width) => {
  const db = await boot({ clock: true, open: true }); await db.exec(db.T(mig('20261231300000_operations_to_account.sql'))); await db.at('2026-12-26T09:00');
  await db.exec(`update hospital.branches set support_on = true where branch_id = '${ZM}'`); await db.me(1); await db.admin('service', { service: 'operations', on: true }); await db.give(24, 'theatre_nurse');
  const c = await db.setup('class', { name: 'درجة تجريبية', stay: '200', companion: '40', day_case: '' }); await db.setup('place', { unit_id: String(c.units[0].id), class_id: String(c.classes[0].id) });
  const stay = await db.admit(1, 2, '2026-12-27T10:00', { payer: 'insurance' }), op = await closedOperation(db, stay, { t: '2026-12-28T09:00' }); await db.at('2026-12-28T14:30');
  await db.me(21); const P = await open(browser, width, db, { tab: 'inpatient_services', rpc: '^(case_file|inpatient_)' }), { $, txt, row, check, fill, save, closed, press, chip } = P, lines = async () => { await row('مريض تجريبي 2', 'فتح الملف'); await $('.hsp .cf-who').waitFor(); await $('.hsp .tabs button', { hasText: 'البنود' }).click(); };
  await $('.hsp [data-list=files]').waitFor(); await lines(); assert(!/العمليات/.test(await txt('.hsp .cf-t')), 'not closed yet: nothing');
  await db.me(24); await db.rpc('hospital_operations_act', { p_branch: ZM, p_action: 'close', p: { op } }); await P.as(21); await $('.hsp [data-list=files]').waitFor(); await check('op-account-1-files'); await lines();
  const groups = await $('.hsp [data-a=grp]').allInnerTexts(); assert.equal(groups.length, 4, groups.join('|')); assert.match(await txt('.hsp .cf-t'), /الإجمالي 400/, 'only the days count');
  for (const g of groups.map(t => t.split('\n')[0]).filter(t => !/^الإقامة/.test(t))) await $('.hsp [data-a=grp]', { hasText: g }).first().click(); await check('op-account-2-lines');
  const all = await txt('.hsp [data-body]'); for (const t of ['فتح غرفة العمليات · متوسطة', 'وقت زائد عن المقرر · بالدقيقة', 'الجراح · د. تجريبي 1', 'غرسة تجريبية 1', 'منظار مؤجَّر · منظار تجريبي']) assert(all.includes(t), t); assert.match(all, /بلا سعر/); assert.match(all, /من العمليات/);
  await $('.hsp .cf-t button', { hasText: 'فتح غرفة العمليات' }).first().click(); await check('op-account-3-line'); await press('تحديد المبلغ'); await fill('amount', '700'); await fill('reason', 'سعر تجريبي'); await save(); await closed(); assert.match(await txt('.hsp .cf-t'), /الإجمالي 400/);
  await P.as(22); await $('.hsp [data-list=files]').waitFor(); await lines(); await row('تصحيح: فتح غرفة', 'مراجعة'); await chip('اعتماد'); await save(); await closed(); assert.match(await txt('.hsp .cf-t'), /الإجمالي 1,100/); await check('op-account-4-priced'); assert.deepEqual(P.errors, []); await P.ctx.close();
});
