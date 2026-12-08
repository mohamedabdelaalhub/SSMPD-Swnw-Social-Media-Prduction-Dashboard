-- Rollback of 20261208920000_cash_limit_post_close: puts back the exact previous clinic_finance.cash_limit body (saved as
-- clinic_finance.cash_limit_before_post_close) and drops the saved copy.
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is null then raise exception '20261208920000 مش متطبّق'; end if;
  d := pg_get_functiondef('clinic_finance.cash_limit_before_post_close(uuid)'::regprocedure);
  execute replace(replace(d, 'FUNCTION clinic_finance.cash_limit_before_post_close(', 'FUNCTION clinic_finance.cash_limit('), 'CREATE FUNCTION', 'CREATE OR REPLACE FUNCTION');
end $$;
drop function clinic_finance.cash_limit_before_post_close(uuid);
commit;
