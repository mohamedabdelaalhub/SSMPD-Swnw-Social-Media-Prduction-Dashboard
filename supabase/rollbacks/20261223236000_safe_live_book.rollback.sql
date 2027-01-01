-- Exact rollback of 20261223236000_safe_live_book.sql. Cases it opened, opening figures it moved and its audit rows stay.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_live_book_saved_defs') is null then raise exception '20261223236000 مش متطبّق'; end if;
  execute (select def from clinic_finance.safe_live_book_saved_defs where name = 'handover_expected');
end $$;
drop trigger zz_safe_book_follow on clinic_finance.lines;
drop trigger ab_safe_close_align on clinic_finance.shifts;
drop trigger ab_safe_close_case on clinic_finance.shifts;
drop function clinic_finance.safe_book_follow();
drop function clinic_finance.safe_close_align();
drop function clinic_finance.safe_close_case();
drop function clinic_finance.carries_cash(uuid);
drop table clinic_finance.safe_live_book_saved_defs;
notify pgrst, 'reload schema';
commit;
