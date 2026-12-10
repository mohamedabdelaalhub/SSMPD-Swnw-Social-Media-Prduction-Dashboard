-- Leads per branch — step B1b-3: the reports center (owner 2026-12-10: «كل فرع لوحده ف الليدز»). Four reports already take the report's
-- own «الفرع» filter (p_branch) and apply it to the clinic data through public.report_workspaces(p_branch), but their LEADS parts ignored it
-- (live read 2026-12-10): report_daily_flash «leads_new», report_lead_response (all of it), report_staff_productivity (lead attempts +
-- assigned leads), report_ad_funnel (Meta ad spend — Sono's pages: counted only with «كل الفروع» or the default branch).
-- Now the leads parts follow p_branch exactly like the rest of the report: «كل الفروع» (null) → unchanged; a branch → that branch's leads only.
-- The reports still open on «كل الفروع» (owner 2026-12-06) — no screen change. 5 exact anchored patches (each found exactly once, previous
-- bodies saved first). Every lead is Sono today → byte-identical with «كل الفروع» and with the Sono branch picked in the report.
-- Rollback: supabase/rollbacks/20261210530000_reports_leads_branch.rollback.sql — live dry-run: tests/reports-leads-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.reports_leads_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch الأول'; end if;
end $$;

create table public.reports_leads_branch_saved_defs (fn regprocedure primary key, def text not null, saved_at timestamptz not null default now());
alter table public.reports_leads_branch_saved_defs enable row level security;
revoke all on public.reports_leads_branch_saved_defs from public, anon, authenticated;

do $$
declare r record; f regprocedure; d text; n int;
begin
  create temp table rlb_patch(seq serial, fn text, a text, b text) on commit drop;
  insert into rlb_patch(fn, a, b) values
  ('public.report_daily_flash(date,uuid)', $q$(select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d)$q$, $q$(select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d and (p_branch is null or l.branch_id = p_branch))$q$),
  ('public.report_lead_response(date,date,uuid)', $q$from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to)$q$, $q$from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or l.branch_id = p_branch))$q$),
  ('public.report_staff_productivity(date,date,uuid)', $q$from public.lead_attempts where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to group by employee_id$q$, $q$from public.lead_attempts where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or exists (select 1 from public.leads lx where lx.id = public.lead_attempts.lead_id and lx.branch_id = p_branch)) group by employee_id$q$),
  ('public.report_staff_productivity(date,date,uuid)', $q$from public.leads where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to group by assigned_to$q$, $q$from public.leads where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to and (p_branch is null or branch_id = p_branch) group by assigned_to$q$),
  ('public.report_ad_funnel(date,date,uuid)', $q$from public.meta_ads_daily where day between p_from and p_to group by$q$, $q$from public.meta_ads_daily where day between p_from and p_to and (p_branch is null or p_branch = public.default_branch_id()) group by$q$);
  for f in select distinct p.fn::regprocedure from rlb_patch p loop
    insert into public.reports_leads_branch_saved_defs(fn, def) values (f, pg_get_functiondef(f));
  end loop;
  for f in select fn from public.reports_leads_branch_saved_defs loop
    d := pg_get_functiondef(f);
    for r in select * from rlb_patch p where p.fn::regprocedure = f order by p.seq loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> 1 then raise exception 'نقطة التعديل رقم % في % اتغيرت (لقيتها % مرة) — راجع', r.seq, f, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
  end loop;
  if (select count(*) from public.reports_leads_branch_saved_defs) <> 4 then raise exception 'عدد الدوال مش 4'; end if;
end $$;
commit;
