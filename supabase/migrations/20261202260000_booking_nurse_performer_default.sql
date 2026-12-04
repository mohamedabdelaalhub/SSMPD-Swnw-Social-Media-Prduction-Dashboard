-- «إنهاء الزيارة» on a nursing booking failed (reception live 2026-12-02): the card shows «ممرض/ة: …» (the nurse chosen at booking,
-- appointments.nurse_admin_id with performer_mode 'nurse_alone' / 'nurse_with_doctor', 20261120220000) but the finish path
-- (clinic_reception_journey_prepare_finish → 'execute' of the booked service, and any «تنفيذ» without the picker) sent no
-- performer_id, so the «مين نفّذ الخدمة؟» wrapper (20261202110000) refused it: «اختار مين نفّذ الخدمة (ممرض/ة) — دي خدمة تمريض».
--   * public.clinic_reception_command (rename-wrap; the previous function is kept as clinic_reception.command_before_booking_nurse):
--     for 'execute' / 'execute_many' only, when NO performer_id is given (payload.performer_id, or orders[i].performer_id for
--     execute_many) and the caller is NOT a nurse / head nursing / doctor assistant (they still fill themselves, unchanged),
--     a NURSING order (clinic_reception.order_is_nursing) whose appointment has a booking nurse (clinic_reception.booking_nurse)
--     gets performer_id = that nurse, logged in clinic_reception.audit 'performer_from_booking'. Then the unchanged command runs.
--   * performer_required is raised only when neither the caller nor the booking gives a nurse (unchanged in 20261202110000).
--   * a given performer_id always wins; non-nursing orders are untouched; grants copied from the wrapped function.
-- Rollback: supabase/rollbacks/20261202260000_booking_nurse_performer_default.rollback.sql
begin;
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

-- the nurse chosen at booking for this order's visit (only an active nurse the performer check accepts)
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

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;
commit;
