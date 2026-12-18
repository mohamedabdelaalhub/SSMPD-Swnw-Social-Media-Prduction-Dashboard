-- LIVE dry-run of 20261218280000_inbox_stuck_requests.sql — one transaction ending in ROLLBACK; nothing stays.
-- Run as the database owner (ops-bridge). The inbox is read as a REAL active financial manager (claims + role authenticated);
-- results are kept in variables and written to _r only after «reset role». One row per step, all ok = true.
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_stuck()') is not null then raise exception 'already applied — nothing to dry-run'; end if;
end $$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_stuck()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('public.clinic_finance_month_end(text,jsonb)') is null
     or to_regprocedure('public.clinic_finance_cash_voucher_command(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_case_settle(text,jsonb,uuid)') is null then
    raise exception 'طبّق «للمراجعة النهاردة» وحسابات آخر الشهر والسندات وتسوية فروق الخزن الأول'; end if;
end $$;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_stuck;
revoke all on function clinic_finance.review_inbox_before_stuck() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_stuck_requests wrapper
declare r jsonb := clinic_finance.review_inbox_before_stuck(); me uuid := public.my_admin_id(); mgr boolean; rev boolean;
  part jsonb := '[]'::jsonb; x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  rev := coalesce(clinic_finance.allowed('review'), false);
  if mgr then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'month_end_settlement', 'kind', 'month_end_settlement', 'id', st.id,
               'amount', st.amount, 'party', coalesce(pt.name, st.party), 'direction', pt.direction, 'method', st.method,
               'month', st.month, 'reference', st.reference, 'note', st.note, 'register', rg.name, 'at', st.created_at,
               'by', (select a.name from public.admins a where a.id = st.created_by), 'mine', st.created_by = me,
               'approve_blocked', case when st.method = 'cash' and not (sh.status = 'open' and sh.ended_at is null)
                                       then 'الوردية اللي اتعمل عليها الطلب اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_month_end', 'action', 'settle_review') order by st.created_at), '[]'::jsonb)
        into x
        from clinic_finance.month_end_settlements st
        left join clinic_finance.month_end_parties pt on pt.key = st.party
        left join clinic_finance.shifts sh on sh.id = st.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where st.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_voucher', 'kind', v.kind, 'id', v.id, 'voucher_no', v.voucher_no,
               'amount', v.gross - v.withheld, 'gross', v.gross, 'withheld', v.withheld, 'account', v.account, 'reference', v.reference,
               'recipient', v.recipient, 'reason', v.description, 'register', rg.name, 'at', v.created_at,
               'by', (select a.name from public.admins a where a.id = v.created_by), 'mine', v.created_by = me,
               'approve_blocked', case when not (sh.status = 'open' and sh.ended_at is null)
                                       then 'الوردية اللي اتعمل عليها السند اتقفلت — ارفضه واعمل سند جديد' end,
               'note_required', true, 'rpc', 'clinic_finance_cash_voucher_command', 'action', 'review') order by v.created_at), '[]'::jsonb)
        into x
        from clinic_finance.cash_vouchers v
        join clinic_finance.shifts sh on sh.id = v.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where v.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cash_case_settle', 'kind', c.settle_kind, 'id', c.id,
               'amount', abs(c.difference), 'difference', c.difference, 'register', rg.name, 'reason', c.settle_note, 'at', c.settle_at,
               'by', (select a.name from public.admins a where a.id = c.settle_by),
               'mine', c.settle_by = me or sh.cashier_id = me, 'approve_blocked', null,
               'note_required', true, 'rpc', 'clinic_finance_case_settle', 'action', 'review') order by c.settle_at), '[]'::jsonb)
        into x
        from clinic_finance.cash_cases c
        join clinic_finance.shifts sh on sh.id = c.shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where c.settle_status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
do $$
declare fm uuid; fm_u uuid; other uuid; sh uuid; acct text; v_new jsonb; v_old jsonb; vid uuid; it jsonb;
  n_new int; n_old int; c_new int; c_old int; exp_me int; exp_v int; exp_c int; seen boolean; bad int;
begin
  insert into _r(step, ok, detail) values ('01 body applied',
    to_regprocedure('clinic_finance.review_inbox_before_stuck()') is not null
    and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.review_inbox_before_stuck()', 'execute'), 'wrapper + saved body, grants');
  select a.id, a.user_id into fm, fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at limit 1;
  select a.id into other from public.admins a where a.active and a.id is distinct from fm order by a.created_at limit 1;
  -- fixture: a throwaway pending voucher on an ENDED shift by someone else (an orphan: only «رفض» may show)
  select s.id into sh from clinic_finance.shifts s where not (s.status = 'open' and s.ended_at is null) order by s.opened_at desc limit 1;
  select code into acct from clinic_finance.accounts order by code limit 1;
  if fm is null or other is null or sh is null then
    insert into _r(step, ok, detail) values ('02 fixture', false, 'no active FM with a login, no second admin or no ended shift'); return; end if;
  insert into clinic_finance.cash_vouchers(kind, account, shift_id, gross, reference, description, recipient, created_by)
    values ('pay', acct, sh, 1, 'DRYRUN-10B-' || gen_random_uuid(), 'dry-run', 'dry-run', other) returning id into vid;
  select count(*) into exp_me from clinic_finance.month_end_settlements where status = 'pending';
  select count(*) into exp_v from clinic_finance.cash_vouchers where status = 'pending';
  select count(*) into exp_c from clinic_finance.cash_cases where settle_status = 'pending';
  -- as the FM
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated';
  v_new := public.clinic_review_inbox();
  execute 'reset role';
  v_old := clinic_finance.review_inbox_before_stuck();   -- same claims, owner role: the previous body
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  n_new := jsonb_array_length(coalesce(v_new->'requests', '[]')); n_old := jsonb_array_length(coalesce(v_old->'requests', '[]'));
  c_new := coalesce((v_new#>>'{counts,requests}')::int, 0); c_old := coalesce((v_old#>>'{counts,requests}')::int, 0);
  insert into _r(step, ok, detail) values ('02 FM sees the three kinds added to «requests»',
    n_new = n_old + exp_me + exp_v + exp_c and c_new >= c_old and c_new - c_old <= exp_me + exp_v + exp_c,
    'before=' || n_old || ' after=' || n_new || ' settlements=' || exp_me || ' vouchers=' || exp_v || ' case settles=' || exp_c || ' count ' || c_old || '→' || c_new);
  select it2 into it from jsonb_array_elements(v_new->'requests') it2 where it2->>'source' = 'cash_voucher' and it2->>'id' = vid::text;
  insert into _r(step, ok, detail) values ('03 orphaned voucher listed, approve blocked, not mine',
    it is not null and it->>'approve_blocked' is not null and not (it->>'mine')::boolean and it->>'rpc' = 'clinic_finance_cash_voucher_command' and (it->>'amount')::numeric = 1,
    coalesce(it::text, 'missing'));
  select count(*) into bad from jsonb_array_elements(v_new->'requests') e
   where e->>'source' in ('month_end_settlement', 'cash_voucher', 'cash_case_settle') and (e->>'rpc' is null or e->>'action' is null or e->>'id' is null);
  insert into _r(step, ok, detail) values ('04 every new item carries id + rpc + action', bad = 0, bad || ' bad');
  delete from clinic_finance.cash_vouchers where id = vid;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_stuck() set schema public;
alter function public.review_inbox_before_stuck() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
do $$ begin
  insert into _r(step, ok, detail) values ('05 rollback restores the previous inbox',
    to_regprocedure('clinic_finance.review_inbox_before_stuck()') is null
    and (select prosrc not like '%inbox_stuck_requests wrapper%' from pg_proc where oid = 'public.clinic_review_inbox()'::regprocedure)
    and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute'), 'exact');
end $$;
select step, ok, detail from _r order by n;
rollback;
