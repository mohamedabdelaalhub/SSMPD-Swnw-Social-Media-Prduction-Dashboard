// ci:fast
// «تعديل عدد الجلسات» (mig 20261215550000) — real assets/js/finance/finance-corrections.js in Chromium with the page stylesheets, as the
// ACCOUNTANT (rule 9; the fake server answers like the real wrapper — rules in tests/correction-qty-change-sql.cjs + the live dry-run):
// the line picker, the correct count, fewer (money back → «رصيد / يترجع» required), the same count refused, more (late_add of the
// difference), «ابعت للاعتماد» payload, ✕ (rule 10). 390 + 1280 nothing sideways. SHOTS=dir writes 1440/1024/390.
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
        late_add_catalog: { services: SVC, providers: PRV }, late_add_visit_open: false, late_add_on_visit: ['s1'],
        qty_lines: [{ id: 'i1', description: 'جلسة علاج طبيعي', quantity: 3, unit: 200, doctor: 'د. تجريبي', pending: false }, { id: 'i2', description: 'كشف', quantity: 1, unit: 300, pending: true }] };
      if (a.p_action === 'impact' && p.correction === 'qty_change') { const to = Number(p.qty_to); if (!(to >= 1)) return new Error('اكتب العدد الصح'); if (to === 3) return new Error('العدد الصح زي المسجّل (3)');
        const qty = { key: 'qty', label: 'عدد الجلسات (جلسة علاج طبيعي)', before: '3', after: String(to), note: '3 ← ' + to + (to < 3 ? ' — الفرق بيرجع للمريض بـ«تخفيض السعر»' : ' — الزيادة بيضيفها الاستقبال بعد الاعتماد') };
        return to < 3 ? { via: 'credit_note', credit: 200 * (3 - to), lines: [qty, { key: 'invoice', label: 'فاتورة المريض', before: 600, after: 600 - 200 * (3 - to) }, { key: 'credit', label: 'رصيد المريض', change: 200 * (3 - to) }] }
          : { via: 'late_add', credit: 0, lines: [qty, { key: 'add', label: 'خدمة هتتضاف: جلسة علاج طبيعي × ' + (to - 3) + ' (سعر القائمة)', change: 200 * (to - 3) }] }; }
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
      const p = await page(browser, W, H, 'accountant');
      await p.evaluate(() => { document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await p.waitForSelector('[data-cr-edit]'); await p.click('[data-cr-edit]');
      const win = p.locator('[data-cr-win]'); await win.waitFor();
      await win.locator('[name=cr-fix][value=qty_change]').check();
      await win.locator('[data-cr-subject]').waitFor({ state: 'attached' });
      assert.deepEqual(await win.locator('[data-cr-subject] option').evaluateAll(o => o.map(x => x.value)), ['i1'], 'a line with a pending correction is not offered');
      assert.match(await win.locator('[data-cr-subject] option[value=i1]').textContent(), /3 جلسة/);
      assert.equal(await win.locator('[data-cr-impact]').count(), 0, 'no impact before the count');
      /* fewer: 3 → 2 → credit 200 → «فلوس زيادة» choice required */
      await win.locator('[data-cr-qty-to]').fill('2'); await win.locator('[data-cr-qty-to]').dispatchEvent('change');
      await win.locator('[data-cr-impact]').waitFor(); assert.match(await win.locator('[data-cr-impact]').textContent(), /3 ← 2/);
      await win.locator('[data-cr-why]').fill('المريض عمل جلستين بس'); await win.locator('[data-cr-why]').dispatchEvent('input');
      assert.equal(await win.locator('[data-cr-settle]').isHidden(), false, 'money back → credit or refund'); assert.equal(await win.locator('[data-cr-send]').isDisabled(), true);
      await win.locator('[name=cr-settle][value=credit]').check(); await p.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      /* the same count → the server message, no send */
      await win.locator('[data-cr-qty-to]').fill('3'); await win.locator('[data-cr-qty-to]').dispatchEvent('change');
      await win.locator('[data-cr-imp-err]').waitFor(); assert.match(await win.locator('[data-cr-imp-err]').textContent(), /زي المسجّل/); assert.equal(await win.locator('[data-cr-send]').isDisabled(), true);
      /* more: 3 → 5 → late_add of 2, no money back */
      await win.locator('[data-cr-qty-to]').fill('5'); await win.locator('[data-cr-qty-to]').dispatchEvent('change');
      await p.waitForFunction(() => /× 2/.test((document.querySelector('[data-cr-impact]') || {}).textContent || ''));
      assert.equal(await win.locator('[data-cr-settle]').isHidden(), true); await p.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      assert(await sideways(p), 'nothing sideways @' + W); if (SHOTS) await p.screenshot({ path: SHOTS + '/qty-change-accountant-' + W + '.png' });
      await win.locator('[data-cr-send]').click(); await p.waitForFunction(() => calls.some(c => c[1] === 'prepare'));
      const prep = (await p.evaluate(() => calls.filter(c => c[1] === 'prepare')))[0][2];
      assert.deepEqual([prep.correction, prep.subject_id, prep.qty_to, prep.reason, prep.settle], ['qty_change', 'i1', '5', 'المريض عمل جلستين بس', undefined], 'no money-back choice sent when nothing comes back');
      await p.waitForFunction(() => !document.querySelector('[data-cr-win]'));
      /* ✕ closes (rule 10) */
      await p.evaluate(() => { window.SSMPDFinanceCorrections._state.group = 'new'; document.getElementById('host').innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await p.waitForSelector('[data-cr-edit]'); await p.click('[data-cr-edit]'); await p.locator('[data-cr-win]').waitFor(); await p.click('[data-cr-x]'); assert.equal(await p.locator('[data-cr-win]').count(), 0);
      assert.deepEqual(p.errors, []); await p.close();
    }
    console.log('PASS qty_change UI (accountant, 390 + 1280): «تعديل عدد الجلسات» → executed lines only (pending one hidden), fewer → money-back choice required, same count → server message, more → late_add impact, prepare payload, ✕');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
