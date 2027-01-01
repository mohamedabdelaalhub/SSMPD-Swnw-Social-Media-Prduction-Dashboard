// «دليل المحاسب: أتعاب الأطباء والموردين» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone
// screen with numbered call-outs, docs/guides/README.md). The REAL screens with every stylesheet of index.html, at 390 × 844, scale 2:
//   A. الحسابات ← «أقسام الحسابات» (render-accounting.js + accounting-shell.js) — the menu only;
//   B. the finance workspace inside the accounting shell (.acs), exactly as tests/doctor-accounts-v2-ui.cjs and
//      tests/doctor-contracts-v2-ui.cjs boot it: «عقود الأطباء والموظفين» (doctor-contracts-v2.js + finance-doctors.js),
//      «حساب الأطباء» (finance-doctor-accounts.js), «اصرف» (finance-doctor-dues.js), «طلبات الصرف» (finance-treasury.js) and
//      «الموردين» (finance-suppliers.js), once as an accountant (create only) and once as a financial manager (create + review).
// Same page.route pattern as docs/guides/pricing-guide-v1/shots.cjs.
// Test data only: fake names («طبيب تجربة 1», «مورد تجربة 1», «مريض تجربة 1», «موظف تجربة 1»), no patient, no network (every request is
// answered from the repo or refused), no live database. Writes <name>.png into .guide-out/accountant-src/shots/.
// Run from the repo root: node docs/guides/accountant-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'accountant-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [];
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }

// ── fake data (test names only)
const TODAY = '2026-12-16';
const C = (id, key, name, o) => Object.assign({ id, doctor_key: key, doctor_name: name, service_scope: 'LZR-01', valid_from: '2026-01-01', valid_to: '2027-06-30', rate: 30, fee_kind: 'percent',
  base_scope: 'service', deduction: 'none', basis: 'performed', status: 'active', reference: 'عقد تجربة', created_by: 'emp2', created_at: '2026-01-01T09:00:00Z' }, o || {});
const CONTRACTS = [
  C('c1', 'EMP-T1', 'طبيب تجربة 1'),
  C('c2', 'EMP-T1', 'طبيب تجربة 1', { service_scope: 'قسم:الجلدية', rate: 25 }),
  C('c4', 'EMP-T4', 'طبيب تجربة 4', { service_scope: 'DRM-01', rate: 40 }),
  C('c3', 'EMP-T2', 'طبيب تجربة 2', { status: 'pending', service_scope: 'DRM-02', rate: 35, created_at: '2026-12-15T09:00:00Z' }), // filed by «موظف تجربة 2», not by me
];
const COUNTS = { total: 4, by_status: { active: 3, pending: 1 }, doctors: 3, doctors_active: 2, active_now: 3, ending_30: 0, today: TODAY, test_keys: [] };
const SIG = { contracts: { c1: { state: 'accepted', at: '2026-01-02' }, c2: { state: 'accepted', at: '2026-01-02' }, c4: { state: 'accepted', at: '2026-01-02' } }, compliance: {}, consents: {} };
const HR = { people: [
  { person_id: 'hr1', full_name: 'طبيب تجربة 1', contract_key: 'EMP-T1', department: 'الليزر', job_title: 'أخصائي', kind: 'doctor', status: 'active', needs_contract: false },
  { person_id: 'hr2', full_name: 'طبيب تجربة 2', contract_key: 'EMP-T2', department: 'الجلدية', job_title: 'أخصائي', kind: 'doctor', status: 'active', needs_contract: false },
  { person_id: 'hr3', full_name: 'طبيب تجربة 3', contract_key: 'EMP-T3', department: 'الجلدية', job_title: 'أخصائي', kind: 'doctor', status: 'active', needs_contract: true },
  { person_id: 'hr4', full_name: 'طبيب تجربة 4', contract_key: 'EMP-T4', department: 'الجلدية', job_title: 'استشاري', kind: 'doctor', status: 'active', needs_contract: false }] };
const ACC = { doctors: [
  { doctor_key: 'EMP-T1', doctor_name: 'طبيب تجربة 1', has_active_contract: true, payable_now: 3600, waiting: 900, waiting_invoices: 1, paid_out: 2000, pending_payouts: 0 },
  { doctor_key: 'EMP-T4', doctor_name: 'طبيب تجربة 4', has_active_contract: true, payable_now: 1200, waiting: 0, waiting_invoices: 0, paid_out: 0, pending_payouts: 0 }] };
const inv = (n, day, pat, amount, collected, st, o) => Object.assign({ invoice_id: 'i' + n, date: '2026-12-' + day, reference: 'INV-T-' + n, patient_ref: 'P-T-000' + n.slice(-1), patient_name: pat,
  lines: [{ service_name: 'جلسة ليزر وجه', service_code: 'LZR-01', amount, rate: 30 }], fee: amount * 0.3, net: amount, collected, dues_status: st, selectable: st === 'payable', source: 'reception' }, o || {});
const DUES = {
  has_active_contract: true,
  invoices: [inv('1001', '02', 'مريض تجربة 1', 3000, 3000, 'payable'), inv('1002', '05', 'مريض تجربة 2', 4000, 4000, 'payable'), inv('1003', '09', 'مريض تجربة 3', 5000, 5000, 'payable'),
    inv('1004', '12', 'مريض تجربة 4', 3000, 1000, 'waiting_patient', { patient_open: 2000, insurer_open: 0 }), inv('0990', '01', 'مريض تجربة 5', 6667, 6667, 'paid_out', { fee: 2000 })],
  uncovered: [], summary: { balance: 4500, paid_out: 2000 },
  dues: { payable_total: 3600, waiting_total: 900, payable_now: 3600, pending_payouts: 0, available_now: 3600 } };
const PAYOUTS = [
  { id: 'pay-0', doctor_key: 'EMP-T1', gross: 2000, withheld: 0, reference: 'TRF-T-000', status: 'approved', created_by: 'emp2' },
  { id: 'pay-1', doctor_key: 'EMP-T1', gross: 3600, withheld: 0, reference: 'TRF-T-001', status: 'pending', created_by: 'emp2' }];
const DISB = [
  { id: 'pay-1', kind: 'doctor_payment', amount: 3600, reference: 'TRF-T-001', reason: 'أتعاب الطبيب طبيب تجربة 1', created_by: 'emp2', creator_name: 'موظف تجربة 2', created_at: '2026-12-16T10:15:00Z',
    status: 'pending', review_action: 'doctor-payout-review', details: { method: 'bank', gross: 3600, withheld: 0, from: '2025-12-16', to: TODAY } },
  { id: 'sp-1', kind: 'supplier_payment', amount: 5000, reference: 'CHQ-T-77', reason: 'سداد مورد تجربة 1', created_by: 'emp2', creator_name: 'موظف تجربة 2', created_at: '2026-12-14T09:00:00Z',
    status: 'approved', review_note: 'المستند مطابق', review_action: 'supplier-review', details: { method: 'bank' } }];
const SUP = {
  suppliers: [{ id: 'sup-1', name: 'مورد تجربة 1', balance: 12500 }, { id: 'sup-2', name: 'مورد تجربة 2', balance: -800 }, { id: 'sup-3', name: 'مورد تجربة 3', balance: 0 }],
  supplier_invoices: [{ supplier_name: 'مورد تجربة 1', reference: 'INV-S-501', invoice_date: '2026-12-10', invoice_total: 7500 }],
  supplier_actions: [{ id: 'sa-1', kind: 'supplier_return', amount: 80, quantity: 2, reference: 'RET-T-01', note: 'عبوتين تالفين', status: 'pending', created_by: 'emp2' }],
  purchase_orders: [{ id: 'po000001-aaaa-bbbb', supplier_name: 'مورد تجربة 1', lines: [{ item_id: 'it1', name: 'صنف تجربة 1 — جل تبريد', quantity: 10, received_quantity: 0, requested_unit_cost: 40,
    package_cost: 40, units_per_pack: 1, lot_number: '', track_lots: false, lot_code_missing: false, production_date: null, shelf_life_months: null, expiry_date: null }] }],
  stock_receipts: [{ id: 'rc1', item_name: 'صنف تجربة 1 — جل تبريد', quantity: 10 }], stock_sales: [] };

// one stub for every screen: SSMPDDb answers from the fake data above, nothing leaves the page
function stubs(role) {
  const review = role !== 'accountant';
  return `window.SSMPD_CONFIG={};window.SSMPDToast={show(){},error(){},success(){}};
window.SSMPDAuth={currentAdmin:{id:'me',name:'موظف تجربة 1',role:${JSON.stringify(role)},roles:[${JSON.stringify(role)}]}};
window.SSMPDBranches={context:()=>({branches:[{id:'b1',name_ar:'فرع تجربة 1'}],active_branch_id:'b1'})};
const CT=${JSON.stringify(CONTRACTS)},COUNTS=${JSON.stringify(COUNTS)},SIG=${JSON.stringify(SIG)},HR=${JSON.stringify(HR)},ACC=${JSON.stringify(ACC)},DUES=${JSON.stringify(DUES)},
  PAYOUTS=${JSON.stringify(PAYOUTS)},DISB=${JSON.stringify(DISB)},SUP=${JSON.stringify(SUP)},J=x=>JSON.parse(JSON.stringify(x));
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},
  financeSnapshot:async()=>Object.assign({today:'${TODAY}',me:'me',can_create:true,can_review:${review},can_receive:true,doctor_contracts:J(CT),invoices:[],payments:[],requests:[],disbursements:J(DISB),
    trial:[],entries:[],audit:[],registers:[],shifts:[],active_shifts:[{id:'sh1',register_name:'خزينة تجربة 1'}],doctor_allocations:[],doctor_payouts:J(PAYOUTS),doctor_balances:[],stock_catalog:[],people:[],
    channel_rules:[],channel_payables:[],channel_allocations:[]},J(SUP)),
  financeDoctorContractsAll:async()=>Object.assign({contracts:J(CT)},COUNTS),financeDoctorAccounts:async()=>J(ACC),financeHrStaff:async()=>J(HR),
  financeContractServices:async()=>[{code:'LZR-01',name:'جلسة ليزر وجه'},{code:'DRM-01',name:'كشف جلدية'},{code:'DRM-02',name:'جلسة نضارة بشرة'}],
  financeContractDepartments:async()=>['الجلدية','الليزر'],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
  financeDoctorCommand:async()=>({}),financeDoctorStatement:async()=>({summary:{},invoices:[]}),financeDoctorDues:async()=>J(DUES),
  financePayoutInvoices:async()=>'p-full',financePayoutPartial:async()=>'p-part',financePayoutReceipt:async()=>({}),
  financePayoutCash:async()=>({shift_id:'sh1',register_name:'خزينة تجربة 1',open:true,cash:2500,reserved:0,available:2500}),
  financeSupplierCommand:async()=>({}),financeSupplierReceive:async()=>({}),
  listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>[],pricingDoctorContracts:async()=>({data:[]}),
  client:{rpc:async(n)=>n==='clinic_finance_contract_signature_status'?{data:J(SIG),error:null}:{data:null,error:null},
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
      if (!el) return true;
      const r = el.getBoundingClientRect(); if (r.top < 0 || r.bottom > innerHeight || r.left < 0 || r.right > innerWidth) return true;
      const pts = [[r.left + r.width / 2, r.top + 3], [r.left + r.width / 2, r.bottom - 3]];
      return pts.some(([x, y]) => { const h = document.elementsFromPoint(x, y).find(e => !e.hasAttribute('data-gk')); return !h || !(h === el || el.contains(h) || h.contains(el) || (el.labels && [...el.labels].includes(h))); });
    }).map(m => m.n), marks || []);
    if (hidden.length) {
      // say WHY, so the next fix isn't a guess: where each failing mark sits and what lies on top of it; keep the frame as FAIL-<name>.png
      const why = await page.evaluate(ms => ms.filter(m => m.bad).map(m => { const el = Array.from(document.querySelectorAll(m.sel)).filter(e => e.getClientRects().length)[m.nth || 0];
        if (!el) return m.n + ': gone'; const r = el.getBoundingClientRect(), d = e => e ? e.tagName.toLowerCase() + (e.id ? '#' + e.id : '') + (e.className && e.className.baseVal == null ? '.' + String(e.className).trim().split(/\s+/).join('.') : '') : 'none';
        const at = document.elementsFromPoint(r.left + r.width / 2, r.top + 3).find(e => !e.hasAttribute('data-gk'));
        let p = el.parentElement, clip = ''; while (p && p !== document.body) { const cs = getComputedStyle(p); if (/(auto|scroll|hidden|clip)/.test(cs.overflow + cs.overflowX + cs.overflowY)) { const pr = p.getBoundingClientRect(); clip = d(p) + ' [' + [pr.left, pr.top, pr.right, pr.bottom].map(Math.round) + ']';
          const wide = Array.from(p.querySelectorAll('*')).filter(x => x.getBoundingClientRect().width > innerWidth + 1 && !Array.from(x.children).some(c => c.getBoundingClientRect().width > innerWidth + 1))[0];
          if (wide) clip += ' widest ' + d(wide) + ' w' + Math.round(wide.getBoundingClientRect().width); break; } p = p.parentElement; }
        return m.n + ': rect [' + [r.left, r.top, r.right, r.bottom].map(Math.round) + '] view ' + innerWidth + 'x' + innerHeight + ' scrollY ' + Math.round(scrollY) + ' top-el ' + d(at) + (clip ? ' clip-parent ' + clip : '');
      }), (marks || []).map(m => Object.assign({}, m, { bad: hidden.includes(m.n) })));
      await page.screenshot({ path: path.join(OUT, 'FAIL-' + name + '.png') }).catch(() => {});
      throw new Error('mark off screen or covered: ' + hidden.join(', ') + ' — ' + why.join(' | '));
    }
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); await unhide(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); await unhide(page).catch(() => {}); }
}
const view = (page, h) => page.setViewportSize({ width: W, height: Math.min(h || H, 1150) }); // never taller than 1150: an 88mm picture would split across two A4 pages
const center = (page, sel, nth) => page.locator(sel).nth(nth || 0).evaluate(e => e.scrollIntoView({ block: 'center' }));
const top = (page, sel) => page.locator(sel).first().evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -90); });
const end = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'end' }));
const set = (page, sel, value) => page.locator(sel).first().evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }, value);
const tick = (page, sel) => page.locator(sel).first().evaluate(el => { el.checked = true; el.dispatchEvent(new Event('change', { bubbles: true })); });
const click = (page, sel) => page.locator(sel).first().evaluate(b => b.click()); // also reaches buttons inside closed dropdowns
// first VISIBLE match of each selector: bring it in (also inside sideways-scrolling tables), then centre the group on screen
const fit = (page, sels) => page.evaluate(ss => {
  const els = ss.map(s => Array.from(document.querySelectorAll(s)).find(e => e.getClientRects().length)).filter(Boolean);
  els.forEach(e => e.scrollIntoView({ block: 'nearest', inline: 'nearest' }));
  if (els[0]) els[0].scrollIntoView({ block: 'center', inline: 'nearest' }); // also scrolls an inner scrolling box, not just the window
  // still sideways off screen (RTL tables overflow to the left): scroll the nearest box that can scroll sideways
  els.forEach(e => { const r = e.getBoundingClientRect(); if (r.left >= 0 && r.right <= innerWidth) return;
    for (let p = e.parentElement; p && p !== document.body; p = p.parentElement) { const ox = getComputedStyle(p).overflowX;
      if ((ox === 'auto' || ox === 'scroll') && p.scrollWidth > p.clientWidth + 1) { const q = p.getBoundingClientRect(); p.scrollLeft += (r.left + r.right) / 2 - (q.left + q.right) / 2; break; } } });
  let rs = els.map(e => e.getBoundingClientRect()); if (!rs.length) return;
  scrollBy(0, (Math.min(...rs.map(r => r.top)) + Math.max(...rs.map(r => r.bottom))) / 2 - innerHeight / 2);
  // a floating bar, badge or leftover backdrop (fixed / sticky) lying over a marked button: hide it for this one picture (unhide() puts it back)
  rs = els.map(e => e.getBoundingClientRect());
  document.querySelectorAll('body *').forEach(f => { if (f.hasAttribute('data-gk') || els.some(e => f.contains(e))) return;
    const pos = getComputedStyle(f).position; if (pos !== 'fixed' && pos !== 'sticky') return;
    const q = f.getBoundingClientRect(); if (!q.width || !q.height) return;
    if (rs.some(r => q.left < r.right && q.right > r.left && q.top < r.bottom && q.bottom > r.top)) { f.setAttribute('data-gk-hid', f.style.visibility || ''); f.style.visibility = 'hidden'; } });
}, sels);
const unhide = page => page.evaluate(() => document.querySelectorAll('[data-gk-hid]').forEach(f => { f.style.visibility = f.getAttribute('data-gk-hid'); f.removeAttribute('data-gk-hid'); }));
const shut = page => page.evaluate(() => document.querySelectorAll('.modal-backdrop').forEach(m => m.remove()));

async function open(browser, host, role, scripts, body) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('**/*', r => { const u = new URL(r.request().url());
    if (u.host !== host) return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + body + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: stubs(role) });
  for (const s of scripts) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
  if (body === ACS) await page.addScriptTag({ content: CARDS });
  page.errors = errors; return page;
}
// index.html order (the part these screens need)
const FIN = ['latin-digits', 'money-format', 'swnw-print', 'finance/finance-controls', 'finance/finance-doctors', 'finance/finance-channels', 'finance/finance-doctor-payout', 'finance/finance-doctor-accounts',
  'finance/finance-doctor-dues', 'contracts/doctor-contracts-ui', 'finance/finance-contract-signature', 'contracts/contract-marketing', 'contracts/doctor-contracts-v2', 'inventory/inventory-batch-dates',
  'finance/finance-suppliers', 'finance/finance-treasury', 'finance/finance-cash'];
const VIEW = '<div id="app-root"><main class="view" id="view-container" style="padding:12px"></main></div>';
const ACS = '<style>@media (max-width:899px){.acs-rail{display:none}}</style><main id="view-container" style="padding:12px"><div class="acs"><nav class="acs-rail" aria-hidden="true"></nav><div class="acs-main"><div id="root"></div></div></div></main>';
// On a phone the real accounting shell turns every table into one card per row (accounting-shell.js, labelTables, run by a MutationObserver
// on the section view). These pages boot the finance workspace without the shell's script, so the tables stayed wide, widened the whole
// section past the phone's edge and pushed «اصرف», «إيصال», «راجع»… off screen. Same rules here, for the «الصرف والمستحقات» group that
// «حساب الأطباء», «عقود الأطباء» and «الموردين» belong to. Keep in step with accounting-shell.js labelTables().
const CARDS = `(function(){var v=document.getElementById('root');function lab(){
 v.querySelectorAll('.fc-table table:not([data-acs-cards]),.rx-table table:not([data-acs-cards]),table.acc-table:not([data-acs-cards]),.inv-scroll table:not([data-acs-cards])').forEach(function(t){var th=[].map.call(t.querySelectorAll('thead th'),function(x){return x.textContent.trim();});if(!th.length)return;t.setAttribute('data-acs-cards','');t.querySelectorAll('tbody tr').forEach(function(tr){[].forEach.call(tr.children,function(td,i){if(th[i]&&!td.hasAttribute('data-th'))td.setAttribute('data-th',th[i]);});});});
 v.querySelectorAll('table:not([data-acs-cards]):not([data-acs-keep]),table[data-acs-flow]').forEach(function(t){if(t.closest('.dcv2-ct,.le-trial,.fc-doctor-group,.dp-table,.dp-held-t,.modal-backdrop'))return;var rows=t.querySelectorAll('thead tr');if(rows.length!==1||rows[0].querySelector('[colspan]'))return;
  var th=[].map.call(rows[0].children,function(x){return x.textContent.trim();});t.setAttribute('data-acs-cards','');t.setAttribute('data-acs-flow','');
  t.querySelectorAll('tbody tr,tfoot tr').forEach(function(tr){var i=0;[].forEach.call(tr.children,function(td){if(th[i]&&!td.hasAttribute('data-th'))td.setAttribute('data-th',th[i]);i+=+td.getAttribute('colspan')||1;});});});}
 lab();new MutationObserver(lab).observe(v,{childList:true,subtree:true});})();`;
const go = async (page, id, sel) => { await shut(page); await page.evaluate(t => SSMPDFinanceCash.navigate(t), id); await page.waitForSelector(sel); await page.waitForTimeout(600); await view(page); };

// ── A. the accounting menu
async function menu(browser) {
  const page = await open(browser, 'gacc-menu.test', 'super_admin', ['roles'].concat(FIN, ['finance/accounts-cards', 'finance/accounting-shell', 'finance/render-accounting']), VIEW);
  await page.evaluate(() => SSMPDRenderAccounting.render(document.getElementById('view-container')));
  await page.waitForSelector('[data-acs-open]'); await page.waitForTimeout(800);
  await shot(page, 'menu', [{ sel: '[data-acs-go="requests"]', n: 1 }, { sel: '[data-acs-go="doctor-accounts"]', n: 2 }, { sel: '[data-acs-go="doctors"]', n: 3 }, { sel: '[data-acs-go="suppliers"]', n: 4 }],
    async () => { await click(page, '[data-acs-open]'); await page.waitForTimeout(300); await center(page, '[data-acs-go="doctor-accounts"]'); });
  if (page.errors.length) console.log('menu errors', page.errors.slice(0, 5));
  await page.close();
}

// ── B1. the accountant: contracts, doctor accounts, statement, «اصرف»
async function accountant(browser) {
  const page = await open(browser, 'gacc-acc.test', 'accountant', FIN, ACS);
  await page.evaluate(() => SSMPDFinanceCash.render(document.getElementById('root')));
  await go(page, 'doctors', '[data-dcv2]');
  await shot(page, 'dc-how', [{ sel: '.dcv2-how > summary', n: 1 }, { sel: '.dcv2-howp ul', n: 2 }],
    async () => { await view(page, 1150); await page.locator('.dcv2-how').evaluate(d => { d.open = true; }); await top(page, '.dcv2-how');
      // on a phone the panel is fixed at top:72px and lies over its own «؟» button: put it just under the button for the picture
      await page.locator('.dcv2-how').evaluate(d => { const s = d.querySelector('summary').getBoundingClientRect(), p = d.querySelector('.dcv2-howp');
        if (p && getComputedStyle(p).position === 'fixed') p.style.top = Math.round(s.bottom + 8) + 'px'; }); });
  await page.locator('.dcv2-how').evaluate(d => { d.open = false; const p = d.querySelector('.dcv2-howp'); if (p) p.style.top = ''; }); await view(page);
  await shot(page, 'dc-list', [{ sel: '[data-fin-action="doctor-contract"]', n: 1 }, { sel: '.dcv2-kpis', n: 2 }, { sel: '[data-dcv2-filter="nocontract"]', n: 3 },
    { sel: '.dcv2-doc[data-dcv2-kind="nocontract"] [data-fin-action="doctor-contract-for"]', n: 4 }], async () => { await view(page, 1150); await top(page, '[data-dcv2]'); });
  await view(page);
  // the new contract form
  await click(page, '[data-fin-action="doctor-contract"]'); await page.waitForSelector('.fc-modal [data-hr-picker] option[value="hr3"]', { state: 'attached' });
  await set(page, '[data-hr-picker]', 'hr3'); await set(page, '.fc-modal [name="scope_kind"]', 'service'); await page.fill('.fc-modal [name="scope"]', 'LZR-01');
  await shot(page, 'dc-form-1', [{ sel: '[data-hr-picker]', n: 1 }, { sel: '.fc-modal [name="scope_kind"]', n: 2 }, { sel: '.fc-modal [name="scope"]', n: 3 }], () => top(page, '[data-hr-picker]'));
  await set(page, '.fc-modal [name="from"]', '2027-01-01'); await set(page, '.fc-modal [name="to"]', '2027-12-31'); await set(page, '.fc-modal [name="rate"]', '30'); await set(page, '.fc-modal [name="basis"]', 'performed');
  await shot(page, 'dc-form-2', [{ sel: '.fc-modal [name="from"]', n: 1 }, { sel: '.fc-modal [name="to"]', n: 2 }, { sel: '.fc-modal [name="rate"]', n: 3 }, { sel: '.fc-modal [name="basis"]', n: 4 }],
    () => center(page, '.fc-modal [name="to"]'));
  await set(page, '.fc-modal [name="base_scope"]', 'service'); await set(page, '.fc-modal [name="deduction"]', 'none'); await page.fill('.fc-modal [name="reference"]', 'عقد تجربة 3');
  await tick(page, '.fc-modal input[type="checkbox"][required]');
  await shot(page, 'dc-form-3', [{ sel: '.fc-modal [name="base_scope"]', n: 1 }, { sel: '.fc-modal [name="deduction"]', n: 2 }, { sel: '.fc-modal [name="reference"]', n: 3 },
    { sel: '.fc-modal input[type="checkbox"][required]', n: 4, pad: 6 }, { sel: '.fc-modal .fc-actions [type="submit"]', n: 5 }],
    async () => { await view(page, 1150); await end(page, '.fc-modal .fc-actions [type="submit"]'); });
  await view(page);
  // «حساب الأطباء» and the statement
  await go(page, 'doctor-accounts', '[data-dav2]');
  await shot(page, 'da-list', [{ sel: '.dav2-kpis', n: 1 }, { sel: '[data-da-filter="owed"]', n: 2 }], () => fit(page, ['.dav2-kpis', '[data-da-filter="owed"]']));
  const ROW = '.dav2-row[data-da-key="EMP-T1"] ';
  await shot(page, 'da-row', [{ sel: ROW + '.dav2-nums', n: 1 }, { sel: ROW + '.dav2-pay', n: 2 }, { sel: ROW + '.dav2-stm', n: 3 }],
    () => fit(page, [ROW + '.dav2-nums', ROW + '.dav2-pay', ROW + '.dav2-stm']));
  await click(page, '.dav2-row[data-da-key="EMP-T1"] .dav2-stm'); await page.waitForSelector('.fc-modal .fc-st-cards');
  await shot(page, 'stm-top', [{ sel: '[data-stmt-branch]', n: 1 }, { sel: '.fc-modal .fc-st-cards', n: 2 }, { sel: '.fc-modal .fc-st-eq', n: 3 }], () => center(page, '.fc-modal .fc-st-cards'));
  await shot(page, 'stm-lists', [{ sel: '.fc-modal h4.fc-st-h', n: 1 }, { sel: '.fc-modal h4.fc-st-h', nth: 1, n: 2 }], async () => { await view(page, 1150); await top(page, '.fc-modal h4.fc-st-h'); });
  await view(page); await shut(page);
  // «اصرف»
  await click(page, '.dav2-row[data-da-key="EMP-T1"] .dav2-pay'); await page.waitForSelector('.fc-modal [data-dues-all]');
  await tick(page, '.fc-modal [data-dues-all]');
  await shot(page, 'dues-1', [{ sel: '.fc-dues-modal .fc-st-cards', n: 1 }, { sel: '.fc-modal [data-dues-all]', n: 2, pad: 6 }, { sel: '.fc-modal [data-dues-row]', n: 3, pad: 6 }],
    async () => { await view(page, 1150); await top(page, '.fc-dues-modal .fc-st-cards'); });
  await view(page);
  await set(page, '.fc-modal [name="method"]', 'bank'); await page.fill('.fc-modal [name="reference"]', 'TRF-T-002');
  await shot(page, 'dues-2', [{ sel: '.fc-modal [name="tax_pct"]', n: 1 }, { sel: '.fc-modal [name="withholding_pct"]', n: 2 }, { sel: '.fc-modal [name="method"]', n: 3 }, { sel: '.fc-modal [name="reference"]', n: 4 }],
    () => center(page, '.fc-modal [name="method"]'));
  await page.fill('.fc-modal [data-pay-amount]', '3000'); await page.locator('.fc-modal [data-pay-amount]').dispatchEvent('input');
  await shot(page, 'dues-3', [{ sel: '.fc-modal [data-pay-amount]', n: 1 }, { sel: '.fc-modal [data-pay-max]', n: 2 }, { sel: '.fc-modal [data-pay-left]', n: 3 }, { sel: '.fc-modal .fc-actions [type="submit"]', n: 4 }],
    async () => { await view(page, 1150); await end(page, '.fc-modal .fc-actions [type="submit"]'); });
  await view(page);
  if (page.errors.length) console.log('accountant errors', page.errors.slice(0, 5));
  await page.close();
}

// ── B2. the financial manager: approvals, payouts, suppliers
async function manager(browser) {
  const page = await open(browser, 'gacc-fm.test', 'financial_manager', FIN, ACS);
  await page.evaluate(() => SSMPDFinanceCash.render(document.getElementById('root')));
  await go(page, 'doctors', '[data-dcv2]');
  await shot(page, 'dc-review', [{ sel: '[data-dcv2-filter="review"]', n: 1 }, { sel: '[data-dcv2-yes]', n: 2 }], () => center(page, '[data-dcv2-yes]'));
  await click(page, '[data-dcv2-yes]'); await page.waitForSelector('.fc-modal [name="approval"]');
  await set(page, '.fc-modal [name="approval"]', 'yes'); await page.fill('.fc-modal [name="note"]', 'النسبة مطابقة للاتفاق');
  await shot(page, 'dc-review-form', [{ sel: '.fc-modal [name="approval"]', n: 1 }, { sel: '.fc-modal [name="note"]', n: 2 }, { sel: '.fc-modal .fc-actions [type="submit"]', n: 3 }],
    () => center(page, '.fc-modal [name="note"]'));
  await shut(page);
  await click(page, '[data-dcv2-filter="all"]'); await page.waitForTimeout(300);
  await click(page, '[data-dcv2-doc="EMP-T1"] [data-dcv2-toggle]'); await page.waitForSelector('.dcv2-det .dcv2-more', { state: 'attached' });
  // the contract's «⋯» menu is left CLOSED: on a 390 px phone it opens towards the right edge and half of it falls off the screen
  // (.dcv2-menu inset-inline-end:0, min-width 200px; reported to the owner) — so the picture marks the «⋯» button and the text names the two items
  await shot(page, 'dc-detail', [{ sel: '.dcv2-det .dcv2-more > summary', n: 1 }], () => fit(page, ['.dcv2-det .dcv2-more > summary']));
  // «طلبات الصرف» → «راجع»
  await go(page, 'requests', '.fc-rq');
  await shot(page, 'rq-list', [{ sel: '[data-rq-filter="pending"]', n: 1 }, { sel: '[data-fin-action="disbursement-review"]', n: 2 }], () => center(page, '[data-fin-action="disbursement-review"]'));
  await click(page, '[data-fin-action="disbursement-review"]'); await page.waitForSelector('.fc-modal [name="approval"]');
  await set(page, '.fc-modal [name="approval"]', 'yes'); await page.fill('.fc-modal [name="note"]', 'الفواتير مسددة والتحويل مطابق');
  await shot(page, 'rq-review', [{ sel: '.fc-modal [name="approval"]', n: 1 }, { sel: '.fc-modal [name="note"]', n: 2 }, { sel: '.fc-modal .fc-actions [type="submit"]', n: 3 }],
    () => center(page, '.fc-modal [name="note"]'));
  // the payouts table under «حساب الأطباء»
  await go(page, 'doctor-accounts', '[data-dav2]');
  await shot(page, 'payouts', [{ sel: '[data-fin-action="doctor-payout-receipt"]', n: 1 }, { sel: '[data-fin-action="doctor-payout-review"]', n: 2 }],
    () => fit(page, ['[data-fin-action="doctor-payout-receipt"]', '[data-fin-action="doctor-payout-review"]']));
  // suppliers
  await go(page, 'suppliers', '[data-fin-action="supplier-action"]');
  await shot(page, 'sup-list', [{ sel: '[data-fin-action="open-disbursement"][data-id="supplier_payment"]', n: 1 }, { sel: '[data-fin-action="supplier-action"]', n: 2 },
    { sel: '[data-fin-action="supplier-receive"]', n: 3 }, { sel: '[data-fc-body] .fc-table', n: 4 }], async () => { await view(page, 1150); await top(page, '[data-fin-action="supplier-action"]'); });
  await view(page);
  await click(page, '[data-fin-action="supplier-receive"]'); await page.waitForSelector('.fc-modal [name="order"]');
  await set(page, '.fc-modal [name="order"]', 'po000001-aaaa-bbbb'); await page.fill('.fc-modal [name="reference"]', 'INV-S-502'); await set(page, '.fc-modal [name="q0"]', '10');
  await shot(page, 'sup-receive', [{ sel: '.fc-modal [name="order"]', n: 1 }, { sel: '.fc-modal [name="reference"]', n: 2 }, { sel: '.fc-modal [name="invoice_date"]', n: 3 }, { sel: '.fc-modal [name="q0"]', n: 4 }],
    async () => { await view(page, 1150); await top(page, '.fc-modal [name="order"]'); });
  await view(page); await shut(page);
  await click(page, '[data-fin-action="supplier-action"]'); await page.waitForSelector('.fc-modal [name="kind"]');
  await set(page, '.fc-modal [name="kind"]', 'supplier_return'); await set(page, '.fc-modal [name="receipt"]', 'rc1'); await set(page, '.fc-modal [name="quantity"]', '2');
  await page.fill('.fc-modal [name="reference"]', 'RET-T-02'); await page.fill('.fc-modal [name="note"]', 'عبوتين تالفين واتفحصوا');
  await shot(page, 'sup-return', [{ sel: '.fc-modal [name="kind"]', n: 1 }, { sel: '.fc-modal [name="receipt"]', n: 2 }, { sel: '.fc-modal [name="quantity"]', n: 3 }, { sel: '.fc-modal [name="reference"]', n: 4 },
    { sel: '.fc-modal [name="note"]', n: 5 }], async () => { await view(page, 1150); await top(page, '.fc-modal [name="kind"]'); });
  await view(page); await shut(page);
  await shot(page, 'sup-review', [{ sel: '[data-fin-action="supplier-review"]', n: 1 }], () => fit(page, ['[data-fin-action="supplier-review"]']));
  // «طلب سداد مورد» opens «طلب صرف أو استرداد» on «طلبات الصرف» with the kind chosen
  await click(page, '[data-fin-action="open-disbursement"][data-id="supplier_payment"]'); await page.waitForSelector('.fc-modal [name="supplier_id"]');
  await set(page, '.fc-modal [name="supplier_id"]', 'sup-1'); await set(page, '.fc-modal [name="method"]', 'bank'); await set(page, '.fc-modal [name="amount"]', '5000');
  await page.fill('.fc-modal [name="reason"]', 'سداد فاتورة INV-S-501'); await page.fill('.fc-modal [name="evidence"]', 'CHQ-T-78');
  await shot(page, 'sup-pay', [{ sel: '.fc-modal [name="kind"]', n: 1 }, { sel: '.fc-modal [name="supplier_id"]', n: 2 }, { sel: '.fc-modal [name="method"]', n: 3 }, { sel: '.fc-modal [name="amount"]', n: 4 },
    { sel: '.fc-modal [name="evidence"]', n: 5 }], async () => { await view(page, 1150); await top(page, '.fc-modal [name="kind"]'); });
  await view(page);
  if (page.errors.length) console.log('manager errors', page.errors.slice(0, 5));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try {
    for (const [name, fn] of [['menu', () => menu(browser)], ['accountant', () => accountant(browser)], ['manager', () => manager(browser)]]) {
      try { await fn(); } catch (e) { failed.push(name + ' (boot): ' + e.message.split('\n')[0]); console.log('FAIL boot', name, e.message.split('\n')[0]); }
    }
  } finally { await browser.close(); }
  if (failed.length) { console.log('\nFAILED:\n' + failed.join('\n')); process.exit(1); }
  console.log('all shots ok → ' + OUT);
})();
