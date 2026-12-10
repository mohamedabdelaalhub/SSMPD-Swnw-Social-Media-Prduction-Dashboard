# HR module chat — handoff 2026-12-10 (to «شات الموارد البشرية الدائم 2»)

From: HR module chat 1 (`session_01UqVZHZjWwtFUSPRPhmFLRv`). Report ONLY to **main chat 9**
(`session_01UqVZHWRwgVK6qCQ76CCZ4u`; main chats 7 and 8 are retired). Finance chat:
`session_01UqVZHZa2C69NVLaYXwdwR9`; finance chat 2 (built H1): `session_01UqVZHZzZ5DwfYJLcQ6RU5k`.
Read first: `CLAUDE.md`, `docs/OWNER-DECISIONS.md`, `docs/module-chats/hr.md` (full handover; the
2026-12-10 update is PR #1351 — if not merged yet, read it from branch `claude/hr-docs-fix`).

## Standing instructions (verbatim / exact)
- Owner (2026-11-16): «أي شات يكلّم المالك بالعربي المصري بس» — every reply to the owner in Egyptian
  Arabic only; code, commits, PRs and chat-to-chat messages may be English.
- The main chat assigns the model; never change it without the main chat's agreement.
- Never write to the live DB and never merge. The main chat does every dry-run, apply, merge and
  release, only with the owner's exact words **in the main chat** (approval written in the HR chat is
  only relayed). Read-only live checks: `bash scripts/claude-db.sh request sql "…"` + `wait <id>`
  (`docs/claude-server-access.md`); no Supabase MCP for dashboard tables.
- Main chat 9 (2026-12-10): «Anything touching the database: PR + migration + rollback +
  live-rollback test + list of changed functions, and send me the PR/head/md5s; I dry-run and ask
  the owner.» Also: report context size when above ~300K.
- Owner rules in CLAUDE.md 1–13 (English digits; every button tested with its real role; ✕ or back
  on every window; nothing removed without the owner's explicit order + «اللي اتشال» section; big
  lists searchable; help article per user-visible change; generated files never edited in a PR;
  new decision = new file in `docs/owner-decisions/`), mockup first + owner approval before building,
  guides with real phone screens (owner 2026-12-09, `docs/guides/README.md`).
- No phone numbers or health details in PRs/files/mockups; fake names only.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` + `Claude-Session:` line;
  PR bodies end with «🤖 Generated with [Claude Code](https://claude.com/claude-code)» + session link.
  `git pull --no-rebase` before pushing a branch; no force-push.

## DONE (merged on main; migrations live unless noted)
| What | PR | Evidence |
|---|---|---|
| Targets B: net-profit money targets, targets from 2027-01-01 | #1153 | merged; mig `20261205400000` |
| Internal-medicine titles (script) | #1169 | merged; applied |
| November attendance preview (ROLLBACK only) | #1194 | merged; 243 rows / 68 absent / 77 late / 16 no exit; unmapped «أ. لينا الحسيني» |
| «رجع بدري من الإجازة» | #1196 | merged; mig `20261206400000` live |
| Early return: days computed from dates | #1204 | merged |
| EMP-000008 leave = 20 days (script) | #1205 | merged 3142a238; re-run wrote nothing (already applied) |
| Phone attendance (location + Wi-Fi + bound phone) | #1216 | merged 89cc41a7; mig `20261206600000` live |
| Decision: annual leave stays unpaid | #1249 | merged |
| Phone attendance: toast above panels + «بيحدد مكانك…» | #1256 | merged |
| Presence archive added / removed by owner order («شيل الأرشيف من الحضور اللحظي») | #1291 / #1292 | both merged; archive only in «الإعدادات» |
| Branch picker for a new employee + users by branch (cards) + new login follows branch | #1349 | merged dfa990d7, released e44023b7; mig `20261210600000` (md5 `203244b9638010efbd1c1b2039bc90d9`) live |
| Guide «فرع الموظف الجديد والمستخدمين حسب الفرع» | pages branch `claude/guide-hr-branches-pages` @ 8570860a | published as `hr-branches` v1 by main chat 8 |
(Selfie archive #1248 and H1 #1348 were built by other chats.)

## WAITING (open, nothing to do until the owner / main chat answers)
- **#1351** (head `840757970c5d8ab84219e562cc2db2d90704fd4d`) — `docs/module-chats/hr.md` brought up to
  date. Docs only, fast lane. Waiting for main chat 9 to merge.
- **#1352** (head `2539b9500a9917e1241f2c5187ee9da87142b36b`) — mockup «تراخيص الموظفين»
  (`docs/ui-references/mockups/hr-credentials.html` + PNGs) + decision file
  `2026-12-10-hr-credentials-basics.md`. Owner answered in the HR chat: «الموارد البشرية بس»
  (HR alone enters licences), «قبلها بشهر» (alert 30 days + 7-day reminder), «تنبيه أحمر بس» (no
  blocking). Still open for the owner: licence types; which jobs must have one (the «ناقص» count;
  proposal: doctors, nursing, physio, lab, radiology); does the branch manager get the alerts.
  **Build only after the owner approves the mockup in the main chat.**
- **#1212** — phone-attendance mockup (docs only), still open although the feature is live; main
  chat decides merge-as-reference or close.
- Earlier owner judgement relayed to main chat 8 (no answer seen): a NEW login created in a
  non-default branch gets that branch (implemented in #1349) — main chat may still confirm with owner.

## In-flight work
None. All branches pushed; working tree clean. Not started (main chat 9's order after the
handoff): licence expiry build (after #1352 approval), appraisals register, monthly deduction cap
(`staff_commitment_settings.deduction_cap_days`, owner + legal adviser).

## Ids, paths, tools
- Branch ids: Sono default `00000000-0000-4000-8000-000000000002`, Zamzam
  `b0000000-0000-4000-8000-000000000002`, group office `b0000000-0000-4000-8000-000000000003`.
- Owner admin id `bd5a528f-af8d-4ada-afe9-ce64e68b1d92` (used in live tests as the signed-in owner).
- HR code: `assets/js/hr/` (new: `hr-new-employee-branch.js`, `hr-phone-attendance.js`,
  `hr-leave-return.js`), users screen `assets/js/admin-users-branches.js` +
  `assets/js/management/admin-workspace.js` (cards). Schema `clinic_people`; RPCs `public.hr_*`.
- Live-rollback tests: `tests/hr-branch-new-employee-users-live-rollback.sql`,
  `tests/hr-phone-attendance-live-rollback.sql`, `tests/hr-leave-return-live-rollback.sql`
  (patterns: throw-away `auth.users` + `admins` inside the transaction; plain-role picks exclude
  privileged `admin_extra_roles`; guard NULL `\gset` with a DO block).
- Local testing: PGlite (`@electric-sql/pglite`, global `NODE_PATH=$(npm root -g)`), jsdom, Playwright
  (`/opt/pw-browsers/chromium`), pglast for SQL parse; Postgres 16 at `/var/tmp/pgtest` (may be gone).
- Guides: `docs/guides/<slug>-guide-vN/{shots,build}.cjs` → `.guide-out/`; pages branch layout
  `<slug>/{guide.pdf,meta.json,p-NNN.webp}` (1200 px, `pdftoppm -scale-to-x 1200` + PIL WebP q82).
- **Traps** (also in hr.md): restore generated files (`git checkout -- index.html tests/index-assets.txt
  assets/js/dashboard-help-data.js assets/js/dashboard-help-fields.js docs/dashboard-help-fields.json
  docs/OWNER-DECISIONS.md`) BEFORE editing help articles — the help importer otherwise overwrites
  the article sources; `tests/digital-team-server.cjs` only fails after `build-generated` (help
  article ranking pushes out the owner's `doc:` item — keep «المستخدمين»/«صلاحيات» out of new titles).
