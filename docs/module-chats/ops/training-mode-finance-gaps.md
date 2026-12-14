# «وضع التجربة» — finance-side leak gaps (handoff from Reception 2 to the new finance chat)

Owner 2026-12-14 (via main chat 9): **nothing done in training may reach finance, stock, the outbox, the approvals bell, leads/patients
or reports.** Training = a **non-live** `clinic_reception` workspace (`clinic_reception.workspaces.mode <> 'live'`).
Source: read-only audit of the last effective definitions on main (2026-12-14). Reception-side gaps are in PR #1453
(`20261214280000_practice_leak_guards.sql`, which adds the helper `clinic_reception.ws_is_live(uuid)` — use it once #1453 is applied, or the
inline `exists (select 1 from clinic_reception.workspaces w where w.id = … and w.mode = 'live')`).

Already live-only (no change needed): `clinic_reception.post` → `event_post` (`if w.mode='trial' then trial_post`), shift open/close
(`clinic_finance.shifts`), `mirror_stock` / `sync_stock`, `doctor_balance` / `desk_rx_fees` / `doctor_debts` / `supplier_balance`,
employee debt, refund settlement, legacy package review, pharmacy buy, supply sale, `stamp_business_date` (`p_log := live`).

| # | Function (file:line) | What leaks | Guard needed |
|---|---|---|---|
| f1 | `public.clinic_reception_line_relief` actions `term_request` / `term_decide` / `term_end` (20261214170000:469-500) | writes `clinic_finance.doctor_fee_waiver_terms` (global, on a real contract) from ANY `p_workspace` | refuse when `p_workspace` is not live: `raise exception 'شروط التنازل للمساحة الحقيقية بس'` |
| f2 | `public.clinic_finance_patient_bank_command` (20261213100000:1081-1150) and `clinic_reception.approval_pay_refund` (:742) | stores a trial patient's bank account in `clinic_finance.patient_bank_accounts` + `patient_bank_account_log` | refuse when the case's / patient's workspace is not live |
| f2b | `clinic_reception.rcm_ws_branch(p_workspace)` (20261213100000:265) | maps a trial workspace to `public.default_branch_id()`, so trial approval cases look like branch cases | return null (or a sentinel) for a non-live workspace, or refuse case creation (`approval_case_start`, :304) when not live |
| f3 | `clinic_finance.instapay_ref_used` (20261205470000:95) | counts trial `clinic_reception.payments.reference`, so a trial reference can BLOCK a real InstaPay deposit | join `clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'` |
| f4 | `clinic_reception.pre_service_holds_convert(ws, visit, actor)` (#1442, 20261214180000) and hold creation | trial cash holds → a real receipt on a real shift | return `{"skipped":"not_live"}` at once when `ws` is not live; refuse hold creation in a non-live workspace. (#1446 already calls convert only for live workspaces.) |
| f5a | `public.clinic_reception_doctor_payout` action `request` (20261117230000:155-180; last wrapper 20261214240000:249) | inserts `clinic_finance.doctor_payouts` / `desk_payouts`; today stopped only because a trial shift has no `finance_shift_id` | explicit `if not live then raise` before any insert |
| f5b | `own_case_retro_*` (20261210910000:134-200) | reads trial orders, posts through `event_post`; safe only because trial `doctor_agreements.finance_contract_id` is null | add the `w.mode = 'live'` join on the orders it scans |

Tests to add (per item): a trial row → refused / skipped, a live row → unchanged; live dry-run with a throwaway trial workspace in a
rolled-back transaction (same pattern as `tests/practice-leak-guards-live-rollback.sql` in #1453).
