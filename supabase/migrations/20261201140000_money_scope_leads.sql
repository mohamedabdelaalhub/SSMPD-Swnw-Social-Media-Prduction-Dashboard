-- «فصل الأرقام المالية» PR1 — the money scope + leads (owner 2026-12-01: «عايز افصل الارقام والماليات عن موظف خدمة العملاء او
-- اي حد تاني مش مطلوب يشوف التفاصيل دي»; matrix approved; «موافق على اقتراحات فصل الأرقام»).
--   public.money_scope() — 'all'       super_admin / general_manager / financial_manager / accountant (primary OR extra role)
--                          'reception' reception (patient due / collection / receipts / own shift only)
--                          'none'      every other role (customer service, nursing, page manager, designer, …): counts only
--     The highest scope wins, so an account with an extra finance role keeps seeing everything.
--   1) public.lead_collected — 'none' gets the number of visits only («إجمالي المحصّل» and «تاريخ آخر تحصيل» are no longer sent).
--   2) public.lead_invoices — rows (with amount) are readable directly only by money scopes: the customer-service branch of
--      "lead_invoices select" and the leads-archive grant (for a non-finance role) lose direct SELECT. The lead file reads
--      invoices through the new public.lead_invoice_rows(p_lead): same visibility as before (super, GM, reception, the
--      assigned customer-service employee, the archive grant), amount only for 'all' / 'reception'.
--      Side effect (wanted): ads_roi_by_campaign (security invoker) no longer gives an archive-grant page manager lead revenue.
--   3) public.lead_revenue_summary — allowed for money_scope() = 'all' (adds financial manager + accountant; owner answer 7).
--      Body otherwise identical to 20261201120000.
-- Edge functions in the same PR: leads-list (stats: income figures only for 'all'), lead-invoice-upload (amount not echoed back
-- to a 'none' caller). Rollback: supabase/rollbacks/20261201140000_money_scope_leads.rollback.sql
-- Live dry-run (rolled back): tests/money-scope-leads-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.lead_supply_rows(date,date)') is null or to_regprocedure('public.lead_collected(uuid)') is null then
    raise exception 'طبّق صافي الليدز بعد المستلزمات والإعلانات (20261201120000) أولًا';
  end if;
  if to_regprocedure('public.money_scope()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- money scope ----------
create function public.money_scope() returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when public.my_admin_id() is null then 'none'
    when public.has_role('super_admin') or public.has_role('general_manager')
      or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
    when public.has_role('reception') then 'reception'
    else 'none' end;
$$;
revoke all on function public.money_scope() from public, anon;
grant execute on function public.money_scope() to authenticated, service_role;
comment on function public.money_scope() is 'فصل الأرقام المالية (2026-12-01): all = super/GM/FM/accountant, reception = reception, none = everyone else (counts only)';

-- ---------- 1) lead_collected ----------
create or replace function public.lead_collected(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; v jsonb;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  select jsonb_build_object('collected', coalesce(round(sum(r.collected), 2), 0),
           'visits', count(distinct r.appointment_id) filter (where r.collected > 0),
           'last_collected_at', to_char(max(r.last_at) filter (where r.collected > 0) at time zone 'Africa/Cairo', 'YYYY-MM-DD'))
    into v from clinic_reception.lead_revenue_rows(null, null) r where r.lead_id = p_lead;
  -- فصل الأرقام المالية: no amount (and no payment date) for a role outside the money scopes — the visit count stays
  if public.money_scope() = 'none' then v := jsonb_build_object('visits', v -> 'visits', 'money_hidden', true); end if;
  return v;
end $$;
revoke all on function public.lead_collected(uuid) from public, anon;
grant execute on function public.lead_collected(uuid) to authenticated;

-- ---------- 2) lead_invoices ----------
drop policy if exists "lead_invoices select" on public.lead_invoices;
create policy "lead_invoices select" on public.lead_invoices
  for select using (public.is_super() or public.has_role('general_manager') or public.has_role('reception'));
drop policy if exists "leads archive grant select" on public.lead_invoices;
create policy "leads archive grant select" on public.lead_invoices
  for select to authenticated using (public.has_leads_archive_grant() and public.money_scope() <> 'none');

create function public.lead_invoice_rows(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; show_amount boolean;
begin
  if me is null or not (public.can_access_leads() or public.has_leads_archive_grant()) then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  -- same visibility the old "lead_invoices select" policy + the archive grant gave
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  show_amount := public.money_scope() <> 'none';
  return coalesce((select jsonb_agg(case when show_amount then to_jsonb(i) else to_jsonb(i) - 'amount' end order by i.uploaded_at desc)
                     from public.lead_invoices i where i.lead_id = p_lead), '[]'::jsonb);
end $$;
revoke all on function public.lead_invoice_rows(uuid) from public, anon;
grant execute on function public.lead_invoice_rows(uuid) to authenticated;

-- ---------- 3) lead_revenue_summary: money scope 'all' (adds financial manager + accountant) ----------
create or replace function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.money_scope() <> 'all' then
    raise exception 'إيرادات العملاء المحتملين متاحة للإدارة والحسابات فقط' using errcode = '42501';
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

notify pgrst, 'reload schema';
commit;
