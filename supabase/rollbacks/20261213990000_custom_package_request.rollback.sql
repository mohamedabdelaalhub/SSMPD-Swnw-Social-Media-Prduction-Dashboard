-- Exact rollback of 20261213990000_custom_package_request. Refused while a custom package was SOLD (a package row uses a private
-- template) — those stay as normal sold packages and must be decided first. Unsold private templates and the requests are removed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.custom_package_requests') is null then raise exception 'الملف 20261213990000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.packages k join clinic_reception.package_templates t on t.id = k.template_id where t.custom_patient_id is not null) then
    raise exception 'فيه باكج مخصوص اتباع — مينفعش الرجوع قبل ما يتقرر'; end if;
end $$;
drop function public.clinic_reception_custom_package(uuid, text, jsonb);
drop trigger trg_custom_package_on_sale on clinic_reception.packages;
drop trigger trg_custom_package_after_sale on clinic_reception.packages;
drop function clinic_reception.custom_package_on_sale(), clinic_reception.custom_package_after_sale(), clinic_reception.custom_package_approver(), clinic_reception.custom_package_limits();
delete from clinic_reception.template_lines where template_id in (select id from clinic_reception.package_templates where custom_patient_id is not null);
update clinic_reception.custom_package_requests set template_id = null;
delete from clinic_reception.package_templates where custom_patient_id is not null;
alter table clinic_reception.package_templates drop column custom_request_id, drop column custom_patient_id;
drop table clinic_reception.custom_package_requests;
notify pgrst, 'reload schema';
commit;
