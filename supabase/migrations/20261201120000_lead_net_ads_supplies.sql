-- «صافي ربح الليدز بعد المستلزمات والإعلانات» (owner 2026-11-30: «ضيف تكلفة المستلزمات والإعلان على صافي الليد»; answers:
-- «كل مصروف الحملة (مقترح)», «كل المستلزمات المصروفة (مقترح)»; mockup docs/ui-references/mockups/lead-net-costs.html — «موافق»).
-- READ-ONLY. Nothing is written. Stacked on 20261201110000 (agent = the CS employee who booked).
--   supplies = purchase cost of every supply issued on the services of lead visits (clinic_reception.movements kind included —
--              in the service price — AND sale — billed to the patient), −quantity × unit_cost, by movement day in the period;
--              a returned billed supply nets out. Same source as report_order_costs (which counts included only).
--   ads      = ALL Meta spend in the period (public.meta_ads_daily.spend, every campaign, every page), even when most of a
--              campaign's leads did not book. Each lead received in the period that came from a campaign (leads.meta_campaign_id, else
--              the campaign of leads.meta_ad_id) carries an equal share: campaign spend ÷ the campaign's leads in the period.
--              A campaign with spend and no leads in the period keeps its whole spend in a row of its own
--              («إعلانات حملات دون عملاء في الفترة»), so the rows always add up to the total.
--   net      = collected − doctor − referral − platform − supplies − ads  (was: without supplies / ads).
-- Groups: agent = the CS booker of the booking (20261201110000); for an ad share, the lead's agent (CS booker of its latest booking,
--   else assigned_to); department = requested_department; source = booking source (ad share: the lead's source);
--   campaign = the Meta campaign of the lead when known (label = campaign name from meta_ads_daily), else the old key.
-- Label of the empty agent key: «دون موظف مسؤول» (was «الاستقبال — دون موظف مسؤول»: it now also covers unassigned leads' ad share).
-- Rollback: supabase/rollbacks/20261201120000_lead_net_ads_supplies.rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null
     or to_regclass('public.meta_ads_daily') is null or to_regclass('clinic_reception.movements') is null then
    raise exception 'طبّق نسب «تمت الخدمة» لخدمة العملاء (20261201110000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- supplies issued on the services of lead visits (internal; not granted)
create function clinic_reception.lead_supply_rows(p_from date, p_to date)
returns table(lead_id uuid, appointment_id uuid, source text, campaign text, supplies numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select t.lead_id, a.id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')),
         round(sum(-m.quantity * m.unit_cost), 2)
    from clinic_reception.attributions t
    join clinic_reception.appointments a on a.id = t.appointment_id
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    join clinic_reception.visits v on v.appointment_id = a.id
    join clinic_reception.orders o on o.visit_id = v.id
    join clinic_reception.movements m on m.source_id = o.id and m.kind in ('included', 'sale') and m.workspace_id = a.workspace_id
   where t.lead_id is not null
     and (p_from is null or (m.created_at at time zone 'Africa/Cairo')::date >= p_from)
     and (p_to is null or (m.created_at at time zone 'Africa/Cairo')::date <= p_to)
   group by t.lead_id, a.id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, ''))
$$;
revoke all on function clinic_reception.lead_supply_rows(date, date) from public, anon, authenticated;

-- the Meta campaign of a lead (internal)
create function clinic_reception.lead_meta_campaign(p_lead uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(l.meta_campaign_id, ''),
                  (select d.campaign_id from public.meta_ads_daily d where d.ad_id = l.meta_ad_id and d.campaign_id is not null order by d.day desc limit 1))
    from public.leads l where l.id = p_lead
$$;
revoke all on function clinic_reception.lead_meta_campaign(uuid) from public, anon, authenticated;

-- all Meta spend in the period, spread over the campaign's leads received in the period (internal)
create function clinic_reception.lead_ad_rows(p_from date, p_to date)
returns table(lead_id uuid, campaign text, ads numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with sp as (
    select d.campaign_id campaign, sum(d.spend) spend from public.meta_ads_daily d
     where (p_from is null or d.day >= p_from) and (p_to is null or d.day <= p_to)
     group by d.campaign_id having sum(d.spend) <> 0),
  ld as (
    select l.id lead_id, clinic_reception.lead_meta_campaign(l.id) campaign from public.leads l
     where (p_from is null or (l.received_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (l.received_at at time zone 'Africa/Cairo')::date <= p_to)
       and (l.meta_campaign_id is not null or l.meta_ad_id is not null)),
  n as (select campaign, count(*) c from ld where campaign is not null group by campaign)
  select ld.lead_id, sp.campaign, sp.spend / n.c from sp join n on n.campaign = sp.campaign join ld on ld.campaign = sp.campaign
  union all
  select null, sp.campaign, sp.spend from sp where sp.campaign is null or not exists (select 1 from n where n.campaign = sp.campaign)
$$;
revoke all on function clinic_reception.lead_ad_rows(date, date) from public, anon, authenticated;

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
  s as (select * from clinic_reception.lead_supply_rows(p_from, p_to)),
  ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform, 0::numeric supplies, 0::numeric ads from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0, 0, 0 from bk
    union all
    select 'supply', s.lead_id, s.appointment_id, s.source, s.campaign, 0, 0, 0, 0, s.supplies, 0 from s
    union all
    select 'ad', ad.lead_id, null, null, ad.campaign, 0, 0, 0, 0, 0, ad.ads from ad),
  k as (
    select case
             when x.kind = 'ad' and x.lead_id is null then case g when 'campaign' then coalesce(x.campaign, '~ads') else '~ads' end
             when g = 'agent' then coalesce(case when x.kind = 'ad' then
                    (select clinic_reception.lead_booking_agent(a.id) from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
                      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' where t.lead_id = x.lead_id order by a.created_at desc limit 1)
                  else clinic_reception.lead_booking_agent(x.appointment_id) end::text, l.assigned_to::text, '')
             when g = 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
             when g = 'source' then coalesce(case when x.kind = 'ad' then nullif(l.source, '') else coalesce(nullif(x.source, ''), nullif(l.source, '')) end, '')
             else coalesce(case when x.kind = 'ad' then x.campaign else clinic_reception.lead_meta_campaign(l.id) end,
                           x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x left join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform,
           round(sum(supplies), 2) supplies, round(sum(ads), 2) ads
      from k group by key),
  tot as (
    select coalesce((select round(sum(collected), 2) from r), 0) collected, coalesce((select round(sum(doctor), 2) from r), 0) doctor,
           coalesce((select round(sum(referral), 2) from r), 0) referral, coalesce((select round(sum(platform), 2) from r), 0) platform,
           coalesce((select round(sum(supplies), 2) from s), 0) supplies, coalesce((select round(sum(ads), 2) from ad), 0) ads)
  select jsonb_build_object(
    'group', g,
    'totals', (select jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', tot.collected, 'doctor', tot.doctor, 'referral', tot.referral, 'platform', tot.platform,
      'supplies', tot.supplies, 'ads', tot.ads,
      'net', tot.collected - tot.doctor - tot.referral - tot.platform - tot.supplies - tot.ads) from tot),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '~ads' then case g when 'campaign' then 'حملات غير معروفة' else 'إعلانات حملات دون عملاء في الفترة' end
                      when gr.key = '' then case g when 'agent' then 'دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—')
                      when g = 'campaign' then coalesce((select max(d.campaign_name) from public.meta_ads_daily d where d.campaign_id = gr.key), gr.key)
                      else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'supplies', coalesce(gr.supplies, 0), 'ads', coalesce(gr.ads, 0),
        'net', coalesce(gr.collected, 0) - coalesce(gr.doctor, 0) - coalesce(gr.referral, 0) - coalesce(gr.platform, 0) - coalesce(gr.supplies, 0) - coalesce(gr.ads, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.ads desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;

commit;
