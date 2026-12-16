-- Exact rollback of 20261214200000_open_visit_service_change: the command goes back to its previous body. Swaps already made stay
-- (they are ordinary order_cancel + order_add rows); doctor moves stay on their orders; audit / commands rows stay as history.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') is null then raise exception 'الملف مش متطبق'; end if;
  if position('-- open_visit_service_change wrapper' in pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'فيه ملف تاني لفّ الأمر بعد الملف ده — ارجعه الأول'; end if;
end $$;
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_open_visit_change(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_open_visit_change(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
