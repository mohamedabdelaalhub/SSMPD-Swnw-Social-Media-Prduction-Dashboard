-- Rollback of 20261221330000_doctor_my_account.sql: removes the one function it added. Nothing else changed.
begin;
drop function if exists public.doctor_my_account(date, date, uuid);
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
