-- Live rollback test for 20261201120000_lead_net_ads_supplies.sql («صافي ربح الليدز بعد المستلزمات والإعلانات», owner 2026-11-30
-- «موافق» on mockup lead-net-costs, rule 9). Run the WHOLE file as postgres, AFTER 20261201110000 and BEFORE this apply.
-- ONE transaction, ends with ROLLBACK — nothing is kept. Read-only feature: no fixture, the real data of the last 30 days and all time.
--   A) a real general manager and a real super admin read lead_revenue_summary for the 4 groups: totals carry supplies / ads,
--      net = collected − doctor − referral − platform − supplies − ads, and every group's rows add up to the totals (±1 EGP rounding);
--   B) totals.ads = all Meta spend in the period (independent sum of meta_ads_daily) — the detail shows it per page (sono / dr_dina);
--      totals.supplies = an independent sum of included + sale issues on lead visits;
--   C) a real customer_service account and Mazen (reception) are refused (42501);
--   D) the rollback body restores the previous summary (no supplies key) and drops the helpers.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is not null then
    raise exception '20261201120000 already applied — this dry-run is for before the apply'; end if;
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null then
    raise exception 'apply 20261201110000 first'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

-- ===== migration body (20261201120000_lead_net_ads_supplies.sql, without begin / commit) =====

do $$ begin
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null
     or to_regclass('public.meta_ads_daily') is null or to_regclass('clinic_reception.movements') is null then
    raise exception 'طبّق نسب «تمت الخدمة» لخدمة العملاء (20261201110000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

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

create function clinic_reception.lead_meta_campaign(p_lead uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(l.meta_campaign_id, ''),
                  (select d.campaign_id from public.meta_ads_daily d where d.ad_id = l.meta_ad_id and d.campaign_id is not null order by d.day desc limit 1))
    from public.leads l where l.id = p_lead
$$;
revoke all on function clinic_reception.lead_meta_campaign(uuid) from public, anon, authenticated;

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

-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('migration body applied in this transaction', to_regprocedure('clinic_reception.lead_ad_rows(date,date)') is not null, null);

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; gm record; su record; cs record; who record; g text; r jsonb; t jsonb; err text;
  f date := (now() at time zone 'Africa/Cairo')::date - 30; tt date := (now() at time zone 'Africa/Cairo')::date; per record;
  s numeric; spend numeric; sup numeric; bad text := ''; brands text;
begin
  select a.id, a.user_id, 'general_manager' k into gm from public.admins a where a.active and a.user_id is not null
     and (a.role = 'general_manager' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'general_manager'))
   order by (a.role = 'general_manager') desc, a.name limit 1;
  select a.id, a.user_id, 'super_admin' k into su from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.name limit 1;
  select a.id, a.user_id into cs from public.admins a where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service'))
     and a.role not in ('super_admin', 'general_manager')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager'))
   order by a.name limit 1;
  insert into _r(step, ok, detail) values ('general manager + super admin + customer_service accounts', gm.id is not null and su.id is not null and cs.id is not null, null);
  if gm.id is null or su.id is null then return; end if;

  -- A) both manager roles, 4 groups, last 30 days and all time
  for who in select gm.user_id uid, 'general_manager' k union all select su.user_id, 'super_admin' loop
    perform set_config('request.jwt.claims', json_build_object('sub', who.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', who.uid::text, true);
    for per in select f pf, tt pt, '30 days' lbl union all select null::date, null::date, 'all time' loop
      foreach g in array array['agent', 'department', 'source', 'campaign'] loop
        begin execute 'set local role authenticated'; r := public.lead_revenue_summary(per.pf, per.pt, g); execute 'reset role'; err := null;
        exception when others then execute 'reset role'; err := sqlerrm; r := null; end;
        if err is not null then bad := bad || who.k || '/' || per.lbl || '/' || g || ': ' || left(err, 60) || '; '; continue; end if;
        t := r->'totals';
        if not (t ? 'supplies' and t ? 'ads') then bad := bad || g || ': no supplies/ads; '; end if;
        if abs((t->>'net')::numeric - ((t->>'collected')::numeric - (t->>'doctor')::numeric - (t->>'referral')::numeric - (t->>'platform')::numeric
               - (t->>'supplies')::numeric - (t->>'ads')::numeric)) > 0.01 then bad := bad || g || ': net formula; '; end if;
        select coalesce(sum((e->>'net')::numeric), 0) into s from jsonb_array_elements(r->'rows') e;
        if abs(s - (t->>'net')::numeric) > 1 then bad := bad || who.k || '/' || per.lbl || '/' || g || ': rows ' || s || ' ≠ total ' || (t->>'net') || '; '; end if;
      end loop;
    end loop;
  end loop;
  insert into _r(step, ok, detail) values ('A: GM + super admin, 4 groups × (30 days, all time): net formula, rows add up to the total', bad = '', nullif(bad, ''));

  -- B) independent sums (30 days)
  perform set_config('request.jwt.claims', json_build_object('sub', gm.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm.user_id::text, true);
  execute 'set local role authenticated'; t := public.lead_revenue_summary(f, tt, 'agent')->'totals'; execute 'reset role';
  select coalesce(sum(d.spend), 0) into spend from public.meta_ads_daily d where d.day between f and tt;
  select string_agg(coalesce(b, 'بدون صفحة') || ' ' || round(x, 2), ' · ') into brands
    from (select d.brand b, sum(d.spend) x from public.meta_ads_daily d where d.day between f and tt group by d.brand) q;
  insert into _r(step, ok, detail) values ('B: totals.ads = all Meta spend in the 30 days', abs((t->>'ads')::numeric - spend) <= 0.01,
    'ads ' || (t->>'ads') || ' · spend ' || spend || ' · per page: ' || coalesce(brands, '-'));
  select coalesce(round(sum(-m.quantity * m.unit_cost), 2), 0) into sup
    from clinic_reception.attributions at join clinic_reception.appointments a on a.id = at.appointment_id
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' join clinic_reception.visits v on v.appointment_id = a.id
    join clinic_reception.orders o on o.visit_id = v.id join clinic_reception.movements m on m.source_id = o.id and m.kind in ('included', 'sale')
   where at.lead_id is not null and (m.created_at at time zone 'Africa/Cairo')::date between f and tt;
  insert into _r(step, ok, detail) values ('B: totals.supplies = included + sale issues on lead visits (30 days)', abs((t->>'supplies')::numeric - sup) <= 0.01,
    'supplies ' || (t->>'supplies') || ' · independent ' || sup || ' · collected ' || (t->>'collected') || ' · net ' || (t->>'net'));

  -- C) refused roles
  for who in select cs.user_id uid, 'customer_service' k union all select mazen, 'reception (Mazen)' loop
    if who.uid is null then continue; end if;
    perform set_config('request.jwt.claims', json_build_object('sub', who.uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', who.uid::text, true);
    begin execute 'set local role authenticated'; r := public.lead_revenue_summary(f, tt, 'agent'); execute 'reset role'; err := 'accepted';
    exception when insufficient_privilege then execute 'reset role'; err := 'refused';
              when others then execute 'reset role'; err := sqlerrm; end;
    insert into _r(step, ok, detail) values ('C: ' || who.k || ' refused', err = 'refused', err);
  end loop;
end $t$;

-- D) rollback body (supabase/rollbacks/20261201120000_lead_net_ads_supplies.rollback.sql, without begin / commit)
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
    select case g when 'agent' then coalesce(clinic_reception.lead_booking_agent(x.appointment_id)::text, l.assigned_to::text, '')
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
drop function if exists clinic_reception.lead_ad_rows(date, date);
drop function if exists clinic_reception.lead_meta_campaign(uuid);
drop function if exists clinic_reception.lead_supply_rows(date, date);
insert into _r(step, ok, detail) values ('D: rollback body restores the previous summary and drops the helpers',
  to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is null and to_regprocedure('clinic_reception.lead_ad_rows(date,date)') is null
  and to_regprocedure('clinic_reception.lead_meta_campaign(uuid)') is null
  and (select position('supplies' in prosrc) = 0 from pg_proc where oid = 'public.lead_revenue_summary(date,date,text)'::regprocedure), null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['migration body applied in this transaction', 'general manager + super admin + customer_service accounts',
    'A: GM + super admin, 4 groups × (30 days, all time): net formula, rows add up to the total', 'B: totals.ads = all Meta spend in the 30 days',
    'B: totals.supplies = included + sale issues on lead visits (30 days)', 'C: customer_service refused', 'C: reception (Mazen) refused',
    'D: rollback body restores the previous summary and drops the helpers']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
