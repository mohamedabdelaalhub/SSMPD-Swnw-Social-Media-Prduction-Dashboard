-- a case that was decided asks for the decision again (as before 20261223235000)
create or replace function clinic_finance.case_todo(p_case uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $b$ select 'decide'::text $b$;
