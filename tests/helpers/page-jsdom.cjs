// jsdom with the globals the real page always has (assets/index): assets/js/money-format.js loads right after
// latin-digits.js, so any dashboard script may call window.SSMPDMoney.format(…) (owner 2026-12-12 «ابدأ ترتيب الكود» —
// one place for how money is written). A test that builds its own window and loads a screen that writes amounts uses
//   const {JSDOM}=require('./helpers/page-jsdom.cjs');   // same API as require('jsdom')
// instead of require('jsdom'). A vm context loads the file itself: vm.runInContext(moneyFormatSource, ctx).
const path = require('node:path'), fs = require('node:fs');
const jsdom = require(require.resolve('jsdom', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd(), __dirname] }));
const moneyFormatSource = fs.readFileSync(path.join(__dirname, '..', '..', 'assets', 'js', 'money-format.js'), 'utf8');
function installPageGlobals(w) {
  if (w && !w.SSMPDMoney) new Function('window', 'globalThis', moneyFormatSource)(w, w);
  return w;
}
class JSDOM extends jsdom.JSDOM {
  constructor(...args) { super(...args); installPageGlobals(this.window); }
}
module.exports = Object.assign({}, jsdom, { JSDOM, installPageGlobals, moneyFormatSource });
