-- Rollback of 20261223230000_simple_shifts_refund_colleague.sql: the three saved bodies come back exactly, the new objects go.
-- It refuses while a refund a colleague took is still waiting for the answer: without the guard the payer could approve it.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_reception.refund_takes') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.refund_takes t join clinic_reception.cancel_refunds x on x.id = t.refund_id where x.status = 'waiting_approval') then
    raise exception 'فيه رد فلوس على درج زميل لسه مستني — يترد عليه الأول'; end if;
  for r in select def from clinic_reception.refund_take_saved_defs loop execute r.def; end loop;
end $$;
drop trigger refund_take_guard on clinic_reception.cancel_refunds;
drop trigger refund_take_told on clinic_reception.cancel_refunds;
drop function clinic_reception.refund_take_guard();
drop function clinic_reception.refund_take_told();
drop function clinic_reception.refund_take_inbox(uuid);
drop function clinic_reception.refund_take(uuid, uuid, uuid);
drop function clinic_reception.refund_take_json(clinic_reception.cancel_refunds);
drop function clinic_reception.refund_take_shift(uuid, uuid);
drop table clinic_reception.refund_take_saved_defs;
drop table clinic_reception.refund_takes;
notify pgrst, 'reload schema';
commit;
