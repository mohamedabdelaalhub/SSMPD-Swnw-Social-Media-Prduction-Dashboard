-- Rollback of supabase/migrations/20261210200000_claim_admin_fee_used_contract.sql: puts back the one line it changed (the latest-
-- started contract of the claim's entity wins again). Refused unless the patched line is found exactly once. Idempotent.
begin;
do $rb$
declare fn regprocedure := to_regprocedure('clinic_reception.claim_admin_fee(uuid)'); src text; n int;
  old_line constant text := '   order by k.start_date desc limit 1;';
  new_line constant text := '   order by coalesce(k.id = (select qe.external_contract_id from clinic_reception.claims qc join clinic_reception.invoices qi on qi.id = qc.invoice_id join clinic_reception.order_quotes qq on qq.order_id = qi.order_id join clinic_reception.entity_contracts qe on qe.id = qq.contract_id where qc.id = p_claim), false) desc, k.start_date desc limit 1;';
begin
  if fn is null then raise exception 'clinic_reception.claim_admin_fee is missing'; end if;
  select prosrc into src from pg_proc where oid = fn;
  if position(new_line in src) = 0 then raise notice 'claim_admin_fee is not patched, nothing to do'; return; end if;
  n := (length(src) - length(replace(src, new_line, ''))) / length(new_line);
  if n <> 1 then raise exception 'patched line found % times; refusing', n; end if;
  execute format('create or replace function clinic_reception.claim_admin_fee(p_claim uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as %L',
                 replace(src, new_line, old_line));
end $rb$;
revoke all on function clinic_reception.claim_admin_fee(uuid) from public, anon;
grant execute on function clinic_reception.claim_admin_fee(uuid) to authenticated;
commit;
