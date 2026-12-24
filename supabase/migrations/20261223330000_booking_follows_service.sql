-- A booking follows its service (Main 10, 2026-12-23; read on the live server: 58 coming bookings sit on a switched-off version of their service).
-- Cause: a change in pricing (materials, minutes, price…) writes a NEW version of the service and switches the old one off; bookings made before stay on
-- the old version. Moving such a booking was refused («الخدمة غير متاحة»), also for the automatic Masa moves, and its waiting extra services were not
-- added at arrival.
-- Now, by code (same code = same service, owner 2026-12-05):
--   1. same price → the booking moves to the new version, when the version is written, and again at arrival / moving for the ones already waiting;
--   2. another price → the booking KEEPS the version it was booked on, so the price agreed at booking stays (docs/RECEPTION-SERVICES.md: the version is
--      kept «بالسعر … وقت الحجز», «لا يعاد تسعير خدمة/عقد مريض سابق»). Moving it works now and does not change its price;
--   3. a booking from a package keeps the version the package was sold with; moving it works too.
-- A service that is really stopped (no active version of the code) is refused as before. No price is written anywhere. Bookings already waiting are not
-- touched by this file; they follow when they are moved or arrive, or all at once with clinic_reception.booking_follow_service(workspace) (owner's word).
-- Following never stops a price update: a booking that is being edited at that moment, or refuses, is skipped and follows later.
-- Rollback: supabase/rollbacks/20261223330000_booking_follows_service.rollback.sql — live dry-run: tests/booking-follows-service-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('clinic_reception.booking_follow_service(uuid,text,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('public.my_admin_id()') is null
     or to_regclass('clinic_reception.appointment_extra_lines') is null then raise exception 'دوال الاستقبال ناقصة'; end if;
end $$;
-- >>> body >>>
create index appointments_booked_service_idx on clinic_reception.appointments(service_id) where status = 'booked';
create index appointment_extra_waiting_service_idx on clinic_reception.appointment_extra_lines(service_id) where added_order_id is null;

-- move bookings (all coming ones of a workspace / of one code, or one booking) to the active version of the same code, only when the price is the same
create function clinic_reception.booking_follow_service(p_workspace uuid, p_code text default null, p_appointment uuid default null) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; n int := 0;
begin
  for r in select a.id, v.id new_id from clinic_reception.services o
             join clinic_reception.appointments a on a.service_id = o.id and a.status = 'booked' and a.workspace_id = p_workspace
             join clinic_reception.services v on v.workspace_id = p_workspace and v.code = o.code and v.active and not coalesce(v.placeholder, false)
            where o.workspace_id = p_workspace and not o.active and not coalesce(o.placeholder, false) and (p_code is null or o.code = p_code)
              and case when p_appointment is null then a.starts_at >= clinic_reception.today()::timestamp at time zone 'Africa/Cairo' else a.id = p_appointment end
              and v.price is not distinct from o.price and to_jsonb(a)->>'package_id' is null
            for update of a skip locked loop
    begin
      update clinic_reception.appointments set service_id = r.new_id where id = r.id;
      n := n + 1;
    exception when others then null;   -- a guard on this one booking: it stays as it is
    end;
  end loop;
  -- the extra services waiting for the arrival, same rule
  update clinic_reception.appointment_extra_lines x set service_id = v.id
    from clinic_reception.services o, clinic_reception.services v, clinic_reception.appointments a
   where x.added_order_id is null and o.id = x.service_id and o.workspace_id = p_workspace and not o.active and not coalesce(o.placeholder, false) and (p_code is null or o.code = p_code)
     and v.workspace_id = p_workspace and v.code = o.code and v.active and not coalesce(v.placeholder, false) and v.price is not distinct from o.price
     and a.id = x.appointment_id and a.status = 'booked'
     and case when p_appointment is null then a.starts_at >= clinic_reception.today()::timestamp at time zone 'Africa/Cairo' else a.id = p_appointment end;
  return n;
end $$;
revoke all on function clinic_reception.booking_follow_service(uuid, text, uuid) from public, anon, authenticated;

-- is anything waiting on an older version of this code? Asked once per new version (a price-list change writes one for every service), so it is only two index looks
create function clinic_reception.booking_follow_needed(p_workspace uuid, p_code text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.services o where o.workspace_id = p_workspace and o.code = p_code and not o.active
                   and (exists (select 1 from clinic_reception.appointments a where a.service_id = o.id and a.status = 'booked')
                        or exists (select 1 from clinic_reception.appointment_extra_lines x where x.service_id = o.id and x.added_order_id is null)))
$$;
revoke all on function clinic_reception.booking_follow_needed(uuid, text) from public, anon, authenticated;

-- 1. the moment a new version is written
create function clinic_reception.service_version_followed() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if clinic_reception.booking_follow_needed(new.workspace_id, new.code) then perform clinic_reception.booking_follow_service(new.workspace_id, new.code); end if;
  return null;
exception when others then return null;   -- a price update is never stopped by a booking
end $$;
revoke all on function clinic_reception.service_version_followed() from public, anon, authenticated;
-- last of the triggers (they run by name): after 20261223280000 has copied the old version's settings to the new one
create trigger zz_service_version_followed after insert on clinic_reception.services for each row
  when (new.active and new.version > 1 and not coalesce(new.placeholder, false)) execute function clinic_reception.service_version_followed();

-- 2. moving and arrival of the ones that are still on an old version
alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_service_follow;
alter function public.command_before_service_follow(uuid, text, jsonb, uuid) set schema clinic_reception;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; old_s record; cur record; asked uuid; b jsonb := p_payload; keep boolean := false; out jsonb;
begin
  if p_action not in ('reschedule', 'arrive') or p_action is null or jsonb_typeof(p_payload) is distinct from 'object' or nullif(p_payload->>'id', '') is null then
    return clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token);
  end if;
  perform clinic_reception.access(p_workspace, 'view');   -- nothing is read or written for someone outside; the action's own right is checked inside
  select a.id, a.service_id, a.status into ap from clinic_reception.appointments a where a.workspace_id = p_workspace and a.id = (p_payload->>'id')::uuid;
  if ap.status = 'booked' and (exists (select 1 from clinic_reception.services o where o.id = ap.service_id and not o.active and not coalesce(o.placeholder, false))
      or exists (select 1 from clinic_reception.appointment_extra_lines x join clinic_reception.services o on o.id = x.service_id and not o.active where x.appointment_id = ap.id and x.added_order_id is null)) then
    perform 1 from clinic_reception.workspaces where id = p_workspace for update;   -- the same lock, in the same order, as every command
    perform clinic_reception.booking_follow_service(p_workspace, null, ap.id);
  end if;
  if p_action = 'reschedule' then
    asked := nullif(p_payload->>'service_id', '')::uuid;
    -- an old version asked for by its id → the active one of the same code
    if asked is not null then
      select v.id into cur from clinic_reception.services o join clinic_reception.services v on v.workspace_id = o.workspace_id and v.code = o.code and v.active and not coalesce(v.placeholder, false)
       where o.id = asked and o.workspace_id = p_workspace and not o.active and not coalesce(o.placeholder, false);
      if found then asked := cur.id; b := b || jsonb_build_object('service_id', asked); end if;
    end if;
    -- still on an old version (another price, or a package): move it as the active version, then put its own version back — unless another service was chosen
    select o.id, o.code, o.price into old_s from clinic_reception.appointments a join clinic_reception.services o on o.id = a.service_id and not o.active and not coalesce(o.placeholder, false)
     where a.id = ap.id and a.status = 'booked';
    if found then
      select v.id, v.price into cur from clinic_reception.services v where v.workspace_id = p_workspace and v.code = old_s.code and v.active and not coalesce(v.placeholder, false);
      if found and (asked is null or asked = cur.id) then
        keep := true; b := b || jsonb_build_object('service_id', cur.id);
      end if;
    end if;
  end if;
  out := clinic_reception.command_before_service_follow(p_workspace, p_action, b, p_token);
  if keep then
    update clinic_reception.appointments set service_id = old_s.id where id = ap.id and status = 'booked' and service_id = cur.id;
    if found then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, public.my_admin_id(), 'booking_price_kept', ap.id, jsonb_build_object('code', old_s.code, 'price', old_s.price, 'price_now', cur.price));
    end if;
  end if;
  return out;
end $$;
do $$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_service_follow(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type, case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_service_follow(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
-- <<< body <<<
commit;
