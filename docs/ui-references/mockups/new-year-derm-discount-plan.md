# خصم رأس السنة — الجلدية والتجميل · خطة التنفيذ (تصور فقط، مفيش حاجة اتبنت)

Mockup: `docs/ui-references/mockups/new-year-derm-discount.html` (+ `-p1…p7-*-390.png` / `-1440.png`, `.pdf`).
Owner decision 2026-12-19: «عرض خصومات رأس السنة» 2026-12-19 → 2027-01-15, Sono only, no stacking, doctor share on the
discounted price. Derm/cosmetic («الجلدية والتجميل», «جلديه وتجميل», «نحت وتنسيق القوام»): reception picks UP TO 50% named
«خصم رأس السنة» with a confirmation message. A Candela line on the December pulse offer: choose ONE of the offer price or the %.

## Where the cashier picks it (and why)

The existing discount block `SSMPDReceptionBookingDiscount.enhance()` (`assets/js/reception/reception-booking-discount.js`) is the
only discount picker the desk has, and it is already mounted in all four entry points: «حجز موعد», «حضور بدون ميعاد», ⋯ «خصم على الحجز»
(`openForBooking` → `booking_discount`) and ⋯ «خصم على الزيارة» (`openForVisit` → `order_discount`). A new chip `new_year` in its
`discount_kind` radio row = **tick «خصم» → chip → % → حفظ → تأكيد** inside the booking form itself (no extra window). Booking time is
when the patient hears the price, so it is the fewest-press place; the ⋯ entries cover "forgot at booking". Not the arrival window:
arrival auto-applies the booking discount and has no picker today.

## Server (new migration, additive — `supabase/` untouched in this PR)

1. **Offer window table** `clinic_reception.desk_discount_campaigns(code, label_ar, workspace, valid_from, valid_to, max_percent,
   department_names text[], may_replace_offer boolean)` with one row `('new_year_2027','خصم رأس السنة','sono','2026-12-19','2027-01-15',
   50, {الجلدية والتجميل, جلديه وتجميل, نحت وتنسيق القوام}, true)`. Dates are Cairo days. A table (not constants) so the next season is a row.
2. **`discount_kind` check constraints** (appointments / discount_requests / orders snapshot — every place listing
   `('syndicate','special','vezeeta','family','staff')`) add `'new_year'`.
3. **`clinic_reception.booking_discount_max_for(p_kind)`** → becomes `booking_discount_max_for(p_kind, p_service uuid, p_day date,
   p_workspace text)`: `new_year` returns the campaign cap (50) only when the service's department ∈ list AND day ∈ window AND
   workspace = 'sono'; otherwise raises «خصم رأس السنة للجلدية والتجميل فقط من 19 ديسمبر حتى 15 يناير». Old 1-arg overload stays
   (rule 11) and keeps 30 for everything else. Which day counts: **the visit (arrival) day** — see open question 1.
4. **`set_booking_discount` / `booking_discount` / `book` / `walk_in` / `reschedule` / `order_discount`** accept `new_year` with no
   card/proof/reason; store `discount_campaign = 'new_year_2027'` + label on the appointment and on the order line
   (new nullable column `orders.discount_label`, filled for every kind so receipts/report read one field).
5. **Arrival auto-apply** re-checks the window/department on the arrival day (a booking made 15 Jan for 17 Jan must not get 50%,
   unless the owner says otherwise).
6. **`20261123200000_offer_no_other_discount` guard** (`order_is_offer`, `service_is_offer`): today refuses any desk discount on an
   offer line. Change: when kind = `new_year` and the campaign row has `may_replace_offer`, it does **not** stack — it **swaps**:
   the line is re-priced to the base (non-offer) price, `pricing_evidence.source` becomes `'base'` with
   `replaced_offer = <offer id/label>`, then the % applies to the base. Choosing «سعر عرض النبضات» = today's path, nothing changes.
   For the Candela December pulse offer this covers both shapes: a service priced by an offer list (`pricing_evidence.source='offer'`)
   and a package priced by `clinic_prices.package_offers` (20261216210000) — the package case needs the template price swapped too
   (or: exclude packages, open question 3).
7. **No stacking** stays enforced: one discount per visit (existing), plus refuse `new_year` when the payer is insurance / contract /
   union, on entitlement/package lines, with a pending/approved «خصم استثنائي» (20261214170000) and with «نفس خصم الزيارة»
   copying it to a non-derm line (visit_same_discount must skip lines outside the department list).
8. **Doctor share**: no change — `fee_rate` already runs on the net after `orders.discount`.
9. **Usage report**: new read RPC `clinic_reception.report_campaign_discounts(p_code)` over orders with `discount_campaign` set →
   count, total discount, avg %, by department, by cashier (audit actor of the discount), and how many replaced an offer. Read
   access = same people who see the discount reports today (super admin / GM / FM).
10. Audit: every `new_year` save writes `clinic_reception.audit` with percent, base price, replaced offer (if any).

## Screens that change

- `reception-booking-discount.js`: chip `new_year` (only when service dept ∈ list, today ∈ window, workspace sono — read from a
  small `campaigns` array added to the reception snapshot), presets 25/30/40/50, `KMAX.new_year = 50`, hint text, the confirmation
  window «تأكد من نسبة خصم رأس السنة في الجلدية والتجميل» (✕ + رجوع + «تأكيد الخصم»), and on an offer line `offerGate` shows the
  two-option choice card instead of disabling «خصم».
- `reception-payer-kind.js`: `new_year` hidden when payer ≠ cash.
- Receipt / visit paper (`swnw-print.js` callers): discount line shows `discount_label` («خصم رأس السنة 40٪») — the line exists.
- New small report card under the reception/discount reports.
- Help articles (rule 6): `assets/help/articles/reception-new-year-discount.json`.

## Tests needed

- SQL rollback test: cap 50 inside window/dept/sono; 51 refused; non-derm refused; 2027-01-16 refused; non-sono refused; offer line
  swap gives base×(1−p) and no stacking; second discount refused; doctor fee on net; report counts.
- DOM tests (rule 9, live workspace, reception role): chip visible/hidden by dept & date (fake clock), presets, confirm window ✕ /
  رجوع / تأكيد, choice card exactly one selectable, the existing kinds unchanged after the window.
- `tests/english-digits-guard.cjs`, layout-check at 390/1440.

## Open questions for the owner

1. Which date counts — booking day or visit day? (proposal: the visit day must be ≤ 15 Jan.)
2. Does `new_year` replace a Candela **package** offer too, or only per-session/pulse lines?
3. Does «نفس خصم الزيارة» copy «خصم رأس السنة» to the patient's other derm services on the same visit (yes for derm only?).
4. Any approval needed above a threshold (e.g. 50% needs a supervisor), or the cashier alone up to 50%?
5. Is the confirmation message once per save, or once per service line when several derm lines are discounted?
