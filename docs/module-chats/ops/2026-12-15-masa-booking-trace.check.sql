-- READ-ONLY trace (ends in ROLLBACK; the only write is the session temp table) — a neurology consult booked directly in Masa on
-- 2026-12-14 (Masa file 12648, serial 4144, 1000 − 300 = 700 cash). Prints NO names and NO phones: ids, times, amounts only.
--   1. the Masa invoice(s) / receipt(s) of that file or that serial (payments feed → clinic_finance.masa_*), with discount and payer;
--   2. their official_booking_id → the booking mirror (clinic_reception.masa_bookings: method / source kind / needed service)
--      → external_bookings (state, reason) → the reception appointment (status, source, discount fields);
--   3. the Masa patient card (clinic_reception.masa_patients): membership no / price list / discount % present or not.
begin;
set local statement_timeout = '60s';
create temp table t(n serial, k text, v text) on commit drop;
insert into t(k, v)
select '1 invoice', jsonb_build_object('masa_invoice_id', i.masa_invoice_id, 'invoice_no', i.invoice_no, 'at', to_char(i.invoice_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'),
  'booking', i.official_booking_id, 'doctor', i.masa_doctor_id, 'required', i.required_amount, 'discount', i.discount, 'net', i.net_amount, 'paid', i.paid_amount,
  'insured', i.is_insured, 'insurance_id', i.insurance_id, 'insurance_name', i.insurance_name, 'deleted', i.is_deleted, 'file', i.masa_patient_id)::text
  from clinic_finance.masa_invoices i
 where i.day between date '2026-12-13' and date '2026-12-15' and (i.masa_patient_id = '12648' or i.invoice_no = '4144' or (i.required_amount = 1000 and i.discount = 300));
insert into t(k, v)
select '1 receipt', jsonb_build_object('masa_receipt_id', r.masa_receipt_id, 'receipt_no', r.receipt_no, 'at', to_char(r.paid_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'),
  'booking', r.official_booking_id, 'invoice', r.masa_invoice_id, 'file', r.masa_patient_id, 'deleted', r.is_deleted,
  'lines', (select jsonb_agg(jsonb_build_object('type', coalesce(pt.name, l.payment_type_id::text), 'amount', l.amount)) from clinic_finance.masa_receipt_lines l
            left join clinic_finance.masa_payment_types pt on pt.id = l.payment_type_id where l.masa_receipt_id = r.masa_receipt_id))::text
  from clinic_finance.masa_receipts r
 where r.day between date '2026-12-13' and date '2026-12-15' and (r.masa_patient_id = '12648' or r.receipt_no = '4144'
       or r.masa_invoice_id in (select masa_invoice_id from clinic_finance.masa_invoices where masa_patient_id = '12648' or invoice_no = '4144'));
insert into t(k, v)
select '2 booking mirror', jsonb_build_object('booking', m.official_booking_id, 'doctor', m.masa_doctor_id, 'starts', to_char(m.starts_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'),
  'status', m.status, 'day_only', m.day_only, 'method_id', m.booking_method_id, 'method', m.booking_method, 'source_kind', m.source_kind,
  'needed_service', m.needed_service, 'imported', to_char(m.created_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'))::text
  from clinic_reception.masa_bookings m
 where m.official_booking_id in (select official_booking_id from clinic_finance.masa_invoices where masa_patient_id = '12648' or invoice_no = '4144'
                                 union select official_booking_id from clinic_finance.masa_receipts where masa_patient_id = '12648' or receipt_no = '4144');
insert into t(k, v)
select '2 external → appointment', jsonb_build_object('state', e.state, 'review', e.review_kind, 'reason', e.reason, 'ext_status', e.ext_status,
  'appointment', e.appointment_id, 'appt_status', a.status, 'appt_source', a.source, 'appt_evidence', a.source_evidence,
  'appt_extras', (to_jsonb(a) - 'id' - 'workspace_id' - 'patient_id' - 'provider_id' - 'service_id' - 'created_by' - 'notes') - array(select k from jsonb_object_keys(to_jsonb(a)) k where k ~ '(name|phone)'))::text
  from clinic_reception.external_bookings e left join clinic_reception.appointments a on a.id = e.appointment_id
 where e.source = 'masa' and e.official_booking_id in (select official_booking_id from clinic_finance.masa_invoices where masa_patient_id = '12648' or invoice_no = '4144'
                                                       union select official_booking_id from clinic_finance.masa_receipts where masa_patient_id = '12648' or receipt_no = '4144');
insert into t(k, v)
select '3 masa patient card', jsonb_build_object('source', p.source, 'file', p.masa_patient_id, 'membership_no_set', p.membership_no is not null,
  'membership_start', p.membership_start, 'membership_end', p.membership_end, 'price_list_id', p.price_list_id, 'discount_percent', p.discount_percent,
  'insurance_id', p.insurance_id, 'insurance_name', p.insurance_name, 'linked_to_archive_file', p.patient_id is not null)::text
  from clinic_reception.masa_patients p where p.masa_patient_id = '12648';
insert into t(k, v) select 'counts', 'invoices ' || (select count(*) from t where k = '1 invoice') || ' · receipts ' || (select count(*) from t where k = '1 receipt')
  || ' · mirror ' || (select count(*) from t where k = '2 booking mirror') || ' · appointments ' || (select count(*) from t where k = '2 external → appointment');
select n, k, v from t order by n;
rollback;
