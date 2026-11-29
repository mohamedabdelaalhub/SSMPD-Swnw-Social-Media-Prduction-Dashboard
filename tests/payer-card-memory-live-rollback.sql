-- Live dry run of 20261129220000_payer_card_memory. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129220000_payer_card_memory.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129220000_payer_card_memory.rollback.sql)" -f tests/payer-card-memory-live-rollback.sql
-- Shows how many patients / contracts would get a pre-filled card (counts only — no names, no card numbers), runs the RPC as a real
-- reception user for one such patient (shape only), proves nothing is written, and that the rollback drops the function.
begin;
create temp table pcm_before as select count(*) n, max(coalesce(payer_at, starts_at)) last from clinic_reception.appointments;
:body
select 'patients × contracts with a remembered card' part, count(*) from (
  select distinct workspace_id, patient_id, payer_contract_id from clinic_reception.appointments
   where payer_kind = 'contract' and payer_contract_id is not null and btrim(coalesce(payer_coupon_no, '')) <> '' and payer_coverage_percent is not null) x;
do $$ declare a record; u uuid; r jsonb; begin
  select ap.workspace_id, ap.patient_id into a from clinic_reception.appointments ap
   where ap.payer_kind = 'contract' and btrim(coalesce(ap.payer_coupon_no, '')) <> '' and ap.payer_coverage_percent is not null order by ap.payer_at desc nulls last limit 1;
  if a.patient_id is null then raise notice 'no contract booking with a card yet — RPC shape not checked'; return; end if;
  select ad.user_id into u from public.admins ad where ad.active and ad.user_id is not null and ad.role = 'reception' order by ad.created_at limit 1;
  if u is null then raise notice 'no active reception account'; return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  execute 'set local role authenticated';
  r := public.clinic_reception_payer_last_cards(a.workspace_id, a.patient_id);
  execute 'reset role';
  raise notice 'as reception: % contract(s); keys per entry: %', (select count(*) from jsonb_object_keys(r)),
    (select string_agg(k, ',' order by k) from jsonb_object_keys((select v from jsonb_each(r) e(kk, v) limit 1)) k);
end $$;
select 'nothing written' part, (select n from pcm_before) = (select count(*) from clinic_reception.appointments) ok;
:rb
select 'after rollback' part, to_regprocedure('public.clinic_reception_payer_last_cards(uuid,uuid)') is null gone;
rollback;
