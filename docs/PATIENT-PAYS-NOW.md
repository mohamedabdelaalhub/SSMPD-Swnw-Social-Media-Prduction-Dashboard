# «المريض يدفع دلوقتي» from one server function (20261224350000)

Draft, on top of #1778. Item 4 of the readiness report. Nothing is applied.

`clinic_reception.visit_pays_now(visit)` → `to_collect` (what the patient pays now), `waiting` (his part of the services not performed yet),
`invoices` (still due), `payer` (on the entity), `advance` (the part taken before «تنفيذ»). It is built from `visit_to_collect` and
`order_share`, which already existed. Screens get it from `clinic_reception_arrival`: `due` (one visit) and `shares` (the visits on the screen).

| Where the amount was worked out again | Now |
|---|---|
| `reception-got-money.js` (`gross`, `est - credit`) | the server's answer, asked again at the press |
| `reception-owed.js` (`prepayAmount`) | removed; same answer |
| `reception-services.js` («تنفيذ», price after discount) | `SSMPDReceptionLook.orderNet`, the one place that prints a line price |
| `reception-custom-package.js` (total) | `custom_package_total` through the new `quote` action; the list and the approved package use it too |
| `clinic_reception_cross_shift` (server) | `visit_to_collect`; it accepted the full price of a covered service |
| `clinic_reception_collect_review` (server) | a waiting service carries `patient_due` and the entity's part |

- An amount that did not load is never replaced by a guess: no window opens, and a card does not say «مدفوعة ✓».
- `reception-look.js` (`line`) and `reception-execute-all.js` (`netOf`) still print the PRICE of a line. They are not an amount to collect.
- The estimate before «تنفيذ» already equals the invoice since 2026-12-23. The test compares them on random lines so it stays that way.

## Adding a collection window

Ask `clinic_reception_arrival('due', {visit_id})` when the button is pressed and use `to_collect` / `pays_now`. Do not multiply a price in the screen.
