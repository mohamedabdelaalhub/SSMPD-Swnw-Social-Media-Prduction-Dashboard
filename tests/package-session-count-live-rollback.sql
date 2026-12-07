-- Live dry-run of 20261207720000_package_session_count.sql («عدد الجلسات من الباقة»). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept. Output: ONE table (step, expected, actual, ok) — no patient names. RPCs run AS a PLAIN reception account (xr_a / xr_e pick).
--   S0 a real active package with ≥ 2 free sessions of the same service, a doctor of that service's department with a free slot (≥ 2× length)
--   P1 reception books 2 sessions in ONE booking → package_visits = 2 visit numbers, length = 2 × the one-session length
--   P2 the second visit number is now taken: a separate booking on it is refused
--   P5 cancel (as reception) → both visit numbers free again
--   P3 book again + arrive (the real command, as reception) → 2 package orders on the visit (or the server's reason if arriving ahead of the day is refused)
--   P4 more sessions than are left → refused «الرصيد مش كفاية» (when 1–2 are left after P3)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; pk record; pr record; svc record; t timestamptz; one_len int; r jsonb; ap record; n int; free_left int; vis uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  -- a package with ≥ 2 free sessions of one service (helper reads as postgres)
  -- grouped by the service CODE (services are versioned by price; the package keeps the version it was sold on), and booked on the
  -- CURRENT active, priced version of that code — exactly what «حجز موعد» sends (package_visit_no → the current service with the same code)
  select p.id, p.patient_id, (array_agg(e.visit_no order by e.visit_no))[1] first_visit, e.snapshot->>'code' code, cur.id service_id, count(*) free
    into pk
    from clinic_reception.packages p join clinic_reception.entitlements e on e.package_id = p.id and e.used < e.quantity
    join lateral (select s.id from clinic_reception.services s where s.workspace_id = ws and s.code = e.snapshot->>'code' and s.active
                    and s.pricing_service_id is not null order by s.id limit 1) cur on true
   where p.workspace_id = ws and p.status = 'active' and p.expires_on > current_date + 2
     and not (e.visit_no = any(clinic_reception.package_taken_visits(p.id, null)))
   group by p.id, p.patient_id, e.snapshot->>'code', cur.id having count(*) >= 2 order by count(*) desc limit 1;
  if pk.id is null then insert into dry values ('S0 setup', 'a package with 2 free sessions', 'none found — skipped', null); return; end if;
  select s.id, s.minutes, s.department into svc from clinic_reception.services s where s.id = pk.service_id;
  for pr in select v.provider_id, v.starts_at, v.ends_at from clinic_reception.availability v join clinic_reception.providers p on p.id = v.provider_id and p.active
             where v.workspace_id = ws and p.department = svc.department and v.starts_at > now() + interval '1 day' order by v.starts_at limit 60 loop
    select g into t from generate_series(pr.starts_at, pr.ends_at - make_interval(mins => coalesce(svc.minutes, 30) * 3) - interval '30 minutes', interval '15 minutes') g
     where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pr.provider_id and a.status not in ('cancelled','no_show')
                         and a.starts_at < g + make_interval(mins => coalesce(svc.minutes, 30) * 3) + interval '30 minutes' and a.ends_at > g - interval '30 minutes')
       and not exists (select 1 from clinic_reception.appointments a where a.patient_id = pk.patient_id and a.status not in ('cancelled','no_show')
                         and (a.starts_at at time zone 'Africa/Cairo')::date = (g at time zone 'Africa/Cairo')::date)
     order by g limit 1;
    exit when t is not null;
  end loop;
  one_len := clinic_reception.booking_minutes(ws, jsonb_build_object('package_id', pk.id, 'patient_id', pk.patient_id, 'package_visit_no', pk.first_visit, 'service_id', pk.service_id));
  insert into dry values ('S0 setup', 'package + 2 free sessions + slot + plain reception', concat_ws(' / ', pk.free, t is not null, rec_uid is not null, one_len), t is not null and rec_uid is not null);
  if t is null or rec_uid is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  -- P1 two sessions in one booking (as reception)
  set local role authenticated;
  begin
    r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pk.patient_id, 'provider_id', pr.provider_id, 'service_id', pk.service_id,
           'starts_at', t, 'source', 'phone', 'package_id', pk.id, 'package_visit_no', pk.first_visit, 'package_sessions', 2), gen_random_uuid());
  exception when others then reset role; insert into dry values ('P1 two sessions, one booking', 'booked', sqlerrm, false); return;
  end;
  reset role;
  select id, package_visits, extract(epoch from ends_at - starts_at) / 60 m into ap from clinic_reception.appointments where id = (r->>'id')::uuid;
  insert into dry values ('P1 two sessions, one booking', 'visits 2 / length = 2 × ' || one_len, concat_ws(' / ', cardinality(ap.package_visits), ap.m),
                          cardinality(ap.package_visits) = 2 and ap.m = least(one_len * 2, 480));
  -- P2 the second visit number is taken
  set local role authenticated;
  begin
    perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pk.patient_id, 'provider_id', pr.provider_id, 'service_id', pk.service_id,
           'starts_at', t + interval '6 hours', 'source', 'phone', 'same_day_ok', true, 'confirm_duplicate', true, 'package_id', pk.id, 'package_visit_no', ap.package_visits[2]), gen_random_uuid());
    reset role; insert into dry values ('P2 second visit taken', 'refused', 'accepted', false);
  exception when others then reset role; insert into dry values ('P2 second visit taken', 'refused', sqlerrm, sqlerrm like '%محجوزة بالفعل%');
  end;
  -- P5 cancel → both visit numbers free again
  set local role authenticated;
  perform public.clinic_reception_command(ws, 'cancel', jsonb_build_object('id', ap.id, 'reason', 'تجربة — dry run'), gen_random_uuid());
  reset role;
  insert into dry values ('P5 cancel frees both', 'first taken f / second taken f', concat_ws(' / ', ap.package_visits[1] = any(clinic_reception.package_taken_visits(pk.id, null)),
      ap.package_visits[2] = any(clinic_reception.package_taken_visits(pk.id, null))),
      not (ap.package_visits[1] = any(clinic_reception.package_taken_visits(pk.id, null))) and not (ap.package_visits[2] = any(clinic_reception.package_taken_visits(pk.id, null))));
  -- book again and P3 arrive → 2 package orders
  set local role authenticated;
  begin
    r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pk.patient_id, 'provider_id', pr.provider_id, 'service_id', pk.service_id,
           'starts_at', t, 'source', 'phone', 'same_day_ok', true, 'confirm_duplicate', true, 'package_id', pk.id, 'package_visit_no', pk.first_visit, 'package_sessions', 2), gen_random_uuid());
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', r->>'id'), gen_random_uuid());
    reset role;
    select count(*) into n from clinic_reception.orders where visit_id = nullif(r->>'id', '')::uuid and entitlement_id is not null;
    insert into dry values ('P3 arrive', '2 package orders', n::text, n = 2);
  exception when others then reset role; insert into dry values ('P3 arrive', '2 package orders (or the server reason, e.g. arriving before the day)', sqlerrm, null);
  end;
  -- P4 more than what is left
  select count(*) into free_left from clinic_reception.entitlements e
   where e.package_id = pk.id and e.snapshot->>'code' = pk.code and e.used < e.quantity and not (e.visit_no = any(clinic_reception.package_taken_visits(pk.id, null)));
  if free_left between 1 and 2 then
    n := (select min(e.visit_no) from clinic_reception.entitlements e where e.package_id = pk.id and e.snapshot->>'code' = pk.code and e.used < e.quantity
            and not (e.visit_no = any(clinic_reception.package_taken_visits(pk.id, null))));
    set local role authenticated;
    begin
      perform public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pk.patient_id, 'provider_id', pr.provider_id, 'service_id', pk.service_id,
             'starts_at', t + interval '1 day', 'source', 'phone', 'same_day_ok', true, 'package_id', pk.id, 'package_visit_no', n, 'package_sessions', free_left + 1), gen_random_uuid());
      reset role; insert into dry values ('P4 more than left', 'refused «الرصيد مش كفاية»', 'accepted', false);
    exception when others then reset role; insert into dry values ('P4 more than left', 'refused «الرصيد مش كفاية»', sqlerrm, sqlerrm like '%الرصيد مش كفاية%');
    end;
  else insert into dry values ('P4 more than left', 'a package with 1–2 sessions left', free_left || ' left — skipped', null); end if;
end $t$;
select * from dry;
rollback;
