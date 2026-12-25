-- «كلود بيسألك» near-instant (owner 2026-12-24 «عايز التواصل بينكم شبه فوري»): an open dashboard knows within seconds that a question, or an answer, came.
--   public.claude_ask_signals: ONE row per person — the person, a counter and the time. No question, no answer, no name. Written only by the trigger below,
--   read only by its own person (RLS), and published to realtime, like request_decision_notices / system_alert_notices. (Those two were not reused: every row in
--   them is shown in the bell as a decision or a system alert.)
--   Who is told: a question asked or closed → its employee and the super admins; an answer or a correction → the same.
--   public.claude_questions_pulse(): my counter, one number — the page's check each minute when realtime is down, and at once on returning to it.
--   A signal that fails never stops a question or an answer.
-- Rollback: supabase/rollbacks/20261224310000_claude_asks_live.rollback.sql · Live dry-run: tests/claude-asks-signals-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.questions') is null or to_regprocedure('modreq.ask_owner()') is null then raise exception 'طبّق 20261224290000 الأول'; end if;
  if to_regclass('public.claude_ask_signals') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.claude_ask_signals(
  recipient_admin_id uuid primary key references public.admins(id) on delete cascade,
  n bigint not null default 1,
  at timestamptz not null default now());
alter table public.claude_ask_signals enable row level security;
revoke all on public.claude_ask_signals from public, anon, authenticated, service_role;
grant select on public.claude_ask_signals to authenticated;
create policy claude_ask_signals_own on public.claude_ask_signals for select to authenticated using (recipient_admin_id = public.my_admin_id());

create function modreq.ask_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into public.claude_ask_signals as s (recipient_admin_id)
    select a.id from public.admins a where a.active and (a.id = new.admin_id or a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role = 'super_admin')) order by a.id
    on conflict (recipient_admin_id) do update set n = s.n + 1, at = now();
  return null;
exception when others then return null;
end $$;
revoke all on function modreq.ask_signal() from public, anon, authenticated, service_role;
create trigger ask_signal after insert or update of status, answered_at on modreq.questions for each row execute function modreq.ask_signal();

create function public.claude_questions_pulse() returns bigint language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.n from public.claude_ask_signals s where s.recipient_admin_id = public.my_admin_id()), 0) $$;
revoke all on function public.claude_questions_pulse() from public, anon, service_role;
grant execute on function public.claude_questions_pulse() to authenticated;

-- the same list + the counter it belongs to, so nothing that came in between is missed (same rights: the function is replaced, not dropped)
-- grant-decision: public.claude_questions
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then execute 'alter publication supabase_realtime add table public.claude_ask_signals'; end if;
end $$;
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
