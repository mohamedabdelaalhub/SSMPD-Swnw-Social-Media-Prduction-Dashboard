-- Rollback of 20261206110000_masa_archive_money_scope.sql: «أرشيف ماسا» returns amounts to every allowed role again.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.masa_archive_lookup_before_money_scope(jsonb)') is null then raise exception 'إخفاء مبالغ أرشيف ماسا مش متطبّق'; end if;
end $$;
drop function public.masa_archive_lookup(jsonb);
alter function public.masa_archive_lookup_before_money_scope(jsonb) rename to masa_archive_lookup;
revoke all on function public.masa_archive_lookup(jsonb) from public, anon;
grant execute on function public.masa_archive_lookup(jsonb) to authenticated;
commit;
