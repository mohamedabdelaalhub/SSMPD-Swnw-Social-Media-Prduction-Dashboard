-- «وضع التجربة» red card / slow reception (owner phone 2026-12-15; main chat 9 diag4b on live: owner snapshot(training) ≥ 30 s,
-- snapshot(live) 2.75 s; 13,909 doctor_agreements of which 11,832 belong to 6 ARCHIVED training spaces; «agreements valid today» =
-- 1,480 ms with clinic_reception.today() vs 2 ms with a constant). Three causes, three additive fixes — behaviour unchanged:
-- (b) today() per row. clinic_reception.today() carries SET search_path (so it is never inlined) and calls business_day(), which is
--     SECURITY DEFINER, which calls business_day_cutoff(), SECURITY DEFINER again, which reads clinic_reception.settings — three
--     function calls with two security switches and a table read for EVERY row a reception query filters by «today». Now:
--       * clinic_reception.business_day_cutoff_cached(): plain plpgsql, reads the cutoff ONCE per transaction (the SECURITY DEFINER
--         business_day_cutoff(), unchanged) and keeps it in the transaction-local setting ssmpd.bd_cutoff; a change of
--         settings.business_day_cutoff clears it (trigger), so a later read in the same transaction sees the new cutoff;
--       * clinic_reception.business_day(ts) and clinic_reception.today(): the same expressions, without SECURITY DEFINER / SET clauses
--         (all names are schema-qualified), so the planner inlines them and only the cheap cached cutoff runs per row.
--     Identical results: 04:00 Cairo cutoff (or whatever settings say), Cairo DST included — tests/reception-today-fast-sql.cjs
--     compares old and new on every 15 minutes of 2026 + the 03:59 / 04:00 edges + both DST switches.
-- (c) indexes: doctor_agreements(workspace_id, provider_id) (only the pkey existed), availability(workspace_id, starts_at).
-- (a) growth: every «ابدأ تدريب جديد» / nightly build copies ~1.4k services + ~2k agreements + slots into a NEW training space and
--     the archived ones were kept forever. clinic_reception.training_purge(ws) deletes the reception rows of ONE archived training
--     space (refuses a live, a personal-trial or the active training space; rows referenced from outside reception make it stop with
--     nothing deleted), and training_reset now purges the branch's previously archived spaces after archiving (best effort — a
--     purge problem never blocks the reset). The ONE-TIME cleanup of the spaces already archived is NOT in this file: it is the
--     separate, destructive step supabase/backfills/20261215530000_training_purge_archived.sql (owner's words required).
--     training_reset also copies only the agreements the live workspace really has (~100 instead of ~2k per space; a doctor without a
--     doctor_key gets its 0 % agreement at execution — sync_doctor_contract, 20261126160000).
-- Rollback: supabase/rollbacks/20261215530000_reception_today_fast.rollback.sql — Live dry-run: tests/reception-today-fast-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.business_day_cutoff_cached()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.business_day_cutoff()') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null
     or to_regprocedure('clinic_reception.today()') is null or to_regprocedure('clinic_reception.training_reset(uuid,uuid)') is null then
    raise exception 'مكونات يوم الشغل أو التدريب ناقصة'; end if;
end $$;

create table clinic_reception.today_fast_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.today_fast_saved_defs enable row level security;
revoke all on clinic_reception.today_fast_saved_defs from public, anon, authenticated;
insert into clinic_reception.today_fast_saved_defs
select s, pg_get_functiondef(s::regprocedure) from unnest(array['clinic_reception.business_day(timestamptz)', 'clinic_reception.today()',
  'clinic_reception.training_reset(uuid,uuid)']) s;

-- (b) ------------------------------------------------------------------------------------------------ cheap «today»
create function clinic_reception.business_day_cutoff_cached() returns time language plpgsql stable as $$
declare v text := current_setting('ssmpd.bd_cutoff', true);
begin
  if v is null or v = '' then
    v := clinic_reception.business_day_cutoff()::text;
    perform set_config('ssmpd.bd_cutoff', v, true);   -- this transaction only
  end if;
  return v::time;
end $$;
revoke all on function clinic_reception.business_day_cutoff_cached() from public, anon;
grant execute on function clinic_reception.business_day_cutoff_cached() to authenticated;

create function clinic_reception.business_day_cutoff_forget() returns trigger language plpgsql as $$
begin
  perform set_config('ssmpd.bd_cutoff', '', true);
  return null;
end $$;
revoke all on function clinic_reception.business_day_cutoff_forget() from public, anon, authenticated;
create trigger business_day_cutoff_forget after update or insert on clinic_reception.settings
  for each statement execute function clinic_reception.business_day_cutoff_forget();

create or replace function clinic_reception.business_day(p_at timestamptz default now()) returns date
language sql stable as $$
  select ((p_at at time zone 'Africa/Cairo') - (clinic_reception.business_day_cutoff_cached() - time '00:00'))::date
$$;
alter function clinic_reception.business_day(timestamptz) security invoker;
create or replace function clinic_reception.today() returns date language sql stable as $f$
  select ((now() at time zone 'Africa/Cairo') - (clinic_reception.business_day_cutoff_cached() - time '00:00'))::date
$f$;
alter function clinic_reception.today() reset all;
alter function clinic_reception.business_day(timestamptz) reset all;
revoke all on function clinic_reception.business_day(timestamptz) from public, anon;
grant execute on function clinic_reception.business_day(timestamptz) to authenticated;

-- (c) ------------------------------------------------------------------------------------------------ indexes
create index if not exists doctor_agreements_ws_provider on clinic_reception.doctor_agreements(workspace_id, provider_id);
create index if not exists availability_ws_starts on clinic_reception.availability(workspace_id, starts_at);

-- (a) ------------------------------------------------------------------------------------------------ training purge
create function clinic_reception.training_purge(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare w record; t record; n bigint; total bigint := 0; left_ int; pass int := 0; done jsonb := '{}'::jsonb; ext text;
begin
  select * into w from clinic_reception.workspaces where id = p_workspace for update;
  if w.id is null or not w.training or w.mode <> 'trial' or w.training_archived_at is null then
    raise exception 'ده مش مساحة تدريب مؤرشفة — مش هيتمسح';
  end if;
  -- anything OUTSIDE clinic_reception holding this workspace id → stop, delete nothing
  select string_agg(c.table_schema || '.' || c.table_name, ', ') into ext
    from information_schema.columns c join information_schema.tables tt on tt.table_schema = c.table_schema and tt.table_name = c.table_name and tt.table_type = 'BASE TABLE'
   where c.column_name = 'workspace_id' and c.table_schema not in ('clinic_reception', 'pg_catalog', 'information_schema')
     and c.table_schema !~ '^pg_';
  if ext is not null then
    for t in select c.table_schema s, c.table_name tb from information_schema.columns c join information_schema.tables tt on tt.table_schema = c.table_schema and tt.table_name = c.table_name and tt.table_type = 'BASE TABLE'
              where c.column_name = 'workspace_id' and c.table_schema not in ('clinic_reception', 'pg_catalog', 'information_schema') and c.table_schema !~ '^pg_' loop
      execute format('select count(*) from %I.%I where workspace_id = $1', t.s, t.tb) into n using p_workspace;
      if n > 0 then raise exception 'مساحة التدريب ليها صفوف برّه الاستقبال (%.%) — مش هيتمسح', t.s, t.tb; end if;
    end loop;
  end if;
  -- reception tables in dependency order: repeat until nothing more can go (a row still referenced waits for the next pass)
  loop
    pass := pass + 1; left_ := 0;
    for t in select c.table_name tb from information_schema.columns c join information_schema.tables tt on tt.table_schema = c.table_schema and tt.table_name = c.table_name and tt.table_type = 'BASE TABLE'
              where c.table_schema = 'clinic_reception' and c.column_name = 'workspace_id' and c.table_name <> 'workspaces' order by c.table_name loop
      begin
        execute format('delete from clinic_reception.%I where workspace_id = $1', t.tb) using p_workspace;
        get diagnostics n = row_count;
        if n > 0 then total := total + n; done := done || jsonb_build_object(t.tb, coalesce((done->>t.tb)::bigint, 0) + n); end if;
      exception when foreign_key_violation then left_ := left_ + 1; end;
    end loop;
    exit when left_ = 0 or pass >= 8;
  end loop;
  if left_ > 0 then raise exception 'فيه صفوف تدريب لسه مربوطة بحاجة تانية — راجع (اتلغى المسح كله)'; end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    select p_workspace, coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1)),
           'training_purged', p_workspace, jsonb_build_object('rows', total, 'tables', done);
  return jsonb_build_object('workspace_id', p_workspace, 'rows', total, 'tables', done);
end $$;
revoke all on function clinic_reception.training_purge(uuid) from public, anon, authenticated;

-- training_reset: after archiving the current space, purge the branch's archived spaces (best effort, never blocks the reset)
do $$
declare d text; a text := E'  update clinic_reception.workspaces set training_archived_at = now() where training and training_archived_at is null and branch_id is not distinct from p_branch;\n';
begin
  d := pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'training_reset anchor not found exactly once — review'; end if;
  execute replace(d, a, a ||
    E'  -- today_fast: the archived spaces of this branch are purged (their copied catalog made every reception query slower)\n' ||
    E'  declare old_ws uuid; begin\n' ||
    E'    for old_ws in select id from clinic_reception.workspaces where training and training_archived_at is not null and mode = ''trial'' and branch_id is not distinct from p_branch loop\n' ||
    E'      begin perform clinic_reception.training_purge(old_ws); exception when others then raise warning ''training purge skipped: %'', sqlerrm; end;\n' ||
    E'    end loop;\n' ||
    E'  end;\n');
end $$;

-- (a2) training_reset copies only the agreements the LIVE workspace really has (by doctor name + code, ~100) instead of one per
--      doctor × department service (~2k): a doctor without doctor_key gets its 0 % agreement at execution anyway
--      (clinic_reception.sync_doctor_contract, 20261126160000), and those 2k rows were what made the training snapshot slow.
do $$
declare d text; a text := E'\n     where tp.workspace_id = w;\n';
begin
  d := pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'training_reset agreements anchor not found exactly once — review'; end if;
  execute replace(d, a, E'\n     where tp.workspace_id = w\n' ||
    E'       and exists (select 1 from clinic_reception.doctor_agreements la join clinic_reception.providers lp on lp.id = la.provider_id\n' ||
    E'                    where la.workspace_id = live and la.status = ''active'' and lp.name = tp.name and la.service_code = ts.code);  -- today_fast: live agreements only\n');
end $$;

notify pgrst, 'reload schema';
commit;
