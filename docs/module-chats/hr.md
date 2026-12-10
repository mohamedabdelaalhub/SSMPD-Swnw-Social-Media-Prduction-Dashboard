# HR module chat — handover file

> Owner of this file: the permanent **«HR module» chat** (started 2026-12-04 by main chat 7,
> `session_01UqVZHYF9MtEwcAjb4un9MQ`; main chats 8 then **9** = `session_01UqVZHWRwgVK6qCQ76CCZ4u`
> took over — report to the current main chat only). Any chat that touches `assets/js/hr/` or the
> `clinic_people` / HR SQL reads this file first and updates it in the same PR.
> Last full update: 2026-12-10.
>
> Scope: employees, shifts and templates, fingerprint attendance, targets / commitment /
> incentives, custody, appraisals and penalties, credentialing and licence expiry.

## Hard rules (copy them into any sub-chat)
- Every reply to the owner (Mohamed) is in **Egyptian Arabic only**, never English.
- The main chat assigns each chat's model. Never change it without the main chat's agreement.
- Read `CLAUDE.md` (rules 1–13), `docs/OWNER-DECISIONS.md`, `docs/NO-MERGE-CONFLICTS.md` and
  `docs/MODULES-MAP.md` first.
- **New owner decision = a NEW file** `docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md` (one «- …» bullet). Never edit `docs/OWNER-DECISIONS.md`: it is generated after merge (owner 2026-12-04, `docs/NO-MERGE-CONFLICTS.md` phase 3).
- **Help article = a NEW file** `assets/help/articles/<id>.json` (edit an existing one in its own file); never commit `assets/js/dashboard-help-data.js` — it is generated (CLAUDE.md rules 6 and 13, `docs/DASHBOARD-HELP.md`).
- **Never write to the live DB and never merge.** The main chat does every live dry-run, apply,
  merge and release, and only with the owner's exact words. The owner's approval written in this
  chat is only relayed — the main chat needs it repeated in its own chat.
- `index.html` and `tests/index-assets.txt` are **generated** from `assets/index/<file>.json`
  (`src` + `after`); a new `<script>`/`<link>` = a new json file. Never touch an existing `?v=`.
- Any guide (`docs/guides/`) has real phone screens with numbered call-outs (owner 2026-12-09,
  `docs/guides/README.md`); the main chat publishes from a `claude/guide-*-pages` branch
  (`<slug>/guide.pdf`, `meta.json`, `p-NNN.webp` at 1200 px).
- Anything touching the DB: PR + migration + rollback + live-rollback test + list of changed
  functions; send the main chat the PR, head and md5s.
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
- **Flexible shifts** — #936, merged inside #944 (d5e02ae7). Migration
  `20261127130000_hr_flex_shifts.sql` **applied to live 2026-11-27 14:07Z** (live md5
  `62be88eac10b06cb5dc8ac8ecb2307c2`). Help `hr-flex-shifts` (328); `hr-work-schedule` and
  `nursing-day-ops` updated. Mockup `docs/ui-references/mockups/hr-flex-shifts.html`
  (+ `-desktop.png` / `-mobile.png`). Last live dry-run PASS (`mc7dry936c`). Clock pinned in
  the DOM test by #1015 (#1014 closed unmerged as duplicate).
  - Tables: `clinic_people.flex_links` (person → `provider_ids` or department; `before_min`,
    `after_min`, `split_gap_min`, `grace_minutes`, `valid_from/to`), `clinic_people.day_shifts`
    (one row per period; `source` `quick`|`doctor`; `extra`, `active`, `cancel_reason`
    `doctor_off`|`doctor_changed`), `clinic_people.flex_saved_defs` (original bodies for rollback).
  - Doctor shifts come from live `clinic_reception.availability` (walk-in excluded). Refreshed
    by a statement trigger on availability (errors → warnings, so booking never fails), cron
    `ssmpd-hr-flex-refresh` 00:20 for 28 days ahead, and `flex_save/stop/refresh`. A shift
    **freezes 2 h before its start**; after that it is only removed if the doctor is cancelled
    and the person has not punched in.
  - Attendance: the innermost layer `attendance_eval_before_closures` is wrapped; the old one
    is now `attendance_eval_before_day_shifts`. Precedence swap > quick > doctor > weekly.
    Linked person + no doctor that day = **no row at all** (not absent). Lateness = first period
    + return from the break (only if they punched out in it). `template_id` null; name
    «وردية اليوم» (orange) or «حسب الطبيب» (blue).
  - Payroll: `public.hr_payroll_calculate` wrapped; old = `clinic_people.payroll_before_flex_shifts`;
    returns `extra_days`, `extra_days_pay`.
  - Notifications (owner «خلي الإشعار يتعمل»): `clinic_people.flex_notices()` — «الطبيب لغى يوم …»,
    «اتحطتلك وردية …», «اتلغت ورديتك …» — merged in
    `clinic_finance.home_inbox_before_unread_daily` (old = `home_inbox_before_flex_shifts`);
    type `hr_shift`, key `hr_shift:<id>:on|off`, last 7 days, never to the person who made the change.
  - RPC `public.hr_day_shift(action, payload)`: month / quick_save / quick_cancel / providers /
    preview / flex_save / flex_stop / refresh. Quick shift: HR or the direct manager
    (`overtime_can_review`), never for oneself; today → +60 days; HR alone may go 3 days back.
    Doctor link: HR only. Refused on approved leave, official holiday, a swap day, or a day that
    already has a shift; length 1–16 h.
  - UI: `hr-work-schedule.js` («⋯» → «مواعيد العمل», «+» on empty days, «نوع الوردية», the form
    keeps its values on a server refusal), `nursing-day-ops.js` («اعمل وردية النهارده»),
    `hr-shifts.js` («حسب تواجد الطبيب» pill), `personal-home.js` (🗓 icon).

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

### Targets, commitment, incentives (mig `20261201200000/210000/220000`, help 423 → 423d)
Merged: #1040 (eef0ba7), #1041 (47276fe), #1047 (52424a9). All three live dry-runs passed (all
`t`) before apply. **All three migrations + the owner's numbers script are applied on live**
(main chat 7 checked read-only 2026-12-04: `staff_targets_for_admin(uuid,text,date)` exists and
`report_targets` has 44 rows with `note = 'أرقام البداية من المالك وبتزيد كل شهر 2026-12-01'`).
Code: `assets/js/management/staff-targets.js` + `assets/css/staff-targets.css`, mounted in
`personal-home.js` (slot `[data-staff-targets]`, `mountHome`).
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
  owner's starting targets script `supabase/activation/staff-targets-owner-2026-12.sql`
  (md5 `52f4b7b0b20c2a85a83bee5e17ac872d`). Apply order: dry-run → `20261201220000` → script.
- Server design in short:
  - «Case» = reception `visits.opened_by` (live workspace); nursing `orders` completed with
    `executed_by`; customer service `public.lead_attempts.employee_id`. Days =
    `clinic_reception.business_day` (04:00 cutoff).
  - Metrics `reception_arrivals/collected`, `nursing_services/revenue`, `cs_lead_attempts/cs_revenue`;
    center = `branch_visits/branch_revenue`. A role target applies per employee; an `admin_id`
    target wins. Monthly target carries forward until changed (`staff_target_for`); explicit
    quarter/year (`staff_target_period_for`) beats the sum of months.
  - Proration: personal target = target × work days ÷ shift days; day cache
    `staff_commit_day_status` (with `shift_start/end`) and `staff_commit_days`.
  - Card: `staff_targets_my` (wrapper) → `staff_targets_for_admin`. Board: `staff_targets_board`
    (targets / people / warnings & deductions / incentives due) for owner, GM, super admin, HR
    (`clinic_people.manage` or approver).
  - Incentive basis = the lower of count % and amount % (`incentive_basis = both`).
  - Settings `public.staff_commitment_settings`: `peer_min_cases`, `deduction_cap_days` (empty —
    owner sets it after the legal adviser), `week_calendar_days = 7`, `week_extra_steps`,
    `start_day`, `enabled_depts`, `incentive_basis`, incentive %. `quiet_day_visits` is obsolete
    (kept, marked replaced). `staff_target_incentives` table + its RPC actions are unused but
    kept (rule 11).
- Owner's starting numbers (44 monthly rows, last value carries forward):
  - Reception arrivals/person 50, 60, 70, 80, 90, from May 2027 100; collected 17000, 25000,
    33000, 42000, 50000, from May 60000.
  - Nursing services 30, 45, 60, 75, 90, from May 100; revenue same as reception collection.
  - Customer service attempts 100 from December; collected 10000, 20000, 30000, 40000, 50000,
    from May 60000.
  - Branch visits 150, 180, 210, 240, 270, from May 300; net 50000, 75000, 100000, 125000,
    150000, 175000 (May), from June 200000.
  - No explicit quarter/year target. The owner's full target sheet (Google Sheet
    `1QjYd3XEVPlQame1Siw1fj78avSt4JeeqoeZ1RHt36jQ`): reception / nursing / customer service
    100 / 300 / 1200 count and 60000 / 180000 / 720000 amount (month / quarter / year); branch
    300 / 900 / 4000 visits and 200000 / 600000 / 2500000 net.

### Leave (2026-12-05 → 12-07)
- All leave is unpaid: payroll deducts units/span × days in month (closures excluded) × day wage
  (contract ÷ 30); balance = 30/yr + credits − approved annual/casual units. Owner confirmed
  2026-12-07 «أ» (decision file, #1249).
- **«رجع بدري من الإجازة»** — #1196, mig `20261206400000_hr_leave_early_return` (live): return
  columns on requests, `clinic_people.leave_unpaid_days(from,to,units,month)`,
  `clinic_people.leave_return_apply(id,actor,note)`, `public.hr_leave_return(action,payload)`; a
  second HR person approves, **super admin approves alone** (owner). Payroll-sent months get a
  refund adjustment. UI `hr-leave-return.js` (+ «رجع بدري» next to an approved leave in the file);
  `workforce-prices.js` calls `(w.SSMPDLeaveRules.extra||leaveExtra)`. Days back computed from the
  dates, «تعديل» for the rare case, orange warning when units < span — #1204.
- EMP-000008 leave corrected to 20 days — #1205 (script; already applied, re-run wrote nothing).
  Unpaid 16 days Nov = 4,000, 4 days Dec = 1,000; balance 10 after it.
- November attendance preview (ROLLBACK only) — #1194: 243 attendance rows, 68 absences, 77 late,
  16 without exit; one unmapped person («أ. لينا الحسيني») must be mapped to a device code before
  HR's «تحويل بصمات الشهر للمراجعة» (real conversion = HR button + second reviewer).

### Phone attendance «حضور بالموبايل» (2026-12-06 → 12-08)
- #1216, mig `20261206600000_hr_phone_attendance` (live): `phone_att_settings` (center lat/lng,
  radius 100 m, max accuracy 100 m), `phone_att_networks` (center IPs), `phone_att_people`
  (switched on with a reason; `device_hash` = bound phone), `phone_att_log`;
  `clinic_people.client_ip()` (cf-connecting-ip → first x-forwarded-for → x-real-ip — the gateway
  is behind a Cloudflare Tunnel), `clinic_people.geo_distance_m()`, `public.hr_phone_attendance`
  (status / punch / admin / whoami / set_person / unbind / settings_set / network_add /
  network_remove). A punch lands on the person's **own fingerprint device code** in
  `device_punches` (no duplicate attendance rows). Owner: 100 m enough; phone binding.
- Selfie required at punch + photo archive («أرشيف الحضور بالموبايل» / «سجلي») — #1248, mig
  `20261207450000_hr_phone_selfie`: private bucket `hr-phone-selfies`, 120-s signed URLs; RPC
  actions `archive` (= `clinic_people.manage()`: HR / GM / super admin) and `my_archive`.
- Messages above the panel (`.toast` z-index 2147483000 + `pointer-events:none`) and «بيحدد
  مكانك…» on «مكاني دلوقتي = مكان المركز» — #1256.
- Archive button + selfie thumbs in «الحضور اللحظي» — #1291, then **removed by owner order**
  «شيل الأرشيف من الحضور اللحظي» — #1292 (guard `tests/hr-presence-no-phone-archive.cjs`). The
  archive lives **only** in «الإعدادات».
- UI: `assets/js/hr/hr-phone-attendance.js` (`mountHome` / `mount` / `panel` / `archive`),
  `assets/css/hr-phone-attendance.css`; entry in `hr-navigation.js` settings (manager only).

### Branches (2026-12-10)
- **H1** «فرع الموظف الأساسي» — #1348 (finance chat 2), mig `20261210520000` (live):
  `people.branch_id` (all existing = Sono), `people_branch_log`, trigger `people_aa_branch_stamp`
  (insert = creator's branch; an UPDATE of `branch_id` only through the RPC),
  `hr_employee_branch` / `hr_set_employee_branch` (owners, FM, HR manager with `has_hr_access`;
  scoped ones only between their branches), card «الفرع الأساسي (المرتب والحسابات)» +
  «نقل لفرع تاني» in the file (`hr-employee-branch.js`).
- #1349, mig `20261210600000_hr_branch_new_employee_users` (live):
  - `hr_new_employee_branches()` + `hr_save_employee_in_branch(...)` — branch picker in the NEW
    file («الوظيفة والعمل» step, under the free-text «الفرع»); null branch = exactly
    `hr_save_employee`; otherwise create + H1 audited move «فرع الموظف عند تسجيله».
  - Trigger `hr_account_jobs_branch` → `clinic_people.login_follow_branch()`: every NEW login made
    by «إنشاء مستخدم وإرسال دعوة تلقائيًا» follows its employee's branch (admin_branches +
    admin_active_branch) when it is not the default; Sono unchanged; old logins never re-scoped.
    The edge function `hr-staff-account` only sends the invite (unchanged).
  - `admin_users_branches()` (super_admin) — «كل الفروع» + one button per branch in «لوحة التحكم
    ← المستخدمون والصلاحيات» (the **cards** screen of `management/admin-workspace.js`, which
    removes the table — `admin-users-branches.js` `attach()`; `mount()` for the plain table).
  - Guide «فرع الموظف الجديد والمستخدمين حسب الفرع» (`docs/guides/hr-branches-guide-v1`,
    published as `hr-branches` v1).

### Doctor licences «تراخيص الأطباء» (2026-12-10)
- Mockup #1352 approved by the owner («نموذج التراخيص موافق عليه»); build PR = mig `20261210950000_hr_doctor_licences`
  (additive): `clinic_people.licences` (kind `practice` only; `expires_on` optional ⇔ `no_expiry`; one `current` per doctor;
  renew = old row `replaced` + `replaced_by`, FK deferrable), `clinic_people.licence_log` (add / edit / renew, before / after, actor),
  private bucket `hr-licences` (`<person_id>/<uuid>.jpg|png|webp|pdf`, 5 MB; insert = editor, select = whoever may read; no
  update / delete).
- Who: editor = `has_hr_access` or super_admin, never their own file; every branch = editor / super_admin / financial_manager;
  **branch manager = a `general_manager` login, scoped by `my_branch_ids()`** (doctors whose `people.branch_id` is his); the doctor
  himself = read-only (`mine`). Doctors = `people.kind in (doctor, both)`, not ended.
- RPC `public.hr_licences(action, payload)`: board / person / mine / save / renew; `public.hr_licence_notice(id)`.
- Bell: layer `clinic_finance.home_inbox_before_hr_licences` (merge `clinic_people.licence_inbox_merge`), type `hr_licence`, key
  `hr_licence:<id>:30|7|exp` — only the latest stage, shown 60 days. «محتاج متابعتك» row `licences` (red when one is expired).
- UI `assets/js/hr/hr-licences.js`: card in the doctor file (after «الفرع الأساسي»), the window (✕ / إلغاء / Esc), HR section
  «التراخيص» (group «شؤون الموظفين»), notice window. Help `hr-doctor-licences`. Tests `tests/hr-doctor-licences-{sql,dom}.cjs`,
  live `tests/hr-doctor-licences-live-rollback.sql` (also executed in PGlite by the sql test).
- Real expiry dates are copied only from the actual licences — never guessed (the 5-year MoH renewal is not confirmed).

### Other (2026-12-05)
- Targets B: money targets on net profit + «إزاي بيتحسب»; targets count from 2027-01-01
  (`staff_commitment_settings.target_start`, trial note before) — #1153.
- Internal-medicine titles (EMP-000020 «استشاري باطنة») — #1169 (script, applied).

### Custody
- Custody register (phase 1 of offboarding) — #386; one primary action + ⋯ — #838.
- (Main-treasury custody `main_custody` belongs to finance, not HR.)

## Open items
- **Doctor licences** — built (see «Doctor licences» above); waiting for the live dry-run + the owner's apply words.
- **Appraisals and penalties** — only the commitment ladder and the nursing attendance KPI
  penalty exist. A general appraisal / penalties register is not built.
- Open PRs touching HR: #427 (presence v2 draft, old), #587 / #624 (training center, open),
  #1053 (money-scope PR4 — HR flags; owned by the finance-separation work), #1212 (phone
  attendance mockup, docs only — the feature itself is live; the main chat decides to merge/close).
- Branches: a login whose `admin_branches` differ from its HR file's `branch_id` shows an orange
  warning in the users screen; moving a person (H1) does **not** move their login — by design for
  now, owner not asked.
- Phone attendance: `tests/hr-phone-attendance-live-rollback.sql` proves the RPC as real roles;
  the center location / networks are set by HR on site.
- Flex shifts:
  - Hoda Hamdy (dental nursing): main chat said it would add her 27/11 shift 13:30–21:30 by hand
    on the server — still open (2026-12-04); main chat will ask the owner.
  - Dental and physio nurses still need HR to link them to their doctors from «نوع الوردية»;
    until then they stay on the weekly schedule.
  - Live has no employee with a qualifying direct manager (`manager_id` + login + not HR), so the
    direct-manager path was only proven in PGlite.
  - Extra-day pay was never proven live (no approved attendance month); PGlite only.
  - Not built: the notice does not reach the manager; no automatic recompute when the doctor's
    times change after the freeze.
  - Commit 88bf366 on `main` has a wrong `Claude-Session` line (points at main chat) — info only,
    cannot be fixed without a force-push.
- Targets / commitment:
  - Monthly deduction cap (labour law) not set — owner to decide with the legal adviser.
  - Nursing does not record execution (`orders.executed_by`), so its counter is zero; if
    colleagues are zero too the days are skipped. Execution recording must be switched on
    before commitment is fair for nursing.
  - Anyone without a `clinic_people.people` row or `user_id` is outside commitment; the incentive
    shows «مفيش عقد عمل بمرتب» when there is no approved employment contract.
  - First real cron run is after 2026-12-06 — review the first events in «التنبيهات والخصومات».
  - Screens were tested with mocks in DOM and the RPCs with the live dry-run as real roles; no
    real employee has used them in production yet.

## Pending owner decisions
- Credentialing: decided 2026-12-10 (practice licence only, doctors, HR enters, 30 + 7 days, red only, branch manager gets
  his branch, expiry optional). Still open: more licence types later; whether HR should be branch-scoped like H1.
- Appraisal form and penalty list (none decided yet).
- Monthly deduction cap (`deduction_cap_days`) — after the legal adviser.
- Switching on nursing execution recording (owner + manager).

## Known traps
- **Help importer overwrites sources.** `scripts/build-help-data.mjs` imports a stale generated
  `assets/js/dashboard-help-data.js` back into `assets/help/articles/*.json` (it treats it as an
  old-way edit). Always `git checkout` the generated files **before** editing an article, then
  rebuild (`node scripts/build-generated.mjs`) only to test, and restore them before committing.
- **Digital-team source index** (`tests/digital-team-server.cjs` →
  `test_owner_reaches_docs_and_code`) fails only after the generated files are built: a new help
  article that ranks high for one of its 10 questions (e.g. «صلاحيات المستخدمين») can fill the
  9000-char budget and push out the only `doc:` item. Keep such words out of the title/terms.
- `management/admin-workspace.js` replaces the users table with cards — anything added to
  `#admin-users` must hook into it (state + `paint()`), not the table.
- The HR new-file form is split into steps by `hr-navigation.js` `wizard()` by field name; a new
  field must move itself next to an existing one (else it lands above the steps).
- **Wrapped bodies.** `attendance_eval` and `hr_payroll_calculate` are wrapped layer by layer;
  old bodies are kept (`attendance_eval_before_day_shifts`, `payroll_before_flex_shifts`,
  `flex_saved_defs`). Patch the outermost layer and save the old body for the rollback.
- **Anchor patches must match exactly once** (readers like `hr_attendance_today`,
  `hr_attendance_range`, `hr_shifts_workspace`, `nurse_presence`, `staff_today`). `staff_today`
  is found dynamically in whichever nursing layer holds it.
- Rollback of flex shifts drops `day_shifts` / `flex_links` — stored quick shifts and links are lost.
- Extra rest-day pay uses `absence_day` and is **not** gated by the overtime switch (owner «قيمة
  اليوم الإضافي تمام»: paid only if actually worked, e.g. 200 added instead of deducted).
- `tests/hr-flex-shifts-live-rollback.sql` SKIPs when there is no qualifying manager, no empty
  day, or the payroll month is not approved — a SKIP is not a PASS for that part.
- Flex shifts freeze 2 h before start; changing a doctor's times later does not move them.
- Business day ends at **04:00** (owner 2026-11-27); commitment counts nothing before
  **2026-12-06** (clean start day).
- Salary source = the approved employment contract (`clinic_finance.business_requests`,
  employment), same as payroll «base». No pay rule → deduction approval is refused.
- **"Who is a nurse / receptionist / …"** = the linked login role (`people.admin_id` →
  `admins.role` or `admin_extra_roles`), not `people.department` (free text) or `job_id`
  (optional). A person becomes one through three writes: `hr_save_employee` (admins row inserted
  **before** the people row), direct client writes to `admins.role` / `admin_extra_roles` from the
  users panel (no RPC), or a later `people.admin_id` link / `needs_setup` → `active`. Anything that
  must react to it needs triggers on all three (told the finance chat 2026-12-04 for auto nurse
  contracts).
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
- Week of zeros raises the ladder one step (`week_extra_steps = 1`, confirmed); counter resets
  every quarter; collection never affects deductions.
- Flex shifts (2026-11-27): mockup «موافق»; a quick shift on the weekly day off asks at save,
  default «يوم إضافي»; doctor-based staff keep a fixed salary, so a day with no doctor is
  «مفيش شغل» — not absence, no deduction; two doctor sittings with a gap > 120 min = two
  periods; notification in the employee's bell; extra day paid at `absence_day` when worked.
- Employee debt: one month or instalments; approved by the finance manager or the owner, not the requester.
- Staff discount: the employee and first-degree relatives, max 40 %, supplies at their price.
- Automatic nurse contracts (2026-12-04, finance trigger): head nursing gets the same set as any
  nurse — «ايوة يتعملها عقد زي بقية الممرضين». Nurse = role `nursing` or `head_nursing`, primary
  or extra.
- Mockup first, owner approval before any implementation.
- Leave (2026-12-06/07): every leave unpaid, 30 days/yr; early return needs a second HR approval,
  super admin alone is enough; days back computed automatically («عايز الايام ترجع اوتوماتيك»).
- Phone attendance (2026-12-06/07): location 100 m + center Wi-Fi + bound phone; selfie required;
  archive only in «الإعدادات» («شيل الأرشيف من الحضور اللحظي», 2026-12-08).
- Branches (2026-12-10): one primary branch per person, whole salary on it; owners, FM **and** the
  HR manager may move people (audited); pick the branch when registering; users grouped by branch;
  a new login is created in its employee's branch.

## Tests
- SQL (PGlite / Postgres): `tests/hr-*-sql.cjs`, `tests/nursing-attendance-*-sql.cjs`,
  `tests/employee-*-sql.cjs`, `tests/staff-*-sql.cjs`.
- DOM: `tests/hr-*-dom.cjs`, `tests/admin-users-branches-dom.cjs` (cards + table),
  `tests/staff-targets-dom.cjs` (7 roles × 1280/390),
  `tests/employee-*-dom.cjs`, `tests/payroll-plain.cjs`, `tests/hr-lists-look.cjs`.
- Live rollback (run by main chat only): `tests/hr-leave-return-live-rollback.sql`,
  `tests/hr-phone-attendance-live-rollback.sql`, `tests/hr-branch-new-employee-users-live-rollback.sql`,
  `tests/hr-flex-shifts-live-rollback.sql`,
  `tests/hr-external-mission-live-rollback.sql`, `tests/staff-targets-commitment-live-rollback.sql`,
  `tests/staff-targets-amount-percent-live-rollback.sql`,
  `tests/staff-targets-owner-rules-live-rollback.sql`, `tests/employee-debt*-live-rollback.sql`.
- Always also: `test/smoke.js`, `tests/english-digits-guard.cjs`, dashboard-help coverage + DOM,
  `docs/ui-references/tools/layout-check.cjs` at 1280 and 390.
