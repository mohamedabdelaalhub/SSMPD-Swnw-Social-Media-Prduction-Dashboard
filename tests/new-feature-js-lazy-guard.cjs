// ci:fast
// Owner rule 2026-12-16 «موافق على القاعدة»: a new feature's JS loads with its screen (SSMPDLazy.script), not on the first open of the
// dashboard (docs/owner-decisions/01-look-and-use/2026-12-16-new-feature-js-lazy.md). This check only WARNS — it never fails a PR:
// it lists the .js files a PR adds to the first open (new assets/index/*.json entries) so the reviewer can ask «does this need to be
// on every screen?». Base = origin/main (or GUARD_BASE); without git history it says so and passes.
const { execFileSync } = require('node:child_process'), fs = require('node:fs'), path = require('node:path');
const root = path.resolve(__dirname, '..');
const git = (...a) => execFileSync('git', a, { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
let added = [];
try {
  const base = git('merge-base', 'HEAD', process.env.GUARD_BASE || 'origin/main');
  added = git('diff', '--name-only', '--diff-filter=A', base, '--', 'assets/index/').split('\n').filter(f => /\.js\.json$/.test(f));
} catch (_) {
  console.log('new-feature-js-lazy-guard: no git base here — skipped (warning-only check)');
  process.exit(0);
}
const eager = added.map(f => { try { return JSON.parse(fs.readFileSync(path.join(root, f), 'utf8')).src || f; } catch (_) { return f; } });
if (!eager.length) { console.log('new-feature-js-lazy-guard: OK — no new script on the first open'); process.exit(0); }
console.log('new-feature-js-lazy-guard: WARNING (not a failure) — this PR adds ' + eager.length + ' script(s) to the FIRST OPEN of the dashboard:');
for (const s of eager) console.log('  - ' + s);
console.log('  Owner rule 2026-12-16: a new feature\'s JS loads with its screen — SSMPDLazy.script(\'' + (eager[0] || 'assets/js/x.js') + '?v=1\') when the screen opens.');
console.log('  Keep it on the first open only if every screen needs it (shell, bell, floating buttons, small shared helpers), and say why in the PR.');
process.exit(0);
