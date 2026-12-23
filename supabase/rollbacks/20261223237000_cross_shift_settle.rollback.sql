-- Exact rollback of 20261223237000_cross_shift_settle.sql. Receipts and entries already posted stay (they are ordinary collections); which
-- request they came from is kept in clinic_finance.cross_shift_settlements_backup when there is any. «سوّيها» refuses again, as before.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cross_shift_settle_saved_defs') is null then raise exception '20261223237000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cross_shift_settlements) then
    create table if not exists clinic_finance.cross_shift_settlements_backup(like clinic_finance.cross_shift_settlements);
    alter table clinic_finance.cross_shift_settlements_backup enable row level security;
    revoke all on clinic_finance.cross_shift_settlements_backup from public, anon, authenticated;
    insert into clinic_finance.cross_shift_settlements_backup select * from clinic_finance.cross_shift_settlements;
  end if;
  execute (select def from clinic_finance.cross_shift_settle_saved_defs where name = 'ended_shift_entry_guard');
end $$;
drop function clinic_finance.cross_shift_collect_settle(uuid);
drop function clinic_finance.cross_shift_ok(text, uuid, uuid);
drop table clinic_finance.cross_shift_settlements;
drop table clinic_finance.cross_shift_settle_saved_defs;
notify pgrst, 'reload schema';
commit;
