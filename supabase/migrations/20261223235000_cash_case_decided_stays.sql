-- A decided cash difference never asks for a decision again (owner 2026-12-23, relayed by the main chat).
-- Bug: the review inbox listed every case with no settlement and an amount left, without looking at the decision. A case decided weeks ago
-- came back with «قرّر», and pressing it filed a settlement against that decision. The accounts home and «مين لسه عنده فلوس» counted by
-- another rule (status only), so the numbers and the list disagreed.
-- Now ONE rule, clinic_finance.case_todo(case), for the list and for both counters:
--   'decide'  no decision yet and an amount is left to settle;
--   'settle'  decided, and the drawer's book is still off: only the settlement is missing. Shown with the earlier decision, not as undecided;
--   null      nothing to do: decided «طلب تصحيح السجلات» (correct_records = finished), settlement waiting or approved, or nothing left to settle.
-- clinic_finance_case_decide and the settlement request refuse a correct_records case and quote the earlier note.
-- Reopening is a separate act: public.clinic_finance_case_reopen(id, reason) — reviewer, never the shift's own cashier, reason required, no
-- settlement waiting or approved. The whole earlier decision is kept in the audit row and the case goes back to «المسؤولية».
-- Second cause: the amount left of EVERY case was measured on the drawer's balance today, so one new difference revived all the older cases
-- of that drawer, and settling an old one would have used up the new one. clinic_finance.case_settle_amount is now also capped by what
-- stayed off without a break from the case's own shift until today (clinic_finance.case_settle_left): once a later close left the drawer
-- empty and its book level, the older case has nothing left. It can only lower an amount, never raise one.
-- No data is touched by this file and no entry is posted. Anchored patches of the live bodies (each found exactly once, or nothing applies);
-- the old bodies are saved in clinic_finance.case_todo_saved_defs.
-- Rollback: supabase/rollbacks/20261223235000_cash_case_decided_stays.rollback.sql — Live dry-run: tests/cash-case-decided-live-rollback.sql
begin;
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
commit;
