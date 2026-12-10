-- Owner 2026-12-10 (main chat): «عدل نسبتها ومش هنحتاج حد يعتمد حاجة» — her 2 own cases this month at 70%, done by the OWNER ALONE through
-- «تطبيق نسبة حالة الدكتور بأثر رجعي» (20261210910000), no other account involved and nobody impersonated:
--   the owner's own super_admin account files the request AND approves it through the EXISTING contracts exception
--   (clinic_finance.is_owner_override(): signed in, has_role('super_admin'), a row in clinic_finance.owner_override scope 'contracts', active)
--   → recorded as maker = checker = owner, review_note «اعتماد استثنائي من المالك — …» + audit own_case_retro_owner_self_review.
--   The request marks the 2 cases (own_case_orders): on approval each booking gets her as center referrer (no «تصحيح المصدر» step).
-- Rows (8-char prefixes): visit 457 order 5ee4bb54… net 1,000 fee 600 → 700; visit 464 order 65b920d6… net 800 fee 480 → 560; both on
-- agreement 80762a28… → contract 4547a0c5… (active, percent 60, own rate empty); her walk-in visit 456 stays 600.
-- PASS only if: fees 700 / 560, walk-in unchanged, exactly 2 orders changed DB-wide, «المستحق للصرف دلوقتي» (the desk RPC
-- clinic_reception_doctor_payout 'detail' → payable) exactly 1,680 → 1,860, and every record of the change names the owner.
-- Every id / table read is done as the script owner (postgres) — before any `set local role` or after `reset role`. Output: ids and amounts only.
-- ⛔ APPLY VERSION — DO NOT RUN without the owner's explicit words in the main chat (and not if the owner does it himself in the screen:
-- «عقود الأطباء والموظفين» → ⋯ → «تطبيق نسبة حالة الدكتور بأثر رجعي», tick the 2 cases, then «اعتماد» on the same button).
-- Needs both migrations already applied. COMMITs only if every row is PASS; otherwise it raises and nothing stays.
-- The operator must first uncomment the confirmation line below.
begin;
set local lock_timeout = '5s';
-- set local ssmpd.owner_confirmed = 'yes';
do $$ begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'مش هيشتغل من غير كلام المالك (ssmpd.owner_confirmed)'; end if;
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null or to_regclass('clinic_finance.own_case_retro_saved_defs') is null then
    raise exception 'طبّق 20261210900000 و20261210910000 الأول'; end if;
end $$;

create temp table ro(n serial, step text, ok boolean, detail text) on commit drop;
create temp table ro_fees on commit drop as select id, doctor_fee from clinic_reception.orders;
grant all on ro, ro_fees to authenticated, service_role;
grant usage, select on sequence ro_n_seq to authenticated, service_role;
do $ro$
declare
  ws uuid; prov uuid; con uuid; ag uuid; a1 uuid; a2 uuid; o1 uuid; o2 uuid; ow uuid; n int; m1 date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  own_admin uuid; own_uid uuid; ovr boolean; pay_before numeric; pay_after numeric; r jsonb; rid uuid; o record; who text;
begin
  -- 0) every id by prefix, as the script owner — exactly the expected rows or stop
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select count(*), min(x.id::text)::uuid into n, prov from clinic_reception.providers x where x.id::text like '1ab4e8d2%';
  if n <> 1 then raise exception 'provider 1ab4e8d2…: % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, con from clinic_finance.doctor_contracts x where x.id::text like '4547a0c5%'
     and x.status = 'active' and x.fee_kind = 'percent' and x.rate = 60 and x.own_patient_rate is null;
  if n <> 1 then raise exception 'contract 4547a0c5… (active, percent 60, no own rate): % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, ag from clinic_reception.doctor_agreements x where x.id::text like '80762a28%' and x.finance_contract_id = con and x.provider_id = prov;
  if n <> 1 then raise exception 'agreement 80762a28… → 4547a0c5…: % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, o1 from clinic_reception.orders x where x.id::text like '5ee4bb54%' and x.agreement_id = ag and x.status = 'completed' and x.doctor_fee = 600;
  if n <> 1 then raise exception 'order 5ee4bb54… (fee 600 on 80762a28): % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, o2 from clinic_reception.orders x where x.id::text like '65b920d6%' and x.agreement_id = ag and x.status = 'completed' and x.doctor_fee = 480;
  if n <> 1 then raise exception 'order 65b920d6… (fee 480 on 80762a28): % rows', n; end if;
  select a.id into a1 from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id join clinic_reception.appointments a on a.id = v.appointment_id where x.id = o1;
  select a.id into a2 from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id join clinic_reception.appointments a on a.id = v.appointment_id where x.id = o2;
  if exists (select 1 from clinic_reception.appointments a where a.id in (a1, a2) and (a.source <> 'doctor_referral' or a.referrer_kind is not null)) then
    raise exception 'the 2 visits are not «doctor_referral, no referrer»'; end if;
  select count(*), min(x.id::text)::uuid into n, ow from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
   where v.visit_no = 456 and x.provider_id = prov and x.status = 'completed';
  if n <> 1 then raise exception 'walk-in visit 456: % completed orders of the doctor', n; end if;
  if (select count(*) from clinic_finance.own_case_retro_orders(con, m1) x where x.order_id in (o1, o2)) <> 2 then
    raise exception 'orders 5ee4bb54 / 65b920d6 are not both executed this month (from %)', m1; end if;
  -- the owner: THE single active super_admin with the contracts override (what is_owner_override() checks)
  select count(*), min(a.id::text)::uuid, min(a.user_id::text)::uuid into n, own_admin, own_uid
    from clinic_finance.owner_override xov join public.admins a on a.id = xov.admin_id
   where xov.scope = 'contracts' and a.active and a.user_id is not null
     and (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = a.id and xr_e.role = 'super_admin'));
  if n <> 1 then raise exception 'owner account: % rows (expected exactly 1 active super_admin in clinic_finance.owner_override)', n; end if;
  insert into ro(step, ok, detail) select '0 rows found', true, 'owner ' || left(own_admin::text, 8) || ' · cases this month on the contract: ' ||
    string_agg(format('%s fee %s on %s', left(x.order_id::text, 8), x.doctor_fee, x.executed_on), '; ') from clinic_finance.own_case_retro_orders(con, m1) x;

  -- 1) as the owner: the override really answers true; «المستحق» before; file with the 2 cases; approve his own
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_uid::text, true);
  execute 'set local role authenticated';
  ovr := public.clinic_finance_owner_override();
  if not coalesce(ovr, false) then execute 'reset role'; raise exception 'clinic_finance_owner_override() is not true for the owner account'; end if;
  pay_before := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  r := public.clinic_finance_own_case_retro('preview', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1, 'own_case_orders', jsonb_build_array(o1, o2)), null);
  insert into ro(step, ok, detail) values ('1 preview', jsonb_array_length(r->'orders') = 2, r::text);
  r := public.clinic_finance_own_case_retro('request', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1, 'own_case_orders', jsonb_build_array(o1, o2),
         'reason', 'قرار المالك 2026-12-10: العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات الشهر'), gen_random_uuid());
  rid := (r->>'id')::uuid;
  r := public.clinic_finance_own_case_retro('review', jsonb_build_object('id', rid, 'approve', true, 'note', 'عدل نسبتها ومش هنحتاج حد يعتمد حاجة'), gen_random_uuid());
  insert into ro(step, ok, detail) values ('2 approved by the owner', r->>'status' = 'approved', 'fees ' || coalesce(r->>'fees', '[]') || ' · paid_out ' || coalesce(r->>'paid_out', '[]')
    || ' · marked ' || coalesce(r->>'marked', '[]') || ' · total ' || coalesce(r->>'total_diff', '-'));
  pay_after := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';

  -- 3) per order before / after + journal lines (who)
  for o in select x.id, x.doctor_fee, b.doctor_fee before from clinic_reception.orders x join ro_fees b on b.id = x.id where x.id in (o1, o2, ow) order by x.id = ow, x.id = o2 loop
    insert into ro(step, ok, detail) select '3 order ' || left(o.id::text, 8), case when o.id = o1 then o.doctor_fee = 700 when o.id = o2 then o.doctor_fee = 560 else o.doctor_fee = o.before end,
      'fee ' || o.before || ' → ' || o.doctor_fee || ' · ' || coalesce((select string_agg(format('%s Dr %s %s / Cr %s %s by %s', j.source, dl.account, dl.debit, cl.account, cl.credit,
        left(j.actor_id::text, 8)), '; ') from clinic_reception.own_case_retro_fees ff join clinic_reception.journal j on j.source_id = ff.id and j.source in ('doctor_fee_retro_rate', 'doctor_receivable_retro_rate')
        join clinic_reception.journal_lines dl on dl.entry_id = j.id and dl.debit > 0 join clinic_reception.journal_lines cl on cl.entry_id = j.id and cl.credit > 0
        where ff.order_id = o.id), 'no journal line') || ' · paid out: ' || coalesce(clinic_finance.own_case_order_paid_out(o.id), 'no');
  end loop;
  insert into ro(step, ok, detail) values ('4 exactly 2 orders changed DB-wide',
    (select array_agg(x.id order by x.id) from clinic_reception.orders x join ro_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)
      = (select array_agg(y order by y) from unnest(array[o1, o2]) y),
    (select count(*) from clinic_reception.orders x join ro_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)::text || ' changed');
  insert into ro(step, ok, detail) values ('5 «المستحق للصرف دلوقتي» 1,680 → 1,860', pay_before = 1680 and pay_after = 1860, pay_before || ' → ' || pay_after);

  -- 6) who is recorded, table by table (8-char admin ids; every one must be the owner)
  with w(t, actor) as (
    select 'own_case_rate_retro.requested_by', requested_by from clinic_finance.own_case_rate_retro where id = rid
    union all select 'own_case_rate_retro.reviewed_by', reviewed_by from clinic_finance.own_case_rate_retro where id = rid
    union all select 'clinic_finance.audit ' || action, actor from clinic_finance.audit where entity_id = rid
    union all select 'clinic_reception.audit ' || action, actor_id from clinic_reception.audit where action in ('own_case_retro_referrer', 'own_case_retro_fee')
                and (detail->>'retro' = rid::text)
    union all select 'appointments.referrer_by', referrer_by from clinic_reception.appointments where id in (a1, a2)
    union all select 'own_case_retro_fees.created_by', created_by from clinic_reception.own_case_retro_fees where retro_id = rid
    union all select 'journal.actor_id ' || j.source, j.actor_id from clinic_reception.journal j join clinic_reception.own_case_retro_fees f on f.id = j.source_id
                where f.retro_id = rid and j.source in ('doctor_fee_retro_rate', 'doctor_receivable_retro_rate')
    union all select 'clinic_finance.entries.created_by', (to_jsonb(e)->>'created_by')::uuid from clinic_reception.journal j join clinic_reception.own_case_retro_fees f on f.id = j.source_id
                join clinic_finance.entries e on e.id = j.finance_entry_id where f.retro_id = rid and j.source in ('doctor_fee_retro_rate', 'doctor_receivable_retro_rate')
                and to_jsonb(e) ? 'created_by')
  select string_agg(t || '=' || coalesce(left(actor::text, 8), 'NULL'), '; ' order by t), bool_and(actor = own_admin) and count(*) >= 10 into who, ovr from w;
  insert into ro(step, ok, detail) values ('6 maker / checker recorded = the owner everywhere', coalesce(ovr, false)
    and (select review_note like 'اعتماد استثنائي من المالك%' from clinic_finance.own_case_rate_retro where id = rid), who);
end $ro$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from ro order by n;
do $$ begin if exists (select 1 from ro where not ok) then raise exception 'owner retro fix: not every step passed — nothing committed'; end if; end $$;
commit;
