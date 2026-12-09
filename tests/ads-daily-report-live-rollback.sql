-- Live dry-run for 20261209120000_ads_daily_report.sql («التقرير اليومي للإعلانات»). ONE transaction ending in ROLLBACK, run as postgres
-- AFTER 20261205220000 (money scope PR3) and 20261205300000 (lead_counts_booked). Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/ads-daily-report-sql.cjs checks it).
-- Real accounts (primary or extra role, first active one of each): page_manager, approver, general_manager, super_admin (allowed),
-- designer, customer_service, reception (refused).
-- Expected (one row per check in the final SELECT, all ok = true):
--   page_manager / approver: ok, money_hidden = true, no money key anywhere (ads_money_key), same counts as the GM;
--   general_manager / super_admin: ok, money_hidden = false, day spend = sum(meta_ads_daily.spend) for that day;
--   designer / customer_service / reception: refused 42501;
--   nothing written: meta_ads_daily / leads / meta_ads_sync_runs row counts unchanged.
begin;
savepoint adr_guard;
select set_config('adr_live.in_txn', 'yes', true);
create temp table adr_res(n serial, step text, who text, expected text, actual text, ok boolean);
create temp table adr_people(label text, admin_id uuid, user_id uuid);
create temp table adr_counts as select (select count(*) from public.meta_ads_daily) d, (select count(*) from public.leads) l, (select count(*) from public.meta_ads_sync_runs) s;
do $p$
declare r text;
begin
  if current_setting('adr_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  foreach r in array array['page_manager', 'approver', 'general_manager', 'super_admin', 'designer', 'customer_service', 'reception'] loop
    insert into adr_people select r, a.id, a.user_id from public.admins a
     where a.active and a.user_id is not null and (a.role = r or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r))
       and (r not in ('designer', 'customer_service', 'reception') or (a.role not in ('page_manager', 'approver', 'general_manager', 'super_admin')
            and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('page_manager', 'approver', 'general_manager', 'super_admin'))))
     order by (a.role = r) desc, a.created_at limit 1;
  end loop;
end
$p$;

-- >>> body >>>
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
-- <<< body <<<

create temp table adr_calls(who text, status text, val jsonb);
do $c$
declare p record; v jsonb; st text; d date := (now() at time zone 'Africa/Cairo')::date - 1;
begin
  for p in select * from adr_people loop
    st := 'ok'; v := null;
    begin
      perform set_config('request.jwt.claim.sub', p.user_id::text, true);
      perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      v := public.ads_daily_report(d, '{"PHY1": 120, "LZF1-F": 45, "DEN1": 105}'::jsonb);
      execute 'reset role';
    exception when others then st := 'error ' || sqlstate; v := to_jsonb(left(sqlerrm, 120));
    end;
    execute 'reset role';
    insert into adr_calls values (p.label, st, v);
  end loop;
end
$c$;

insert into adr_res(step, who, expected, actual, ok)
select 'call', c.who,
  case when c.who in ('designer', 'customer_service', 'reception') then 'refused 42501'
       when c.who in ('general_manager', 'super_admin') then 'ok, money_hidden false, spend = table'
       else 'ok, money_hidden true, no money key, same booked as GM' end,
  c.status || ' ' || left(coalesce(c.val::text, ''), 140),
  case when c.who in ('designer', 'customer_service', 'reception') then c.status = 'error 42501'
       when c.who in ('general_manager', 'super_admin') then c.status = 'ok' and c.val -> 'money_hidden' = 'false'::jsonb
         and (c.val #>> '{brands,0,day,spend}')::numeric = (select round(coalesce(sum(spend), 0), 2) from public.meta_ads_daily where day = (c.val ->> 'day')::date)
       else c.status = 'ok' and c.val -> 'money_hidden' = 'true'::jsonb
         and not exists (select 1 from jsonb_path_query(c.val, 'strict $.**') o, jsonb_path_query(o, '$.keyvalue()') kv
                          where jsonb_typeof(o) = 'object' and public.ads_money_key(kv ->> 'key') and jsonb_typeof(kv -> 'value') <> 'boolean')
         and c.val #> '{brands,0,day,booked}' = (select g.val #> '{brands,0,day,booked}' from adr_calls g where g.who = 'general_manager')
  end
from adr_calls c;
insert into adr_res(step, who, expected, actual, ok)
select 'nothing written', 'postgres', 'same row counts', (select d || '/' || l || '/' || s from adr_counts),
       (select d = (select count(*) from public.meta_ads_daily) and l = (select count(*) from public.leads) and s = (select count(*) from public.meta_ads_sync_runs) from adr_counts);
insert into adr_res(step, who, expected, actual, ok)
select 'accounts', string_agg(label, ', '), 'page manager + approver + GM at least', count(*)::text,
       bool_or(label = 'page_manager') and bool_or(label = 'approver') and bool_or(label = 'general_manager') from adr_people;

select n, step, who, expected, actual, ok from adr_res order by n;
rollback;
