-- Rollback of 20261205330000_lead_invoices_department.sql: the dashboard back to booked_by / requested_department, trigger and
-- helpers dropped, the two new columns dropped (their filled values are lost — they were derived, nothing else reads them).
begin;
create or replace function pg_temp.li_patch(p_fn regprocedure, p_pairs text[]) returns void language plpgsql as $p$
declare def text := pg_get_functiondef(p_fn); i int; n int;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    n := (length(def) - length(replace(def, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]);
    if n <> 1 then raise exception 'مقطع % من % موجود % مرة (المتوقع 1)؛ الدالة اتغيرت', i, p_fn, n; end if;
    def := replace(def, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute def;
end $p$;
select pg_temp.li_patch('public.leads_dashboard_kpis(date,date)', array[
  $q$    select i.amount, coalesce(nullif(trim(i.department), ''), nullif(trim(ld.requested_department), '')) dept, coalesce(i.credited_to, ld.booked_by) booked_by, i.uploaded_by$q$,
  $q$    select i.amount, nullif(trim(ld.requested_department), '') dept, ld.booked_by$q$,
  $q$
         'uploaded_by_name', (select string_agg(distinct coalesce(up.name, '—'), '، ') from inv x join public.admins up on up.id = x.uploaded_by where x.booked_by is not distinct from e.booked_by),$q$,
  $q$$q$]);
drop trigger if exists lead_invoices_fill on public.lead_invoices;
drop function if exists public.lead_invoices_fill();
drop function if exists public.lead_invoice_employee(uuid);
drop function if exists public.lead_service_department(text);
drop function if exists public.lead_text_fold(text);
alter table public.lead_invoices drop column if exists credited_to, drop column if exists department;
notify pgrst, 'reload schema';
commit;
