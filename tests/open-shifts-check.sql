-- READ ONLY: every cashier with more than one OPEN shift (reception drawers and finance registers). No writes; no patient data.
begin read only;
select 'reception' kind, a.name cashier, s.cashier_id::text, r.name register, count(*) open_shifts,
       string_agg(to_char(s.opened_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), ' · ' order by s.opened_at) opened_cairo
  from clinic_reception.shifts s join clinic_reception.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
 where s.status = 'open'
 group by 1, 2, 3, 4 having count(*) > 1
union all
select 'finance', a.name, s.cashier_id::text, r.name, count(*),
       string_agg(to_char(coalesce((to_jsonb(s)->>'opened_at')::timestamptz, (to_jsonb(s)->>'created_at')::timestamptz) at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), ' · ')
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
 where s.status = 'open'
 group by 1, 2, 3, 4 having count(*) > 1
order by 1, 2;
-- also: open shifts older than today (Cairo), one row per shift
select 'reception' kind, a.name cashier, r.name register, to_char(s.opened_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') opened_cairo
  from clinic_reception.shifts s join clinic_reception.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
 where s.status = 'open' and (s.opened_at at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date
 order by s.opened_at;
rollback;
