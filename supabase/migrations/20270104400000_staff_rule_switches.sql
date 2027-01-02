-- One row of switches for the rules of the full check that are still waiting for the owner's people to choose (staff and publishing).
-- Every switch is OFF, and OFF means what the dashboard does today. Turning one on is a decision, written by hand here; no screen changes it.
--   leave_cancel_whole    HR may cancel a whole approved leave that did not happen (20270104410000)
--   request_withdraw      who wrote a request may take it back while it waits for its review (20270104410000)
--   leaver_collect_first  the file of a leaver who owes is not closed before the reference of the collection (20270104408000)
--   leaver_lock_by_hr     closing a leaver's file by HR also switches off his sign-in; OFF: only the super admin's visit does it, as today (20270104408000)
--   shift_past_days       how many days back new hours of a shift may start, 0 to 31; 0 = from today (20270104404000)
--   no_past_schedule      a post may not be scheduled more than 15 minutes in the past (20270104412000)
-- staff_rules() is read by the screens of every signed-in person: it holds no name and no amount.
-- Rollback: supabase/rollbacks/20270104400000_staff_rule_switches.rollback.sql (last, after the files that read it)
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('public.staff_rule_switches') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create table public.staff_rule_switches(
  id boolean primary key default true check (id),
  leave_cancel_whole boolean not null default false,
  request_withdraw boolean not null default false,
  leaver_collect_first boolean not null default false,
  leaver_lock_by_hr boolean not null default false,
  shift_past_days integer not null default 0 check (shift_past_days between 0 and 31),
  no_past_schedule boolean not null default false);
insert into public.staff_rule_switches default values;
alter table public.staff_rule_switches enable row level security;
revoke all on public.staff_rule_switches from public, anon, authenticated;
create function public.staff_rules() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select to_jsonb(s) - 'id' from public.staff_rule_switches s
$$;
revoke all on function public.staff_rules() from public, anon;
grant execute on function public.staff_rules() to authenticated;
-- grant-decision: public.staff_rules
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
