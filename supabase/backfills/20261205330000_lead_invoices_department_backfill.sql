-- Backfill for the OLD «الفواتير المسجّلة يدويًا» (owner 2026-12-04 «موافق بس يبقي بدون تعارض»). Needs 20261205330000.
-- Fills ONLY the new columns lead_invoices.department / credited_to where they are NULL — never leads.booked_by or
-- leads.requested_department, never an amount, never a value someone already set. No other report reads these columns.
-- Prints the match rate before and after. ENDS IN ROLLBACK: to keep it, the main chat changes the last line to COMMIT
-- (owner's go already given: «موافق بس يبقي بدون تعارض»).
begin;
set local lock_timeout = '5s';
select 'before' stage, count(*) invoices,
       count(*) filter (where coalesce(nullif(trim(i.department), ''), nullif(trim(l.requested_department), '')) is null) dept_unknown,
       count(*) filter (where coalesce(i.credited_to, l.booked_by) is null) employee_unknown
  from public.lead_invoices i join public.leads l on l.id = i.lead_id;

update public.lead_invoices i
   set department = coalesce(nullif(trim(l.requested_department), ''), public.lead_service_department(i.service_name))
  from public.leads l
 where l.id = i.lead_id and nullif(trim(i.department), '') is null
   and coalesce(nullif(trim(l.requested_department), ''), public.lead_service_department(i.service_name)) is not null;

update public.lead_invoices i set credited_to = public.lead_invoice_employee(i.lead_id)
 where i.credited_to is null and public.lead_invoice_employee(i.lead_id) is not null;

select 'after' stage, count(*) invoices,
       count(*) filter (where coalesce(nullif(trim(i.department), ''), nullif(trim(l.requested_department), '')) is null) dept_unknown,
       count(*) filter (where coalesce(i.credited_to, l.booked_by) is null) employee_unknown
  from public.lead_invoices i join public.leads l on l.id = i.lead_id;
-- what each service name became (check the mapping before COMMIT)
select coalesce(nullif(trim(i.service_name), ''), '— empty') service_name, coalesce(i.department, '— still unknown') department, count(*)
  from public.lead_invoices i group by 1, 2 order by 3 desc limit 40;
-- who the invoices now count for (and who uploaded them)
select coalesce(c.name, '— غير معروف') counts_for, coalesce(u.name, '—') uploaded_by, count(*), sum(i.amount)
  from public.lead_invoices i left join public.admins c on c.id = i.credited_to left join public.admins u on u.id = i.uploaded_by
 group by 1, 2 order by 3 desc limit 20;
-- nothing else touched
select count(*) filter (where booked_by is not null) leads_with_booked_by, count(*) filter (where nullif(trim(requested_department), '') is not null) leads_with_department from public.leads;
rollback;
