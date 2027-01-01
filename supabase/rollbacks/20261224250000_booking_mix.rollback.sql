-- Exact rollback of 20261224250000_booking_mix: the six bodies go back as they were saved, the setting and the review list go. Bookings are not touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$
declare z record;
begin
  if to_regclass('clinic_reception.booking_mix_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if (select count(*) from clinic_reception.booking_mix_saved_defs) <> 6 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.booking_mix_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function public.clinic_reception_booking_mix(uuid, text, jsonb);
drop function clinic_reception.booking_mix_source_door(uuid, text, text, boolean);
drop function clinic_reception.booking_mix_source(uuid, text);
drop function clinic_reception.booking_mix_after(text, jsonb, jsonb);
drop function clinic_reception.booking_mix_by_staff(text);
drop function clinic_reception.booking_mix_before(uuid, text, jsonb);
drop function clinic_reception.booking_mix_import(uuid, text);
drop function clinic_reception.booking_mix_record(uuid, jsonb, text, text, boolean);
drop function clinic_reception.booking_mix_mode();
drop function clinic_reception.booking_mix_state(uuid);
drop function clinic_reception.booking_letter_quantity_verdict(jsonb);
drop function clinic_reception.booking_mix_verdict(text, text, text, text);
drop table clinic_reception.booking_mix_saved_defs;
drop table clinic_reception.booking_mix_reviews;
drop table clinic_reception.booking_mix_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
