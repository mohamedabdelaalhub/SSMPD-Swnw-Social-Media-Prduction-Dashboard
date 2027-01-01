// «دليل خطة التقويم بالأقساط» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone screen with
// numbered call-outs, docs/guides/README.md). The REAL reception screens with every stylesheet of index.html, at 390 × 844, scale 2:
//   «الاستقبال والخدمات» ← «الباكجز وأرصدة المرضى» (reception-workspace.js + reception-look.js + reception-services.js), the sale
//   form «تعاقد باكج» with «جدول التقويم بتواريخ ثابتة» (attachOrthodonticSchedule), the plan card «كشف الباكج» with the lab-cost line
//   (reception-ortho-plan.js labLine), «تسجيل تحصيل» on the plan (finance-cash.js paymentFields), a visit of the plan executed with
//   nothing prepaid (reception-ortho-plan.js execute — the soft guard), and «التقويم خلص بدري» (reception-ortho-plan.js finish).
// Booted the way tests/ortho-installment-plan-dom.cjs and tests/legacy-package-remaining-ui.cjs boot the workspace (live mode), with
// the same page.route pattern as docs/guides/accountant-guide-v1/shots.cjs: every request is answered from the repo or refused.
// Test data only: fake names («مريض تجربة 1», «طبيب تجربة 1», «خزينة تجربة 1»), no patient, no network, no live database.
// Writes <name>.png into .guide-out/ortho-plan-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/ortho-plan-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser;
// ONLY=name1,name2 to redo a few)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'ortho-plan-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [], ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null;
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }

// ── fake data (test names only). Dates are relative to today in Cairo, so the plan always looks current.
const cairo = t => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t);
const TODAY = cairo(new Date());
const addDays = (d, n) => { const x = new Date(d + 'T12:00:00Z'); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); };
const ago = min => new Date(Date.now() - min * 60e3).toISOString();
// plan 1 («مريض تجربة 1»): 12,000 over 6 visits, deposit 3,000 (25%) + 1,500 a visit; lab cost 4,000. Visit 1 done (2,000 of
// revenue → 2,000 of the lab cost taken off the doctor's share, 2,000 left), visit 2 attended today and its 1,500 still owed.
// plan 2 («مريض تجربة 2»): same plan, visits 1-3 done and paid up to visit 2 → visit 4 has nothing prepaid left (the soft guard).
const SNAP = { name: 'تقويم أسنان ثابت', code: 'ORT-T1', department: 'الاسنان', minutes: 30, bom: [] };
const lines = (pk, used) => [1, 2, 3, 4, 5, 6].map(n => ({ id: pk + '-e' + n, visit_no: n, quantity: 1, used: n <= used ? 1 : 0, recognized: n <= used ? 2000 : 0, allocated_value: 2000, snapshot: SNAP }));
const inst = (pk, start, billed) => [0, 1, 2, 3, 4, 5, 6].map(n => ({ id: pk + '-i' + n, plan_visit_no: n, due_on: addDays(start, 30 * n), amount: n ? 1500 : 3000, invoice_id: n < billed ? pk + '-inv' + n : null }));
const S1 = addDays(TODAY, -35), S2 = addDays(TODAY, -95);
const PK1 = { id: 'pk1', patient_id: 'pt1', template_id: 'tp1', name: 'خطة تقويم تجربة', status: 'active', payment_schedule: 'visit', contract_price: 12000, visits: 6,
  funded: 4500, recognized: 2000, paid: 4500, due: 1500, lab_cost: 4000, terms: 'تقويم أسنان ثابت — 6 زيارات', expires_on: addDays(S1, 730), lines: lines('pk1', 1), installments: inst('pk1', S1, 3) };
const PK2 = { id: 'pk2', patient_id: 'pt2', template_id: 'tp1', name: 'خطة تقويم تجربة', status: 'active', payment_schedule: 'visit', contract_price: 12000, visits: 6,
  funded: 6000, recognized: 6000, paid: 6000, due: 0, lab_cost: 0, terms: 'تقويم أسنان ثابت — 6 زيارات', expires_on: addDays(S2, 730), lines: lines('pk2', 3), installments: inst('pk2', S2, 3) };
const INV = [['pk1-inv0', 'pt1', 3000, 0], ['pk1-inv1', 'pt1', 1500, 0], ['pk1-inv2', 'pt1', 1500, 1500], ['pk2-inv0', 'pt2', 3000, 0], ['pk2-inv1', 'pt2', 1500, 0], ['pk2-inv2', 'pt2', 1500, 0]]
  .map(([id, pt, total, due]) => ({ id, patient_id: pt, package_id: id.slice(0, 3), total, paid: total - due, due, status: due ? 'issued' : 'paid', reference: 'INV-T-' + id.slice(-1) }));
const BASE = {
  workspace: { id: 'w1', mode: 'live', name: 'مساحة تجربة' },
  patients: [{ id: 'pt1', file_no: 'T-1001', name: 'مريض تجربة 1', phone: '01000000001', credit: 0, due: 1500 }, { id: 'pt2', file_no: 'T-1002', name: 'مريض تجربة 2', phone: '01000000002', credit: 0, due: 0 }],
  services: [{ id: 'ort', code: 'ORT-T1', name: 'تقويم أسنان ثابت', department: 'الاسنان', price: 12000, minutes: 30, bom: [] }],
  providers: [{ id: 'dr1', name: 'طبيب تجربة 1', department: 'الاسنان', doctor_key: 'EMP-T1', active: true }, { id: 'dr2', name: 'طبيب تجربة 2', department: 'الاسنان', doctor_key: 'EMP-T2', active: true }],
  templates: [{ id: 'tp1', code: 'ORTHO-T', name: 'خطة تقويم تجربة', price: 12000, visits: 6, validity_days: 730, orthodontic: true, active: true }],
  appointments: [], visits: [{ id: 'v4', patient_id: 'pt2', visit_no: 'V-T-4', status: 'open', opened_at: ago(25) }],
  orders: [{ id: 'o4', visit_id: 'v4', service_id: 'ort', entitlement_id: 'pk2-e4', status: 'ordered', price: 2000, quantity: 1, discount: 0, provider_id: 'dr1', created_at: ago(24), snapshot: SNAP }],
  packages: [PK1, PK2], invoices: INV, items: [], locations: [], devices: [], suppliers: [], purchases: [], agreements: [], entities: [],
  registers: [{ id: 'rg1', name: 'خزينة تجربة 1' }], shifts: [{ id: 'sh1', register_id: 'rg1', status: 'open' }],
  plan_amendments_enabled: true, ortho_finish_enabled: true, ortho_lab_taken: { pk1: 2000, pk2: 0 }, attended_package_visits: { pk1: [1, 2], pk2: [1, 2, 3, 4] }, split_receipts_enabled: false };

// one stub for every screen: SSMPDDb answers from the fake data above, nothing leaves the page
function stubs(role, manage, name) {
  return `window.SSMPD_CONFIG={};window.SSMPDToast={show(){},error(){},success(){}};
window.SSMPDAuth={currentAdmin:{id:'me',name:${JSON.stringify(name)},role:${JSON.stringify(role)},roles:[${JSON.stringify(role)}]}};
window.SSMPDRoles={canSeeTab:()=>true,rolesOf:a=>[a.role],hasRole:(a,r)=>a.role===r,hasAnyRole:(a,l)=>l.indexOf(a.role)>=0};
try{localStorage.setItem('swnw-reception-guide-v2:me:live','done');}catch(e){}
const SNAP=${JSON.stringify(Object.assign({}, BASE, { can_manage: manage }))},J=x=>JSON.parse(JSON.stringify(x));
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},receptionWorkspaces:async()=>[{id:'w1',mode:'live'}],receptionBootstrap:async()=>'w1',
  receptionSnapshot:async()=>J(SNAP),receptionCommand:async()=>({id:'new'}),
  client:{rpc:async()=>({data:null,error:null}),from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,single:()=>q,maybeSingle:async()=>({data:null}),then:(f,r)=>Promise.resolve({data:[],error:null}).then(f,r)};return q;}}};`;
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
      // an inline element that wraps (the schedule's <output>) is several line boxes, and the next inline thing (the «إنشاء جدول الدفعات»
      // button) can sit on its last line inside the overall rect — so test the middle of its FIRST line box and of its LAST one
      const lr = el.getClientRects(), a = lr[0], z = lr[lr.length - 1];
      const pts = [[a.left + a.width / 2, a.top + 3], [z.left + z.width / 2, z.bottom - 3]];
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
const set = (page, sel, value) => page.locator(sel).first().evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }, value);
const tick = (page, sel) => page.locator(sel).first().evaluate(el => { el.checked = true; el.dispatchEvent(new Event('change', { bubbles: true })); });
const click = (page, sel) => page.locator(sel).first().evaluate(b => b.click()); // also reaches buttons inside closed «⋯» menus
// first VISIBLE match of each selector: bring it in sideways (an RTL box that scrolls sideways), then centre the GROUP — inside the
// modal's own scrolling body first (.rx-modal .modal scrolls, max-height 90vh), then in the window. Elements inside a sticky bar (the
// modal's «حفظ» footer) don't move with the scroll, so they don't count for the centre. A fixed / sticky bar lying over a marked
// element is hidden for this one picture (unhide() puts it back) — same rules as docs/guides/accountant-guide-v1/shots.cjs.
const fit = (page, sels) => page.evaluate(ss => {
  const els = ss.map(s => Array.from(document.querySelectorAll(s)).find(e => e.getClientRects().length)).filter(Boolean);
  if (!els.length) return;
  els.forEach(e => { const r = e.getBoundingClientRect(); if (r.left >= 0 && r.right <= innerWidth) return;
    for (let p = e.parentElement; p && p !== document.body; p = p.parentElement) { const ox = getComputedStyle(p).overflowX;
      if ((ox === 'auto' || ox === 'scroll') && p.scrollWidth > p.clientWidth + 1) { const q = p.getBoundingClientRect(); p.scrollLeft += (r.left + r.right) / 2 - (q.left + q.right) / 2; break; } } });
  const stuck = e => { for (let p = e; p && p !== document.body; p = p.parentElement) { const pos = getComputedStyle(p).position; if (pos === 'sticky' || pos === 'fixed' && !p.classList.contains('modal-backdrop')) return true; } return false; };
  const free = els.filter(e => !stuck(e)), use = free.length ? free : els;
  const mid = () => { const rs = use.map(e => e.getBoundingClientRect()); return (Math.min(...rs.map(r => r.top)) + Math.max(...rs.map(r => r.bottom))) / 2; };
  for (let p = use[0].parentElement; p && p !== document.body && p !== document.documentElement; p = p.parentElement) {
    const cs = getComputedStyle(p); if (/(auto|scroll)/.test(cs.overflowY) && p.scrollHeight > p.clientHeight + 1) { const q = p.getBoundingClientRect(); p.scrollTop += mid() - (q.top + q.bottom) / 2; break; } }
  scrollBy(0, mid() - innerHeight / 2);
  const rs = els.map(e => e.getBoundingClientRect());
  document.querySelectorAll('body *').forEach(f => { if (f.hasAttribute('data-gk') || els.some(e => f.contains(e))) return;
    const pos = getComputedStyle(f).position; if (pos !== 'fixed' && pos !== 'sticky') return;
    const q = f.getBoundingClientRect(); if (!q.width || !q.height) return;
    if (rs.some(r => q.left < r.right && q.right > r.left && q.top < r.bottom && q.bottom > r.top)) { f.setAttribute('data-gk-hid', f.style.visibility || ''); f.style.visibility = 'hidden'; } });
}, sels);
const unhide = page => page.evaluate(() => document.querySelectorAll('[data-gk-hid]').forEach(f => { f.style.visibility = f.getAttribute('data-gk-hid'); f.removeAttribute('data-gk-hid'); }));
const shut = page => page.evaluate(() => document.querySelectorAll('.rx-modal').forEach(m => m.remove()));
const fitShot = (page, name, marks, h) => shot(page, name, marks, async () => { await view(page, h || 1150); await fit(page, marks.map(m => m.sel)); });

async function open(browser, host, role, manage, name) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {})); // «استبدال جدول الدفعات الحالي؟» → yes
  // every request: the page itself, or a file under assets/ of this repo — anything else (any other host or path) is refused
  await page.route('**/*', r => { const u = new URL(r.request().url());
    if (u.host !== host) return r.abort();
    if (u.pathname === '/' || u.pathname === '') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + VIEW + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: stubs(role, manage, name) });
  for (const s of RX) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
  await page.evaluate(() => SSMPDReception.render(document.getElementById('root')));
  await page.waitForSelector('[data-rx-section]'); await page.waitForTimeout(500);
  const skip = page.locator('[data-guide-skip]'); if (await skip.count()) await skip.first().evaluate(b => b.click());
  page.errors = errors; return page;
}
// index.html order (the part these screens need); finance-cash.js gives «تسجيل تحصيل» the same amount / method / receipt / shift fields
// as the live page (SSMPDFinanceCash.helpers.paymentFields)
const RX = ['latin-digits', 'money-format', 'finance/finance-cash', 'reception/reception-controls', 'reception/reception-look', 'reception/reception-services', 'reception/reception-ortho-plan', 'reception/reception-workspace'];
const VIEW = '<div id="app-root"><main class="view" id="view-container" style="padding:12px"><div id="root"></div></main></div>';
const section = async (page, key, sel) => { await shut(page); await click(page, '[data-rx-section="' + key + '"]'); await page.waitForSelector(sel); await page.waitForTimeout(500); };
const SALE = '.rx-modal fieldset:has([data-rx-orthodontic])', LINE = n => '.rx-modal [data-rx-lines] > .rx-line-editor:' + n + ' [data-field="amount"]';

// ── A. reception: the section, the sale with the schedule, the plan card, collecting
async function desk(browser) {
  const page = await open(browser, 'gortho-rx.test', 'reception', false, 'استقبال تجربة 1');
  await fitShot(page, 'home', [{ sel: '[data-rx-section="packages"]', n: 1 }], H);
  await section(page, 'packages', '[data-rv-klist]');
  const CARD = '.rv-pk:has([data-id="pk1"])';
  await fitShot(page, 'pk-list', [{ sel: '.rv-top-actions [data-rx-action="package_sell"]', n: 1 }, { sel: CARD, n: 2 }, { sel: CARD + ' .rv-pacts [data-rx-action="collect-package"]', n: 3 }]);
  // the sale: patient, plan, «احتساب المقدم والأقساط…», the date of the deposit
  await click(page, '[data-rx-action="package_sell"]'); await page.waitForSelector('.rx-modal [data-rx-orthodontic]', { state: 'attached' });
  await set(page, '.rx-modal [name="patient_id"]', 'pt1'); await set(page, '.rx-modal [name="template_id"]', 'tp1');
  await tick(page, '.rx-modal [data-rx-orthodontic]'); await set(page, '.rx-modal [data-rx-start]', TODAY);
  await fitShot(page, 'sell-1', [{ sel: '.rx-modal [name="patient_id"]', n: 1 }, { sel: '.rx-modal [name="template_id"]', n: 2 }, { sel: '.rx-modal [data-rx-orthodontic]', n: 3, pad: 6 },
    { sel: '.rx-modal [data-rx-start]', n: 4 }]);
  await set(page, '.rx-modal [name="ortho_lab_cost"]', '4000');
  await fitShot(page, 'sell-2', [{ sel: '.rx-modal [name="ortho_price"]', n: 1 }, { sel: '.rx-modal [name="ortho_visits"]', n: 2 }, { sel: '.rx-modal [name="ortho_deposit"]', n: 3 },
    { sel: '.rx-modal [name="ortho_lab_cost"]', n: 4 }]);
  await click(page, SALE + ' > button'); await page.waitForTimeout(300); // «إنشاء جدول الدفعات» → the deposit line + one line a visit
  await fitShot(page, 'sell-3', [{ sel: '.rx-modal [name="ortho_schedule"]', n: 1 }, { sel: SALE + ' > output', n: 2 }, { sel: SALE + ' > button', n: 3 }]);
  await fitShot(page, 'sell-4', [{ sel: LINE('first-child'), n: 1 }, { sel: LINE('nth-child(2)'), n: 2 }, { sel: LINE('nth-child(3)'), n: 3 }]);
  await fitShot(page, 'sell-5', [{ sel: LINE('last-child'), n: 1 }, { sel: '.rx-modal .rx-form > footer [type="submit"]', n: 2 }]);
  await shut(page);
  // the plan card («كشف الباكج», in the card's «⋯» while money is owed)
  await click(page, '[data-rx-action="package-detail"][data-id="pk1"]'); await page.waitForSelector('.rx-modal [data-rx-ortho-lab]');
  await fitShot(page, 'plan-card', [{ sel: '.rx-modal [data-rx-ortho-lab]', n: 1 }, { sel: '.rx-modal .rv-tot', n: 2 }, { sel: '.rx-modal .rv-vstep.next', n: 3 }]);
  await fitShot(page, 'plan-pay', [{ sel: '.rx-modal .rv-inst', n: 1 }, { sel: '.rx-modal .rv-inst:has([data-rx-action="collect-invoice"])', n: 2 },
    { sel: '.rx-modal .rv-mf [data-rx-action="collect-package"]', n: 3 }]);
  await shut(page);
  // collecting the visit's installment from the card
  await click(page, '.rv-pk [data-rx-action="collect-package"][data-id="pk1"]'); await page.waitForSelector('.rx-modal [data-rx-package-balance]');
  // the method starts on «اختر», and the shift box only shows once cash or card is picked (SSMPDFinanceCash bindPaymentFields)
  await set(page, '.rx-modal [name="method"]', 'cash'); await set(page, '.rx-modal [name="shift_id"]', 'sh1');
  await fitShot(page, 'collect', [{ sel: '.rx-modal [data-rx-package-balance]', n: 1 }, { sel: '.rx-modal [name="amount"]', n: 2 }, { sel: '.rx-modal [name="method"]', n: 3 },
    { sel: '.rx-modal [name="shift_id"]', n: 4 }, { sel: '.rx-modal .rx-form > footer [type="submit"]', n: 5 }]);
  if (page.errors.length) console.log('desk errors', page.errors.slice(0, 5));
  await page.close();
}

// ── B. reception: a visit of the plan with nothing prepaid left → the warning + the required tick
async function visit(browser) {
  const page = await open(browser, 'gortho-visit.test', 'reception', false, 'استقبال تجربة 1');
  await section(page, 'visits', '[data-rx-action="visit-detail"][data-id="v4"]');
  await click(page, '[data-rx-action="visit-detail"][data-id="v4"]'); await page.waitForSelector('.rx-modal .rv-orow [data-rx-action="execute"]');
  await fitShot(page, 'visit-open', [{ sel: '.rx-modal .rv-orow', n: 1 }, { sel: '.rx-modal .rv-orow [data-rx-action="execute"][data-id="o4"]', n: 2 }], H);
  await click(page, '.rx-modal [data-rx-action="execute"][data-id="o4"]'); await page.waitForSelector('.rx-modal [data-rx-ortho-unfunded]');
  await tick(page, '.rx-modal [name="ortho_unfunded_ok"]');
  await fitShot(page, 'unpaid', [{ sel: '.rx-modal [data-rx-ortho-unfunded]', n: 1 }, { sel: '.rx-modal [name="ortho_unfunded_ok"]', n: 2, pad: 6 },
    { sel: '.rx-modal .rx-form > footer [type="submit"]', n: 3 }]);
  if (page.errors.length) console.log('visit errors', page.errors.slice(0, 5));
  await page.close();
}

// ── C. a manager of the space («إدارة المساحة»): «التقويم خلص بدري» and «طلب إيقاف وتسوية» on the plan card
async function manager(browser) {
  const page = await open(browser, 'gortho-mgr.test', 'general_manager', true, 'مدير تجربة 1');
  await section(page, 'packages', '[data-rv-klist]');
  await click(page, '[data-rx-action="package-detail"][data-id="pk1"]'); await page.waitForSelector('.rx-modal [data-rx-action="ortho-finish"]', { state: 'attached' });
  await fitShot(page, 'plan-tools', [{ sel: '.rx-modal .rv-mf [data-rx-action="ortho-finish"]', n: 1 }, { sel: '.rx-modal .rv-mf [data-rx-action="request-package-cancel"]', n: 2 }], H);
  await click(page, '.rx-modal [data-rx-action="ortho-finish"]'); await page.waitForSelector('.rx-modal [name="provider_id"]');
  await set(page, '.rx-modal [name="provider_id"]', 'dr1'); await set(page, '.rx-modal [name="reason"]', 'الدكتور أكد إن التقويم خلص قبل ميعاده');
  await fitShot(page, 'finish', [{ sel: '.rx-modal .rx-form > p:first-child', n: 1 }, { sel: '.rx-modal [name="provider_id"]', n: 2 }, { sel: '.rx-modal [name="reason"]', n: 3 },
    { sel: '.rx-modal .rx-form > footer [type="submit"]', n: 4 }]);
  if (page.errors.length) console.log('manager errors', page.errors.slice(0, 5));
  await page.close();
}

module.exports = { desk, visit, manager };
if (require.main === module) (async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try {
    for (const part of (process.env.PART || 'desk,visit,manager').split(',')) {
      try { await module.exports[part](browser); } catch (e) { failed.push(part + ' (boot): ' + e.message.split('\n')[0]); console.log('FAIL boot', part, e.message.split('\n')[0]); }
    }
  } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED:\n' + failed.join('\n')); process.exit(1); }
  console.log('all shots ok →', OUT);
})();
