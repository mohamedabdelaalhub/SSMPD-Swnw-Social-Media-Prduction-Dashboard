// ci:fast
// «تقرير حالات السوشيال ميديا» in the reports center: opens as a manager, every section renders, back arrow, both searches filter, the cases Excel export
// carries the filtered rows only, money keys NULL → no money columns / lines, Latin digits, and the RPC is called with the period + branch.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
(async () => {
  const calls = [], mk = (money) => ({
    from: '2026-12-01', to: '2026-12-15', money, names: true,
    messages: { meta_conversations: 120, recorded_leads: 95, gap: 25, meta_included: true },
    funnel: { leads: 95, leads_contacted: 80, leads_booked: 30, leads_attended: 22, bookings: 40, lead_bookings: 30, direct_bookings: 10, attended: 31, paid_cases: 25, unknown_old_bookings: 7, unknown_old_attended: 5, unknown_old_collected: money ? 4000 : null },
    by_source: [{ source: 'whatsapp', kind: 'lead', bookings: 30, attended: 22, paid_cases: 18, collected: money ? 21000 : null }, { source: 'instagram', kind: 'direct', bookings: 10, attended: 9, paid_cases: 7, collected: money ? 6000 : null }],
    by_campaign: [{ campaign: 'PHY1 | علاج طبيعي', bookings: 20, attended: 15, paid_cases: 12, collected: money ? 15000 : null, spend: money ? 9000 : null }],
    money_lines: money ? { billed: 40000, discount: 2000, collected: 27000, remaining: 13000, pre_invoice_cash: 1500, doctor: 9000, referral: 500, platform: 300, supplies: 1200, net_center: 16000, ad_spend: 9000, net_after_marketing: 7000, cost_per_paid_case: 360 } : null,
    followup: [{ employee: 'منى', leads: 50, contacted: 45, untouched: 5, booked: 18, attempts: 120 }],
    unbooked: [{ lead_id: 'l1', name: 'ليد أول', source: 'whatsapp', status: 'no_response', employee: 'منى', received_at: '2026-12-03T10:00:00Z', attempts: 0, untouched: true }, { lead_id: 'l2', name: 'ليد ثاني', source: 'messenger', status: 'in_progress', employee: 'سارة', received_at: '2026-12-04T10:00:00Z', attempts: 3, untouched: false }],
    unbooked_total: 2,
    cases: [{ appointment_id: 'a1', name: 'مريض أول', kind: 'lead', source: 'whatsapp', campaign: 'PHY1', booked_at: '2026-12-02T10:00:00Z', status: 'completed', collected: money ? 800 : null, billed: money ? 1000 : null },
            { appointment_id: 'a2', name: 'مريض ثاني', kind: 'direct', source: 'instagram', campaign: null, booked_at: '2026-12-03T10:00:00Z', status: 'booked', collected: money ? 0 : null, billed: money ? 500 : null }],
    cases_total: 2 });
  let payload = mk(true);
  const catalog = { reports: [{ code: 'social_cases', title: 'تقرير حالات السوشيال ميديا', area: 'marketing', sensitive: true, allowed: true }], branches: [{ id: 'b1', name: 'حدائق الأهرام' }], is_owner: false };
  const dom = new JSDOM('<body><div id="v"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window; let csv = null;
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); return Promise.resolve({ data: n === 'report_catalog' ? catalog : n === 'report_social_cases' ? payload : n === 'report_target_can_propose' ? false : null }); } } };
  w.SSMPDRoles = { label: r => r }; w.SSMPDMoney = { format: (v, o) => Number(v).toLocaleString('en-US') + ' ' + o.unit };
  w.URL.createObjectURL = b => { b.text().then(t => { csv = t; }); return 'blob:x'; }; w.URL.revokeObjectURL = () => {};
  w.eval(fs.readFileSync('assets/js/management/render-reports.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/management/business-intelligence-social-cases.js', 'utf8'));
  const host = w.document.getElementById('v');
  w.SSMPDRenderReports.render(host); await tick();
  host.querySelector('[data-code="social_cases"]').click(); await tick();
  const call = calls.filter(c => c[0] === 'report_social_cases').pop();
  assert.ok(call && call[1].p_from && call[1].p_to && call[1].p_branch === null, 'RPC with the period and «كل الفروع»');
  const t = host.textContent;
  for (const s of ['الرسايل والمسار', 'محادثات ميتا', 'ليدز اتسجلت عندنا', 'الفرق', 'مصدر غير معروف', 'فلوس مدفوعة قبل الفاتورة', 'مدفوع فعلاً', 'صافي بعد التسويق', 'صرف ميتا بس', 'لكل حملة', 'المتابعة لكل موظف', 'ليدز ماحجزتش', 'كل الحالات'])
    assert.ok(t.includes(s), 'section / line: ' + s);
  assert.ok(/120/.test(t) && /95/.test(t) && /25/.test(t), 'messages side by side with the gap');
  assert.ok(!/[٠-٩]/.test(t), 'Latin digits only');
  assert.ok(host.querySelector('.rc-back'), 'back arrow');
  // searches
  const cq = host.querySelector('[data-sc="case-q"]'), lq = host.querySelector('[data-sc="lead-q"]');
  assert.ok(cq && lq, 'both search boxes');
  cq.value = 'انستجرام'; cq.dispatchEvent(new w.Event('input', { bubbles: true }));
  const cb = host.querySelector('[data-sc-body="case"]').textContent; assert.ok(cb.includes('مريض ثاني') && !cb.includes('مريض أول'), 'case search filters (إنستجرام)');
  lq.value = 'ثاني'; lq.dispatchEvent(new w.Event('input', { bubbles: true }));
  const lb = host.querySelector('[data-sc-body="lead"]').textContent; assert.ok(lb.includes('ليد ثاني') && !lb.includes('ليد أول'), 'lead search filters');
  // Excel of the cases: the filtered rows only
  host.querySelector('[data-sc="cases-csv"]').click(); await tick(50);
  assert.ok(csv && csv.includes('مريض ثاني') && !csv.includes('مريض أول') && csv.includes('اتحصّل'), 'cases export follows the search');
  // main Excel + print buttons of the framework still there
  assert.ok(host.querySelector('[data-act="csv"]') && host.querySelector('[data-act="pdf"]'), 'Excel + PDF of the report');
  // no money: no money line, no money columns
  payload = mk(false); w.SSMPDRenderReports.render(host); await tick(); host.querySelector('[data-code="social_cases"]').click(); await tick();
  const t2 = host.textContent; assert.ok(t2.includes('الأرقام المالية مش متاحة') && !t2.includes('اتفوتر'), 'no money without the money scope');
  assert.ok(t2.includes('حجوزات سوشيال'), 'counts stay');
  // back arrow returns to the list
  host.querySelector('.rc-back').click(); await tick(); assert.ok(host.querySelector('[data-code="social_cases"]'), 'back to the reports list');
  console.log('PASS social cases report DOM: sections, messages vs leads gap, searches, cases Excel, money gating, back arrow, Latin digits');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
