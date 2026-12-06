-- Rollback of 20261206320000_accountant_read_books.sql: the saved bodies come back (books reviewer-only again, Masa name/classify
-- back on allowed('update')), then the helpers go.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.books_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  for r in select name, def from clinic_finance.books_saved_defs loop execute r.def; end loop;
end $$;
drop table clinic_finance.books_saved_defs;
drop function clinic_finance.require_books();
drop function clinic_finance.can_view_books();
commit;
