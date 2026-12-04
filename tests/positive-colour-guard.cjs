// Owner 2026-11-30 («وحد الدرجة دي» + «الاختيار 1»): the positive colour is #00B0BD = var(--c-positive). The retired greens #2F7D5C / #3E8F68 must not be
// written explicitly in assets/ (use var(--c-positive) / var(--c-positive-tint)). Exceptions are NOT positive-status uses: section colours (section-icons.js),
// the «تحويل ومحافظ» chart series, and the official print documents (their own popup window, own approved look).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const ALLOW = new Set(['assets/js/section-icons.js', 'assets/js/finance/accounting-overview.js', 'assets/js/swnw-print.js', 'assets/js/reception/patient-invoice-print.js']);
const bad = [];
(function walk(d) { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else if (/\.(css|js)$/.test(e.name) && !ALLOW.has(p.replace(/\\/g, '/'))) { const t = fs.readFileSync(p, 'utf8'); if (/#2F7D5C|#3E8F68/i.test(t)) bad.push(p); } } })('assets');
assert.deepEqual(bad, [], 'retired positive greens written explicitly (use var(--c-positive)): ' + bad.join(', '));
const s = fs.readFileSync('assets/css/styles.css', 'utf8'); assert.match(s, /--c-positive:#00B0BD;/); assert.match(s, /--c-positive-tint:#E0F5F7;/);
console.log('PASS positive colour guard: --c-positive = #00B0BD, no explicit #2F7D5C / #3E8F68 in assets (except section/series/print).');
