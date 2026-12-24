-- Rollback of 20261224410000_owe_overview: five read-only functions go; nothing else was created.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regprocedure('public.clinic_finance_owe(text,jsonb)') is null then raise exception 'الملف مش مطبق'; end if; end $$;
drop function public.clinic_finance_owe(text, jsonb);
drop function clinic_finance.owe_entity(text);
drop function clinic_finance.owe_overview();
drop function clinic_finance.owe_desk_rows();
drop function clinic_finance.owe_claim_rows();
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
