# B — Treasury slice audit (intermediate treasury, main count, drawer payouts/expenses, cash cases, today cards)
Read-only. Repo HEAD = main (4fb5d00 / 545e9c5). Live bodies taken from `tests/fixtures/*-live.sql` where they exist (post(), treasury_command_before_platform,
open_drawers, month_end, count_check, overview); otherwise the latest migration by filename. Branch `origin/claude/shift-opening-zero` (#1553) read for interactions.

## Part 1 — State machines

Shared primitives:
* `clinic_finance.post()` (live: tests/fixtures/finance-branch-scope-h3-functions-live.sql:108-122): every `p_credit='1111'` line → `register_direction(shift,'pay')` unless an
  exemption fn is true (drawer_payout_ok, instapay_deposit_ok, float_refill_ok, intermediate_pay_ok, platform_custody_pay_ok, shift_expense, desk payout), then
  **`p_amount > cash_limit(shift)` refuses**. `cash_line_guard` (20261018205000:80-84) rewrites 1111 → register.account_code and refuses non-main credits unless exempted.
* `cash_limit(shift)` = greatest(0, least(book, physical)) at REGISTER level (20261017004849:14-16, patched 20261208920000): book = all 1111-ish lines of every shift of
  the register; physical = last CLOSED shift's count + later lines of shifts with closed_at null.
* `shift_cash(shift)` = shifts.opening_book (snapshot of the whole register book at open, 20261017003349:53) + this shift's own cash lines (20261017003349:40).
* `treasury_balance(register)` = all cash lines of the register (20261018205000:44). `case_settle_book(register)` = cash lines of NON-open shifts only (20261125050000).
* Direct line inserts that SKIP post()/cash_limit: peer handover accept (20261118160000:150-153), main transfer approve (20261018205000:144-147), cash-case settlement
  (20261124190000:107-109).

### S1 Intermediate treasury («خزينة مريم», register 0102010201, receive-only collection register + intermediate_registers row)
| state | who | action | server effect |
|---|---|---|---|
| no open shift | cashier (Mariam) | «افتح ورديتك» → shifts tab → clinic_finance_open_shift | new shift, opening_book = register book snapshot (→ 0 after #1553 trigger: register kind is 'collection', not platform custody) |
| open shift | any colleague (collection drawer) | peer handover request (mid-shift amt ≤ cash_limit−reserved; end-of-shift = COUNT, incl. 0 to intermediate only, 20261213920000) | pending peer_handovers |
| pending handover | Mariam (receiver only) | «استلمت» (counted must = amount) / reject | Dr Mariam cash / Cr 1119; Dr 1119 / Cr sender (sender: no cash check when end_of_shift, :148) |
| open shift | Mariam | file payout request: doctor payout / general_expense any category / supplier / month_end settle_request (shift_id = hers) / shift_expense (all pending at threshold 0 for accountants, 20261214230000) | register_direction('pay') skipped for intermediate_own_shift (20261206640000) ; alert notif if > alert_amount |
| pending payout | FM / GM / super (not Mariam, not requester) — `intermediate_any_pay_ok` | approve in each path's own review | post(): Cr register cash on Mariam's shift, capped by cash_limit |
| open shift | Mariam | «ورّد للبنك» (instapay / bank_cash) | posted at once Dr 1116 / Cr cash; «اتأكد» only FM/GM/super; «ما وصلش» = nothing posted |
| open shift | Mariam | «سلّم للرئيسية» → treasury_command transfer_request (partial) or end_shift (full count) | pending treasury_transfers; main custodian approves (transfer_in on HIS open main shift) |
| weekly | pg_cron Tue/Wed 07:17 UTC | intermediate_remind | staff_notifications + WhatsApp outbox |

### S2 Main treasury count / custody
main custodian with open main shift → `clinic_finance_main_count` = close_shift(counted) + open_shift (snapshot) ; cash_case when counted ≠ shift_cash. Custody «استلام عهدة»
(GM/FM/super, not current holder) = same close + open in taker's name. Both gated by `has_pending_shift` (requests, advance_uses, doctor_payouts, supplier_actions,
business_requests — 20261017013522:74) — NOT cash_vouchers, NOT month_end_settlements.

### S3 Drawer payout requests («طلب صرف من الدرج», 20261126100000 + pay-less 20261127140000)
pending → (advance/incentive) first_ok by GM/super → approved by FM (≠ first_by) ; (supplier) approved by accountant/FM while supplier balance covers ;
approved → requester only presses «اتصرف» on HIS current open non-ended shift: cash_limit check, post('drawer_payout', Cr drawer) ; cancel = requester only (pending/first_ok/approved).

### S4 Shift expenses («مصروفات الوردية»)
spend (own open shift, item list, receipt, amt ≤ max, ≤ allowance-left, ≤ **shift_cash**) → if amt ≤ spend_threshold_for(shift) posted at once (Dr item / Cr cash, source
shift_expense) + post_review 'pending' → finance review ok/rejected (no reversal) ; above threshold → pending request → clinic_finance_spend_approval (review right,
not requester/cashier) posts. Intermediate: no max/allowance (20261213930000).

### S5 Cash cases («فروق الخزينة»)
created on end-of-shift handover acceptance/approval when end_counted ≠ end_expected (expected = shift_cash) ; BEFORE INSERT trigger replaces amount with
shift_own_difference for 'collection' registers (assumes the shift started empty; 0 → no case) ; recorded → reviewed → responsibility → decided (case-step, review) ;
decided → settle request (finance create, not the shift cashier) → settle review (different person) posts directly on the case shift:
surplus Dr cash/Cr 4119, shortage Dr 5227 or Dr 1142 (employee)/Cr cash, amount capped by case_settle_book (closed shifts only).

### S6 Cash vouchers (سند قبض/صرف) — main register only
create (finance create, own open main shift) → pending → review (other person, review right) → check_shift(r.shift_id) must still be OPEN → post (cash_limit).

### S7 Today / overview cards
finance-today.js «اعتمادات مستنياك» = overview needs 'requests' = pending requests + doctor_payouts + salary_payment + supplier_payment ; «فروق الخزينة» = cash_cases
status <> 'decided' ; «استلم كاش» = pending treasury_transfers. Review inbox (clinic_review_inbox) covers requests, doctor_payouts, supplier_actions, treasury_transfers,
instapay_deposits, drawer_requests, pending spends — NOT month_end_settlements, NOT cash_vouchers, NOT cash-case settlements.

## Part 2 — Findings (sorted by severity)

### T1 — money-wrong — An ended shift's handed-over cash is still spendable by the register's NEXT shift → register book goes negative (root of the intermediate −645 → −2,580)
Evidence:
* end-of-shift handover only stamps `ended_at` (peer 20261118160000:120; main end_shift live tests/fixtures/branch-main-treasury-functions-live.sql:~67); the money is posted
  only at «استلمت» / main approval, and that posting has NO cash check for ended shifts (peer accept :148 `if not h.end_of_shift and …`; main 20261019001000:20
  `(s.ended_at is not null and t.amount<>s.end_counted)`).
* a new shift on the same register can open while the old one is ended-but-unposted (unique index `fin_register_collection_open … where status='open' and ended_at is null`,
  20261123100000:176; message trigger excludes ended shifts).
* `cash_limit(new shift)` is register-level and still contains the handed cash: book = all lines, physical = lines of shifts with `closed_at is null` (old shift is not closed
  until approval) (20261017004849:15, 20261208920000).
* so on the new shift: intermediate payout approvals (post → cash_limit), drawer payout «اتصرف» (20261126100000:205), partial transfer_request (20261018205000:132 —
  `reserved` counts only THIS shift's pending transfers), peer mid-shift handover, instapay deposit all pass against money that is already physically at the main/colleague.
  When the old handover is approved it credits the full count → book = −(amount spent in between).
* Intermediate status shows the same inflated figure: «في الخزينة دلوقتي» = cash_limit(sh) (20261206620000:365).
The #1553 branch (opening_book := 0) does NOT fix this — it changes shift_cash/expected only; every pay path above uses cash_limit.
Fix: in cash_limit (and peer/transfer `available`) subtract the register's pending end-of-shift handovers (`peer_handovers` pending end_of_shift + `treasury_transfers`
pending from ended shifts), or forbid opening a new shift on a register while an ended shift's handover is pending.
SQL (read-only):
```sql
select r.name register, b.id new_shift, a.id ended_shift, e.source, sum(l.credit) cash_out, min(e.created_at) first_at
from clinic_finance.entries e
join clinic_finance.lines l on l.entry_id=e.id and clinic_finance.is_cash_account(l.account) and l.credit>0
join clinic_finance.shifts b on b.id=e.shift_id and not b.is_main
join clinic_finance.registers r on r.id=b.register_id
join clinic_finance.shifts a on a.register_id=b.register_id and a.id<>b.id and not a.is_main
 and a.ended_at < e.created_at and (a.closed_at is null or a.closed_at > e.created_at)
group by 1,2,3,4 order by 5 desc;
select r.name, r.treasury_kind, clinic_finance.treasury_balance(r.id) book from clinic_finance.registers r where clinic_finance.treasury_balance(r.id) < 0;
```

### T2 — money-wrong — «تحميل على الموظف» cash-case settlement debits 1142 with no employee sub-ledger row: never recovered, invisible in the employee's balance
Evidence: settlement review inserts `Dr 1142 / Cr cash` lines directly (20261124190000:102-109) and only stores responsible_id on the case. `employee_advance(subject)` is
computed from `business_requests` kind 'advance' + opening_details (20261017013144:8) — the employee-debt module and drawer advances create such a row
(20261126210000 header; 20261126100000:208-211), the cash case does not. `responsible_id` is referenced in no later migration.
Result: GL 1142 ≠ Σ employee_advance; payroll recovery (Dr 2131/Cr 1142) never picks it up; «على حساب الموظف» card does not show it.
Fix: on approve of shortage_employee also insert an approved business_requests 'advance' (source 'cash_case', subject of responsible_id) — recovery still only by a payroll decision.
SQL: `select sum(l.debit-l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='cash_case_settlement' and l.account='1142';`

### T3 — money-wrong (PLAUSIBLE) — cash-case amount rule assumes an empty-start drawer; the intermediate register is a 'collection' register but can carry cash
Evidence: `shift_own_difference` = end_counted − this shift's own lines, for every `treasury_kind='collection'` non-main shift (20261206300000:28-36); the BEFORE INSERT
trigger silently rewrites (or DROPS when 0) the case. The intermediate register was kept as a collection register (20261206620000:3, row inserted `treasury_kind <> 'main'`).
The #1553 trigger also zeroes its opening (only platform custody excluded). Whenever Mariam's shift starts with real money (shortage residue, or any future «keep cash,
close shift» path) the case amount = real diff ± carry (phantom surplus/shortage), and settlement (cap = closed-shift book) can then post income/expense that never existed.
Fix: exclude `intermediate_registers` from shift_own_difference and from shift_opening_zero (treat like platform custody), or force the intermediate to end shifts only with a full handover.
SQL: `select s.opened_at, s.opening_book, s.end_expected, s.end_counted, c.difference, c.original_difference from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id=s.register_id left join clinic_finance.cash_cases c on c.shift_id=s.id order by s.opened_at;`
and `select treasury_kind, operation_mode from clinic_finance.registers where account_code='0102010201';`

### T4 — blocks work — a pending platform cash settlement on the intermediate shift does not block ending the shift, then can only be rejected, with a wrong message
Evidence: `has_pending_shift` ignores month_end_settlements (20261017013522:74) → end_shift / peer end handover allowed (live :59, 20261118160000:116). settle_review then needs
`status='open' and ended_at is null` and says «وردية الخزينة الرئيسية اتقفلت — اعمل طلب جديد» (live tests/fixtures/branch-main-treasury-functions-live.sql:385) — it is the
intermediate shift, not the main. Same for a main-shift settlement across a main count/custody swap.
Fix: add month_end_settlements (and cash_vouchers, T5) to has_pending_shift; word the error by register.
SQL: `select st.id, st.amount, st.party, s.status, s.ended_at from clinic_finance.month_end_settlements st join clinic_finance.shifts s on s.id=st.shift_id where st.status='pending' and st.method='cash' and (s.status<>'open' or s.ended_at is not null);`

### T5 — blocks work — pending cash vouchers (سند صرف/قبض) are orphaned by every main count / custody change
Evidence: voucher review re-checks `check_shift(r.shift_id,false)` = shift must still be open (20261020205554:78) → after `clinic_finance_main_count` / main custody close the
shift (live :955-985, :1080-1100, both gated only by has_pending_shift which ignores cash_vouchers) approval fails with «اختر وردية مفتوحة تخصك» (says "yours" to a reviewer).
Vouchers are also absent from the review inbox and the overview 'requests' count (live fixture a :421-428) → nobody is prompted. Only «رفض» works.
Fix: include pending vouchers in has_pending_shift (or post on the current open main shift at approval); add them to clinic_review_inbox.
SQL: `select v.id, v.kind, v.gross-v.withheld net, s.status from clinic_finance.cash_vouchers v join clinic_finance.shifts s on s.id=v.shift_id where v.status='pending';`

### T6 — blocks work — cash-case settlement approvals have no task anywhere
Evidence: overview «فروق الخزينة» counts `cash_cases where status <> 'decided'` (live fixture a :460) → decided cases waiting for a settlement request AND settlements waiting for
the 2nd person (settle_status='pending') count 0; clinic_review_inbox migrations never reference cash_cases. The checker must open the cases tab and search. (Interacts with
#1550 chip≠list: the client also relabels "nothing to settle" cases as closed while server status stays 'decided'.)
Fix: count `status<>'decided' or settle_status='pending' or (status='decided' and settle_status is null and case_settle_amount(id)>0)` and add settle_pending to the inbox.
SQL: `select status, settle_status, count(*), sum(abs(difference)) from clinic_finance.cash_cases group by 1,2 order by 1,2;`

### T7 — blocks work — «ما وصلش» bank/InstaPay deposit is a dead end
Evidence: not_received posts nothing; the money stays in 1116 «تحت التأكيد» as custody on the sender (20261205470000 header :12-14); no later migration handles
'not_received' (grep: only 20261205470000 & 20261206620000); no cash case, no employee debt, no inbox. For the intermediate it is also only in the week summary
(`deposits_not_received`, 20261206620000:273), which the screen does not show.
Fix: «ما وصلش» → open a cash case on the sender's shift (or an employee-debt request) so it follows the normal decision path.
SQL: `select d.status, count(*), sum(d.amount) from clinic_finance.instapay_deposits d group by 1;`

### T8 — blocks work — intermediate platform payouts are not in «للمراجعة النهاردة», though the intermediate screen sends approvers there
Evidence: finance-intermediate.js:56 «اعتماد صرف وتوريدات الخزينة دي من «للمراجعة النهاردة»»; the review-inbox migrations (20261122250000, 20261205470000, 20261209300000,
20261214230000 …) never include month_end_settlements; overview 'requests' excludes them (live a :421-426). Approval only from «حسابات آخر الشهر» (month-end-accounts.js:133).
The intermediate alert only fires above alert_amount (10,000).
Fix: add pending month_end_settlements to clinic_review_inbox and the overview count.

### T9 — confusing — five different "how much cash is in this drawer" numbers
* intermediate tile «في الخزينة دلوقتي» = cash_limit (register-level, floored 0, includes in-flight handovers) — 20261206620000:365
* open-drawers card in «الخزائن والورديات» = shift_cash (opening snapshot + own lines; can be negative: this is where −2,580 showed) — live :1162
* peer handover «available» = cash_limit − this shift's pending, «cash» = shift_cash — 20261118160000:93-94
* shift-expense spend cap = shift_cash (20261120230000:103) but post() caps by cash_limit → two different refusal texts for the same spend
* cash case «رصيد الخزنة دلوقتي» = treasury_balance (all shifts) while the settle cap uses case_settle_book (closed shifts only) — 20261124190000:61 vs 20261125050000;
  the screen can show a balance and then say «الخزينة متظبطة … مفيش رصيد يتسوّى».
Fix: one server function `register_cash_view(shift)` returning {book, spendable, my_shift_expected} and use it everywhere with labels.

### T10 — confusing — Wednesday reminder / week «cash» doubles when an ended shift awaits receipt
Evidence: intermediate_week 'cash' = Σ cash_limit(s.id) over the register's shifts with `status='open'` (20261206620000:260) — ended-but-unposted shifts are still 'open', and
cash_limit is per REGISTER, so with old+new shift the figure is ×2 in the WhatsApp/dashboard reminder.
Fix: `cash_limit((latest open, ended_at is null shift))` once per register.

### T11 — confusing — intermediate request forms cap by cash but ignore other pending requests
Evidence: elecModal / platformModal `max = s.shift.cash` and client check `amt > s.shift.cash` (finance-intermediate.js:79-90); server request creation reserves nothing; post()
refuses at approval with «الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا». Several pending requests each ≤ cash pass filing and fail one by one at the approver.
Fix: show "متاح بعد الطلبات المعلقة" (cash − Σ pending on the shift) and validate it on filing.

### T12 — confusing (PLAUSIBLE stuck) — approved drawer payout requests never expire
Evidence: only the requester can pay or cancel (20261126100000:189-202); no expiry, no manager cancel. An approved advance/incentive/supplier request of a cashier who
leaves stays «approved» forever (and blocks nothing). Fix: manager cancel + auto-expire after N days.
SQL: `select kind, status, count(*), sum(amount), min(approved_at) from clinic_finance.drawer_requests where status in ('pending','first_ok','approved') group by 1,2;`

## Notes / interactions with known items
* #1553 (shift-opening-zero): fixes shift_cash/expected/blind-count phantom carry, but T1's money path uses cash_limit, so books can still go negative; and the trigger also
  covers the intermediate register (T3).
* #1551 (which «مريم»): the intermediate's receiving requires her OPEN, non-ended shift (peer accept `t.ended_at is not null` refusal) — T1's fix "no new shift while
  a handover is pending" would make that window longer; prefer the cash_limit reservation fix.
* #1550: T6 is the server-side count gap behind the same card.
* Checked and NOT a finding: accountants cannot approve intermediate payouts — `clinic_finance.allowed('review')` already requires FM/GM/super (20261017003349:24-26),
  so the «راجع» button never reaches an accountant.
