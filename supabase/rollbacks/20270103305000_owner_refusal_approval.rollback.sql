-- rollback of 20270103305000_owner_refusal_approval. No data to restore.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ begin if to_regprocedure('clinic_finance.review_inbox_before_owner_refusal()') is null then raise exception 'غير مطبّق'; end if; end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_owner_refusal() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ declare d text := pg_get_functiondef('public.clinic_finance_case_settle(text,jsonb,uuid)'::regprocedure);
  b constant text := $b$'owner_refused', (select jsonb_build_object('at', w.at, 'note', w.note, 'me', clinic_finance.is_owner_account(me)) from clinic_finance.case_owner_refusal(x.id) w), $b$;
begin
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'الإضافة في clinic_finance_case_settle غير موجودة مرة واحدة (md5 %)', md5(d); end if;
  execute replace(d, b, '');
end $$;
drop trigger owner_refusal_guard on clinic_finance.cash_cases;
drop function clinic_finance.case_owner_refusal_guard();
drop function clinic_finance.case_owner_refusal(uuid);
drop function clinic_finance.is_owner_account(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
