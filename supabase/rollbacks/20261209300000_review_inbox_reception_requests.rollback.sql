-- Rollback of 20261209300000_review_inbox_reception_requests.sql: public.clinic_review_inbox goes back to the layer below; the six-kind
-- reader is dropped. The request tables and their review RPCs were never touched. The UI cards for the six kinds simply stop appearing
-- (assets/js/today/today-review-inbox.js keeps its handlers harmlessly).
begin;

do $$ begin
  if to_regprocedure('clinic_reception.review_inbox_before_reception_requests()') is null then return; end if;
  if pg_get_functiondef('public.clinic_review_inbox()'::regprocedure) not like '%review_inbox_before_reception_requests%' then
    raise exception 'clinic_review_inbox اتغلّفت تاني بعد الملف ده — راجع السلسلة يدوي'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_reception.review_inbox_before_reception_requests() set schema public;
  alter function public.review_inbox_before_reception_requests() rename to clinic_review_inbox;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
end $$;
drop function if exists clinic_reception.review_inbox_reception_requests();

commit;
