-- Exact rollback of 20261228110000_statement_patient_names: the old function gets its name back, the two lines of the non-cash list their text, the helpers go.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
drop function clinic_finance.statement_entry_details(uuid);
alter function clinic_finance.statement_entry_details_invoice(uuid) rename to statement_entry_details;
do $patch$
declare f regprocedure; d text; n int; a text[] := array[$a$coalesce((select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'doctor_names') doctor_names$a$, $a$coalesce((select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'service_names') service_names$a$];
  b text[] := array[$b$(select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names$b$, $b$(select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names$b$];
begin
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a[1] in p.prosrc) > 0 and position(a[2] in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  for i in 1..2 loop
    if (length(d) - length(replace(d, a[i], ''))) / length(a[i]) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $patch$;
drop function clinic_finance.statement_entry_patient(uuid);
drop function clinic_finance.statement_payment_people(uuid);
drop function clinic_finance.statement_visit_people(uuid);
drop function clinic_finance.statement_orders_people(uuid[]);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
