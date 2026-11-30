-- Live rollback test for 20261129240000_finance_only_money_approvals.sql («اقفل الموافقات على المالي», owner 2026-11-29).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept.
-- First row: how many requests are pending NOW per kind (they will wait for finance after the apply).
-- Then, for EVERY money kind, on the LIVE reception workspace (bare pending test requests by Mazen, rolled back):
--   a reception user who is NOT a finance reviewer, given the workspace 'review' capability inside the txn → approve refused + reject refused
--   · Mazen (the requester, also given 'review') → refused · a real financial_manager → reject goes through (status rejected).
-- Bare rows: each test request is inserted as 'expense' and its kind updated (the insert-time checks of some kinds need real
-- receipts / invoices; the new gate runs before any kind logic). Users call only the public RPC. Output: (step, ok, detail).
do $g$ begin
  if to_regprocedure('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)') is not null then
    raise exception '20261129240000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

insert into _r(step, ok, detail) select 'pending NOW (will wait for finance after the apply)', true,
  coalesce((select string_agg(kind || '=' || n, ', ' order by kind) from (select kind, count(*) n from clinic_reception.requests where status = 'pending' group by kind) x), 'none');

-- ===== migration body (as in supabase/migrations/20261129240000_finance_only_money_approvals.sql, without begin/commit) =====

do $$ begin
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null then
    raise exception 'review_operation / clinic_finance.allowed غير موجودة'; end if;
  if to_regprocedure('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create or replace function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'receipt_amount_fix',
                    'doctor_payout', 'supplier_payout', 'expense', 'fund',
                    'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment')
$$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_finance_only;
revoke all on function clinic_reception.review_operation_before_finance_only(uuid, jsonb, uuid) from public, anon, authenticated;

create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_kind text;
begin
  select kind into v_kind from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
  if clinic_reception.money_request_kind(v_kind) and not clinic_finance.allowed('review') then
    raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501';
  end if;
  return clinic_reception.review_operation_before_finance_only(p_workspace, p_payload, p_me);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;


-- ===== test =====
do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; fm_sub uuid; rec2_sub uuid; rec2 uuid; cand record; k text; q uuid;
  a1 text; a2 text; a3 text; a4 text; st text;
  kinds text[] := array['refund','service_void','method_fix','credit_note','package_cancel','receipt_amount_fix','doctor_payout','supplier_payout','expense','fund',
                        'claim_correction','claim_submit','claim_contractual','claim_loss','claim_payment'];
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  select user_id into fm_sub from public.admins where role = 'financial_manager' and active and user_id is not null order by created_at limit 1;
  for cand in select a.user_id, a.id from public.admins a where a.role = 'reception' and a.active and a.user_id is not null and a.id <> me order by a.created_at loop
    perform set_config('request.jwt.claims', json_build_object('sub', cand.user_id, 'role', 'authenticated')::text, true);
    if not clinic_finance.allowed('review') then rec2_sub := cand.user_id; rec2 := cand.id; exit; end if;
  end loop;
  perform set_config('request.jwt.claims', json_build_object('sub', fm_sub, 'role', 'authenticated')::text, true);
  insert into _r(step, ok, detail) values ('live workspace + Mazen + reception non-reviewer + financial_manager (allowed review)', w is not null and me is not null and rec2 is not null and fm_sub is not null and clinic_finance.allowed('review'), null);
  if w is null or me is null or rec2 is null or fm_sub is null then return; end if;
  -- give the reception user AND Mazen the workspace 'review' capability inside the txn (the hole being closed)
  insert into clinic_reception.members as m (workspace_id, admin_id, capabilities) values (w, rec2, array['view','review']), (w, me, array['view','review'])
    on conflict (workspace_id, admin_id) do update set capabilities = array(select distinct unnest(m.capabilities || array['review']));
  foreach k in array kinds loop
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (w, 'expense', gen_random_uuid(), 10, '{}', 'اختبار تراجع — موافقة مالية', 'x', me) returning id into q;
    update clinic_reception.requests set kind = k where id = q;
    a1 := null; a2 := null; a3 := null; a4 := null;
    perform set_config('request.jwt.claims', json_build_object('sub', rec2_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'تمام'), gen_random_uuid()); a1 := 'NOT refused'; exception when others then a1 := sqlerrm; end;
    begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', false, 'note', 'مرفوض للاختبار'), gen_random_uuid()); a2 := 'NOT refused'; exception when others then a2 := sqlerrm; end;
    execute 'reset role';
    perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', false, 'note', 'مرفوض للاختبار'), gen_random_uuid()); a3 := 'NOT refused'; exception when others then a3 := sqlerrm; end;
    execute 'reset role';
    perform set_config('request.jwt.claims', json_build_object('sub', fm_sub, 'role', 'authenticated')::text, true); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(w, 'request_review', jsonb_build_object('id', q, 'approve', false, 'note', 'راجعت — مرفوض للاختبار'), gen_random_uuid()); a4 := 'ok'; exception when others then a4 := sqlerrm; end;
    execute 'reset role';
    select status into st from clinic_reception.requests where id = q;
    insert into _r(step, ok, detail) values (k || ': reception(review) approve ✗ · reject ✗ · requester ✗ · FM reject ✓',
      a1 like '%للمدير المالي أو الإدارة بس%' and a2 like '%للمدير المالي أو الإدارة بس%' and a3 <> 'NOT refused' and a4 = 'ok' and st = 'rejected',
      left(a1, 50) || ' | ' || left(a2, 50) || ' | ' || left(a3, 50) || ' | ' || left(a4, 60) || ' | ' || st);
  end loop;
end $t$;

-- ===== the rollback body (as in supabase/rollbacks/20261129240000_finance_only_money_approvals.rollback.sql) =====
drop function clinic_reception.review_operation(uuid, jsonb, uuid);
alter function clinic_reception.review_operation_before_finance_only(uuid, jsonb, uuid) rename to review_operation;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;
drop function if exists clinic_reception.money_request_kind(text);
insert into _r(step, ok, detail) values ('rollback body restores', to_regprocedure('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)') is null
  and to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is not null, null);
select step, ok, detail from _r order by n;
rollback;
