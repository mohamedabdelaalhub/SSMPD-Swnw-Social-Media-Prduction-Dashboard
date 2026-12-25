// ci:fast
// scripts/private-terms-guard.mjs: a PR that adds contract or pay terms fails, on a throwaway git repo with an INVENTED name and numbers.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { badPath, badLine, hash, NAMES } from '../scripts/private-terms-guard.mjs';

const script = new URL('../scripts/private-terms-guard.mjs', import.meta.url).pathname;
// the invented sample name, on a line of its own: this file must pass the guard too
const N = 'شركة عينة الفحص';
const pct = 17, amount = 432;

// paths
for (const f of ['supabase/ops/20300101_sample_contracts.sql', 'scripts/sql/nurse-rate-sample.sql', 'scripts/data/entity-prices.sql', 'docs/ops/2030-salaries.sql', 'contracts/anything.txt', 'docs/x/insurer price list.xlsx', 'docs/apply/doctor_fees.csv'])
  assert(badPath(f), f + ' must be refused');
for (const f of ['supabase/ops/20300101_auto_close_job.sql', 'supabase/migrations/20300101000000_contract_price_rules.sql', 'tests/contract-price-rules-sql.cjs', 'assets/js/contracts/contracting-hub.js', 'docs/PRICING-DOCTOR-CONTRACTS.md', 'tests/fixtures/lab.csv'])
  assert.equal(badPath(f), null, f + ' is allowed');

// lines
assert(NAMES.has(hash(N)), 'the sample name is in the list');
assert.equal(hash('شَركة  عينه الفحص'), hash(N), 'spelling variants give one hash');
const bad = (file, text) => assert(badLine(file, text), 'must be refused: ' + text), ok = (file, text) => assert.equal(badLine(file, text), null, 'is allowed: ' + text);
bad('docs/a.md', `${N} خصم ${pct}%`);
bad('docs/a.md', `${N} خصم ١٧٪`);
bad('docs/a.md', `الكشف ل${N} بـ ${amount} ج.م`);
bad('docs/a.md', `مصاريف إدارية ${pct} على ${N}`);
bad('supabase/migrations/a.sql', `('${N}', 'insurer', ${pct})`);
bad('tests/a.cjs', `{ name: '${N}', discount_percent: ${pct} }`);
ok('docs/a.md', `${N} بدأت 2030-01-01`);
ok('docs/a.md', `شركة تجريبية خصم ${pct}%`);
ok('assets/js/a.js', `<input maxlength="120" placeholder="${N}"> السعر`);
ok('supabase/migrations/a.sql', `where id = 'e0000000-0000-4000-8000-000000000001' and name = '${N}'`);

// the real command on a real diff: only what the PR adds counts
const dir = mkdtempSync(join(tmpdir(), 'terms-guard-')), git = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', ...a], { cwd: dir, encoding: 'utf8' });
const put = (f, t) => { mkdirSync(dirname(join(dir, f)), { recursive: true }); writeFileSync(join(dir, f), t); };
const commit = m => { git('add', '-A'); git('commit', '-qm', m); };
const run = () => spawnSync(process.execPath, [script, '--base', 'main'], { cwd: dir, encoding: 'utf8' });
const pr = (name, files) => { git('checkout', '-q', '-B', name, 'main'); for (const [f, t] of files) put(f, t); commit(name); return run(); };
try {
  git('init', '-q', '-b', 'main'); put('docs/old.md', `${N} ${pct}%\nسطر تاني\n`); put('supabase/ops/old_contracts.sql', 'select 1;\n'); commit('base');
  let r = pr('path', [['supabase/ops/new_contracts.sql', 'select 1;\n']]);
  assert.equal(r.status, 1, 'a new contracts script fails'); assert.match(r.stderr, /supabase\/ops\/new_contracts\.sql/);
  r = pr('terms', [['docs/new note.md', `عنوان\n${N} خصم ${pct}%\n`]]);
  assert.equal(r.status, 1, 'terms in a new note fail'); assert.match(r.stderr, /docs\/new note\.md:2: /); assert(!r.stderr.includes(N) && !r.stderr.includes(String(pct)), 'the log does not repeat the terms');
  r = pr('edit', [['docs/old.md', `${N} ${pct}%\nسطر جديد ${amount}\n`], ['supabase/ops/old_contracts.sql', 'select 2;\n'], ['docs/ok.md', `شركة تجريبية ${pct}%\n`]]);
  assert.equal(r.status, 0, 'untouched old lines, edits of an old script and invented names pass: ' + r.stderr);
  git('checkout', '-q', '-B', 'removal', 'main'); git('rm', '-q', 'docs/old.md', 'supabase/ops/old_contracts.sql'); commit('removal');
  assert.equal(run().status, 0, 'removing terms passes');
} finally { rmSync(dir, { recursive: true, force: true }); }
assert.match(readFileSync(new URL('../.github/workflows/tests.yml', import.meta.url), 'utf8'), /pull_request'\n\s+run: node scripts\/private-terms-guard\.mjs --base/, 'CI runs it on every PR');
console.log('PASS private-terms-guard: paths, known names next to numbers, only added lines, no terms in the log');
