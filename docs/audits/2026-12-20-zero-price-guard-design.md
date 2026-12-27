# Zero-price guard for billable supplies — design only (no build)

Status: **design, waiting for the owner's word.** No migration in this PR.

## How a price becomes 0 today
1. `clinic_reception.sync_stock` recomputes
   `sale_price = round(greatest(highest_cost, max(lot unit_cost)) * (1 + markup/100), 2)`.
   An item with no lots (or cost 0) and no fixed price gets **0.00**.
2. `clinic_reception.mirror_item_price()` (trigger `reception_item_price_bridge`) then copies that 0
   back to `public.inventory_items.current_sale_price`, overwriting a good price.
3. `clinic_reception.item_billable()`: for a service that is not «شاملة», billable is
   `sale_price > 0` — so a 0-price supply is **silently not charged** to the patient (no error, no trace).

## Line 1 — never write 0 for a billable item
- In `sync_stock` (anchored patch): for items with `patient_billable` (or `pricing_kind='fixed'`),
  if the computed price is 0 keep the current `sale_price`.
- In `mirror_item_price()`: do not copy a new price of 0 (or null) over a non-zero
  `current_sale_price`; log it to a small table `clinic_reception.price_zero_events(item_id, at, source)`.

## Line 2 — refuse billing at 0.00
- When a supply is executed/added to the visit and the item is patient-billable
  (`service_billing.billable` true, or «غير شاملة» with `patient_billable`), but `sale_price` is 0 or null:
  refuse with «سعر الصنف غير محدد — راجع المخزن».
- `item_billable()` keeps its current answer for truly free items (`patient_billable=false`, explicit
  `service_billing.billable=false`) — only billable-but-unpriced items are stopped.

## Line 3 — «أصناف بدون سعر» list
- Read-only RPC `public.inventory_items_without_price()` for the inventory manager / super admin:
  billable items with price 0/null, last cost, last zero event.
- Shown as a card in the inventory screen + a row in the orange inbox for the inventory manager
  (no approve button — link to the pricing screen).

## Before building
Run the read-only probe `tests/reception-zero-price-probe-readonly.sql`
(branch `claude/zero-price-probe`) on live to count affected items and visits; the owner decides
whether past 0-charged visits are reviewed.

## Tests (when built)
PGlite: sync keeps price, mirror refuses 0, billing at 0 refused for billable, free item still free,
list RPC role gates. Live rollback on throwaway items.

## Rollback
Restore saved bodies of `sync_stock`, `mirror_item_price`, the execute path; drop the new RPC/table.
