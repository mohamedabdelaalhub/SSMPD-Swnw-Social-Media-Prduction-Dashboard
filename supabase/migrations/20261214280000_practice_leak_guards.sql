-- «وضع التجربة» P3 — leak guards (owner 2026-12-14 via main chat 9: «absolutely nothing from training may reach finance, stock,
-- WhatsApp/SMS outbox, approvals bell, leads/patients, reports»). Training = a NON-LIVE clinic_reception workspace (mode <> 'live').
-- From the read-only audit (postings, shifts, stock bridges, outbox drain, booking notices, report_workspaces reports, staff targets,
-- dept_net / month-end / doctor statements, lead sync, archive linking are ALREADY live-only), this file closes the reception-side gaps:
--   r1  a provider of a non-live workspace never carries a real doctor_key (BEFORE trigger) — keeps every "trial has no real link" guard true;
--   r2  public.clinic_review_inbox (wrapped; previous body → clinic_reception.review_inbox_before_live_only) drops every item whose
--       workspace_id belongs to a non-live workspace (source fixes, supplies mode, service swaps, every reception-requests section …);
--   r3  clinic_reception.request_decision_notify (trigger on ~10 tables): returns at once for a row of a non-live workspace — no bell,
--       no realtime notice, no toast;
--   r4  clinic_reception.notify_nursing (trigger on appointments): returns at once for a non-live workspace — no staff_notifications;
--   r5  approval cases: clinic_reception.approval_alerts_sweep and public.clinic_rcm_day_summary read live workspaces only;
--   r6  public.kpi_hub_aggregates counts live appointments only.
-- In-place patches are anchored (each anchor exactly once) and the old bodies are saved in clinic_reception.practice_guard_saved_defs.
-- Finance-side gaps (waiver terms, patient bank accounts, InstaPay reference check, holds conversion, desk payout) are Finance 4's.
-- Live behaviour is unchanged: every guard is "not live → skip". Nothing removed.
-- Rollback: supabase/rollbacks/20261214280000_practice_leak_guards.rollback.sql — Live dry-run: tests/practice-leak-guards-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.practice_guard_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('clinic_reception.request_decision_notify()') is null
     or to_regprocedure('clinic_reception.notify_nursing()') is null or to_regprocedure('clinic_reception.approval_alerts_sweep(date)') is null
     or to_regprocedure('public.clinic_rcm_day_summary(uuid,date,date,uuid)') is null or to_regprocedure('public.kpi_hub_aggregates(integer)') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.practice_guard_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.practice_guard_saved_defs enable row level security;
revoke all on clinic_reception.practice_guard_saved_defs from public, anon, authenticated;

create function clinic_reception.ws_is_live(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live')
$$;
revoke all on function clinic_reception.ws_is_live(uuid) from public, anon, authenticated;

-- r1
create function clinic_reception.provider_trial_no_doctor_key() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.doctor_key is not null and not clinic_reception.ws_is_live(new.workspace_id) then new.doctor_key := null; end if;
  return new;
end $$;
revoke all on function clinic_reception.provider_trial_no_doctor_key() from public, anon, authenticated;
create trigger trg_provider_trial_no_doctor_key before insert or update of doctor_key, workspace_id on clinic_reception.providers
  for each row execute function clinic_reception.provider_trial_no_doctor_key();

-- r3 / r4 / r5 / r6: anchored in-place patches
do $$
declare d text; n int; sig text; a text; b text; i int;
  p text[] := array[
    -- r3: a decided row of a non-live workspace notifies nobody (rows without workspace_id — finance tables — are unchanged)
    'clinic_reception.request_decision_notify()',
    $a$begin
  begin
    if st is null$a$,
    $b$begin
  if r ? 'workspace_id' and nullif(r->>'workspace_id', '') is not null and not clinic_reception.ws_is_live((r->>'workspace_id')::uuid) then return new; end if;
  begin
    if st is null$b$,
    -- r4
    'clinic_reception.notify_nursing()',
    $a$begin
  begin
    day := (new.starts_at at time zone 'Africa/Cairo')::date;$a$,
    $b$begin
  if not clinic_reception.ws_is_live(new.workspace_id) then return new; end if;
  begin
    day := (new.starts_at at time zone 'Africa/Cairo')::date;$b$,
    -- r5a
    'clinic_reception.approval_alerts_sweep(date)',
    $a$      from clinic_reception.approval_cases c
      cross join lateral$a$,
    $b$      from clinic_reception.approval_cases c
      join clinic_reception.workspaces pw_ on pw_.id = c.workspace_id and pw_.mode = 'live'
      cross join lateral$b$,
    -- r5b
    'public.clinic_rcm_day_summary(uuid,date,date,uuid)',
    $a$      from clinic_reception.approval_cases c
     where case when whole$a$,
    $b$      from clinic_reception.approval_cases c
      join clinic_reception.workspaces pw_ on pw_.id = c.workspace_id and pw_.mode = 'live'
     where case when whole$b$,
    -- r6
    'public.kpi_hub_aggregates(integer)',
    $a$arrived_at from clinic_reception.appointments)$a$,
    $b$arrived_at from clinic_reception.appointments ap_ where clinic_reception.ws_is_live(ap_.workspace_id))$b$];
begin
  i := 1;
  while i < array_length(p, 1) loop
    sig := p[i]; a := p[i + 1]; b := p[i + 2];
    d := pg_get_functiondef(sig::regprocedure);
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception '% : نقطة الربط موجودة % مرة', sig, n; end if;
    insert into clinic_reception.practice_guard_saved_defs values (sig, d);
    execute replace(d, a, b);
    i := i + 3;
  end loop;
end $$;

-- r2: the reviewers' inbox lists live workspaces only
do $$ begin
  alter function public.clinic_review_inbox() rename to review_inbox_before_live_only;
  alter function public.review_inbox_before_live_only() set schema clinic_reception;
end $$;
revoke all on function clinic_reception.review_inbox_before_live_only() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- practice_leak_guards wrapper
declare r jsonb := clinic_reception.review_inbox_before_live_only(); k text; out jsonb := '{}'::jsonb; v jsonb;
begin
  if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
  for k, v in select * from jsonb_each(r) loop
    if jsonb_typeof(v) = 'array' then
      v := coalesce((select jsonb_agg(e order by o) from jsonb_array_elements(v) with ordinality x(e, o)
                      where not (jsonb_typeof(e) = 'object' and nullif(e->>'workspace_id', '') is not null
                                 and not clinic_reception.ws_is_live((e->>'workspace_id')::uuid))), '[]'::jsonb);
    end if;
    out := out || jsonb_build_object(k, v);
  end loop;
  return out;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
commit;
