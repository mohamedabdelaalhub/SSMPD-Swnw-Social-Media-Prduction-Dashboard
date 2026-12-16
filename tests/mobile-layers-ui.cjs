// ci:fast
// Floating layers on the phone (owner 2026-12-08, accounts at ~390: «هو ايه يا عم الخرا ده؟ كل ما افتح شاشة الاقيها بقت كده»):
// a «حجز جديد من ماسا» card over «اعتماد — صرف من الديسك», «شرح النموذج» floating twice on the scrim, the window pushed and cut.
// Real app (every script/stylesheet of index.html), fake backend, super admin (the role that decides these requests), 360 and 390 wide.
// For each common popup — «اعتماد — صرف من الديسك» (real today-review-inbox), «طلبات مستنية موافقتك» (real approvals-banner) with
// «اعتماد» opened on top of it, «تسجيل تحصيل» and «حجز موعد» (the reception shared window: same markup as reception-workspace.js
// modal(), whose .modal-backdrop sits at z-index 100 — the one the notification used to cover) — a NEW booking notification arrives:
//   · the notification waits while the popup is open (never drawn over it), and shows again once the popup closes (not dismissed);
//   · the popup card is a bottom sheet: full width, inside the screen, stuck to the bottom, no sideways overflow, no clipped text;
//   · exactly ONE visible «شرح النموذج», inside the top card (in its head when it has one); it opens the field guide;
//   · ✕ closes the popup (rule 10);
//   · docs/ui-references/tools/layout-check.cjs passes on the opened sheet.
const fs = require('fs'), path = require('path'), os = require('os'), assert = require('node:assert/strict'), { execFileSync } = require('child_process'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const SHOTS = process.env.ML_SHOTS || '';
function rxModal(title, body, ok) { /* byte-for-byte the window reception-workspace.js modal() builds */
  return '<section class="modal" role="dialog" aria-modal="true" aria-labelledby="rx-title"><header class="modal-head"><h3 id="rx-title">' + title + '</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">' + body +
    '<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">' + ok + '</button><button class="btn" type="button" data-rx-cancel>إلغاء</button></footer></form></section>';
}
const COLLECT = rxModal('تسجيل تحصيل', '<label>المريض<input name="p" value="سارة تجريبية — ملف 1042"></label><label>المبلغ<input name="amount" inputmode="decimal" value="1800"></label><label>طريقة الدفع<select name="method"><option>كاش</option><option>فيزا</option><option>إنستاباي</option></select></label><label data-wide>ملاحظة<textarea name="note">تحصيل باقي كشف الجلدية وجلسة الليزر اللي اتعملت النهارده الصبح قبل ما المريضة تمشي</textarea></label>', 'تسجيل التحصيل');
const BOOK = rxModal('حجز موعد', '<label>المريض<input name="p" placeholder="ابحث بالاسم أو رقم الملف أو التليفون"></label><label>القسم<select name="d"><option>جلدية وتجميل وليزر</option></select></label><label>الطبيب<select name="pr"><option>د. جلدية تجريبية</option></select></label><label>الميعاد<input name="t" type="datetime-local"></label>', 'سجّل الحجز');
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] }), tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ml-'));
  for (const [W, H] of [[360, 780], [390, 844]]) {
    const ctx = await browser.newContext({ viewport: { width: W, height: H }, isMobile: true, hasTouch: true, deviceScaleFactor: SHOTS ? 2 : 1 }), page = await ctx.newPage(), errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
    await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
    await page.addInitScript(() => {
      const now = new Date().toISOString();
      const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'محمد', role: 'super_admin', active: true, created_at: now, has_archive_access: true };
      window.__inbox = { visible: true, can_review: true, treasury: { configured: true, balance: 48250, shift: { custodian: 'محمود' }, count: { last_count: { at: now, difference: 0 } } }, shifts: [], open_shifts: [], handovers: [],
        requests: [{ source: 'desk_payout', id: 'q3', kind: 'desk_payout', amount: 2300, doctor: 'د. جلدية تجريبية', reason: 'صرف مستحقات الدكتور عن حالات النهارده من الديسك قبل قفل الوردية', by: 'أحمد', mine: false, rpc: 'clinic_reception_doctor_payout' }], counts: { total: 1 } };
      window.__toasts = { bookings: [], decisions: [] }; window.__calls = [];
      function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
      window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
        rpc: (n, a) => { window.__calls.push(n); return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'clinic_review_inbox' ? window.__inbox : n === 'app_toasts_feed' ? window.__toasts : [], error: null }); },
        storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
    });
    await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
    await page.addStyleTag({ content: '.usage-notice{display:none!important}' }); await page.waitForFunction(() => window.SSMPDReviewInbox && window.SSMPDAppToasts && window.SSMPDModalLayers && window.SSMPDDashboardHelp);
    await page.evaluate(() => { const v = document.getElementById('view-container'), r = document.createElement('div'); r.setAttribute('data-journey-root', ''); r.innerHTML = '<div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2></div></div><div data-journey-staff-host></div>'; v.prepend(r); return window.SSMPDReviewInbox.load(true); });
    await page.waitForSelector('[data-tri-do="approve"]', { state: 'attached' });
    await page.waitForFunction(() => { window.SSMPDAppToasts.check(); return !!window.SSMPDAppToasts.state.me; }); /* signed in → notifications on */
    const booking = () => page.evaluate(() => { window.__toasts.bookings = [{ id: 'b' + Date.now(), event: 'new', source_label: 'ماسا', patient_name: 'سارة تجريبية', provider_name: 'د. جلدية', department: 'جلدية', starts_at: new Date(Date.now() + 3600e3).toISOString(), service_name: 'كشف', created_at: new Date().toISOString(), appointment_id: 'ap1' }]; return window.SSMPDAppToasts.load(); });
    const settle = () => page.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => { window.SSMPDModalLayers.scan(); r(); }))));
    const scenarios = [
      { name: 'desk-payout', open: () => page.evaluate(() => { const g = document.querySelector('[data-tri-fold-toggle]'); if (g && document.querySelector('[data-review-inbox]').hidden) g.click(); const r = document.querySelector('[data-tri-grp="requests"]'); if (r && r.getAttribute('aria-expanded') === 'false') r.click(); document.querySelector('[data-review-inbox] [data-tri-do="approve"]').click(); }), top: '.tri-modal', close: '.tri-modal [data-tri-x]', title: /اعتماد — صرف من الديسك/ },
      { name: 'approvals-then-approve', open: async () => { await page.evaluate(() => window.SSMPDApprovalsBanner.open()); await page.waitForSelector('[data-apb-modal] [data-tri-do="approve"]'); await page.evaluate(() => document.querySelector('[data-apb-modal] [data-tri-do="approve"]').click()); }, top: '.tri-modal', close: '.tri-modal [data-tri-x]', title: /اعتماد — صرف من الديسك/, under: '[data-apb-modal]', closeUnder: '[data-apb-modal] [data-apb-close]' },
      { name: 'collect', open: () => page.evaluate(h => { const r = document.createElement('div'); r.className = 'modal-backdrop rx-modal'; r.innerHTML = h; r.querySelector('.modal-close').onclick = () => r.remove(); document.body.appendChild(r); }, COLLECT), top: '.rx-modal', close: '.rx-modal .modal-close', title: /تسجيل تحصيل/ },
      { name: 'booking', open: () => page.evaluate(h => { const r = document.createElement('div'); r.className = 'modal-backdrop rx-modal'; r.innerHTML = h; r.querySelector('.modal-close').onclick = () => r.remove(); document.body.appendChild(r); }, BOOK), top: '.rx-modal', close: '.rx-modal .modal-close', title: /حجز موعد/ },
    ];
    for (const sc of scenarios) {
      const tag = W + ' ' + sc.name;
      await sc.open(); await page.waitForSelector(sc.top); await booking(); await settle();
      const g = await page.evaluate((sel) => {
        const ov = [...document.querySelectorAll(sel)].pop(), card = ov.querySelector('[data-ml-sheet]') || ov.firstElementChild, r = card.getBoundingClientRect();
        const atx = document.querySelector('.atx'), ar = atx && atx.getBoundingClientRect();
        const hit = ar && ar.width ? document.elementFromPoint(ar.x + ar.width / 2, ar.y + ar.height / 2) : null;
        const helps = [...document.querySelectorAll('[data-dashboard-help]')].filter(b => { const s = getComputedStyle(b), q = b.getBoundingClientRect(); return b.isConnected && s.visibility !== 'hidden' && s.display !== 'none' && q.width > 0 && !b.closest('.dh-backdrop'); });
        const clipped = [...card.querySelectorAll('h1,h2,h3,h4,p,label,div,span,button')].filter(e => { const s = getComputedStyle(e); return s.display !== 'none' && e.clientWidth > 0 && e.scrollWidth > e.clientWidth + 1 && s.overflowX !== 'auto' && s.overflowX !== 'scroll'; }).map(e => e.className || e.tagName);
        return { rendered: !!atx, card: r.toJSON(), sheet: !!ov.querySelector(':scope>[data-ml-sheet]'), atxShown: !!(ar && ar.width), atxOnTop: !!(hit && hit.closest('.atx-dock')), open: document.documentElement.classList.contains('has-open-modal'),
          helps: helps.map(b => ({ inCard: card.contains(b), inHead: !!b.closest('header,.modal-head,.apb-head,.tri-ch') })), clipped, cardOverflow: card.scrollWidth - card.clientWidth, page: document.documentElement.scrollWidth - document.documentElement.clientWidth, title: card.textContent };
      }, sc.top);
      assert.match(g.title, sc.title, tag + ': the right popup');
      assert(g.open, tag + ': popup detected');
      assert(g.rendered, tag + ': the notification arrived (rendered in the dock)');
      assert(!g.atxShown && !g.atxOnTop, tag + ': the new booking notification waits — never over the popup');
      assert(g.sheet, tag + ': the card is tagged as a sheet');
      assert(g.card.left >= 0 && g.card.right <= W + 0.5, tag + ': inside the screen ' + JSON.stringify(g.card));
      assert(Math.abs(g.card.width - W) < 1, tag + ': full width ' + g.card.width);
      assert(Math.abs(g.card.bottom - H) < 1.5, tag + ': stuck to the bottom ' + g.card.bottom);
      assert(g.card.height <= H * 0.92 + 1, tag + ': at most 92% of the screen');
      assert(g.cardOverflow <= 0 && g.page <= 0, tag + ': no sideways overflow');
      assert.deepEqual(g.clipped, [], tag + ': no clipped text');
      assert.equal(g.helps.length, 1, tag + ': exactly one «شرح النموذج» on screen ' + JSON.stringify(g.helps));
      assert(g.helps[0].inCard && g.helps[0].inHead, tag + ': «شرح النموذج» is inside the card head');
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'after-' + sc.name + '-' + W + '.png') });
      if (sc.name === 'collect' && W === 390) { /* layout-check on the opened sheet (static snapshot of this exact DOM) */
        const html = (await page.content()).replace(/<script\b[\s\S]*?<\/script>/gi, '').replace(/(href|src)="(assets\/[^"]+?)(\?[^"]*)?"/g, (m, a, p) => a + '="' + path.join(ROOT, p) + '"');
        const file = path.join(tmp, 'snapshot.html'); fs.writeFileSync(file, html);
        execFileSync(process.execPath, [path.join(ROOT, 'docs/ui-references/tools/layout-check.cjs'), file, '[data-ml-sheet]', '360', '390'], { stdio: 'pipe', env: process.env });
      }
      // «شرح النموذج» works: opens the field guide; the guide's own ✕ closes it
      await page.evaluate(() => window.SSMPDDashboardHelp.loadData().catch(() => {})); /* the guide data loads 4 s after sign-in in real use */
      await page.evaluate(sel => [...document.querySelectorAll(sel)].pop().querySelector('[data-dashboard-help]').click(), sc.top);
      await page.waitForSelector('.dh-backdrop [data-dh-body] h3'); assert.match(await page.locator('.dh-backdrop [data-dh-body] h3').textContent(), /حقول النموذج المفتوح/, tag + ': field guide opens');
      await page.evaluate(() => window.SSMPDDashboardHelp.close()); await page.waitForSelector('.dh-backdrop', { state: 'detached' }).catch(() => {});
      // rule 10: ✕ closes the popup; the waiting notification comes back (it was not dismissed)
      await page.locator(sc.close).last().click(); await page.waitForSelector(sc.top, { state: 'detached' });
      if (sc.under) { await settle(); assert(!(await page.locator('.atx').isVisible()), tag + ': still waiting under the first popup'); await page.locator(sc.closeUnder).click(); await page.waitForSelector(sc.under, { state: 'detached' }); }
      await settle(); assert(await page.locator('.atx').isVisible(), tag + ': the notification shows once the popup is closed');
      assert(!(await page.evaluate(() => window.__calls.includes('app_toasts_dismiss'))), tag + ': waiting never dismissed it');
      await page.evaluate(() => { window.__toasts.bookings = []; return window.SSMPDAppToasts.load(); });
    }
    assert.deepEqual(errors.filter(e => !/reading 'mode'/.test(e)), [], 'no page errors at ' + W);
    await ctx.close();
  }
  await browser.close(); console.log('mobile-layers-ui OK');
})().catch(e => { console.error(e); process.exit(1); });
