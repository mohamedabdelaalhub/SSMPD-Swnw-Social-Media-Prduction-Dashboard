-- READ-ONLY. «المتابعة المجانية» settings left behind on an old version of a service after a price change (owner decides; nothing is repaired here).
-- One row per priced service / code whose latest rule is on a version that is off. No patient data: codes, prices, dates and counts only.
begin read only;
set local statement_timeout = '20s';
with old as (
  select distinct on (s.workspace_id, coalesce(s.pricing_service_id::text, s.code)) s.*, r.included_count, r.valid_days, r.active rule_on, r.note, r.updated_at rule_at
    from clinic_reception.follow_up_rules r join clinic_reception.services s on s.id = r.service_id
    join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
   where not s.active order by s.workspace_id, coalesce(s.pricing_service_id::text, s.code), s.created_at desc, s.version desc)
select o.code, o.name, o.department, o.version old_version, o.price old_price, c.version current_version, c.price current_price, c.created_at::date current_since,
       o.included_count free_visits, o.valid_days days, o.rule_on, o.note, o.rule_at::date rule_set_on,
       case when c.id is null then 'service is off now' when cr.service_id is null then 'LOST: the current version has no rule'
            when (cr.included_count, cr.valid_days, cr.active) is not distinct from (o.included_count, o.valid_days, o.rule_on) then 'fine: same rule on the current version'
            else 'fine: changed since, now ' || cr.included_count || ' / ' || cr.valid_days || ' days' || case when cr.active then '' else ' (off)' end end state,
       (select count(*) from clinic_reception.orders q join clinic_reception.services z on z.id = q.service_id
         where z.workspace_id = o.workspace_id and (z.pricing_service_id = o.pricing_service_id or z.code = o.code) and z.created_at > o.created_at and q.status = 'completed' and q.entitlement_id is null
           and not coalesce(q.snapshot ? 'follow_up', false) and not exists (select 1 from clinic_reception.follow_up_rules y where y.service_id = z.id)
           and not exists (select 1 from clinic_reception.visit_follow_ups f where f.origin_order_id = q.id)) done_since_without_follow_up
  from old o
  left join lateral (select * from clinic_reception.services s where s.workspace_id = o.workspace_id and s.active and (s.pricing_service_id = o.pricing_service_id or s.code = o.code) order by s.pricing_service_id = o.pricing_service_id desc nulls last limit 1) c on true
  left join clinic_reception.follow_up_rules cr on cr.service_id = c.id
 order by state, o.department, o.code;
rollback;
