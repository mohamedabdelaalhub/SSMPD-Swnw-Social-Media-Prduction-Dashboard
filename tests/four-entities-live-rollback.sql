-- Live dry run of 20261201020000_four_entities. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261201020000_four_entities.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261201020000_four_entities.rollback.sql)" -f tests/four-entities-live-rollback.sql
-- Prints one table: step | ok | detail. Steps 5–6 answer «what happens to a patient of these entities today»: the contracts are
-- activated ONLY inside a savepoint, the server price is asked for one lab service per entity, and a real reception member asks the
-- booking form for its contract list — then the savepoint is rolled back.
begin;
create temp table fe_r(n int, step text, ok boolean, detail text);
create temp table fe_e0 as select id, name, category from public.contracting_entities;
create temp table fe_k0 as select id, entity_id, status, start_date, end_date, booking_billing_kind from public.contracting_entity_contracts;
create temp table fe_r0 as select * from clinic_prices.contract_price_rules;
create or replace function pg_temp.fe_key(t text) returns text language sql immutable as $f$ select regexp_replace(lower(translate(t, 'أإآةى', 'اااهي')), '\s+', '', 'g') $f$;
insert into fe_r select 1, 'before: none of the four / nothing similar on live', count(*) = 0,
  coalesce(string_agg(name, '، '), 'none') from public.contracting_entities where lower(translate(name, 'أإآةى', 'اااهي')) ~ '(عنايه|enaya|لميتلس|limitless|selektiv|سيلكت|سليكت)';
:body
insert into fe_r select 2, 'entities + negotiating contracts (must be 4)', count(*) = 4 and bool_and(k.status = 'negotiating'),
  string_agg(e.name || ' [' || e.category || ', ' || k.booking_billing_kind || ', ' || k.start_date || ' → ' || coalesce(k.end_date::text, '—') || ']', ' · ' order by e.name)
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
 where pg_temp.fe_key(e.name) in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
insert into fe_r select 3, 'rules: 7 per entity on the right list (must be 28)', count(*) = 28,
  string_agg(distinct e.name || ' → ' || l.name || ' (' || l.status || ') ' || r.adjust_percent::int || '%', ' · ')
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id
  join clinic_prices.contract_price_rules r on r.contract_id = k.id join clinic_prices.lists l on l.id = r.source_list_id
 where pg_temp.fe_key(e.name) in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
insert into fe_r select 4, 'other entities / contracts / rules unchanged (must be t)',
  not exists (select 1 from fe_e0 o join public.contracting_entities e on e.id = o.id where (e.name, e.category) is distinct from (o.name, o.category))
  and not exists (select 1 from fe_k0 o join public.contracting_entity_contracts c on c.id = o.id where (c.status, c.start_date, c.end_date, c.booking_billing_kind) is distinct from (o.status, o.start_date, o.end_date, o.booking_billing_kind))
  and not exists ((select * from clinic_prices.contract_price_rules where contract_id in (select id from fe_k0)) except select * from fe_r0)
  and not exists (select * from fe_r0 except select * from clinic_prices.contract_price_rules where contract_id in (select id from fe_k0)), '';
-- what happens today, if the contracts were activated (inside a savepoint only)
create or replace function pg_temp.fe_try(p_service uuid, p_base numeric, p_contract uuid) returns text language plpgsql as $f$
begin return (clinic_prices.resolve(p_service, p_base, current_date, p_contract))->>'price'; exception when others then return 'refused: ' || sqlerrm; end $f$;
savepoint fe_act;
update public.contracting_entity_contracts k set status = 'active', start_date = least(k.start_date, current_date) from public.contracting_entities e
 where e.id = k.entity_id and pg_temp.fe_key(e.name) in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
create temp table fe_svc as select s.id, s.name, s.base_price from public.pricing_services s
  where s.active and s.booking_enabled and clinic_prices.service_group(s.id) = 'lab'
    and exists (select 1 from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id where i.service_id = s.id and l.name = 'لائحة نقابة الأطباء 2026')
  order by s.name limit 1;
create temp table fe_price as select e.name entity, sv.name service, pg_temp.fe_try(sv.id, sv.base_price, k.id) price,
  (select i.fixed_price from clinic_prices.items i join clinic_prices.contract_price_rules r on r.source_list_id = i.list_id
    where r.contract_id = k.id and r.group_code = 'lab' and i.service_id = sv.id) list_price
  from public.contracting_entities e join public.contracting_entity_contracts k on k.entity_id = e.id cross join fe_svc sv
 where pg_temp.fe_key(e.name) in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
do $$ declare ws uuid; rec uuid; opts jsonb; names text; begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc, w.id limit 1;
  select ad.user_id into rec from public.admins ad join clinic_reception.members m on m.admin_id = ad.id and m.workspace_id = ws
   where ad.active and ad.user_id is not null and 'book' = any(m.capabilities) order by (ad.role = 'reception') desc, ad.created_at limit 1;
  if rec is null then perform set_config('fe.opts', 'did not run: no reception member', true); return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec::text, true);
  execute 'set local role authenticated';
  begin opts := public.clinic_reception_payer_options(ws, null, null);
    select string_agg(x->>'entity_name', '، ') into names from jsonb_array_elements(opts->'contracts') x
     where pg_temp.fe_key(x->>'entity_name') in ('عنايهenaya', 'عنايهمصر', 'لميتلسكير', 'selektiv');
    perform set_config('fe.opts', 'listed: ' || coalesce(names, 'none of the four'), true);
  exception when others then perform set_config('fe.opts', 'error: ' || sqlerrm, true); end;
  execute 'reset role';
end $$;
-- keep the answers in psql variables: everything created inside the savepoint is undone with it
select coalesce(string_agg(entity || ' / ' || service || ': ' || coalesce(price, '-') || ' (list price ' || coalesce(list_price::text, 'none') || ')', ' · ' order by entity), 'no lab service on the 2026 list') fe_prices
  from fe_price \gset
select coalesce(current_setting('fe.opts', true), 'did not run') fe_opts \gset
rollback to savepoint fe_act;
insert into fe_r values (5, 'server price IF activated (one lab service)', null, :'fe_prices');
insert into fe_r values (6, 'reception booking form IF activated (clinic_reception_payer_options, real member)', null, :'fe_opts');
create temp table fe_a as select count(*) n from clinic_prices.rule_audit where details->>'migration' = '20261201020000';
:body
insert into fe_r select 7, 're-run is a no-op', (select count(*) from clinic_prices.rule_audit where details->>'migration' = '20261201020000') = (select n from fe_a), '';
:rb
insert into fe_r select 8, 'rollback: entities, contracts, rules restored',
  not exists (select id, name, category from public.contracting_entities except select * from fe_e0)
  and not exists (select id, entity_id, status, start_date, end_date, booking_billing_kind from public.contracting_entity_contracts except select * from fe_k0)
  and not exists (select * from clinic_prices.contract_price_rules except select * from fe_r0) and not exists (select * from fe_r0 except select * from clinic_prices.contract_price_rules)
  and not exists (select 1 from clinic_prices.rule_audit where details->>'migration' = '20261201020000'), '';
select n, step, ok, detail from fe_r order by n, step;
rollback;
