// Playwright with the globals the real page always has (assets/index): assets/js/money-format.js loads right after
// latin-digits.js, so any dashboard script may call window.SSMPDMoney.format(…) (owner 2026-12-12 «ابدأ ترتيب الكود» —
// one place for how money is written). A browser test that builds its own page (setContent, addScriptTag, an inline
// PAGE string) and loads a screen that writes amounts uses
//   const { chromium } = require('./helpers/page-playwright.cjs');   // same API as require('./helpers/page-playwright.cjs')
// Every page and context made from a browser it launches gets money-format.js as an init script, so it is there
// before any page script runs, whatever way the test loads its scripts (same idea as ./page-jsdom.cjs).
const path = require('node:path'), fs = require('node:fs');
const pw = require(require.resolve('playwright', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd(), __dirname] }));
const moneyFormatSource = fs.readFileSync(path.join(__dirname, '..', '..', 'assets', 'js', 'money-format.js'), 'utf8');

async function withPageGlobals(context) { await context.addInitScript({ content: moneyFormatSource }); return context; }

function wrapBrowser(browser) {
  if (!browser || browser.__ssmpdPageGlobals) return browser;
  const newContext = browser.newContext.bind(browser);
  browser.newContext = async (...args) => withPageGlobals(await newContext(...args));
  // browser.newPage(): its own context, closed with the page (as Playwright does)
  browser.newPage = async (...args) => {
    const context = await browser.newContext(...args), page = await context.newPage();
    const close = page.close.bind(page);
    page.close = async (...a) => { try { await close(...a); } finally { await context.close().catch(() => {}); } };
    return page;
  };
  browser.__ssmpdPageGlobals = true;
  return browser;
}

for (const name of ['chromium', 'firefox', 'webkit']) {
  const type = pw[name];
  if (!type || type.__ssmpdPageGlobals) continue;
  const launch = type.launch.bind(type);
  type.launch = async (...args) => wrapBrowser(await launch(...args));
  if (type.launchPersistentContext) {
    const persistent = type.launchPersistentContext.bind(type);
    type.launchPersistentContext = async (...args) => withPageGlobals(await persistent(...args));
  }
  type.__ssmpdPageGlobals = true;
}

module.exports = pw;
