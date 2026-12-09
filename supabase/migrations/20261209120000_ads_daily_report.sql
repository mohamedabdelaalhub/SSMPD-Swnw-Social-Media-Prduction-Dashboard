-- «التقرير اليومي للإعلانات» (owner 2026-12-09: «وعايز تقرير الإعلانات اليومي وأداء الإعلانات اليومي، يبقى موجود في الداشبورد سواء
-- في إعلانات ميتا أو وكيل الإعلانات»; mockup approved «موافق، ابدأ»).
-- ONE new READ-ONLY function. No table, no column, no policy, no grant on any existing object is touched; nothing is written.
--   public.ads_daily_report(p_day date, p_targets jsonb) -> jsonb
--     who:   the roles that already open «إعلانات ميتا» / «وكيل الإعلانات» (roles.js: page_manager, approver, general_manager,
--            super_admin — primary or extra role), not the AI assistant account. Anyone else: 42501.
--     what:  for the day p_day (default: yesterday in Cairo), per page (all / sono / dr_dina):
--              spend, impressions, clicks, chats started, Meta form leads            <- public.meta_ads_daily (the daily Meta sync)
--              ad leads, booked, attended                                            <- public.leads, SAME rule as ads_roi_by_campaign
--                (a lead counts on the Cairo day it was received; booked / attended = public.lead_counts_booked / lead_counts_attended,
--                 the live rule since 20261205300000: only when customer service really brought it — owner 2026-12-04;
--                 the lead's campaign = meta_campaign_id, else the campaign of its meta_ad_id)
--              cost per chat / lead / booking / attendance (spend ÷ count)
--            the same for the day before and the 7-day average (days p_day-7 … p_day-1, divided by 7);
--            one row per ad that spent on p_day or the day before (status from public.meta_ads when known, stopped / started flags);
--            alerts: spent ≥ 25 EGP with no result, rejected by Meta, cost per booking over the campaign's target (last 7 days);
--            the time of the last successful sync (public.meta_ads_sync_runs).
--     money: «فصل الأرقام المالية» (2026-12-01 / 2026-12-06): money keys (spend, cost per …, target) only for money_scope() = 'all';
--            everyone else gets the same document with them removed by public.ads_money_strip and money_hidden = true.
--     p_targets: {"PHY1": 120, …} the booking-cost targets the screen already uses (report_campaign_targets / its defaults).
-- Needs 20261205220000 (ads_money_strip / money_scope) and 20261205300000 (lead_counts_booked / lead_counts_attended). Rollback: supabase/rollbacks/20261209120000_ads_daily_report.rollback.sql
-- Live dry-run (rolled back): tests/ads-daily-report-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.ads_money_strip(jsonb,integer)') is null or to_regprocedure('public.money_scope()') is null then
    raise exception 'طبّق فصل الأرقام PR3 (20261205220000) أولًا';
  end if;
  if to_regprocedure('public.lead_counts_booked(uuid)') is null or to_regprocedure('public.lead_counts_attended(uuid)') is null then
    raise exception 'طبّق عدّ الليدز المربوطة بس (20261205300000) أولًا';
  end if;
  if to_regprocedure('public.ads_daily_report(date,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.ads_daily_report(p_day date default null, p_targets jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare
  d date := coalesce(p_day, ((now() at time zone 'Africa/Cairo')::date - 1));
  not_ai boolean; r jsonb; brands jsonb; ads jsonb; alerts jsonb; last_ok timestamptz; last_run jsonb;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('page_manager') or public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'التقرير اليومي للإعلانات لموظف الصفحات والمعتمد والمدير العام ومدير النظام' using errcode = '42501';
  end if;
  if to_regprocedure('public.instinct_not_ai()') is not null then
    execute 'select public.instinct_not_ai()' into not_ai;
    if not coalesce(not_ai, true) then raise exception 'مش متاح لحساب المساعد' using errcode = '42501'; end if;
  end if;
  if d > (now() at time zone 'Africa/Cairo')::date or d < date '2020-01-01' then raise exception 'يوم غير صالح' using errcode = '22023'; end if;
  p_targets := case when jsonb_typeof(p_targets) = 'object' then p_targets else '{}'::jsonb end;

  -- ---------- per page: the day, the day before, the 7-day average ----------
  with ad_map as (
    select distinct on (ad_id) ad_id, campaign_id from public.meta_ads_daily order by ad_id, day desc
  ),
  camp_brand as (
    select distinct on (campaign_id) campaign_id, brand from public.meta_ads_daily
     where campaign_id is not null and brand is not null order by campaign_id, day desc
  ),
  sp as (
    select x.day, coalesce(x.brand, '') brand, sum(x.spend) spend, sum(x.impressions) impressions, sum(x.clicks) clicks,
           sum(x.msg_started) msg_started, sum(x.leads) form_leads
      from public.meta_ads_daily x where x.day between d - 7 and d group by 1, 2
  ),
  ld as (
    select (l.received_at at time zone 'Africa/Cairo')::date as day, coalesce(cb.brand, '') brand,
           count(*) leads,
           count(*) filter (where public.lead_counts_booked(l.id)) booked,
           count(*) filter (where public.lead_counts_attended(l.id)) attended
      from public.leads l
      left join ad_map am on am.ad_id = l.meta_ad_id
      left join camp_brand cb on cb.campaign_id = coalesce(l.meta_campaign_id, am.campaign_id)
     where coalesce(l.meta_campaign_id, am.campaign_id) is not null
       and l.received_at >= ((d - 7)::timestamp at time zone 'Africa/Cairo')
       and l.received_at < ((d + 1)::timestamp at time zone 'Africa/Cairo')
     group by 1, 2
  ),
  allrows as (
    select coalesce(s.day, l.day) as day, coalesce(s.brand, l.brand) brand,
           coalesce(s.spend, 0) spend, coalesce(s.impressions, 0) impressions, coalesce(s.clicks, 0) clicks,
           coalesce(s.msg_started, 0) msg_started, coalesce(s.form_leads, 0) form_leads,
           coalesce(l.leads, 0) leads, coalesce(l.booked, 0) booked, coalesce(l.attended, 0) attended
      from sp s full join ld l on l.day = s.day and l.brand = s.brand
  ),
  b(brand) as (values ('all'), ('sono'), ('dr_dina')),
  agg as (
    select b.brand, w.k,
           sum(a.spend) / w.div spend, sum(a.impressions) / w.div impressions, sum(a.clicks) / w.div clicks,
           sum(a.msg_started) / w.div msg_started, sum(a.form_leads) / w.div form_leads,
           sum(a.leads) / w.div leads, sum(a.booked) / w.div booked, sum(a.attended) / w.div attended
      from b
      cross join (values ('day', d, d, 1::numeric), ('prev', d - 1, d - 1, 1::numeric), ('avg7', d - 7, d - 1, 7::numeric)) w(k, f, t, div)
      left join allrows a on a.day between w.f and w.t and (b.brand = 'all' or a.brand = b.brand)
     group by b.brand, w.k, w.div
  ),
  m as (
    select brand, k, jsonb_build_object(
      'spend', round(coalesce(spend, 0), 2),
      'impressions', round(coalesce(impressions, 0), 1), 'clicks', round(coalesce(clicks, 0), 1),
      'msg_started', round(coalesce(msg_started, 0), 1), 'form_leads', round(coalesce(form_leads, 0), 1),
      'leads', round(coalesce(leads, 0), 1), 'booked', round(coalesce(booked, 0), 1), 'attended', round(coalesce(attended, 0), 1),
      'cost_per_msg', case when msg_started > 0 then round(spend / msg_started, 2) end,
      'cost_per_lead', case when leads > 0 then round(spend / leads, 2) end,
      'cost_per_booking', case when booked > 0 then round(spend / booked, 2) end,
      'cost_per_attended', case when attended > 0 then round(spend / attended, 2) end) v
    from agg
  )
  select jsonb_agg(jsonb_build_object('brand', x.brand,
           'day', (select v from m where m.brand = x.brand and k = 'day'),
           'prev', (select v from m where m.brand = x.brand and k = 'prev'),
           'avg7', (select v from m where m.brand = x.brand and k = 'avg7')) order by x.ord)
    into brands
    from (values ('all', 1), ('sono', 2), ('dr_dina', 3)) x(brand, ord);

  -- ---------- one row per ad that spent on the day or the day before ----------
  with t as (
    select x.ad_id, max(x.ad_name) ad_name, max(x.campaign_id) campaign_id, max(x.campaign_name) campaign_name, max(x.brand) brand,
           coalesce(sum(x.spend) filter (where x.day = d), 0) spend,
           coalesce(sum(x.spend) filter (where x.day = d - 1), 0) prev_spend,
           coalesce(sum(x.impressions) filter (where x.day = d), 0) impressions,
           coalesce(sum(x.msg_started) filter (where x.day = d), 0) msg_started,
           coalesce(sum(x.leads) filter (where x.day = d), 0) form_leads,
           max(x.synced_at) synced_at
      from public.meta_ads_daily x where x.day in (d, d - 1) group by x.ad_id
  ),
  st as (select a.platform_ad_id, upper(a.status) status from public.meta_ads a)
  select coalesce(jsonb_agg(jsonb_build_object(
           'ad_id', t.ad_id, 'ad_name', t.ad_name, 'campaign_id', t.campaign_id, 'campaign_name', t.campaign_name, 'brand', t.brand,
           'status', st.status,
           'spend', round(t.spend, 2), 'prev_spend', round(t.prev_spend, 2),
           'impressions', t.impressions, 'msg_started', t.msg_started, 'form_leads', t.form_leads,
           'results', t.msg_started + t.form_leads,
           'result_kind', case when t.form_leads > t.msg_started then 'form' else 'chat' end,
           'cost_per_result', case when t.msg_started + t.form_leads > 0 then round(t.spend / (t.msg_started + t.form_leads), 2) end,
           'stopped', (t.prev_spend > 0 and t.spend = 0),
           'started', (t.prev_spend = 0 and t.spend > 0))
         order by t.spend desc, t.prev_spend desc, t.ad_name), '[]'::jsonb)
    into ads
    from t left join st on st.platform_ad_id = t.ad_id;

  -- ---------- alerts ----------
  with x as (select e from jsonb_array_elements(ads) e),
  camp as (   -- cost per booking per campaign code over the last 7 days, against the screen's target
    select substring(z.campaign_name from '(?:^|[\s|])([A-Z]{2,4}\d(?:-[A-Z])?)(?=$|[\s|])') code, max(z.campaign_name) campaign_name, max(z.brand) brand,
           sum(z.spend) spend
      from public.meta_ads_daily z where z.day between d - 6 and d group by 1
  ),
  cbk as (
    select substring(coalesce(c.campaign_name, '') from '(?:^|[\s|])([A-Z]{2,4}\d(?:-[A-Z])?)(?=$|[\s|])') code,
           count(*) filter (where public.lead_counts_booked(l.id)) booked
      from public.leads l
      left join lateral (select y.campaign_name from public.meta_ads_daily y
                          where y.campaign_id = coalesce(l.meta_campaign_id, (select q.campaign_id from public.meta_ads_daily q where q.ad_id = l.meta_ad_id order by q.day desc limit 1))
                          order by y.day desc limit 1) c on true
     where (l.meta_campaign_id is not null or l.meta_ad_id is not null)
       and l.received_at >= ((d - 6)::timestamp at time zone 'Africa/Cairo') and l.received_at < ((d + 1)::timestamp at time zone 'Africa/Cairo')
     group by 1
  ),
  a as (
    select 1 ord, jsonb_build_object('kind', 'no_results', 'ad_name', e ->> 'ad_name', 'campaign_name', e ->> 'campaign_name', 'brand', e ->> 'brand',
             'spend', (e ->> 'spend')::numeric) j
      from x where (e ->> 'spend')::numeric >= 25 and (e ->> 'results')::int = 0
    union all
    select 2, jsonb_build_object('kind', 'rejected', 'ad_name', e ->> 'ad_name', 'campaign_name', e ->> 'campaign_name', 'brand', e ->> 'brand', 'status', e ->> 'status')
      from x where e ->> 'status' in ('DISAPPROVED', 'WITH_ISSUES')
    union all
    select 3, jsonb_build_object('kind', 'over_target', 'code', camp.code, 'campaign_name', camp.campaign_name, 'brand', camp.brand,
             'booked', coalesce(cbk.booked, 0),
             'cost_per_booking', case when coalesce(cbk.booked, 0) > 0 then round(camp.spend / cbk.booked, 2) end,
             'target_cost', public.ads_num(p_targets -> camp.code))
      from camp left join cbk on cbk.code = camp.code
     where camp.code is not null and public.ads_num(p_targets -> camp.code) > 0 and camp.spend > 0
       and (coalesce(cbk.booked, 0) = 0 and camp.spend > public.ads_num(p_targets -> camp.code)
            or coalesce(cbk.booked, 0) > 0 and camp.spend / cbk.booked > public.ads_num(p_targets -> camp.code))
  )
  select coalesce(jsonb_agg(j order by ord), '[]'::jsonb) into alerts from a;

  select max(finished_at) into last_ok from public.meta_ads_sync_runs where status = 'success';
  select jsonb_build_object('status', status, 'started_at', started_at, 'finished_at', finished_at) into last_run
    from public.meta_ads_sync_runs order by started_at desc limit 1;

  r := jsonb_build_object('day', d, 'today', (now() at time zone 'Africa/Cairo')::date,
         'last_sync_at', last_ok, 'last_run', last_run,
         'brands', coalesce(brands, '[]'::jsonb), 'ads', ads, 'alerts', alerts);
  if public.money_scope() = 'all' then return r || jsonb_build_object('money_hidden', false); end if;
  return public.ads_money_strip(r, 6) || jsonb_build_object('money_hidden', true);
end $$;
revoke all on function public.ads_daily_report(date, jsonb) from public, anon;
grant execute on function public.ads_daily_report(date, jsonb) to authenticated;
comment on function public.ads_daily_report(date, jsonb) is 'التقرير اليومي للإعلانات (المالك 2026-12-09) — قراءة فقط، الفلوس لـ money_scope() = all بس';

notify pgrst, 'reload schema';
commit;
