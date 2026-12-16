// ci:fast
// «ربط الحجوزات بإعلان» (owner 2026-12-13): the real reception-ad-code-fix.js + reception-workspace.css, mocked rpc, as reception (one booking, last 7 days) and general_manager
// (bulk, wide periods), 1440 + 390: the button next to «حجز موعد», search by typing (sends q), period / source / no-code filters, blocked rows disabled with the reason, one pick for
// reception / many for the manager, «اعمل ليد» disabled for more than one, code + reason required, «معاينة» then «نفّذ» (token sent), the history dialog, ✕ / back / Esc / outside close.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://adc2.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main><div class="rx-actions"><button type="button" data-rx-action="book">حجز موعد</button></div></main></body></html>' });
      const f = path.resolve('.' + u.pathname); if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://adc2.test/');
  await page.addStyleTag({ url: '/assets/css/reception-workspace.css' });
  await page.evaluate(role => {
    window.calls = []; window.toasts = [];
    const day = n => new Date(Date.now() - n * 864e5).toISOString();
    window.rows = [
      { appointment_id: 'a1', starts_at: day(2), status: 'booked', source: 'unknown', code_typed: null, matched: null, campaign_name: null, has_lead: false, patient: 'مريض ١', file_no: 'F-1', doctor: 'د. أ', service: 'كشف', blocked: null },
      { appointment_id: 'a2', starts_at: day(1), status: 'booked', source: 'ad', code_typed: 'PHY2', matched: false, campaign_name: null, has_lead: false, patient: 'مريض ٢', file_no: 'F-2', doctor: 'د. ب', service: 'ليزر', blocked: null },
      { appointment_id: 'a3', starts_at: day(3), status: 'booked', source: 'vezeeta', code_typed: null, matched: null, campaign_name: null, has_lead: false, patient: 'مريض ٣', file_no: 'F-3', doctor: 'د. ج', service: 'كشف', blocked: 'مصدره بيأثر على الحسابات — استخدم «تصحيح المصدر»' }];
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } }; window.SSMPDToast = { show: m => toasts.push(m) };
    window.SSMPDRoles = { rolesOf: a => [a.role] };
    window.SSMPDDb = { client: { rpc: (name, args) => {
      calls.push([name, args.p_action, JSON.parse(JSON.stringify(args.p_payload))]);
      const a = args.p_action, p = args.p_payload;
      if (a === 'list') return Promise.resolve({ data: { rows: rows.filter(r => !p.q || r.patient.includes(p.q)), manager: role !== 'reception' } });
      if (a === 'preview') return Promise.resolve({ data: { token: 'tok-1', matched: p.code.toLowerCase() === 'phy1', campaign_name: 'PHY1 | علاج طبيعي', counts: { change: p.appointment_ids.length, skip: 0, lead_link: p.lead_mode === 'link' ? 1 : 0, lead_create: p.lead_mode === 'create' ? 1 : 0 }, rows: p.appointment_ids.map(id => ({ id, action: 'change', lead: 'none' })) } });
      if (a === 'apply') return Promise.resolve({ data: { counts: { change: p.appointment_ids.length, skip: 0, lead_link: 0, lead_create: 0 }, rows: [] } });
      if (a === 'history') return Promise.resolve({ data: { rows: [{ at: day(0), by: 'استقبال', old_source: 'unknown', old_code: null, new_code: 'PHY1', matched: true, reason: 'اختبار', bulk: false }] } });
      return Promise.resolve({ data: {} });
    } } };
  }, role);
  await page.addScriptTag({ path: 'assets/js/reception/reception-ad-code-fix.js' });
  if (role === 'designer') { await page.waitForTimeout(400); return { page, errors }; }
  await page.waitForSelector('[data-adc-open]');
  return { page, errors };
}
const rpcs = (page, a) => page.evaluate(a => calls.filter(c => c[1] === a), a);
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const [width, role] of [[1440, 'reception'], [390, 'reception'], [1440, 'general_manager']]) {
      const mgr = role === 'general_manager', tag = role + '@' + width;
      const { page, errors } = await open(browser, width, role);
      await page.locator('[data-adc-open]').click(); await page.waitForSelector('.adc-row');
      assert.equal(await page.locator('.adc-row').count(), 3);
      assert.equal(await page.locator('[data-adc-period]').count(), mgr ? 4 : 1, 'wide periods only for the manager ' + tag);
      assert.equal(await page.locator('[data-adc-pick="a3"]').isDisabled(), true, 'blocked row disabled'); assert.match(await page.locator('.adc-row.is-off').innerText(), /تصحيح المصدر/);
      assert.match(await page.locator('.adc-row').nth(1).innerText(), /كود غير معروف[\s\S]*PHY2/);
      assert.equal(await page.locator('[data-adc-pick="a1"]').getAttribute('type'), mgr ? 'checkbox' : 'radio');
      // search sends q
      await page.locator('[data-adc-q]').fill('مريض ٢'); await page.waitForFunction(() => calls.some(c => c[1] === 'list' && c[2].q === 'مريض ٢'));
      await page.waitForFunction(() => document.querySelectorAll('.adc-row').length === 1); await page.locator('[data-adc-q]').fill(''); await page.waitForFunction(() => document.querySelectorAll('.adc-row').length === 3);
      // preview needs a pick, a code and a reason
      assert.equal(await page.locator('[data-adc-preview]').isDisabled(), true);
      await page.locator('[data-adc-pick="a1"]').check(); await page.locator('[data-adc-preview]').click(); assert.match(await page.locator('[data-adc-msg]').innerText(), /اكتب كود الإعلان/);
      await page.fill('[data-adc-code]', 'phy1'); await page.locator('[data-adc-preview]').click(); assert.match(await page.locator('[data-adc-msg]').innerText(), /السبب/);
      assert.equal((await rpcs(page, 'preview')).length, 0, 'nothing sent before the form is complete');
      await page.fill('[data-adc-reason]', 'المريض قال من الإعلان'); await page.locator('[data-adc-preview]').click(); await page.waitForSelector('[data-adc-prev]');
      let pv = (await rpcs(page, 'preview'))[0][2]; assert.deepEqual(pv, { appointment_ids: ['a1'], code: 'phy1', lead_mode: 'none' });
      assert.match(await page.locator('[data-adc-prev]').innerText(), /المعاينة[\s\S]*لقيناه[\s\S]*1 حجز هيتغيّر/); assert.equal((await rpcs(page, 'apply')).length, 0, 'preview does not apply');
      await page.locator('[data-adc-edit]').click(); assert.equal(await page.locator('[data-adc-prev]').count(), 0);
      assert.equal(await page.inputValue('[data-adc-code]'), 'phy1', 'the form keeps what was typed');
      await page.locator('[data-adc-preview]').click(); await page.waitForSelector('[data-adc-prev]'); await page.locator('[data-adc-apply]').click();
      await page.waitForFunction(() => calls.some(c => c[1] === 'apply'));
      assert.deepEqual((await rpcs(page, 'apply'))[0][2], { appointment_ids: ['a1'], code: 'phy1', lead_mode: 'none', reason: 'المريض قال من الإعلان', token: 'tok-1' });
      assert.equal(await page.evaluate(() => toasts.length), 1); assert.equal(await page.locator('[data-adc-prev]').count(), 0, 'form reset after apply');
      // reception picks ONE; the manager can pick many and «اعمل ليد» turns off
      await page.locator('[data-adc-pick="a1"]').check(); await page.locator('[data-adc-pick="a2"]').check();
      assert.equal(await page.locator('[data-adc-pick]:checked').count(), mgr ? 2 : 1, 'reception: one pick only ' + tag);
      if (mgr) assert.equal(await page.locator('input[name="adc-lead"][value="create"]').isDisabled(), true, 'create needs one booking');
      // history dialog
      await page.locator('[data-adc-hist="a2"]').click(); await page.waitForSelector('.adc-hist'); assert.match(await page.locator('.adc-hist').innerText(), /PHY1[\s\S]*اختبار/);
      await page.locator('[data-adc-hx]').click(); assert.equal(await page.locator('.adc-hist').count(), 0, '✕ closes the history');
      await page.locator('[data-adc-hist="a2"]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.adc-hist').count(), 0); assert.equal(await page.locator('.adc-modal').count(), 1, 'Esc closes the top window only');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no overflow ' + tag);
      if (process.env.SHOT) { await page.locator('[data-adc-pick="a1"]').check(); await page.fill('[data-adc-code]', 'PHY1'); await page.fill('[data-adc-reason]', 'تصحيح'); await page.locator('[data-adc-preview]').click(); await page.waitForSelector('[data-adc-prev]'); await page.screenshot({ path: process.env.SHOT + '/ad-code-fix-' + role + '-' + width + '.png' }); }
      await page.locator('[data-adc-back]').click(); assert.equal(await page.locator('.adc-modal').count(), 0, 'back closes');
      await page.locator('[data-adc-open]').click(); await page.locator('[data-adc-close]').click(); assert.equal(await page.locator('.adc-modal').count(), 0, '✕ closes');
      await page.locator('[data-adc-open]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.adc-modal').count(), 0, 'Esc closes');
      await page.locator('[data-adc-open]').click(); await page.mouse.click(2, 2); assert.equal(await page.locator('.adc-modal').count(), 0, 'outside closes');
      assert(!errors.length, errors.join('\n')); await page.close();
    }
    { const { page } = await open(browser, 1440, 'designer'); assert.equal(await page.locator('[data-adc-open]').count(), 0, 'no button for other roles'); }
    console.log('PASS ad code fix UI (reception one booking / general_manager bulk @1440/390): button, search, filters, blocked rows, one vs many picks, required code + reason, preview then apply with the token, history, ✕ / back / Esc / outside.');
  } catch (e) { throw e; } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
