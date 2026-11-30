-- «تمت الخدمة» على الليد تتنسب لموظف خدمة العملاء اللي حجز — مش لموظف الاستقبال (owner 2026-11-30, explicit order, via main chat 7):
--   «مهم جدا ان لما يبقى فيه ليد وموظف خدمة العملاء يعمل له حجز خدمة تروح للريسبشن، ولما يخلص في الريسبشن يسمع في الليد ان
--    الخدمة تمت، اللي عملها موظف خدمة العملاء مش الخدمة من الريسبشن مباشرة».
-- Before: visit_close (clinic_reception_command) sets the lead to service_done and trg_log_lead_status_change writes
--   lead_status_log.changed_by = effective_admin_id() = the reception employee who closed the visit — the CS employee got nothing.
-- Now:
--   1) clinic_reception.lead_booking_agent(appointment) — internal. The customer service employee credited with a lead booking:
--        the employee who created the booking, if customer service (role or extra role) — the normal «احجز للمريض» path;
--        else leads.booked_by if customer service; else leads.assigned_to.
--   2) trigger lead_service_done_credit — AFTER UPDATE OF current_status on public.leads, only when the lead becomes service_done
--      AND it has a completed visit of a live booking made from the lead. If the person who made the change is not that agent:
--        * the service_done row just written in lead_status_log gets changed_by = the agent;
--        * a lead attempt by the agent: «تمت الخدمة في الاستقبال — الحجز: <agent> · قفل الزيارة: <reception> · <doctor> — <day>»
--          (result 'other', status_at_attempt 'service_done') — the reception employee who closed the visit stays visible here.
--      A service_done set by hand without a completed lead visit is unchanged (the person who set it stays).
--   3) public.lead_revenue_summary — group 'agent' now uses the same agent per booking (was leads.assigned_to). Totals, the other
--      groups and the permission check are unchanged; with no customer-service booker it still falls back to assigned_to.
-- Past rows are NOT rewritten here (205 service_done rows on live) — a separate step only if the owner asks for it.
-- Reviewed, unchanged: report_staff_productivity / report_lead_response / lead_booking_funnel(_by) count booked & service_done by
--   leads.assigned_to (the assignee) — the same person in the normal path. leads_activity_events reads lead_status_log.changed_by,
--   so new service_done rows now show under the CS employee.
-- Rollback: supabase/rollbacks/20261201110000_lead_service_done_credit.rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.lead_revenue_summary(date,date,text)') is null or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null
     or to_regprocedure('public.effective_admin_id()') is null or to_regclass('clinic_reception.attributions') is null
     or to_regclass('public.admin_extra_roles') is null or to_regclass('public.lead_status_log') is null then
    raise exception 'طبّق إيرادات العملاء المحتملين (20261129200000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- 1) who gets the credit for a lead booking
create function clinic_reception.lead_booking_agent(p_appointment uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  with b as (
    select a.created_by, l.booked_by, l.assigned_to
      from clinic_reception.appointments a
      join clinic_reception.attributions t on t.appointment_id = a.id and t.lead_id is not null
      join public.leads l on l.id = t.lead_id
     where a.id = p_appointment),
  cs as (
    select ad.id from public.admins ad where ad.role = 'customer_service'
    union select e.admin_id from public.admin_extra_roles e where e.role = 'customer_service')
  select case when b.created_by in (select id from cs) then b.created_by
              when b.booked_by in (select id from cs) then b.booked_by
              else b.assigned_to end
    from b
$$;
revoke all on function clinic_reception.lead_booking_agent(uuid) from public, anon, authenticated;

-- 2) service_done from reception → credited to the agent
create function clinic_reception.lead_service_done_credit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare appt uuid; doc text; day timestamptz; agent uuid; actor uuid := public.effective_admin_id(); note text;
begin
  if new.current_status is distinct from 'service_done' or old.current_status is not distinct from 'service_done' then return new; end if;
  select a.id, p.name, a.starts_at into appt, doc, day
    from clinic_reception.attributions t
    join clinic_reception.appointments a on a.id = t.appointment_id
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    join clinic_reception.visits v on v.appointment_id = a.id and v.status = 'completed'
    left join clinic_reception.providers p on p.id = a.provider_id
   where t.lead_id = new.id
   order by v.closed_at desc nulls last, a.starts_at desc
   limit 1;
  if appt is null then return new; end if;
  agent := clinic_reception.lead_booking_agent(appt);
  if agent is null or agent is not distinct from actor then return new; end if;
  update public.lead_status_log s set changed_by = agent
   where s.id = (select x.id from public.lead_status_log x
                  where x.lead_id = new.id and x.new_status = 'service_done' and x.changed_at >= now()
                  order by x.changed_at desc limit 1);
  note := 'تمت الخدمة في الاستقبال — الحجز: ' || coalesce((select name from public.admins where id = agent), '—')
          || coalesce(' · قفل الزيارة: ' || (select name from public.admins where id = actor), '')
          || ' · ' || coalesce(doc, '') || ' — ' || to_char(day at time zone 'Africa/Cairo', 'YYYY-MM-DD');
  if not exists (select 1 from public.lead_attempts where lead_id = new.id and notes = note) then
    insert into public.lead_attempts(lead_id, employee_id, result, notes, status_at_attempt) values (new.id, agent, 'other', note, 'service_done');
  end if;
  return new;
end $$;
revoke all on function clinic_reception.lead_service_done_credit() from public, anon, authenticated;

create trigger lead_service_done_credit after update of current_status on public.leads
  for each row execute function clinic_reception.lead_service_done_credit();

-- 3) «حسب الموظف» in lead revenue = the CS employee who booked (same body as 20261129200000 except the 'agent' key)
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

commit;
