-- Fix 1 (cashier_variance), second read-only check: is the report's shortage the same as the official cash cases («فروق الخزن»)?
-- Per shift Nov 1 – Dec 5: handover count vs expected, the report's difference, the cash case and its status, cash moved out during the shift.
select a.name, r.id, f.status, f.opened_at, f.ended_at, f.closed_at, f.end_expected, f.end_counted, f.end_counted - f.end_expected end_diff,
       r.expected r_expected, r.counted r_counted, r.difference r_diff, c.difference case_diff, c.status case_status, c.decision,
       (select count(*) || ' / ' || coalesce(sum(t.amount),0) || ' ' || coalesce(string_agg(distinct t.status, ','),'') from clinic_finance.treasury_transfers t where t.from_shift = f.id) transfers_out
  from clinic_reception.shifts r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live'
  join clinic_finance.shifts f on f.id = r.finance_shift_id left join public.admins a on a.id = r.cashier_id
  left join clinic_finance.cash_cases c on c.shift_id = f.id
 where (r.opened_at at time zone 'Africa/Cairo')::date between date '2026-11-01' and date '2026-12-05' order by a.name, r.opened_at;
select a.name, count(*) shifts, sum(r.difference) report_net, sum(f.end_counted - f.end_expected) handover_net, sum(c.difference) cases_net,
       count(c.id) cases, count(*) filter (where f.end_counted is null and f.status <> 'open') closed_without_handover_count
  from clinic_reception.shifts r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live'
  join clinic_finance.shifts f on f.id = r.finance_shift_id left join public.admins a on a.id = r.cashier_id
  left join clinic_finance.cash_cases c on c.shift_id = f.id
 where (r.opened_at at time zone 'Africa/Cairo')::date between date '2026-11-01' and date '2026-12-05' group by 1 order by 1;
