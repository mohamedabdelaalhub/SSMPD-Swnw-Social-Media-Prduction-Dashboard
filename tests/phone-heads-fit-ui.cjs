// Full screen check 2026-12-31, phones: in «الخدمات والتسعير» one button stood 62 px off the screen and «+ إضافة خدمة» was squeezed to three lines; in
// «التعليقات» the button «مين بيرد على الرسايل؟» covered the title. The head buttons wrap now. Real Chromium + the real CSS, 390 and 360.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const css = ['styles.css', 'swnw-calm.css', 'finance-calm-screens.css', 'comments-expert.css'].map(f => fs.readFileSync(path.join(__dirname, '../assets/css', f), 'utf8')).join('\n');
const html = `<html dir="rtl"><style>${css}</style><body style="margin:14px"><div class="calm calm-one fcl ak-hd"><header class="calm-top"><button class="calm-icon-btn">←</button><div class="fcl-tt"><h4>الخدمات والتسعير</h4></div>
<div class="fcl-hx"><button class="calm-btn quiet">شرح</button><button class="btn btn-primary" id="add">+ إضافة خدمة</button><button class="btn">الأدوية والمستلزمات (شاملة / غير شاملة)</button></div></header></div>
<div id="view-container"><div class="cm-shell calm"><div class="cm-head cm-bar"><button class="cm-ibtn">→</button><div class="cm-bar-title"><h2 id="t">التعليقات</h2></div><div class="cm-bar-end"><button class="btn ghost sm" id="who">مين بيرد على الرسايل؟</button><button class="cm-ibtn">a</button><button class="cm-ibtn">b</button></div></div></div></div></body></html>`;
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 360]) {
      const page = await browser.newPage({ viewport: { width, height: 800 } }); await page.setContent(html);
      const all = await page.$$eval('button', l => l.map(e => { const b = e.getBoundingClientRect(); return [e.textContent, b.left, b.right]; })); for (const [n, l, r] of all) assert(l >= 0 && r <= width, width + ' off the screen: ' + n + ' ' + l + '–' + r);
      assert((await page.$eval('#add', e => e.getBoundingClientRect().height)) < 52, width + ' «+ إضافة خدمة» on one line');
      const hit = await page.evaluate(() => { const g = document.createRange(); g.selectNodeContents(document.getElementById('t')); const a = g.getBoundingClientRect(), b = document.getElementById('who').getBoundingClientRect(); return a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom; });
      assert.equal(hit, false, width + ' the title is not covered'); await page.close();
    }
    console.log('PASS phone heads: every button on the screen, no title covered');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
