-- Live dry run of 20261201030000_payer_price_rules. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261201030000_payer_price_rules.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261201030000_payer_price_rules.rollback.sql)" -f tests/payer-price-rules-live-rollback.sql
-- Rule 9 as a real account: every booking-form read is public.clinic_reception_payer_options called AS a real reception member of the
-- live workspace, for one consultation, one lab and one radiology service. Prints one table: step | ok | detail.
--   * before vs after on the real state: every contract the form listed before keeps exactly its price / blocked flag;
--     contracts newly listed (active contracts that only have group rules) show their rule price;
--   * inside a savepoint: the rule contracts are activated (التجاريين, ميد كارد, ميدي كونسلت, نقابة الصحفيين, …) and one TEST contract with
--     rules on the DRAFT «لائحة نقابة الأطباء 2026» is added — the form must price the first from their rules and grey the test one out;
--   * re-run, rollback.
begin;
create temp table pr_r(n int, step text, ok boolean, detail text);
create or replace function pg_temp.pr_opts(ws uuid, rec uuid, svc uuid) returns jsonb language plpgsql as $f$
declare o jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec::text, true);
  execute 'set local role authenticated';
  begin o := public.clinic_reception_payer_options(ws, svc, null); exception when others then o := jsonb_build_object('error', sqlerrm); end;
  execute 'reset role';
  return o;
end $f$;
create temp table pr_ctx as
  select w.id ws,
         (select ad.user_id from public.admins ad join clinic_reception.members m on m.admin_id = ad.id and m.workspace_id = w.id
           where ad.active and ad.user_id is not null and 'book' = any(m.capabilities) order by (ad.role = 'reception') desc, ad.created_at limit 1) rec
    from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc, w.id limit 1;
create temp table pr_svc as
  select distinct on (g) g, s.id, s.name, s.price from (
    select s.*, clinic_prices.service_group(nullif(to_jsonb(s)->>'pricing_service_id', '')::uuid) g from clinic_reception.services s, pr_ctx c
     where s.workspace_id = c.ws and s.active) s
   where g in ('consult', 'lab', 'radiology') order by g, s.name;
create or replace function pg_temp.pr_snapshot() returns table(svc uuid, contract_id uuid, entity text, price numeric, blocked boolean, list_name text) language sql as $f$
  select v.id, (x->>'contract_id')::uuid, x->>'entity_name', nullif(x->>'price', '')::numeric, coalesce((x->>'blocked')::boolean, false), x->>'list_name'
    from pr_svc v, pr_ctx c, jsonb_array_elements(pg_temp.pr_opts(c.ws, c.rec, v.id)->'contracts') x $f$;
insert into pr_r select 0, 'context', (select rec from pr_ctx) is not null and (select count(*) from pr_svc) > 0,
  'live workspace ' || coalesce((select ws::text from pr_ctx), 'none') || ', reception member ' || case when (select rec from pr_ctx) is null then 'NONE' else 'found' end
  || ', services: ' || coalesce((select string_agg(g || ' = ' || name || ' (' || price || ')', ' · ') from pr_svc), 'none');
create temp table pr_before as select * from pg_temp.pr_snapshot();
:body
create temp table pr_after as select * from pg_temp.pr_snapshot();
insert into pr_r select 1, 'contracts listed before keep the same price / blocked (must be t)',
  not exists (select 1 from pr_before b left join pr_after a on a.svc = b.svc and a.contract_id = b.contract_id
               where a.contract_id is null or a.price is distinct from b.price or a.blocked is distinct from b.blocked),
  (select count(*) from pr_before) || ' contract×service rows before; changed: ' ||
  coalesce((select string_agg(b.entity || ' ' || coalesce(b.price::text, '-') || '→' || coalesce(a.price::text, 'gone'), ', ') from pr_before b left join pr_after a on a.svc = b.svc and a.contract_id = b.contract_id
             where a.contract_id is null or a.price is distinct from b.price or a.blocked is distinct from b.blocked), 'none');
insert into pr_r select 2, 'newly listed today (active contracts with rules only)', null,
  coalesce((select string_agg(a.entity || ' / ' || v.g || ': ' || coalesce(a.price::text, 'محجوبة') || ' [' || coalesce(a.list_name, '') || ']', ' · ' order by a.entity, v.g)
              from pr_after a join pr_svc v on v.id = a.svc where not exists (select 1 from pr_before b where b.svc = a.svc and b.contract_id = a.contract_id)), 'none (no rule-only contract is active on live yet)');
-- inside a savepoint: activate the rule contracts + one TEST contract whose rules point at the DRAFT syndicate 2026 list
savepoint pr_act;
update public.contracting_entity_contracts k set status = 'active', start_date = least(k.start_date, current_date)
 where k.status in ('active', 'negotiating') and exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = k.id)
   and not exists (select 1 from clinic_prices.lists l where l.contract_id = k.id and l.status = 'active');
do $$ declare eid uuid; kid uuid; lid uuid; actor uuid := (select id from public.admins where active and role = 'super_admin' order by created_at limit 1); begin
  select id into lid from clinic_prices.lists where name = 'لائحة نقابة الأطباء 2026' and contract_id is null and deleted_at is null;
  if lid is null then return; end if;
  insert into public.contracting_entities(name, entity_type, category, created_by) values ('اختبار — جهة على لايحة مسودة', 'other', 'insurance', actor) returning id into eid;
  insert into public.contracting_entity_contracts(entity_id, start_date, status, booking_billing_kind, created_by) values (eid, current_date, 'active', 'insurer', actor) returning id into kid;
  insert into clinic_prices.contract_price_rules(contract_id, group_code, source, source_list_id, adjust_percent, rounding, notes, created_by)
  select kid, g, 'list', lid, 0, 1, 'dry run', actor from unnest(array['consult','lab','radiology','clinics','emergency','dental','physio']) g;
end $$;
create or replace function pg_temp.pr_direct(p_svc uuid, p_contract uuid) returns text language plpgsql as $f$
declare s record; begin
  select nullif(to_jsonb(x)->>'pricing_service_id', '')::uuid psid, x.price into s from clinic_reception.services x where x.id = p_svc;
  return clinic_prices.resolve_contract_rules(s.psid, s.price, current_date, p_contract)->>'price';
exception when others then return null; end $f$;
create temp table pr_act as select a.*, v.g, pg_temp.pr_direct(a.svc, a.contract_id) direct
  from pg_temp.pr_snapshot() a join pr_svc v on v.id = a.svc
 where exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = a.contract_id)
   and not exists (select 1 from clinic_prices.lists l where l.contract_id = a.contract_id and l.status = 'active');
select coalesce(string_agg(entity || ' / ' || g || ': ' || case when blocked then 'محجوبة' else price::text end || ' [' || coalesce(list_name, '') || ']', ' · ' order by entity, g), 'none') pr_listed,
       coalesce(bool_and(case when blocked then direct is null else price = round(direct::numeric, 2) end) filter (where entity not like 'اختبار%'), false) pr_price_ok,
       coalesce(bool_and(blocked) filter (where entity like 'اختبار%'), false) pr_draft_blocked,
       count(*) filter (where entity not like 'اختبار%') pr_rule_rows
  from pr_act \gset
rollback to savepoint pr_act;
insert into pr_r values (3, 'IF activated: rule contracts priced from their rules (= the resolver, must be t)', :'pr_price_ok'::boolean and :'pr_rule_rows'::int > 0, :'pr_listed');
insert into pr_r values (4, 'IF activated: contract on a DRAFT list shows «محجوبة» (must be t)', :'pr_draft_blocked'::boolean, 'test contract on «لائحة نقابة الأطباء 2026» (draft)');
create temp table pr_a as select md5(prosrc) h from pg_proc where oid = 'clinic_reception.payer_price(uuid,uuid,date)'::regprocedure;
:body
insert into pr_r select 5, 're-run is a no-op (must be t)', (select md5(prosrc) from pg_proc where oid = 'clinic_reception.payer_price(uuid,uuid,date)'::regprocedure) = (select h from pr_a)
  and to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') is not null, '';
:rb
create temp table pr_back as select * from pg_temp.pr_snapshot();
insert into pr_r select 6, 'rollback: wrapper gone, booking form identical to before (must be t)',
  to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') is null
  and not exists (select svc, contract_id, price, blocked from pr_before except select svc, contract_id, price, blocked from pr_back)
  and not exists (select svc, contract_id, price, blocked from pr_back except select svc, contract_id, price, blocked from pr_before), '';
select n, step, ok, detail from pr_r order by n;
rollback;
