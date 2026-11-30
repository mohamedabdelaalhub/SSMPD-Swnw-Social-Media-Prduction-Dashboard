-- «إيرادات العملاء المحتملين» (owner 2026-11-29: «عايز كمان الاسعار اللي بنحصلها من الليد تبقى بتتسجل اوتوماتيك على ادارة الليدز
-- والتواصل، وتسمع فيه الارباح منها»; mockup docs/ui-references/mockups/lead-revenue.html approved «موافق»; answers: collected AND
-- centre net together · totals for general manager / super admin only, customer service sees the collected amount of its own leads
-- only · the manually uploaded lead_invoices stay a separate figure, never added to the automatic one).
-- READ-ONLY. Nothing is written; the numbers come from what reception already records:
--   * a lead's visits = visits of appointments whose attribution carries the lead (clinic_reception.attributions.lead_id), live only;
--   * collected (per invoice of those visits) = allocations in the period − approved credit_note / service_void requests on that
--     invoice in the period (never below 0). Discounts are already off the invoice;
--   * costs of an executed service, in the share actually collected (collected / invoice amount, at most 1):
--       doctor   = net 2120 of the order (doctor_fee / doctor_contractual / doctor_credit_note / doctor_fee_platform)
--                  − 1194 debit of doctor_receivable_platform — the same journal sources as report_order_costs (+ the platform fix);
--       referral = net 2120 of referral_fee / referral_reversal / referral_restore (report_order_costs);
--       platform = clinic_reception.platform_cut(order, net) — the platform's share (فيزيتا / اكشف / كلينيدو) on كشف / استشارة;
--     centre net = collected − doctor − referral − platform.
--   public.lead_revenue_summary(from, to, group) — super_admin / general_manager only. group = agent | department | source | campaign.
--     agent = the lead's assigned employee (none → «الاستقبال — دون موظف مسؤول»), department = leads.requested_department,
--     source / campaign = frozen in the booking attribution (same rule as lead_booking_funnel_by). bookings = lead appointments
--     created in the period that were not cancelled. Empty from / to = all time.
--   public.lead_collected(p_lead) — same visibility as the leads list (lead_latest_booking): collected total, visits, last collection.
--     No doctor / net figures.
--   + fixes the unassigned-lead hole in public.lead_latest_booking (see the FIX note below).
-- Rollback: supabase/rollbacks/20261129200000_lead_revenue.rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_reception.allocations') is null or to_regclass('clinic_reception.requests') is null
     or to_regclass('clinic_reception.journal_lines') is null or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null
     or to_regprocedure('public.lead_latest_booking(uuid)') is null or to_regprocedure('public.has_leads_archive_grant()') is null then
    raise exception 'مكونات الحسابات أو ربط الليدز بالحجز غير موجودة';
  end if;
  if to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- one row per invoice of a lead's visit (internal; not granted)
create function clinic_reception.lead_revenue_rows(p_from date, p_to date)
returns table(lead_id uuid, appointment_id uuid, source text, campaign text, invoice_id uuid, collected numeric,
              doctor numeric, referral numeric, platform numeric, last_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  with lv as (
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign, v.id visit_id
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
      join clinic_reception.visits v on v.appointment_id = a.id
     where t.lead_id is not null),
  inv as (
    select lv.*, i.id invoice_id, i.amount, i.order_id, i.workspace_id,
           coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id
                      and (p_from is null or (al.created_at at time zone 'Africa/Cairo')::date >= p_from)
                      and (p_to is null or (al.created_at at time zone 'Africa/Cairo')::date <= p_to)), 0) paid,
           coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = i.workspace_id and r.subject_id = i.id
                      and r.kind in ('credit_note', 'service_void') and r.status = 'approved'
                      and (p_from is null or (r.created_at at time zone 'Africa/Cairo')::date >= p_from)
                      and (p_to is null or (r.created_at at time zone 'Africa/Cairo')::date <= p_to)), 0) back,
           (select max(al.created_at) from clinic_reception.allocations al where al.invoice_id = i.id) last_at
      from lv join clinic_reception.invoices i on i.visit_id = lv.visit_id),
  c as (
    select inv.*, greatest(inv.paid - inv.back, 0) got, o.id oid, o.status ostatus,
           round(o.price * o.quantity * (1 - o.discount / 100), 2) onet
      from inv left join clinic_reception.orders o on o.id = inv.order_id)
  select c.lead_id, c.appointment_id, c.source, c.campaign, c.invoice_id, c.got,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0 else round(least(c.got / nullif(c.amount, 0), 1) * (
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid
                        and j.source in ('doctor_fee', 'doctor_contractual', 'doctor_credit_note', 'doctor_fee_platform')), 0)
           - coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid and j.source = 'doctor_receivable_platform'), 0)), 2) end,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0 else round(least(c.got / nullif(c.amount, 0), 1) *
           coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                      where j.workspace_id = c.workspace_id and j.source_id = c.oid
                        and j.source in ('referral_fee', 'referral_reversal', 'referral_restore')), 0), 2) end,
         case when c.oid is null or c.ostatus <> 'completed' or c.got = 0 then 0
              else round(least(c.got / nullif(c.amount, 0), 1) * coalesce(clinic_reception.platform_cut(c.oid, c.onet), 0), 2) end,
         c.last_at
    from c
$$;
revoke all on function clinic_reception.lead_revenue_rows(date, date) from public, anon, authenticated;

create function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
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

create function public.lead_collected(p_lead uuid) returns jsonb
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
  return v;
end $$;
revoke all on function public.lead_collected(uuid) from public, anon;
grant execute on function public.lead_collected(uuid) to authenticated;

-- FIX (found while testing this file): in lead_latest_booking (20261129170000) a lead with NO assigned employee made the
-- customer-service check NULL, and «not (… or NULL …)» is NULL → no refusal: any customer service account could read the last
-- booking of an unassigned lead. Same body, the check is now coalesce(l.assigned_to = me, false). The rollback restores the old body.
create or replace function public.lead_latest_booking(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; r record;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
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
