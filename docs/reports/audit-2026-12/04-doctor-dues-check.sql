-- Fix 3 (doctor_dues) — read-only. Break the "balance" of every doctor into its sources so period vs balance can be reconciled.
-- Live workspace reception journal (accounts 2120 / 1194) before / inside / after the period, legacy finance part, and finance payouts.
with k as (select distinct p.doctor_key, p.name from clinic_reception.providers p join clinic_reception.workspaces w on w.id=p.workspace_id and w.mode='live' where p.doctor_key is not null),
j as (select p.doctor_key, l.account, j.source, (j.created_at at time zone 'Africa/Cairo')::date d, l.credit, l.debit from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.account in ('2120','1194') join clinic_reception.workspaces w on w.id=j.workspace_id and w.mode='live' join clinic_reception.providers p on p.id=nullif(j.dimensions->>'provider_id','')::uuid and p.workspace_id=w.id)
select k.name, k.doctor_key, clinic_finance.legacy_doctor_balance(k.doctor_key) legacy_part,
 (select coalesce(sum(credit-debit),0) from j where j.doctor_key=k.doctor_key and d < date '2026-11-01') rec_before,
 (select coalesce(sum(credit-debit),0) from j where j.doctor_key=k.doctor_key and d between date '2026-11-01' and date '2026-12-05') rec_in,
 (select coalesce(sum(credit-debit),0) from j where j.doctor_key=k.doctor_key and d > date '2026-12-05') rec_after,
 (select coalesce(sum(credit-debit),0) from j where j.doctor_key=k.doctor_key and account='1194') acc_1194,
 (select coalesce(sum(debit),0) from j where j.doctor_key=k.doctor_key and source='doctor_payout' and d between date '2026-11-01' and date '2026-12-05') rec_payout_in,
 (select coalesce(sum(gross),0) from clinic_finance.doctor_payouts q where q.doctor_key=k.doctor_key and q.status='approved' and (q.created_at at time zone 'Africa/Cairo')::date between date '2026-11-01' and date '2026-12-05') fin_payout_in,
 clinic_finance.doctor_balance(k.doctor_key) balance
from k order by k.name;
-- Are finance payouts also posted to the reception journal (double count risk in "paid")?
select q.id, q.doctor_key, q.gross, q.status, q.created_at, exists(select 1 from clinic_reception.journal j where j.source='doctor_payout' and j.source_id=q.id) in_reception_journal from clinic_finance.doctor_payouts q where q.created_at >= date '2026-11-01' order by q.created_at limit 40;
select j.source, count(*), sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.account='2120' where j.created_at >= date '2026-11-01' and l.debit>0 group by 1;
