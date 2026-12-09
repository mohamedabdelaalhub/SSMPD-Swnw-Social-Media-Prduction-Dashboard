// «طلبات الاستقبال في الشريط البرتقاني» — the «دليل النظام» guide for the approvers (owner 2026-12-09: «عايزها برضو تظهر اي طلب يطلع من
// الريسبشن محتاج اعتماد يظهر في الكارت الاورنج اللي بيبقى موجود من فوق خالص ده»; standing rule: phone screenshots with numbered markers).
// Real app (index.html, every script / stylesheet), fake backend with TEST data only, super admin, 390 wide (2x), numbered call-outs.
// Run: node docs/guides/reception-approvals-guide-v1/build.cjs → .guide-out/reception-approvals-src/{guide.html, *.png, طلبات-الاستقبال-للاعتماد.pdf}
//   (git-ignored: the PDF lives in the private «system-guides» bucket) + scripts/guides/reception-approvals.titles.json (committed).
// Publish (main chat, service role): node scripts/publish-guide.mjs .guide-out/reception-approvals-src/طلبات-الاستقبال-للاعتماد.pdf
//   --slug reception-approvals --title "طلبات الاستقبال في الشريط البرتقاني" --summary "كل طلب محتاج اعتماد من فوق — افتح، اعتمد أو ارفض"
//   --roles super_admin,general_manager,financial_manager,accountant --titles scripts/guides/reception-approvals.titles.json --sort 70 --publish
const fs = require('fs'), path = require('path'), K = require('../_lib/guide-kit.cjs');
const D = path.join(K.ROOT, '.guide-out', 'reception-approvals-src'), b = t => `<b>«${t}»</b>`, k = n => `<span class="k">${n}</span>`;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const WS = '11111111-1111-4111-8111-111111111111';
async function shots(browser) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 }), page = await ctx.newPage();
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(K.ROOT, u); if (!fs.existsSync(f)) return r.fulfill({ status: 404, body: '' }); r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }); });
  await page.route(/^https?:\/\/(?!app\.test)/, r => { if (/supabase-js/.test(r.request().url())) return r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }); r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }); });
  await page.addInitScript(WS => {
    const now = Date.now(), ago = m => new Date(now - m * 60000).toISOString();
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'المدير', role: 'super_admin', active: true, created_at: ago(0), has_archive_access: true };
    const R = [
      { source: 'source_fix', id: 'sf1', kind: 'source_fix', workspace_id: WS, amount: 400, visit_no: 512, patient: 'مريض تجريبي 1', from_label: 'مباشر', to_label: 'فيزيتا', reason: 'مباشر ← فيزيتا — المريض حاجز من فيزيتا', by: 'موظف استقبال', at: ago(300), mine: false },
      { source: 'legacy_package', id: 'lp1', kind: 'legacy_package', workspace_id: WS, amount: 3000, patient: 'مريض تجريبي 2', service: 'باكج ليزر 6 جلسات', reason: 'باكج ليزر 6 جلسات — مدفوع 2026-10-01 · إيصال R-9', by: 'موظف استقبال', at: ago(240), mine: false },
      { source: 'follow_up_ext', id: 'fu1', kind: 'follow_up_ext', workspace_id: WS, days: 2, visit_no: 498, patient: 'مريض تجريبي 5', doctor: 'د. تجريبي', reason: 'مدّ 2 أيام — المريض مسافر', by: 'موظف استقبال', at: ago(90), mine: false },
      { source: 'drawer', id: 'dr1', kind: 'advance', step: 1, amount: 500, subject: 'موظف تجريبي', reason: 'سلفة', by: 'كاشير', at: ago(30), mine: false },
      { source: 'drawer', id: 'dr2', kind: 'incentive', step: 1, amount: 200, subject: 'المدير', reason: 'طلب تجريبي', by: 'المدير', at: ago(10), mine: true },
      { source: 'error_report', id: 'er1', kind: 'source', workspace_id: WS, amount: 800, visit_no: 464, patient: 'مريض تجريبي 7', doctor: 'د. تجريبي', service: 'جلسة', reason: 'بدل واتساب لترشيح من الدكتورة', by: 'موظف استقبال', at: ago(5), mine: false,
        report: { id: 'er1', kind: 'source', description: 'بدل واتساب لترشيح من الدكتورة', status: 'open', appointment_id: 'ap-1', visit_no: 464, patient: 'مريض تجريبي 7', doctor: 'د. تجريبي', service: 'جلسة', amount: 800 } }];
    window.__inbox = { visible: true, can_review: true, treasury: { configured: false }, shifts: [], open_shifts: [], handovers: [], requests: R, counts: { total: 5, requests: 5 } };
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signInWithPassword: () => Promise.resolve({ data: {}, error: null }), signOut: () => Promise.resolve({}), onAuthStateChange: () => {} },
      rpc: (n, a) => { if (n === 'clinic_finance_corrections') { const p = (a && a.p_payload) || {};
          if (a.p_action === 'context') return Promise.resolve({ data: { age_days: 0, source: 'whatsapp', source_label: 'واتساب', credit: 0, invoices: [], receipts: [] }, error: null });
          if (a.p_action === 'impact') return Promise.resolve({ data: { kind: 'source_fix', credit: 0, drawer: 0, lines: [{ key: 'source', label: 'مصدر الحجز', before: 'واتساب', after: 'تحويل من دكتور' }, { key: 'drawer', label: 'الخزنة', change: 0 }] }, error: null }); }
        return Promise.resolve({ data: n === 'list_admins_basic' ? [ME] : n === 'clinic_review_inbox' ? window.__inbox : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, WS);
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForFunction(() => window.SSMPDReviewInbox && window.SSMPDApprovalsBanner);
  await page.evaluate(() => window.SSMPDReviewInbox.load(true)); await page.evaluate(() => window.SSMPDApprovalsBanner.tick());
  await page.waitForSelector('[data-apb-bar]');
  const snap = async (name, marks) => { await page.evaluate(() => document.activeElement && document.activeElement.blur && document.activeElement.blur()); await K.mark(page, marks); await page.waitForTimeout(150); await page.screenshot({ path: path.join(D, name) }); await K.clear(page); };
  await snap('s1-bar.png', [{ sel: '[data-apb-bar] .apb-n', n: 1 }, { sel: '[data-apb-open]', n: 2, side: 'left' }, { sel: '[data-apb-bell]', n: 3 }]);
  await page.click('[data-apb-open]'); await page.waitForSelector('[data-apb-modal] [data-apb-item]');
  await snap('s2-window.png', [{ sel: '[data-apb-title]', n: 1 }, { sel: '[data-apb-item] .tri-kind', n: 2, nth: 1 }, { sel: '[data-tri-do="approve"]', n: 3, nth: 1 }, { sel: '[data-tri-do="reject"]', n: 4, nth: 1, side: 'left' }, { sel: '[data-apb-close]', n: 5, side: 'left' }]);
  await page.evaluate(() => { const it = [...document.querySelectorAll('[data-apb-item]')].pop(); it.scrollIntoView({ block: 'center' }); });
  await snap('s3-mine.png', [{ sel: '[data-apb-item] .tri-mine', n: 1 }]);
  await page.evaluate(() => document.querySelector('[data-tri-key="legacy_package:lp1"][data-tri-do="approve"]').scrollIntoView({ block: 'center' }));
  await page.click('[data-tri-key="legacy_package:lp1"][data-tri-do="approve"]'); await page.waitForSelector('.tri-modal form');
  await page.fill('.tri-modal input[name=note]', 'راجعت الإيصال');
  await page.click('.tri-modal [data-tri-x]'); await page.waitForTimeout(100);
  await page.evaluate(() => document.querySelector('[data-tri-report="er1"]').scrollIntoView({ block: 'center' }));
  await snap('s5-report.png', [{ sel: '[data-tri-report="er1"]', n: 1 }]);
  await page.click('[data-tri-report="er1"]'); await page.waitForSelector('[data-cr-win] [data-cr-impact]');
  await page.selectOption('[data-cr-win] [data-cr-source]', 'doctor_referral').catch(() => {}); await page.fill('[data-cr-win] [data-cr-why]', 'المريض جاي بترشيح من الدكتورة'); await page.waitForTimeout(250);
  await page.evaluate(() => document.querySelector('[data-cr-win] [name=cr-fix][value="source_fix"]').scrollIntoView({ block: 'start' }));
  await snap('s6-edit.png', [{ sel: '[data-cr-win] [name=cr-fix][value="source_fix"]', n: 1, pad: 10 }, { sel: '[data-cr-win] [data-cr-source]', n: 2 }]);
  await page.evaluate(() => document.querySelector('[data-cr-win] [data-cr-send]').scrollIntoView({ block: 'end' }));
  await snap('s7-send.png', [{ sel: '[data-cr-win] [data-cr-impact]', n: 3 }, { sel: '[data-cr-win] [data-cr-send]', n: 4 }]);
  await page.click('[data-cr-win] [data-cr-x]');
  await page.click('[data-apb-open]').catch(() => {}); await page.waitForSelector('[data-apb-modal] [data-apb-item]');
  await page.evaluate(() => document.querySelector('[data-tri-key="legacy_package:lp1"][data-tri-do="approve"]').scrollIntoView({ block: 'center' }));
  await page.click('[data-tri-key="legacy_package:lp1"][data-tri-do="approve"]'); await page.waitForSelector('.tri-modal form');
  await page.fill('.tri-modal input[name=note]', 'راجعت الإيصال');
  await snap('s4-decide.png', [{ sel: '.tri-modal .tri-note', n: 1 }, { sel: '.tri-modal input[name=note]', n: 2 }, { sel: '.tri-modal button[type=submit]', n: 3 }, { sel: '.tri-modal [data-tri-x]', n: 4, side: 'left' }]);
  await ctx.close();
}
const P = [];
P.push(['الشريط البرتقاني فوق', K.step({ img: 's1-bar.png', n: 1, title: 'الشريط البرتقاني فوق', items: [
  `${k(1)} عدد الطلبات اللي مستنية قرارك إنت — في كل شاشات الداشبورد، وجنبه أقدم طلب من إمتى.`,
  `${k(2)} ${b('افتح الطلبات')} بيفتح القايمة كلها.`,
  `${k(3)} نفس العدد على الجرس فوق — دوس عليه بيفتح نفس القايمة.`],
  tip: 'أي طلب جديد بيزوّد العدد بيعمل صوت هادي ورسالة صغيرة «طلب جديد مستني موافقتك».' })]);
P.push(['قايمة الطلبات', K.step({ img: 's2-window.png', n: 2, title: 'قايمة الطلبات', items: [
  `${k(1)} العنوان وعدد الطلبات.`,
  `${k(2)} نوع الطلب، وجنبه المريض أو الموظف والمبلغ لو فيه فلوس، وتحته السبب ومين طلبه والساعة.`,
  `${k(3)} ${b('اعتماد')} و ${k(4)} ${b('رفض')} — الاتنين بيطلبوا سبب قبل التنفيذ.`,
  `${k(5)} ✕ بيقفل القايمة (أو Esc).`] })]);
P.push(['أنواع الطلبات اللي بتظهر', K.step({ n: 3, title: 'أنواع الطلبات اللي بتظهر', items: [
  `اللي كان بيظهر قبل كده: ${b('تصحيح مصدر الحجز')}، الخصومات، الإلغاء والاسترداد وتصحيح الدفع، الصرف للدكاترة من الديسك، ${b('شاملة الأدوية والمستلزمات')}.`,
  `الجديد (كان في شاشته بس): ${b('باكج مدفوع قبل السيستم')} — للسوبر أدمن والمدير المالي.`,
  `${b('زيارات كارت العيلة القديمة')} — للأدوار المحددة في إعداد كارت العيلة (السوبر أدمن والمدير المالي).`,
  `${b('تعديل أو مسح ملاحظة المريض')} — لمدير الاستقبال والسوبر أدمن.`,
  `${b('مدّ صلاحية المتابعة')} — للحسابات والمدير المالي والمدير العام والسوبر أدمن.`,
  `${b('شراء من برا')} (فوق حد الاعتماد أو من غير إيصال) — للمخزن والحسابات.`,
  `${b('صرف من الدرج')}: سلفة أو حافز = موافقة أولى من المدير العام أو السوبر أدمن، وبعدها موافقة تانية من المدير المالي (شخص مختلف). فاتورة مورد = المحاسب أو المدير المالي.`],
  ok: 'كل طلب بيظهر بس للي من حقه يعتمده، والاعتماد بيتنفذ بنفس طريقة شاشته الأصلية بالظبط.' })]);
P.push(['طلبك إنت', K.step({ img: 's3-mine.png', n: 4, title: 'طلبك إنت', items: [
  `${k(1)} لو إنت اللي عامل الطلب بيظهر مكتوب عليه ${b('طلبك — لازم حد تاني يعتمده')} ومن غير زراير.`,
  'ومش بيتحسب في العدد اللي على الشريط.'] })]);
P.push(['الاعتماد أو الرفض', K.step({ img: 's4-decide.png', n: 5, title: 'الاعتماد أو الرفض', items: [
  `${k(1)} ${b('اللي هيحصل')}: إيه اللي هيتنفذ لو اعتمدت.`,
  `${k(2)} اكتب سبب القرار (إجباري — 3 حروف على الأقل).`,
  `${k(3)} دوس الزرار — الطلب بيختفي من القايمة والعدد بيقل.`,
  `${k(4)} ✕ يرجّعك للقايمة من غير ما يحصل حاجة.`],
  warn: 'لو السيرفر رفض (مثلاً الطلب اتراجع من حد تاني)، السبب بيظهر بالأحمر جوه النافذة ومفيش حاجة بتتنفذ.' })]);
P.push(['بلاغ غلطة من الاستقبال', K.step({ img: 's5-report.png', n: 6, title: 'بلاغ غلطة من الاستقبال', items: [
  `لما الاستقبال يدوس ${b('في غلطة')} على زيارة، البلاغ بيظهر هنا: ${b('بلاغ غلطة من الاستقبال: مصدر غلط')} مثلاً، ومعاه الزيارة والمبلغ واللي بلّغ.`,
  `${k(1)} مفيهوش اعتماد ورفض — فيه ${b('افتح وعدّل')} بيفتح شاشة ${b('تعديل')} بتاعة الحسابات على نفس البلاغ.`] })]);
P.push(['شاشة «تعديل»', K.step({ img: 's6-edit.png', n: 7, title: 'شاشة «تعديل»', items: [
  `${k(1)} نوع التعديل بيبقى متختار لوحده من نوع البلاغ (مصدر غلط ← ${b('مصدر الحجز')}) — وتقدر تغيّره.`,
  `${k(2)} اختار المصدر الصح (بتقدر تكتب للبحث).`, 'اكتب سبب التعديل (إجباري).'] })]);
P.push(['الأثر و«ابعت للاعتماد»', K.step({ img: 's7-send.png', n: 8, title: 'الأثر و«ابعت للاعتماد»', items: [
  `${k(3)} ${b('الأثر لو اتعتمد')}: إيه اللي هيتغيّر بالظبط قبل ما تبعت.`,
  `${k(4)} ${b('ابعت للاعتماد')} — التعديل نفسه بيظهر في الشريط البرتقاني للي هيعتمده (المدير المالي).`],
  tip: 'لو المريض ليه فلوس زيادة بيظهر سؤال: تفضل رصيد ولا تترجع له — لازم تختار قبل ما الزرار يشتغل.' })]);
fs.mkdirSync(D, { recursive: true });
const titles = ['الغلاف', 'المحتوى'].concat(P.map(p => p[0]));
fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/reception-approvals.titles.json'), JSON.stringify(titles, null, 1) + '\n');
(async () => {
  const { chromium } = require('playwright'), br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    await shots(br);
    fs.writeFileSync(path.join(D, 'guide.html'), K.html('طلبات الاستقبال في الشريط البرتقاني', 'كل طلب محتاج اعتماد من فوق — افتح، اعتمد أو ارفض<br>دليل المعتمدين — ديسمبر 2026', P.map(p => p[0]), P.map(p => p[1])).replace(/src="(s\d-[a-z]+\.png)"/g, (m, f) => 'src="file://' + path.join(D, f) + '"'));
    if (process.argv.includes('--html-only')) { console.log('html + shots ok'); return; }
    await K.pdf(br, path.join(D, 'guide.html'), path.join(D, 'طلبات-الاستقبال-للاعتماد.pdf'));
  } finally { await br.close(); }
  console.log('pdf ok — ' + titles.length + ' titles');
})().catch(e => { console.error(e); process.exit(1); });
