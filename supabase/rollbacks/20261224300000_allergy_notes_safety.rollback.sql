-- Rollback of 20261224300000_allergy_notes_safety.sql. The previous public.doctor_day comes back as it was. A new table is dropped only when it is EMPTY: recorded allergies and
-- addenda are patient data and stay (no screen or role can reach them without the functions; applying the migration again finds them).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_notes(text,jsonb)') is not null then
    drop function if exists public.doctor_day(text, jsonb);
    alter function clinic_reception.doctor_day_before_notes(text, jsonb) set schema public;
    alter function public.doctor_day_before_notes(text, jsonb) rename to doctor_day;
    revoke all on function public.doctor_day(text, jsonb) from public, anon;
    grant execute on function public.doctor_day(text, jsonb) to authenticated;
  end if;
end $$;
drop function if exists clinic_reception.doctor_past_notes(uuid);
drop function if exists public.patient_allergy_record(uuid, text, text, boolean);
drop function if exists public.patient_allergy_state(uuid);
drop function if exists public.patient_allergy_can(uuid, text);
drop function if exists public.patient_allergy_core(uuid);
drop function if exists public.allergy_none(text);
drop function if exists public.allergy_key(text);
drop function if exists public.allergy_norm(text);
do $$ declare t text; n bigint; begin
  foreach t in array array['public.patient_allergy_records', 'clinic_reception.doctor_visit_note_addenda'] loop
    if to_regclass(t) is null then continue; end if;
    execute 'select count(*) from ' || t into n;
    if n = 0 then execute 'drop table ' || t; else raise notice '% kept: % rows', t, n; end if;
  end loop;
end $$;
notify pgrst, 'reload schema';
commit;
