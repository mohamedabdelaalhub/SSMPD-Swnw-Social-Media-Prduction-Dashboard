-- Rollback of 20261205100000_collect_at_arrival.sql: the arrival window / «مستني تحصيل» data goes away (pay-later reasons are dropped).
-- The visit paper lists payment-linked allocations only again. Payments already taken at arrival stay patient credit and are used at «تنفيذ» as before (20261204090000).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.invoice_print_before_arrival(uuid,uuid)') is null then return; end if;
  drop function public.clinic_reception_invoice_print(uuid, uuid);
  alter function clinic_reception.invoice_print_before_arrival(uuid, uuid) set schema public;
  alter function public.invoice_print_before_arrival(uuid, uuid) rename to clinic_reception_invoice_print;
  revoke all on function public.clinic_reception_invoice_print(uuid, uuid) from public, anon;
  grant execute on function public.clinic_reception_invoice_print(uuid, uuid) to authenticated;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
drop table clinic_reception.arrival_pay_later;
drop function clinic_reception.visit_to_collect(uuid);
drop function clinic_reception.order_patient_estimate(uuid);
commit;
