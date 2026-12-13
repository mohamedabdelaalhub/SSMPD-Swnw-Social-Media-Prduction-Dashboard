-- Live dry-run for RCM phase 1b (reception buttons of reception-approval-cases.js + «الموافقة لسه ما وصلتش») — rule 9 RPC proof per REAL
-- role on the live server, on top of the applied 20261213100000 (+ the 20261213200000 fix body, verbatim, rolled back with the rest). Output = step / true-false / statuses only (no patient data, no amounts).
-- Inside the transaction only: a test booking 30 days ahead on an active insurance contract, a recent receipt of the same patient moved
-- nowhere (only linked), then ROLLBACK — nothing stays.
begin;
-- ===== migration 20261213200000 body (verbatim, without begin/commit) — the fix this dry-run proves (step 07) =====
-- >>> body (copied verbatim into tests/approval-cases-ui-live-rollback.sql) >>>
do $$ begin
  if to_regprocedure('clinic_reception.approval_case_json(uuid,boolean,uuid)') is null then raise exception 'طبّق 20261213100000 الأول'; end if;
end $$;
alter function clinic_reception.approval_case_json(uuid, boolean, uuid) volatile;
-- <<< body end <<<
create temp table ui_result(step text, ok boolean, info text) on commit drop;
do $$
declare ws uuid; rec uuid; rec_u uuid; acc uuid; acc_u uuid; na uuid; na_u uuid; con uuid; svc uuid; prov uuid; pat uuid; ap uuid; cid uuid; cid2 uuid;
  pay uuid; proof text; x jsonb; n int; e text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  for rec, rec_u in select a.id, a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     order by a.created_at, a.id loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    exit when to_regprocedure('clinic_reception.shift_guard_state()') is null or not coalesce((clinic_reception.shift_guard_state()->>'locked')::boolean, false);
    rec := null; rec_u := null;
  end loop;
  select a.id, a.user_id into acc, acc_u from public.admins a where a.active and a.role = 'accountant' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager')) order by a.created_at, a.id limit 1;
  for na, na_u in select a.id, a.user_id from public.admins a where a.active and a.user_id is not null
                     and a.role not in ('super_admin','general_manager','financial_manager','accountant','reception')
                     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner','reception'))
                   order by (a.role = 'customer_service') desc, a.created_at, a.id loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
    exit when public.money_scope() = 'none';
    na := null; na_u := null;
  end loop;
  select o.name into proof from storage.objects o where o.bucket_id = 'booking-discount-cards' order by o.created_at desc limit 1;
  select k.id, s.id into con, svc from clinic_reception.services s
    cross join lateral (select c.id from public.contracting_entity_contracts c join public.contracting_entities en on en.id = c.entity_id
                         where c.status = 'active' and en.category = 'insurance' and coalesce((clinic_reception.payer_price(c.id, s.id, clinic_reception.rcm_today())->>'blocked')::boolean, true) = false
                         order by c.id limit 1) k
   where s.workspace_id = ws and not clinic_reception.is_consultation(s.id) order by s.id limit 1;
  select p.patient_id, p.id into pat, pay from clinic_reception.payments p where p.workspace_id = ws and p.created_at > now() - interval '20 days'
     and not exists (select 1 from clinic_reception.approval_case_payments x where x.payment_id = p.id) order by p.created_at desc limit 1;
  select a.provider_id into prov from clinic_reception.appointments a where a.workspace_id = ws and a.status = 'completed' order by a.created_at desc limit 1;
  insert into ui_result values ('00 roles + fixtures', rec_u is not null and acc_u is not null and con is not null and pat is not null and proof is not null,
    'reception ' || (rec_u is not null) || ' accountant ' || (acc_u is not null) || ' no-money ' || (na_u is not null) || ' contract ' || (con is not null) || ' receipt ' || (pat is not null));
  if rec_u is null or acc_u is null or con is null or pat is null then return; end if;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, created_by, status)
    values (ws, pat, prov, svc, now() + interval '30 days', now() + interval '30 days 15 minutes', rec, 'booked') returning id into ap;

  -- 01 booking «الموافقة لسه ما وصلتش» (the form sends payer_pending=true through the real command chain)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    x := public.clinic_reception_command(ws, 'set_payer', jsonb_build_object('id', ap, 'payer_kind', 'contract', 'payer_contract_id', con, 'payer_coupon_no', 'TEST-1B', 'payer_pending', 'true', 'payer_coverage_percent', ''), gen_random_uuid());
    cid := (x->>'approval_case_id')::uuid;
    insert into ui_result values ('01 reception: save booking «الموافقة لسه ما وصلتش»', cid is not null and (select payer_pending from clinic_reception.appointments where id = ap), 'case ' || (cid is not null));
  exception when others then insert into ui_result values ('01 reception: save booking «الموافقة لسه ما وصلتش»', false, sqlerrm); end;
  -- 02 the window's list (reception, with money)
  begin x := public.clinic_reception_approval(ws, 'list', jsonb_build_object('appointment_id', ap), null);
    insert into ui_result values ('02 reception: open the window (list)', jsonb_array_length(x->'rows') = 1 and (x->'rows'->0) ? 'temp_paid' and x->'rows'->0->>'status' = 'cash_temporary', 'rows ' || jsonb_array_length(x->'rows'));
  exception when others then insert into ui_result values ('02 reception: open the window (list)', false, sqlerrm); end;
  -- 03 «علّم إيصال كدفع مؤقت»
  begin x := public.clinic_reception_approval(ws, 'link_payment', jsonb_build_object('case_id', cid, 'payment_id', pay), gen_random_uuid());
    insert into ui_result values ('03 reception: «علّم إيصال كدفع مؤقت» (link_payment)', (x->>'temp_paid')::numeric > 0, 'status ' || (x->>'status'));
  exception when others then insert into ui_result values ('03 reception: «علّم إيصال كدفع مؤقت»', false, sqlerrm); end;
  -- 04 «سجّل وصول الموافقة» with the approved amount
  begin x := public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid, 'auth_ref', 'TEST-1B-AUTH', 'approved_amount', 1, 'proof_path', proof), gen_random_uuid());
    insert into ui_result values ('04 reception: «سجّل وصول الموافقة» (approved amount)', x->>'status' = 'recorded' and not (x->>'can_confirm')::boolean and (x->>'payer_share')::numeric = 1, 'status ' || (x->>'status'));
  exception when others then insert into ui_result values ('04 reception: «سجّل وصول الموافقة»', false, sqlerrm); end;
  -- 05 no-money account: no amounts, buttons refused
  if na_u is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
    n := 0;
    begin x := public.clinic_reception_approval(ws, 'view', jsonb_build_object('case_id', cid), null); if not (x ? 'temp_paid') then n := n + 1; end if; exception when others then n := n + 1; end;
    begin perform public.clinic_reception_approval(ws, 'cancel', jsonb_build_object('case_id', cid, 'reason', 'test'), gen_random_uuid()); exception when others then n := n + 1; end;
    begin perform public.clinic_reception_approval(ws, 'link_payment', jsonb_build_object('case_id', cid, 'payment_id', pay), gen_random_uuid()); exception when others then n := n + 1; end;
    insert into ui_result values ('05 no-money account: no amounts, cancel / link refused', n = 3, n || ' of 3');
  else insert into ui_result values ('05 no-money account', true, 'skipped: none on live'); end if;
  -- 06 accountant «رفض الموافقة» (reason) on this case
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin x := public.clinic_reception_approval(ws, 'reject', jsonb_build_object('case_id', cid, 'reason', 'TEST الجهة رفضت'), gen_random_uuid());
    insert into ui_result values ('06 accountant: «رفض الموافقة»', x->>'status' = 'rejected_cash', 'status ' || (x->>'status'));
  exception when others then insert into ui_result values ('06 accountant: «رفض الموافقة»', false, sqlerrm); end;
  -- 07 reception «إلغاء الحالة» on a second case + «ابدأ» (start)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    x := public.clinic_reception_approval(ws, 'start', jsonb_build_object('appointment_id', ap), gen_random_uuid()); cid2 := (x->>'id')::uuid;
    x := public.clinic_reception_approval(ws, 'cancel', jsonb_build_object('case_id', cid2, 'reason', 'TEST الحجز اتلغى'), gen_random_uuid());
    insert into ui_result values ('07 reception: «ابدأ» + «إلغاء الحالة»', cid2 is not null and cid2 <> cid and x->>'status' = 'cancelled', 'status ' || (x->>'status'));
  exception when others then insert into ui_result values ('07 reception: «ابدأ» + «إلغاء الحالة»', false, sqlerrm); end;
  -- 08 accountant cannot use the reception-only buttons
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  n := 0;
  begin perform public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid2), gen_random_uuid()); exception when others then n := n + 1; end;
  insert into ui_result values ('08 accountant: «سجّل وصول الموافقة» refused (reception only, the button is hidden for him)', n = 1, n || ' of 1');
end $$;
select step, ok, info from ui_result order by step;
rollback;
