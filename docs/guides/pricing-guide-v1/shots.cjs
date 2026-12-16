// «دليل الباكجز والأسعار وجهات التعاقد» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone
// screen with numbered call-outs, docs/guides/README.md). The REAL screens — الحسابات ← التسعير (render-accounting.js +
// accounting-shell.js), «باكج مخصوص لمريض» (reception-drawer.js + reception-custom-package.js), «الخدمات ولوائح الأسعار»
// (contract-price-workspace.js + price-list-governance.js) and «جهات التعاقد» (render-contracting-entities.js +
// contract-navigation.js) — with every stylesheet of index.html, at 390 × 844, scale 2. Same page.route pattern as
// docs/guides/hr-branches-guide-v1/shots.cjs; boots follow tests/custom-package-ui.cjs, tests/contract-price-tools-dom.cjs,
// tests/price-list-governance-dom.cjs and tests/contract-activation-dom.cjs.
// Test data only: fake names («طبيب تجربة 1», «جهة تجربة 1», «مريض تجربة 1», «موظف تجربة 1»), no patient, no network
// (every request is answered from the repo or refused), no live database. Writes <name>.png into .guide-out/pricing-src/shots/.
// Run from the repo root: node docs/guides/pricing-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'pricing-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [];
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }

// ── fake data (test names only)
const SERVICES = [
  { id: 's1', name: 'جلسة ليزر وجه', category: 'الليزر', base_price: 800, profit_margin_percent: 25, supplies_used: [], active: true, booking_enabled: true, booking_code: 'LZR-01', booking_department: 'الليزر', booking_minutes: 30 },
  { id: 's2', name: 'جلسة نضارة بشرة', category: 'الجلدية', base_price: 600, profit_margin_percent: 25, supplies_used: [], active: true, booking_enabled: true, booking_code: 'DRM-02', booking_department: 'الجلدية', booking_minutes: 45 },
  { id: 's3', name: 'كشف جلدية', category: 'الجلدية', base_price: 300, profit_margin_percent: 0, supplies_used: [], active: true, booking_enabled: true, booking_code: 'DRM-01', booking_department: 'الجلدية', booking_minutes: 15 },
];
const PACKAGES = [
  { id: 'p1', name: 'باكج تجربة 1 — ليزر 6 جلسات', services_included: [1, 2, 3, 4, 5, 6].map(v => ({ service_id: 's1', quantity: 1, visit_no: v })), profit_margin_percent: 0, booking_fixed_price: 4500, booking_enabled: true, booking_visits: 6, booking_validity_days: 150, booking_terms: 'ست جلسات ليزر وجه خلال خمس شهور', booking_min_first_percent: 25 },
  { id: 'p2', name: 'باكج تجربة 2 — نضارة 3 جلسات', services_included: [1, 2, 3].map(v => ({ service_id: 's2', quantity: 1, visit_no: v })), profit_margin_percent: 10, booking_fixed_price: null, booking_enabled: true, booking_visits: 3, booking_validity_days: 90, booking_terms: 'ثلاث جلسات نضارة خلال تلات شهور', booking_min_first_percent: 25 },
];
const DOCTOR_CONTRACTS = [{ id: 'k1', doctor_name: 'طبيب تجربة 1', doctor_key: 'DOC-T1', service_scope: 'LZR-01', fee_kind: 'percent', rate: 30, basis: 'performed', base_scope: 'service', deduction: 'none', valid_from: '2026-01-01', valid_to: '2026-12-31', reference: 'عقد تجربة 1' }];
const LISTS = [
  { id: 'L1', name: 'قائمة جهة تجربة 1', status: 'draft', created_by: 'me', can_edit: true, can_clone: true, revision: 3, version: 1, issue_year: 2026, application_year: 2026, list_kind: 'reference', mode: 'fixed', fallback: 'block', valid_from: '2026-01-01', valid_to: '2026-12-31', discount_percent: 0, discount_amount: 0 },
  { id: 'L2', name: 'قائمة جهة تجربة 2', status: 'pending', created_by: 'emp2', can_edit: false, can_clone: true, revision: 5, version: 1, issue_year: 2026, application_year: 2026, list_kind: 'reference', mode: 'fixed', fallback: 'block', valid_from: '2026-01-01', valid_to: '2026-12-31', discount_percent: 0, discount_amount: 0 },
];
const PL = {
  is_super: true, lists: LISTS,
  items: [{ id: 'i1', list_id: 'L1', service_id: 's1', fixed_price: 700, external_name: 'ليزر وجه', external_code: 'T-101', unit: 'جلسة' }, { id: 'i2', list_id: 'L2', service_id: 's3', fixed_price: 250, external_name: 'كشف جلدية', external_code: 'T-201', unit: 'كشف' }],
  sections: [], services: SERVICES.map(s => ({ id: s.id, name: s.name, canonical_code: s.booking_code, category: s.category, active: true })), aliases: [], proposals: [], editors: [],
  accounts: [{ id: 'me', name: 'موظف تجربة 1' }, { id: 'emp2', name: 'موظف تجربة 2' }],
  contracts: [{ id: 'K1', name: 'جهة تجربة 1 — عقد 2026', entity_id: 'E1', category: 'insurance', status: 'negotiating', price_list_id: 'L2', price_list_link_status: 'pending', price_list_link_revision: 1, price_list_terms: [] }],
};
const ENTITIES = [
  { entity_id: 'E1', entity_name: 'جهة تجربة 1', partner_code: 'CE-0001', category: 'insurance', contract_status: 'negotiating' },
  { entity_id: 'E2', entity_name: 'جهة تجربة 2', partner_code: 'CE-0002', category: 'insurance', contract_status: 'active' },
];
const CONTRACT = { id: 'K1', entity_id: 'E1', status: 'negotiating', agreement_date: null, start_date: '2027-01-01', end_date: '2027-12-31', discount_percent: 15, cashback_percent: 0, services: 'ليزر وجلدية', terms_notes: null, signed_by_name: null, signed_document_url: null, price_list_id: 'L2', price_list_link_status: 'pending', booking_billing_kind: 'insurer', booking_coverage: 80, booking_service_ids: ['s1'] };
const CPK = role => [
  { id: 'q1', status: 'pending', patient: 'مريض تجربة 1', file_no: 'P-2026-000901', patient_id: 'pA', doctor: 'طبيب تجربة 1', service: 'جلسة نضارة بشرة', visits: 6, price_per_visit: 800, list_price: 1000, total: 4800, off_percent: 20, validity_days: 120, note: '6 جلسات', requested_by: 'موظف تجربة 1', mine: role === 'reception' },
  { id: 'q2', status: 'approved', patient: 'مريض تجربة 2', file_no: 'P-2026-000902', patient_id: 'pB', doctor: 'طبيب تجربة 1', service: 'جلسة ليزر وجه', visits: 4, price_per_visit: 1200, list_price: 1500, total: 4800, off_percent: 20, validity_days: 90, note: '', requested_by: 'موظف تجربة 1', mine: role === 'reception', review_note: 'تمام' },
];

// one stub for every screen: SSMPDDb answers from the fake data above, nothing leaves the page
function stubs(role) {
  return `window.SSMPD_CONFIG={};window.SSMPDToast={show(){},error(){},success(){}};window.prompt=()=>'السعر أقل من المسموح';
window.SSMPDAuth={currentAdmin:{id:'me',name:'موظف تجربة 1',role:${JSON.stringify(role)},roles:[${JSON.stringify(role)}]}};
window.SV=${JSON.stringify(SERVICES)};window.PK=${JSON.stringify(PACKAGES)};window.DC=${JSON.stringify(DOCTOR_CONTRACTS)};window.PL=${JSON.stringify(PL)};
window.ENT=${JSON.stringify(ENTITIES)};window.CON=${JSON.stringify(CONTRACT)};window.CPK=${JSON.stringify(CPK(role))};
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},
  listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:JSON.parse(JSON.stringify(SV))}),listPricingPackages:async()=>({data:JSON.parse(JSON.stringify(PK))}),
  receptionCatalogIssues:async()=>[],pricingDoctorContracts:async()=>({data:DC}),savePricingPackage:async()=>({}),savePricingService:async()=>({}),
  listContractingEntities:async()=>JSON.parse(JSON.stringify(ENT)),
  getContractingEntityDetails:async id=>({entity:{id,name:'جهة تجربة 1',category:'insurance',entity_type:'other',partner_code:'CE-0001'},contracts:[JSON.parse(JSON.stringify(CON))],finance:[],contacts:[],activities:[]}),
  activateContractingEntityContract:async()=>({}),
  client:{rpc:async(n,a)=>{a=a||{};
    if(n==='price_lists_workspace')return {data:JSON.parse(JSON.stringify(PL)),error:null};
    if(n==='price_import_workspace')return {data:{batches:[],audit:[]},error:null};
    if(n==='clinic_reception_custom_package'){if(a.p_action==='list')return {data:{can_review:${JSON.stringify(role !== 'reception')},items:CPK},error:null};return {data:{id:'q9',status:'pending'},error:null};}
    return {data:null,error:null};},
  from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,single:()=>q,maybeSingle:async()=>({data:null}),then:(f,r)=>Promise.resolve({data:[],error:null}).then(f,r)};return q;}}};`;
}

async function shot(page, name, marks, fn) {
  try {
    if (fn) await fn();
    await page.waitForTimeout(350); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    // every mark must be fully on screen and not under a sticky header / modal edge
    const hidden = await page.evaluate(ms => ms.filter(m => { const el = Array.from(document.querySelectorAll(m.sel)).filter(e => e.getClientRects().length)[m.nth || 0];
      const r = el.getBoundingClientRect(); if (r.top < 0 || r.bottom > innerHeight || r.left < 0 || r.right > innerWidth) return true;
      const pts = [[r.left + r.width / 2, r.top + 3], [r.left + r.width / 2, r.bottom - 3]];
      return pts.some(([x, y]) => { const h = document.elementsFromPoint(x, y).find(e => !e.hasAttribute('data-gk')); return !h || !(h === el || el.contains(h) || h.contains(el) || (el.labels && [...el.labels].includes(h))); });
    }).map(m => m.n), marks || []);
    if (hidden.length) throw new Error('mark off screen or covered: ' + hidden.join(', '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
const view = (page, h) => page.setViewportSize({ width: W, height: Math.min(h || H, 1150) }); // never taller than 1150: an 88mm picture would split across two A4 pages
const center = (page, sel, nth) => page.locator(sel).nth(nth || 0).evaluate(e => e.scrollIntoView({ block: 'center' }));
const top = (page, sel) => page.locator(sel).first().evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -90); });
const set = (page, sel, value) => page.locator(sel).first().evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }, value);
const tick = (page, sel) => page.locator(sel).first().evaluate(el => { el.checked = true; el.dispatchEvent(new Event('change', { bubbles: true })); });
const click = (page, sel) => page.locator(sel).first().evaluate(b => b.click()); // also reaches buttons inside closed dropdowns

async function open(browser, host, role, scripts, body, pre) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('**/*', r => { const u = new URL(r.request().url());
    if (u.host !== host) return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + body + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: stubs(role) + (pre || '') });
  for (const s of scripts) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
  page.errors = errors; return page;
}
const VIEW = '<div id="app-root"><main class="view" id="view-container" style="padding:12px"></main></div>';
const PRICE_JS = ['latin-digits', 'money-format', 'roles', 'hr/workforce-prices', 'contracts/price-import-reader', 'reception/service-mapping-review', 'contracts/price-list-governance', 'reception/service-search-picker', 'contracts/contract-price-workspace'];

// ── A. الباكدجات + الخدمات (الحسابات ← التسعير)
async function accounting(browser) {
  const page = await open(browser, 'gprc-acc.test', 'super_admin', ['latin-digits', 'money-format', 'roles', 'finance/accounts-cards', 'finance/accounting-shell', 'finance/render-accounting'], VIEW);
  await page.evaluate(() => SSMPDRenderAccounting.render(document.getElementById('view-container')));
  await page.waitForSelector('[data-acs-open]'); await page.waitForTimeout(800);
  await shot(page, 'pkg-menu', [{ sel: '[data-acs-go="packages"]', n: 1 }, { sel: '[data-acs-go="services"]', n: 2 }], () => click(page, '[data-acs-open]'));
  await click(page, '[data-acs-go="packages"]'); await page.waitForSelector('#acc-add-package'); await page.waitForTimeout(500);
  await shot(page, 'pkg-list', [{ sel: '#acc-add-package', n: 1 }, { sel: '[data-edit-package]', n: 2 }],
    async () => { await view(page, 1150); await page.locator('#acc-add-package').evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -20); }); });
  await view(page);
  await click(page, '#acc-add-package'); await page.waitForSelector('#pk-name');
  await page.fill('#pk-name', 'باكج تجربة 3 — نضارة 4 جلسات'); await click(page, '#pk-mode-fixed'); await set(page, '#pk-fixed', '2000');
  await shot(page, 'pkg-form-price', [{ sel: '#pk-name', n: 1 }, { sel: '[data-pk-price] .acc-price-seg', n: 2 }, { sel: '#pk-fixed', n: 3 }], () => top(page, '#pk-name'));
  await tick(page, '#pk-booking'); await set(page, '#pk-visits', '4'); await click(page, '[data-pk-days="120"]');
  await set(page, '#pk-terms', 'أربع جلسات نضارة بشرة خلال أربع شهور');
  await shot(page, 'pkg-form-visits', [{ sel: '#pk-booking', n: 1, pad: 6 }, { sel: '#pk-variable', n: 2, pad: 6 }, { sel: '#pk-conditional', n: 3, pad: 6 }, { sel: '#pk-visits', n: 4 }, { sel: '#pk-validity', n: 5 }],
    () => center(page, '#pk-variable')); // the three ticks are inline labels that wrap: mark the boxes, not the labels
  await set(page, '#pk-sell-from', '2026-12-20'); await set(page, '#pk-sell-until', '2027-01-31');
  await shot(page, 'pkg-form-offer', [{ sel: '#pk-sell-from', n: 1 }, { sel: '#pk-sell-until', n: 2 }, { sel: '#pk-min-first', n: 3 }], () => top(page, '[data-pk-offer]'));
  for (let v = 1; v <= 4; v++) { await click(page, '#pk-add-line'); await set(page, '.acc-line-row:last-child [data-line-visit]', String(v)); await set(page, '.acc-line-row:last-child [data-line-service]', 's2'); }
  await shot(page, 'pkg-form-services', [{ sel: '#pk-add-line', n: 1 }, { sel: '.acc-line-row', n: 2 }, { sel: '#pk-totals', n: 3 }, { sel: '#pk-save', n: 4 }], () => center(page, '#pk-add-line'));
  await page.evaluate(() => document.querySelectorAll('.modal-backdrop').forEach(m => m.remove()));
  // services
  await click(page, '[data-acs-open]'); await click(page, '[data-acs-go="services"]'); await page.waitForSelector('#acc-add-service'); await page.waitForTimeout(500);
  await shot(page, 'svc-list', [{ sel: '#acc-add-service', n: 1 }, { sel: '[data-edit-service]', n: 2 }],
    async () => { await view(page, 1150); await page.locator('#acc-add-service').evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -20); }); });
  await view(page);
  await click(page, '#acc-add-service'); await page.waitForSelector('#sv-name');
  await page.fill('#sv-name', 'خدمة تجربة 1 — تنظيف بشرة'); await set(page, '#sv-category', 'الجلدية'); await set(page, '#sv-price', '500'); await set(page, '#sv-margin', '20');
  await page.waitForFunction(() => !document.querySelector('#sv-contract').disabled);
  await shot(page, 'svc-form-1', [{ sel: '#sv-name', n: 1 }, { sel: '#sv-category', n: 2 }, { sel: '#sv-contract', n: 3 }, { sel: '#sv-price', n: 4 }, { sel: '#sv-margin', n: 5 }], () => top(page, '#sv-name'));
  await tick(page, '#sv-booking'); await set(page, '#sv-code', 'DRM-05'); await set(page, '#sv-department', 'الجلدية'); await set(page, '#sv-minutes', '45');
  await shot(page, 'svc-form-2', [{ sel: 'label:has(#sv-booking)', n: 1 }, { sel: '#sv-code', n: 2 }, { sel: '#sv-department', n: 3 }, { sel: '#sv-minutes', n: 4 }, { sel: '#sv-save', n: 5 }],
    async () => { await view(page, 1150); await page.locator('#sv-save').evaluate(e => e.scrollIntoView({ block: 'end' })); });
  await view(page);
  if (page.errors.length) console.log('accounting errors', page.errors.slice(0, 5));
  await page.close();
}

// ── B. باكج مخصوص لمريض (الاستقبال يطلب، الإدارة توافق)
async function customPackage(browser, role) {
  // roles + «تشغيل اليوم» context exactly as tests/custom-package-ui.cjs, set before the scripts load
  const pre = `window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf(${JSON.stringify(role)})>=0,hasRole:(a,r)=>r===${JSON.stringify(role)},rolesOf:()=>[${JSON.stringify(role)}],canSeeTab:()=>true};
window.SSMPDTodayOps={ready:()=>true,context:()=>({workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},
  patients:[{id:'pA',name:'مريض تجربة 1',file_no:'P-2026-000901'},{id:'pB',name:'مريض تجربة 2',file_no:'P-2026-000902'}],
  providers:[{id:'d1',name:'طبيب تجربة 1'}],
  services:[{id:'s2',name:'جلسة نضارة بشرة',department:'الجلدية',price:1000,active:true},{id:'s9',name:'تحليل تجربة',department:'التحاليل',price:200,active:true},{id:'s1',name:'جلسة ليزر وجه',department:'الليزر',price:1500,active:true}]}})};`;
  const page = await open(browser, 'gprc-cpk-' + role.replace('_', '-') + '.test', role, ['reception/reception-drawer', 'reception/reception-custom-package'], VIEW, pre);
  await page.evaluate(() => document.body.classList.add('calm'));
  if (role === 'reception') {
    await page.evaluate(() => SSMPDReceptionDrawer.want()); await page.waitForSelector('[data-rd-go="custompkg"]');
    await shot(page, 'cpk-open', [{ sel: '[data-rd-go="custompkg"]', n: 1 }], () => center(page, '[data-rd-go="custompkg"]'));
    await click(page, '[data-rd-go="custompkg"]'); await page.waitForSelector('[data-cpk] [data-cpk-form]');
    await page.selectOption('[data-cpk] select[name=patient_id]', 'pA'); await page.selectOption('[data-cpk] select[name=provider_id]', 'd1'); await page.selectOption('[data-cpk] select[name=service_id]', 's2');
    await set(page, '[data-cpk] input[name=price_per_visit]', '800'); await set(page, '[data-cpk] input[name=first_percent]', '100'); await set(page, '[data-cpk] input[name=upfront_discount]', '10');
    await set(page, '[data-cpk] input[name=note]', 'طبيب تجربة 1: 6 جلسات');
    await shot(page, 'cpk-form-1', [{ sel: '[data-cpk] select[name=patient_id]', n: 1 }, { sel: '[data-cpk] select[name=provider_id]', n: 2 }, { sel: '[data-cpk] select[name=service_id]', n: 3 }, { sel: '[data-cpk] .cpk-row', n: 4 }],
      () => center(page, '[data-cpk] select[name=provider_id]'));
    await shot(page, 'cpk-form-2', [{ sel: '[data-cpk] .cpk-row', nth: 1, n: 1 }, { sel: '[data-cpk-sum]', n: 2 }, { sel: '[data-cpk] input[name=note]', n: 3 }, { sel: '[data-cpk] [type=submit]', n: 4 }],
      () => center(page, '[data-cpk-sum]'));
    await click(page, '[data-cpk-tab="list"]'); await page.waitForSelector('[data-cpk-wd]');
    await shot(page, 'cpk-list-mine', [{ sel: '[data-cpk-wd]', n: 1 }, { sel: '.st-approved .cpk-st', n: 2 }], () => center(page, '[data-cpk-wd]'));
  } else {
    await page.evaluate(() => SSMPDCustomPackage.open('list')); await page.waitForSelector('[data-cpk-ok]');
    await shot(page, 'cpk-list-mgr', [{ sel: '[data-cpk-ok]', n: 1 }, { sel: '[data-cpk-no]', n: 2 }], () => center(page, '[data-cpk-ok]'));
  }
  if (page.errors.length) console.log('custom package errors', role, page.errors.slice(0, 5));
  await page.close();
}

// ── C. الخدمات ولوائح الأسعار (قوائم الأسعار، الإرسال للاعتماد، الاعتماد، ربط قائمة بعقد)
async function priceLists(browser) {
  const page = await open(browser, 'gprc-pl.test', 'super_admin', PRICE_JS, VIEW);
  const render = () => page.evaluate(() => { const el = document.getElementById('view-container'); el.innerHTML = ''; SSMPDPriceLists.render(el); });
  await render(); await page.waitForSelector('[data-pi="open"]'); await page.waitForTimeout(400);
  await shot(page, 'pl-list', [{ sel: '[data-pi="new"]', n: 1 }, { sel: '.wn-price-tools .wn-dropdown-trigger', n: 2 }, { sel: '[data-pi="open"]', n: 3 }], () => page.evaluate(() => scrollTo(0, 0)));
  await click(page, '[data-pi="open"][data-id="L1"]'); await page.waitForSelector('[data-detail-primary] [data-pi="submit"]'); await page.waitForTimeout(400);
  await shot(page, 'pl-draft', [{ sel: '[data-detail-primary] > .wn-dropdown-trigger', n: 1 }, { sel: '[data-detail-primary] > .wn-dropdown-trigger', nth: 1, n: 2 }, { sel: '[data-detail-primary] [data-pi="submit"]', n: 3 }],
    () => top(page, '.wn-price-title'));
  await click(page, '[data-pi="add-service"]'); await page.waitForSelector('.wp-modal [name=fixed_price]');
  await set(page, '.wp-modal [name=fixed_price]', '650'); await set(page, '.wp-modal [name=external_name]', 'نضارة بشرة'); await set(page, '.wp-modal [name=external_code]', 'T-102');
  await shot(page, 'pl-item', [{ sel: '.wp-modal [data-picker-search]', n: 1 }, { sel: '.wp-modal [name=fixed_price]', n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }],
    async () => { await view(page, 1150); await page.locator('.wp-modal [type=submit]').evaluate(e => e.scrollIntoView({ block: 'end' })); });
  await view(page);
  await page.evaluate(() => document.querySelectorAll('.wp-overlay').forEach(m => m.remove()));
  await render(); await page.waitForTimeout(300);
  if (await page.locator('[data-pi="close"]').count()) { await click(page, '[data-pi="close"]'); await page.waitForTimeout(300); }
  await click(page, '[data-pi="open"][data-id="L2"]'); await page.waitForSelector('[data-detail-primary] [data-pi="review"]'); await page.waitForTimeout(400);
  await shot(page, 'pl-review', [{ sel: '[data-detail-primary] [data-pi="review"]', n: 1 }], () => top(page, '.wn-price-title'));
  await click(page, '[data-detail-primary] [data-pi="review"]'); await page.waitForSelector('.wp-modal [name=review_note]');
  await set(page, '.wp-modal [name=review_note]', 'الأسعار مطابقة للعقد');
  await shot(page, 'pl-review-form', [{ sel: '.wp-modal [name=decision]', n: 1 }, { sel: '.wp-modal [name=review_note]', n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }], () => center(page, '.wp-modal [name=review_note]'));
  await page.evaluate(() => document.querySelectorAll('.wp-overlay').forEach(m => m.remove()));
  // ربط قائمة بعقد (the button lives in «خيارات القوائم» — opened without the popup, which would sit above the marks)
  if (await page.locator('[data-pi="close"]').count()) { await click(page, '[data-pi="close"]'); await page.waitForTimeout(300); }
  await click(page, '[data-pi="contract-links"]'); await page.waitForSelector('.wp-modal [name=contract_id]');
  await shot(page, 'ce-link', [{ sel: '.wp-modal [name=contract_id]', n: 1 }, { sel: '.wp-modal [name=list_id]', n: 2 }, { sel: '.wp-modal [data-add-term]', n: 3 }, { sel: '.wp-modal [type=submit]', n: 4 }, { sel: '.wp-modal [data-approve-link]', n: 5 }],
    async () => { await view(page, 1150); await page.locator('.wp-modal [data-add-term]').evaluate(e => e.scrollIntoView({ block: 'center' })); });
  await view(page);
  if (page.errors.length) console.log('price lists errors', page.errors.slice(0, 5));
  await page.close();
}

// ── D. جهات التعاقد (إضافة جهة، العقد، تفعيل العقد)
async function entities(browser) {
  const page = await open(browser, 'gprc-ce.test', 'super_admin', PRICE_JS.concat(['select-search', 'contracts/contract-price-rules', 'contracts/render-contracting-entities', 'contracts/contract-navigation']), VIEW,
    // the partnership hub (contracting-partnerships.js) needs its own RPCs; an empty one keeps «تعذر تحميل تفاصيل الشراكة» off the picture
    'window.SSMPDContractingPartnerships={renderInline(){}};');
  await page.evaluate(() => SSMPDRenderContractingEntities.render(document.getElementById('view-container')));
  await page.waitForSelector('[data-open]'); await page.waitForTimeout(600);
  await shot(page, 'ce-list', [{ sel: '#ce-new', n: 1 }, { sel: '.wn-entity-link[data-open]', n: 2 }], async () => { await view(page, 1150); await page.evaluate(() => scrollTo(0, 0)); });
  await view(page);
  await click(page, '#ce-new'); await page.waitForSelector('#ce-name');
  await page.fill('#ce-name', 'جهة تجربة 3');
  const fold = 'details.wn-fold:has(#ce-start)';
  await shot(page, 'ce-new-1', [{ sel: '#ce-name', n: 1 }, { sel: '#ce-category', n: 2 }, { sel: '#ce-type', n: 3 }, { sel: fold + ' > summary', n: 4 }], () => top(page, '#ce-name'));
  await page.locator(fold).evaluate(d => { d.open = true; });
  await set(page, '#ce-start', '2027-01-01'); await set(page, '#ce-end', '2027-12-31'); await set(page, '#ce-discount', '15');
  await shot(page, 'ce-new-2', [{ sel: '#ce-start', n: 1 }, { sel: '#ce-end', n: 2 }, { sel: '#ce-status', n: 3 }, { sel: '#ce-discount', n: 4 }, { sel: '#ce-save', n: 5 }],
    async () => { await view(page, 1150); await page.locator('#ce-save').evaluate(e => e.scrollIntoView({ block: 'end' })); });
  await view(page);
  await page.evaluate(() => document.querySelectorAll('.modal-backdrop:not(.wn-inline-file)').forEach(m => m.remove()));
  await click(page, '.wn-entity-link[data-open="E1"]'); await page.waitForSelector('[data-activate-contract]', { state: 'attached' }); await page.waitForTimeout(400);
  await page.evaluate(() => { const s = document.querySelector('.wn-mobile-file select'); if (s) { s.value = 'contracts'; s.dispatchEvent(new Event('change', { bubbles: true })); }
    document.querySelectorAll('[data-ce-file-panel="contracts"] details').forEach(d => { d.open = true; }); });
  await page.waitForTimeout(300);
  await shot(page, 'ce-contract', [{ sel: '[data-edit-contract]', n: 1 }, { sel: '[data-activate-contract]', n: 2 }], () => center(page, '[data-activate-contract]'));
  await click(page, '[data-edit-contract]'); await page.waitForSelector('#cee-form'); await page.waitForTimeout(400);
  await page.evaluate(() => document.querySelectorAll('#cee-form details.wn-fold').forEach(d => { d.open = d.contains(document.querySelector('#cee-booking-kind')); }));
  await shot(page, 'ce-contract-edit', [{ sel: '#cee-form details.wn-fold > summary', n: 1 }, { sel: '#cee-booking-kind', n: 2 }, { sel: '#cee-booking-coverage', n: 3 }, { sel: '#cee-form [data-contract-services]', n: 4 }, { sel: '#cee-save', n: 5 }],
    async () => { await view(page, 1150); await page.locator('#cee-save').evaluate(e => e.scrollIntoView({ block: 'end' })); });
  await view(page);
  if (page.errors.length) console.log('entities errors', page.errors.slice(0, 5));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try {
    for (const [name, fn] of [['accounting', () => accounting(browser)], ['custom-reception', () => customPackage(browser, 'reception')], ['custom-manager', () => customPackage(browser, 'general_manager')],
      ['price-lists', () => priceLists(browser)], ['entities', () => entities(browser)]]) {
      try { await fn(); } catch (e) { failed.push(name + ' (boot): ' + e.message.split('\n')[0]); console.log('FAIL boot', name, e.message.split('\n')[0]); }
    }
  } finally { await browser.close(); }
  if (failed.length) { console.log('\nFAILED:\n' + failed.join('\n')); process.exit(1); }
  console.log('all shots ok → ' + OUT);
})();
