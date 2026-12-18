// ci:fast
// «تقرير حالات السوشيال ميديا» — the two detailed lists: tabs, date sort, text search, subtotal per case + grand total, status pills incl. «اتغيّر ميعاده»,
// «معروض X من Y», Excel of the active list (follows search + sort), print of the list only, cards for the phone, money/names gating, no phone, summary still opens
// when the detail RPC is missing, both RPCs called with the period + branch.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
(async () => {
  const calls = [];
  const summary = { from: '2026-12-11', to: '2026-12-15', money: true, names: true, messages: { meta_conversations: 1, recorded_leads: 1, gap: 0, meta_included: true },
    funnel: { leads: 1, leads_contacted: 1, leads_booked: 1, leads_attended: 1, bookings: 3, lead_bookings: 2, direct_bookings: 1, attended: 2, paid_cases: 1, unknown_old_bookings: 0, unknown_old_attended: 0, unknown_old_collected: 0 },
    by_source: [], by_campaign: [], money_lines: null, followup: [], unbooked: [], unbooked_total: 0, cases: [], cases_total: 0 };
  const mk = (money, names) => ({ from: '2026-12-11', to: '2026-12-15', money, names, cap: 1500,
    cases: [
      { appointment_id: 'a1', booked_at: '2026-12-14T10:00:00Z', file: names ? 'F-1001' : null, name: names ? 'مريض تجريبي ١' : null, doctor: 'د. تجريبي ١', service: 'كشف علاج طبيعي', quantity: 1, price: money ? 400 : null, discount: money ? 0 : null, total: money ? 400 : null, share: money ? 0 : null, source: 'whatsapp', kind: 'lead' },
      { appointment_id: 'a1', booked_at: '2026-12-14T10:00:00Z', file: names ? 'F-1001' : null, name: names ? 'مريض تجريبي ١' : null, doctor: 'د. تجريبي ٢', service: 'جلسة ليزر', quantity: 2, price: money ? 300 : null, discount: money ? 60 : null, total: money ? 540 : null, share: money ? 100 : null, source: 'whatsapp', kind: 'lead' },
      { appointment_id: 'a2', booked_at: '2026-12-12T10:00:00Z', file: names ? 'F-1002' : null, name: names ? 'مريض تجريبي ٢' : null, doctor: 'د. تجريبي ٣', service: 'كشف أسنان', quantity: 1, price: money ? 350 : null, discount: money ? 0 : null, total: money ? 350 : null, share: money ? 0 : null, source: 'instagram', kind: 'direct' }],
    cases_total: 3,
    bookings: [
      { appointment_id: 'a1', booked_at: '2026-12-14T10:00:00Z', starts_at: '2026-12-16T16:30:00Z', file: names ? 'F-1001' : null, name: names ? 'مريض تجريبي ١' : null, specialty: 'علاج طبيعي', doctor: 'د. تجريبي ١', service: 'كشف علاج طبيعي', status: 'completed', rescheduled: true, reschedule_count: 2, source: 'whatsapp', kind: 'lead', booked_by: 'موظفة تجريبية ١' },
      { appointment_id: 'a2', booked_at: '2026-12-12T10:00:00Z', starts_at: '2026-12-13T09:00:00Z', file: names ? 'F-1002' : null, name: names ? 'مريض تجريبي ٢' : null, specialty: 'أسنان', doctor: 'د. تجريبي ٣', service: 'كشف أسنان', status: 'no_show', rescheduled: false, source: 'instagram', kind: 'direct', booked_by: 'موظفة تجريبية ٢' },
      { appointment_id: 'a3', booked_at: '2026-12-11T10:00:00Z', starts_at: '2026-12-12T09:00:00Z', file: names ? 'F-1003' : null, name: names ? 'مريض تجريبي ٣' : null, specialty: 'ليزر', doctor: 'د. تجريبي ٤', service: 'جلسة ليزر', status: 'cancelled', rescheduled: false, source: 'facebook', kind: 'direct', booked_by: 'موظفة تجريبية ١' }],
    bookings_total: 5 });
  let detail = mk(true, true), detailMissing = false, csv = null;
  const catalog = { reports: [{ code: 'social_cases', title: 'تقرير حالات السوشيال ميديا', area: 'marketing', sensitive: true, allowed: true }], branches: [{ id: 'b1', name: 'حدائق الأهرام' }], is_owner: false };
  const dom = new JSDOM('<body><div id="v"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, doc = w.document;
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); if (n === 'report_social_cases_detail' && detailMissing) return Promise.resolve({ error: { message: 'function does not exist' } });
    return Promise.resolve({ data: n === 'report_catalog' ? catalog : n === 'report_social_cases' ? summary : n === 'report_social_cases_detail' ? detail : n === 'report_target_can_propose' ? false : null }); } } };
  w.SSMPDRoles = { label: r => r }; w.SSMPDMoney = { format: (v, o) => Number(v).toLocaleString('en-US') + ' ' + o.unit };
  w.URL.createObjectURL = b => { b.text().then(t => { csv = t; }); return 'blob:x'; }; w.URL.revokeObjectURL = () => {};
  let printed = 0; w.print = () => { printed++; assert.ok(doc.body.classList.contains('sc-printing') && doc.querySelector('.sc-pt[data-sc-detail]'), 'only the list is marked for print'); };
  w.eval(fs.readFileSync('assets/js/management/render-reports.js', 'utf8')); w.eval(fs.readFileSync('assets/js/management/business-intelligence-social-cases.js', 'utf8'));
  const host = doc.getElementById('v'), open = async () => { w.SSMPDRenderReports.render(host); await tick(); host.querySelector('[data-code="social_cases"]').click(); await tick(); };
  const clickSc = async k => { host.querySelector('[data-sc="' + k + '"]').click(); await tick(); };
  await open();
  const dc = calls.filter(c => c[0] === 'report_social_cases_detail').pop();
  assert.ok(dc && dc[1].p_from && dc[1].p_to && dc[1].p_branch === null, 'detail RPC with the period and «كل الفروع»');
  const card = () => host.querySelector('[data-sc-detail]'), body = () => host.querySelector('[data-sc-body="detail"]');
  assert.ok(card() && /تفاصيل الحالات/.test(card().textContent) && /الحجوزات/.test(card().textContent), 'two tabs');
  // cases tab: columns, lines, subtotal per case, grand total, no phone
  const t1 = body().textContent;
  for (const s of ['تاريخ الحجز', 'ملف المريض', 'المريض', 'الطبيب', 'الخدمة', 'الكمية', 'السعر', 'الخصم', 'الإجمالي', 'التحمّل', 'المصدر', 'النوع', 'واتساب', 'جاب ليد', 'حجز مباشر', 'إجمالي الحالة', 'الإجمالي العام', 'F-1001']) assert.ok(t1.includes(s), 'cases: ' + s);
  assert.equal(body().querySelectorAll('tr.sc-sub').length, 2, 'a subtotal per case'); const grand = body().querySelector('tr.sc-grand').textContent; assert.ok(/1,290/.test(grand) && /60/.test(grand) && /100/.test(grand), 'grand total of total / discount / share: ' + grand);
  assert.ok(/940/.test(body().querySelector('tr.sc-sub').textContent), 'first subtotal = 400 + 540');
  assert.ok(!/01[0-9]{9}/.test(host.textContent), 'no phone number anywhere');
  assert.ok(body().querySelector('.sc-cards .sc-cardm'), 'cards for the phone exist next to the table');
  assert.ok(/معروض/.test(card().textContent) === false, 'all rows shown: no «معروض X من Y» on cases (3 of 3)');
  // date sort
  let first = () => body().querySelector('tbody tr td bdi').textContent; assert.equal(first(), '2026-12-14', 'newest first');
  await clickSc('sort-cases'); assert.equal(first(), '2026-12-12', 'oldest first after the sort click');
  // search (Arabic normalisation: ا/أ, ة/ه)
  const q = () => host.querySelector('[data-sc="detail-q"]');
  q().value = 'اسنان'; q().dispatchEvent(new w.Event('input', { bubbles: true })); assert.ok(body().textContent.includes('كشف أسنان') && !body().textContent.includes('جلسة ليزر'), 'search filters (اسنان ≈ أسنان)');
  // Excel of the active list follows the search
  csv = null; await clickSc('detail-csv'); await tick(50); assert.ok(csv && csv.includes('كشف أسنان') && !csv.includes('جلسة ليزر'), 'csv = filtered rows');
  // print only the list
  await clickSc('detail-pdf'); assert.equal(printed, 1, 'print called'); await tick(1700); assert.ok(!doc.body.classList.contains('sc-printing'), 'print marker removed');
  // bookings tab
  await clickSc('tab-book'); const t2 = body().textContent;
  for (const s of ['تاريخ الحجز', 'الميعاد', 'المريض', 'ملف المريض', 'التخصص', 'الدكتور', 'الخدمة المحجوزة', 'حالة الحجز', 'المصدر', 'المستخدم', 'حضر', 'لم يحضر', 'إلغاء', 'اتغيّر ميعاده 2 مرة', 'موظفة تجريبية ١']) assert.ok(t2.includes(s), 'bookings: ' + s);
  assert.equal(body().querySelectorAll('.sc-st-ch').length >= 1, true); assert.ok(/معروض 3 من 5/.test(card().textContent), '«معروض X من Y» when capped');
  assert.ok(t2.includes('13:09') || /1[0-9]:[0-9]{2}/.test(t2), 'visit time shown (Cairo)');
  q().value = 'ماجاش'; q().dispatchEvent(new w.Event('input', { bubbles: true })); q().value = 'لم يحضر'; q().dispatchEvent(new w.Event('input', { bubbles: true })); assert.ok(body().textContent.includes('كشف أسنان') && !body().textContent.includes('جلسة ليزر'), 'search by status');
  csv = null; await clickSc('detail-csv'); await tick(50); assert.ok(csv && csv.includes('لم يحضر') && csv.includes('الميعاد'), 'bookings csv');
  // search text of the cases tab is kept per tab
  await clickSc('tab-cases'); assert.equal(q().value, 'اسنان', 'each tab keeps its own search');
  // no money → no money columns / totals; no names → no name/file columns
  detail = mk(false, false); await open(); const t3 = body().textContent; assert.ok(!/السعر|الخصم|التحمّل|الإجمالي العام/.test(t3), 'no money columns without money scope'); assert.ok(!/ملف المريض|F-100|مريض تجريبي/.test(t3 + card().textContent), 'no name / file without the data permission');
  await clickSc('tab-book'); assert.ok(!/المريض|F-100/.test(body().querySelector('thead').textContent), 'bookings: no patient columns without the permission');
  // the summary still opens when the detail RPC is not applied yet
  detailMissing = true; await open(); assert.ok(host.querySelector('.sc-sec') && !card(), 'summary opens, lists hidden when report_social_cases_detail is missing');
  // back arrow
  host.querySelector('.rc-back').click(); await tick(); assert.ok(host.querySelector('[data-code="social_cases"]'), 'back to the list');
  console.log('PASS social cases lists DOM: tabs, subtotals + grand total, date sort, search, Excel/print of the active list, cards, «معروض X من Y», money/name gating, no phone, summary without the RPC, back arrow');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
