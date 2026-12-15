// ci:fast
// «خدمة اتاخدت ونُسيت» (mig 20261215540000) — real assets/js/finance/finance-corrections.js + reception/reception-late-add.js + the drawer
// row, in Chromium with the page stylesheets; the fake server answers like the real RPCs (rules in tests/correction-late-add-sql.cjs + the
// live dry-run). Rule 9, each step as its REAL role in live mode:
//   · ACCOUNTANT: «افتح وعدّل» → «خدمة اتاخدت ونُسيت» → service (searchable — typing filters, rule 12) + qty + doctor (required) → the impact
//     → reason → «ابعت للاعتماد» → 'prepare' {correction:'late_add', subject_id, qty, provider_id, reason}; a service already on the visit
//     needs «اتعملت مرة تانية» before the button enables (again:'true').
//   · FINANCIAL MANAGER: «راجع واعتمد» on the sent report shows «مفيش قيد بيتعمل» → note → «اعتماد» → 'decide'.
//   · RECEPTION: «إجراءات سريعة» → «ضيف الخدمة اللي اتنست» → the approved one → «افتح الزيارة وضيفها» → 'reopen' {id}; pending has no button;
//     search by typing filters the list.
// ✕ closes every window (rule 10). 390 + 1280 nothing sideways. SHOTS=dir writes 1440/1024/390.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = process.env.SHOTS || '';
const CSS = ['styles', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'accounting-corrections'];
const SVC = [{ id: 's1', name: 'كشف', price: 300 }, { id: 's2', name: 'تركيب محلول', price: 150 }, { id: 's3', name: 'جلسة علاج طبيعي', price: 400 }];
const PRV = [{ id: 'd1', name: 'د. تجريبي', department: 'باطنة' }, { id: 'd2', name: 'د. تجريبية', department: 'طوارئ' }];
async function page(browser, W, H, role) {
  const p = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [];
  p.on('pageerror', e => errors.push(e.message)); p.errors = errors;
  await p.route('https://cf.test/**', r => { const u = new URL(r.request().url()).pathname; if (u === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body class="calm"><div id="host"></div></body></html>' });
    const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ path: f }); });
  await p.goto('https://cf.test/');
  for (const c of CSS) if (fs.existsSync(path.join(ROOT, 'assets/css', c + '.css'))) await p.addStyleTag({ url: '/assets/css/' + c + '.css' });
  await p.evaluate(([role, SVC, PRV]) => {
    window.calls = []; window.toasts = [];
    const rows = {
      open: { id: 'r1', kind: 'service', description: 'المريض عمل محلول واتنسى يتسجل', status: 'open', reported_at: '2026-12-14T18:00:00Z', reported_by: 'استقبال', appointment_id: 'a1',
        visit_no: 501, patient: 'مريض تجريبي', file_no: 'F-501', doctor: 'د. تجريبي', service: 'كشف', amount: 300, can_prepare: role === 'accountant', can_decide: false, can_close: role === 'accountant' },
      sent: { id: 'r2', kind: 'service', description: 'محلول اتنسى', status: 'sent', correction_kind: 'late_add', handled_by: 'محاسب', reason: 'اتنسى المحلول', reported_by: 'استقبال',
        reported_at: '2026-12-14T18:00:00Z', appointment_id: 'a2', visit_no: 502, patient: 'مريض تجريبي 2', impact: { credit: 0, lines: [{ key: 'add', label: 'خدمة هتتضاف: تركيب محلول', change: 150 },
        { key: 'how', label: 'إزاي', note: 'بعد الاعتماد الاستقبال يدوس «ضيف الخدمة اللي اتنست» وينفّذها' }] }, can_prepare: false, can_decide: role === 'financial_manager', can_close: false } };
    window.SSMPDAuth = { currentAdmin: { id: 'me', role } }; window.SSMPDRoles = { rolesOf: a => [a.role], hasAnyRole: (a, l) => l.indexOf(role) >= 0, hasRole: (a, r) => r === role, canSeeTab: () => true };
    window.SSMPDToast = { show: (m, k) => window.toasts.push([m, k]) }; window.SSMPDFinanceControls = { panel: () => '' };
    window.SSMPDReception = { workspace: () => 'ws-live', ctx: () => ({ workspace: 'ws-live', data: {} }) };
    const LIST = [{ id: 'q1', status: 'approved', patient: 'مريض تجريبي', file_no: 'F-501', service: 'تركيب محلول', qty: 1, provider: 'د. تجريبية', reason: 'اتنسى المحلول' },
      { id: 'q2', status: 'pending', patient: 'مريض تاني', file_no: 'F-777', service: 'كشف', qty: 2, reason: 'اتنسى' }];
    const server = (fn, a) => { const p = a.p_payload || {};
      if (fn === 'clinic_reception_late_add') { if (a.p_workspace !== 'ws-live') return new Error('workspace'); if (a.p_action === 'list') return LIST; if (a.p_action === 'reopen') return { id: p.id, visit_id: 'v1', service_id: 's2' }; return null; }
      if (a.p_action === 'list') return { counts: { new: 1, pending: 1, refund: 0, done: 0 }, rows: p.group === 'new' ? [rows.open] : p.group === 'pending' ? [rows.sent] : [] };
      if (a.p_action === 'context') return { age_days: 2, invoices: [{ id: 'i1', description: 'كشف', amount: 300, paid: 300, executed: true }], receipts: [],
        late_add_catalog: { services: SVC, providers: PRV }, late_add_visit_open: false, late_add_on_visit: ['s1'] };
      if (a.p_action === 'impact') { if (p.correction !== 'late_add') return { credit: 0, lines: [] }; const s = SVC.find(x => x.id === p.subject_id); if (!s) return new Error('اختار الخدمة من القايمة');
        const q = Number(p.qty || 1); return { kind: 'late_add', credit: 0, total: s.price * q, lines: [{ key: 'add', label: 'خدمة هتتضاف: ' + s.name + (q > 1 ? ' × ' + q : ''), change: s.price * q }, { key: 'how', label: 'إزاي', note: 'بعد الاعتماد الاستقبال ينفّذها' }] }; }
      if (a.p_action === 'prepare') return { id: p.id, status: 'sent', needs_owner: false };
      if (a.p_action === 'decide') return { id: 'q1', status: 'approved' };
      return null; };
    window.SSMPDDb = { client: { rpc: (fn, a) => { window.calls.push([fn, a.p_action, JSON.parse(JSON.stringify(a.p_payload || {}))]); const r = server(fn, a); return Promise.resolve(r instanceof Error ? { error: { message: r.message } } : { data: r }); } } };
  }, [role, SVC, PRV]);
  for (const f of ['assets/js/select-search.js', 'assets/js/finance/finance-corrections.js', 'assets/js/reception/reception-drawer.js', 'assets/js/reception/reception-late-add.js'])
    if (fs.existsSync(path.join(ROOT, f))) await p.addScriptTag({ path: path.join(ROOT, f) });
  return p;
}
const sideways = p => p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1);
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const [W, H] of (SHOTS ? [[1440, 900], [1024, 800], [390, 844]] : [[390, 844], [1280, 800]])) {
      /* ---- the accountant files it ---- */
      let p = await page(browser, W, H, 'accountant');
      await p.evaluate(() => { document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await p.waitForSelector('[data-cr-edit]'); await p.click('[data-cr-edit]');
      const win = p.locator('[data-cr-win]'); await win.waitFor();
      await win.locator('[name=cr-fix][value=late_add]').check();
      await win.locator('[data-cr-subject]').waitFor({ state: 'attached' });
      assert.equal(await win.locator('[data-cr-subject] option').count(), 4, 'the catalog (+ «اختار»)');
      assert.match(await win.locator('[data-cr-subject] option[value=s1]').textContent(), /متسجّلة على الزيارة/);
      const q = win.locator('[data-cr-fields] [data-ss-q]').first();
      assert.ok(await q.count(), 'the service list has search by typing (rule 12)'); { await q.fill('محلول'); const vis = await win.locator('[data-cr-subject] option').evaluateAll(o => o.filter(x => !x.hidden && x.value).map(x => x.value)); assert.deepEqual(vis, ['s2'], 'typing filters (rule 12)'); await q.fill(''); }
      await win.locator('[data-cr-subject]').selectOption('s2');
      await win.locator('[data-cr-qty]').fill('2'); await win.locator('[data-cr-qty]').dispatchEvent('change');
      await win.locator('[data-cr-impact]').waitFor(); assert.match(await win.locator('[data-cr-impact]').textContent(), /تركيب محلول × 2/);
      await win.locator('[data-cr-why]').fill('المريض ركّب محلول واتنسى'); await win.locator('[data-cr-why]').dispatchEvent('input');
      assert.equal(await win.locator('[data-cr-send]').isDisabled(), true, 'the doctor is required');
      await win.locator('[data-cr-provider]').selectOption('d2');
      await p.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      // a service already on the visit → «اتعملت مرة تانية» required
      await win.locator('[data-cr-subject]').selectOption('s1'); await p.waitForTimeout(50);
      assert.equal(await win.locator('[data-cr-again-box]').isHidden(), false); await win.locator('[data-cr-provider]').selectOption('d2');
      await p.waitForTimeout(80); assert.equal(await win.locator('[data-cr-send]').isDisabled(), true, 'needs the tick');
      await win.locator('[data-cr-again]').check(); await p.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      await win.locator('[data-cr-subject]').selectOption('s2'); await win.locator('[data-cr-provider]').selectOption('d2'); await p.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      assert(await sideways(p), 'nothing sideways @' + W); if (SHOTS) await p.screenshot({ path: SHOTS + '/late-add-accountant-' + W + '.png' });
      await win.locator('[data-cr-send]').click(); await p.waitForFunction(() => calls.some(c => c[1] === 'prepare'));
      const prep = (await p.evaluate(() => calls.filter(c => c[1] === 'prepare')))[0][2];
      assert.deepEqual([prep.correction, prep.subject_id, prep.qty, prep.provider_id, prep.reason, prep.again], ['late_add', 's2', '2', 'd2', 'المريض ركّب محلول واتنسى', undefined]);
      await p.waitForFunction(() => !document.querySelector('[data-cr-win]'));
      // ✕ closes (rule 10)
      await p.waitForSelector('[data-cr-group]'); await p.evaluate(() => { document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); window.SSMPDFinanceCorrections._state.group = 'new'; });
      await p.waitForSelector('[data-cr-edit]'); await p.click('[data-cr-edit]'); await p.locator('[data-cr-win]').waitFor(); await p.click('[data-cr-x]'); assert.equal(await p.locator('[data-cr-win]').count(), 0);
      assert.deepEqual(p.errors, []); await p.close();

      /* ---- the financial manager approves ---- */
      p = await page(browser, W, H, 'financial_manager');
      await p.evaluate(() => { window.SSMPDFinanceCorrections._state.group = 'pending'; document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await p.waitForSelector('[data-cr-decide]'); await p.click('[data-cr-decide]'); const dw = p.locator('[data-cr-win]'); await dw.waitFor();
      assert.match(await dw.textContent(), /مفيش قيد بيتعمل/); assert.equal(await dw.locator('.cr-hint').count(), 0, 'no «القيود بتتعمل» line for late_add');
      assert.equal(await dw.locator('[data-cr-approve]').isDisabled(), true);
      await dw.locator('[data-cr-dnote]').fill('تمام'); await dw.locator('[data-cr-dnote]').dispatchEvent('input');
      if (SHOTS) await p.screenshot({ path: SHOTS + '/late-add-approve-' + W + '.png' });
      await dw.locator('[data-cr-approve]').click(); await p.waitForFunction(() => calls.some(c => c[1] === 'decide'));
      assert.deepEqual((await p.evaluate(() => calls.filter(c => c[1] === 'decide')))[0][2], { id: 'r2', approve: true, note: 'تمام' });
      assert.deepEqual(p.errors, []); await p.close();

      /* ---- the reception executes it ---- */
      p = await page(browser, W, H, 'reception');
      await p.evaluate(() => window.SSMPDReceptionDrawer.want()); const row = p.locator('[data-rd-go="lateadd"]');
      assert.equal(await row.count(), 1); assert.match(await row.textContent(), /ضيف الخدمة اللي اتنست/);
      await row.click(); await p.waitForSelector('[data-lad-item="q1"]');
      assert.match(await p.textContent('[data-lad-item="q1"]'), /اتعتمد — افتح الزيارة وضيفها/);
      assert.equal(await p.locator('[data-lad-item="q2"] [data-lad-go]').count(), 0, 'pending: no button');
      await p.fill('[data-lad-q]', 'F-777'); assert.equal(await p.locator('[data-lad-item]').count(), 1); assert.equal(await p.locator('[data-lad-item="q2"]').count(), 1); await p.fill('[data-lad-q]', '');
      assert(await sideways(p), 'nothing sideways @' + W); if (SHOTS) await p.screenshot({ path: SHOTS + '/late-add-reception-' + W + '.png' });
      await p.click('[data-lad-go="q1"]'); await p.waitForFunction(() => calls.some(c => c[1] === 'reopen'));
      assert.deepEqual((await p.evaluate(() => calls.filter(c => c[1] === 'reopen')))[0][2], { id: 'q1' });
      await p.waitForFunction(() => toasts.some(t => /الزيارة اتفتحت/.test(t[0]))); assert.match((await p.evaluate(() => toasts.map(t => t[0]).join(' '))), /تركيب محلول/);
      await p.click('[data-lad-close]'); assert.equal(await p.locator('[data-lad]').count(), 0, '✕ closes');
      await p.evaluate(() => window.SSMPDLateAdd.open()); await p.keyboard.press('Escape'); assert.equal(await p.locator('[data-lad]').count(), 0, 'Esc closes');
      assert.deepEqual(p.errors, []); await p.close();
    }
    console.log('PASS late_add UI: accountant files (searchable service, qty, doctor required, duplicate tick) → FM approves (no posting note) → reception re-opens; ✕ / Esc; 390 + 1280');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
