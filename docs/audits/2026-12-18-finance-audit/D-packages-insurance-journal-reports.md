# Audit D — packages/installments, insurance & entity claims, journal core, reports (READ-ONLY)

Repo: /home/user/ssmpd-swnw-social-media-prduction-dashboard (static audit, no DB access, no code changes).
"Latest definition" checked by filename order and by rename-wrap / pg_get_functiondef patch chains.
Insurance RPCs used by `assets/js/finance/insurance-billing.js` / `insurance-contracts.js` (`insurance_bill_visit`, `insurance_claims_workspace`, `insurance_command`, `insurance_open_shifts`) are NOT in supabase/migrations. They exist only in `supabase/live-capture/20261107_public_b.sql` (captured 2026-11-07). Findings on them are only as current as that capture.

---

## 1. State machines

### 1.1 Packages (clinic_reception.packages / entitlements / installments)
Seed: `20261017041727_reception_services_packages.sql` (service_operation). Patch chain: ortho terms `20261114170000`, plan amendments `20261114174500`, conditional cancel `20261116130000`, legacy `20261123110000` + `20261127290000`, waiver `20261215170000`, ortho installment plan `20261216570000`.

| Step | Who | State before → after | Reception journal (finance mirror via clinic_reception.account) |
|---|---|---|---|
| Contract (package sale; ortho = template with orthodontic=true) | reception 'manage' | – → packages.status `active`, entitlements per visit, installments (reminder rows, `unconditional=false`) | none |
| Deposit / package payment | cashier | funded += applied | `package_payment` Dr cash-acct / Cr 2151 |
| `installment_bill` (unconditional AR; second person + evidence) | other staff | installment.invoice_id set, funded += amount | `package_installment` Dr 1122 / Cr 2151 |
| Visit executed (order with entitlement_id) | reception | entitlement used/recognized += net; package funded += net−covered, recognized += net | `service` Dr 1122 / Cr 4110 (net = allocated value); `package_use` Dr 2151 / Cr 1122 (covered = min(funded−recognized, net)); uncovered part stays AR on the service invoice; `doctor_fee` 5111/2120 on (net − included cost − **ortho lab take** − platform/referral cut) |
| Ortho «خلص بدري» (`ortho_finish_early`) | 'manage' + doctor id + reason | merges remaining entitlements/installments into the next unused visit; packages.visits shrinks | none (recognized when that visit runs) |
| package_cancel (prorata or conditional) | request → other reviewer | `active` → `frozen`; ordered orders cancelled; booked appts cancelled | `cancel_installment` Dr 2151 / Cr 1122 (unpaid billed installments), `package_conditional_forfeit` Dr 2151 / Cr 4110, `package_cancel` Dr 2151 / Cr 2150 |
| Legacy prepaid package (approval FM/SA) | reception request → FM/SA | new package, funded = paid_before | Dr 3198 / Cr 2151 (paid_before); remaining → `installment` invoice Dr 1122 / Cr 2151 |
'frozen' is set only by package_cancel (grep: `packages set status='frozen'` ×2), so "frozen" means "cancelled".

### 1.2 Entity/insurance claims: three parallel AR books
A. **Reception claims** `clinic_reception.claims` (status ready→correction/submitted→settled), requests `claim_*` approved by another reviewer (`20261017043735_reception_contracts_controls.sql:34-65`). Posting: `payer_ar` Dr 1123 / Cr 1122, `payer_credit` Dr 1123 / Cr 2150, `claim_payment` Dr 1112 / Cr 1123, `claim_contractual` Dr 4191 / Cr 1123, `claim_loss` Dr 5230 / Cr 1193, `claim_allowance_release` 1193/5230. Mirror mapping (`20261017044739_reception_system_bridge.sql:17`): 1123→**1121**, 1193→1292, 4191→4153. Reported by `report_claims` → `report_ar_aging`, `report_claims_monthly`.
B. **Finance claims, old screen** (finance-controls «التأمين» tab): `clinic_finance_insurance_claim` Dr 1121 / Cr 1122; actions correction/resubmit/contractual/credit_loss/**payment** reviewed by `doctor_insurance_review_base` (`20261017004849_clinic_stock_insurance_controls.sql:118-132`), always using **1121**.
C. **Finance claims, entity billing** (`entity-claims.js`, `20261029003626_entity_service_claims.sql`): `entity_service_bill` = `clinic_finance_bill` (Dr 1122 / Cr 4110) + claim Dr `receivable_account_code` / Cr 1122 + linked patient collection; `entity_claim_collect` (also behind `clinic_finance_insurance_collect`) Dr 1111/1114/1115/1112 / Cr `receivable_account_code`; `entity_claim_adjust` (contractual Dr 4153 / Cr receivable code; credit_loss Dr 5230 / Cr 1292; release 1292/5230). Live-only `insurance_bill_visit` (live-capture) also creates B/C-type claims via `clinic_finance_insurance_claim_v2`.
Claim balance `clinic_finance.claim_due` = amount − approved (contractual+payment) actions − receipts. Status (`submitted`/`partially_collected`/`collected`) and `collected_amount` are updated ONLY by `entity_claim_collect`.

### 1.3 Platforms (masa is display-only)
Masa feeds (`20261120170000`, `20261120320000`, `20261215520000`) are copy/display only: no posting, verified by headers and no `post(` calls.
Platform custody (`20261207100000`, `20261207300000`): drawer close → `platform_share_out` Dr 1119 / Cr 1111. Custodian «استلمت» → `platform_share_in` Dr custody 1111 / Cr 1119. Period audit (approved by another person, `20261126180000_platform_audit.sql:236-262`) → `platform_audit` Dr 5233 / Cr 2112 (+extra 5233/2112, or deduction Dr 2112 / Cr 4122). Settlement → `month_end_settlement` Dr 2112 / Cr 1111/1112/1115. `platform_balances()` comes from the audit and settlement tables, not from the ledger.

### 1.4 Journal core
- `clinic_finance.post` (latest `20261017015715_clinic_register_directions_payments.sql:22-31`) always writes exactly 2 lines (Dr p_debit, Cr p_credit, same amount), so every post is balanced. Its guards: amount > 0 with at most 2 decimals; shift check and register direction for 1111; cash_limit; `lock_day()`.
- `lock_day` (`20261017003349:30`) blocks only when TODAY ≤ closed_through. Back-dated entries are handled by the business_date stamp trigger (`20261214240000_business_date.sql`): a locked day becomes today, or is refused in `refuse` mode.
- Reception events reach the ledger through `clinic_reception.event_post` (bridge `20261017044739:35-55`). It inserts `clinic_finance.entries` and lines directly (2 balanced lines, mapped codes) and does not go through `clinic_finance.post`.
- Other direct `insert into clinic_finance.lines`: treasury transfers 1119↔1111 (`20261018205000:146-148`), peer handover, legacy package, cash-case settlement, employee debt, refund settlement, manual batches (`20261017013144:51`, line by line, with the batch checked for td = tc).
- Callers of post, grouped by economic event (debit / credit):
  - collection: Dr method acct (1111/1112/1114/1115) / Cr 1122
  - invoice: 1122/4110
  - invoice_external: 1122/4110
  - insurance_claim: 1121 or receivable code / Cr 1122
  - insurance_collection: method acct / Cr receivable code
  - insurance_payment: 1112/1121
  - insurance_contractual: 4153 / Cr 1121 or receivable code
  - insurance_credit_loss: 5230/1292
  - insurance_allowance_release: 1292/5230
  - doctor_accrual: 5111/2120 (or reverse)
  - doctor_payment: 2120 / Cr 1111, 1112 or float acct
  - doctor_withholding: 2120/2141
  - supplier_payment: 2111 / Cr 1111, 1112 or 2113
  - supplier_refund: Dr 1111/1112 / Cr 2111
  - supplier cheque: 2113/1112 and 2113/2111
  - pharmacy_purchase: 1131 / Cr 1111, 2111 or 2135
  - shift_expense: expense acct / Cr 1111
  - float_spend: expense / Cr float acct
  - float_refill: float / Cr 1111
  - drawer_payout: 1142, 2111 or 5212 / Cr 1111
  - shift_instapay_deposit: 1116/1111
  - instapay_deposit_confirm: bank / Cr 1116
  - platform_share_out: 1119/1111
  - platform_share_in: 1111/1119
  - platform_audit and platform_audit_extra: 5233/2112
  - platform_audit_deduction: 2112/4122 (dest)
  - month_end_settlement: party acct or 2112 / Cr cash acct (or the reverse for collections)
  - partner_move: partner acct ↔ cash
  - cash_voucher: 1111 ↔ acct
  - payroll_gross: 5211/2131
  - payroll_*: 2131 / Cr 2142, 2143 or 1142
  - tax_assessment: 1143 or 5231 / Cr 5231 or 2144
  - depreciation: 5221/1291
  - legacy_asset: 1211/3199 and 3199/1291
  - pos_fee: 5218/1114
  - pos_net: 1112/1114
  - inventory_*: 1131, 5123, 5217, 5121, 2111
  - stock_revenue: 1122/4116
  - asset_classification
  - business_*
  - refund_custody_repay

---

## 2. Findings, most severe first

### money-wrong

**J1. A credit note can be approved on a service that was already voided («إلغاء خدمة اتدخلت بالغلط»), so the patient is credited twice and the doctor fee is reversed twice.**
- Evidence: the base credit-note approval counts only earlier credit notes. It does not count `service_void` and does not check `orders.status`: `supabase/migrations/20261017043735_reception_contracts_controls.sql:66-73` (`already := … kind='credit_note'`; bound `i.amount − claim.amount`). It posts `credit_note_ar` Dr 4192 / Cr 1122 for the part still due and `credit_note_credit` Dr 4192 / Cr 2150 for the rest, plus `doctor_credit_note` 2120/5111.
- `service_void` does the reverse correctly: at filing it counts both kinds (`20261115240000_reception_finance_corrections.sql:41-43`), and at approval it re-checks both and cancels the order (`:82-92`).
- The `request` action inserts without validation (`20261017043735:153-156`). The only credit_note insert triggers are `credit_note_refund_check` (`20261129230000_receipt_amount_fix.sql:128-142`) and the age gate.
- So both of these orders end with the full value credited twice (4192 twice, 2150 credit twice, 2120/5111 reversed twice, then a 1194 doctor debt via the receivable offset):
  - service_void approved → credit note filed from «إشعار دائن لخدمة» (reception-controls) → approved.
  - service_void pending + credit_note filed (`correction_impact` counts approved only, `20261206700000:218`) → approve the void first, then the credit note.
- Fix: in the credit_note review, set `already := sum(credit_note + service_void approved)` and refuse when `o.status <> 'completed'`. Also refuse filing a credit note while a void is pending.
- SQL:
  ```sql
  select count(*), sum(cn.amount) from clinic_reception.requests cn
  join clinic_reception.requests sv on sv.subject_id=cn.subject_id and sv.kind='service_void' and sv.status='approved'
  where cn.kind='credit_note' and cn.status='approved';
  ```

**J2. On the old finance «التأمين» tab, «تحصيل بنكي» and «تخفيض تعاقدي» post to hard-coded 1121, even for entity claims whose receivable is another account. They also leave `collected_amount` and `status` untouched.**
- Evidence: `assets/js/finance/finance-controls.js:2` (`kinds` includes `payment:'تحصيل بنكي'`) and the `insurance-action` modal (around line 97) lists every claim in `d.insurance_claims`.
- Review base `20261017004849_clinic_stock_insurance_controls.sql:125,127` posts `('4153','1121')` and `('1112','1121')`. The entity paths use `coalesce(c.receivable_account_code,'1121')` (`20261029003626_entity_service_claims.sql:166,204,233`).
- Only `entity_claim_collect` updates `collected_amount` and `status` (`:206`).
- Result: the per-entity receivable keeps a balance that 1121 has already absorbed (one account too high, the other too low), and the claim status stays «submitted».
- Fix: in `doctor_insurance_review_base`, use `coalesce(c.receivable_account_code,'1121')` and update `collected_amount`/`status`. Better, route kind `payment` to `entity_claim_collect`.
- SQL:
  ```sql
  select count(*), sum(a.amount) from clinic_finance.insurance_actions a
  join clinic_finance.insurance_claims c on c.id=a.claim_id
  where a.status='approved' and a.kind in ('payment','contractual')
    and coalesce(c.receivable_account_code,'1121')<>'1121'
    and coalesce(a.payload->>'_entity_claims_v1','')<>'true';
  ```

**J3. «الإيراد المؤجل» (deferred revenue report) includes cancelled packages and reports unused contract value rather than the 2151 liability.**
- Evidence: `20261119210000_reports_center_wave2.sql:203-225`:
  - filter `k.status in ('active','frozen')`
  - `remaining_value = Σ(allocated_value − recognized)`
- `frozen` is set only by package_cancel. That cancel empties 2151 to 2150 or 4110 (`20261116130000_reception_conditional_package_cancel.sql:136-142`), but the entitlements keep their unused value.
- Unbilled installments (contract value not yet funded) are also counted as "deferred".
- Result: the report total exceeds ledger 2151.
- Fix: exclude `frozen`, and show `funded − recognized` (= 2151) next to "unused contract value".
- SQL:
  ```sql
  select k.status, count(*), sum(e.allocated_value-e.recognized)
  from clinic_reception.packages k join clinic_reception.entitlements e on e.package_id=k.id
  group by 1;
  ```
  Compare with the ledger 2151 balance.

**J4. Revenue in «بيان الحالات» (all 10 reports) and in revenue-by-doctor / daily flash / branch revenue differs from the P&L. These reports are built on `report_orders`, which ignores credit notes, entity contractual cuts, extras, and price changes after the order was created.**
- Evidence: `report_orders` (`20261119200000_reports_center_wave1.sql:169-187`, later patched only for test patients and work day) sets `net = o.price*o.quantity*(1−o.discount/100)` for every `completed` order.
- Credit notes do not change the order (`20261017043735:66-73`, the comment says so explicitly), so their 4192 never reaches these reports. `service_void` does cancel the order, so voids are dropped.
- Extras (`extra_material` 4116) are excluded. Claim contractual (4191→4153) is not deducted.
- Package and ortho lines: the ledger posts entitlement value at execution (`20261017041727:224-228`), while the report uses the stored `o.price`. After `ortho_finish_early` merges the remaining visits into a visit whose order already exists (orders are created at check-in, `:339-342`; finish-early only checks visits **after** the target, `20261216570000:189-193`), the report shows the old one-visit price and the ledger shows the merged value.
- The new reports inherit all of this (`report_case_lines` → `report_orders`, `20261217100000_case_statement_phase1.sql:43-60`; phase 2 `:27-35`).
- `orders.net_revenue` (= net + extra, set at execution, `20261017041727:247`) already holds the executed value.
- Fix: base `report_orders` on `o.net_revenue` (or on the invoice), subtract approved credit_note amounts per invoice, and label extras separately.
- SQL:
  ```sql
  select sum(o.net_revenue) - sum(round(o.price*o.quantity*(1-o.discount/100),2))
  from clinic_reception.orders o where o.status='completed' and o.completed_at >= date '2026-12-01';

  select sum(r.amount) from clinic_reception.requests r
  join clinic_reception.invoices i on i.id=r.subject_id
  join clinic_reception.orders o on o.id=i.order_id
  where r.kind='credit_note' and r.status='approved' and o.status='completed';
  ```

**J5. Entity receivables for one entity are split between accounts and screens. Reception claims always go to 1121, ignoring `contracting_entities.receivable_account_code`, and AR aging counts reception claims only.**
- Evidence: the mirror maps 1123→1121 unconditionally (`20261017044739_reception_system_bridge.sql:17`). Finance claims use the entity's own code (`insurance_command 'entity_account'`, live-capture `20261107_public_b.sql:~625`; `20261029003626:128,166`).
- `report_claims` reads only `clinic_reception.claims` (`20261119220000_reports_center_wave3.sql:24-36`), so `report_ar_aging` and `report_claims_monthly` omit `clinic_finance.insurance_claims`.
- `entity_claims_workspace` (`20261029003626:309-324`) shows only finance claims.
- Result: no single screen equals the entity's ledger balance, and the same economic event lands in different accounts depending on which screen billed it.
- Fix: in the bridge, map 1123 to the claim entity's `receivable_account_code`. Union both claim books in `report_claims`.
- SQL:
  ```sql
  select ce.name, ce.receivable_account_code, count(c.id), sum(c.amount-c.paid-c.contractual)
  from clinic_reception.claims c
  join clinic_reception.entities e on e.id=c.entity_id
  join public.contracting_entities ce on ce.id=e.contracting_entity_id
  where coalesce(ce.receivable_account_code,'1121')<>'1121'
  group by 1,2;
  ```

### blocks work

**J6. «تسجيل تحصيل» on the insurance contracts screen offers more than is actually due, and the server refuses it (dead end).**
- Evidence: `insurance_claims_workspace` (live-capture `20261107_public_b.sql:608-614`) sets `remaining = c.amount − c.collected_amount`. `insurance-contracts.js:103-113` shows the button when remaining > 0 and pre-fills that amount (also as `max`).
- The server `entity_claim_collect` refuses `p_amount > claim_due` (`20261029003626:198`), and claim_due also subtracts approved contractual and payment actions.
- After any approved «تخفيض تعاقدي» or old «تحصيل بنكي», the screen shows a residual and the default click fails with «التحصيل يتجاوز المتبقي». A fully reduced claim keeps a button forever.
- `c.status` is also shown raw in English (`esc(c.status)`).
- Fix: use `clinic_finance.claim_due(c.id)` for remaining, hide the button at 0, and translate the status.
- SQL:
  ```sql
  select count(*) from clinic_finance.insurance_claims c
  where c.amount - c.collected_amount <> clinic_finance.claim_due(c.id);
  ```

**J7. Voiding a package-covered service («إلغاء خدمة اتدخلت بالغلط») loses the session: the entitlement stays used, and the prepaid value becomes refundable patient credit.**
- Evidence: the `correction_request_check` service_void branch (`20261115240000:34-45`) has no `entitlement_id` guard. In contrast, swap (`20261214140000_service_swap.sql:139`) and qty change (`20261215550000_correction_qty_change.sql:75`) refuse package lines.
- Approval (`20261115240000:85-92`): the package-covered part goes Dr 4192 / Cr 2150. The order is cancelled, but `entitlements.used/recognized` and `packages.funded/recognized` are not restored.
- Result: the patient must pay again for the visit, or ask for a cash refund at the package price.
- Fix: refuse service_void on `o.entitlement_id is not null` (message: «اتعامل من الباقة»), or restore the entitlement and post Dr 4192 / Cr 2151 instead of 2150.
- SQL:
  ```sql
  select count(*), sum(r.amount) from clinic_reception.requests r
  join clinic_reception.invoices i on i.id=r.subject_id
  join clinic_reception.orders o on o.id=i.order_id
  where r.kind='service_void' and r.status='approved' and o.entitlement_id is not null;
  ```

### confusing (balances fine, numbers or state misleading)

**J8. «التقويم خلص بدري» can drop installment amounts from the plan schedule.**
- Evidence: `ortho_finish_early` (`20261216570000_ortho_installment_plan.sql:198-203`):
  - `merged_inst` sums only installments with `invoice_id is null`;
  - it deletes later unbilled installments;
  - it updates the target installment only `where … invoice_id is null`.
- If the target visit's installment was already billed (`installment_bill`), the later amounts are deleted and added nowhere, so Σ installments < contract price. The ledger is unaffected, because AR arises at execution.
- Billed later installments are kept with `plan_visit_no > visits`.
- Fix: add `merged_inst` to the first unbilled installment at or after the target (or insert one), and refuse when a later installment is billed.
- SQL:
  ```sql
  select b.id, b.contract_price, sum(i.amount)
  from clinic_reception.packages b join clinic_reception.installments i on i.package_id=b.id
  where b.payment_schedule is not null
  group by 1,2 having sum(i.amount)<>b.contract_price;
  ```

**J9. «تفصيل الحساب» (account breakdown) splits never add up to the total on its own screen.**
- Evidence: `20261125030000_control_accounts_breakdown.sql`:
  - 1115 (`:93-105`): total = ledger net of all 1115 lines (refunds, transfers, finance-side wallet receipts, settlements). Split = gross reception wallet receipts only.
  - 2120 (`:106-115`): total = 2120 lines only. Split = `doctor_balance`, which also nets 1194 (`20261017051044:131`).
  - 5111 (`:116-126`): total filtered by `e.business_date`. Split filtered by `j.created_at` and reception journal only, so it misses finance-side `doctor_accrual` 5111 and the back-dated work-day rows (business_date was introduced 2026-12-14 and this function was not updated).
- Fix: build the split from the same ledger lines (with dimensions) and the same date column, and show the difference row explicitly.

**J10. The manual journal (ledger editor) guard does not protect several sub-ledger control accounts, so manual entries can silently diverge from screens that compute balances from operational tables.**
- Evidence: the base list (`20261017013144_clinic_opening_reports.sql`, around line 33) and `check_chart_lines` (`20261017212113_clinic_ledger_chart_actions.sql:33`) block 1122, 1121, 1131, 1142, 1211, 1291, 1292, 2111, 2120, 2131, 2144, 1114 and 2150.
- They do NOT block:
  - 2151 (package balances come from the reception journal)
  - 2112 (`platform_balances()` is computed from audit and settlement tables, `20261126180000:119-131`)
  - 1119, 1194, 2135, 1116, 1115, 1112
- `check_chart_lines` also tests only the parents of a code, not the code itself.
- Fix: add 2151, 2112, 1119, 1194, 2135 and 1116 to both lists, and test `c` itself.
- SQL:
  ```sql
  select l.account, count(*), sum(l.debit-l.credit)
  from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id
  where e.source like 'manual\_%' and l.account in ('2151','2112','1119','1194','2135','1116')
  group by 1;
  ```

**J11. Account 1119 holds two unrelated kinds of money in transit, so its balance cannot be read as "platform money not yet received".**
- 1119 receives both treasury/shift transfers (`20261018205000_accountant_chart_treasury.sql:146-148`) and platform-share transit (`platform_share_out` / `platform_share_in`).
- A platform share that the custodian has not confirmed («استلمت») is indistinguishable from a transfer in transit.
- Fix: give platform transit its own account (for example 11191), or tag the lines and break them down on the screen.
- SQL:
  ```sql
  select e.source, sum(l.debit-l.credit)
  from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id
  where l.account='1119' group by 1;
  ```

**J12. Period close ignores pending reception money requests.**
- `public.clinic_finance_close_period` (`20261017003349:143-148` plus wraps in `20261017013522:80` and `20261017014147:32`) checks finance shifts/requests/advances/insurance_actions/etc. It does not check `clinic_reception.requests`, which includes credit notes, service voids, package_cancel, claim_* and refunds.
- When such a request is approved after the close, it posts on today's date (business_date `post_today`). The month is then "closed" while corrections for it are still pending. This is PLAUSIBLE as a reporting surprise, not a ledger error.
- Fix: add `clinic_reception.requests where status='pending' and created_at <= p_through` to the close check.
- SQL:
  ```sql
  select kind, count(*) from clinic_reception.requests
  where status='pending'
    and (created_at at time zone 'Africa/Cairo')::date <= (select max(closed_through) from clinic_finance.periods)
  group by 1;
  ```

### Checked and found OK (not findings)
- `clinic_finance.post` and the reception bridge always write balanced 2-line entries. Manual batches check td = tc.
- Package booking blocks two live appointments on the same package visit (`20261017041727:333`).
- Ortho lab-cost take locks the package row and is freed on void or credit (`ortho_lab_used`).
- Revenue for package and installment flows is recognized once, at execution; installments and deposits go to 2151.
- Entity-claim collection is protected against a duplicate reference and validated against claim_due.
- Masa feeds never post.
- `report_case_lines` joins (invoice.order_id unique, claim.invoice_id unique) do not duplicate rows.
