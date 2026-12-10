-- Exact rollback of 20261210990000_laser_pulse_quantity: puts back the saved bodies of the booking and arrival wrappers (2-digit, 1–99),
-- drops the per-service trigger / helpers / caps RPC and restores CHECK appointments_quantity_range (1–99). Refused while any booking
-- already holds more than 99 (that would lose pulses) — change those bookings first.
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_reception.laser_qty_saved_defs') is null then raise exception 'الملف ده مش متطبّق (laser_qty_saved_defs مش موجود)'; end if;
  if exists (select 1 from clinic_reception.appointments where quantity > 99) then
    raise exception 'فيه حجوزات عددها أكتر من 99 (نبضات ليزر) — التراجع هيضيّعها، عدّلها الأول';
  end if;
  for r in select sig, def from clinic_reception.laser_qty_saved_defs order by sig loop
    execute r.def; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'متوقع دالتين محفوظتين، لقيت %', n; end if;
end $$;
drop trigger appointment_quantity_cap on clinic_reception.appointments;
drop function clinic_reception.appointment_quantity_cap();
alter table clinic_reception.appointments drop constraint appointments_quantity_range;
alter table clinic_reception.appointments add constraint appointments_quantity_range check (quantity between 1 and 99);
drop function public.clinic_reception_quantity_caps(uuid);
drop function clinic_reception.quantity_cap(uuid);
drop table clinic_reception.laser_qty_saved_defs;
notify pgrst, 'reload schema';
commit;
