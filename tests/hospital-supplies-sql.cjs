// ci:fast
// 20261230200000 on PGlite: cleaning supplies of a hospital. Off for everyone; duties; no price for whoever has no accounts duty; what is left (store + lines that wait);
// a room's items become lines that wait for the bill, nothing is posted and no stock movement is written; the other branch never crosses; the live dry-run; the way back.
const assert = require('node:assert/strict');
const { boot, outside, walls, dry, mig, rollback, FILES, pic, ZM, SONO, id, patient } = require('./helpers/hospital-db.cjs');
const F = FILES.find(f => /cleaning_supplies/.test(f)), PREV = String(+F.slice(0, 14) - 1), no = e => e.code === '42501';
const STORE = '00000000-0000-4000-d000-000000000001', OTHER = '00000000-0000-4000-d000-000000000002', ITEM = '00000000-0000-4000-d000-000000000011';
(async () => {
  let db = await boot({ upTo: PREV }); const before = await outside(db);
  await db.exec(mig(F)); assert.equal(await outside(db), before, 'nothing outside changed'); await assert.rejects(() => db.exec(mig(F)), /من قبل/); await db.exec('rollback');
  assert((await walls(db, assert)).includes('hospital_supplies_act'));
  for (const n of [1, 2, 4, 5, 21]) { await db.me(n); for (const b of [ZM, SONO]) { await assert.rejects(() => db.rpc('hospital_supplies', { p_branch: b }), no); await assert.rejects(() => db.rpc('hospital_supplies_act', { p_branch: b, p_action: 'item', p: {} }), no); } }
  await db.exec(rollback(F)); assert.equal(await outside(db), before); assert.equal((await db.q('select count(*)::int n from hospital.services'))[0].n, (await db.q(`select count(*)::int n from hospital.services where code <> 'supplies'`))[0].n);

  db = await boot({ clock: true, open: ['supplies'] }); await db.at('2026-12-29T08:00');
  await db.exec(`insert into public.inventory_locations values ('${STORE}', '${ZM}', 'مخزن النظافة', 'substore'), ('${OTHER}', '${SONO}', 'مخزن سونو', 'substore'); insert into public.inventory_items(id, name) values ('${ITEM}', 'كلور');
    insert into public.inventory_movements(item_id, location_id, quantity_delta) values ('${ITEM}', '${STORE}', 20), ('${ITEM}', '${OTHER}', 500)`);
  // three patients on beds, and a room name for the first
  await db.as('owner'); const board = await db.board(), ward = board.units[0].beds;
  for (const [i, h] of [[0, 1], [1, 2], [2, 4]]) await db.act('day_case', { doctor: 'د. تجريبي 1', source: 'direct', payer: 'cash', bed_id: ward[i].id, patient_id: patient(h), procedure: 'إجراء تجريبي', arrive: '2026-12-29T08:00', leave: '2026-12-29T17:00', order_reviewed: true });
  await db.exec(`insert into inpatient.rooms(branch_id, unit_id, name) select branch_id, id, 'غرفة 101' from inpatient.units where code = 'ward'; update inpatient.beds set room_id = (select id from inpatient.rooms) where id = ${ward[0].id}`);
  const act = (a, p) => db.rpc('hospital_supplies_act', { p_branch: ZM, p_action: a, p }), read = p => db.rpc('hospital_supplies', { p_branch: ZM, p: p || {} }), it = (b, n) => b.items.find(x => x.name === n);
  await db.give(21, 'supplies_keeper'); await db.give(22, 'supplies_supervisor'); await db.give(23, 'room_worker'); await db.give(24, 'hotel_accounts');
  // items: the supervisor only
  await db.me(21); await assert.rejects(() => act('item', { name: 'كلور', unit: 'عبوة' }), no); await db.me(22);
  await assert.rejects(() => act('item', { name: 'ك', unit: 'عبوة' }), /اسم الصنف/); await assert.rejects(() => act('store', { store: OTHER }), /مخازن المستشفى/, 'a store of the clinics is refused'); await act('store', { store: STORE });
  await assert.rejects(() => act('item', { name: 'كلور', unit: 'عبوة', stock_item: '00000000-0000-4000-d000-000000000099' }), /غير موجود/);
  let b = await act('item', { name: 'كلور', unit: 'عبوة', minimum: '5', stock_item: ITEM }); assert.equal(it(b, 'كلور').left, 20, 'the balance of its own store only'); assert.deepEqual(b.stores.map(s => s.name), ['مخزن النظافة']); assert.deepEqual(b.stock_items.map(s => s.name), ['كلور']);
  await act('item', { name: 'مطهر تجريبي', unit: 'عبوة', needs_certificate: 'true', needs_batch: 'true' }); await act('item', { name: 'صابون', unit: 'قطعة', for_room: 'true' }); b = await act('item', { name: 'شامبو', unit: 'عبوة', for_room: 'true' }); await assert.rejects(() => act('item', { name: 'كلور', unit: 'x' }), /بنفس الاسم/);
  const C = it(b, 'كلور').id, D = it(b, 'مطهر تجريبي').id, S = it(b, 'صابون').id, H = it(b, 'شامبو').id; assert.equal(it(b, 'صابون').minimum, null, 'no minimum = no guess'); assert.equal(it(b, 'صابون').low, false);
  // receiving
  await db.me(21); await assert.rejects(() => act('receive', { item: D, qty: '10', supplier: 'مورد تجريبي 1' }), /التشغيلة/); await assert.rejects(() => act('receive', { item: D, qty: '10', supplier: 'مورد تجريبي 1', batch: 'ت-002' }), /الصلاحية/);
  await assert.rejects(() => act('receive', { item: D, qty: '10', supplier: 'مورد تجريبي 1', batch: 'ت-002', expiry: '2026-11' }), /انتهت/); await assert.rejects(() => act('receive', { item: D, qty: '0', supplier: 'مورد تجريبي 1' }), /الكمية/);
  b = await act('receive', { item: D, qty: '10', supplier: 'مورد تجريبي 1', batch: 'ت-002', expiry: '2027-01' }); assert.equal(it(b, 'مطهر تجريبي').certificate, null); assert.equal(b.receipts[0].expiry, '2027-01-31'); assert.equal(it(b, 'مطهر تجريبي').soon, false, 'no day count = only what expired');
  await db.me(1); await db.admin('setting', { key: 'supplies_expiry_days', value: 60 }); await db.me(21); assert.equal(it(await read(), 'مطهر تجريبي').soon, true);
  await assert.rejects(() => act('certificate', { item: D }), /الصورة/); b = await act('certificate', { item: D, certificate: pic }); const cert = it(b, 'مطهر تجريبي').certificate; assert(cert); assert.equal((await db.rpc('hospital_file', { p_branch: ZM, p_file: cert })).b64, pic.b64);
  for (const x of [S, H]) await act('receive', { item: x, qty: '10', supplier: 'مورد تجريبي 2' });
  // issue: never more than what is left, the reorder alert at the minimum, one open request, closed by the next receipt
  await assert.rejects(() => act('issue', { place: 'مكان غير موجود', item: C, qty: '1', worker: 'عامل تجريبي 1' }), /القسم/); await assert.rejects(() => act('issue', { place: 'الإقامة الداخلية', item: C, qty: '21', worker: 'عامل تجريبي 1' }), /المتبقي: 20/);
  b = await act('issue', { place: 'الإقامة الداخلية', item: C, qty: '14', worker: 'عامل تجريبي 1' }); assert.deepEqual([it(b, 'كلور').left, it(b, 'كلور').low], [6, false]); b = await act('issue', { place: 'العمليات', item: C, qty: '1', worker: 'عامل تجريبي 2' }); assert.equal(it(b, 'كلور').low, true);
  b = await act('request', { item: C, qty: '30' }); assert.equal(it(b, 'كلور').request, 30); await assert.rejects(() => act('request', { item: C, qty: '30' }), /مفتوح/); b = await act('receive', { item: C, qty: '30', supplier: 'مورد تجريبي 1' }); assert.deepEqual([it(b, 'كلور').left, it(b, 'كلور').request], [35, null]);
  // the stores: read only. A line counts here until it is entered there, once
  assert.equal((await db.q('select count(*)::int n from public.inventory_movements'))[0].n, 2, 'no stock movement is written'); await db.me(21); b = await read(); const w = b.waiting.find(m => m.name === 'كلور' && m.kind === 'receipt');
  await assert.rejects(() => act('stored', { id: b.waiting.find(m => m.name === 'صابون').id }), /اربط/); await db.exec(`insert into public.inventory_movements(item_id, location_id, quantity_delta) values ('${ITEM}', '${STORE}', 30)`); b = await act('stored', { id: w.id }); assert.equal(it(b, 'كلور').left, 35); await assert.rejects(() => act('stored', { id: w.id }), /من قبل/);
  await db.me(22); await assert.rejects(() => act('store', { store: OTHER }), /مخازن المستشفى/);
  // rooms: the worker sees no price, whatever is asked
  await db.me(23); b = await read(); assert.deepEqual(b.can, { receive: false, issue: false, stock: false, room: true, accounts: false, setup: false, fix: false }); assert(!('charges' in b) && !('waiting' in b)); assert(b.items.every(x => !('price' in x) && !('payer' in x)));
  assert.deepEqual(b.stays.map(s => [s.place, s.patient]), [['غرفة 101', 'مريض تجريبي 1'], ['الإقامة الداخلية · سرير 2', 'مريض تجريبي 2'], ['الإقامة الداخلية · سرير 3', 'مريض تجريبي 4']]);
  const stay = b.stays[0].id; await assert.rejects(() => act('room', { stay, worker: 'عامل تجريبي 1', lines: [] }), /صنفًا/); await assert.rejects(() => act('room', { stay, worker: 'عامل تجريبي 1', lines: [{ item: C, qty: '1' }] }), /مستلزمات الغرف/); await assert.rejects(() => act('room', { stay: id(9), worker: 'عامل تجريبي 1', lines: [{ item: S, qty: '1' }] }), /الغرفة/); await assert.rejects(() => act('issue', {}), no); await assert.rejects(() => act('payer', { items: [] }), no);
  await assert.rejects(() => act('room', { stay, worker: 'عامل تجريبي 1', lines: [{ item: S, qty: '1' }, { item: H, qty: '99' }] }), /المتبقي/); assert.equal((await db.q(`select count(*)::int n from hospital.supply_moves where kind = 'room'`))[0].n, 0, 'all or nothing');
  b = await act('room', { stay, worker: 'عامل تجريبي 1', lines: [{ item: S, qty: '1' }, { item: H, qty: '2' }] }); assert.deepEqual([b.rooms.length, b.rooms[0].place, b.rooms[0].lines.map(l => l.name + l.qty).join()], [1, 'غرفة 101', 'صابون1,شامبو2']); assert(!JSON.stringify(b).includes('price'));
  // accounts, per item: later issues only, but a line that had no decision takes the first one
  await db.me(24); b = await read(); assert.deepEqual(b.charges.map(c => [c.name, c.payer, c.price]), [['صابون', null, null], ['شامبو', null, null]]); await assert.rejects(() => act('payer', { items: [{ item: S, payer: 'now' }] }), /ضمن الخدمة/); await assert.rejects(() => act('room', { stay, worker: 'x', lines: [] }), no);
  await act('payer', { items: [{ item: S, payer: 'service', price: '10' }, { item: H, payer: 'bill', price: '20' }] }); await act('payer', { items: [{ item: S, payer: 'service', price: '10' }, { item: H, payer: 'service', price: '25' }] });
  await db.me(23); await act('room', { stay, worker: 'عامل تجريبي 2', lines: [{ item: H, qty: '1' }] }); await db.me(24); b = await read(); assert.deepEqual(b.charges.map(c => [c.name, c.qty, c.payer, c.price]), [['صابون', 1, 'service', 10], ['شامبو', 2, 'bill', 20], ['شامبو', 1, 'service', 25]]);
  assert.equal((await db.q('select count(*)::int n from hospital.charges where posted_at is not null or paid_at is not null'))[0].n, 0, 'nothing reaches a bill');
  // a wrong line: the supervisor, with a reason, and what was issued from it stays covered
  await db.me(22); b = await read(); const wrong = b.waiting.find(m => m.kind === 'room' && m.name === 'شامبو' && m.qty === 2), inn = b.waiting.find(m => m.kind === 'receipt' && m.name === 'شامبو'); await assert.rejects(() => act('cancel', { id: wrong.id, reason: 'غرفة غير صحيحة' }), no, 'a room issue is not the supervisor\'s'); await assert.rejects(() => act('room_fix', { id: wrong.id, qty: '1', reason: 'تجربة' }), no); await assert.rejects(() => act('cancel', { id: inn.id, reason: '' }), /سبب/); await assert.rejects(() => act('cancel', { id: inn.id, reason: 'خطأ في الكمية' }), /صُرف/);
  // the head of nursing: a reason, the right quantity and room; the wrong line is cancelled and stays, the price and the payer of that day stay
  await db.give(25, 'nursing_head'); await db.me(25); b = await read(); assert(!('charges' in b) && !('waiting' in b) && !JSON.stringify(b).includes('price')); assert.equal(b.room_lines.length, 3); const fix = p => act('room_fix', { id: wrong.id, qty: '1', reason: 'كمية غير صحيحة', ...p });
  for (const [p, re] of [[{ reason: '' }, /سبب التصحيح/], [{ qty: '' }, /الكمية الصحيحة/], [{ qty: '2' }, /لم يتغيّر/], [{ stay: id(9) }, /الغرفة الصحيحة/], [{ qty: '99' }, /المتبقي/], [{ id: inn.id }, /غير موجود/]]) await assert.rejects(() => fix(p), re); await assert.rejects(() => act('room', { stay, worker: 'x', lines: [] }), no);
  b = await fix({}); assert.equal(it(b, 'شامبو').left, 8); await assert.rejects(() => fix({}), /صُحِّح من قبل/); let nl = b.room_lines.find(m => m.name === 'شامبو' && m.worker === 'عامل تجريبي 1'); assert.deepEqual([nl.qty, nl.place, nl.worker, b.rooms.length], [1, 'غرفة 101', 'عامل تجريبي 1', 2]);
  b = await act('room_fix', { id: nl.id, qty: '1', stay: b.stays[1].id, reason: 'غرفة غير صحيحة' }); nl = b.room_lines.find(m => m.place === 'الإقامة الداخلية · سرير 2'); assert.equal(nl.patient, 'مريض تجريبي 2'); assert.deepEqual(await db.q(`select c.payer, c.unit_price::int, c.qty::int, p.full_name from hospital.charges c join public.patients p on p.id = c.patient_id where source = '${nl.id}'`), [{ payer: 'bill', unit_price: 20, qty: 1, full_name: 'مريض تجريبي 2' }]);
  b = await act('room_fix', { id: nl.id, qty: '0', reason: 'لم يُصرف' }); assert.equal(it(b, 'شامبو').left, 9); assert.equal((await db.q(`select count(*)::int n from hospital.supply_moves where cancelled_at is not null and cancel_reason <> ''`))[0].n, 3); assert.equal((await db.q(`select count(*)::int n from hospital.audit where action = 'room_fixed' and reason <> ''`))[0].n, 3); await db.me(24); assert.equal((await read()).charges.length, 2);
  // use against the standard: the month and the item picked; rooms are not in it
  await db.me(22); await act('standard', { item: C, place: 'الإقامة الداخلية', qty: '10' }); b = await act('standard', { item: C, place: 'الطوارئ', qty: '20', use_item: C }); assert.deepEqual(b.use.rows, [{ place: 'الإقامة الداخلية', used: 14, standard: 10 }, { place: 'الطوارئ', used: 0, standard: 20 }, { place: 'العمليات', used: 1, standard: null }]);
  assert.deepEqual((await read({ use_item: C, use_month: '2026-11' })).use.rows.map(r => r.used), [0, 0]); b = await act('standard', { item: C, place: 'الطوارئ', qty: '' , use_item: C }); assert.equal(b.use.rows.length, 2);
  await assert.rejects(() => act('item_off', { item: C }), /رصيد/); await assert.rejects(() => act('x', {}), no);
  assert((await db.q(`select count(*)::int n from hospital.supply_moves where not is_test`))[0].n === 0); await assert.rejects(() => db.query(`update hospital.supply_moves set branch_id = '${SONO}'`), /foreign key|violates/);
  // the clinics, and a person without a duty
  for (const n of [4, 5, 26]) { await db.me(n); await assert.rejects(() => read(), no); await assert.rejects(() => db.rpc('hospital_file', { p_branch: ZM, p_file: cert }), no); }
  console.log('hospital-supplies-sql: ok · live dry-run rows ' + await dry(F, 'tests/hospital-supplies-live-rollback.sql', assert, PREV)); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
