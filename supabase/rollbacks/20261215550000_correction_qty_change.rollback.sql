-- Rollback of 20261215550000_correction_qty_change: restores the previous public.clinic_finance_corrections exactly and drops
-- clinic_reception.qty_effective + qty_remaining. The requests already filed through it are ordinary credit_note / late_add requests and stay valid
-- (their payload.qty_change marker is just ignored), so the rollback is allowed after use. Refused if the wrapper was re-wrapped.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.corrections_before_qty_change(text,jsonb,uuid)') is null
     or position('correction_qty_change wrapper' in pg_get_functiondef('public.clinic_finance_corrections(text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'الرجوع ممنوع: clinic_finance_corrections اتلفّت تاني بعد الملف ده'; end if;
end $$;
drop function public.clinic_finance_corrections(text, jsonb, uuid);
alter function clinic_reception.corrections_before_qty_change(text, jsonb, uuid) set schema public;
alter function public.corrections_before_qty_change(text, jsonb, uuid) rename to clinic_finance_corrections;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;
drop function clinic_reception.qty_effective(uuid);
drop function clinic_reception.qty_remaining(uuid);
commit;
