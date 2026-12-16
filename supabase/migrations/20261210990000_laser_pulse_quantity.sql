-- «سعر النبضة الواحدة» laser bookings capped at 99 (owner 2026-12-10, «تعديل الحجز» screenshot: «الحالة دي عملت ١٥٣ نبضة، مش راضي يعمل
-- الكمية أكتر من ٩٩ نبضة»). A pulse is priced one by one (1.00 ج), so a session is often hundreds of pulses; every other service keeps 1–99.
-- The 99 lives in three places, all from 20261120200000 / 20261121140000:
--   * the CHECK appointments_quantity_range (quantity between 1 and 99);
--   * the booking wrapper (book / walk_in / reschedule «عدد الخدمة»): '^\s*\d{1,2}\s*$' … not between 1 and 99;
--   * the arrival wrapper («عدد الجلسات / المناطق» at «تسجيل حضور»): the same 2-digit check.
-- Change — additive, the same rule for everything else:
--   1) the CHECK becomes 1–9999, and a new trigger keeps 1–99 for every service that is NOT in clinic_reception.laser_pulse_services
--      (the existing list the laser counter uses) — so a crown / session booking still refuses 100 exactly as before;
--   2) both wrappers accept up to 4 digits (1–9999); the trigger is what decides per service (in-place text patch, each anchor exactly once
--      across the database, old bodies saved for the exact rollback);
--   3) public.clinic_reception_quantity_caps(ws): the pulse codes + both limits for the booking / arrival windows (access 'view').
-- Pricing is unchanged: the arrival order takes the booking's quantity (booking_order_terms) → price × quantity on the bill.
-- Rollback: supabase/rollbacks/20261210990000_laser_pulse_quantity.rollback.sql — live dry-run: tests/laser-pulse-quantity-live-rollback.sql
begin;
set local lock_timeout = '5s';

create table clinic_reception.laser_qty_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.laser_qty_saved_defs enable row level security;
revoke all on clinic_reception.laser_qty_saved_defs from public, anon, authenticated;

-- the limit for one service: 9999 for a laser pulse service, 99 for everything else
create function clinic_reception.quantity_cap(p_service uuid) returns integer
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when exists (select 1 from clinic_reception.services s join clinic_reception.laser_pulse_services l on l.service_code = s.code
                            where s.id = p_service) then 9999 else 99 end
$$;
revoke all on function clinic_reception.quantity_cap(uuid) from public, anon, authenticated;

create function clinic_reception.appointment_quantity_cap() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.quantity > 99 and new.quantity > clinic_reception.quantity_cap(new.service_id) then
    raise exception 'العدد أكتر من 99 مسموح بس لخدمات نبضات الليزر (لحد 9999 نبضة)' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.appointment_quantity_cap() from public, anon, authenticated;
create trigger appointment_quantity_cap before insert or update of quantity, service_id on clinic_reception.appointments
  for each row execute function clinic_reception.appointment_quantity_cap();

alter table clinic_reception.appointments drop constraint appointments_quantity_range;
alter table clinic_reception.appointments add constraint appointments_quantity_range check (quantity between 1 and 9999);

do $$
declare r record; n int; d text; total int;
  ba text := 'if (p_payload->>''quantity'') !~ ''^\s*\d{1,2}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 99 then
      raise exception ''العدد لازم يكون رقم صحيح من 1 لـ 99'';';
  bb text := 'if (p_payload->>''quantity'') !~ ''^\s*\d{1,4}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 9999 then
      raise exception ''العدد لازم يكون رقم صحيح من 1 لـ 99 (ونبضات الليزر لحد 9999)'';';
  aa text := 'if has_q and ((p_payload->>''quantity'') !~ ''^\s*\d{1,2}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 99) then
    raise exception ''عدد الجلسات / المناطق لازم يكون رقم صحيح من 1 لـ 99'';';
  ab text := 'if has_q and ((p_payload->>''quantity'') !~ ''^\s*\d{1,4}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 9999) then
    raise exception ''عدد الجلسات / المناطق لازم يكون رقم صحيح من 1 لـ 99 (ونبضات الليزر لحد 9999)'';';
  pair text[];
begin
  foreach pair slice 1 in array array[[ba, bb, 'booking'], [aa, ab, 'arrival']] loop
    total := 0;
    for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where s.nspname in ('public', 'clinic_reception') and strpos(p.prosrc, pair[1]) > 0 loop
      d := pg_get_functiondef(r.oid);
      n := (length(d) - length(replace(d, pair[1], ''))) / length(pair[1]);
      total := total + n;
      insert into clinic_reception.laser_qty_saved_defs values (r.oid::regprocedure::text, d);
      execute replace(d, pair[1], pair[2]);
    end loop;
    if total <> 1 then raise exception '% quantity anchor found % times (expected 1)', pair[3], total; end if;
  end loop;
end $$;

-- the limits the booking / arrival windows show (pulse codes are not sensitive; same access as reading the workspace)
create function public.clinic_reception_quantity_caps(p_workspace uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  return jsonb_build_object('max', 99, 'pulse_max', 9999,
    'pulse_codes', coalesce((select jsonb_agg(service_code order by service_code) from clinic_reception.laser_pulse_services), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_quantity_caps(uuid) from public, anon;
grant execute on function public.clinic_reception_quantity_caps(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
