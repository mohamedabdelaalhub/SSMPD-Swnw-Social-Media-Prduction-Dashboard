# Build plan — simplified cash cycle, the parts NOT already in flight (2026-12-18)

Source: the mockup the owner approved («موافق», commit 0141ed1, `docs/ui-references/mockups/cashier-flow-simplified.pdf`) and the audit
`docs/audits/2026-12-18-finance-audit.md`. **Already in flight, not repeated here:** Reception 2 (cashier popup «أقفل / كمّل», handed state,
handovers table) and Finance 5 (`shift_available` = cash − in transit, a count on every handover, ending right after sending, auto-close;
#1553/#1554/#1557/#1558 live, #1559 pending). This plan is docs only: each phase is its own PR, the owner's word comes before any apply,
and every PR follows rules 6 and 9–12 (help article per file, buttons clicked as the real role in live mode, ✕/back, search on big lists).

## Phase order and dependencies

```
P0 Finance 5 (in flight) ─┬─> P2 Mariam receives ──> P3 intermediate tile + «سلّم للرئيسية» ──> P4 main «استلمت»
                          └─> P1 shortage → debt ──────────────────────────────────────────────> P5 FM single inbox
P6 hide old paths: only after P1–P5 are live AND the owner names each item
```

## P1 — «على الموظف» becomes a real debt (T2 = D2) · owner: **Finance 5** · depends on nothing
- **Server.** `public.clinic_finance_case_settle` 'review' (20261124190000:277+). On approving `shortage_employee`, also create the employee-debt row through the existing `public.clinic_finance_employee_debt` path (20261126210000:172), in the same transaction. Today it posts Dr 1142 / Cr 1111 only. The debt row then appears in payroll's installments (:356-371) and in the end-of-service settlement.
- **Data.** A dry-run ops script (ROLLBACK by default) lists every approved `shortage_employee` settlement that has no debt row. COMMIT only on the owner's word.
- **Screens.** `finance-controls.js` (the settle sheet): the wording becomes «على الموظف — دَين يظهر في المرتب». The employee debt card shows the new row.
- **Tests.** PGlite: approve → one debt row, 1142 equals the sum of debt rows, and payroll deducts it once. Live rollback dry-run as the FM.
- **Removed / hidden:** nothing.

## P2 — Mariam's «تسليمات بانتظارك» · server **Finance 5**, screen **UI expert 3** · depends on P0
- **Server.** `public.clinic_finance_peer_handover` ('accept' chain 20261118160000:133-165 + 20261213920000 zero):
  - 'accept' takes an optional `counted`. When it differs, the receiver's shift is credited with `counted`, and a cash case for (counted − amount) opens on **the giver's handover**, not her shift as a whole.
  - Receiving no longer needs the giver's shift to be open (the money is already in transit after P0).
  - «استلمت 0» stays as it is.
- **Screen.** A new card on `finance-intermediate.js` (the intermediate page) and the 🔔 bell, with «استلمت» / «استلمت مبلغًا مختلفًا» (sheet with amount + difference) / «استلمت 0». Reuse the `peer-handover.js` inbox data; don't fork it.
- **Tests.** PGlite: equal, more, less and zero amounts, plus a giver who has already left. DOM: press all three buttons as Mariam (intermediate role) in live mode, and press ✕ on the sheet.
- **Hidden — ORDERED (owner 2026-12-18):** the receiver's **«ارفض»** on handovers to Mariam (intermediate). It is replaced by «استلمت مبلغًا مختلفًا» / «استلمت 0». It is hidden, not deleted, until P2 is live and verified (see P6).

## P3 — intermediate «المتاح للصرف» + «سلّم للرئيسية» · server **Finance 5**, screen **UI expert 3** · depends on P0, P2
- **Server.** One read function `clinic_finance.intermediate_available(shift)` = `shift_available` − pending payout requests on that shift (T11). Every intermediate payout path checks it at request and at approval:
  - the doctor payout, electricity and platform settle requests (20261206620000);
  - `intermediate_pay_ok`.

  The Wednesday reminder (20261206620000:260) and the week card switch to it (T10). «سلّم للرئيسية» reuses `clinic_finance_treasury_command` ('transfer_request' for part, 'end_shift' for all) with the same «أقفل / كمّل» question that Reception 2 builds.
- **Screen.** `finance-intermediate.js`:
  - the tile «في خزينتك الآن» plus three lines: in transit to me, in transit from me, pending requests;
  - «المتاح للصرف»;
  - the buttons «طلب صرف» and «سلّم للرئيسية».
- **Tests.** PGlite: after a payout request is filed, the balance can never go below 0. The −645 → −2,580 path from the audit (T1) is reproduced and refused. DOM as Mariam.
- **Removed / hidden:** nothing (the numbers change, not the buttons).

## P4 — main custodian «استلمت» + «عدّ الرئيسية» · server **Finance 5**, screen **UI expert 3** · depends on P0
- **Server.** `clinic_finance_treasury_command` 'transfer_review' (20261019001000) accepts `counted`, with the same rule as P2: a difference opens a case on that handover. «عدّ الرئيسية» = the existing `clinic_finance_count_check` / main count (`main-treasury-count.js`). No change apart from this: a pending voucher or platform settlement must block the count (T5).
- **Screen.** `main-treasury-count.js`: a «تسليمات بانتظارك» card (the same component as P2) above the count.
- **Tests.** PGlite for equal and different amounts. DOM as the main custodian.
- **Hidden — ORDERED (owner 2026-12-18):** **«ارفض»** on handovers to the main, replaced by «استلمت مبلغًا مختلفًا» / «استلمت 0». It is hidden, not deleted, until P4 is live and verified.

## P5 — the FM's single inbox «للمراجعة اليوم» · server **Finance 5**, screen **UI expert 3** · depends on P1 (for the debt choice)
- **Server.** The review-inbox feed (20261122250000_review_inbox + 20261214230000 / 20261215540000 additions) gains the sources that are missing today. The badge count comes from the same rows, which is the server side of #1550.
  - cash cases still undecided;
  - cash-case settlements waiting for the second person (T6);
  - intermediate platform payouts (T8);
  - pending cash vouchers (T5);
  - handovers waiting more than 12 h.
- **Screen.** `today-review-inbox.js`:
  - chips with counts;
  - each row with «اعتمد» / «ارفض», or «قرّر» for a cash case;
  - the cash-case sheet with three choices: «مصروف على المركز» = `shortage_expense`, «على الموظف — دَين يظهر في المرتب» = `shortage_employee` (P1), and «يحتاج مراجعة (اكتب السبب)» = stays open with the note;
  - surplus cases keep «إيراد».
- **Tests.** For every source, a DOM test presses approve and reject as the FM, live mode. A SQL test checks that the badge count equals the number of list rows. Requests from a closed shift can still be approved.
- **DECIDED (owner 2026-12-18):** a cash-case settlement stays **two people** (request + review, 20261124190000). The FM's «قرّر» files the request, a second reviewer approves it in the same inbox, and P5 lists both steps.
- **Removed / hidden:** nothing (the old «فروق الخزينة» page stays).

## P6 — hide old paths · ORDERED by the owner (2026-12-18, «موافق»), exactly these items · owner: the chat that built each replacement
Hide in the screen only, for the roles named. The server paths stay in place until the replacing flow is live and verified on the live
server. After that, removing code needs another explicit order (rule 11). Each PR lists the hidden items under «اللي اتشال».
1. «جرد وإغلاق» (`finance-cash.js:173`) and reception «إغلاق وعد النقدية» (`reception-shifts-view.js:20`, `reception-services.js:229`) on
   **collection** drawers. Only «سلّم درجي» remains. Owner: Reception 2, after its «أقفل / كمّل» flow is live. Main and platform custody keep their buttons.
2. «ارفض» on handovers to Mariam (P2) and to the main (P4). Owner: UI expert 3, with P2 / P4.
3. The separate «تسليم تحصيل لزميل» destination list (`peer-handover.js`). «سلّم درجي» preselects the intermediate. Owner: Reception 2.
4. The cashier's «إعادة الجرد» (`reopen_end`). Owner: Reception 2, once no reject path is left (after 2).

Not ordered, so it stays visible: the old «فروق الخزينة» page and every main or custody button.

## Open money items not in this plan (from the audit, need their own owners)
R4 pre-service holds in owed · J1 credit note on a voided service · D1/D3 doctor payout reduction and the payroll debt double count ·
D6 the doctor payout form missing tax fields · J4 reports vs P&L.
