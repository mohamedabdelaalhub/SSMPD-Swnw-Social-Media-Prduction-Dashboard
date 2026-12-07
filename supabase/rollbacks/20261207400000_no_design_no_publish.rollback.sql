-- Rollback of 20261207400000_no_design_no_publish: removes the «no design, no publish» trigger and its function.
-- guard_content_transition() was never changed by the migration, so nothing else needs restoring. No data is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'content_items_design_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception '20261207400000 مش متطبّق'; end if;
end $$;
drop trigger content_items_design_before_publish on public.content_items;
drop function public.guard_design_before_publish();
commit;
