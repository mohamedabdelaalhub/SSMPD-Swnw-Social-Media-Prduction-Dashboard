-- READ-ONLY. Facts for the «ورديات أبسط» design: counts, hours, amounts and roles only (no names, no phones, no register names).
begin transaction read only;
set local statement_timeout = '30s';
with s as (
  select sh.*, r.treasury_kind, a.role, a.active,
         exists (select 1 from clinic_finance.intermediate_registers i where i.register_id = r.id) as inter,
         clinic_finance.shift_cash(sh.id) as cash,
         clinic_reception.business_day(sh.opened_at) as bday,
         clinic_finance.has_pending_shift(sh.id) as pend_req
    from clinic_finance.shifts sh join clinic_finance.registers r on r.id = sh.register_id join public.admins a on a.id = sh.cashier_id
   where sh.status <> 'reviewed'),
h as (
  select 'colleague' as path, status, end_of_shift, amount, created_at, decided_at from clinic_finance.peer_handovers
  union all
  select 'main', status, null, amount, created_at, reviewed_at from clinic_finance.treasury_transfers),
o as (  -- the last 30 days of drawer shifts (main and intermediate excluded)
  select sh.*, exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                        where e.shift_id = sh.id and clinic_finance.is_cash_account(l.account)) as had_cash
    from clinic_finance.shifts sh join clinic_finance.registers r on r.id = sh.register_id
   where sh.opened_at > now() - interval '30 days' and r.treasury_kind = 'collection'
     and not exists (select 1 from clinic_finance.intermediate_registers i where i.register_id = r.id))
select jsonb_pretty(jsonb_build_object(
 '1_unreviewed_shifts', (select jsonb_agg(to_jsonb(x)) from (
    select case when is_main then 'main' when inter then 'intermediate' else 'drawer' end as kind,
           case when status = 'submitted' then 'closed_waiting_review' when ended_at is not null then 'handed_waiting_receipt' else 'open' end as state,
           (clinic_reception.business_day(now()) - bday) as days_old, role, active as holder_active, (cash = 0) as zero_cash, pend_req,
           count(*) as n, sum(cash) as cash
      from s group by 1,2,3,4,5,6,7 order by 1,2,3) x),
 '2_pending_handovers', (select jsonb_agg(to_jsonb(x)) from (
    select path, end_of_shift, count(*) as n, sum(amount) as amount, round(max(extract(epoch from now() - created_at)) / 3600, 1) as oldest_hours
      from h where status = 'pending' group by 1,2) x),
 '3_receipt_speed_30d', (select jsonb_agg(to_jsonb(x)) from (
    select path, count(*) as n, round((percentile_cont(0.5) within group (order by extract(epoch from decided_at - created_at) / 3600))::numeric, 1) as median_hours,
           round((percentile_cont(0.9) within group (order by extract(epoch from decided_at - created_at) / 3600))::numeric, 1) as p90_hours,
           count(*) filter (where decided_at - created_at > interval '12 hours') as over_12h
      from h where status in ('accepted','approved') and created_at > now() - interval '30 days' group by 1) x),
 '4_drawer_shifts_30d', (select to_jsonb(x) from (
    select count(*) as opened, count(*) filter (where not had_cash) as never_had_cash,
           count(*) filter (where clinic_reception.business_day(coalesce(ended_at, closed_at, now())) > clinic_reception.business_day(opened_at)) as crossed_0400,
           count(*) filter (where status <> 'open' and counted is null and end_counted is null) as closed_with_no_count,
           count(distinct cashier_id) as cashiers from o) x),
 '5_max_drawer_shifts_per_person_day', (select max(n) from (select count(*) n from o group by cashier_id, clinic_reception.business_day(opened_at)) q),
 '6_registers', (select jsonb_agg(to_jsonb(x)) from (
    select r.treasury_kind, coalesce(a.active::text, 'no_holder') as holder_active, count(*) as n,
           count(*) filter (where clinic_finance.treasury_balance(r.id) <> 0) as with_balance, sum(clinic_finance.treasury_balance(r.id)) as balance
      from clinic_finance.registers r left join public.admins a on a.id = r.assigned_to group by 1,2) x),
 '7_transit_1119', (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1119'),
 '8_blind_count_on', (select enabled from clinic_finance.blind_count_settings),
 '9_cutoff_and_last_period_close', jsonb_build_object('cutoff', clinic_reception.business_day_cutoff(), 'closed_through', (select max(closed_through) from clinic_finance.periods))
)) as facts;
rollback;
