// ci:fast
// «فصل الأرقام المالية» PR2b (owner answer 2, rules 9/10/11): the REAL finance-day-movements.js («تحصيلاتي بالتفصيل») in JSDOM.
//   reception (server sends shares_hidden, no doctor_fee / platform_share): the visit window has no «التوزيع» (نصيب الطبيب / المنصة /
//     عمولة الترشيح); the doctors tab shows cases + «اتصرفله» + collected, no «نصيبه» / «باقي»; the doctor window has no «نصيبه» /
//     «الباقي له»; the Excel export of both tabs has no share / platform / referral / remaining columns. The collections stay.
//   manager (full answer): all of it is still there. Every window closes with ✕.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
function dayData(hidden) {
  const svc = { id: 'o1', name: 'كشف جلدية', provider: 'د. سامي', provider_id: 'p1', status: 'completed', gross: 400, discount_percent: 10, discount: 40, due: 360, claim: 0,
    collected_here: 360, collected_total: 360, payments: [{ method: 'cash', amount: 360, receipt_no: 'RC-1', at: '2026-12-01T08:00:00Z' }], request: null, finance_invoice_id: 'f1' };
  if (!hidden) svc.doctor_fee = 200;
  const ch = { name: 'فيزيتا', kind: 'platform', payable: 'platform', patient_discount: 0 }; if (!hidden) ch.platform_share = 90;
  return { manager: !hidden, blind_count: false, can_set_blind: false, shifts: [{ id: 's1', register_name: 'خزينة 1', cashier_name: 'هبة', status: 'open', opening_book: 0 }],
    channels: { f1: ch }, payouts: [{ id: 'q1', at: '2026-12-01T09:00:00Z', provider_id: 'p1', doctor_name: 'د. سامي', amount: 150, method: 'cash', reference: 'DP-1' }],
    visits: [{ id: 'v1', visit_no: 11, at: '2026-12-01T08:00:00Z', patient: 'منى', file_no: 'P-1', provider: 'د. سامي', provider_id: 'p1', source: 'visita', fixes: [], services: [svc] }],
    ...(hidden ? { shares_hidden: true } : {}) };
}
async function run(hidden) {
  const d = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, doc = w.document, errors = [];
  w.addEventListener('error', (e) => errors.push(e.message));
  const sheets = []; w.XLSX = { utils: { aoa_to_sheet: (a) => a, book_new: () => ({}), book_append_sheet: (wb, s) => sheets.push(s) }, writeFile: () => {} };
  for (const f of ['swnw-print', 'finance/finance-shift-movements', 'finance/finance-day-movements']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const tick = () => new Promise((r) => setTimeout(r, 15));
  const day = dayData(hidden), mv = [{ at: '2026-12-01T08:00:00Z', direction: 'in', kind: 'self', title: 'منى', detail: 'كشف جلدية', method: 'cash', reference: 'RC-1', amount: 360 }];
  const rpc = (n) => Promise.resolve(n === 'clinic_finance_day_movements' ? day : { shifts: day.shifts, movements: mv, manager: !hidden });
  const host = doc.createElement('div'); doc.body.append(host); w.SSMPDShiftMovements.mount(host, { rpc }); await tick();
  const res = {};
  host.querySelector('[data-dm-tab=patients]').click(); await tick();
  res.patientsRow = host.querySelector('[data-dm-open=v0]').textContent;
  host.querySelector('[data-dm-open=v0]').click(); await tick();
  const pop = () => host.querySelector('[data-dm-pop]');
  res.visitPop = pop().textContent;
  const x = pop().querySelector('.modal-close, [data-dm-close]'); assert.ok(x, 'visit window has ✕'); x.click(); await tick();
  host.querySelector('[data-dm-excel]').click(); res.patientsSheet = JSON.parse(JSON.stringify(sheets[sheets.length - 1]));
  host.querySelector('[data-dm-tab=doctors]').click(); await tick();
  res.doctorsList = host.querySelector('[data-dm-open=d0]').textContent;
  host.querySelector('[data-dm-open=d0]').click(); await tick();
  res.doctorPop = pop().textContent; pop().querySelector('.modal-close, [data-dm-close]').click(); await tick();
  host.querySelector('[data-dm-excel]').click(); res.doctorsSheet = JSON.parse(JSON.stringify(sheets[sheets.length - 1]));
  res.errors = errors; res.digits = /[٠-٩]/.test(doc.body.textContent);
  return res;
}
(async () => {
  const r = await run(true);
  assert.match(r.patientsRow, /360/, 'collection kept');
  assert.ok(!/التوزيع|نصيب الطبيب|نصيب فيزيتا|نصيب المنصة|عمولة الترشيح/.test(r.visitPop), 'visit window: no shares — ' + r.visitPop.slice(0, 200));
  assert.match(r.visitPop, /360/, 'visit window keeps the collection');
  assert.ok(!/نصيبه|باقي/.test(r.doctorsList), 'doctors tab: no share / remaining — ' + r.doctorsList);
  assert.match(r.doctorsList, /اتصرفله 150/, 'doctors tab: paid from the drawer kept');
  assert.ok(!/نصيبه|الباقي له/.test(r.doctorPop), 'doctor window: no share / remaining');
  assert.match(r.doctorPop, /اتصرفله من خزينتك/);
  assert.deepEqual(r.patientsSheet[0], ['الوقت', 'المريض', 'رقم الملف', 'الطبيب', 'المصدر', 'المستحق', 'اتحصّل هنا', 'الخصم', 'ملاحظات'], 'Excel patients: no share / platform / referral');
  assert.deepEqual(r.doctorsSheet[0], ['الطبيب', 'الحالات', 'اتحصّل من حالاته', 'الخصومات', 'اتصرفله'], 'Excel doctors: no share / remaining');
  assert.ok(!r.digits); assert.deepEqual(r.errors, []);
  const m = await run(false);
  assert.match(m.visitPop, /نصيب الطبيب/); assert.match(m.visitPop, /نصيب فيزيتا/);
  assert.match(m.doctorsList, /نصيبه 200/); assert.match(m.doctorPop, /الباقي له/);
  assert.ok(m.patientsSheet[0].includes('نصيب الطبيب') && m.doctorsSheet[0].includes('نصيبه'), 'manager exports unchanged');
  assert.deepEqual(m.errors, []);
  console.log('PASS money scope day movements DOM: reception — no doctor / platform share or remaining in the visit window, doctors tab, doctor window and both Excel exports (collections + paid-from-drawer kept); manager unchanged; ✕ closes.');
})().catch((e) => { console.error(e); process.exit(1); });
