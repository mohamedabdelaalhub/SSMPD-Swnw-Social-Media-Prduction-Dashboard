-- Rollback of 20270103304000_owe_overview: six read-only functions go; nothing else was created.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regprocedure('public.clinic_finance_owe(text,jsonb)') is null then raise exception 'هذا الملف غير مطبّق'; end if; end $$;
drop function public.clinic_finance_owe(text, jsonb);
drop function clinic_finance.owe_entity(text);
drop function clinic_finance.owe_overview();
drop function clinic_finance.owe_desk_rows(uuid[]);
drop function clinic_finance.owe_claim_rows(uuid[]);
drop function clinic_finance.owe_branches();
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
