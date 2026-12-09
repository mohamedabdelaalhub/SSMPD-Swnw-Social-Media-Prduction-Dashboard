-- Rollback of 20261208150000_employee_debt_at_arrival.sql. Refused while a visit request is still PENDING without an invoice (reject /
-- cancel it first, or let «تنفيذ» + the review tie it) — nothing is lost. Requests tied to an invoice stay exactly as they are;
-- approved ones keep their postings, allocations, installments and advances. Rejected / cancelled visit requests that never got an
-- invoice are history: while any exists, visit_id and the nullable invoice_id stay (nothing deleted); otherwise they go too.
begin;
do $$ begin
  if to_regprocedure('clinic_finance.employee_debt_before_arrival(text,jsonb)') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.employee_debts where invoice_id is null and status = 'pending') then
    raise exception 'فيه طلبات «على حساب الموظف» على زيارات مستنية ولسه من غير فاتورة — ارفضها أو الغيها الأول'; end if;
end $$;

drop function public.clinic_finance_employee_debt(text, jsonb);
alter function clinic_finance.employee_debt_before_arrival(text, jsonb) set schema public;
alter function public.employee_debt_before_arrival(text, jsonb) rename to clinic_finance_employee_debt;
revoke all on function public.clinic_finance_employee_debt(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_employee_debt(text, jsonb) to authenticated;

drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_employee_debt(uuid, text, jsonb) set schema public;
alter function public.arrival_before_employee_debt(uuid, text, jsonb) rename to clinic_reception_arrival;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;

do $$ begin execute (select def from clinic_finance.employee_debt_saved_defs where name = 'employee_debt_row_before_arrival'); end $$;
revoke all on function clinic_finance.employee_debt_row(clinic_finance.employee_debts) from public, anon, authenticated;
delete from clinic_finance.employee_debt_saved_defs where name = 'employee_debt_row_before_arrival';

drop function clinic_finance.employee_debt_link(uuid);
do $$ begin
  if not exists (select 1 from clinic_finance.employee_debts where invoice_id is null) then
    drop index clinic_finance.employee_debts_visit_once;
    alter table clinic_finance.employee_debts drop constraint employee_debts_invoice_or_visit;
    alter table clinic_finance.employee_debts alter column invoice_id set not null;
    alter table clinic_finance.employee_debts drop column visit_id;
  end if;
end $$;
commit;
