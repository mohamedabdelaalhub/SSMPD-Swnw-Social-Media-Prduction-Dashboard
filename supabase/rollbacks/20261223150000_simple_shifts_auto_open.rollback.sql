-- Rollback of 20261223150000_simple_shifts_auto_open.sql. Shifts it opened stay: they are ordinary shifts.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('clinic_reception.shift_guard_state_before_simple()') is null then raise exception 'الملف ده مش متطبّق'; end if; end $$;
drop function public.clinic_finance_shift_ensure(uuid);
drop function clinic_reception.shift_guard_state();
alter function clinic_reception.shift_guard_state_before_simple() rename to shift_guard_state;
notify pgrst, 'reload schema';
commit;
