-- ENTER (not approve) the fee contract of «احمد علاء الدين» for «رسم قلب» 0000032 — owner 2026-12-02: «انت دخل عقد احمد علاء زي ما
-- بنعمل وهم يعتمدوه». 20 % of the price after supplies (deduction 'cost'), from 2026-12-01, to the same end date as «أحمد صابر»'s active
-- contract. Made through the normal maker RPC public.clinic_finance_doctor_command('contract') AS the maker account given below; the
-- contract stays PENDING («مستني الاعتماد») until finance approves it from «الحسابات ← الأطباء والأتعاب» (maker-checker kept).
-- Nothing for د. محمد رشاد or any other doctor changes. Idempotent: an existing pending / active 0000032 contract for him → nothing done.
-- Run (main chat, live): psql -v ON_ERROR_STOP=1 -v maker='<email of the account that enters contracts>' -f supabase/ops/20261202_ecg_contract_ahmed_alaa.sql
--   Dry run first: the same with -v dry=1 → ends in ROLLBACK.
\if :{?dry}
\else
\set dry 0
\endif
begin;
create temp table ec_r(step text, ok boolean, detail text);
select set_config('ec.maker', :'maker', true);
do $$
declare pv record; saber record; tpl record; mk record; payload jsonb; kid uuid;
begin
  select p.* into pv from clinic_reception.providers p where p.id::text like '39e42c98%';
  select p.* into saber from clinic_reception.providers p where p.id::text like '70ceca04%';
  select ad.* into mk from public.admins ad where ad.active and ad.user_id is not null and lower(ad.email) = lower(current_setting('ec.maker'));
  if pv.id is null or nullif(btrim(coalesce(pv.doctor_key, '')), '') is null then raise exception 'provider 39e42c98 missing or has no doctor_key'; end if;
  if mk.id is null then raise exception 'maker account «%» not found / inactive', current_setting('ec.maker'); end if;
  if exists (select 1 from clinic_finance.doctor_contracts where doctor_key = pv.doctor_key and service_scope = '0000032' and status in ('pending', 'active')) then
    insert into ec_r select 'already entered — nothing done', true, status || ' ' || rate || '% ' || valid_from || '→' || valid_to
      from clinic_finance.doctor_contracts where doctor_key = pv.doctor_key and service_scope = '0000032' and status in ('pending', 'active');
    return;
  end if;
  select c.* into tpl from clinic_finance.doctor_contracts c where c.doctor_key = saber.doctor_key and c.status = 'active' order by c.valid_from desc limit 1;
  if tpl.id is null then raise exception 'no active contract of «أحمد صابر» to copy the terms from'; end if;
  payload := (tpl.payload - 'fixed_amount') || jsonb_build_object('doctor_key', pv.doctor_key, 'doctor_name', pv.name, 'scope', '0000032',
    'from', '2026-12-01', 'to', tpl.valid_to, 'rate', 20, 'fee_kind', 'percent', 'basis', 'performed', 'base_scope', 'service', 'deduction', 'cost',
    'refund_policy', tpl.refund_policy, 'reference', 'المالك 2026-12-02: 20% من رسم القلب بعد المستلزمات');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk.user_id::text, true);
  execute 'set local role authenticated';
  kid := public.clinic_finance_doctor_command('contract', payload, gen_random_uuid());
  execute 'reset role';
  insert into ec_r select 'contract entered (PENDING — finance approves it)', status = 'pending' and rate = 20 and deduction = 'cost',
    doctor_name || ' · ' || service_scope || ' · ' || rate || '% · ' || deduction || ' · ' || valid_from || '→' || valid_to || ' · by ' || mk.email || ' · id ' || id
    from clinic_finance.doctor_contracts where id = kid;
end $$;
insert into ec_r select 'other 0000032 contracts (unchanged)', null, coalesce(string_agg(doctor_name || ' ' || rate || '% ' || status, ' · '), 'none')
  from clinic_finance.doctor_contracts where service_scope = '0000032' and doctor_name not like '%علاء%';
select * from ec_r;
\if :dry
rollback;
\else
commit;
\endif
