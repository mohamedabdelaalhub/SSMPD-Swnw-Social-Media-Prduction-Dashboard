-- Rollback of 20261206610000_service_supplies_included.sql: the billing rule goes back to the 20261125200000 text (item flag + per-service
-- exception only), the wrappers are removed and the previous functions put back; the column and the requests table go.
-- Invoices already written with «شاملة الأدوية والمستلزمات …» keep their text (they are issued documents).
begin;
create or replace function clinic_reception.item_billable(p_service uuid, p_item uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select b.billable from clinic_reception.service_billing b where b.service_id = p_service and b.item_id = p_item),
                  (select i.patient_billable from clinic_reception.items i where i.id = p_item), false)
$$;
revoke all on function clinic_reception.item_billable(uuid, uuid) from public, anon, authenticated;
drop function if exists public.clinic_review_inbox();
alter function clinic_reception.review_inbox_before_supplies_mode() set schema public;
alter function public.review_inbox_before_supplies_mode() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function if exists public.clinic_reception_supplies_mode(uuid, text, jsonb);
drop function if exists clinic_reception.supplies_mode_setter();
drop function if exists clinic_reception.visit_missing_billable(uuid);
alter function clinic_reception.visit_missing_billable_before_supplies_mode(uuid) rename to visit_missing_billable;
drop function if exists public.clinic_reception_visit_supplies(uuid, text, jsonb);
alter function clinic_reception.visit_supplies_before_supplies_mode(uuid, text, jsonb) set schema public;
alter function public.visit_supplies_before_supplies_mode(uuid, text, jsonb) rename to clinic_reception_visit_supplies;
revoke all on function public.clinic_reception_visit_supplies(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_visit_supplies(uuid, text, jsonb) to authenticated;
drop function if exists public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_supplies_mode(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_supplies_mode(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function if exists clinic_reception.supplies_invoice_note(uuid);
drop function if exists clinic_reception.supplies_included(uuid);
drop table if exists clinic_reception.supplies_mode_requests;
alter table clinic_reception.services drop column if exists supplies_included;
commit;
