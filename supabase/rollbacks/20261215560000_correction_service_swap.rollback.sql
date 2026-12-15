-- Rollback of 20261215560000_correction_service_swap: restores the previous public.clinic_finance_corrections and the error_reports
-- correction_kind check exactly. Refused once a report carries correction_kind 'service_swap' (the restored check would reject it) or if
-- the wrapper was re-wrapped. The swap requests themselves are ordinary #1441 requests and keep working.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.corrections_before_swap(text,jsonb,uuid)') is null
     or position('correction_service_swap wrapper' in pg_get_functiondef('public.clinic_finance_corrections(text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'الرجوع ممنوع: clinic_finance_corrections اتلفّت تاني بعد الملف ده'; end if;
  if exists (select 1 from clinic_reception.error_reports where correction_kind = 'service_swap') then
    raise exception 'الرجوع ممنوع: فيه بلاغات اتصلحت بـ«تبديل الخدمة»'; end if;
end $$;
drop function public.clinic_finance_corrections(text, jsonb, uuid);
alter function clinic_reception.corrections_before_swap(text, jsonb, uuid) set schema public;
alter function public.corrections_before_swap(text, jsonb, uuid) rename to clinic_finance_corrections;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;
do $$ declare r record; c text; begin
  for r in select * from clinic_reception.correction_swap_saved_defs where sig like 'constraint:%' loop
    c := substr(r.sig, 12);
    execute format('alter table clinic_reception.error_reports drop constraint %I', c);
    execute format('alter table clinic_reception.error_reports add constraint %I ', c) || r.def;
  end loop;
end $$;
drop table clinic_reception.correction_swap_saved_defs;
commit;
