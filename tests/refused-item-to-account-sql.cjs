// ci:fast
// 20270101410000 on PGlite (check I-F06): an implant that the payer refused and that was used reaches the account of the patient when the operation closes: with its word, without a price, on the patient.
const { way, boot, assert, id, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('refused_item_to_account');
  const db = await boot('refused_item_to_account', { on: ['operations'] }), T = await db.theatre(), O = db.op, D = '2026-12-28T', s = await db.admit(1, 1, D + '07:00'); await db.q(`update inpatient.stays set payer = 'insurance' where id = '${s}'`);
  await db.at(D + '08:00'); const op = await T.book(s, D + '10:00'); await db.at(D + '09:50'); await T.ready(op); await T.run(op, '2026-12-28', 10, 0, await db.val(`select u.id from inpatient.units u where branch_id = '${ZM}' and code = 'ward'`));
  const item = (name, state) => db.q(`insert into hospital.op_items(branch_id, op_id, kind, name, qty, used, lot, supplier, sticker, needs_payer, payer_state, payer_no, payer_file, payer_by, signed_at, by_id) values ('${ZM}', '${op}', 'implant', '${name}', 1, 1, 'L-1', 'مورد تجريبي', (select id from hospital.files limit 1), true, '${state}', 'AP-1', (select id from hospital.files limit 1), '${id(30)}', public.tnow(), '${id(28)}')`);
  await item('غرسة تجريبية 1', 'refused'); await item('غرسة تجريبية 2', 'approved');
  await db.me(1); for (const n of [21, 22]) await db.setup('assign', { duty: 'patient_accounts', admin_id: id(n) }); await db.me(21); const acc = (await db.board_()).files.find(f => f.stay_id === s).id, items = async () => { await db.me(21); await db.board_(); return (await db.q(`select name, grp, bearer, amount from case_file.lines where account_id = '${acc}' and name ~ 'غرسة' order by name`)); };
  assert.deepEqual(await items(), [], 'nothing before the closing'); await O(23, 'close', { op });
  const want = [{ name: 'غرسة تجريبية 1 · رفضت الجهة', grp: 'supplies', bearer: 'patient', amount: null }, { name: 'غرسة تجريبية 2', grp: 'supplies', bearer: 'coverage', amount: null }]; assert.deepEqual(await items(), want); assert.deepEqual(await items(), want, 'once'); assert.ok((await db.board_()).files.find(f => f.id === acc).sums.unpriced >= 2, 'the accounts count it');
  console.log('refused-item-to-account-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
