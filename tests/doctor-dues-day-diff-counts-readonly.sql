-- READ-ONLY (begin … rollback; nothing written but temp tables). Doctor dues: which RX cases does the «حساب الطبيب» screen date on a
-- different work day than the ledger rule?
--   screen day  = clinic_finance.workday_case(invoice)->>'work_day'          (20261207740000: the shift open when the invoice was made)
--   ledger day  = clinic_finance.work_day(visits.opened_at, invoices.created_at)   (20261214240000: arrival day, ≤ max_back_days, else done day)
-- Cases = reception invoices whose order carries a doctor fee (orders.doctor_fee > 0).
-- Buckets by clinic_finance.desk_payout_rx → doctor_payouts.status: paid (approved) / requested (pending) / not requested (none or other).
-- Output: (a) RX-424 / RX-425 rows; (b) counts + summed doctor_fee per bucket. No names, ids cut to 8 characters.
begin;
set local statement_timeout = '120s';
create temp table dd(id uuid primary key, ref text, fee numeric, screen_day date, ledger_day date, arrived date, done date, bucket text, payout text) on commit drop;
insert into dd
select i.id, 'RX-' || i.invoice_no::text, o.doctor_fee,
       nullif(clinic_finance.workday_case(i.id)->>'work_day', '')::date,
       clinic_finance.work_day(v.opened_at, i.created_at),
       clinic_reception.business_day(v.opened_at), clinic_reception.business_day(i.created_at),
       coalesce((select case when bool_or(q.status = 'approved') then 'paid' when bool_or(q.status = 'pending') then 'requested' end
                   from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id where x.rx_invoice_id = i.id), 'not requested'),
       (select string_agg(left(q.id::text, 8) || ':' || q.status, ',') from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id where x.rx_invoice_id = i.id)
  from clinic_reception.invoices i
  join clinic_reception.orders o on o.id = i.order_id
  left join clinic_reception.visits v on v.id = i.visit_id
 where o.doctor_fee > 0;

select 'a ' || ref as part, 'fee=' || fee || ' · screen=' || coalesce(screen_day::text, '-') || ' · ledger=' || coalesce(ledger_day::text, '-')
       || ' · arrived=' || coalesce(arrived::text, '-') || ' · done=' || coalesce(done::text, '-') || ' · ' || bucket || coalesce(' (' || payout || ')', '') as detail
  from dd where ref in ('RX-424', 'RX-425')
union all
select 'b ' || bucket, count(*) || ' cases with screen day ≠ ledger day · doctor_fee ' || coalesce(sum(fee), 0)
       || ' · of all ' || bucket || ': ' || (select count(*) from dd d2 where d2.bucket = d.bucket)
  from dd d where screen_day is distinct from ledger_day group by bucket
union all
select 'c total', count(*) filter (where screen_day is distinct from ledger_day) || ' of ' || count(*) || ' RX cases differ · doctor_fee '
       || coalesce(sum(fee) filter (where screen_day is distinct from ledger_day), 0) from dd
order by 1;
rollback;
