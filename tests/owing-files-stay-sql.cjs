// ci:fast
// 20270104480000 on PGlite (check I-F14): a patient who left more than 30 days ago stays in the list while something is open on his account, and leaves it when nothing is.
const { way, boot, assert, id, ZM } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('owing_files_stay');
  const db = await boot('owing_files_stay'); await db.call(1, 'case_file_setup_act', 'assign', { duty: 'patient_accounts', admin_id: id(21) }); await db.call(1, 'case_file_setup_act', 'assign', { duty: 'hospital_cash', admin_id: id(22) });
  const S = []; for (const n of [1, 2, 3, 4, 5]) S.push(await db.admit(n, n, '2026-12-01T13:00')); await db.q(`update inpatient.stays set payer = 'insurance' where id in ('${S[3]}', '${S[4]}')`);
  await db.at('2026-12-02T10:00'); await db.me(21); await db.board_(); const acc = async s => db.val(`select id from case_file.accounts where stay_id = '${s}'`), A = []; for (const s of S) A.push(await acc(s));
  const line = (a, ref, amount, o = {}) => db.q(`insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values ('${ZM}', '${a}', 'operation', '${ref}', 'theatre', 'بند تجريبي', 1, ${amount}, ${amount}, '${o.bearer || 'coverage'}', public.tnow(), '${id(21)}')`), zero = async a => { await db.q(`alter table case_file.lines disable trigger user`); await db.q(`update case_file.lines set unit_price = 0, amount = 0 where account_id = '${a}' and amount is null`); await db.q(`alter table case_file.lines enable trigger user`); };
  for (const a of A) await zero(a); await line(A[0], 'r-1', 300); await line(A[1], 'r-1', 300); await line(A[2], 'r-1', 'null'); await line(A[3], 'r-1', 300); await line(A[4], 'r-1', 300, { bearer: 'payer' }); await db.q(`update case_file.accounts set payer_share = 100 where id = '${A[4]}'`);
  const pay = async (a, amount) => { await db.call(21, 'case_file_act', 'ask', { account: a, amount: String(amount), told: 'patient' }); const z = await db.val(`select id from case_file.payments where account_id = '${a}' and state = 'waiting'`); await db.call(22, 'case_file_act', 'receive', { account: a, payment: z, received: String(amount), method: 'cash', receipt: 'R-' + z.slice(0, 6) }); };
  const due = async a => { await db.me(21); return db.val(`select (case_file.sums(a)->>'left')::float from case_file.accounts a where id = '${a}'`); }; await pay(A[1], await due(A[1]));
  await db.q(`update inpatient.stay_beds set ended_at = public.tnow()`); await db.q(`update inpatient.stays set ended_at = public.tnow()`); const list = async () => { await db.me(21); return (await db.board_()).files.map(f => S.indexOf(f.stay_id)).sort(); };
  await db.at('2026-12-20T10:00'); assert.deepEqual(await list(), [0, 1, 2, 3, 4]); await db.at('2027-01-05T10:00'); assert.deepEqual(await list(), [0, 2, 3], 'owes · a line without a price · the payer’s share is not known'); await pay(A[0], await due(A[0])); assert.deepEqual(await list(), [2, 3], 'paid = it leaves the list');
  await db.call(21, 'case_file_act', 'ask', { account: A[1], amount: '10', told: 'patient' }); assert.deepEqual(await list(), [1, 2, 3], 'asked and not received');
  console.log('owing-files-stay-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
