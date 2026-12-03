-- Live rollback check for 20261202260000_booking_nurse_performer_default.sql («إنهاء الزيارة» on a nursing booking). ONE transaction
-- ending in ROLLBACK, as postgres. Applies the migration body, then on the LIVE workspace, as Mazen (RECEPTION, RPC only):
--   B0 walk-in on a NURSING service with the nurse chosen at booking («ممرض/ة لوحده» + nurse — the card's «ممرض/ة: …») + arrive
--   B1 «إنهاء الزيارة» step 1 (clinic_reception_journey_prepare_finish — executes the booked service, NO performer_id sent)
--      → ready, order completed, performed_by = the booking nurse, executed_by = Mazen, audit 'performer_from_booking'
--   B2 «إنهاء الزيارة» step 2 (clinic_reception_journey_command 'visit_complete') → visit completed
--   B3 a nursing walk-in WITHOUT a booking nurse, «تنفيذ» without a performer → still refused (performer_required, unchanged)
-- Nothing is kept. Output: ONE table (step, expected, actual, ok). No patient data.
begin;
set local lock_timeout = '5s';
select set_config('bn_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('bn_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
-- >>> BEGIN migration body: supabase/migrations/20261202260000_booking_nurse_performer_default.sql (without begin / commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.command_before_performer(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.performer_ok(uuid)') is null
     or to_regprocedure('clinic_reception.order_is_nursing(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'nurse_admin_id')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'performer_mode') then
    raise exception 'طبّق 20261120220000 و20261202110000 الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.booking_nurse(p_order uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.nurse_admin_id
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id and a.workspace_id = o.workspace_id
   where o.id = p_order and a.nurse_admin_id is not null and coalesce(a.performer_mode, 'doctor') <> 'doctor'
     and clinic_reception.performer_ok(a.nurse_admin_id)
$$;
revoke all on function clinic_reception.booking_nurse(uuid) from public, anon, authenticated;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_booking_nurse;
alter function public.command_before_booking_nurse(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pl jsonb := p_payload; it jsonb; k bigint; oid uuid; n uuid; arr jsonb := '[]'::jsonb;
  filled jsonb := '[]'::jsonb;
begin
  if p_action in ('execute', 'execute_many') and jsonb_typeof(p_payload) = 'object'
     and nullif(p_payload->>'performer_id', '') is null and not clinic_reception.performer_ok(me) then
    if p_action = 'execute' then
      begin oid := nullif(p_payload->>'id', '')::uuid; exception when others then oid := null; end;
      if oid is not null and exists (select 1 from clinic_reception.orders where id = oid and workspace_id = p_workspace and status = 'ordered')
         and clinic_reception.order_is_nursing(oid) then
        n := clinic_reception.booking_nurse(oid);
        if n is not null then
          pl := pl || jsonb_build_object('performer_id', n);
          filled := filled || jsonb_build_array(jsonb_build_object('order', oid, 'nurse', n));
        end if;
      end if;
    elsif jsonb_typeof(p_payload->'orders') = 'array' then
      for it, k in select x, i from jsonb_array_elements(p_payload->'orders') with ordinality t(x, i) order by i loop
        if jsonb_typeof(it) = 'object' and nullif(it->>'performer_id', '') is null then
          begin oid := nullif(it->>'id', '')::uuid; exception when others then oid := null; end;
          n := null;
          if oid is not null and exists (select 1 from clinic_reception.orders where id = oid and workspace_id = p_workspace and status = 'ordered')
             and clinic_reception.order_is_nursing(oid) then
            n := clinic_reception.booking_nurse(oid);
          end if;
          if n is not null then
            it := it || jsonb_build_object('performer_id', n);
            filled := filled || jsonb_build_array(jsonb_build_object('order', oid, 'nurse', n));
          end if;
        end if;
        arr := arr || jsonb_build_array(it);
      end loop;
      pl := jsonb_set(pl, '{orders}', arr);
    end if;
    if jsonb_array_length(filled) > 0 and me is not null then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        select p_workspace, me, 'performer_from_booking', (f->>'order')::uuid, jsonb_build_object('nurse', f->>'nurse')
          from jsonb_array_elements(filled) f;
    end if;
  end if;
  return clinic_reception.command_before_booking_nurse(p_workspace, p_action, pl, p_token);
end $$;

do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
-- >>> END migration body <<<
create temp table bn_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on bn_live to authenticated; grant usage on sequence bn_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; mz uuid; ws uuid; nurse record; np record; nsv uuid; src text; pat uuid; pat2 uuid;
  ap uuid; ap2 uuid; vis uuid; vis2 uuid; r jsonb; err text; hint text; o record; g jsonb; vs text; ord2 uuid;
  today date := (now() at time zone 'Africa/Cairo' - interval '4 hours')::date;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into mz from public.admins where user_id = mazen and active limit 1;
  -- a live nurse free right now (the booking checks the nurse's overlap)
  select a.id, a.user_id into nurse from public.admins a where a.active and clinic_reception.performer_ok(a.id) and clinic_reception.is_nurse(a.id)
     and not exists (select 1 from clinic_reception.appointments x where x.nurse_admin_id = a.id and x.status in ('booked', 'arrived')
                      and x.starts_at < now() + interval '3 hours' and x.ends_at > now() - interval '1 hour')
   order by public.has_role_for(a.id, 'nursing') desc, a.created_at limit 1;
  -- a provider + one simple NURSING service (no supplies list, no device: the finish executes it by itself)
  select p.id, p.department into np from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.nursing
                   and not coalesce(s.requires_device, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
                   and not exists (select 1 from clinic_reception.home_visit_split h where h.service_code = s.code and h.active)
                   and (s.department = p.department or clinic_reception.has_provider_service_scope(p.id, s.code, today)))
   order by p.name limit 1;
  select s.id into nsv from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.nursing
     and not coalesce(s.requires_device, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
     and not exists (select 1 from clinic_reception.home_visit_split h where h.service_code = s.code and h.active)
     and (s.department = np.department or clinic_reception.has_provider_service_scope(np.id, s.code, today))
   order by (s.name like '%حقن%') desc, s.minutes, s.name limit 1;
  select a.source into src from clinic_reception.appointments a where a.workspace_id = ws and a.source is not null
     and a.source not in ('unknown', 'doctor_referral', 'own_patient', 'referral') group by a.source order by count(*) desc limit 1;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select x.id into pat2 from clinic_reception.patients x where x.workspace_id = ws and x.id <> pat
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  insert into bn_live(step, expected, actual, ok) values ('setup', 'Mazen + free nurse + nursing provider/service + source + 2 patients',
    coalesce(np.department, '—') || ' · service ' || (nsv is not null) || ' · source ' || coalesce(src, '—') || ' · nurse ' || (nurse.id is not null),
    mz is not null and nurse.id is not null and np.id is not null and nsv is not null and src is not null and pat is not null and pat2 is not null);
  if mz is null or nurse.id is null or np.id is null or nsv is null or src is null or pat is null or pat2 is null then return; end if;
  -- the shift guard is not what is tested (a closed shift would refuse the run)
  g := clinic_reception.shift_guard_state();
  if coalesce((g->>'locked')::boolean, false) then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
  end if;
  -- B0 Mazen: walk-in with the booking nurse + arrive; a second walk-in with no nurse
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', np.id, 'service_id', nsv, 'same_day_ok', true,
           'source', src, 'source_evidence', 'patient', 'payer_kind', 'cash', 'performer_mode', 'nurse_alone', 'nurse_admin_id', nurse.id), gen_random_uuid());
    ap := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'session'), gen_random_uuid()); vis := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat2, 'provider_id', np.id, 'service_id', nsv, 'same_day_ok', true,
           'source', src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid());
    ap2 := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap2, 'encounter_type', 'session'), gen_random_uuid()); vis2 := (r->>'id')::uuid;
    err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  insert into bn_live(step, expected, actual, ok) values ('B0 Mazen: walk-in «ممرض/ة لوحده» + nurse, arrive (+ one without a nurse)', 'ok · card nurse = the nurse',
    err || ' · nurse ' || coalesce((select (nurse_admin_id = nurse.id)::text || ' ' || performer_mode from clinic_reception.appointments where id = ap), '?'),
    err = 'ok' and (select nurse_admin_id = nurse.id from clinic_reception.appointments where id = ap));
  if err <> 'ok' then return; end if;
  -- B1 «إنهاء الزيارة» step 1 as Mazen (no performer anywhere)
  execute 'set local role authenticated';
  begin r := public.clinic_reception_journey_prepare_finish(ws, ap, gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; get stacked diagnostics hint = pg_exception_hint; end;
  execute 'reset role';
  select status, performed_by, executed_by into o from clinic_reception.orders where visit_id = vis and service_id = nsv order by created_at limit 1;
  insert into bn_live(step, expected, actual, ok) values ('B1 Mazen «إنهاء الزيارة» (prepare_finish executes, no performer sent)',
    'ready · completed · performed_by booking nurse · executed_by Mazen · audit',
    err || coalesce(' · ' || hint, '') || ' · ready ' || coalesce(r->>'ready', '?') || ' · ' || coalesce(o.status, '?') || ' · nurse ' || coalesce((o.performed_by = nurse.id)::text, 'empty')
      || ' · mazen ' || coalesce((o.executed_by = mz)::text, '?') || ' · audit ' || (select count(*) from clinic_reception.audit where action = 'performer_from_booking' and entity_id in (select id from clinic_reception.orders where visit_id = vis)),
    err = 'ok' and coalesce((r->>'ready')::boolean, false) and o.status = 'completed' and o.performed_by = nurse.id and o.executed_by = mz
      and exists (select 1 from clinic_reception.audit where action = 'performer_from_booking' and entity_id in (select id from clinic_reception.orders where visit_id = vis)));
  -- B2 «إنهاء الزيارة» step 2 as Mazen
  execute 'set local role authenticated';
  begin perform public.clinic_reception_journey_command(ws, 'visit_complete', jsonb_build_object('appointment_id', ap, 'reason', 'dry-run', 'missing_ack', true), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select status into vs from clinic_reception.visits where id = vis;
  insert into bn_live(step, expected, actual, ok) values ('B2 Mazen «إنهاء الزيارة» (visit_complete)', 'ok · visit completed', err || ' · ' || coalesce(vs, '?'), err = 'ok' and vs = 'completed');
  -- B3 no booking nurse → still performer_required
  select id into ord2 from clinic_reception.orders where visit_id = vis2 and service_id = nsv order by created_at limit 1;
  execute 'set local role authenticated';
  hint := null;
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord2, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'executed';
  exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
  execute 'reset role';
  insert into bn_live(step, expected, actual, ok) values ('B3 Mazen «تنفيذ» nursing, no booking nurse, no performer', 'refused · performer_required',
    err || ' · ' || coalesce(hint, ''), err = 'refused' and hint = 'performer_required');
end $$;
select step, expected, actual, ok from bn_live order by n;
rollback;
