-- Rollback for 20261202110000_nurse_performer.sql: restores the previous command and the targets on executed_by.
-- performed_by values are dropped with the column (executed_by was never changed).
begin;
drop function if exists public.clinic_reception_set_performer(uuid, uuid, uuid, text);
drop function if exists public.clinic_reception_performers(uuid);
drop function if exists public.clinic_reception_set_service_nursing(uuid, uuid, boolean);
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_performer(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_performer(uuid, text, jsonb, uuid) rename to clinic_reception_command;
do $$ declare r record; begin
  -- the restored function keeps its own ACL; re-grant authenticated as the wrapper had it
  execute 'grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated';
end $$;
do $t$ begin
  if to_regprocedure('public.staff_day_counts(date,date)') is null then return; end if;
  execute replace(replace(pg_get_functiondef('public.staff_day_counts(date,date)'::regprocedure), 'coalesce(o.performed_by, o.executed_by)', 'o.executed_by'), 'CREATE OR REPLACE', 'CREATE OR REPLACE');
  execute replace(pg_get_functiondef('public.staff_metric_actual(text,date,date,uuid)'::regprocedure), 'coalesce(o.performed_by, o.executed_by)', 'o.executed_by');
end $t$;
drop function if exists clinic_reception.performer_ok(uuid);
drop function if exists clinic_reception.order_is_nursing(uuid);
alter table clinic_reception.orders drop column performed_by, drop column performed_set_by, drop column performed_set_at;
drop trigger if exists services_nursing_default on clinic_reception.services;
drop function if exists clinic_reception.service_nursing_default();
alter table clinic_reception.services drop column nursing;
commit;
