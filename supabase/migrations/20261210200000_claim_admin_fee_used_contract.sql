-- claim_admin_fee: take the admin fee of the contract the claim was actually made on (owner 2026-12-10, main chat 8, on
-- «نقابة الصحفيين الاجل لازم ب جواب تحويل وكارنيه ساري سجله من اكتوبر ٢٠٢٦»: the syndicate has a CASH contract (no admin fee,
-- from 2026-11-30) and a DEFERRED one (admin fee 5 %, from 2026-10-01); picking "the latest-started contract of the entity" would
-- give its claims the cash contract's 0 %).
-- The function keeps the same candidate contracts (the claim entity's contracts, active / expired, valid on the invoice day) and the
-- same fallback order (latest start first); it only puts FIRST the contract the claim's order was quoted on — order_quotes.contract_id
-- → clinic_reception.entity_contracts.external_contract_id (written by clinic_reception.payer_quote from the booking's
-- payer_contract_id). An entity with ONE contract has one candidate, so its result cannot change; a claim with no quoted order
-- (package / installment invoice) keeps the old order.
-- Anchored one-line patch of the live body (20261127330000), refused unless the anchor is found exactly once. Idempotent.
-- Rollback: supabase/rollbacks/20261210200000_claim_admin_fee_used_contract.rollback.sql
begin;
do $mig$
declare fn regprocedure := to_regprocedure('clinic_reception.claim_admin_fee(uuid)'); src text; n int;
  old_line constant text := '   order by k.start_date desc limit 1;';
  new_line constant text := '   order by coalesce(k.id = (select qe.external_contract_id from clinic_reception.claims qc join clinic_reception.invoices qi on qi.id = qc.invoice_id join clinic_reception.order_quotes qq on qq.order_id = qi.order_id join clinic_reception.entity_contracts qe on qe.id = qq.contract_id where qc.id = p_claim), false) desc, k.start_date desc limit 1;';
begin
  if fn is null then raise exception 'clinic_reception.claim_admin_fee is missing'; end if;
  select prosrc into src from pg_proc where oid = fn;
  if position(new_line in src) > 0 then raise notice 'claim_admin_fee already patched, nothing to do'; return; end if;
  n := (length(src) - length(replace(src, old_line, ''))) / length(old_line);
  if n <> 1 then raise exception 'anchor found % times in clinic_reception.claim_admin_fee (md5 %); refusing to patch', n, md5(src); end if;
  execute format('create or replace function clinic_reception.claim_admin_fee(p_claim uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as %L',
                 replace(src, old_line, new_line));
  raise notice 'claim_admin_fee patched: % -> %', md5(src), (select md5(prosrc) from pg_proc where oid = fn);
end $mig$;
revoke all on function clinic_reception.claim_admin_fee(uuid) from public, anon;
grant execute on function clinic_reception.claim_admin_fee(uuid) to authenticated;
commit;
