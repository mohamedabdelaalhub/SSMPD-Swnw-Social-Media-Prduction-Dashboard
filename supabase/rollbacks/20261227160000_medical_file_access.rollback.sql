-- Rollback of 20261227160000_medical_file_access.sql: the psychology policies and the patched functions go back exactly as they were found, the treating doctor's reading goes away. No patient row changes.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('public.medical_file_access_saved') is null then raise exception 'الملف 20261227160000 مش متطبق'; end if; end $$;
do $$ declare r record; begin
  for r in select tablename from pg_policies where schemaname = 'public' and policyname = 'treating doctor read' loop execute format('drop policy "treating doctor read" on public.%I', r.tablename); end loop;
  drop policy "psychology profiles read" on public.patient_psychology_profiles; drop policy "psychology profiles write" on public.patient_psychology_profiles;
  drop policy "psychology sessions read" on public.patient_psychology_sessions; drop policy "psychology sessions write" on public.patient_psychology_sessions;
  for r in select def from public.medical_file_access_saved order by kind, name loop execute r.def; end loop;
end $$;
drop function public.my_patient_files(text);
drop function public.patient_file_access(uuid);
drop function psychcare.psychology_view(uuid);
drop function psychcare.psychology_own();
drop function public.psychology_archive_ok();
drop function public.my_treated_patients(boolean);
drop function clinic_reception.psychology_department(text);
drop table public.medical_file_access_saved;
notify pgrst, 'reload schema';
commit;
