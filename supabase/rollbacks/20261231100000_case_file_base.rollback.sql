-- Rollback of 20261231100000_case_file_base: the schema case_file, its three public functions and its two duties go. Roll back 20261231110000 first. Nothing else ever pointed to them.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('case_file.accounts') is not null then raise exception 'ارجع عن 20261231110000 الأول'; end if; end $$;
drop function public.case_file_home(), public.case_file_setup(uuid), public.case_file_setup_act(uuid, text, jsonb);
drop schema case_file cascade;
delete from hospital.assignments where duty in ('patient_accounts', 'hospital_cash');
delete from hospital.duties where code in ('patient_accounts', 'hospital_cash');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
