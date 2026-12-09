// «إزاي تسجّل المصروفات» v2 — real phone screenshots (owner 2026-12-09: «بص على الدليل اللي موجود على الداشبورد، هتلاقي ان في شاشة
// موبايل فيها الداشبورد. انا عايز نفس النظام كده»). Same tooling as docs/guides/booking-guide-v2 (branch claude/guides-booking-assistant):
// the REAL screens at 390 × 844, scale 2, numbered call-outs with docs/guides/_lib/guide-kit.cjs mark(). Test data only — fake names
// («موظف تجربة 1»), no patient, no live database:
//   * accounting (طلبات الصرف، الخزينة الوسيطة، المرتبات والسلف، سداد التأمينات، مصروفات الورديات): every stylesheet + the finance
//     scripts of index.html in order, the real app header, a fake server (same shape as tests/helpers/finance-mobile-harness.cjs);
//   * HR «حساب مرتب من الحضور»: the real HR screen (workforce-prices + hr-payroll-workspace + hr-navigation) with a fake server;
//   * reception (مصروفات الوردية، طلب صرف من الدرج، درجي): tests/helpers/booking-wizard-harness.cjs — every reception script, real
//     server functions on PGlite, LIVE workspace, signed in as reception; the two finance RPCs of the cards answered with fake data.
// Writes <name>.png into .guide-out/expenses-src/shots/ (git-ignored). Run from the repo root: node docs/guides/expenses-guide-v2/shots.cjs
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'expenses-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const W = 390, H = 844, DPR = 2;
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
const EMP = ['موظف تجربة 1', 'موظف تجربة 2', 'موظف تجربة 3'];

async function shot(page, name, marks, fn) {
  if (ONLY && !ONLY.includes(name)) return;
  try {
    if (fn) await fn();
    await page.waitForTimeout(300); await anonymize(page); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
// a few UI sentences name real staff (e.g. who approves): the pictures say the role instead — no real names in a guide
const NAMES = [['أ/محمود', 'المدير المالي'], ['محمود', 'المدير المالي'], ['د. دينا', 'المدير العام'], ['محمد عبدالعال', 'المالك'], ['مريم', 'أمينة الخزينة']];
const anonymize = page => page.evaluate(names => { const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); let n;
  while ((n = w.nextNode())) { let t = n.nodeValue, o = t; for (const [a, b] of names) t = t.split(a).join(b); if (t !== o) n.nodeValue = t; }
  document.querySelectorAll('input,textarea').forEach(i => { for (const [a, b] of names) if (i.value.includes(a)) i.value = i.value.split(a).join(b); }); }, NAMES);
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
const top = page => page.evaluate(() => { scrollTo(0, 0); document.querySelectorAll('.fc-modal form,.modal form,.wp-modal form,.rx-modal form,.modal-body').forEach(f => { f.scrollTop = 0; }); });

// ── accounting ──────────────────────────────────────────────────────────────
function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  return { css, js, fin: js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory)\//.test(f) || /reception-shift-expenses\.js$/.test(f)) };
}
const FIN = {
  me: { id: 'me', name: 'محاسب تجربة', role: 'accountant' },
  snap: {
    can_create: true, can_review: true, me: 'me', today: '2026-12-09', closed_through: '2026-10-31', registers: [{ id: 'reg-main', name: 'الخزينة الرئيسية', operation_mode: 'both' }],
    shifts: [{ id: 'sh-main', register_id: 'reg-main', register_name: 'الخزينة الرئيسية', cashier_id: 'me', status: 'open', opened_at: ago(3), expected: 18500 }],
    active_shifts: [{ id: 'sh-main', register_id: 'reg-main', register_name: 'الخزينة الرئيسية', cashier_id: 'me', status: 'open', opened_at: ago(3) }],
    invoices: [], payments: [], trial: [], entries: [], audit: [], doctor_contracts: [], suppliers: [{ id: 's1', name: 'مورد تجربة', balance: 3200 }],
    finance_accounts: [],
    disbursements: [
      { id: 'r1', kind: 'general_expense', category: 'rent', status: 'pending', amount: 25000, reason: 'إيجار — شهر 12-2026', reference: 'RENT-2026-12', created_by: 'x', creator_name: 'محاسب تجربة 2', created_at: ago(2), details: { method: 'bank' } },
      { id: 'r2', kind: 'general_expense', category: 'electricity', status: 'approved', amount: 1850, reason: 'كهربا — شهر 11-2026', reference: 'EL-11-2026', created_by: 'me', creator_name: 'محاسب تجربة', created_at: ago(70), details: { method: 'cash' }, review_note: 'المستند سليم' }],
    employment_contracts: [{ id: 'ec1', subject: 'EMP-000101', amount: 6000, status: 'approved', payload: { employee_name: EMP[0], from: '2026-01-01', to: '2026-12-31' } }, { id: 'ec2', subject: 'EMP-000102', amount: 5200, status: 'approved', payload: { employee_name: EMP[1], from: '2026-01-01', to: '2026-12-31' } }],
    employee_balances: [{ subject: 'EMP-000101', name: EMP[0], due: 5400, advance: 1000, pending: 0 }, { subject: 'EMP-000102', name: EMP[1], due: 0, advance: 500, pending: 1 }],
    business_requests: [{ id: 'b1', kind: 'payroll', status: 'pending', subject: 'EMP-000102', amount: 5200, reference: 'PAY-2026-11-102', payload: { note: 'مرتب شهر 11-2026', employee_name: EMP[1] }, created_by: 'x', created_at: ago(5) }]
  },
  intermediate: { me: { cashier: true }, register: { name: 'الخزينة الوسيطة', cashier: 'أمينة خزينة تجربة' }, alert_amount: 10000,
    shift: { id: 'sh-int', mine: true, cash: 14200, opened_at: ago(30) },
    week: { received: 21000, received_count: 6, waiting_count: 1, doctors: 0, electricity: 1850, suppliers: 0, platforms: 0, other_paid: 0, deposited: 5000, deposits_pending: 0 },
    receipts: [{ created_at: ago(4), from_name: 'استقبال تجربة', from_register: 'خزنة الاستقبال 1', amount: 3500, status: 'accepted' }],
    payouts: [{ at: ago(20), kind: 'electricity', details: 'شحن كارت الكهربا', by: 'أمينة خزينة تجربة', amount: 1850, status: 'approved' }], deposits: [], reminders: [] },
  recurring: { can_manage: true, today: '2026-12-09', templates: [
    { id: 't1', name: 'إيجار المركز', category: 'rent', amount: 25000, day_of_month: 1, method: 'bank', reference: 'RENT', note: 'إيجار الدور الأول', active: true, starts_month: '2026-11-01',
      owner_name: 'مدير مالي تجربة', next_month: '2027-01-01', runs: [{ month: '2026-12-01', status: 'pending' }, { month: '2026-11-01', status: 'approved' }] },
    { id: 't2', name: 'النت والتليفونات', category: 'other', amount: 900, day_of_month: 5, method: 'instapay', reference: 'NET-01', note: '', active: true, starts_month: '2026-12-01',
      owner_name: 'مدير مالي تجربة', next_month: '2026-12-01', runs: [] },
    { id: 't3', name: 'كارت الكهربا', category: 'electricity', amount: 1850, day_of_month: 10, method: 'bank', reference: 'EL-77', note: '', active: false, starts_month: '2026-11-01',
      owner_name: 'سوبر أدمن تجربة', next_month: '2026-12-01', runs: [{ month: '2026-11-01', status: 'approved' }] }] },
  insurance: { month: '2026-11-01', employee_total: 2200, center_total: 0, total_due: 2200, payroll_withheld: 2200, paid_approved: 0, paid_pending: 0, remaining: 2200, liability_balance: 2200, items: [], payments: [] },
  shiftExp: { from: '2026-12-01', to: '2026-12-09', can_review: true, items: [],
    registers: [{ id: 'reg-rx1', name: 'خزنة الاستقبال 1', allowance: 500, max: 300 }],
    expenses: [{ id: 'x1', at: ago(2), amount: 120, item: 'مناديل ومستلزمات نظافة', reason: 'كرتونة مناديل', vendor: 'محل تجربة', register: 'خزنة الاستقبال 1', by: 'استقبال تجربة', post_review: 'pending', evidence: 'u/r1.jpg' },
      { id: 'x2', at: ago(26), amount: 60, item: 'إكراميات', reason: 'إكرامية عامل التوصيل', register: 'خزنة الاستقبال 1', by: 'استقبال تجربة', post_review: 'ok', evidence: 'no-receipt' }] }
};
async function openFinance(browser) {
  const { css, fin } = lists();
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://gfin.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname));
    if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://gfin.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: `window.FX=${JSON.stringify(FIN)};window.rpcCalls=[];
    window.SSMPDAuth={currentAdmin:FX.me};window.SSMPD_CONFIG={centerName:'سونو'};window.SSMPDToast={show(){}};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    const ok=d=>Promise.resolve(d);
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>FX.snap,financeInsuranceMonth:async()=>FX.insurance,financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      client:{rpc:async(n,a)=>{rpcCalls.push(n+':'+(a&&a.p_action||''));const act=a&&a.p_action;
        if(n==='clinic_finance_intermediate')return {data:act==='status'?FX.intermediate:{}};
        if(n==='clinic_finance_recurring_expense')return {data:act==='list'?FX.recurring:{id:'t1'}};
        if(n==='clinic_finance_shift_expense')return {data:act==='list'?FX.shiftExp:{}};
        if(n==='clinic_finance_insurance_month')return {data:FX.insurance};
        if(n==='clinic_finance_drawer_request')return {data:act==='status'?{shift_id:null,mine:[],inbox:[]}:{items:[]}};
        return {data:{}};},
        from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;},
        auth:{getUser:async()=>({data:{user:{id:'uid-1'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  for (const f of ['latin-digits', 'roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(() => { const b = document.getElementById('brand-section-name'); if (b) b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">الحسابات</span>'; });
  for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  for (const f of fin) { try { await page.addScriptTag({ path: path.join(ROOT, f) }); } catch (e) { errors.push(f + ': ' + e.message); } }
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); SSMPDRenderAccounting.render(v); });
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  return { page, errors };
}
async function go(page, id) {
  await page.evaluate(() => document.querySelectorAll('.fc-modal,.modal-backdrop').forEach(x => x.remove()));
  await page.click('[data-acs-open]'); await page.waitForTimeout(450);
  await page.click('[data-acs-go="' + id + '"]'); await page.waitForTimeout(900);
  await top(page);
}

async function finance(browser) {
  const { page, errors } = await openFinance(browser);
  // the side menu: where the sections are
  await shot(page, 'menu', [{ sel: '.acs-rail [data-acs-go="requests"]', n: 1 }, { sel: '.acs-rail [data-acs-go="payroll"]', n: 2 }, { sel: '.acs-rail [data-acs-go="staff-insurance"]', n: 3 }],
    async () => { await page.click('[data-acs-open]'); await page.waitForTimeout(500); await center(page, '.acs-rail [data-acs-go="payroll"]'); });
  await page.keyboard.press('Escape'); await page.evaluate(() => { const c = document.querySelector('[data-acs-close]'); if (c && c.getClientRects().length) c.click(); });
  // طلبات الصرف
  await go(page, 'requests');
  await shot(page, 'requests', [{ sel: '[data-fin-action="request"]', n: 1 }, { sel: '.fc-rq[data-rq-status="pending"]', n: 2 }]);
  const M = '.fc-modal';
  const setSel = (name, v) => page.locator(`${M} select[name=${name}]`).evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('change', { bubbles: true })); }, v);
  const L = n => `${M} [name=${n}]`;
  await page.click('[data-fin-action="request"]'); await page.waitForSelector(`${M} form`);
  await setSel('kind', 'general_expense'); await page.waitForTimeout(300); await setSel('category', 'rent'); await setSel('method', 'bank');
  await page.fill(`${M} [name=amount]`, '25000'); await page.fill(`${M} [name=reason]`, 'إيجار — شهر 12-2026'); await page.fill(`${M} [name=evidence]`, 'RENT-2026-12');
  await shot(page, 'request-kind', [{ sel: L('kind'), n: 1 }, { sel: L('category'), n: 2 }, { sel: L('method'), n: 3 }], async () => { await top(page); });
  await shot(page, 'request-amount', [{ sel: L('amount'), n: 4 }, { sel: L('reason'), n: 5 }, { sel: L('evidence'), n: 6 }, { sel: `${M} [type=submit]`, n: 7 }], async () => { await center(page, `${M} [type=submit]`); });
  await setSel('method', 'cash'); await page.waitForTimeout(200); await setSel('shift_id', 'sh-main');
  await shot(page, 'request-cash', [{ sel: L('method'), n: 1 }, { sel: L('shift_id'), n: 2 }], async () => { await center(page, L('shift_id')); });
  await page.evaluate(() => document.querySelectorAll('.fc-modal').forEach(x => x.remove()));
  // the approver: «راجع»
  await shot(page, 'request-review', [{ sel: '.fc-rq[data-rq-status="pending"] [data-fin-action="disbursement-review"]', n: 1 }], async () => { await center(page, '.fc-rq[data-rq-status="pending"]'); });
  await page.click('.fc-rq[data-rq-status="pending"] [data-fin-action="disbursement-review"]'); await page.waitForSelector(`${M} form`);
  await setSel('approval', 'yes'); await page.fill(`${M} [name=note]`, 'عقد الإيجار والتحويل سليمين');
  await shot(page, 'request-approve', [{ sel: L('approval'), n: 1 }, { sel: L('note'), n: 2 }, { sel: `${M} [type=submit]`, n: 3 }], async () => { await top(page); });
  // الخزينة الوسيطة
  await go(page, 'intermediate');
  await shot(page, 'intermediate', [{ sel: '[data-int-elec]', n: 1 }], async () => { await center(page, '.int-pay'); });
  await page.click('[data-int-elec]'); await page.waitForSelector('.int-modal form');
  const I = n => `.int-modal [name=${n}]`;
  await page.fill('.int-modal [name=amount]', '1850'); await page.locator('.int-modal select[name=category]').selectOption('electricity');
  await page.fill('.int-modal [name=reason]', 'شحن كارت الكهربا'); await page.fill('.int-modal [name=evidence]', 'EL-0099');
  await shot(page, 'intermediate-form', [{ sel: I('amount'), n: 1 }, { sel: I('category'), n: 2 }, { sel: I('reason'), n: 3 }, { sel: I('evidence'), n: 4 }, { sel: '.int-modal [type=submit]', n: 5 }]);
  await page.evaluate(() => document.querySelectorAll('.int-modal').forEach(x => x.remove()));
  // المرتبات والسلف
  await go(page, 'payroll');
  await shot(page, 'payroll', [{ sel: '[data-fin-action="business-new"][data-id="payroll"]', n: 1 }, { sel: '[data-fin-action="open-disbursement"][data-id="salary_payment"]', n: 2 }]);
  await page.click('[data-fin-action="business-new"][data-id="payroll"]'); await page.waitForSelector(`${M} form`);
  await setSel('kind', 'payroll'); await page.waitForTimeout(300);
  await page.locator(`${M} select[name=contract_id]`).selectOption('ec1').catch(() => {});
  await page.fill(`${M} [name=month]`, '2026-11').catch(() => {}); await page.fill(`${M} [name=note]`, 'مرتب شهر 11-2026');
  await page.fill(`${M} [name=tax]`, '120'); await page.fill(`${M} [name=insurance]`, '660'); await page.fill(`${M} [name=recovery]`, '500');
  await shot(page, 'payroll-month', [{ sel: L('kind'), n: 1 }, { sel: L('contract_id'), n: 2 }, { sel: L('month'), n: 3 }], async () => { await top(page); });
  await shot(page, 'payroll-month-2', [{ sel: L('allowance'), n: 4 }, { sel: L('tax'), n: 5 }, { sel: L('insurance'), n: 6 }, { sel: L('recovery'), n: 7 }, { sel: `${M} [type=submit]`, n: 8 }], async () => { await center(page, L('insurance')); });
  await page.evaluate(() => document.querySelectorAll('.fc-modal').forEach(x => x.remove()));
  await page.click('[data-fin-action="open-disbursement"][data-id="salary_payment"]'); await page.waitForSelector(`${M} form`); await page.waitForTimeout(300);
  console.log('dbg salary fields', await page.$$eval(`${M} [name]`, x => x.map(e => e.name + '=' + e.tagName)));
  await setSel('subject', 'EMP-000101'); await setSel('method', 'bank');
  await page.fill(`${M} [name=amount]`, '5400'); await page.fill(`${M} [name=reason]`, 'مرتب شهر 11-2026'); await page.fill(`${M} [name=evidence]`, 'TR-55021');
  await shot(page, 'salary-pay', [{ sel: L('subject'), n: 1 }, { sel: L('method'), n: 2 }, { sel: L('amount'), n: 3 }, { sel: `${M} [type=submit]`, n: 4 }], async () => { await top(page); });
  await page.evaluate(() => document.querySelectorAll('.fc-modal').forEach(x => x.remove()));
  // سداد التأمينات
  await go(page, 'staff-insurance'); await page.waitForTimeout(800);
  console.log('dbg ins buttons', await page.$$eval('[data-fin-action]', x => x.map(e => e.dataset.finAction + ':' + e.textContent.trim()).slice(0, 12)));
  await shot(page, 'insurance', [{ sel: '[data-fin-action="staff-insurance-pay"]', n: 1 }], async () => { await center(page, '[data-fin-action="staff-insurance-pay"]'); });
  // مصروفات الورديات (review)
  await go(page, 'shift-expenses'); await page.waitForTimeout(1200);
  await shot(page, 'shift-review', [{ sel: '[data-rse-ok]', n: 1 }, { sel: '[data-rse-no]', n: 2 }, { sel: '[data-rse-set]', n: 3 }], async () => { await page.waitForSelector('[data-rse-ok]', { timeout: 8000 }); await center(page, '[data-rse-ok]'); });
  // الموردين (فاتورة مورد بعد ما تدخل المخزن) + الأرصدة والتصحيحات (فاتورة لسه مادفعناهاش)
  await go(page, 'suppliers');
  await shot(page, 'suppliers', [{ sel: '[data-fin-action="open-disbursement"][data-id="supplier_payment"]', n: 1 }], async () => { await center(page, '[data-fin-action="open-disbursement"][data-id="supplier_payment"]'); });
  await go(page, 'manual');
  await shot(page, 'manual', [{ sel: '[data-fin-action="manual-new"]', n: 1 }], async () => { await center(page, '[data-fin-action="manual-new"]'); });
  // «مصروفات شهرية متكررة» (owner 2026-12-09 «اعمل المصروف الشهري المتكرر»)
  await shot(page, 'rec-menu', [{ sel: '.acs-rail [data-acs-go="recurring"]', n: 1 }], async () => { await page.click('[data-acs-open]'); await page.waitForTimeout(500); await center(page, '.acs-rail [data-acs-go="recurring"]'); });
  await page.evaluate(() => { const c = document.querySelector('[data-acs-close]'); if (c && c.getClientRects().length) c.click(); });
  await go(page, 'recurring'); await page.waitForSelector('[data-rec-ready]');
  await shot(page, 'rec-list', [{ sel: '[data-rec-new]', n: 1 }, { sel: '.rec-card[data-rec="t1"] .rec-amt', n: 2 }, { sel: '.rec-card[data-rec="t1"] .rec-meta', n: 3, pad: 2 }],
    async () => { await center(page, '[data-rec-new]'); });
  await shot(page, 'rec-card', [{ sel: '.rec-card[data-rec="t1"] .rec-runs', n: 1, pad: 2 }, { sel: '.rec-card[data-rec="t1"] [data-rec-edit]', n: 2 }, { sel: '.rec-card[data-rec="t1"] [data-rec-pause]', n: 3 }, { sel: '.rec-card[data-rec="t1"] [data-rec-del]', n: 4 }],
    async () => { await center(page, '.rec-card[data-rec="t1"] .rec-btns'); });
  await page.click('[data-rec-new]'); await page.waitForSelector('.fc-modal form');
  { const M = '.fc-modal', fill = async (k, v) => { const el = page.locator(`${M} [name=${k}]`); if (await el.evaluate(e => e.tagName) === 'SELECT') await el.selectOption(v); else await el.fill(v); };
    await fill('name', 'إيجار المركز'); await fill('category', 'rent'); await fill('amount', '25000'); await fill('day_of_month', '1'); await fill('method', 'bank'); await fill('reference', 'RENT'); await fill('note', 'إيجار الدور الأول');
    await shot(page, 'rec-form-1', [{ sel: `${M} [name=name]`, n: 1 }, { sel: `${M} [name=category]`, n: 2 }, { sel: `${M} [name=amount]`, n: 3 }, { sel: `${M} [name=day_of_month]`, n: 4 }], async () => { await top(page); });
    await shot(page, 'rec-form-2', [{ sel: `${M} [name=method]`, n: 5 }, { sel: `${M} [name=reference]`, n: 6 }, { sel: `${M} [name=note]`, n: 7 }, { sel: `${M} [type=submit]`, n: 8 }], async () => { await center(page, `${M} [name=reference]`); }); }
  await page.evaluate(() => document.querySelectorAll('.fc-modal').forEach(x => x.remove()));
  // the request it made, in «طلبات الصرف» (the reviewer's view)
  await page.evaluate(() => { FX.snap.disbursements.unshift({ id: 'rq-t1', kind: 'general_expense', category: 'rent', status: 'pending', amount: 25000, reason: 'من قالب: إيجار المركز — إيجار الدور الأول — شهر 12-2026',
    reference: 'RENT-2026-12', created_by: 'fm', creator_name: 'مدير مالي تجربة', created_at: new Date(Date.now() - 5 * 3600e3).toISOString(), details: { method: 'bank', source: 'recurring' } }); });
  await go(page, 'requests');
  await shot(page, 'rec-request', [{ sel: '.fc-rq:has(.fc-rq-tpl) .fc-rq-tpl', n: 1 }, { sel: '.fc-rq:has(.fc-rq-tpl) [data-fin-action="disbursement-review"]', n: 2 }],
    async () => { await center(page, '.fc-rq:has(.fc-rq-tpl)'); });
  if (errors.length) console.log('fin errors', errors.slice(0, 5));
  return page;
}

// ── HR «حساب مرتب من الحضور» ─────────────────────────────────────────────────
async function hr(browser) {
  const { css } = lists();
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://ghr.test/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="view-container" style="padding:12px"></main></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://ghr.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  const people = [{ id: 'p1', admin_id: 'a1', full_name: EMP[0], code: 'EMP-000101', kind: 'employee', status: 'active', revision: 1, leave_balance: 5 }, { id: 'p2', admin_id: 'a2', full_name: EMP[1], code: 'EMP-000102', kind: 'employee', status: 'active', revision: 1, leave_balance: 5 }];
  const calc = { person_id: 'p1', subject: 'EMP-000101', contract_id: 'ec1', month: '2026-11-01', base: 6000, approved_shifts: 24, late_minutes: 35, absent_shifts: 0, overtime_hours: 4, bonus: 300, commission: 0, unpaid_leave_days: 1, unpaid_leave_deduction: 200, early_leave_minutes: 12, early_leave_deduction: 18, allowance: 450, salary_deduction: 288, pre_tax_net: 6162, scope: 'من الحضور المعتمد والبنود المعتمدة للشهر ده.' };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'hr',name:'موارد بشرية تجربة',role:'super_admin',has_hr_access:true}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};
    window.HRD={can_manage:true,people:${JSON.stringify(people)},requests:[],attendance:[],documents:[],accounts:[],doctor_keys:[],employee_keys:[]};window.CALC=${JSON.stringify(calc)};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{
      if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_payroll_calculate')return {data:CALC};
      if(fn==='hr_insurance_deduction')return {data:{insurance:660,items:[{type:'social',number:'S-0001',employee_deduction:660}]}};
      if(fn==='hr_income_tax_deduction')return {data:{tax:120,items:[{tax:120}]}};
      if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
      return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};` });
  for (const f of ['latin-digits', 'roles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { const R = window.SSMPDRoles, a = R.canModuleAction; R.canModuleAction = (x, m, y) => m === 'accounting' ? true : a(x, m, y); });
  for (const f of ['hr/workforce-prices', 'hr/hr-payroll-workspace', 'hr/hr-navigation']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
  await page.waitForTimeout(1200);
  const calcBtn = page.locator('[data-hrp="calculate"]').first();
  await page.click('[data-hr-group="money"]'); await page.waitForTimeout(300);
  await shot(page, 'hr-nav', [{ sel: '[data-hr-group="money"]', n: 1 }, { sel: '[data-hr-open="payroll"]', n: 2 }], async () => { await top(page); await page.locator('[data-hr-group="money"]').evaluate(e => e.scrollIntoView({ block: 'nearest', inline: 'center' })); await page.locator('[data-hr-open="payroll"]').evaluate(e => e.scrollIntoView({ block: 'nearest', inline: 'center' })); });
  await page.click('[data-hr-open="payroll"]'); await page.waitForTimeout(500);
  await shot(page, 'hr-calc-button', [{ sel: '[data-hrp="calculate"]', n: 3 }, { sel: '[data-hrp="adjust"]', n: 4 }], async () => { await center(page, '[data-hrp="calculate"]'); });
  await calcBtn.evaluate(b => b.click()); await page.waitForSelector('.wp-modal form');
  const F = n => `.wp-modal [name=${n}]`;
  await page.locator(F('person_id')).evaluate(el => { el.value = 'p1'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await page.click('.wp-modal [data-hrp="calc-now"]'); await page.waitForTimeout(700);
  await page.fill(F('note'), 'راجعت ورديات الشهر والمستندات'); await page.fill(F('tax'), '120');
  await shot(page, 'hr-calc', [{ sel: F('person_id'), n: 1 }, { sel: '.wp-modal [data-hrp="calc-now"]', n: 2 }], async () => { await page.locator(F('person_id')).evaluate(e => e.scrollIntoView({ block: 'center' })); });
  // the result table (fits a phone since #1318 «حساب مرتب» table fix — scoped CSS in workforce-prices.css)
  await shot(page, 'hr-result', [{ sel: '.wp-modal [data-calc] table', n: 3, pad: 2 }], async () => { await page.locator('.wp-modal [data-calc] table').evaluate(e => e.scrollIntoView({ block: 'start' })); });
  await shot(page, 'hr-send', [{ sel: F('tax'), n: 4 }, { sel: F('insurance'), n: 5 }, { sel: F('recovery'), n: 6 }, { sel: '.wp-modal [type=submit]', n: 7 }], async () => { await center(page, F('recovery')); });
  if (errors.length) console.log('hr errors', errors.slice(0, 5));
}

// ── reception: مصروفات الوردية + طلب صرف من الدرج + درجي ─────────────────────────
async function reception(browser) {
  const { openBooking } = require(path.join(ROOT, 'tests/helpers/booking-wizard-harness.cjs'));
  const h = await openBooking(browser, { width: W, height: H, dpr: DPR, capabilities: ['view', 'book', 'execute', 'collect'], onDialog: d => d.accept() });
  const { page, errors } = h;
  await page.evaluate(() => { const o = SSMPDDb.client.rpc;
    window.FAKE = { se: { open: true, shift_id: 's1', register: 'خزنة الاستقبال 1', allowance: 500, spent: 120, max: 300, cash: 2400,
      items: [['cleaning', 'مناديل ومستلزمات نظافة'], ['bathroom', 'مستلزمات حمام'], ['electricity', 'شحن كارت الكهرباء'], ['water', 'فاتورة المية'], ['internet', 'الإنترنت'], ['hospitality', 'ضيافة ومياه شرب'], ['stationery', 'أدوات مكتبية وطباعة'], ['delivery', 'توصيل ومواصلات'], ['maintenance', 'صيانة'], ['phones', 'تليفونات وباقات موبايل'], ['tips', 'إكراميات', 1], ['other', 'بند تاني']].map(x => ({ key: x[0], label: x[1], no_receipt: !!x[2] })),
      expenses: [{ id: 'x1', at: new Date(Date.now() - 3600e3).toISOString(), item: 'مناديل ومستلزمات نظافة', amount: 120, post_review: 'pending' }] },
      dr: { shift_id: 's1', cash: 2400, can_request: true, employees: [{ subject: 'e1', name: 'موظف تجربة 1' }, { subject: 'e2', name: 'موظف تجربة 2' }], suppliers: [{ id: 'v1', name: 'مورد تجربة' }], mine: [] },
      shift: { show: false, state: 'open', opened_at: new Date(Date.now() - 3 * 3600e3).toISOString() } };
    SSMPDDb.client.rpc = (n, a) => { const act = a && a.p_action;
      if (n === 'clinic_finance_shift_expense') return Promise.resolve({ data: act === 'status' ? FAKE.se : {} });
      if (n === 'clinic_finance_drawer_request') return Promise.resolve({ data: act === 'status' ? FAKE.dr : {} });
      if (n === 'clinic_reception_shift_reminder') return Promise.resolve({ data: FAKE.shift });
      return o(n, a); }; });
  await page.addScriptTag({ url: '/assets/js/finance/drawer-requests.js' });
  await page.locator('[data-rx-section="appointments"]').click(); await page.waitForSelector('[data-rse]', { state: 'attached' }); await page.waitForSelector('[data-rdr]', { state: 'attached' }); await page.waitForTimeout(600);
  const closeM = () => page.evaluate(() => document.querySelectorAll('.rx-modal,.modal-backdrop,.rd-sheet').forEach(x => x.remove()));
  await shot(page, 'rx-cards', [{ sel: '[data-rht-go="rse"]', n: 1 }, { sel: '[data-rht-go="rdr"]', n: 2 }], async () => { await center(page, '[data-rht-go="rse"]'); });
  // سجّل مصروف
  await page.click('[data-rht-go="rse"]'); await page.waitForSelector('input[name=item]', { state: 'attached' }); await page.waitForTimeout(300);
  const box = await page.evaluate(() => { const f = document.querySelector('input[name=item]').closest('form'); const m = f.closest('[role=dialog],.rx-modal,.modal-backdrop,section'); return (m && m.className) + ' / ' + f.className; });
  console.log('dbg spend modal', box);
  const SF = 'form:has(input[name=item])';
  await page.locator(`${SF} input[name=item][value=cleaning]`).check({ force: true });
  await page.fill(`${SF} [name=amount]`, '85'); await page.fill(`${SF} [name=vendor]`, 'محل تجربة'); await page.fill(`${SF} [name=reason]`, 'كرتونة مناديل + صابون للحمام');
  await shot(page, 'rx-spend-1', [{ sel: `${SF} .rse-items`, n: 1, pad: 2 }], async () => { await top(page); await page.locator(`${SF} .rse-intro`).evaluate(e => e.scrollIntoView({ block: 'start' })).catch(() => {}); });
  await shot(page, 'rx-spend-2', [{ sel: `${SF} [name=amount]`, n: 2 }, { sel: `${SF} [name=reason]`, n: 3 }, { sel: `${SF} [data-rse-up]`, n: 4 }, { sel: `${SF} [type=submit]`, n: 5 }], async () => { await page.locator(`${SF} [name=reason]`).evaluate(e => e.scrollIntoView({ block: 'center' })); });
  await closeM();
  // اطلب صرف (طلب صرف من الدرج)
  await page.click('[data-rht-go="rdr"]'); await page.waitForSelector('input[name=kind][value=advance]', { state: 'attached' }); await page.waitForTimeout(300);
  const DF = 'form:has(input[name=kind][value=advance])';
  await page.locator(`${DF} [name=subject]`).evaluate(el => { el.value = 'e1'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await page.fill(`${DF} [name=amount]`, '1000'); await page.fill(`${DF} [name=reason]`, 'سلفة — تتخصم من مرتب الشهر الجاي');
  await shot(page, 'rx-payout', [{ sel: `${DF} .rse-items`, n: 1, pad: 2 }, { sel: `${DF} [name=subject]`, n: 2 }, { sel: `${DF} [name=amount]`, n: 3 }, { sel: `${DF} [name=reason]`, n: 4 }, { sel: `${DF} [type=submit]`, n: 5 }],
    async () => { await page.locator(`${DF} .rse-items`).evaluate(e => e.scrollIntoView({ block: 'start' })); });
  await closeM();
  // درجي ← إجراءات سريعة
  // «درجي» is the bar today-operations.js mounts at the top of «تشغيل اليوم» (and the home hero): the real component, mounted the same way
  await page.evaluate(() => { scrollTo(0, 0); const slot = document.createElement('div'); slot.setAttribute('data-rd-bar-slot', ''); const host = document.querySelector('#rx-page,[data-rx-page],.rx-page') || document.querySelector('#root');
    host.prepend(slot); SSMPDReceptionDrawer.reset(); return SSMPDReceptionDrawer.mountBar(slot); });
  await page.waitForSelector('[data-rd-bar]', { timeout: 8000 }); await page.waitForTimeout(600);
  await shot(page, 'rx-drawer-bar', [{ sel: '[data-rd-bar] > [data-rd="expense"]', n: 1 }, { sel: '[data-rd-bar] .rd-more > summary', n: 2 }], async () => { await page.locator('[data-rd-bar]').evaluate(e => e.scrollIntoView({ block: 'start' })); });
  await page.click('[data-rd-bar] .rd-more > summary'); await page.waitForTimeout(300);
  await shot(page, 'rx-drawer-more', [{ sel: '[data-rd-bar] .rd-more [data-rd="payout"]', n: 3 }, { sel: '[data-rd-bar] .rd-more [data-rd="want"]', n: 4 }], async () => { await page.locator('[data-rd-bar]').evaluate(e => e.scrollIntoView({ block: 'start' })); });
  await page.click('[data-rd-bar] .rd-more [data-rd="want"]'); await page.waitForSelector('.rd-sheet [data-rd-go="expense"]');
  await shot(page, 'rx-want', [{ sel: '.rd-sheet [data-rd-go="expense"]', n: 1 }, { sel: '.rd-sheet [data-rd-go="payout"]', n: 2 }]);
  await closeM();
  if (errors.length) console.log('rx errors', errors.slice(0, 5));
}

(async () => {
  const browser = await chromium.launch();
  try { if (!process.env.PART || process.env.PART === 'fin') await finance(browser); if (!process.env.PART || process.env.PART === 'hr') await hr(browser); if (!process.env.PART || process.env.PART === 'rx') await reception(browser); } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED:\n' + failed.join('\n')); process.exitCode = 1; }
})();
