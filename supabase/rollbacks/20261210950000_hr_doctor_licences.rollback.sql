-- Rollback of 20261210950000_hr_doctor_licences.sql: the bell chain goes back to the layer below; the RPCs, helpers, storage policies
-- and both tables are dropped. Refused when a licence is already recorded (the rows would be lost) — export / confirm first.
-- The «hr-licences» Storage bucket is KEPT (live Supabase refuses DELETE on storage.buckets — storage.protect_delete()). It is private,
-- has no policy left after this rollback (nobody can read or write it from the browser) and the migration reuses it if applied again.
begin;

do $$ begin
  if to_regclass('clinic_people.licences') is not null and exists (select 1 from clinic_people.licences) then
    raise exception 'فيه تراخيص متسجلة — الرجوع هيمسحها. صدّرها الأول وبعدين امسحها يدوي لو المالك وافق'; end if;
end $$;

do $$ declare inner_def text; top_def text; begin
  if to_regprocedure('clinic_finance.home_inbox_before_hr_licences()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%licence_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_hr_licences() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%licence_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_hr_licences() set schema public;
      alter function public.home_inbox_before_hr_licences() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;

drop function if exists public.hr_licence_notice(uuid);
drop function if exists clinic_people.licence_inbox_merge(jsonb);
drop function if exists clinic_people.licence_notices_feed();
drop function if exists public.hr_licences(text, jsonb);
drop function if exists clinic_people.licence_fields(jsonb, uuid, text);
drop function if exists clinic_people.licence_person(uuid, boolean);
drop policy if exists hr_licences_insert on storage.objects;
drop policy if exists hr_licences_select on storage.objects;
drop function if exists public.hr_licence_file_allowed(text, boolean);
drop function if exists clinic_people.licence_json(clinic_people.licences);
drop table if exists clinic_people.licence_log;
drop table if exists clinic_people.licences;
drop function if exists clinic_people.licence_state(boolean, date);
drop function if exists clinic_people.licence_today();
drop function if exists clinic_people.licence_sees(uuid);
drop function if exists clinic_people.licence_all();
drop function if exists clinic_people.licence_editor();

commit;
