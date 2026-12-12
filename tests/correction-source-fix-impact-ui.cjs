// ci:fast
// «ابعت للاعتماد» stayed disabled on «مصدر الحجز» (owner 2026-12-09, visit 464: «زرار الاعتماد مش ناشط ليه؟»). Real finance-corrections.js +
// the page stylesheets in Chromium, the super admin, 390 and 1280. The fake server answers 'impact' like the real one
// (clinic_reception.correction_impact 'source_fix' looks the booking up by subject_id → «الزيارة مش موجودة» without it):
//   · choosing «مصدر الحجز» sends subject_id = the report's booking → the impact shows (no «الزيارة مش موجودة»);
//   · the «المريض ليه فلوس زيادة» choice is really hidden when nothing comes back (CSS display:grid used to beat [hidden]) and shows for a refund case;
//   · reason + new source → «ابعت للاعتماد» enabled → 'prepare' with {id, correction:'source_fix', source, reason, subject_id};
//   · ✕ closes the window.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), AP = 'a0000000-0000-4000-8000-000000000464', INV = 'i0000000-0000-4000-8000-000000000001';
const CSS = ['styles', 'dashboard-theme', 'dashboard-glass', 'accounting-corrections'];
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const [W, H] of [[390, 844], [1280, 800]]) {
      const page = await browser.newPage({ viewport: { width: W, height: H } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://cf.test/**', r => { const u = new URL(r.request().url()).pathname; if (u === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><div id="host"></div></body></html>' });
        const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ path: f }); });
      await page.goto('https://cf.test/');
      for (const c of CSS) if (fs.existsSync(path.join(ROOT, 'assets/css', c + '.css'))) await page.addStyleTag({ url: '/assets/css/' + c + '.css' });
      await page.evaluate(([AP, INV]) => {
        window.calls = [];
        const row = { id: 'r464', kind: 'source', description: 'بدل واتساب لترشيح من الدكتورة', status: 'open', reported_at: '2026-12-09T18:00:00Z', reported_by: 'استقبال',
          appointment_id: AP, visit_no: 464, patient: 'مريض تجريبي', file_no: 'F-464', doctor: 'د. تجريبي', service: 'جلسة', amount: 800, can_prepare: true, can_decide: false, can_close: true };
        window.SSMPDAuth = { currentAdmin: { id: 'me', role: 'super_admin' } }; window.SSMPDRoles = { rolesOf: a => [a.role] };
        window.SSMPDToast = { show() {} }; window.SSMPDFinanceControls = { panel: () => '' };
        const server = (a) => { const p = a.p_payload || {};
          if (a.p_action === 'list') return { counts: { new: 1, pending: 0, refund: 0, done: 0 }, rows: p.group === 'new' ? [row] : [] };
          if (a.p_action === 'context') return { age_days: 0, source: 'whatsapp', source_label: 'واتساب', credit: 0, invoices: [{ id: INV, description: 'جلسة', amount: 800, paid: 800, executed: true }], receipts: [] };
          if (a.p_action === 'impact') {
            if (p.correction === 'source_fix') { if (p.subject_id !== AP) return new Error('الزيارة مش موجودة');
              return { kind: 'source_fix', source_from: 'whatsapp', source_to: p.source, credit: 0, drawer: 0, lines: [{ key: 'source', label: 'مصدر الحجز', before: 'واتساب', after: p.source }, { key: 'drawer', label: 'الخزنة', change: 0 }] }; }
            if (p.correction === 'credit_note') return { kind: 'credit_note', credit: 300, drawer: 0, lines: [{ key: 'credit', label: 'رصيد المريض', change: 300 }] };
            return { kind: p.correction, credit: 0, drawer: 0, lines: [] }; }
          if (a.p_action === 'prepare') return { id: 'r464', status: 'sent', needs_owner: false };
          return null; };
        window.SSMPDDb = { client: { rpc: (fn, a) => { window.calls.push([fn, JSON.parse(JSON.stringify(a))]); const r = server(a); return Promise.resolve(r instanceof Error ? { error: { message: r.message } } : { data: r }); } } };
      }, [AP, INV]);
      for (const f of ['assets/js/reception/reception-error-report.js', 'assets/js/finance/finance-corrections.js']) await page.addScriptTag({ path: path.join(ROOT, f) });
      await page.evaluate(() => { const h = document.getElementById('host'); h.innerHTML = window.SSMPDFinanceControls.panel('corrections', {}, {}); });
      await page.waitForSelector('[data-cr-edit]'); await page.click('[data-cr-edit]');
      const win = page.locator('[data-cr-win]'); await win.waitFor();
      assert.equal(await win.locator('[name=cr-fix]:checked').getAttribute('value'), 'source_fix', 'suggested from the «مصدر» report');
      await page.waitForSelector('[data-cr-win] [data-cr-impact]');
      assert.equal(await win.locator('[data-cr-imp-err]').count(), 0, W + ': no «الزيارة مش موجودة»');
      const imp = await page.evaluate(() => window.calls.filter(c => c[1].p_action === 'impact').pop()[1].p_payload);
      assert.equal(imp.subject_id, 'a0000000-0000-4000-8000-000000000464', 'impact gets the report booking');
      assert.equal(await win.locator('[data-cr-settle]').isVisible(), false, W + ': «فلوس زيادة» hidden — nothing comes back');
      const send = win.locator('[data-cr-send]'); assert.equal(await send.isDisabled(), true, 'reason missing');
      await win.locator('[data-cr-source]').selectOption({ index: 0 }); await page.waitForTimeout(60);
      const src = await win.locator('[data-cr-source]').inputValue();
      await win.locator('[data-cr-why]').fill('المريض جاي بترشيح من الدكتورة مش من واتساب');
      await page.waitForFunction(() => !document.querySelector('[data-cr-send]').disabled);
      await send.click(); await page.waitForTimeout(80);
      const prep = await page.evaluate(() => window.calls.filter(c => c[1].p_action === 'prepare').pop()[1].p_payload);
      assert.deepEqual(prep, { id: 'r464', correction: 'source_fix', reason: 'المريض جاي بترشيح من الدكتورة مش من واتساب', source: src, subject_id: 'a0000000-0000-4000-8000-000000000464' });
      // the settle choice really shows when money comes back
      await page.evaluate(() => { window.SSMPDFinanceCorrections._state.group = 'new'; return window.SSMPDFinanceCorrections.load(document.querySelector('[data-corrections]')); });
      await page.click('[data-cr-edit]'); await win.waitFor();
      await win.locator('[name=cr-fix][value="credit_note"]').check(); await win.locator('[data-cr-amount]').fill('300');
      await page.waitForFunction(() => { const s = document.querySelector('[data-cr-settle]'); return s && !s.hidden; });
      assert.equal(await win.locator('[data-cr-settle]').isVisible(), true, 'refund case: choose credit / refund');
      await win.locator('[name=cr-fix][value="source_fix"]').check(); await page.waitForSelector('[data-cr-win] [data-cr-impact]');
      assert.equal(await win.locator('[data-cr-settle]').isVisible(), false, 'back to source fix: hidden again');
      await win.locator('[data-cr-x]').click(); assert.equal(await page.locator('[data-cr-win]').count(), 0, '✕ closes');
      assert.deepEqual(errors, [], W + ': page errors');
      await page.close();
    }
    console.log('PASS correction «مصدر الحجز» (390 / 1280): impact gets the report booking (no «الزيارة مش موجودة»), «فلوس زيادة» really hidden unless money comes back, «ابعت للاعتماد» enables → prepare with the exact payload, ✕.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
