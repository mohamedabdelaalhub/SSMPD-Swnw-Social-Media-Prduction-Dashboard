// Mockup screenshots with FAKE data. PW_CHROMIUM=/opt/pw-browsers/chromium node docs/ui-references/mockups/social-cases-lists/shot.js
const { chromium } = require('playwright'), path = require('path');
(async () => {
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM });
  for (const [w, h, n] of [[1440, 900, 'desktop'], [390, 844, 'mobile']]) {
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: n === 'mobile' ? 2 : 1 });
    await p.goto('file://' + path.join(__dirname, 'mock.html'));
    for (const t of ['d', 'b']) { await p.click(`[data-t="${t}"]`); await p.screenshot({ path: path.join(__dirname, `${t === 'd' ? 'cases' : 'bookings'}-${n}.png`), fullPage: true }); }
    console.log(n, (await p.evaluate(() => document.documentElement.scrollWidth > innerWidth + 1)) ? 'OVERFLOW' : 'no overflow'); await p.close();
  }
  await b.close();
})();
