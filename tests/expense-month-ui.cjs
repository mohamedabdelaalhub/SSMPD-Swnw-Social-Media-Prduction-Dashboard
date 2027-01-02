// ci:fast
// «عن شهر» / «يتخصم من إيراد شهر» (20270101500000 + finance-charge-month.js, owner 2027-01-01): every button pressed in a real browser as its real role
// (rule 9) with the REAL RPC behind it (PGlite, tests/helpers/expense-month-db.cjs), at 390 and 1280:
//   accountant — «طلب صرف أو استرداد» ← مصروف عمومي: no request without its month; last month carries itself; another month may carry it; «أكتر من شهر» from → to,
//     with the share of each month; «شهر تاني» and the year arrows; the request reaches the server with the three months;
//   financial manager — «اعتماد» in «للمراجعة النهاردة»: the months, «الربح بعد الاعتماد» before/after, a change of month moves it, a closed month is not offered,
//     ✕ closes, «اعتماد» posts: last month's profit falls, this month's stays;  «مراجعة» in the accounts screen: the same block, a refusal posts nothing.
// English digits only, no sideways scroll. SHOTS=dir saves the pictures.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { makeMonths, FM, ACC } = require('./helpers/expense-month-db.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), SHOTS = process.env.SHOTS, MODULE = 'assets/js/finance/finance-charge-month.js';
const MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'], nm = m => MON[+m.slice(5, 7) - 1] + ' ' + m.slice(0, 4);
const add = (m, n) => new Date(Date.UTC(+m.slice(0, 4), +m.slice(5, 7) - 1 + n, 1)).toISOString().slice(0, 7);
(async () => {
  const M = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }).slice(0, 7), P = add(M, -1), N = add(M, 1);
  const f = await makeMonths(), { db, net, one } = f; await f.day(M + '-05'); await f.income(P + '-10', 120000); await f.income(M + '-02', 50000);
  const last = async () => (await db.query(`select id, amount::float8 amount, status, payload from clinic_finance.requests order by created_at desc limit 1`)).rows[0];
  const b = await chromium.launch({ args: ['--no-sandbox'] }), errs = [], css = ['styles', 'finance-cash', 'today-review-inbox'].map(x => R('assets/css/' + x + '.css')).join('\n').replace(/url\([^)]*\)/g, 'none');
  const page = async (me, role, width) => {
    const p = await b.newPage({ viewport: { width, height: 900 } }); p.on('pageerror', e => errs.push(e.message));
    await p.exposeFunction('__rpc', async (fn, a) => { try {
      if (fn === 'clinic_finance_charge_month') return { data: await f.charge(me, a.p_action, a.p), error: null };
      if (fn === 'clinic_finance_request') return { data: (await f.as(me, 'select public.clinic_finance_request($1::jsonb, $2::uuid) v', [JSON.stringify(a.p_payload), a.p_token]))[0].v, error: null };
      if (fn === 'clinic_finance_review_request') return { data: (await f.as(me, 'select public.clinic_finance_review_request($1, $2, $3) v', [a.p_id, a.p_approve, a.p_note]))[0].v, error: null };
      if (fn === 'clinic_review_inbox') { const r = (await db.query(`select id, kind, amount::float8 amount, reason, evidence reference, created_at, payload->>'category' category from clinic_finance.requests where status = 'pending' and created_by <> $1`, [me])).rows;
        return { data: { ...(await f.inbox(me)), requests: r.map(x => ({ ...x, source: 'fin_request', group: 'request', by: 'المحاسب', can_act: true })), counts: { requests: r.length, total: r.length } }, error: null }; }
      return { data: null, error: { message: 'unexpected rpc ' + fn } }; } catch (e) { return { data: null, error: { message: e.message } }; } });
    await p.route('https://ssmpd.test/**', r => r.fulfill({ contentType: 'text/html; charset=utf-8', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta name="viewport" content="width=device-width"><style>' + css + '</style></head><body><main id="root" style="padding:14px"></main><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>' }));
    await p.goto('https://ssmpd.test/');
    await p.evaluate(({ me, role, src }) => { const call = async (fn, a) => { const r = await window.__rpc(fn, a); if (r.error) throw Error(r.error.message); return r.data; };
      window.SSMPDAuth = { currentAdmin: { id: me, role } }; window.SSMPDRoles = { rolesOf: a => [a.role] }; window.SSMPDToast = { show() {}, error() {} };
      window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) }, financeSnapshot: async () => window.D, financeRequest: (p, k) => call('clinic_finance_request', { p_payload: p, p_token: k }), financeReviewRequest: (id, ok, note) => call('clinic_finance_review_request', { p_id: id, p_approve: ok, p_note: note }) };
      window.SSMPDLazy = { css() {}, script: list => Promise.all(list.map(u => { if (!src[u.split('?')[0]]) return Promise.reject(Error('not here')); if (!window.SSMPDChargeMonth) { const s = document.createElement('script'); s.textContent = src[u.split('?')[0]]; document.body.appendChild(s); } return null; })) };
      window.D = { me, can_create: true, can_review: true, active_shifts: [], finance_accounts: [], requests: [], disbursements: [] }; }, { me, role, src: { [MODULE]: R(MODULE) } });
    await p.addScriptTag({ content: R('assets/js/money-format.js') }); return p; };
  const accounts = async p => { for (const s of ['controls', 'treasury', 'cash']) await p.addScriptTag({ content: R('assets/js/finance/finance-' + s + '.js') }); };
  const act = (p, a, id) => p.evaluate(([a, id]) => { window.SSMPDFinanceControls.act(a, id, window.D, window.SSMPDFinanceCash.helpers); }, [a, id]);
  const month = (p, k, m) => p.locator(`[data-chm-q=${k}] .chm-c button[data-m="${m}"]`), cell = (p, k, m) => p.locator(`[data-chm-q=for] .chm-g button[data-k=${k}][data-m="${m}"]`);
  const sum = async p => (await p.locator('[data-chm-sum]').innerText()).replace(/[\u2066-\u2069\u200e\u200f]/g, '');
  const shot = async (p, n) => { assert.doesNotMatch(await p.locator('body').innerText(), /[٠-٩۰-۹]/, 'English digits only');
    assert.equal(await p.evaluate(() => { const e = document.querySelector('.chm'); return document.documentElement.scrollWidth <= innerWidth + 1 && e.scrollWidth <= e.clientWidth + 1; }), true, 'no sideways scroll: ' + n);
    if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await p.screenshot({ path: path.join(SHOTS, n + '.png') }); } };
  const ids = {};
  for (const width of [390, 1280]) {
    const p = await page(ACC, 'accountant', width); await accounts(p);
    const form = async (amount, ref) => { await act(p, 'request'); await p.selectOption('.fc-modal [name=kind]', 'general_expense'); await p.selectOption('.fc-modal [name=category]', 'rent'); await p.selectOption('.fc-modal [name=method]', 'bank');
      await p.fill('.fc-modal [name=amount]', String(amount)); await p.fill('.fc-modal [name=reason]', 'إيجار المركز'); await p.fill('.fc-modal [name=evidence]', ref + width); await p.waitForSelector('.fc-modal [data-chm]'); };
    const send = async () => { await p.click('.fc-modal [type=submit]'); await p.waitForSelector('.fc-modal', { state: 'detached', timeout: 8000 }).catch(async () => { throw new Error('not sent: ' + await p.locator('.fc-modal').innerText()); }); return last(); };
    // no request without its month
    await form(30000, 'R-'); const n0 = await one('select count(*)::int from clinic_finance.requests'); assert.match(await sum(p), /اختار الشهر/); assert.equal(await p.locator('[data-chm-q=charge]').isHidden(), true, 'the second question waits for the first');
    await p.click('.fc-modal [type=submit]'); await p.waitForFunction(() => /عن شهر إيه/.test(document.querySelector('.fc-modal').innerText)); assert.equal(await one('select count(*)::int from clinic_finance.requests'), n0, 'nothing sent');
    // last month, carried by itself
    await month(p, 'for', P).click(); assert.equal(await month(p, 'charge', P).getAttribute('aria-pressed'), 'true', 'set on the same month by itself'); assert.match(await sum(p), new RegExp('الربح بيقل في ' + nm(P))); assert.match(await sum(p), /الفلوس بتخرج يوم الموافقة/); await shot(p, 'ask-' + width);
    let r = await send(); ids[width] = { rent: r.id }; assert.deepEqual([r.payload.month_for, r.payload.month_to, r.payload.month_charge], [P, null, P]);
    // for last month, from this month's revenue
    await form(100, 'O-'); await month(p, 'for', P).click(); await month(p, 'charge', M).click(); assert.match(await sum(p), new RegExp('المصروف عن ' + nm(P) + '، والربح بيقل في ' + nm(M))); r = await send(); ids[width].other = r.id; assert.deepEqual([r.payload.month_for, r.payload.month_charge], [P, M]);
    // several months: this one and the next
    await form(3000, 'T-'); await p.click('[data-chm-q=for] [data-more=from]'); const go = async (k, m) => { for (let i = 0; i < 2 && !(await cell(p, k, m).count()); i++) await p.click('[data-chm-q=for] [data-y="1"]'); await cell(p, k, m).click(); };
    await go('for', M); assert.match(await p.locator('[data-chm-q=for]').innerText(), /لحد شهر/); await go('to', N); assert.match(await sum(p), /2 شهور بيشيل نصيبه 1,500/); assert.equal(await p.locator('[data-chm-q=charge]').isHidden(), true, 'each month carries its share');
    await p.fill('.fc-modal [name=amount]', '5000'); assert.match(await sum(p), /2,500/, 'the share follows the amount'); await shot(p, 'several-' + width); r = await send(); ids[width].several = r.id; assert.deepEqual([r.payload.month_for, r.payload.month_to, r.payload.month_charge], [M, N, null]);
    // «شهر تاني» and the year arrows
    await form(50, 'Y-'); await p.click('[data-chm-q=for] [data-more=for]'); await p.click('[data-chm-q=for] [data-y="-1"]'); assert.match(await p.locator('[data-chm-q=for] .chm-y').innerText(), new RegExp(String(+M.slice(0, 4) - 1))); await p.click('[data-chm-q=for] [data-y="1"]');
    await p.keyboard.press('Escape'); await p.waitForSelector('.fc-modal', { state: 'detached' }); await p.close();
  }

  // ---- the financial manager, «للمراجعة النهاردة»
  for (const width of [390, 1280]) {
    const q = await page(FM, 'financial_manager', width); await q.addScriptTag({ content: R('assets/js/today/today-review-inbox.js') });
    const open = async id => { await q.evaluate(() => window.SSMPDReviewInbox.load(true)); await q.waitForTimeout(250); for (const x of ['[data-tri-fold-toggle]', '[data-tri-grp="requests"]']) { const l = q.locator(x); if (await l.count() && await l.first().getAttribute('aria-expanded') === 'false') await l.first().click(); }
      await q.locator(`[data-tri-do=approve][data-tri-key="fin_request:${id}"]`).first().click(); await q.waitForSelector('.tri-modal [data-chm-effect] .chm-er'); };
    const effect = async () => (await q.locator('[data-chm-effect]').innerText()).replace(/[\u2066-\u2069\u200e\u200f]/g, ''), fmt = n => n.toLocaleString('en-US');
    const before = [await net(P), await net(M)]; await open(ids[width].rent); let t = await effect(); assert.match(t, /الربح بعد الاعتماد/); assert.ok(t.includes(nm(P)) && t.includes(fmt(before[0])) && t.includes(fmt(before[0] - 30000)), t); await shot(q, 'approve-' + width);
    await month(q, 'charge', M).click(); await q.waitForFunction(x => document.querySelector('[data-chm-effect]').innerText.includes(x), nm(M)); t = await effect(); assert.ok(t.includes(fmt(before[1] - 30000)), 'the change is shown before the decision ' + t);
    await q.click('.tri-modal [data-tri-x]'); assert.equal(await q.locator('.tri-modal').count(), 0, '✕'); assert.deepEqual([await net(P), await net(M)], before, 'looking changes nothing');
    await open(ids[width].rent); await q.fill('.tri-modal [name=note]', 'راجعت العقد'); await q.click('.tri-modal [type=submit]'); await q.waitForSelector('.tri-modal', { state: 'detached' });
    assert.deepEqual([await net(P), await net(M)], [before[0] - 30000, before[1]], 'last month carries it, this month stays');
    // the approver moves it to another month
    await open(ids[width].other); await month(q, 'charge', P).click(); await q.fill('.tri-modal [name=note]', 'على شهره'); await q.click('.tri-modal [type=submit]'); await q.waitForSelector('.tri-modal', { state: 'detached' }); assert.deepEqual([await net(P), await net(M)], [before[0] - 30100, before[1]]);
    await q.close();
  }
  // ---- «مراجعة» in the accounts screen, last month closed
  await f.as(FM, 'select public.clinic_finance_close_period($1::date)', [new Date(Date.UTC(+M.slice(0, 4), +M.slice(5, 7) - 1, 0)).toISOString().slice(0, 10)]);
  const a = await page(FM, 'financial_manager', 390); await accounts(a); const id = ids[390].several, rq = (await db.query('select id, kind, amount::float8 amount, reason, evidence, status from clinic_finance.requests where id = $1', [id])).rows;
  await a.evaluate(rq => { window.D.requests = rq; window.D.disbursements = rq; }, rq); await act(a, 'disbursement-review', id); await a.waitForSelector('.fc-modal [data-chm-effect] .chm-er'); assert.equal(await a.locator('.fc-modal .chm-er').count(), 2, 'two months');
  await month(a, 'for', M).click(); assert.equal(await month(a, 'charge', P).isDisabled(), true, 'a closed month is not offered'); assert.match(await month(a, 'charge', P).innerText(), /مقفول/); await shot(a, 'review-closed-390');
  const was = await net(M); await a.selectOption('.fc-modal [name=approval]', 'no'); await a.fill('.fc-modal [name=note]', 'راجع المستند'); await a.click('.fc-modal [type=submit]'); await a.waitForSelector('.fc-modal', { state: 'detached' });
  assert.equal(await one('select status from clinic_finance.requests where id = $1', [id]), 'rejected'); assert.equal(await net(M), was, 'a refusal posts nothing');
  assert.deepEqual(errs, []); await b.close(); console.log('expense month UI: ok');
})().catch(e => { console.error(e); process.exit(1); });
