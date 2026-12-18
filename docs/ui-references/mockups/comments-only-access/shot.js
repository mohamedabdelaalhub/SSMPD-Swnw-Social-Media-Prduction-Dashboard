// Mockup screenshots with FAKE data. PW_CHROMIUM=/opt/pw-browsers/chromium node docs/ui-references/mockups/comments-only-access/shot.js
const { chromium } = require('playwright'), path = require('path');
(async () => {
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM });
  const names = { 1: 'permissions-screen', 2: 'list-screen', 3: 'conversation-screen', 4: 'owner-questions' };
  for (const s of [1, 2, 3, 4]) {
    const p = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
    await p.goto('file://' + path.join(__dirname, 'mock.html') + '?s=' + s);
    await p.screenshot({ path: path.join(__dirname, `${s}-${names[s]}.png`), fullPage: true });
    console.log(s, (await p.evaluate(() => document.documentElement.scrollWidth > innerWidth + 1)) ? 'OVERFLOW' : 'no overflow'); await p.close();
  }
  // one PDF with the four phone screens
  const p = await b.newPage({ viewport: { width: 390, height: 844 } });
  await p.goto('file://' + path.join(__dirname, 'mock.html') + '?s=1');
  await p.evaluate(() => { document.querySelectorAll('.s').forEach((e) => { e.classList.add('on'); e.style.pageBreakAfter = 'always'; }); });
  await p.pdf({ path: path.join(__dirname, 'comments-only-access.pdf'), width: '390px', height: '900px', printBackground: true });
  await b.close();
})();
