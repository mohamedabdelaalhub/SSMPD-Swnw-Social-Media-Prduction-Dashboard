-- rollback of 20261229840000_nursing_my_use: one function that only reads. No data is touched.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.nursing_my_use()') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.nursing_my_use();
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
