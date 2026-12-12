-- Rollback for 20261212990000_rcm_pin_live_objects.sql — intentionally a NO-OP.
-- Every object the migration declares already existed LIVE before it (owner data: insurance_plans/rules, plan links, claim columns).
-- The migration changed nothing there, so there is nothing to undo, and dropping them would destroy live structure other RPCs
-- (insurance_quote, insurance_bill_visit, entity_claim_*) depend on. Reverting = removing the migration file from the repo only.
select 'rcm_pin_live_objects: no-op rollback (migration changed nothing on live)' as note;
