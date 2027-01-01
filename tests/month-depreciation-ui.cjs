// ci:fast
// «إهلاك الشهر» (20261222180000, owner 2026-12-22 «موافق ابدأ البناء»): every button pressed in a real browser as its real role (rule 9)
// with the REAL RPC behind it (PGlite, tests/fixtures/month-depreciation.cjs), live mode, scripts in index.html order:
//   accountant — «إهلاك الشهر» above the old buttons (all still there), ✕ / Esc (rule 10), type → search → back, «تغيير» month, the late
//   section → «افتح … الأول», «ابعت للاعتماد», his batch without buttons, rejected → «راجع وابعت تاني», «نزل قبل كده» → «شوف التفاصيل»;
//   financial manager — one row in «للمراجعة النهاردة», «افتح وراجع», «رفض» needs a reason, «اعتماد» posts, his own batch has no button,
//   an asset posted alone after sending → «ماينفعش يتعتمد دلوقتي» with only «ارفض عشان يتبعت من جديد».
// English digits only, no sideways scroll at 390 and 1440. SHOTS=dir saves the pictures.
const { chromium } = require('playwright'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { boot, FM, ACC } = require('./fixtures/month-depreciation.cjs');
const R = f => fs.readFileSync(f, 'utf8'), SHOTS = process.env.SHOTS;
const srcs = [...R('index.html').matchAll(/<script src="(assets\/js\/[^"?]+)/g)].map(m => m[1]);
const layers = srcs.filter(s => fs.existsSync(s) && /SSMPDFinanceControls\s*=/.test(R(s)));
const MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'], nm = m => MON[+m.slice(5, 7) - 1] + ' ' + m.slice(0, 4);
(async () => {
  const f = await boot(), M = await f.mon(0), P = await f.mon(-1), N = await f.mon(1); await f.db.exec(`update clinic_finance.business_requests set status='rejected'`);
  await f.db.exec(`update public.admins set name='المحاسب' where id='${ACC}'; update public.admins set name='المدير المالي' where id='${FM}'`);
  for (let i = 1; i <= 12; i++) await f.asset('كرسي انتظار — تجربة ' + i, 600 + i * 12, 0, 60, M, { type: 'عفش' });
  await f.asset('جهاز ليزر — تجربة', 288000, 0, 60, M, { type: 'ليزر' }); const AC = await f.asset('تكييف — تجربة', 28500, 0, 120, M, { type: 'تكييف' });
  await f.asset('جهاز ضغط — تجربة', 3600, 0, 36, P, { type: 'أجهزة' }); await f.asset('تلاجة عينات — تجربة', 9000, 0, 60, N, { type: 'أجهزة' });
  await f.asset('كمبيوتر استقبال — تجربة', 6000, 0, 6, P, { elapsed: 6, accumulated: 6000 });
  const entries = () => f.one(`select count(*)::int from clinic_finance.entries where source='depreciation'`);
  const b = await chromium.launch(), errs = [], css = ['styles', 'finance-cash', 'today-review-inbox'].map(x => R('assets/css/' + x + '.css')).join('\n').replace(/url\([^)]*\)/g, m => { const n = m.match(/([\w.-]+\.woff2)/); return n && fs.existsSync('assets/fonts/' + n[1]) ? 'url(data:font/woff2;base64,' + fs.readFileSync('assets/fonts/' + n[1]).toString('base64') + ')' : 'none'; });
  const page = async (me, role, wd) => {
    const p = await b.newPage({ viewport: { width: wd, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }); p.on('pageerror', e => errs.push(e.message)); p.on('dialog', x => { errs.push(x.message()); x.dismiss(); });
    await p.exposeFunction('__rpc', async (fn, a) => { try {
      if (fn === 'clinic_review_inbox') return { data: await f.inbox(me), error: null };
      if (fn === 'clinic_finance_month_depreciation') return { data: await f.call(me, a.p_action, a.p), error: null };
      return { data: null, error: { message: 'unexpected rpc ' + fn } }; } catch (e) { return { data: null, error: { message: e.message } }; } });
    await p.route('https://ssmpd.test/**', r => r.fulfill({ contentType: 'text/html; charset=utf-8', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta name="viewport" content="width=device-width"><style>' + css + '</style></head><body><div id="tabs-bar"></div><main id="host" style="padding:14px"></main><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>' }));
    await p.goto('https://ssmpd.test/');
    await p.evaluate(({ me, role, src }) => {
      window.__src = src; window.__loaded = [];
      window.SSMPDAuth = { currentAdmin: { id: me, role } }; window.SSMPDRoles = { rolesOf: a => [a.role] }; window.__toast = []; window.SSMPDToast = { show: t => window.__toast.push(t), error: t => window.__toast.push(t) };
      window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) } }; window.SSMPDFinanceCash = { helpers: {} };
      window.SSMPDLazy = { script: list => Promise.all(list.map(u => { const k = u.split('?')[0]; if (window.__loaded.includes(k)) return null; window.__loaded.push(k); const s = document.createElement('script'); s.textContent = window.__src[k]; document.body.appendChild(s); return null; })) };
    }, { me, role, src: { 'assets/js/finance/finance-month-depreciation.js': R('assets/js/finance/finance-month-depreciation.js') } });
    await p.addScriptTag({ content: R('assets/js/money-format.js') }); return p; };
  const T = p => p.locator('.mdp'), txt = async p => (await T(p).innerText()).replace(/[\u2066-\u2069\u200e\u200f]/g, '');
  const wait = (p, re) => p.waitForFunction(s => { const e = document.querySelector('.mdp'); return e && new RegExp(s).test(e.innerText); }, re.source || re);
  const shot = async (p, n) => { assert.doesNotMatch(await p.locator('body').innerText(), /[٠-٩۰-۹]/, 'English digits only');
    assert.equal(await p.evaluate(() => { const e = document.querySelector('.mdp'); return document.documentElement.scrollWidth <= innerWidth && (!e || e.scrollWidth <= e.clientWidth); }), true, 'no sideways scroll: ' + n);
    if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await p.screenshot({ path: path.join(SHOTS, n + '.png') }); } };

  // ---- the accountant: the button, above the old ones
  const accPage = async wd => { const p = await page(ACC, 'accountant', wd); for (const s of layers) await p.addScriptTag({ content: R(s) + '\n//# sourceURL=' + s });
    await p.evaluate(me => { const esc = v => String(v == null ? '' : v).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
      const h = { esc, money: n => window.SSMPDMoney.format(n), table: (hd, r) => '<table>' + r.map(x => '<tr>' + x.map(c => '<td>' + c + '</td>').join('') + '</tr>').join('') + '</table>', stamp: () => '', auditList: () => '', auditName: () => '', field: () => '', select: () => '', modal: () => {}, btn: (a, id, t) => '<button type="button" class="btn ghost sm" data-fin-action="' + a + '" data-id="' + esc(id) + '">' + esc(t) + '</button>' };
      const D = { me, can_create: true, can_review: false, active_shifts: [], employment_contracts: [], business_requests: [], fixed_assets: [], legacy_assets: [] };
      const host = document.getElementById('host'); host.innerHTML = window.SSMPDFinanceControls.panel('assets', D, h); window.__view = window.SSMPDFinanceControls.panel('assets', { ...D, can_create: false }, h);
      host.onclick = e => { const x = e.target.closest('[data-fin-action]'); if (x) window.SSMPDFinanceControls.act(x.dataset.finAction, x.dataset.id, D, h); }; }, ACC); return p; };
  const p = await accPage(390);
  for (const a of ['month-depreciation', 'business-new', 'asset-choice', 'asset-types', 'asset-pending']) assert.ok(await p.locator(`#host [data-fin-action="${a}"]`).first().isVisible(), a);
  assert.equal(await p.evaluate(() => document.querySelector('#host [data-fin-action]').dataset.finAction), 'month-depreciation', 'first'); assert.ok(!(await p.evaluate(() => window.__view)).includes('month-depreciation'), 'hidden without create');
  await shot(p, '1-tab-390');
  const open = async (q = p) => { await q.click('[data-fin-action="month-depreciation"]'); await wait(q, /الشهر\n/); };
  await open(); await wait(p, /أصول متأخرة/); let s = await txt(p);
  assert.match(s, new RegExp(nm(M))); assert.match(s, /14 أصل/); assert.match(s, /ليزر\nأصل واحد/); assert.match(s, /عفش\n12 أصل/); assert.match(s, /4,800 ج\.م/); assert.match(s, new RegExp('افتح ' + nm(P) + ' الأول')); assert.match(s, /أصول خلص إهلاكها/);
  await shot(p, '2-month-390'); await p.keyboard.press('Escape'); assert.equal(await T(p).count(), 0, 'Esc'); await open(); await p.click('[data-mdp-x]'); assert.equal(await T(p).count(), 0, '✕'); await open();
  await wait(p, /أصول متأخرة/); await p.locator('.mdp details summary', { hasText: 'مش هتتحسب' }).click(); assert.match(await txt(p), /تلاجة عينات — تجربة/); await p.locator('.mdp-how summary').click(); assert.match(await txt(p), /5221/);
  // type → search → back
  await p.locator('[data-mdp-type]', { hasText: 'عفش' }).click(); assert.equal(await p.locator('[data-mdp-a]').count(), 12); await p.fill('[data-mdp-q]', 'تجربه 12'); assert.equal(await p.locator('[data-mdp-a]:visible').count(), 1); await shot(p, '3-type-390');
  await p.fill('[data-mdp-q]', 'xx'); assert.ok(await p.locator('[data-mdp-none]').isVisible()); await p.click('[data-mdp-back]'); await wait(p, /أصول متأخرة/);
  // the month picker
  await p.click('[data-mdp-pick]'); const at = +M.slice(5, 7); if (at < 12) assert.equal(await p.locator(`[data-m="${M.slice(0, 4)}-${String(at + 1).padStart(2, '0')}"]`).isDisabled(), true); assert.equal(await p.locator('[data-y="1"]').isDisabled(), true);
  await p.click('[data-y="-1"]'); await shot(p, '4-picker-390'); await p.locator('[data-m]').first().click(); await wait(p, /مفيش أصول عليها إهلاك في الشهر ده/); assert.equal(await p.locator('.mdp-c .b', { hasText: 'ابعت للاعتماد' }).isDisabled(), true); await shot(p, '5-empty-390');
  await p.click('[data-mdp-x]'); await open(); await wait(p, /أصول متأخرة/);
  // late month first
  await p.click('[data-mdp-late]'); await wait(p, nm(P) + '[\\s\\S]*أصل واحد'); assert.match(await txt(p), /100 ج\.م/); await p.click('[data-mdp-send]'); await wait(p, /مستني الاعتماد/);
  assert.match(await txt(p), /لازم حد تاني يعتمده/); assert.equal(await p.locator('[data-mdp-ok],[data-mdp-no],[data-mdp-send]').count(), 0, 'the maker has no buttons'); await shot(p, '6-waiting-390'); assert.equal(await entries(), 0);

  // ---- the financial manager
  const q = await page(FM, 'financial_manager', 390); await q.addScriptTag({ content: R('assets/js/today/today-review-inbox.js') });
  const inbox = async () => { await q.evaluate(() => window.SSMPDReviewInbox.load(true)); await q.waitForTimeout(250); for (const x of ['[data-tri-fold-toggle]', '[data-tri-grp="requests"]']) { const l = q.locator(x); if (await l.count() && await l.first().getAttribute('aria-expanded') === 'false') await l.first().click(); } };
  const row = q.locator('[data-tri-item^="month_depreciation:"]');
  await q.waitForTimeout(300); await inbox(); assert.equal(await row.count(), 1); assert.match(await row.innerText(), new RegExp('إهلاك ' + nm(P))); assert.match(await row.innerText(), /أصل واحد/); assert.equal(await row.locator('[data-tri-do]').count(), 0, 'no quick approve');
  await row.locator('[data-tri-details]').click(); assert.match(await row.innerText(), /5221/); await shot(q, '7-inbox-390');
  const review = async () => { await row.locator('[data-tri-mdp]').click(); await wait(q, /بعته: المحاسب/); };
  await review(); await shot(q, '8-review-390'); await q.click('[data-mdp-x]'); assert.equal(await T(q).count(), 0); await review(); await q.click('[data-mdp-no]'); assert.equal(await q.locator('[data-mdp-go]').isDisabled(), true); await q.fill('[data-mdp-reason]', '  a '); assert.equal(await q.locator('[data-mdp-go]').isDisabled(), true);
  await shot(q, '9-reject-390'); await q.click('[data-mdp-cancel]'); await wait(q, /بعته: المحاسب/); await q.click('[data-mdp-no]'); await q.fill('[data-mdp-reason]', 'راجع تكلفة جهاز الضغط الأول.'); await q.click('[data-mdp-go]'); await q.waitForFunction(() => !document.querySelector('.mdp')); await inbox(); assert.equal(await row.count(), 0); assert.equal(await entries(), 0);
  // rejected → again → approved
  const late = async () => { await p.click('[data-mdp-x]'); await open(); await wait(p, /أصول متأخرة/); await p.click('[data-mdp-late]'); };
  await late(); await wait(p, /اترفض/); assert.match(await txt(p), /راجع تكلفة جهاز الضغط/); await shot(p, '10-rejected-390'); await p.click('[data-mdp-redo]'); await p.click('[data-mdp-send]'); await wait(p, /مستني الاعتماد/);
  await inbox(); await review(); await q.click('[data-mdp-ok]'); await q.waitForFunction(() => !document.querySelector('.mdp')); assert.equal(await entries(), 1); assert.match((await q.evaluate(() => window.__toast)).join(), /اتعتمد إهلاك/);
  // the new month now has the late asset; sent, then one asset is posted alone → blocked
  await p.click('[data-mdp-x]'); await open(); await wait(p, /15 أصل/); assert.doesNotMatch(await txt(p), /أصول متأخرة/); await p.click('[data-mdp-send]'); await wait(p, /مستني الاعتماد/);
  const one = await f.cmd(ACC, 'request', { kind: 'depreciation', subject: 'أصل', asset_id: AC, month: M, reference: 'S-1', note: 'إهلاك منفرد' }, f.tok()); await inbox(); await review(); await wait(q, /متبعت لوحده/); await q.click('[data-mdp-x]');
  await f.cmd(FM, 'review', { id: one, approve: true, note: 'تمام' }); await inbox(); assert.match(await row.innerText(), /اتغيّر بعد الإرسال/); await review(); await wait(q, /نزل لوحده بعد الإرسال/); assert.equal(await q.locator('[data-mdp-ok]').count(), 0); await shot(q, '11-blocked-390');
  await q.click('[data-mdp-no]'); await q.fill('[data-mdp-reason]', 'أصل نزل لوحده'); await q.click('[data-mdp-go]'); await q.waitForFunction(() => !document.querySelector('.mdp')); assert.equal(await entries(), 2);
  // changed while the approver is looking at it
  await p.click('[data-mdp-x]'); await open(); await wait(p, /اترفض/); await p.click('[data-mdp-redo]'); await wait(p, /14 أصل/); assert.match(await txt(p), /نزل قبل كده للشهر ده: أصل واحد/); await p.click('[data-mdp-send]'); await wait(p, /مستني الاعتماد/); await inbox(); await review();
  await f.db.exec(`update clinic_finance.business_requests set amount = amount + 600 where subject = 'جهاز ليزر — تجربة' and kind = 'asset'`); await q.click('[data-mdp-ok]'); await wait(q, /ماينفعش يتعتمد دلوقتي/); assert.equal(await entries(), 2);
  await f.db.exec(`update clinic_finance.business_requests set amount = amount - 600 where subject = 'جهاز ليزر — تجربة' and kind = 'asset'`); await q.click('[data-mdp-x]'); await review(); await q.click('[data-mdp-ok]'); await q.waitForFunction(() => !document.querySelector('.mdp')); assert.equal(await entries(), 16);
  await p.click('[data-mdp-x]'); await open(); await wait(p, /نزل قبل كده/); assert.match(await txt(p), /15 أصل/); await shot(p, '12-done-390'); await p.click('[data-mdp-see]'); await wait(p, /اتعتمد ونزل في الدفاتر/); assert.match(await txt(p), /اعتمده: المدير المالي/); await p.click('[data-mdp-back]'); await wait(p, /نزل قبل كده/);
  // the manager's own batch: listed, no button
  const n = await f.asset('شاشة — تجربة', 1200, 0, 12, M, { type: 'أجهزة' }), v = await f.call(FM, 'preview', { month: M }); await f.call(FM, 'send', { month: M, token: f.tok(), total: v.total, count: v.count }); await inbox(); assert.match(await row.innerText(), /طلبك — لازم حد تاني يعتمده/); assert.equal(await row.locator('[data-tri-mdp]').count(), 0); assert.ok(n);
  // computer: two columns
  await f.db.exec(`update clinic_finance.depreciation_batches set status='rejected', reviewed_by='${ACC}', reviewed_at=now(), review_note='تجربة' where status='pending'`);
  for (let i = 0; i < 3; i++) await f.asset('سونار — تجربة ' + i, 252000, 0, 60, i ? M : P, { type: i ? 'سونار' : 'أجهزة' });
  const c = await accPage(1440); await open(c); await wait(c, /اترفض/); await c.click('[data-mdp-redo]'); await wait(c, /أصول متأخرة/); assert.ok(await c.evaluate(() => { const [a, z] = [...document.querySelectorAll('.mdp-c')].map(e => e.getBoundingClientRect()); return Math.abs(a.top - z.top) < 2 && z.right <= a.left; })); await shot(c, '13-month-1440');
  assert.deepEqual(errs, []); console.log('month depreciation UI: ok'); await b.close(); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
