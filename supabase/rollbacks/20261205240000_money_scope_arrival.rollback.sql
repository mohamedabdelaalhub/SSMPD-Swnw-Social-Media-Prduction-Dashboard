-- Rollback of 20261205240000_money_scope_arrival: drops the wrapper and puts the saved body back as public.clinic_reception_arrival.
begin;
do $$ begin
  if to_regprocedure('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_money_scope(uuid, text, jsonb) set schema public;
alter function public.arrival_before_money_scope(uuid, text, jsonb) rename to clinic_reception_arrival;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
commit;
