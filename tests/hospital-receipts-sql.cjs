// ci:fast
// 20270101450000 on PGlite (check I-F18, I-F19): another amount than the asked one is confirmed, the receipt is cancelled by another person, and a kitchen receipt number is not used for two patients.
const { way, boot, assert, id } = require('./helpers/hospital-check-fixes.cjs');
(async () => {
  await way('hospital_receipts');
  const db = await boot('hospital_receipts', { on: ['kitchen', 'prices'] }), D = '2026-12-28T'; for (const n of [22, 23]) await db.call(1, 'case_file_setup_act', 'assign', { duty: 'hospital_cash', admin_id: id(n) }); await db.call(1, 'case_file_setup_act', 'assign', { duty: 'patient_accounts', admin_id: id(21) });
  const s1 = await db.admit(1, 1, D + '07:00'), s2 = await db.admit(2, 2, D + '07:05'); await db.at(D + '08:00'); await db.me(21); const a = (await db.board_()).files.find(f => f.stay_id === s1).id, A = (w, x, p, no) => no ? db.no(w, 'case_file_act', x, { account: a, ...p }, no) : db.call(w, 'case_file_act', x, { account: a, ...p }), wait = () => db.val(`select id from case_file.payments where account_id = '${a}' and state = 'waiting'`);
  await A(21, 'ask', { amount: '1000', told: 'patient' }); let z = await wait(), r = { payment: z, method: 'cash', receipt: 'R-1' }; await A(22, 'receive', { ...r, received: '100000' }, /غير المطلوب \(1,000\)/); await A(22, 'receive', { ...r, received: '400', differs: false }, /غير المطلوب/); await A(22, 'receive', { ...r, received: '400', differs: true });
  await A(22, 'void', { payment: z, reason: 'رقم خطأ' }, /شخص غير من سجّله/); await A(23, 'void', { payment: z, reason: 'رقم خطأ' }); await A(21, 'ask', { amount: '1000', told: 'patient' }); z = await wait(); await A(22, 'receive', { ...r, payment: z, received: '1000' }); await A(1, 'void', { payment: z, reason: 'رقم خطأ' });
  // the kitchen
  for (const [n, d] of [[24, 'kitchen_staff'], [25, 'hotel_accounts'], [26, 'price_approver'], [27, 'secretary']]) await db.give(n, d); const P = (w, x, p) => db.call(w, 'hospital_prices_act', x, p), K = (w, x, p) => db.call(w, 'hospital_kitchen_act', x, p); await P(25, 'draft', {}); const b = await P(25, 'item', { name: 'صنف تجريبي', kind: 'food', unit: 'قطعة', price: '40', diets: ['normal'] }); await P(25, 'send', { from: '2026-12-28' }); await P(26, 'decide', { ok: true, note: 'مناسب' });
  const order = async s => { const had = (await db.q('select id from hospital.hotel_orders')).map(x => x.id); return (await K(24, 'order', { stay: s, who: 'companion', item: String(b.items[0].id), qty: '1', payer: 'now' })).orders.find(o => !had.includes(o.id)).id; }, o1 = await order(s1), o2 = await order(s1), o3 = await order(s2);
  await K(27, 'pay', { id: o1, receipt: 'K-1' }); await K(27, 'pay', { id: o2, receipt: 'K-1' }); await db.no(27, 'hospital_kitchen_act', 'pay', { id: o3, receipt: 'K-1' }, /مسجل لمريض آخر/); await K(27, 'pay', { id: o3, receipt: 'K-2' });
  console.log('hospital-receipts-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
