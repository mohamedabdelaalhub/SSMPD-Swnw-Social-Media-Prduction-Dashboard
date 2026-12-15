// Harness screenshot of «تقرير حالات السوشيال ميديا» with sample data (NOT inside the real dashboard shell — no backend in the sandbox).
// run from the repo root: PW_CHROMIUM=/opt/pw-browsers/chromium node docs/ui-references/social-cases-report-built/shot.js
const { chromium } = require('playwright'), path = require('path'), fs = require('fs');
const root = path.resolve(__dirname, '../../..');
const data = { from: '2026-12-01', to: '2026-12-15', money: true, names: true,
  messages: { meta_conversations: 120, recorded_leads: 95, gap: 25, meta_included: true },
  funnel: { leads: 95, leads_contacted: 80, leads_booked: 30, leads_attended: 22, bookings: 40, lead_bookings: 30, direct_bookings: 10, attended: 31, paid_cases: 25, unknown_old_bookings: 7, unknown_old_attended: 5, unknown_old_collected: 4000 },
  by_source: [{ source: 'whatsapp', kind: 'lead', bookings: 30, attended: 22, paid_cases: 18, collected: 21000 }, { source: 'instagram', kind: 'direct', bookings: 10, attended: 9, paid_cases: 7, collected: 6000 }],
  by_campaign: [{ campaign: 'PHY1 | علاج طبيعي', bookings: 20, attended: 15, paid_cases: 12, collected: 15000, spend: 9000 }, { campaign: 'LZF1-F ليزر', bookings: 12, attended: 9, paid_cases: 8, collected: 9000, spend: 5000 }],
  money_lines: { billed: 40000, discount: 2000, collected: 27000, remaining: 13000, pre_invoice_cash: 1500, doctor: 9000, referral: 500, platform: 300, supplies: 1200, net_center: 16000, ad_spend: 14000, net_after_marketing: 2000, cost_per_paid_case: 560 },
  followup: [{ employee: 'موظفة ١', leads: 50, contacted: 45, untouched: 5, booked: 18, attempts: 120 }, { employee: 'موظفة ٢', leads: 45, contacted: 35, untouched: 10, booked: 12, attempts: 80 }],
  unbooked: [{ lead_id: 'l1', name: 'ليد تجريبي ١', source: 'whatsapp', status: 'no_response', employee: 'موظفة ١', received_at: '2026-12-03T10:00:00Z', attempts: 0, untouched: true }],
  unbooked_total: 1,
  cases: [{ appointment_id: 'a1', name: 'مريض تجريبي ١', kind: 'lead', source: 'whatsapp', campaign: 'PHY1', booked_at: '2026-12-02T10:00:00Z', status: 'completed', collected: 800, billed: 1000 }, { appointment_id: 'a2', name: 'مريض تجريبي ٢', kind: 'direct', source: 'instagram', campaign: null, booked_at: '2026-12-03T10:00:00Z', status: 'booked', collected: 0, billed: 500 }], cases_total: 2 };
const catalog = { reports: [{ code: 'social_cases', title: 'تقرير حالات السوشيال ميديا', area: 'marketing', sensitive: true, allowed: true }], branches: [{ id: 'b1', name: 'حدائق الأهرام' }] };
(async () => {
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM });
  const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="file://${root}/assets/css/reports-center.css"><style>body{margin:0;background:#f4f6f9;font-family:system-ui,Tahoma,sans-serif;padding:24px}</style></head><body><div id="v"></div></body></html>`;
  fs.writeFileSync(path.join(__dirname, '_h.html'), html);
  for (const [w, h, name] of [[1440, 900, '1440'], [1024, 800, '1024'], [390, 844, '390']]) {
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 1 });
    await p.goto('file://' + path.join(__dirname, '_h.html'));
    await p.evaluate(([d, c]) => { window.SSMPDDb = { client: { rpc: n => Promise.resolve({ data: n === 'report_catalog' ? c : n === 'report_social_cases' ? d : false }) } }; window.SSMPDRoles = { label: r => r }; window.SSMPDMoney = { format: (v, o) => Number(v).toLocaleString('en-US') + ' ' + o.unit }; }, [data, catalog]);
    for (const f of ['assets/js/management/render-reports.js', 'assets/js/management/business-intelligence-social-cases.js']) await p.addScriptTag({ path: path.join(root, f) });
    await p.evaluate(() => window.SSMPDRenderReports.render(document.getElementById('v')));
    await p.waitForSelector('[data-code="social_cases"]'); await p.click('[data-code="social_cases"]'); await p.waitForSelector('.sc-sec');
    await p.screenshot({ path: path.join(__dirname, 'social-cases-' + name + '.png'), fullPage: true });
    const over = await p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
    console.log(name, over ? 'HORIZONTAL OVERFLOW' : 'no horizontal overflow');
    await p.close();
  }
  fs.unlinkSync(path.join(__dirname, '_h.html')); await b.close();
})();
