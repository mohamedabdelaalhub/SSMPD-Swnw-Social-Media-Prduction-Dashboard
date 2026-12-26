-- Rollback of 20261224350000_patient_pays_now: every function is the kept body again. Stops if one of them was changed by a later file.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.visit_pays_now(uuid)') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if (select prosrc from pg_proc where oid = to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)')) not like '%pays_now wrapper%' then
    raise exception 'فيه ملف أحدث فوق ده — ارجع عنه الأول'; end if;
end $$;
-- >>> rollback >>>
do $$ declare x record; begin
  for x in select * from clinic_reception.pays_now_saved_defs loop
    if x.new_md5 is distinct from (select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname || '.' || p.proname = x.name) then raise exception 'الدالة % اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', x.name; end if;
  end loop;
  for x in select * from clinic_reception.pays_now_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_pays_now(uuid, text, jsonb) rename to clinic_reception_arrival;
alter function clinic_reception.clinic_reception_arrival(uuid, text, jsonb) set schema public;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
drop function clinic_reception.visit_pays_now(uuid);
drop function clinic_reception.custom_package_total(numeric, int, numeric);
drop table clinic_reception.pays_now_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
