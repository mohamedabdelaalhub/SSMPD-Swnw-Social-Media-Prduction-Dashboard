-- 2026-12-18 READ-ONLY: visits still OPEN from a work day before today (staff request #7 «الحالة متعملهاش إنهاء زيارة من امبارح»).
-- No names / phones: visit_no + file_no only. CTEs only (no temp tables / functions). Safe to run any time.
begin read only;
with v as (
  select w.mode, x.id, x.visit_no, p.file_no, x.opened_at,
         clinic_reception.business_day(x.opened_at) as work_day, x.status
    from clinic_reception.visits x
    join clinic_reception.workspaces w on w.id = x.workspace_id
    join clinic_reception.patients p on p.id = x.patient_id
   where x.status = 'open' and w.mode = 'live'
     and clinic_reception.business_day(x.opened_at) < clinic_reception.business_day(now())
)
select v.visit_no, v.file_no, to_char(v.opened_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as opened_cairo, v.work_day, v.status,
       count(o.id) filter (where o.status = 'ordered')   as orders_waiting,    -- not «تنفيذ» yet: close refuses until done or cancelled
       count(o.id) filter (where o.status = 'completed') as orders_done,
       count(o.id) filter (where o.status = 'cancelled') as orders_cancelled,
       (select count(*) from clinic_reception.order_done d where d.visit_id = v.id) as kept_for_finish   -- only used when post_at_finish is on
  from v left join clinic_reception.orders o on o.visit_id = v.id
 group by v.id, v.visit_no, v.file_no, v.opened_at, v.work_day, v.status
 order by v.opened_at;
-- is «التسجيل عند إنهاء الزيارة» (20261214210000) switched on? false = everything posts at «تنفيذ», «إنهاء» is a status change only
select clinic_reception.post_at_finish_on() as post_at_finish_on;
rollback;
