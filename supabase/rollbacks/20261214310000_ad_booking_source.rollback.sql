-- Rollback of 20261214310000_ad_booking_source.sql: the previous clinic_reception_command comes back. Bookings already made with source 'ad'
-- stay as they are (a plain source value); the ad_code_bookings table is KEPT (history) — drop it by hand only if the owner asks.
begin;
do $$ declare x record; begin
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function clinic_reception.command_before_ad_source(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
end $$;
drop function if exists public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_ad_source(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_ad_source(uuid, text, jsonb, uuid) rename to clinic_reception_command;
drop function if exists public.ads_code_bookings(date, date);
drop function if exists clinic_reception.ad_code_record(uuid, uuid, text, boolean);
drop function if exists clinic_reception.ad_code_match(text);
drop function if exists clinic_reception.ad_code_norm(text);
commit;
