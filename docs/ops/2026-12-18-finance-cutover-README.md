# الإقفال التجريبي — 2026-12-18 (Finance 5)

The owner approved it in main chat 10: «موافق على الإقفال التجريبي باقتراحاتك». Nothing is deleted.

## Order on the server
1. **Backup first.** This dumps the three schemas. It prints no secret. Use the database container's own `postgres` login:
   ```bash
   mkdir -p ~/claude-work/backups
   docker exec -i supabase-db pg_dump -U postgres -d postgres --no-owner -Fc \
     -n clinic_finance -n clinic_reception -n clinic_people > ~/claude-work/backups/finance-cutover-before-20261218.dump
   ls -lh ~/claude-work/backups/finance-cutover-before-20261218.dump   # must be > 0 bytes
   ```
   If the container has another name, use `docker ps --format '{{.Names}}' | grep -i db` to find it.
2. Apply the migrations `20261218010000_shift_opening_zero.sql` and `20261218020000_shift_auto_review.sql` (#1553). Run their live dry-runs first.
3. `docs/ops/2026-12-18-finance-cutover-close.sql` as shipped. This is the dry-run: it ends with ROLLBACK. Read every result table.
4. Change the last line to `commit;` and run it again. Only do this with the owner's words.
5. To undo: `docs/ops/2026-12-18-finance-cutover-reverse.sql`, dry-run first, then COMMIT. It is entry-based and restores rows from their saved before-images.

## What the close does
- **Inboxes.** Every `status = 'pending'` row is closed to `cancelled`, or to `rejected` where the table has no `cancelled`. This covers every table in clinic_finance / clinic_reception / clinic_people whose status CHECK has `pending`: peer handovers, treasury transfers, requests, business requests, drawer requests, signature requests, supplier actions, doctor payouts, desk payout reviews, instapay deposits, month-end settlements, reception requests, discount requests, handover asks, cross-shift collects, and so on. The dry-run prints the exact list and counts. Skipped as master data: contracts, agreements, templates, consents, cutovers.
- **Registers.** Every register book goes to 0, the main treasury included. Each register gets one entry on its latest shift (`treasury_transfer_out` or `treasury_binding` ↔ 3199).
- **Shifts.** Every finance and reception shift becomes `reviewed`. Open cash cases are decided «اتقفل من غير قيد». A pending settlement becomes `rejected`.
- **Ledger.** One «قيد إقفال تجريبي» (`manual_reversal`) moves every remaining balance to 3199, except these:
  - 2111: −26,507 (El-Sawy)
  - 2112: −3,855 (platform offset)
  - 2151: the unused funded part of live active packages, so they stay usable
  - 2120: doctor dues, kept while the switch `keep_doctor_dues` is `true`
- **Checks after the close:** registers, trial balance, non-zero accounts with the reason each is kept, open shifts, anything still pending, the count of usable packages, and the undo inventory.

## What it does NOT do (say this to the owner)
- **Reception patient balances still show.** The reception screens compute «عليه / ليه» from the reception invoices, allocations and credits, not from the ledger. After the close the ledger says 1122/2150 = 0, but a patient screen can still show trial-period dues or credit until the reception side gets a cut-over date filter. That is Reception 2's piece, and I review its money side.
- **Document and receipt numbers are not reset.**
- **The dump is the only way to undo a direct data edit** made after the close. The close itself is reversible by the reverse script.
