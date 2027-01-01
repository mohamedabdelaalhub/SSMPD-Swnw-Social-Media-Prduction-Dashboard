// «إرجاع سعر باكدج مدفوع» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone screen with
// numbered call-outs, docs/guides/README.md). The REAL reception screens with every stylesheet of index.html, at 390 × 844, scale 2:
//   «خدمات العيادات الخارجية» (reception-workspace.js) → «الباكجز وأرصدة المرضى» (reception-look.js, the package card and its «⋯» menu with
//   «طلب إيقاف وتسوية») and «التحصيل والمستلزمات» ← «التعاقدات والتصحيحات» (reception-services.js + reception-controls.js) with
//   «طلب مالي / استرداد»: the request window on «إيقاف باكج وتسوية غير المستخدم» (the quote from clinic_reception_package_cancel_quote)
//   and on «استرداد عبر وسيلة التحصيل الأصلية» (receipt, amount, reference, «وردية الكاش»), the «طلبات مستنية موافقة» table and
//   «قرار المراجعة المالية» — once as reception (files the requests) and once as the financial manager (decides them).
// Content: assets/help/articles/package-refund-steps.json (#1528). Same page.route + stubs pattern as docs/guides/accountant-guide-v1
// and the reception part of docs/guides/hr-contracts-guide-v1/shots.cjs.
// Test data only: fake names («مريض تجربة 1», «موظف تجربة 1», «درج تجربة 1»), no patient, no network (every request is answered from
// the repo or refused), no live database. Writes <name>.png into .guide-out/package-refund-src/shots/.
// Run from the repo root: node docs/guides/package-refund-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser;
// ONLY=name1,name2 to redo a few)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'package-refund-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null;
const W = 390, H = 844, DPR = 2, failed = [];
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }

// ── fake data (test names only)
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
const QUOTE = { conditional: false, prorata_refund: 3000, refundable: 3000 };
const PKG = { id: 'pk1', name: 'باكج ليزر 6 جلسات', patient_id: 'pt1', status: 'active', contract_price: 6000, paid: 6000, due: 0, visits: 6, expires_on: '2027-05-31',
  terms: 'باكج تجربة', installments: [], payment_schedule: null,
  lines: [1, 2, 3, 4, 5, 6].map(n => ({ visit_no: n, quantity: 1, used: n <= 3 ? 1 : 0, recognized: n <= 3 ? 1 : 0, snapshot: { name: 'جلسة ليزر وجه' } })) };
const BASE = {
  workspace: { id: 'live', mode: 'live', name: 'الاستقبال' }, workspaces: [], management_pilot: false, catalog_unavailable: [],
  services: [], providers: [], availability: [], appointments: [], visits: [], orders: [], invoices: [], devices: [], actors: [],
  patients: [{ id: 'pt1', name: 'مريض تجربة 1', file_no: 'P-T-0001', phone: '01000000001', due: 0, credit: 0 }],
  packages: [PKG],
  // the two receipts the package was paid with (cash + visa); the option shows the receipt's reference
  payments: [{ id: 'pay1', patient_id: 'pt1', method: 'cash', amount: 4000, reference: 'RC-T-101' }, { id: 'pay2', patient_id: 'pt1', method: 'pos', amount: 2000, reference: 'RC-T-102' }],
  registers: [{ id: 'rg1', name: 'درج تجربة 1' }], shifts: [{ id: 'sh1', register_id: 'rg1', status: 'open' }],
  requests: [], provider_balances: [], suppliers: [], entity_contracts: [], claims: [], entities: [], items: [], stock: [], purchases: [], locations: [],
  agreements: [], discounts: [], transfers: [], counts: [], tasks: [], outbox: [], journal: [], can_manage: false, can_review: false };
const RQ1 = { id: 'rq1', kind: 'package_cancel', subject_id: 'pk1', status: 'pending', amount: 3000, reason: 'ظرف طبي — تقرير تجربة', creator_name: 'موظف تجربة 1', created_by: 'me',
  created_at: ago(2), payload: { quote: QUOTE } };
const S = {
  // A: nothing filed yet
  a: BASE,
  // B: «إيقاف باكج» waits for the financial manager
  b: Object.assign({}, BASE, { requests: [RQ1] }),
  // C: the stop was approved (package stopped, 3,000 credit for the patient), one «استرداد» per receipt waits
  c: Object.assign({}, BASE, { packages: [Object.assign({}, PKG, { status: 'cancelled' })], patients: [Object.assign({}, BASE.patients[0], { credit: 3000 })],
    requests: [Object.assign({}, RQ1, { status: 'approved', reviewer_name: 'مدير مالي تجربة', review_note: 'التقرير مطابق' }),
      { id: 'rq2', kind: 'refund', subject_id: 'pay2', status: 'pending', amount: 2000, reason: 'رد باكج ليزر — فيزا', creator_name: 'موظف تجربة 1', created_by: 'me', created_at: ago(1) },
      { id: 'rq3', kind: 'refund', subject_id: 'pay1', status: 'pending', amount: 1000, reason: 'رد باكج ليزر — كاش', creator_name: 'موظف تجربة 1', created_by: 'me', created_at: ago(0.5) }] }) };

const FROM = 'const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f,r)=>Promise.resolve({data:[],error:null}).then(f,r)};return q;';
// one stub for every screen: SSMPDDb answers from the fake data above, nothing leaves the page. window.__step picks the snapshot (a/b/c).
function stubs(role, me, review) {
  return `window.SSMPD_CONFIG={};window.SSMPDToast={show(){},error(){},success(){}};try{localStorage.clear()}catch(e){}
window.SSMPDAuth={currentAdmin:{id:${JSON.stringify(me.id)},name:${JSON.stringify(me.name)},role:${JSON.stringify(role)},roles:[${JSON.stringify(role)}]}};
const SNAPS=${JSON.stringify(S)},QUOTE=${JSON.stringify(QUOTE)},J=x=>JSON.parse(JSON.stringify(x));window.__step='a';
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},receptionWorkspaces:async()=>[{id:'live',mode:'live',name:'الاستقبال'}],receptionBootstrap:async()=>'live',
  receptionSnapshot:async()=>Object.assign(J(SNAPS[window.__step]),{can_review:${review}}),receptionCommand:async()=>'x',
  client:{rpc:async(n)=>n==='clinic_reception_package_cancel_quote'?{data:J(QUOTE),error:null}:{data:null,error:null},from:()=>{${FROM}}}};`;
}

async function shot(page, name, marks, fn) {
  if (ONLY && !ONLY.includes(name)) return;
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
        let p = el.parentElement, clip = ''; while (p && p !== document.body) { const cs = getComputedStyle(p); if (/(auto|scroll|hidden|clip)/.test(cs.overflow + cs.overflowX + cs.overflowY)) { const pr = p.getBoundingClientRect(); clip = d(p) + ' [' + [pr.left, pr.top, pr.right, pr.bottom].map(Math.round) + ']'; break; } p = p.parentElement; }
        return m.n + ': rect [' + [r.left, r.top, r.right, r.bottom].map(Math.round) + '] view ' + innerWidth + 'x' + innerHeight + ' scrollY ' + Math.round(scrollY) + ' top-el ' + d(at) + (clip ? ' clip-parent ' + clip : '');
      }), (marks || []).map(m => Object.assign({}, m, { bad: hidden.includes(m.n) })));
      await page.screenshot({ path: path.join(OUT, 'FAIL-' + name + '.png') }).catch(() => {});
      throw new Error('mark off screen or covered: ' + hidden.join(', ') + ' — ' + why.join(' | '));
    }
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); await unhide(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); await unhide(page).catch(() => {}); }
}
const view = (page, h) => page.setViewportSize({ width: W, height: Math.min(h || H, 1150) }); // never taller than 1150: an 88mm picture would split across two A4 pages
const set = (page, sel, value) => page.locator(sel).first().evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }, value);
const click = (page, sel) => page.locator(sel).first().evaluate(b => b.click()); // also reaches buttons inside closed menus
// first VISIBLE match of each selector (or its nth, «sel@n»): bring the group on screen — sideways inside a wide RTL table (.rx-table scrolls
// sideways on a phone), then centred in its own scrolling box (the request window scrolls inside .modal) or in the window
const fit = (page, sels) => page.evaluate(ss => {
  const pick = s => { const [q, n] = s.split('@'); return Array.from(document.querySelectorAll(q)).filter(e => e.getClientRects().length)[+n || 0]; };
  const els = ss.map(pick).filter(Boolean); if (!els.length) return;
  const box = e => { for (let p = e.parentElement; p && p !== document.body; p = p.parentElement) { const o = getComputedStyle(p).overflowY; if ((o === 'auto' || o === 'scroll') && p.scrollHeight > p.clientHeight + 1) return p; } return null; };
  els.forEach(e => e.scrollIntoView({ block: 'nearest', inline: 'nearest' }));
  // still sideways off screen (RTL tables overflow to the left): scroll the nearest box that can scroll sideways; RTL scrollLeft is ≤ 0
  els.forEach(e => { const r = e.getBoundingClientRect(); if (r.left >= 0 && r.right <= innerWidth) return;
    for (let p = e.parentElement; p && p !== document.body; p = p.parentElement) { const ox = getComputedStyle(p).overflowX;
      if ((ox === 'auto' || ox === 'scroll') && p.scrollWidth > p.clientWidth + 1) { const q = p.getBoundingClientRect(); p.scrollLeft += (r.left + r.right) / 2 - (q.left + q.right) / 2; break; } } });
  const mid = () => { const rs = els.map(e => e.getBoundingClientRect()); return (Math.min(...rs.map(r => r.top)) + Math.max(...rs.map(r => r.bottom))) / 2; };
  const inner = box(els[0]);
  if (inner) { const q = inner.getBoundingClientRect(); inner.scrollTop += mid() - (q.top + q.bottom) / 2; }
  scrollBy(0, mid() - innerHeight / 2);
  // a floating bar, sticky window header or leftover backdrop (fixed / sticky) lying over a mark: hide it for this one picture (unhide() puts it back)
  const rs = els.map(e => e.getBoundingClientRect());
  document.querySelectorAll('body *').forEach(f => { if (f.hasAttribute('data-gk') || els.some(e => f.contains(e))) return;
    const pos = getComputedStyle(f).position; if (pos !== 'fixed' && pos !== 'sticky') return;
    const q = f.getBoundingClientRect(); if (!q.width || !q.height) return;
    if (rs.some(r => q.left < r.right && q.right > r.left && q.top < r.bottom && q.bottom > r.top)) { f.setAttribute('data-gk-hid', f.style.visibility || ''); f.style.visibility = 'hidden'; } });
}, sels);
const unhide = page => page.evaluate(() => document.querySelectorAll('[data-gk-hid]').forEach(f => { f.style.visibility = f.getAttribute('data-gk-hid'); f.removeAttribute('data-gk-hid'); }));
const shut = page => page.evaluate(() => document.querySelectorAll('.rx-modal').forEach(m => m.remove()));

async function open(browser, host, role, me, review) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.dismiss().catch(() => {}));
  // every request: this host's repo files or nothing (a bare host or root path included — no leak to the real network)
  await page.route(() => true, r => { const u = new URL(r.request().url());
    if (u.host !== host) return r.abort();
    if (u.pathname === '/' || u.pathname === '') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + VIEW + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: stubs(role, me, review) });
  for (const s of ['latin-digits', 'money-format', 'roles']) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
  // the menu decides who reaches «خدمات العيادات الخارجية»; this page opens it directly
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  for (const s of RX) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
  await page.evaluate(() => SSMPDReception.render(document.getElementById('view-container')));
  await page.waitForSelector('[data-rx-section]'); await page.waitForTimeout(500);
  await page.evaluate(() => { const s = document.querySelector('[data-guide-skip]'); if (s) s.click(); }); await page.waitForTimeout(300);
  page.errors = errors; return page;
}
// index.html order (the part these screens need)
const RX = ['swnw-print', 'reception/reception-bridge', 'reception/reception-controls', 'reception/reception-look', 'reception/reception-services', 'reception/reception-workspace'];
const VIEW = '<div id="app-root"><main class="view" id="view-container" style="padding:12px"></main></div>';
const section = async (page, key) => { await shut(page); await click(page, '[data-rx-section="' + key + '"]'); await page.waitForTimeout(400); };
// «التحصيل والمستلزمات» ← «التعاقدات والتصحيحات» (re-reads the snapshot, so it also shows a new step's requests)
const controls = async (page, step) => { await shut(page); if (step) await page.evaluate(s => { window.__step = s; }, step);
  await click(page, '[data-rx-action="operations-tab"][data-id="controls"]'); await page.waitForSelector('[data-rx-action="request"]'); await page.waitForTimeout(500); await view(page); };
// the «الحالة» cell of each waiting request (4th column of the «طلبات مستنية موافقة» table; the table scrolls sideways on a phone)
const ST = '[data-rx-pending-requests] + .rx-table tbody td:nth-child(4)';
const M = '.rx-modal', L = n => `${M} label:has(> [name="${n}"])`, SUBMIT = `${M} footer [type="submit"]`;

// ── A. reception: where, the stop request, then (after the approval) one «استرداد» per receipt
async function reception(browser) {
  const page = await open(browser, 'grf-rx.test', 'reception', { id: 'me', name: 'موظف تجربة 1' }, false);
  await shot(page, 'rx-home', [{ sel: '[data-rx-section="packages"]', n: 1 }, { sel: '[data-rx-section="operations"]', n: 2 }],
    async () => { await view(page, 1150); await fit(page, ['[data-rx-section="packages"]', '[data-rx-section="operations"]']); });
  await view(page);
  // the package card and its «⋯» menu
  await section(page, 'packages'); await page.waitForSelector('.rv-pk details.rv-menu');
  await page.locator('.rv-pk details.rv-menu').first().evaluate(d => { d.open = true; });
  await shot(page, 'pkg-menu', [{ sel: '.rv-pk details.rv-menu > summary', n: 1 }, { sel: '.rv-pk [data-rx-action="request-package-cancel"]', n: 2 }],
    () => fit(page, ['.rv-pk details.rv-menu > summary', '.rv-pk [data-rx-action="request-package-cancel"]']));
  await page.locator('.rv-pk details.rv-menu').first().evaluate(d => { d.open = false; });
  // «التحصيل والمستلزمات» ← «التعاقدات والتصحيحات»
  await page.evaluate(() => { const b = document.querySelector('[data-rx-action="back"]'); if (b) b.click(); }); await page.waitForTimeout(300);
  await section(page, 'operations'); await controls(page);
  await shot(page, 'rx-controls', [{ sel: '[data-rx-action="operations-tab"][data-id="controls"]', n: 1 }, { sel: '[data-rx-action="request"]', n: 2 }],
    async () => { await view(page, 1150); await fit(page, ['[data-rx-action="operations-tab"][data-id="controls"]', '[data-rx-action="request"]']); });
  await view(page);
  // 1) «إيقاف باكج وتسوية غير المستخدم»
  await click(page, '[data-rx-action="request"]'); await page.waitForSelector(`${M} [name="kind"]`);
  await set(page, `${M} [name="kind"]`, 'package_cancel'); await set(page, `${M} [name="subject_id"]`, 'pk1'); await page.waitForSelector(`${M} [data-package-quote]`);
  await shot(page, 'cancel-form', [{ sel: L('kind'), n: 1 }, { sel: L('subject_id'), n: 2 }, { sel: `${M} [data-package-quote]`, n: 3 }, { sel: L('amount'), n: 4 }],
    async () => { await view(page, 1150); await fit(page, [L('kind'), `${M} [data-package-quote]`, L('amount')]); });
  await page.fill(`${M} [name="reason"]`, 'ظرف طبي — تقرير تجربة'); await page.fill(`${M} [name="evidence"]`, 'تقرير طبي T-55');
  await shot(page, 'cancel-send', [{ sel: L('reason'), n: 1 }, { sel: L('evidence'), n: 2 }, { sel: SUBMIT, n: 3 }],
    async () => { await view(page, 1150); await fit(page, [L('reason'), SUBMIT]); });
  await view(page);
  // it waits for the financial manager
  await controls(page, 'b');
  await shot(page, 'cancel-wait', [{ sel: '[data-rx-pending-requests]', n: 1 }, { sel: ST, n: 2 }], () => fit(page, ['[data-rx-pending-requests]', ST]));
  // 2) after the approval: «استرداد عبر وسيلة التحصيل الأصلية», one receipt at a time
  await controls(page, 'c');
  await click(page, '[data-rx-action="request"]'); await page.waitForSelector(`${M} [name="kind"]`);
  await set(page, `${M} [name="kind"]`, 'refund'); await set(page, `${M} [name="subject_id"]`, 'pay1');
  await page.fill(`${M} [name="amount"]`, '1000'); await page.fill(`${M} [name="reference"]`, 'رد نقدي RC-T-101');
  await shot(page, 'refund-form', [{ sel: L('kind'), n: 1 }, { sel: L('subject_id'), n: 2 }, { sel: L('amount'), n: 3 }, { sel: L('reference'), n: 4 }],
    async () => { await view(page, 1150); await fit(page, [L('kind'), L('reference')]); });
  await set(page, `${M} [name="shift_id"]`, 'sh1'); await page.fill(`${M} [name="reason"]`, 'رد باكج ليزر — كاش'); await page.fill(`${M} [name="evidence"]`, 'تقرير طبي T-55');
  await shot(page, 'refund-cash', [{ sel: L('shift_id'), n: 1 }, { sel: L('reason'), n: 2 }, { sel: L('evidence'), n: 3 }, { sel: SUBMIT, n: 4 }],
    async () => { await view(page, 1150); await fit(page, [L('shift_id'), SUBMIT]); });
  await view(page);
  await controls(page, 'c');
  await shot(page, 'refund-each', [{ sel: '[data-rx-pending-requests]', n: 1 }, { sel: ST, n: 2 }, { sel: ST, nth: 1, n: 3 }],
    () => fit(page, ['[data-rx-pending-requests]', ST, ST + '@1']));
  if (page.errors.length) console.log('reception errors', page.errors.slice(0, 5));
  await page.close();
}

// ── B. the financial manager: «مراجعة مستقلة» and «قرار المراجعة المالية»
async function manager(browser) {
  const page = await open(browser, 'grf-fm.test', 'financial_manager', { id: 'fm', name: 'مدير مالي تجربة' }, true);
  await page.evaluate(() => { window.__step = 'b'; });
  await section(page, 'operations'); await controls(page, 'b');
  await shot(page, 'cancel-review', [{ sel: '[data-rx-pending-requests]', n: 1 }, { sel: '[data-rx-action="request_review"]', n: 2 }],
    () => fit(page, ['[data-rx-pending-requests]', '[data-rx-action="request_review"]']));
  await click(page, '[data-rx-action="request_review"]'); await page.waitForSelector(`${M} [name="approve"]`);
  await set(page, `${M} [name="approve"]`, 'true'); await page.fill(`${M} [name="note"]`, 'التقرير الطبي مطابق');
  await shot(page, 'cancel-decide', [{ sel: `${M} [data-package-quote]`, n: 1 }, { sel: L('approve'), n: 2 }, { sel: L('note'), n: 3 }, { sel: SUBMIT, n: 4 }],
    async () => { await view(page, 1150); await fit(page, [`${M} [data-package-quote]`, SUBMIT]); });
  await view(page);
  await controls(page, 'c');
  await shot(page, 'refund-review', [{ sel: '[data-rx-action="request_review"]', n: 1 }, { sel: '[data-rx-action="request_review"]', nth: 1, n: 2 }],
    () => fit(page, ['[data-rx-action="request_review"]', '[data-rx-action="request_review"]@1']));
  if (page.errors.length) console.log('manager errors', page.errors.slice(0, 5));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try {
    for (const [name, fn] of [['reception', () => reception(browser)], ['manager', () => manager(browser)]]) {
      try { await fn(); } catch (e) { failed.push(name + ' (boot): ' + e.message.split('\n')[0]); console.log('FAIL boot', name, e.message.split('\n')[0]); }
    }
  } finally { await browser.close(); }
  if (failed.length) { console.log('\nFAILED:\n' + failed.join('\n')); process.exit(1); }
  console.log('all shots ok → ' + OUT);
})();
