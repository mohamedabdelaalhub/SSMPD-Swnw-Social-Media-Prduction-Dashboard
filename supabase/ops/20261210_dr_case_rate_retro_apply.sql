-- Owner 2026-12-10 (relayed by main chat): fix the 2 past own cases of the psychiatrist (provider 1ab4e8d2…) THROUGH THE WORKFLOW:
--   visit of appointment 4dcaf688… net 1,000 fee 600 → 700; appointment b98a06b2… net 800 fee 480 → 560; her walk-in case stays 600;
--   «المستحق للصرف دلوقتي» 1,680 → 1,860 (+100 / +80).
-- Steps, each as a real account with maker ≠ checker (no self-approval: the owner exception exists for contracts only):
--   A «تعديل العقد» (clinic_finance_doctor_command 'contract_revise', accountant) with own_patient_rate 70 on each of her contract rows
--     (4547a0c5… / 5737079f… / acf7d035…) still running after today, approved by a financial manager ('contract_review');
--   B «تصحيح المصدر» (clinic_reception_source_fix 'request', general manager): source stays «تحويل من دكتور», «الدكتور صاحب الحالة» = her;
--     approved by the financial manager → the booking's referrer = her, the refee (20261206560000) recalculates each executed order
--     (Dr 5111 / Cr 2120 for a higher fee + a source_fix_fees row);
--   C / D / E before / after per order, journal lines, source_fix_fees, and «المستحق للصرف دلوقتي» (public.clinic_reception_doctor_payout
--     'detail' → payable, exactly what reception-doctor-payout.js shows).
-- PASS only when the fees are 700 / 560 and «المستحق» is exactly 1,680 → 1,860.
-- KNOWN BLOCKER (read before running): a contract revise always starts AFTER today and creates a NEW contract row; the two executed orders
--   keep the agreement → contract row they were executed on (fee_rate reads that row), so step A cannot give them 70% and D / E are
--   expected to FAIL (60% stays) until the owner decides how a past case gets the own-case rate (see the PR / report). The script prints
--   which agreement / contract row each order uses so that decision is made on facts.
-- Output: ids (8-char prefixes) and amounts only — no patient names or phones.
-- ⛔ APPLY VERSION — DO NOT RUN without the owner's explicit words in the main chat (and not at all if the owner / accounts file and
-- approve these in the screens instead: «تعديل العقد» + «تصحيح المصدر» → «تحويل من دكتور» + «الدكتور صاحب الحالة»).
-- Needs migration 20261210900000 already applied. It COMMITs only if every row is PASS; otherwise it raises and nothing stays.
-- To run it, the operator must first uncomment the confirmation line below.
begin;
set local lock_timeout = '5s';
-- set local ssmpd.owner_confirmed = 'yes';
do $$ begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'مش هيشتغل من غير كلام المالك (ssmpd.owner_confirmed)'; end if;
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null then raise exception 'طبّق 20261210900000_doctor_own_case_rate الأول'; end if;
end $$;

create temp table rr(n serial, step text, ok boolean, detail text) on commit drop;
grant all on rr to authenticated, service_role;
grant usage, select on sequence rr_n_seq to authenticated, service_role;
do $rr$
declare
  ws uuid; prov uuid; dkey text; c_ids uuid[]; a1 uuid; a2 uuid; o1 uuid; o2 uuid; o record; c record; n int;
  req_admin uuid; req_uid uuid; fin_admin uuid; fin_uid uuid; mk_admin uuid; mk_uid uuid;
  pay_before numeric; pay_after numeric; r jsonb; f1 uuid; f2 uuid; rev_ids uuid[] := '{}'; rid uuid; tmr date := (now() at time zone 'Africa/Cairo')::date + 1;
  fee_before numeric[] := '{}'; fee_after numeric[] := '{}'; lnk text := '';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  -- the doctor and her rows, by id prefix only (no names in the output) — exactly the expected rows or stop
  select count(*), min(p.id::text)::uuid, min(p.doctor_key) into n, prov, dkey from clinic_reception.providers p where p.id::text like '1ab4e8d2%';
  if n <> 1 then raise exception 'provider 1ab4e8d2…: % rows (expected 1)', n; end if;
  select array_agg(x.id order by x.id::text) into c_ids from clinic_finance.doctor_contracts x
   where x.id::text like '4547a0c5%' or x.id::text like '5737079f%' or x.id::text like 'acf7d035%';
  if coalesce(array_length(c_ids, 1), 0) <> 3 then raise exception 'contracts 4547a0c5 / 5737079f / acf7d035: % rows (expected 3)', coalesce(array_length(c_ids, 1), 0); end if;
  if exists (select 1 from clinic_finance.doctor_contracts x where x.id = any(c_ids) and (x.fee_kind <> 'percent' or x.rate <> 60 or x.own_patient_rate is not null or x.doctor_key is distinct from dkey)) then
    raise exception 'the 3 contracts are not «percent 60, own_patient_rate empty» of this doctor'; end if;
  select count(*), min(a.id::text)::uuid into n, a1 from clinic_reception.appointments a where a.id::text like '4dcaf688%';
  if n <> 1 then raise exception 'appointment 4dcaf688…: % rows', n; end if;
  select count(*), min(a.id::text)::uuid into n, a2 from clinic_reception.appointments a where a.id::text like 'b98a06b2%';
  if n <> 1 then raise exception 'appointment b98a06b2…: % rows', n; end if;
  if exists (select 1 from clinic_reception.appointments a where a.id in (a1, a2) and (a.source <> 'doctor_referral' or a.referrer_kind is not null or a.workspace_id <> ws))
     or (select count(*) from clinic_reception.source_fixes x where x.appointment_id in (a1, a2) and x.status = 'approved' and x.old_source = 'whatsapp' and x.new_source = 'doctor_referral') <> 2
     or exists (select 1 from clinic_reception.source_fixes x where x.appointment_id in (a1, a2) and x.status = 'pending')
     or exists (select 1 from clinic_reception.source_fix_fees f join clinic_reception.source_fixes x on x.id = f.fix_id where x.appointment_id in (a1, a2)) then
    raise exception 'the 2 visits are not «doctor_referral, no referrer, one approved whatsapp→doctor_referral fix, no fee rows, nothing pending»'; end if;
  -- one completed order of this doctor per visit: net 1,000 fee 600 / net 800 fee 480
  select count(*), min(oo.id::text)::uuid into n, o1 from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id
   where v.appointment_id = a1 and oo.status = 'completed' and oo.provider_id = prov;
  if n <> 1 then raise exception 'visit of 4dcaf688: % completed orders of the doctor', n; end if;
  select count(*), min(oo.id::text)::uuid into n, o2 from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id
   where v.appointment_id = a2 and oo.status = 'completed' and oo.provider_id = prov;
  if n <> 1 then raise exception 'visit of b98a06b2: % completed orders of the doctor', n; end if;
  for o in select oo.id, oo.doctor_fee, coalesce(oo.net_revenue, round(oo.price * oo.quantity * (1 - oo.discount / 100), 2)) net, ag.id ag, ag.rate, ag.valid_from, ag.valid_to,
                  ag.finance_contract_id, v.visit_no, s.name svc
             from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
             join clinic_reception.services s on s.id = oo.service_id where oo.id in (o1, o2) order by v.visit_no loop
    fee_before := fee_before || o.doctor_fee;
    select x.id, x.status, x.valid_from, x.valid_to, x.own_patient_rate into c from clinic_finance.doctor_contracts x where x.id = o.finance_contract_id;
    lnk := lnk || format('visit %s order %s: net %s fee %s rate %s · agreement %s (%s → %s) → contract %s (%s, %s → %s, own %s) · consult_kind %s; ',
      o.visit_no, left(o.id::text, 8), o.net, o.doctor_fee, o.rate, left(o.ag::text, 8), o.valid_from, o.valid_to, left(c.id::text, 8), c.status, c.valid_from, c.valid_to,
      coalesce(c.own_patient_rate::text, '—'), coalesce(clinic_reception.consult_kind(o.svc), 'NULL (جلسة)'));
  end loop;
  insert into rr(step, ok, detail) values ('0 rows found (ids by prefix)', (select array_agg(x order by x) from unnest(fee_before) x) = array[480, 600]::numeric[], lnk);

  -- the people (real accounts, maker ≠ checker everywhere)
  select xr_g.id, xr_g.user_id into req_admin, req_uid from public.admins xr_g
   where xr_g.active and xr_g.role = 'general_manager' and xr_g.user_id is not null order by xr_g.created_at, xr_g.id limit 1;
  if req_admin is null then raise exception 'no general manager to file the source fixes'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> req_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve'; end if;
  select xr_c.id, xr_c.user_id into mk_admin, mk_uid from public.admins xr_c
   where xr_c.active and xr_c.role = 'accountant' and xr_c.user_id is not null and xr_c.id not in (req_admin, fin_admin) order by xr_c.created_at, xr_c.id limit 1;
  if mk_admin is null then raise exception 'no accountant to file the contract revise'; end if;

  -- «المستحق للصرف دلوقتي» before (the desk's RPC)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_before := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';

  -- A) the contract: «تعديل العقد» with own_patient_rate 70 on every row still running after today (the revise starts tomorrow at the earliest)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_uid::text, true);
  -- the contract rows are read as the owner of this script (the signed-in account has no table rights); only the command runs as it
  for c in select x.* from clinic_finance.doctor_contracts x where x.id = any(c_ids) and x.status = 'active' and x.valid_to >= tmr order by x.id loop
    execute 'set local role authenticated';
    rid := public.clinic_finance_doctor_command('contract_revise', jsonb_build_object('supersedes', c.id, 'from', tmr, 'to', c.valid_to, 'fee_kind', 'percent', 'rate', c.rate,
             'own_patient_rate', 70, 'basis', c.basis, 'base_scope', c.base_scope, 'deduction', c.deduction, 'refund_policy', 'proportional_revenue',
             'reference', 'dry-run own case 70', 'note', 'نسبة حالة الدكتور 70'), gen_random_uuid());
    execute 'reset role';
    rev_ids := rev_ids || rid;
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  foreach rid in array rev_ids loop
    perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', rid, 'approve', true, 'note', 'dry-run اعتماد'), gen_random_uuid());
  end loop;
  execute 'reset role';
  insert into rr(step, ok, detail) values ('A contract revise filed + approved (maker ≠ checker)', coalesce(array_length(rev_ids, 1), 0) > 0
    and not exists (select 1 from clinic_finance.doctor_contracts x where x.id = any(rev_ids) and (x.status <> 'active' or x.own_patient_rate is distinct from 70)),
    'revised rows: ' || coalesce((select string_agg(left(x.supersedes::text, 8) || '→' || left(x.id::text, 8) || ' from ' || x.valid_from, ', ') from clinic_finance.doctor_contracts x where x.id = any(rev_ids)), 'none (no row runs after today)')
    || ' · fee_rate now for the 2 orders: ' || (select string_agg(clinic_reception.fee_rate(oo.id, ag.finance_contract_id, ag.rate)::text, ' / ' order by oo.id = o2)
      from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id where oo.id in (o1, o2)) || ' (orders keep the contract they were executed on)');

  -- B) «تصحيح المصدر»: same source + «الدكتور صاحب الحالة» = the doctor, filed by the general manager, approved by the financial manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  f1 := (public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', a1, 'source', 'doctor_referral', 'case_provider_id', prov,
          'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'))->>'id')::uuid;
  f2 := (public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', a2, 'source', 'doctor_referral', 'case_provider_id', prov,
          'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'))->>'id')::uuid;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f1, 'note', 'اعتماد حالة الدكتورة'));
  insert into rr(step, ok, detail) values ('B1 visit 4dcaf688 approved', r->>'status' = 'approved', coalesce(r->>'fees', '[]'));
  r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f2, 'note', 'اعتماد حالة الدكتورة'));
  insert into rr(step, ok, detail) values ('B2 visit b98a06b2 approved', r->>'status' = 'approved', coalesce(r->>'fees', '[]'));
  execute 'reset role';

  -- C) before / after per order: doctor_fee, the new journal lines, source_fix_fees
  for o in select oo.id, oo.doctor_fee from clinic_reception.orders oo where oo.id in (o1, o2) order by oo.id = o2 loop
    fee_after := fee_after || o.doctor_fee;
    insert into rr(step, ok, detail) select 'C order ' || left(o.id::text, 8), true,
      'fee now ' || o.doctor_fee || ' · source_fix_fees: ' || coalesce((select string_agg(format('%s→%s rate %s→%s', f.old_fee, f.new_fee, f.old_rate, f.new_rate), '; ')
        from clinic_reception.source_fix_fees f where f.order_id = o.id), 'none') || ' · journal: ' || coalesce((select string_agg(format('%s Dr %s %s / Cr %s %s', j.source,
        dl.account, dl.debit, cl.account, cl.credit), '; ') from clinic_reception.source_fix_fees f join clinic_reception.journal j on j.source_id = f.id
        join clinic_reception.journal_lines dl on dl.entry_id = j.id and dl.debit > 0 join clinic_reception.journal_lines cl on cl.entry_id = j.id and cl.credit > 0
        where f.order_id = o.id), 'none');
  end loop;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_after := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';
  insert into rr(step, ok, detail) values ('D fees 600 / 480 → 700 / 560', (select array_agg(x order by x) from unnest(fee_after) x) = array[560, 700]::numeric[], array_to_string(fee_before, ' / ') || ' → ' || array_to_string(fee_after, ' / '));
  insert into rr(step, ok, detail) values ('E «المستحق للصرف دلوقتي» 1,680 → 1,860', pay_before = 1680 and pay_after = 1860, pay_before || ' → ' || pay_after);
end $rr$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from rr order by n;
do $$ begin if exists (select 1 from rr where not ok) then raise exception 'retro fix: not every step passed — nothing committed'; end if; end $$;
commit;
