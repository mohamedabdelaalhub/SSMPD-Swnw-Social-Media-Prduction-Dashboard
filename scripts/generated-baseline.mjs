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
// CI checkouts need the commit that last changed the generated file: on a PR's merge commit it is on the base side (the
// PR does not change the generated file), or the merge commit itself (an old-style PR that does). tests.yml fetches
// 30 commits so that the last Stamp commit is inside the clone; a commit at the shallow edge is never trusted.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';

export function baselineReader(base, out) {
  const git = (...a) => execFileSync('git', a, { cwd: base, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1 << 28 });
  let commit;
  try {
    if (git('status', '--porcelain', '--', out).trim()) return null;   // edited in the work tree: newer than any commit
    commit = git('log', '-1', '--format=%H', '--', out).trim();
  } catch { return null; }
  if (!commit) return null;
  // A shallow clone's oldest commit has no parent here, so `git log -- out` names it even when it did NOT change out
  // (seen on #1305: CI's depth-2 merge ref sat on #1300's merge, which added assets/index/mobile-no-sideways.css.json
  // before Stamp rebuilt index.html; the importer read that unbuilt state as «no longer loaded»). Such a commit tells
  // nothing about which side changed → no baseline (the importer does what it did before). CI fetches enough history
  // (tests.yml fetch-depth) that the real baseline is normally inside it.
  try {
    if (git('rev-parse', '--is-shallow-repository').trim() === 'true') {
      const edge = git('rev-parse', '--git-path', 'shallow').trim();
      const shallow = readFileSync(isAbsolute(edge) ? edge : join(base, edge), 'utf8').split('\n');
      if (shallow.includes(commit)) return null;
    }
  } catch { return null; }
  const read = file => { try { return git('show', commit + ':' + file); } catch { return undefined; } };
  read.commit = commit;
  return read;
}
