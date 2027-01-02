-- Rollback of 20270102110000_hospital_bill_base: the schema hospital_bill, its three public functions and its duties go. Roll back 20270102120000 first. Nothing else ever pointed to them.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('hospital_bill.bills') is not null then raise exception 'ارجع عن 20270102120000 الأول'; end if; end $$;
drop function public.hospital_bill_home(), public.hospital_bill_setup(uuid), public.hospital_bill_setup_act(uuid, text, jsonb);
drop schema hospital_bill cascade;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['hospital_bill']);
delete from hospital.duties where services = array['hospital_bill'];
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
