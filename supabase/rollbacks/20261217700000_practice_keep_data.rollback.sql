-- Rollback of 20261217700000_practice_keep_data: restores training_reset / training_nightly / clinic_reception_training byte-for-byte,
-- training_current as before, and the nightly job (pg_cron). Own training spaces are ARCHIVED first (kept, not deleted) so that after
-- the column goes none of them is taken for the branch's shared space.
begin;
do $$ begin if to_regclass('clinic_reception.practice_keep_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if; end $$;
update clinic_reception.workspaces set training_archived_at = now() where training and training_archived_at is null and training_owner is not null;
do $$ begin
  execute (select def from clinic_reception.practice_keep_saved_defs where name = 'training_reset');
  execute (select def from clinic_reception.practice_keep_saved_defs where name = 'training_nightly');
  execute (select def from clinic_reception.practice_keep_saved_defs where name = 'clinic_reception_training');
end $$;
create or replace function clinic_reception.training_current(p_branch uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from clinic_reception.workspaces where training and training_archived_at is null and mode = 'trial'
     and branch_id is not distinct from p_branch order by created_at desc limit 1
$$;
revoke all on function clinic_reception.training_current(uuid) from public, anon, authenticated;
drop function clinic_reception.training_build_own(uuid, uuid);
drop function clinic_reception.training_own(uuid);
drop index clinic_reception.workspaces_training_own;
alter table clinic_reception.workspaces drop column training_owner;
do $$ declare j boolean := true; begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    execute 'select exists (select 1 from cron.job where jobname = ''ssmpd-training-nightly'')' into j;
    if not j then execute 'select cron.schedule(''ssmpd-training-nightly'', ''30 2 * * *'', ''select clinic_reception.training_nightly();'')'; end if;
  end if;
end $$;
drop table clinic_reception.practice_keep_saved_defs;
notify pgrst, 'reload schema';
commit;
