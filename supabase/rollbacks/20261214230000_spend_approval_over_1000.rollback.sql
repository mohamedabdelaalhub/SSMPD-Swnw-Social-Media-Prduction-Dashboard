-- Exact rollback of 20261214230000_spend_approval_over_1000: the saved bodies of public.clinic_finance_shift_expense and
-- public.clinic_finance_drawer_float, the two renamed functions moved back to their public names (same ACL), and every new object dropped.
-- Refused while a shift spend still waits for its approval (the old generic review would post it to the wrong account): decide or cancel
-- it first. Spends already approved stay as they are (normal approved «مصروفات الوردية» rows with their posting).
-- Refused too if another migration wrapped public.clinic_finance_review_request / public.clinic_review_inbox after this one.
begin;
set local lock_timeout = '5s';

do $$
declare d text;
begin
  if to_regclass('clinic_finance.spend_approval_settings') is null then raise exception 'الملف 20261214230000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.requests where status = 'pending' and payload->>'source' = 'shift_allowance') then
    raise exception 'فيه طلبات اعتماد صرف لسه مستنية — اعتمدها أو ارفضها أو اتلغت الأول'; end if;
  if position('review_request_before_spend_approval' in pg_get_functiondef('public.clinic_finance_review_request(uuid,boolean,text)'::regprocedure)) = 0
     or position('review_inbox_before_spend_approval' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'دالة المراجعة أو صندوق المراجعة اتغلّفوا تاني بعد الملف ده — ارجع الأحدث الأول'; end if;
  select def into d from clinic_finance.spend_approval_saved_defs where sig = 'public.clinic_finance_shift_expense(text,jsonb)';
  if d is null then raise exception 'النسخة المحفوظة من clinic_finance_shift_expense مش موجودة'; end if;
  execute d;
  select def into d from clinic_finance.spend_approval_saved_defs where sig = 'public.clinic_finance_drawer_float(text,jsonb,uuid)';
  if d is null then raise exception 'النسخة المحفوظة من clinic_finance_drawer_float مش موجودة'; end if;
  execute d;
end $$;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_spend_approval() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;

drop function public.clinic_finance_review_request(uuid, boolean, text);
alter function clinic_finance.review_request_before_spend_approval(uuid, boolean, text) rename to clinic_finance_review_request;
alter function clinic_finance.clinic_finance_review_request(uuid, boolean, text) set schema public;

drop trigger zz_spend_approval_guard on clinic_finance.requests;
drop function clinic_finance.spend_approval_guard();
drop function public.clinic_finance_spend_approval(text, jsonb);
drop function clinic_finance.shift_expense_pending(uuid);
drop function clinic_finance.spend_approval_threshold();
drop table clinic_finance.spend_approval_settings;
drop table clinic_finance.spend_approval_saved_defs;
notify pgrst, 'reload schema';
commit;
