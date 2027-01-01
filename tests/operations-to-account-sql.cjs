// ci:fast
// 20261231300000 on PGlite, over the real migrations of the case file and of the operations: the rows of a closed operation reach the patient's account, once, without a price, in their group.
// Either module off = nothing. A failure of the account never stops the closing. A waiting row comes after its answer. The other branch never crosses. The live dry-run; the way back.
const assert = require('node:assert/strict'), fs = require('fs'), { boot, mig, rollback, ZM, SONO, id, cut } = require('./helpers/case-file-db.cjs'), { closedOperation } = require('./helpers/closed-operation.cjs');
const F = '20261231300000_operations_to_account.sql', LIVE = 'tests/operations-to-account-live-rollback.sql';
const all = db => db.q(`select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname not in ('pg_catalog', 'information_schema') order by 1`);
(async () => {
  // only its three functions; twice is refused; the way back is exact
  let db = await boot(); const before = await all(db); await db.exec(mig(F)); await assert.rejects(() => db.exec(mig(F)), /من قبل/); await db.exec('rollback');
  const key = l => new Set(l.map(x => JSON.stringify(x))), was = key(before); assert.deepEqual((await all(db)).filter(x => !was.has(JSON.stringify(x))).map(x => x.f.split('(')[0]).sort(), ['case_file.from_operations', 'case_file.operation_line', 'case_file.sync']);
  await db.exec(rollback(F)); assert.deepEqual(await all(db), before, 'the way back');

  // the account is off: the operation closes, and nothing is written
  db = await boot({ clock: true }); await db.exec(db.T(mig(F))); const lines = async a => (await db.q(`select ref, grp, name, qty::float q, amount, unit_price, bearer, by_id, at from case_file.lines where source = 'operation' and account_id = $1 order by id`, [a]));
  await db.exec(`update hospital.branches set support_on = true where branch_id = '${ZM}'`); await db.me(1); await db.admin('service', { service: 'operations', on: true }); await db.give(24, 'theatre_nurse');
  const stay = await db.admit(1, 2, '2026-12-27T10:00', { payer: 'insurance' }), other = await db.admit(2, 4, '2026-12-27T10:05'), close = op => db.me(24).then(() => db.rpc('hospital_operations_act', { p_branch: ZM, p_action: 'close', p: { op } }));
  const A = await closedOperation(db, stay, { t: '2026-12-28T09:00' }); await db.at('2026-12-28T12:00'); await close(A); assert.equal((await db.q('select count(*)::int n from case_file.accounts'))[0].n, 0);
  // the account is on and the operations are off: an account without a line of them
  await db.exec(`update case_file.branches set case_on = true where branch_id = '${ZM}'`); await db.me(1); for (const n of [21, 22]) await db.setup('assign', { duty: 'patient_accounts', admin_id: id(n) }); await db.exec(`update hospital.branch_services set is_on = false where service = 'operations'`);
  await db.me(21); const acc = (await db.file(2)).id, acc4 = (await db.file(4)).id; assert.deepEqual(await lines(acc), []); await db.exec(`update hospital.branch_services set is_on = true where service = 'operations'; update hospital.branches set support_on = false`); await db.one(acc); assert.deepEqual(await lines(acc), []); await db.exec('update hospital.branches set support_on = true');
  // both on: the list alone brings them; each kind in its group; no price; nothing on another patient
  let b = await db.board_(), l = await lines(acc);
  assert.deepEqual(l.map(x => [x.grp, x.name, x.q]), [['theatre', 'فتح غرفة العمليات · متوسطة', 1], ['theatre', 'وقت زائد عن المقرر · بالدقيقة', 20], ['doctors', 'الجراح · د. تجريبي 1', 1], ['doctors', 'مساعد الجراح · د. تجريبي 5', 1], ['doctors', 'طبيب التخدير · د. تجريبي 2', 1], ['doctors', 'تمريض العمليات · ممرض تجريبي 4', 1], ['doctors', 'فريق العمليات · فني تجريبي 6', 1], ['theatre', 'الإفاقة · بالدقيقة', 30],
    ['supplies', 'باقة تجريبية 1', 2], ['supplies', 'صنف تجريبي 9', 1.5], ['supplies', 'غرسة تجريبية 1', 1], ['supplies', 'منظار مؤجَّر · منظار تجريبي', 1]]);
  assert(l.every(x => x.amount === null && x.unit_price === null && x.bearer === 'coverage' && x.by_id === id(24) && new Date(x.at).toISOString() === '2026-12-28T07:00:00.000Z')); assert.deepEqual([await lines(acc4), b.files.find(f => f.id === acc).is_test], [[], true]);
  let f = await db.one(acc); assert.deepEqual([f.sums.total, f.sums.unpriced], [0, 12 + f.sums.days], 'nothing counts'); await db.board_(); await db.one(acc); assert.equal((await lines(acc)).length, 12, 'never twice');
  // accounts set the price: a second person approves, and it counts. Reading again does not touch it
  const room = f.lines.find(x => x.name.startsWith('فتح غرفة')); f = (await db.act_('correct', { account: acc, line: room.id, amount: '700', reason: 'سعر تجريبي' })).file; assert.equal(f.sums.total, 0); await db.me(22); f = (await db.act_('decide', { account: acc, line: f.lines.find(x => x.state === 'waiting').id, ok: true })).file; assert.equal(f.sums.total, 700); await db.one(acc); assert.equal((await lines(acc)).length, 12);

  // an operation that is not closed sends nothing; a failure of the account does not stop the closing, and the rows come when it works again
  await db.at('2026-12-28T15:00'); const B = await closedOperation(db, stay, { t: '2026-12-28T13:00', no: '2' }); await db.me(21); await db.one(acc); assert.equal((await lines(acc)).length, 12);
  const good = (await db.q(`select pg_get_functiondef('case_file.from_operations(case_file.accounts)'::regprocedure) d`))[0].d; await db.exec(`create or replace function case_file.from_operations(a case_file.accounts) returns setof case_file.src language plpgsql stable security definer set search_path = pg_catalog, public as $$ begin raise exception 'عطل تجريبي'; end $$`);
  b = await close(B); assert.equal(b.ops.find(o => o.id === B).state, 'closed'); await db.me(21); await assert.rejects(() => db.one(acc), /عطل تجريبي/); await db.exec(good); await db.one(acc); assert.equal((await lines(acc)).length, 24);
  // a row that waited when the operation closed
  const item = (await db.q(`insert into hospital.op_items(branch_id, op_id, kind, name, qty, used, needs_payer, payer_state, signed_at, by_id) values ('${ZM}', '${B}', 'implant', 'غرسة تجريبية 2', 1, 1, true, 'waiting', public.tnow(), '${id(24)}') returning id`))[0].id;
  await db.one(acc); assert.equal((await lines(acc)).length, 24); await db.exec(`update hospital.op_items set payer_state = 'refused' where id = '${item}'`); await db.one(acc); assert.equal((await lines(acc)).length, 24, 'refused: it waits for a decision');
  await db.exec(`update hospital.op_items set payer_state = 'approved', payer_no = 'AP-2', payer_file = (select id from hospital.files limit 1), payer_by = '${id(24)}' where id = '${item}'`); await db.one(acc); await db.board_(); l = await lines(acc); assert.equal(l.length, 25); assert.deepEqual([l[24].name, l[24].grp, l[24].amount], ['غرسة تجريبية 2', 'supplies', null]);

  // a test operation on an account that is not a test says so
  await db.exec(`update case_file.accounts set is_test = false where id = '${acc4}'`); const C = await closedOperation(db, other, { t: '2026-12-28T13:00', no: '3', room: 1 }); await close(C); await db.me(21); await db.one(acc4); l = await lines(acc4); assert.equal(l.length, 12); assert(l.every(x => / · تجريبي$/.test(x.name)));
  // a patient who left: his file still takes what closed late; a stay that ended before the switch has no account
  await db.at('2026-12-28T16:00'); const D = await closedOperation(db, other, { t: '2026-12-28T14:30', no: '4', room: 1 }); await db.leave(other, '2026-12-28T17:00'); await close(D); await db.me(21); await db.one(acc4); assert.equal((await lines(acc4)).length, 24);
  const old = await db.admit(3, 6, '2026-12-28T18:00'); await db.exec(`update case_file.branches set case_on = false`); await db.leave(old, '2026-12-28T19:00'); await db.at('2026-12-28T20:00'); await db.exec('update case_file.branches set case_on = true');
  assert.equal((await db.q(`select case_file.operation_line('${old}', 'x', 'بند تجريبي', 'theatre', 1, null, public.tnow(), '${id(24)}') v`))[0].v, null); assert.equal((await db.q(`select count(*)::int n from case_file.accounts where stay_id = '${old}'`))[0].n, 0);
  // the other branch: no line of this hospital is there
  assert.equal((await db.q(`select count(*)::int n from case_file.lines where branch_id = '${SONO}'`))[0].n, 0); assert.equal((await db.q('select count(*)::int n from public.inventory_movements'))[0].n, 0);
  // the way back keeps what arrived
  const n = (await db.q('select count(*)::int n from case_file.lines'))[0].n; await db.exec(db.T(rollback(F))); await db.me(21); await db.one(acc); assert.equal((await db.q('select count(*)::int n from case_file.lines'))[0].n, n);

  // the live dry-run carries the body and the way back, and keeps nothing
  const L = fs.readFileSync(LIVE, 'utf8'); assert.match(L.trim(), /rollback;$/); assert(!/^\s*commit\s*;/mi.test(L.replace(/--[^\n]*/g, ''))); assert(L.includes(cut(mig(F), 'body', 'body')) && L.includes(cut(rollback(F), 'rollback', 'rollback')));
  db = await boot(); await db.exec(`create table if not exists auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); alter table public.admins add column if not exists email text; alter table public.patients alter column patient_code set default 'T-' || left(gen_random_uuid()::text, 8)`);
  const a0 = await all(db), rows = (await db.exec(L.replace(/request\.jwt\.claim\.sub/g, 'test.uid'))).filter(r => r.rows && r.rows.length && 'ok' in r.rows[0]).pop().rows; assert.deepEqual(rows.filter(r => r.ok !== true), []); assert(rows.length >= 14); assert.deepEqual(await all(db), a0); assert.equal((await db.q('select count(*)::int n from case_file.accounts'))[0].n, 0);
  console.log('operations-to-account-sql: ok · live dry-run rows ' + rows.length); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
