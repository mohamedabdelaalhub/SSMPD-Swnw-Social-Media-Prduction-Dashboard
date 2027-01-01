// Full screen check 2026-12-31: on a phone the waiting minutes in «تشغيل اليوم» were cut beside a long name («1…» for «41 د»), so a person who
// waited 41 minutes read as 1. The name gives way («…»), the minutes and «متأخر N د» stay whole; a long tag may still shorten. Real Chromium + the real CSS.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const css = ['styles.css', 'today-operations.css'].map(f => fs.readFileSync(path.join(__dirname, '../assets/css', f), 'utf8')).join('\n');
const chip = (name, sub, extra) => '<article class="journey-card is-compact"><button type="button" class="journey-chip"><span class="journey-chip-name">' + name + '</span><span class="journey-chip-sub" data-min>' + sub + '</span>' + (extra || '') + '</button></article>';
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [360, 390, 1280]) {
      const page = await browser.newPage({ viewport: { width, height: 700 } });
      await page.setContent('<html dir="rtl"><style>' + css + '</style><div class="journey-v3"><div class="journey-hour" style="width:' + Math.min(width - 60, 700) + 'px"><b>8 م</b><div class="journey-hour-names">' +
        chip('مريض', '41 د') + chip('مريض تجريبي اسمه طويل جدا من أربع كلمات', '41 د') + chip('مريض تجريبي اسمه طويل', 'متأخر 125 د') + chip('مريض تجريبي', '41 د', '<span class="journey-chip-sub rfu-chip">متابعة مستنية حجز</span>') + '</div></div></div></html>');
      const cut = await page.$$eval('[data-min]', l => l.map(e => { const g = document.createRange(); g.selectNodeContents(e); return g.getBoundingClientRect().width - e.getBoundingClientRect().width; }));
      assert(cut.every(x => x < 0.6), width + ' minutes cut: ' + cut);
      const over = await page.$$eval('.journey-chip', l => l.map(e => e.scrollWidth - e.clientWidth)); assert(over.every(x => x < 2), width + ' the chip holds everything: ' + over);
      if (width < 500) assert(await page.$$eval('.journey-chip-name', l => l[1].scrollWidth > l[1].clientWidth), width + ' the long name is what shortens');
      await page.close();
    }
    console.log('PASS waiting minutes whole at 360/390/1280');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
