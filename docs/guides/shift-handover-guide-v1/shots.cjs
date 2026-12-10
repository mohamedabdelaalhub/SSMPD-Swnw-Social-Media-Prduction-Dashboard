// «دليل تسليم وتسلّم الوردية والخزن» — real phone screenshots (owner rule 2026-12-09, docs/guides/README.md: every guide has the
// dashboard's phone screen with numbered call-outs). The REAL screens at 390 × 844, scale 2, every stylesheet of index.html and the
// real scripts in index.html order (the finance range + the reception shift scripts + branch-selector.js), the real app header
// (app.js renderShell), and a FAKE server that answers in the shape of the live RPCs:
//   clinic_finance_snapshot / clinic_booking_snapshot (via SSMPDDb.financeSnapshot / bookingSnapshot), clinic_reception_shift_reminder,
//   clinic_reception_shift_guard, clinic_finance_peer_handover (options / inbox), clinic_finance_open_drawers,
//   clinic_finance_main_count_status, clinic_finance_count_check / count_repeat, clinic_finance_intermediate, branches_context …
// Every server function behind these screens is exercised on PGlite by its own test (tests/peer-cash-handover-sql.cjs,
// treasury-handover-main-sql.cjs, shift-count-check-sql.cjs, main-treasury-count-sql.cjs, cash-case-settlement-sql.cjs,
// reception-shift-guard-sql.cjs, branches-foundation-sql.cjs, branch-main-treasury-sql.cjs, close-shift-blind-switch-sql.cjs) —
// the pictures only need the screens. Test data only: fake names («استقبال تجربة 1», «مدير مالي تجربة»), no patient, no live database.
// Writes <name>.png into .guide-out/shift-handover-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/shift-handover-guide-v1/shots.cjs   (ONLY=name1,name2 to redo a few)
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'shift-handover-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const W = 390, H = 844, DPR = 2;
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const BRANCHES = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }, { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', is_default: false }];

async function shot(page, name, marks, fn) {
  if (ONLY && !ONLY.includes(name)) return;
  try {
    if (fn) await fn();
    await page.waitForTimeout(350); await anonymize(page); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
// a few UI sentences name real staff (who approves / who holds a custody): the pictures say the role instead — no real names in a guide
const NAMES = [['أ/محمود', 'المدير المالي'], ['محمود', 'المدير المالي'], ['د. دينا', 'المدير العام'], ['محمد عبدالعال', 'المالك'], ['خزينة مريم', 'الخزينة الوسيطة'], ['مريم', 'أمينة الخزينة الوسيطة'], ['شروق شلتوت', 'مسؤولة المنصات'], ['شروق', 'مسؤولة المنصات']];
const anonymize = page => page.evaluate(names => { const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n;
  while ((n = w.nextNode())) { let t = n.nodeValue, o = t; for (const [a, b] of names) t = t.split(a).join(b); if (t !== o) n.nodeValue = t; }
  document.querySelectorAll('input,textarea').forEach(i => { for (const [a, b] of names) if (i.value.includes(a)) i.value = i.value.split(a).join(b); }); }, NAMES);
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
const topOf = (page, sel, off) => page.locator(sel).first().evaluate((e, o) => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -(o || 70)); }, off);
const closeModals = page => page.evaluate(() => document.querySelectorAll('.fc-modal,.modal-backdrop,.shift-reminder-backdrop,.cc-modal,.mc-rw-back,.br-ov').forEach(x => x.remove()));

function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  const fin = js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory)\//.test(f) || /reception-shift-expenses\.js$|branch-selector\.js$/.test(f));
  const rx = ['assets/js/reception/peer-handover.js', 'assets/js/reception/reception-shift-guard.js', 'assets/js/reception/reception-shift-reminder.js'];
  return { css, fin, rx };
}

// ── the fake server: one data set, «me» changes per scene ──────────────────────────────────────────────────────────────────────
function world(me) {
  const RX1 = { id: 'rx1', name: 'استقبال تجربة 1' }, RX2 = { id: 'rx2', name: 'استقبال تجربة 2' }, FM = { id: 'fm', name: 'مدير مالي تجربة' }, INT = { id: 'int', name: 'أمينة خزينة تجربة' };
  const registers = [
    { id: 'reg-main', name: 'الخزينة الرئيسية', treasury_kind: 'main', operation_mode: 'both', account_code: '1111', balance: 46250, petty_limit: 0, branch_id: SONO },
    { id: 'reg-rx1', name: 'خزنة الاستقبال 1', treasury_kind: 'collection', operation_mode: 'receive', account_code: '1112', assigned_to: 'rx1', parent_register_id: 'reg-main', balance: 0, petty_limit: 0, branch_id: SONO },
    { id: 'reg-rx2', name: 'خزنة الاستقبال 2', treasury_kind: 'collection', operation_mode: 'receive', account_code: '1113', assigned_to: 'rx2', parent_register_id: 'reg-main', balance: 0, petty_limit: 0, branch_id: SONO },
    { id: 'reg-int', name: 'الخزينة الوسيطة', treasury_kind: 'collection', operation_mode: 'receive', account_code: '1114', assigned_to: 'int', parent_register_id: 'reg-main', balance: 14200, petty_limit: 0, branch_id: SONO },
    { id: 'reg-zm', name: 'الخزينة الرئيسية — زمزم', treasury_kind: 'main', operation_mode: 'both', account_code: '1116', balance: 0, petty_limit: 0, branch_id: ZM }];
  const shifts = [
    { id: 'sh-main', register_id: 'reg-main', register_name: 'الخزينة الرئيسية', cashier_id: 'fm', cashier_name: FM.name, status: 'open', opened_at: ago(30), is_main: true },
    { id: 'sh-rx1', register_id: 'reg-rx1', register_name: 'خزنة الاستقبال 1', cashier_id: 'rx1', cashier_name: RX1.name, status: 'open', opened_at: ago(7), expected: 8500, blind_off: true },
    { id: 'sh-rx2', register_id: 'reg-rx2', register_name: 'خزنة الاستقبال 2', cashier_id: 'rx2', cashier_name: RX2.name, status: 'open', opened_at: ago(3) },
    { id: 'sh-old', register_id: 'reg-rx2', register_name: 'خزنة الاستقبال 2', cashier_id: 'rx2', cashier_name: RX2.name, status: 'submitted', opened_at: ago(30), ended_at: ago(21), end_counted: 6150, end_expected: 6200, counted: 6150, expected: 6200, difference: -50, note: 'سلّمت للرئيسية' },
    { id: 'sh-done', register_id: 'reg-rx1', register_name: 'خزنة الاستقبال 1', cashier_id: 'rx1', cashier_name: RX1.name, status: 'reviewed', opened_at: ago(54), ended_at: ago(45), end_counted: 7300, end_expected: 7300, counted: 7300, expected: 7300, difference: 0, review_note: 'مطابقة' }];
  const transfers = [
    { id: 'tr-1', from_shift: 'sh-old', from_register: 'خزنة الاستقبال 2', to_register: 'reg-main', to_register_name: 'الخزينة الرئيسية', amount: 6150, reference: 'SHIFT-5a1e0c2b-0000', end_difference: -50, status: 'approved', created_by: 'rx2', created_at: ago(21), reviewed_at: ago(20), review_note: 'استلمت وعدّيت' },
    { id: 'tr-2', from_shift: 'sh-done', from_register: 'خزنة الاستقبال 1', to_register: 'reg-main', to_register_name: 'الخزينة الرئيسية', amount: 7300, reference: 'SHIFT-9b3c7d1e-0000', end_difference: 0, status: 'approved', created_by: 'rx1', created_at: ago(45), reviewed_at: ago(44), review_note: 'مطابق' }];
  const mine = s => s.cashier_id === me.id;
  const cash_cases = [
    { id: 'cc-1', shift_id: 'sh-old', register_name: 'خزنة الاستقبال 2', cashier_name: RX2.name, cashier_id: 'rx2', difference: -50, status: 'open', created_at: ago(20), business_date: '2026-12-09' },
    { id: 'cc-2', shift_id: 'sh-x', register_name: 'خزنة الاستقبال 1', cashier_name: RX1.name, cashier_id: 'rx1', difference: 100, status: 'decided', created_at: ago(70), business_date: '2026-12-07', review_note: 'مريض دفع مرتين', responsibility: 'system', decision: 'adjust' }];
  const snap = {
    me: me.id, today: '2026-12-10', closed_through: '2026-10-31', can_create: true, can_review: !!me.review, registers: registers.filter(r => r.branch_id === SONO),
    treasury_main: { id: 'reg-main', name: FM.name, register: 'الخزينة الرئيسية' }, treasury_staff: [RX1, RX2, INT],
    shifts: shifts.filter(s => me.review || mine(s)), active_shifts: shifts.filter(s => s.status === 'open' && (me.review || mine(s))),
    treasury_transfers: transfers.filter(t => me.review || t.created_by === me.id), cash_cases: me.review ? cash_cases : [],
    invoices: [], payments: [], requests: [], trial: [], entries: [], audit: [], disbursements: [], finance_accounts: [
      { code: '1111', name: 'الخزينة الرئيسية', kind: 'asset', is_system: true }, { code: '1112', name: 'خزنة الاستقبال 1', kind: 'asset' }, { code: '1113', name: 'خزنة الاستقبال 2', kind: 'asset' }, { code: '1114', name: 'الخزينة الوسيطة', kind: 'asset' }, { code: '1116', name: 'الخزينة الرئيسية — زمزم', kind: 'asset' },
      { code: '4110', name: 'إيراد الخدمات', kind: 'income' }, { code: '5216', name: 'تحاليل خارجية', kind: 'expense' }],
    doctor_contracts: [], suppliers: [], employment_contracts: [], employee_balances: [], business_requests: []
  };
  const booking = Object.assign({}, snap, { advance_data: { can_create: true, can_review: !!me.review, shifts: shifts.filter(s => mine(s) && s.status === 'open'), registers: registers.filter(r => r.assigned_to === me.id), advances: [], bookings: [], refunds: [], messages: [] } });
  return { RX1, RX2, FM, INT, registers, shifts, transfers, snap, booking };
}

async function openApp(browser, me, opts) {
  opts = opts || {};
  const { css, fin, rx } = lists(), W0 = world(me);
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://gshift.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname));
    if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://gshift.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  const branchCtx = me.seesAll ? { branches: BRANCHES, active_branch_id: me.branch === undefined ? SONO : me.branch, can_switch: true, sees_all: true, can_report: true, company: {} }
    : { branches: [BRANCHES[me.branchIdx || 0]], active_branch_id: BRANCHES[me.branchIdx || 0].id, can_switch: false, sees_all: false, can_report: true, company: {} };
  await page.addScriptTag({ content: `window.W0=${JSON.stringify(W0)};window.ME=${JSON.stringify(me)};window.BR=${JSON.stringify(branchCtx)};window.FAKE=${JSON.stringify(opts.fake || {})};window.rpcCalls=[];
    window.SSMPDAuth={currentAdmin:{id:ME.id,name:ME.name,role:ME.role,extra_roles:ME.extra||[]}};window.SSMPD_CONFIG={centerName:'سونو'};window.SSMPDToast={show(m){window.lastToast=m;}};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    const ans=d=>Promise.resolve({data:d,error:null});
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>JSON.parse(JSON.stringify(W0.snap)),bookingSnapshot:async()=>JSON.parse(JSON.stringify(W0.booking)),
      financeInsuranceMonth:async()=>({}),financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      financeTreasuryCommand:async(a,p)=>{rpcCalls.push('treasury:'+a);return {};},bookingShift:async(a,p)=>{rpcCalls.push('booking_shift:'+a);return {};},financeOpenShift:async()=>{rpcCalls.push('open_shift');return {};},
      client:{rpc:async(n,a)=>{const act=a&&a.p_action;rpcCalls.push(n+':'+(act||''));
        if(FAKE[n]!==undefined){const v=FAKE[n];if(v&&typeof v==='object'&&!Array.isArray(v)&&v.__by_action)return ans(v[act]!==undefined?v[act]:{});if(v&&v.__error)return {data:null,error:{message:v.__error}};return ans(v);}
        if(n==='branches_context'||n==='set_active_branch'){if(n==='set_active_branch')BR.active_branch_id=a.p_branch;return ans(JSON.parse(JSON.stringify(BR)));}
        return ans(null);},
        from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;},
        auth:{getUser:async()=>({data:{user:{id:'uid-1'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  for (const f of ['latin-digits', 'roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(t => { const b = document.getElementById('brand-section-name'); if (b) b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">' + t + '</span>'; }, opts.section || 'الحسابات');
  for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  for (const f of fin.concat(rx)) { try { await page.addScriptTag({ path: path.join(ROOT, f) }); } catch (e) { errors.push(f + ': ' + e.message); } }
  page.errors = errors;
  return page;
}
async function accounting(page) {
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); SSMPDRenderAccounting.render(v); });
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
}
async function go(page, id) {
  await closeModals(page);
  const it = page.locator('.acs-rail [data-acs-go="' + id + '"]');
  if (!(await it.isVisible().catch(() => false))) { await page.click('[data-acs-open]'); await page.waitForTimeout(450); }
  await it.click(); await page.waitForTimeout(1000);
  await page.evaluate(() => scrollTo(0, 0));
}
async function bookingCash(page) {
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); v.innerHTML = ''; SSMPDBookingCash.render(v); });
  await page.waitForSelector('.bcv', { state: 'attached' }); await page.waitForTimeout(500);
}

// ── scenes ───────────────────────────────────────────────────────────────────────────────────────────────────────────────────
const ME = {
  rx1: { id: 'rx1', name: 'استقبال تجربة 1', role: 'reception' },
  rx2: { id: 'rx2', name: 'استقبال تجربة 2', role: 'reception' },
  fm: { id: 'fm', name: 'مدير مالي تجربة', role: 'financial_manager', review: true, seesAll: true },
  acc: { id: 'acc', name: 'محاسب تجربة', role: 'accountant' },
  int: { id: 'int', name: 'أمينة خزينة تجربة', role: 'accountant' },
  gm: { id: 'gm', name: 'مدير عام تجربة', role: 'general_manager', review: true }
};
const PEER = { __by_action: true,
  options: { shift: { id: 'sh-rx1', register: 'خزنة الاستقبال 1', available: 8500 }, main: { register_id: 'reg-main', register: 'الخزينة الرئيسية', name: 'مدير مالي تجربة' },
    colleagues: [{ shift_id: 'sh-rx2', name: 'استقبال تجربة 2', register: 'خزنة الاستقبال 2' }, { shift_id: 'sh-int', name: 'أمينة خزينة تجربة', register: 'الخزينة الوسيطة' }] },
  inbox: { incoming: [], outgoing: [] } };
const COLLECT = { shift: { id: 'sh-rx1', register: 'خزنة الاستقبال 1', opened_at: ago(7) }, total: 11350, count: 14,
  methods: [{ method: 'cash', label: 'نقدي', total: 8500, count: 10 }, { method: 'pos', label: 'فيزا', total: 2100, count: 3 }, { method: 'instapay', label: 'إنستا باي', total: 750, count: 1 }] };
const rxFake = extra => Object.assign({ clinic_finance_peer_handover: PEER, clinic_finance_my_collections: COLLECT, clinic_reception_shift_reminder: { state: 'hidden' },
  clinic_reception_shift_guard: { locked: false }, clinic_finance_my_handover_nudges: [], clinic_finance_count_repeat: { same: false },
  clinic_finance_count_check: { __by_action: true, check: { enabled: true, match: false, left: 2 } }, clinic_finance_shift_movements: null, clinic_finance_day_movements: null }, extra || {});
// eligibility of the shift reminder = a reception account that can open «الاستقبال والخدمات»
const deskNav = page => page.evaluate(() => { if (!document.querySelector('[data-goto="reception_services"]')) { const b = document.createElement('button'); b.hidden = true; b.setAttribute('data-goto', 'reception_services'); document.body.appendChild(b); } });

async function reception(browser) {
  // 1) «افتح وردية اليوم» + the lock card + «فتح وردية استقبال» (no shift yet)
  let page = await openApp(browser, ME.rx1, { section: 'خزينة الاستقبال والحجوزات', noShift: true,
    fake: rxFake({ clinic_finance_my_collections: { shift: null }, clinic_reception_shift_reminder: { state: 'need_open', reason: 'punched', first_in: ago(0.4) }, clinic_reception_shift_guard: { locked: true, reason: 'need_open', exp_start: ago(1.3) } }) });
  await page.evaluate(() => { W0.booking.advance_data.shifts = []; W0.booking.shifts = []; W0.booking.active_shifts = []; });
  await bookingCash(page); await deskNav(page);
  await page.evaluate(() => SSMPDShiftReminder.refresh()); await page.waitForSelector('[data-shift-reminder]', { timeout: 8000 });
  await shot(page, 'rx-reminder', [{ sel: '[data-shift-open]', n: 1 }, { sel: '[data-shift-later]', n: 2 }]);
  await page.click('[data-shift-later]'); await page.waitForTimeout(300);
  await page.evaluate(() => { const v = document.getElementById('view-container'); const s = document.createElement('div'); s.className = 'rx-shell'; v.prepend(s); SSMPDShiftGuard.refresh(); });
  await page.waitForSelector('[data-rsg-open]', { timeout: 8000 });
  await shot(page, 'rx-guard', [{ sel: '[data-rsg-open]', n: 1 }, { sel: '[data-shift-fab]', n: 2 }], async () => { await page.evaluate(() => scrollTo(0, 0)); });
  await page.evaluate(() => document.querySelectorAll('.rx-shell').forEach(x => x.remove()));
  await shot(page, 'rx-cash-open', [{ sel: '[data-fin-action="booking-open"]', n: 1 }], async () => { await center(page, '[data-fin-action="booking-open"]'); });
  await page.click('[data-fin-action="booking-open"]'); await page.waitForSelector('.fc-modal form');
  await page.locator('.fc-modal select[name=register_id]').selectOption('reg-rx1');
  await shot(page, 'rx-open-form', [{ sel: '.fc-modal select[name=register_id]', n: 2 }, { sel: '.fc-modal [type=submit]', n: 3 }]);
  await page.close();

  // 2) the shift is open: green safe, «خزينة الاستقبال والحجوزات», the end count and the count check
  page = await openApp(browser, ME.rx1, { section: 'خزينة الاستقبال والحجوزات', fake: rxFake({ clinic_reception_shift_reminder: { state: 'open', opened_at: ago(7) } }) });
  await bookingCash(page); await deskNav(page);
  await page.evaluate(() => SSMPDShiftReminder.refresh()); await page.waitForSelector('[data-shift-fab]', { timeout: 8000 });
  await page.waitForSelector('.bcv-coll,[data-bcv-collections-slot] *', { timeout: 4000 }).catch(() => {});
  await shot(page, 'rx-cash-mine', [{ sel: '[data-bcv-collections-slot] .bcv-coll', n: 1, pad: 2 }], async () => { await topOf(page, '.bcv-head', 150); });
  await shot(page, 'rx-cash-acts', [{ sel: '[data-ft-peer]', n: 2 }, { sel: '.bcv-acts [data-fin-action="treasury-end"]', n: 3 }], async () => { await center(page, '.bcv-acts'); });
  await page.click('[data-shift-fab]'); await page.waitForSelector('[data-shift-reminder]');
  await shot(page, 'rx-safe-open', [{ sel: '[data-shift-open]', n: 1 }, { sel: '[data-shift-peer]', n: 2 }]);
  await page.click('[data-shift-later]');
  await page.click('.bcv-acts [data-fin-action="treasury-end"]'); await page.waitForSelector('.fc-modal form');
  for (const [k, v] of [['c200', '35'], ['c100', '12'], ['c50', '4'], ['c10', '5']]) await page.fill('.fc-modal [name=' + k + ']', v);
  await shot(page, 'rx-end-count', [{ sel: '.fc-modal .fc-counts', n: 1, pad: 2 }], async () => { await page.evaluate(() => { const f = document.querySelector('.fc-modal form'); if (f) f.scrollTop = 0; }); });
  await shot(page, 'rx-end-count-2', [{ sel: '.fc-modal [name=note]', n: 2 }, { sel: '.fc-modal [type=submit]', n: 3 }], async () => { await center(page, '.fc-modal [type=submit]'); });
  await page.click('.fc-modal [type=submit]'); await page.waitForSelector('[data-cc-ok]');
  await shot(page, 'rx-count-review', [{ sel: '.cc-table', n: 1, pad: 2 }, { sel: '[data-cc-ok]', n: 2 }, { sel: '[data-cc-back]', n: 3 }]);
  await page.click('[data-cc-ok]'); await page.waitForSelector('[data-cc-recount]');
  await shot(page, 'rx-count-mismatch', [{ sel: '[data-cc-recount]', n: 1 }, { sel: '[data-cc-anyway]', n: 2 }, { sel: '[data-cc-reason]', n: 3 }]);
  await closeModals(page);
  // «تسليم»: choice, to a colleague, to the main treasury
  await page.evaluate(() => SSMPDPeerHandover.openChoice()); await page.waitForSelector('[data-peer-choice-main]');
  await shot(page, 'rx-choice', [{ sel: '[data-peer-choice-main]', n: 1 }, { sel: '[data-peer-choice-peer]', n: 2 }]);
  await page.click('[data-peer-choice-peer]'); await page.waitForSelector('[data-peer-form]');
  await page.locator('[data-peer-form] select[name=to]').selectOption('sh-rx2'); await page.fill('[data-peer-form] [name=amount]', '3000');
  await shot(page, 'rx-send-peer', [{ sel: '[data-peer-form] select[name=to]', n: 1 }, { sel: '[data-peer-form] .peer-mode', n: 2 }, { sel: '[data-peer-form] [name=amount]', n: 3 }, { sel: '[data-peer-form] [type=submit]', n: 4 }]);
  await closeModals(page);
  await page.evaluate(() => SSMPDPeerHandover.openSend({ only: 'main' })); await page.waitForSelector('[data-peer-form]');
  await page.locator('[data-peer-form] input[name=mode][value=end]').check(); await page.waitForTimeout(200);
  for (const [k, v] of [['c200', '35'], ['c100', '12'], ['c50', '4'], ['c10', '5']]) await page.fill('[data-peer-form] [name=' + k + ']', v);
  await shot(page, 'rx-send-main', [{ sel: '[data-peer-main-hint]', n: 1, pad: 2 }, { sel: '[data-peer-form] .peer-mode:has(input[value=end])', n: 2 }, { sel: '[data-peer-form] .fc-counts', n: 3, pad: 2 }],
    async () => { await page.evaluate(() => { const b = document.querySelector('[data-peer-send] .shift-reminder'); if (b) b.scrollTop = 0; }); });
  await closeModals(page);
  if (page.errors.length) console.log('rx errors', page.errors.slice(0, 6));
  await page.close();

  // 3) the receiving colleague + the nudge
  page = await openApp(browser, ME.rx2, { section: 'خزينة الاستقبال والحجوزات', fake: rxFake({ clinic_finance_peer_handover: { __by_action: true, inbox: { incoming: [{ id: 'h1', from_name: 'استقبال تجربة 1', amount: 3000, end_of_shift: false, note: 'نص الشيفت' }], outgoing: [] } } }) });
  await bookingCash(page);
  await page.evaluate(() => SSMPDPeerHandover.poll()); await page.waitForSelector('[data-peer-in]', { timeout: 8000 });
  await page.fill('[data-peer-in] [name=counted]', '3000');
  await shot(page, 'rx-incoming', [{ sel: '[data-peer-in] [name=counted]', n: 1 }, { sel: '[data-peer-in] [type=submit]', n: 2 }, { sel: '[data-peer-reject]', n: 3 }, { sel: '[data-peer-later]', n: 4 }]);
  await page.close();
  page = await openApp(browser, ME.rx2, { section: 'خزينة الاستقبال والحجوزات', fake: rxFake({ clinic_finance_my_handover_nudges: [{ id: 'n1', from_name: 'مدير مالي تجربة', register: 'خزنة الاستقبال 2', note: 'آخر اليوم' }] }) });
  await bookingCash(page);
  await page.evaluate(() => SSMPDPeerHandover.poll()); await page.waitForSelector('[data-peer-nudge]', { timeout: 8000 });
  await shot(page, 'rx-nudge', [{ sel: '[data-nudge-go]', n: 1 }, { sel: '[data-nudge-later]', n: 2 }]);
  await page.close();

  // 4) the handover was refused → «عِد الجرد وسلّم تاني»
  page = await openApp(browser, ME.rx1, { section: 'خزينة الاستقبال والحجوزات', fake: rxFake() });
  await page.evaluate(() => { const s = W0.booking.shifts.find(x => x.id === 'sh-rx1'); s.ended_at = new Date(Date.now() - 3600e3).toISOString(); s.end_counted = 8300;
    (W0.booking.active_shifts || []).forEach(x => { if (x.id === 'sh-rx1') { x.ended_at = s.ended_at; x.end_counted = 8300; } });
    W0.booking.advance_data.shifts.forEach(x => { if (x.id === 'sh-rx1') x.ended_at = s.ended_at; });
    W0.booking.treasury_transfers = [{ id: 'tr-r', from_shift: 'sh-rx1', from_register: 'خزنة الاستقبال 1', to_register: 'reg-main', to_register_name: 'الخزينة الرئيسية', amount: 8300, reference: 'SHIFT-1c2d3e4f-0000', end_difference: -200, status: 'rejected', created_by: 'rx1', created_at: new Date(Date.now() - 3600e3).toISOString(), reviewed_at: new Date(Date.now() - 1800e3).toISOString(), review_note: 'العد ناقص ورقة 200 — عدّ تاني' }]; });
  await bookingCash(page);
  await shot(page, 'rx-rejected', [{ sel: '[data-fin-action="treasury-recount"]', n: 1 }], async () => { await center(page, '[data-fin-action="treasury-recount"]'); });
  await page.close();
}
module.exports.reception = reception;
module.exports = Object.assign(module.exports, { openApp, accounting, go, bookingCash, shot, center, topOf, closeModals, world, OUT, failed, BRANCHES, SONO, ZM, GR, ago, ME });
if (require.main === module) (async () => {
  const browser = await chromium.launch();
  try { for (const part of (process.env.PART || 'reception,finance,branches').split(',')) await module.exports[part](browser); } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED:\n' + failed.join('\n')); process.exitCode = 1; }
})();
const MAINCOUNT = { configured: true, is_custodian: true, can_count: true, can_review: true, open_shift: { opened_at: ago(26), custodian: 'مدير مالي تجربة' },
  last_count: { at: ago(26), by: 'مدير مالي تجربة', counted: 41200, expected: 41200, difference: 0 }, pending_reviews: 1, overdue_reviews: 0,
  pending: [{ id: 'mc1', closed_at: ago(26), by: 'مدير مالي تجربة', counted: 41200, expected: 41200, mine: true }] };
const DRAWERS = { my_main_shift: true, main_register: { name: 'الخزينة الرئيسية' }, drawers: [
  { register: 'خزنة الاستقبال 1', cashier: 'استقبال تجربة 1', cashier_id: 'rx1', shift_id: 'sh-rx1', opened_at: ago(8), ended_at: ago(1), end_counted: 8450, cash: 8450, pending: { id: 'tr-p', amount: 8450, created_by: 'rx1' } },
  { register: 'خزنة الاستقبال 2', cashier: 'استقبال تجربة 2', cashier_id: 'rx2', shift_id: 'sh-rx2', opened_at: ago(3), cash: 2300 }] };
const finFake = extra => Object.assign({ clinic_finance_main_count_status: MAINCOUNT, clinic_finance_open_drawers: DRAWERS, clinic_finance_main_custody: { __by_action: true, status: { configured: false } },
  clinic_finance_main_treasury_balance: null, clinic_finance_my_shift_collections: null, clinic_finance_shift_movements: null, clinic_finance_day_movements: null, clinic_reception_shift_watch: null,
  clinic_finance_count_check: { __by_action: true, attempts: [{ case_id: 'cc-1', attempts: [{ counted: 6100, at: ago(21.2), matched: false }, { counted: 6150, at: ago(21.1), matched: false }] }], settings: { enabled: true, can_change: true } },
  clinic_finance_case_settle: { __by_action: true, list: [] } }, extra || {});
const pendingTransfer = page => page.evaluate(() => { const s = W0.snap.shifts.find(x => x.id === 'sh-rx1'); s.ended_at = new Date(Date.now() - 3600e3).toISOString(); s.end_counted = 8450;
  W0.snap.treasury_transfers.unshift({ id: 'tr-p', from_shift: 'sh-rx1', from_register: 'خزنة الاستقبال 1', to_register: 'reg-main', to_register_name: 'الخزينة الرئيسية', amount: 8450, reference: 'SHIFT-7e8f9a0b-0000', end_difference: -50, status: 'pending', created_by: 'rx1', created_at: new Date(Date.now() - 3600e3).toISOString() }); });
async function finance(browser) {
  let page = await openApp(browser, ME.fm, { fake: finFake() });
  await page.evaluate(() => { W0.snap.cash_cases = [
      { id: 'cc-1', shift_id: 'sh-old', register_name: 'خزنة الاستقبال 2', cashier_name: 'استقبال تجربة 2', cashier_id: 'rx2', difference: -50, status: 'recorded', created_at: new Date(Date.now() - 20 * 3600e3).toISOString() },
      { id: 'cc-3', shift_id: 'sh-y', register_name: 'خزنة الاستقبال 1', cashier_name: 'استقبال تجربة 1', cashier_id: 'rx1', difference: -200, status: 'responsibility', responsibility: 'unknown', created_at: new Date(Date.now() - 50 * 3600e3).toISOString() },
      { id: 'cc-2', shift_id: 'sh-x', register_name: 'خزنة الاستقبال 1', cashier_name: 'استقبال تجربة 1', cashier_id: 'rx1', difference: 100, status: 'decided', responsibility: 'system', decision: 'adjust', created_at: new Date(Date.now() - 70 * 3600e3).toISOString() }]; });
  await pendingTransfer(page); await accounting(page);
  await shot(page, 'fm-menu', [{ sel: '.acs-rail [data-acs-go="shifts"]', n: 1 }],
    async () => { await page.click('[data-acs-open]'); await page.waitForTimeout(500); await page.evaluate(() => { const r = document.querySelector('.acs-rail'); if (r) r.scrollTop = 0; }); });
  await shot(page, 'fm-menu-2', [{ sel: '.acs-rail [data-acs-go="intermediate"]', n: 1 }, { sel: '.acs-rail [data-acs-go="cases"]', n: 2 }],
    async () => { await center(page, '.acs-rail [data-acs-go="drawer-float"]'); });
  await go(page, 'shifts'); await page.waitForSelector('[data-mc-count]', { timeout: 8000 });
  await shot(page, 'fm-main-count', [{ sel: '[data-mc-count]', n: 1 }, { sel: '.mc-facts', n: 2, pad: 2 }], async () => { await topOf(page, '[data-fc-main-count]', 200); });
  await page.click('[data-mc-count]'); await page.waitForSelector('[data-mc-count-form]');
  for (const [k, v] of [['c_200', '150'], ['c_100', '80'], ['c_50', '60'], ['c_20', '10']]) await page.fill('[data-mc-count-form] [name=' + k + ']', v);
  await page.fill('[data-mc-count-form] [name=note]', 'جرد آخر اليوم');
  await shot(page, 'fm-main-count-form', [{ sel: '[data-mc-count-form] [name=c_200]', n: 1 }, { sel: '[data-mc-count-form] .mc-total', n: 2 }, { sel: '[data-mc-count-form] [type=submit]', n: 3 }], async () => { await topOf(page, '[data-mc-count-form] [name=c_200]', 230); });
  await page.click('[data-mc-cancel]');
  await page.click('[data-ta-btn="drawers"]'); await page.waitForSelector('[data-fc-nudge]', { timeout: 8000 });
  await shot(page, 'fm-drawers', [{ sel: '.fc-drawer [data-fin-action="treasury-review"]', n: 1 }, { sel: '[data-fc-nudge]', n: 2 }], async () => { await center(page, '.fc-drawer'); });
  await page.click('.fc-drawer [data-fin-action="treasury-review"]'); await page.waitForSelector('.fc-modal form');
  await page.locator('.fc-modal select[name=approve]').selectOption('true'); await page.fill('.fc-modal [name=note]', 'عدّيت 8,450 واستلمت');
  await shot(page, 'fm-receive', [{ sel: '.fc-modal select[name=approve]', n: 1 }, { sel: '.fc-modal [name=note]', n: 2 }, { sel: '.fc-modal [type=submit]', n: 3 }]);
  await closeModals(page);
  await page.click('[data-ta-btn="shifts"]'); await page.waitForTimeout(400);
  await shot(page, 'fm-shift-table', [{ sel: '[data-fin-action="review-shift"]', n: 1 }], async () => { await center(page, '[data-fin-action="review-shift"]'); });
  await page.click('[data-fin-action="review-shift"]'); await page.waitForSelector('.fc-modal form');
  await page.fill('.fc-modal [name=note]', 'العجز 50 ج — اتفتح له ملف في فروق الخزينة');
  await shot(page, 'fm-shift-review', [{ sel: '.fc-modal [name=note]', n: 1 }, { sel: '.fc-modal [type=submit]', n: 2 }]);
  await closeModals(page);
  await go(page, 'cases'); await page.waitForSelector('[data-cs-case]', { timeout: 8000 });
  await shot(page, 'fm-cases', [{ sel: '[data-cs-case="cc-1"] [data-fin-action="case-step"]', n: 1 }, { sel: '[data-cs-case="cc-2"] [data-fin-action="case-settle"]', n: 2 }], async () => { await center(page, '[data-cs-case="cc-3"]'); });
  await page.click('[data-cs-case="cc-3"] [data-fin-action="case-step"]'); await page.waitForSelector('.fc-modal form');
  await page.fill('.fc-modal [name=note]', 'مفيش دليل على مسؤولية حد — نتابع الدرج الأسبوع ده');
  await page.locator('.fc-modal select[name=decision]').evaluate(el => { el.selectedIndex = 1; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await shot(page, 'fm-case-decision', [{ sel: '.fc-modal [name=note]', n: 1 }, { sel: '.fc-modal select[name=decision]', n: 2 }, { sel: '.fc-modal [type=submit]', n: 3 }]);
  await closeModals(page);
  await page.click('[data-cs-case="cc-2"] [data-fin-action="case-settle"]'); await page.waitForSelector('.fc-modal form');
  await page.locator('.fc-modal select').first().evaluate(el => { el.selectedIndex = 1; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await shot(page, 'fm-case-settle', [{ sel: '.fc-modal select', n: 1 }]);
  await closeModals(page);
  // «الخزن والإقفال»: the count alert switch + a collection register follows the main of its own branch
  await page.evaluate(() => { BR.active_branch_id = null; W0.snap.registers = W0.registers; });
  await go(page, 'settings'); await page.waitForSelector('[data-cc-toggle]', { timeout: 8000 });
  await shot(page, 'fm-cc-setting', [{ sel: '[data-cc-toggle]', n: 1 }], async () => { await center(page, '[data-cc-toggle]'); });
  await page.click('[data-fin-action="register-edit"][data-id="reg-rx1"]'); await page.waitForSelector('.fc-modal form');
  await shot(page, 'fm-register', [{ sel: '.fc-modal select[name=treasury_kind]', n: 1 }, { sel: '.fc-modal select[name=assigned_to]', n: 2 }, { sel: '.fc-modal select[name=parent_register_id]', n: 3 }],
    async () => { await center(page, '.fc-modal select[name=assigned_to]'); });
  await closeModals(page);
  if (page.errors.length) console.log('fm errors', page.errors.slice(0, 6));
  await page.close();
  // the intermediate treasury (its cashier)
  page = await openApp(browser, ME.int, { fake: finFake({ clinic_finance_intermediate: { __by_action: true, status: { me: { cashier: true }, register: { name: 'الخزينة الوسيطة', cashier: 'أمينة خزينة تجربة' }, alert_amount: 10000,
    shift: { id: 'sh-int', mine: true, cash: 14200, opened_at: ago(30) },
    week: { received: 21000, received_count: 6, waiting_count: 1, doctors: 3200, electricity: 1850, suppliers: 0, platforms: 0, other_paid: 0, deposited: 5000, deposits_pending: 0 },
    receipts: [{ created_at: ago(4), from_name: 'استقبال تجربة 1', from_register: 'خزنة الاستقبال 1', amount: 3500, status: 'accepted' }, { created_at: ago(1), from_name: 'استقبال تجربة 2', from_register: 'خزنة الاستقبال 2', amount: 2300, status: 'pending' }],
    payouts: [{ at: ago(20), kind: 'electricity', details: 'شحن كارت الكهربا', by: 'أمينة خزينة تجربة', amount: 1850, status: 'approved' }], deposits: [], reminders: [] } } }) });
  await accounting(page); await go(page, 'intermediate'); await page.waitForTimeout(800);
  await shot(page, 'int-top', [{ sel: '[data-int-main]', n: 1 }, { sel: '[data-int-deposit]', n: 2 }], async () => { await topOf(page, '[data-int-main]', 330); });
  await shot(page, 'int-receipts', [{ sel: '[data-int-receipts]', n: 1, pad: 2 }], async () => { await topOf(page, '[data-int-receipts]', 230); });
  await page.close();
  // an accountant opens a shift on the collection register assigned to him (here the intermediate treasury's cashier)
  page = await openApp(browser, ME.int, { fake: finFake({ clinic_finance_main_count_status: { configured: true } }) });
  await page.evaluate(() => { W0.snap.shifts = []; W0.snap.active_shifts = []; W0.snap.treasury_transfers = []; });
  await accounting(page); await go(page, 'shifts');
  await shot(page, 'acc-open', [{ sel: '[data-fin-action="open"]', n: 1 }], async () => { await center(page, '[data-fin-action="open"]'); });
  await page.click('[data-fin-action="open"]'); await page.waitForSelector('.fc-modal form');
  await page.locator('.fc-modal select[name=register]').selectOption('reg-int');
  await shot(page, 'acc-open-form', [{ sel: '.fc-modal select[name=register]', n: 2 }, { sel: '.fc-modal [type=submit]', n: 3 }]);
  await page.close();
}
module.exports.finance = finance;
const REP = { branches: [{ id: SONO, name_ar: BRANCHES[0].name_ar, kind: 'branch', income: 112000, expense: 70770, profit: 41230, interbranch_balance: 3800 },
  { id: ZM, name_ar: 'زمزم', kind: 'branch', income: 94000, expense: 65130, profit: 28870, interbranch_balance: -3800 }, { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', income: 0, expense: 8640, profit: -8640, interbranch_balance: 0 }],
  accounts: [], treasuries: [{ id: 't1', name: 'الخزينة الرئيسية — زمزم', branch_id: ZM, treasury_kind: 'main' }, { id: 't2', name: 'الخزينة الرئيسية', branch_id: SONO, treasury_kind: 'main' }],
  company: { income: 206000, expense: 144540, interbranch_total: 0 } };
async function branches(browser) {
  // «الحساب الجاري بين الفروع» (interbranch-moves.js → public.clinic_finance_interbranch 'list'): one pending move by someone else
  const IB = { __by_action: true, list: { balances: [], moves: [
    { id: 'm1', from_branch: SONO, to_branch: ZM, amount: 1200, from_account: '4110', to_account: '5216', reason: 'تحاليل مرضى زمزم في معمل سونو', evidence: 'IB-1', status: 'pending', requested_by: 'acc2', requested_at: ago(2) },
    { id: 'm0', from_branch: ZM, to_branch: SONO, amount: 450, from_account: '4110', to_account: '5216', reason: 'أشعة مرضى سونو في زمزم', evidence: 'IB-0', status: 'approved', requested_by: 'acc2', requested_at: ago(30), review_note: 'تمام' }] } };
  let page = await openApp(browser, ME.fm, { fake: finFake({ clinic_finance_branch_report: REP, clinic_finance_interbranch: IB }) });
  await pendingTransfer(page); await accounting(page); await go(page, 'shifts');
  await page.waitForSelector('#br-top [data-br-top]', { timeout: 8000 });
  await page.click('#br-top [data-br-top]'); await page.waitForSelector('.br-menu');
  await shot(page, 'br-menu', [{ sel: '.br-menu [data-br-pick=""]', n: 1 }, { sel: '.br-menu [data-br-pick="' + ZM + '"]', n: 2 }, { sel: '[data-br-menu-x]', n: 3, side: 'left' }], async () => { await page.evaluate(() => scrollTo(0, 0)); });
  await page.click('[data-br-menu-x]');
  await page.evaluate(() => { const b = document.querySelector('[data-br-report]'); if (b) b.click(); }); await page.waitForSelector('.br-md', { timeout: 8000 });
  await shot(page, 'br-report', [{ sel: '.br-md table', n: 1, pad: 2 }], async () => { await page.evaluate(() => { const t = document.querySelector('.br-md table'); if (t) t.scrollIntoView({ block: 'center' }); }); });
  await page.evaluate(() => document.querySelectorAll('.br-ov').forEach(x => x.remove()));
  await page.waitForSelector('[data-ib-new]', { timeout: 8000 });
  await shot(page, 'ib-box', [{ sel: '[data-ib-new]', n: 1 }, { sel: '[data-ib-review]', n: 2 }], async () => { await topOf(page, '[data-ib-slot]', 200); });
  await page.close();
  page = await openApp(browser, ME.gm, { fake: finFake() });
  await accounting(page); await go(page, 'shifts'); await page.waitForSelector('#br-top [data-br-top-lock]', { timeout: 8000 });
  await shot(page, 'br-locked', [{ sel: '#br-top [data-br-top-lock]', n: 1 }], async () => { await page.evaluate(() => scrollTo(0, 0)); });
  await page.close();
}
module.exports.branches = branches;
