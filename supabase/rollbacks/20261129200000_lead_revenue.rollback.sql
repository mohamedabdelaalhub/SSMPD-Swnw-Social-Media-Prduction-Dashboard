-- Rollback of 20261129200000_lead_revenue: drops the two read RPCs and the internal helper (nothing was written by them), and
-- restores public.lead_latest_booking exactly as 20261129170000 left it (WITHOUT the unassigned-lead fix — re-apply the fix
-- separately if this rollback is ever used).
begin;
drop function if exists public.lead_collected(uuid);
drop function if exists public.lead_revenue_summary(date, date, text);
drop function if exists clinic_reception.lead_revenue_rows(date, date);
create or replace function public.lead_latest_booking(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; r record;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and l.assigned_to = me) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  select a.id, a.workspace_id, a.starts_at, a.status, s.name service, pr.name doctor,
         coalesce((t.snapshot->>'auto')::boolean, false) auto, (t.lead_id = l.id) via_lead
    into r
    from clinic_reception.appointments a
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    left join clinic_reception.attributions t on t.appointment_id = a.id
    left join clinic_reception.services s on s.id = a.service_id
    left join clinic_reception.providers pr on pr.id = a.provider_id
   where t.lead_id = l.id
      or (l.patient_id is not null and a.patient_id in (select p.id from clinic_reception.patients p where p.patient_id = l.patient_id))
   order by a.created_at desc limit 1;
  if r.id is null then return jsonb_build_object('found', false); end if;
  return jsonb_build_object('found', true, 'appointment_id', r.id, 'workspace_id', r.workspace_id,
    'number', upper(left(r.id::text, 8)), 'service', r.service, 'doctor', r.doctor,
    'day', to_char(r.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
    'time', to_char(r.starts_at at time zone 'Africa/Cairo', 'HH24:MI'), 'status', r.status,
    'status_label', case r.status when 'booked' then 'محجوز' when 'arrived' then 'حضر' when 'completed' then 'تم التنفيذ'
                                  when 'cancelled' then 'ملغي' when 'no_show' then 'ماجاش' else r.status end,
    'auto', coalesce(r.auto, false), 'linked', coalesce(r.via_lead, false));
end $$;
revoke all on function public.lead_latest_booking(uuid) from public, anon;
grant execute on function public.lead_latest_booking(uuid) to authenticated;
commit;
