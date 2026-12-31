-- Rollback of 20261231890000_target_proposal_keeps_approved. The old index allows one row for both: a proposal waiting beside an approved target is refused
-- (the approved one stays), as the owner would have to decide it first.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.report_targets_admin(text,jsonb)') is null or md5(pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure)) <> 'aa800afc282c89f641c3100962008a1a' then raise exception 'نص الدالة public.report_targets_admin على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
update public.report_targets p set status = 'rejected', note = left(p.note || ' (رجوع التحديث)', 300) from public.report_targets a
 where p.status = 'pending' and a.status = 'approved' and a.metric = p.metric and a.period = p.period and a.month is not distinct from p.month and a.branch_id is not distinct from p.branch_id
   and a.admin_id is not distinct from p.admin_id and a.role is not distinct from p.role and a.campaign_code is not distinct from p.campaign_code;
drop index public.report_targets_uq;
create unique index report_targets_uq on public.report_targets (coalesce(month, '0001-01-01'::date), coalesce(branch_id::text, ''), coalesce(admin_id::text, ''), coalesce(role, ''), metric, coalesce(campaign_code, ''), period) where status <> 'rejected';
-- grant-decision: public.report_targets_admin
CREATE OR REPLACE FUNCTION public.report_targets_admin(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v_month date := date_trunc('month', coalesce(nullif(p_payload->>'month', '')::date, clinic_reception.business_day(now())))::date;
        v_me uuid := public.my_admin_id(); v_appr boolean := public.report_target_is_approver(); v_before jsonb; v_row public.report_targets%rowtype;
        v_metric text := p_payload->>'metric'; v_period text := coalesce(nullif(p_payload->>'period', ''), 'month'); v_start date; v_campaign text := nullif(btrim(coalesce(p_payload->>'campaign_code', '')), '');
begin
  if not public.report_target_can_propose() then raise exception 'مالكش صلاحية على التارجت'; end if;
  if p_action = 'set' then
    if public.report_metric_meta(v_metric) is null then raise exception 'مؤشر غير معروف'; end if;
    if v_period not in ('month', 'quarter', 'year') then raise exception 'المدة لازم شهر أو 3 شهور أو سنة'; end if;
    if v_period <> 'month' and v_metric = 'campaign_cost_per_booking' then raise exception 'تارجت الحملة شهري بس'; end if;
    v_start := case v_period when 'quarter' then date_trunc('quarter', v_month)::date when 'year' then date_trunc('year', v_month)::date else v_month end;
    if nullif(p_payload->>'admin_id', '') is not null and nullif(p_payload->>'role', '') is not null then raise exception 'اختار شخص أو دور، مش الاتنين'; end if;
    if coalesce((p_payload->>'target')::numeric, -1) < 0 then raise exception 'التارجت لازم رقم موجب'; end if;
    if v_metric = 'campaign_cost_per_booking' and v_campaign is null then raise exception 'اكتب كود الحملة'; end if;
    select to_jsonb(t) into v_before from public.report_targets t
     where coalesce(t.month, '0001-01-01') = case when v_metric = 'campaign_cost_per_booking' then '0001-01-01'::date else v_start end
       and coalesce(t.branch_id::text, '') = coalesce(p_payload->>'branch_id', '') and coalesce(t.admin_id::text, '') = coalesce(p_payload->>'admin_id', '')
       and coalesce(t.role, '') = coalesce(p_payload->>'role', '') and t.metric = v_metric and coalesce(t.campaign_code, '') = coalesce(v_campaign, '') and t.status <> 'rejected' and t.period = v_period;
    if v_before is not null then
      update public.report_targets set status = 'rejected', note = left(note || ' (اتستبدل)', 300) where id = (v_before->>'id')::uuid;
    end if;
    insert into public.report_targets(metric, period, month, campaign_code, branch_id, admin_id, role, target, note, status, proposed_by, approved_by, approved_at)
    values (v_metric, v_period, case when v_metric = 'campaign_cost_per_booking' then null else v_start end, v_campaign,
            nullif(p_payload->>'branch_id', '')::uuid, nullif(p_payload->>'admin_id', '')::uuid, nullif(p_payload->>'role', ''),
            (p_payload->>'target')::numeric, coalesce(p_payload->>'note', ''), case when v_appr then 'approved' else 'pending' end,
            v_me, case when v_appr then v_me end, case when v_appr then now() end);
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, coalesce(v_before, '{}'::jsonb), p_payload);
  elsif p_action in ('approve', 'reject') then
    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
    update public.report_targets set status = case when p_action = 'approve' then 'approved' else 'rejected' end, approved_by = v_me, approved_at = now(),
           note = case when p_action = 'reject' and coalesce(p_payload->>'note', '') <> '' then left(note || ' — رفض: ' || (p_payload->>'note'), 300) else note end
     where id = (p_payload->>'id')::uuid and status = 'pending' returning * into v_row;
    if not found then raise exception 'التارجت مش مستني موافقة'; end if;
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, jsonb_build_object('id', v_row.id), jsonb_build_object('status', v_row.status));
  elsif p_action = 'delete' then
    delete from public.report_targets where id = (p_payload->>'id')::uuid and (v_appr or (proposed_by = v_me and status = 'pending')) returning to_jsonb(report_targets) into v_before;
    if v_before is null then raise exception 'مينفعش تمسح التارجت ده'; end if;
    insert into public.report_access_audit(report_code, actor, before, after) values ('targets', v_me, v_before, '{}'::jsonb);
  elsif p_action = 'editors_set' then
    if not v_appr then raise exception 'المالك بس بيحدد مين يقترح التارجت'; end if;
    select coalesce(jsonb_agg(admin_id), '[]'::jsonb) into v_before from public.report_target_editors;
    delete from public.report_target_editors;
    insert into public.report_target_editors(admin_id, added_by)
    select distinct a.id, v_me from jsonb_array_elements_text(coalesce(p_payload->'admin_ids', '[]'::jsonb)) x join public.admins a on a.id = x::uuid;
    insert into public.report_access_audit(report_code, actor, before, after) values ('target_editors', v_me, jsonb_build_object('editors', v_before), p_payload);
  elsif p_action <> 'list' then raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object('month', v_month, 'is_approver', v_appr,
    'targets', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'branch_id', t.branch_id, 'admin_id', t.admin_id, 'admin', a.name, 'role', t.role,
                 'metric', t.metric, 'period', t.period, 'campaign_code', t.campaign_code, 'meta', public.report_metric_meta(t.metric), 'target', t.target, 'note', t.note,
                 'status', t.status, 'proposed_by', pb.name, 'approved_by', ab.name, 'mine', t.proposed_by = v_me)
                 order by t.status desc, t.metric, a.name)
                 from public.report_targets t left join public.admins a on a.id = t.admin_id left join public.admins pb on pb.id = t.proposed_by
                 left join public.admins ab on ab.id = t.approved_by
                where (t.month = v_month or t.month is null) and t.status <> 'rejected'), '[]'::jsonb),
    'metrics', (select jsonb_agg(jsonb_build_object('key', m, 'meta', public.report_metric_meta(m))) from unnest(array['branch_revenue', 'branch_visits', 'new_leads',
                 'cost_per_lead', 'bookings', 'lead_attempts', 'leads_booked', 'lead_first_response_minutes', 'campaign_cost_per_booking', 'reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue',
                 'cs_lead_attempts', 'cs_revenue']) m),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'role', role) order by name), '[]'::jsonb) from public.admins where active),
    'editors', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb)
                  from public.report_target_editors e join public.admins a on a.id = e.admin_id),
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name)), '[]'::jsonb) from public.inventory_branches where active));
end $function$;
commit;
