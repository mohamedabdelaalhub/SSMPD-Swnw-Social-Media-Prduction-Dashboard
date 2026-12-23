-- the drawer's limit reads zero again after a surplus (as before 20261223234000)
do $b$ declare d text := pg_get_functiondef('clinic_finance.cash_limit_before_surplus(uuid)'::regprocedure); begin
  execute replace(replace(d, 'cash_limit_before_surplus(', 'cash_limit('), 'CREATE FUNCTION', 'CREATE OR REPLACE FUNCTION'); end $b$;
