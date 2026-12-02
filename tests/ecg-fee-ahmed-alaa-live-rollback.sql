-- Live dry run: «احمد علاء الدين» (provider 39e42c98…, التمريض المنزلي) gets 20 % of «رسم قلب» (code 0000032) after supplies, from
-- 2026-12-01 (owner 2026-12-02, relayed by main 7). Ends in ROLLBACK: nothing is kept. Prints one table: step | ok | detail.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/ecg-fee-ahmed-alaa-live-rollback.sql
-- Done ONLY through the normal maker-checker path, as real accounts (no direct table write):
--   1. a real finance maker (clinic_finance.require_access('create')) creates the contract with public.clinic_finance_doctor_command('contract')
--      — the payload is copied from «أحمد صابر»'s ACTIVE contract (basis / base_scope / refund_policy / valid_to), scope 0000032, rate 20,
--      deduction 'cost' (after supplies), from 2026-12-01;
--   2. a DIFFERENT real reviewer approves it ('contract_review');
--   3. the existing trigger (20261123150000) adds the provider's scope row → the booking gate (has_provider_service_scope) accepts him for
--      0000032 and the reception snapshot offers him;
--   4. Dr. Mohamed Rashad's and every other 0000032 contract are unchanged.
begin;
create temp table ef_r(n int, step text, ok boolean, detail text);
grant all on ef_r to authenticated;
create temp table ef_c0 as select id, doctor_key, service_scope, status, rate, deduction, valid_from, valid_to from clinic_finance.doctor_contracts;
do $$
declare
  pv record; saber record; tpl record; svc record; maker uuid; maker_role text; checker uuid; checker_role text; payload jsonb; kid uuid; a record; err text;
  tried text := '';
begin
  -- context
  select p.* into pv from clinic_reception.providers p where p.id::text like '39e42c98%';
  select p.* into saber from clinic_reception.providers p where p.id::text like '70ceca04%';
  select s.code, s.name, s.department, s.price into svc from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id
   where w.mode = 'live' and s.code = '0000032' and s.active limit 1;
  insert into ef_r values (1, 'provider «احمد علاء الدين» + doctor_key', pv.id is not null and nullif(btrim(coalesce(pv.doctor_key, '')), '') is not null,
    coalesce(pv.name, 'NOT FOUND') || ' · dept ' || coalesce(pv.department, '-') || ' · doctor_key ' || coalesce(nullif(pv.doctor_key, ''), 'NONE (a unit provider cannot hold a fee contract)'));
  insert into ef_r values (2, 'service 0000032 (live)', svc.code is not null, coalesce(svc.name || ' · ' || svc.department || ' · ' || svc.price, 'NOT FOUND'));
  insert into ef_r select 3, 'existing 0000032 contracts (Rashad and others) — must stay as they are', null,
    coalesce(string_agg(c.doctor_name || ' ' || c.rate || '% ' || c.deduction || ' ' || c.status || ' ' || c.valid_from || '→' || c.valid_to, ' · '), 'none')
    from clinic_finance.doctor_contracts c where c.service_scope in ('0000032', coalesce(svc.name, '-')) and c.status in ('active', 'pending');
  insert into ef_r select 4, 'already a contract for him on 0000032?', count(*) = 0, count(*) || ' row(s)'
    from clinic_finance.doctor_contracts c where c.doctor_key = pv.doctor_key and c.service_scope = '0000032' and c.status in ('active', 'pending');
  select c.* into tpl from clinic_finance.doctor_contracts c where c.doctor_key = saber.doctor_key and c.status = 'active' order by c.valid_from desc limit 1;
  insert into ef_r values (5, 'template = «أحمد صابر» active contract', tpl.id is not null,
    coalesce(tpl.service_scope || ' ' || tpl.rate || '% basis ' || tpl.basis || ' / ' || tpl.base_scope || ' / ' || tpl.deduction || ' / ' || tpl.refund_policy || ' → ' || tpl.valid_to, 'none'));
  if pv.id is null or nullif(btrim(coalesce(pv.doctor_key, '')), '') is null or svc.code is null or tpl.id is null then return; end if;

  payload := (tpl.payload - 'fixed_amount') || jsonb_build_object('doctor_key', pv.doctor_key, 'doctor_name', pv.name, 'scope', '0000032',
    'from', '2026-12-01', 'to', tpl.valid_to, 'rate', 20, 'fee_kind', 'percent', 'basis', 'performed', 'base_scope', 'service', 'deduction', 'cost',
    'refund_policy', tpl.refund_policy, 'reference', 'المالك 2026-12-02: 20% من رسم القلب بعد المستلزمات');
  -- 1. a real finance maker
  for a in select ad.id, ad.user_id, ad.role from public.admins ad where ad.active and ad.user_id is not null
            order by (ad.role in ('accountant', 'financial_manager')) desc, (ad.role = 'financial_manager'), ad.created_at limit 40 loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', a.user_id::text, true);
    begin
      execute 'set local role authenticated';
      kid := public.clinic_finance_doctor_command('contract', payload, gen_random_uuid());
      execute 'reset role'; maker := a.id; maker_role := a.role; exit;
    exception when others then err := sqlerrm; tried := tried || a.role || ' ';
    end;
  end loop;
  execute 'reset role';
  insert into ef_r values (6, 'finance maker creates the contract (clinic_finance_doctor_command contract)', kid is not null,
    case when kid is null then 'refused for every account tried (' || tried || '): ' || coalesce(err, '?') else 'role ' || maker_role end);
  if kid is null then return; end if;
  -- 2. a DIFFERENT real reviewer approves
  err := null; tried := '';
  for a in select ad.id, ad.user_id, ad.role from public.admins ad where ad.active and ad.user_id is not null and ad.id <> maker
            order by (ad.role = 'financial_manager') desc, (ad.role in ('general_manager', 'super_admin')) desc, ad.created_at limit 40 loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', a.user_id::text, true);
    begin
      execute 'set local role authenticated';
      perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', kid, 'approve', true, 'note', 'اعتماد تجريبي — dry run'), gen_random_uuid());
      execute 'reset role'; checker := a.id; checker_role := a.role; exit;
    exception when others then err := sqlerrm; tried := tried || a.role || ' ';
    end;
  end loop;
  execute 'reset role';
  insert into ef_r values (7, 'a different reviewer approves (contract_review)', checker is not null,
    case when checker is null then 'refused (' || tried || '): ' || coalesce(err, '?') else 'role ' || checker_role || ' (maker ' || maker_role || ')' end);
  insert into ef_r select 8, 'contract now', status = 'active' and rate = 20 and deduction = 'cost' and valid_from = date '2026-12-01',
    doctor_name || ' · ' || service_scope || ' · ' || rate || '% · ' || deduction || ' · ' || basis || '/' || base_scope || ' · ' || status || ' · ' || valid_from || '→' || valid_to
    from clinic_finance.doctor_contracts where id = kid;
  -- 3. booking: scope row + gate + snapshot
  insert into ef_r select 9, 'scope row added for 0000032 (trigger 20261123150000)', exists (select 1 from clinic_reception.provider_service_scopes where provider_id = pv.id and service_code = '0000032'), '';
  insert into ef_r select 10, 'booking gate accepts him for 0000032 today', clinic_reception.has_provider_service_scope(pv.id, '0000032', clinic_reception.today()), '';
end $$;
insert into ef_r select 11, 'other contracts unchanged (Rashad and every other doctor) — must be t',
  not exists (select * from ef_c0 except select id, doctor_key, service_scope, status, rate, deduction, valid_from, valid_to from clinic_finance.doctor_contracts), '';
select n, step, ok, detail from ef_r order by n;
rollback;
