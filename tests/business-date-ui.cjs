// ci:fast
// «قيود بتاريخ مختلف» (20261214240000 → public.clinic_finance_business_date 'list') in the REAL accounting screen (every stylesheet, the
// finance scripts of index.html in order, the real app header) on a fake server, phone width 390 + desktop, Latin digits:
//  * super admin and financial manager: «الحسابات» ← «القيود وميزان المراجعة» shows the box; «قيود بتاريخ مختلف (N)» opens the window
//    with the money table (work day / used day / reason «حالة بعد التسوية — يوم X» / doctor / branch / amount in Latin digits) and the
//    current locked-day setting; ✕, «قفل» and Esc close it (rule 10); the RPC called is exactly ('clinic_finance_business_date', 'list');
//  * an empty list says so; an accountant (the server refuses) sees no box at all; no other tab gets the box.
// Fake data only, no patient, no live database.
const path = require('path'), fs = require('fs'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const BR = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name_ar: 'زمزم' }, { id: GR, name_ar: 'إدارة المجموعة' }];
const ago = h => new Date(Date.now() - h * 3600e3).toISOString();
function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  assert(js.includes('assets/js/finance/finance-business-date.js'), 'finance-business-date.js is loaded by index.html');
  return { css, fin: js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory)\//.test(f) || /branch-selector\.js$/.test(f)).concat(['assets/js/reception/peer-handover.js']) };
}
function snapshot(me, o) {
  const registers = [{ id: 'reg-main', name: 'الخزينة الرئيسية', treasury_kind: 'main', account_code: '1111' }, { id: 'reg-rx1', name: 'خزنة الاستقبال 1', treasury_kind: 'collection', account_code: '1112', assigned_to: 'rx1' }];
  const own = { id: 'sh-rx1', register_id: 'reg-rx1', register_name: 'خزنة الاستقبال 1', cashier_id: 'rx1', status: 'open', opened_at: ago(5) };
  if (o.blindOff) Object.assign(own, { expected: 8500, opening_book: 0, blind_off: true });
  const shifts = o.noShift ? [] : [own];
  return { me: me.id, can_create: true, can_review: !!me.review, registers, treasury_main: { id: 'reg-main', name: 'مدير مالي تجربة' }, shifts, active_shifts: shifts.map(s => Object.assign({}, s, { expected: undefined, blind_off: undefined })),
    treasury_transfers: [], cash_cases: [], invoices: [], payments: [], requests: [], trial: [], entries: [], audit: [], disbursements: [], doctor_contracts: [], suppliers: [], employment_contracts: [], employee_balances: [], business_requests: [],
    finance_accounts: o.accounts === false ? [] : [{ code: '1111', name: 'الخزينة الرئيسية', kind: 'asset', is_system: true }, { code: '1112', name: 'خزنة الاستقبال 1', kind: 'asset' }, { code: '1180', name: 'الحساب الجاري بين الفروع', kind: 'asset', is_system: true },
      { code: '4110', name: 'إيراد الخدمات', kind: 'income' }, { code: '5216', name: 'تحاليل خارجية', kind: 'expense' }, { code: '5299', name: 'حساب موقوف', kind: 'expense', active: false }],
    advance_data: { can_create: true, can_review: !!me.review, shifts, registers: registers.filter(r => r.assigned_to === me.id), advances: [], bookings: [], refunds: [], messages: [] } };
}
async function open(browser, me, o) {
  o = o || {};
  const { css, fin } = lists(), snap = snapshot(me, o);
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://bd.test/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://bd.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  const ctx = { branches: o.branches || BR, active_branch_id: null, can_switch: (o.branches || BR).length > 1, sees_all: (o.branches || BR).length > 1, can_report: true, company: {} };
  await page.addScriptTag({ content: `window.SNAP=${JSON.stringify(snap)};window.CTX=${JSON.stringify(ctx)};window.BD=${JSON.stringify(o.bd)};window.calls=[];
    window.SSMPDAuth={currentAdmin:${JSON.stringify({ id: me.id, name: me.name, role: me.role })}};window.SSMPD_CONFIG={};window.SSMPDToast={show(){}};window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    const ans=d=>Promise.resolve({data:d,error:null}),clone=x=>JSON.parse(JSON.stringify(x));
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>clone(SNAP),bookingSnapshot:async()=>clone(SNAP),financeInsuranceMonth:async()=>({}),financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      financeTreasuryCommand:async(a,p)=>{calls.push(['treasury',a,p]);return {};},bookingShift:async(a,p)=>{calls.push(['booking',a,p]);return {};},
      client:{rpc:async(n,a)=>{calls.push([n,a&&a.p_action,a&&a.p_payload]);
        if(n==='branches_context')return ans(clone(CTX));
        if(n==='clinic_finance_business_date'){if(!BD.allowed)return {data:null,error:{message:'قايمة «قيود بتاريخ مختلف» للمالك والمدير المالي بس'}};return ans(clone(BD.data));}
        return ans(null);},
        from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;},
        auth:{getUser:async()=>({data:{user:{id:'u'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
  for (const f of ['latin-digits', 'roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app }); await page.evaluate(() => __header.shell());
  for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  for (const f of fin) await page.addScriptTag({ path: path.join(ROOT, f) });
  page.errors = errors; return page;
}
async function ledger(page, go) {
  await page.evaluate(() => SSMPDRenderAccounting.render(document.getElementById('view-container') || document.querySelector('main')));
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  if (!(await page.locator('.acs-rail [data-acs-go="' + go + '"]').isVisible().catch(() => false))) await page.click('[data-acs-open]');
  await page.click('.acs-rail [data-acs-go="' + go + '"]'); await page.waitForTimeout(900);
}
const ROWS = [
  { id: 1, at: new Date().toISOString(), entry_id: 'e1', ledger: 'reception', source: 'doctor_fee', description: 'استحقاق طبيب لخدمة منفذة', wanted_day: '2026-12-10', used_day: '2026-12-14', reason: 'after_settlement', label: 'حالة بعد التسوية — يوم 2026-12-10', doctor: 'د. تجربة', branch: 'الفرع الرئيسي', amount: 1250.5 },
  { id: 2, at: new Date().toISOString(), entry_id: 'e2', ledger: 'finance', source: 'manual', description: 'قيد تجربة', wanted_day: '2026-12-01', used_day: '2026-12-14', reason: 'locked', label: 'اليوم مقفول في الحسابات — اتسجّل على النهارده', doctor: null, branch: 'زمزم', amount: 300 }];
const DATA = rows => ({ today: '2026-12-14', from: '2026-11-14', to: '2026-12-14', settings: { locked_day_mode: 'post_today', max_back_days: 7, can_set: false }, rows });
(async () => {
  const browser = await chromium.launch();
  try {
    for (const [who, width] of [[{ id: 'sa1', name: 'مالك تجربة', role: 'super_admin', review: true }, 390], [{ id: 'fm1', name: 'مدير مالي تجربة', role: 'financial_manager', review: true }, 1280]]) {
      const page = await open(browser, who, { bd: { allowed: true, data: DATA(ROWS) } });
      if (width !== 390) await page.setViewportSize({ width, height: 900 });
      await ledger(page, 'ledger');
      await page.waitForSelector('[data-bd-slot]:not([hidden]) [data-bd-open]');
      assert.equal((await page.textContent('[data-bd-open]')).trim(), 'قيود بتاريخ مختلف (2)');
      await page.click('[data-bd-open]'); await page.waitForSelector('[data-bd-modal] [data-bd-table]');
      const cells = await page.$$eval('[data-bd-row]', rs => rs.map(r => [...r.children].map(c => c.textContent.trim())));
      assert.equal(cells.length, 2);
      assert.equal(cells[0][2], '2026-12-10'); assert.equal(cells[0][3], '2026-12-14'); assert.equal(cells[0][4], 'حالة بعد التسوية — يوم 2026-12-10');
      assert.equal(cells[0][5], 'د. تجربة'); assert(/^1,250\.50?$/.test(cells[0][7]), cells[0][7]); assert(!/[٠-٩]/.test(cells.flat().join(' ')), 'Latin digits');
      assert(/بيتسجّل على النهارده/.test(await page.textContent('[data-bd-mode]')));
      const calls = await page.evaluate(() => calls.filter(c => c[0] === 'clinic_finance_business_date'));
      assert(calls.length >= 2 && calls.every(c => c[1] === 'list'), JSON.stringify(calls));
      const sw = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1); assert(sw, 'no page side-scroll');
      await page.click('[data-bd-modal] [data-bd-x]'); assert.equal(await page.$('[data-bd-modal]'), null, '✕ closes');
      await page.click('[data-bd-open]'); await page.waitForSelector('[data-bd-modal]'); await page.click('[data-bd-modal] [data-bd-close]'); assert.equal(await page.$('[data-bd-modal]'), null, '«قفل» closes');
      await page.click('[data-bd-open]'); await page.waitForSelector('[data-bd-modal]'); await page.keyboard.press('Escape'); assert.equal(await page.$('[data-bd-modal]'), null, 'Esc closes');
      assert.deepEqual(page.errors, []);
      await page.context().close();
    }
    // empty list
    let page = await open(browser, { id: 'fm1', name: 'مدير مالي تجربة', role: 'financial_manager', review: true }, { bd: { allowed: true, data: DATA([]) } });
    await ledger(page, 'ledger'); await page.waitForSelector('[data-bd-open]');
    assert.equal((await page.textContent('[data-bd-open]')).trim(), 'قيود بتاريخ مختلف (0)');
    await page.click('[data-bd-open]'); await page.waitForSelector('[data-bd-modal] .fc-empty');
    await page.click('[data-bd-modal] [data-bd-x]'); assert.equal(await page.$('[data-bd-modal]'), null);
    await page.context().close();
    // the server refuses an accountant → no box
    page = await open(browser, { id: 'ac1', name: 'محاسب تجربة', role: 'accountant' }, { bd: { allowed: false } });
    await ledger(page, 'ledger');
    assert.equal(await page.$('[data-bd-slot]:not([hidden])'), null, 'accountant: no box'); assert.equal(await page.$('[data-bd-open]'), null);
    await page.context().close();
    console.log('business-date-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
