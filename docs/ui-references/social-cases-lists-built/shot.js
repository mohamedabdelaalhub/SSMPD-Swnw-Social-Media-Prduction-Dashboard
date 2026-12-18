// Harness screenshots of the two detailed lists with FAKE data (NOT inside the real dashboard shell — no backend in the sandbox).
// PW_CHROMIUM=/opt/pw-browsers/chromium node docs/ui-references/social-cases-lists-built/shot.js
const { chromium } = require('playwright'), path = require('path'), fs = require('fs');
const root = path.resolve(__dirname, '../../..');
const line = (id, at, f, n, dr, sv, q, p, d, t, sh, src, kind) => ({ appointment_id: id, booked_at: at, file: f, name: n, doctor: dr, service: sv, quantity: q, price: p, discount: d, total: t, share: sh, source: src, kind });
const detail = { from: '2026-12-11', to: '2026-12-15', money: true, names: true, cap: 1500,
  cases: [line('a1', '2026-12-14T10:00:00Z', 'F-1001', 'مريض تجريبي ١', 'د. تجريبي ١', 'كشف علاج طبيعي', 1, 400, 0, 400, 0, 'whatsapp', 'lead'), line('a1', '2026-12-14T10:00:00Z', 'F-1001', 'مريض تجريبي ١', 'د. تجريبي ٢', 'جلسة ليزر', 2, 300, 60, 540, 100, 'whatsapp', 'lead'),
    line('a2', '2026-12-13T10:00:00Z', 'F-1002', 'مريض تجريبي ٢', 'د. تجريبي ٣', 'كشف أسنان', 1, 350, 0, 350, 0, 'facebook', 'direct'), line('a3', '2026-12-12T10:00:00Z', 'F-1003', 'مريض تجريبي ٣', 'د. تجريبي ٣', 'تنظيف أسنان', 1, 500, 50, 450, 0, 'instagram', 'lead')], cases_total: 4,
  bookings: [['a1', '2026-12-14T10:00:00Z', '2026-12-16T16:30:00Z', 'F-1001', 'مريض تجريبي ١', 'علاج طبيعي', 'د. تجريبي ١', 'كشف علاج طبيعي', 'completed', true, 'whatsapp', 'lead', 'موظفة تجريبية ١'], ['a2', '2026-12-13T10:00:00Z', '2026-12-15T11:00:00Z', 'F-1002', 'مريض تجريبي ٢', 'أسنان', 'د. تجريبي ٣', 'كشف أسنان', 'no_show', false, 'facebook', 'direct', 'موظفة تجريبية ٢'], ['a3', '2026-12-12T10:00:00Z', '2026-12-17T16:00:00Z', 'F-1003', 'مريض تجريبي ٣', 'أسنان', 'د. تجريبي ٣', 'تنظيف أسنان', 'booked', false, 'instagram', 'lead', 'موظفة تجريبية ١'], ['a4', '2026-12-11T10:00:00Z', '2026-12-13T12:00:00Z', 'F-1004', 'مريض تجريبي ٤', 'ليزر', 'د. تجريبي ٤', 'جلسة ليزر', 'cancelled', false, 'ad', 'direct', 'موظفة تجريبية ٢']]
    .map(a => ({ appointment_id: a[0], booked_at: a[1], starts_at: a[2], file: a[3], name: a[4], specialty: a[5], doctor: a[6], service: a[7], status: a[8], rescheduled: a[9], source: a[10], kind: a[11], booked_by: a[12] })), bookings_total: 4 };
const summary = { from: detail.from, to: detail.to, money: true, names: true, messages: { meta_conversations: 120, recorded_leads: 95, gap: 25, meta_included: true }, funnel: { leads: 95, leads_contacted: 80, leads_booked: 30, leads_attended: 22, bookings: 40, lead_bookings: 30, direct_bookings: 10, attended: 31, paid_cases: 25, unknown_old_bookings: 0, unknown_old_attended: 0, unknown_old_collected: 0 }, by_source: [], by_campaign: [], money_lines: null, followup: [], unbooked: [], unbooked_total: 0, cases: [], cases_total: 0 };
const catalog = { reports: [{ code: 'social_cases', title: 'تقرير حالات السوشيال ميديا', area: 'marketing', sensitive: true, allowed: true }], branches: [{ id: 'b1', name: 'حدائق الأهرام' }] };
(async () => {
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM });
  fs.writeFileSync(path.join(__dirname, '_h.html'), `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="file://${root}/assets/css/reports-center.css"><style>body{margin:0;background:#f4f6f9;font-family:system-ui,Tahoma,sans-serif;padding:24px}@media(max-width:760px){body{padding:12px}}</style></head><body><div id="v"></div></body></html>`);
  for (const [w, h, name] of [[1440, 900, '1440'], [1024, 800, '1024'], [390, 844, '390']]) {
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 1 });
    await p.goto('file://' + path.join(__dirname, '_h.html'));
    await p.evaluate(([s, d, c]) => { window.SSMPDDb = { client: { rpc: n => Promise.resolve({ data: n === 'report_catalog' ? c : n === 'report_social_cases' ? s : n === 'report_social_cases_detail' ? d : false }) } }; window.SSMPDRoles = { label: r => r }; window.SSMPDMoney = { format: (v, o) => Number(v).toLocaleString('en-US') + ' ' + o.unit }; }, [summary, detail, catalog]);
    for (const f of ['assets/js/management/render-reports.js', 'assets/js/management/business-intelligence-social-cases.js']) await p.addScriptTag({ path: path.join(root, f) });
    await p.evaluate(() => window.SSMPDRenderReports.render(document.getElementById('v')));
    await p.waitForSelector('[data-code="social_cases"]'); await p.click('[data-code="social_cases"]'); await p.waitForSelector('[data-sc-detail]');
    const el = await p.$('[data-sc-detail]');
    await el.screenshot({ path: path.join(__dirname, 'cases-' + name + '.png') });
    await p.click('[data-sc="tab-book"]'); await (await p.$('[data-sc-detail]')).screenshot({ path: path.join(__dirname, 'bookings-' + name + '.png') });
    console.log(name, (await p.evaluate(() => document.documentElement.scrollWidth > innerWidth + 1)) ? 'HORIZONTAL OVERFLOW' : 'no horizontal overflow');
    await p.close();
  }
  fs.unlinkSync(path.join(__dirname, '_h.html')); await b.close();
})();
