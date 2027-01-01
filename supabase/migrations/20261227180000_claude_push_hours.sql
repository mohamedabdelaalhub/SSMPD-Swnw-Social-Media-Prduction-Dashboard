-- The hours of the phone notifications of «كلود بيسألك» become the owner's own setting (owner 2026-12-27 «خلي مواعيد الاشعارات اعداد في لوحة التحكم اقدر اتحكم فيها انا»).
--   * After 20261227120000. Nothing changes until he edits it: the team 10:00 to 23:00 Cairo, his own notifications at any time.
--   * modreq.push_window() is the only function changed: it reads the row instead of the two fixed times. push_due() and the script on the server stay as they are.
--   * A question outside the hours is not lost: push_due() skips the person without writing anything, and it goes when the hours open, if he has not answered by then.
--   * Read and changed by the account of modreq.is_decider() only, not by any other super admin. Every change is a line in modreq.push_hours_log.
-- Rollback: supabase/rollbacks/20261227180000_claude_push_hours.rollback.sql · Live dry-run: tests/claude-push-hours-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.push_devices') is null or to_regprocedure('modreq.push_window(boolean, timestamptz)') is null then raise exception 'طبّق 20261227120000 الأول'; end if;
  if to_regclass('modreq.push_hours') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- the setting (one row) and who changed it, both closed ----------
create table modreq.push_hours(
  one boolean primary key default true check (one),
  any_time boolean not null default false,          -- the team
  from_at time not null default '10:00',
  to_at time not null default '23:00',
  own_limited boolean not null default false,       -- the owner's own notifications: false = any time
  own_from time not null default '09:00',
  own_to time not null default '23:00',
  at timestamptz not null default now(),
  check (from_at <> to_at and own_from <> own_to),
  check (greatest(from_at, to_at, own_from, own_to) < time '24:00'));
insert into modreq.push_hours default values;
create table modreq.push_hours_log(
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  admin_id uuid references public.admins(id) on delete set null,
  was jsonb not null,
  became jsonb not null);
alter table modreq.push_hours enable row level security;
alter table modreq.push_hours_log enable row level security;
revoke all on modreq.push_hours, modreq.push_hours_log from public, anon, authenticated, service_role;

-- ---------- the one place that knows the hours ----------
-- how many seconds from p_at a notification may still arrive; 0 = not now (push_due skips him, so the question waits and goes when the hours open).
-- The start is inside, the end is outside. A start after the end passes midnight: 14:00 to 02:00 = from 14:00 until 02:00 of the next day.
create or replace function modreq.push_window(p_own boolean, p_at timestamptz) returns int language sql stable set search_path = pg_catalog as $$
  select case when h.free then 43200
      when case when h.a < h.b then t::time >= h.a and t::time < h.b else t::time >= h.a or t::time < h.b end
        then greatest(60, floor(extract(epoch from (t::date + case when h.a > h.b and t::time >= h.a then 1 else 0 end + h.b) at time zone 'Africa/Cairo' - p_at)))::int
      else 0 end
    from (select p_at at time zone 'Africa/Cairo' t) x,
      (select case when p_own then not s.own_limited else s.any_time end free, case when p_own then s.own_from else s.from_at end a, case when p_own then s.own_to else s.to_at end b from modreq.push_hours s) h $$;

-- ---------- the card in «لوحة التحكم»: the owner's account only (modreq.is_decider(), as in «الأسئلة والقرارات») ----------
create function modreq.push_hours_now() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('any', s.any_time, 'from', to_char(s.from_at, 'HH24:MI'), 'to', to_char(s.to_at, 'HH24:MI'), 'own', s.own_limited, 'own_from', to_char(s.own_from, 'HH24:MI'), 'own_to', to_char(s.own_to, 'HH24:MI')) from modreq.push_hours s $$;
-- null for everybody else: the page then shows nothing
create function public.claude_push_hours() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when modreq.is_decider() then modreq.push_hours_now() end $$;
create function public.claude_push_hours_save(p_any boolean, p_from text, p_to text, p_own boolean, p_own_from text, p_own_to text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare was jsonb; became jsonb; x text;
begin
  if modreq.is_decider() is not true then raise exception 'مواعيد الإشعارات بتتغيّر من حساب المالك بس' using errcode = '42501'; end if;
  if p_any is null or p_own is null then raise exception 'الاختيار ناقص. اقفل النافذة وافتحها تاني.' using errcode = '22023'; end if;
  foreach x in array array[p_from, p_to, p_own_from, p_own_to] loop
    if coalesce(x, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'اكتب الوقت «من» و«إلى»' using errcode = '22023'; end if;
  end loop;
  if p_from = p_to or p_own_from = p_own_to then raise exception 'وقت البداية والنهاية زي بعض. غيّر واحد منهم، أو اختار «في أي وقت».' using errcode = '22023'; end if;
  perform 1 from modreq.push_hours for update;   -- two saves at once: one after the other, each with its own line
  was := modreq.push_hours_now();
  update modreq.push_hours set any_time = p_any, from_at = p_from::time, to_at = p_to::time, own_limited = p_own, own_from = p_own_from::time, own_to = p_own_to::time, at = now();
  became := modreq.push_hours_now();
  if became is distinct from was then insert into modreq.push_hours_log(admin_id, was, became) values (public.my_admin_id(), was, became); end if;
  return became;
end $$;

-- the two lists below cover every function of this file:
-- grant-decision: modreq.push_window
-- grant-decision: modreq.push_hours_now
-- grant-decision: public.claude_push_hours
-- grant-decision: public.claude_push_hours_save
revoke all on function modreq.push_window(boolean, timestamptz), modreq.push_hours_now() from public, anon, authenticated, service_role;
revoke all on function public.claude_push_hours(), public.claude_push_hours_save(boolean, text, text, boolean, text, text) from public, anon, service_role;
grant execute on function public.claude_push_hours(), public.claude_push_hours_save(boolean, text, text, boolean, text, text) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
