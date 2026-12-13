-- Exact rollback of 20261213970000_consult_window_doctor_extension. Refused while an extension of more than 3 days exists
-- (the original CHECK would not hold) — decide those first.
begin;
set local lock_timeout = '5s';
do $$
declare d text; c record;
begin
  if to_regclass('clinic_reception.consult_window_saved_defs') is null then raise exception 'الملف 20261213970000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.follow_up_extensions where days > 3) then raise exception 'فيه طلب مدّ أكتر من 3 أيام؛ مينفعش ترجع القيد القديم'; end if;
  select def into d from clinic_reception.consult_window_saved_defs where sig = 'public.clinic_reception_follow_up(uuid,text,jsonb)';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
  alter table clinic_reception.follow_up_extensions drop constraint follow_up_extensions_days_check;
  for c in select substr(sig, 12) n, def from clinic_reception.consult_window_saved_defs where sig like 'constraint:%' loop
    execute format('alter table clinic_reception.follow_up_extensions add constraint %I %s', c.n, c.def);
  end loop;
end $$;
alter table clinic_reception.follow_up_extensions drop column doctor_instruction;
drop function public.clinic_reception_previous_services(uuid, uuid);
drop table clinic_reception.consult_window_saved_defs;
notify pgrst, 'reload schema';
commit;
