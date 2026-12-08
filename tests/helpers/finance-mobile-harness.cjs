// Shared harness for the accounting shell on phones (owner 2026-12-08 «وليه الشاشة بتبوظ كدة»):
// the real header (app.js renderShell) + every stylesheet of index.html in order + the finance scripts of index.html in order,
// with a fake server (no database). open(browser,{width,role,section}) → page on «الحسابات» with that section open.
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '../..');
function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  const fin = js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory)\//.test(f));
  return { css, fin };
}
const day = (n) => new Date(Date.UTC(2026, 11, 8, 9, 0) - n * 864e5).toISOString();
// a realistic page: long Arabic names, notes and money so the old layout breaks the way the owner saw it
function fixture(role) {
  const fm = role === 'financial_manager', sa = role === 'super_admin';
  const people = ['منار موسى عبد الحميد', 'محمود عبد الرحمن السيد', 'دعاء إبراهيم', 'أحمد سمير الشربيني'];
  return {
    drawer: {
      status: { shift_id: null, cash: 0, can_request: false, can_first: sa, can_final: fm, can_supplier: fm, employees: [], suppliers: [], mine: [],
        inbox: [
          { id: 'q1', kind: 'advance', subject_name: people[0], amount: 1500, reason: 'سلفة لظروف عائلية — تتخصم من مرتب الشهر الجاي', status: sa ? 'pending' : 'first_ok', step: sa ? 'first' : 'final', by: 'استقبال — دعاء', at: day(0), employee_advance: 500, first_by: 'د. دينا' },
          { id: 'q2', kind: 'supplier', supplier: 'صيدلية العزبي — فرع حدائق الأهرام', amount: 2380.5, reason: 'فاتورة مستلزمات تمريض وقطن وشاش', status: 'pending', step: 'supplier', by: 'استقبال — منار', at: day(1), supplier_balance: 12500, evidence: 'x/inv.jpg' }] },
      list: { items: [
        { id: 'q1', kind: 'advance', subject_name: people[0], amount: 1500, reason: 'سلفة', status: 'pending', by: 'استقبال — دعاء', at: day(0) },
        { id: 'q3', kind: 'incentive', subject_name: people[1], amount: 300, reason: 'حافز', status: 'paid', by: 'استقبال — منار', at: day(3) },
        { id: 'q4', kind: 'advance', subject_name: people[2], amount: 1200, reason: 'سلفة', status: 'approved', approved_amount: 1500, by: 'استقبال — دعاء', at: day(4), note: 'اتصرف أقل من المعتمد' },
        { id: 'q5', kind: 'supplier', supplier: 'شركة المتحدة للأدوية والمستلزمات الطبية', amount: 9800, reason: 'فاتورة', status: 'rejected', note: 'الفاتورة مش واضحة', by: 'استقبال — منار', at: day(5) }] }
    },
    debt: {
      list: { can_review: true,
        inbox: [{ id: 'e1', kind: 'service', person_name: people[1], relation: 'child', visit_no: 'V-2026-00418', amount: 850, months: 3, installment: 283.33, first_month: '2027-01-01', by: 'استقبال — دعاء', reason: 'كشف ابن الموظف — يتخصم من المرتب', status: 'pending', at: day(0) }],
        items: [
          { id: 'e1', kind: 'service', person_name: people[1], relation: 'child', visit_no: 'V-2026-00418', amount: 850, months: 3, installment: 283.33, first_month: '2027-01-01', by: 'استقبال — دعاء', reason: 'كشف ابن الموظف', status: 'pending', at: day(0) },
          { id: 'e2', kind: 'convert', person_name: people[3], relation: 'self', visit_no: 'V-2026-00377', amount: 1250, months: 1, installment: 1250, first_month: '2026-12-01', by: 'استقبال — منار', reason: 'اتسجل كاش بالغلط — هيتخصم من المرتب', status: 'approved', at: day(6) }],
        balances: [
          { person_id: 'p1', name: people[1], total: 850, recovered: 0, this_month: 283.33, last_month: '2027-03-01' },
          { person_id: 'p2', name: people[3], total: 12500, recovered: 4166.67, this_month: 2083.33, last_month: '2027-04-01' }] },
      change: { can_request: true, can_review: true,
        inbox: [{ id: 'c1', kind: 'postpone', person_name: people[3], visit_no: 'V-2026-00377', before: [{ month: '2027-01-01', amount: 2083.33 }, { month: '2027-02-01', amount: 2083.33 }], after: [{ month: '2027-02-01', amount: 2083.33 }, { month: '2027-03-01', amount: 2083.33 }], by: 'المدير المالي', reason: 'ظروف عائلية — بطلب الموظف', status: 'pending' }],
        items: [] }
    }
  };
}
async function open(browser, opts) {
  const { width, role, section } = opts, { css, fin } = lists(), fx = fixture(role);
  const page = await browser.newPage({ viewport: { width, height: opts.height || 860 }, deviceScaleFactor: opts.scale || 1, isMobile: !!opts.mobile, hasTouch: !!opts.mobile }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://fmd.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(opts.root || ROOT, decodeURIComponent(u.pathname));
    if (fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://fmd.test/');
  if (opts.before) await page.evaluate(opts.before);
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: `window.FX=${JSON.stringify(fx)};window.rpcCalls=[];
    window.SSMPDAuth={currentAdmin:{id:'me',name:'محمد عبدالعال',role:${JSON.stringify(role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
    window.SSMPDToast={show(){}};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    window.SSMPDRoles=window.SSMPDRoles||null;
    const snap={can_create:true,can_review:true,me:'me',closed_through:'2026-10-31',registers:[],shifts:[],invoices:[],payments:[],trial:[],entries:[],audit:[],disbursements:[],suppliers:[{id:'s1',name:'شركة المتحدة للأدوية والمستلزمات الطبية',balance:12500,phone:'01000000000'}],doctor_contracts:[],
      employment_contracts:[{id:'ec1',subject:'EMP-7',amount:6000,status:'approved',payload:{employee_name:'منار موسى عبد الحميد'}}],
      requests:[{id:'r1',kind:'expense',status:'pending',amount:2380.5,payee:'صيدلية العزبي — فرع حدائق الأهرام',reason:'فاتورة مستلزمات تمريض وقطن وشاش',reference:'EXP-2026-00091',created_by:'x',created_at:'2026-12-07T09:00:00Z'},{id:'r2',kind:'expense',status:'approved',amount:950,payee:'كهرباء',reason:'فاتورة كهرباء شهر نوفمبر',reference:'EXP-2026-00088',created_by:'me',created_at:'2026-12-03T09:00:00Z'}],
      employee_balances:[{subject:'EMP-7',name:'منار موسى عبد الحميد',due:4500,advance:1500,pending:1},{subject:'EMP-9',name:'محمود عبد الرحمن السيد',due:6250.75,advance:0,pending:0}],
      business_requests:[{id:'b1',kind:'payroll',status:'pending',subject:'EMP-7',amount:4500,reference:'PAY-2026-00012',payload:{note:'مرتب شهر نوفمبر 2026',employee_name:'منار موسى عبد الحميد'},created_by:'x',created_at:'2026-12-06T09:00:00Z'},{id:'b2',kind:'advance',status:'approved',subject:'EMP-9',amount:1500,reference:'ADV-2026-00031',payload:{note:'سلفة'},created_by:'x',created_at:'2026-12-01T09:00:00Z'}]};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>snap,listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      client:{rpc:async(n,a)=>{rpcCalls.push(n+':'+(a&&a.p_action||''));const act=a&&a.p_action;
        if(n==='clinic_finance_drawer_request')return {data:act==='status'?FX.drawer.status:act==='list'?FX.drawer.list:{}};
        if(n==='clinic_finance_employee_debt')return {data:act==='list'?FX.debt.list:{}};
        if(n==='clinic_finance_employee_debt_change')return {data:act==='list'?FX.debt.change:{}};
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
  for (const f of fin) { try { await page.addScriptTag({ path: path.join(opts.root || ROOT, f) }); } catch (e) { errors.push(f + ': ' + e.message); } }
  await page.evaluate(() => { const v = document.getElementById('view-container') || document.querySelector('main'); SSMPDRenderAccounting.render(v); });
  await page.waitForSelector('.acs [data-acs-go]',{state:'attached'});
  if (section) await go(page, section);
  return { page, errors };
}
async function go(page, id) {
  const mobile = await page.evaluate(() => innerWidth <= 860);
  if (mobile) { await page.click('[data-acs-open]'); await page.waitForTimeout(450); }
  await page.click('[data-acs-go="' + id + '"]');
  await page.waitForTimeout(700);
}
module.exports = { open, go, lists, ROOT };
