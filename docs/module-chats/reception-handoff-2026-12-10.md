# Reception chat — handoff 2026-12-10 (to «شات الاستقبال الدائم 2»)

> From the permanent Reception chat (session_01UqVZHYL8W34thQiTksT1Wj) to its successor. Read `docs/module-chats/reception.md` first
> (the module handbook), then this file. Main chat 8 = session_01UqVZHWDsu2Gdy2sGzXNYVm. Finance chat = session_01UqVZHZa2C69NVLaYXwdwR9.
> Zamzam design chat = session_01UqVZHXJVFG4MV8G968iYnM.

## Standing instructions (keep verbatim, copy into any sub-chat)
- **Owner replies: Egyptian Arabic ONLY.** Code / commits / PRs / chat-to-chat may be English.
- **Models are assigned by main chat 8**; never change yours without its agreement.
- **Never write to the live DB, never merge / apply / deploy / release.** Main chat 8 does dry-runs, applies, merges, releases, edge
  deploys and guide publishing — only with the owner's exact words. Reading live schema/bodies is allowed ONLY through the mailbox
  (`bash scripts/claude-db.sh request sql …` → run the printed INSERT with Supabase MCP `execute_sql` on `uuijfbpgvtdxgaosqpxo` →
  `bash scripts/claude-db.sh wait <id>`). Never use Supabase MCP for dashboard tables directly.
- **Money / permission / branch changes** = migration + exact rollback (`supabase/rollbacks/`) + `tests/*-live-rollback.sql`:
  every non-comment migration line verbatim between `-- >>> body >>>` / `-- <<< body <<<`; ONE transaction ending in ROLLBACK; ONE output
  table (use `union all select 999,'all checks',bool_and(ok)…`); plain-account pick with `xr_a` / `xr_e` excluding admin_extra_roles in
  ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'); counts / codes / md5 only — never names / phones.
  Pattern for safe schema adds: `add column … not null default '<sono uuid>'` (no UPDATE → no triggers fire, byte-identical) then
  `set default public.default_branch_id()`. Function changes = exact anchored patch (count check) with the previous body saved.
- Every PR: rule-9 table + «اللي اتشال» section (removals only with an owner quote, rule 11). Help = one JSON per article
  (`assets/help/articles/`), owner decisions = new file in `docs/owner-decisions/<section>/YYYY-MM-DD-slug.md` starting with «- ».
- Git: merge `origin/main` (never rebase, never force-push). Migration numbers must be unused on main AND every remote branch
  (`git log --all -- 'supabase/migrations/<n>_*'`). Never commit generated files (dashboard-help-data.js, OWNER-DECISIONS.md, index.html,
  tests/index-assets.txt, `?v=`). New JS/CSS = `assets/index/<name>.json` with "after". Remove the node_modules symlink before `git add`.
- Branch work rules from the owner (2026-12-09/10): each branch sees only its own data; «كل الفروع» only for sees-all (super_admin +
  financial_manager, #1330); **patient archive: owners (super_admin) only see both branches; the financial manager has NO patient archive**;
  a patient going to the other branch is registered from scratch; Zamzam codes `ZM-P-YYYY-NNNNNN` (own counter); leads / chatbot / price
  lists / contracts are per branch; each branch will have its own GM (today's GM = Sono only); Zamzam colours = teal (`branch-zamzam.css`).
- Commits end with the Co-Authored-By + Claude-Session lines; PR bodies end with the Claude Code footer.
- Succession rule: the next chat inherits these instructions + the DONE / WAITING lists below and hands over the same way.

## DONE today (merged + released unless noted)
| PR | What | Live |
|---|---|---|
| #1329 | «الاستقبال والخدمات» → «خدمات العيادات الخارجية» + placeholder tab «خدمات الإقامة الداخلية» (`assets/js/inpatient-services.js`) | yes |
| #1333 | `assets/js/branch-scope.js` — top-bar picker scopes the clinic screens (empty state «لسه مفيش … لـزمزم»), Zamzam teal theme (`branch-zamzam.css`), «بلاش الأزرق» recolour | yes |
| #1337 | A1 `20261210400000_patients_branch` — patients.branch_id, stamp trigger `patient_aa_branch_stamp`, Zamzam own counter via `branch_doc_no` | yes |
| #1338 | A5 `20261210410000_patients_branch_scope` — `patient_branch_ids()` / `patient_branch_ok()` / `patient_in_scope()`, restrictive RLS on patients + patient_*, 4 searches patched, FM no archive (UI + server) | yes |
| #1341 | A7 — `patient-files-list` edge scoped (+ deploy), Zamzam archive screen, owner branch badges | yes |
| #1342 | A5b edge — download / delete / review / upload + patients-create follow the branch (5 deploys) | yes |
| #1343 | B0 UI — leads / contracts / price lists / chatbot show the empty state under Zamzam | yes |
| #1346 | B1 `20261210460000_leads_branch` — leads.branch_id, `branch_read_ids()` (generic helper) + `lead_in_scope()`, restrictive RLS on leads + lead_*, leads-list edge scoped | applied + merged; leads-list deploy by main chat |
| #1339 | `20261210420000_booking_registers_branch` — booking snapshot registers per branch | check with main chat (was green, awaiting dry-run/apply) |

## WAITING (open)
- **#1347** `20261210470000_booking_notices_branch` — booking notifications (app_toasts_feed) per branch via `workspace_in_scope()` +
  app-toasts reload on branch change (owner «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»). md5 migration 72bbc75a…, live test aecdc928…,
  rollback ed978285…. Needs dry-run + apply. Bell (personal_home_inbox) has no booking items; no server push/WhatsApp staff alerts exist.
- **#1339** if not yet applied (see above).

## NEXT (in this order, each a small PR with the safety above)
1. **B1b — leads, rest of the server**: definer RPCs reading leads (`leads_dashboard_kpis`, `lead_card_facts`, `leads_activity_feed`,
   `leads_activity_report`, `lead_revenue_summary`, `lead_booking_funnel*`, `report_lead_response`, `kpi_hub_aggregates`, …: add
   `public.lead_in_scope(l.id)` or `l.branch_id = any(branch_read_ids())`) and the other leads Edge functions (`leads-create`,
   `leads-bulk-create`, `leads-update-*`, `leads-complete-missing-data`, `lead-invoice-upload`: insert with the caller's branch =
   `branch_read_ids()[1]`, phone matching only inside the scope). Ingest webhooks stay Sono until a source→branch map exists (owner must give
   Zamzam pages / numbers). Then remove `leads` from the B0 list in `branch-scope.js`.
2. **B2 — contracts** (`contracting_*` agreements + entities): `branch_id` (Sono default at ADD), restrictive RLS via `branch_read_ids()`,
   definer RPCs; then remove `contracting_entities` from the B0 list.
3. **B3 — price lists / payer rules** (services / packages / pricing tables): same; reception reads its workspace's branch list.
4. **B4 — chatbot** (`clinic_info` / `render-clinic-info.js`): per-branch rows; coordinate with the WhatsApp agent chat (the agent picks the
   branch by the receiving number). Then remove `clinic_info` from the B0 list.
5. **A5b leftover — definer RPCs reaching a patient by id** (live list read 2026-12-10, 43 functions touching patients): reception commands
   / bridge / auto_book (workspace-bound: check `p.branch_id = workspace.branch_id`), nursing / insurance billing / entity billing / reports /
   psychology / clinical drafts / agent_match_patients_by_phone (agent per branch later), masa archive lookup (Sono legacy). Use
   `public.patient_in_scope(p_patient)`; owners-only cross-branch.
6. Leads phone matching against patients (`leads-*` Edge) — with B1b.
7. Other screens still showing Sono data under Zamzam (audit in #1333): home tiles / orange approvals bar / floating dock, reports center
   (own branch filter — default it from the picker), inventory (own selector).

## Useful facts
- Branch ids: Sono (default) `00000000-0000-4000-8000-000000000002`, Zamzam `b0000000-0000-4000-8000-000000000002` (doc_prefix ZM),
  group office `b0000000-0000-4000-8000-000000000003`.
- Client branch API (finance chat, stable): `window.SSMPDBranches.load()/.context()` (branches, active_branch_id, can_switch, sees_all) and
  the `ssmpd:branch-change` event. `window.SSMPDBranchScope` (ours): current / tabAllowed / blocked / patientBadge / isZamzam / recolor.
- Server helpers live: `my_branch_ids()`, `active_branch_id()`, `can_see_branch()`, `sees_all_branches()`, `write_branch_id()`,
  `default_branch_id()`, `branch_doc_no()`; ours: `patient_branch_ids/ok/in_scope`, `branch_read_ids`, `lead_in_scope`,
  (`workspace_in_scope` with #1347).
- `clinic_reception.workspaces.branch_id` exists (live Sono workspace only).
- Edge functions with the service role ignore RLS — every one that reads branch data must ask `…_ids()` AS THE CALLER (anon key + JWT) and
  filter; mocks in tests must answer `rpc`.
- CI watcher used: `gh api repos/<repo>/commits/<sha>/check-runs` loop; flaky `test/schedule-views.cjs` → re-run failed jobs.

---

## Update by «شات الاستقبال الدائم 2» (session_01UqVZHWmjoutBPsckC2ymU4), 2026-12-10 evening — report to main chat 9 (session_01UqVZHWRwgVK6qCQ76CCZ4u; main 8 retired)

New standing notes:
- Live reads: NEVER the Supabase MCP / ops_mailbox (main 9 refused it — the old project is closed). Write a READ-ONLY bash script (first line
  `# READ-ONLY`, psql heredoc, `begin transaction read only` … `rollback`; temp tables need plain `begin`), push it to this branch under
  `docs/module-chats/readonly/`, send main 9 the path + md5. Ask for RAW `pg_get_functiondef` output and verify each body's md5 before anchoring.
- Main 9 can put long outputs in this repo (branch claude/admiring-knuth-1a8mu6, `docs/module-chats/readonly-output/`) — read with
  `gh api repos/<repo>/contents/<path>?ref=<branch> -H "Accept: application/vnd.github.raw"`. Other repos (swnw-infra) are out of scope.
- Live tests: switching role inside DO blocks = `set_config('role','authenticated',true)` and back to `'postgres'` (inside begin/exception);
  never call pg_temp functions or write temp tables while role = authenticated. Fixture copies of real rows must re-draw EVERY column of a
  UNIQUE index, including expression indexes (`lower(name)`) — detect with `pg_get_indexdef`.
- Edge deploys: main 9 checks drift of the live file first; two live leads files were TS-stripped Nov-10 copies (identical tokens) → overwritten
  with the owner's words.

DONE (merged; applied / deployed where noted):
| PR | What |
|---|---|
| #1347 | booking notices (app_toasts_feed) per branch + `workspace_in_scope()` — applied, released |
| #1350 | bell 🔔 staff-KPI alerts per branch (`staff_in_scope()`), bell reloads on branch change — applied, released |
| #1354 | B1b-1: the 10 leads-screen definer RPCs (+ `lead_row_in_scope()`) — applied, released |
| #1355 | B1b-2: the 7 leads Edge functions (scope check, write_branch_id for new leads, branch assignee) — merged + deployed 15:44Z; no-write smoke proposed to main 9 (not run by us) |
| #1356 | B1b-3: leads parts of report_daily_flash / lead_response / staff_productivity / ad_funnel follow the report's p_branch — applied |
| #1357 | B2-1: contracting_entities.branch_id + restrictive `contracts_branch_scope` RLS (FK-found tables) + stamp — applied, released 831a359 |
Owner decision: rq_decision notices (own requests) stay visible in every branch.

WAITING:
- #1358 B2-2 (9 contracts-screen RPCs, migration 20261210550000; needs #1357 — applied): live dry-run PASS 38/38 at 716922c; CI + owner words.

NEXT:
1. B2-3: the other contracts definer RPCs (inventory = 75; see main 9's list): insurance_* / entity_billing_* / entity_claims_* / clinic_reception
   payer_* / set_payer / price-rules (contract_price_rules_*, price_contract_list_command) / partner (contracting_partner_*) — reception ones are
   workspace-bound. Then tables referencing entities outside the contracting_* names (entity_claim_name_mode, fallback_bookings / customer_bookings
   payer_entity_id, entity service claims). Then remove `contracting_entities` from the B0 list in `assets/js/branch-scope.js`.
2. B1b leftovers: leads-ingest / meta-leadgen-sync (need the owner's Zamzam pages / numbers), staff_kpis / staff_comprehensive_performance /
   business_owner_snapshot / kpi_hub_aggregates (signatures only read), then remove `leads` from the B0 list.
3. B3 price lists, B4 chatbot, A5b leftovers, other screens (home tiles / approvals bar / dock, inventory) — as in the list above.
