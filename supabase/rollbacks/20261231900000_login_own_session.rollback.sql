-- Rollback of 20261231900000_login_own_session. The recorded sign-ins stay.
begin;
set local lock_timeout = '5s';
drop policy "own read session" on public.login_sessions;
commit;
