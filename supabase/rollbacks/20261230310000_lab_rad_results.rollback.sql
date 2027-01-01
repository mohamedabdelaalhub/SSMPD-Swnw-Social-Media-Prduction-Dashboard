-- Rollback of 20261230310000_lab_rad_results: three public functions, five tables and their functions go. It refuses when a real approved result exists.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_reports(uuid,text)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.results r join lab_rad.orders o on o.id = r.order_id where not o.is_test) then raise exception 'توجد نتائج حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb);
drop function lab_rad.results_view(uuid), lab_rad.result_json(lab_rad.results), lab_rad.range_json(lab_rad.ranges), lab_rad.device_gate(integer), lab_rad.judge(text, numeric, lab_rad.ranges), lab_rad.fit(integer, lab_rad.orders), lab_rad.days(numeric, text);
drop table lab_rad.critical_notices, lab_rad.result_values, lab_rad.results, lab_rad.ranges, lab_rad.analytes;
drop function lab_rad.frozen(), lab_rad.value_guard(), lab_rad.range_guard();
update lab_rad.orders set status = 'received' where status in ('entered', 'approved');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
