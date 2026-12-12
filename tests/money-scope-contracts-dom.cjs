// ci:fast
// «فصل الأرقام المالية» PR4 — contract screens (JSDOM), with what the server sends after 20261205230000:
//   contract manager: the entities list, the entity file and the partnership hub show counts / names / statuses / percentages
//     and «—» instead of revenue, cashback, partner collections, incentive and settlement amounts; «فتح الملف», «✕»,
//     «إنشاء تسوية شهرية» (contracting_create_settlement) still work, the settlement toast carries no amount;
//   general manager: the same screens with the numbers (unchanged).
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = async () => { for (let i = 0; i < 8; i++) await new Promise((r) => setTimeout(r, 0)); };
const E = 'e1';
function env(role, hidden) {
  const dom = new JSDOM('<main id="host"></main>', { runScripts: 'outside-only', url: 'https://example.test' }), w = dom.window, d = w.document;
  const toasts = [], rpcs = [];
  const money = (v) => (hidden ? null : v);
  w.SSMPDToast = { show: (m, t) => toasts.push([m, t || 'ok']) };
  w.SSMPDAuth = { currentAdmin: { id: 'me', role } };
  w.SSMPDRoles = { canModuleAction: () => true, isControlledFinance: () => false, hasRole: (a, r) => a.role === r, canDeleteContractingEntity: () => false, canApproveContracts: () => false };
  const finance = [{ entity_id: E, patient_name: 'مريض أ', patient_code: 'P-1', invoices_count: 2, documented_revenue: money(3000), cashback_due: money(300), net_after_cashback: money(2700) },
                   { entity_id: E, patient_name: 'مريض ب', patient_code: 'P-2', invoices_count: 1, documented_revenue: money(1000), cashback_due: money(100), net_after_cashback: money(900) }];
  w.SSMPDDb = {
    listContractingEntities: async () => [{ entity_id: E, entity_name: 'نقابة المهندسين', entity_type: 'other', contract_status: 'active', end_date: '2026-12-31', next_follow_up_date: null, patients_count: 2, documented_revenue: money(4000), cashback_due: money(400), category: 'cash' }],
    getContractingEntityDetails: async () => ({ entity: { id: E, name: 'نقابة المهندسين', entity_type: 'other', category: 'cash', partner_code: 'PC-1', partner_slug: 'eng' },
      contacts: [], contracts: [{ id: 'c1', status: 'active', start_date: '2026-01-01', end_date: '2026-12-31', discount_percent: 10, cashback_percent: 10 }], activities: [], finance })
  };
  const tx = [{ id: 't1', entity_id: E, service_name: 'كشف', eligible: true, collected_amount: 450, refunded_amount: 0 }, { id: 't2', entity_id: E, service_name: 'أشعة', eligible: true, collected_amount: 720, refunded_amount: 20 }];
  const st = [{ id: 's1', entity_id: E, period_start: '2026-10-01', period_end: '2026-10-31', eligible_revenue: 1150, referral_count: 4, completed_count: 2, incentive_amount: 57.5, status: 'under_review' }];
  const strip = (rows) => rows.map((r) => Object.fromEntries(Object.entries(r).filter(([k]) => !/amount|revenue|incentive/.test(k))));
  const builder = (table) => { const b = { select: () => b, eq: () => b, or: () => b, order: () => b, limit: () => b, in: () => b, single: () => b, insert: () => b, update: () => b,
    then: (res, rej) => Promise.resolve({ data: table === 'contracting_incentive_tiers' ? [{ entity_id: E, min_amount: 0, max_amount: 10000, rate_percent: 5, sort_order: 1 }] : [], error: null }).then(res, rej) }; return b; };
  const client = { from: builder, rpc: async (fn, args) => { rpcs.push([fn, args]);
    if (fn === 'contracting_hub_rows') { const rows = args.p_source === 'transactions' ? tx : st; return { data: { rows: hidden ? strip(rows) : rows, money_hidden: hidden }, error: null }; }
    if (fn === 'contracting_create_settlement') return { data: hidden ? { id: 'n', referral_count: 3, money_hidden: true } : { id: 'n', referral_count: 3, eligible_revenue: 2000, incentive_amount: 100 }, error: null };
    return { data: null, error: null }; } };
  w.supabase = { createClient: () => client }; w.SSMPD_CONFIG = { supabase: { url: 'https://x', anonKey: 'k' } };
  w.eval(fs.readFileSync('assets/js/contracts/render-contracting-entities.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/contracts/contracting-partnerships.js', 'utf8'));
  return { w, d, toasts, rpcs };
}
const text = (el) => (el ? el.textContent.replace(/\s+/g, ' ').trim() : '');
(async () => {
  for (const [role, hidden] of [['contract_manager', true], ['general_manager', false]]) {
    const { w, d, toasts, rpcs } = env(role, hidden);
    // 1) the entities list
    w.SSMPDRenderContractingEntities.render(d.getElementById('host')); await tick();
    const kpis = [...d.querySelectorAll('.kpi-card')].map((k) => [text(k.querySelector('.label')), text(k.querySelector('.value'))]);
    const rev = kpis.find((k) => k[0].includes('إيراد موثق'));
    assert.ok(rev, 'revenue KPI card stays (' + role + ')');
    assert.equal(rev[1], hidden ? '—' : '4,000 ج.م', role + ': revenue KPI');
    assert.equal(kpis.find((k) => k[0].includes('مرضى مرتبطون'))[1], '2', 'patients count stays');
    const row = [...d.querySelectorAll('tbody tr')].find((tr) => tr.textContent.includes('نقابة المهندسين'));
    assert.ok(row, 'entity row'); assert.ok(text(row).includes(hidden ? '—' : '4,000 ج.م'), role + ': row revenue');
    // 2) the entity file — opened with «فتح الملف», closed with ✕
    row.querySelector('[data-open]').click(); await tick();
    const modal = d.querySelector('.modal'); assert.ok(modal, 'entity file opens');
    const mk = [...modal.querySelectorAll('.kpi-card')].map((k) => [text(k.querySelector('.label')), text(k.querySelector('.value'))]);
    assert.equal(mk.find((k) => k[0].includes('إيراد موثق'))[1], hidden ? '—' : '4,000 ج.م');
    assert.equal(mk.find((k) => k[0].includes('كاش باك'))[1], hidden ? '—' : '400 ج.م');
    const fr = [...modal.querySelectorAll('tr')].find((tr) => tr.textContent.includes('مريض أ'));
    const cells = [...fr.querySelectorAll('td')].map(text);
    assert.deepEqual(cells, hidden ? ['مريض أ', 'P-1', '2', '—', '—', '—'] : ['مريض أ', 'P-1', '2', '3,000 ج.م', '300 ج.م', '2,700 ج.م'], role + ': patient row');
    assert.ok(text(modal).includes('10'), 'contract percentages stay');
    modal.querySelector('.modal-close').click(); assert.equal(d.querySelector('.modal'), null, '✕ closes the entity file');
    // 3) partnership hub — incentives tab
    const host = d.createElement('div'); d.body.append(host);
    const det = await w.SSMPDDb.getContractingEntityDetails(E);
    w.SSMPDContractingPartnerships.renderInline(det, host, 'incentives'); await tick();
    assert.ok(rpcs.some(([fn, a]) => fn === 'contracting_hub_rows' && a.p_source === 'transactions' && a.p_entity === E), 'collections read through contracting_hub_rows');
    assert.ok(rpcs.some(([fn, a]) => fn === 'contracting_hub_rows' && a.p_source === 'settlements'), 'settlements read through contracting_hub_rows');
    const hubText = text(host);
    if (hidden) {
      assert.ok(!/1,150|57\.5|450|720/.test(hubText), 'no partner amount on the hub');
      const card = [...host.querySelectorAll('.ce-hub-card')].find((c) => c.textContent.includes('التحصيل المؤهل'));
      assert.ok(card && text(card).includes('—'), 'eligible collection «—»');
    } else assert.ok(hubText.includes('1,150 ج.م') && hubText.includes('57.50 ج.م'), 'GM sees the amounts');
    const sRow = [...host.querySelectorAll('tbody tr')].find((tr) => tr.textContent.includes('under_review'));
    assert.ok(sRow, 'settlement row stays (period + status)');
    assert.ok(text(host).includes('5%'), 'tier percentage stays');
    // «إنشاء تسوية شهرية» → month → save
    host.querySelector('#ceh-settlement').click(); await tick();
    const mm = [...d.querySelectorAll('.modal-backdrop')].pop(); assert.ok(mm.querySelector('.modal-close'), 'settlement dialog has ✕');
    mm.querySelector('#ces-month').value = '2026-11'; mm.querySelector('#ces-month-save').click(); await tick();
    assert.ok(rpcs.some(([fn, a]) => fn === 'contracting_create_settlement' && a.p_entity === E && a.p_month === '2026-11-01'), 'settlement RPC called');
    const t = toasts.find((x) => x[0].startsWith('تم إنشاء التسوية'));
    assert.equal(t[0], hidden ? 'تم إنشاء التسوية للمراجعة' : 'تم إنشاء التسوية للمراجعة — حافز 100 ج.م', role + ': settlement toast');
  }
  console.log('money-scope-contracts-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
