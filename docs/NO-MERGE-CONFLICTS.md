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

## Phase 2 — cache stamps computed at release (owner order 2026-12-04: «عايزين نكمل بقا التقسيم»)

### Why the server step, not a GitHub Action that commits after merge
| | Release step on the server (chosen) | Action commits the stamp to `main` |
|---|---|---|
| Writes to the repository | none | one bot commit after every merge |
| Race with the next merge | none | needs rebase/retry; its commit touches `index.html` lines, so open PRs can still conflict on them |
| Unreviewed changes on `main` | none | yes (against the owner-approval spirit) |
| What is stamped | exactly the bytes that get published | `main`, then the release copies it |
| Setup | one line in `build-parallel.sh` (sudo, once) | workflow with `contents: write` |
| If it fails | the build stops, live release unchanged | `main` keeps stale values silently |

### The rule for PRs (CLAUDE.md rules 2 and 6, from this PR on)
- Never change an existing `?v=` value, `"version"` in `dashboard-help-data.js`, or `DATA_FILES` in `dashboard-help.js`.
- A new `<script>`/`<link>` is written with `?v=1` (any token; it must exist — `tests/index-version-tokens.cjs`).
- The help article itself is still mandatory in the same PR.

### Server change (the main chat applies it, after the owner's approval; NOT done by this PR)
In `/usr/local/lib/swnw-dashboard/build-parallel.sh`, **immediately before** the line that runs `cache-assets.py` on the release staging directory:

```sh
# Cache stamps from content (repo scripts/stamp-versions.py, docs/NO-MERGE-CONFLICTS.md). Must run before cache-assets.py.
python3 "$STAGE/scripts/stamp-versions.py" "$STAGE" || { echo "stamp-versions failed: release stopped" >&2; exit 1; }
```

- `$STAGE` = the variable that already holds the staging directory in `build-parallel.sh` (use its real name).
- If that staging directory keeps a `.git` folder, add `--release-copy-with-git` before `"$STAGE"` (the script refuses a `.git` folder otherwise, so it can never rewrite a working checkout).
- **Check before installing:** if `verify-parallel.py`, `compat-check.py` or `FILE-HASHES.json` compare published bytes with the reviewed commit, stamping changes `index.html`, `dashboard-help*.js` and every file with a `?v=` reference. Then either run the stamp before those hashes are taken, or have the verifier accept the stamped copy. Do not disable the verifier.
- Dry run on the server without publishing: copy the current staging directory, run `python3 <copy>/scripts/stamp-versions.py <copy>` and read `diff -r` (only `?v=` tokens and the help `"version"` line may change).

If it fails (missing `assets/` file, `..` outside the stage, values not settling in 10 passes, wrong directory) the script exits non-zero and `exit 1` stops the build: nothing is published, the current live release stays.

**Order:** install and dry-run the server line → merge this PR (rules 2 and 6 change only then). Rollback: remove the line and bump `?v=` by hand again (old rule).

What it does on the staging copy:
- every literal `…(js|css|json)?v=<token>` that points at a real file in `.html/.js/.css` outside `tests/ test/ docs/ node_modules/` becomes `?v=h-<first 12 hex of sha256 of that file>`;
- `"version"` in `dashboard-help-data.js` becomes `h-<hash of the file with the version blanked>`;
- repeats until nothing changes, so a file that loads a changed file (help loader → help data → `index.html`) changes too;
- dynamic values like `'?v='+VERSION` are left alone.

## Tests
- `node tests/stamp-versions.cjs` — changed file → new stamp, untouched file → same stamp, parent of a changed file changes, idempotent, missing file / git checkout / missing dir fail; on a copy of the real repository: every literal `?v=` in `index.html` is stamped, `index-assets-guard` passes, every help article id is still there in order, the repository is untouched.
- `node tests/fast-tests-guard.cjs`, `node tests/index-assets-guard.cjs`, `node scripts/run-fast-tests.mjs`, `node scripts/check-js-syntax.mjs`.
