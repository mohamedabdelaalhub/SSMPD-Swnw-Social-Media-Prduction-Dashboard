// «دليل المكافآت والخصومات والعهد» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone screen with
// numbered call-outs, docs/guides/README.md). The REAL HR screen at 390 × 844, scale 2, with every stylesheet of index.html:
//   * workforce-prices.js (the HR shell) + hr-payroll-workspace.js («قواعد حساب الأجر», «مكافأة أو خصم أو نسبة خدمة», «رفع مكافآت وخصومات ونسب»,
//     «مراجعة قواعد الأجر والبنود», «حساب مرتب من الحضور») + hr-custody.js («العهد») + hr-offboarding.js (custody lines of the settlement)
//     + hr-navigation.js (the five groups) — same scripts as tests/hr-lists-look.cjs and tests/helpers/hr-payroll-calc-page.cjs;
//   * a fake server answering hr_workspace / hr_payroll_workspace / hr_payroll_calculate / hr_custody_workspace / hr_offboarding_workspace
//     in the shapes of migrations 20261024183400 + 20261115120000 (payroll), 20261109110000 (custody), 20261109160000 (offboarding).
// Signed in as super_admin with HR access (sees every button). Test data only: fake names («موظف تجربة 1»), no patient, no live database.
// Writes <name>.png into .guide-out/payroll-extras-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/payroll-extras-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser;
// ONLY=name1,name2 to retake some pictures)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'payroll-extras-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, W = 390, H = 844, DPR = 2, failed = [];
const TODAY = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
const YEAR = TODAY.slice(0, 4);
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }

// ── fake data (names only «… تجربة N»)
const people = [1, 2, 3].map(i => ({ id: 'p' + i, admin_id: 'a' + i, full_name: 'موظف تجربة ' + i, code: 'EMP-00010' + i, kind: 'employee', department: 'الاستقبال', status: 'active', revision: 1, leave_balance: 5 }));
const HRD = { can_manage: true, people, requests: [], attendance: [], documents: [], accounts: [], doctor_keys: [], employee_keys: [] };
const PW = {
  rules: [
    { id: 'r1', person_id: 'p1', valid_from: YEAR + '-01-01', valid_to: YEAR + '-12-31', late_grace: 10, late_minute: 1.5, absence_day: 300, overtime_hour: 50, guaranteed_minimum: false, note: 'عقد موظف تجربة 1', status: 'approved', created_by: 'other' },
    { id: 'r2', person_id: 'p2', valid_from: YEAR + '-01-01', valid_to: YEAR + '-12-31', late_grace: 15, late_minute: 1, absence_day: 250, overtime_hour: 40, guaranteed_minimum: false, note: 'عقد موظف تجربة 2 — بند الحضور', status: 'pending', created_by: 'other' }],
  adjustments: [
    { id: 'adj1', person_id: 'p1', month: TODAY.slice(0, 7) + '-01', kind: 'bonus', amount: 500, reference: 'مكافأة-EMP-000101-' + TODAY.slice(0, 7) + '-01', note: 'مكافأة تقييم الشهر — خطاب الإدارة', status: 'pending', created_by: 'other' },
    { id: 'adj2', person_id: 'p2', month: TODAY.slice(0, 7) + '-01', kind: 'deduction', amount: 200, reference: 'خصم-EMP-000102-' + TODAY.slice(0, 7) + '-01', note: 'خصم إتلاف — محضر الإدارة', status: 'pending', created_by: 'hr' }],
  devices: [], imports: [],
  services: [{ id: 's1', name: 'خدمة تجربة 1', code: 'SVC-1' }, { id: 's2', name: 'خدمة تجربة 2', code: 'SVC-2' }] };
const CALC = { person_id: 'p1', subject: 'EMP-000101', contract_id: 'ec1', month: TODAY.slice(0, 7) + '-01', base: 6000, approved_shifts: 24, late_minutes: 20, absent_shifts: 0, overtime_hours: 4,
  bonus: 500, commission: 300, guaranteed_minimum: false, doctor_commission: 0, guarantee_offset: 0, unpaid_leave_days: 0, unpaid_leave_deduction: 0, early_leave_minutes: 0, early_leave_deduction: 0,
  allowance: 1000, salary_deduction: 230, pre_tax_net: 6770, scope: 'من الحضور المعتمد والبنود المعتمدة للشهر ده.' };
const item = o => Object.assign({ category: 'other', description: '', serial_ref: '', value: 0, holder_id: null, holder_name: null, came_from_name: null, came_from_note: '', issued_on: null, returned_on: null, revision: 1 }, o);
const CUS = { can_manage: true, can_view_all: true, today: TODAY, people: people.map(p => ({ id: p.id, code: p.code, full_name: p.full_name })),
  items: [
    item({ id: 'c1', code: 'CUS-000001', item_name: 'لاب توب تجربة 1', category: 'device', serial_ref: 'SN-0001', value: 15000, status: 'with_holder', holder_id: 'p1', holder_name: 'موظف تجربة 1', came_from_note: 'المخزن', issued_on: YEAR + '-10-01' }),
    item({ id: 'c2', code: 'CUS-000002', item_name: 'مفتاح غرفة الكشف 2', category: 'keys', status: 'in_store', returned_on: YEAR + '-10-05' }),
    item({ id: 'c3', code: 'CUS-000003', item_name: 'كارت دخول تجربة', category: 'card', value: 200, status: 'lost', holder_id: 'p2', holder_name: 'موظف تجربة 2', came_from_note: 'المخزن', issued_on: YEAR + '-09-01' }),
    item({ id: 'c4', code: 'CUS-000004', item_name: 'لاب توب تجربة 2', category: 'device', serial_ref: 'SN-0002', value: 12000, status: 'with_holder', holder_id: 'p3', holder_name: 'موظف تجربة 3', came_from_note: 'المخزن', issued_on: YEAR + '-08-01' })],
  movements: [{ id: 2, item_id: 'c1', action: 'issue', on_date: YEAR + '-10-01', note: '', from_name: null, to_name: 'موظف تجربة 1' }, { id: 1, item_id: 'c1', action: 'create', on_date: YEAR + '-10-01', note: '', from_name: null, to_name: null }] };
const line = (id, kind, source, label, amount, resolution) => ({ id, case_id: 'o1', kind, source, label, amount, resolution, resolution_note: '', created_at: TODAY + 'T09:00:00Z' });
const OFB = { me: 'hr', today: TODAY, can_manage: true, can_prepare: true, can_review: true, is_owner: false, people: [], templates: [],
  cases: [{ id: 'o1', person_id: 'p3', full_name: 'موظف تجربة 3', code: 'EMP-000103', job_title: 'استقبال', start_date: '2025-01-01', last_day: TODAY, reason: 'resignation', reason_note: '', status: 'requested', revision: 2,
    created_by: 'other', created_at: TODAY + 'T08:00:00Z', sheet_by: null, sheet_at: null, approved_at: null, signed_url: null, signed_at: null, cert_issued_at: null, cert_override_reason: null,
    insurance_stopped_on: null, paid_on: null, payment_reference: '', net_amount: null, settlement_template_id: null, cert_template_id: null, return_note: '',
    net: { to_him: 6000, on_him: 0, net: 6000 },
    lines: [line('l1', 'due_to_him', 'payroll', 'صافي مرتبات', 6000, 'counted'), line('l2', 'custody', 'custody', 'لاب توب تجربة 2 (CUS-000004)', 12000, 'pending'), line('l3', 'document', 'manual', 'عقد أصلي', 0, 'pending')] }] };

async function shot(page, name, marks, fn) {
  if (ONLY && !ONLY.includes(name)) return;
  try {
    if (fn) await fn();
    await page.waitForTimeout(300); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
const top = (page, sel, up) => page.locator(sel).first().evaluate((e, u) => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -u); document.querySelectorAll('.wp-modal form').forEach(f => { if (f.contains(e)) { f.scrollTop = Math.max(0, f.scrollTop - u); } }); }, up == null ? 90 : up);
// a field right under the sticky modal header: scroll the modal form back to its top first (store guide lesson)
const inModal = (page, sel) => page.locator(sel).first().evaluate(e => { const f = e.closest('.wp-modal form'); if (f) f.scrollTop = 0; e.scrollIntoView({ block: 'center', inline: 'center' }); if (f) f.scrollTop = 0; });
// a picture taller than the phone, never over 1150 px (an 88 mm picture taller than that splits across two A4 pages)
const tall = (page, h) => page.setViewportSize({ width: W, height: Math.min(h, 1150) });
const closeModals = page => page.evaluate(() => document.querySelectorAll('.wp-overlay').forEach(x => x.remove()));
const pick = (page, sel, value) => page.locator(sel).evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('change', { bubbles: true })); }, value);
async function open(page, group, sub) { await closeModals(page); await page.click('[data-hr-group="' + group + '"]'); await page.waitForTimeout(250); if (sub) { await page.click('[data-hr-open="' + sub + '"]'); await page.waitForTimeout(400); } await page.evaluate(() => scrollTo(0, 0)); }

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  try {
    await page.route('https://gpay.test/**', r => { const u = new URL(r.request().url());
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="view-container" style="padding:12px"></main></body></html>' });
      const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
    await page.goto('https://gpay.test/');
    for (const c of css()) await page.addStyleTag({ url: '/' + c });
    await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'hr',name:'موظف تجربة 4',role:'super_admin',has_hr_access:true}};window.SSMPDToast={show(){},error(){},success(){}};window.SSMPD_CONFIG={};window.calls=[];
      window.HRD=${JSON.stringify(HRD)};window.PW=${JSON.stringify(PW)};window.CALC=${JSON.stringify(CALC)};window.CUS=${JSON.stringify(CUS)};window.OFB=${JSON.stringify(OFB)};
      window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{calls.push([fn,a]);
        if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_payroll_workspace')return {data:PW};if(fn==='hr_payroll_calculate')return {data:CALC};
        if(fn==='hr_custody_workspace')return {data:CUS};if(fn==='hr_offboarding_workspace')return {data:OFB};if(fn==='hr_offboarding_lock_due')return {data:0};
        return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};` });
    for (const f of ['latin-digits', 'money-format', 'roles', 'hr/workforce-prices', 'hr/hr-payroll-workspace', 'hr/hr-custody', 'hr/hr-offboarding', 'hr/hr-navigation'])
      await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
    await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
    await page.waitForSelector('[data-hr-group="money"]', { timeout: 15000 }); await page.waitForTimeout(500);
    const F = n => '.wp-modal [name="' + n + '"]';

    // 1. getting in: the HR groups
    await shot(page, 'open', [{ sel: '.hrn-groups', n: 1, pad: 2 }, { sel: '[data-hr-group="money"]', n: 2 }, { sel: '[data-hr-group="end"]', n: 3 }],
      async () => { await page.locator('[data-hr-group="end"]').evaluate(e => e.scrollIntoView({ block: 'center', inline: 'end' })); await page.evaluate(() => scrollTo(0, 0)); });
    await page.locator('.hrn-groups').evaluate(g => { g.scrollLeft = 0; g.querySelector('[data-hr-group="today"]').scrollIntoView({ inline: 'start' }); });

    // 2. pay rules: «إنهاء الخدمة والإعدادات» ← «الإعدادات» ← «قواعد حساب الأجر»
    await open(page, 'end', 'settings');
    await shot(page, 'rules-open', [{ sel: '[data-hr-open="settings"]', n: 1 }, { sel: '[data-hrp="rules"]', n: 2 }], () => center(page, '[data-hrp="rules"]'));
    await page.click('[data-hrp="rules"]'); await page.waitForSelector(F('supersedes'));
    await pick(page, F('person_id'), 'p2');
    await page.fill(F('late_grace'), '15'); await page.fill(F('late_minute'), '1'); await page.fill(F('absence_day'), '250'); await page.fill(F('overtime_hour'), '40');
    await page.fill(F('note'), 'عقد موظف تجربة 2 — بند الحضور');
    await shot(page, 'rules-form-1', [{ sel: F('person_id'), n: 1 }, { sel: F('supersedes'), n: 2 }, { sel: F('valid_from'), n: 3 }, { sel: F('valid_to'), n: 4 }], () => inModal(page, F('person_id')));
    await shot(page, 'rules-form-2', [{ sel: F('late_grace'), n: 5 }, { sel: F('late_minute'), n: 6 }, { sel: F('absence_day'), n: 7 }, { sel: F('overtime_hour'), n: 8 }], () => center(page, F('late_minute')));
    await shot(page, 'rules-form-3', [{ sel: F('guaranteed_minimum'), n: 9 }, { sel: F('note'), n: 10 }, { sel: '.wp-modal [type=submit]', n: 11 }], () => center(page, F('note')));
    await pick(page, F('person_id'), 'p1'); await pick(page, F('supersedes'), 'r1');
    await shot(page, 'rules-change', [{ sel: F('supersedes'), n: 1 }, { sel: F('valid_from'), n: 2 }], () => center(page, F('supersedes')));
    await closeModals(page);

    // 3. one-off pay items: «المالية» ← «الرواتب والاستحقاقات»
    await open(page, 'money', 'payroll');
    await shot(page, 'adjust-open', [{ sel: '[data-hrp="adjust"]', n: 1 }, { sel: '[data-hrp="import-adjustments"]', n: 2 }], () => center(page, '[data-hrp="adjust"]'));
    await page.click('[data-hrp="adjust"]'); await page.waitForSelector(F('kind'));
    await pick(page, F('person_id'), 'p1'); await pick(page, F('kind'), 'bonus'); await page.fill(F('amount'), '500');
    await page.fill(F('note'), 'مكافأة تقييم الشهر — خطاب الإدارة');
    await shot(page, 'adjust-bonus', [{ sel: F('person_id'), n: 1 }, { sel: F('kind'), n: 2 }, { sel: F('month'), n: 3 }, { sel: F('amount'), n: 4 }], () => inModal(page, F('person_id')));
    await shot(page, 'adjust-ref', [{ sel: F('reference'), n: 5 }, { sel: F('note'), n: 6 }, { sel: '.wp-modal [type=submit]', n: 7 }], () => center(page, F('note')));
    await pick(page, F('kind'), 'commission'); await page.fill(F('amount'), '0'); await pick(page, F('service_id'), 's1');
    await page.fill(F('basis_amount'), '3000'); await page.fill(F('percent'), '10'); await page.fill(F('note'), 'نسبة خدمات الشهر — كشف الخدمات المرفق');
    await shot(page, 'adjust-commission', [{ sel: F('kind'), n: 1 }, { sel: F('service_id'), n: 2 }, { sel: F('basis_amount'), n: 3 }, { sel: F('percent'), n: 4 }], () => center(page, F('service_id')));
    await closeModals(page);
    await page.click('[data-hrp="import-adjustments"]'); await page.waitForSelector('.wp-modal [data-adjust-file]');
    await shot(page, 'adjust-excel', [{ sel: '.wp-modal [data-adjust-file]', n: 1 }, { sel: '.wp-modal p.wp-wide', n: 2 }], () => top(page, '.wp-modal [data-adjust-file]'));
    await closeModals(page);
    // where approved items land: «حساب مرتب من الحضور» of the same month
    await page.click('[data-hrp="calculate"]'); await page.waitForSelector(F('person_id'));
    await pick(page, F('person_id'), 'p1'); await page.click('.wp-modal [data-hrp="calc-now"]'); await page.waitForSelector('.wp-modal [data-calc] table');
    const row = n => '.wp-modal [data-calc] tbody tr:nth-child(' + n + ')';
    await shot(page, 'payroll-lands', [{ sel: row(6), n: 1, pad: 2 }, { sel: row(7), n: 2, pad: 2 }, { sel: row(9), n: 3, pad: 2 }], () => center(page, row(7)));
    await closeModals(page);

    // 4. review by another person: «اليوم» ← «محتاج متابعتك» ← «التفاصيل والمراجعة»
    await open(page, 'today');
    await shot(page, 'review-open', [{ sel: '[data-hrp="review"]', n: 1 }], () => center(page, '[data-hrp="review"]'));
    await page.click('[data-hrp="review"]'); await page.waitForSelector('.wp-modal [data-hrp="review-one"]');
    const waiting = '.wp-modal .wp-item:not(:has(button)) > span:last-of-type';
    await shot(page, 'review-list', [{ sel: '.wp-modal [data-hrp="review-one"][data-id="r2"]', n: 1 }, { sel: '.wp-modal [data-hrp="review-one"][data-id="adj1"]', n: 2 }, { sel: waiting, n: 3 }],
      async () => { await tall(page, 1150); await inModal(page, '.wp-modal [data-hrp="review-one"][data-id="r2"]'); });
    await tall(page, H);
    await page.click('.wp-modal [data-hrp="review-one"][data-id="adj1"]'); await page.waitForSelector(F('decision'));
    await pick(page, F('decision'), 'approved'); await page.fill(F('review_note'), 'راجعت الخطاب والمبلغ مطابق');
    await shot(page, 'review-decide', [{ sel: F('decision'), n: 1 }, { sel: F('review_note'), n: 2 }, { sel: '.wp-modal:has([name="decision"]) [type=submit]', n: 3 }], () => center(page, F('review_note')));
    await closeModals(page);

    // 5. custody: «المالية» ← «العهد»
    await open(page, 'money', 'custody'); await page.waitForSelector('[data-custody-table]');
    await shot(page, 'custody-open', [{ sel: '[data-hr-open="custody"]', n: 1 }, { sel: '[data-custody-cards]', n: 2, pad: 2 }, { sel: '[data-custody="new"]', n: 3 }], () => top(page, '[data-hr-open="custody"]', 20));
    await page.click('[data-custody="new"]'); await page.waitForSelector(F('item_name'));
    await page.fill(F('item_name'), 'لاب توب تجربة 3'); await pick(page, F('category'), 'device'); await page.fill(F('serial_ref'), 'SN-0003'); await page.fill(F('value'), '12000');
    await pick(page, F('holder_id'), 'p2');
    await shot(page, 'custody-new', [{ sel: F('item_name'), n: 1 }, { sel: F('category'), n: 2 }, { sel: F('serial_ref'), n: 3 }, { sel: F('value'), n: 4 }], () => inModal(page, F('item_name')));
    await shot(page, 'custody-new-2', [{ sel: F('holder_id'), n: 5 }, { sel: F('issued_on'), n: 6 }, { sel: '.wp-modal [type=submit]', n: 7 }], () => center(page, F('issued_on')));
    await closeModals(page);
    await shot(page, 'custody-list', [{ sel: '[data-custody="return"][data-id="c1"]', n: 1 }, { sel: '[data-custody="issue"][data-id="c2"]', n: 2 }],
      () => page.locator('[data-custody="return"][data-id="c1"]').evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -200); }));
    await page.click('[data-custody="issue"][data-id="c2"]'); await page.waitForSelector(F('holder_id'));
    await pick(page, F('holder_id'), 'p1');
    await shot(page, 'custody-issue', [{ sel: F('holder_id'), n: 1 }, { sel: F('issued_on'), n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }], () => center(page, F('issued_on')));
    await closeModals(page);
    await page.click('[data-custody="return"][data-id="c1"]'); await page.waitForSelector(F('returned_on'));
    await page.fill(F('note'), 'رجع سليم بالشاحن');
    await shot(page, 'custody-return', [{ sel: F('returned_on'), n: 1 }, { sel: F('note'), n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }], () => center(page, F('returned_on')));
    await closeModals(page);
    await page.locator('[data-custody="return"][data-id="c1"]').evaluate(b => { const d = b.closest('.hrl-acts').querySelector('details.hrl-more'); d.open = true; });
    await shot(page, 'custody-more', [{ sel: '[data-custody="transfer"][data-id="c1"]', n: 1 }, { sel: '[data-custody="edit"][data-id="c1"]', n: 2 }, { sel: '[data-custody="history"][data-id="c1"]', n: 3 }, { sel: '[data-custody="lost"][data-id="c1"]', n: 4 }],
      () => center(page, '[data-custody="edit"][data-id="c1"]'));
    await page.click('[data-custody="lost"][data-id="c1"]'); await page.waitForSelector(F('note'));
    await page.fill(F('note'), 'اتسرق من العربية — محضر رقم 1');
    await shot(page, 'custody-lost', [{ sel: '.wp-modal p.wp-wide', n: 1 }, { sel: F('note'), n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }], () => center(page, F('note')));
    await closeModals(page);

    // 6. unreturned custody in the settlement: «إنهاء الخدمة والإعدادات» ← «إنهاء الخدمة» ← «فتح»
    await open(page, 'end', 'offboarding'); await page.waitForSelector('[data-offb="open"][data-id="o1"]');
    await page.click('[data-offb="open"][data-id="o1"]'); await page.waitForSelector('[data-offb="resolve"][data-id="l2"]');
    await shot(page, 'offb-sheet', [{ sel: '[data-offb="resolve"][data-id="l2"]', n: 1 }, { sel: '[data-offb="defaults"]', n: 2 }],
      async () => { await tall(page, 1150); await page.locator('[data-offb="resolve"][data-id="l2"]').evaluate(e => { e.scrollIntoView({ block: 'start', inline: 'center' }); scrollBy(0, -90); }); });
    await tall(page, H);
    await page.click('[data-offb="resolve"][data-id="l2"]'); await page.waitForSelector(F('resolution'));
    await pick(page, F('resolution'), 'deducted'); await page.fill(F('note'), 'لم يُسلِّم اللاب توب');
    await shot(page, 'offb-resolve', [{ sel: F('resolution'), n: 1 }, { sel: F('note'), n: 2 }, { sel: '.wp-modal [type=submit]', n: 3 }], () => center(page, F('note')));
    await closeModals(page);
    if (errors.length) console.log('page errors', errors.slice(0, 8));
  } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exit(1); });
