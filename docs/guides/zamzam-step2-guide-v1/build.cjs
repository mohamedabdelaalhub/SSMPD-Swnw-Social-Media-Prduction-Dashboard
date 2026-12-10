// «خدمات العيادات الخارجية» + «خدمات الإقامة الداخلية — مستشفى زمزم» — the «دليل النظام» guide for Zamzam step 2 (owner 2026-12-09
// «تمام كمل»; standing rule: phone screenshots with numbered markers).
// Real app (index.html, every script / stylesheet), fake backend with TEST data only, super admin, 390 wide (2x), numbered call-outs.
// Run: node docs/guides/zamzam-step2-guide-v1/build.cjs → .guide-out/zamzam-step2-src/{guide.html, *.png, خدمات-العيادات-والإقامة.pdf}
//   (git-ignored: the PDF lives in the private «system-guides» bucket) + scripts/guides/zamzam-step2.titles.json (committed).
// Publish (main chat, service role): node scripts/publish-guide.mjs .guide-out/zamzam-step2-src/خدمات-العيادات-والإقامة.pdf
//   --slug zamzam-step2 --title "خدمات العيادات الخارجية وخدمات الإقامة الداخلية" --summary "الاسم الجديد لشاشة الاستقبال + شاشة مستشفى زمزم الجديدة"
//   --roles super_admin,general_manager --titles scripts/guides/zamzam-step2.titles.json --sort 75 --publish
const fs = require('fs'), path = require('path'), K = require('../_lib/guide-kit.cjs');
const D = path.join(K.ROOT, '.guide-out', 'zamzam-step2-src'), b = t => `<b>«${t}»</b>`, k = n => `<span class="k">${n}</span>`;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
async function shots(browser) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 }), page = await ctx.newPage();
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(K.ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
  await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
  await page.addInitScript(() => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'المدير', role: 'super_admin', active: true, created_at: new Date().toISOString(), has_archive_access: true };
    const WSR = { id: '11111111-1111-4111-8111-111111111111', mode: 'live', name: 'تشغيل فعلي' };
    const SNAP = { workspace: WSR, can_manage: true, providers: [], services: [], patients: [], appointments: [], invoices: [], payments: [], orders: [], rooms: [], packages: [], registers: [], shifts: [] };
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: n => Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : n === 'clinic_reception_workspaces' ? [WSR] : n === 'clinic_reception_bootstrap' ? WSR.id : n === 'clinic_reception_snapshot' ? SNAP : [], error: null }),
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  });
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForFunction(() => window.SSMPDInpatientServices && window.SSMPDGotoTab);
  await page.waitForTimeout(400);
  const snap = async (name, marks) => { await page.evaluate(() => document.activeElement && document.activeElement.blur && document.activeElement.blur()); await K.mark(page, marks); await page.waitForTimeout(150); await page.screenshot({ path: path.join(D, name) }); await K.clear(page); };
  // 1) the user menu: «خدمات العيادات الخارجية» then «خدمات الإقامة الداخلية»
  await page.click('#user-menu-btn'); await page.waitForTimeout(300);
  await page.evaluate(() => { const it = [...document.querySelectorAll('[data-goto="inpatient_services"]')].find(e => e.getClientRects().length) || document.querySelector('[data-goto="inpatient_services"]'); const g = it.closest('details'); if (g) g.open = true; it.scrollIntoView({ block: 'center' }); });
  await page.waitForTimeout(200);
  await snap('s1-menu.png', [{ sel: '[data-goto="reception_services"]', n: 1 }, { sel: '[data-goto="inpatient_services"]', n: 2 }]);
  // 2) the new screen
  await page.locator('[data-goto="inpatient_services"]:visible').first().click();
  await page.waitForSelector('[data-inpatient-services]');
  await page.waitForTimeout(200);
  await snap('s2-inpatient.png', [{ sel: '.ips-title', n: 1 }, { sel: '.ips-lead', n: 2 }, { sel: '.ips-parts', n: 3 }, { sel: '[data-ips-close]', n: 4, side: 'left' }]);
  // 3) the renamed outpatient tab: the header title
  await page.evaluate(() => window.SSMPDGotoTab('reception_services'));
  await page.waitForTimeout(800);
  // the first-visit «شرح» window opens by itself — close it with its ✕ like a user
  await page.evaluate(() => { const x = [...document.querySelectorAll('button')].filter(b => b.getClientRects().length && /^[✕×]$/.test(b.textContent.trim())).pop(); if (x) x.click(); });
  await page.waitForTimeout(400);
  await snap('s3-outpatient.png', [{ sel: '#brand-section-name .brand-section', n: 1, side: 'left' }, { sel: '.rx-header h2', n: 2, side: 'left' }]);
  await ctx.close();
}
const P = [];
P.push(['الاسمين في القايمة', K.step({ img: 's1-menu.png', n: 1, title: 'الاسمين في القايمة', items: [
  `افتح قايمة المستخدم (الدايرة فوق) وتحت ${b('الاستقبال والمرضى')}:`,
  `${k(1)} ${b('خدمات العيادات الخارجية')} — ده الاسم الجديد لـ${b('الاستقبال والخدمات')}.`,
  `${k(2)} ${b('خدمات الإقامة الداخلية')} — تاب جديد لمستشفى زمزم.`],
  tip: 'لو كتبت «الاستقبال والخدمات» في البحث فوق هيوصلك لـ«خدمات العيادات الخارجية» برضه.' })]);
P.push(['شاشة «خدمات الإقامة الداخلية»', K.step({ img: 's2-inpatient.png', n: 2, title: 'شاشة «خدمات الإقامة الداخلية»', items: [
  `${k(1)} العنوان: ${b('خدمات الإقامة الداخلية — مستشفى زمزم')}.`,
  `${k(2)} الشاشة لسه بتتجهز خطوة بخطوة، وكل جزء بيظهر هنا أول ما يتعتمد.`,
  `${k(3)} الأجزاء الجاية: لوحة الأسرّة، دخول جديد والحجز، ملف الحالة والحساب المفتوح، العمليات، الفاتورة وإذن الخروج، الموافقات والمطالبات.`,
  `${k(4)} ✕ بيقفل الشاشة ويرجّعك للي كنت فيه.`],
  ok: 'الشاشة دي قراية بس دلوقتي — مفيش أي زرار بيغيّر حاجة.' })]);
P.push(['«خدمات العيادات الخارجية»', K.step({ img: 's3-outpatient.png', n: 3, title: '«خدمات العيادات الخارجية»', items: [
  `${k(1)} الاسم فوق و ${k(2)} عنوان الشاشة بقوا ${b('خدمات العيادات الخارجية')}.`,
  'هي نفس شاشة الاستقبال اللي تعرفها — الحجز والتحصيل وتشغيل اليوم والورديات.',
  'مفيش زرار اتشال ولا صلاحية اتغيّرت.'] })]);
P.push(['مين بيشوف إيه', K.step({ n: 4, title: 'مين بيشوف إيه', items: [
  `${b('خدمات الإقامة الداخلية')}: السوبر أدمن والمدير العام بس.`,
  `${b('خدمات العيادات الخارجية')}: نفس اللي كانوا بيشوفوا ${b('الاستقبال والخدمات')} بالظبط (الاستقبال، خدمة العملاء، التمريض، الحسابات…).`,
  `دور ${b('استقبال')} نفسه اسمه زي ما هو.`] })]);
fs.mkdirSync(D, { recursive: true });
const titles = ['الغلاف', 'المحتوى'].concat(P.map(p => p[0]));
fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/zamzam-step2.titles.json'), JSON.stringify(titles, null, 1) + '\n');
(async () => {
  const { chromium } = require('playwright'), br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    await shots(br);
    fs.writeFileSync(path.join(D, 'guide.html'), K.html('خدمات العيادات الخارجية وخدمات الإقامة الداخلية', 'الاسم الجديد لشاشة الاستقبال + شاشة مستشفى زمزم الجديدة<br>دليل الإدارة — ديسمبر 2026', P.map(p => p[0]), P.map(p => p[1])).replace(/src="(s\d-[a-z]+\.png)"/g, (m, f) => 'src="file://' + path.join(D, f) + '"'));
    if (process.argv.includes('--html-only')) { console.log('html + shots ok'); return; }
    await K.pdf(br, path.join(D, 'guide.html'), path.join(D, 'خدمات-العيادات-والإقامة.pdf'));
  } finally { await br.close(); }
  console.log('pdf ok — ' + titles.length + ' titles');
})().catch(e => { console.error(e); process.exit(1); });
