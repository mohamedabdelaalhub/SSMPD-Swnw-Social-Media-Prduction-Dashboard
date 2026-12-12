// ci:fast
// «مصروفات شهرية متكررة» screen (finance-recurring.js, owner 2026-12-09 «اعمل المصروف الشهري المتكرر») — every button pressed by its real
// role (rule 9) against the REAL server functions: PGlite with the finance chain + migration 20261209500000 (pg_cron stubbed), the browser's
// SSMPDDb.client.rpc bridged to it as the signed-in employee. The accounting shell, every stylesheet and the finance scripts of
// index.html in order. Fake names only.
//   financial manager @1280: «+ مصروف شهري جديد» → save, «تعديل», «إيقاف» / «تشغيل»; super admin @390: adds one and deletes it (confirm);
//   accountant @390: the list read-only (no buttons); reception: refused by the server, the tab says so.
//   The daily run (called directly) makes the pending request: «طلبات الصرف» shows «من قالب», the owner (FM) has no «راجع» on it, the
//   super admin presses «راجع» → اعتماد and it is approved. Every window has ✕ (rule 10); no sideways page scroll at 390; digits 0-9.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const boot = require('./helpers/clinic-finance.cjs');
const ROOT = path.resolve(__dirname, '..'), MIG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261209500000_recurring_expenses.sql'), 'utf8');
function lists() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const css = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const js = [...html.matchAll(/<script[^>]*src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
  const a = js.indexOf('assets/js/finance/finance-controls.js'), b = js.indexOf('assets/js/inventory/render-inventory.js');
  return { css, fin: js.slice(a, b + 1).filter(f => /\/(finance|hr|inventory)\//.test(f) || /reception-shift-expenses\.js$/.test(f)) };
}
(async () => {
  const x = await boot(['clinic_doctor_settlements', 'clinic_supplier_finance', 'clinic_bank_insurance', 'clinic_payroll_assets_tax', 'clinic_opening_reports', 'clinic_booking_advances', 'clinic_legacy_assets', 'clinic_register_directions_payments']);
  const { db, id, owner } = x;
  await owner('select 1');
  await db.exec(`create schema if not exists cron; create table cron.job(jobid bigserial primary key, jobname text unique, schedule text, command text, active boolean default true);
    create function cron.schedule(n text, s text, c text) returns bigint language sql as $$ insert into cron.job(jobname, schedule, command) values (n, s, c) returning jobid $$;`);
  await db.exec(MIG);
  await owner("update admins set name = case role when 'super_admin' then 'سوبر أدمن تجربة' when 'financial_manager' then 'مدير مالي تجربة' when 'accountant' then 'محاسب تجربة' else 'استقبال تجربة' end");
  const ROLE = { super_admin: 1, accountant: 2, financial_manager: 3, reception: 4 };
  const calls = [];
  async function serverRpc(adminN, fn, args) {
    calls.push(fn);
    await db.exec('reset role'); await db.query("select set_config('test.admin',$1,false)", [id(adminN)]); await db.exec('set role authenticated');
    const keys = Object.keys(args || {}), vals = keys.map(k => args[k]);
    try { const r = await db.query(`select public.${fn}(${keys.map((k, i) => k + ' => $' + (i + 1)).join(',')}) v`, vals); return { data: r.rows[0].v, error: null }; }
    catch (e) { return { data: null, error: { message: String(e.message || e).replace(/^error: /, '') } }; }
    finally { await db.exec('reset role'); }
  }
  const { css, fin } = lists(), browser = await chromium.launch(), done = [];
  async function open(role, width) {
    const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
    page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept());
    await page.exposeFunction('pgRpc', (fn, args) => serverRpc(ROLE[role], fn, args));
    await page.route('https://rec.test/**', r => { const u = new URL(r.request().url());
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
      const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
      return r.fulfill({ status: 404, body: '' }); });
    await page.goto('https://rec.test/');
    for (const c of css) await page.addStyleTag({ url: '/' + c });
    await page.addScriptTag({ content: `window.toasts=[];window.SSMPDAuth={currentAdmin:{id:${JSON.stringify(id(ROLE[role]))},name:'تجربة',role:${JSON.stringify(role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
      window.SSMPDToast={show(m,k){toasts.push(m);}};window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
      const rpc=(n,a)=>window.pgRpc(n,a||{});const h=p=>p.then(r=>{if(r.error)throw r.error;return r.data;});
      window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
        financeSnapshot:(f,t,o)=>h(rpc('clinic_finance_snapshot',{p_from:f,p_to:t,p_offset:o||0})),financeReviewRequest:(i,a,n)=>h(rpc('clinic_finance_review_request',{p_id:i,p_approve:a,p_note:n})),
        financeRequest:(p,k)=>h(rpc('clinic_finance_request',{p_payload:p,p_token:k})),
        listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
        client:{rpc:(n,a)=>/^clinic_finance_(recurring_expense|review_request|snapshot)$/.test(n)?rpc(n,a):Promise.resolve({data:null,error:{message:'غير متاح في الاختبار'}}),
          from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),single:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;},
          auth:{getUser:async()=>({data:{user:{id:'uid-1'}}})},storage:{from:()=>({createSignedUrl:async()=>({data:null})})}}};` });
    for (const f of ['latin-digits', 'roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
    await page.evaluate(() => { const R = window.SSMPDRoles; if (R) { R.canSeeTab = () => true; R.canModuleAction = () => true; } });
    let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8'); app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
    await page.addScriptTag({ content: app }); await page.evaluate(() => __header.shell());
    for (const f of ['navigation-ui', 'back-nav']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
    for (const f of fin) await page.addScriptTag({ path: path.join(ROOT, f) }).catch(e => errors.push(f + ': ' + e.message));
    await page.evaluate(() => SSMPDRenderAccounting.render(document.getElementById('view-container') || document.querySelector('main')));
    await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
    return { page, errors };
  }
  async function go(page, sec) {
    if (await page.evaluate(() => innerWidth <= 860)) { await page.click('[data-acs-open]'); await page.waitForTimeout(400); }
    await page.click('[data-acs-go="' + sec + '"]'); await page.waitForTimeout(500);
  }
  const fillForm = async (page, v) => { const F = '.fc-modal form'; for (const [k, val] of Object.entries(v)) { const el = page.locator(`${F} [name=${k}]`); if (await el.evaluate(e => e.tagName) === 'SELECT') await el.selectOption(val); else await el.fill(String(val)); } };
  const noSideways = async (page, tag) => assert.equal(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth), 0, tag + ': no sideways page scroll');
  const closeX = async (page, tag) => { await page.click('.fc-modal .modal-close'); assert.equal(await page.locator('.fc-modal').count(), 0, tag + ': ✕ closes'); };
  try {
    // ── financial manager @1280: create, edit, pause, resume ──
    { const { page, errors } = await open('financial_manager', 1280); await go(page, 'recurring'); await page.waitForSelector('[data-rec-ready]');
      assert.match(await page.textContent('.rec'), /لسه مفيش مصروفات شهرية متكررة/);
      await page.click('[data-rec-new]'); await page.waitForSelector('.fc-modal form'); await closeX(page, 'new');
      await page.click('[data-rec-new]'); await page.waitForSelector('.fc-modal form');
      await fillForm(page, { name: 'إيجار المركز', category: 'rent', amount: '25000', day_of_month: '1', method: 'bank', reference: 'RENT', note: 'إيجار الدور الأول' });
      await page.click('.fc-modal [type=submit]'); await page.waitForSelector('.rec-card');
      const card = await page.textContent('.rec-card'); assert.match(card, /إيجار المركز/); assert.match(card, /25,000/); assert.match(card, /شغال/); assert.match(card, /باسم مدير مالي تجربة/);
      await page.click('[data-rec-edit]'); await page.waitForSelector('.fc-modal form'); assert.equal(await page.inputValue('.fc-modal [name=name]'), 'إيجار المركز', 'edit window filled');
      await page.fill('.fc-modal [name=amount]', '26000'); await page.click('.fc-modal [type=submit]'); await page.waitForFunction(() => /26,000/.test(document.querySelector('.rec-card').textContent));
      await page.click('[data-rec-pause]'); await page.waitForSelector('.rec-card.is-off'); assert.match(await page.textContent('.rec-card'), /متوقف/);
      await page.click('[data-rec-resume]'); await page.waitForSelector('.rec-card:not(.is-off)');
      assert(!/[٠-٩]/.test(await page.textContent('.rec')), 'digits 0-9');
      assert.deepEqual(errors, []); await page.close(); done.push('financial_manager@1280'); }
    // ── super admin @390: add one more and delete it ──
    { const { page, errors } = await open('super_admin', 390); await go(page, 'recurring'); await page.waitForSelector('.rec-card');
      await page.click('[data-rec-new]'); await page.waitForSelector('.fc-modal form');
      await fillForm(page, { name: 'النت', category: 'other', amount: '850', day_of_month: '3', method: 'instapay', reference: 'NET-01' });
      await page.click('.fc-modal [type=submit]'); await page.waitForFunction(() => document.querySelectorAll('.rec-card').length === 2);
      await noSideways(page, 'super_admin@390');
      const net = page.locator('.rec-card', { hasText: 'النت' });
      await net.locator('[data-rec-del]').click(); await page.waitForSelector('.fc-modal'); assert.match(await page.textContent('.fc-modal'), /تحذف قالب «النت»/); await closeX(page, 'delete confirm');
      await net.locator('[data-rec-del]').click(); await page.waitForSelector('.fc-modal'); await page.click('.fc-modal [type=submit]');
      await page.waitForFunction(() => document.querySelectorAll('.rec-card').length === 1);
      assert.deepEqual(errors, []); await page.close(); done.push('super_admin@390'); }
    // ── accountant @390: read-only ──
    { const { page, errors } = await open('accountant', 390); await go(page, 'recurring'); await page.waitForSelector('.rec-card');
      assert.equal(await page.locator('[data-rec-new],[data-rec-edit],[data-rec-pause],[data-rec-del]').count(), 0, 'accountant: no manage buttons');
      assert.match(await page.textContent('.rec-ro'), /عرض بس/); await noSideways(page, 'accountant@390');
      assert.deepEqual(errors, []); await page.close(); done.push('accountant@390'); }
    // ── reception: the server refuses ──
    { const r = await serverRpc(4, 'clinic_finance_recurring_expense', { p_action: 'list', p: {} }); assert.match(r.error.message, /للحسابات بس/, 'reception refused'); done.push('reception refused'); }
    // ── the daily run (called directly) → «طلبات الصرف» ──
    const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date());
    const run = (await owner('select clinic_finance.recurring_expenses_run($1::date) v', [today]))[0].v; assert.equal(run.created, 1);
    { const { page, errors } = await open('financial_manager', 390); await go(page, 'requests'); await page.waitForSelector('.fc-rq');
      const row = page.locator('.fc-rq', { hasText: 'من قالب: إيجار المركز' }); assert.equal(await row.count(), 1);
      assert.equal(await row.locator('.fc-rq-tpl').textContent(), 'من قالب'); assert.equal(await row.locator('[data-fin-action="disbursement-review"]').count(), 0, 'the owner has no «راجع» on his own request');
      await go(page, 'recurring'); await page.waitForSelector('.rec-runs'); assert.match(await page.textContent('.rec-runs'), /مستني مراجعة/);
      assert.deepEqual(errors, []); await page.close(); done.push('owner sees «من قالب», no «راجع»'); }
    { const { page, errors } = await open('super_admin', 1280); await go(page, 'requests'); await page.waitForSelector('.fc-rq');
      const row = page.locator('.fc-rq', { hasText: 'من قالب: إيجار المركز' });
      await row.locator('[data-fin-action="disbursement-review"]').click(); await page.waitForSelector('.fc-modal form');
      await page.selectOption('.fc-modal [name=approval]', 'yes'); await page.fill('.fc-modal [name=note]', 'عقد الإيجار سليم'); await page.click('.fc-modal [type=submit]');
      await page.waitForFunction(() => !document.querySelector('.fc-modal'));
      const st = (await owner("select status, reviewed_by from clinic_finance.requests where payload->>'source' = 'recurring'"))[0];
      assert.equal(st.status, 'approved'); assert.equal(st.reviewed_by, id(1), 'approved by the super admin, not the owner');
      assert.deepEqual(errors, []); await page.close(); done.push('super_admin approves'); }
  } finally { await browser.close(); }
  assert(calls.includes('clinic_finance_recurring_expense') && calls.includes('clinic_finance_review_request'));
  console.log('PASS recurring expenses UI (' + done.join(', ') + ')');
})().catch(e => { console.error(e); process.exit(1); });
