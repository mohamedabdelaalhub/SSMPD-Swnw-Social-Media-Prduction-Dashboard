-- Rollback of 20261223330000_booking_follows_service. The command goes back as it was at apply time (the wrapped function itself is renamed back; no text of it
-- is kept here, so whatever was live then, #1735 included, is what returns), same rights. Bookings that already moved to the new version of
-- their service (same code, same price) stay there: that version is the active one.
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('clinic_reception.command_before_service_follow(uuid,text,jsonb,uuid)') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if position('command_before_service_follow' in pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث لفّ clinic_reception_command — ارجع فيه الأول'; end if;
end $$;
-- >>> rollback >>>
create temp table bf_acl on commit drop as select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
  where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner;
drop trigger zz_service_version_followed on clinic_reception.services;
drop function clinic_reception.service_version_followed();
drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_service_follow(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_service_follow(uuid, text, jsonb, uuid) rename to clinic_reception_command;
do $$ declare r record; begin
  for r in select * from bf_acl loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type, case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
end $$;
drop function clinic_reception.booking_follow_service(uuid, text, uuid);
drop function clinic_reception.booking_follow_needed(uuid, text);
drop index clinic_reception.appointments_booked_service_idx;
drop index clinic_reception.appointment_extra_waiting_service_idx;
-- <<< rollback <<<
commit;
