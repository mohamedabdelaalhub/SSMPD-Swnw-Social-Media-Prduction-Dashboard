// ci:fast
// «الدكتور صاحب الحالة» in «تصحيح المصدر» (owner 2026-12-10, mig 20261210900000). Real source-fix.js + finance-corrections.js +
// select-search.js + the page stylesheets in Chromium (390 and 1280), sample data only, server mocked like the real one.
// Rule 9/10/12: every new control is pressed by the role that uses it, the doctor list is searched by typing, ✕ closes.
//   A) «تصحيح المصدر» window (general manager): the doctor field shows ONLY for «تحويل من دكتور»; sending without it is refused on the
//      screen (nothing sent); type «نفس» → only the matching doctor; pick → 'request' carries case_provider_id; another source sends none.
//   B) «تعديلات الحسابات» (accountant): the booking is already «تحويل من دكتور» → it stays in «المصدر الصح»; the doctor list (searchable)
//      shows; impact + 'prepare' carry case_provider_id; ✕ closes.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), AP = 'a0000000-0000-4000-8000-000000000457';
const D1 = 'd0000000-0000-4000-8000-000000000001', D2 = 'd0000000-0000-4000-8000-000000000002';
const DOCS = [{ id: D1, name: 'د. نفسية تجريبية', department: 'نفسية' }, { id: D2, name: 'د. باطنة تجريبي', department: 'باطنة' },
  { id: 'd0000000-0000-4000-8000-000000000003', name: 'د. أسنان تجريبي', department: 'أسنان' }];
const CSS = ['styles', 'dashboard-theme', 'dashboard-glass', 'source-fix', 'accounting-corrections', 'select-search'];
async function page0(browser, W, H, role, scripts, host, server) {
  const page = await browser.newPage({ viewport: { width: W, height: H } }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://cf.test/**', r => { const u = new URL(r.request().url()).pathname; if (u === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body>' + host + '</body></html>' });
    const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ path: f }); });
  await page.goto('https://cf.test/');
  for (const c of CSS) if (fs.existsSync(path.join(ROOT, 'assets/css', c + '.css'))) await page.addStyleTag({ url: '/assets/css/' + c + '.css' });
  await page.evaluate(([role, server]) => {
    window.calls = []; const srv = new Function('a', server);
    window.SSMPDAuth = { currentAdmin: { id: 'me', role } }; window.SSMPDRoles = { rolesOf: a => [a.role] };
    window.SSMPDToast = { show() {} }; window.SSMPDFinanceControls = { panel: () => '' };
    window.SSMPDDb = { client: { rpc: (fn, a) => { window.calls.push([fn, JSON.parse(JSON.stringify(a))]); const r = srv(a); return Promise.resolve(r instanceof Error ? { error: { message: r.message } } : { data: r }); } } };
  }, [role, server]);
  for (const f of scripts) await page.addScriptTag({ path: path.join(ROOT, f) });
  return { page, errors };
}
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const [W, H] of [[390, 844], [1280, 800]]) {
      // ---------------- A) «تصحيح المصدر» window ----------------
      const srvA = `const p=a.p_payload||{};const DOCS=${JSON.stringify(DOCS)};
        if(a.p_action==='list')return {from:'2026-11-01',to:'2026-12-10',can_request:true,can_review:false,counts:{total:1,suggested:0,pending:0},rows:[
          {appointment_id:'${AP}',visit_no:457,starts_at:'2026-12-01T09:00:00Z',patient:'مريض تجريبي',service:'جلسة علاج نفسي',doctor:'د. نفسية تجريبية',amount:1000,suggestion:null,pending:null,void_pending:false}]};
        if(a.p_action==='case_doctors')return {doctors:DOCS};
        if(a.p_action==='request')return {id:'f1',status:'pending'};
        return null;`;
      const A = await page0(browser, W, H, 'general_manager', ['assets/js/select-search.js', 'assets/js/source-fix.js'],
        '<section class="rx-tl"><div class="rx-tl-head"><button type="button" class="btn" data-rx-action="book">حجز موعد</button></div></section>', srvA);
      const pa = A.page;
      await pa.waitForSelector('[data-sf-open]'); await pa.click('[data-sf-open]');
      await pa.waitForSelector(`[data-sf-row="${AP}"] [data-sf-fix]`); await pa.click(`[data-sf-row="${AP}"] [data-sf-fix]`);
      const rq = pa.locator('[data-sf-req]'); await rq.waitFor();
      assert.equal(await rq.locator('[data-sf-case]').isVisible(), false, W + ': no doctor field before «تحويل من دكتور»');
      await rq.locator('[data-sf-src="doctor_referral"]').click();
      await pa.waitForFunction(() => document.querySelectorAll('[data-sf-case-doc] option').length === 4);
      assert.equal(await rq.locator('[data-sf-case]').isVisible(), true, W + ': the doctor field shows for «تحويل من دكتور»');
      assert.deepEqual((await pa.evaluate(() => window.calls.filter(c => c[1].p_action === 'case_doctors').map(c => c[0]))), ['clinic_reception_source_fix']);
      await rq.locator('[name=reason]').fill('الحالة حالة الدكتورة نفسها');
      const n0 = await pa.evaluate(() => window.calls.length);
      await rq.locator('[data-sf-send]').click();
      assert.match(await rq.locator('[data-sf-req-err]').textContent(), /اختار الدكتور صاحب الحالة/); assert.equal(await pa.evaluate(() => window.calls.length), n0, 'nothing sent without the doctor');
      // rule 12: type to search
      const q = rq.locator('[data-sf-case] [data-ss-q]'); assert.equal(await q.count(), 1, W + ': the doctor list has a search box');
      await q.fill('نفسيه');   // ة/ه folded
      await pa.waitForTimeout(80);
      const vis = await rq.locator('[data-sf-case-doc] option').evaluateAll(os => os.filter(o => o.value).map(o => o.value));
      assert.deepEqual(vis, [D1], W + ': typing shrinks the list to the match');
      await rq.locator('[data-sf-case-doc]').selectOption(D1);
      await rq.locator('[data-sf-send]').click(); await pa.waitForTimeout(80);
      const req = await pa.evaluate(() => window.calls.filter(c => c[1].p_action === 'request').pop()[1].p_payload);
      assert.equal(req.case_provider_id, D1); assert.equal(req.source, 'doctor_referral'); assert.equal(req.appointment_id, AP);
      // another source → no doctor sent, field hidden
      await pa.click(`[data-sf-row="${AP}"] [data-sf-fix]`); const rq2 = pa.locator('[data-sf-req]'); await rq2.waitFor();
      await rq2.locator('[data-sf-src="doctor_referral"]').click(); await rq2.locator('[data-sf-src="whatsapp"]').click();
      assert.equal(await rq2.locator('[data-sf-case]').isVisible(), false);
      await rq2.locator('[name=reason]').fill('واتساب'); await rq2.locator('[data-sf-send]').click(); await pa.waitForTimeout(80);
      const req2 = await pa.evaluate(() => window.calls.filter(c => c[1].p_action === 'request').pop()[1].p_payload);
      assert.equal(req2.source, 'whatsapp'); assert.equal('case_provider_id' in req2, false);
      await pa.click(`[data-sf-row="${AP}"] [data-sf-fix]`); await pa.locator('[data-sf-req-close]').click();
      assert.equal(await pa.locator('[data-sf-req]').count(), 0, '✕ closes');
      assert.deepEqual(A.errors, [], W + ': page errors A');
      await pa.close();

      // ---------------- B) «تعديلات الحسابات» ----------------
      const srvB = `const p=a.p_payload||{};const DOCS=${JSON.stringify(DOCS)};
        const row={id:'r457',kind:'source',description:'الحالة حالة الدكتورة',status:'open',reported_at:'2026-12-09T18:00:00Z',reported_by:'استقبال',
          appointment_id:'${AP}',visit_no:457,patient:'مريض تجريبي',file_no:'F-457',doctor:'د. نفسية تجريبية',service:'جلسة علاج نفسي',amount:1000,can_prepare:true,can_decide:false,can_close:true};
        if(a.p_action==='list')return {counts:{new:1,pending:0,refund:0,done:0},rows:p.group==='new'?[row]:[]};
        if(a.p_action==='context')return {age_days:0,source:'doctor_referral',source_label:'تحويل من دكتور',credit:0,invoices:[],receipts:[],case_doctors:DOCS,case_provider_id:null};
        if(a.p_action==='impact'){if(p.correction==='source_fix'&&p.source==='doctor_referral'&&!p.case_provider_id)return new Error('اختار الدكتور صاحب الحالة (تحويل من دكتور)');
          return {kind:'source_fix',credit:0,drawer:0,lines:[{key:'source',label:'مصدر الحجز',before:'تحويل من دكتور',after:p.source}].concat(p.case_provider_id?[{key:'case_doctor',label:'الدكتور صاحب الحالة',after:'د. نفسية تجريبية'}]:[])};}
        if(a.p_action==='prepare')return {id:'r457',status:'sent',needs_owner:false};
        return null;`;
      const B = await page0(browser, W, H, 'accountant', ['assets/js/select-search.js', 'assets/js/reception/reception-error-report.js', 'assets/js/finance/finance-corrections.js'], '<div id="host"></div>', srvB);
      const pb = B.page;
      await pb.evaluate(() => { document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await pb.waitForSelector('[data-cr-edit]'); await pb.click('[data-cr-edit]');
      const win = pb.locator('[data-cr-win]'); await win.waitFor();
      await pb.waitForSelector('[data-cr-win] [data-cr-source]');
      assert.equal(await win.locator('[data-cr-source] option[value="doctor_referral"]').count(), 1, W + ': «تحويل من دكتور» stays although it is the current source');
      await win.locator('[data-cr-source]').selectOption('doctor_referral');
      assert.equal(await win.locator('[data-cr-case-box]').isVisible(), true, W + ': doctor field visible');
      await win.locator('[data-cr-why]').fill('الحالة حالة الدكتورة نفسها');
      await pb.waitForSelector('[data-cr-win] [data-cr-imp-err]');
      assert.equal(await win.locator('[data-cr-send]').isDisabled(), true, 'no doctor → cannot send');
      const qb = win.locator('[data-cr-case-box] [data-ss-q]'); assert.equal(await qb.count(), 1, W + ': searchable');
      await qb.fill('باطنه'); await pb.waitForTimeout(80);
      assert.deepEqual(await win.locator('[data-cr-case] option').evaluateAll(os => os.filter(o => o.value).map(o => o.value)), [D2]);
      await qb.fill(''); await pb.waitForTimeout(80);
      await win.locator('[data-cr-case]').selectOption(D1);
      await pb.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      assert.match(await win.locator('[data-cr-impact]').textContent(), /الدكتور صاحب الحالة/);
      await win.locator('[data-cr-send]').click(); await pb.waitForTimeout(80);
      const prep = await pb.evaluate(() => window.calls.filter(c => c[1].p_action === 'prepare').pop()[1].p_payload);
      assert.deepEqual(prep, { id: 'r457', correction: 'source_fix', reason: 'الحالة حالة الدكتورة نفسها', subject_id: AP, source: 'doctor_referral', case_provider_id: D1 });
      await pb.evaluate(() => { window.SSMPDFinanceCorrections._state.group = 'new'; return window.SSMPDFinanceCorrections.load(document.querySelector('[data-corrections]')); });
      await pb.click('[data-cr-edit]'); await win.waitFor(); await win.locator('[data-cr-x]').click();
      assert.equal(await pb.locator('[data-cr-win]').count(), 0, '✕ closes');
      assert.deepEqual(B.errors, [], W + ': page errors B');
      await pb.close();
    }
    console.log('PASS «الدكتور صاحب الحالة» UI (390 / 1280): shows only for «تحويل من دكتور», refused empty, type-to-search, request / prepare carry case_provider_id, ✕.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
