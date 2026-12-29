-- Rollback of 20261228140000_reception_discount_approval.sql: the exact old functions back.
-- Requests that still wait on a booking (no visit line yet) are withdrawn first, with the reason written on them; an approved one that was not used is
-- withdrawn too (the old code cannot apply it at arrival) — list them before running this. The rows themselves are kept: while such rows exist the two
-- new columns stay and order_id stays nullable (the old code joins the visit line, so it never sees them).
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop trigger trg_request_decision_notify on clinic_reception.line_reliefs;
drop trigger booking_relief_follow on clinic_reception.appointments;
drop trigger booking_relief_on_order on clinic_reception.orders;
update clinic_reception.line_reliefs set status = 'cancelled', decided_at = now(), decision_note = 'أُوقف طلب الخصم من الحجز'
 where order_id is null and status in ('pending', 'approved');
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_desk_discount() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ declare r record; begin
  for r in select * from clinic_reception.booking_relief_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_approval(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
drop function clinic_reception.booking_relief_follow();
drop function clinic_reception.booking_relief_on_order();
drop function clinic_reception.booking_relief_close(uuid, text);
drop function clinic_reception.booking_relief_pending(uuid, uuid);
drop function clinic_reception.booking_relief_decide(uuid, text, jsonb, uuid, boolean);
drop function clinic_reception.booking_relief_request(uuid, uuid, numeric, text, uuid);
drop function clinic_reception.booking_relief_audit(clinic_reception.line_reliefs, uuid, text);
drop function clinic_reception.booking_relief_json(clinic_reception.line_reliefs, uuid);
drop function clinic_reception.line_relief_prices(clinic_reception.line_reliefs);
drop function clinic_reception.booking_relief_block(uuid);
drop function clinic_reception.line_relief_can_approve(numeric, uuid);
drop index clinic_reception.line_reliefs_one_live_booking;
alter table clinic_reception.line_reliefs drop constraint line_reliefs_target_check;
do $$ begin
  if not exists (select 1 from clinic_reception.line_reliefs where order_id is null) then
    alter table clinic_reception.line_reliefs alter column order_id set not null, drop column appointment_id, drop column service_id;
  end if;
end $$;
drop table clinic_reception.booking_relief_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
