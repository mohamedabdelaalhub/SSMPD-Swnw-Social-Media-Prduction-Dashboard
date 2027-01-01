-- LIVE DRY-RUN of 20261223235000_cash_case_decided_stays.sql — everything ROLLS BACK. No staff or patient names, no real amounts printed.
-- As postgres, with throwaway actors (@invalid.test), throwaway drawers and shifts. Every row must be ok = true; rows «info» are for reading:
-- The lists run as a throwaway super admin and again as a throwaway financial manager who has the accounting permission row. A failure
-- does not hide the rows before it: it prints as «XX stopped at …».
-- 02 = what the list shows for the real cases before / after (short ids and states only).
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _before on commit drop as select c.id from clinic_finance.cash_cases c where (c.settle_status is null or c.settle_status = 'rejected') and clinic_finance.case_settle_amount(c.id) > 0;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner') and (p.prosrc like '%cash_cases%' or p.proname like 'case_settle%');
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.case_todo_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_case_decide(uuid,text,text,uuid,uuid)') is null or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'cash_cases' and column_name = 'carried_duplicate') then
    raise exception 'طبّق قرار فرق الخزينة وتسويته الأول'; end if;
end $$;

-- the old function stays under a new name and is still called first
alter function clinic_finance.case_settle_amount(uuid) rename to case_settle_amount_before_left;
revoke all on function clinic_finance.case_settle_amount_before_left(uuid) from public, anon, authenticated;

-- the book of the case's drawer after each closed shift from the case's own on; only closes that left the drawer empty (counted 0) say
-- what is really off. Surplus: the smallest amount below 0 at any of them; shortage: the smallest above 0. null = no such close (no cap)
create function clinic_finance.case_settle_left(p_case uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  with k as (select c.difference, s.register_id, s.opened_at, s.id from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id where c.id = p_case),
  net as (select s.id, s.opened_at, s.counted, coalesce((select sum(l.debit - l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                    where e.shift_id = s.id and clinic_finance.is_cash_account(l.account)), 0) v
            from clinic_finance.shifts s join k on k.register_id = s.register_id where s.status <> 'open'),
  run as (select n.id, n.opened_at, n.counted, sum(n.v) over (order by n.opened_at, n.id) book from net n)
  select case when min(k.difference) > 0 then greatest(0, -max(run.book)) else greatest(0, min(run.book)) end
    from run join k on (run.opened_at, run.id) >= (k.opened_at, k.id) where run.counted = 0 having count(*) > 0
$$;
revoke all on function clinic_finance.case_settle_left(uuid) from public, anon, authenticated;

create function clinic_finance.case_settle_amount(p_case uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when a.v > 0 then least(a.v, coalesce(clinic_finance.case_settle_left(p_case), a.v)) else a.v end
    from (select clinic_finance.case_settle_amount_before_left(p_case) v) a
$$;
revoke all on function clinic_finance.case_settle_amount(uuid) from public, anon, authenticated;

create function clinic_finance.case_todo(p_case uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when c.settle_status in ('pending', 'approved') or c.carried_duplicate then null
    when c.status = 'decided' and c.decision = 'correct_records' then null
    when coalesce(clinic_finance.case_settle_amount(c.id), 0) <= 0 then null
    when c.status = 'decided' then 'settle' else 'decide' end
  from clinic_finance.cash_cases c where c.id = p_case
$$;
revoke all on function clinic_finance.case_todo(uuid) from public, anon, authenticated;

create function public.clinic_finance_case_reopen(p_id uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('review'); c clinic_finance.cash_cases%rowtype; why text := btrim(coalesce(p_note, ''));
begin
  if length(why) < 3 then raise exception 'اكتب سبب إعادة الفتح (3 حروف على الأقل)'; end if;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where id = p_id for update;
  if not found then raise exception 'ملف الفرق غير موجود'; end if;
  if exists (select 1 from clinic_finance.shifts s where s.id = c.shift_id and s.cashier_id = me) then
    raise exception 'فرق ورديتك لازم حد تاني يعيد فتحه' using errcode = '42501'; end if;
  if c.status <> 'decided' then raise exception 'الفرق ده لسه ما اتقررش — مفيش قرار يتعاد فتحه'; end if;
  if c.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل' using hint = 'case_settled'; end if;
  if c.carried_duplicate then raise exception 'الفرق ده مكرر من وردية قبلها — افتح حالة الوردية اللي عملت الفرق'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'cash_case_reopen', c.id, jsonb_build_object('note', left(why, 1000), 'before', to_jsonb(c)));
  update clinic_finance.cash_cases set status = 'reviewed', responsibility = null, responsible_id = null, responsibility_note = null, decision = null, decision_note = null,
    settle_status = null, settle_kind = null, settle_note = null, settle_by = null, settle_at = null, settle_reviewed_by = null, settle_reviewed_at = null,
    settle_review_note = null, updated_by = me, updated_at = now() where id = c.id;
  return jsonb_build_object('id', c.id, 'status', 'reviewed');
end $$;
revoke all on function public.clinic_finance_case_reopen(uuid, text) from public, anon;
grant execute on function public.clinic_finance_case_reopen(uuid, text) to authenticated;

create table clinic_finance.case_todo_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.case_todo_saved_defs enable row level security;
revoke all on clinic_finance.case_todo_saved_defs from public, anon, authenticated;

do $$
declare x record; d text; n int; f regprocedure;
begin
  for x in select * from (values
    -- the inbox part that lists the cases: renamed to review_inbox_before_switch by 20261218440000
    (array['clinic_finance.review_inbox_before_switch()', 'public.clinic_review_inbox()'],
     $a$where (c.settle_status is null or c.settle_status = 'rejected') and clinic_finance.case_settle_amount(c.id) > 0;$a$,
     $b$where clinic_finance.case_todo(c.id) is not null;$b$),
    (array['clinic_finance.review_inbox_before_switch()', 'public.clinic_review_inbox()'],
     $a$'kinds', case when c.difference > 0 then '["surplus_income"]'::jsonb else '["shortage_expense","shortage_employee"]'::jsonb end,$a$,
     $b$'kinds', case when c.difference > 0 then '["surplus_income"]'::jsonb
                             when c.status = 'decided' and not (c.responsibility is not distinct from 'employee' and c.decision is not distinct from 'refer_management' and c.responsible_id is not null)
                               then '["shortage_expense"]'::jsonb
                             else '["shortage_expense","shortage_employee"]'::jsonb end,
               'todo', clinic_finance.case_todo(c.id), 'decision', c.decision, 'decision_note', c.decision_note, 'settle_review_note', c.settle_review_note,
               'decided_at', (select max(au.created_at) from clinic_finance.audit au where au.entity_id = c.id and au.action = 'cash_case_decision'),
               'decided_by', (select a.name from clinic_finance.audit au join public.admins a on a.id = au.actor where au.entity_id = c.id
                                and au.action = 'cash_case_decision' order by au.created_at desc limit 1),$b$),
    (array['clinic_finance.review_inbox_before_switch()', 'public.clinic_review_inbox()'],
     $a$and au.action = 'cash_case_needs_review'$a$, $b$and au.action in ('cash_case_needs_review', 'cash_case_reopen')$b$),
    (array['clinic_finance.review_inbox_before_switch()', 'public.clinic_review_inbox()'],
     $a$'action', 'decide')$a$, $b$'action', clinic_finance.case_todo(c.id))$b$),
    (array['public.clinic_finance_case_decide(uuid,text,text,uuid,uuid)'],
     $a$  if p_choice = 'needs_review' then$a$,
     $b$  if c.status = 'decided' and c.decision = 'correct_records' then
    raise exception 'الفرق ده اتقرر قبل كده «طلب تصحيح السجلات» وخلص: «%» — لو لازم يتغيّر، أعد فتحه من «الحسابات» ← «فروق الخزينة»', coalesce(c.decision_note, '—') using hint = 'case_settled'; end if;
  if p_choice = 'needs_review' then$b$),
    (array['public.clinic_finance_case_settle(text,jsonb,uuid)'],
     $a$    if c.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل'; end if;$a$,
     $b$    if c.decision = 'correct_records' then
      raise exception 'الفرق ده اتقرر قبل كده «طلب تصحيح السجلات» وخلص: «%» — لو لازم يتغيّر، أعد فتحه الأول', coalesce(c.decision_note, '—'); end if;
    if c.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل'; end if;$b$),
    (array['ro_inner.clinic_finance_overview()', 'public.clinic_finance_overview()'],
     $a$from clinic_finance.cash_cases cc where cc.status <> 'decided' and$a$, $b$from clinic_finance.cash_cases cc where clinic_finance.case_todo(cc.id) is not null and$b$),
    (array['ro_inner.clinic_finance_overview()', 'public.clinic_finance_overview()'],
     $a$'فروق جرد لسه ماتقفلش قرارها'$a$, $b$'فروق جرد محتاجة قرار أو تسوية'$b$),
    (array['ro_inner.clinic_finance_money_holders(text,jsonb)', 'public.clinic_finance_money_holders(text,jsonb)'],
     $a$where k.status <> 'decided' and clinic_finance.branch_visible(s.branch_id)$a$, $b$where clinic_finance.case_todo(k.id) is not null and clinic_finance.branch_visible(s.branch_id)$b$)
  ) t(sigs, a, b)
  loop
    select to_regprocedure(s) into f from unnest(x.sigs) with ordinality u(s, o) where to_regprocedure(s) is not null order by o limit 1;
    if f is null then raise exception 'function % not found, nothing applied', x.sigs[1]; end if;
    d := pg_get_functiondef(f);
    n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'anchor in % found % times (md5 %): the live body changed, nothing applied', f, n, md5(d); end if;
    insert into clinic_finance.case_todo_saved_defs(sig, def) values (f::text, d) on conflict (sig) do nothing;
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
create function pg_temp.be(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', case when u is null then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
end $f$;
-- a throwaway drawer; then shifts on it: net = what the shift left in the book (surplus → negative)
create function pg_temp.drawer() returns uuid language plpgsql as $f$ declare g uuid := gen_random_uuid(); begin
  insert into clinic_finance.registers select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(r) || jsonb_build_object('id', g, 'name', 'درج تجربة (rollback) ' || g, 'account_code', null, 'assigned_to', null))).*
    from clinic_finance.registers r where r.treasury_kind = 'collection' order by r.id limit 1;
  return g; end $f$;
create function pg_temp.shift(p_reg uuid, p_who uuid, p_days int, p_net numeric) returns uuid language plpgsql as $f$ declare s uuid := gen_random_uuid(); e uuid := gen_random_uuid(); b uuid; begin
  select x.branch_id into b from clinic_finance.registers x where x.id = p_reg;
  insert into clinic_finance.shifts select (jsonb_populate_record(null::clinic_finance.shifts, to_jsonb(q) || jsonb_build_object('id', s, 'register_id', p_reg, 'cashier_id', p_who, 'branch_id', b,
      'opened_at', now() - make_interval(days => p_days), 'closed_at', now() - make_interval(days => p_days) + interval '1 hour')
      || case when to_jsonb(q) ? 'token' then jsonb_build_object('token', gen_random_uuid()) else '{}'::jsonb end)).*
    from clinic_finance.shifts q where q.status = 'reviewed' and q.counted = 0 order by q.closed_at desc limit 1;
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by, branch_id) values (e, 'dryrun', e, 'dry-run', s, p_who, b);
  insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) values (e, '1111', greatest(p_net, 0), greatest(-p_net, 0), b);
  return s; end $f$;
create function pg_temp.kase(p_shift uuid, p_diff numeric, p_decision text, p_note text) returns uuid language plpgsql as $f$ declare k uuid := gen_random_uuid(); begin
  insert into clinic_finance.cash_cases(id, shift_id, difference, status, responsibility, decision, decision_note)
    values (k, p_shift, p_diff, case when p_decision is null then 'recorded' else 'decided' end, case when p_decision is not null then 'process_error' end, p_decision, p_note);
  return k; end $f$;
do $$
declare fu uuid := gen_random_uuid(); cu uuid := gen_random_uuid(); fm uuid; ca uuid; r1 uuid; r2 uuid; r3 uuid; s1 uuid; s2 uuid; s3 uuid; k_old uuid; k_new uuid; k_settle uuid; k_done uuid;
  v jsonb; ov jsonb; mh jsonb; x jsonb; msg text; hnt text; c clinic_finance.cash_cases%rowtype; n0 bigint; n1 bigint; q int; su uuid := gen_random_uuid(); at text := 'grants'; res jsonb := '[]';
begin
begin
  res := res || jsonb_build_array(jsonb_build_array('01 body applied, grants', has_function_privilege('authenticated', 'public.clinic_finance_case_reopen(uuid,text)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_finance_case_reopen(uuid,text)', 'execute') and not has_function_privilege('authenticated', 'clinic_finance.case_todo(uuid)', 'execute'), ''));
  res := res || jsonb_build_array(jsonb_build_array('02 info: real cases listed', true, 'before: ' || coalesce((select string_agg(left(b.id::text, 8), ' ') from _before b), 'none')
    || ' | after: ' || coalesce((select string_agg(left(k.id::text, 8) || '=' || clinic_finance.case_todo(k.id), ' ') from clinic_finance.cash_cases k where clinic_finance.case_todo(k.id) is not null), 'none')));
  res := res || jsonb_build_array(jsonb_build_array('03 no real correct_records case is listed', not exists (select 1 from clinic_finance.cash_cases k where k.decision = 'correct_records' and k.status = 'decided' and clinic_finance.case_todo(k.id) is not null), ''));
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (fu, 'authenticated', 'authenticated', 'cc-fm-' || left(fu::text, 8) || '@invalid.test', now(), now()),
    (cu, 'authenticated', 'authenticated', 'cc-ca-' || left(cu::text, 8) || '@invalid.test', now(), now()),
    (su, 'authenticated', 'authenticated', 'cc-su-' || left(su::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (fu, 'cc-fm-' || left(fu::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true) returning id into fm;
  insert into public.admins(user_id, email, name, role, active) values (cu, 'cc-ca-' || left(cu::text, 8) || '@invalid.test', 'تجربة كاشير (rollback)', 'reception', true) returning id into ca;
  insert into public.admins(user_id, email, name, role, active) values (su, 'cc-su-' || left(su::text, 8) || '@invalid.test', 'تجربة سوبر أدمن (rollback)', 'super_admin', true);
  at := 'throwaway drawers and cases';
  execute 'set local session_replication_role = replica';
  -- a financial manager works through the accounting permission row, as the real ones do
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (fm, 'accounting', true, true, true, false);
  r1 := pg_temp.drawer(); r2 := pg_temp.drawer(); r3 := pg_temp.drawer();
  s1 := pg_temp.shift(r1, ca, 5, -40); s2 := pg_temp.shift(r1, ca, 4, 40); s3 := pg_temp.shift(r1, ca, 3, -15);
  k_old := pg_temp.kase(s1, 40, 'no_employee_charge', 'قرار تجربة قديم'); k_new := pg_temp.kase(s3, 15, null, null);
  k_settle := pg_temp.kase(pg_temp.shift(r2, ca, 3, -7), 7, 'no_employee_charge', 'قرار تجربة'); k_done := pg_temp.kase(pg_temp.shift(r3, ca, 3, -9), 9, 'correct_records', 'تصحيح تجربة');
  execute 'set local session_replication_role = origin';
  select count(*) into n0 from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('04 the rule: levelled old case / new / settle only / finished',
    clinic_finance.case_todo(k_old) is null and clinic_finance.case_settle_amount_before_left(k_old) = 15 and clinic_finance.case_todo(k_new) = 'decide' and clinic_finance.case_settle_amount(k_new) = 15
    and clinic_finance.case_todo(k_settle) = 'settle' and clinic_finance.case_todo(k_done) is null and clinic_finance.case_settle_amount(k_done) = 9,
    concat_ws(' / ', coalesce(clinic_finance.case_todo(k_old), '-'), clinic_finance.case_todo(k_new), clinic_finance.case_todo(k_settle), coalesce(clinic_finance.case_todo(k_done), '-'))));

  at := 'lists as super admin'; perform pg_temp.be(su); execute 'set local role authenticated';
  v := public.clinic_review_inbox(); ov := public.clinic_finance_overview(); mh := public.clinic_finance_money_holders('list', '{}');
  execute 'reset role'; perform pg_temp.be(null);
  select e into x from jsonb_array_elements(v->'requests') e where e->>'id' = k_settle::text;
  res := res || jsonb_build_array(jsonb_build_array('05 inbox: finished and levelled cases gone, the decided one says settle with its decision',
    not exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'source' = 'cash_case' and e->>'id' in (k_old::text, k_done::text))
    and exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'id' = k_new::text and e->>'todo' = 'decide')
    and x->>'todo' = 'settle' and x->>'action' = 'settle' and x->>'decision' = 'no_employee_charge' and x->>'decision_note' = 'قرار تجربة', coalesce(x->>'todo', 'missing')));
  select count(*) into q from jsonb_array_elements(v->'requests') e where e->>'source' = 'cash_case';
  res := res || jsonb_build_array(jsonb_build_array('06 the two counters = the list', q >= 2 and (select (e->>'count')::int from jsonb_array_elements(ov->'needs') e where e->>'kind' = 'cash_cases') = q and (mh->>'differences')::int = q,
    'list ' || q || ' · accounts home ' || coalesce((select e->>'count' from jsonb_array_elements(ov->'needs') e where e->>'kind' = 'cash_cases'), '-') || ' · who holds ' || coalesce(mh->>'differences', '-')));

  at := 'list as financial manager'; perform pg_temp.be(fu); execute 'set local role authenticated'; msg := null;
  begin v := public.clinic_review_inbox(); exception when others then msg := sqlerrm; end;
  execute 'reset role'; perform pg_temp.be(null);
  res := res || jsonb_build_array(jsonb_build_array('06b the financial manager sees the same: new = decide, decided = settle, finished gone', msg is null
    and exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'id' = k_new::text and e->>'todo' = 'decide')
    and exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'id' = k_settle::text and e->>'todo' = 'settle')
    and not exists (select 1 from jsonb_array_elements(v->'requests') e where e->>'id' in (k_old::text, k_done::text)), coalesce(msg, '')));
  at := 'refusals, reopen, settlement request';
  perform pg_temp.be(fu); execute 'set local role authenticated'; msg := null;
  begin perform public.clinic_finance_case_decide(k_done, 'center', 'تجربة قرار تاني', null, gen_random_uuid()); exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  execute 'reset role'; perform pg_temp.be(null);
  res := res || jsonb_build_array(jsonb_build_array('07 «قرّر» on a finished case is refused with the earlier note', coalesce(msg like '%تصحيح تجربة%' and hnt = 'case_settled', false), coalesce(msg, 'accepted')));
  perform pg_temp.be(fu); execute 'set local role authenticated'; msg := null;
  begin perform public.clinic_finance_case_settle('request', jsonb_build_object('id', k_done, 'kind', 'surplus_income', 'note', 'تجربة'), gen_random_uuid()); exception when others then msg := sqlerrm; end;
  execute 'reset role'; perform pg_temp.be(null);
  res := res || jsonb_build_array(jsonb_build_array('08 a settlement on it is refused too', coalesce(msg like '%تصحيح تجربة%', false), coalesce(msg, 'accepted')));
  perform pg_temp.be(cu); execute 'set local role authenticated'; msg := null;
  begin perform public.clinic_finance_case_reopen(k_done, 'تجربة إعادة فتح'); exception when others then msg := sqlerrm; end;
  execute 'reset role'; perform pg_temp.be(null);
  res := res || jsonb_build_array(jsonb_build_array('09 the cashier cannot reopen', msg is not null, coalesce(msg, 'accepted')));
  perform pg_temp.be(fu); execute 'set local role authenticated'; msg := null;
  begin perform public.clinic_finance_case_reopen(k_done, 'تجربة إعادة فتح'); exception when others then msg := sqlerrm; end;
  execute 'reset role'; perform pg_temp.be(null);
  select * into c from clinic_finance.cash_cases where id = k_done;
  res := res || jsonb_build_array(jsonb_build_array('10 reopened by the reviewer, the earlier decision kept in the log', msg is null and c.status = 'reviewed' and c.decision is null and clinic_finance.case_todo(k_done) = 'decide'
    and exists (select 1 from clinic_finance.audit a where a.entity_id = k_done and a.action = 'cash_case_reopen' and a.detail#>>'{before,decision_note}' = 'تصحيح تجربة'), coalesce(msg, c.status)));
  perform pg_temp.be(fu); execute 'set local role authenticated'; msg := null;
  begin perform public.clinic_finance_case_decide(k_settle, 'center', 'تجربة طلب التسوية', null, gen_random_uuid()); exception when others then msg := sqlerrm; end;
  execute 'reset role'; perform pg_temp.be(null);
  select * into c from clinic_finance.cash_cases where id = k_settle; select count(*) into n1 from clinic_finance.entries;
  res := res || jsonb_build_array(jsonb_build_array('11 «اطلب التسوية» files the request, keeps the decision, posts nothing', msg is null and c.settle_status = 'pending' and c.decision_note = 'قرار تجربة' and n1 = n0 and clinic_finance.case_todo(k_settle) is null, coalesce(msg, c.settle_status)));
exception when others then  -- the rows so far still print, with the place it stopped
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z->>0, (z->>1)::boolean, z->>2 from jsonb_array_elements(res) with ordinality w(z, o) order by o;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare x record; begin
  if to_regclass('clinic_finance.case_todo_saved_defs') is null then raise exception '20261223235000 مش متطبّق'; end if;
  for x in select def from clinic_finance.case_todo_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_finance_case_reopen(uuid, text);
drop function clinic_finance.case_todo(uuid);
drop function clinic_finance.case_settle_amount(uuid);
drop function clinic_finance.case_settle_left(uuid);
alter function clinic_finance.case_settle_amount_before_left(uuid) rename to case_settle_amount;
drop table clinic_finance.case_todo_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '12 rollback restores the exact bodies and grants', count(*) = 0, coalesce(string_agg(coalesce(d.sig, z.sig), ', '), 'exact')
  from _defs d full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner') and (p.prosrc like '%cash_cases%' or p.proname like 'case_settle%')) z on z.sig = d.sig
  where d.sig is null or z.sig is null or d.m <> z.m or d.a <> z.a;
select step, ok, detail from _r order by n;
rollback;
