# A — Reception collection: money-flow audit (READ-ONLY)

Repo: /home/user/ssmpd-swnw-social-media-prduction-dashboard @ 121f283. Every finding below was verified by reading code; items marked PLAUSIBLE are inferred.
Migration paths are relative to `supabase/migrations/`; JS paths to `assets/js/reception/`.

## 0. Plumbing you need to read the rest

* `public.clinic_reception_command(ws, action, payload, token)` is a stack of more than 50 rename-and-wrap layers. For money, the relevant layers are:
  `collect_once` (20261127110000, duplicate same patient / amount / method within 2 min → hint `duplicate_collect`) → `shift_guard` (20261123100000, desk actions locked without an open shift) → `collect_multi` (20261122160000) → … → base `clinic_reception.payment_operation` (20261017041727:253, patched by text-replace in 20261017043735:29 and 20261017051044:249).
* Reception posts through `clinic_reception.post(...)` (bridge 20261017044739:31-52). In live mode it writes `clinic_reception.journal` **and** `clinic_finance.entries` on `shifts.finance_shift_id`. If the reception mirror shift is not `open` it raises `الوردية الفعلية غير مربوطة`.
* `clinic_reception.shifts` is a **mirror** of `clinic_finance.shifts`. `sync_native_links` (20261017130324:25) copies `status` and nothing else. A peer or main handover sets `clinic_finance.shifts.ended_at` but leaves `status='open'` (20261019001000:102, 20261118160000:120). The mirror therefore says `open` for a handed-over drawer. `clinic_finance.ended_shift_entry_guard` (20261019001000:58-60) then refuses **any** new entry on that shift, except treasury transfers and the employee-debt exemption.
* Account codes: 1111 cash (re-mapped to the register's own code by `cash_line_guard`), 1112 bank/instapay, 1114 POS, 1115 wallet, 1122 patient receivable, 2150 patient credit, 2151 unearned package, 2120 doctor payable, 1194 doctor receivable, 2135 staff custody.

## 1. State machines

### 1.1 «حصّل» — collect / collect_multi
| Step | Who | Server guard | Posting | Lands on |
|---|---|---|---|---|
| collect `{patient_id, amount, method, reference, shift_id?, invoice_id?, package_id?}` | `access(ws,'collect')`. JS gate `SSMPDOwed._t.canCollect` = reception / GM / super admin / controlled-finance with accounting create (reception-owed.js:36-38) | cash/pos: own `clinic_reception.shifts` row, `status='open'`, `cashier_id=me`, register not `pay` (20261017041727:262-264). Reference ≥ 2 characters and unique per method family (`check_money_reference`). Non-cash in live needs a proof uploaded by the same person within 12 h (20261119030000:89-96) | invoice: Dr method / Cr 1122 up to `due()`. Package: 1122 first, then 2151. Leftover → Dr method / Cr **2150** (`credit_amount`) | caller's own open shift (cash/pos); no shift for bank/instapay/wallet |
| collect_multi (2..10 invoices, payer + family) | same | every invoice unpaid, **no package invoice** (20261122160000:91), same family | one payment row; per invoice Dr method / Cr 1122; leftover → 2150 | caller's shift |
| credit_apply / AUTO credit at «تنفيذ» | trigger `invoices_auto_credit` (20261204090000:46-70) | uses `credit_free()` = −bal(2150) − pending **kind 'refund'** requests (20261204090000:38-43) | Dr 2150 / Cr 1122 | no shift |
| duplicate guard | — | same patient + amount + method ≤ 2 min → refuse unless `confirm_duplicate` | — | — |

### 1.2 Arrival / owed / «تحصيل الفرق»
* `clinic_reception_arrival 'due'` → `visit_to_collect(visit)` = Σ `order_patient_estimate` (ordered, not package, × (1−contract coverage)) + Σ invoice due − `credit_free` (20261205100000:32-48). The money goes in as a collect with no invoice → 2150, which is used up by itself at «تنفيذ».
* `pay_later` stores a mandatory reason only. Nothing is posted.
* After «إنهاء الزيارة» (`SSMPDOwed.afterClose`, reception-owed.js:104-113): `visit_due` = `visit_owed` = Σ greatest(due,0) over invoices (20261204090000:107-110). If it is above 0, the «تحصيل الفرق» window opens straight away (`diffCollect`). Otherwise the visit can go to «الباقي يتأجل» (`defer`: follow-up row only, no posting).

### 1.3 Pre-service cash holds «كاش قبل الخدمة» (20261214180000 + recheck 20261216110000)
`take` (collect grant, own open mirror shift, cash only, no posting) → **pending** (holder_id).
From pending:
* `return` (holder only, reason) → returned. No posting.
* `handover` (holder; the receiver's mirror shift must be open) → `handover_accept` (receiver) or `handover_reject` / `handover_cancel`.
* `convert` (visit `completed`, holder only, own open shift) → runs the **existing** `collect` / `collect_multi` as the holder for least(holds, `visit_owed`) → converted. Any excess becomes a new pending hold «رجّعه للمريض».

Safeguard: a BEFORE UPDATE trigger stops the holder's finance or reception shift from ending or closing while she holds pending holds (20261214180000:86-102). Holds are **not** in expected cash, `credit_free`, `visit_owed`, `visit_to_collect` or any JS «owed» figure. Only `execute_check` counts them.

### 1.4 «💰 استلمت فلوس» (PR #1543, reception-got-money.js)
* `open()`: if invoices are due → the normal visit «حصّل» on the presser's own shift. Else if `est − credit > 0` → «دفع مقدّم» (collect with no invoice → 2150). Nothing new on the server.
* `beforeHandover()` (from peer-handover.js:41): soft list of visits I opened that still owe money. The hard mode needs `data.open_services_block`, **which no server sets** (grep: only got-money.js).

### 1.5 Cross-shift collect (PR #1544, 20261217600000)
`request` (presser, collect grant, **cash only**, target shift opened < 48 h ago and not the presser's own, amount ≤ invoice dues + raw estimate, one open request per visit) → **pending** (bell notification to the target).

From pending:
* `deny` (target only, reason) → denied. The presser and the accounts get a bell notification.
* `confirm` (target only):
  * if the mirror `shift.status='open'` → runs `collect` / `collect_multi` AS the target on her shift → **confirmed**. Posting: Dr cash / Cr 1122 or 2150.
  * else → **confirmed_closed**. If `clinic_finance.cross_shift_collect_settle` exists, it is called; otherwise the accounts get a notification.
* `decide` (accounts = FM / accountant / GM / super admin, never the presser):
  * `approve` works only on confirmed_closed and only when the settle function exists → settled.
  * `refuse` (note) → refused. The presser is told «حصّلها من المريض».
* A pending request older than 24 h shows in the accounts queue, but the accounts can only refuse it.

### 1.6 Refund settlement «تسوية استرداد اتدفع خلاص» (20261207850000)
`file` (reception with book grant, or correction staff; case = service invoice; channel `shift` / `pocket` / `instapay` / `bank`; a `shift` drawer must be the payer's own mirror-open shift) → `requests(kind='credit_note')` + `refund_settlements` **pending**. **Nothing is posted.**

`request_review` (`clinic_finance.allowed('review')`, maker ≠ checker, > 30 days → owner only per 20261206700000:151-157):
* approved: credit note (Dr 4192 / Cr 1122 → 2150 …), then `refund_settlement_apply`:
  * drawer: Dr 2150 / Cr 1111 on the paying shift, which must still be open;
  * instapay / bank: Dr 2150 / Cr 1112;
  * pocket: Dr 2150 / Cr 2135 → custody `owed` → `repay` (finance, not the person owed) Dr 2135 / Cr main cash or 1112;
  * doctor debt: Dr 1194 / Cr 2120 for the part already paid out.
* rejected: settlement → rejected.

### 1.7 RCM approval refund (20261213100000)
`request_refund` (amount ≤ `credit_free`, one open refund per case) → requests `approval_refund` pending → FM approves → approved → `pay_refund` (a second person, the patient's saved bank account) Dr 2150 / Cr 1112 → paid. While it is pending or approved, **nothing reserves the patient's 2150 credit**.

### 1.8 Discounts
* Booking discount (≤ 30 %, or by kind) is applied at arrival.
* «خصم» on a line → `discount_requests` pending → approve / reject. Since 20261218100000, **any** change ordered→other auto-rejects it.
* Line relief: exceptional discount ≤ 50 % (GM / FM / super admin), > 50 % (super admin); doctor waiver needs the doctor's confirmation; no stacking. Approval rewrites `orders.discount` only while the line is still `ordered`.

## 2. Findings (sorted by severity)

| ID | Severity | Finding | Evidence | One-line fix |
|---|---|---|---|---|
| **R1** | money-wrong / blocks work | **Cross-shift collect has no inbox in production.** `SSMPDGotMoney.decorate()` is the only code that loads `clinic_reception_cross_shift 'list'` and renders the target cashier's «أيوه استلمتها / لأ» and the accounts' «سوّيها / ارفض». **Nothing calls it**: the only references to `SSMPDGotMoney` are peer-handover.js:41 (beforeHandover) and reception-look.js:39 (owes/paidLabel/badgeFor). Only the DOM test calls it by hand (tests/cross-shift-collect-dom.cjs:48). So a request filed with «الفلوس اتسلمت في وردية حد تاني» can never be confirmed. The cash sits unrecorded in the colleague's drawer (an overage at her count), the visit stays owed, and after 24 h the accounts cannot see the queue either. `badgeFor` also never shows «مستنية تأكيد» because `xs.list` stays null. | reception-got-money.js:194-230; grep `SSMPDGotMoney` in assets/js | Call `SSMPDGotMoney.decorate(c, section)` from the reception workspace / today-ops decorate hook (where `SSMPDOwed.decorate` is called), and make the bell item open the inbox. |
| **R2** | money-wrong / stuck | **«confirmed_closed» can never be settled.** `clinic_finance.cross_shift_collect_settle` exists nowhere in the repo; grep finds it only in the cross-shift migration and its tests. Approve therefore always raises «تسوية الحسابات لسه مش متركبة» (20261217600000:210-211). The JS still shows «سوّيها» (got-money.js:206,218). The only exit is «ارفض», which tells the presser «حصّلها من المريض» (…:221-222) for money the patient **already paid**, and leaves the row refused even if the accounts fixed it by hand through «تسوية فروق الخزن». | 20261217600000:180-190, 207-222 | Hide «سوّيها» until the settle function exists. Add a «اتسوّت يدوي» decision (status settled + cash-case ref) and change the refuse message. |
| **R3** | blocks work | **A handed-over drawer is offered as «مفتوحة» and «أيوه» on it fails.** The `shifts` picker returns the mirror `s.status` with no `ended_at` (20261217600000:100-105). JS labels it `status==='open' ? 'مفتوحة' : 'اتسلّمت'` (got-money.js:164). After a handover the finance shift keeps `status='open'` with `ended_at` set (20261019001000:102), so `confirm` takes the open branch (…:165) and runs `collect`. That insert hits `ended_shift_entry_guard`, which raises «انتهت الوردية وهي بانتظار التسليم» (20261019001000:58-60). The whole confirm rolls back and the request stays pending. After 24 h the accounts can only refuse it (approve requires confirmed_closed, …:212-213). The same mirror problem hits pre-service hold `handover` / `take` (20261214180000 «s.status='open'») and refund-settlement drawers (R5). | as cited | In the picker and in confirm, join `clinic_finance.shifts` and treat `ended_at is not null` as closed (→ confirmed_closed path). |
| **R4** | money-wrong (double collection) | **Pending pre-service cash is ignored by every «what's owed» figure, so the closer is asked to collect it again.** `hookClose` wraps `afterClose`: it runs `convert` (only the CALLER's own holds) and then **always** the original `afterClose` (pre-service-holds.js:148-156). That reads `visit_due` = `visit_owed` (invoices only, 20261204090000:107-110) and opens «تحصيل الفرق» for the full amount (reception-owed.js:111). This happens when the holder is a colleague, or when the holder has no open shift (`no_shift`). «💰 استلمت فلوس» (`owes()`, got-money.js:32-43), the cross-shift cap (20261217600000:136-137) and `visit_to_collect` (20261205100000:41-48) also skip pending holds. Only `execute_check` counts them (20261214180000 execute_check). | as cited | Subtract the patient's or visit's pending holds in `visit_owed` / `visit_to_collect` / `owes()`. In `hookClose`, when `x.waiting` is not empty, skip `diffCollect` and show «الفلوس مع فلانة». |
| **R5** | money-wrong | **Drawer refund settlement: the cash already left the drawer, but nothing protects that shift until approval.** Posting only happens at approval (20261207850000:245-263). No trigger or guard blocks closing or handing over the paying shift while a `channel='shift'` settlement is pending: `refund_settlements` is referenced only in its own migration. Unlike holds, the shift's expected cash keeps the refunded money, so its count shows a **shortage = refund**. Approval then refuses («وردية الدرج … اتقفلت … سجّله تاني من جيب الموظف», :316), which leaves both a shortage cash-case on the cashier and a new 2135 custody owed to her. If the drawer was only handed over (mirror still `open`), the pre-check passes and the `clinic_finance.entries` insert (:260) dies on `ended_shift_entry_guard`, which has no exemption for `reception_refund_settlement` (only `cash_line_guard` was exempted, :142). `options` lists handed-over drawers as payable (:487) and `file` accepts them (:513). | as cited | Add the same BEFORE UPDATE guard as holds for pending drawer settlements, or post the drawer leg at filing to a suspense account. Exempt the source in `ended_shift_entry_guard`, or refuse `ended_at` shifts at filing. |
| **R6** | money-wrong + wrong message (interacts with #1549) | **The #1549 fix auto-rejects a pending line discount when the service is EXECUTED, not just cancelled.** The trigger fires on `old.status='ordered' and new.status is distinct from 'ordered'`, which includes `completed`, and writes «اتقفل — الخدمة اتلغت» (20261218100000:37-50). The patient is invoiced at full price and the requester's bell says the service was cancelled. The approver's new message (…:29) tells reception to «اطلب الخصم تاني على الخدمة اللي لسه مفتوحة», but an executed line has no open line left. Line relief has the same gap: a pending exceptional discount or waiver is not blocked at execution, and approval then raises «الخدمة اتنفذت أو اتلغت» (20261215160000:114-115). That one can still be rejected (PLAUSIBLE that execute runs with no warning; no execute-side check was found). | as cited | Fire on `cancelled` / void / service swap only. For `completed`, keep it pending or route it to a credit note, and warn at «تنفيذ» when a discount or relief is pending. |
| **R7** | money-wrong / stuck | **An approved RCM refund is not reserved, so the auto-credit at «تنفيذ» can spend it.** `credit_free` subtracts only pending `kind='refund'` requests (20261204090000:38-43). An `approval_refund` that is pending or approved (bank transfer not yet recorded) is invisible to it. The deferred trigger `auto_credit_apply` (…:46-70) and `visit_to_collect` will use that 2150 on the patient's next service. `pay_refund` then refuses «رصيد المريض دلوقتي أقل من مبلغ الرد» (20261213100000:733-734), which leaves the case stuck at refund_approved. | as cited | Subtract pending or approved `approval_case_refunds.amount` (and pending refund-settlement amounts) in `credit_free`. |
| **R8** | money-wrong (over-collection into credit) / confusing | **"How much is owed on this visit" is computed six different ways.** (a) `visit_to_collect`: estimate excludes package lines and applies contract coverage, minus free credit (20261205100000:32-48). (b) `visit_owed`: invoices only (20261204090000:107). (c) today-board `patient_due`: Σ due(i) with no floor (20261103_reception_journey_hub_message_history.sql:29,40). (d) JS `owes()` «استلمت فلوس»: raw `price×qty×(1−discount)` for **all** ordered lines, **including package lines and insurance/contract lines**, credit subtracted from the estimate only (got-money.js:35-42). (e) JS `prepayAmount` «دفع مقدّم»: same raw formula, no credit (reception-owed.js:151-152). (f) cross-shift server cap: dues + raw estimate, no credit (20261217600000:136-137). With (d)/(e), a package session or a 100 % contract line asks the patient to prepay the full price, which lands in 2150. (c) vs (b) differ on overpaid / uplift invoices. | as cited | Expose one server number (`visit_to_collect` minus pending holds) in the snapshot and use it in got-money / prepay / cross-shift. |
| **R9** | blocks work | **Cross-shift confirm can pick package invoices.** `inv` = every invoice on the visit with due > 0, with no `package_id is null` filter (20261217600000:167). `collect_multi` refuses package invoices (20261122160000:91), so «أيوه» fails for a visit with a package line plus another due line. The holds convert filters them correctly (20261214180000 convert: `i.package_id is null`). It also truncates silently at 10 invoices (`inv[1:10]`). | as cited | Add `and i.package_id is null` and route package dues to `package_id` collect. |
| **R10** | blocks work (rule 9) | **Refund settlement shows «اعتمد» to the FM on a case older than 30 days, where only the owner may approve.** JS `decide = can_decide && pending && !mine` ignores `needs_owner` (reception-refund-settlement.js:256,262). The server refuses with `owner_only_30_days` (20261206700000:151-157). | as cited | `decide = … && !(r.needs_owner && !ownerOverride)`; keep «ارفض». |
| **R11** | confusing | **The «في غلط في زيارة» panel says collection appears only after «إنهاء الزيارة».** `WHY.waiting/called/in_service` say «التحصيل بيظهر بعد … إنهاء الزيارة» (fix-visit.js:11-14). Since 2026-12-04 there is collect-at-arrival (arrival-collect.js) and «💰 استلمت فلوس» in any visit state (reception-look.js:36-43). | as cited | Reword to «حصّل عند الوصول / استلمت فلوس متاح دلوقتي». |
| **R12** | confusing | **«مدفوعة ✓ — استلمها X (طريقة)» names the patient's latest payment of any visit or day.** `lastPayment` filters by `patient_id` only (got-money.js:46-49,52-57). A patient with an older receipt shows the wrong collector and method on today's visit. `paidLabel` also says «مدفوعة» when the visit is covered by credit from another visit. | as cited | Pick the latest allocation on this visit's invoices (or `credit_auto_apply` audit). |
| **R13** | confusing | **The handover «خدمات مفتوحة عندك» hard mode is dead.** `open_services_block` is never sent by any server function (grep). Pressing «الفلوس معايا» or ✕ closes the sheet without ever resolving the `beforeHandover` promise in peer-handover.js:41, so the handover silently stops and must be restarted. Interacts with #1551, same screen. | got-money.js:95-135; peer-handover.js:37-42 | Re-enter `openSend` after the collect modal closes, or say «كمّل التسليم بعد التحصيل». |

Known issues: no new reports, interactions only
* #1553 (phantom carry at shift opening): R3 and R5 come from the same root, the mirror `clinic_reception.shifts.status` ignoring `ended_at`.
* #1549: R6 is a side effect of the 20261218100000 fix.
* #1551: R13 sits in the same handover sheet.

## 3. Read-only SQL (live; counts / amounts / staff only)

```sql
-- R1/R2/R3: cross-shift requests by state (table exists only if 20261217600000 is applied)
select x.status, count(*), sum(x.amount), min(x.created_at)
  from clinic_reception.cross_shift_collects x group by 1;
select a.name as target_cashier, x.status, x.amount, x.created_at, fs.ended_at is not null as target_handed_over
  from clinic_reception.cross_shift_collects x
  join public.admins a on a.id = x.target_cashier_id
  join clinic_reception.shifts s on s.id = x.target_shift_id
  left join clinic_finance.shifts fs on fs.id = s.finance_shift_id
 where x.status in ('pending','confirmed_closed');

-- R4: pending holds on visits that already got a receipt after the hold (possible double collection)
select h.id, h.amount, ah.name as holder, h.created_at,
       (select sum(p.amount) from clinic_reception.payments p where p.patient_id = h.patient_id and p.created_at > h.created_at) as paid_after
  from clinic_reception.pre_service_holds h join public.admins ah on ah.id = h.holder_id
 where h.status = 'pending'
   and exists (select 1 from clinic_reception.payments p where p.patient_id = h.patient_id and p.created_at > h.created_at);

-- R5: pending drawer settlements whose paying shift is closed or handed over
select s.id, s.amount, a.name as paid_by, rs.status as mirror_status, fs.ended_at, fs.status as fin_status
  from clinic_reception.refund_settlements s
  join public.admins a on a.id = s.paid_by
  join clinic_reception.shifts rs on rs.id = s.shift_id
  left join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
 where s.status = 'pending' and s.channel = 'shift' and (rs.status <> 'open' or fs.ended_at is not null);

-- R6: discounts auto-rejected as «اتلغت» although the line was executed
select count(*), sum(o.price * o.quantity) as gross
  from clinic_reception.discount_requests dr join clinic_reception.orders o on o.id = dr.order_id
 where dr.review_note = 'اتقفل — الخدمة اتلغت' and o.status = 'completed';

-- R7: RCM refunds not covered by free credit any more
select rf.id, rf.status, rf.amount, clinic_reception.credit_free(rf.workspace_id, c.patient_id) as free_now
  from clinic_reception.approval_case_refunds rf join clinic_reception.approval_cases c on c.id = rf.case_id
 where rf.status in ('pending','approved') and clinic_reception.credit_free(rf.workspace_id, c.patient_id) < rf.amount;

-- R8: prepayments that became credit on package / contract visits (over-collection candidates)
select count(*), sum(p.credit_amount)
  from clinic_reception.payments p
 where p.credit_amount > 0 and p.created_at > now() - interval '30 days'
   and exists (select 1 from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id
                where v.patient_id = p.patient_id and o.status in ('ordered','completed')
                  and (o.entitlement_id is not null or exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id)));
```
