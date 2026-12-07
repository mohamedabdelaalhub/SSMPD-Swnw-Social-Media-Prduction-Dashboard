-- Live dry-run for 20261206710000_statement_made_approved.sql — self-contained: the migration body verbatim (without begin/commit),
-- then checks with the REAL financial manager on real entries (doctor payouts / requests / reception movements), then ROLLBACK.
-- Read-only function; nothing is written.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206710000 body (verbatim, without begin/commit) =====
-- «كشف الخزينة»: «عملها» و«اعتمدها» بدل عمود «المستخدم» الواحد (owner 2026-12-07 via main chat 7: «دا محتاج يبقي اوضح»). The statement's
-- «المستخدم» is the entry's poster: for a request that someone else approved (e.g. a doctor payout Zeina filed from her drawer and the owner
-- approved) it showed the approver only, and the financial manager thought it was the wrong person.
-- READ-ONLY: public.clinic_finance_entry_people(entry ids) → per entry {made_by, approved_by} (names), from the movement's own source row:
--   * the finance tables that carry a maker and a reviewer (doctor payouts, requests, supplier actions, month-end settlements, treasury
--     transfers, peer handovers, InstaPay / bank deposits, drawer requests, float moves, vouchers, business requests, partner moves, employee
--     debts, advance uses, manual batches, POS settlements, claim payments, cash-case settlements) — matched by id = entries.source_id;
--   * reception movements: the reception journal line (actor) and, when it carries a request_id, that request's maker / reviewer;
--   * otherwise: made_by = the entry's poster, approved_by empty.
-- Same access as the statement / books (clinic_finance.can_view_books). Nothing written, nothing removed. Rollback: supabase/rollbacks/20261206710000_statement_made_approved.rollback.sql

do $$ begin
  if to_regprocedure('public.clinic_finance_entry_people(uuid[])') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.can_view_books()') is null then raise exception 'clinic_finance.can_view_books مش موجودة'; end if;
end $$;

create function public.clinic_finance_entry_people(p_entries uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  -- the same people who can open the statement / the books (clinic_finance.can_view_books: reviewers, and the accountant read-only)
  if public.my_admin_id() is null or not clinic_finance.can_view_books() then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  if p_entries is null or cardinality(p_entries) = 0 then return '{}'::jsonb; end if;
  if cardinality(p_entries) > 1000 then raise exception 'طلب كبير — 1000 حركة بالكتير'; end if;
  return coalesce((
    with e as (select id, source, source_id, created_by from clinic_finance.entries where id = any (p_entries)),
    src as (
      select e.id eid, x.created_by mk, x.reviewed_by ap from e join clinic_finance.doctor_payouts x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.requests x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.supplier_actions x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.month_end_settlements x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.treasury_transfers x on x.id = e.source_id
      union all select e.id, x.created_by, x.decided_by from e join clinic_finance.peer_handovers x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.instapay_deposits x on x.id = e.source_id
      union all select e.id, x.requested_by, x.approved_by from e join clinic_finance.drawer_requests x on x.id = e.source_id
      union all select e.id, x.created_by, coalesce(x.reviewed_by, x.decided_by) from e join clinic_finance.float_moves x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.cash_vouchers x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.business_requests x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.partner_moves x on x.id = e.source_id
      union all select e.id, x.requested_by, x.reviewed_by from e join clinic_finance.employee_debts x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.advance_uses x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.manual_batches x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.pos_settlements x on x.id = e.source_id
      union all select e.id, x.created_by, x.reviewed_by from e join clinic_finance.ec_claim_payments x on x.id = e.source_id
      union all select e.id, x.settle_by, x.settle_reviewed_by from e join clinic_finance.cash_cases x on x.id = e.source_id
      -- reception movements: the reception journal line, and its request when there is one
      union all select e.id, coalesce(q.created_by, j.actor_id), q.reviewed_by
        from e join clinic_reception.journal j on j.id = e.source_id
        left join clinic_reception.requests q on q.id = nullif(j.dimensions->>'request_id', '')::uuid
       where e.source like 'reception\_%'),
    one as (select distinct on (eid) eid, mk, ap from src order by eid, (ap is null), (mk is null))
    select jsonb_object_agg(e.id::text, jsonb_build_object(
             'made_by', coalesce((select name from public.admins where id = coalesce(o.mk, e.created_by)), 'غير مسجل'),
             'approved_by', case when o.ap is not null and o.ap is distinct from coalesce(o.mk, e.created_by)
                                 then (select name from public.admins where id = o.ap)
                                 when o.eid is not null and o.ap is null and o.mk is not null and o.mk is distinct from e.created_by
                                 then (select name from public.admins where id = e.created_by) end))
      from e left join one o on o.eid = e.id), '{}'::jsonb);
end $$;
revoke all on function public.clinic_finance_entry_people(uuid[]) from public, anon;
grant execute on function public.clinic_finance_entry_people(uuid[]) to authenticated;
-- ===== checks =====
create temp table sm_result(step text, ok boolean, detail text) on commit drop;
do $$
declare fm_u uuid; acc_u uuid; x jsonb; ids uuid[]; e record; n int := 0; bad int := 0; rec_u uuid;
begin
  select user_id into fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  select user_id into acc_u from public.admins where id = '55b4f324-bb44-4890-9a4c-e5b4fcb1f750';
  -- a reception login WITHOUT finance view (some reception admins also hold a finance role): checked under its own claims
  for rec_u in select a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null order by a.created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    exit when not clinic_finance.can_view_books();
    rec_u := null;
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  -- 01 doctor payouts: made_by = the payout's creator, approved_by = its reviewer (when different)
  select array_agg(en.id) into ids from (select en.id from clinic_finance.entries en join clinic_finance.doctor_payouts p on p.id = en.source_id
                                          where en.source = 'doctor_payment' order by en.created_at desc limit 30) en;
  x := public.clinic_finance_entry_people(coalesce(ids, '{}'));
  for e in select en.id, (select name from public.admins where id = p.created_by) mk, (select name from public.admins where id = p.reviewed_by) ap, p.created_by, p.reviewed_by
             from clinic_finance.entries en join clinic_finance.doctor_payouts p on p.id = en.source_id where en.id = any (coalesce(ids, '{}')) loop
    n := n + 1;
    if x->(e.id::text)->>'made_by' is distinct from coalesce(e.mk, 'غير مسجل')
       or (e.reviewed_by is not null and e.reviewed_by is distinct from e.created_by and x->(e.id::text)->>'approved_by' is distinct from e.ap) then bad := bad + 1; end if;
  end loop;
  insert into sm_result values ('01 doctor payouts: عملها = اللي طلب، اعتمدها = اللي اعتمد', n > 0 and bad = 0, n || ' rows, ' || bad || ' wrong; sample ' || left(coalesce((select x->(ids[1]::text))::text, ''), 200));
  -- 02 every entry of the last 2 days gets a made_by
  select array_agg(id) into ids from (select id from clinic_finance.entries order by created_at desc limit 300) z;
  x := public.clinic_finance_entry_people(ids);
  insert into sm_result values ('02 every entry has «عملها»', (select count(*) from jsonb_each(x) j where j.value->>'made_by' is null) = 0 and (select count(*) from jsonb_object_keys(x)) = cardinality(ids),
    (select count(*) from jsonb_each(x) j where j.value->>'approved_by' is not null) || ' of ' || cardinality(ids) || ' with «اعتمدها»');
  -- 03 Mariam (accountant, finance view) can read; a reception user cannot
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin x := public.clinic_finance_entry_people(ids[1:5]); insert into sm_result values ('03 accountant can read', true, 'ok');
  exception when others then insert into sm_result values ('03 accountant can read', false, sqlerrm); end;
  if rec_u is null then insert into sm_result values ('04 reception refused', true, 'no reception login without finance view — skipped');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    begin perform public.clinic_finance_entry_people(ids[1:5]); insert into sm_result values ('04 reception (no finance view) refused', false, 'NOT refused');
    exception when others then insert into sm_result values ('04 reception (no finance view) refused', true, sqlerrm); end;
  end if;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from sm_result order by step;
do $$ begin if exists (select 1 from sm_result where not ok) then raise exception 'statement made/approved live check failed'; end if; end $$;
rollback;
