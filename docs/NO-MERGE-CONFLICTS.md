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
| Cache stamps | bumped by hand in each PR | **still bumped by hand for now** (rules 2 and 6 unchanged). `scripts/stamp-versions.py` + `tests/stamp-versions.cjs` are ready for phase 2. |

`npm test` still runs every test file, marked or not.

## Phase 2 — needs the owner's explicit approval and a sudo install on the server (NOT done)
The live release is built by scripts on the server in `/usr/local/lib/swnw-dashboard/` (`build-parallel.sh`, `cache-assets.py`, …), not by the repository's `scripts/build-cache-assets.cjs`. The proposed one-line change, in `build-parallel.sh`, **immediately before** the step that runs `cache-assets.py` on the staging copy:

```sh
python3 "$STAGE/scripts/stamp-versions.py" "$STAGE" || exit 1
```

`$STAGE` stands for the variable that already holds the release staging directory in `build-parallel.sh` (use the real name from that script). Order matters: stamping first, so the sha256 file names made by `cache-assets.py` are computed from the stamped bytes.

What it does on the staging copy only (it refuses a directory that contains `.git`, so it can never rewrite the repository):
- every literal `…(js|css|json)?v=<token>` that points at a real file in `.html/.js/.css` outside `tests/ test/ docs/ node_modules/` becomes `?v=h-<first 12 hex of sha256 of that file>`; references are resolved next to the referring file, then from the site root (also sub-sites such as `legal-site/`), then `assets/js|css` for bare names;
- `"version"` in `dashboard-help-data.js` becomes `h-<hash of the file with the version blanked>`;
- repeats until nothing changes, so a file that loads a changed file (help loader → help data → `index.html`) changes too;
- dynamic values like `'?v='+VERSION` are left alone.

**If it fails** (reference to a missing `assets/` file, `..` outside the stage, values not settling in 10 passes, wrong directory) it exits non-zero, and `|| exit 1` stops the build: nothing is published and the current live release stays as it is.

Rollback: remove the line; the hand-written `?v=` values in the repository are used again exactly as before.

After the install is done and verified on a real release, CLAUDE.md rule 2 and the "bump version / `?v=`" part of rule 6 (and `docs/DASHBOARD-HELP.md`) can be relaxed — **only by the owner's order**. Writing the help article in the same PR stays mandatory.

## Tests
- `node tests/stamp-versions.cjs` — changed file → new stamp, untouched file → same stamp, parent of a changed file changes, idempotent, missing file / git checkout / missing dir fail; on a copy of the real repository: every literal `?v=` in `index.html` is stamped, `index-assets-guard` passes, every help article id is still there in order, the repository is untouched.
- `node tests/fast-tests-guard.cjs`, `node tests/index-assets-guard.cjs`, `node scripts/run-fast-tests.mjs`, `node scripts/check-js-syntax.mjs`.
