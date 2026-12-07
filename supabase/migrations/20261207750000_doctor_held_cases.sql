-- «حساب الطبيب» explains every number (owner 2026-12-07 via main chat 7; Dr. Dina: the desk said 1,540, the accounting dues 2,000 / 2,040,
-- and «محجوز 500» could not be opened). Live reads (main chat 7): balance 2,040 = fees 9,015 − payouts 6,975; RX-189 (fee 500) was paid on
-- 1 Dec and voided on 2 Dec (service_void_doctor −500) → 500 paid on a case that no longer exists. The desk cap (balance − held) is RIGHT
-- and is NOT changed; the screens now say why. READ-ONLY everywhere, no posting / request / approval / limit changes:
--   * public.clinic_reception_doctor_payout 'detail' ADDS
--       held_cases[]     — the cases behind «held» (the same lines clinic_finance.desk_held sums; reception: RX, date, fee, patient owes,
--                          insurer, reason «المريض لسه ما دفعش» / «مستني شركة التأمين» / both; accounting invoices not fully paid);
--       overpaid_cases[] + overpaid_total — reception cases paid to the doctor in an approved payout and voided after it: RX, case, paid,
--                          paid_at (the payout), fee now, overpaid, voided_at, reason (the void request's reason, null if none);
--       not_today[]      — payable cases the cap leaves out today (all or part): RX, date, case, left_out, reason;
--       limit            — balance, held, finance fees, cap (= what the desk pays now).
--   * clinic_finance.doctor_dues (→ public.clinic_finance_doctor_dues, the accounting screen) ADDS overpaid_cases[] / overpaid_total, and
--     dues.available_now uses the same held as the desk (reception held included): least(previous, balance − desk_held − pending payouts).
--     dues.available_now_before keeps the previous figure. Lines / statuses / selectable are unchanged.
-- Rename-wraps; previous bodies kept as clinic_finance.doctor_payout_before_held_cases / clinic_finance.doctor_dues_before_overpaid
-- (revoked from public / anon / authenticated). Nothing removed.
-- Rollback: supabase/rollbacks/20261207750000_doctor_held_cases.rollback.sql
-- Live dry-run (rolled back): tests/doctor-held-cases-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.rx_dues(text)') is null
     or to_regprocedure('clinic_finance.desk_held(text)') is null or to_regprocedure('clinic_finance.desk_payable(text)') is null
     or to_regprocedure('clinic_finance.doctor_dues(text,date,date)') is null or to_regprocedure('clinic_finance.doctor_balance(text)') is null then
    raise exception 'مكونات حساب الطبيب غير موجودة'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)') is not null
     or to_regprocedure('clinic_finance.doctor_dues_before_overpaid(text,date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the cases behind clinic_finance.desk_held(p_doctor), one row per invoice
create function clinic_finance.desk_held_cases(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x order by x->>'created_at'), '[]'::jsonb) from (
    select jsonb_build_object('invoice_id', i.id, 'source', 'finance', 'reference', i.reference, 'created_at', i.created_at, 'fee', f.fee,
             'case', i.description, 'service', i.description, 'patient_open', null, 'insurer_open', null, 'insurer', null,
             'reason', 'الفاتورة لسه ما اتدفعتش بالكامل') x
      from (select a.invoice_id, sum(a.delta) fee from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor group by a.invoice_id having sum(a.delta) > 0) f
      join clinic_finance.invoices i on i.id = f.invoice_id and not i.voided
     where not clinic_finance.invoice_fully_paid(i.id)
    union all
    select jsonb_build_object('invoice_id', q.invoice_id, 'source', 'reception', 'reference', q.reference, 'created_at', q.created_at, 'fee', q.fee,
             'case', q.patient_ref, 'service', q.service, 'patient_open', q.patient_open, 'insurer_open', q.insurer_open, 'insurer', q.insurer,
             'reason', case when q.patient_open > 0 and q.insurer_open > 0 then 'المريض لسه ما دفعش ومستني شركة التأمين'
                            when q.insurer_open > 0 then 'مستني شركة التأمين' else 'المريض لسه ما دفعش' end)
      from clinic_finance.rx_dues(p_doctor) q where not q.paid) t
$$;
revoke all on function clinic_finance.desk_held_cases(text) from public, anon, authenticated;

-- reception cases paid to the doctor in an approved payout, then voided (fee now < what was paid)
create function clinic_finance.desk_overpaid_cases(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', x.inv, 'reference', 'RX-' || i.invoice_no, 'created_at', i.created_at,
           'case', (select pt.name || coalesce(' — ' || pt.file_no, '') from clinic_reception.patients pt where pt.id = i.patient_id),
           'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.description),
           'paid', x.paid, 'fee_now', greatest(x.fee_now, 0), 'overpaid', x.paid - greatest(x.fee_now, 0), 'voided_at', v.at,
           'paid_at', x.paid_at, 'reason', v.reason) order by v.at nulls last, i.created_at), '[]'::jsonb)
  from (select k.rx_invoice_id inv, sum(k.fee) paid, max(q.created_at) paid_at,
               coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id and p.doctor_key = p_doctor
                          where j.dimensions->>'invoice_id' = k.rx_invoice_id::text), 0) fee_now
          from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status = 'approved'
         where k.doctor_key = p_doctor group by k.rx_invoice_id) x
  join clinic_reception.invoices i on i.id = x.inv
  left join lateral (select j.created_at at, (select r.reason from clinic_reception.requests r where r.id::text = j.dimensions->>'request_id') reason
                       from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' and l.debit > 0
                      where j.dimensions->>'invoice_id' = x.inv::text order by j.created_at desc limit 1) v on true
  where x.paid - greatest(x.fee_now, 0) > 0
$$;
revoke all on function clinic_finance.desk_overpaid_cases(text) from public, anon, authenticated;

-- payable reception cases the desk cap leaves out today (all or part)
create function clinic_finance.desk_not_today(p_doctor text) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', q.invoice_id, 'reference', q.reference, 'created_at', q.created_at, 'case', q.patient_ref,
           'service', q.service, 'fee', q.left_fee, 'in_today', coalesce(d.fee, 0), 'left_out', q.left_fee - coalesce(d.fee, 0),
           'reason', 'الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح') order by q.created_at), '[]'::jsonb)
  from clinic_finance.rx_dues(p_doctor) q
  left join (select x.invoice_id, sum(x.fee) fee from clinic_finance.desk_payable(p_doctor) x where x.src = 'reception' group by 1) d on d.invoice_id = q.invoice_id
  where q.paid and q.left_fee > 0 and q.left_fee - coalesce(d.fee, 0) > 0
$$;
revoke all on function clinic_finance.desk_not_today(text) from public, anon, authenticated;

alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_held_cases;
alter function public.doctor_payout_before_held_cases(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_held_cases(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb; k text;
begin
  out := clinic_finance.doctor_payout_before_held_cases(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    begin
      select pr.doctor_key into k from clinic_reception.providers pr where pr.id = nullif(p_payload->>'provider_id', '')::uuid;
    exception when others then k := null; end;
    if k is null then
      out := out || jsonb_build_object('held_cases', '[]'::jsonb, 'overpaid_cases', '[]'::jsonb, 'overpaid_total', 0, 'not_today', '[]'::jsonb);
    else
      out := out || jsonb_build_object('held_cases', clinic_finance.desk_held_cases(k), 'overpaid_cases', clinic_finance.desk_overpaid_cases(k),
               'not_today', clinic_finance.desk_not_today(k),
               'limit', jsonb_build_object('balance', clinic_finance.doctor_balance(k), 'held', clinic_finance.desk_held(k),
                 'finance', coalesce((select sum(x.fee) from clinic_finance.desk_payable(k) x where x.src = 'finance'), 0),
                 'cap', greatest(0, clinic_finance.doctor_balance(k) - clinic_finance.desk_held(k))));
      out := out || jsonb_build_object('overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(out->'overpaid_cases') e), 0));
    end if;
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

-- the accounting dues: the same overpaid cases, and «يتصرف له دلوقتي» with the same held as the desk (reception held included)
alter function clinic_finance.doctor_dues(text, date, date) rename to doctor_dues_before_overpaid;
revoke all on function clinic_finance.doctor_dues_before_overpaid(text, date, date) from public, anon, authenticated;
create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d jsonb; ov jsonb; du jsonb; cap numeric;
begin
  d := clinic_finance.doctor_dues_before_overpaid(p_doctor, p_from, p_to);   -- access check + every line as before
  if jsonb_typeof(d) <> 'object' then return d; end if;
  ov := clinic_finance.desk_overpaid_cases(p_doctor);
  d := d || jsonb_build_object('overpaid_cases', ov, 'overpaid_total', coalesce((select sum((e->>'overpaid')::numeric) from jsonb_array_elements(ov) e), 0));
  du := coalesce(d->'dues', '{}'::jsonb);
  if du ? 'available_now' then
    cap := greatest(0, clinic_finance.doctor_balance(p_doctor) - clinic_finance.desk_held(p_doctor) - coalesce((du->>'pending_payouts')::numeric, 0));
    d := d || jsonb_build_object('dues', du || jsonb_build_object('available_now_before', du->'available_now',
           'available_now', least((du->>'available_now')::numeric, cap), 'held_all', clinic_finance.desk_held(p_doctor)));
  end if;
  return d;
end $$;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;
