// node shot.cjs <page.html> <state> [<state> ...] -> png/<page>-<state>.png at 390x844 @2x, full page
const { chromium } = require('playwright'), path = require('path');
(async () => {
  const [page, ...states] = process.argv.slice(2), b = await chromium.launch();
  const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
  const p = await ctx.newPage();
  for (const s of states) {
    await p.goto('file://' + path.resolve(__dirname, page) + '?s=' + s);
    await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(200);
    const out = path.join(__dirname, 'png', page.replace('.html', '') + '-' + s + '.png');
    await p.screenshot({ path: out, fullPage: true }); console.log(out);
  }
  await b.close();
})();
