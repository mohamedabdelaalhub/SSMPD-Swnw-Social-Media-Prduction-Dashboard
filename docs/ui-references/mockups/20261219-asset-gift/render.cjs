// Mockup renderer (owner «جهّز صورة الهدايا», via Main 10, 2026-12-19). NOT BUILT — fake data. Renders the REAL «مصروف أو أصل ثابت»
// screen (finance-asset-choice.js + CSS) and adds, in the page only, a fifth funding «هدية من شركة (بدون مقابل)» with its fields.
// Run from the repo root: node -r <playwright preload> docs/ui-references/mockups/20261219-asset-gift/render.cjs
const { chromium } = require('playwright'), path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '../../../..'), OUT = __dirname;
const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<link rel="stylesheet" href="assets/css/styles.css"><link rel="stylesheet" href="assets/css/finance-cash.css"><link rel="stylesheet" href="assets/css/select-search.css">
<style>[hidden]{display:none!important}body{background:#EEF0F3;margin:0;min-height:100vh}
.mk-banner{position:fixed;top:0;inset-inline:0;z-index:99999;background:#16212E;color:#fff;font-size:12px;padding:6px 14px;text-align:center}
.mk-new{outline:2px dashed #F15A22;outline-offset:3px;border-radius:8px}
.mk-hint{display:block;font-size:12px;color:#5B6573;font-weight:400;margin-top:4px;line-height:1.6}
.mk-opt{border:2px dashed #F15A22;border-radius:10px;padding:10px 12px;background:#FDEEE7;font-size:13px;line-height:1.8;margin-top:10px}
.mk-opt b{color:#16212E}.mk-opt .mk-tag{display:inline-block;background:#F15A22;color:#fff;font-size:11px;font-weight:700;border-radius:999px;padding:0 10px;margin-inline-end:6px}
.mk-opt ul{margin:4px 0 0;padding-inline-start:18px}</style>
</head><body><div class="mk-banner">تصوّر مقترح — لم يُنفَّذ بعد · بيانات تجريبية</div>
<script src="assets/js/money-format.js"></script><script src="assets/js/latin-digits.js"></script></body></html>`;
const PAGE = path.join(ROOT, '.mock-asset-gift.html');
fs.writeFileSync(PAGE, html);
const CR = {
  A: { code: '3120', name: 'أصول مهداة (حقوق ملكية — تُضاف إلى رأس المال)' },
  B: { code: '4123', name: 'إيرادات أخرى — أصول مهداة' } };
(async () => {
  const b = await chromium.launch();
  for (const [vw, vh, tag] of [[1280, 1400, 'desktop'], [390, 2200, 'mobile']]) for (const opt of ['A', 'B']) {
    const p = await b.newPage({ viewport: { width: vw, height: vh }, deviceScaleFactor: 2 });
    p.on('pageerror', e => console.error('pageerror', e.message));
    await p.goto('file://' + PAGE);
    await p.evaluate(() => {
      window.SSMPDFinanceControls = { panel: () => '', act: () => false, due: () => 0 };
      window.SSMPDDb = { client: { rpc: async (fn, a) => ({ error: null, data: a.p_action === 'context' ? { can_create: true,
        suppliers: [{ id: 's1', name: 'شركة النور للأجهزة الطبية' }, { id: 's2', name: 'مؤسسة الأمل للتوريدات' }, { id: 's3', name: 'شركة المستقبل للأدوية' }],
        types: [{ id: 't1', name: 'جهاز طبي', life_years: 6 }, { id: 't2', name: 'أثاث مكتبي', life_years: 10 }, { id: 't3', name: 'حاسب آلي', life_years: 3 }],
        expense_accounts: [{ code: '05040201', name: 'مصاريف مستلزمات طبية' }] } : {} }) } };
    });
    for (const f of ['finance/finance-supplier-invoices', 'finance/finance-asset-choice']) await p.addScriptTag({ path: ROOT + '/assets/js/' + f + '.js' });
    await p.evaluate(() => window.SSMPDAssetChoice.open({}));
    await p.waitForSelector('[data-fund]');
    await p.evaluate(({ cr, opt }) => {
      const body = document.querySelector('[data-asch-body]'), $ = s => body.querySelector(s);
      // the fifth funding, selected
      const fund = $('[data-fund]'); const o = document.createElement('option'); o.value = 'gift'; o.textContent = 'هدية من شركة (بدون مقابل)'; fund.appendChild(o); fund.value = 'gift';
      fund.closest('label').classList.add('mk-new');
      body.querySelectorAll('[data-row="supplier"],[data-row="cash"]').forEach(e => { e.hidden = true; });
      // gift fields
      const g2 = $('[data-name]').closest('.asch-g2');
      const company = document.createElement('label'); company.className = 'mk-new';
      company.innerHTML = 'الشركة المُهدية<select><option>شركة النور للأجهزة الطبية</option><option>مؤسسة الأمل للتوريدات</option><option>شركة المستقبل للأدوية</option><option>شركة غير موجودة في القائمة — اكتب اسمها</option></select>';
      g2.prepend(company);
      $('[data-name]').value = 'جهاز رسم قلب (ECG)';
      const cost = $('[data-cost]'); cost.value = '45000';
      cost.closest('label').firstChild.textContent = 'القيمة التقديرية (سعر السوق)';
      cost.closest('label').classList.add('mk-new');
      const h = document.createElement('small'); h.className = 'mk-hint'; h.textContent = 'لم ندفع شيئًا، لكن هذه القيمة لازمة لحساب الإهلاك الشهري وتسجيل الأصل في دفاتر المركز.'; cost.closest('label').appendChild(h);
      const letter = document.createElement('label'); letter.className = 'mk-new';
      letter.innerHTML = 'خطاب الإهداء (اختياري)<input placeholder="رقم الخطاب أو مرجعه" value="خطاب 2026/118"><small class="mk-hint">📎 إرفاق صورة الخطاب</small>';
      g2.appendChild(letter);
      // asset part as today: type + start + residual, then the depreciation box
      const type = $('[data-type]'); type.value = 't1';
      const dy = 6, m = dy * 12, monthly = (45000 / m).toFixed(2);
      $('[data-default]').textContent = '6 سنين / 16.67% سنويًا';
      $('[data-monthly]').textContent = Number(monthly).toLocaleString('en-US', { minimumFractionDigits: 2 }) + ' ج.م';
      $('[data-start]').value = '2026-12-20';
      // the entry preview
      const post = $('[data-post]'); post.classList.add('mk-new');
      post.innerHTML = 'Dr 1211 تكلفة الأصول الثابتة 45,000.00 ج.م<br>Cr ' + cr.code + ' ' + cr.name + ' 45,000.00 ج.م';
      // the two open decisions, clearly marked
      const note = document.createElement('div'); note.className = 'mk-opt';
      note.innerHTML = '<span class="mk-tag">قرار مفتوح</span><b>(أ) الحساب المقابل — الصورة دي بتعرض الاختيار ' + (opt === 'A' ? '«أ»' : '«ب»') + ':</b><ul>' +
        '<li' + (opt === 'A' ? ' style="font-weight:700"' : '') + '>«أ» حساب حقوق ملكية جديد «أصول مهداة» — يُضاف إلى رأس المال (رغبة المالك).</li>' +
        '<li' + (opt === 'B' ? ' style="font-weight:700"' : '') + '>«ب» إيرادات أخرى — أصول مهداة (يظهر في قائمة الدخل).</li></ul>' +
        'يُراجَع مع المحاسب الخارجي بسبب الضرائب. رقم الحساب مقترح.<br>' +
        '<span class="mk-tag">قرار مفتوح</span><b>(ب) التقييم:</b> القيمة التقديرية يكتبها المحاسب، ويعتمدها المدير المالي (شخص غير اللي سجّل).<br>' +
        'لا توجد خانات خزينة أو بنك أو مستحقات مورد — مفيش فلوس اتدفعت.';
      post.after(note);
    }, { cr: CR[opt], opt });
    await p.evaluate(() => { const s = document.querySelector('.sinv'); if (s) { s.style.maxHeight = 'none'; } const bk = document.querySelector('.asch-back'); if (bk) { bk.style.position = 'static'; bk.style.minHeight = '100vh'; bk.style.paddingTop = '34px'; } });
    await p.waitForTimeout(300);
    await p.screenshot({ path: `${OUT}/asset-gift-${opt === 'A' ? 'a-equity' : 'b-income'}-${tag}.png`, fullPage: true });
    await p.close();
  }
  await b.close(); fs.unlinkSync(PAGE);
})().catch(e => { console.error(e); try { fs.unlinkSync(PAGE); } catch (_) {} process.exit(1); });
