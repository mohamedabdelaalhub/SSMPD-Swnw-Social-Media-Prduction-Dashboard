-- Leads per branch — step B1b-1: the 10 definer RPCs the leads screen calls (owner 2026-12-10: «كل فرع لوحده ف الليدز» + on Zamzam's
-- screenshots «الحاجات دي كلها المفروض ما تظهرش في زمزم»). They are SECURITY DEFINER, so the restrictive «leads_branch_scope» RLS of
-- 20261210460000 does not reach them: each now reads only the leads of the branches the person reads now (public.branch_read_ids()):
--   leads_dashboard_kpis, lead_card_facts, lead_booking_funnel, lead_booking_funnel_by, lead_revenue_summary, leads_activity_feed,
--   clinic_reception_patient_leads (lists) · lead_collected, lead_invoice_rows, lead_latest_booking (one lead: another branch's lead →
--   the existing «الليد ده مش متاح لحسابك»).
-- + public.lead_row_in_scope(lead) for rows that carry a lead id (no lead = the default branch, Sono: ad spend with no lead, activity
-- without a lead). 16 exact anchored patches on the bodies read live 2026-12-10 (md5 checked in tests/helpers/leads-rpcs-branch-live-defs.json):
-- each anchor must be found exactly once, every previous body is saved first. Every lead is Sono today → byte-identical for Sono readers
-- and «كل الفروع»; Zamzam picked → Zamzam's leads only. No money, permission or other behaviour changes.
-- Rollback: supabase/rollbacks/20261210490000_leads_rpcs_branch.rollback.sql — live dry-run: tests/leads-rpcs-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.leads_rpcs_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.lead_in_scope(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch الأول'; end if;
end $$;

create table public.leads_rpcs_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.leads_rpcs_branch_saved_defs enable row level security;
revoke all on public.leads_rpcs_branch_saved_defs from public, anon, authenticated;

create function public.lead_row_in_scope(p_lead uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select s.ids is null or case when p_lead is null then public.default_branch_id() = any(s.ids)
                               else exists (select 1 from public.leads l where l.id = p_lead and l.branch_id = any(s.ids)) end
    from (select public.branch_read_ids() ids) s $$;
revoke all on function public.lead_row_in_scope(uuid) from public, anon;
grant execute on function public.lead_row_in_scope(uuid) to authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table lrb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into lrb_patch(fn, a, b) values
  ('public.clinic_reception_patient_leads(uuid,uuid)', $q$where public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me);$q$, $q$where ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[])) and (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me));$q$),
  ('public.lead_booking_funnel(date,date)', $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) x$q$, $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))) x$q$),
  ('public.lead_booking_funnel_by(date,date,text)', $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) x$q$, $q$where (l.created_at at time zone 'Africa/Cairo')::date between p_from and p_to and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))) x$q$),
  ('public.lead_card_facts(uuid[])', $q$from public.leads x where x.id = any(p_ids) and (wide or x.assigned_to = me)),$q$, $q$from public.leads x where x.id = any(p_ids) and (wide or x.assigned_to = me) and ((select public.branch_read_ids()) is null or x.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.lead_collected(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_invoice_rows(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_latest_booking(uuid)', $q$select * into l from public.leads where id = p_lead;$q$, $q$select * into l from public.leads where id = p_lead and public.lead_in_scope(p_lead);$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),$q$, $q$with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$s as (select * from clinic_reception.lead_supply_rows(p_from, p_to)),$q$, $q$s as (select * from clinic_reception.lead_supply_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to)),$q$, $q$ad as (select * from clinic_reception.lead_ad_rows(p_from, p_to) z where public.lead_row_in_scope(z.lead_id)),$q$),
  ('public.lead_revenue_summary(date,date,text)', $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id)$q$, $q$where t.lead_id is not null and clinic_reception.lead_sourced(t.appointment_id) and public.lead_row_in_scope(t.lead_id)$q$),
  ('public.leads_activity_feed(uuid,date,date,integer)', $q$x where x.admin_id is not distinct from p_admin order by$q$, $q$x where x.admin_id is not distinct from p_admin and public.lead_row_in_scope(x.lead_id) order by$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where l.created_at >= t0 and l.created_at < t1),$q$, $q$where l.created_at >= t0 and l.created_at < t1 and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$from public.leads l where l.current_status = any(closed_set)),$q$, $q$from public.leads l where l.current_status = any(closed_set) and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where public.lead_counts_booked(l.id)),$q$, $q$where public.lead_counts_booked(l.id) and ((select public.branch_read_ids()) is null or l.branch_id = any((select public.branch_read_ids())::uuid[]))),$q$),
  ('public.leads_dashboard_kpis(date,date)', $q$where i.uploaded_at >= t0 and i.uploaded_at < t1)$q$, $q$where i.uploaded_at >= t0 and i.uploaded_at < t1 and ((select public.branch_read_ids()) is null or ld.branch_id = any((select public.branch_read_ids())::uuid[])))$q$);
  for f in select distinct p.fn::regprocedure from lrb_patch p loop
    insert into public.leads_rpcs_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.leads_rpcs_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from lrb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.leads_rpcs_branch_saved_defs) <> 10 then raise exception 'عدد الدوال مش 10'; end if;
end $$;
commit;
