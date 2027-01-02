// ci:fast
// Every live dry-run written by a script holds its migration and its rollback word for word, is ONE transaction that ends in ROLLBACK, and keeps nothing.
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b); assert(i >= 0 && j > i, a); return s.slice(i, j); };
const list = fs.readdirSync(__dirname).filter(f => f.endsWith('-live-rollback.sql') && read('tests/' + f).includes('tests/live-dry-runs-in-step.cjs'));
assert(list.length >= 1);
for (const f of list) {
  const s = read('tests/' + f), name = s.match(/^-- LIVE dry-run of (\d+_\w+)\.sql/)[1], lines = s.split('\n').map(x => x.trim());
  assert(s.includes(cut(read('supabase/migrations/' + name + '.sql'), '-- >>> body >>>', '-- <<< body <<<')), f + ': the migration differs');
  assert(s.includes(cut(read('supabase/rollbacks/' + name + '.rollback.sql'), '-- >>> rollback >>>', '-- <<< rollback <<<')), f + ': the rollback differs');
  assert.equal(lines.filter(x => x === 'begin;').length, 1, f); assert.equal(lines.filter(x => x === 'rollback;').length, 1, f); assert(!lines.some(x => /^commit;?$/i.test(x)), f);
  assert.equal(lines.filter(Boolean).pop(), 'rollback;', f);
}
console.log('PASS live dry-runs in step with their files:', list.length);
