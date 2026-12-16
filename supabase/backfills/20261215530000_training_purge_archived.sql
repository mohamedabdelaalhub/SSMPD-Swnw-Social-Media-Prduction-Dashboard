-- ⚠ DESTRUCTIVE, ONE TIME — apply ONLY on the owner's explicit words, AFTER 20261215530000_reception_today_fast.
-- Purges the reception rows (copied catalog, demo patients, practice bookings / visits / journal, members, audit) of every ARCHIVED
-- «وضع التجربة» space (workspaces.training AND training_archived_at IS NOT NULL AND mode = 'trial'). The workspace rows themselves stay.
-- Never touches the live workspace, personal trial spaces or the ACTIVE training space (clinic_reception.training_purge refuses them),
-- and stops with nothing deleted if any row outside clinic_reception carries one of those workspace ids.
-- Record: clinic_reception.training_purge_log keeps, per purged space, the row counts per table (before = what was deleted).
-- There is no data rollback (training rows only); the log is the evidence.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '300s';
do $$ begin
  if to_regprocedure('clinic_reception.training_purge(uuid)') is null then raise exception 'طبّق 20261215530000_reception_today_fast الأول'; end if;
end $$;
create table if not exists clinic_reception.training_purge_log(
  workspace_id uuid not null, purged_at timestamptz not null default now(), result jsonb not null, primary key (workspace_id, purged_at));
alter table clinic_reception.training_purge_log enable row level security;
revoke all on clinic_reception.training_purge_log from public, anon, authenticated;
do $$ declare w uuid; r jsonb; begin
  for w in select id from clinic_reception.workspaces where training and training_archived_at is not null and mode = 'trial' order by created_at loop
    r := clinic_reception.training_purge(w);
    insert into clinic_reception.training_purge_log(workspace_id, result) values (w, r);
    raise notice 'purged %: % rows', w, r->>'rows';
  end loop;
end $$;
select workspace_id, result->>'rows' rows_deleted, result->'tables' per_table from clinic_reception.training_purge_log order by purged_at;
commit;
