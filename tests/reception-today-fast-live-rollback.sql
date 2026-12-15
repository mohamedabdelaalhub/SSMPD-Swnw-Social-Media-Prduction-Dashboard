-- Live dry-run of 20261215530000_reception_today_fast — ONE transaction ending in ROLLBACK (nothing kept). As the OWNER's own account
-- (active super_admin whose name contains «عبدالعال»; else the first super admin), under SET LOCAL ROLE authenticated, each call in its own
-- statement with a 40 s limit (query_canceled caught): snapshot(training, today), snapshot(training, ±3 days), snapshot(live, today) and the
-- «agreements valid today» count — 1) BEFORE, 2) after the migration body ((b) cheap today + (c) indexes), 3) after ALSO purging the
-- archived training spaces (what supabase/backfills/20261215530000_training_purge_archived.sql does — here inside the rollback).
-- Plus: business_day() identical to the old one for every 15 minutes of the past and next 400 days. Output: timings + checks + «999».
begin;
set local statement_timeout = '60s';
create temp table tf_t(n serial, phase text, what text, ms numeric, err text) on commit drop;
create temp table tf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table tf_probe on commit drop as select at, clinic_reception.business_day(at) old
  from generate_series(now() - interval '400 days', now() + interval '400 days', interval '15 minutes') at;
create temp table tf_ctx on commit drop as select
  coalesce((select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' and a.name like '%عبدالعال%' order by a.created_at limit 1),
           (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1)) su,
  clinic_reception.training_current(public.default_branch_id()) t,
  (select id from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1) live,
  (now() at time zone 'Africa/Cairo')::date d;
grant select on tf_ctx to authenticated; grant insert, select on tf_t to authenticated; grant usage on sequence tf_t_n_seq to authenticated;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('1 before', 'snapshot(TRAINING, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d - 3, c.d + 3); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('1 before', 'snapshot(TRAINING, week)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.live, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('1 before', 'snapshot(LIVE, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare t0 timestamptz; n bigint; begin
  t0 := clock_timestamp(); select count(*) into n from clinic_reception.doctor_agreements a where a.valid_from <= clinic_reception.today() and a.valid_to >= clinic_reception.today();
  insert into tf_t(phase, what, ms, err) values ('1 before', 'agreements valid today (with today())', round(extract(epoch from clock_timestamp() - t0) * 1000), n || ' rows');
end $$;
set local statement_timeout = '120s';
set local lock_timeout = '5s';
-- >>> body >>>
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

notify pgrst, 'reload schema';
-- <<< body <<<

set local statement_timeout = '60s';
insert into tf_res(chk, ok, detail) select '00 business_day identical (15-min steps, ±400 days)', count(*) = 0, count(*) || ' differences'
  from tf_probe where old is distinct from clinic_reception.business_day(at);
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('2 after (b)+(c)', 'snapshot(TRAINING, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d - 3, c.d + 3); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('2 after (b)+(c)', 'snapshot(TRAINING, week)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.live, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('2 after (b)+(c)', 'snapshot(LIVE, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare t0 timestamptz; n bigint; begin
  t0 := clock_timestamp(); select count(*) into n from clinic_reception.doctor_agreements a where a.valid_from <= clinic_reception.today() and a.valid_to >= clinic_reception.today();
  insert into tf_t(phase, what, ms, err) values ('2 after (b)+(c)', 'agreements valid today (with today())', round(extract(epoch from clock_timestamp() - t0) * 1000), n || ' rows');
end $$;
set local statement_timeout = '300s';
do $$ declare w uuid; r jsonb; n int := 0; begin
  for w in select id from clinic_reception.workspaces where training and training_archived_at is not null and mode = 'trial' loop
    r := clinic_reception.training_purge(w); n := n + 1;
  end loop;
  insert into tf_res(chk, ok, detail) values ('01 archived training spaces purged (in this rollback only)', true, n || ' spaces');
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('3 after purge', 'snapshot(TRAINING, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.t, c.d - 3, c.d + 3); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('3 after purge', 'snapshot(TRAINING, week)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare c record; t0 timestamptz; r jsonb; e text; begin
  select * into c from tf_ctx; perform set_config('request.jwt.claims', jsonb_build_object('sub', c.su, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', c.su::text, true);
  set local role authenticated;
  t0 := clock_timestamp(); begin r := public.clinic_reception_snapshot(c.live, c.d, c.d); exception when query_canceled or others then e := left(sqlstate || ' ' || sqlerrm, 100); end;
  reset role; insert into tf_t(phase, what, ms, err) values ('3 after purge', 'snapshot(LIVE, today)', round(extract(epoch from clock_timestamp() - t0) * 1000), e);
end $$;
set local statement_timeout = '40s';
do $$ declare t0 timestamptz; n bigint; begin
  t0 := clock_timestamp(); select count(*) into n from clinic_reception.doctor_agreements a where a.valid_from <= clinic_reception.today() and a.valid_to >= clinic_reception.today();
  insert into tf_t(phase, what, ms, err) values ('3 after purge', 'agreements valid today (with today())', round(extract(epoch from clock_timestamp() - t0) * 1000), n || ' rows');
end $$;
set local statement_timeout = '60s';
insert into tf_res(chk, ok, detail) select '02 owner snapshot(training, today) < 3 s after the fix', bool_and(err is null and ms < 3000), string_agg(ms || ' ms ' || coalesce(err, ''), ' / ')
  from tf_t where phase = '3 after purge' and what = 'snapshot(TRAINING, today)';
insert into tf_res(chk, ok, detail) select '03 owner snapshot(training, week) < 3 s after the fix', bool_and(err is null and ms < 3000), string_agg(ms || ' ms ' || coalesce(err, ''), ' / ')
  from tf_t where phase = '3 after purge' and what = 'snapshot(TRAINING, week)';
insert into tf_res(chk, ok, detail) select '04 owner snapshot(live, today) < 2 s after the fix (was 2.75 s)', bool_and(err is null and ms < 2000), string_agg(ms || ' ms ' || coalesce(err, ''), ' / ')
  from tf_t where phase = '3 after purge' and what = 'snapshot(LIVE, today)';
insert into tf_res(chk, ok, detail) select '05 the live snapshot already faster with (b)+(c) alone', bool_and(a.ms < b.ms), string_agg(b.ms || ' → ' || a.ms || ' ms', ' / ')
  from tf_t b join tf_t a on a.what = b.what and a.phase = '2 after (b)+(c)' where b.phase = '1 before' and b.what = 'snapshot(LIVE, today)';
insert into tf_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 6, count(*) filter (where ok) || '/' || count(*) from tf_res;
select phase, what, ms, err from tf_t order by n;
select n, chk, ok, detail from tf_res order by n;
rollback;
