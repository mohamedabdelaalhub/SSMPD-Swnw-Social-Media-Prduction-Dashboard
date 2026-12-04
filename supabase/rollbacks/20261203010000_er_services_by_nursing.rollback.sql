-- Rollback of 20261203010000_er_services_by_nursing.sql: ER services go back to «الطوارئ» doctors (+ the «التمريض» scope rows only),
-- an ER order of the nursing provider is nursing again only by the service flag, and the snapshot stops adding ER codes to «التمريض».
-- Bookings / orders already made with the nursing provider stay as they are (an order not yet executed would then need «تغيير الطبيب»).
begin;
set local lock_timeout = '5s';
drop function public.clinic_reception_snapshot(uuid, date, date);
alter function clinic_reception.snapshot_before_er_nursing(uuid, date, date) set schema public;
alter function public.snapshot_before_er_nursing(uuid, date, date) rename to clinic_reception_snapshot;
revoke all on function public.clinic_reception_snapshot(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_snapshot(uuid, date, date) to authenticated;

drop function clinic_reception.order_is_nursing(uuid);
alter function clinic_reception.order_is_nursing_before_er(uuid) rename to order_is_nursing;

drop function clinic_reception.provider_serves_code(uuid, text, text, date);
alter function clinic_reception.provider_serves_code_before_er_nursing(uuid, text, text, date) rename to provider_serves_code;

drop function clinic_reception.er_nursing_serves(uuid, text, text);
commit;
