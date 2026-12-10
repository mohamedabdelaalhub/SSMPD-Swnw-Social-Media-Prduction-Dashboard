# READ-ONLY
-- (strip the first line if your runner sends the file verbatim to psql — '#' is not a SQL comment)
-- Pre-check for the «executor_fix» / «device_fix» corrections design. SELECT only, one read-only transaction, ROLLBACK at the end.
-- Output: ids / codes / service names / statuses only — no patient name, phone, file no or national id.
begin transaction read only;
set local statement_timeout = '60s';

-- 01 the two open reports (found by their text) + their visit / appointment
select '01_reports' q, e.id report_id, e.workspace_id, e.kind, e.status, left(e.description, 120) description, e.reported_at,
       e.appointment_id, e.visit_id, v.visit_no, v.status visit_status, v.opened_at, v.closed_at,
       a.status appt_status, a.service_id appt_service_id, s.name appt_service, a.provider_id appt_provider_id,
       to_jsonb(a)->>'performer_mode' performer_mode, to_jsonb(a)->>'nurse_admin_id' booking_nurse_admin_id, to_jsonb(a)->>'device_id' booking_device_id,
       e.correction_kind, e.correction_id, e.handled_by, e.needs_owner,
       (clinic_reception.cairo_day(now()) - clinic_reception.cairo_day(a.starts_at)) age_days
  from clinic_reception.error_reports e
  join clinic_reception.appointments a on a.id = e.appointment_id
  left join clinic_reception.visits v on v.id = e.visit_id
  left join clinic_reception.services s on s.id = a.service_id
 where e.status in ('open', 'sent')
   and (e.description ilike '%ممرض%' or e.description ilike '%الجهاز%' or e.description ilike '%جهاز%')
 order by e.reported_at;

-- 02 every order of those visits: service, status, executor / performer, provider, money fields, device use
with r as (select e.id report_id, e.visit_id from clinic_reception.error_reports e
            where e.status in ('open', 'sent') and (e.description ilike '%ممرض%' or e.description ilike '%جهاز%'))
select '02_orders' q, r.report_id, o.id order_id, o.status, o.service_id, o.snapshot->>'code' svc_code, o.snapshot->>'name' svc_name,
       o.snapshot->>'department' dept, (o.snapshot->>'requires_device') requires_device, s.nursing svc_nursing,
       exists (select 1 from clinic_reception.laser_pulse_services lp where lp.service_code = o.snapshot->>'code') is_pulse_service,
       o.quantity, o.price, o.discount, to_jsonb(o)->>'net_revenue' net_revenue, to_jsonb(o)->>'doctor_fee' doctor_fee,
       to_jsonb(o)->>'agreement_id' agreement_id, to_jsonb(o)->>'entitlement_id' entitlement_id,
       o.provider_id, pr.name provider_name, pr.department provider_dept, pr.doctor_key provider_key,
       to_jsonb(o)->>'executed_by' executed_by, ex.name executed_by_name, to_jsonb(o)->>'completed_at' completed_at,
       to_jsonb(o)->>'performed_by' performed_by, pf.name performed_by_name, to_jsonb(o)->>'performed_set_by' performed_set_by, to_jsonb(o)->>'performed_set_at' performed_set_at,
       clinic_reception.performer_ok(nullif(to_jsonb(o)->>'performed_by', '')::uuid) performer_ok,
       du.id device_use_id, du.device_id, dv.code device_code, dv.name device_name, dv.meter_kind, du.minutes, du.meter_before, du.meter_after,
       to_jsonb(du)->>'no_meter' no_meter, to_jsonb(du)->>'no_meter_pulses' no_meter_pulses
  from r join clinic_reception.orders o on o.visit_id = r.visit_id
  left join clinic_reception.services s on s.id = o.service_id
  left join clinic_reception.providers pr on pr.id = o.provider_id
  left join public.admins ex on ex.id = nullif(to_jsonb(o)->>'executed_by', '')::uuid
  left join public.admins pf on pf.id = nullif(to_jsonb(o)->>'performed_by', '')::uuid
  left join clinic_reception.device_uses du on du.order_id = o.id
  left join clinic_reception.devices dv on dv.id = du.device_id
 order by r.report_id, o.created_at;

-- 03 invoices + money postings linked to those orders / invoices / visits (journal + lines), and existing corrections on them
with r as (select e.visit_id from clinic_reception.error_reports e
            where e.status in ('open', 'sent') and (e.description ilike '%ممرض%' or e.description ilike '%جهاز%')),
     oi as (select o.id order_id, i.id invoice_id, o.visit_id from r join clinic_reception.orders o on o.visit_id = r.visit_id
              left join clinic_reception.invoices i on i.order_id = o.id)
select '03_journal' q, oi.order_id, oi.invoice_id, j.id entry_id, j.source, j.source_id, j.created_at,
       j.dimensions->>'provider_id' provider_id, l.account, l.debit, l.credit
  from oi join clinic_reception.journal j
    on j.workspace_id is not null and (j.source_id in (oi.order_id, oi.invoice_id) or j.dimensions->>'order_id' = oi.order_id::text
                                       or j.dimensions->>'invoice_id' = oi.invoice_id::text)
  join clinic_reception.journal_lines l on l.entry_id = j.id
 order by oi.order_id, j.created_at, l.account;

with r as (select e.visit_id from clinic_reception.error_reports e
            where e.status in ('open', 'sent') and (e.description ilike '%ممرض%' or e.description ilike '%جهاز%'))
select '03b_invoices' q, i.id invoice_id, i.order_id, i.amount, i.payer_amount, to_jsonb(i)->>'credit_amount' credit_amount,
       clinic_reception.due(i.id) due,
       (select jsonb_agg(jsonb_build_object('id', q2.id, 'kind', q2.kind, 'status', q2.status, 'amount', q2.amount)) from clinic_reception.requests q2 where q2.subject_id = i.id) requests
  from r join clinic_reception.invoices i on i.visit_id = r.visit_id;

-- 04 nurse-fee side tables + audit trail on those orders
with r as (select e.visit_id from clinic_reception.error_reports e
            where e.status in ('open', 'sent') and (e.description ilike '%ممرض%' or e.description ilike '%جهاز%')),
     o as (select o.id from r join clinic_reception.orders o on o.visit_id = r.visit_id)
select '04_side' q, 'fee_reroutes' t, to_jsonb(f) - 'reason' as r_json from clinic_reception.fee_reroutes f where f.order_id in (select id from o)
union all select '04_side', 'home_unit_nurse', to_jsonb(h) from clinic_reception.home_unit_nurse h where h.order_id in (select id from o)
union all select '04_side', 'home_unit_nurse_issues', to_jsonb(h) from clinic_reception.home_unit_nurse_issues h where h.order_id in (select id from o)
union all select '04_side', 'audit', jsonb_build_object('at', a.created_at, 'action', a.action, 'entity', a.entity_id, 'actor', a.actor_id,
                 'detail_keys', (select jsonb_agg(k) from jsonb_object_keys(coalesce(a.detail, '{}'::jsonb)) k))
  from clinic_reception.audit a where a.entity_id in (select id from o);

-- 05 the devices of those workspaces (is the Candela registered as 'shots'?) + pulse services
select '05_devices' q, d.workspace_id, d.id, d.code, d.name, d.meter_kind, to_jsonb(d)->>'active' active,
       (select max(u.created_at) from clinic_reception.device_uses u where u.device_id = d.id) last_use,
       (select count(*) from clinic_reception.device_uses u where u.device_id = d.id) uses
  from clinic_reception.devices d
 where d.workspace_id in (select e.workspace_id from clinic_reception.error_reports e where e.status in ('open', 'sent'))
 order by d.workspace_id, d.code;
select '05b_pulse_services' q, service_code from clinic_reception.laser_pulse_services order by 1;

-- 06 the performer picker the fix would offer (who counts as a nurse today)
select '06_performers' q, a.id, a.role, a.active, clinic_reception.performer_ok(a.id) ok
  from public.admins a where clinic_reception.performer_ok(a.id) order by a.role, a.id;

-- 07 live columns / NOT NULLs / defaults of the tables the design touches
select '07_columns' q, table_schema, table_name, column_name, data_type, is_nullable, column_default
  from information_schema.columns
 where (table_schema, table_name) in (('clinic_reception', 'error_reports'), ('clinic_reception', 'orders'), ('clinic_reception', 'device_uses'),
        ('clinic_reception', 'devices'), ('clinic_reception', 'appointments'), ('clinic_reception', 'source_fixes'), ('clinic_reception', 'requests'),
        ('clinic_reception', 'fee_reroutes'), ('clinic_reception', 'home_unit_nurse'), ('clinic_reception', 'audit'), ('clinic_reception', 'visits'))
 order by table_name, ordinal_position;

-- 08 check / unique / FK constraints on the same tables (the correction_kind check must be widened by name)
select '08_constraints' q, c.conrelid::regclass tbl, c.conname, c.contype, pg_get_constraintdef(c.oid) def
  from pg_constraint c
 where c.conrelid in ('clinic_reception.error_reports'::regclass, 'clinic_reception.device_uses'::regclass, 'clinic_reception.devices'::regclass,
                      'clinic_reception.orders'::regclass, 'clinic_reception.source_fixes'::regclass, 'clinic_reception.requests'::regclass)
 order by 2, 3;

-- 09 triggers on the tables whose rows the fix updates (home_unit_nurse_on_order fires on performed_by; error_report_sync)
select '09_triggers' q, t.tgrelid::regclass tbl, t.tgname, pg_get_triggerdef(t.oid) def
  from pg_trigger t
 where not t.tgisinternal and t.tgrelid in ('clinic_reception.orders'::regclass, 'clinic_reception.device_uses'::regclass,
                                            'clinic_reception.source_fixes'::regclass, 'clinic_reception.requests'::regclass, 'clinic_reception.error_reports'::regclass)
 order by 2, 3;

-- 10 md5 anchors of the functions the migration would wrap / call (guard values for the do-block)
select '10_functions' q, p.oid::regprocedure fn, md5(p.prosrc) md5_src, left(md5(pg_get_functiondef(p.oid)), 8) md5_def8, p.prosecdef secdef
  from pg_proc p
 where p.oid::regprocedure::text in (
   'clinic_finance_corrections(text,jsonb,uuid)', 'clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)',
   'clinic_reception_set_performer(uuid,uuid,uuid,text)', 'clinic_reception.set_performer_before_reroute(uuid,uuid,uuid,text)',
   'clinic_reception.fee_reroute(uuid,text)', 'clinic_reception.performer_ok(uuid)', 'clinic_reception.order_is_nursing(uuid)',
   'clinic_reception.home_unit_nurse_sync(uuid)', 'clinic_reception.error_report_sync()', 'clinic_reception.error_report_row(clinic_reception.error_reports)',
   'clinic_reception.correction_impact(uuid,text,uuid,jsonb)', 'clinic_reception.correction_age_days(text,uuid)', 'clinic_reception.correction_staff()',
   'clinic_reception_device_last_reading(uuid,uuid)', 'clinic_review_inbox()', 'clinic_finance.allowed(text)', 'clinic_finance.is_owner_override()')
    or p.proname in ('clinic_review_inbox', 'clinic_reception_device_last_reading', 'review_inbox_before_reception_requests')
 order by 2;

-- 11 the corrections already filed through the screen (shape of status / correction_kind values in use)
select '11_report_stats' q, kind, status, correction_kind, count(*) from clinic_reception.error_reports group by 1, 2, 3, 4 order by 2, 3, 4;

rollback;
