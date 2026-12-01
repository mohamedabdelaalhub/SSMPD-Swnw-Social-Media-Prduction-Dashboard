-- Rollback of 20261201110000_lead_service_done_credit: removes the service_done credit trigger and the agent helper, and restores
-- public.lead_revenue_summary exactly as 20261129200000 (agent = leads.assigned_to). Rows already written (lead_status_log.changed_by,
-- lead attempts «تمت الخدمة في الاستقبال») are kept.
begin;
drop trigger if exists lead_service_done_credit on public.leads;
drop function if exists clinic_reception.lead_service_done_credit();
create or replace function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.my_admin_id() is null or not (public.is_super() or public.has_role('general_manager')) then
    raise exception 'إيرادات العملاء المحتملين متاحة للمدير العام ومدير النظام فقط' using errcode = '42501';
  end if;
  if g not in ('agent', 'department', 'source', 'campaign') then raise exception 'اختر التوزيع: الموظف أو القسم أو مصدر التواصل أو الحملة الإعلانية'; end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ النهاية قبل تاريخ البداية'; end if;
  with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0 from bk),
  k as (
    select case g when 'agent' then coalesce(l.assigned_to::text, '')
                  when 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
                  when 'source' then coalesce(nullif(x.source, ''), nullif(l.source, ''), '')
                  else coalesce(x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform
      from k group by key)
  select jsonb_build_object(
    'group', g,
    'totals', jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', coalesce((select round(sum(collected), 2) from r), 0),
      'doctor', coalesce((select round(sum(doctor), 2) from r), 0),
      'referral', coalesce((select round(sum(referral), 2) from r), 0),
      'platform', coalesce((select round(sum(platform), 2) from r), 0),
      'net', coalesce((select round(sum(collected - doctor - referral - platform), 2) from r), 0)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '' then case g when 'agent' then 'الاستقبال — دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—') else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'net', coalesce(gr.collected - gr.doctor - gr.referral - gr.platform, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;
drop function if exists clinic_reception.lead_booking_agent(uuid);
commit;
