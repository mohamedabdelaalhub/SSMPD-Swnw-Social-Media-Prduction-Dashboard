# Finance audit — everything money (2026-12-18)

Requested by the owner via main chat 10 («انت لازم تظبطلي الحسابات … عايزك تراجعلي كل ما يخص الحسابات والمالية»).
**Static read only.** No migration applied, no data touched, no code changed. Findings come from the latest function bodies (migrations in
filename order, the text-patch migrations that rebuild functions with `replace()`, and `tests/fixtures/*-live.sql` where they exist).
Anything not proven by reading is marked **PLAUSIBLE**. Each slice file has the full state machines, evidence and read-only SQL:

| Slice | File | Findings |
|---|---|---|
| Core shift cycle (open / end / handover / review) | this file, §3 | F1–F5 |
| A — reception collection, holds, refunds, discounts, «استلمت فلوس», cross-shift | [A-reception.md](2026-12-18-finance-audit/A-reception.md) | R1–R13 |
| B — intermediate & main treasury, drawer payouts/expenses, «فروق الخزينة», today cards | [B-treasury.md](2026-12-18-finance-audit/B-treasury.md) | T1–T12 |
| C — doctor fees/payouts, suppliers, assets, payroll, advances, employee debt | [C-doctors-suppliers-payroll.md](2026-12-18-finance-audit/C-doctors-suppliers-payroll.md) | D1–D15 |
| D — packages/installments, insurance & entity claims, journal core, reports, «بيان الحالات» | [D-packages-insurance-journal-reports.md](2026-12-18-finance-audit/D-packages-insurance-journal-reports.md) | J1–J12 |

Severity: **money-wrong** (a book or a person's balance ends up wrong) · **blocks work** (a request or a person gets stuck) · **confusing**
(the money is right but two screens or a message disagree).

Already being fixed elsewhere, so not re-reported (only their interactions are noted): #1553 (shifts open at 0), #1554 (reminder after
handover), #1551 / #1543 / #1544 / #1549 (reception), #1550 (squeezed rows / cash-cases chip).

---

## 1. Top 10

| # | ID | Severity | What goes wrong | One-line fix |
|---|---|---|---|---|
| 1 | **T1** | money-wrong | Cash a shift has already handed over is still spendable by the **next** shift on the same register: `clinic_finance.cash_limit` is register-level (20261017004849:14-16, patched 20261208920000), and the handover is posted only at «استلمت» / main approval, with no cash check for an ended shift. Payouts, drawer «اتصرف», partial handovers and InstaPay deposits spend it twice, then the book goes negative. This is the most likely cause of the intermediate's −645 → −2,580. #1553 does not stop it (pay paths use `cash_limit`, not `shift_cash`). | Subtract the register's pending end-of-shift handovers inside `cash_limit`; better, post the handover into transit (1119) at the moment of ending (§2). |
| 2 | **F1** | money-wrong (with #1553) | «جرد وإغلاق» (finance-cash.js:173 → `clinic_finance_close_shift`, 20261017003349:123) and reception «إغلاق وعد النقدية» (bridge `shift_close`, 20261017044739:213-216) close a **collection** shift with counted cash that never leaves the register. Once #1553 opens every collection shift at 0, that cash is owed by nobody. «خزينة مريم» is a `collection` register too. | For `treasury_kind='collection'`, plain close must require counted 0 or go through the handover; ship together with #1553. |
| 3 | **T2 = D2** | money-wrong | A shortage settled «على الموظف» posts Dr 1142 / Cr 1111 only (20261124190000:102-109). No advance/debt row is created, so no screen, payroll or end-of-service settlement ever sees it, and 1142 ≠ the per-employee balances. | Create the `business_requests` employee-debt row in the same transaction (or post through the existing employee-debt path). |
| 4 | **R6** | money-wrong (regression of merged #1549) | `close_line_discounts` (20261218100000:37-50) fires on any change away from `ordered`, including **completed**. Executing a service auto-rejects its pending discount with «اتقفل — الخدمة اتلغت», and the patient is invoiced at full price. | Fire only on `new.status='cancelled'` or a service change; executed lines keep the pending request. |
| 5 | **R4** | money-wrong (double collection) | Pre-service cash holds are ignored by every "owed" number: `hookClose` converts only the caller's own holds, then always opens «تحصيل الفرق» for the full `visit_owed` (reception-pre-service-holds.js:148-156). | Subtract all pending holds on the visit from owed, and convert a colleague's hold or route it to her. |
| 6 | **J1** | money-wrong | A credit note can be approved on a service that was already voided («إلغاء خدمة اتدخلت بالغلط»). The approval subtracts only earlier credit notes (20261017043735:66-73), so revenue (4192), patient credit (2150) and the doctor fee are reversed twice. | Count credit notes and voids together, and refuse unless the order is still `completed`. |
| 7 | **D1 + D3** | money-wrong | (D1) Lowering a desk doctor payout changes only the total; the linked cases keep their full fee, so the rest becomes unpayable (20261117230000:204, 20261127140000:149-151). (D3) Payroll silently adds employee-debt installments on top of the recovery the clerk types (20261126210000:368-371): the request is refused or the debt is deducted twice. | D1: shrink the linked fees as the partial payout does. D3: show the debt installment as its own read-only line and don't add it twice. |
| 8 | **F2 + T9 + R8** | confusing → money-wrong in practice | The same drawer or visit has up to 6 different numbers. A shift's difference has 4 formulas (cash case = count − own lines; list/review = counted − `shift_cash`; end_shift reply = total − `shift_cash`; reception mirror = `clinic_reception` difference). Drawer cash has 5 (`cash_limit`, `shift_cash`, peer "available", expense cap, `treasury_balance`). "Owed on this visit" has 6. Staff see contradictions and act on the wrong one. | One function per concept (`shift_difference`, `drawer_cash`, `visit_owed`), used by every screen and guard. |
| 9 | **D6** | blocks work | «صرف من الرصيد (من غير فواتير)» / «طلب صرف مستحقات» always fail. finance-treasury.js:16 never sends `tax_pct` / `withholding_pct`, which the server requires (20261108260000:131). The add-on that adds them (finance-doctor-payout.js:70) never runs because finance-cash.js:189 handles the action first. | Send both fields (default 0) from the base form, or let the add-on run first. |
| 10 | **F3 + F4 + T4 + T5 + T6 + T8** | blocks work | Requests with no way out: rejected handovers can only be fixed by the giver (reopen_end; the peer reject reopens her shift, 20261118160000:164). A peer «استلمت» needs the receiver's shift still open (…:146). Pending platform settlements and cash vouchers don't stop a shift from ending (`has_pending_shift`, 20261017013522:74) and then can't be approved. Cash-case settlements and intermediate platform payouts appear in no inbox. | One rule: nothing pending survives a shift end, or everything pending is listed in «للمراجعة النهاردة» with approve and reject that work after the shift ends. |

**Before #1544 (cross-shift collect) is applied**, fix **R1** (its inbox `SSMPDGotMoney.decorate()` is never called in production) and
**R2** (`clinic_finance.cross_shift_collect_settle` exists nowhere, so «سوّيها» always fails). As written it would leave paid patients «owing».

---

## 2. Root causes (why staff keep hitting contradictions)

1. **Money moves at confirmation, not at handover.** Ending a shift only stamps `ended_at`. The cash leaves the book when someone else
   presses «استلمت» / «اعتمد». Everything between those two moments counts the same cash twice: the next shift's opening snapshot
   (fixed by #1553), `cash_limit` (T1), the Wednesday reminder (T10) and the open-drawers card. The proper fix is to post the handover into
   **1119 (نقدية في الطريق)** at «سلّمت» and from 1119 into the receiver at «استلمت».
2. **Three notions of "cash in the drawer"** (register book, shift book, last physical count) are used interchangeably by guards and screens.
3. **Two shift tables** (`clinic_reception.shifts` mirrored to `clinic_finance.shifts`, bridge 20261017044739:205-218). The mirror's
   `status` ignores `ended_at` (R3, R5), and each side has its own difference.
4. **Requests outlive their shift.** Many request types attach to a shift, but `has_pending_shift` checks only some of them, and the
   review inbox lists only some of them.
5. **Sub-ledgers bypassed.** 1142 without employee rows (T2), entity claims on hard-coded 1121 (J2, J5), manual journals allowed on
   accounts that screens compute from operational tables (J10).
6. **Reports read operational tables, the P&L reads the journal** (J3, J4). «بيان الحالات» and revenue-by-doctor will never tie to the P&L
   until they read `net_revenue` minus approved credit notes.

---

## 3. Core shift cycle — state machine and findings F1–F5

**Open.** `clinic_finance_open_shift` / `clinic_booking_shift` / the reception bridge. Until #1553, opening_book was a snapshot of the
register book; from #1553 it is 0 for non-main `collection` registers, platform custody excluded.
**End → main.** `clinic_finance_treasury_command('end_shift')` (20261019001000 wrapper + 20261207100000 platform share). Count by
denominations → `end_counted`, `end_expected = shift_cash()`. If the total is > 0, a pending `treasury_transfers` row goes to the main of the
shift's branch (20261210130000). If the total is 0, the shift goes straight to `submitted` and a case for −expected is opened.
**Main approves** (`transfer_review`). This posts `treasury_transfer_out` on the ended shift, moves it to `submitted` with counted 0, and
opens a cash case when count ≠ expected (the trigger 20261206300000 replaces it with the shift's own difference).
**Main rejects.** The shift stays ended and open; only its cashier can `reopen_end` and recount.
**End → peer / intermediate.** `clinic_finance_peer_handover('request', end_shift)` (20261118160000 + 20261122010000 + 20261123180000 +
platform wrapper). The receiver's «استلمت» posts out/in entries on both shifts and moves the giver to `submitted`. A reject sets the
giver's `ended_at` back to null, so her shift is open again. A zero handover is allowed only to the intermediate (owner 2026-12-13).
**Plain close.** `clinic_finance_close_shift` / bridge `shift_close` set `counted` and `submitted` with no transfer.
**Review.** `clinic_finance_review_shift`: FM, never the cashier. Its difference is `counted − shift_cash()`.

| ID | Severity | Finding | Evidence | Fix | Live check |
|---|---|---|---|---|---|
| F1 | money-wrong | Plain close leaves counted cash in a collection register; after #1553 nobody owes it (Top 10 #2). The peer path itself sends cashiers there: «مفيش كاش تسلّمه؛ اقفل الوردية عادي» (20261118160000:118). | finance-cash.js:173 (shown for own open, not-ended shift with `can_create`); 20261017003349:123-133; 20261017044739:213-216; #1553 trigger `shift_opening_zero` | Guard plain close on `collection` registers | SQL-1 |
| F2 | confusing | 4 formulas for one shift's difference (Top 10 #8). | 20261206300000 `shift_own_difference`; 20261017003349:142,155; 20261019001000 end_shift `difference`; bridge `sh.difference` | `clinic_finance.shift_difference()` everywhere | SQL-2 |
| F3 | blocks work | A rejected handover is fixable only by the giver (`reopen_end` requires `cashier_id = me`). A peer reject silently reopens her shift; if she has left, the shift stays open and her next shift is blocked. | 20261019001000 `reopen_end`; 20261118160000:160-165 | On reject keep the shift ended; the FM records the recount or a cash case | SQL-3 |
| F4 | blocks work | A peer «استلمت» needs the receiver's shift open and not ended. If she ends first, the handover hangs and the giver can only cancel. | 20261118160000:146 | Accept into the receiver's next open shift, or auto-route to the intermediate with a notice | SQL-3 |
| F5 | blocks work (PLAUSIBLE) | The reception bridge's `shift_open` refuses while any earlier shift of that register **or cashier** is not `reviewed`, so a cashier can wait on the FM's review of yesterday. The text exists only in the 20261017 body, so it is live unless the whole bridge was replaced. | 20261017044739:210 | Block only on not-handed-over shifts, not on not-reviewed ones | SQL-4 |

---

## 4. Target daily cash cycle (proposal; mockup only after the owner's OK)

Fewest buttons, one number per screen, nothing pending without an owner.

**Cashier (reception drawer)**
1. **«افتح ورديتي»**: starts at 0, always.
2. During the day only «حصّل» / «رجّع» / «مصروف». The tile shows ONE number: «في درجك دلوقتي».
3. **«سلّم درجي»**: count once by denominations. The destination is pre-selected: the intermediate treasury (Mariam); the main treasury
   only when the intermediate is closed. Pressing it **ends and closes the shift at once**. The cash leaves her book into «في الطريق» (1119).
   A difference opens a «فرق خزينة» for **her** shift only. She is never asked again (#1554).

**Intermediate (Mariam)**
4. One card «تسليمات مستنياكي» → **«استلمت»** (or «استلمت مبلغ تاني» + amount → the difference goes to the giver's case). Money moves from
   1119 into her shift. Nothing is rejected back to someone who went home.
5. Her payouts (doctors / electricity / platforms) are capped by **her own shift's cash, minus anything in transit out**. Every request
   has approve and reject in «للمراجعة النهاردة».
6. **«سلّم للرئيسية»**: the same button as step 3 (all or part). On ending, a leftover is not allowed without a transfer: what she keeps
   stays on an open shift.

**Main custodian**
7. «تسليمات مستنياك» → **«استلمت»**, then the daily **«عدّ الرئيسية»**.

**Finance manager**
8. One inbox: cash cases, settlements, vouchers, payouts, refunds. Each has «اعتمد» / «ارفض». A shortage «على الموظف» creates the
   employee-debt row that payroll shows.

Net change for staff: the cashier goes from about 5 screens and 3 handover paths (main / peer / plain close) to **2 buttons**
(«افتح» / «سلّم»). The receiver gets one button («استلمت»). There are no reopen or recount loops.

---

## 5. Read-only SQL for the main chat

No patient names or phones. Run as-is; each is a single SELECT.

```sql
-- SQL-1 (F1): collection shifts closed by plain close with cash left in the register, last 30 days
select r.name register, a.name cashier, count(*) shifts, sum(s.counted) cash_left
from clinic_finance.shifts s join clinic_finance.registers r on r.id=s.register_id join public.admins a on a.id=s.cashier_id
where r.treasury_kind='collection' and not s.is_main and s.counted>0 and s.ended_at is null and s.closed_at>now()-interval '30 days'
  and not exists(select 1 from clinic_finance.treasury_transfers t where t.from_shift=s.id)
  and not exists(select 1 from clinic_finance.peer_handovers h where h.from_shift=s.id)
group by 1,2 order by 4 desc;

-- SQL-2 (F2): shifts whose cash case amount ≠ the list's difference
select r.name register, a.name cashier, s.opened_at::date day, c.difference case_amount, s.end_counted-s.end_expected list_difference
from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id=c.shift_id join clinic_finance.registers r on r.id=s.register_id
join public.admins a on a.id=s.cashier_id
where s.end_counted is not null and c.difference<>s.end_counted-s.end_expected and s.opened_at>now()-interval '30 days'
order by 3 desc limit 50;

-- SQL-3 (F3/F4): handovers or ended shifts waiting more than 12 hours
select 'peer' kind, h.status, count(*), sum(h.amount) from clinic_finance.peer_handovers h where h.status='pending' and h.created_at<now()-interval '12 hours' group by 1,2
union all
select 'main', t.status, count(*), sum(t.amount) from clinic_finance.treasury_transfers t where t.status='pending' and t.created_at<now()-interval '12 hours' group by 1,2
union all
select 'ended_not_closed', s.status, count(*), sum(s.end_counted) from clinic_finance.shifts s where s.ended_at is not null and s.status='open' and s.ended_at<now()-interval '12 hours' group by 1,2;

-- SQL-4 (F5): cashiers who currently have a non-reviewed older shift
select a.name cashier, count(*) not_reviewed, min(s.opened_at)::date oldest
from clinic_finance.shifts s join public.admins a on a.id=s.cashier_id
where s.status='submitted' and not s.is_main group by 1 order by 2 desc;

-- SQL-5 (T1): registers whose book is negative right now
select r.name, r.treasury_kind, clinic_finance.treasury_balance(r.id) balance
from clinic_finance.registers r where clinic_finance.treasury_balance(r.id)<0;

-- SQL-6 (T2): 1142 balance vs employee-debt rows
select (select coalesce(sum(debit-credit),0) from clinic_finance.lines where account='1142') gl_1142,
       (select count(*) from clinic_finance.cash_cases where settle_kind='shortage_employee' and settle_status='approved') employee_settlements,
       (select coalesce(sum(abs(difference)),0) from clinic_finance.cash_cases where settle_kind='shortage_employee' and settle_status='approved') employee_settled_amount;
```

The slice files add their own SQL for R*, T*, D* and J*. Signatures such as `treasury_balance(uuid)` are from the migrations; if one
errors on the live schema, the main chat should correct the argument rather than guess.

## 6. Caveats

- The insurance-screen RPCs (`insurance_bill_visit`, `insurance_claims_workspace`, `insurance_open_shifts`, `insurance_command`) exist only
  in `supabase/live-capture/20261107_public_b.sql`, so J5 and J6 are only as current as that capture.
- D15 and T3 are PLAUSIBLE and need the live SQL.
- No live function was read: anything hot-fixed directly on the server and not in a migration is not covered.
