# Audit C: doctor fees and payouts, suppliers, assets, payroll, advances, employee debt (read-only)

Repo: /home/user/ssmpd-swnw-social-media-prduction-dashboard. Static reading only. No code changed, no live database touched.

Method note: many money functions are built by rename-and-wrap chains and by runtime text patches (`pg_get_functiondef` + `replace` + `execute`). For those, the body in the migration file is not the final body. Each finding below names the wrapper or patch that was read. Anything not proven from code is marked PLAUSIBLE.

---

## 1. State machines

### 1a. Doctor payout from the reception desk («صرف حساب الطبيب»): `public.clinic_reception_doctor_payout`

Wrapper chain, outer to inner:
- `20261214240000_business_date`
- `20261214220000_doctor_waiver_followup`
- `20261207750000_doctor_held_cases`
- `20261207740000_doctor_account_workday`
- `20261205220500_money_scope_reception_shares`
- `20261127140000_review_before_money`
- core `20261117230000_reception_doctor_payout_desk`

The core is patched by `20261206350000_reception_drawer_float` (the float fallback) and by `20261210140000_doctor_balance_per_branch` (per-branch caps).

| State | Who | Action | Effect |
|---|---|---|---|
| ready | reception with `book` access on the workspace, own open reception shift linked to an open finance shift in the same branch | `request` (optional `remove[]` and a lower `gross` with a note) | Inserts `doctor_payouts` (pending, cash, shift = requester's finance shift) and links `doctor_payout_invoices` / `desk_payout_rx` at **full fee**. Refused if any pending payout exists for the doctor in that branch, or if gross > `doctor_payable_now(branch)`. |
| pending | `desk_approver()`: financial_manager, general_manager, super_admin, or `admins.can_approve_doctor_payouts`; never the requester | `approve` (optional lower `gross`), `reject` | Approve checks payable-now, then: if `shift_cash(shift) ≥ net`, post **2120 → 1111 on the requester's shift**; otherwise `float_doctor_pay`, which posts 2120 → float account with no shift (default branch only). Reject only frees the invoices. |
| approved, not handed | reception `book` | `handover`, `receipt` (upload) | Sets `handed_at` only. **Money already left the books at approval.** |
| handed | n/a | n/a | Final state. |

There is no `cancel` action for the requester.

### 1b. Doctor payout from accounting: `public.clinic_finance_doctor_command('payout' | 'payout_review')`

Chain: fixed-fee wrapper (`20261108290000`) → phase-2 wrapper (`20261108260000`, renamed `doctor_command_before_fixed`, branch-patched) → `doctor_command_before_payout2` (latest base text in `20261205270000`).

Entry points:
- `clinic_finance_doctor_payout_invoices`
- `clinic_finance_doctor_payout_partial` (`20261205200000`): finance invoices are paid whole only; a reception invoice can be cut part-way.
- The generic «طلب صرف / صرف من الرصيد (من غير فواتير)» form (`finance-treasury.js`).

| State | Who | Effect |
|---|---|---|
| request | `allowed('create')` | Must send `tax_pct` and `withholding_pct`. Cash needs the creator's own open shift (`check_shift` own). Cap: gross + pending ≤ balance − held. Nothing is posted. |
| pending → approved / rejected | `payout_review_mode()` = financial manager only (super admin / general manager only when no FM exists and `manager_fallback` is on); maker ≠ checker | Approve posts net 2120 → 1111 (cash, the **creator's** shift) or → 1112 (bank / instapay), and withheld 2120 → 2141. |

There is no cancel. A trigger (`aa_payout_branch`) re-checks the per-branch balance on insert and on approval.

### 1c. Supplier payment: `clinic_finance_supplier_pay` → `clinic_finance_supplier_command`

- `request` (`create`): invoices and/or approved payable `supplier_opening` lines must be named. Each part must be ≤ the line's `open` = remaining (total − **approved** returns − paid) − pending payments.
- `review` (`review`, maker ≠ checker): refused if amount > `supplier_balance`. Posts 2111 → 1111 (cash) / 1112 (bank, instapay) / 2113 (cheque).
- Cheque «اتصرف» posts 2113 → 1112. «ارتد» posts 2113 → 2111 and adds a + supplier event.
- A direct `supplier_payment` without invoices is refused (anchored patch, `20261216420000`).

### 1d. Supplier return: `clinic_finance_supplier_return` (batch) → `supplier_command`

- `request` (`create` + store `manage`): quantity ≤ received − (pending + approved returns).
- `review` (`review`, maker ≠ checker, **store `manage` required on approve**): issues the stock, adds a − supplier event, posts 2111 → 1131 (+ variance to 5122).

### 1e. Asset or expense: `clinic_finance_asset_choice`

- `request` (`create`): funding is store / supplier / cash / bank. Cash takes any `shift_id`, which is not validated at request time.
- `review` (`review`, maker ≠ checker): posts Dr 1211 or the expense account, Cr 1131 / 2111 (+ supplier event) / 1111 (the given shift) / 1112. An asset also adds an approved `business_requests` 'asset' row.
- Depreciation stays a manual monthly `business_requests` 'depreciation' request.

### 1f. Payroll, advances, employee debt

- Payroll request (`clinic_finance_business_command` 'request' kind payroll; also `hr_payroll_prepare`):
  - The outer employee-debt wrapper adds every due, unclaimed installment to `recovery`.
  - The HR wrapper refuses if deductions exceed gross.
  - On review: recovery must be ≤ `employee_advance(subject)`. Postings: 5211 → 2131 gross, then 2131 → 2142 / 2143 / 1142.
- Employee debt (`clinic_finance_employee_debt`):
  - Request: reception `collect` access, or finance `create` for 'convert'.
  - Approve: FM or super admin, ≠ requester. Posts 1142 ← 1122 ('service') or 1142 ← 1111 ('convert' on the payment's shift).
  - Then materialises an approved `business_requests` 'advance' and the installments.
- Cash shortage «على الموظف» (`clinic_finance_case_settle`, kind `shortage_employee`): posts Dr 1142 / Cr drawer and nothing else.

---

## 2. Findings (by severity)

### Money wrong

**D1. Lowering a desk payout strands the difference on the doctor's balance, and no invoice-based screen can pay it.** Severity: money-wrong.
- Evidence (approver lowers): `supabase/migrations/20261117230000_reception_doctor_payout_desk.sql:204` updates only `doctor_payouts.gross`. The `doctor_payout_invoices.fee` rows keep the full fee.
- Evidence (reception lowers): `supabase/migrations/20261127140000_review_before_money.sql:149-151` does the same; fee rows stay full.
- Why the difference disappears:
  - `desk_payable` (`20261210140000_doctor_balance_per_branch.sql:207-212`) drops a finance invoice once it is linked to an approved payout, and subtracts the **linked fee**, not gross, for reception lines.
  - `rx_dues.left_fee` (`:231`) does the same.
  - But `legacy_doctor_balance` subtracts `q.gross`. So the balance keeps `fees − gross`, while the desk and accounting dues show it as already paid.
- The only path without invoices is broken (D6), so the money cannot be paid. The doctor is underpaid and the balance never clears. Compare `doctor_payout_partial`, which correctly records only the part paid (`20261205200000:107-115`).
- Fix: when gross < linked fees, shrink the linked fee rows (cut the last line, as partial payout does) so the rest stays payable.
- SQL:
  ```sql
  select q.id, q.reference, q.doctor_key, q.gross, coalesce(fi.f,0)+coalesce(rx.f,0) linked, coalesce(fi.f,0)+coalesce(rx.f,0)-q.gross stranded
  from clinic_finance.doctor_payouts q
  left join (select payout_id, sum(fee) f from clinic_finance.doctor_payout_invoices group by 1) fi on fi.payout_id=q.id
  left join (select payout_id, sum(fee) f from clinic_finance.desk_payout_rx group by 1) rx on rx.payout_id=q.id
  where q.status='approved' and coalesce(fi.f,0)+coalesce(rx.f,0) > q.gross+0.009;
  ```

**D2. A cash shortage charged «على الموظف» goes to GL 1142 but never reaches the employee's advance balance, so it can never be recovered or seen.** Severity: money-wrong (the subledger does not match the GL).
- Evidence: `supabase/migrations/20261124190000_cash_case_settlement.sql:104-109` posts Dr 1142 / Cr 1111 only. No `business_requests` advance and no `employee_debts` row is created.
- `clinic_finance.employee_advance` (`20261017013144_clinic_opening_reports.sql:8`) reads only business_requests and opening_details. The payroll recovery cap (`20261017012749_clinic_payroll_assets_tax.sql:34`) uses that figure.
- Result: GL 1142 grows by the shortage. No employee screen shows it, no payroll can recover it, and the offboarding settlement (`employee_advance`) misses it.
- Fix: on approval also insert an approved 'advance' (source 'cash_case') for the responsible employee's finance subject. Recovery stays manual, which respects the owner's "no automatic deduction" rule.
- SQL:
  ```sql
  select c.id, c.difference, a.name responsible, c.settle_reviewed_at from clinic_finance.cash_cases c left join public.admins a on a.id=c.responsible_id where c.settle_kind='shortage_employee' and c.settle_status='approved';
  ```
  and
  ```sql
  select (select sum(debit-credit) from clinic_finance.lines where account='1142') gl_1142,
         (select sum(clinic_finance.employee_advance(s)) from (select distinct subject s from clinic_finance.business_requests where kind in ('advance','payroll') union select subject from clinic_finance.opening_details where account='1142') x) subledger;
  ```

**D3. Payroll recovery: employee-debt installments are silently added on top of the recovery the clerk types.** Severity: money-wrong or blocks work (PLAUSIBLE that it has happened).
- Evidence: `supabase/migrations/20261126210000_employee_debt.sql:368-371` sets `recovery := typed + due installments`.
- All three payroll forms ask for the advance recovery by hand and never mention debts: `assets/js/finance/finance-business.js:40` («قسط سلفة يتخصم»), `assets/js/hr/hr-payroll-workspace.js:23` («استرداد السلفة المعتمد»), `assets/js/hr/workforce-prices.js:68`.
- The debt is also materialised as an 'advance' (`employee_debt.sql:143-149`), so it appears in the advance balance the clerk is recovering against.
- What goes wrong:
  - If the clerk types the full outstanding amount, the total exceeds `employee_advance` and the request is refused at review (`20261017012749:34`).
  - If it pushes deductions over gross, the HR wrapper refuses it.
  - If the advance is large enough, the debt is deducted twice in one month.
- Fix: show «يتخصم أوتوماتيك: X مديونية» in the forms, and validate typed recovery ≤ advance − open debt installments.
- SQL:
  ```sql
  select id, subject, payload->>'month' m, payload->>'recovery' recovery, payload->>'employee_debt' debt_part, status, review_note from clinic_finance.business_requests where kind='payroll' and payload ? 'employee_debt' order by created_at desc;
  ```

**D4. The supplier payment cap ignores pending returns, and the return cap ignores payments, so an invoice can be overpaid.** Severity: money-wrong (the supplier ends up owing the clinic).
- Evidence: `remaining` (`20261216420000_supplier_pay_by_invoice_cheques.sql:131`) subtracts only **approved** returns. `supplier_invoice_open` = remaining − reserved (`:220-223`). The request check is at `:275`.
- The return request (`20261216430000_supplier_return_by_invoice.sql:134`) checks quantity only, never what has already been paid on the invoice.
- A full payment and a return requested together are both accepted, and approving both leaves the invoice below zero. Getting the money back then needs a manual «تحصيل رصيد من مورد».
- Fix: subtract `pending_returns` in `supplier_invoice_open`, and warn on a return when paid > total − returns.
- SQL:
  ```sql
  select no, supplier, total, returns, paid, remaining from clinic_finance.supplier_invoice_rows() where remaining < -0.009;
  ```

**D5. «أصل / مصروف — من الخزينة» can take cash out of any other cashier's open drawer.** Severity: money-wrong (control gap).
- Evidence: the request only checks the shift id is not null (`20261217010000_asset_or_expense.sql:185`). The screen lists every active shift (`assets/js/finance/finance-asset-choice.js:61,69`).
- Approval posts on that shift (`:242`) through `clinic_finance.post`, which calls `check_shift(p_shift,false)`. That only requires the shift to be open, not owned (`20261017003349_clinic_cash_control.sql:42-43`).
- The cashier who holds the drawer never agrees, and their expected cash simply drops. Other cash paths require the caller's own shift (`check_shift` own in the doctor and supplier commands).
- Fix: require `check_shift(shift, true)` at request time (the requester's own shift), or route the cash through a drawer request.
- SQL:
  ```sql
  select c.id, c.cost, c.status, s.cashier_id = c.created_by own_shift from clinic_finance.asset_classifications c join clinic_finance.shifts s on s.id=c.shift_id where c.funding='cash';
  ```

### Blocks work

**D6. «صرف من الرصيد (من غير فواتير)» and «طلب صرف مستحقات» always fail: the form never sends tax_pct or withholding_pct.** Severity: blocks work (dead end).
- Buttons: `assets/js/finance/finance-doctor-accounts.js:110,182` and `assets/js/contracts/doctor-contracts-v2.js:219`, both `open-disbursement doctor_payment`.
- These open the generic modal in `assets/js/finance/finance-treasury.js:16`. It sends `{gross, withheld}` only.
- The server requires both percentages: `supabase/migrations/20261108260000_doctor_payout_phase2.sql:131` («حدد نسبة الضريبة ونسبة الاستقطاع»).
- The add-on that adds those fields (`assets/js/finance/finance-doctor-payout.js:70`) only runs on action `doctor-payout`. That action is intercepted earlier by `assets/js/finance/finance-cash.js:189` (`openSection('requests','doctor_payment')`), so the add-on never runs.
- Fix: in `finance-treasury.js` sync(), add tax % and withholding % for doctor_payment (or call `SSMPDFinancePayout.part`) and send both. Otherwise hide the button.
- SQL: none needed. The refusal is deterministic.

**D7. Supplier debts that have no invoice line cannot be paid at all.** Severity: blocks work.
- Direct `supplier_payment` is refused (`20261216420000:83-85` anchor). «طلب سداد مورد» lists only receipts and payable `supplier_opening` actions (`20261217020000_supplier_pay_opening.sql:119-127`).
- These sources raise `supplier_balance` but never create such a line:
  - urgent pharmacy purchases on «صيدليات خارجية» (`20261202130000_pharmacy_purchase.sql:256`, `20261214230000_spend_approval_over_1000.sql:200`; movement type `pharmacy_purchase`, no `supplier_receipts` row)
  - «آجل على المورد» assets and expenses (`20261217010000:238`)
  - supplier lines in the clinic-wide opening batch (`20261017013144_clinic_opening_reports.sql:54`). `20261216830000:89-92` refuses a second opening for these suppliers, so they can never get a payable line.
- Fix: add these events to the pay context as payable lines (event_id allocation), as `link_old` already does for negative events.
- SQL:
  ```sql
  select s.name, count(*), sum(e.amount)
  from clinic_finance.supplier_events e join public.inventory_suppliers s on s.id=e.supplier_id
  where e.amount>0 and e.description not like 'شيك مرتد%'
    and not exists (select 1 from clinic_finance.supplier_receipts r join public.inventory_movements m on m.reference_type='purchase' and m.reference_id=r.order_id and m.movement_type='receipt' and m.created_at=r.created_at where m.id=e.movement_id)
  group by 1;
  ```

**D8. «اعتمد المرتجع» is shown to reviewers who lack store-manage permission, and the server refuses them.** Severity: blocks work (dead end).
- JS: `assets/js/finance/finance-supplier-return.js:104` uses `canAct = r.can_review && !b.mine`.
- Server, on approve: `20261017011033_clinic_supplier_finance.sql:63` («المراجعة تحتاج صلاحية إدارة المخزن»).
- The `pending` RPC returns no per-batch store permission (`20261216430000:150-160`). A financial manager without store `manage` can only reject.
- Fix: return `can_approve` per batch (`inventory_location_can(loc,'manage')`) and hide the button when it is false.

**D9. Desk payout gets stuck on a pending request.** Severity: blocks work.
- What gets stuck:
  - An approver who made the request sees approve and reject.
  - Both are refused for the requester.
  - The requester has no cancel action.
  - While anything is pending, no new request is allowed for that doctor and branch.
- Evidence: `assets/js/reception/reception-doctor-payout.js:383-399` renders approve/reject for every item. `desk_payout_json` carries only the requester's name, so the screen cannot tell.
- The server refuses the requester before either branch (`20261117230000:188`). The one-pending rule is at `:161`, branch-patched in `20261210140000`.
- The action list has no cancel: board / detail / request / approve / reject / pending_list / handover / receipt (`20261117230000:130-235`).
- Fix: add `created_by` to the JSON and hide the buttons for own requests. Add a `cancel` action for the requester while pending.
- SQL:
  ```sql
  select q.id, q.created_at, a.name requester, a.can_approve_doctor_payouts from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id=q.id join public.admins a on a.id=q.created_by where q.status='pending' order by q.created_at;
  ```

**D10. "Cash available" for a doctor payout is two different numbers, and the desk approval can fail with no float fallback.** Severity: blocks work and confusing.
- Desk approval branches on `shift_cash(shift)` (book of that shift only) (`20261206350000_reception_drawer_float.sql:180-186`).
- `clinic_finance.post` then enforces `cash_limit` = least(book, register's physical count) (`20261017015715…:29`, `20261208920000`).
- If shift_cash ≥ amount but cash_limit < amount, approval fails with «الكاش المتاح لا يكفي». The float is never tried, and `pay_source` still says 'shift'.
- The accounting partial-payout form shows `payout_cash` = cash_limit − pending (`20261205200000:41-48`). That is a different figure from the desk's.
- Fix: use `cash_limit` in the desk branch and in `pay_source`.

**D11. The desk can show «اطلب صرف X» for money the server will refuse.** Severity: blocks work (PLAUSIBLE frequency).
- The finance-invoice part of `desk_payable` is not capped by the balance. Only reception lines are capped (`20261210140000:201-220`).
- The request is then refused with «المبلغ أكبر من رصيد الطبيب المتاح؛ كلّم المحاسب» (`20261117230000`, payable-now check).
- When it happens: the balance falls below the sum of unlinked, fully paid finance invoices. Examples are an older payout made by amount with no invoice links, or the overpaid-then-voided cases described in `20261207750000`.
- Fix: apply the same `cap` to `fin`, or show «مستحق للصرف الآن» = least(sum, payable_now).
- SQL:
  ```sql
  select q.id, q.doctor_key, q.gross, q.status from clinic_finance.doctor_payouts q where q.status in ('pending','approved') and not exists (select 1 from clinic_finance.doctor_payout_invoices k where k.payout_id=q.id) and not exists (select 1 from clinic_finance.desk_payout_rx k where k.payout_id=q.id);
  ```

**D12. An employee debt for a person in offboarding cannot be approved.** Severity: blocks work (edge case).
- Approval calls `employee_debt_materialize`, which inserts a `business_requests` 'advance' (`20261126210000:143-149`).
- The trigger `offboarding_guard_payout` refuses 'advance' inserts for anyone in settlement (`20261109160000_hr_offboarding.sql:120-135`).
- The debt stays pending with a misleading message and is not carried into the settlement lines.
- Fix: let the 'employee_debt' source bypass the guard and add the debt to the settlement «عليه» lines.

### Confusing

**D13. The desk doctor payout leaves the books at approval, but the cash is handed over later with no shift check.** Severity: confusing (it can create false over/short counts).
- Posting happens at approve, 2120 → 1111 on the requester's shift (`20261117230000:209` as float-patched).
- `handover` only sets `handed_at` and checks neither the shift nor its owner (`:219-230`). An «approved, not handed» payout never expires.
- If the requester's shift closes before handover, that drawer shows a surplus and the next drawer pays the cash out.
- Fix: post at handover (book the cash-out on the shift actually paying), or block shift close while an approved desk payout is not handed.
- SQL:
  ```sql
  select q.id, q.reviewed_at, s.status shift_status, s.closed_at from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id=q.id left join clinic_finance.shifts s on s.id=q.shift_id where q.status='approved' and d.handed_at is null;
  ```

**D14. Who may approve doctor money depends on which screen started it.** Severity: confusing.
- Desk payouts: FM, GM, super admin or the grant (`desk_approver`, `20261117230000:63-66`).
- Accounting payouts: FM only, with GM / super admin only as a fallback when no FM exists (`20261108260000` `payout_review_mode`).
- Both kinds appear in one review inbox (`assets/js/today/today-review-inbox.js:150-151`). A GM can approve a 5,000 desk payout but not a 500 accounting payout for the same doctor.
- Fix: one approver rule for `doctor_payouts`, or say in the inbox why an item is not the user's.

**D15. An approved desk payout was reduced by a live fix that is not in any migration.** Severity: confusing (PLAUSIBLE).
- `assets/js/finance/finance-day-movements.js:53-56` rewrites the movement amount for finance source `doctor_payment_reduce` (300 → 200, 2026-12-05).
- No migration, script or doc defines that source. Only `tests/day-tile-payout-reduce-dom.cjs` mentions it.
- Fix: move the reduction into a versioned RPC with maker-checker, or document it in `docs/finance-reconciliation.md`.
- SQL:
  ```sql
  select e.id, e.source, e.source_id, e.created_at, l.account, l.debit, l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='doctor_payment_reduce';
  ```

---

## 3. Where cash leaves (summary)

| Flow | Register debited | When |
|---|---|---|
| Desk doctor payout | Requester's own finance shift (1111); if that shift's book is short, the drawer float (no shift, default branch only) | At **approval**, not at handover (D13) |
| Accounting doctor payout | Creator's own open cash shift, or bank 1112 (instapay also posts to 1112) | At review |
| Supplier payment | Requester's cash shift, 1112, or 2113 (cheque, cleared later to 1112) | At review |
| Asset / expense «من الخزينة» | **Any** open shift chosen in the form (D5) | At review |
| Payroll | 2131 accrual only; the salary_payment request pays it later | At review |
| Employee debt 'convert' | Reverses 1111 on the original payment's shift (open or ended) | At approval |
| Cash case `shortage_employee` | Credits the drawer, debits 1142 with no subledger (D2) | At review |
