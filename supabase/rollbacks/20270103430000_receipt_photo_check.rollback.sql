-- Rollback of 20270103430000_receipt_photo_check.sql. The details read from the photos are lost (the photos and the payments stay).
begin;
-- >>> rollback >>>
drop trigger if exists payment_receipt_details on clinic_reception.payments;
drop function if exists clinic_reception.payment_receipt_details();
drop function if exists public.clinic_reception_receipt_details(uuid, text, jsonb);
drop function if exists public.clinic_reception_receipt_used(uuid, text, text);
drop function if exists clinic_reception.receipt_refusal(jsonb);
drop function if exists clinic_reception.receipt_used(uuid, text, text);
drop function if exists public.clinic_reception_receipt_check(uuid, text, jsonb);
drop function if exists clinic_reception.receipt_check_on(uuid);
drop table if exists clinic_reception.receipt_check_settings;
drop index if exists clinic_reception.reception_payment_receipt_long;
alter table clinic_reception.payments drop column if exists receipt_details;
alter table clinic_reception.payment_proofs drop column if exists details;
-- <<< rollback <<<
commit;
