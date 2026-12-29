// ci:fast
// 20261229900000 on PGlite: the contracting team's target and bonus. Every step edge, cash and credit mixed, credit notes, money returned later, rates that change in the
// middle of a year, two entities (one with two branches), activation once, closing and reopening a month, who may read and write what, no entry and no payment, and the rollback.
const assert = require('node:assert/strict'), fs = require('fs');
const { boot, MIG, RB, cut, id, CLINIC, HOSPITAL, B1, B2, H1, STEPS } = require('./helpers/contracting-bonus-db.cjs');
let n = 0; const ok = (a, b, why) => { assert.deepEqual(a, b, why); n++; }, no = async (p, re, why) => { await assert.rejects(p, re, why); n++; };
const line = (p, k, x = {}) => p.lines.find(l => l.k === k && Object.keys(x).every(y => l[y] === x[y])), who = (b, name) => b.people.find(p => p.name === name);
const outside = async db => JSON.stringify([
  await db.q(`select n.nspname, p.proname, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance') and p.proname !~ '^contracting_bonus_' order by 1, 2`),
  await db.q(`select table_schema, table_name, column_name, data_type from information_schema.columns where table_schema in ('public', 'clinic_reception', 'clinic_finance') order by 1, 2, 3`)]);
const money = db => db.q(`select (select count(*) from clinic_finance.entries) e, (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from clinic_reception.journal t) j, (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from clinic_reception.allocations t) a,
  (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from clinic_finance.insurance_claim_receipts t) r, (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from clinic_reception.requests t) q`);

async function edges() {
  // one employee, target 100,000: the same collected amount as cash, then as credit
  const want = [[74.99, null], [75, 75], [89.99, 75], [90, 90], [99.99, 90], [100, 100], [150, 100], [74.999999, null], [89.999999, 75], [99.999999, 90]];
  const db = await boot(), e = await db.entity('جهة تجريبية'), T = 10000000; await db.start(CLINIC, { e1: T }); await db.give(CLINIC, e, 'e1');
  for (const [p, from] of want) for (const ch of ['cash', 'credit']) {
    const a = +(p * T / 100).toFixed(2); await db.exec('delete from clinic_reception.allocations; delete from clinic_finance.insurance_claim_receipts');
    if (ch === 'cash') await db.visit(e, a, a, '2027-01-05'); else await db.receipt(await db.claim(e, a), a, '2027-01-05');
    const m = (await db.board(CLINIC)).people[0], s = STEPS.find(x => x.from === from), rate = s ? s[ch] : 0;
    ok([m.collected, m.step && m.step.from, m.total, line(m, ch).rate], [a, from, +(a * rate / 100).toFixed(2), rate], `${p}% ${ch}`);
    if (p > 74.9 && p < 75) ok(m.percent < 75, true, 'the percent shown never rounds up to a step');
  }
  await db.close();
}
async function mixed() {
  const db = await boot(), a = await db.entity('جهة 1'), b = await db.entity('جهة 2'); await db.start(CLINIC, { e1: 100000, e2: 50000 }); await db.give(CLINIC, a, 'e1'); await db.give(CLINIC, b, 'e2');
  const before = await money(db);
  await db.visit(a, 60000, 60000, '2027-01-03'); const k = await db.claim(a, 80000); await db.receipt(k, 32000, '2027-01-08'); await db.visit(b, 20000, 20000, '2027-01-04', { ws: B2 });
  let m = await db.board(CLINIC), e1 = who(m, 'موظف تجريبي 1');
  ok([e1.cash, e1.credit, e1.percent, e1.step.from, line(e1, 'cash').value, line(e1, 'credit').value, e1.total], [60000, 32000, 92, 90, 1200, 320, 1520], 'the step comes from both, each channel at its own rate');
  ok([e1.next.from, e1.next.left], [100, 8000], 'what is left to the next step');
  ok([who(m, 'موظف تجريبي 2').cash, who(m, 'موظف تجريبي 2').total], [20000, 0], 'the second branch of the clinic counts, and 40% gives nothing');
  ok(m.open_claims, [{ entity: 'جهة 1', amount: 48000 }], 'the unpaid part of the claim is shown');
  // package money, a trial workspace, a visit without an entity, a rejected note: none counts
  await db.visit(a, 5000, 5000, '2027-01-09', { source: 'package' }); await db.visit(a, 5000, 5000, '2027-01-09', { ws: id('e', 9) }); await db.visit(null, 5000, 5000, '2027-01-09');
  const i = await db.visit(a, 9000, 9000, '2027-01-10'); await db.credit(i, 9000, '2027-01-11', null, { status: 'pending' });
  ok(who(await db.board(CLINIC), 'موظف تجريبي 1').cash, 69000, 'only real collections of an entity');
  await db.credit(i, 4000, '2027-01-12', '2027-01-13'); ok(who(await db.board(CLINIC), 'موظف تجريبي 1').cash, 65000, 'a refund in the same month lowers the month');
  await db.visit(a, 8000, 3000, '2027-01-14').then(x => db.credit(x, 5000, '2027-01-15', '2027-01-15')); ok(who(await db.board(CLINIC), 'موظف تجريبي 1').cash, 68000, 'a credit note on the unpaid part takes nothing');
  // the day ends at 04:00
  await db.visit(a, 700, 700, '2027-02-01T02:00'); await db.visit(a, 900, 900, '2027-02-01T05:00'); await db.visit(a, 100, 100, '2027-01-01T03:00');
  await db.at('2027-02-10'); ok([who(await db.board(CLINIC, '2027-01-01'), 'موظف تجريبي 1').cash, who(await db.board(CLINIC), 'موظف تجريبي 1').cash], [68700, 900], 'a month begins and ends at 04:00');
  // nobody follows it
  await db.visit(await db.entity('جهة 3'), 1234, 1234, '2027-02-05'); m = await db.board(CLINIC); ok([m.unassigned.amount, m.unassigned.entities.length], [1234, 1], 'an entity without an employee counts for nobody and is shown');
  // a duplicate record counts for the kept one
  const dup = await db.entity('جهة 1 مكررة'); await db.query('update public.contracting_entities set merged_into = $1 where id = $2', [a, dup]); await db.visit(dup, 1000, 1000, '2027-02-06'); ok(who(await db.board(CLINIC), 'موظف تجريبي 1').cash, 1900, 'a merged duplicate');
  // moved to a colleague on the 7th
  await db.give(CLINIC, a, 'e2', '2027-02-07'); await db.visit(a, 500, 500, '2027-02-08'); m = await db.board(CLINIC); ok([who(m, 'موظف تجريبي 1').cash, who(m, 'موظف تجريبي 2').cash], [1900, 500], 'the employee recorded on the day of the collection');
  ok((await money(db))[0].e, before[0].e, 'no entry'); await db.close();
}
async function costs() {
  for (const [f, s, base] of [[true, true, 60000], [true, false, 70000], [false, true, 90000], [false, false, 100000]]) {
    const db = await boot(), a = await db.entity('جهة'); await db.start(CLINIC, { e1: 100000 }, { rates: { deduct_fees: f, deduct_supplies: s } }); await db.give(CLINIC, a, 'e1');
    await db.visit(a, 200000, 100000, '2027-01-05', { fee: 60000, cost: 20000 });               // half was paid: half of the fee and of the supplies
    const p = (await db.board(CLINIC)).people[0]; ok([p.percent, line(p, 'cash').base, p.total], [100, base, base * 0.03], `fees ${f}, supplies ${s}: the target sees what was collected, the rate what is left`); await db.close();
  }
}
async function later() {
  const db = await boot(), a = await db.entity('جهة 1'); await db.start(CLINIC, { e1: 100000 }); await db.give(CLINIC, a, 'e1'); const i = await db.visit(a, 100000, 100000, '2027-01-05');
  await db.at('2027-02-10'); await db.credit(i, 10000, '2027-02-03', '2027-02-04'); await db.visit(a, 80000, 80000, '2027-02-05');
  let p = (await db.board(CLINIC)).people[0]; ok([p.collected, p.total, line(p, 'clawback').state, line(p, 'clawback').value], [80000, 800, 'open', 0], 'returned after its month: a line apart; its month is not closed yet');
  await no(db.act(CLINIC, 'close', { month: '2027-01-01', total: '2999' }), /تغيّرت الأرقام/); await db.act(CLINIC, 'close', { month: '2027-01-01', total: '3000' });
  p = (await db.board(CLINIC)).people[0]; ok([line(p, 'clawback').amount, line(p, 'clawback').value, p.total], [10000, -300, 500], 'at the rate January really gave (3%), not February\'s');
  ok((await db.board(CLINIC, '2027-01-01')).people[0].collected, 100000, 'the closed month keeps its figures');
  // more is returned than February gives: nothing below zero, the rest goes to March
  await db.credit(i, 60000, '2027-02-06', '2027-02-06'); p = (await db.board(CLINIC)).people[0]; ok([p.total, p.carry], [0, 1300], 'never below zero');
  await db.at('2027-03-05'); await db.act(CLINIC, 'close', { month: '2027-02-01', total: '0' }); await db.visit(a, 100000, 100000, '2027-03-02'); p = (await db.board(CLINIC)).people[0]; ok([line(p, 'carry').value, p.total], [-1300, 1700], 'the rest is taken next month');
  await db.close();
  for (const [rates, state] of [[{ clawback: false }, 'off'], [{ clawback_days: 20 }, 'late'], [{ clawback_days: 60 }, 'deducted']]) {
    const d = await boot(), e = await d.entity('جهة'); await d.start(CLINIC, { e1: 1000 }, { rates }); await d.give(CLINIC, e, 'e1'); const x = await d.visit(e, 1000, 1000, '2027-01-05'); await d.at('2027-02-10');
    await d.act(CLINIC, 'close', { month: '2027-01-01', total: '30' }); await d.credit(x, 1000, '2027-02-05', '2027-02-05', { kind: 'service_void' }); const l = line((await d.board(CLINIC)).people[0], 'clawback'); ok([l.state, l.value], [state, state === 'deducted' ? -30 : 0], 'the setting ' + state); await d.close();
  }
  // money of the days before the bonus began
  const d = await boot(), e = await d.entity('جهة'), x = await d.visit(e, 1000, 1000, '2026-12-05'); await d.start(CLINIC, { e1: 1000 }); await d.give(CLINIC, e, 'e1', '2026-12-01'); await d.credit(x, 1000, '2027-01-05', '2027-01-05');
  ok(line((await d.board(CLINIC)).people[0], 'clawback').state, 'before', 'no bonus was given on it, so nothing is taken'); await d.close();
}
async function years() {
  const db = await boot(), a = await db.entity('جهة'); await db.start(CLINIC, { e1: 1000 }); await db.give(CLINIC, a, 'e1');
  for (const m of ['01', '02', '03', '04', '05', '06', '07']) await db.visit(a, 1000, 1000, `2027-${m}-05`);
  await db.at('2027-06-20'); await db.act(CLINIC, 'rates_save', { starts_on: '2027-06-01', steps: [{ from: 80, cash: 4, credit: 4 }], deduct_fees: false, deduct_supplies: false, activation_min: 1, activation_max: 1, activation_after: 1 });
  const s = async () => (await db.rpc('contracting_bonus_setup', { p_org: CLINIC })), v = (await s()).versions; ok(v.map(x => x.status), ['pending', 'approved'], 'proposed, the old one still rules'); ok((await db.board(CLINIC)).people[0].total, 30, 'not before the approval');
  await db.act(CLINIC, 'rates_decide', { id: v[0].id, ok: true });
  ok([(await db.board(CLINIC, '2027-05-01')).people[0].total, (await db.board(CLINIC, '2027-06-01')).people[0].total], [30, 40], 'May keeps its rates, June has the new ones'); ok((await s()).versions.length, 2, 'the history stays');
  // a new target from June only
  await db.act(CLINIC, 'target', { admin_id: db.admin('e1'), month: '2027-06-01', amount: '2,000' }); ok([(await db.board(CLINIC, '2027-05-01')).people[0].target, (await db.board(CLINIC)).people[0].target], [1000, 2000], 'the target too');
  for (const [m, t] of [['01', 30], ['02', 30]]) await db.act(CLINIC, 'close', { month: `2027-${m}-01`, total: String(t) });
  await no(db.act(CLINIC, 'rates_save', { starts_on: '2027-02-01', steps: STEPS, activation_min: 1, activation_max: 1, activation_after: 1 }), /مُغلق/, 'not inside a closed month');
  await no(db.act(CLINIC, 'target', { admin_id: db.admin('e1'), month: '2027-01-01', amount: '5' }), /مُغلق/); await no(db.give(CLINIC, a, 'e1', '2027-02-28'), /مُغلق/);
  const b = await db.board(CLINIC, '2026-12-01'); ok([b.before_start, b.people], [true, undefined], 'before the first month: nothing'); await no(db.act(CLINIC, 'close', { month: '2026-12-01', total: '0' }), /قبل بداية/);
  ok((await db.board(CLINIC, '2030-01-01')).month, '2027-06-01', 'no month to come'); await db.close();
}
async function entities() {
  const db = await boot(), a = await db.entity('جهة العيادات'), h = await db.entity('جهة المستشفى', H1); await db.start(CLINIC, { e1: 1000 }); await db.start(HOSPITAL, { h1: 1000 }, { rates: { steps: [{ from: 50, cash: 5, credit: 5 }] } });
  await db.give(CLINIC, a, 'e1'); await db.give(HOSPITAL, h, 'h1');
  await db.visit(a, 1000, 1000, '2027-01-05', { ws: B2 }); await db.visit(h, 600, 600, '2027-01-05', { ws: H1 });
  await db.visit(a, 7777, 7777, '2027-01-06', { ws: H1 }); await db.receipt(await db.claim(h, 8888, B1), 8888, '2027-01-06');     // the same payer in the other entity
  const c = await db.board(CLINIC), z = await db.board(HOSPITAL);
  ok([c.people.length, c.people[0].collected, c.people[0].total, c.unassigned.amount], [1, 1000, 30, 8888], 'the clinic: its own money, people and rates'); ok([z.people.length, z.people[0].collected, z.people[0].total, z.unassigned.amount], [1, 600, 30, 7777], 'the hospital: its own');
  await no(db.act(HOSPITAL, 'member', { admin_id: db.admin('e1') }), /نفس الكيان/); await no(db.act(CLINIC, 'member', { admin_id: db.admin('h1') }), /نفس الكيان/); await no(db.act(CLINIC, 'member', { admin_id: db.admin('nurse') }), /نفس الكيان/);
  await no(db.give(CLINIC, h, 'e1'), /ضمن هذا الكيان/); await no(db.give(CLINIC, a, 'h1'), /ضمن الفريق/);
  // a third entity and a new branch: rows only
  const N = id('c', 9), NB = id('b', 9); await db.query(`insert into public.org_entities values ($1, 'كيان ثالث', 'hospital', 9)`, [N]); await db.query('insert into contracting_bonus.settings(org_id) values ($1)', [N]); await db.query(`insert into public.inventory_branches values ($1, 'جديد')`, [NB]);
  await db.query('insert into public.branch_settings values ($1, $2)', [NB, CLINIC]); await db.query(`insert into clinic_reception.workspaces values ($1, 'live', $1)`, [NB]); await db.visit(a, 200, 200, '2027-01-07', { ws: NB }); ok((await db.board(CLINIC)).people[0].collected, 1200, 'a new branch of the clinic counts by its row');
  // one entity at a time: the one of the branch he works in. The other is refused in every call, read or write; «all branches» names none and saves nothing
  db.follow = false; const OTHER = /ليس كيان الفرع الذي تعمل عليه الآن/, st = async b => { await db.pick('owner', b); return (await db.rpc('contracting_bonus_state')).map(x => x.id || x); };
  ok([await st(B1), await st(NB), await st(H1), await st(null)], [[CLINIC], [CLINIC], [HOSPITAL], [{ pick: true }]], 'the state follows the branch');
  for (const [b, o] of [[B1, HOSPITAL], [H1, CLINIC], [null, CLINIC]]) { await db.pick('owner', b); await no(db.board(o), OTHER); await no(db.rpc('contracting_bonus_setup', { p_org: o }), OTHER); await no(db.act(o, 'switch', { on: false }), OTHER); await no(db.act(o, 'rates_save', { starts_on: '2027-03-01' }), OTHER); }
  await db.query('insert into public.admin_branches values ($1, $2)', [db.admin('e1'), H1]); await db.as('e1'); await db.pick('e1', H1); ok(await db.rpc('contracting_bonus_state'), [], 'a member sees nothing of it from another branch'); await no(db.my(CLINIC), OTHER); await db.pick('e1', null); ok(await db.rpc('contracting_bonus_state'), [{ pick: true }]); await db.pick('e1', B1); ok((await db.my(CLINIC)).me.collected, 1200); await db.as('owner'); db.follow = true;
  await db.at('2027-02-03'); await db.act(CLINIC, 'close', { month: '2027-01-01', total: '36' }); ok((await db.board(HOSPITAL, '2027-01-01')).closed_at, undefined, 'closing one leaves the other open'); await db.close();
}
async function rights() {
  const db = await boot(), a = await db.entity('جهة 1'), state = async w => { await db.as(w); return (await db.rpc('contracting_bonus_state')).map(x => [x.id === CLINIC ? 'c' : 'h', x.role]); };
  await db.start(CLINIC, { e1: 1000, e2: 1000 }, { on: false }); await db.give(CLINIC, a, 'e1');
  ok([await state('owner'), await state('gm'), await state('e1'), await state('nurse'), await state(null)], [[['c', 'manager']], [], [], [], []], 'OFF: super admins only, for the entity of the branch'); await db.as('e1'); await no(db.my(CLINIC), /لست ضمن/);
  await db.as('owner'); await no(db.act(HOSPITAL, 'switch', { on: true }), /اعتمد نسب/); await db.act(CLINIC, 'switch', { on: true });
  ok([await state('gm'), await state('gmH'), await state('e1'), await state('e3'), await state('h1'), await state('nurse')], [[['c', 'manager']], [], [['c', 'member']], [], [], []], 'ON: the managers of this entity and its team');
  await db.visit(a, 1000, 1000, '2027-01-05'); await db.as('e1'); const m = await db.my(CLINIC); ok([m.me.name, m.me.total, JSON.stringify(m).includes('موظف تجريبي 2')], ['موظف تجريبي 1', 30, false], 'the employee sees only his own');
  for (const w of ['e1', 'nurse', 'gmH', null]) { await db.as(w); await no(db.board(CLINIC), /لمدير الكيان/); await no(db.rpc('contracting_bonus_setup', { p_org: CLINIC }), /لمدير الكيان/); await no(db.act(CLINIC, 'target', { admin_id: db.admin('e1'), month: '2027-01-01', amount: '1' }), /لمدير الكيان/); }
  await db.as('e2'); ok((await db.my(CLINIC)).me.collected, 0); await db.as('gm'); await no(db.my(CLINIC), /لست ضمن/);
  // a manager proposes, the owner approves
  await db.act(CLINIC, 'target', { admin_id: db.admin('e1'), month: '2027-01-01', amount: '500' }); ok((await db.board(CLINIC)).people[0].target, 1000, 'a proposed target changes nothing');
  let s = await db.rpc('contracting_bonus_setup', { p_org: CLINIC }); const t = s.members[0].pending; ok(t.amount, 500); await no(db.act(CLINIC, 'target_decide', { id: t.id, ok: true }), /للمالك فقط/); await no(db.act(CLINIC, 'switch', { on: false }), /للمالك فقط/);
  await db.act(CLINIC, 'rates_save', { starts_on: '2027-02-01', steps: [{ from: 1, cash: 20, credit: 20 }], activation_min: 1, activation_max: 1, activation_after: 1 }); s = await db.rpc('contracting_bonus_setup', { p_org: CLINIC }); await no(db.act(CLINIC, 'rates_decide', { id: s.versions[0].id, ok: true }), /للمالك فقط/);
  await db.as('director'); await no(db.act(CLINIC, 'rates_decide', { id: s.versions[0].id, ok: true }), /للمالك فقط/, 'a super admin who is not the approver');
  await db.as('owner'); await no(db.act(CLINIC, 'rates_decide', { id: s.versions[0].id }), /سبب الرفض/); await db.act(CLINIC, 'rates_decide', { id: s.versions[0].id, reason: 'سبب تجريبي' }); await db.act(CLINIC, 'target_decide', { id: t.id, ok: true }); ok((await db.board(CLINIC)).people[0].target, 500);
  for (const [p, re] of [[{ steps: [] }, /شريحة/], [{ steps: [{ from: 90, cash: 1, credit: 1 }, { from: 75, cash: 2, credit: 2 }] }, /رتّب/], [{ steps: [{ from: 75, cash: 25, credit: 1 }] }, /أعلى من المسموح/], [{ steps: [{ from: 75, cash: '-1', credit: 1 }] }, /رقمًا صحيحًا/], [{ steps: STEPS, activation_min: 5, activation_max: 4 }, /أقل من/], [{ steps: STEPS, clawback_days: '2.5' }, /بالأيام/]])
    await no(db.act(CLINIC, 'rates_save', { starts_on: '2027-02-01', activation_min: 1, activation_max: 2, activation_after: 1, ...p }), re);
  await no(db.act(CLINIC, 'pay', {}), /غير معروف/, 'there is no action that approves or pays'); await no(db.act(CLINIC, 'member', { admin_id: db.admin('e1'), on: false }), /زميل/);
  // no direct way to the tables or the inner functions
  await db.exec('set role authenticated'); for (const q of ['select * from contracting_bonus.closes', 'select contracting_bonus.calc(null, null)', 'update contracting_bonus.settings set enabled = true']) await no(db.query(q), /permission denied/); await db.exec('reset role');
  ok((await db.q(`select count(*)::int c from pg_class c join pg_namespace x on x.oid = c.relnamespace where x.nspname = 'contracting_bonus' and c.relkind = 'r' and (not c.relrowsecurity or not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall'))`))[0].c, 0, 'every table has row security and the write wall');
  ok((await db.q(`select count(*)::int c from pg_proc p where p.proname ~ '^contracting_bonus_' and has_function_privilege('anon', p.oid, 'execute')`))[0].c, 0); await db.close();
}
async function closing() {
  const db = await boot(), a = await db.entity('جهة قديمة'), b = await db.entity('جهة جديدة'); await db.contract(a, '2025-01-01'); const renew = await db.contract(a, '2027-01-02'), k = await db.contract(b, '2027-01-03'), neg = await db.contract(await db.entity('تفاوض'), '2027-01-03', 'negotiating');
  await db.start(CLINIC, { e1: 100000, e2: 1000, e3: 0 }); await db.give(CLINIC, a, 'e2'); await db.give(CLINIC, b, 'e1'); await db.visit(b, 9999.99, 9999.99, '2027-01-05'); let m = await db.board(CLINIC);
  ok(m.activations.map(x => [x.contract_id, x.reached, x.collected]), [[k, false, 9999.99]], 'a renewal and a contract under negotiation are not new contracts; one piaster short is not reached');
  await db.visit(b, 0.01, 0.01, '2027-01-06'); m = await db.board(CLINIC); let e = who(m, 'موظف تجريبي 1'); ok([m.activations[0].reached, line(e, 'activation').value, e.total], [true, 300, 300], 'reached: the smaller amount, also under the first step'); ok([renew, neg].length, 2);
  await no(db.act(CLINIC, 'activation_amount', { contract_id: k, amount: '500' }), /محددة في الإعداد/); await no(db.act(CLINIC, 'close', { month: '2027-01-01', total: '300' }), /بعد نهايته/); await db.at('2027-02-02');
  const before = await money(db); await db.as('gm'); await db.act(CLINIC, 'close', { month: '2027-01-01', total: '300' }); m = await db.board(CLINIC, '2027-01-01');
  ok([m.people.map(p => [p.name, p.status, p.total]), !!m.closed_at], [[['موظف تجريبي 1', 'waiting', 300], ['موظف تجريبي 2', 'waiting', 0]], true], 'closed: waiting for approval, those with a target only'); ok(await money(db), before, 'no entry, no payment, no change in any money table');
  await no(db.act(CLINIC, 'close', { month: '2027-01-01', total: '300' }), /ينتظر الاعتماد/); ok(line(who(await db.board(CLINIC), 'موظف تجريبي 1'), 'activation'), undefined, 'rewarded once');
  await db.visit(b, 5000, 5000, '2027-01-20'); ok(who(await db.board(CLINIC, '2027-01-01'), 'موظف تجريبي 1').collected, 10000, 'a late record does not change a closed month'); await db.as('e1'); ok((await db.my(CLINIC, '2027-01-01')).me.status, 'waiting');
  await db.as('gm'); await no(db.act(CLINIC, 'reopen', { month: '2027-01-01' }), /سبب/); await db.act(CLINIC, 'reopen', { month: '2027-01-01', reason: 'سبب تجريبي' }); m = await db.board(CLINIC, '2027-01-01'); ok([m.closed_at, who(m, 'موظف تجريبي 1').collected, line(who(m, 'موظف تجريبي 1'), 'activation').value], [undefined, 15000, 300], 'reopened: counted again, the reward is free again');
  await db.act(CLINIC, 'close', { month: '2027-01-01', total: '300' }); ok((await db.q('select status, count(*)::int c from contracting_bonus.closes group by 1 order by 1')), [{ status: 'reopened', c: 2 }, { status: 'waiting', c: 2 }], 'the first closing stays in the record');
  await db.at('2027-04-02'); await no(db.act(CLINIC, 'close', { month: '2027-03-01', total: '0' }), /السابق أولًا/); await db.close();
  // the manager chooses the amount
  const d = await boot(), x = await d.entity('جهة'), c = await d.contract(x, '2027-01-03'); await d.start(CLINIC, { e1: 100000 }, { rates: { activation_rule: 'manager' } }); await d.give(CLINIC, x, 'e1'); await d.visit(x, 10000, 10000, '2027-01-05');
  ok((await d.board(CLINIC)).people[0].total, 300); await no(d.act(CLINIC, 'activation_amount', { contract_id: c, amount: '901' }), /من 300/); await d.act(CLINIC, 'activation_amount', { contract_id: c, amount: '750' }); ok((await d.board(CLINIC)).people[0].total, 750, 'inside the limits'); await d.close();
}
async function files() {
  const db = await boot({ migrate: false }), a = await outside(db); await db.exec(db.sql); ok(await outside(db), a, 'nothing outside the new schema changed'); ok((await db.q('select count(*)::int n from contracting_bonus.settings where enabled'))[0].n, 0, 'OFF after the file'); ok((await db.q('select (select count(*) from contracting_bonus.steps)::int s, (select count(*) from contracting_bonus.settings)::int o'))[0], { s: 0, o: 2 }, 'no rate is written; two entities');
  await assert.rejects(db.exec(db.sql), /تم تطبيق/); await db.exec('rollback'); await db.start(CLINIC, { e1: 1000 }); await db.at('2027-02-02'); await db.act(CLINIC, 'close', { month: '2027-01-01', total: '0' }); await assert.rejects(db.exec(RB), /شهور مُغلقة/); await db.exec('rollback');
  await db.act(CLINIC, 'reopen', { month: '2027-01-01', reason: 'سبب' + ' تجريبي' }); await db.exec(RB); ok([await outside(db), (await db.q(`select to_regnamespace('contracting_bonus') s, (select count(*)::int from pg_proc where proname ~ '^contracting_bonus_') f`))[0]], [a, { s: null, f: 0 }], 'the rollback is exact'); await db.exec(db.sql); await db.close();
  const live = 'tests/contracting-bonus-live-rollback.sql'; if (fs.existsSync(live)) { const t = fs.readFileSync(live, 'utf8'); ok([t.includes(cut(MIG, 'body', 'body')), t.includes(cut(RB, 'rollback', 'rollback')), /rollback;\s*$/.test(t), /^\s*commit/im.test(t)], [true, true, true, false], 'the live dry-run holds the same body and rollback, and keeps nothing'); }
  ok(/insert into (clinic_|public\.(?!branch))|update (clinic_|public\.)|delete from (clinic_|public\.)/i.test(MIG.replace(/--[^\n]*/g, '')), false, 'the file writes to its own schema only');
}
// the live dry-run itself, on the same stand-ins: with the entity level applied, and without it
async function live() {
  for (const has of [true, false]) {
    const db = await boot({ migrate: false }), a = await db.entity('جهة'); await db.exec(`create table auth.users(id uuid, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); alter table public.admins add column email text; create schema clinic_people;
      create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;`);
    const d = new Date(), day = x => new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() - 1, x)).toISOString().slice(0, 10); await db.visit(a, 7331.37, 7331.37, day(9)); await db.receipt(await db.claim(a, 900), 450.5, day(12));
    if (!has) await db.exec(`drop function public.entity_of(uuid); drop table public.org_entities`);
    const out = await db.exec(fs.readFileSync('tests/contracting-bonus-live-rollback.sql', 'utf8')), rows = out.filter(r => r.fields.some(f => f.name === 'what')).pop().rows; ok(rows.filter(r => /FAIL/.test(r.result)), [], 'live dry-run, entity level ' + has); ok(rows.filter(r => r.result === 'PASS').length >= 24, true, rows.length + ' rows'); if (process.env.SHOW) console.table(rows); await db.close();
  }
}
(async () => { const all = { live, edges, mixed, costs, later, years, entities, rights, closing, files }, pick = process.env.PART ? process.env.PART.split(',') : Object.keys(all); for (const k of pick) await all[k](); console.log(`contracting-bonus-sql: ok (${n} checks: ${pick.join(', ')})`); })().catch(e => { console.error(e); process.exit(1); });
