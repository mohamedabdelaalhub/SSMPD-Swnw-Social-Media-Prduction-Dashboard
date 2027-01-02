-- READ ONLY. Services that are still standing, had a credit note after the patient paid, and whose referrer or nurse kept the full share (20270103301000 corrects nothing old). No names, no patients.
-- too_much = what the party holds on the order above its share after every note. Works with and without the two migrations.
with notes as (
  select j.workspace_id, j.dimensions->>'invoice_id' inv, sum(l.credit - l.debit) amount from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2150'
   where j.source = 'credit_note_credit' and not exists (select 1 from clinic_reception.requests q where q.id = j.source_id and (q.payload->>'scope' = 'materials' or q.payload#>>'{settlement,fee_policy}' = 'center')) group by 1, 2),
svc as (
  select o.id, i.id invoice_id, greatest(0, 1 - (coalesce(i.credit_amount, 0) + n.amount + coalesce((select sum(c.contractual) from clinic_reception.claims c where c.invoice_id = i.id), 0)) / i.amount) keep
    from notes n join clinic_reception.workspaces w on w.id = n.workspace_id and w.mode = 'live' join clinic_reception.invoices i on i.id::text = n.inv and i.kind = 'service' and i.amount > 0
    join clinic_reception.orders o on o.id = i.order_id and o.status = 'completed'),
held as (
  select s.id, s.keep, case when j.source like 'referral%' then 'referrer' when j.source in ('home_nurse_fee', 'home_nurse_adjust') then 'home nurse' else 'unit nurse' end party, j.dimensions->>'provider_id' provider,
         sum(l.credit - l.debit) amount, coalesce(sum(l.credit - l.debit) filter (where j.source in ('referral_fee', 'home_nurse_fee', 'home_unit_nurse_fee', 'home_nurse_retro') and l.account = '2120'), 0) booked
    from svc s join clinic_reception.journal j on (j.dimensions->>'order_id' = s.id::text or j.dimensions->>'invoice_id' = s.invoice_id::text or j.source_id = s.id)
                and (j.source like 'referral%' or j.source like 'home_nurse%' or j.source like 'home_unit_nurse%')
    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194') group by 1, 2, 3, 4),
total as (select count(*) notes_ from svc)
select t.notes_ services_with_a_paid_note, h.party, count(*) filter (where round(h.amount - h.booked * h.keep, 2) > 0) orders, coalesce(sum(round(h.amount - h.booked * h.keep, 2)) filter (where round(h.amount - h.booked * h.keep, 2) > 0), 0) too_much
  from total t left join held h on h.booked > 0 group by 1, 2 order by 2;
