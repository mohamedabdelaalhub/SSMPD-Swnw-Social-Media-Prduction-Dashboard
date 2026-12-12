// ci:fast
// «شكل المبالغ» (owner 2026-12-12 «ابدأ ترتيب الكود», refactor area 1): one helper writes every amount —
// assets/js/money-format.js (window.SSMPDMoney.format). 1) the helper's output; 2) the page loads it right after
// latin-digits.js; 3) guard: no dashboard file brings back its own money formatter (function money / fmtMoney must call
// SSMPDMoney), so the same amount cannot look different on two screens again.
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { JSDOM } = require('./helpers/page-jsdom.cjs');
const M = new JSDOM('').window.SSMPDMoney;
assert.equal(M.format(1500), '1,500');
assert.equal(M.format(1250.5), '1,250.5');
assert.equal(M.format(1234.567), '1,234.57');
assert.equal(M.format(1500, { fixed: true }), '1,500.00');
assert.equal(M.format(1500, { unit: 'ج.م' }), '1,500 ج.م');
assert.equal(M.format(1234.5678, { max: 0, unit: 'ج' }), '1,235 ج');
assert.equal(M.format(null), '0');
assert.equal(M.format(undefined, { fixed: true }), '0.00');
assert.equal(M.format('abc'), '0', 'never «NaN» on a screen');
assert.equal(M.format('1500'), '1,500');
assert.equal(M.format(null, { dash: true }), '—');
assert.equal(M.format('', { dash: true }), '—');
assert.equal(M.format(0, { dash: true }), '0');
const w = new JSDOM('').window;
assert.equal(w.SSMPDMoney.format(0, { hideZero: true }), '0');
w.SSMPDMoneyHidden = true;
assert.equal(w.SSMPDMoney.format(0, { hideZero: true }), '—', 'money hidden for the role: zero shows —');
assert.equal(w.SSMPDMoney.format(250, { hideZero: true }), '250');
assert.ok(!/[٠-٩]/.test(M.format(1234567.89, { locale: 'ar-EG-u-nu-latn', fixed: true })), 'digits 0-9 (rule 8)');

const entry = JSON.parse(fs.readFileSync('assets/index/money-format.js.json', 'utf8'));
assert.deepEqual(entry, { src: 'assets/js/money-format.js', after: 'latin-digits.js' }, 'loaded right after latin-digits.js');

const bad = [];
(function walk(dir) {
  for (const f of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, f.name);
    if (f.isDirectory()) { walk(p); continue; }
    if (!f.name.endsWith('.js') || p === path.join('assets', 'js', 'money-format.js')) continue;
    const src = fs.readFileSync(p, 'utf8');
    const re = /(?:function (?:money|fmtMoney)\s*\(\s*\w+(?:\s*,\s*\w+)?\s*\)\s*\{|const money\s*=\s*\w+\s*=>)/g;
    let m;
    while ((m = re.exec(src))) {
      const body = src.slice(m.index, m.index + 400);
      if (/async/.test(src.slice(Math.max(0, m.index - 6), m.index))) continue; // leads-latest-booking: a loader, not a formatter
      if (/toLocaleString|NumberFormat/.test(body.split(/\n/)[0]) && !/SSMPDMoney\.format/.test(body.split(/\n/)[0])) bad.push(p + ':' + src.slice(0, m.index).split('\n').length);
    }
  }
})(path.join('assets', 'js'));
assert.deepEqual(bad, [], 'a money formatter must call window.SSMPDMoney.format (assets/js/money-format.js), not format the number itself');
console.log('money-format: OK');
