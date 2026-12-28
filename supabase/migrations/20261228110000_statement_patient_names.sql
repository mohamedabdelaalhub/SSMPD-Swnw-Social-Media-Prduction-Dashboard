-- «كشف الخزينة» / «كشف حساب»: the patient on every row that is a patient's money (request 84: «اسم المريض و الطبيب و الخدمة مش موجودين»).
-- Why they were empty: clinic_finance.statement_entry_details named a row only when its journal line is a collection on an invoice or carries an
-- invoice. Money kept as the patient's credit ('patient_credit'), a refund ('refund', 'arrival_void'), a corrected receipt ('receipt_amount_fix',
-- 'method_fix') and a booking deposit ('advance_*') carry the patient, the receipt or the booking instead, and were never looked up.
-- Now: patient name on all of them, and doctor / department / service where the money is tied to a visit, a service or a booking. A receipt from
-- before 20261224340000 that paid no invoice has no visit written on it: patient only, the rest stays «—» (never a guess).
-- The answer of before is kept and only what it left empty is filled. Read only: no entry, balance, total, payment method, right or role changes; names
-- still come only for money_scope() = 'all'. Excel, CSV and the print show the same rows, so they follow.
-- Rollback: supabase/rollbacks/20261228110000_statement_patient_names.rollback.sql - live dry-run: tests/statement-patient-names-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.statement_entry_patient(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.statement_entry_details(uuid)') is null then raise exception 'طبّق تفاصيل كشف الخزينة (20261201230000) الأول'; end if;
  if to_regclass('clinic_reception.payment_visits') is null or to_regclass('clinic_reception.credit_uses') is null then raise exception 'طبّق كل دفعة لفاتورتها (20261224340000) الأول'; end if;
  if to_regclass('clinic_reception.cancel_refunds') is null then raise exception 'طبّق إلغاء واسترداد الأول'; end if;
end $$;

-- the people of a list of orders (same names, same join as clinic_finance.statement_invoice_people)
create function clinic_finance.statement_orders_people(p_orders uuid[]) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from clinic_reception.orders od where od.id = any(p_orders))
  select jsonb_strip_nulls(jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id)))
$$;
revoke all on function clinic_finance.statement_orders_people(uuid[]) from public, anon, authenticated;

-- the people of a visit: its services; none left = what was booked; a visit without a booking = the services that were cancelled
create function clinic_finance.statement_visit_people(p_visit uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ids uuid[]; r jsonb;
begin
  if p_visit is null then return '{}'::jsonb; end if;
  select array_agg(id) into ids from clinic_reception.orders where visit_id = p_visit and status <> 'cancelled';
  if ids is not null then return clinic_finance.statement_orders_people(ids); end if;
  select jsonb_strip_nulls(jsonb_build_object('doctor_names', pr.name, 'service_names', sv.name, 'department_names', coalesce(sv.department, pr.department))) into r
    from clinic_reception.visits v join clinic_reception.appointments ap on ap.id = v.appointment_id
    left join clinic_reception.providers pr on pr.id = ap.provider_id left join clinic_reception.services sv on sv.id = ap.service_id where v.id = p_visit;
  if coalesce(r, '{}'::jsonb) <> '{}'::jsonb then return r; end if;
  select array_agg(id) into ids from clinic_reception.orders where visit_id = p_visit;
  return clinic_finance.statement_orders_people(ids);
end $$;
revoke all on function clinic_finance.statement_visit_people(uuid) from public, anon, authenticated;

-- the people of a receipt: the visit it was taken for, else the invoices it paid (straight, or later from the patient's credit), else nobody: never a guess
create function clinic_finance.statement_payment_people(p_payment uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid; ids uuid[];
begin
  if p_payment is null then return '{}'::jsonb; end if;
  select visit_id into vis from clinic_reception.payment_visits where payment_id = p_payment;
  if vis is not null then return clinic_finance.statement_visit_people(vis); end if;
  with inv as (select a.invoice_id id from clinic_reception.allocations a where a.payment_id = p_payment
               union select a.invoice_id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id where u.payment_id = p_payment)
  select array_agg(distinct od.id) into ids from inv join clinic_reception.invoices i on i.id = inv.id
    join clinic_reception.orders od on od.id = i.order_id or (i.order_id is null and od.visit_id = i.visit_id and od.status <> 'cancelled');
  return clinic_finance.statement_orders_people(ids);
end $$;
revoke all on function clinic_finance.statement_payment_people(uuid) from public, anon, authenticated;

-- one entry about a patient's money that no invoice names: patient, and doctor / department / service where the money is tied to a visit or a booking.
-- null = the entry is not about a patient (expense, transfer, doctor's payment ...)
create function clinic_finance.statement_entry_patient(p_entry uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare src text; sid uuid; j record; pay uuid; pat text; r jsonb; d jsonb;
  is_id constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
  select source, source_id into src, sid from clinic_finance.entries where id = p_entry;
  -- a deposit of a booking (clinic_finance.advances): the booking has the names
  if src in ('advance_receipt', 'advance_verified', 'advance_opening', 'advance_refund', 'advance_allocation') then
    select jsonb_strip_nulls(jsonb_build_object('patient_name', nullif(btrim(b.customer_name), ''), 'doctor_names', nullif(btrim(b.doctor_name), ''),
             'service_names', nullif(btrim(b.needed_service), ''), 'department_names', nullif(btrim(b.specialty_name), ''))) into r
      from clinic_finance.advances a join public.customer_bookings b on b.id = a.booking_id
     where a.id = case when src in ('advance_refund', 'advance_allocation') then (select u.advance_id from clinic_finance.advance_uses u where u.id = sid) else sid end;
    return nullif(r, '{}'::jsonb);
  end if;
  if src is null or src not like 'reception\_%' then return null; end if;
  select jr.source, jr.source_id, coalesce(jr.dimensions, '{}'::jsonb) dims into j from clinic_reception.journal jr where jr.id = sid;
  if not found then return null; end if;
  d := j.dims;
  pay := case when j.source in ('patient_credit', 'invoice_payment', 'package_payment') then j.source_id when d ->> 'payment_id' ~ is_id then (d ->> 'payment_id')::uuid end;
  select pt.name into pat from clinic_reception.patients pt
   where pt.id = case when d ->> 'patient_id' ~ is_id then (d ->> 'patient_id')::uuid else (select p.patient_id from clinic_reception.payments p where p.id = pay) end;
  if pat is null then return null; end if;
  -- the closest tie first: the services that were cancelled, the service, the visit, then the receipt itself
  if d ->> 'cancel_refund' ~ is_id then
    select clinic_finance.statement_orders_people(x.order_ids) into r from clinic_reception.cancel_refunds x where x.id = (d ->> 'cancel_refund')::uuid; end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb and d ->> 'order_id' ~ is_id then r := clinic_finance.statement_orders_people(array[(d ->> 'order_id')::uuid]); end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb and d ->> 'visit_id' ~ is_id then r := clinic_finance.statement_visit_people((d ->> 'visit_id')::uuid); end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb then r := clinic_finance.statement_payment_people(pay); end if;
  return jsonb_build_object('patient_name', pat) || coalesce(r, '{}'::jsonb);
end $$;
revoke all on function clinic_finance.statement_entry_patient(uuid) from public, anon, authenticated;

-- the statement asks this one: the answer of before, and only what it left empty is filled
alter function clinic_finance.statement_entry_details(uuid) rename to statement_entry_details_invoice;
create function clinic_finance.statement_entry_details(p_entry uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a jsonb := clinic_finance.statement_entry_details_invoice(p_entry); b jsonb; k text;
begin
  if a ->> 'patient_name' is not null and a ->> 'doctor_names' is not null and a ->> 'service_names' is not null and a ->> 'department_names' is not null then return a; end if;
  b := clinic_finance.statement_entry_patient(p_entry);
  if b is null then return a; end if;
  foreach k in array array['patient_name', 'doctor_names', 'service_names', 'department_names'] loop
    if a ->> k is null and b ->> k is not null then a := coalesce(a, '{}'::jsonb) || jsonb_build_object(k, b -> k); end if;
  end loop;
  return a;
end $$;
revoke all on function clinic_finance.statement_entry_details(uuid) from public, anon, authenticated;
-- since 20261216120000 a new function is born with service_role, and the one it replaces may have other rights: they stay exactly what they were
do $rights$
declare g record; o oid := 'clinic_finance.statement_entry_details_invoice(uuid)'::regprocedure; w oid := 'clinic_finance.statement_entry_details(uuid)'::regprocedure;
begin
  for g in select distinct x.grantee from pg_proc p cross join lateral aclexplode(p.proacl) x where p.oid = w and x.grantee <> p.proowner loop
    execute format('revoke all on function clinic_finance.statement_entry_details(uuid) from %s', case when g.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(g.grantee)) end);
  end loop;
  for g in select distinct x.grantee from pg_proc p cross join lateral aclexplode(p.proacl) x where p.oid = o and x.grantee <> p.proowner and x.grantee <> 0 loop
    execute format('grant execute on function clinic_finance.statement_entry_details(uuid) to %I', pg_get_userbyid(g.grantee));
  end loop;
end $rights$;

-- «تحصيلات غير نقدية»: a receipt that paid no invoice yet shows the doctor and service of the visit it was taken for
do $patch$
declare f regprocedure; d text; n int; a text[] := array[$a$(select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names$a$, $a$(select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names$a$];
  b text[] := array[$b$coalesce((select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'doctor_names') doctor_names$b$, $b$coalesce((select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'service_names') service_names$b$];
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
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
