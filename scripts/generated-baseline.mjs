// Which side changed: the source file, or the generated file? (main chat 2026-12-05, bug seen on #1150: a PR edited
// assets/help/articles/0288-nurse-performer.json and the rebuild put the OLD text back, because the importer took the
// generated file's (older) copy of the article for a direct edit.)
//
// The baseline is the commit that last changed the generated file. That generated file was built from the sources as
// they were at that commit, so for one entry:
//   generated entry == source at baseline  → the SOURCE was edited since (new way)  → keep the source, import nothing;
//   source now      == source at baseline  → the GENERATED file was edited (old way) → import it into the source;
//   both differ                             → edited in both places → a problem (fix by hand; nothing is lost).
// With no git, no history, or the generated file changed in the work tree, there is no baseline (null) and the importer
// does what it did before (imports).
//
// CI checkouts need the commit that last changed the generated file: on a PR's merge commit, fetch-depth 2 gives the
// base side (the PR does not change the generated file), or the merge commit itself (an old-style PR that does).
import { execFileSync } from 'node:child_process';

export function baselineReader(base, out) {
  const git = (...a) => execFileSync('git', a, { cwd: base, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1 << 28 });
  let commit;
  try {
    if (git('status', '--porcelain', '--', out).trim()) return null;   // edited in the work tree: newer than any commit
    commit = git('log', '-1', '--format=%H', '--', out).trim();
  } catch { return null; }
  if (!commit) return null;
  const read = file => { try { return git('show', commit + ':' + file); } catch { return undefined; } };
  read.commit = commit;
  return read;
}
