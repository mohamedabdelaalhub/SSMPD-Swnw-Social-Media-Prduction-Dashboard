-- «وضع التجربة» timeout (owner phone 2026-12-15): the training space is built by clinic_reception.training_reset, whose availability
-- insert fires the HR statement trigger clinic_people.flex_on_availability → clinic_people.flex_refresh(today … today+92), a full
-- recompute of the flex shifts that can also wait on HR locks. Flex shifts read LIVE availability only (clinic_people.flex_periods joins
-- workspaces.mode = 'live'), so a change to non-live (training / trial) availability can never change them: the trigger now returns
-- at once when none of the changed rows belongs to a live workspace. Live availability is unchanged (same refresh as before).
-- One anchored in-place patch (old body saved in clinic_people.flex_skip_saved_def). Nothing removed.
-- Rollback: supabase/rollbacks/20261215510000_flex_skip_non_live.rollback.sql — Live dry-run: tests/flex-skip-non-live-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$
declare d text; a text := E'  if not exists (select 1 from clinic_people.flex_links) then return null; end if;\n';
begin
  if to_regclass('clinic_people.flex_skip_saved_def') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'flex_on_availability anchor not found exactly once — review'; end if;
  create table clinic_people.flex_skip_saved_def(sig text primary key, def text not null);
  alter table clinic_people.flex_skip_saved_def enable row level security;
  revoke all on clinic_people.flex_skip_saved_def from public, anon, authenticated;
  insert into clinic_people.flex_skip_saved_def values ('clinic_people.flex_on_availability()', d);
  execute replace(d, a, a ||
    E'  -- flex_skip_non_live: flex shifts read live availability only — a training / trial change never moves them\n' ||
    E'  if tg_op = ''INSERT'' then\n    if not exists (select 1 from flex_new f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  elsif tg_op = ''DELETE'' then\n    if not exists (select 1 from flex_old f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  elsif not exists (select 1 from flex_new f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then\n' ||
    E'    if not exists (select 1 from flex_old f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  end if;\n');
end $$;
commit;
