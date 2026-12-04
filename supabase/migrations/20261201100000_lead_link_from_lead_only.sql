-- «الليد هو اللي بيتحوّل لحجز — مش العكس» (owner 2026-11-30, explicit order):
--   «الليدز يتحول لحجز ويتربط بملف المريض والريسبشن يتابع مع المريض لحد ماينتهي من الحدمة ويحصل منه ساعتهايسمع في الليدز انه
--    حصل قد كدة وحتي لو لغي او لم يرد يتحدث حالته في الليد، لكن الحجوزات اللي جاية من فيزيتا او من الشارع او من منصة تاني.
--    ماتتحولش لليدز» — and before: «مش كل حالة تحضر المركز تتربط بليد حتي لو حجزت من فيزيتا او من الموقع او حتي جاية من الشارع».
--   1) STOP the reception-side automatic link: drop trigger reception_auto_link_lead (20261129170000). A booking reaches a lead only
--      when it is made FROM the lead («احجز للمريض» → book with lead_id → lead_link → sync_lead_booking, unchanged). The function
--      clinic_reception.auto_link_lead_booking() stays in place (not attached), so the rollback only re-attaches it.
--      Links the trigger already made are NOT touched here (a separate, owner-approved step after the count is reviewed).
--   2) KEPT: lead_booking_status_follow — a lead booking cancelled / no-show → lead back to «قيد المتابعة» (+ attempt);
--      visit_close → service_done; the collection shows on the lead (lead_collected / lead_revenue_summary).
--   3) NEW: «لم يرد» — reception records a call with no answer on a lead booking (clinic_reception_command 'no_answer' raises
--      appointments.no_answer_count) → a lead attempt (result no_answer) «الاستقبال اتصل لتأكيد الحجز ولم يرد (المحاولة n)».
-- Rollback: supabase/rollbacks/20261201100000_lead_link_from_lead_only.rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.auto_link_lead_booking()') is null or to_regprocedure('clinic_reception.lead_booking_status_follow()') is null then
    raise exception 'طبّق ربط الليدز بالحجز (20261129170000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_booking_no_answer()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'no_answer_count') then
    raise exception 'عمود no_answer_count غير موجود';
  end if;
end $$;

-- 1) the reception-side automatic link stops
drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;

-- 3) «لم يرد» on a lead booking → lead attempt
create function clinic_reception.lead_booking_no_answer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare lid uuid; doc text;
begin
  if new.no_answer_count is not distinct from old.no_answer_count or coalesce(new.no_answer_count, 0) <= coalesce(old.no_answer_count, 0) then return new; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = new.workspace_id and mode = 'live') then return new; end if;
  select lead_id into lid from clinic_reception.attributions where appointment_id = new.id and lead_id is not null;
  if lid is null then return new; end if;
  select name into doc from clinic_reception.providers where id = new.provider_id;
  insert into public.lead_attempts(lead_id, employee_id, result, notes)
    values (lid, coalesce(public.my_admin_id(), new.last_no_answer_by, new.created_by), 'no_answer',
            'الاستقبال اتصل لتأكيد الحجز ولم يرد (المحاولة ' || new.no_answer_count || '): ' || coalesce(doc, '') || ' — '
            || to_char(new.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
  return new;
end $$;
revoke all on function clinic_reception.lead_booking_no_answer() from public, anon, authenticated;

create trigger reception_lead_booking_no_answer after update of no_answer_count on clinic_reception.appointments
  for each row execute function clinic_reception.lead_booking_no_answer();

commit;
