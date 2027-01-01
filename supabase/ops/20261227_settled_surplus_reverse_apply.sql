-- One-time script, on the owner's word only: a platform's share that was booked as surplus income together with a real surplus leaves the income again.
-- Why a script: «أعد فتح الملف» and the platform repair (20261224460000) both refuse a case whose settlement is approved, so no screen can do it.
-- What it does, for ONE settlement (nothing is deleted, the old entry stays):
--   1. a new entry on the case's own shift, dated today, for the platform share ONLY:  Dr 4119 / Cr the drawer. The rest of the surplus stays income:
--      a case can be posted once (entries are unique per source and case), so reversing all of it would leave the real surplus with no way back in.
--   2. the case: settlement «approved» → «rejected», decision «طلب تصحيح السجلات», both with the reason; the whole old row is kept in the audit.
--      With that decision nobody can ask to settle it again.
-- After it, on the screen as usual: the share goes back to its envelope (one asks, another approves).
-- It refuses, and writes nothing: another entry than the one given, an amount that is not exactly the envelope still on its way from that shift, a case
-- not settled as surplus income by that entry, a surplus a patient's receipt was tied to, a live platform repair, or a repair that could not follow.
-- APPLY (COMMIT). Run the dry-run first. Undo: 20261227_settled_surplus_reverse_rollback.sql. Test: tests/settled-surplus-reverse-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- fill in the four values below ONLY after the owner's words in the main chat. Do not commit them to the repo.
select set_config('ssmpd.rev_entry', '', true), set_config('ssmpd.rev_amount', '', true), set_config('ssmpd.rev_reason', '', true), set_config('ssmpd.owner_confirmed', 'no', true);
-- >>> body >>>
do $rev$
declare
  v_entry uuid := nullif(current_setting('ssmpd.rev_entry', true), '')::uuid; v_amount numeric := nullif(current_setting('ssmpd.rev_amount', true), '')::numeric;
  v_why text := btrim(coalesce(current_setting('ssmpd.rev_reason', true), '')); own uuid; c clinic_finance.cash_cases%rowtype; s clinic_finance.shifts%rowtype;
  e clinic_finance.entries%rowtype; q record; before_ numeric; income_ numeric; n int; new_id uuid; src uuid := gen_random_uuid();
begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'محتاج كلمة المالك — ssmpd.owner_confirmed'; end if;
  if v_entry is null or v_amount is null or length(v_why) < 5 then raise exception 'حدد القيد والمبلغ والسبب'; end if;
  select x.admin_id into own from clinic_finance.owner_override x join public.admins a on a.id = x.admin_id where x.scope = 'contracts' and a.active limit 1;
  if own is null then raise exception 'حساب المالك مش موجود'; end if;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where settle_entry_id = v_entry for update;
  if not found or c.settle_status is distinct from 'approved' or c.settle_kind is distinct from 'surplus_income' or c.status <> 'decided' then
    raise exception 'القيد ده مش تسوية زيادة معتمدة على ملف فرق (أو اترجع قبل كده)'; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  select * into e from clinic_finance.entries where id = v_entry;
  if e.source <> 'cash_case_settlement' or e.shift_id is distinct from c.shift_id then raise exception 'القيد مش على وردية الملف'; end if;
  select count(*) into n from clinic_finance.lines l where l.entry_id = v_entry
     and ((l.account = '4119' and l.credit >= v_amount and l.debit = 0) or (clinic_finance.is_cash_account(l.account) and l.debit >= v_amount and l.credit = 0));
  if n <> 2 or (select count(*) from clinic_finance.lines l where l.entry_id = v_entry) <> 2 then raise exception 'سطور القيد مش زي المتوقع — المبلغ أو الحسابات مختلفة'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements z where z.case_id = c.id) then raise exception 'فيه تحصيل مريض اتاخد من الزيادة دي'; end if;
  if exists (select 1 from clinic_finance.platform_repairs x where x.case_id = c.id and x.status in ('pending', 'approved')) then raise exception 'فيه رجوع لفلوس المنصات على الملف ده بالفعل'; end if;
  if (select coalesce(sum(h.total), 0) from clinic_finance.platform_handovers h where h.from_shift = c.shift_id and h.status = 'in_transit') <> v_amount then
    raise exception 'المبلغ مش زي ظرف المنصات اللي لسه في الطريق من الوردية دي'; end if;
  before_ := clinic_finance.treasury_balance(s.register_id);
  income_ := (select sum(l.credit - l.debit) from clinic_finance.lines l where l.account = '4119');
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('cash_case_settlement', src, 'نصيب منصات اتسجل إيراد زيادة خزينة بالغلط — ' || left(v_why, 300), c.shift_id, own) returning id into new_id;
  insert into clinic_finance.lines(entry_id, account, debit, credit) select new_id, l.account, case when l.credit > 0 then v_amount else 0 end, case when l.debit > 0 then v_amount else 0 end from clinic_finance.lines l where l.entry_id = v_entry order by l.debit;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (own, 'cash_case_settle_reversed', c.id,
    jsonb_build_object('entry', v_entry, 'amount', v_amount, 'reversed_by', new_id, 'note', left(v_why, 1000), 'before', to_jsonb(c)));
  update clinic_finance.cash_cases set settle_status = 'rejected', settle_entry_id = null, settle_reviewed_by = own, settle_reviewed_at = now(),
    decision = 'correct_records', decision_note = left(v_why, 1000), settle_review_note = left(v_why, 1000), updated_by = own, updated_at = now() where id = c.id;
  if clinic_finance.treasury_balance(s.register_id) <> before_ - v_amount
     or (select sum(l.credit - l.debit) from clinic_finance.lines l where l.account = '4119') <> income_ - v_amount then
    raise exception 'الأرصدة ما طلعتش زي المتوقع — مفيش حاجة اتسجلت'; end if;
  select * into q from clinic_finance.platform_repair_plan(c.id);
  if q.why is not null or q.share <> v_amount or q.shortage <> 0 then raise exception 'رجوع فلوس المنصات مش هينفع بعد العكس: %', coalesce(q.why, 'المبلغ مختلف أو جزء منه غطّى عجز قديم'); end if;
  perform set_config('ssmpd.rev_case', c.id::text, true);
end $rev$;
-- <<< body <<<
-- one row: the case is finished, and what the platform repair will offer
select left(c.id::text, 8) as case_, c.settle_status, c.decision, clinic_finance.case_todo(c.id) is null as nothing_left_to_settle, (q.why is null and q.share > 0) as platform_repair_possible, q.shortage = 0 as no_shortage
  from clinic_finance.cash_cases c left join lateral clinic_finance.platform_repair_plan(c.id) q on true where c.id = nullif(current_setting('ssmpd.rev_case', true), '')::uuid;
commit;
