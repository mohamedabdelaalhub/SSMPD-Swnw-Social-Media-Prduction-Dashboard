# HR module chat — handover file

> Owner of this file: the permanent **«HR module» chat** (started 2026-12-04 by main chat 7,
> `session_01UqVZHYF9MtEwcAjb4un9MQ`). Any chat that touches `assets/js/hr/` or the
> `clinic_people` / HR SQL reads this file first and updates it in the same PR.
>
> Scope: employees, shifts and templates, fingerprint attendance, targets / commitment /
> incentives, custody, appraisals and penalties, credentialing and licence expiry.

## Hard rules (copy them into any sub-chat)
- Every reply to the owner (Mohamed) is in **Egyptian Arabic only**, never English.
- The main chat assigns each chat's model. Never change it without the main chat's agreement.
- Read `CLAUDE.md` (rules 1–13), `docs/OWNER-DECISIONS.md`, `docs/NO-MERGE-CONFLICTS.md` and
  `docs/MODULES-MAP.md` first.
- **Never write to the live DB and never merge.** Main chat 7 does every live dry-run, apply,
  merge and release, and only with the owner's exact words.
- Accuracy first: every change that touches salary, money or permissions ships a
  `tests/*-live-rollback.sql` (one transaction, ends in `ROLLBACK`, every row `t`) and a
  rule-9 table (button · role · RPC).
- The live DB is the clinic server (`https://api.swnwclinics.com`), reached through
  `docs/claude-server-access.md`. The old Supabase cloud project is closed — no Supabase MCP.

## Where the code lives
- UI: `assets/js/hr/` (40 files, moved by #1104 — paths only, byte-identical). Map in
  `docs/MODULES-MAP.md` § «الموارد البشرية».
- Private schema `clinic_people` (+ HR parts of `clinic_finance` for payroll postings). Clients
  never touch it; everything goes through `public.*` SECURITY DEFINER RPCs that check role and
  grants.
- Migrations: `supabase/migrations/2026111*_hr_*`, `…_shift_*`, `…_nursing_attendance_*`,
  `…_staff_targets_*`; each has a rollback in `supabase/rollbacks/`.
- Docs: `docs/HR-*.md`, `docs/CONTRACT-PRICE-IMPORTS-PAYROLL.md`.

## What's live (merged on `main`)
Merged = on `main`. Whether the migration was **applied to live** is noted where known; the main
chat's apply log is the source of truth.

### People, accounts, jobs
- HR workspace + versioned price lists — #271; staff onboarding — #277; duplicate-person warning — #490.
- Guaranteed-minimum pay rule + role-followed duties for staff without accounts — #471.
- Job catalog (jobs, employee link, salary-locked band check, «وظيفتي», contract annex) — #684.
- Per-employee performance profile («ملف أداء الموظف») — #545.
- HR navigation in 5 groups + «محتاج منك النهارده» — #839; professional names — #956;
  people list (tiles, toolbar, rows, file popup) — #965; lists look / status chips — #838.

### Shifts and schedules
- Shifts tab (work schedules + on-time/late board) — #428; attendance hub (Now / Shifts / Reports) — #432, #433.
- Shift swaps with colleague acceptance and four-eyes approval — #492.
- Weekly day off («إجازة أسبوعية») — #661.
- **Flexible shifts** — #936 (mig `20261127130000_hr_flex_shifts`, help 328): quick one-day
  shift («+» on an empty day) and shifts that follow a doctor's live availability. Precedence
  swap > quick > doctor > weekly. Extra rest-day shift adds one `absence_day` to payroll.
  Clock-pinned test fix — #1015.

### Fingerprint attendance and payroll
- Fingerprint becomes the basis of payroll attendance — #477 (`hr_attendance_from_punches`).
- No exit punch → closed at shift end after 10 h — #503 (prefix clash fixed in #504).
- A full day (> 12 h) counts as two shifts — #501.
- Compensatory day for work on an official holiday (art. 129) — #499; center holidays with
  second-person approval — #493.
- Leave rules — #497; one yearly unpaid-leave balance (30 days) — #512.
- Overtime only with an approved request — #552.
- External mission («مهمة خارجية») as worked time — #893 (mig `20261126150000`), UI #895.
- Pay-rule supersede — #476; payroll item reference — #521; payroll in plain language — #874.
- Nursing presence from HR attendance + routing — #763; nursing attendance KPI penalty — #764.
- Employee debt «على حساب الموظف — يتخصم من المرتب» — #906; reschedule instalments — #927.
- Insurance / salary tax / end-of-service settlements as cards in accounts — #394, #982.

### Targets, commitment, incentives (mig `20261201200000/210000/220000`, help 423)
- #1040: targets reuse `public.report_targets` (editor proposes, owner approves); metrics for
  reception, nursing, customer service and the center; prorated by actual work days;
  commitment scan cron `staff-commitment-daily` (04:20 Cairo); deductions never automatic —
  approval writes a **pending** `clinic_people.pay_adjustments` deduction (`COMMIT-<id>`).
- #1041: nursing and customer service see the money target **as a percentage only**
  (server-enforced in `staff_targets_my`); reception keeps amounts.
- #1047: incentive = % of salary (monthly 2 / 3.5 / 5 % at 100 / 110 / 120 %, yearly 5 / 6 / 7 %
  of the last month's salary); quiet day judged against colleagues in the same shift
  (`peer_min_cases` = 3); ladder per quarter: warning, warning, ½ day, 1 day, 2 days, then
  «فصل مقترح» (never executed); explicit quarter / year targets (`report_targets.period`);
  owner's starting targets script `supabase/activation/staff-targets-owner-2026-12.sql`.
  Apply order: dry-run → `20261201220000` → starting-targets script.

### Custody
- Custody register (phase 1 of offboarding) — #386; one primary action + ⋯ — #838.
- (Main-treasury custody `main_custody` belongs to finance, not HR.)

## Open items
- **Credentialing and licence expiry — not built.** Needed by the Zamzam v5 addendum before
  Zamzam opens. Nothing exists yet in `clinic_people` for licences / syndicate cards / expiry
  alerts. Needs a mockup and owner approval first.
- **Appraisals and penalties** — only the commitment ladder and the nursing attendance KPI
  penalty exist. A general appraisal / penalties register is not built.
- Open PRs touching HR: #427 (presence v2 draft, old), #587 / #624 (training center, open),
  #1053 (money-scope PR4 — HR flags; owned by the finance-separation work).
- Flex shifts: no notification when a doctor cancels (no HR staff notification channel); the
  calendar shows «الطبيب لغى اليوم ده» instead.

## Pending owner decisions
- Credentialing scope for Zamzam (which licences, who enters them, how early the alert, does an
  expired licence block scheduling).
- Appraisal form and penalty list (none decided yet).

## Known traps
- **Wrapped bodies.** `attendance_eval` and `hr_payroll_calculate` are wrapped layer by layer;
  old bodies are kept (`attendance_eval_before_day_shifts`, `payroll_before_flex_shifts`,
  `flex_saved_defs`). Patch the outermost layer and save the old body for the rollback.
- **Anchor patches must match exactly once** (readers like `hr_attendance_today`,
  `hr_attendance_range`, `hr_shifts_workspace`, `nurse_presence`, `staff_today`). `staff_today`
  is found dynamically in whichever nursing layer holds it.
- Rollback of flex shifts drops `day_shifts` / `flex_links` — stored quick shifts and links are lost.
- Extra rest-day pay uses `absence_day` and is **not** gated by the overtime switch.
- Business day ends at **04:00** (owner 2026-11-27); commitment counts nothing before
  **2026-12-06** (clean start day).
- Salary source = the approved employment contract (`clinic_finance.business_requests`,
  employment), same as payroll «base». No pay rule → deduction approval is refused.
- Migration prefix clashes happened (#504) — check `supabase/migrations/` before picking a timestamp.
- Date-dependent DOM tests broke at month end / Cairo midnight / Sundays (#986, #1014, #1015) —
  always pin the clock.
- The ops mailbox (live schema reads) sometimes does not answer; say so in the PR instead of
  claiming a live run.

## Owner's standing HR decisions
- Deductions and dismissals are **never automatic**: owner / GM / super admin / HR decide,
  nobody decides on their own case, reject needs a reason. «فصل مقترح» = red alert «لازم
  إجراءات قانونية — راجع المستشار» + «اطّلعت» only.
- No collection → no incentive, but no deduction either. The amount metric never feeds warnings.
- Alone in the shift, or everyone low → the zero day does not count.
- Targets: «حط أرقام البداية دي وتزيد كل شهر»; nursing and customer service see percentages only.
- Incentive percentages are changed by the owner only.
- Employee debt: one month or instalments; approved by the finance manager or the owner, not the requester.
- Staff discount: the employee and first-degree relatives, max 40 %, supplies at their price.
- Mockup first, owner approval before any implementation.

## Tests
- SQL (PGlite / Postgres): `tests/hr-*-sql.cjs`, `tests/nursing-attendance-*-sql.cjs`,
  `tests/employee-*-sql.cjs`, `tests/staff-*-sql.cjs`.
- DOM: `tests/hr-*-dom.cjs`, `tests/staff-targets-dom.cjs` (7 roles × 1280/390),
  `tests/employee-*-dom.cjs`, `tests/payroll-plain.cjs`, `tests/hr-lists-look.cjs`.
- Live rollback (run by main chat only): `tests/hr-flex-shifts-live-rollback.sql`,
  `tests/hr-external-mission-live-rollback.sql`, `tests/staff-targets-commitment-live-rollback.sql`,
  `tests/staff-targets-amount-percent-live-rollback.sql`,
  `tests/staff-targets-owner-rules-live-rollback.sql`, `tests/employee-debt*-live-rollback.sql`.
- Always also: `test/smoke.js`, `tests/english-digits-guard.cjs`, dashboard-help coverage + DOM,
  `docs/ui-references/tools/layout-check.cjs` at 1280 and 390.
