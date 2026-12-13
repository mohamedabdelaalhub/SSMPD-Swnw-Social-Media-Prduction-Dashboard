# READ-ONLY
# Reception chat 2 — meeting 2026-12-13 item 10: «الليزر: عداد بداية ونهاية لكل جلسة + مراجعة الحالات القديمة».
# Readings already exist: clinic_reception.device_uses(meter_before, meter_after) per executed order, «من غير عداد» rows (no_meter, 20261127300000)
# and «كمّل الناقص» (20261212780000). This checks, per counter device of the live Sono workspace: how many sessions have real readings vs
# no_meter, chain gaps (a session's «before» ≠ the previous session's «after» on the same device), zero / huge differences, and monthly totals.
# Device names / counts / readings only — no patient data. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table ws on commit drop as
  select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
create temp table u on commit drop as
  select du.*, d.name device, d.meter_kind,
         lag(du.meter_after) over (partition by du.device_id order by du.created_at, du.id) prev_after
    from clinic_reception.device_uses du join clinic_reception.devices d on d.id = du.device_id
   where du.workspace_id = (select id from ws) and d.meter_kind <> 'none';
-- 01 per device: sessions, real readings, no_meter, first / last session, last real reading
select '01 device' q, device, meter_kind, count(*) sessions, count(*) filter (where not no_meter) real_readings, count(*) filter (where no_meter) no_meter,
       min(created_at)::date first_at, max(created_at)::date last_at,
       (select max(meter_after) from u u2 where u2.device = u.device and not u2.no_meter) last_real_after
  from u group by device, meter_kind order by device;
-- 02 chain gaps on real readings: before ≠ previous real after (counter jumped or went back)
with r as (select device, created_at, meter_before, meter_after,
                  lag(meter_after) over (partition by device_id order by created_at, id) prev from u where not no_meter)
select '02 gaps' q, device, count(*) filter (where prev is not null and meter_before > prev) jumps_up, count(*) filter (where prev is not null and meter_before < prev) went_back,
       coalesce(sum(meter_before - prev) filter (where prev is not null and meter_before > prev), 0) pulses_unaccounted
  from r group by device order by device;
-- 03 suspicious single sessions: zero difference or > 20,000 pulses (or hours > 12)
select '03 suspicious' q, device, created_at::date d, meter_before, meter_after, meter_after - meter_before diff, no_meter
  from u where (meter_after - meter_before) <= 0 or (meter_kind = 'shots' and meter_after - meter_before > 20000) or (meter_kind = 'hours' and meter_after - meter_before > 12)
 order by created_at desc limit 50;
-- 04 monthly totals per device (pulses from readings, no_meter pulses separately)
select '04 month' q, device, to_char(date_trunc('month', created_at), 'YYYY-MM') m, count(*) sessions,
       sum(meter_after - meter_before) filter (where not no_meter) pulses_read, sum(meter_after - meter_before) filter (where no_meter) pulses_no_meter
  from u group by device, 3 order by device, 3;
-- 05 no_meter sessions still open in «كمّل الناقص» (if that column exists) — counts only
select '05 no_meter open' q, device, count(*) from u where no_meter group by device order by device;
rollback;
SQL
