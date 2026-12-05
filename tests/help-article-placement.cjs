// ci:fast
// Merge conflicts in the help guide came from PRs that all inserted their new article at the TOP of
// assets/js/dashboard-help-data.js (right after `"articles": [`) at the same time. Rule (owner 2026-12-04, CLAUDE.md
// rule 13): a new article goes right after the LAST existing article of the same tab, never at the top.
// This guard pins the first three articles, so an insertion at the top fails CI with a clear message.
const fs = require('fs'), path = require('path'), assert = require('assert'), vm = require('vm');
const ctx = { window: {} };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'assets/js/dashboard-help-data.js'), 'utf8'), ctx);
const articles = ctx.window.SSMPDHelpData.articles;
const PINNED = ['statement-excel-export', 'money-separation', 'staff-targets-commitment'];
const first = articles.slice(0, 3).map(a => a.id);
assert.deepStrictEqual(JSON.parse(JSON.stringify(first)), PINNED,
  'Do not insert help articles at the top. Add a new article as its own file assets/help/articles/<id>.json — scripts/build-help-data.mjs places it after the last article with the same "tab" (CLAUDE.md rule 13). First three are now: ' + first.join(', '));
const ids = articles.map(a => a.id);
const dup = ids.filter((id, i) => ids.indexOf(id) !== i);
assert.deepStrictEqual(JSON.parse(JSON.stringify(dup)), [], 'duplicate help article ids: ' + dup.join(', '));
console.log('help-article-placement: OK (' + articles.length + ' articles, top pinned)');
