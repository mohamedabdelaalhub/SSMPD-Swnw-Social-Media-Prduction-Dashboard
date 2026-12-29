// ci:fast
// «إزاي تسجّل المصروفات» (owner 2026-12-09: «في الحسابات اعمل لي دليل ازاي نسجل المصروفات الثابتة دي وازاي نسجل المصروفات المتغيرة
// اللي مش مرتبطة بعملاء، واعمل لي دليل على دليل السيستم»).
//  1. The help article assets/help/articles/expenses-how-to.json: tab «accounting», exact button names that exist in the screens' source,
//     and in the real help panel (dashboard-help.js) for a financial manager on the accounting tab: it is listed under «الحسابات», opens,
//     a typed question about rent / salaries finds it, and ✕ closes the panel.
//  2. «دليل النظام»: the guide row published by scripts/publish-guide.mjs (slug «expenses», titles scripts/guides/expenses.titles.json,
//     built by docs/guides/expenses-guide-v1/build.cjs) in the real render-guides.js with the mocked server of the system-guides tests:
//     the financial manager and the accountant see the card, typing «المرتبات» finds its page, the reader opens on it and ✕ closes it;
//     reception does not see it (server rule: roles). Fake data only, no patient or staff data.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const { openGuides, GUIDES } = require('./helpers/system-guides-harness.cjs');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');

// ── 1a. the article file and its button names ──
const A = JSON.parse(rd('assets/help/articles/expenses-how-to.json'));
assert.equal(A.id, 'expenses-how-to'); assert.equal(A.tab, 'accounting');
const text = [A.meaning, ...A.steps].join('\n');
const SRC = { 'assets/js/finance/accounting-shell.js': ['الصرف والمستحقات', 'طلبات الصرف', 'المراجعة والتسويات', 'الخزينة الوسيطة', 'مصروفات الورديات', 'المرتبات والسلف', 'سداد التأمينات', 'ضريبة المرتبات', 'مخالصات الموظفين', 'الموردين', 'مصروفات ومطالبات', 'الأرصدة والتصحيحات', 'الشجرة المحاسبية'],
  'assets/js/finance/finance-cash.js': ['طلب صرف أو استرداد'],
  'assets/js/finance/finance-treasury.js': ['مصاريف عمومية', 'نوع الطلب', 'بند المصروف', 'الإيجار', 'الكهرباء', 'المياه', 'الغاز', 'النفايات', 'مصاريف عمومية أخرى', 'طريقة السداد', 'الوردية النقدية', 'المبلغ بالجنيه', 'سبب الطلب / بيان المستند', 'قيد المراجعة', 'مراجعة', 'نثريات', 'إنستا باي'],
  'assets/js/finance/finance-intermediate.js': ['صرف من خزنتي', 'مصروف', 'البند', 'البيان', 'رقم الإيصال / الكارت', 'ابعت للاعتماد'],
  'assets/js/hr/hr-navigation.js': ['المالية', 'الرواتب والاستحقاقات'],
  'assets/js/hr/hr-payroll-workspace.js': ['حساب مرتب من الحضور', 'حساب من السجلات المعتمدة', 'إرسال الاستحقاق للحسابات', 'مكافأة أو خصم أو نسبة خدمة', 'رفع مكافآت وخصومات ونسب', 'مراجعة قواعد الأجر والبنود'],
  'assets/js/finance/finance-business.js': ['سجّل عقد أو مرتب أو سلفة', 'مرتب شهر لموظف', 'عقد موظف جديد', 'طلب صرف مرتب', 'هيتصرف إزاي؟', 'تسجيل طلب', 'سلفة لموظف'],
  'assets/js/finance/drawer-requests.js': ['طلب صرف من الدرج', 'سلفة موظف', 'حافز / باقي نسبة', 'فاتورة مورد'],
  'assets/js/reception/reception-drawer.js': ['درجي', '− مصروف', 'إجراءات سريعة', 'اشتريت حاجة للعيادة من الدرج'],
  'assets/js/reception/reception-home-tiles.js': ['سجّل مصروف'],
  'assets/js/finance/finance-staff-insurance.js': ['تسجيل سداد للجهة'],
  'assets/js/reception/reception-shift-expenses.js': ['صرف من مصروفات الوردية', 'مصروفات الوردية', 'اتراجع ✓', 'رفض'],
  'assets/js/finance/finance-suppliers.js': ['طلب سداد مورد'],
  'assets/js/finance/ledger-editor.js': ['إضافة قيد — مسودة'] };
for (const [file, labels] of Object.entries(SRC)) { const src = rd(file); for (const l of labels) { assert(src.includes(l), l + ' is a real label in ' + file); assert(text.includes(l), l + ' is named in the article'); } }
// shift-expense item names come from the server list (20261126010000)
const items = rd('supabase/migrations/20261126010000_shift_expense_more_items.sql');
for (const l of ['شحن كارت الكهرباء', 'فاتورة المية', 'الإنترنت', 'صيانة', 'تليفونات وباقات موبايل', 'إكراميات']) { assert(items.includes(l)); assert(text.includes(l), l); }
assert(/«مصروفات شهرية متكررة»/.test(text) && /من قالب/.test(text), 'the article sends the fixed monthly amounts to «مصروفات شهرية متكررة» (owner 2026-12-09)');
assert(!/[٠-٩]/.test(JSON.stringify(A)), 'English digits only (rule 8)');
// ── 2a. the guide source: titles = one per PDF page, publish command names the same slug / titles / finance roles ──
const titles = JSON.parse(rd('scripts/guides/expenses.titles.json')), build = rd('docs/guides/expenses-guide-v2/build.cjs'), shots = rd('docs/guides/expenses-guide-v2/shots.cjs');
assert.equal(titles.length, 37, 'one title per PDF page (v2: a phone screen on every page)'); assert.deepEqual(titles.slice(0, 2), ['الغلاف', 'المحتوى']);
assert(titles.includes('«طلب صرف مرتب»') && titles.includes('المصروفات الثابتة — «طلبات الصرف»') && titles.includes('«⋯» — طلب صرف وإجراءات سريعة'));
// v2 (owner 2026-12-09 «اي دليل يبقى فيه شاشة الموبايل»): every page of the guide has a real phone screenshot with numbered call-outs
assert.equal((build.match(/^page\(/gm) || []).length, titles.length - 2, 'one screen per page after the cover and the contents');
assert(/width: W, height: H/.test(shots) && /const W = 390, H = 844, DPR = 2/.test(shots) && /mark\(page, marks/.test(shots), 'phone width 390, scale 2, numbered marks (guide-kit)');
assert(!/محمد عبدالعال|منار|دينا/.test(shots.replace(/const NAMES = \[[^\n]*\n/, '')), 'no real staff names in the screenshot data');
assert(/--slug expenses --title "إزاي تسجّل المصروفات"/.test(build) && /--roles accountant,financial_manager --titles scripts\/guides\/expenses\.titles\.json/.test(build));
const pdf = path.join(ROOT, '.guide-out/expenses-src/تسجيل-المصروفات.pdf');   // built locally by build.cjs (git-ignored)
if (fs.existsSync(pdf)) { const pages = (fs.readFileSync(pdf, 'latin1').match(/\/Type\s*\/Page[^s]/g) || []).length; assert.equal(pages, titles.length, 'built PDF has one page per title'); }

const G = { id: '73000000-0000-4000-8000-000000000060', slug: 'expenses', title: 'إزاي تسجّل المصروفات', summary: 'الثابتة كل شهر، المرتبات، والمصروف اللي بيحصل مرة — خطوة بخطوة',
  roles: ['accountant', 'financial_manager'], pages: titles.length, page_titles: titles, version: 1, sort: 60, updated_at: new Date().toISOString() };

(async () => {
  const browser = await chromium.launch();
  try {
    // ── 1b. the real help panel on the accounting tab ──
    for (const [w, h] of [[1280, 860], [390, 800]]) {
      const page = await browser.newPage({ viewport: { width: w, height: h } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('**/*', r => { const u = new URL(r.request().url()); if (u.origin === 'https://hp.test') { if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><button id="dashboard-help-toggle" type="button">؟</button><main id="view-container"></main></body></html>' }); const f = path.join(ROOT, u.pathname); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
      await page.goto('https://hp.test/');
      for (const c of ['styles', 'dashboard-help']) await page.addStyleTag({ url: '/assets/css/' + c + '.css' });
      await page.evaluate(() => { window.SSMPDAuth = { currentAdmin: { id: 'fm-1', name: 'مدير مالي تجربة', role: 'financial_manager', roles: ['financial_manager'], active: true } }; window.SSMPD_CONFIG = {}; });
      for (const s of ['roles', 'ui-titles', 'search-destinations', 'dashboard-help-data', 'dashboard-help-fields', 'dashboard-help']) await page.addScriptTag({ url: '/assets/js/' + s + '.js' });
      await page.evaluate(() => window.SSMPDDashboardHelp.mount({ tab: () => 'accounting', tabs: () => ['accounting', 'human_resources'], navigate: () => {} }));
      await page.click('#dashboard-help-toggle');
      await page.selectOption('[data-dh-category]', 'accounting');
      const card = page.locator('[data-dh-article="expenses-how-to"]');
      assert.equal(await card.count(), 1, 'listed under «الحسابات»');
      assert.match(await card.textContent(), /الحسابات/);
      await card.click();
      assert.match(await page.textContent('.dh-article'), /إزاي تسجّل المصروفات/);
      assert.match(await page.textContent('.dh-article'), /طلب صرف أو استرداد/);
      // a typed question finds it
      await page.fill('[data-dh-query]', 'ازاي اسجل الايجار والمرتبات كل شهر');
      await page.click('.dh-search [type=submit]');
      assert.match(await page.textContent('.dh-panel'), /إزاي تسجّل المصروفات/);
      const ids = await page.evaluate(() => window.SSMPDDashboardHelp.search('ازاي اسجل مصروف الكهربا والنت', 'accounting').slice(0, 3).map(a => a.id));
      assert(ids.includes('expenses-how-to'), 'search ranks it in the first three: ' + ids);
      await page.click('[data-dh-close]');
      assert.equal(await page.locator('.dh-panel').count(), 0, '✕ closes the help (rule 10)');
      assert.deepEqual(errors, []);
      await page.close();
    }
    // ── 2b. «دليل النظام» ──
    for (const role of ['financial_manager', 'accountant']) {
      const { page, errors } = await openGuides(browser, 390, 800, role, { guides: GUIDES.concat([G]) });
      await page.waitForSelector('[data-sg-open="' + G.id + '"]');
      assert.match(await page.textContent('.sg'), /إزاي تسجّل المصروفات/);
      await page.fill('[data-sg-q]', 'المرتبات');
      await page.waitForTimeout(350);
      const n = titles.indexOf('المرتبات — في الحسابات') + 1;
      const hit = page.locator('.sg-hit[data-sg-open="' + G.id + '"][data-sg-page="' + n + '"]');
      assert.equal(await hit.count(), 1, 'typing «المرتبات» finds the salary page of the guide');
      await hit.click();
      await page.waitForSelector('.sg-reading');
      assert.match(await page.textContent('.sg'), /إزاي تسجّل المصروفات/);
      assert.match(await page.textContent('.sg'), new RegExp('صفحة\\s*' + n + '\\s*من\\s*' + titles.length), 'the reader opens on that page');
      const close = page.locator('.sg [aria-label*="قفل"], .sg [aria-label*="إغلاق"], .sg [data-sg-close]').first();
      await close.click();
      await page.waitForFunction(() => !document.querySelector('.sg-reading'));
      assert.deepEqual(errors, []);
      await page.close();
    }
    {
      const { page, errors } = await openGuides(browser, 1280, 860, 'reception', { guides: GUIDES.concat([G]) });
      await page.waitForSelector('.sg-g, .sg-empty');
      assert.equal(await page.locator('[data-sg-open="' + G.id + '"]').count(), 0, 'reception does not get the accounting guide');
      assert.deepEqual(errors, []);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('expenses guide: help article + «دليل النظام» OK');
})().catch(e => { console.error(e); process.exit(1); });
