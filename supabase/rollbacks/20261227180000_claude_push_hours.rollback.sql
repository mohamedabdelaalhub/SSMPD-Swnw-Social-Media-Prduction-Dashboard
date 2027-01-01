-- Rollback of 20261227180000_claude_push_hours: the hours are fixed again (the team 10:00 to 23:00, the owner any time), as in 20261227120000. The setting and its log go.
-- Run it before the rollback of 20261227120000.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.push_hours') is null then raise exception 'الملف ده مش مطبق'; end if; end $$;
create or replace function modreq.push_window(p_own boolean, p_at timestamptz) returns int language sql stable set search_path = pg_catalog as $$
  select case when p_own then 43200 when t::time < time '10:00' or t::time >= time '23:00' then 0 else greatest(60, floor(extract(epoch from t::date + time '23:00' - t)))::int end
    from (select p_at at time zone 'Africa/Cairo' t) x $$;
drop function public.claude_push_hours_save(boolean, text, text, boolean, text, text), public.claude_push_hours(), modreq.push_hours_now();
drop table modreq.push_hours_log, modreq.push_hours;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
