// ci:fast
// 20261230240000 on PGlite: the one summary. It stands on the base alone; a service that is missing or off has no card, one that fails says so and the others stay; the figures are the
// services' own; who sees it, who sees the mortuary; it writes nothing; the live dry-run; the way back.
const assert = require('node:assert/strict');
const { boot, outside, walls, dry, mig, rollback, FILES, pic, ZM, SONO, id } = require('./helpers/hospital-db.cjs'), { patients } = require('./helpers/hospital-ops-page.cjs');
const F = FILES.find(f => /hospital_summary/.test(f)), PREV = String(+F.slice(0, 14) - 1), BASE = FILES[0].slice(0, 14), no = e => e.code === '42501';
const has = re => FILES.some(f => re.test(f)), OTHERS = has(/security/) && has(/housekeeping/) && has(/laundry/) && has(/mortuary/);
(async () => {
  // on the base alone: every other service missing
  let db = await boot({ upTo: BASE }); const before = await outside(db);
  await db.exec(mig(F)); assert.equal(await outside(db), before); await assert.rejects(() => db.exec(mig(F)), /من قبل/); await db.exec('rollback'); await walls(db, assert);
  for (const n of [1, 2, 21]) { await db.me(n); await assert.rejects(() => db.rpc('hospital_summary', { p_branch: ZM }), no); }
  await db.exec(`update hospital.branches set support_on = true`); await db.me(1); await db.admin('service', { service: 'summary', on: true }); assert.deepEqual((await db.rpc('hospital_summary', { p_branch: ZM })).cards, []);
  for (const s of ['security', 'housekeeping', 'laundry', 'kitchen', 'produce', 'supplies', 'waste', 'mortuary', 'x']) assert.equal((await db.q(`select hospital.summary_card('${ZM}', '${s}') c`))[0].c, null, s + ' is not here: no card');
  await db.exec(`insert into hospital.services values ('waste', 'النفايات', 95); insert into hospital.branch_services(branch_id, service, is_on) values ('${ZM}', 'waste', true)`); assert.deepEqual((await db.rpc('hospital_summary', { p_branch: ZM })).cards, [], 'in the catalogue but without its tables');
  await db.exec(`delete from hospital.branch_services where service = 'waste'; delete from hospital.services where code = 'waste'`); await db.exec(rollback(F)); assert.equal(await outside(db), before);

  // with the services
  const open = ['summary', 'waste', 'kitchen', 'produce', 'supplies'].concat(OTHERS ? ['security', 'housekeeping', 'laundry', 'mortuary'] : []); db = await boot({ clock: true, open }); await patients(db); await db.at('2026-12-29T10:00'); await db.me(1);
  const act = (s, a, p) => db.rpc(`hospital_${s}_act`, { p_branch: ZM, p_action: a, p }), sum = () => db.rpc('hospital_summary', { p_branch: ZM }), card = (b, s) => b.cards.find(c => c.service === s); let b = await sum(); assert.equal(b.cards.length, open.length - 1); assert(b.cards.every(c => !c.data.failed), JSON.stringify(b.cards));
  assert.deepEqual([card(b, 'waste').data.weight, card(b, 'waste').data.receipt, card(b, 'kitchen').data.times, card(b, 'produce').data.set, card(b, 'supplies').data.low], [0, null, false, false, 0]);
  // waste
  let w = await act('waste', 'collect', { place: 'العمليات', kind: 'red', bags: '2', weight: '6' }); await act('waste', 'store', { code: w.collections[0].codes[0], all: 'true' }); await act('waste', 'dispose', { company: 'شركة تجريبية', driver: 'سائق تجريبي', car: 'أ ب 1', actual: '6', receipt: '0002', picture: pic }); w = await act('waste', 'collect', { place: 'العمليات', kind: 'red', bags: '1', weight: '4' }); await act('waste', 'store', { code: w.collections.find(c => c.weight === 4).codes[0], all: 'true' });
  // supplies, kitchen
  let s = await act('supplies', 'item', { name: 'كلور', unit: 'عبوة', minimum: '5' }); await act('supplies', 'receive', { item: s.items[0].id, qty: '2', supplier: 'مورد تجريبي' }); await db.admin('setting', { key: 'kitchen_meal_times', value: ['06:00', '13:00', '19:00'] }); await db.admin('setting', { key: 'kitchen_late_minutes', value: 30 }); await act('kitchen', 'sheet', { meal: 'breakfast', doctors: '2' }); await act('kitchen', 'safety', { kg: '3', reason: 'leftover' });
  b = await sum(); assert.deepEqual([card(b, 'waste').data.weight, card(b, 'waste').data.receipt, card(b, 'supplies').data.low, card(b, 'supplies').data.first.left, card(b, 'kitchen').data.late, card(b, 'kitchen').data.waste], [4, '0002', 1, 2, 7, 3]); assert.equal(new Date(card(b, 'waste').data.must_leave) - new Date(b.now), 72 * 36e5);
  // produce: made by one, approved by another
  await db.admin('setting', { key: 'produce_alert_percent', value: 20 }); await act('produce', 'start', {}); await act('produce', 'line', { name: 'طماطم', unit: 'kg', qty: '5' }); await act('produce', 'send', {}); await db.me(7); let p = await act('produce', 'decide', { ok: true }); await act('produce', 'check', { id: p.receiving.lines[0].id, supplier: 'مورد تجريبي', invoice: '1', actual: '5', price: '13', quality: 'fresh' }); await act('produce', 'reference', { item: String(p.items[0].id), price: '10' }); await db.me(1); b = await sum(); assert.deepEqual(card(b, 'produce').data, { high: 1, set: true, top: { name: 'طماطم', over: 30 } });
  if (OTHERS) {
    const adm = id(1); await db.exec(`insert into hospital.incidents(branch_id, kind, place, severity, action, made_by, made_at) values ('${ZM}', 'loss', 'مدخل تجريبي', 'high', 'تمت المتابعة', '${adm}', public.tnow()), ('${ZM}', 'fight', 'مدخل تجريبي', 'low', 'تمت المتابعة', '${adm}', public.tnow());
      insert into hospital.mortuary_cases(branch_id, code, name, source, died_at, in_at, made_by, made_at) values ('${ZM}', 'م-0001', 'حالة تجريبية', 'inner', public.tnow() - interval '21 hours', public.tnow() - interval '20 hours', '${adm}', public.tnow())`);
    const bd = await db.board(), y = bd.units[0].beds[0]; await db.act('move', { stay_id: y.stay.id, bed_id: bd.units[0].beds[5].id, reason: 'تجربة' }); b = await sum(); assert.deepEqual([card(b, 'security').data, card(b, 'housekeeping').data.rooms - card(b, 'housekeeping').data.ready, card(b, 'housekeeping').data.deep, card(b, 'mortuary').data.inside, card(b, 'laundry').data], [{ open: 2, critical: 1 }, 1, 1, 1, { condemned: 0, shortage: 0 }]);
  }
  // who: the duty; the mortuary only with a duty there; «open» only where the person works
  await db.me(21); await assert.rejects(sum, no); await db.give(21, 'operations_manager', 'waste_worker'); b = await sum(); assert.equal(!!card(b, 'mortuary'), false); assert.deepEqual(b.cards.filter(c => c.open).map(c => c.service), ['waste']); await db.me(1); await db.admin('service', { service: 'waste', on: false }); await db.me(21); assert.equal(card(await sum(), 'waste'), undefined, 'switched off: no card');
  // one that fails
  await db.exec(`drop function hospital.produce_prices(uuid) cascade; create function hospital.produce_prices(uuid) returns table(name text, over int, alert boolean) language plpgsql as $$ begin raise exception 'broken'; end $$`); b = await sum(); assert.deepEqual(card(b, 'produce').data, { failed: true }); assert.equal(card(b, 'supplies').data.low, 1, 'the others stay');
  for (const n of [4, 5, 26]) { await db.me(n); await assert.rejects(sum, no); } await db.me(1); await assert.rejects(() => db.rpc('hospital_summary', { p_branch: SONO }), no);
  console.log('hospital-summary-sql: ok · live dry-run rows ' + await dry(F, 'tests/hospital-summary-live-rollback.sql', assert, PREV)); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
