-- rollback of 20261228150000_store_overview_all: one function that only reads. No data is touched. The screen falls back to one store by itself.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.inventory_stores_overview()') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.inventory_stores_overview();
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
