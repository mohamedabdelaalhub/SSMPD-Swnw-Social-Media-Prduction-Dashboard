# «مشرف النظام (اطّلاع فقط)» — Step 1 inventory + design proposal

Status: **read-only research, nothing built.** Owner approved the permission («موافق», main chat 10). Open switches still with the owner (see §6).
Counts are from greps over `supabase/migrations/*.sql` + `supabase/setup.sql` (latest-definition attribution, approximate, include redefinitions). Live definitions must be re-checked before building (`supabase/live-capture/` shows some RPCs, e.g. `insurance_*`, exist only live).

## 1. Scale

| Item | Count |
|---|---|
| Distinct functions defined | public 1097 · clinic_reception 527 · clinic_finance 338 · clinic_people 68 · others ~100 |
| public functions granted to `authenticated` | ~653 |
| Distinct RPCs called from `assets/js` | ~429 |
| Tables written **directly** from the browser under RLS (`.from(x).insert/update/upsert/delete`) | 68 (e.g. `pricing_services/supplies/packages`, `admins`, `admin_extra_roles`, `patients`, `patient_visits`, `content_items`, `task_*`, `staff_kpi_*`) |
| Tables in app schemas | public ~283 · clinic_reception ~236 · clinic_finance ~211 · clinic_people 43 · training 20 · clinic_prices 18 · others ~25 |

Conclusion: patching write paths one by one (≈150 finance write RPCs, ≈80 reception wrappers + action-style RPCs, 68 direct tables) is not a safe way to get «no write».

## 2. Tabs → who sees them → read gate → write paths (phase-1 screens in bold)

| Tab (roles.js) | Roles today | Read enforced by | Write paths |
|---|---|---|---|
| **reception_services** | GM, SA, reception, customer_service, nursing, sono_doctor, accountant/FM (module), doctor_assistant | `clinic_reception.access(ws, action)` (5-layer wrapper: training → journey sandbox → pilot/`is_pilot_participant` → role rules → `workspace_access` members). Schema revoked; definer RPCs only, no RLS policies | `clinic_reception_command`, `_journey_command(_core)`, `_arrival`, `_bootstrap`, `_supply_sale`, `_visit_*`, `_doctor_payout`, `_payment_proof`, `_shift_*`, `_handover_*` + ~30 action-style RPCs (`_queue`, `_holds`, `_auto_book`, `_family`, `_follow_up(s)`, `_approval`, `_cross_shift`, `_patient_basic`, `_reminders`, `_refund_settlement` …) |
| **booking_cash** | reception, GM, SA (+ controlled finance) | `clinic_finance.booking_access(a)` = `allowed(a)` or reception for view/create | `clinic_booking_command`, `clinic_booking_shift`, `clinic_finance_treasury_command`, `_peer_handover`, `_drawer_request/_float`, `_shift_expense`, `_spend_approval`. No practice path |
| **accounting** (treasury/accounts) | GM, SA; accountant/FM via `admin_module_permissions` | `clinic_finance.allowed/require_access` (~118 / ~105 functions); `allowed('review')` is BOTH approve gate and "see everyone's rows"; `can_view_books()` (~6); role-only `ec_can()` (expenses/Gmail), `is_owner_override` | ~60 write RPCs + ~30 action-style (`peer_handover`, `treasury_command`, `main_custody`, `corrections`, `month_end`, `supplier_pay`, `partner`, `instapay`, `expenses_claims/gmail`, `patient_bank_command` …); direct tables `pricing_*` (RLS: `can_manage_all_content()` or `is_controlled_finance() and finance_module_allowed`) |
| **edit requests** (modreq, header button) | everyone submits; manager list = SA/GM | `modreq.mgr()` (one helper); RLS on, no policies; definer RPCs | `modification_request_submit` (anyone), `_set_status`/`_requeue` (mgr), storage bucket `modification-requests`, edge fn `modification-request-notify` |
| **practice mode** (header «تجربة») | any active admin | `clinic_reception_training('open')` adds caller to `members` with view/book/execute/collect on the branch training space; `access()` training wrapper | writes are real rows in `clinic_reception.*` with a non-live workspace; finance already refuses non-live (f1–f5) |
| human_resources / payroll | all see own; manage = SA/GM/`has_hr_access` | `clinic_people.manage()` (~96 uses, read+write, no view-only) ; finance payroll via `clinic_finance_snapshot.business_requests` | `hr_payroll_*`, `clinic_finance_business_command`, `_payroll_debt` |
| price_lists | SA, GM, `has_price_lists_access` | `clinic_prices.manage()` (read+write, 41 uses) | `price_lists_*`, `price_import_*`, `price_master_*` |
| admin (users) | SA | RLS `is_super()` on `admins`/`admin_extra_roles`; `set_admin_module_permissions` SA | direct table writes from `db.js` |
| comments (#1591 pattern) | 4 content roles + comments_replier | `social_comments_access()` (7 files, ~29 refs) | social_* RPCs + edge `meta-comments` |

Other tabs (content, leads, patients archive, tasks, inventory, reports…) are out of phase 1; each has its own gate (`can_manage_all_content` ~118, `has_archive_access` ~67, `can_access_leads` ~42, `inventory_*`, `task_*`, `report_access`).

## 3. Gate functions

| Gate | Passes | Refs | Note |
|---|---|---|---|
| `public.has_role(text)` (setup.sql:1172) | base role or `admin_extra_roles` | ~196 files | SA ~184 defs, GM ~137 |
| `clinic_reception.access(ws, action)` | see §2 | 296 calls, ~78 public wrappers (view 32, book 31, collect 9, execute 5 …) | actions: view, book, execute, collect, review, finance_review, manage, reports, warehouse |
| `clinic_finance.allowed / require_access` | SA, GM; accountant/FM via module perms | 283 / 203 calls | `review` = approve **and** see-all |
| `public.finance_module_allowed` | **TRUE for any non-finance admin** | 129 | only safe inside a role check |
| `clinic_finance.booking_access` | allowed(a) or reception view/create | ~12 | |
| `public.money_scope()` | all / reception / none | ~47 functions | existing money-hiding switch |
| `modreq.mgr()` | SA, GM | 4 RPCs + storage | |
| `clinic_people.manage()` / `clinic_prices.manage()` | SA, GM, flag | 96 / 41 | read = write |
| `public.is_super()` | SA | 74 | secrets, users |
| `clinic_finance.ec_can()` | FM, SA | 5 | **exposes centre Gmail bodies** |

## 4. Practice mode
Client `assets/js/practice-mode.js`: button for every signed-in admin → `clinic_reception_training('open')` → workspace id in localStorage; body `practice-on` hides every other tab and pins the view to reception. Server: training wrapper of `clinic_reception.access` gives any active admin view/book/execute/collect inside the active training space. **A read-only user needs nothing new to practise**, provided (a) `my_admin_id()` resolves for him (unlike `ai_assistant`) and (b) the write wall exempts rows whose `workspace_id` is non-live (`clinic_reception.ws_is_live`) plus the `members` row. Booking cash / finance desks have no practice path (stay refused).

## 5. Hard parts
1. **Reads that write**: `clinic_reception_snapshot` calls `sync_catalog()` (writes) behind `'view'`; `clinic_reception_command` outer layer checks only `'view'`; `journey_command_core` actions no_show/cancel/priority… need only `'view'` and the core is probably still EXECUTE-able directly (default ACL — verify live).
2. **Reads that need a write capability**: `'book'` (`_directory`, `_patient_lookup`, `_patient_leads`, `_links`, `_nurses`, `_staff_discount` …), `'collect'` (`_collect_review`, `_receipt_fix_context`), `'execute'`, `'manage'` (`_masters`), `'reports'` (`_marketing`); finance `_payroll_debt` (read) needs `create`; `allowed('review')` needed to see everyone's rows.
3. **Action-style RPCs** (~60 across reception + finance) read and write via `p_action`.
4. **Leaks**: patient names/phones in reception snapshot, booking snapshot (`customer_name`, `phone`, `wa_id`), directory/lookup — no masking helper exists (only `money_scope`). Payroll in `clinic_finance_snapshot.business_requests`/`employment_contracts`. Secrets are safe **as long as the role is never added** to `is_super`, `ec_can`, money roles (`ads-expenses-proxy`), or the patient-bank `reveal` path; `owner_secret_drop`, Vault, `meta_ads_config` tokens, `ops_private.whatsapp_*` are already SA/service-only.
5. Edge functions with their own role allow-lists (meta-comments, ec-*, ads-expenses-proxy, contracting-*, leads-update-details) — the new key must **not** be added.

## 6. Proposed design

**Option A (recommended) — "see-gate + write wall"**
- Role key `system_supervisor`, **base role only** (a trigger refuses it as an extra role and refuses extra roles on such a user), so the wall never blocks someone's real job.
- **Write wall (by construction):** one `public.ro_wall()` BEFORE INSERT/UPDATE/DELETE row trigger, attached by a loop to every table in app schemas (public, clinic_*, modreq, meetings, training, psychcare, sia, staff_assistant). First line: `auth.uid() is null → return` (cron/service unaffected); caches `is_supervisor` in a txn GUC; raises `42501 «اطّلاع فقط»` unless (a) the row's `workspace_id` is a non-live training space, (b) table in a short allow-list (login_sessions, notification_reads, usage_activity_log, comment_reads, his own `modreq.requests` insert + storage own folder; status_log/set_status only when the reply switch is on). Triggers fire inside SECURITY DEFINER RPCs too, so all ~150 write RPCs and the 68 direct tables are covered without editing them. An event trigger (ddl_command_end) attaches the wall to every new table; a CI test fails if any app table lacks it. Read side effects (`sync_catalog`) get a `if is_supervisor() then skip` patch.
- **See-gates (small, additive):** supervisor passes `clinic_reception.access` for any action on live (so read RPCs needing book/collect/manage work — the wall stops the write), `booking_access('view')`, `clinic_finance.allowed('view'|'review')` **only when the money switch is on**, `modreq` read-all. ~6–8 gate functions touched; ~0 write RPCs edited.
- **Switches** (admins columns, default most restrictive): `sup_money` false (`money_scope()` → none, no treasury tab), `sup_hr` false (never passes `clinic_people.manage`, payroll rows filtered), `sup_patients` 'hidden'|'masked'|'full' default 'hidden' (new `patient_view_mode()` used by snapshot/booking snapshot/directory), `sup_modreq_reply` false.
- Client: TAB_ACCESS + `canSeeTab` branch, admin checkbox + one-line note, «اطّلاع فقط» badge, action buttons hidden by a body class with a short reason, practice entry unchanged.

**Option B — per-gate split**: give supervisor action-aware passes in each gate and refuse non-read actions. Needs splitting ~20 reads that require write caps, ~60 action-style RPCs, 68 direct-table policies; every future RPC must remember it. More edits, and a miss = a live write. Not recommended.

**Proof (Option A):** live-rollback SQL test as a supervisor fixture: (1) structural — every app table has `ro_wall` (query `pg_trigger`), the role is in no edge allow-list (static test); (2) behavioural — ~40 representative write RPCs (reception command/arrival/collect, booking command, treasury, peer_handover accept, corrections prepare, pricing direct insert, admin_extra_roles insert, modreq set_status) with real args → all `42501`; same calls in the training workspace → succeed; (3) read sweep — every read RPC the phase-1 screens call returns without error and with masked fields per switch. PGlite unit test for the wall + switches.

**Phased plan / size**
| PR | Content | Size |
|---|---|---|
| 1 | role key + base-only guard, `is_supervisor()`, `ro_wall` + attach loop + event trigger, switches columns, modreq read-all (+reply switch), sync_catalog skip, rollback, PGlite + live-rollback tests | 1 migration ~400 lines, ~8 functions |
| 2 | client: roles.js, admin checkbox/note, badge + hidden actions on reception/booking_cash/modreq, help article | UI, after mockup approval |
| 3 | patient masking (`patient_view_mode`) in reception/booking snapshots + directory | ~5 functions |
| 4 | treasury view under `sup_money` (`allowed` view/review pass, payroll filter, accounting tab read-only) | ~4 functions + UI |
Phase 1 = PR 1–2 (+3 if patients ≠ full). Honest risk: the per-row trigger adds a small cost to every write (one GUC read for normal users); bulk/cron jobs exit on line 1.
