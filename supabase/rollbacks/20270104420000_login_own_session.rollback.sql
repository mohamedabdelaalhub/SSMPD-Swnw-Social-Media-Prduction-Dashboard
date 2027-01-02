-- Rollback of 20270104420000_login_own_session. The recorded sign-ins stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop policy "own read session" on public.login_sessions;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
