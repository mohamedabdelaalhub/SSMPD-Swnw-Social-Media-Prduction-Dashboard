// ci:fast
// «أي طلب يطلع من الريسبشن محتاج اعتماد يظهر في الكارت الأورنج» (owner 2026-12-09, mig 20261209300000). Real app (every script /
// stylesheet of index.html), fake backend, super admin, 1280 and 390 wide. The orange bar counts the six reception kinds the inbox now
// returns (plus a source fix that was already there); «افتح الطلبات» lists each with its title; «اعتماد» / «رفض» open the decision
// window (✕, mandatory note, «اللي هيحصل») and send EACH KIND to its EXISTING review RPC with that RPC's arguments; the decided item
// leaves the list and the count goes down; the requester's own request shows «طلبك» without buttons; nothing overflows sideways.
// AR_SHOTS=<dir> saves phone screenshots (2x) for the guide.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..'), MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const SHOTS = process.env.AR_SHOTS || '', WS = '11111111-1111-4111-8111-111111111111';
const EXPECT = {
  legacy_package: ['باكج مدفوع قبل السيستم', 'clinic_reception_legacy_package_review', (id, ok, n) => ({ p_id: id, p_approve: ok, p_note: n })],
  family_legacy: ['زيارات كارت العيلة القديمة: 7 (بدل 3)', 'clinic_reception_family_legacy_review', (id, ok, n) => ({ p_id: id, p_approve: ok, p_note: n })],
  patient_note: ['مسح ملاحظة المريض', 'clinic_reception_patient_extras', (id, ok, n) => ({ p_workspace: WS, p_action: 'note_review', p_payload: { id, approve: ok, review_note: n } })],
  follow_up_ext: ['مدّ صلاحية المتابعة 2 أيام', 'clinic_reception_follow_up', (id, ok, n) => ({ p_workspace: WS, p_action: 'extend_review', p_payload: { id, approve: ok, note: n } })],
  pharmacy: ['شراء من برا (صيدلية)', 'clinic_reception_pharmacy_review', (id, ok, n) => ({ p_workspace: WS, p_action: ok ? 'approve' : 'reject', p_payload: { id, note: n } })],
  drawer: ['صرف سلفة من الدرج — موافقة أولى', 'clinic_finance_drawer_request', (id, ok, n) => ({ p_action: 'review', p: { id, ok, note: n } })]
};
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const [W, H] of [[1280, 800], [390, 844]]) {
      const phone = W < 500, ctx = await browser.newContext({ viewport: { width: W, height: H }, isMobile: phone, hasTouch: phone, deviceScaleFactor: SHOTS && phone ? 2 : 1 }), page = await ctx.newPage(), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
      await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
      await page.addInitScript(WS => {
        const now = Date.now(), ago = m => new Date(now - m * 60000).toISOString();
        const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'محمد', role: 'super_admin', active: true, created_at: ago(0), has_archive_access: true };
        const R = [
          { source: 'source_fix', id: 'sf1', kind: 'source_fix', workspace_id: WS, amount: 400, visit_no: 512, patient: 'مريض تجريبي 1', from_label: 'مباشر', to_label: 'فيزيتا', reason: 'مباشر ← فيزيتا — المريض حاجز من فيزيتا', by: 'منار', at: ago(300), mine: false },
          { source: 'legacy_package', id: 'lp1', kind: 'legacy_package', workspace_id: WS, amount: 3000, patient: 'مريض تجريبي 2', service: 'باكج ليزر 6 جلسات', reason: 'باكج ليزر 6 جلسات — مدفوع 2026-10-01 · إيصال R-9', by: 'منار', at: ago(240), mine: false },
          { source: 'family_legacy', id: 'fl1', kind: 'family_legacy', workspace_id: WS, visits: 7, old_visits: 3, patient: 'مريض تجريبي 3', reason: 'كارت قديم · صورة الكارت', by: 'مازن', at: ago(200), mine: false },
          { source: 'patient_note', id: 'pn1', kind: 'patient_note', workspace_id: WS, patient: 'مريض تجريبي 4', old_note: 'ملاحظة قديمة', new_note: null, reason: 'مسح الملاحظة — اتحلت', by: 'مازن', at: ago(150), mine: false },
          { source: 'follow_up_ext', id: 'fu1', kind: 'follow_up_ext', workspace_id: WS, days: 2, visit_no: 498, patient: 'مريض تجريبي 5', doctor: 'د. تجريبي', reason: 'مدّ 2 أيام — المريض مسافر', by: 'سارة', at: ago(90), mine: false },
          { source: 'pharmacy', id: 'ph1', kind: 'pharmacy', workspace_id: WS, amount: 650, visit_no: 520, patient: 'مريض تجريبي 6', service: 'مرهم', reason: 'صيدلية تجريبية — فوق حد الاعتماد 500', by: 'سارة', at: ago(60), mine: false },
          { source: 'drawer', id: 'dr1', kind: 'advance', step: 1, amount: 500, subject: 'موظف تجريبي', reason: 'سلفة', by: 'منار', at: ago(30), mine: false },
          { source: 'drawer', id: 'dr2', kind: 'incentive', step: 1, amount: 200, subject: 'محمد', reason: 'طلبي', by: 'محمد', at: ago(10), mine: true }];
        window.__inbox = { visible: true, can_review: true, treasury: { configured: false }, shifts: [], open_shifts: [], handovers: [], requests: R, counts: { total: 7, requests: 7 } };
        window.__toasts = { bookings: [], decisions: [] }; window.__calls = [];
        function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
        window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
          rpc: (n, a) => { window.__calls.push([n, JSON.parse(JSON.stringify(a || {}))]); return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'clinic_review_inbox' ? window.__inbox : n === 'app_toasts_feed' ? window.__toasts : n === 'clinic_review_inbox' ? null : [], error: null }); },
          storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
      }, WS);
      await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
      await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
      await page.waitForFunction(() => window.SSMPDReviewInbox && window.SSMPDApprovalsBanner);
      await page.evaluate(() => window.SSMPDReviewInbox.load(true)); await page.evaluate(() => window.SSMPDApprovalsBanner.tick());
      const bar = page.locator('[data-apb-bar]'); await bar.waitFor();
      assert.equal(await bar.locator('.apb-n').innerText(), '7', W + ': 7 waiting (own request not counted)');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), W + ': no sideways overflow');
      if (SHOTS && phone) await page.screenshot({ path: path.join(SHOTS, '01-bar.png') });
      await bar.locator('[data-apb-open]').click();
      const win = page.locator('[data-apb-modal]'); await win.waitFor();
      assert.match(await win.locator('[data-apb-title]').innerText(), /طلبات مستنية موافقتك \(7\)/);
      assert.equal(await win.locator('[data-apb-item]').count(), 8);
      const text = await win.innerText();
      for (const k of Object.keys(EXPECT)) assert.ok(text.includes(EXPECT[k][0]), W + ': title ' + EXPECT[k][0]);
      assert.match(text, /طلبك — لازم حد تاني يعتمده/, 'own request: no buttons');
      for (const k of ['family_legacy', 'patient_note', 'follow_up_ext']) assert.equal(await win.locator('[data-apb-item]:has([data-tri-key^="' + k + ':"]) .tri-amt').count(), 0, k + ': no «0» amount');
      assert.equal(await win.locator('[data-apb-item]:has([data-tri-key="legacy_package:lp1"]) .tri-amt').innerText(), '3,000');
      assert.ok(await win.locator('[data-apb-close]').isVisible(), '✕');
      assert(await page.evaluate(() => { const b = document.querySelector('[data-apb-modal] .apb-box'); const r = b.getBoundingClientRect(); return r.left >= -1 && r.right <= innerWidth + 1; }), W + ': window inside the screen');
      if (SHOTS && phone) await page.screenshot({ path: path.join(SHOTS, '02-window.png') });
      let left = 7, i = 0;
      for (const [k, [ttl, rpc, args]] of Object.entries(EXPECT)) {
        const id = { legacy_package: 'lp1', family_legacy: 'fl1', patient_note: 'pn1', follow_up_ext: 'fu1', pharmacy: 'ph1', drawer: 'dr1' }[k];
        const approve = i++ % 2 === 0;   /* half approve, half reject */
        const btn = win.locator('[data-tri-do="' + (approve ? 'approve' : 'reject') + '"][data-tri-key="' + k + ':' + id + '"]');
        await btn.scrollIntoViewIfNeeded(); await btn.click();
        const dlg = page.locator('.tri-modal'); await dlg.waitFor();
        assert.match(await dlg.locator('h3').innerText(), new RegExp((approve ? 'اعتماد' : 'رفض') + ' — ' + ttl.replace(/[()]/g, '\\$&')));
        assert.ok(await dlg.locator('[data-tri-x]').isVisible(), '✕ on the decision window');
        if (approve) assert.match(await dlg.locator('.tri-note').innerText(), /اللي هيحصل:/);
        if (SHOTS && phone && k === 'legacy_package') await page.screenshot({ path: path.join(SHOTS, '03-decide.png') });
        const note = 'راجعت الطلب ' + k;
        await dlg.locator('input[name=note]').fill(note);
        await page.evaluate(id => { window.__inbox.requests = window.__inbox.requests.filter(r => r.id !== id); window.__inbox.counts.total--; }, id);
        await dlg.locator('button[type=submit]').click();
        await page.waitForFunction(() => !document.querySelector('.tri-modal'));
        const call = await page.evaluate(n => window.__calls.filter(c => c[0] === n).pop(), rpc);
        assert.deepEqual(call && call[1], args(id, approve, note), W + ' ' + k + ': existing RPC + its own arguments');
        await page.evaluate(() => window.SSMPDReviewInbox.load(true)); await page.evaluate(() => window.SSMPDApprovalsBanner.tick());
        left--;
        await page.waitForFunction(n => { const e = document.querySelector('[data-apb-title]'); return e && e.textContent.includes('(' + n + ')'); }, left);
        assert.equal(await win.locator('[data-tri-key="' + k + ':' + id + '"]').count(), 0, k + ' gone from the list');
      }
      assert.equal(left, 1, 'only the source fix waits');
      await win.locator('[data-apb-close]').click(); assert.equal(await page.locator('[data-apb-modal]').count(), 0, '✕ closes');
      assert.equal(await bar.locator('.apb-n').innerText(), '1');
      assert.deepEqual(errors, [], W + ': page errors');
      await ctx.close();
    }
    console.log('PASS approvals banner + 6 reception kinds (1280 / 390): bar counts them, window lists titles, own request without buttons, approve / reject → each EXISTING RPC with its own args, item leaves + count drops, ✕, no overflow.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
