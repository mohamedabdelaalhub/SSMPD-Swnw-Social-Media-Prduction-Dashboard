-- LIVE dry-run of 20261218290000_inbox_cases_late.sql — one transaction ending in ROLLBACK; nothing stays.
-- Run as the database owner (ops-bridge). Self-contained fixture: a throwaway reviewed shift (copied from a real one) with a cash book of
-- 100 and a throwaway cash case of −10 (rows inserted with triggers off). The inbox and the decide RPC run as a REAL active financial
-- manager (claims + role authenticated); results are kept in variables and written to _r only after «reset role». All ok = true.
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_cases()') is not null then raise exception 'already applied — nothing to dry-run'; end if;
end $$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_cases()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('public.clinic_finance_case_step(uuid,text,text,text,uuid,text)') is null
     or to_regprocedure('public.clinic_finance_case_settle(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null
     or to_regclass('clinic_finance.peer_handovers') is null then
    raise exception 'طبّق «للمراجعة النهاردة» وفروق الخزينة وتسويتها وتسليم الزميل الأول'; end if;
end $$;

-- (a) the «قرّر» sheet: one call for the FM
create function public.clinic_finance_case_decide(p_id uuid, p_choice text, p_note text, p_person uuid default null, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('review'); c clinic_finance.cash_cases%rowtype; s clinic_finance.shifts%rowtype;
  note text := btrim(coalesce(p_note, '')); k text; who uuid;
begin
  if p_choice is null or p_choice not in ('center', 'employee', 'needs_review') then raise exception 'اختار القرار' using hint = 'case_choice'; end if;
  if length(note) < 3 then raise exception 'اكتب السبب (3 حروف على الأقل)'; end if;
  select * into c from clinic_finance.cash_cases where id = p_id;
  if not found then raise exception 'ملف الفرق غير موجود'; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  if s.cashier_id = me then raise exception 'لا يمكن التحقيق في فرق ورديتك بنفسك' using errcode = '42501'; end if;
  if c.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل' using hint = 'case_settled'; end if;
  if p_choice = 'needs_review' then
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_needs_review', c.id, jsonb_build_object('note', left(note, 1000)));
    return jsonb_build_object('id', c.id, 'choice', p_choice, 'status', c.status);
  end if;
  if p_choice = 'employee' and c.difference > 0 then raise exception 'الزيادة مبتتحمّلش على موظف — اختار «إيراد»' using hint = 'case_choice'; end if;
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  who := case when p_choice = 'employee' then coalesce(p_person, s.cashier_id) end;
  k := case when c.difference > 0 then 'surplus_income' when p_choice = 'employee' then 'shortage_employee' else 'shortage_expense' end;
  if c.status = 'recorded' then perform public.clinic_finance_case_step(c.id, 'review', note); c.status := 'reviewed'; end if;
  if c.status = 'reviewed' then
    perform public.clinic_finance_case_step(c.id, 'responsibility', note, case when p_choice = 'employee' then 'employee' else 'no_employee_fault' end, who);
    c.status := 'responsibility';
  end if;
  if c.status = 'responsibility' then
    perform public.clinic_finance_case_step(c.id, 'decision', note, null, null, case when p_choice = 'employee' then 'refer_management' else 'no_employee_charge' end);
  end if;
  perform public.clinic_finance_case_settle('request', jsonb_build_object('id', c.id, 'kind', k, 'note', note), p_token);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_decide', c.id, jsonb_build_object('choice', p_choice, 'kind', k, 'person', who));
  return jsonb_build_object('id', c.id, 'choice', p_choice, 'kind', k, 'settle_status', 'pending');
end $$;
revoke all on function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid) from public, anon;
grant execute on function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid) to authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_cases;
revoke all on function clinic_finance.review_inbox_before_cases() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_cases_late wrapper
declare r jsonb := clinic_finance.review_inbox_before_cases(); me uuid := public.my_admin_id(); rev boolean;
  cases jsonb := '[]'::jsonb; late jsonb := '[]'::jsonb; hs jsonb; n int; nl int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  rev := coalesce(clinic_finance.allowed('review'), false);
  -- (b) transfers to the main: late flag on the existing rows
  if jsonb_typeof(r->'handovers') = 'array' and jsonb_array_length(r->'handovers') > 0 then
    select coalesce(jsonb_agg(h || jsonb_build_object('hours', floor(extract(epoch from now() - (h->>'at')::timestamptz) / 3600),
             'late', (h->>'at')::timestamptz < now() - interval '12 hours') order by ord), '[]'::jsonb)
      into hs from jsonb_array_elements(r->'handovers') with ordinality x(h, ord);
    r := jsonb_set(r, '{handovers}', hs);
  end if;
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_case', 'kind', case when c.difference > 0 then 'surplus' else 'shortage' end,
               'id', c.id, 'amount', clinic_finance.case_settle_amount(c.id), 'difference', c.difference, 'status', c.status,
               'register', rg.name, 'cashier_id', sh.cashier_id, 'by', (select a.name from public.admins a where a.id = sh.cashier_id),
               'at', coalesce(sh.closed_at, c.updated_at), 'mine', sh.cashier_id = me, 'settle_status', c.settle_status,
               'kinds', case when c.difference > 0 then '["surplus_income"]'::jsonb else '["shortage_expense","shortage_employee"]'::jsonb end,
               'last_note', (select au.detail->>'note' from clinic_finance.audit au where au.entity_id = c.id and au.action = 'cash_case_needs_review'
                              order by au.created_at desc limit 1),
               'rpc', 'clinic_finance_case_decide', 'action', 'decide') order by coalesce(sh.closed_at, c.updated_at)), '[]'::jsonb)
        into cases
        from clinic_finance.cash_cases c join clinic_finance.shifts sh on sh.id = c.shift_id
        left join clinic_finance.registers rg on rg.id = sh.register_id
       where (c.settle_status is null or c.settle_status = 'rejected') and clinic_finance.case_settle_amount(c.id) > 0;
    exception when others then cases := '[]'::jsonb; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'late_handover', 'kind', case when h.end_of_shift then 'end_of_shift' else 'peer' end,
               'id', h.id, 'amount', case when ts.cashier_id = me then null else h.amount end,
               'from', (select a.name from public.admins a where a.id = fs.cashier_id), 'to', (select a.name from public.admins a where a.id = ts.cashier_id),
               'register', rg.name, 'at', h.created_at, 'hours', floor(extract(epoch from now() - h.created_at) / 3600), 'late', true,
               'to_shift_open', ts.status = 'open' and ts.ended_at is null, 'readonly', true, 'mine', true) order by h.created_at), '[]'::jsonb)
        into late
        from clinic_finance.peer_handovers h join clinic_finance.shifts fs on fs.id = h.from_shift join clinic_finance.shifts ts on ts.id = h.to_shift
        left join clinic_finance.registers rg on rg.id = ts.register_id
       where h.status = 'pending' and h.created_at < now() - interval '12 hours';
    exception when others then late := '[]'::jsonb; end;
  end if;
  select count(*) into n from jsonb_array_elements(cases) e where not coalesce((e->>'mine')::boolean, false);
  nl := jsonb_array_length(late)
      + coalesce((select count(*) from jsonb_array_elements(coalesce(r->'handovers', '[]'::jsonb)) e where coalesce((e->>'late')::boolean, false)), 0);
  if jsonb_array_length(cases) + jsonb_array_length(late) > 0 then
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || cases || late);
  end if;
  if n > 0 then
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  end if;
  r := jsonb_set(r, '{counts,late_handovers}', to_jsonb(nl));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
do $$
declare fm uuid; fm_u uuid; other uuid; src clinic_finance.shifts%rowtype; sh uuid := gen_random_uuid(); cid uuid := gen_random_uuid(); eid uuid := gen_random_uuid();
  v jsonb; row_ jsonb; r4 jsonb; r5 jsonb; e4 text; e5 text; st4 text; c clinic_finance.cash_cases%rowtype; nlate int;
begin
  insert into _r(step, ok, detail) values ('01 body applied',
    to_regprocedure('clinic_finance.review_inbox_before_cases()') is not null
    and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
    and has_function_privilege('authenticated', 'public.clinic_finance_case_decide(uuid,text,text,uuid,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.review_inbox_before_cases()', 'execute'), 'wrapper + decide RPC, grants');
  select a.id, a.user_id into fm, fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at limit 1;
  select a.id into other from public.admins a where a.active and a.id is distinct from fm order by a.created_at limit 1;
  select s.* into src from clinic_finance.shifts s where s.status = 'reviewed' order by s.opened_at desc limit 1;
  if fm is null or other is null or src.id is null then
    insert into _r(step, ok, detail) values ('02 fixture', false, 'no active FM with a login / second admin / reviewed shift'); return; end if;
  begin
    execute 'set local session_replication_role = replica';
    insert into clinic_finance.shifts select (jsonb_populate_record(null::clinic_finance.shifts, to_jsonb(src) || jsonb_build_object('id', sh, 'cashier_id', other))).*;
    -- replica skips the aa_stamp_branch triggers and branch_id has no default on live: stamp it from the copied shift
    insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by, branch_id) values (eid, 'dryrun', eid, 'dry-run', sh, fm, src.branch_id);
    insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) values (eid, '1111', 100, 0, src.branch_id);
    insert into clinic_finance.cash_cases(id, shift_id, difference) values (cid, sh, -10);
    execute 'set local session_replication_role = origin';
  exception when others then
    execute 'set local session_replication_role = origin';
    insert into _r(step, ok, detail) values ('02 fixture', false, left(sqlerrm, 300)); return;
  end;
  insert into _r(step, ok, detail) values ('02 fixture: throwaway reviewed shift + cash case −10', clinic_finance.case_settle_amount(cid) > 0,
    'settle amount ' || clinic_finance.case_settle_amount(cid));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  begin r4 := public.clinic_finance_case_decide(cid, 'needs_review', 'اختبار تراجع — يحتاج مراجعة'); exception when others then e4 := sqlerrm; end;
  begin r5 := public.clinic_finance_case_decide(cid, 'center', 'اختبار تراجع — على المركز', null, gen_random_uuid()); exception when others then e5 := sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select x into row_ from jsonb_array_elements(v->'requests') x where x->>'source' = 'cash_case' and x->>'id' = cid::text;
  select count(*) into nlate from jsonb_array_elements(v->'requests') x where x->>'source' = 'late_handover';
  insert into _r(step, ok, detail) values ('03 FM inbox lists the case (cash_case, not mine, kinds, decide RPC)',
    row_ is not null and not (row_->>'mine')::boolean and row_->>'rpc' = 'clinic_finance_case_decide' and row_->'kinds' ? 'shortage_employee'
    and (v#>>'{counts,late_handovers}') is not null,
    coalesce(row_::text, 'missing') || ' · late colleague handovers ' || nlate || ' · late total ' || coalesce(v#>>'{counts,late_handovers}', '?'));
  st4 := r4->>'status';   -- read from the RPC's answer (step 05 already moved the case)
  insert into _r(step, ok, detail) values ('04 «يحتاج مراجعة»: note stored, nothing moves', e4 is null and st4 = 'recorded'
    and exists (select 1 from clinic_finance.audit where entity_id = cid and action = 'cash_case_needs_review'), coalesce(e4, 'status ' || st4));
  select * into c from clinic_finance.cash_cases where id = cid;
  insert into _r(step, ok, detail) values ('05 «على المركز»: real steps + real settle request, waits for the 2nd person',
    e5 is null and c.status = 'decided' and c.settle_status = 'pending' and c.settle_kind = 'shortage_expense' and c.settle_by = fm,
    coalesce(e5, c.status || ' / ' || coalesce(c.settle_status, '-') || ' / ' || coalesce(c.settle_kind, '-')));
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_cases() set schema public;
alter function public.review_inbox_before_cases() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_case_decide(uuid, text, text, uuid, uuid);
-- <<< rollback <<<
do $$ begin
  insert into _r(step, ok, detail) values ('06 rollback restores the previous inbox',
    to_regprocedure('clinic_finance.review_inbox_before_cases()') is null and to_regprocedure('public.clinic_finance_case_decide(uuid,text,text,uuid,uuid)') is null
    and (select prosrc not like '%inbox_cases_late wrapper%' from pg_proc where oid = 'public.clinic_review_inbox()'::regprocedure)
    and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute'), 'exact');
end $$;
select step, ok, detail from _r order by n;
rollback;
