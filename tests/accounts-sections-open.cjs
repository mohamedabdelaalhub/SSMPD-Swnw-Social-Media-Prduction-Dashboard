// ci:fast
// Full screen check 2026-12-31: pressing «تقرير التوريدات» and «حسابات التحويل» in «الحسابات» did nothing. The side rail (accounting-shell.js) listed
// them, but finance-cash.js opens a section only if one of its groups holds it. Every cash section of the rail must be in a group.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const read = f => fs.readFileSync(path.join(__dirname, '..', 'assets/js/finance', f), 'utf8');
const w = new JSDOM('<body></body>', { runScripts: 'outside-only' }).window; w.eval(read('accounting-shell.js')); const S = w.SSMPDAccountingShell;
const fc = read('finance-cash.js'), groups = new Function('var groups=' + /var groups=(\[[\s\S]*?\]\}\]);/.exec(fc)[1] + ';' + /groups\.forEach\(function\(g\)\{if\(g\.id==='reports'\).*/.exec(fc)[0] + ';return groups')();
const known = new Set(groups.flatMap(g => g.items)), rail = S.groups.flatMap(g => Array.from(g.items, i => i[0])).filter(id => S.kind(id) === 'cash');
assert(rail.length > 20); assert.equal(rail.filter(id => !known.has(id)).join(' '), '', 'rail sections that open nothing');
console.log('PASS every accounts section in the rail opens (' + rail.length + ')');
