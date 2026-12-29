-- Rollback of 20261230315000_lab_rad_reports: two public functions and one table go. It refuses when a real report was handed over.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_exams(uuid,text)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.deliveries d join lab_rad.orders o on o.id = d.order_id where not o.is_test) then raise exception 'توجد تقارير حقيقية سُلّمت: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb);
drop function lab_rad.reports_view(uuid, text), lab_rad.deliver(uuid, uuid, jsonb, integer), lab_rad.deliveries_json(uuid);
drop table lab_rad.deliveries;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
