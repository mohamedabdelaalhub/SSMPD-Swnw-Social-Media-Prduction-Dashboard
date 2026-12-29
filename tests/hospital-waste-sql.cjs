// ci:fast
// 20261230210000 on PGlite: waste of a hospital. One code for each bag, never twice; the weight and its share; the room, its limit as a setting; a handover needs the official number
// and its picture, takes only what the person saw, and is never changed after; duties; the live dry-run; the way back.
const assert = require('node:assert/strict');
const { boot, outside, walls, dry, mig, rollback, FILES, pic, ZM, SONO } = require('./helpers/hospital-db.cjs');
const F = FILES.find(f => /hospital_waste/.test(f)), PREV = String(+F.slice(0, 14) - 1), no = e => e.code === '42501', WARD = 'الإقامة الداخلية', OR = 'العمليات';
(async () => {
  let db = await boot({ upTo: PREV }); const before = await outside(db), sv = async () => (await db.q('select count(*)::int n from hospital.services'))[0].n, n0 = await sv();
  await db.exec(mig(F)); assert.equal(await outside(db), before); await assert.rejects(() => db.exec(mig(F)), /من قبل/); await db.exec('rollback'); await walls(db, assert);
  for (const n of [1, 2, 4, 5, 21]) { await db.me(n); for (const b of [ZM, SONO]) await assert.rejects(() => db.rpc('hospital_waste', { p_branch: b }), no); }
  await db.exec(rollback(F)); assert.equal(await outside(db), before); assert.equal(await sv(), n0);

  db = await boot({ clock: true, open: ['waste'] }); await db.at('2026-12-26T14:00'); const act = (a, p) => db.rpc('hospital_waste_act', { p_branch: ZM, p_action: a, p }), read = () => db.rpc('hospital_waste', { p_branch: ZM });
  await db.give(21, 'waste_worker'); await db.give(22, 'waste_supervisor'); await db.me(21);
  for (const [p, re] of [[{ place: 'x' }, /القسم/], [{ place: OR, kind: 'blue' }, /نوع/], [{ place: OR, kind: 'red', bags: '0' }, /من 1 إلى 50/], [{ place: OR, kind: 'red', bags: '2', weight: '-1' }, /الوزن/], [{ place: OR, kind: 'red', bags: '1', codes: ['1', '2'] }, /أكبر من عدد/], [{ place: OR, kind: 'red', bags: '2', codes: ['ن-0500', '0500'] }, /لكل كيس كود مختلف/]]) await assert.rejects(() => act('collect', p), re);
  let b = await act('collect', { place: OR, kind: 'red', bags: '3', weight: '7.5', codes: [] }); assert.deepEqual(b.collections[0].codes, ['ن-0001', 'ن-0002', 'ن-0003'], 'three bags, three codes'); assert.equal(b.collections[0].by, 'موظف تجريبي 21');
  await db.at('2026-12-26T14:01'); b = await act('collect', { place: 'الطوارئ', kind: 'sharps', bags: '2', weight: '', codes: ['0005', ''] }); assert.deepEqual(b.collections[0].codes, ['ن-0005', 'ن-0004']); assert.equal(b.collections[0].weight, null);
  await db.at('2026-12-26T14:02'); b = await act('collect', { place: WARD, kind: 'black', bags: '1', weight: '4' }); assert.deepEqual(b.collections[0].codes, ['ن-0006'], 'a number that was scanned is not given again'); await assert.rejects(() => act('collect', { place: OR, kind: 'red', bags: '1', codes: ['ن-0002'] }), /مسجل من قبل/);
  await assert.rejects(() => db.query(`insert into hospital.waste_bags(branch_id, collection_id, code) select branch_id, collection_id, code from hospital.waste_bags limit 1`), /unique|duplicate/, 'whoever writes'); assert.deepEqual(b.today_kinds.red, { weight: 7.5, bags: 3, unweighed: 0 }); assert.equal(b.today_kinds.sharps.unweighed, 1);
  // the room
  await assert.rejects(() => act('store', {}), /كود الكيس أو/); await assert.rejects(() => act('store', { code: '9999' }), /غير مسجل/); await assert.rejects(() => act('store', { degrees: 'حار' }), /الدرجة/);
  b = await act('store', { code: '0002', all: 'false', degrees: '16' }); assert.deepEqual([b.total.bags, b.total.weight, b.temperature.degrees], [1, 2.5, 16], 'its share of the weight'); assert.equal(new Date(b.total.must_leave) - new Date(b.total.oldest), 72 * 36e5);
  await assert.rejects(() => act('store', { code: 'ن-0002' }), /من قبل/); await db.at('2026-12-26T20:00'); b = await act('store', { code: 'ن-0001', all: 'true', degrees: '-2' }); assert.deepEqual([b.total.bags, b.total.weight, b.temperature.degrees], [3, 7.5, -2]); b = await act('store', { code: '0004', all: 'true' }); assert.deepEqual([b.total.unweighed, b.room.length], [2, 2]);
  const sharps = b.collections.find(c => c.kind === 'sharps').id; await assert.rejects(() => act('weigh', { id: sharps, weight: '' }), /الوزن/); b = await act('weigh', { id: sharps, weight: '4' }); assert.equal(b.total.weight, 11.5); await assert.rejects(() => act('weigh', { id: sharps, weight: '5' }), no, 'a kept weight is the supervisor\'s'); 
  // the limit and the alert are settings, with history
  await db.me(1); assert.equal(b.settings.waste_alert_hours, null); await db.admin('setting', { key: 'waste_limit_hours', value: 48 }); assert.equal(new Date((b = await read()).total.must_leave) - new Date(b.total.oldest), 48 * 36e5); await assert.rejects(() => db.admin('setting', { key: 'waste_limit_hours', value: null }), /مطلوب/);
  // the handover
  const out = { company: 'شركة تخلص تجريبية', driver: 'سائق تجريبي 1', car: 'أ ب 000', actual: '10', receipt: '0002', picture: pic }; await db.me(21); await assert.rejects(() => act('dispose', out), no); await db.me(22);
  for (const [p, re] of [[{ company: '' }, /الشركة/], [{ driver: '' }, /السائق/], [{ car: '' }, /السيارة/], [{ actual: '' }, /الفعلي/], [{ receipt: ' ' }, /إيصال/], [{ picture: null }, /صورة الإيصال/], [{ picture: { mime: 'image/jpeg', b64: 'AAAA' } }, /الصورة/], [{ kind: 'black' }, /لا توجد نفايات/]]) await assert.rejects(() => act('dispose', { ...out, ...p }), re);
  assert.equal((await db.q('select count(*)::int n from hospital.files'))[0].n, 0, 'a refused handover keeps nothing'); const seen = (await read()).now; await db.at('2026-12-26T21:00'); await act('store', { code: '0006', all: 'true' });
  b = await act('dispose', { ...out, kind: 'red', seen }); assert.deepEqual([b.disposals[0].stored, b.disposals[0].actual, b.disposals[0].codes.length], [7.5, 10, 3]); assert.equal(b.room.length, 2); await db.at('2026-12-26T21:05'); b = await act('dispose', { ...out, receipt: '0003', actual: '3', seen }); assert.deepEqual(b.disposals[0].codes, ['ن-0005', 'ن-0004'], 'the bag that came in after stays'); assert.deepEqual(b.room.map(r => r.kind), ['black']);
  await assert.rejects(() => act('dispose', { ...out, receipt: '0003' }), /مسجل من قبل/); await assert.rejects(() => act('weigh', { id: sharps, weight: '9' }), /لا يتغير/); await assert.rejects(() => act('cancel', { id: sharps, reason: 'تجربة' }), /لا يُلغى/);
  await assert.rejects(() => act('review', { id: b.disposals[0].id, note: '' }), /المراجعة/); b = await act('review', { id: b.disposals[0].id, note: 'فرق ميزان' }); assert.equal(b.disposals[0].reviewed_by, 'موظف تجريبي 22'); await db.me(21); assert.equal((await db.rpc('hospital_file', { p_branch: ZM, p_file: b.disposals[0].file })).b64, pic.b64);
  // a wrong entry
  await db.me(22); const wrong = b.collections.find(c => c.kind === 'black').id; await assert.rejects(() => act('cancel', { id: wrong, reason: '' }), /سبب/); b = await act('cancel', { id: wrong, reason: 'قسم غير صحيح' }); assert.equal(b.total, null); await assert.rejects(() => act('collect', { place: OR, kind: 'red', bags: '1', codes: ['0006'] }), /مسجل/); await assert.rejects(() => act('store', { code: '0006' }), /غير مسجل/); await assert.rejects(() => act('x', {}), no);
  for (const n of [4, 5, 23]) { await db.me(n); await assert.rejects(read, no); } await db.me(1); await assert.rejects(() => db.rpc('hospital_waste', { p_branch: SONO }), no);
  console.log('hospital-waste-sql: ok · live dry-run rows ' + await dry(F, 'tests/hospital-waste-live-rollback.sql', assert, PREV)); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
