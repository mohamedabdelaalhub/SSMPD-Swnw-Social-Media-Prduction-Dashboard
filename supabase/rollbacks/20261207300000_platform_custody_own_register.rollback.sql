-- Rollback of 20261207300000_platform_custody_own_register.
-- Restores public.clinic_finance_platform_custody exactly as before (the saved function is renamed back), drops the guards and the
-- marker table. A custody register the system already created stays as a normal collection register with its own account (it may hold
-- money / history); clinic_finance.platform_custody keeps pointing to it.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.platform_custody_before_own_register(text,jsonb,uuid)') is null then raise exception '20261207300000 مش متطبّق'; end if;
end $$;

drop function public.clinic_finance_platform_custody(text, jsonb, uuid);
alter function clinic_finance.platform_custody_before_own_register(text, jsonb, uuid) set schema public;
alter function public.platform_custody_before_own_register(text, jsonb, uuid) rename to clinic_finance_platform_custody;
revoke all on function public.clinic_finance_platform_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_platform_custody(text, jsonb, uuid) to authenticated;

drop function clinic_finance.platform_custody_ensure_register(uuid);
drop trigger zz_platform_custody_register_lock on clinic_finance.registers;
drop function clinic_finance.platform_custody_register_lock();
drop trigger platform_custody_register_guard on clinic_finance.platform_custody;
drop function clinic_finance.platform_custody_register_guard();
drop table clinic_finance.platform_custody_registers;

commit;
