-- Owner 2026-12-10, option ج: «العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات الشهر». Her 2 own cases this month, through the
-- normal workflow (maker ≠ checker everywhere, no self-approval):
--   visit 457 order 5ee4bb54… net 1,000 fee 600 → 700 (+100); visit 464 order 65b920d6… net 800 fee 480 → 560 (+80); both on agreement
--   80762a28… → contract 4547a0c5… (active 2026-11-09 → 2027-12-31, own rate empty); her walk-in visit 456 stays 600.
--   «المستحق للصرف دلوقتي» (public.clinic_reception_doctor_payout 'detail' → payable, the desk screen) must go 1,680 → 1,860.
-- Order of the steps (either order reaches the same fees; this one is the natural one):
--   A «تصحيح المصدر» (20261210900000): source stays «تحويل من دكتور» + «الدكتور صاحب الحالة» = her — filed by a general manager, approved
--     by a financial manager → the booking's referrer = her. Its refee changes nothing yet (her contract has no own rate: 60 → 60).
--   B «تطبيق نسبة حالة الدكتور بأثر رجعي» (20261210910000) on contract 4547a0c5…, 70%, from the 1st of this month — filed by an accountant,
--     approved by a financial manager → only her own cases of that contract this month are re-feed (Dr 5111 / Cr 2120); a case already in
--     a doctor payout is listed apart under «paid_out» (its extra stays owed and goes into the next payout).
-- All reads of ids / contract rows are done as the script owner BEFORE any `set local role` (the signed-in role has no table rights).
-- Output: ids (8-char prefixes) and amounts only — no patient names or phones. PASS only if every row passes.
-- ⛔ APPLY VERSION — DO NOT RUN without the owner's explicit words in the main chat (and not at all if the accounts do it in the screens:
-- «تصحيح المصدر» + «الدكتور صاحب الحالة», then «عقود الأطباء والموظفين» → «تطبيق نسبة حالة الدكتور بأثر رجعي» + its review).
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

create temp table rr2(n serial, step text, ok boolean, detail text) on commit drop;
create temp table rr2_fees on commit drop as select id, doctor_fee from clinic_reception.orders;
grant all on rr2, rr2_fees to authenticated, service_role;
grant usage, select on sequence rr2_n_seq to authenticated, service_role;
do $rr$
declare
  ws uuid; prov uuid; con uuid; ag uuid; a1 uuid; a2 uuid; o1 uuid; o2 uuid; ow uuid; n int; m1 date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  req_admin uuid; req_uid uuid; fin_admin uuid; fin_uid uuid; acc_admin uuid; acc_uid uuid; pay_before numeric; pay_after numeric; r jsonb; f uuid; aid uuid; rid uuid; o record;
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
  if not (a1::text like '4dcaf688%' or a1::text like 'b98a06b2%') or not (a2::text like '4dcaf688%' or a2::text like 'b98a06b2%') or a1 = a2 then
    raise exception 'the 2 orders are not on appointments 4dcaf688… / b98a06b2…'; end if;
  if exists (select 1 from clinic_reception.appointments a where a.id in (a1, a2) and (a.source <> 'doctor_referral' or a.referrer_kind is not null)) then
    raise exception 'the 2 visits are not «doctor_referral, no referrer»'; end if;
  select count(*), min(x.id::text)::uuid into n, ow from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
   where v.visit_no = 456 and x.provider_id = prov and x.status = 'completed';
  if n <> 1 then raise exception 'walk-in visit 456: % completed orders of the doctor', n; end if;
  if (select count(*) from clinic_finance.own_case_retro_orders(con, m1)) = 0 then raise exception 'no executed orders of the contract this month'; end if;
  insert into rr2(step, ok, detail) select '0 rows found', true, string_agg(format('order %s visit %s fee %s executed %s', left(x.order_id::text, 8),
      (select v.visit_no from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id where oo.id = x.order_id), x.doctor_fee, x.executed_on), '; ')
    from clinic_finance.own_case_retro_orders(con, m1) x;

  -- the people (real accounts)
  select xr_g.id, xr_g.user_id into req_admin, req_uid from public.admins xr_g
   where xr_g.active and xr_g.role = 'general_manager' and xr_g.user_id is not null order by xr_g.created_at, xr_g.id limit 1;
  if req_admin is null then raise exception 'no general manager to file the source fixes'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> req_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve'; end if;
  select xr_c.id, xr_c.user_id into acc_admin, acc_uid from public.admins xr_c
   where xr_c.active and xr_c.role = 'accountant' and xr_c.user_id is not null and xr_c.id not in (req_admin, fin_admin) order by xr_c.created_at, xr_c.id limit 1;
  if acc_admin is null then raise exception 'no accountant to file the retro request'; end if;

  -- «المستحق للصرف دلوقتي» before
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_before := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  -- A) «تصحيح المصدر» same source + the doctor (general manager files)
  foreach aid in array array[a1, a2] loop
    r := public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', aid, 'source', 'doctor_referral', 'case_provider_id', prov,
           'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'));
    insert into rr2(step, ok, detail) values ('A1 source fix filed ' || left(aid::text, 8), r->>'status' = 'pending', r::text);
  end loop;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  foreach aid in array array[a1, a2] loop
    execute 'reset role';
    select x.id into f from clinic_reception.source_fixes x where x.appointment_id = aid and x.status = 'pending';
    execute 'set local role authenticated';
    r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f, 'note', 'اعتماد حالة الدكتورة'));
    insert into rr2(step, ok, detail) values ('A2 source fix approved ' || left(aid::text, 8), r->>'status' = 'approved', coalesce(r->>'fees', '[]') || ' (no change expected yet)');
  end loop;
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('A3 referrer = her on both', (select count(*) from clinic_reception.appointments a where a.id in (a1, a2)
    and a.referrer_kind = 'internal' and a.referrer_provider_id = prov) = 2, 'fees still ' || (select string_agg(x.doctor_fee::text, ' / ' order by x.id = o2) from clinic_reception.orders x where x.id in (o1, o2)));

  -- B) the retro own-case rate: accountant files, financial manager approves
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', acc_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('preview', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1), null);
  insert into rr2(step, ok, detail) values ('B1 preview', true, r::text);
  r := public.clinic_finance_own_case_retro('request', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1,
         'reason', 'قرار المالك 2026-12-10: العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات الشهر'), gen_random_uuid());
  rid := (r->>'id')::uuid;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('review', jsonb_build_object('id', rid, 'approve', true, 'note', 'قرار المالك'), gen_random_uuid());
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('B2 approved', r->>'status' = 'approved', 'fees ' || coalesce(r->>'fees', '[]') || ' · paid_out ' || coalesce(r->>'paid_out', '[]')
    || ' · total ' || coalesce(r->>'total_diff', '-'));

  -- C) per order before / after + journal lines
  for o in select x.id, x.doctor_fee, b.doctor_fee before from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.id in (o1, o2, ow) order by x.id = ow, x.id = o2 loop
    insert into rr2(step, ok, detail) select 'C order ' || left(o.id::text, 8), case when o.id = o1 then o.doctor_fee = 700 when o.id = o2 then o.doctor_fee = 560 else o.doctor_fee = o.before end,
      'fee ' || o.before || ' → ' || o.doctor_fee || ' · ' || coalesce((select string_agg(format('%s Dr %s %s / Cr %s %s', j.source, dl.account, dl.debit, cl.account, cl.credit), '; ')
        from clinic_reception.own_case_retro_fees ff join clinic_reception.journal j on j.source_id = ff.id and j.source in ('doctor_fee_retro_rate', 'doctor_receivable_retro_rate')
        join clinic_reception.journal_lines dl on dl.entry_id = j.id and dl.debit > 0 join clinic_reception.journal_lines cl on cl.entry_id = j.id and cl.credit > 0
        where ff.order_id = o.id), 'no journal line') || ' · paid out: ' || coalesce(clinic_finance.own_case_order_paid_out(o.id), 'no');
  end loop;
  insert into rr2(step, ok, detail) values ('D exactly 2 orders changed DB-wide',
    (select array_agg(x.id order by x.id) from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)
      = (select array_agg(y order by y) from unnest(array[o1, o2]) y),
    (select count(*) from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)::text || ' changed');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_after := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('E «المستحق للصرف دلوقتي» 1,680 → 1,860', pay_before = 1680 and pay_after = 1860, pay_before || ' → ' || pay_after);
end $rr$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from rr2 order by n;
do $$ begin if exists (select 1 from rr2 where not ok) then raise exception 'retro fix: not every step passed — nothing committed'; end if; end $$;
commit;
