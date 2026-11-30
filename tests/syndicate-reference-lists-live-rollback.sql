-- Live dry run of the syndicate reference-list imports: 20261130040000 (shares schema, no-op if applied) → 20261130050000 (A0) →
-- 2026 → 2025 → 2024 → 2023, a second run of each (must be a no-op), then every rollback in reverse. Ends in ROLLBACK: nothing is kept.
-- Run (S = sed '/^begin;$/d;/^commit;$/d'):
--   psql -v ON_ERROR_STOP=1 \
--     -v shares="$(S supabase/migrations/20261130040000_list_member_shares.sql)" -v a0="$(S supabase/migrations/20261130050000_syndicate_empty_drafts_rename.sql)" \
--     -v m26="$(S supabase/migrations/20261130060000_syndicate_reference_2026.sql)" -v m25="$(S supabase/migrations/20261130070000_syndicate_reference_2025.sql)" \
--     -v m24="$(S supabase/migrations/20261130080000_syndicate_reference_2024.sql)" -v m23="$(S supabase/migrations/20261130090000_syndicate_reference_2023.sql)" \
--     -v r26="$(S supabase/rollbacks/20261130060000_syndicate_reference_2026.rollback.sql)" -v r25="$(S supabase/rollbacks/20261130070000_syndicate_reference_2025.rollback.sql)" \
--     -v r24="$(S supabase/rollbacks/20261130080000_syndicate_reference_2024.rollback.sql)" -v r23="$(S supabase/rollbacks/20261130090000_syndicate_reference_2023.rollback.sql)" \
--     -v ra0="$(S supabase/rollbacks/20261130050000_syndicate_empty_drafts_rename.rollback.sql)" \
--     -f tests/syndicate-reference-lists-live-rollback.sql
begin;
:shares
create temp table srl_l0 as select id, name, notes, status from clinic_prices.lists;
create temp table srl_c0 as select (select count(*) from clinic_prices.items) items, (select count(*) from clinic_prices.batches) batches,
  (select count(*) from clinic_prices.sections) sections, (select count(*) from clinic_prices.list_editors) editors,
  (select count(*) from clinic_prices.audit) audit, (select count(*) from clinic_prices.list_member_shares) shares,
  (select count(*) from clinic_prices.aliases) aliases, (select count(*) from clinic_prices.contract_price_rules) rules;
select 'before: syndicate-named lists' part, name, list_kind, status, contract_id is not null has_contract,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) items from clinic_prices.lists l
 where deleted_at is null and translate(name, 'أإآة', 'اااه') like '%نقابه الاطباء%' order by name;
:a0
:m26
:m25
:m24
:m23
select 'after: imported list' part, l.name, l.status, l.list_kind, l.contract_id is null no_contract,
       (a.details->>'lines')::int lines, (a.details->>'linked_by_code')::int by_code, (a.details->>'linked_by_name')::int by_name,
       (a.details->>'open')::int open, (a.details->>'ambiguous_names')::int ambiguous, (a.details->>'same_service_twice')::int same_service,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) items, (a.details->>'shares')::int shares,
       (select count(*) from clinic_prices.list_editors e where e.list_id = l.id) editors,
       (select b.status from clinic_prices.batches b where b.list_id = l.id) batch
  from clinic_prices.audit a join clinic_prices.lists l on l.id = a.list_id where a.action = 'syndicate_import' order by l.name;
select 'after: A0 renamed' part, details->>'old_name' old_name, details->>'new_name' new_name from clinic_prices.audit where action = 'rename_empty_draft' and details->>'migration' = '20261130050000';
select 'items = confirmed batch rows (must be t)' part, l.name,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) = (select count(*) from clinic_prices.batches b, jsonb_array_elements(b.rows) x where b.list_id = l.id and (x->>'confirmed')::boolean) ok
  from clinic_prices.audit a join clinic_prices.lists l on l.id = a.list_id where a.action = 'syndicate_import' order by 2;
select 'rule matcher: exactly one no-contract list per year (must be 1)' part, y, count(*) from generate_series(2023, 2026) y
  join clinic_prices.lists l on l.deleted_at is null and l.contract_id is null and translate(l.name, 'أإآ', 'ااا') ilike '%نقابة الاطباء%' and l.name ~ ('(^|[^0-9])' || y || '([^0-9/]|$)')
 group by 2 order by 2;
select 'sample linked' part, l.name list, i.external_code code, left(i.external_name, 45) line, left(s.name, 40) service, i.fixed_price, i.source_ref->>'linked_by' how
  from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id join public.pricing_services s on s.id = i.service_id
 where i.source_ref->>'migration' in ('20261130060000') order by random() limit 12;
select 'sample open' part, l.name list, x->>'category' section, x->>'code' code, left(x->>'name', 60) line, x->>'price' price
  from clinic_prices.batches b join clinic_prices.lists l on l.id = b.list_id, jsonb_array_elements(b.rows) x
 where b.filename like 'syndicate-2026%' and not (x->>'confirmed')::boolean order by random() limit 12;
select 'shares sample' part, l.name, m.external_code, left(m.external_name, 40) line, m.total, m.member_share, m.parents_share
  from clinic_prices.list_member_shares m join clinic_prices.lists l on l.id = m.list_id where m.external_code in ('5804', '4009', '3117') order by 2, 3;
select 'no price change: contract rules / aliases untouched (must be t)' part,
       (select count(*) from clinic_prices.contract_price_rules) = (select rules from srl_c0) and (select count(*) from clinic_prices.aliases) = (select aliases from srl_c0) ok;
select 'other lists unchanged (must be 0)' part, count(*) from srl_l0 o join clinic_prices.lists l on l.id = o.id
 where (l.name, l.notes, l.status) is distinct from (o.name, o.notes, o.status)
   and o.id not in (select list_id from clinic_prices.audit where action = 'rename_empty_draft');
create temp table srl_a as select count(*) n from clinic_prices.audit;
:a0
:m26
:m25
:m24
:m23
select 're-run is a no-op (must be t)' part, (select count(*) from clinic_prices.audit) = (select n from srl_a) ok;
:r23
:r24
:r25
:r26
:ra0
select 'rollback: counts restored (must be t)' part,
       (select count(*) from clinic_prices.items) = c.items and (select count(*) from clinic_prices.batches) = c.batches and (select count(*) from clinic_prices.sections) = c.sections
       and (select count(*) from clinic_prices.list_editors) = c.editors and (select count(*) from clinic_prices.audit) = c.audit and (select count(*) from clinic_prices.list_member_shares) = c.shares ok
  from srl_c0 c;
select 'rollback: lists restored (must be t)' part, not exists (select id, name, notes, status from clinic_prices.lists except select * from srl_l0)
  and not exists (select * from srl_l0 except select id, name, notes, status from clinic_prices.lists) ok;
rollback;
