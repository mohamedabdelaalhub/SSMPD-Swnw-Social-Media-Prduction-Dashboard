// ci:fast
// Owner 2026-12-11 («عايز اوبشن فيها رفض الطلب. وكمان في زرار التفاصيل متكرر … شيل واحد منهم وخليه رفض»). Real app (every script /
// stylesheet of index.html), fake backend, super admin, 1280 and 390 wide. In the orange bar's window a reception error report card shows
// «افتح وعدّل» · «رفض» · «تفاصيل» — each ONCE (the duplicate «تفاصيل» is gone). «تفاصيل» still opens the details. «رفض» opens the decision
// window (✕, «اللي هيحصل: … مفيش غلطة», mandatory reason) and sends the accounts' EXISTING «مفيش غلطة» close
// (clinic_finance_corrections 'close' {id, workspace_id, note}); the report leaves the list and the count drops. The reporter's own report
// shows «بلاغك» with no «رفض». The same card in «تشغيل اليوم» uses the same item html. AR_SHOTS=<dir> saves screenshots of the window.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const SHOTS = process.env.AR_SHOTS || '', WS = '11111111-1111-4111-8111-111111111111';
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const [W, H] of [[1280, 800], [390, 844]]) {
      const phone = W < 500, ctx = await browser.newContext({ viewport: { width: W, height: H }, isMobile: phone, hasTouch: phone, deviceScaleFactor: SHOTS ? 2 : 1 }), page = await ctx.newPage(), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
      await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
      await page.addInitScript(WS => {
        const now = Date.now(), ago = m => new Date(now - m * 60000).toISOString();
        const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'محمد', role: 'super_admin', active: true, created_at: ago(0), has_archive_access: true };
        const rep = (id, kind, no, why, by, mine) => ({ source: 'error_report', id, kind, workspace_id: WS, amount: 1000, visit_no: no, patient: 'مريض تجريبي ' + no, doctor: 'د. تجريبي', service: 'جلسة', reason: why, by, at: ago(no % 50), mine,
          report: { id, kind, description: why, status: 'open', appointment_id: 'ap-' + no, visit_no: no, patient: 'مريض تجريبي ' + no, doctor: 'د. تجريبي', service: 'جلسة', amount: 1000 } });
        const R = [rep('er1', 'source', 457, 'تعديل مصدر حالة الدكتورة', 'استقبال 1', false), rep('er2', 'other', 479, 'الممرض مين اللي عملها', 'استقبال 2', false),
          rep('er3', 'other', 482, 'بلاغ تجريبي من نفس المستخدم', 'محمد', true)];
        window.__inbox = { visible: true, can_review: true, treasury: { configured: false }, shifts: [], open_shifts: [], handovers: [], requests: R, counts: { total: 3, requests: 3 } };
        window.__toasts = { bookings: [], decisions: [] }; window.__calls = [];
        function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
        window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
          rpc: (n, a) => { window.__calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
            if (n === 'clinic_finance_corrections' && a.p_action === 'close') {   /* answers like the real one (20261206700000): ≥3 letters, open only */
              const p = a.p_payload || {}, r = window.__inbox.requests.find(x => x.id === p.id);
              if (!r) return Promise.resolve({ data: null, error: { message: 'البلاغ ده مش مفتوح' } });
              if (String(p.note || '').trim().length < 3) return Promise.resolve({ data: null, error: { message: 'اكتب ملاحظة (3 حروف على الأقل)' } });
              window.__inbox.requests = window.__inbox.requests.filter(x => x.id !== p.id); window.__inbox.counts.total--;
              return Promise.resolve({ data: { id: p.id, status: 'no_fix' }, error: null }); }
            return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'clinic_review_inbox' ? window.__inbox : n === 'app_toasts_feed' ? window.__toasts : [], error: null }); },
          storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
      }, WS);
      await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
      await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
      await page.waitForFunction(() => window.SSMPDReviewInbox && window.SSMPDApprovalsBanner);
      await page.evaluate(() => window.SSMPDReviewInbox.load(true)); await page.evaluate(() => window.SSMPDApprovalsBanner.tick());
      const bar = page.locator('[data-apb-bar]'); await bar.waitFor();
      assert.equal(await bar.locator('.apb-n').innerText(), '2', W + ': 2 waiting (own report not counted)');
      await bar.locator('[data-apb-open]').click();
      const win = page.locator('[data-apb-modal]'); await win.waitFor();
      assert.match(await win.locator('[data-apb-title]').innerText(), /طلبات مستنية موافقتك \(2\)/);
      for (const id of ['er1', 'er2']) {
        const card = win.locator('[data-apb-item]:has([data-tri-report="' + id + '"])');
        assert.deepEqual((await card.locator('.tri-acts button').allInnerTexts()).map(s => s.trim()), ['افتح وعدّل', 'رفض', 'تفاصيل'], W + ' ' + id + ': three different buttons');
        assert.equal(await card.locator('[data-tri-do="approve"]').count(), 0, 'no approve on a report');
        assert.equal(await card.locator('[data-tri-do="reject"]').getAttribute('class'), 'btn tri-no', 'same style as the other «رفض» buttons');
        // owner 2026-12-11 («اظبط الشكل»): on a phone the long label squeezed the title into a one-word-per-line strip
        const tw = await card.locator('.tri-it b').evaluate(b => b.getBoundingClientRect().width);
        assert(tw >= 150, W + ' ' + id + ': the title gets real width, not a narrow strip (' + Math.round(tw) + 'px)');
        assert(await card.locator('.tri-acts').evaluate(a => a.scrollWidth <= a.clientWidth + 1), W + ' ' + id + ': buttons fit in the card');
      }
      const own = win.locator('[data-apb-item]:has([data-tri-details="error_report:er3"])');
      assert.match(await own.innerText(), /بلاغك — لازم حد تاني يعدّله/); assert.equal(await own.locator('[data-tri-do], [data-tri-report]').count(), 0, 'own report: no «رفض» / «افتح وعدّل»');
      assert(await page.evaluate(() => { const b = document.querySelector('[data-apb-modal] .apb-box'); const r = b.getBoundingClientRect(); return r.left >= -1 && r.right <= innerWidth + 1; }), W + ': window inside the screen');
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'report-reject-window-' + W + '.png') });
      // «تفاصيل» (the one left) still opens the details
      const c2 = win.locator('[data-apb-item]:has([data-tri-report="er2"])');
      await c2.locator('[data-tri-details]').click();
      await page.waitForFunction(() => { const c = [...document.querySelectorAll('[data-apb-item]')].find(x => x.querySelector('[data-tri-report="er2"]')); return c && c.querySelector('.tri-details'); });
      assert.match(await win.locator('[data-apb-item]:has([data-tri-report="er2"]) .tri-details').innerText(), /«رفض» هنا \(بسبب\) بيقفل البلاغ «مفيش غلطة»/);
      // «رفض» → decision window → existing «مفيش غلطة» close
      await win.locator('[data-tri-do="reject"][data-tri-key="error_report:er1"]').click();
      const dlg = page.locator('.tri-modal'); await dlg.waitFor();
      assert.match(await dlg.locator('h3').innerText(), /رفض — بلاغ غلطة من الاستقبال: مصدر غلط/);
      assert.ok(await dlg.locator('[data-tri-x]').isVisible(), '✕ on the decision window');
      assert.match(await dlg.locator('.tri-note').innerText(), /اللي هيحصل: البلاغ يتقفل «مفيش غلطة»/);
      assert.match(await dlg.innerText(), /سبب الرفض \(إجباري\)/);
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'report-reject-dialog-' + W + '.png') });
      await dlg.locator('input[name=note]').fill('م'); await dlg.locator('button[type=submit]').click();
      assert.match(await dlg.locator('[data-tri-err]').innerText(), /3 حروف/, 'a reason is required');
      assert.equal(await page.evaluate(() => window.__calls.filter(c => c[0] === 'clinic_finance_corrections').length), 0, 'nothing sent without a reason');
      const note = 'المصدر صح — راجعت الحجز';
      await dlg.locator('input[name=note]').fill(note); await dlg.locator('button[type=submit]').click();
      await page.waitForFunction(() => !document.querySelector('.tri-modal'));
      const call = await page.evaluate(() => window.__calls.filter(c => c[0] === 'clinic_finance_corrections').pop());
      assert.deepEqual(call[1], { p_action: 'close', p_payload: { id: 'er1', workspace_id: WS, note } }, W + ': the accounts\' existing «مفيش غلطة» close');
      await page.evaluate(() => window.SSMPDReviewInbox.load(true)); await page.evaluate(() => window.SSMPDApprovalsBanner.tick());
      await page.waitForFunction(() => { const e = document.querySelector('[data-apb-title]'); return e && e.textContent.includes('(1)'); });
      assert.equal(await win.locator('[data-tri-key="error_report:er1"]').count(), 0, 'rejected report gone from the list');
      assert.equal(await bar.locator('.apb-n').innerText(), '1', 'count dropped');
      await win.locator('[data-apb-close]').click(); assert.equal(await page.locator('[data-apb-modal]').count(), 0, '✕ closes');
      assert.deepEqual(errors, [], W + ': page errors');
      await ctx.close();
    }
    console.log('PASS error report card in «طلبات مستنية موافقتك» (1280 / 390): «افتح وعدّل» · «رفض» · «تفاصيل» once each, «تفاصيل» opens details, «رفض» → reason required → existing «مفيش غلطة» close, report leaves + count drops, own report has no «رفض», ✕.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
