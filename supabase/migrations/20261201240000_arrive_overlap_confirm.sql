-- «سجّل برضه» on arrival when the chosen service is longer than the reserved time (reception report 2026-12-01, via the hub).
-- A «الخدمة تتحدد عند الحضور» booking (e.g. from ماسا without a service): at «وصل» reception picks the real service; if it is longer
-- than the reserved time and the doctor's next slot is taken, 20261122060000 refused the arrival with
-- «الخدمة دي أطول من الوقت المحجوز وميعاد الدكتور اللي بعده مشغول …» and there was no way forward although the patient is there.
-- Now:
-- * Without confirmation the same refusal still comes first, but with HINT 'arrive_overlap' and the overlapping bookings in DETAIL,
--   so the screen can show a warning with «سجّل برضه» and «عدّل الميعاد».
-- * With payload confirm_overlap = true the arrival goes through: the booking takes the service (service_later = false) and KEEPS
--   its reserved time — stretching it would hit the gap / fallback-hold / overbook guards on the doctor's next bookings, while the
--   patient is already in the building. The doctor handles the overlap; the decision is written to clinic_reception.audit
--   (action 'arrive_overlap', who, service, minutes, reserved end, the end the service needs, the overlapped bookings). Everything else in the arrival is unchanged
--   (same inner chain, same rights checks — an unauthorised caller still fails and the whole transaction rolls back).
-- * Only «الخدمة تتحدد عند الحضور» bookings still 'booked' are affected; every other action and arrival passes straight through.
-- Rename-wrap: the previous function is kept as clinic_reception.command_before_arrive_overlap. Nothing removed.
-- Rollback: supabase/rollbacks/20261201240000_arrive_overlap_confirm.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.command_before_service_later(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'clinic_reception_command / service_later / my_admin_id غير موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_arrive_overlap;
alter function public.command_before_arrive_overlap(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; s clinic_reception.services%rowtype; pr clinic_reception.providers%rowtype;
  e timestamptz; hits jsonb; ok boolean; out jsonb;
begin
  if p_action <> 'arrive' or jsonb_typeof(p_payload) is distinct from 'object' or nullif(p_payload->>'service_id', '') is null then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  ok := coalesce((p_payload->>'confirm_overlap')::boolean, false);
  select * into ap from clinic_reception.appointments a
   where a.workspace_id = p_workspace and a.id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or ap.status <> 'booked' or not coalesce(ap.service_later, false) then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  select * into s from clinic_reception.services
   where workspace_id = p_workspace and id = nullif(p_payload->>'service_id', '')::uuid and active and not placeholder;
  if not found then  -- the inner layer gives the right message
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  if not (clinic_reception.provider_serves(ap.provider_id, s.department)
          or clinic_reception.has_provider_service_scope(ap.provider_id, s.code, (now() at time zone 'Africa/Cairo')::date)) then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);  -- inner refuses with its message
  end if;
  select * into pr from clinic_reception.providers where id = ap.provider_id;
  e := ap.starts_at + make_interval(mins => s.minutes);
  perform pg_advisory_xact_lock(hashtextextended('rx-slot:' || ap.provider_id::text, 0));
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'starts_at', x.starts_at, 'ends_at', x.ends_at) order by x.starts_at), '[]'::jsonb)
    into hits
    from clinic_reception.appointments x
   where x.workspace_id = p_workspace and x.provider_id = ap.provider_id and x.id <> ap.id
     and x.status not in ('cancelled', 'no_show') and x.starts_at < e and x.ends_at > ap.starts_at;
  if jsonb_array_length(hits) < greatest(coalesce(pr.capacity, 1), 1) then
    -- fits: the normal path (20261122060000) does the rest
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  if not ok then
    raise exception 'الخدمة دي أطول من الوقت المحجوز وميعاد الدكتور اللي بعده مشغول — اختار خدمة تانية أو عدّل الميعاد'
      using hint = 'arrive_overlap',
            detail = jsonb_build_object('minutes', s.minutes, 'reserved_until', ap.ends_at, 'needs_until', e, 'overlaps', hits)::text;
  end if;
  -- confirmed: the patient is here — take the service, keep the reserved time (no time guard fires); the doctor handles the overlap
  update clinic_reception.appointments set service_id = s.id, service_later = false where id = ap.id;
  out := clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap' - 'service_id', p_token);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, public.my_admin_id(), 'arrive_overlap', ap.id,
          jsonb_build_object('service_id', s.id, 'service', s.name, 'minutes', s.minutes, 'reserved_until', ap.ends_at, 'needs_until', e, 'overlaps', hits));
  return out;
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;

commit;
