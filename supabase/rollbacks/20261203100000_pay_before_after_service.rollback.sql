-- Rollback of 20261203100000_pay_before_after_service.sql: «تنفيذ» stops using the patient's credit by itself (staff use
-- «استخدام رصيد المريض» by hand again) and the «مبالغ على المرضى» follow-up list goes away. Credit already used stays used
-- (normal credit_apply entries); the amounts owed stay on the patients (1122) exactly as before.
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_owed(uuid, text, jsonb);
drop function clinic_reception.owed_follower_ok(uuid);
drop function clinic_reception.visit_owed(uuid);
drop table clinic_reception.owed_follow_up_events;
drop table clinic_reception.owed_follow_ups;
drop trigger invoices_auto_credit on clinic_reception.invoices;
drop function clinic_reception.auto_credit_apply();
drop function clinic_reception.credit_free(uuid, uuid);
commit;
