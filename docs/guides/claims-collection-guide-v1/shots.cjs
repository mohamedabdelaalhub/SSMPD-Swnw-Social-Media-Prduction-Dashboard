// «دليل المطالبات ومتابعة التحصيل» — real screenshots for the financial manager's guide (owner 2026-12-21, requested by the financial manager;
// rule docs/guides/README.md: every guide has the REAL screen with numbered call-outs). The REAL accounting app (the real app header + every
// finance script of index.html in order, same harness as docs/guides/expenses-guide-v2) with a fake server, signed in as the financial manager:
//   * «التأمين» (finance-controls + insurance-contracts) → «فواتير ومطالبات الجهات» (entity-claims.js): invoices, batches, contract terms,
//     prepare a claim, send to review, approve (another person), record submission, attachments, collect from the entity, adjustment requests;
//   * «موافقات التأمين والأعمار» (finance-approval-cases.js);
//   * the reports center (management/render-reports.js): «أعمار الديون على الجهات» (report_ar_aging), «المطالبات الشهرية», «تسويات المطالبات»,
//     «أرصدة المرضى» (file numbers only — the report never shows a patient name).
// Test data only: fake names («مستفيد تجربة 1», «شركة تأمين تجربة 1»), no patient, no live database, no network, no Supabase.
// VIEW=mobile (default: 390 × 844, scale 2) or VIEW=desktop (1440 × 900, scale 1) — writes into .guide-out/claims-collection-src/<view>/ (git-ignored).
// Run from the repo root: node docs/guides/claims-collection-guide-v1/shots.cjs   (ONLY=a,b to retake some; PW_CHROMIUM=/path if needed)
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const VIEW = process.env.VIEW === 'desktop' ? 'desktop' : 'mobile';
const OUT = path.join(ROOT, '.guide-out', 'claims-collection-src', VIEW === 'mobile' ? 'shots' : 'desktop'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const W = VIEW === 'mobile' ? 390 : 1440, H = VIEW === 'mobile' ? 844 : 900, DPR = VIEW === 'mobile' ? 2 : 1;
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
const TODAY = '2026-12-21', FROM = '2026-12-01';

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
const top = page => page.evaluate(() => { scrollTo(0, 0); document.querySelectorAll('.ec-body,.ec-dialog,.fc-modal form,.modal-body').forEach(f => { f.scrollTop = 0; }); });

function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  const fin = js.slice(a, b + 1).filter(f => /\/(finance|inventory)\//.test(f) || /swnw-print\.js$/.test(f));
  return { css, js, fin: fin.includes('assets/js/finance/entity-claims.js') ? fin : fin.concat(['assets/js/finance/entity-claims.js']) };
}

// ── fake data (names say «تجربة»; patients are file numbers / «مستفيد تجربة N» only) ──────────────────────────────────────────────────────
const ENT = [{ id: 'e1', name: 'شركة تأمين تجربة 1' }, { id: 'e2', name: 'جهة تعاقد تجربة 2' }];
const mkInv = (n, ent, name, svc, total, patient, remaining, claimed) => ({
  invoice_id: 'inv' + n, claim_id: 'cl' + n, reference: 'INV-2026-0003' + n, service_date: '2026-12-' + String(2 + n * 2).padStart(2, '0'), remaining, batch_id: claimed ? 'b-open' : null,
  snapshot: { patient_name: name, medical_record_no: 'P-2026-00031' + n, member_reference: 'CARD-0' + n, service_name: svc, service_category: 'عيادات', entity_id: ent, total, patient_total: patient, entity_total: total - patient, reference: 'INV-2026-0003' + n }
});
const INV = [
  mkInv(1, 'e1', 'مستفيد تجربة 1', 'كشف باطنة', 400, 40, 360, false), mkInv(2, 'e1', 'مستفيد تجربة 2', 'أشعة مقطعية على الصدر', 1800, 360, 1440, false),
  mkInv(3, 'e1', 'مستفيد تجربة 3', 'تحاليل دم شاملة', 950, 95, 855, false), mkInv(4, 'e2', 'مستفيد تجربة 4', 'سونار بطن وحوض', 600, 60, 540, false)
];
const S = { me: 'me', status: 'draft', rev: 1, adj: [], collected: 0, attachments: [] };
const LINES = () => INV.slice(0, 3).map(q => ({ ...q.snapshot, invoice_id: q.invoice_id, claim_id: q.claim_id, claimed_amount: q.snapshot.entity_total, current_remaining: Math.max(0, q.snapshot.entity_total - (q.claim_id === 'cl2' ? S.collected : 0)) }));
const batch = (id = 'b-open', status = S.status) => ({ id, entity_id: 'e1', entity_name: ENT[0].name, reference: 'CLM-202612-0412', period_from: FROM, period_to: TODAY, revision: S.rev, status, created_by: S.createdBy || 'me', invoice_count: 3,
  amount: 2655, remaining: 2655 - S.collected, due_date: status === 'submitted' ? '2027-01-20' : null, attachments: S.attachments, note: 'مطالبة ديسمبر 2026 — فواتير الأسبوعين الأولين' });
const FX = {
  me: { id: 'me', name: 'مدير مالي تجربة', role: 'financial_manager' },
  snap: {
    can_create: true, can_review: true, me: 'me', today: TODAY, closed_through: '2026-10-31', registers: [{ id: 'reg-main', name: 'الخزينة الرئيسية', operation_mode: 'both' }],
    shifts: [{ id: 'sh1', register_id: 'reg-main', register_name: 'الخزينة الرئيسية', cashier_id: 'me', status: 'open', opened_at: ago(3), expected: 4200 }],
    active_shifts: [{ id: 'sh1', register_id: 'reg-main', register_name: 'الخزينة الرئيسية', cashier_id: 'me', status: 'open', opened_at: ago(3) }],
    invoices: [
      { id: 'pi1', reference: 'INV-2026-000412', patient_ref: 'P-2026-000311', description: 'أشعة صدر', amount: 1500, collected: 1050, refunded: 0, voided: false, patient_due: 450 },
      { id: 'pi2', reference: 'INV-2026-000418', patient_ref: 'P-2026-000340', description: 'باقة تحاليل', amount: 1200, collected: 0, refunded: 0, voided: false, patient_due: 1200 },
      { id: 'pi3', reference: 'INV-2026-000420', patient_ref: 'P-2026-000327', description: 'كشف باطنة', amount: 400, collected: 400, refunded: 0, voided: false, patient_due: 0 }],
    payments: [
      { id: 'pp1', reference: 'RC-2026-000731', invoice_id: 'pi1', invoice_reference: 'INV-2026-000412', patient_file_ref: 'P-2026-000311', visit_ref: 'V-8841', method: 'cash', amount: 1050, created_at: ago(30) },
      { id: 'pp2', reference: 'RC-2026-000735', invoice_id: 'pi3', invoice_reference: 'INV-2026-000420', patient_file_ref: 'P-2026-000327', visit_ref: 'V-8850', method: 'card', amount: 400, created_at: ago(5) }],
    trial: [], entries: [], audit: [], doctor_contracts: [], suppliers: [], finance_accounts: [], disbursements: [],
    insurance_claims: [
      { id: 'ic1', reference: 'CLM-202611-0388', insurer: ENT[0].name, invoice_reference: 'INV-2026-000288', amount: 5200, due: 3100, allowance: 0, last_classification: null },
      { id: 'ic2', reference: 'CLM-202611-0391', insurer: ENT[1].name, invoice_reference: 'INV-2026-000301', amount: 2400, due: 2400, allowance: 600, last_classification: 'credit_loss' }],
    insurance_actions: [
      { id: 'ia1', claim_reference: 'CLM-202611-0391', kind: 'credit_loss', amount: 600, reference: 'خطاب-77', reason: 'الجهة متأخرة 120 يوم وبتماطل', status: 'pending', review_note: '', created_by: 'x' }]
  }
};
const REP = {
  catalog: { branches: [{ id: 'br1', name: 'فرع حدائق الأهرام' }], reports: [
    { code: 'ar_aging', title: 'أعمار الديون على الجهات', area: 'cash', sensitive: true, allowed: true }, { code: 'claims_monthly', title: 'المطالبات الشهرية', area: 'cash', sensitive: true, allowed: true },
    { code: 'claim_adjustments', title: 'تسويات المطالبات', area: 'cash', sensitive: true, allowed: true }, { code: 'patient_balances', title: 'أرصدة المرضى', area: 'cash', sensitive: false, allowed: true }] },
  aging: { rows: [
    { entity: ENT[0].name, entity_kind: 'insurer', claims: 7, b0_30: 18400, b31_60: 9200, b61_90: 3100, b90_plus: 0, total: 30700, oldest_days: 74 },
    { entity: ENT[1].name, entity_kind: 'discount', claims: 4, b0_30: 2400, b31_60: 0, b61_90: 5200, b90_plus: 7600, total: 15200, oldest_days: 128 }],
    totals: { claims: 11, b0_30: 20800, b31_60: 9200, b61_90: 8300, b90_plus: 7600, total: 45900 } },
  monthly: { rows: [
    { month: '2026-12-01', claims: 6, amount: 41200, paid: 12500, contractual: 800, outstanding: 27900, ready: 2, submitted: 3, correction: 1, settled: 0 },
    { month: '2026-11-01', claims: 9, amount: 58300, paid: 47100, contractual: 1200, outstanding: 10000, ready: 0, submitted: 2, correction: 0, settled: 7 }],
    totals: { claims: 15, amount: 99500, paid: 59600, contractual: 2000, outstanding: 37900, ready: 2, submitted: 5, correction: 1, settled: 7 } },
  adjust: { rows: [
    { day: '2026-12-14', entity: ENT[1].name, kind: 'contractual', amount: 800, claim_amount: 5200, reason: 'خصم اتفاق السداد المبكر', requested_by: 'محاسب تجربة', reviewed_by: 'مدير مالي تجربة', status: 'approved' },
    { day: '2026-12-10', entity: ENT[0].name, kind: 'correction', amount: 0, claim_amount: 3100, reason: 'رقم الموافقة ناقص في فاتورتين', requested_by: 'محاسب تجربة', reviewed_by: null, status: 'pending' }],
    totals: { returned: 1, contractual: 800, loss: 0, collected: 12500, pending: 1 } },
  balances: { rows: [
    { branch: 'فرع حدائق الأهرام', patient_file: 'P-2026-000311', credit_held: 0, receivable: 450, last_movement: '2026-12-02', age_days: 19 },
    { branch: 'فرع حدائق الأهرام', patient_file: 'P-2026-000327', credit_held: 1500, receivable: 0, last_movement: '2026-12-15', age_days: 6 },
    { branch: 'فرع حدائق الأهرام', patient_file: 'P-2026-000340', credit_held: 0, receivable: 1200, last_movement: '2026-10-28', age_days: 54 }],
    totals: { patients: 3, credit_held: 1500, receivable: 1650 } }
};
const APPR = (() => {
  const who = (rl, n, me) => ({ role_label: rl, name: n, me: !!me });
  const base = { workspace_id: 'ws1', patient_id: 'p1', service: 'أشعة صدر', entity_name: ENT[0].name, has_proof: true, cash_amount: 1500, contract_amount: 1000, payer_share: 800, patient_share: 200, contractual_diff: 500, temp_paid: 1500, difference_for_patient: 1300, patient_owes: 0, coverage_percent: 80, credit_remaining: 0, performed_on: '2026-12-10', auth_ref: 'MN-5512' };
  const R = x => ({ ...base, ...x });
  return { me: 'me', summary: { temp_waiting_count: 3, temp_waiting_total: 4500, waiting_confirm: 1, waiting_approval: 2, waiting_transfer: 1, late_rejected: 1 }, rows: [
    R({ id: 'r1', case_no: 'AC-11', file_no: 'P-2026-000311', status: 'recorded', days_passed: 9, days_left: 6, bucket: '8-12', alert_accountant: true, recorded: who('استقبال', 'موظف تجربة 1'), can_confirm: true }),
    R({ id: 'r2', case_no: 'AC-12', file_no: 'P-2026-000312', status: 'confirmed', days_passed: 13, days_left: 2, bucket: '13-15', alert_accountant: true, alert_fm: true, recorded: who('استقبال', 'موظف تجربة 1'), confirmed: who('محاسب', 'محاسب تجربة'), pending_request: { id: 'q2', kind: 'approval_conversion', by: 'محاسب تجربة' } }),
    R({ id: 'r3', case_no: 'AC-13', file_no: 'P-2026-000313', status: 'confirmed', days_passed: 4, days_left: 11, bucket: '0-7', recorded: who('استقبال', 'موظف تجربة 2'), confirmed: who('محاسب', 'محاسب تجربة'), pending_request: { id: 'q3', kind: 'approval_conversion', by: 'محاسب تجربة' } }),
    R({ id: 'r5', case_no: 'AC-15', file_no: 'P-2026-000315', status: 'late_rejected', days_passed: 17, bucket: '15+', deadline_passed: true, late_auth_ref: 'MN-77', recorded: null })] };
})();

async function openApp(browser) {
  const { css, fin } = lists();
  const ctx = VIEW === 'mobile' ? { viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true } : { viewport: { width: W, height: H }, deviceScaleFactor: DPR };
  const page = await browser.newPage({ ...ctx, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); if (process.env.DBG) page.on('console', m => console.log('console:', m.text().slice(0, 300))); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://gcl.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname));
    if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://gcl.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: `window.FX=${JSON.stringify({ ...FX, ENT, INV, REP, APPR, TODAY })};window.S=${JSON.stringify(S)};window.rpcCalls=[];window.__dbgNote=1;
    window.SSMPDAuth={currentAdmin:FX.me};window.SSMPD_CONFIG={centerName:'سونو'};window.SSMPDToast={show(){}};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    const lines=()=>FX.INV.slice(0,3).map(q=>Object.assign({},q.snapshot,{invoice_id:q.invoice_id,claim_id:q.claim_id,claimed_amount:q.snapshot.entity_total,current_remaining:Math.max(0,q.snapshot.entity_total-(q.claim_id==='cl2'?S.collected:0))}));
    const batch=()=>({id:'b-open',entity_id:'e1',entity_name:FX.ENT[0].name,reference:'CLM-202612-0412',period_from:'2026-12-01',period_to:FX.TODAY,revision:S.rev,status:S.status,created_by:S.createdBy||'me',invoice_count:3,amount:2655,remaining:2655-S.collected,due_date:S.status==='submitted'?'2027-01-20':null,attachments:S.attachments,note:'مطالبة ديسمبر 2026 — فواتير الأسبوعين الأولين'});
    const access=()=>({can_create:true,can_view:true,can_review:true,can_terms:true,me:'me'});
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>FX.snap,financeInsuranceMonth:async()=>({}),financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      client:{rpc:async(n,a)=>{a=a||{};rpcCalls.push(n+':'+(a.p_action||a.p_kind||''));const ok=d=>({data:d,error:null});
        if(n==='entity_claims_workspace'){const e=a.p_entity;const inv=FX.INV.filter(x=>!e||x.snapshot.entity_id===e).map(x=>Object.assign({},x,{batch_id:S.hasBatch&&x.claim_id!=='cl4'?'b-open':null}));
          return ok(Object.assign(access(),{entities:FX.ENT,contracts:[{id:'c1',entity_id:'e1',contract_number:'TC-2026-14',terms:{medicine_payer:'plan',supply_payer:'patient',settlement_days:30,required_documents:'صورة الموافقة + كارنيه المريض'}},{id:'c2',entity_id:'e2',contract_number:null,terms:null}],invoices:inv,batches:S.hasBatch?[Object.assign(batch(),{invoice_count:3})]:[]}));}
        if(n==='entity_claim_document')return ok(a.p_kind==='invoice'?Object.assign({},FX.INV[0].snapshot,{access:access()}):Object.assign(batch(),{lines:lines(),remaining:2655-S.collected,adjustments:S.adj,access:access()}));
        if(n==='entity_claim_batch_command'){if(a.p_action==='create'){S.hasBatch=true;S.status='draft';return ok('b-open');}const m={submit_review:'review',approve:'approved',sent:'submitted',return:'returned',cancel:'cancelled'};S.status=m[a.p_action]||S.status;S.rev++;return ok('b-open');}
        if(n==='entity_claim_collect'){S.collected+=a.p_amount;return ok({});}
        if(n==='entity_claim_adjust'){return ok({});}
        if(n==='entity_claim_name_mode')return ok({mode:'both'});
        if(n==='insurance_open_shifts')return ok([{id:'sh1',name:'الخزينة الرئيسية'}]);
        if(n==='clinic_finance_approval_cases')return ok({rows:FX.APPR.rows,me:'me',summary:FX.APPR.summary});
        if(n==='report_catalog')return ok(FX.REP.catalog);
        if(n==='report_ar_aging')return ok(FX.REP.aging);if(n==='report_claims_monthly')return ok(FX.REP.monthly);
        if(n==='report_claim_adjustments')return ok(FX.REP.adjust);if(n==='report_patient_balances')return ok(FX.REP.balances);
        if(n==='report_target_can_propose')return ok(false);
        return ok({});},
        from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;},
        auth:{getUser:async()=>({data:{user:{id:'uid-1'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  for (const f of ['latin-digits', 'money-format', 'roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(() => { const b = document.getElementById('brand-section-name'); if (b) b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">الحسابات</span>'; });
  for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  for (const f of fin) { try { await page.addScriptTag({ path: path.join(ROOT, f) }); } catch (e) { errors.push(f + ': ' + e.message); } }
  await page.addScriptTag({ path: path.join(ROOT, 'assets/js/management/render-reports.js') });
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); SSMPDRenderAccounting.render(v); });
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  return { page, errors };
}
const setS = (page, patch) => page.evaluate(p => Object.assign(window.S, p), patch);
async function go(page, id) {
  await page.evaluate(() => document.querySelectorAll('.fc-modal,.ec-overlay,.modal-backdrop').forEach(x => x.remove()));
  if (VIEW === 'mobile') { await page.click('[data-acs-open]'); await page.waitForTimeout(450); }
  await page.click('[data-acs-go="' + id + '"]'); await page.waitForTimeout(900);
  await top(page);
}
const EC = '.ec-dialog';

(async () => {
  const browser = await chromium.launch(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {});
  try {
    const { page, errors } = await openApp(browser);
    // 1) where it is: the side menu
    if (VIEW === 'mobile') await page.click('[data-acs-open]');
    await page.waitForTimeout(500);
    await shot(page, 'menu-cash', [{ sel: '.acs-rail [data-acs-go="invoices"]', n: 1 }, { sel: '.acs-rail [data-acs-go="payments"]', n: 2 }], async () => { await page.evaluate(() => { const r = document.querySelector('.acs-rail'); if (r) r.scrollTop = 0; }); await center(page, '.acs-rail [data-acs-go="payments"]'); });
    await shot(page, 'menu', [{ sel: '.acs-rail [data-acs-go="insurance"]', n: 1 }, { sel: '.acs-rail [data-acs-go="approval-cases"]', n: 2 }], async () => { await center(page, '.acs-rail [data-acs-go="insurance"]'); });
    if (VIEW === 'mobile') { await page.keyboard.press('Escape'); await page.evaluate(() => { const c = document.querySelector('[data-acs-close]'); if (c && c.getClientRects().length) c.click(); }); }
    // 2) «التأمين»
    await go(page, "insurance"); if (process.env.DBG) { console.log((await page.evaluate(() => document.querySelector("#view-container,main").innerText)).slice(0,800)); console.log(await page.evaluate(()=>[...document.querySelectorAll("[data-fin-action]")].map(x=>x.dataset.finAction).join(","))); }
    await shot(page, 'insurance', [{ sel: '[data-fin-action="entity-claims"]', n: 1 }, { sel: '[data-fin-action="insurance-claim"]', n: 2 }, { sel: '[data-fin-action="insurance-action"]', n: 3 }]);
    if (process.env.DBG2) console.log(await page.evaluate(() => [...document.querySelectorAll('table,.fc-table,.fc-rq,[class*=card]')].slice(0,12).map(e => e.tagName + '.' + e.className + ' vis=' + e.getClientRects().length).join('\n'))); await shot(page, 'insurance-table', [{ sel: '.ac-card, .fc-table tbody tr', n: 1, nth: 0 }, { sel: '.ac-card, .fc-table tbody tr', n: 2, nth: 2 }], async () => { await center(page, '.ac-card, .fc-table tbody tr'); });
    // 3) the claims screen
    await top(page); await page.click('[data-fin-action="entity-claims"]'); await page.waitForSelector('[data-ec="bill"]');
    await shot(page, 'claims-home', [{ sel: EC + ' [name=entity]', n: 1 }, { sel: EC + ' [name=from]', n: 2 }, { sel: EC + ' [data-tab="invoices"]', n: 3 }, { sel: EC + ' [data-tab="batches"]', n: 4 }, { sel: EC + ' [data-tab="terms"]', n: 5 }, { sel: EC + ' .ec-head button', n: 6 }], async () => { await top(page); });
    await shot(page, 'claims-invoices', [{ sel: EC + ' [data-ec="bill"]', n: 1 }, { sel: EC + ' [data-ec="prepare"]', n: 2 }, { sel: EC + ' [data-ec="export-period"]', n: 3 }, { sel: EC + ' [data-choose]', n: 4, nth: 0 }, { sel: EC + ' [data-ec="collect"]', n: 5, nth: 0 }], async () => { await center(page, EC + ' [data-ec="bill"]'); });
    // contract terms
    await page.click(EC + ' [data-tab="terms"]'); await page.waitForTimeout(400);
    await shot(page, 'claims-terms', [{ sel: EC + ' [data-ec="terms"]', n: 1, nth: 0 }], async () => { await center(page, EC + ' [data-ec="terms"]'); });
    await page.click(EC + ' [data-ec="terms"]'); await page.waitForTimeout(400);
    await shot(page, 'claims-terms-edit', [{ sel: EC + ' [name=medicine_payer]', n: 1 }, { sel: EC + ' [name=supply_payer]', n: 2 }, { sel: EC + ' [name=settlement_days]', n: 3 }, { sel: EC + ' form [type=submit]', n: 4 }], async () => { await top(page); });
    await page.click(EC + ' [data-ec="back"]'); await page.waitForTimeout(300);
    // 4) choose invoices of one entity, prepare
    await page.click(EC + ' [data-tab="invoices"]'); await page.waitForTimeout(300);
    await page.locator(EC + ' [name=entity]').selectOption('e1'); await page.click(EC + ' [data-filters] button[type=submit]'); await page.waitForSelector(EC + ' [data-choose]');
    for (const c of await page.locator(EC + ' [data-choose]:not([disabled])').all()) await c.check();
    await shot(page, 'claims-choose', [{ sel: EC + ' [name=entity]', n: 1 }, { sel: EC + ' [data-choose]', n: 2, nth: 0 }, { sel: EC + ' [data-ec="prepare"]', n: 3 }], async () => { await center(page, EC + ' [data-ec="prepare"]'); });
    await page.click(EC + ' [data-ec="prepare"]'); await page.waitForSelector(EC + ' [data-prepare]');
    await shot(page, 'claims-prepare', [{ sel: EC + ' [name=reference]', n: 1 }, { sel: EC + ' [name=note]', n: 2 }, { sel: EC + ' [data-prepare] [type=submit]', n: 3 }], async () => { await top(page); });
    await page.fill(EC + ' [name=note]', 'مطالبة ديسمبر 2026 — فواتير الأسبوعين الأولين'); await page.fill(EC + ' [name=reference]', 'CLM-202612-0412');
    await page.click(EC + ' [data-prepare] [type=submit]'); await page.waitForSelector(EC + ' [data-ec="submit_review"]');
    // 5) the draft claim
    await shot(page, 'batch-draft', [{ sel: EC + ' [data-ec="submit_review"]', n: 1 }, { sel: EC + ' [data-ec="attachments"]', n: 2 }, { sel: EC + ' [data-ec="cancel"]', n: 3 }, { sel: EC + ' [data-ec="preview"]', n: 4 }], async () => { await top(page); });
    await shot(page, 'batch-lines', [{ sel: EC + ' [data-ec="collect"]', n: 1, nth: 0 }, { sel: EC + ' [data-ec="adjust"]', n: 2, nth: 0 }, { sel: EC + ' [data-ec="invoice"]', n: 3, nth: 0 }], async () => { await center(page, EC + ' [data-ec="collect"]'); });
    // attachments
    await page.click(EC + ' [data-ec="attachments"]'); await page.waitForSelector(EC + ' [name=name]');
    await page.fill(EC + ' [name=name]', 'صورة موافقة الجهة'); await page.fill(EC + ' [name=url]', 'https://drive.google.com/file/d/تجربة');
    await shot(page, 'batch-attach', [{ sel: EC + ' [name=name]', n: 1 }, { sel: EC + ' [name=url]', n: 2 }, { sel: EC + ' [data-ec="add"]', n: 3 }, { sel: EC + ' [type=file]', n: 4 }], async () => { await top(page); });
    await page.click(EC + ' [data-ec="back"]'); await page.waitForSelector(EC + ' [data-ec="submit_review"]');
    // send to review
    await page.click(EC + ' [data-ec="submit_review"]'); await page.waitForSelector(EC + ' form [name=note]');
    await page.fill(EC + ' [name=note]', 'المستندات كاملة'); await page.check(EC + ' form input[type=checkbox]');
    await shot(page, 'batch-action', [{ sel: EC + ' [name=note]', n: 1 }, { sel: EC + ' form input[type=checkbox]', n: 2 }, { sel: EC + ' form [type=submit]', n: 3 }], async () => { await top(page); });
    await page.click(EC + ' form [type=submit]'); await page.waitForSelector(EC + ' h3');
    // second person approves (the creator is somebody else)
    await setS(page, { status: 'review', createdBy: 'other' });
    await page.click(EC + ' [data-ec="back"]').catch(() => {}); await page.evaluate(() => { document.querySelectorAll('.ec-overlay').forEach(x => x.remove()); });
    await page.evaluate(() => SSMPDEntityClaims.open()); await page.waitForSelector(EC + ' [data-tab="batches"]'); await page.click(EC + ' [data-tab="batches"]'); await page.waitForTimeout(300);
    await shot(page, 'batches-list', [{ sel: EC + ' [data-ec="batch"]', n: 1 }], async () => { await center(page, EC + ' table'); });
    await page.click(EC + ' [data-ec="batch"]'); await page.waitForSelector(EC + ' [data-ec="approve"]');
    await shot(page, 'batch-review', [{ sel: EC + ' [data-ec="approve"]', n: 1 }, { sel: EC + ' [data-ec="return"]', n: 2 }], async () => { await top(page); });
    await page.click(EC + ' [data-ec="approve"]'); await page.waitForSelector(EC + ' form [name=note]'); await page.fill(EC + ' [name=note]', 'راجعت الفواتير والموافقات'); await page.check(EC + ' form input[type=checkbox]'); await page.click(EC + ' form [type=submit]');
    await page.waitForSelector(EC + ' [data-ec="sent"]');
    await shot(page, 'batch-approved', [{ sel: EC + ' [data-ec="sent"]', n: 1 }], async () => { await top(page); });
    await page.click(EC + ' [data-ec="sent"]'); await page.waitForSelector(EC + ' form [name=note]'); await page.fill(EC + ' [name=note]', 'تسليم باليد — إيصال استلام 5521'); await page.check(EC + ' form input[type=checkbox]');
    await shot(page, 'batch-sent-form', [{ sel: EC + ' [name=note]', n: 1 }, { sel: EC + ' form [type=submit]', n: 2 }], async () => { await top(page); });
    await page.click(EC + ' form [type=submit]'); await page.waitForSelector(EC + ' h3');
    await shot(page, 'batch-submitted', [{ sel: EC + ' h3', n: 1 }], async () => { await top(page); });
    // 6) collect from the entity
    await page.locator(EC + ' [data-ec="collect"]').nth(1).click(); await page.waitForSelector(EC + ' [name=amount]');
    await page.fill(EC + ' [name=amount]', '700'); await page.locator(EC + ' [name=method]').selectOption('bank'); await page.fill(EC + ' [name=reference]', 'TRX-998877');
    await shot(page, 'collect-form', [{ sel: EC + ' [name=amount]', n: 1 }, { sel: EC + ' [name=method]', n: 2 }, { sel: EC + ' [name=shift]', n: 3 }, { sel: EC + ' [name=reference]', n: 4 }, { sel: EC + ' form [type=submit]', n: 5 }], async () => { await top(page); });
    await page.click(EC + ' form [type=submit]'); await page.waitForSelector(EC + ' h3'); await page.waitForTimeout(400);
    await shot(page, 'collect-done', [{ sel: EC + ' .ec-metric', n: 1, nth: 2 }], async () => { await top(page); });
    // 7) adjustment request
    await page.locator(EC + ' [data-ec="adjust"]').nth(2).click(); await page.waitForSelector(EC + ' [name=kind]');
    await shot(page, 'adjust-form', [{ sel: EC + ' [name=kind]', n: 1 }, { sel: EC + ' [name=amount]', n: 2 }, { sel: EC + ' [name=reason]', n: 3 }], async () => { await top(page); });
    await page.evaluate(() => { document.querySelectorAll('.ec-overlay').forEach(x => x.remove()); });
    await page.evaluate(() => { S.adj = [{ id: 'ad1', kind: 'contractual', amount: 180, reason: 'خصم اتفاق السداد المبكر', status: 'pending', review_note: '', created_by: 'other' }, { id: 'ad2', kind: 'correction', amount: 0, reason: 'رقم الموافقة ناقص', status: 'approved', review_note: 'تم', created_by: 'other' }]; });
    await page.evaluate(() => SSMPDEntityClaims.open()); await page.waitForSelector(EC + ' [data-tab="batches"]'); await page.click(EC + ' [data-tab="batches"]'); await page.click(EC + ' [data-ec="batch"]'); await page.waitForSelector(EC + ' [data-ec="review-adjust"]');
    await shot(page, 'adjust-list', [{ sel: EC + ' [data-ec="review-adjust"]', n: 1 }], async () => { await center(page, EC + ' [data-ec="review-adjust"]'); });
    await page.click(EC + ' [data-ec="review-adjust"]'); await page.waitForTimeout(400);
    await shot(page, 'adjust-review', [{ sel: EC + ' form select, ' + EC + ' form [name]', n: 1, nth: 0 }, { sel: EC + ' form [type=submit]', n: 2 }], async () => { await top(page); });
    await page.evaluate(() => document.querySelectorAll('.ec-overlay').forEach(x => x.remove()));
    // 7b) patients: invoices and what is still owed, then record a receipt
    await go(page, 'invoices');
    await shot(page, 'patient-invoices', [{ sel: '.ac-card, .fc-table tbody tr', n: 1, nth: 0 }, { sel: '.ac-card, .fc-table tbody tr', n: 2, nth: 1 }], async () => { await center(page, '.ac-card, .fc-table tbody tr'); });
    await go(page, 'payments');
    await shot(page, 'patient-payments', [{ sel: '.ac-card, .fc-table tbody tr', n: 1, nth: 0 }], async () => { await page.locator('.ac-card, .fc-table tbody tr').first().evaluate(e => e.scrollIntoView({ block: 'center' })); });
    await page.click('[data-fin-action="collect"]'); await page.waitForSelector('.fc-modal form');
    await page.locator('.fc-modal select[name=invoice]').selectOption('pi1'); await page.waitForTimeout(300);
    await shot(page, 'patient-collect', [{ sel: '.fc-modal [name=invoice]', n: 1 }, { sel: '.fc-modal [name=patient_file]', n: 2 }, { sel: '.fc-modal [name=amount]', n: 3 }, { sel: '.fc-modal [type=submit]', n: 4 }], async () => { await top(page); });
    await page.evaluate(() => document.querySelectorAll('.fc-modal').forEach(x => x.remove()));
    // 8) approvals queue (ageing of insurance approvals)
    await go(page, 'approval-cases'); await page.waitForSelector('[data-fac]');
    await shot(page, 'approval-cases', [{ sel: '[data-fac] .fac-hero', n: 1 }, { sel: '[data-fac-q]', n: 2 }, { sel: '[data-fac-chip="13-15"]', n: 3 }], async () => { await top(page); });
    await shot(page, 'approval-rows', [{ sel: '[data-fac-row="r1"]', n: 1 }, { sel: '[data-fac-row="r2"]', n: 2 }, { sel: '[data-fac-row="r5"]', n: 3 }], async () => { await center(page, '[data-fac-row="r1"]'); });
    // 9) reports center
    await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); window.__rc = v; v.innerHTML = ''; SSMPDRenderReports.render(v); });
    await page.waitForSelector('.rc-card, [data-code]', { timeout: 8000 }); await page.waitForTimeout(500);
    await shot(page, 'reports-home', [{ sel: '.rc-card[data-code="ar_aging"], [data-code="ar_aging"]', n: 1 }, { sel: '[data-code="claims_monthly"]', n: 2 }, { sel: '[data-code="claim_adjustments"]', n: 3 }, { sel: '[data-code="patient_balances"]', n: 4 }], async () => { await top(page); });
    for (const [code, nm] of [['ar_aging', 'report-aging'], ['claims_monthly', 'report-monthly'], ['claim_adjustments', 'report-adjust'], ['patient_balances', 'report-balances']]) {
      await page.evaluate(() => { const v = window.__rc; v.innerHTML = ''; SSMPDRenderReports.render(v); }); await page.waitForSelector('[data-code="' + code + '"]'); await page.waitForTimeout(300);
      await page.click('[data-code="' + code + '"]'); await page.waitForSelector('.rc-printable, .rc-tw, .rc-tile', { timeout: 8000 }); await page.waitForTimeout(500);
      await shot(page, nm, code === 'ar_aging' ? [{ sel: '.rc-tile', n: 1, nth: 0 }, { sel: '.rc-tile', n: 2, nth: 3 }] : [{ sel: '.rc-tile', n: 1, nth: 0 }], async () => { await top(page); });
      if (code === 'ar_aging') await shot(page, 'report-aging-table', [{ sel: '.rc-tw th', n: 3, nth: 3 }, { sel: '.rc-tw th', n: 4, nth: 6 }], async () => { await page.evaluate(() => document.querySelectorAll('.rc-tw').forEach(t => { t.scrollLeft = 0; })); await center(page, '.rc-tw'); });
    }
    if (errors.length) console.log('page errors', errors.slice(0, 6));
  } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED:\n' + failed.join('\n')); process.exitCode = 1; }
})();
