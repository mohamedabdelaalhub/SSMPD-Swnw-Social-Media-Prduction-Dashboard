-- Rollback of 20261224310000_claude_asks_live: the signals go (they hold no question and no answer), claude_questions() goes back to its text of 20261224290000. Questions and answers stay.
-- An open page goes back to looking every 5 minutes and on returning to it. Undo this file before 20261224290000.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('public.claude_ask_signals') is null then raise exception 'الملف مش مطبق'; end if; end $$;
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
drop trigger ask_signal on modreq.questions;
drop function modreq.ask_signal();
drop function public.claude_questions_pulse();
drop table public.claude_ask_signals;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
