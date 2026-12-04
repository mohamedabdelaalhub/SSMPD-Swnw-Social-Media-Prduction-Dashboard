// ci:fast
// Cache stamps are computed at release time by scripts/stamp-versions.py, which only REPLACES an existing `?v=<token>`
// (it never adds one). So every local JS/CSS the dashboard loads must carry some `?v=` token — any value, e.g. `?v=1`.
// PRs no longer bump these values (CLAUDE.md rules 2 and 6); this only checks that the token is there.
const fs = require('fs'), path = require('path'), assert = require('assert');
const root = path.join(__dirname, '..');
const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
const tags = html.match(/<(?:script|link)\b[^>]*>/gi) || [];
const missing = tags.map(t => (t.match(/\b(?:src|href)="(assets\/[^"]+\.(?:js|css)[^"]*)"/i) || [])[1]).filter(u => u && !/\?v=[A-Za-z0-9._-]+/.test(u));
assert.deepStrictEqual(missing, [], 'index.html loads these without a ?v= token (add ?v=1; the release stamps the real value): ' + missing.join(', '));
const help = fs.readFileSync(path.join(root, 'assets/js/dashboard-help.js'), 'utf8');
const files = (help.match(/DATA_FILES=\[([^\]]*)\]/) || [])[1] || '';
const urls = files.match(/'[^']+'/g) || [];
assert.ok(urls.length >= 2, 'dashboard-help.js DATA_FILES not found');
assert.deepStrictEqual(urls.filter(u => !/\?v=[A-Za-z0-9._-]+'/.test(u)), [], 'help DATA_FILES entries need a ?v= token');
console.log('index-version-tokens: OK (' + tags.length + ' tags)');
