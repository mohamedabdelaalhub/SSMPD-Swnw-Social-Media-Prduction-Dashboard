# Simple shifts: study and design (proposal, nothing built)

Owner request, 2026-12-23: fewer steps for shifts and registers, and no shift rolling over to the next day.
Mockup: `simple-shifts.html` and the `*-390.png` files. All names and amounts are invented.
Line references are to the code on `main`, 2026-12-23. `M/` = `supabase/migrations/`, `R/` = `assets/js/reception/`, `F/` = `assets/js/finance/`.

## 1. Steps today

Counted from the code, no differences and no pending requests. A tap = one button or one choice. Typing is not a tap.

| Who | Taps today | Taps after |
|---|---|---|
| Cashier opens (popup, save): `R/reception-shift-reminder.js`, `F/finance-advances.js:3` | 2 | 0 |
| Cashier ends (درجي, اقفل ورديتي وسلّم, pick receiver, سلّم, متأكد): `R/reception-drawer.js:87`, `R/peer-handover.js:252` and `:37`, `F/count-check.js:29` | 5 | 2 |
| Branch custodian receives: `F/finance-handover-inbox.js` | 1 | 1 |
| Custodian opens own shift, then hands on to main | 2 + 3 | 0 + 2 |
| Main opens, receives, counts: `F/main-treasury-count.js` | 1 + 1 + 2 | 0 + 1 + 2 |
| Second person reviews the main count | 2 | 0 if matched |
| **Whole trip** | **19** | **8** |
| **Cashier only** | **7** | **2** |

The cashier also fills 9 denomination fields today; after, one total field. Extra dialogs (open visits, mismatch, repeated count, colleague confirm) can take today's 7 to about 11. After: 3 when the count does not match.
Custodian and main steps do not happen every day.

### Where a shift gets stuck

1. A handed-over shift stays `open` as `awaiting_receipt` until the main receives: `M/20261019001000_treasury_shift_handover.sql:109`.
2. The colleague must have an open shift to be sent money, and to receive it: `M/20261118160000_peer_cash_handover.sql:107`, `:146`.
3. A pending handover blocks closing for the giver AND the receiver: same file `:50`. A rejection reopens the giver's shift: `:164`.
4. Main receipt needs the receiver's own open main shift, and someone other than the requester: `M/20261018205000_accountant_chart_treasury.sql:144`, `:138`.
5. Any pending request, payout or voucher blocks ending: `M/20261218270000_pending_blocks_shift_end.sql`.
6. A plain close is refused while cash is above 0: `M/20261218140000_close_shift_cash_guard.sql:37`.
7. "Stale" means 16 hours since opening, not the 04:00 day, and only locks the desk; nothing closes: `M/20261123100000_reception_shift_guard.sql:43`.
8. A register belongs to one named person, so a leaver still holds it: `M/20261019001000_treasury_shift_handover.sql:51`.
9. Intermediate shifts stay open all week by design: `M/20261206620000_intermediate_treasury.sql`.
10. The main count waits for a second person even when it matches: `M/20261122200000_main_treasury_count.sql`.
11. The "abandoned shift" close writes `counted = 0` though nobody counted: `M/20261221150000_abandoned_shift_close.sql:46`.

## 2. Design

| Idea | Decision | Reason |
|---|---|---|
| Shift opens by itself at first cash payment | Accept, widened to the first payment of ANY method | Card payments also need a shift (`M/20261017041727_reception_services_packages.sql:262`), and payments without one are attached to a shift by time window (`M/20261222090000_no_shift_payment_one_shift.sql`) |
| One button «سلّمت الفلوس» counts and closes | Accept | The giver's part ends there and never reopens. More cash later opens a new shift by itself |
| Receiver's confirmation as a separate item | Accept | On the person, not on an open shift. Own count; deadline; then owner alert. Never auto-approved |
| Automatic close at 04:00 | Accept | `counted` stays NULL, status «اتقفلت من غير عدّ», follow-up with a name, next shift not blocked. Cron plus a check at the next payment, in case cron fails |
| Zero balance closes without a count | Accept | `counted` NULL, not 0. Link «لقيت فلوس في الدرج؟» stays |
| One register per branch per day | **Reject** | A shortage would have no owner. Instead: one branch VIEW grouping people; each keeps their own drawer |

- One default receiver per branch plus a deputy, so the cashier normally picks nobody. «حد تاني؟» on the count screen still allows a colleague, who no longer needs an open shift. «سلّم كاش لزميل» without closing also stays.
- Cash only is counted. Card, wallet, InstaPay and bank are matched by accounts against the settlement and never block a shift.
- Branch and main safes stop being "shifts" for users: a standing safe, split automatically at 04:00 on the BOOK balance (labelled as book, not a count), with a real count weekly.
- A pending request no longer blocks closing. It is paid from the requester's drawer that is open at approval, or the branch safe. This is the riskiest part: approval functions re-check the shift.
- Mismatch: «عدّ تاني» with no amount shown, then it goes through as a difference for another person to decide.
- A leaver's register: hidden if zero, a follow-up if not. Nothing is deleted.

### Earlier decisions this changes

- 2026-11-23 "open your shift" lock: no longer needed.
- 2026-12-06 intermediate shift open all week: becomes a standing safe with daily slices.
- Main count always reviewed by a second person: only when there is a difference.
- Blind count: the current state is PAUSED at the owner's request (2026-12-18, `M/20261218440000_blind_count_pause.sql`). The design assumes it is turned back on; needs the owner's word.

Kept: whoever counts never approves their own difference; balances show by money permission.

## 3. Shifts open at switch-over

A read-only list goes to the owner first. Nothing runs without their word.

| State | What happens |
|---|---|
| No cash, nothing pending | Closes without a count |
| Today's, with cash | Untouched; ends by the button or at 04:00 |
| Older, with cash | «اتقفلت من غير عدّ» plus a named follow-up |
| Handed over, not received | Giver's shift closes; a receipt item stays open for the receiver |
| Zero handover pending | Closes; any difference case stays |
| Counted with a difference | Stays for review |
| Branch and main safes | One real count on the day |
| Leavers' registers | Hidden if zero, follow-up if not |

## 4. Accounting

- Revenue, card and wallet entries: unchanged. They post at the payment, not at the close.
- Handover today posts both legs at receipt. After: giver leg at the button (Dr 1119 / Cr drawer), receiver leg at receipt (Dr receiver / Cr 1119). So 1119 = money on the way, by name. Platform shares already pass through 1119 while they wait for receipt (`M/20261207100000_platform_custody.sql:234`, `:376`), so the «في الطريق» line must show the two separately.
- Short receipt: the difference returns to the giver's case, with both counts visible to the financial manager. Never charged automatically.
- The 04:00 close posts nothing.
- Cash reports need a new line «في الطريق» or totals will look short.
- Month close stays strict (`M/20261017003349_clinic_cash_control.sql:147`): uncounted shifts with cash and unconfirmed receipts still block it. No backdating: switch-over entries are dated that day.

## 5. Questions for the owner

1. Who receives in each branch, and who is the deputy? Recommended: the accounts custodian; deputy, the financial manager.
2. Turn the blind count back on with the new flow? Recommended: yes.
3. Deadline for confirming receipt? Recommended: 12 noon the next day, then an alert to the owner. The money stays on both names until confirmed.

## Not verified

No live data was read. `live-facts.readonly.sql` was run only on a local stub. Tap counts come from reading the code, not from watching staff.
