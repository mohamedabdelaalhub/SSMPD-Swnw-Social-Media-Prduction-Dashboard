-- Rollback of 20261217600000_cross_shift_collect. Keeps the requests (copied to clinic_reception.cross_shift_collects_backup) and the
-- collections already confirmed (they are ordinary receipts). Removes the bell rows of this kind, restores the kind constraint.
begin;
do $$ begin if to_regclass('clinic_reception.cross_shift_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if; end $$;
create table clinic_reception.cross_shift_collects_backup as select * from clinic_reception.cross_shift_collects;
alter table clinic_reception.cross_shift_collects_backup enable row level security;
revoke all on clinic_reception.cross_shift_collects_backup from public, anon, authenticated;
drop function public.clinic_reception_cross_shift(uuid, text, jsonb, uuid);
drop function clinic_reception.cross_shift_settle(clinic_reception.cross_shift_collects, uuid, text, text);
drop function clinic_reception.cross_shift_accounts();
drop function clinic_reception.cross_shift_notify(uuid, text);
drop table clinic_reception.cross_shift_collects;
delete from public.staff_notifications where kind = 'cross_shift_collect';
alter table public.staff_notifications drop constraint staff_notifications_kind_check;
do $$ begin execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
  || (select def from clinic_reception.cross_shift_saved_defs where name = 'staff_notifications_kind_check'); end $$;
drop table clinic_reception.cross_shift_saved_defs;
commit;
