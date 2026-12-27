-- rollback of 20261227190000_head_nurse_stores: six functions that only read. No data is touched.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin if to_regprocedure('public.nursing_stores(text, jsonb)') is null then raise exception 'مش متطبّق'; end if; end $$;
drop function public.nursing_stores(text, jsonb);
drop function clinic_reception.stores_services(timestamptz, timestamptz, uuid[]);
drop function clinic_reception.stores_ops(timestamptz, timestamptz, uuid[]);
drop function clinic_reception.stores_name(uuid);
drop function clinic_reception.stores_nurse(uuid);
drop function clinic_reception.stores_section(text);
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
