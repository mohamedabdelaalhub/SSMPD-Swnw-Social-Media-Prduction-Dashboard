-- 2026-12-18 READ-ONLY: what happened on live visit 639 (walk-in after midnight, «حقنة عضل» left 'ordered', no invoice, open ~20 h).
-- Owner: «تنفيذ الخدمة يبقى اجباري قبل التحصيل ويطلع بوب اب … ودا عملناه قبل كدة». Shows which existing prompt could have fired.
-- No names / phones (file_no only); staff shown by role. CTEs only. Change 639 below if main confirms another visit_no.
begin read only;
with v as (select x.* from clinic_reception.visits x join clinic_reception.workspaces w on w.id = x.workspace_id
            where w.mode = 'live' and x.visit_no = 639)
-- 1) the visit, its appointment and the arrival-collection answer («تحصيل عند الوصول»: paid / «هيدفع بعدين» + reason / nothing)
select 'visit' as part, v.visit_no::text as a, v.status as b,
       to_char(v.opened_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') as c,
       (select a.status from clinic_reception.appointments a where a.id = v.appointment_id) as d,
       coalesce((select 'pay_later: ' || l.reason_code from clinic_reception.arrival_pay_later l where l.visit_id = v.id), 'no pay_later row') as e
  from v
union all
-- 2) its orders (status, created, any invoice)
select 'order', o.status, coalesce(o.snapshot->>'name', ''), to_char(o.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'),
       (select count(*)::text from clinic_reception.invoices i where i.order_id = o.id) || ' invoice(s)', ''
  from clinic_reception.orders o join v on v.id = o.visit_id
union all
-- 3) every audit row on the visit / its appointment / its orders, in time order (who = role, not name)
select 'audit', au.action, coalesce((select ad.role from public.admins ad where ad.id = au.actor_id), '?'),
       to_char(au.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI:SS'), left(au.detail::text, 120), ''
  from clinic_reception.audit au join v on au.workspace_id = v.workspace_id
 where au.entity_id = v.id or au.entity_id = v.appointment_id or au.entity_id in (select id from clinic_reception.orders where visit_id = v.id)
union all
-- 4) any receipt for the patient since the visit opened (collected without execution would show here)
select 'payment', p.method, p.amount::text, to_char(p.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), p.reference, ''
  from clinic_reception.payments p join v on p.patient_id = v.patient_id and p.workspace_id = v.workspace_id and p.created_at >= v.opened_at - interval '1 hour'
union all
-- 5) cash taken before the service (#1442 holds)
select 'hold', h.status, h.amount::text, to_char(h.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), '', ''
  from clinic_reception.pre_service_holds h join v on (h.visit_id = v.id or h.appointment_id = v.appointment_id)
order by 1, 4;
rollback;
