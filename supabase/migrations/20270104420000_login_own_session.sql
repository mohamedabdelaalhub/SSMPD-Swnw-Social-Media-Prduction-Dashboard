-- Staff sign-ins are recorded (check of the content and tasks area, H-F17).
-- Before: the screen writes the sign-in and reads its id back in the same request (it needs the id for «last seen» and the sign-out). Only the owner and
--   the general manager could read login_sessions, so the whole request was refused for the other 18 roles and the login log showed managers only.
-- Now: a person reads their own rows, and nobody else's. Who reads the whole log, and who may write what, are unchanged.
-- Rollback: supabase/rollbacks/20270104420000_login_own_session.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'login_sessions' and policyname = 'own read session') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create policy "own read session" on public.login_sessions for select to authenticated using (admin_id = (select public.my_admin_id()));
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
