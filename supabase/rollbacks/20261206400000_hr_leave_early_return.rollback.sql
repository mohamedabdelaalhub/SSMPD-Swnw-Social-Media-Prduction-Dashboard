-- Rollback of 20261206400000_hr_leave_early_return.sql: the RPC and helpers are dropped; the return columns are dropped.
-- Leaves already cut stay cut (their to_date / units are the approved values; the originals are in clinic_people.audit
-- 'leave_return' before_data); refund adjustments already created stay (pay_adjustments, reviewed like any other).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_return(text,jsonb)') is null then raise exception 'رجع بدري مش متطبّق'; end if;
  if exists (select 1 from clinic_people.requests where return_status = 'pending') then
    raise exception 'فيه طلبات رجوع مستنية — اعتمدها أو ارفضها أو ألغيها الأول'; end if;
end $$;
drop function public.hr_leave_return(text, jsonb);
drop function clinic_people.leave_return_apply(uuid, uuid, text);
drop function clinic_people.leave_unpaid_days(date, date, numeric, date);
alter table clinic_people.requests
  drop column return_date, drop column return_units_back, drop column return_reason, drop column return_status, drop column return_by,
  drop column return_at, drop column return_reviewed_by, drop column return_review_note, drop column return_refund_id,
  drop column original_to_date, drop column original_units;
commit;
