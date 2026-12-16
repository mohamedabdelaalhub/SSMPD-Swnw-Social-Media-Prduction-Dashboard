-- Exact rollback of 20261214180000_pre_service_holds: drops the guard triggers, the RPC, the helpers and the two tables.
-- Nothing existing was patched in place, so nothing is restored. Refused while a hold is still pending (that is cash a person holds —
-- return it or convert it first); converted holds keep their real receipts, which this file never touches.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.pre_service_holds') is null then raise exception 'الملف 20261214180000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.pre_service_holds where status = 'pending') then
    raise exception 'فيه فلوس قبل الخدمة لسه مع ناس — رجّعها أو حوّلها لإيصال الأول'; end if;
end $$;
drop trigger pre_service_holds_guard on clinic_finance.shifts;
drop trigger pre_service_holds_guard on clinic_reception.shifts;
drop function public.clinic_reception_holds(uuid, text, jsonb, uuid);
drop function clinic_reception.pre_service_holds_convert(uuid, uuid, uuid);
drop function clinic_reception.hold_json(clinic_reception.pre_service_holds);
drop function clinic_reception.unpaid_exempt(uuid);
drop function clinic_reception.pre_service_shift_guard();
drop function clinic_reception.holds_of(uuid);
drop table clinic_reception.pre_service_hold_events;
drop table clinic_reception.pre_service_holds;
notify pgrst, 'reload schema';
commit;
