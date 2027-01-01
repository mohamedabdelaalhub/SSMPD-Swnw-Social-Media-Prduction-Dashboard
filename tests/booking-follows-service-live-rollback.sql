-- LIVE dry-run of 20261223330000_booking_follows_service (ends in ROLLBACK). Run when the reception is quiet: it moves two real bookings inside the
-- transaction and undoes it. Codes and counts only; no names, no phones, no messages leave.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table bf_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table bf_cmd on commit drop as select md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure;
create temp table bf_old on commit drop as
  select a.id, a.workspace_id ws, a.service_id old_id, o.code, o.price, v.id new_id, v.price price_now, a.package_id is not null pack, a.package_id, a.package_visit_no, a.patient_id, a.starts_at, a.provider_id, round(extract(epoch from a.ends_at - a.starts_at) / 60)::int mins
    from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' join clinic_reception.services o on o.id = a.service_id and not o.active and not coalesce(o.placeholder, false)
    left join clinic_reception.services v on v.workspace_id = a.workspace_id and v.code = o.code and v.active and not coalesce(v.placeholder, false)
   where a.status = 'booked' and a.starts_at >= clinic_reception.today()::timestamp at time zone 'Africa/Cairo';
-- migration body, verbatim: supabase/migrations/20261223330000_booking_follows_service.sql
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
insert into bf_out select 1, 'INFO coming bookings on an old version', true, count(*) || ' · same price ' || count(*) filter (where price = price_now and not pack) || ' · another price ' || count(*) filter (where price <> price_now) || ' · package ' || count(*) filter (where pack) || ' · service stopped ' || count(*) filter (where new_id is null) from bf_old;
insert into bf_out select 1, 'applying moved no booking', not exists (select 1 from bf_old x join clinic_reception.appointments a on a.id = x.id where a.service_id <> x.old_id), null;
-- 2. moving, as a real receptionist, to the same time: one of each kind (a refusal for another reason is shown as it is)
do $do$ declare u record; r record; res jsonb; msg text; now_id uuid; begin
  select a.id, a.user_id into u from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = (select id from clinic_reception.workspaces where mode = 'live')
   where a.active and a.user_id is not null and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id) order by a.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u.user_id::text, true), set_config('test.admin', u.id::text, true);
  for r in select distinct on (k) k, x.* from (select case when pack then 'package' when price = price_now then 'same price' else 'another price' end k, * from bf_old where new_id is not null and starts_at > now()) x order by k, starts_at limit 3 loop
    msg := null; res := null;
    begin
      res := public.clinic_reception_command(r.ws, 'reschedule', jsonb_strip_nulls(jsonb_build_object('id', r.id, 'patient_id', r.patient_id, 'provider_id', r.provider_id, 'service_id', r.old_id, 'package_id', r.package_id, 'package_visit_no', r.package_visit_no, 'starts_at', r.starts_at, 'minutes', r.mins, 'same_day_ok', true)), gen_random_uuid());
    exception when others then msg := sqlerrm; end;
    select service_id into now_id from clinic_reception.appointments where id = r.id;
    insert into bf_out values (2, 'moving a booking — ' || r.k, res is not null and now_id = case when r.k = 'same price' then r.new_id else r.old_id end, coalesce('REFUSED: ' || msg, r.code || ' price ' || r.price || ', now ' || r.price_now));
  end loop;
end $do$;
-- 3. all at once (what the owner's word would run)
do $do$ declare n int; want int; t0 timestamptz := clock_timestamp(); w uuid := (select id from clinic_reception.workspaces where mode = 'live'); ms numeric; begin
  select count(*) into want from bf_old x join clinic_reception.appointments a on a.id = x.id and a.service_id = x.old_id where x.price = x.price_now and not x.pack;
  n := clinic_reception.booking_follow_service(w); ms := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into bf_out values (3, 'all at once: every same-price booking follows', n = want, n || ' of ' || want || ' in ' || round(ms) || ' ms');
  insert into bf_out select 3, 'no booking changed price or service code', not exists (select 1 from bf_old x join clinic_reception.appointments a on a.id = x.id join clinic_reception.services s on s.id = a.service_id where s.price <> x.price or s.code <> x.code), null;
  -- 4. the cost added to a full rebuild of the price list: the question is asked once per new version
  t0 := clock_timestamp(); perform clinic_reception.booking_follow_needed(w, s.code) from clinic_reception.services s where s.workspace_id = w and s.active and not coalesce(s.placeholder, false);
  insert into bf_out values (4, 'the cost added to a full price-list rebuild is small', extract(epoch from clock_timestamp() - t0) < 0.4, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms for all services');
end $do$;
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
-- the rights are compared as a set: the server stores the same grants in another order after they are given back
insert into bf_out select 5, 'the rollback puts the command back: the same text', c.d = md5(pg_get_functiondef(p.oid)), 'before ' || c.d || ', after ' || md5(pg_get_functiondef(p.oid)) from bf_cmd c, pg_proc p where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure;
insert into bf_out select 5, 'the rollback puts the command back: the same rights', c.a is not distinct from n.a, 'before ' || coalesce(c.a, 'null') || ' · after ' || coalesce(n.a, 'null') from bf_cmd c, (select string_agg(x::text, ' ' order by x::text) a from pg_proc p, unnest(p.proacl) x where p.oid = 'public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) n;
select * from bf_out order by n, chk;
rollback;
