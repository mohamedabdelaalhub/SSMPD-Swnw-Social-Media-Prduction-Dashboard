CREATE OR REPLACE FUNCTION clinic_reception.invoice_print_before_referrer(p_workspace uuid, p_visit uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := clinic_reception.access(p_workspace, 'view'); v clinic_reception.visits%rowtype; live boolean; pt record; lines jsonb; pays jsonb; tot record;
begin
  select * into v from clinic_reception.visits where id = p_visit and workspace_id = p_workspace for update;
  if not found then raise exception 'الزيارة غير موجودة'; end if;
  if not exists (select 1 from clinic_reception.invoices where visit_id = v.id) then raise exception 'مفيش خدمات متنفذة في الزيارة دي لسه'; end if;
  if v.invoice_no is null then
    select mode = 'live' into live from clinic_reception.workspaces where id = p_workspace;
    update clinic_reception.visits set invoice_no = clinic_reception.next_doc_no(case when live then 'INV' else 'T-INV' end) where id = v.id returning * into v;
  end if;
  select p.name, p.file_no, p.phone into pt from clinic_reception.patients p where p.id = v.patient_id;
  select coalesce(jsonb_agg(jsonb_build_object('no', x.n, 'service', x.description, 'doctor', x.doctor, 'department', x.department, 'specialty', x.specialty,
           'price', x.amount + x.discount, 'discount', x.discount, 'net', x.amount, 'insurer', x.payer_amount) order by x.n), '[]'::jsonb)
    into lines from (
      select row_number() over (order by i.created_at, i.invoice_no) n, i.description, i.amount, i.payer_amount,
             coalesce(round(o.price * o.quantity * o.discount / 100, 2), 0) discount, pr.name doctor, o.snapshot->>'department' department, pr.department specialty
      from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id left join clinic_reception.providers pr on pr.id = o.provider_id
      where i.visit_id = v.id) x;
  select coalesce(jsonb_agg(jsonb_build_object('receipt_no', y.receipt_no, 'method', y.method, 'reference', case when y.method = 'cash' then null else trim(y.reference) end,
           'amount', y.amount, 'at', y.created_at, 'proof', y.proof_path is not null, 'note', y.note, 'total', y.total, 'visits', y.visits) order by y.created_at), '[]'::jsonb)
    into pays from (
      select p.receipt_no, p.method, p.reference, p.proof_path, p.created_at, sum(a.amount) amount, p.note, p.amount total,
             (select count(distinct coalesce(i2.visit_id, i2.id)) from clinic_reception.allocations a2
                join clinic_reception.invoices i2 on i2.id = a2.invoice_id where a2.payment_id = p.id) visits
      from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id and i.visit_id = v.id
      join clinic_reception.payments p on p.id = a.payment_id
      group by p.id, p.receipt_no, p.method, p.reference, p.proof_path, p.created_at, p.note, p.amount) y;
  select coalesce(sum(i.amount), 0) amount, coalesce(sum(i.payer_amount), 0) insurer, coalesce(sum(clinic_reception.due(i.id)), 0) due,
         coalesce(sum((select coalesce(sum(a.amount), 0) from clinic_reception.allocations a where a.invoice_id = i.id)), 0) paid
    into tot from clinic_reception.invoices i where i.visit_id = v.id;
  return jsonb_build_object('invoice_no', v.invoice_no, 'visit_id', v.id, 'service_date', (v.opened_at at time zone 'Africa/Cairo')::date,
    'patient', jsonb_build_object('name', pt.name, 'file_no', pt.file_no, 'phone', pt.phone),
    'lines', lines, 'payments', pays,
    'totals', jsonb_build_object('net', tot.amount, 'insurer', tot.insurer, 'paid', tot.paid, 'due', tot.due),
    'printed_by', (select coalesce(nullif(trim(a.name), ''), 'موظف') from public.admins a where a.id = me), 'printed_at', now());
end $function$
