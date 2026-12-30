-- Rollback of 20261230320000_lab_rad_radiology: two public functions, six tables and their functions go; the patient's files and the echo reports stay. It refuses when a real exam exists.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.lab_rad_quality(uuid)') is not null then raise exception 'ارجع في الأجزاء الأحدث أولًا'; end if;
  if exists (select 1 from lab_rad.exams x join lab_rad.orders o on o.id = x.order_id where not o.is_test) then raise exception 'توجد فحوصات أشعة حقيقية: احفظها أولًا'; end if;
end $$;
drop function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb);
drop function lab_rad.exams_view(uuid, text), lab_rad.exam_report_json(lab_rad.exam_reports), lab_rad.files_json(uuid), lab_rad.tie_file(uuid, uuid, uuid, uuid, text), lab_rad.clean_body(uuid, text, jsonb, boolean);
drop table lab_rad.exam_reports, lab_rad.field_units, lab_rad.templates, lab_rad.order_files, lab_rad.repeats, lab_rad.exams;
drop function lab_rad.end_only(), lab_rad.exam_report_guard();
update lab_rad.orders set status = 'waiting' where status in ('started', 'ended', 'reported');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
