# READ-ONLY
# Reception chat 2 — meeting item «مراجعة حالات الليزر السابقة … بنفس الطريقة الصحيحة اللي اتطبقت على حالة م. ع.» (main chat 2026-12-14).
# The correct pattern (that case): a laser PULSE session (service code in clinic_reception.laser_pulse_services) is recorded with
#   order quantity = the counter's pulses (device_uses.meter_after − meter_before, or no_meter_pulses when «من غير عداد»), and
#   when the patient has an ACTIVE pulse package line with pulses left, the order draws on it (orders.entitlement_id) so the package's
#   used pulses go up by the same number.
# This lists, for the last DAYS days (default 30), every executed pulse session that does NOT follow that pattern, per case:
#   date, case code (file no. only — no names / phones), device, pulses on the counter, order quantity, the package line it used
#   (quantity / used / left) or the active pulse line it should have used, and what the corrected record would be.
# Usage: DAYS=30 bash this-file. One transaction, ROLLBACK — nothing is changed.
set -euo pipefail
DAYS="${DAYS:-30}"
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -v days="$DAYS" -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table ws on commit drop as select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
create temp table s on commit drop as
  select o.id order_id, o.visit_id, v.patient_id, pt.file_no case_code, (coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date d,
         o.snapshot->>'code' code, o.snapshot->>'name' service, o.quantity qty, o.price, o.entitlement_id,
         dv.name device, du.no_meter, case when du.id is null then null when du.no_meter then du.no_meter_pulses else du.meter_after - du.meter_before end pulses,
         i.id invoice_id, i.amount invoice_amount, i.package_id invoice_package
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.patients pt on pt.id = v.patient_id
    left join clinic_reception.device_uses du on du.order_id = o.id
    left join clinic_reception.devices dv on dv.id = du.device_id
    left join clinic_reception.invoices i on i.order_id = o.id
   where o.workspace_id = (select id from ws) and o.status = 'completed'
     and o.snapshot->>'code' in (select service_code from clinic_reception.laser_pulse_services)
     and coalesce(o.completed_at, o.created_at) > now() - make_interval(days => :days);
-- the active pulse package lines of each patient (same pulse service codes), with pulses left
create temp table pl on commit drop as
  select k.patient_id, e.id entitlement_id, k.name package, e.quantity, e.used, e.quantity - e.used left_pulses, k.status, k.expires_on
    from clinic_reception.entitlements e join clinic_reception.packages k on k.id = e.package_id
    join clinic_reception.services sv on sv.id = e.service_id
   where k.workspace_id = (select id from ws) and sv.code in (select service_code from clinic_reception.laser_pulse_services);
-- 01 summary
select '01 summary' q, count(*) sessions,
       count(*) filter (where pulses is null) no_counter_row,
       count(*) filter (where pulses is not null and qty <> pulses) qty_not_pulses,
       count(*) filter (where entitlement_id is null and exists (select 1 from pl where pl.patient_id = s.patient_id and pl.status = 'active' and pl.left_pulses > 0)) package_not_used
  from s;
-- 02 the cases (only the ones that do not follow the pattern)
select '02 case' q, s.d, s.case_code, s.service, s.device,
       coalesce(s.pulses::text, 'مفيش قراءة') counter_pulses, s.qty order_qty, s.invoice_amount,
       case when s.entitlement_id is not null then e.package || ' — ' || e.quantity || ' / مستخدم ' || e.used || ' / فاضل ' || e.left_pulses else '' end package_used,
       (select string_agg(pl.package || ' (فاضل ' || pl.left_pulses || ')', '، ') from pl where pl.patient_id = s.patient_id and pl.status = 'active' and pl.left_pulses > 0 and pl.entitlement_id is distinct from s.entitlement_id) active_pulse_lines,
       concat_ws(' + ',
         case when s.pulses is null then 'سجّل قراءة العداد (أو «من غير عداد» بعدد النبضات)' end,
         case when s.pulses is not null and s.qty <> s.pulses then 'الكمية تبقى ' || s.pulses || ' بدل ' || s.qty end,
         case when s.entitlement_id is null and exists (select 1 from pl where pl.patient_id = s.patient_id and pl.status = 'active' and pl.left_pulses > 0)
              then 'تتخصم ' || coalesce(s.pulses, s.qty) || ' نبضة من الباكج بدل فاتورة كاش' end) correction
  from s left join pl e on e.entitlement_id = s.entitlement_id
 where s.pulses is null or s.qty <> s.pulses
    or (s.entitlement_id is null and exists (select 1 from pl where pl.patient_id = s.patient_id and pl.status = 'active' and pl.left_pulses > 0))
 order by s.d desc, s.case_code;
-- 03 package lines whose «used» disagrees with the orders that drew on them (all time, pulse lines only)
select '03 line check' q, pl.package, pl.quantity, pl.used recorded_used,
       coalesce((select sum(o.quantity) from clinic_reception.orders o where o.entitlement_id = pl.entitlement_id and o.status = 'completed'), 0) orders_sum,
       (select p.file_no from clinic_reception.patients p where p.id = pl.patient_id) case_code
  from pl
 where pl.used <> coalesce((select sum(o.quantity) from clinic_reception.orders o where o.entitlement_id = pl.entitlement_id and o.status = 'completed'), 0)
 order by 6;
rollback;
SQL
