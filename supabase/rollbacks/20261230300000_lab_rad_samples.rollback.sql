-- Rollback of 20261230300000_lab_rad_samples: the seven public functions and the schema «lab_rad» go; nothing else was changed.
-- Later parts of the module must be rolled back first. It refuses when a real order (is_test = false) was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_results(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.orders where not is_test) then raise exception 'توجد طلبات حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_branches(), public.lab_rad_home(uuid), public.lab_rad_samples(uuid), public.lab_rad_patients(uuid, text), public.lab_rad_log(uuid), public.lab_rad_sample_act(uuid, text, jsonb), public.lab_rad_setup(uuid, text, jsonb);
drop schema lab_rad cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
