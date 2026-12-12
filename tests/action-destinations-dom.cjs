// ci:fast
// Owner 2026-11-29: the top search and «اسأل المساعد» ← «ودّيني هناك» must OPEN THE FORM, not just the page.
// Loops over EVERY search destination that has an action (from SSMPDSearchDestinations.catalog itself, so a new one is covered
// automatically) — role RECEPTION, LIVE workspace, starting inside another section, with a slow screen (400 ms per load) — and checks
// the right form window opens (with its ✕). Then «اسأل المساعد» answers with the «استخدام رصيد المريض» article and «ودّيني هناك»
// opens «استخدام رصيد سابق للمريض». Real reception-workspace / reception-services / reception-controls / reception-look /
// search-destinations / staff-assistant. Sample data only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict'), { webcrypto } = require('crypto');
const TITLE = { collect: 'تسجيل تحصيل', credit_apply: 'استخدام رصيد سابق للمريض', request: 'طلب مالي — مراجعة شخص آخر مطلوبة' };
(async () => {
  const d = new JSDOM('<body><main id="view-container"></main><button data-tab="reception_services"></button></body>', { url: 'https://reception.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = d.window, errors = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message)); w.HTMLElement.prototype.scrollIntoView = function () {};
  w.SSMPDAuth = { currentAdmin: { id: 'me', role: 'reception' } }; w.SSMPDToast = { show() {} };
  const data = { workspace: { id: 'w', mode: 'live' }, patients: [{ id: 'pt', file_no: 'F-1', name: 'مريضة تجريبية', due: 360, credit: 600 }],
    invoices: [{ id: 'i1', patient_id: 'pt', description: 'كشف تجريبي', amount: 360, due: 360 }], payments: [], requests: [], services: [], providers: [], visits: [], orders: [], packages: [], appointments: [], availability: [],
    catalog_unavailable: [], shifts: [], registers: [], entities: [], entity_contracts: [], claims: [], suppliers: [], items: [], locations: [], stock: [], can_manage: false, can_review: false };
  w.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w', mode: 'live' }], receptionBootstrap: async () => 'w',
    receptionSnapshot: async () => { await new Promise(r => setTimeout(r, 400)); return JSON.parse(JSON.stringify(data)); }, receptionCommand: async () => ({ id: 'x' }),
    client: { rpc: async n => n === 'staff_assistant_my_requests' ? { data: [], error: null } : { data: { ok: true }, error: null },
      functions: { invoke: async () => ({ data: { ok: true, steps: ['افتح «استخدام رصيد سابق للمريض»', 'اختار الفاتورة واكتب المبلغ'], help_article_id: 'patient-credit-use', help_title: 'استخدام رصيد المريض', open: { tab: 'reception_services' }, suggest_request: false }, error: null }) } } };
  try { w.localStorage.setItem('swnw-reception-guide-v2:me:live', 'done'); } catch (e) {}
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  w.SSMPDRoles.canSeeTab = () => true;
  for (const f of ['reception/reception-workspace', 'reception/reception-controls', 'reception/reception-services', 'reception/reception-look', 'search-destinations', 'hr/staff-assistant']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const q = s => w.document.querySelector(s), sleep = ms => new Promise(r => setTimeout(r, ms)), host = q('#view-container');
  const wait = async (fn, msg) => { for (let n = 0; n < 1500; n++) { if (fn()) return; await sleep(10); } throw Error('timeout: ' + msg); };
  const renderTab = () => w.SSMPDReception.render(host);
  w.SSMPDApp = { switchTab: t => { if (t === 'reception_services') renderTab(); } };
  renderTab(); await wait(() => q('[data-rx-section]'), 'reception screen');
  async function inAnotherSection() {
    const m = q('.rx-modal'); if (m) m.remove();
    if (!q('[data-rx-section="packages"]')) { const b = q('[data-rx-action="back"]'); if (b) b.click(); await wait(() => q('[data-rx-section="packages"]'), 'home'); }
    q('[data-rx-section="packages"]').click(); await sleep(450);
  }
  const S = w.SSMPDSearchDestinations, admin = w.SSMPDAuth.currentAdmin;
  const rows = S.catalog(admin, ['reception_services']).filter(r => r.rx && r.rx.action);
  assert.ok(rows.length >= 4, 'action destinations found: ' + rows.map(r => r.id).join(','));
  for (const r of rows) {
    assert.ok(TITLE[r.rx.action], 'expected window known for ' + r.id + ' (' + r.rx.action + ')');
    await inAnotherSection();
    assert.ok(S.open(r.id, admin, ['reception_services'], renderTab), 'opens ' + r.id);
    await wait(() => q('.rx-modal #rx-title'), r.id + ' → form window');
    assert.equal(q('.rx-modal #rx-title').textContent, TITLE[r.rx.action], r.id + ' opens its form, not just the page');
    assert.ok(q('.rx-modal .modal-close'), r.id + ' window has ✕'); q('.rx-modal .modal-close').click(); assert.ok(!q('.rx-modal'));
  }
  // «اسأل المساعد» → answer from «استخدام رصيد المريض» → «ودّيني هناك» opens the credit form
  w.SSMPDDashboardHelp = { loadData: () => Promise.resolve(), open() {} };
  w.SSMPDHelpData = { articles: [{ id: 'patient-credit-use', links: ['rx-credit', 'tab-reception_services'] }] };
  await inAnotherSection();
  await w.SSMPDStaffAssistant.mount(); q('[data-sa-fab]').click();
  const p = q('.sa-panel'); p.querySelector('[data-sa-input]').value = 'إزاي أستخدم رصيد المريض؟'; p.querySelector('[data-sa-send]').click();
  await wait(() => p.querySelector('[data-sa-open]'), 'answer with «ودّيني هناك»');
  assert.equal(p.querySelector('[data-sa-open]').getAttribute('data-sa-art'), 'patient-credit-use');
  p.querySelector('[data-sa-open]').click();
  await wait(() => q('.rx-modal #rx-title'), 'assistant → credit form');
  assert.equal(q('.rx-modal #rx-title').textContent, 'استخدام رصيد سابق للمريض', '«ودّيني هناك» opens the form itself');
  assert.ok(!q('.sa-panel'), 'assistant panel closed');
  // an article without a form link still opens just the tab (old behaviour)
  q('.rx-modal .modal-close').click(); w.SSMPDHelpData.articles.push({ id: 'plain', links: ['tab-reception_services'] });
  let switched = 0; w.SSMPDApp.switchTab = () => { switched++; };
  q('[data-sa-fab]').click(); const p2 = q('.sa-panel'); p2.querySelector('[data-sa-input]').value = 'سؤال'; p2.querySelector('[data-sa-send]').click();
  await wait(() => p2.querySelectorAll('[data-sa-open]').length, 'answer'); const btn = [...p2.querySelectorAll('[data-sa-open]')].pop(); btn.setAttribute('data-sa-art', 'plain'); btn.click();
  await wait(() => switched === 1, 'tab fallback');
  assert.deepEqual(errors, []);
  console.log('PASS action destinations (reception, live, slow screen, from another section): ' + rows.map(r => r.id + '→' + r.rx.action).join(', ') + ' each open their form with ✕; «اسأل المساعد» «ودّيني هناك» on «استخدام رصيد المريض» opens the credit form; no form link → tab as before.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
