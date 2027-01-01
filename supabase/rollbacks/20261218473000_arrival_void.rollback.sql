-- Rollback of 20261218473000_arrival_void.sql: puts back cash_line_guard, clinic_reception_message_claim, outbox_kind_check and
-- clinic_review_inbox exactly as saved, drops everything the migration added. Refuses while any return exists (money already moved or
-- waiting for approval): those rows are the record of the drawer movement and of the patient message, they are never dropped silently.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.arrival_voids') is null or to_regclass('clinic_reception.arrival_void_saved') is null
     or to_regprocedure('clinic_finance.review_inbox_before_arrival_void()') is null then
    raise exception 'ملف رد فلوس الوصول (20261218473000) مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.arrival_voids) then
    raise exception 'فيه عمليات رد فلوس متسجلة — مينفعش الرجوع'; end if;
  if exists (select 1 from clinic_reception.outbox where kind = 'money_returned') then
    raise exception 'فيه رسائل «تم رد مبلغ» متسجلة — مينفعش الرجوع'; end if;
end $$;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_arrival_void() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

do $$ begin
  execute (select def from clinic_reception.arrival_void_saved where name = 'cash_line_guard');
  execute (select def from clinic_reception.arrival_void_saved where name = 'message_claim');
  execute 'alter table clinic_reception.outbox drop constraint outbox_kind_check';
  execute 'alter table clinic_reception.outbox add constraint outbox_kind_check '
          || (select def from clinic_reception.arrival_void_saved where name = 'outbox_kind_check');
end $$;

drop function public.clinic_finance_arrival_void_review(text, jsonb, uuid);
drop function public.clinic_reception_arrival_void(uuid, uuid, text, text, uuid);
drop function public.clinic_reception_arrival_void_check(uuid, uuid);
drop function clinic_reception.arrival_void_apply(uuid, uuid);
drop function clinic_reception.arrival_void_state(uuid, uuid, uuid, uuid);
drop function clinic_reception.arrival_void_drawer_ok(uuid, uuid, numeric);
drop table clinic_reception.arrival_voids;
drop table clinic_reception.arrival_void_saved;
-- <<< rollback <<<
commit;
