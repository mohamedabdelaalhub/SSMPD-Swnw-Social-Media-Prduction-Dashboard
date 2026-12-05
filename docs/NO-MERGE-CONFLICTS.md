# Fewer merge conflicts between parallel PRs (owner-approved phase 1, 2026-12-02)

## Why PRs conflicted
Almost every PR edited the **same lines**:
1. the `?v=` cache stamps in `index.html` (40 of the last 84 merges);
2. `"version"` at the top of `assets/js/dashboard-help-data.js` and the `DATA_FILES` `?v=` in `assets/js/dashboard-help.js` (39 of 84);
3. the end of the hand-kept test list in `.github/workflows/tests.yml`;
4. the end of `tests/index-assets.txt` (14–19 of 84).

The help articles themselves are added at different places, so they rarely conflict — the version line does.

## What this phase changes (in the repository only)
| Item | Before | Now |
|---|---|---|
| Quick CI job (`feature-syntax`) | a hand list in `tests.yml`, every PR appended a line | a test joins by starting with the line `// ci:fast`; `scripts/run-fast-tests.mjs` finds them. `tests/fast-tests-guard.cjs` keeps the 61 tests of the old list marked (frozen baseline, never appended to). |
| JS syntax check | `node --check` on a hand list of 14 files | `scripts/check-js-syntax.mjs` checks every `assets/js/*.js` (all pass). |
| `tests/index-assets.txt` | appended at the end | sorted (`LC_ALL=C sort`); `tests/index-assets-guard.cjs` fails if it is not, so a new file goes to its own place. Same 435 entries. |
| Cache stamps | bumped by hand in each PR | computed at release (phase 2 below) |

`npm test` still runs every test file, marked or not.

## Phase 2 — cache stamps computed automatically after merge (owner order 2026-12-04)

### Why a GitHub Action, not a release step on the server
The server's release scripts (`/usr/local/lib/swnw-dashboard/`) belong to root and the service runs with
`no-new-privileges` (no sudo), so a release-step change would need manual root access, which we do not ask the owner
for. The Action needs nothing on the server: `dash-update.sh` builds the `origin/main` tip, which is the stamped commit.

### How it works (`.github/workflows/stamp-versions.yml`)
1. A PR is merged into `main` (its `?v=` values and help `version` are untouched).
2. On that push, the `Stamp versions` job runs `python3 scripts/stamp-versions.py --release-copy-with-git .` on `main`:
   - every literal `…(js|css|json)?v=<token>` that points at a real file in `.html/.js/.css` outside `tests/ test/ docs/ node_modules/` becomes `?v=h-<first 12 hex of sha256 of that file>`;
   - `"version"` in `dashboard-help-data.js` becomes `h-<hash of the file with the version blanked>`;
   - repeats until nothing changes, so a file that loads a changed file (help loader → help data → `index.html`) changes too;
   - dynamic values like `'?v='+VERSION` are left alone.
3. If anything changed it pushes ONE commit `chore: stamp versions [skip ci]` (only `?v=` tokens and the help `"version"` line). Usually within ~30 s.
4. **Release order:** press «update-now» after that commit is on `main` (or after the `Stamp versions` run is green with "Nothing to stamp"). `dash-update.sh` builds the `origin/main` tip, so it publishes the stamped commit. If update-now runs in the ~30 s before it, the release still works; only the browser cache of the just-changed files is not broken until the next release.

Safety:
- **No loop:** pushes made with `GITHUB_TOKEN` never start workflows, the commit says `[skip ci]`, and the job skips commits by `github-actions[bot]` / starting with `chore: stamp versions`.
- **One at a time:** `concurrency: stamp-versions` (queued, never cancelled). If `main` moved while stamping, the push is rejected; the job re-reads `main` and stamps again (5 attempts).
- **Deterministic and idempotent:** the same content always gives the same stamps; a second run changes nothing.
- **On failure:** the job opens an issue «ختم أرقام النسخ فشل على main». Until it is fixed: no release, or bump `?v=` by hand for the changed files.
- **First run:** restamps every existing `?v=` once (one large commit, ~29 files). Open PRs that still edit `?v=` the old way get one conflict on those lines; resolve by taking `main`'s line.
- Permissions: the job raises its own `GITHUB_TOKEN` (`permissions: contents: write, issues: write` on the job), so no repository setting is needed. If branch protection or a ruleset on `main` refuses the bot, the job stops at once and the issue says so.

### The rule for PRs (CLAUDE.md rules 2 and 6)
- Never change an existing `?v=` value, `"version"` in `dashboard-help-data.js`, or `DATA_FILES` in `dashboard-help.js`.
- A new `<script>`/`<link>` is written with `?v=1` (any token; it must exist — `tests/index-version-tokens.cjs`).
- The help article itself is still mandatory in the same PR.

Rollback: delete `.github/workflows/stamp-versions.yml` and bump `?v=` by hand again (old rule).

## Phase 3 — one file per entry instead of one shared file (owner 2026-12-04 «عايزين ننجز الموضوع دا بقا»)
Every PR appended to the same few files (the owner decisions, the help articles, the generated help fields), so each merge
left the next PR in conflict (~10–20 min each). Now a PR adds **its own new file** and the shared file is **generated after
merge** by the `Stamp versions` workflow (same job as the `?v=` stamps, before stamping). Two PRs never touch the same
lines, so git has nothing to conflict on (only two PRs editing the very same entry can still conflict).

| Shared file (generated — never edit it in a PR) | Where a PR writes instead | Builder |
|---|---|---|
| `assets/js/dashboard-help-data.js` | a NEW file `assets/help/articles/<id>.json` per article (placed after the last article of its `tab`), `assets/help/fields/<article>-<slug>.json` per field entry; edit an article in its own file (`NNNN-<id>.json` = the 328 of 2026-12-04) | `node scripts/build-help-data.mjs --write` (CI runs it before the tests) |
| `assets/js/dashboard-help-fields.js` + `docs/dashboard-help-fields.json` | nothing to commit: they are rebuilt from every screen's field labels + the help sources. A new field still needs its explanation (a file in `assets/help/fields/` or a rule in `scripts/build-dashboard-help.py`); `tests/dashboard-help-coverage.cjs` still fails on any unexplained field | `python3 scripts/build-dashboard-help.py` |
| `docs/OWNER-DECISIONS.md` | a NEW file `docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md` (one «- …» bullet; the `0000-NN.md` files are the 52 decisions of 2026-12-04 in their order) | `node scripts/build-owner-decisions.mjs --write` |

- Reading stays the same: `docs/OWNER-DECISIONS.md` is complete on `main` (it lags a new file only until the merge).
- A direct edit of the generated file fails `tests/owner-decisions-files.mjs` with the exact new path to use (a direct edit
  would be lost at the next rebuild, owner rule 11).
- **A PR must not commit a generated file**: `scripts/generated-guard.mjs` fails it (tests.yml `scope`, fast-lane `fast-lane-tests`) with the exact source path; `--write` refuses to rebuild while a generated file holds an entry with no source file, so an old-style direct edit is never dropped (the Stamp job fails with an issue instead).
- **One command rebuilds them all, in order:** `node scripts/build-generated.mjs` (help data → help fields → owner decisions). CI runs it before the tests; Stamp versions runs it after every merge, before the `?v=` stamps.
- Next: the field-explanation rules inside `scripts/build-dashboard-help.py` (`rule(...)` / `frule(...)` lines) move to one file each too.

## Tests
- `node tests/stamp-versions.cjs` — changed file → new stamp, untouched file → same stamp, parent of a changed file changes, idempotent, missing file / git checkout / missing dir fail; on a copy of the real repository: every literal `?v=` in `index.html` is stamped, `index-assets-guard` passes, every help article id is still there in order, the repository is untouched.
- `node tests/fast-tests-guard.cjs`, `node tests/index-assets-guard.cjs`, `node scripts/run-fast-tests.mjs`, `node scripts/check-js-syntax.mjs`.
