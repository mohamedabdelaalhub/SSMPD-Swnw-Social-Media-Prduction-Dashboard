// «دليل الموظفين والعقود وإنهاء الخدمة» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone
// screen with numbered call-outs, docs/guides/README.md). The REAL screens at 390 × 844, scale 2, with every stylesheet of index.html:
//   * HR (workforce-prices + hr-navigation + hr-new-employee-branch + staff-profile + hr-actions + hr-shifts + hr-offboarding +
//     hr-people-list): new file wizard, link to the salary contract, login invite, «⋯» → weekly shifts, «بدء إنهاء خدمة», print/upload;
//   * accounting (the real app header + every finance/contracts script of index.html in order, same harness as
//     docs/guides/expenses-guide-v2): «المرتبات والسلف» → «عقد موظف جديد» + review, «عقود الأطباء والموظفين» (doctor-contracts-v2),
//     «مخالصات الموظفين» (finance-staff-settlement hosting hr-offboarding) as the accountant and as the financial manager;
//   * «المستخدمون والصلاحيات» (render-admin + management/admin-workspace + admin-users-branches): the «مفعّل» switch;
//   * reception «الإعدادات» (reception-bridge + reception-workspace, LIVE workspace, same fake snapshot as tests/reception-doctor-setup-dom.cjs):
//     «ربط طبيب بعقد الحسابات» and «الجدول الأسبوعي للأطباء».
// Fake servers only (shapes from hr_workspace / hr_shifts_workspace / hr_offboarding_workspace / financeSnapshot / financeDoctorContractsAll /
// financeHrStaff / receptionSnapshot). Test data only: fake names («موظف تجربة 1», «طبيب تجربة 1»), no patient, no live database, no network.
// Writes <name>.png into .guide-out/hr-contracts-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/hr-contracts-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser;
// ONLY=hr-step1,dc-list … to retake some pictures)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'hr-contracts-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const W = 390, H = 844, DPR = 2, TODAY = '2026-12-16';
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const BR = [{ id: SONO, name: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name: 'زمزم' }];

async function shot(page, name, marks, fn) {
  if (ONLY && !ONLY.includes(name)) return;
  try {
    if (fn) await fn();
    await page.waitForTimeout(350); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
// a field inside a scrolling modal: reset the modal's scroller first (a sticky header otherwise covers the mark), then bring the field in
const inModal = (page, sel, block) => page.locator(sel).first().evaluate((e, block) => { let p = e.parentElement; while (p && p !== document.body) { const o = getComputedStyle(p).overflowY; if ((o === 'auto' || o === 'scroll') && p.scrollHeight > p.clientHeight) p.scrollTop = 0; p = p.parentElement; }
  e.scrollIntoView({ block: block || 'center', inline: 'center' }); }, block);
// a taller phone screen for one picture — NEVER above 1150 px: a taller 88 mm picture splits across two A4 pages
async function tall(page, h, fn) { await page.setViewportSize({ width: W, height: Math.min(h, 1150) }); try { await fn(); } finally { await page.setViewportSize({ width: W, height: H }); } }
const top = page => page.evaluate(() => { scrollTo(0, 0); document.querySelectorAll('.fc-modal form,.modal form,.wp-modal form,.wp-modal,.rx-modal form,.modal-body').forEach(f => { f.scrollTop = 0; }); });
// set a <select>/<input> and fire change, like a person picking it
const setVal = (page, sel, v) => page.locator(sel).first().evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }, v);
// click the first VISIBLE match (the accounts cards move the real buttons; the hidden table keeps none)
const clickVisible = (page, sel) => page.evaluate(s => { const b = Array.from(document.querySelectorAll(s)).find(e => e.getClientRects().length); if (!b) throw Error('no visible ' + s); b.click(); }, sel);
function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  return { css, fin: js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory|contracts)\//.test(f) || /reception-shift-expenses\.js$/.test(f)) };
}
const FROM = 'const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;';
async function open(browser, host, body) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://' + host + '/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + body + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of lists().css) await page.addStyleTag({ url: '/' + c });
  page.errors = errors; return page;
}
const load = async (page, files) => { for (const f of files) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') }); };

// ── fake data (test names only) ────────────────────────────────────────────
const person = (i, extra) => Object.assign({ id: 'p' + i, admin_id: 'a' + i, full_name: 'موظف تجربة ' + i, code: 'EMP-00010' + i, kind: 'employee', department: 'الاستقبال', job_title: 'موظف استقبال',
  branch: 'الفرع الرئيسي - حدائق الأهرام', phone: '0100000000' + i, status: 'active', revision: 1, leave_balance: 5, start_date: '2026-01-01' }, extra || {});
const PEOPLE = [person(1, { finance_subject: 'EMP-000101' }), person(2, { finance_subject: 'EMP-000102' }), person(3), person(4, { start_date: '2026-12-20' }),
  person(5, { id: 'p201', admin_id: 'a201', full_name: 'طبيب تجربة 1', code: 'EMP-000201', kind: 'doctor', department: 'جلدية', job_title: 'أخصائي' })];
const line = (id, kind, label, amount, resolution, source) => ({ id, case_id: 'c1', kind, source: source || 'manual', label, amount, resolution, resolution_note: '', created_at: ago(30) });
const CASE = (id, who, status, extra) => Object.assign({ id, person_id: 'p' + who, full_name: 'موظف تجربة ' + who, code: 'EMP-00010' + who, job_title: 'موظف استقبال', start_date: '2025-01-01', last_day: '2026-12-31',
  reason: 'resignation', reason_note: '', status, revision: 3, created_by: 'hr', created_at: ago(48), sheet_by: status === 'requested' ? null : 'acc', sheet_at: status === 'requested' ? null : ago(24),
  approved_at: null, signed_url: null, signed_at: null, cert_issued_at: null, cert_override_reason: null, insurance_stopped_on: null, paid_on: null, payment_reference: '', net_amount: null,
  settlement_template_id: 't-set-1', cert_template_id: null, return_note: '', net: { to_him: 6000, on_him: 800, net: 5200 },
  lines: [line('l1', 'due_to_him', 'صافي مرتب ديسمبر', 6000, 'counted', 'payroll'), line('l2', 'due_on_him', 'سلفة', 500, 'counted', 'advance'),
    line('l3', 'custody', 'مفاتيح الدرج (CUS-2)', 300, status === 'requested' ? 'pending' : 'deducted', 'custody'), line('l4', 'document', 'بطاقة الدخول', 0, status === 'requested' ? 'pending' : 'returned')] }, extra || {});
const TEMPLATES = [{ id: 't-set-1', kind: 'settlement', version: 1, status: 'published', note: '', body: 'مخالصة {{name}} ({{code}}) آخر يوم {{last_day}}\nالصافي {{net}}\n{{lines}}' }];
const OFFB = {
  hr: { me: 'hr', today: TODAY, can_manage: true, can_prepare: false, can_review: false, is_owner: false, templates: TEMPLATES,
    cases: [CASE('c3', 3, 'approved', { net_amount: 5200, approved_at: ago(5) })], people: [{ id: 'p2', code: 'EMP-000102', full_name: 'موظف تجربة 2' }] },
  acc: { me: 'acc', today: TODAY, can_manage: false, can_prepare: true, can_review: false, is_owner: false, templates: TEMPLATES, people: [], cases: [CASE('c1', 2, 'requested')] },
  fm: { me: 'fm', today: TODAY, can_manage: false, can_prepare: false, can_review: true, is_owner: false, templates: TEMPLATES, people: [], cases: [CASE('c1', 2, 'sheet_ready')] }
};

// ── HR ─────────────────────────────────────────────────────────────────────
async function hr(browser) {
  const page = await open(browser, 'ghrc.test', '<main id="view-container" style="padding:12px"></main>');
  const HRD = { can_manage: true, people: PEOPLE, requests: [], attendance: [], documents: [], accounts: [], doctor_keys: [],
    employee_keys: [{ subject: 'EMP-000101', name: 'موظف تجربة 1' }, { subject: 'EMP-000102', name: 'موظف تجربة 2' }, { subject: 'EMP-000104', name: 'موظف تجربة 4' }] };
  const SHIFTS = { today: TODAY, templates: [{ id: 't1', name: 'صباحي', start_time: '09:00', end_time: '17:00', active: true }, { id: 't2', name: 'مسائي', start_time: '15:00', end_time: '23:00', active: true }],
    people: [{ id: 'p4', full_name: 'موظف تجربة 4', code: 'EMP-000104', job_title: 'موظف استقبال', days: {} }] };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'hr',name:'مدير موارد بشرية تجربة',role:'super_admin',has_hr_access:true}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};
    window.HRD=${JSON.stringify(HRD)};window.SHIFTS=${JSON.stringify(SHIFTS)};window.OFFB=${JSON.stringify(OFFB.hr)};window.NB=${JSON.stringify({ can_pick: true, branches: BR, default_branch_id: SONO })};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},hrAccountStatus:async()=>({status:'pending',job_id:'j1'}),staffProfilePhoto:async()=>({photo:null}),staffAccountInvite:async()=>({}),
      client:{rpc:async(fn,a)=>{
        if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_new_employee_branches')return {data:NB};
        if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
        if(fn==='hr_shifts_workspace')return {data:SHIFTS};
        if(fn==='hr_offboarding_workspace')return {data:OFFB};if(fn==='hr_offboarding_lock_due')return {data:0};
        return {data:null};},from:()=>{${FROM}},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  // index.html order
  await load(page, ['latin-digits', 'roles', 'money-format', 'hr/staff-profile', 'hr/workforce-prices', 'hr/hr-new-employee-branch', 'hr/hr-attendance-core', 'hr/hr-actions', 'hr/hr-shifts', 'hr/hr-offboarding', 'hr/hr-people-list', 'hr/hr-navigation', 'detail-into-view']);
  await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
  await page.waitForTimeout(1000);
  const openPeople = () => page.evaluate(() => { const g = document.querySelector('[data-hr-group="people"]'); if (g) g.click(); const o = document.querySelector('[data-hr-open="people"]'); if (o) o.click(); });
  await openPeople(); await page.waitForTimeout(400);
  const M = '.wp-modal', L = n => `${M} label:has([name=${n}])`, closeModal = () => page.evaluate(() => document.querySelectorAll('.wp-overlay').forEach(x => x.remove()));

  // 1) the list and «إضافة موظف أو طبيب»
  await shot(page, 'hr-people', [{ sel: '[data-hr-open="people"]', n: 1 }, { sel: '[data-wp=new]', n: 2 }], async () => { await top(page); });

  // 2) the new file wizard
  await page.locator('[data-wp=new]').first().evaluate(b => b.click()); await page.waitForSelector(`${M} form`);
  await page.waitForTimeout(400);
  await page.fill(`${M} [name=full_name]`, 'موظف تجربة 5');
  await setVal(page, `${M} [name=kind]`, 'employee');
  await setVal(page, `${M} [name=account_mode]`, 'new');
  await page.fill(`${M} [name=phone]`, '01000000099'); await page.fill(`${M} [name=email]`, 'user5@example.invalid');
  await tall(page, 1150, () => shot(page, 'hr-step1', [{ sel: L('full_name'), n: 1 }, { sel: L('kind'), n: 2 }, { sel: L('account_mode'), n: 3 }, { sel: L('phone'), n: 4 }, { sel: L('email'), n: 5 }],
    async () => { await inModal(page, L('kind')); }));
  await page.click(`${M} [data-step="1"]`); await page.waitForTimeout(250);
  await page.fill(`${M} [name=department]`, 'الاستقبال'); await page.fill(`${M} [name=job_title]`, 'موظف استقبال');
  await page.fill(`${M} [name=start_date]`, '2026-12-20'); await setVal(page, `${M} [name=status]`, 'active');
  await tall(page, 1000, () => shot(page, 'hr-step2', [{ sel: L('job_title'), n: 1 }, { sel: `${M} [data-hr-newbranch]`, n: 2 }, { sel: L('start_date'), n: 3 }, { sel: L('status'), n: 4 }],
    async () => { await inModal(page, `${M} [data-hr-newbranch]`); }));
  await page.click(`${M} [data-step="2"]`); await page.waitForTimeout(250);
  await setVal(page, `${M} [name=account_role]`, 'reception');
  await page.click(`${M} [data-step="3"]`); await page.waitForTimeout(250);
  await page.fill(`${M} [name=emergency_name]`, 'جهة تجربة 1');
  await tall(page, 1150, () => shot(page, 'hr-step4', [{ sel: L('doctor_key'), n: 1 }, { sel: L('finance_subject'), n: 2 }, { sel: L('emergency_name'), n: 3 }, { sel: `${M} [type=submit]`, n: 4 }],
    async () => { await inModal(page, `${M} [type=submit]`, 'end'); }));
  await closeModal();

  // 3) link the file to the approved salary contract (edit → step 4)
  await openPeople(); await page.waitForTimeout(300);
  await page.locator('.wp-card[data-wp="person"][data-id="p4"]').first().evaluate(b => b.click()); await page.waitForTimeout(500);
  await page.locator('[data-wp=edit][data-id="p4"]').first().evaluate(b => b.click()); await page.waitForSelector(`${M} form`); await page.waitForTimeout(300);
  await page.click(`${M} [data-step="3"]`); await page.waitForTimeout(250);
  await setVal(page, `${M} [name=finance_subject]`, 'EMP-000104');
  await tall(page, 1000, () => shot(page, 'hr-link-salary', [{ sel: L('finance_subject'), n: 1 }, { sel: `${M} [type=submit]`, n: 2 }], async () => { await inModal(page, `${M} [type=submit]`, 'end'); }));
  await closeModal();

  // 4) the file's «حساب الدخول» tab: invite status + «⋯»
  if (!(await page.locator('[data-person-tab="account"]').count())) { await page.locator('.wp-card[data-wp="person"][data-id="p4"]').first().evaluate(b => b.click()); await page.waitForTimeout(500); }
  await page.locator('[data-person-tab="account"]').first().evaluate(b => b.click()); await page.waitForTimeout(500);
  await shot(page, 'hr-file-account', [{ sel: '[data-person-tab="account"]', n: 1 }, { sel: '[data-staff-invite]', n: 2 }, { sel: '[data-hra="p4"]', n: 3 }],
    async () => { await center(page, '[data-staff-invite]'); });

  // 5) «⋯» → «تعديل جدول الورديات»
  await page.locator('[data-hra="p4"]').first().click(); await page.waitForSelector('.hra-sheet [data-hra-act="sched"]');
  await page.locator('.hra-sheet [data-hra-act="sched"]').click(); await page.waitForSelector('.wp-overlay [name=fill]');
  await setVal(page, '.wp-overlay [name=fill]', 't1'); await page.waitForTimeout(200);
  await tall(page, 1150, () => shot(page, 'hr-schedule', [{ sel: '.wp-overlay label:has([name=fill])', n: 1 }, { sel: '.wp-overlay label:has([name=d5])', n: 2 }, { sel: '.wp-overlay label:has([name=valid_from])', n: 3 }],
    async () => { await inModal(page, '.wp-overlay [name=fill]', 'nearest'); }));
  await closeModal();

  // 6) end of service from HR: «بدء إنهاء خدمة», then the approved case (print + upload)
  await page.evaluate(() => { const g = document.querySelector('[data-hr-group="end"]'); if (g) g.click(); const o = document.querySelector('[data-hr-open="offboarding"]'); if (o) o.click(); });
  await page.waitForSelector('[data-offb="new"]'); await page.waitForTimeout(300);
  await page.locator('[data-offb="new"]').first().click(); await page.waitForSelector(`${M} [name=person_id]`);
  await setVal(page, `${M} [name=person_id]`, 'p2');
  await shot(page, 'offb-new', [{ sel: L('person_id'), n: 1 }, { sel: L('last_day'), n: 2 }, { sel: L('reason'), n: 3 }, { sel: `${M} [data-offb-confirm]`, n: 4 }], async () => { await top(page); });
  await closeModal();
  await clickVisible(page, '[data-offb="open"][data-id="c3"]'); await page.waitForTimeout(500);
  await shot(page, 'offb-print', [{ sel: '[data-offb="print"]', n: 1 }, { sel: '[data-offb="upload"]', n: 2 }], async () => { await center(page, '[data-offb="print"]'); });
  if (page.errors.length) console.log('hr errors', page.errors.slice(0, 5));
  await page.close();
}

// ── accounting ─────────────────────────────────────────────────────────────
const dc = (i, key, name, o) => Object.assign({ id: 'c' + i, doctor_key: key, doctor_name: name, service_scope: 'كشف ' + i, valid_from: '2026-01-01', valid_to: '2027-06-30', rate: 30, fee_kind: 'percent',
  base_scope: 'service', deduction: 'none', basis: 'performed', status: 'active', reference: 'DC-' + key, created_by: 'acc', created_at: ago(72 + i) }, o || {});
const CONTRACTS = [dc(1, 'EMP-000202', 'طبيب تجربة 2', { status: 'pending', service_scope: 'كشف جلدية' }), dc(2, 'EMP-000203', 'طبيب تجربة 3', { service_scope: 'كشف عظام' }),
  dc(3, 'EMP-000204', 'طبيب تجربة 4', { service_scope: 'كشف باطنة' })];
const FIN = {
  me: { id: 'fm', name: 'مدير مالي تجربة', role: 'financial_manager' },
  snap: { can_create: true, can_review: true, me: 'fm', today: TODAY, closed_through: '2026-10-31', registers: [], shifts: [], active_shifts: [], invoices: [], payments: [], trial: [], entries: [], audit: [], requests: [],
    suppliers: [], finance_accounts: [], disbursements: [], doctor_allocations: [], doctor_payouts: [], doctor_balances: [], stock_catalog: [], people: [], doctor_contracts: CONTRACTS,
    employment_contracts: [{ id: 'ec1', subject: 'EMP-000101', amount: 6000, status: 'approved', payload: { employee_name: 'موظف تجربة 1', from: '2026-01-01', to: '2026-12-31' } },
      { id: 'ec2', subject: 'EMP-000102', amount: 5200, status: 'approved', payload: { employee_name: 'موظف تجربة 2', from: '2026-01-01', to: '2026-12-31' } }],
    employee_balances: [{ subject: 'EMP-000101', name: 'موظف تجربة 1', due: 0, advance: 0, pending: 0 }, { subject: 'EMP-000102', name: 'موظف تجربة 2', due: 0, advance: 500, pending: 0 }],
    business_requests: [{ id: 'b1', kind: 'employment', status: 'pending', subject: 'EMP-000104', amount: 7000, reference: 'EMP-C-20261216-1030-AB12',
      payload: { note: 'تعيين جديد', employee_name: 'موظف تجربة 4', base: 7000, from: '2026-12-20', to: '2027-12-19' }, created_by: 'acc', created_at: ago(3) }] },
  all: { contracts: CONTRACTS, total: 3, by_status: { active: 2, pending: 1 }, doctors: 3, doctors_active: 2, active_now: 2, ending_30: 0, today: TODAY, test_keys: [] },
  hrStaff: { people: [{ person_id: 'p201', full_name: 'طبيب تجربة 1', contract_key: 'EMP-000201', department: 'جلدية', job_title: 'أخصائي', kind: 'doctor', status: 'active', needs_contract: true }] },
  sig: { contracts: { c3: { state: 'accepted', at: '2026-11-01', acceptance_id: 'acc-c3' } }, compliance: {}, consents: {} },
  offb: OFFB.acc
};
async function openFinance(browser) {
  const { fin } = lists();
  const page = await open(browser, 'gfin.test', '<div id="app-root"></div>');
  await page.addScriptTag({ content: `window.FX=${JSON.stringify(FIN)};window.rpcCalls=[];
    window.SSMPDAuth={currentAdmin:FX.me};window.SSMPD_CONFIG={centerName:'سونو'};window.SSMPDToast={show(){}};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>JSON.parse(JSON.stringify(FX.snap)),financeInsuranceMonth:async()=>({}),financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      financeDoctorContractsAll:async()=>JSON.parse(JSON.stringify(FX.all)),financeDoctorAccounts:async()=>({doctors:[]}),financeHrStaff:async()=>JSON.parse(JSON.stringify(FX.hrStaff)),
      financeContractServices:async()=>[{code:'كشف جلدية',name:'كشف جلدية'},{code:'كشف عظام',name:'كشف عظام'}],financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>true,financeLinesEnabled:async()=>true,
      financeDoctorCommand:async()=>({}),financeDoctorStatement:async()=>({summary:{},invoices:[]}),financeExternalServiceEnabled:async()=>false,financeBusinessCommand:async()=>({}),
      client:{rpc:async(n,a)=>{rpcCalls.push(n+':'+(a&&a.p_action||''));
        if(n==='clinic_finance_contract_signature_status')return {data:FX.sig};if(n==='clinic_finance_owner_override')return {data:false};
        if(n==='hr_offboarding_workspace')return {data:JSON.parse(JSON.stringify(FX.offb))};if(n==='hr_offboarding_lock_due')return {data:0};
        return {data:{}};},
        from:()=>{${FROM}},auth:{getUser:async()=>({data:{user:{id:'uid-1'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  await load(page, ['latin-digits', 'roles', 'money-format', 'i18n-dictionary', 'i18n', 'ui-titles']);
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(() => { const b = document.getElementById('brand-section-name'); if (b) b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">الحسابات</span>'; });
  await load(page, ['navigation-ui', 'back-nav']);
  // index.html order: the finance/contracts block, then HR utils + offboarding + its accounting host (they come later in index.html)
  for (const f of fin.concat(['assets/js/hr/workforce-prices.js', 'assets/js/hr/hr-offboarding.js', 'assets/js/finance/finance-staff-settlement.js', 'assets/js/detail-into-view.js'])) {
    try { await page.addScriptTag({ path: path.join(ROOT, f) }); } catch (e) { page.errors.push(f + ': ' + e.message); } }
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); SSMPDRenderAccounting.render(v); });
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  return page;
}
async function go(page, id) {
  await page.evaluate(() => document.querySelectorAll('.fc-modal,.modal-backdrop,.wp-overlay').forEach(x => x.remove()));
  await page.click('[data-acs-open]'); await page.waitForTimeout(450);
  await page.click('[data-acs-go="' + id + '"]'); await page.waitForTimeout(900);
  await top(page);
}
async function finance(browser) {
  const page = await openFinance(browser), M = '.fc-modal', L = n => `${M} label:has([name=${n}])`;
  // the side menu: the three sections of this guide
  await shot(page, 'acc-menu', [{ sel: '.acs-rail [data-acs-go="payroll"]', n: 1 }, { sel: '.acs-rail [data-acs-go="doctors"]', n: 2 }, { sel: '.acs-rail [data-acs-go="staff-settlement"]', n: 3 }],
    async () => { await page.click('[data-acs-open]'); await page.waitForTimeout(500); await center(page, '.acs-rail [data-acs-go="doctors"]'); });
  await page.keyboard.press('Escape'); await page.evaluate(() => { const c = document.querySelector('[data-acs-close]'); if (c && c.getClientRects().length) c.click(); });

  // «المرتبات والسلف» → «عقد موظف جديد»
  await go(page, 'payroll');
  await shot(page, 'pay-new', [{ sel: '[data-fin-action="business-new"][data-id="payroll"]', n: 1 }]);
  await page.click('[data-fin-action="business-new"][data-id="payroll"]'); await page.waitForSelector(`${M} form`);
  await setVal(page, `${M} select[name=kind]`, 'employment'); await page.waitForTimeout(300);
  await page.fill(`${M} [name=subject]`, 'EMP-000104'); await page.fill(`${M} [name=note]`, 'تعيين جديد');
  await page.fill(`${M} [name=employee_name]`, 'موظف تجربة 4'); await page.fill(`${M} [name=base]`, '7000');
  await page.fill(`${M} [name=from]`, '2026-12-20'); await page.fill(`${M} [name=to]`, '2027-12-19');
  await shot(page, 'emp-contract-1', [{ sel: L('kind'), n: 1 }, { sel: L('subject'), n: 2 }, { sel: L('reference'), n: 3 }, { sel: L('note'), n: 4 }], async () => { await inModal(page, L('subject')); });
  await shot(page, 'emp-contract-2', [{ sel: L('employee_name'), n: 5 }, { sel: L('base'), n: 6 }, { sel: L('from'), n: 7 }, { sel: L('to'), n: 8 }, { sel: `${M} [type=submit]`, n: 9 }], async () => { await center(page, L('base')); });
  // the second person: «محتاج منك» → «راجع»
  await go(page, 'payroll');
  await shot(page, 'emp-review', [{ sel: '[data-pr-need]', n: 1, pad: 2 }, { sel: '[data-pr-need] [data-fin-action="business-review"]', n: 2 }], async () => { await center(page, '[data-pr-need]'); });

  // «عقود الأطباء والموظفين»
  await go(page, 'doctors'); await page.waitForSelector('.dcv2 [data-dcv2-doc]', { state: 'attached' }); await page.waitForTimeout(400);
  const attn = async () => { const f = page.locator('[data-dcv2-filter="attn"]'); if (await f.count()) { await f.first().click(); await page.waitForTimeout(250); } };
  await attn();
  await shot(page, 'dc-list', [{ sel: '.dcv2-actions [data-fin-action="doctor-contract"]', n: 1 }, { sel: '[data-dcv2-doc="EMP-000201"] .dcv2-act > [data-fin-action="doctor-contract-for"]', n: 2 }], async () => { await top(page); });
  await page.locator('[data-dcv2-doc="EMP-000201"] .dcv2-act > [data-fin-action="doctor-contract-for"]').first().click();
  await page.waitForSelector(`${M} [data-hr-picker]`); await page.waitForFunction(() => { const s = document.querySelector('.fc-modal [data-hr-picker]'); return s && s.value === 'p201'; }, null, { timeout: 5000 }).catch(() => {});
  await setVal(page, `${M} [name=scope_kind]`, 'service'); await page.fill(`${M} [name=scope]`, 'كشف جلدية');
  await page.fill(`${M} [name=from]`, '2026-12-20'); await page.fill(`${M} [name=to]`, '2027-12-19');
  await page.fill(`${M} [name=rate]`, '30'); await page.fill(`${M} [name=reference]`, 'DC-2026-201');
  await page.waitForTimeout(300); await setVal(page, `${M} [name=fee_kind]`, 'percent'); await setVal(page, `${M} [name=basis]`, 'performed');
  for (const n of ['base_scope', 'deduction']) await page.locator(`${M} [name=${n}]`).first().evaluate(el => { if (!el.value) { const o = Array.from(el.options).find(x => x.value); if (o) { el.value = o.value; el.dispatchEvent(new Event('change', { bubbles: true })); } } });
  await page.locator(`${M} label.fc-check:has(input[required]) input`).first().evaluate(el => { el.checked = true; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await shot(page, 'dc-form-1', [{ sel: `${M} label:has([data-hr-picker])`, n: 1 }, { sel: L('scope_kind'), n: 2 }, { sel: L('scope'), n: 3 }, { sel: L('from'), n: 4 }, { sel: L('to'), n: 5 }],
    async () => { await center(page, `${M} [name=scope_kind]`); });
  await tall(page, 1150, () => shot(page, 'dc-form-2', [{ sel: L('fee_kind'), n: 6 }, { sel: L('rate'), n: 7 }, { sel: L('basis'), n: 8 }, { sel: L('reference'), n: 9 }, { sel: `${M} label.fc-check:has(input[required])`, n: 10 }, { sel: `${M} [type=submit]`, n: 11 }],
    async () => { await inModal(page, `${M} [type=submit]`, 'end'); }));
  await page.evaluate(() => document.querySelectorAll('.fc-modal,.modal-backdrop').forEach(x => x.remove()));
  // the reviewer: «مستني اعتمادي» → «اعتماد العقد»
  const rv = page.locator('[data-dcv2-filter="review"]'); if (await rv.count()) { await rv.first().click(); await page.waitForTimeout(250); }
  await shot(page, 'dc-review', [{ sel: '[data-dcv2-doc="EMP-000202"] .dcv2-act > [data-fin-action="doctor-contract-review"]', n: 1 }], async () => { await center(page, '[data-dcv2-doc="EMP-000202"]'); });
  // approved and not signed: open the doctor → «إرسال للتوقيع»
  await attn();
  await page.locator('[data-dcv2-doc="EMP-000203"] .dcv2-who').first().click(); await page.waitForTimeout(300);
  await shot(page, 'dc-sign', [{ sel: '[data-dcv2-doc="EMP-000203"] .dcv2-act > [data-fin-action="contract-signature-send"]', n: 1 }, { sel: '[data-dcv2-det="EMP-000203"] [data-fin-action="contract-signature-send"]', n: 2 }],
    async () => { await center(page, '[data-dcv2-det="EMP-000203"]'); });

  // «مخالصات الموظفين»: the accountant prepares the sheet
  await go(page, 'staff-settlement'); await page.waitForSelector('[data-offb="open"]', { state: 'attached' }); await page.waitForTimeout(400);
  await clickVisible(page, '[data-offb="open"][data-id="c1"]'); await page.waitForTimeout(500);
  // the custody row's own «معالجة» sits ~1460 px above the buttons (the lines are listed twice on a phone, see the PR), more than one
  // 88 mm picture can hold — mark the custody row «لم تُعالج» of the list right above the buttons instead; the page text says where «معالجة» is
  const CUS = '[data-offb-detail] table tbody tr:nth-child(3)';
  await tall(page, 1000, () => shot(page, 'offb-sheet', [{ sel: '[data-offb="defaults"]', n: 1 }, { sel: '[data-offb="addline"]', n: 2 }, { sel: CUS, n: 3 }, { sel: '[data-offb="submit"]', n: 4 }],
    async () => { await page.locator(CUS).first().evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -130); }); }));
  // the financial manager approves (another person)
  await page.evaluate(o => { FX.offb = o; }, OFFB.fm);
  await go(page, 'payroll'); await go(page, 'staff-settlement'); await page.waitForSelector('[data-offb="open"]', { state: 'attached' }); await page.waitForTimeout(400);
  await clickVisible(page, '[data-offb="open"][data-id="c1"]'); await page.waitForTimeout(500);
  await shot(page, 'offb-approve', [{ sel: '[data-offb="approve"]', n: 1 }, { sel: '[data-offb="return"]', n: 2 }], async () => { await center(page, '[data-offb="approve"]'); });
  if (page.errors.length) console.log('finance errors', page.errors.slice(0, 5));
  await page.close();
}

// ── «المستخدمون والصلاحيات» ────────────────────────────────────────────────
async function users(browser) {
  const page = await open(browser, 'gusr.test', '<main id="view-container" style="padding:12px"></main>');
  const admins = [['a-o', 'مالك تجربة', 'super_admin', 'u0'], ['a-f', 'مدير مالي تجربة', 'financial_manager', 'u1'], ['a1', 'موظف تجربة 1', 'reception', 'u2'], ['a2', 'موظف تجربة 2', 'reception', 'u3'], ['a4', 'موظف تجربة 4', 'reception', null]]
    .map(([id, name, role, uid], i) => ({ id, name, email: 'user-' + id + '@example.invalid', role, active: true, user_id: uid, extra_roles: [] }));
  const ans = { default_branch_id: SONO, branches: BR, rows: admins.map(a => ({ admin_id: a.id, branch_ids: [SONO], sees_all: a.role === 'super_admin' || a.role === 'financial_manager', person_branch_id: SONO })) };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'a-o',name:'مالك تجربة',role:'super_admin'}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};window.ADM=${JSON.stringify(admins)};window.ANS=${JSON.stringify(ans)};
    window.SSMPDDb={listAdmins:async()=>ADM.map(a=>Object.assign({},a)),getAppSettings:async()=>({}),listBrandLogos:async()=>[],client:{rpc:async(fn)=>fn==='admin_users_branches'?{data:ANS}:{data:null}}};` });
  await load(page, ['latin-digits', 'roles', 'render-admin', 'management/admin-workspace', 'admin-users-branches']);
  await page.evaluate(() => { try { localStorage.removeItem('ssmpd-admin-users-branch'); } catch (e) {} SSMPDRenderAdmin.render(document.querySelector('main')); });
  await page.waitForSelector('[data-admin-view=users]'); await page.waitForTimeout(300);
  await page.click('[data-admin-view=users]'); await page.waitForTimeout(500);
  await page.locator('.aw-person-card[data-select-person="a4"]').first().click(); await page.waitForTimeout(400);
  await shot(page, 'users-active', [{ sel: '.aw2-state', n: 1 }, { sel: '.aw2-sum i.w', n: 2 }], async () => { await center(page, '.aw2-state'); });
  if (page.errors.length) console.log('users errors', page.errors.slice(0, 5));
  await page.close();
}

// ── reception «الإعدادات» ──────────────────────────────────────────────────
async function reception(browser) {
  const page = await open(browser, 'grx.test', '<main id="root" style="padding:12px"></main>');
  const snap = { workspace: { id: 'live', mode: 'live' }, management_pilot: true, can_manage: true, services: [{ id: 's1', code: 'كشف عظام', name: 'كشف عظام', department: 'عظام', price: 400, minutes: 20, active: true }],
    providers: [{ id: 'pr1', name: 'طبيب تجربة 3', department: 'عظام', branch: 'حدائق الأهرام', active: true }], availability: [], patients: [], appointments: [], visits: [], orders: [],
    native_doctor_options: [{ doctor_key: 'EMP-000203', doctor_name: 'طبيب تجربة 3', department: 'عظام' }, { doctor_key: 'EMP-000204', doctor_name: 'طبيب تجربة 4', department: 'باطنة' }] };
  const slots = [{ provider_id: 'pr1', dow: 6, starts: '10:00', ends: '14:00' }, { provider_id: 'pr1', dow: 1, starts: '16:00', ends: '21:00' }];
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'owner',name:'مدير استقبال تجربة',role:'super_admin'}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};window.SNAP=${JSON.stringify(snap)};window.SLOTS=${JSON.stringify(slots)};
    window.SSMPDDb={receptionWorkspaces:async()=>[{id:'live'}],receptionSnapshot:async()=>JSON.parse(JSON.stringify(SNAP)),receptionCommand:async()=>'x',subscribeTable:()=>null,unsubscribe(){},
      client:{rpc:async(n,a)=>{if(n==='clinic_reception_weekly')return {data:a&&a.p_action==='list'?{slots:SLOTS}:{}};return {data:null};},from:()=>{${FROM}}}};` });
  await load(page, ['latin-digits', 'roles', 'money-format']);
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  await load(page, ['reception/reception-bridge', 'reception/reception-workspace']);
  await page.evaluate(() => { window.SSMPDReceptionModules = { sections: () => [], act: (a, id, c) => SSMPDReceptionBridge.act(a, id, c) }; SSMPDReception.render(document.getElementById('root')); });
  await page.waitForTimeout(800);
  await page.evaluate(() => { const s = document.querySelector('[data-guide-skip]'); if (s) s.click(); });
  await page.waitForTimeout(300);
  await page.evaluate(() => { const c = document.querySelector('[data-rx-section="settings"]'); if (c) c.click(); else { const p = document.querySelector('[data-rx-action="pilot-settings"]'); if (p) p.click(); } });
  await page.waitForSelector('[data-rx-action="provider"]'); await page.waitForTimeout(300);
  const M = '.rx-modal', L = n => `${M} label:has([name=${n}])`, closeModal = () => page.evaluate(() => document.querySelectorAll('.rx-modal').forEach(x => x.remove()));
  await shot(page, 'rx-settings', [{ sel: '[data-rx-action="provider"]', n: 1 }, { sel: '[data-rx-action="weekly-schedule"]', n: 2 }], async () => { await center(page, '[data-rx-action="provider"]'); });
  await page.locator('[data-rx-action="provider"]').first().click(); await page.waitForSelector(`${M} [name=native_doctor]`);
  await setVal(page, `${M} [name=native_doctor]`, '0');
  await shot(page, 'rx-link', [{ sel: L('native_doctor'), n: 1 }, { sel: `${M} [data-provider-contract]`, n: 2 }, { sel: L('branch'), n: 3 }, { sel: `${M} [type=submit]`, n: 4 }], async () => { await top(page); });
  await closeModal();
  await page.locator('[data-rx-action="weekly-schedule"]').first().click(); await page.waitForSelector(`${M} [name=provider_id]`);
  await setVal(page, `${M} [name=provider_id]`, 'pr1'); await page.waitForTimeout(300);
  await shot(page, 'rx-weekly', [{ sel: L('provider_id'), n: 1 }, { sel: `${M} .rx-week-day[data-dow="6"]`, n: 2 }], async () => { await top(page); });
  if (page.errors.length) console.log('reception errors', page.errors.slice(0, 5));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await hr(browser); await finance(browser); await users(browser); await reception(browser); }
  finally { await browser.close(); }
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})();
