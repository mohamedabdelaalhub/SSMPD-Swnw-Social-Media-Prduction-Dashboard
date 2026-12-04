-- Rollback of 20261201230000_treasury_statement_details.sql — the statement goes back to its previous body (and grants).
begin;
do $$ begin
  if to_regprocedure('clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)') is null then raise exception '20261201230000 مش متطبّق'; end if;
end $$;
do $g$
declare g record;
begin
  for g in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)'::regprocedure and a.grantee <> pp.proowner and a.grantee <> 0 loop
    execute format('grant %s on function clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint) to %I', g.privilege_type, pg_get_userbyid(g.grantee));
  end loop;
end
$g$;
drop function public.clinic_finance_account_statement(text, date, date, boolean, uuid, integer, integer, bigint);
alter function clinic_finance.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) set schema public;
alter function public.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) rename to clinic_finance_account_statement;
revoke all on function public.clinic_finance_account_statement(text, date, date, boolean, uuid, integer, integer, bigint) from public, anon;
drop function clinic_finance.statement_entry_details(uuid);
drop function clinic_finance.statement_invoice_people(uuid);
notify pgrst, 'reload schema';
commit;
