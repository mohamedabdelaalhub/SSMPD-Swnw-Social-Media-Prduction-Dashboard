// ci:fast
// «كل شاشة تتبع الفرع المختار» (owner 2026-12-10: «فيه خلط بين الفروع، وانا بختار سونو بيظهرلي خدمات الداخلي زمزم، وانا بختار زمزم بيظهرلي
// كل تفاصيل سونو»). Real app (index.html, every script / stylesheet), fake backend (branches_context / set_active_branch + a small reception
// snapshot), at 390 and 1280 — also «إدارة الليدز والتواصل», «جهات التعاقد», «الخدمات ولوائح الأسعار», «تحديث بيانات الشات بوت» (owner
// «الحاجات دي كلها المفروض ما تظهرش في زمزم»):
//  - super_admin, Sono picked: no «خدمات الإقامة الداخلية» in the menu; «خدمات العيادات الخارجية» shows the reception screen;
//  - picks «زمزم» in the top bar: «خدمات الإقامة الداخلية» appears and opens; «خدمات العيادات الخارجية», «خزينة الاستقبال والحجوزات» and
//    (and, since A7, «أرشيف المرضى» is the real archive: the server returns only Zamzam's own patients) show «لسه مفيش … لـزمزم.» with ✕
//    and NEVER the Sono screen (no reception snapshot RPC is even called); with «كل الفروع» the archive badges non-Sono patients;
//  - picks «كل الفروع»: both tabs; the outpatient screen shows its data with «📍 بيانات فرع: الفرع الرئيسي - حدائق الأهرام»;
//  - back to Sono: the inpatient tab is gone again and the open inpatient screen falls back to home;
//  - a staff member locked to Zamzam: no Sono data, inpatient follows TAB_ACCESS (reception role → hidden); locked to Sono: as before.
//  - «ألوان زمزم» (owner «وعايز اميز شاشات زمزم بألوان زمزم»): Zamzam picked → body.branch-zamzam, teal primary #037C84, teal band, the
//    header name «مستشفى زمزم التخصصي — شبرا الخيمة»; Sono and «كل الفروع» keep the current look.
// SHOTS=1 writes docs/ui-references/mockups/branch-scope-*.png.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = !!process.env.SHOTS, OUT = path.join(ROOT, 'docs/ui-references/mockups');
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const SONO = '00000000-0000-4000-8000-000000000002', ZAMZAM = 'b0000000-0000-4000-8000-000000000002', GROUP = 'b0000000-0000-4000-8000-000000000003';
async function open(browser, width, opts) {
  const ctx = await browser.newContext({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1 }), page = await ctx.newPage(), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
  await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
  await page.addInitScript(o => {
    const ME = { id: 'admin-' + o.role, user_id: 'user-1', email: 'a@b.c', name: 'موظف', role: o.role, active: true, created_at: new Date().toISOString(), has_archive_access: true };
    const ALL = [{ id: o.SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: o.ZAMZAM, name_ar: 'زمزم', kind: 'branch', is_default: false }, { id: o.GROUP, name_ar: 'إدارة المجموعة', kind: 'group_office', is_default: false }];
    const mine = ALL.filter(b => o.branches.includes(b.id));
    let active = o.active || null; if (mine.length === 1) active = mine[0].id;
    const ctxOf = () => ({ branches: mine, active_branch_id: active, can_switch: mine.length > 1, sees_all: mine.length > 1, can_report: false, company: {} });
    const WSR = { id: '11111111-1111-4111-8111-111111111111', mode: 'live', name: 'تشغيل فعلي' };
    const SNAP = { workspace: WSR, can_manage: true, providers: [], services: [], patients: [], appointments: [], invoices: [], payments: [], orders: [], rooms: [], packages: [], registers: [], shifts: [] };
    window.__calls = [];
    function q(t) { window.__calls.push('from:' + t); const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: (n, a) => { window.__calls.push(n);
        if (n === 'branches_context') return Promise.resolve({ data: ctxOf(), error: null });
        if (n === 'set_active_branch') { active = a.p_branch || null; return Promise.resolve({ data: ctxOf(), error: null }); }
        if (n === 'inpatient_branches') return Promise.resolve({ data: ALL.filter(b => b.id === o.ZAMZAM && o.branches.includes(b.id)).map(b => ({ id: b.id, name: b.name_ar })), error: null });   // the server says who has inpatient
        return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : n === 'clinic_reception_workspaces' ? [WSR] : n === 'clinic_reception_bootstrap' ? WSR.id : n === 'clinic_reception_snapshot' ? SNAP : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, Object.assign({ SONO, ZAMZAM, GROUP }, opts));
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForFunction(() => window.SSMPDBranchScope && window.SSMPDBranches && window.SSMPDBranches.context());
  await page.waitForTimeout(500);
  return { page, ctx, errors };
}
const visibleTabs = page => page.evaluate(() => { const a = window.SSMPDAuth.currentAdmin; return ['reception_services', 'inpatient_services', 'booking_cash', 'patients'].filter(t => window.SSMPDRoles.canSeeTab(a, t) && document.querySelector('[data-goto="' + t + '"]')); });
async function pick(page, id) {
  await page.click('[data-br-top]'); await page.waitForSelector('.br-menu');
  await page.click('[data-br-pick="' + id + '"]');
  await page.waitForTimeout(500);
}
async function closeGuide(page) { await page.waitForTimeout(300); await page.evaluate(() => document.querySelectorAll('.rx-guide').forEach(g => { const x = [...g.querySelectorAll('button')].find(b => /^[✕×]$/.test(b.textContent.trim())); if (x) x.click(); else g.remove(); })); await page.waitForTimeout(150); }
async function go(page, tab) { await page.evaluate(t => window.SSMPDGotoTab(t), tab); await page.waitForTimeout(500); }
const look = page => page.evaluate(() => ({ zz: document.body.classList.contains('branch-zamzam'), brand: (document.querySelector('#brand-section-name .brand-center') || {}).textContent || '', primary: getComputedStyle(document.body).getPropertyValue('--c-primary').trim(), band: getComputedStyle(document.querySelector('.app-shell .topbar')).borderTopColor }));
// every visible SVG part: is its stroke / fill / colour blue? (same test the app uses)
const blueIcons = page => page.evaluate(() => { const B = window.SSMPDBranchScope, out = []; document.querySelectorAll('svg, svg *').forEach(e => { if (!e.getClientRects().length) return; const cs = getComputedStyle(e); ['stroke', 'fill', 'color'].forEach(p => { if (B.isBlue(cs.getPropertyValue(p))) out.push((e.closest('[class]') && (e.closest('[class]').className.baseVal ?? e.closest('[class]').className)) + ' ' + p); }); }); return out; });
const noSide = page => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1);
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      // ---- super_admin: Sono → Zamzam → all → Sono ----
      let { page, ctx, errors } = await open(browser, width, { role: 'super_admin', branches: [SONO, ZAMZAM, GROUP], active: SONO });
      let tag = width + '/SA/sono';
      let tabs = await visibleTabs(page);
      assert(!tabs.includes('inpatient_services'), tag + ' no inpatient tab with Sono picked ' + tabs);
      assert(tabs.includes('reception_services'), tag);
      await go(page, 'inpatient_services'); assert.equal(await page.locator('[data-inpatient-services]').count(), 0, tag + ' inpatient refused');
      await go(page, 'reception_services');
      await page.waitForSelector('.rx-shell'); await closeGuide(page);
      assert.equal(await page.locator('[data-branch-empty],[data-branch-note]').count(), 0, tag + ' plain screen');
      let lk = await look(page);
      assert.equal(lk.zz, false, tag + ' Sono look'); assert.equal(lk.brand.trim(), 'مركز عيادات سونو التخصصية', tag + ' Sono name'); assert.equal(lk.primary.toUpperCase(), '#0F369D', tag + ' Sono primary');
      assert((await blueIcons(page)).length > 0, tag + ' Sono keeps its blue icons');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, 'branch-scope-sono-' + width + '.png') });
      // pick Zamzam
      await pick(page, ZAMZAM); tag = width + '/SA/zamzam';
      assert((await page.locator('#br-top').innerText()).includes('زمزم'), tag + ' picker shows زمزم');
      lk = await look(page);
      assert.equal(lk.zz, true, tag + ' Zamzam colours'); assert.equal(lk.brand.trim(), 'مستشفى زمزم التخصصي — شبرا الخيمة', tag + ' Zamzam name in the header');
      assert.equal(lk.primary.toUpperCase(), '#037C84', tag + ' teal primary (AA on white)'); assert.equal(lk.band, 'rgb(5, 169, 180)', tag + ' teal band');
      assert(await page.locator('#brand-section-name .brand-center').isVisible(), tag + ' Zamzam name visible');
      // «الايقونات في زمزم بلاش الأزرق»: home tiles, dock, header, menu — no blue icon left
      await go(page, 'home'); await page.waitForTimeout(400);
      assert.deepEqual(await blueIcons(page), [], tag + ' no blue icon on home');
      // «بلاش الأزرق» everywhere: no element of home has a blue colour / fill / border / gradient (hero card, titles, buttons)
      const blueAny = await page.evaluate(() => { const B = window.SSMPDBranchScope, out = []; document.querySelectorAll('body *').forEach(e => { if (!e.getClientRects().length) return; const cs = getComputedStyle(e); ['color', 'background-color', 'border-top-color', 'stroke', 'fill'].forEach(p => { if (B.isBlue(cs.getPropertyValue(p))) out.push((e.className && e.className.baseVal !== undefined ? e.className.baseVal : e.className) + ' ' + p); }); if (B.blueGradient(cs.backgroundImage)) out.push(e.className + ' gradient'); }); return out; });
      assert.deepEqual(blueAny, [], tag + ' nothing blue on home');
      assert(await page.evaluate(() => [...document.querySelectorAll('button')].some(b => b.getClientRects().length && /254, 82, 35|241, 90, 34|240, 90, 34/.test(getComputedStyle(b).backgroundColor))), tag + ' the orange CTA stays orange');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, 'branch-scope-zamzam-home-' + width + '.png') });
      await page.click('#user-menu-btn'); await page.waitForTimeout(400);
      assert.deepEqual(await blueIcons(page), [], tag + ' no blue icon in the menu');
      assert.equal(await page.evaluate(() => [...document.querySelectorAll('.nav-dot')].filter(e => e.getClientRects().length && window.SSMPDBranchScope.isBlue(getComputedStyle(e).backgroundColor)).length), 0, tag + ' no blue group dot');
      if (SHOTS && width === 390) await page.screenshot({ path: path.join(OUT, 'branch-scope-zamzam-menu-390.png') });
      await page.keyboard.press('Escape'); await page.evaluate(() => { const x = document.querySelector('.user-dropdown.open .nav-menu-head button'); if (x) x.click(); }); await page.waitForTimeout(200);
      tabs = await visibleTabs(page);
      assert(tabs.includes('inpatient_services'), tag + ' inpatient tab ' + tabs);
      assert.equal(await page.locator('.rx-shell').count(), 0, tag + ' the open Sono screen is gone');
      for (const [t, text] of [['reception_services', 'لسه مفيش عيادات خارجية مسجّلة لـزمزم.'], ['booking_cash', 'لسه مفيش خزينة استقبال وحجوزات مسجّلة لـزمزم.'], ['leads', 'لسه مفيش ليدز مسجّلة لـزمزم.'], ['contracting_entities', 'لسه مفيش جهات تعاقد مسجّلة لـزمزم.'], ['price_lists', 'لسه مفيش لوائح أسعار وخدمات مسجّلة لـزمزم.'], ['clinic_info', 'لسه مفيش بيانات شات بوت مسجّلة لـزمزم.']]) {
        await page.evaluate(() => { window.__calls = []; });
        await go(page, t);
        await page.waitForSelector('[data-branch-empty="' + t + '"]');
        assert((await page.locator('[data-branch-empty] p').first().innerText()).trim() === text, tag + ' ' + t + ' empty text');
        assert.equal(await page.locator('.rx-shell,[data-p360-root]').count(), 0, tag + ' ' + t + ' never Sono data');
        const leaked = (await page.evaluate(() => window.__calls)).filter(c => /^clinic_reception_(snapshot|bootstrap|workspaces)$|^from:patients$/.test(c));
        assert.deepEqual(leaked, [], tag + ' ' + t + ' no Sono data read ' + JSON.stringify(leaked));
        assert(await noSide(page), tag + ' ' + t + ' no sideways scroll');
        if (SHOTS && t === 'reception_services') await page.screenshot({ path: path.join(OUT, 'branch-scope-zamzam-outpatient-' + width + '.png') });
      }
      await page.click('[data-bsc-close]'); await page.waitForTimeout(300);
      assert.equal(await page.locator('[data-branch-empty="clinic_info"]').count(), 0, tag + ' ✕ closes the empty state (back to the previous screen)');
      // A7: «أرشيف المرضى» under Zamzam is the real archive screen (the server returns Zamzam's own patients only) — no blanket empty state
      await go(page, 'patients'); await page.waitForTimeout(400);
      assert.equal(await page.locator('[data-branch-empty]').count(), 0, tag + ' archive: the real (branch-scoped) screen');
      await go(page, 'inpatient_services'); await page.waitForSelector('[data-inpatient-services]');
      if (SHOTS) await page.screenshot({ path: path.join(OUT, 'branch-scope-zamzam-inpatient-' + width + '.png') });
      // all branches
      await pick(page, ''); tag = width + '/SA/all';
      tabs = await visibleTabs(page);
      assert(tabs.includes('inpatient_services') && tabs.includes('reception_services'), tag + ' both tabs ' + tabs);
      assert.equal(await page.locator('[data-inpatient-services]').count(), 1, tag + ' inpatient stays open');
      await go(page, 'reception_services'); await page.waitForSelector('.rx-shell'); await closeGuide(page);
      assert.equal((await page.locator('[data-branch-note]').innerText()).trim(), '📍 بيانات فرع: الفرع الرئيسي - حدائق الأهرام', tag + ' branch label');
      lk = await look(page); assert.equal(lk.zz, false, tag + ' «كل الفروع» keeps the Sono look');
      // A7: with «كل الفروع» the owner's archive shows the branch of every non-Sono patient
      assert.match(await page.evaluate(z => window.SSMPDBranchScope.patientBadge({ branch_id: z }), ZAMZAM), /data-branch-badge[^>]*>زمزم</, tag + ' Zamzam patient badge');
      assert.equal(await page.evaluate(z => window.SSMPDBranchScope.patientBadge({ branch_id: z }), SONO), '', tag + ' no badge on a Sono patient'); assert.equal(lk.brand.trim(), 'مركز عيادات سونو التخصصية', tag);
      assert(await noSide(page), tag + ' no sideways scroll');
      if (SHOTS && width === 390) await page.screenshot({ path: path.join(OUT, 'branch-scope-all-390.png') });
      // back to Sono while inpatient is open → it goes away
      await go(page, 'inpatient_services'); await page.waitForSelector('[data-inpatient-services]');
      await pick(page, SONO); tag = width + '/SA/sono-again';
      assert(!(await visibleTabs(page)).includes('inpatient_services'), tag + ' inpatient hidden again');
      assert.equal(await page.locator('[data-inpatient-services]').count(), 0, tag + ' open inpatient screen closed');
      await go(page, 'reception_services'); await page.waitForSelector('.rx-shell'); await closeGuide(page);
      assert.equal(await page.locator('[data-branch-note],[data-branch-empty]').count(), 0, tag);
      assert.equal((await look(page)).zz, false, tag + ' Sono look again');
      assert.equal(await page.locator('[data-zz-ic]').count(), 0, tag + ' Zamzam icon colours restored');
      assert.deepEqual(errors, [], width + ' SA no page errors');
      await ctx.close();
      // ---- general manager locked to Zamzam (admin_branches = Zamzam) ----
      ({ page, ctx, errors } = await open(browser, width, { role: 'general_manager', branches: [ZAMZAM] }));
      tag = width + '/GM/zamzam-only';
      assert(await page.locator('[data-br-top-lock]').count(), tag + ' locked badge');
      tabs = await visibleTabs(page);
      assert(tabs.includes('inpatient_services'), tag + ' inpatient tab ' + tabs);
      assert.equal((await look(page)).zz, true, tag + ' locked to Zamzam → Zamzam colours');
      await go(page, 'reception_services'); await page.waitForSelector('[data-branch-empty="reception_services"]');
      assert.equal(await page.locator('.rx-shell').count(), 0, tag + ' no Sono data');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await ctx.close();
      // ---- general manager / reception locked to Sono ----
      for (const role of ['general_manager', 'reception']) {
        ({ page, ctx, errors } = await open(browser, width, { role, branches: [SONO] }));
        tag = width + '/' + role + '/sono-only';
        tabs = await visibleTabs(page);
        assert(!tabs.includes('inpatient_services'), tag + ' no inpatient ' + tabs);
        await go(page, 'reception_services'); await page.waitForSelector('.rx-shell'); await closeGuide(page);
        assert.equal(await page.locator('[data-branch-note],[data-branch-empty]').count(), 0, tag + ' plain screen');
        assert.deepEqual(errors, [], tag + ' no page errors');
        await ctx.close();
      }
    }
    console.log('branch-scope-screens-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
