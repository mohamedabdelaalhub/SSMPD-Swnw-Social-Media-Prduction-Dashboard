-- Rollback of 20261223300000_reception_day_light: the five layers come back exactly as saved. If 20261223260000 was applied after it, roll that one back first.
begin;
set local lock_timeout = '3s';
drop function public.clinic_reception_day(uuid, date, date);
drop function public.clinic_reception_patients_money(uuid, jsonb);
do $do$ declare r record; begin
  if to_regclass('clinic_reception.day_light_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select * from clinic_reception.day_light_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
    execute r.def;
  end loop;
end $do$;
drop function clinic_reception.light_ids(text);
drop function clinic_reception.outbox_in_day(jsonb, date, date);
drop table clinic_reception.day_light_saved_defs;
commit;
