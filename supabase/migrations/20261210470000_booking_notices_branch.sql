-- Booking notifications per branch (owner 2026-12-10: «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»). public.app_toasts_feed() — the
-- «حجز جديد» toasts / booking notices — listed every branch's bookings. Each notice carries its workspace (clinic_reception.workspaces.branch_id),
-- so it is now shown only when that workspace's branch is one the person reads now (public.branch_read_ids(), 20261210460000): Zamzam picked →
-- Zamzam's only; Sono → unchanged; «كل الفروع» (sees-all) → all; a Zamzam-only account never sees Sono's, and the reverse.
-- One exact anchored patch (count checked, previous body saved) + public.workspace_in_scope(workspace). The «decisions» part is per recipient
-- and unchanged. Every live workspace is Sono today → byte-identical for every account.
-- Rollback: supabase/rollbacks/20261210470000_booking_notices_branch.rollback.sql — live dry-run: tests/booking-notices-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.booking_notices_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.app_toasts_feed()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'workspaces' and column_name = 'branch_id')
    then raise exception 'محتاج 20261210460000_leads_branch (branch_read_ids) الأول'; end if;
end $$;

create table public.booking_notices_branch_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.booking_notices_branch_saved_defs enable row level security;
revoke all on public.booking_notices_branch_saved_defs from public, anon, authenticated;
insert into public.booking_notices_branch_saved_defs(name, def) values ('app_toasts_feed', pg_get_functiondef('public.app_toasts_feed()'::regprocedure));

create function public.workspace_in_scope(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w, (select public.branch_read_ids() ids) s
                  where w.id = p_workspace and (s.ids is null or coalesce(w.branch_id, public.default_branch_id()) = any(s.ids))) $$;
revoke all on function public.workspace_in_scope(uuid) from public, anon;
grant execute on function public.workspace_in_scope(uuid) to authenticated;

do $$
declare d text := pg_get_functiondef('public.app_toasts_feed()'::regprocedure); n int;
  a text := '          and public.booking_notice_visible(b.doctor_key)
';
  b text := '          and public.booking_notice_visible(b.doctor_key)
          and public.workspace_in_scope(b.workspace_id)
';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في app_toasts_feed اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
commit;
