-- «من ماسا» على كارت الحجز (owner 2026-12-15 «ابدأ عرض مبلغ وخصم ماسا جنب الموعد», via main chat 9). A booking made directly in Masa
-- comes over two separate feeds: the booking mirror (masa_import → masa_bookings → external_bookings → appointment) carries no money,
-- and the payments feed (masa_payments_import → clinic_finance.masa_invoices / masa_receipts / masa_receipt_lines) carries the price,
-- the discount and what was paid, keyed by the same official_booking_id. Until now that money was seen by finance only.
-- public.clinic_reception_masa_money(workspace, from, to) — READ ONLY, clinic_reception.access(ws, 'view'), live workspace only
-- (anything else → empty list). One item per Masa booking (or per receipt without a booking) whose invoice or receipt day is in the
-- period: the dashboard appointment it became (null when Masa's booking was skipped / day-only / not mirrored), the doctor, Masa's
-- invoice (price, discount, net, paid, remaining, insurance) when one came, the receipts (number, time, total, methods) — a receipt
-- without an invoice still shows what was paid. money_scope() = 'none' → the same items with every amount removed (money_hidden).
-- A payment whose own Masa booking has no appointment here (skipped / day-only) also lists 'same_day': the same patient's dashboard
-- appointments that day (clinic_reception.masa_money_same_day — via the payment's external row or the other Masa bookings of the same
-- Masa file); the screen puts the line on that card only when there is exactly one.
-- Nothing is posted, written or sent: display only. Nothing removed. Rollback: drop the two functions.
-- Live dry-run: tests/masa-money-on-card-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.masa_invoices') is null or to_regclass('clinic_finance.masa_receipts') is null
     or to_regclass('clinic_finance.masa_receipt_lines') is null or to_regclass('clinic_reception.external_bookings') is null
     or to_regprocedure('public.money_scope()') is null then raise exception 'مكونات ماسا أو الحسابات ناقصة'; end if;
  if to_regprocedure('public.clinic_reception_masa_money(uuid,date,date)') is not null or to_regprocedure('clinic_reception.masa_money_same_day(uuid,text,text,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.masa_money_same_day(p_workspace uuid, p_booking text, p_file text, p_day date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  -- the same patient's dashboard appointments that day, for a Masa payment whose own booking has no appointment here: the patient comes
  -- from the payment's own external row (reception / archive patient) or from the other Masa bookings of the same Masa file
  with ext as (
    select e.* from clinic_reception.external_bookings e
     where e.source = 'masa' and (e.official_booking_id = p_booking
        or (p_file is not null and e.official_booking_id in (select i.official_booking_id from clinic_finance.masa_invoices i where i.masa_patient_id = p_file
                                                             union select r.official_booking_id from clinic_finance.masa_receipts r where r.masa_patient_id = p_file)))),
  pats as (
    select ext.reception_patient_id pid from ext where ext.reception_patient_id is not null
    union select a.patient_id from ext join clinic_reception.appointments a on a.id = ext.appointment_id
    union select p.id from ext join clinic_reception.patients p on p.workspace_id = p_workspace and p.patient_id in (ext.public_patient_id, ext.candidate_patient_id))
  select coalesce(jsonb_agg(jsonb_build_object('appointment_id', a.id, 'starts_at', a.starts_at, 'status', a.status,
           'doctor', (select pr.name from clinic_reception.providers pr where pr.id = a.provider_id)) order by a.starts_at), '[]'::jsonb)
    from clinic_reception.appointments a
   where a.workspace_id = p_workspace and a.patient_id in (select pid from pats) and a.status not in ('cancelled')
     and (a.starts_at at time zone 'Africa/Cairo')::date = p_day
$$;
revoke all on function clinic_reception.masa_money_same_day(uuid, text, text, date) from public, anon, authenticated;

create function public.clinic_reception_masa_money(p_workspace uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; money boolean; items jsonb;
begin
  me := clinic_reception.access(p_workspace, 'view');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة صحيحة (شهرين بالكتير)'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then
    return jsonb_build_object('items', '[]'::jsonb, 'money_hidden', false);
  end if;
  money := public.money_scope() <> 'none';
  with inv as (
    select i.* from clinic_finance.masa_invoices i where not i.is_deleted and i.day between p_from and p_to),
  rec as (
    select r.*, coalesce((select sum(l.amount) from clinic_finance.masa_receipt_lines l where l.masa_receipt_id = r.masa_receipt_id), r.total_paid) amount,
           (select jsonb_agg(jsonb_build_object('method', coalesce(pt.method, 'other'), 'label', coalesce(pt.name, 'غير معروف'), 'amount', l.amount) order by l.id)
              from clinic_finance.masa_receipt_lines l left join clinic_finance.masa_payment_types pt on pt.id = l.payment_type_id
             where l.masa_receipt_id = r.masa_receipt_id) lines
      from clinic_finance.masa_receipts r
     where not r.is_deleted and (r.day between p_from and p_to
           or r.masa_invoice_id in (select masa_invoice_id from inv) or r.official_booking_id in (select official_booking_id from inv where official_booking_id is not null))),
  keys as (
    select coalesce(official_booking_id, 'inv:' || masa_invoice_id) k from inv
    union select coalesce(official_booking_id, (select 'inv:' || masa_invoice_id from inv where inv.masa_invoice_id = rec.masa_invoice_id), 'rec:' || masa_receipt_id) from rec),
  it as (
    select k.k,
      (select row_to_json(i)::jsonb from inv i where coalesce(i.official_booking_id, 'inv:' || i.masa_invoice_id) = k.k order by i.invoice_at desc nulls last limit 1) i,
      (select jsonb_agg(jsonb_build_object('receipt_no', r.receipt_no, 'paid_at', r.paid_at, 'day', r.day, 'amount', r.amount, 'lines', coalesce(r.lines, '[]'::jsonb),
                                           'masa_patient_id', r.masa_patient_id, 'patient_name', r.patient_name) order by r.paid_at)
         from rec r where coalesce(r.official_booking_id, (select 'inv:' || i2.masa_invoice_id from inv i2 where i2.masa_invoice_id = r.masa_invoice_id), 'rec:' || r.masa_receipt_id) = k.k) rs
      from keys k),
  full_ as (
    select it.k, it.i, it.rs,
      (select e.appointment_id from clinic_reception.external_bookings e where e.source = 'masa' and e.official_booking_id = it.k and e.appointment_id is not null limit 1) appointment_id,
      (select jsonb_build_object('state', e.state, 'reason', e.reason, 'day', e.day, 'day_only', e.day_only) from clinic_reception.external_bookings e
        where e.source = 'masa' and e.official_booking_id = it.k order by e.updated_at desc limit 1) ext,
      coalesce((it.i->>'masa_doctor_id')::int, (select m.masa_doctor_id from clinic_reception.masa_bookings m where m.official_booking_id = it.k)) masa_doctor_id
      from it)
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'official_booking_id', case when f.k ~ '^(inv|rec):' then null else f.k end,
      'appointment_id', f.appointment_id,
      'same_day', case when f.appointment_id is null and coalesce(f.i->>'day', f.rs->0->>'day') is not null then
        nullif(clinic_reception.masa_money_same_day(p_workspace, case when f.k ~ '^(inv|rec):' then null else f.k end,
          coalesce(f.i->>'masa_patient_id', f.rs->0->>'masa_patient_id'), coalesce(f.i->>'day', f.rs->0->>'day')::date), '[]'::jsonb) end,
      'booking', f.ext,
      'day', coalesce(f.i->>'day', f.rs->0->>'day'),
      'doctor', (select coalesce(p.name, l.masa_name) from clinic_reception.masa_doctor_links l left join clinic_reception.providers p on p.id = l.provider_id where l.masa_doctor_id = f.masa_doctor_id),
      'masa_patient_id', coalesce(f.i->>'masa_patient_id', f.rs->0->>'masa_patient_id'),
      'patient_name', coalesce(f.i->>'patient_name', f.rs->0->>'patient_name'),
      'invoice', case when f.i is null then null else jsonb_build_object('invoice_no', f.i->>'invoice_no',
          'price', case when money then (f.i->>'required_amount')::numeric end, 'discount', case when money then (f.i->>'discount')::numeric end,
          'net', case when money then (f.i->>'net_amount')::numeric end, 'paid', case when money then (f.i->>'paid_amount')::numeric end,
          'remaining', case when money then (f.i->>'remaining_amount')::numeric end,
          'insured', (f.i->>'is_insured')::boolean, 'insurance_name', f.i->>'insurance_name') end,
      'receipts', (select jsonb_agg(case when money then r else (r - 'amount') || jsonb_build_object('lines',
                     (select coalesce(jsonb_agg(x - 'amount'), '[]'::jsonb) from jsonb_array_elements(r->'lines') x)) end)
                     from jsonb_array_elements(coalesce(f.rs, '[]'::jsonb)) r),
      'paid_total', case when money then (select sum((r->>'amount')::numeric) from jsonb_array_elements(coalesce(f.rs, '[]'::jsonb)) r) end
    )) order by coalesce(f.i->>'day', f.rs->0->>'day'), f.k), '[]'::jsonb) into items
    from full_ f;
  return jsonb_build_object('items', items, 'money_hidden', not money, 'from', p_from, 'to', p_to);
end $$;
revoke all on function public.clinic_reception_masa_money(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_masa_money(uuid, date, date) to authenticated;
notify pgrst, 'reload schema';
commit;
