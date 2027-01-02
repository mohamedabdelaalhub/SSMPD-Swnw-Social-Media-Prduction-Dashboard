// ci:fast
// The 4 gaps found while writing «دليل تسليم وتسلّم الوردية والخزن» (owner approved 2026-12-10), in the REAL screens (every stylesheet and
// the finance + reception scripts of index.html in order, the real app header) on a fake server, phone width 390, Latin digits:
//  (a) «الحساب الجاري بين الفروع» (interbranch-moves.js → public.clinic_finance_interbranch): the financial manager / owner (finance
//      create + review, sees every branch) gets «طلب حركة بين الفروع» (✕ closes, payload = the RPC's request fields, cash / treasury
//      accounts not offered) and «راجع» on someone else's pending move (approve / reject payloads); never on his own move.
//      An accountant and a general manager locked to ONE branch (the server refuses: «ليس لديك صلاحية على الفرعين») see no box at all.
//  (b) reception «اقفل ورديتي وسلّم» → «إنهاء الوردية وتسليم النقد»: «المفروض في الدرج» while the blind count is OFF (blind_off +
//      expected of the caller's own open shift, 20261127020000); nothing with the blind count ON.
//  (c) «طلب تسليم للرئيسية» only with an open shift of mine (clicked: opens the form with that shift); hidden without one.
//  (d) the shift owner's count-check windows («راجع اللي كتبته», «العد مش مطابق», the repeated-count window) have ✕: it goes back to the
//      count form like the window's own back button, and nothing is sent.
// Fake data only («استقبال تجربة 1», «مدير مالي تجربة»), no patient, no live database.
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
  assert(js.includes('assets/js/finance/finance-interbranch-moves.js'), 'interbranch-moves.js is loaded by index.html');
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
  await page.route('https://gaps.test/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://gaps.test/');
  for (const c of css) await page.addStyleTag({ url: '/' + c });
  const ctx = { branches: o.branches || BR, active_branch_id: null, can_switch: (o.branches || BR).length > 1, sees_all: (o.branches || BR).length > 1, can_report: true, company: {} };
  await page.addScriptTag({ content: `window.SNAP=${JSON.stringify(snap)};window.CTX=${JSON.stringify(ctx)};window.MOVES=${JSON.stringify(o.moves || [])};window.CC=${JSON.stringify(o.cc || { same: false, check: { enabled: true, match: false, left: 2 } })};window.calls=[];
    window.SSMPDAuth={currentAdmin:${JSON.stringify({ id: me.id, name: me.name, role: me.role })}};window.SSMPD_CONFIG={};window.SSMPDToast={show(){}};window.SSMPDPersonalHome={render:el=>el.innerHTML='',mountNotifications:()=>{}};
    const ans=d=>Promise.resolve({data:d,error:null}),clone=x=>JSON.parse(JSON.stringify(x));
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      financeSnapshot:async()=>clone(SNAP),bookingSnapshot:async()=>clone(SNAP),financeInsuranceMonth:async()=>({}),financeTaxMonth:async()=>({}),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),receptionCatalogIssues:async()=>({data:[]}),
      financeTreasuryCommand:async(a,p)=>{calls.push(['treasury',a,p]);return {};},bookingShift:async(a,p)=>{calls.push(['booking',a,p]);return {};},
      client:{rpc:async(n,a)=>{calls.push([n,a&&a.p_action,a&&a.p_payload]);
        if(n==='branches_context')return ans(clone(CTX));
        if(n==='clinic_finance_interbranch')return ans(a.p_action==='list'?{moves:clone(MOVES),balances:[]}:{id:'m-new',status:a.p_action==='approve'?'approved':a.p_action==='reject'?'rejected':'pending'});
        if(n==='clinic_finance_count_repeat')return ans({same:!!CC.same,last_at:new Date().toISOString()});
        if(n==='clinic_finance_count_check')return ans(CC.check);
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
async function shifts(page) {
  await page.evaluate(() => SSMPDRenderAccounting.render(document.getElementById('view-container') || document.querySelector('main')));
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  if (!(await page.locator('.acs-rail [data-acs-go="shifts"]').isVisible().catch(() => false))) await page.click('[data-acs-open]');
  await page.click('.acs-rail [data-acs-go="shifts"]'); await page.waitForSelector('[data-ib-slot]', { state: 'attached' }); await page.waitForTimeout(700);
}
async function cash(page) {
  await page.evaluate(() => { const v = document.getElementById('view-container'); v.innerHTML = ''; SSMPDBookingCash.render(v); });
  await page.waitForSelector('.bcv', { state: 'attached' }); await page.waitForTimeout(400);
}
const calls = (page, n) => page.evaluate(n => calls.filter(c => c[0] === n), n);

(async () => {
  const browser = await chromium.launch(), out = [];
  try {
    // ── (a) financial manager: request + review ──
    const FM = { id: 'fm', name: 'مدير مالي تجربة', role: 'financial_manager', review: true };
    const moves = [{ id: 'm1', from_branch: SONO, to_branch: ZM, amount: 1200, from_account: '4110', to_account: '5216', reason: 'تحاليل مرضى زمزم في معمل سونو', evidence: 'IB-1', status: 'pending', requested_by: 'acc2', requested_at: ago(2) },
      { id: 'm2', from_branch: ZM, to_branch: SONO, amount: 300, from_account: '4110', to_account: '5216', reason: 'طلبي أنا', evidence: 'IB-2', status: 'pending', requested_by: 'fm', requested_at: ago(1) }];
    let page = await open(browser, FM, { moves }); await shifts(page);
    assert(await page.locator('[data-ib-slot]').isVisible(), 'FM sees «الحساب الجاري بين الفروع»');
    assert.match(await page.locator('[data-ib-slot] h3').innerText(), /الحساب الجاري بين الفروع/);
    assert.equal(await page.locator('[data-ib-move="m1"] [data-ib-review]').count(), 1, '«راجع» on someone else\'s pending move');
    assert.equal(await page.locator('[data-ib-move="m2"] [data-ib-review]').count(), 0, 'never on my own move (maker ≠ checker)');
    await page.click('[data-ib-new]'); await page.waitForSelector('[data-ib-modal]');
    const opts = await page.$$eval('[data-ib-modal] select[name=from_account] option', x => x.map(o => o.value).filter(Boolean));
    assert.deepEqual(opts, ['4110', '5216'], 'no 1111 / 1180 / treasury account / stopped account offered: ' + opts);
    await page.click('[data-ib-x]'); assert.equal(await page.locator('[data-ib-modal]').count(), 0, '✕ closes the request window');
    await page.click('[data-ib-new]'); await page.waitForSelector('[data-ib-modal]');
    const M = '[data-ib-modal]';
    await page.selectOption(M + ' [name=from_branch]', SONO); await page.selectOption(M + ' [name=to_branch]', SONO);
    await page.selectOption(M + ' [name=from_account]', '4110'); await page.selectOption(M + ' [name=to_account]', '5216');
    await page.fill(M + ' [name=amount]', '750'); await page.fill(M + ' [name=reason]', 'أشعة مرضى زمزم في سونو'); await page.fill(M + ' [name=evidence]', 'IB-9');
    await page.click(M + ' [type=submit]'); assert.match(await page.locator(M + ' [data-ib-status]').innerText(), /فرعين مختلفين/);
    await page.selectOption(M + ' [name=to_branch]', ZM); await page.click(M + ' [type=submit]'); await page.waitForSelector(M, { state: 'detached' });
    const req = (await calls(page, 'clinic_finance_interbranch')).filter(c => c[1] === 'request');
    assert.equal(req.length, 1); assert.deepEqual(req[0][2], { from_branch: SONO, to_branch: ZM, amount: 750, from_account: '4110', to_account: '5216', reason: 'أشعة مرضى زمزم في سونو', evidence: 'IB-9' });
    await page.waitForSelector('[data-ib-move="m1"] [data-ib-review]');
    await page.click('[data-ib-move="m1"] [data-ib-review]'); await page.waitForSelector(M);
    await page.selectOption(M + ' [name=decision]', 'reject'); await page.click(M + ' [type=submit]'); assert.match(await page.locator(M + ' [data-ib-status]').innerText(), /سبب الرفض/);
    await page.selectOption(M + ' [name=decision]', 'approve'); await page.fill(M + ' [name=note]', 'تمام'); await page.click(M + ' [type=submit]'); await page.waitForSelector(M, { state: 'detached' });
    const ap = (await calls(page, 'clinic_finance_interbranch')).filter(c => c[1] === 'approve');
    assert.equal(ap.length, 1); assert.deepEqual(ap[0][2], { id: 'm1', note: 'تمام' });
    assert.deepEqual(page.errors, []); await page.close(); out.push('(a) FM: request (✕, accounts, payload) + approve on another\'s move, none on own');
    // ── (a) roles that must NOT see it: accountant and general manager locked to one branch ──
    for (const who of [{ id: 'acc', name: 'محاسب تجربة', role: 'accountant' }, { id: 'gm', name: 'مدير عام تجربة', role: 'general_manager', review: true }]) {
      page = await open(browser, who, { branches: [BR[0]] }); await shifts(page);
      assert.equal(await page.locator('[data-ib-slot]').isVisible(), false, who.role + ' (one branch) sees no inter-branch box');
      assert.equal(await page.locator('[data-ib-new],[data-ib-review]').count(), 0, who.role + ': no inter-branch button');
      await page.close();
    }
    out.push('(a) accountant + general manager on one branch: no box, no button');
    // ── (b) reception: «المفروض في الدرج» with the blind count OFF, nothing with it ON ──
    const RX = { id: 'rx1', name: 'استقبال تجربة 1', role: 'reception' };
    page = await open(browser, RX, { blindOff: true }); await cash(page);
    await page.click('.bcv-acts [data-fin-action="treasury-end"]'); await page.waitForSelector('.fc-modal form');
    assert.match(await page.locator('.fc-modal [data-fc-expect]').innerText(), /المفروض في الدرج \(نقدي\): 8,500\.00/);
    await page.click('.fc-modal .modal-close');
    await page.click('.bcv-acts [data-fin-action="treasury-transfer"]'); await page.waitForSelector('.fc-modal form');   // owner 2026-12-23: the figure here too, once
    assert.deepEqual((await page.locator('.fc-modal [data-fc-expect]').allTextContents()).map(t => /المفروض في الدرج.*8,500/.test(t)), [true]);
    await page.click('.fc-modal .modal-close'); await page.close();
    page = await open(browser, RX, {}); await cash(page);
    await page.click('.bcv-acts [data-fin-action="treasury-end"]'); await page.waitForSelector('.fc-modal form');
    assert.equal(await page.locator('.fc-modal [data-fc-expect]').count(), 0, 'blind count ON: no expected cash');
    await page.click('.fc-modal .modal-close');
    out.push('(b) reception close window: expected shown only with the blind count OFF');
    // ── (c) «طلب تسليم للرئيسية» with my open shift (clicked), hidden without one ──
    await page.click('.bcv-acts [data-fin-action="treasury-transfer"]'); await page.waitForSelector('.fc-modal form');
    assert.equal(await page.locator('.fc-modal [data-fc-expect]').count(), 0, 'the server sent no figure: none shown');
    assert.deepEqual(await page.$$eval('.fc-modal select[name=from_shift] option', x => x.map(o => o.value).filter(Boolean)), ['sh-rx1']);
    await page.click('.fc-modal .modal-close'); await page.close();
    page = await open(browser, RX, { noShift: true }); await cash(page);
    assert.equal(await page.locator('[data-fin-action="treasury-transfer"]').count(), 0, 'no open shift → no «طلب تسليم للرئيسية»');
    assert.equal(await page.locator('[data-fin-action="booking-open"]').count(), 1, '«فتح وردية استقبال» still there');
    await page.close(); out.push('(c) «طلب تسليم للرئيسية» only with an open shift');
    // ── (d) the shift owner: ✕ on the 3 count-check windows goes back, nothing sent ──
    for (const [cc, sel, title] of [[{ same: false, check: { enabled: true, match: false, left: 2 } }, null, 'راجع اللي كتبته'], [{ same: false, check: { enabled: true, match: false, left: 2 } }, '[data-cc-ok]', 'العد مش مطابق'], [{ same: true, check: { enabled: true, match: true } }, '[data-cc-ok]', 'العد ده هو هو عد الوردية اللي فاتت']]) {
      page = await open(browser, RX, { cc }); await cash(page);
      await page.click('.bcv-acts [data-fin-action="treasury-end"]'); await page.waitForSelector('.fc-modal form');
      await page.fill('.fc-modal [name=c200]', '10'); await page.click('.fc-modal [type=submit]'); await page.waitForSelector('.cc-modal');
      if (sel) { await page.click(sel); await page.waitForFunction(t => [...document.querySelectorAll('.cc-modal h3')].some(h => h.textContent === t), title); }
      assert.equal(await page.locator('.cc-modal h3').innerText(), title);
      assert(await page.locator('.cc-modal [data-cc-x]').isVisible(), '✕ visible on «' + title + '»');
      await page.click('.cc-modal [data-cc-x]'); await page.waitForTimeout(200);
      assert.equal(await page.locator('.cc-modal').count(), 0, '✕ closes «' + title + '»');
      assert.equal(await page.locator('.fc-modal form [name=c200]').count(), 1, 'back on the count form');
      assert.equal((await calls(page, 'treasury')).length, 0, 'nothing sent');
      await page.close();
    }
    out.push('(d) ✕ on «راجع اللي كتبته» / «العد مش مطابق» / repeated count → back to the count, nothing sent');
  } finally { await browser.close(); }
  console.log('PASS shift-guide gaps UI:\n  ' + out.join('\n  '));
})().catch(e => { console.error(e); process.exit(1); });
