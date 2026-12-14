-- Exact rollback of 20261214230000_spend_approval_over_1000: the saved bodies of public.clinic_finance_shift_expense,
-- public.clinic_finance_drawer_float, public.clinic_reception_pharmacy_buy and public.clinic_reception_pharmacy_review, the two renamed
-- functions moved back to their public names (same ACL), and every new object dropped.
-- Refused while a spend still waits for its approval (a shift / float spend request, or a drawer pharmacy purchase whose money is not posted):
-- the old bodies cannot decide them — decide or cancel them first. Spends already decided stay as they are, with their postings.
-- Refused too if another migration wrapped public.clinic_finance_review_request / public.clinic_review_inbox after this one.
begin;
set local lock_timeout = '5s';

do $$
declare d text; sg text;
begin
  if to_regclass('clinic_finance.spend_approval_settings') is null then raise exception 'الملف 20261214230000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.requests where status = 'pending' and payload->>'source' in ('shift_allowance', 'float_spend'))
     or exists (select 1 from clinic_reception.pharmacy_purchases where paid_from = 'drawer' and entry_id is null) then
    raise exception 'فيه طلبات اعتماد صرف لسه مستنية — اعتمدها أو ارفضها أو اتلغت الأول'; end if;
  if position('review_request_before_spend_approval' in pg_get_functiondef('public.clinic_finance_review_request(uuid,boolean,text)'::regprocedure)) = 0
     or position('review_inbox_before_spend_approval' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'دالة المراجعة أو صندوق المراجعة اتغلّفوا تاني بعد الملف ده — ارجع الأحدث الأول'; end if;
  foreach sg in array array['public.clinic_finance_shift_expense(text,jsonb)', 'public.clinic_finance_drawer_float(text,jsonb,uuid)',
                            'public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', 'public.clinic_reception_pharmacy_review(uuid,text,jsonb)'] loop
    select def into d from clinic_finance.spend_approval_saved_defs where sig = sg;
    if d is null then raise exception 'النسخة المحفوظة من % مش موجودة', sg; end if;
    execute d;
  end loop;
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
drop function clinic_finance.spend_open_limits(uuid);
drop function clinic_finance.spend_threshold_for(uuid);
drop function clinic_finance.spend_approval_threshold();
drop table clinic_finance.spend_approval_settings;
drop table clinic_finance.spend_approval_saved_defs;
notify pgrst, 'reload schema';
commit;
