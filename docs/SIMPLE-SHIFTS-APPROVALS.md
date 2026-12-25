# Approvals after a shift has closed (simple shifts, step 4)

Read from the migrations in this repo on 2026-12-23. Live bodies may differ where a later patch was applied; the live dry-run checks the shared gate.

**The shared gate.** `clinic_finance.post` calls `check_shift` for every entry on drawer cash (1111). If the shift is not open it raises, and the whole approval rolls back: no entry, no status change, and the request stays pending. No approval posts to a closed shift. Rejecting never needs an open shift.

**The new rule (step 4a, switch ON).** When the cashier's next drawer shift opens, their pending requests move to it. The approval functions are unchanged and then work with their own limits.

| Approval | How it checks the shift | After a close, before the next shift | After the next shift opens |
|---|---|---|---|
| General requests: expense, refund, deposit, fund (`review_request_base`) | `check_shift` + `post` | Refused, clear sentence | Moves, then approves |
| Opening balance (`requests.kind = opening`) | same | Still blocks the hand-in, so this can't happen there | Never moves |
| Spend approval over the limit (`clinic_finance_spend_approval`) | own `status <> 'open'` check | Refused: «الوردية اتقفلت — المصروف ده محتاج طلب جديد» | Moves, then approves |
| Doctor payout from the desk or accounts (`doctor_payout_before_review`, `doctor_command_before_departments`) | `post`, plus the desk door (request's own shift, still pending) | Refused | Moves, then approves |
| Supplier payment or refund in cash (`supplier_command_pre_opening`, `supplier_pay_before_wht`) | `post` | Refused | Moves, then approves |
| Salary, advance, asset, tax in cash (`finance_business_v1`) | `check_shift` + `post` | Refused | Moves, then approves |
| Booking advance refund in cash (`clinic_booking_command`) | `check_shift` + `post` | Refused | Moves, then approves |
| Drawer payout request (`drawer_request_before_pay_less`) | Not tied to a shift until paid; paid from the requester's open shift | Approval works; paying waits for an open shift | Works |
| InstaPay deposit confirmation (`clinic_finance_instapay`) | None: cash left the books when it was sent, confirmation uses no shift | Works | Works |
| Drawer float refill (`clinic_finance_drawer_float`) | own open-shift check on the source shift | Refused | Not moved: the source is chosen in the request. Reject and ask again |
| Receipt method or amount correction (`review_operation`: `method_fix`, `receipt_amount_fix`, cash or card) | receipt's own shift must be open | Refused: explain the difference in the shift review | Not moved: it belongs to the receipt's shift |
| Price difference already handed back in cash (`credit_note` with `refund_now`) | the employee's shift must be open | Refused: reject it, then record the difference in the shift review | Not moved: that cash left the old drawer |
| Cancel and refund in cash (`cancel_refund_apply`) | the employee's shift must be open | Refused: reject and ask again | Not moved |
| Arrival void in cash (`arrival_void_apply`) | drawer door needs the shift open | Refused | Not moved |
| Refund settlement from a shift (`refund_settlement_apply`) | the chosen shift must be open | Refused | Not moved: approver picks another channel |
| Main register: vouchers, month end, partners, transfers | main shift | Not a reception drawer: unchanged | Unchanged |
| Colleague handover (`peer_handover`) | both shifts must be open | Does not block (step 4b, `20261223160000`): at the close it becomes money on its way (1119), received with a count, with or without an open shift. Only an old-style END of shift waiting for me still blocks | – |
| Non-cash approvals (bank, wallet, credit, service void) | none | Work | Work |

The five reception rows marked "Not moved" did not block a close before this work either, so nothing gets worse for them.

## The automatic close at 04:00 (step 5, `20261223170000`)

For every row above, an automatic close behaves exactly like the button: same columns, no difference. It has three extra points:

- **What still holds a shift open:** an opening balance waiting for approval, an old-style END of shift from a colleague. The shift stays open, the reason is kept in `auto_close_blocked`, and the next night tries again. Payments on it still work.
- **Pre-service cash in hand (step 9, `20261223220000`, the owner's «أ»):** the shift closes and the cash stays pending on the cashier's name. It is in no drawer and no ledger account, so nothing moves. The late count is of the drawer only. When the visit ends, the cashier's next shift opens by itself and takes the receipt. It can also be returned to the patient with no shift open, or handed to a colleague. «سلّمت الفلوس» was still refused with that cash in hand; step 11 changes that.
- **«سلّمت الفلوس» with pre-service cash (step 11, `20261223233000`, the owner's «موافق على التلاتة»):** the button closes the shift and that cash stays on the cashier's name, as after 04:00. The count screen shows how much to leave out. The receiver never gets it. Every other close, and the old system, still refuse.
- **After it closes,** the count is empty (null), never 0. If the drawer's book is not zero, the shift waits in `uncounted_closes` under the cashier's name and can't be marked reviewed, so the month can't be closed over it. No difference or case exists until somebody counts.
- **Pending requests** move to the cashier's next shift as usual. The late count is of the old shift's money only.

**If the job does not run:** the cashier's own next cash or card payment closes the old shift the same way, then opens a new one. If they press «سلّمت الفلوس» first, the old shift closes with a count as usual. A cashier who doesn't come back keeps an open shift, exactly as today, until the job runs.

## When the cashier is off for days, or has left

A request moves only to **its own cashier's** next drawer shift. If that shift doesn't open, the request waits, with no time limit. Nobody else can take it over, except the one refund below (step 10).

- **The approver** can reject it at any time, whatever the state of the shift. The amount is free again at once.
- **A colleague at the desk can't redo a cash refund.** `clinic_finance_request` accepts a refund only from the person who took that payment, or from somebody with review access.
- **The way out today:** a manager with review access rejects the waiting request, records the refund again from their own open drawer, and a second manager approves it. An expense that isn't tied to a payment can be asked for again by any cashier from their own drawer.
- **A cashier who has left:** the same. Their account opens no further shift, so their waiting requests must be rejected.

Before simple shifts this couldn't happen: a waiting request kept the shift open.

### A colleague pays a waiting refund (step 10, `20261223230000`, the owner's «ماشي» of 2026-12-23)

**Covered:** a cash «إلغاء واسترداد» of a performed service, from its line on the visit card («هدفعها من درجي», then a confirm).

- The colleague needs an open drawer in the same branch with enough cash. Taking moves no money; it only changes which shift will pay.
- One payer per request, for good. The payer can neither approve nor refuse it, whatever their role. The asker still can't either.
- On approval the cash leaves the payer's drawer. The asker's drawer is never charged, even if that shift has closed.
- If the payer's shift closes first, approval is refused as today, and the request is refused and asked for again.

**Not covered:**

- **Expenses and other pending requests** follow the rules above.
- **«رجّعت فلوس لمريض»** records cash that was already handed out, so a second payer would pay twice.
- **A booking advance returned in cash:** `cash_line_guard` has no rule that lets a reception drawer pay it (`advance_refund`), and colleagues can't see each other's advances. It needs its own decision and a new list.

**Cash already given out before approval.** If a cashier paid someone before the approval came, the count at hand-in is short by that amount and shows as a difference. It is never explained away automatically.

## The weekly count of the safes (step 7)

- **Branch safe:** the count never closes the shift. A payout waiting on it stays pending on the same shift and is approved as usual, before or after the count. A booked difference changes the cash on that shift, so the normal cash limit then applies to the approval.
- **Main safe:** its count still closes one shift and opens the next, so a pending request on the main shift must be approved or rejected before the count. Same as today. Every count waits for a second person, matching or not (step 13, `20261226020000`).
- **A waiting difference on the branch safe** can be booked only while the counted shift is open. If the shift ended first, its closing count already holds the difference, and booking is refused.

## Turning the switch ON and OFF (step 8)

- **ON** changes no request. Pending requests on open shifts stay where they are and follow the rules above at the next close.
- **OFF:** a request left on a shift that simple shifts closed still moves to its cashier's next drawer shift, so it doesn't get stuck. A shift closed the old way is untouched. The approver's sentence for a closed shift is the old one again.
- **Money in flight at OFF** is still received, corrected, taken back or counted late, from the same screens. A platform share keeps its own old screen.
- **A branch-safe difference waiting at OFF** is hidden with the rest of the weekly count. It changed nothing in the book, and it comes back if the switch goes ON again.
