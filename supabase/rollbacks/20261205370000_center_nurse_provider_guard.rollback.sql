-- Rollback for 20261205370000_center_nurse_provider_guard.sql: a nurse provider can again be used in the centre.
begin;
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_center_nurse(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_center_nurse(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function clinic_reception.center_nurse_block(uuid, uuid, uuid);
drop function clinic_reception.provider_is_nurse(uuid);
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) <> 'f6904f4fc78076b6d7a2de380d325b64' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
commit;
