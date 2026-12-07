-- Rollback of 20261206610000_cash_case_amount_fix.sql: every fixed case goes back to its saved row (amount, status, notes), then the
-- guard, the log and the two columns are dropped. Refuses if a fixed case was changed after the fix (a later step / settlement).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cash_case_fixes') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cash_case_fixes f join clinic_finance.cash_cases c on c.id = f.case_id
              where f.after is not null and to_jsonb(c) <> f.after) then
    raise exception 'فيه حالة اتعدّلت بعد التصليح (خطوة أو تسوية) — راجع قبل الرجوع'; end if;
end $$;
drop trigger cash_case_duplicate_guard on clinic_finance.cash_cases;
update clinic_finance.cash_cases c set difference = (f.before->>'difference')::numeric, status = f.before->>'status',
       review_note = f.before->>'review_note', responsibility = f.before->>'responsibility', responsibility_note = f.before->>'responsibility_note',
       decision = f.before->>'decision', decision_note = f.before->>'decision_note',
       updated_by = nullif(f.before->>'updated_by', '')::uuid, updated_at = (f.before->>'updated_at')::timestamptz
  from clinic_finance.cash_case_fixes f where f.case_id = c.id and f.kind in ('amount', 'duplicate');
delete from clinic_finance.audit where action = 'cash_case_amount_fix';
drop function clinic_finance.cash_case_duplicate_guard();
drop table clinic_finance.cash_case_fixes;
alter table clinic_finance.cash_cases drop column original_difference, drop column carried_duplicate;
commit;
