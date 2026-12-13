-- Live dry-run for RCM phase 1c/1d (finance screen «موافقات التأمين والأعمار», finance-approval-cases.js) — rule 9 RPC proof per REAL role
-- on top of the applied 20261213100000/200000, with the 20261213300000 body verbatim (rolled back with the rest). Output = step /
-- true-false / statuses only (no patient data, no amounts). Inside the transaction only: one dummy bank-account row (no real number).
begin;
-- ===== migration 20261213300000 body (verbatim, without begin/commit) =====
-- >>> body (copied verbatim into tests/approval-cases-finance-live-rollback.sql) >>>
do $$ declare d text; n int;
  a constant text := $a$'approved_by', clinic_reception.admin_name(rf.approved_by),$a$;
begin
  if to_regprocedure('clinic_reception.approval_case_json(uuid,boolean,uuid)') is null then raise exception 'طبّق 20261213100000 الأول'; end if;
  if exists (select 1 from clinic_reception.approval_cases_saved_defs where name = 'approval_case_json_before_refund_me') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في approval_case_json اتغيّرت (md5 %)', md5(d); end if;
  insert into clinic_reception.approval_cases_saved_defs(name, def) values ('approval_case_json_before_refund_me', d);
  execute replace(d, a, a || $b$ 'approved_by_me', rf.approved_by is not null and rf.approved_by = p_me,$b$);
  if (select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure) <> 'v' then
    alter function clinic_reception.approval_case_json(uuid, boolean, uuid) volatile; end if;
end $$;
revoke all on function clinic_reception.approval_case_json(uuid, boolean, uuid) from public, anon, authenticated;
-- <<< body end <<<
create temp table fin_result(step text, ok boolean, info text) on commit drop;
do $$
declare ws uuid; rec uuid; rec_u uuid; acc uuid; acc_u uuid; fm uuid; fm_u uuid; sup uuid; sup_u uuid; pat uuid; br uuid; aid uuid; x jsonb; n int; e text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select a.id, a.user_id into rec, rec_u from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner')) order by a.created_at, a.id limit 1;
  select a.id, a.user_id into acc, acc_u from public.admins a where a.active and a.role = 'accountant' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager')) order by a.created_at, a.id limit 1;
  select a.id, a.user_id into fm, fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at, a.id limit 1;
  select a.id, a.user_id into sup, sup_u from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
  select p.id into pat from clinic_reception.patients p where p.workspace_id = ws order by p.id limit 1;
  insert into fin_result values ('00 roles', rec_u is not null and acc_u is not null and fm_u is not null and sup_u is not null and pat is not null,
    'reception ' || (rec_u is not null) || ' accountant ' || (acc_u is not null) || ' fm ' || (fm_u is not null) || ' super ' || (sup_u is not null));
  if acc_u is null or fm_u is null or rec_u is null then return; end if;
  insert into fin_result values ('01 approval_case_json carries approved_by_me (20261213300000), still volatile',
    position('approved_by_me' in pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure)) > 0
      and (select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure) = 'v', 'patched');
  -- 02 the screen list: accountant, FM, super admin
  n := 0;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin x := public.clinic_finance_approval_cases(null, null); if x ? 'rows' and x ? 'summary' then n := n + 1; end if; exception when others then e := sqlerrm; end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin x := public.clinic_finance_approval_cases(null, null); if x ? 'rows' then n := n + 1; end if; exception when others then e := sqlerrm; end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sup_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sup_u::text, true);
  begin x := public.clinic_finance_approval_cases(null, null); if x ? 'rows' then n := n + 1; end if; exception when others then e := sqlerrm; end;
  insert into fin_result values ('02 «موافقات التأمين والأعمار» opens for accountant / FM / super admin', n = 3, n || ' of 3 ' || coalesce(e, ''));
  -- 03 reception: the screen and the bank accounts are refused (the tab is hidden for it)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  n := 0;
  begin perform public.clinic_finance_approval_cases(null, null); exception when others then n := n + 1; end;
  begin perform public.clinic_finance_patient_bank_command('search', '{}'); exception when others then n := n + 1; end;
  insert into fin_result values ('03 reception refused (screen + bank accounts)', n = 2, n || ' of 2');
  -- 04 accountant: «حسابات المرضى البنكية» search (masked, no key needed)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin x := public.clinic_finance_patient_bank_command('search', '{}'); insert into fin_result values ('04 accountant: accounts list (masked)', x ? 'rows', 'rows ' || jsonb_array_length(x->'rows'));
  exception when others then insert into fin_result values ('04 accountant: accounts list (masked)', false, sqlerrm); end;
  -- 05 accountant «+ حساب جديد»: without the Vault key → clear refusal; with it → pending
  begin x := public.clinic_finance_patient_bank_command('propose', jsonb_build_object('patient_id', pat, 'holder_name', 'TEST HOLDER', 'bank_name', 'TEST BANK',
         'account_no', '1234567890', 'iban', 'EG380019000500000000263180002', 'relationship', 'friend'));
    insert into fin_result values ('05 accountant: new account (key present) → pending a second person', x->>'status' = 'pending' and not (x ? 'iban'), 'status ' || (x->>'status'));
  exception when others then insert into fin_result values ('05 accountant: new account without the Vault key → clear refusal', sqlerrm like '%مفتاح تشفير الحسابات البنكية%', sqlerrm); end;
  -- 06 an in-txn account (dummy bytes): accountant «اعتماد» of his own refused; FM approves; accountant «إظهار» refused; FM «إظهار» reaches the key
  insert into clinic_finance.patient_bank_accounts(branch_id, workspace_id, patient_id, holder_name_enc, account_no_enc, iban_enc, bank_name, holder_hint, last4, iban_last4, iban_hash, relationship, created_by)
    values (clinic_reception.rcm_ws_branch(ws), ws, pat, '\x00', '\x00', '\x00', 'TEST BANK', 'TE***', '7890', '0002', 'test-' || gen_random_uuid(), 'self', acc) returning id into aid;
  n := 0;
  begin perform public.clinic_finance_patient_bank_command('approve', jsonb_build_object('id', aid)); exception when others then n := n + 1; end;
  begin perform public.clinic_finance_patient_bank_command('reveal', jsonb_build_object('id', aid, 'reason', 'TEST')); exception when others then if sqlerrm like '%للمدير المالي أو السوبر أدمن بس%' then n := n + 1; end if; end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin x := public.clinic_finance_patient_bank_command('approve', jsonb_build_object('id', aid)); if x->>'status' = 'active' then n := n + 1; end if; exception when others then e := sqlerrm; end;
  begin perform public.clinic_finance_patient_bank_command('reveal', jsonb_build_object('id', aid, 'reason', 'TEST')); n := n + 1;
  exception when others then if sqlerrm like '%مفتاح تشفير%' or sqlerrm like '%pgp%' or sqlerrm like '%Wrong key%' or sqlerrm like '%corrupt%' then n := n + 1; end if; e := sqlerrm; end;
  insert into fin_result values ('06 maker≠checker on accounts; «إظهار» accountant refused, FM passes the role check (then the key / dummy bytes)', n = 4, n || ' of 4 · ' || coalesce(e, ''));
end $$;
select step, ok, info from fin_result order by step;
rollback;
