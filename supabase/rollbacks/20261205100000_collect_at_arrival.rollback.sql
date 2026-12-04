-- Rollback of 20261205100000_collect_at_arrival.sql: the arrival window / «مستني تحصيل» data goes away (pay-later reasons are dropped).
-- Payments already taken at arrival stay patient credit and are used at «تنفيذ» as before (20261204090000).
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_arrival(uuid, text, jsonb);
drop table clinic_reception.arrival_pay_later;
drop function clinic_reception.visit_to_collect(uuid);
drop function clinic_reception.order_patient_estimate(uuid);
commit;
