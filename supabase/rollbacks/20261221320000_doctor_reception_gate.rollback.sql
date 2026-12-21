-- Rollback of 20261221320000_doctor_reception_gate.sql: restores the three gates and doctor_day from the saved bodies and
-- unwraps clinic_reception_nursing. Nothing else changes.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if not exists (select 1 from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%') then
    raise exception 'saved gate bodies not found — nothing to roll back'; end if;
  for r in select sig, def from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%' loop
    execute r.def;
  end loop;
  delete from clinic_reception.doctor_day_saved_defs where sig like 'gate-prior:%';
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;
drop function public.clinic_reception_nursing(uuid, text, jsonb);
alter function public.nursing_before_doctor_scope(uuid, text, jsonb) rename to clinic_reception_nursing;
revoke all on function public.clinic_reception_nursing(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_nursing(uuid, text, jsonb) to authenticated;
commit;
