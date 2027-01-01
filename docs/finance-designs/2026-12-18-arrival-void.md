# «مشي من غير كشف — رجّع فلوسه»: server design (draft, Finance 6, 2026-12-18)

Owner decisions, typed in the main chat (relayed by Main 10, 2026-12-18):
- The cashier returns the money himself, with no prior approval, within the bounds below.
- Thresholds: more than **2 returns in a shift**, or **more than 1,000 EGP of returns in the shift**, means pre-approval through the existing refund approval.
- The patient gets a WhatsApp «تم رد مبلغ …» message.
- The day's returned visits are reviewed in the dashboard (FM «راجعت»), with attention per cashier. A doctor-screen count comes later.
- «خلص» uses the existing switch «التسجيل عند إنهاء الزيارة» (20261214210000).

Nothing here is applied. The migration is written only after Reception 2's mockup is approved.

## 1. What exists today (read from the code)
- The arrival collection is a normal reception payment with no invoice. Money goes to patient credit 2150 (20261205100000): `clinic_reception.payments` plus `clinic_reception.post(ws, 'collect' …)`.
- Giving it back is the existing refund request (`clinic_reception.requests`, kind `'refund'`, subject = the payment, 20261017043735). On approval: `post(ws, 'refund', r.id, …, '2150', <method account>, amount, dims)`. A cash refund needs an OPEN shift of the requester and `cash_limit`. The limit is the receipt amount minus approved refunds, and at most the patient's free 2150 credit.
- `clinic_reception.pre_service_holds` (#1442) is the entry-free cash hold. It is not touched.
- Patient messages go to `clinic_reception.outbox`, delivered by the `booking-messages-outbox` lease/ack function. Queuing a message is **not** sending it; delivery needs the agent worker (CLINIC-CASH-CONTROL.md).

## 2. New RPC: `public.clinic_reception_arrival_void(p_workspace uuid, p_visit uuid, p_reason_code text, p_reason_text text, p_token uuid)`

### Who
A reception user with the `collect` permission. Refused for the practice workspace when `mode` ≠ live (same guard as collect).

### Bounds (any failure raises, with a hint the screen can show)
1. The visit is open, belongs to the workspace, and the patient is on it (`hint 'not_open'`).
2. **Nothing received:** no order of the visit is `executed`/`completed`, no `order_done` row (post-at-finish kept service), no allocation of 2150 to an invoice of the visit, and no performer «دخل»/start mark where such a column exists (`hint 'service_started'`).
3. **Same cashier, same open shift, same work day:** every receipt being returned was collected by the caller (`payments.created_by = me`) on the caller's OPEN, not-ended shift, and `business_day(paid_at) = business_day(now())` (`hint 'other_shift'`, which means: use «استرداد» instead).
4. **Cash only:** the receipts are `method = 'cash'`. Card/InstaPay/wallet receipts are never voided here. The screen offers the existing «استرداد» request for those (`hint 'not_cash'`).
5. **Amount:** exactly the sum of the visit's cash arrival receipts from step 3, minus approved or pending refunds on them, and at most the patient's free credit `credit_free`. No partial typing; the server computes it.
6. **Not** platform-prepaid / contract / insurance money. Only patient cash receipts are counted.
7. **One void per visit:** a unique row in `clinic_reception.arrival_voids(visit_id)`.
8. The reason is mandatory: `doctor_late` / `could_not_wait` / `changed_mind` / `other`. `other` needs text of 3 or more characters.
9. **Threshold (owner):** count the caller's voids in this shift. If `n ≥ 2`, or `Σ amount + this > 1000`, **no void is posted**. Instead the existing refund request is filed (kind `'refund'`, one per receipt, `payload.shift_id` = the caller's shift, `payload.reason`, `payload.arrival_void = true`). The answer is `{status: 'needs_approval', requests: [...]}`. The approval runs the existing branch (maker ≠ checker, FM/GM/super), and then the same visit close as below.

### Posting (when within the bounds)
- Per receipt, the existing `clinic_reception.post(ws, 'refund', <void id>, 'رد فلوس — مشي من غير كشف', '2150', '1111', amount, dims {patient_id, payment_id, visit_id, shift_id, register_id, arrival_void: true})`.
  - This is the same account pair as an approved cash refund, so drawer cash, shift close, reports and the patient statement need no new rule.
  - `cash_limit` is checked as in the refund branch.
- The receipt is never deleted. `arrival_voids(id, visit_id, payment_ids[], amount, shift_id, cashier, reason, created_at, reviewed_by, reviewed_at, review_note)`. The receipt print shows «اتردّت — مشي من غير كشف» with the void time.
- The visit is closed as `left_without_service` («مشي»). Its waiting orders are cancelled with the same reason through the existing order cancel. The appointment gets the matching no-show/left status, if one exists, so the board clears.
- Audit: `clinic_reception` audit row `arrival_void`, plus the finance mirror where the reception journal syncs.
- Outbox: one `clinic_reception.outbox` row with the template «تم رد مبلغ {amount} ج.م — {clinic}» to the visit phone. The screen says «اتجهزت رسالة للمريض», **not** «اتبعتت», until the agent worker confirms delivery.

## 3. Review (owner controls)
- `clinic_review_inbox`: a new source `'arrival_void'`.
  - One row per void of the day: amount, cashier, shift, visit time, reason, whether the doctor saw the patient (from 2(2), always false at void time), and that cashier's count/amount today.
  - Action «راجعت» goes through a new `clinic_finance_arrival_void_review(id, note)`, by a reviewer who is not that cashier.
  - Unreviewed voids older than the day are shown as late. The counter feeds `counts.requests`.
- Per cashier: `arrival_voids` grouped by cashier for today and the last 7/30 days (count, amount, ratio to that cashier's arrivals) on the same card. It is read-only.
- Later (not in the first PR): the doctor screen count of voided visits per doctor per day.

## 4. Turning «التسجيل عند إنهاء الزيارة» ON (20261214210000 switch, OFF live)
- The flip itself is one row (`post_at_finish_on()` true). It does not rewrite history: services already executed stay posted, closed visits are untouched.
- On the flip day, for **open** visits:
  - (a) services already executed before the flip are posted and stay posted. «إنهاء» replays only kept calls, so nothing doubles.
  - (b) services ordered but not executed: from now on «تنفيذ» keeps the call and «إنهاء» posts.
  - (c) a visit with both kinds is consistent: invoice lines come from (a) now and from (b) at finish.
- Dry-run list to run before the flip (read only): every open visit with
  - its executed vs waiting orders,
  - credit taken,
  - holds,
  - any order_done row (must be 0 while OFF).
- The rollback file refuses while a kept service waits. So the flip back must happen after every open visit is finished.
- The void (section 2) reads `order_done` in bound 2, so it is correct with the switch either OFF or ON.
- Recommended order: release the void server and the screen with the switch OFF, then flip it at day start with no open visits. The owner decides the day.

## 5. Tests I will give with the migration
**PGlite** (`tests/arrival-void-sql.cjs`, reception-bridge harness, real roles):
- collect 300 cash at arrival, then void: 2150 back to 0, 1111 −300 on the same shift, receipt marked, visit closed «مشي», outbox row queued;
- refusals:
  - executed service;
  - order_done kept (switch ON inside the test);
  - another cashier;
  - another / closed shift;
  - card receipt;
  - a second void;
  - reason missing.
- third void in the shift, or a total over 1000: it becomes refund requests, no posting. The FM approves and the same visit close follows. Maker ≠ checker.
- the review inbox row appears, «راجعت» by the FM works, and the cashier cannot review their own void.
- the exact rollback.

**Live dry-run** (`tests/arrival-void-live-rollback.sql`, BEGIN … ROLLBACK):
- body applied;
- a throwaway visit on a real cashier's real open shift (copied rows, branch stamped, no patient data — a fixture patient row inside the transaction);
- collect 300 cash as that cashier (claims + role);
- void as that cashier: ledger pair, drawer −300, receipt status, visit closed, outbox row;
- a second void refused;
- another real cashier refused;
- threshold: 2 more voids lead to needs_approval with no posting;
- the FM review row and «راجعت»;
- the rollback body restores the old functions.

All results are collected in variables and written after «reset role». The output is PASS/FAIL rows only.

## 6. Risks and what still needs the owner
- Fake-refund theft is bounded by: no void after any service, same shift only, cash only, owner thresholds, the FM's «راجعت» before day close, the per-cashier ratio, and the patient message.
- If the outbox worker is not live, the patient message is only queued. The owner should know the strongest control depends on that worker.
- Open question for the owner: should a void also be allowed when the patient paid by card but the money is returned in cash? Recommendation: **no** (it mixes channels; use «استرداد»).

## 7. As built (migration 20261218473000, Main 10 «GO» 2026-12-18)
- **Threshold path changed from the design:** a 3rd return in the shift, or a shift total above 1,000, is filed as an `arrival_voids` row with status `pending`. It is **not** filed as the existing «استرداد» request. Reason: that request's cash branch refuses `receive` registers, and `cash_line_guard` has no door for a reception drawer credit under `reception_refund`. So the approval would always fail on a reception drawer.
  - FM / GM / super admin (never the cashier) approves with `clinic_finance_arrival_void_review('approve', {id, note})`. Every bound is checked again, and the cashier's same shift must still be open. Then the same posting + close happen. `'reject'` needs a note.
- **One journal row per return:** `clinic_reception.journal` is unique on (workspace, source, source_id), so all the visit's receipts post as ONE Dr 2150 / Cr 1111 row (`dims.payment_ids`), never one row per receipt.
- **Cash door:** `clinic_finance.cash_line_guard` gets one exemption for source `reception_arrival_void`. It applies only to the void's own journal row while the void is being posted, on the cashier's open shift, up to its amount. This is the same pattern as refund_settlement.
- **Message:** `clinic_reception.outbox` kind `money_returned` (constraint extended), status approved, body «تم رد مبلغ N ج.م لحضرتك — مركز عيادات سونو التخصصية». `clinic_reception_message_claim` makes it claimable for 2 days. Queued ≠ sent: the agent worker must be live.
- **Extra bounds found while building:**
  - the receipt must have gone fully to credit (`paid_invoice`);
  - no pending refund on it (`refund_pending`);
  - no pending «فلوس قبل الخدمة» hold on the visit (`hold_pending`);
  - no other open visit of the patient (`other_visit`);
  - the drawer has the cash (`no_cash`).
- **Screen API** (for Reception 2):
  - `clinic_reception_arrival_void_check(ws, visit)` returns `{ok, amount, payment_ids, needs_approval, count_in_shift, total_in_shift}` or `{ok:false, hint, message}`. Use it to show the button only when allowed.
  - `clinic_reception_arrival_void(ws, visit, reason_code, reason_text, token)` returns `{status:'done', amount, message_queued, orders_cancelled}` or `{status:'needs_approval', id, amount}`. Refusals raise with the same `hint`.
  - The review inbox rows have `source:'arrival_void'`, `status` pending/done, `actions` `["approve","reject"]` or `["reviewed"]`, `cashier_today {count, amount}`, `late`, `approve_blocked`, `mine`.
  - `clinic_finance_arrival_void_review('cashiers', {days:1|7|30})` returns per cashier: returns, amount, waiting, cash_receipts, ratio.
- Not in this PR:
  - the receipt print mark «اتردّت»;
  - the doctor-screen count;
  - every screen (Reception 2).
