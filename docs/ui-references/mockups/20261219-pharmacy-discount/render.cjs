// Mockup renderer (Main 10, 2026-12-19, pharmacy discount — FM + Dr. Dina). NOT BUILT — fake data. Renders the REAL «فاتورة مورد مباشرة»
// screen (inventory-direct-invoice.js + CSS) and adds, in the page only, the proposed «فاتورة صيدلية بسعر البيع» mode: per line
// «سعر البيع للعبوة» + «نسبة الخصم %» → «التكلفة علينا» computed; the item's patient price becomes the pharmacy price (never above it).
// Run from the repo root: node -r <playwright preload> docs/ui-references/mockups/20261219-pharmacy-discount/render.cjs
const { chromium } = require('playwright'), path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '../../../..'), OUT = __dirname;
const css = ['styles', 'inventory-look', 'reception-visit-usage', 'select-search'].filter(f => fs.existsSync(ROOT + '/assets/css/' + f + '.css'))
  .map(f => '<link rel="stylesheet" href="assets/css/' + f + '.css">').join('');
const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">${css}
<style>body{background:#EEF0F3;margin:0;min-height:100vh;padding-top:30px}
.mk-banner{position:fixed;top:0;inset-inline:0;z-index:99999;background:#16212E;color:#fff;font-size:12px;padding:6px 14px;text-align:center}
.mk-new{outline:2px dashed #F15A22;outline-offset:3px;border-radius:8px}
.mk-box{border:2px dashed #F15A22;border-radius:10px;padding:10px 12px;background:#FDEEE7;font-size:13px;line-height:1.8;margin:10px 0}
.mk-box b{color:#16212E}.mk-tog{display:flex;gap:8px;align-items:center;font-weight:700;margin:8px 0}
.mk-tog input{width:20px;height:20px}.mk-ok{color:var(--c-positive,#00B0BD);font-weight:700}.mk-warn{color:#D0402A;font-weight:700}
.mk-calc{font-size:12px;color:#5B6573}</style>
</head><body><div class="mk-banner">تصوّر مقترح — لم يُنفَّذ بعد · بيانات تجريبية</div>
<script src="assets/js/money-format.js"></script><script src="assets/js/latin-digits.js"></script></body></html>`;
const PAGE = path.join(ROOT, '.mock-pharmacy-discount.html'); fs.writeFileSync(PAGE, html);
(async () => {
  const b = await chromium.launch();
  for (const [vw, vh, tag] of [[1280, 820, 'desktop'], [390, 1300, 'mobile']]) {
    const p = await b.newPage({ viewport: { width: vw, height: vh }, deviceScaleFactor: 2 });
    p.on('pageerror', e => console.error('pageerror', e.message));
    await p.goto('file://' + PAGE);
    await p.evaluate(() => { window.SSMPDDb = { client: { rpc: async () => ({ error: null, data: {
      suppliers: [{ id: 's1', name: 'صيدلية الشفاء' }, { id: 's2', name: 'شركة النور للأجهزة الطبية' }],
      locations: [{ id: 'l1', name: 'رئيسي أدوية' }],
      items: [{ id: 'i1', name: 'فورتاميند أقراص', units_per_pack: 30, unit: 'قرص' }, { id: 'i2', name: 'جاست-ريج شراب', units_per_pack: 1, unit: 'زجاجة' },
              { id: 'i3', name: 'أوجمنتين 1 جم', units_per_pack: 14, unit: 'قرص' }] } }) } }; });
    for (const f of ['reception/reception-minicards', 'inventory/inventory-direct-invoice']) await p.addScriptTag({ path: ROOT + '/assets/js/' + f + '.js' });
    await p.evaluate(() => window.SSMPDInventoryDirectInvoice.open());
    await p.waitForSelector('[data-idi]');
    await p.evaluate(() => {
      const card = document.querySelector('[data-idi]'), $ = s => card.querySelector(s), m = n => n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
      $('[name="supplier"]').value = 's1'; $('[name="reference"]').value = 'PH-2291';
      // the new switch
      const tog = document.createElement('label'); tog.className = 'mk-tog mk-new';
      tog.innerHTML = '<input type="checkbox" checked> فاتورة صيدلية بسعر البيع (الخصم مكتوب لكل صنف)';
      $('.idi-add').before(tog);
      // add row: «سعر العبوة» → «سعر البيع للعبوة» + «نسبة الخصم %» + computed cost
      const cost = $('[data-idi-cost]'); cost.placeholder = 'سعر البيع للعبوة'; cost.classList.add('mk-new'); cost.value = '180';
      const pct = document.createElement('input'); pct.placeholder = 'نسبة الخصم %'; pct.className = 'mk-new'; pct.value = '12'; cost.after(pct);
      $('[data-idi-item]').value = 'i3'; $('[data-idi-packs]').value = '5';
      $('[data-idi-hint]').innerHTML = 'العبوة فيها 14 قرص — <b>التكلفة علينا للعبوة: 158.40</b> <span class="mk-calc">(180.00 × (1 − 12%))</span>';
      // lines table with the new columns
      const rows = [['فورتاميند أقراص', 4, 30, 'قرص', 240, 8], ['جاست-ريج شراب', 10, 1, 'زجاجة', 65, 5], ['أوجمنتين 1 جم', 5, 14, 'قرص', 180, 12]];
      const t = $('.idi-t'); t.classList.add('mk-new'); const wr = document.createElement('div'); wr.style.overflowX = 'auto'; t.before(wr); wr.appendChild(t);
      t.querySelector('thead').innerHTML = '<tr><th>الصنف</th><th>عدد العبوات</th><th>سعر البيع للعبوة</th><th>الخصم</th><th>التكلفة علينا</th><th>سعر المريض (للقطعة)</th><th>الإجمالي علينا</th><th></th></tr>';
      let tot = 0, sale = 0;
      t.querySelector('tbody').innerHTML = rows.map(r => { const c = Math.round(r[4] * (1 - r[5] / 100) * 100) / 100; tot += c * r[1]; sale += r[4] * r[1];
        return '<tr><td>' + r[0] + '</td><td dir="ltr">' + r[1] + '</td><td dir="ltr">' + m(r[4]) + '</td><td dir="ltr">' + r[5] + '%</td><td dir="ltr"><b>' + m(c) + '</b></td><td dir="ltr">' + m(r[4] / r[2]) + ' / ' + r[3] + '</td><td dir="ltr">' + m(c * r[1]) + '</td><td><button type="button" class="rvu-x">✕</button></td></tr>'; }).join('');
      $('[data-idi-total]').textContent = m(tot) + ' ج.م';
      const box = document.createElement('div'); box.className = 'mk-box';
      box.innerHTML = '<b>بعد الحفظ:</b><ul style="margin:4px 0;padding-inline-start:18px">' +
        '<li>المخزن والدفاتر بالتكلفة علينا (سعر البيع − الخصم) — إجمالي ' + m(tot) + ' ج.م على حساب الصيدلية.</li>' +
        '<li>سعر الصنف للمريض = سعر الصيدلية للقطعة (سعر ثابت). <span class="mk-ok">المكسب = الخصم: ' + m(sale - tot) + ' ج.م</span></li>' +
        '<li>حد أقصى: <span class="mk-warn">لا يُباع الصنف للمريض بأعلى من سعر الصيدلية</span> — أي تعديل لسعر أعلى يُرفض.</li>' +
        '<li>آخر الشهر: «كشف حساب المورد» للصيدلية يعرض كل الفواتير والمدفوع والمتبقي، والتسوية من «سداد مورد».</li></ul>';
      $('.idi-total').after(box);
    });
    const box = await p.locator('.mc-sheet, [data-idi]').first().boundingBox().catch(() => null);
    await p.screenshot({ path: OUT + '/pharmacy-discount-' + tag + '.png', fullPage: true });
    await p.close();
  }
  await b.close(); fs.unlinkSync(PAGE);
})();
