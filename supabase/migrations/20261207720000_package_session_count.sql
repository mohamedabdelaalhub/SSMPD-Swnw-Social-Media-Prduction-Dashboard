-- «عدد الجلسات» في حجز الباقة (owner 2026-12-07 «نفّذ عدد الجلسات في الباقة», request from reception: a physiotherapy patient on a
-- 12-session package with Dr. Sama does two sessions back-to-back every time). Live check (main chat 7): the package is 12 visits ×
-- 1 session (12 entitlements, quantity 1 each) — exactly the shape this file works with.
--   book / reschedule with a package may carry package_sessions = 1–3 (default 1 = today, unchanged):
--     · package_visit_no stays the FIRST visit (every existing read keeps working); the other N-1 are the lowest free visit numbers of the
--       same package that hold the SAME service (by code), not used up and not taken by another booked / arrived appointment;
--       fewer than N available → refused «الرصيد مش كفاية: باقي X جلسة»;
--     · ONE appointment, length = the visit's length × N (at most 8 hours); appointments.package_visits = all N visit numbers;
--     · no «same service twice today» question (it is one booking).
--   arrive: the visit gets one package order per visit number (same price rule as the first: the entitlement's remaining value),
--     so «تنفيذ» on each uses ONE session and computes the doctor's share for EACH (the existing execute path).
--   cancel / no-show: nothing to do — visits count as taken only while the appointment is booked / arrived (as today).
--   every package booking (N = 1 too): a visit number inside another booking's package_visits counts as taken.
-- Rename-wrap of public.clinic_reception_command (kept as clinic_reception.command_before_package_sessions). Nothing removed.
-- Rollback: supabase/rollbacks/20261207720000_package_session_count.rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regclass('clinic_reception.entitlements') is null then
    raise exception 'طبّق الاستقبال والباقات الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_package_sessions(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.appointments add column package_visits integer[];

-- visit numbers of a package taken by OTHER booked / arrived appointments (first visit + the extra ones)
create function clinic_reception.package_taken_visits(p_package uuid, p_skip uuid) returns integer[]
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(distinct v), '{}') from (
    select a.package_visit_no v from clinic_reception.appointments a
     where a.package_id = p_package and a.status in ('booked', 'arrived') and a.id is distinct from p_skip and a.package_visit_no is not null
    union all
    select unnest(a.package_visits) from clinic_reception.appointments a
     where a.package_id = p_package and a.status in ('booked', 'arrived') and a.id is distinct from p_skip and a.package_visits is not null) x
$$;
revoke all on function clinic_reception.package_taken_visits(uuid, uuid) from public, anon, authenticated;

-- the N visit numbers for a booking: the first one given + the lowest free visits of the same package with the same service code
create function clinic_reception.package_session_visits(p_ws uuid, p_package uuid, p_first integer, p_service uuid, p_n integer, p_skip uuid) returns integer[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare code text; taken integer[] := clinic_reception.package_taken_visits(p_package, p_skip); extra integer[]; left_ integer;
begin
  select s.code into code from clinic_reception.services s where s.id = p_service and s.workspace_id = p_ws;
  if p_first = any(taken) then raise exception 'زيارة الباكج محجوزة بالفعل'; end if;
  if p_n <= 1 then return array[p_first]; end if;
  select coalesce(array_agg(v order by v), '{}') into extra from (
    select distinct e.visit_no v from clinic_reception.entitlements e
     where e.package_id = p_package and e.visit_no <> p_first and e.used < e.quantity and e.snapshot->>'code' = code
       and not (e.visit_no = any(taken))) z;
  if coalesce(array_length(extra, 1), 0) < p_n - 1 then
    left_ := coalesce(array_length(extra, 1), 0) + 1;
    raise exception 'الرصيد مش كفاية: باقي % جلسة من الخدمة دي في الباقة', left_ using hint = 'package_sessions_short';
  end if;
  return array[p_first] || extra[1:p_n - 1];
end $$;
revoke all on function clinic_reception.package_session_visits(uuid, uuid, integer, uuid, integer, uuid) from public, anon, authenticated;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_package_sessions;
alter function public.command_before_package_sessions(uuid, text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.command_before_package_sessions(uuid, text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; pkg uuid; n integer; first_ integer; visits integer[]; cur clinic_reception.appointments%rowtype; svc uuid; mins integer;
  v uuid; a clinic_reception.appointments%rowtype; en record; pl jsonb := coalesce(p_payload, '{}');
begin
  if p_action in ('book', 'reschedule') and jsonb_typeof(pl) = 'object' then
    if p_action = 'reschedule' then
      begin select * into cur from clinic_reception.appointments where workspace_id = p_workspace and id = nullif(pl->>'id', '')::uuid; exception when others then cur := null; end;
    end if;
    begin pkg := nullif(pl->>'package_id', '')::uuid; exception when others then pkg := null; end;
    if pkg is not null then
      -- how many sessions: given, else the same as the booking being moved, else 1
      if nullif(pl->>'package_sessions', '') is not null then
        if (pl->>'package_sessions') !~ '^\s*[1-3]\s*$' then raise exception 'عدد الجلسات من 1 لـ 3'; end if;
        n := (pl->>'package_sessions')::integer;
      else n := coalesce(case when cur.package_id = pkg then cardinality(cur.package_visits) end, 1); end if;
      begin first_ := (pl->>'package_visit_no')::integer; exception when others then first_ := null; end;
      begin svc := coalesce(nullif(pl->>'service_id', '')::uuid, cur.service_id); exception when others then svc := cur.service_id; end;
      if first_ is not null then
        perform 1 from clinic_reception.packages where id = pkg and workspace_id = p_workspace for update;
        visits := clinic_reception.package_session_visits(p_workspace, pkg, first_, svc, n, cur.id);
        if n > 1 then
          -- one booking for all the sessions: the visit's length × N (the screen's own length, or the catalog one)
          if nullif(pl->>'minutes', '') is not null and (pl->>'minutes') ~ '^[0-9]{1,3}$' then mins := (pl->>'minutes')::integer;
          elsif to_regprocedure('clinic_reception.booking_minutes(uuid,jsonb)') is not null then
            mins := clinic_reception.booking_minutes(p_workspace, (pl - 'minutes') || jsonb_build_object('patient_id', coalesce(nullif(pl->>'patient_id', ''), cur.patient_id::text)));
          else select minutes into mins from clinic_reception.services where id = svc; end if;
          pl := pl || jsonb_build_object('minutes', least(coalesce(mins, 30) * n, 480)::text, 'confirm_duplicate', true, 'same_day_ok', true);
        end if;
      end if;
    end if;
    pl := pl - 'package_sessions';   -- never passed down (a booking without a package just ignores it)
    r := clinic_reception.command_before_package_sessions(p_workspace, p_action, pl, p_token);
    if pkg is not null and visits is not null then
      update clinic_reception.appointments set package_visits = case when cardinality(visits) > 1 then visits end
       where id = coalesce(nullif(r->>'id', '')::uuid, cur.id) and package_id = pkg;
    elsif p_action = 'reschedule' and pkg is null and cur.package_visits is not null then
      update clinic_reception.appointments set package_visits = null where id = cur.id and package_id is null;
    end if;
    return r;
  end if;

  if p_action = 'arrive' then
    r := clinic_reception.command_before_package_sessions(p_workspace, p_action, p_payload, p_token);
    begin v := nullif(r->>'id', '')::uuid; exception when others then v := null; end;
    select a0.* into a from clinic_reception.appointments a0 join clinic_reception.visits vv on vv.appointment_id = a0.id where vv.id = v;
    if found and a.package_id is not null and cardinality(a.package_visits) > 1 then
      -- one package order per extra visit number (same price rule as the first visit's order)
      for en in select e.* from clinic_reception.entitlements e
                 where e.package_id = a.package_id and e.visit_no = any(a.package_visits[2:]) and e.used < e.quantity
                   and not exists (select 1 from clinic_reception.orders o where o.visit_id = v and o.entitlement_id = e.id) loop
        insert into clinic_reception.orders (workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by, entitlement_id)
        values (p_workspace, v, en.service_id, a.provider_id, en.quantity - en.used, (en.allocated_value - en.recognized) / (en.quantity - en.used), en.snapshot,
                public.my_admin_id(), en.id);
      end loop;
    end if;
    return r;
  end if;

  return clinic_reception.command_before_package_sessions(p_workspace, p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
