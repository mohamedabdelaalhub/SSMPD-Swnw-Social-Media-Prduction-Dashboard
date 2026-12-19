-- Live dry-run of 20261218610000_system_supervisor.sql («مشرف النظام (اطّلاع فقط)»), run as postgres with psql -f; THREE transactions, each ends
-- in ROLLBACK, nothing is kept. Three result tables (one per transaction), FAILURES FIRST; result PASS / FAIL / INFO. Run the pre-flight first.
-- No patient name / phone is printed (only counts, table names, error texts cut at 150).
-- Accounts (docs/LIVE-TESTS.md): a plain reception account (normal user), a SECOND plain account with no extra role (the supervisor fixture),
-- and the owner (an active super_admin with a login) — role / switch changes are made as the owner, like the users screen.
-- LOCKS / DEADLOCKS (main chat 10, 2026-12-19): this session never WAITS for a table lock while it holds one somebody else may want —
--   every table lock is taken with NOWAIT (busy = skipped, INFO), rows with SKIP LOCKED, any other wait ≤ lock_timeout, and deadlock_timeout 50 ms
--   (if allowed) so that in any lock cycle this session is the one that gives up (only its own undone block is lost).
-- TRANSACTION 1 (no DDL on any existing table except one wall at a time): the wall functions only (verbatim from the migration);
--   T0/T1 timings for the normal user before / after a wall on clinic_reception.patients, T2 overhead, T3 his write still works;
--   W1 every non-empty app table, one at a time in oid order: supervisor refused / W2 normal user and W3 cron never hit the wall; W4 longest hold.
-- TRANSACTION 2 (no lock on public.admins / admin_extra_roles / storage.objects): migration step (a) WITHOUT its section 7 (verbatim); the four
--   identity helpers are replaced for this transaction only so the fixture is the supervisor (sup_money ON, sup_patients OFF) without changing
--   public.admins; then S1–S4, R* read sweep writes nothing, R2 masking, X* write RPCs refused with the wall on exactly the tables they write,
--   M1 his own edit request, P* practice.
-- TRANSACTION 3 (short): the whole step (a) verbatim — section 7 takes admins / admin_extra_roles / storage.objects in ONE NOWAIT lock at its end —
--   then S0 role refused while unwalled, G* base-role-only + owner-only switches, X3 storage + extra role; Z prints how long those three were held.
-- The «every app table walled» check is read-only AFTER the real apply: tests/system-supervisor-post-apply-check.sql.
-- ======================================================================= TRANSACTION 1
begin;
set local lock_timeout = '100ms';
set local statement_timeout = '300s';
do $d$ begin perform set_config('deadlock_timeout', '50ms', true);   -- if allowed (superuser): in any lock cycle THIS session gives up first
exception when others then null; end $d$;
savepoint ss_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean);
create temp table kv(k text primary key, v text);
do $t$
declare rec_admin uuid; rec_uid uuid; sup_admin uuid; sup_uid uuid; ws uuid; own_uid uuid;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- supervisor fixture: another plain account with NO extra role at all (the key is base-role only)
  select xr_a.id, xr_a.user_id into sup_admin, sup_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.id <> rec_admin
     and xr_a.role in ('nursing','customer_service','doctor_assistant','designer','page_manager')
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id)
   order by xr_a.created_at, xr_a.id
   limit 1;
  if sup_admin is null then raise exception 'no plain account for the supervisor fixture'; end if;
  -- the owner (an active super_admin with a login): role / switch changes are made AS the owner, like the real users screen
  -- (the live guard_admin_changes() refuses a role change unless is_super())
  select xr_s.user_id into own_uid
    from public.admins xr_s
   where xr_s.active and xr_s.user_id is not null
     and (xr_s.role = 'super_admin' or exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_s.id and xr_e.role = 'super_admin'))
   order by (xr_s.role = 'super_admin') desc, xr_s.created_at, xr_s.id
   limit 1;
  if own_uid is null then raise exception 'no active super_admin account with a login'; end if;
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.patients p where p.workspace_id = w.id) desc, w.id limit 1;
  if ws is null then raise exception 'no live reception workspace'; end if;
  insert into kv values ('rec_admin', rec_admin), ('rec_uid', rec_uid), ('sup_admin', sup_admin), ('sup_uid', sup_uid), ('own_uid', own_uid), ('ws', ws), ('phase', 'before');
end $t$;
-- T0 / T1: the same timing block runs before and after the migration (phase from kv)
create temp table timing_sql(q text);
insert into timing_sql values ($q$
do $t$
declare rec_uid uuid := (select v::uuid from kv where k = 'rec_uid'); ws uuid := (select v::uuid from kv where k = 'ws'); ph text := (select v from kv where k = 'phase');
        t0 timestamptz; i int; n int := 0; err text := '';
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  t0 := clock_timestamp();
  for i in 1..3 loop
    begin execute 'set local role authenticated'; perform public.clinic_reception_snapshot(ws, current_date, current_date); execute 'reset role';
    exception when others then execute 'reset role'; err := left(sqlerrm, 150); end;
  end loop;
  insert into kv values ('snap_' || ph, round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric, 1)::text);
  t0 := clock_timestamp();
  begin
    if ph = 'after' then
      execute 'lock table clinic_reception.patients in share row exclusive mode nowait';   -- never wait for it: busy = INFO
      execute 'create trigger _ro_wall before insert or update or delete on clinic_reception.patients for each row execute function public.ro_wall()';
    end if;
    update clinic_reception.patients set file_no = file_no where ctid in (select ctid from clinic_reception.patients where workspace_id = ws limit 500);
    get diagnostics n = row_count;
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; when lock_not_available or deadlock_detected then err := err || ' busy';
    when others then err := err || ' write: ' || left(sqlerrm, 150);
  end;
  insert into kv values ('write_' || ph, round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric, 2)::text), ('rows_' || ph, n::text), ('err_' || ph, err);
end $t$;
$q$);
do $d$ begin execute (select q from timing_sql); end $d$;
-- >>> BEGIN wall functions (verbatim from the migration) <<<
create function public.ro_is_sup_user() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.role = 'system_supervisor')
$$;
create function clinic_reception.ro_is_training(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.training and w.mode = 'trial')
$$;
create function public.ro_wall_allows(p_schema text, p_table text, p_op text, p_new jsonb, p_old jsonb) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); f text := coalesce(current_setting('ssmpd.ro_ws', true), '');
begin
  if me is null then return false; end if;
  if p_schema = 'clinic_reception' then
    -- practice: a TRAINING workspace only, and never in a transaction that touched a live workspace
    if f = 'live' then return false; end if;
    if p_table = 'workspaces' then
      return (p_new is null or (coalesce((p_new->>'training')::boolean, false) and p_new->>'mode' = 'trial'))
         and (p_old is null or (coalesce((p_old->>'training')::boolean, false) and p_old->>'mode' = 'trial'));
    end if;
    if coalesce(p_new, p_old) ? 'workspace_id' then
      return (p_new is null or clinic_reception.ro_is_training(nullif(p_new->>'workspace_id', '')::uuid))
         and (p_old is null or clinic_reception.ro_is_training(nullif(p_old->>'workspace_id', '')::uuid));
    end if;
    return f = 'training';   -- child rows without workspace_id: only inside an RPC that passed access() on a training space
  end if;
  if p_schema = 'modreq' and p_op = 'INSERT' then
    if p_table = 'requests' then return (p_new->>'created_by')::uuid = me; end if;
    if p_table = 'status_log' then
      return (p_new->>'actor')::uuid = me and p_new->>'to_status' = 'new' and p_new->>'from_status' is null
         and exists (select 1 from modreq.requests r where r.id = (p_new->>'request_id')::uuid and r.created_by = me);
    end if;
    return false;
  end if;
  if p_schema = 'public' and p_table in ('login_sessions', 'usage_activity_log', 'notification_reads', 'comment_reads', 'personal_notice_reads', 'guide_reads') then
    return (p_new is null or (p_new->>'admin_id')::uuid = me) and (p_old is null or (p_old->>'admin_id')::uuid = me);
  end if;
  return false;
end $$;
create function public.ro_wall() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
-- system_supervisor write wall (20261218610000)
declare k text := auth.uid()::text; c text;
begin
  if k is null then return coalesce(new, old); end if;                         -- cron / service_role / workers: untouched
  c := current_setting('ssmpd.ro', true);
  if c is distinct from k || ':1' then
    if c = k || ':0' then return coalesce(new, old); end if;                   -- normal user, cached for this transaction
    if not public.ro_is_sup_user() then perform set_config('ssmpd.ro', k || ':0', true); return coalesce(new, old); end if;
    perform set_config('ssmpd.ro', k || ':1', true);
  end if;
  if public.ro_wall_allows(tg_table_schema, tg_table_name, tg_op,
       case when tg_op <> 'DELETE' then to_jsonb(new) end, case when tg_op <> 'INSERT' then to_jsonb(old) end) then
    return coalesce(new, old);
  end if;
  raise exception 'حسابك للاطّلاع فقط — لا يمكن الحفظ على البيانات الحقيقية (%.%)', tg_table_schema, tg_table_name using errcode = '42501';
end $$;
create function public.ro_wall_schema(p_schema text) returns boolean language sql immutable as $$
  select p_schema not in ('pg_catalog', 'information_schema', 'pg_toast', 'auth', 'storage', 'realtime', '_realtime', 'extensions', 'graphql', 'graphql_public',
                          'net', 'cron', 'vault', 'pgsodium', 'pgsodium_masks', 'supabase_functions', 'supabase_migrations', '_analytics', 'pgbouncer', 'pgtle', 'topology')
     and p_schema !~ '^pg_(temp|toast_temp)'
$$;
-- >>> END wall functions <<<
update kv set v = 'after' where k = 'phase';
do $d$ begin execute (select q from timing_sql); end $d$;
do $t$
begin
  insert into dry values ('T0 BEFORE: 3 snapshots ms / 500-row write ms (rows)', 'INFO',
    (select v from kv where k = 'snap_before') || ' / ' || (select v from kv where k = 'write_before') || ' (' || (select v from kv where k = 'rows_before') || ') ' || (select v from kv where k = 'err_before'), null);
  insert into dry values ('T1 AFTER (wall on clinic_reception.patients): 3 snapshots ms / 500-row write ms (rows)', 'INFO',
    (select v from kv where k = 'snap_after') || ' / ' || (select v from kv where k = 'write_after') || ' (' || (select v from kv where k = 'rows_after') || ') ' || (select v from kv where k = 'err_after'), null);
  insert into dry values ('T2 per-row write overhead for a normal user (ms/row)', 'INFO',
    round(((select v::numeric from kv where k = 'write_after') - (select v::numeric from kv where k = 'write_before')) / greatest((select v::int from kv where k = 'rows_after'), 1), 4)::text, null);
  insert into dry values ('T3 the normal user''s write still works with the wall on', 'no error, rows > 0',
    (select v from kv where k = 'rows_after') || ' ' || (select v from kv where k = 'err_after'),
    case when (select v from kv where k = 'err_after') like '%busy%' then null
         else (select v from kv where k = 'err_after') = '' and (select v::int from kv where k = 'rows_after') > 0 end);
end $t$;
-- W: every non-empty app table, ONE AT A TIME, in oid order: LOCK ... NOWAIT (never waits) + wall + a one-row no-op UPDATE (row picked FOR UPDATE SKIP LOCKED)
--    as supervisor / normal user / cron, then all undone at once (ROLLBACK TO the block's savepoint releases this table's lock). The supervisor is
--    the fixture account marked in the wall's per-transaction cache (ssmpd.ro = uid:1) — public.admins is NOT changed in this transaction.
create temp table wall_run(who text, refused int default 0, empty int default 0, ran int default 0, accepted text[] default '{}', other text[] default '{}', wallhits text[] default '{}', busy text[] default '{}');
insert into wall_run(who) values ('supervisor'), ('normal'), ('cron');
do $t$
declare who text; wh text; it text; uid uuid; r record; col text; whr text; n int; e int; res text[]; outcome text; t0 timestamptz; hold numeric := 0; holdt text := '';
        sup uuid := (select v::uuid from kv where k = 'sup_uid'); nor uuid := (select v::uuid from kv where k = 'rec_uid');
begin
  for r in select c.oid, n2.nspname s, c.relname t from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace
            where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
              and not (n2.nspname = 'public' and c.relname in ('login_sessions', 'usage_activity_log', 'notification_reads', 'comment_reads', 'personal_notice_reads', 'guide_reads'))
            order by c.oid loop
    col := null;
    select a.attname into col from pg_attribute a where a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped and a.attgenerated = '' and a.attidentity <> 'a'
     order by a.attnum limit 1;
    if col is null then continue; end if;
    whr := case when r.s = 'clinic_reception' and exists (select 1 from pg_attribute a where a.attrelid = r.oid and a.attname = 'workspace_id' and not a.attisdropped)
                then 'where workspace_id in (select id from clinic_reception.workspaces where mode = ''live'')' else '' end;
    res := '{}'; t0 := clock_timestamp();
    begin
      execute format('lock table %I.%I in share row exclusive mode nowait', r.s, r.t);
      execute format('create trigger _ro_wall before insert or update or delete on %I.%I for each row execute function public.ro_wall()', r.s, r.t);
      foreach who in array array['supervisor', 'normal', 'cron'] loop
        uid := case who when 'supervisor' then sup when 'normal' then nor end;
        perform set_config('request.jwt.claims', case when uid is null then '' else jsonb_build_object('sub', uid, 'role', 'authenticated')::text end, true);
        perform set_config('request.jwt.claim.sub', coalesce(uid::text, ''), true);
        perform set_config('ssmpd.ro', case when who = 'supervisor' then sup::text || ':1' else '' end, true); perform set_config('ssmpd.ro_ws', '', true);
        e := 0;
        begin
          execute format('update %I.%I set %I = %I where ctid = (select ctid from %I.%I %s limit 1 for update skip locked)', r.s, r.t, col, col, r.s, r.t, whr);
          get diagnostics n = row_count;
          e := case when n > 0 then 1 else 2 end;
          raise exception 'undo' using errcode = 'P0099';
        exception
          when sqlstate 'P0099' then outcome := case when e = 1 then 'ran' else 'empty' end;
          when others then outcome := case when sqlerrm like 'حسابك للاطّلاع فقط%' then 'wall' else 'other: ' || left(sqlerrm, 60) end;
        end;
        res := res || (who || '|' || outcome);
      end loop;
      raise exception 'undo' using errcode = 'P0099';           -- drops the trigger again and releases this table's lock
    exception
      when sqlstate 'P0099' then null;
      when lock_not_available or deadlock_detected then res := array['supervisor|busy', 'normal|busy', 'cron|busy'];
    end;
    if extract(epoch from clock_timestamp() - t0) * 1000 > hold then hold := round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric, 1); holdt := r.s || '.' || r.t; end if;
    foreach it in array res loop
      outcome := split_part(it, '|', 2); wh := split_part(it, '|', 1);
      update wall_run w set
        refused = w.refused + (outcome = 'wall')::int, empty = w.empty + (outcome = 'empty')::int, ran = w.ran + (outcome = 'ran')::int,
        accepted = case when outcome = 'ran' and wh = 'supervisor' then w.accepted || (r.s || '.' || r.t) else w.accepted end,
        wallhits = case when outcome = 'wall' and wh <> 'supervisor' then w.wallhits || (r.s || '.' || r.t) else w.wallhits end,
        other = case when outcome like 'other:%' then w.other || (r.s || '.' || r.t || ': ' || substr(outcome, 8)) else w.other end,
        busy = case when outcome = 'busy' then w.busy || (r.s || '.' || r.t) else w.busy end
       where w.who = wh;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('ssmpd.ro', '', true);
  insert into dry values ('W4 longest single-table hold (ms, lock → undo)', 'INFO', hold || ' ' || holdt, null);
end $t$;
insert into dry select 'W1 supervisor: no app table accepts his write (' || refused || ' refused, ' || empty || ' empty)', '0 accepted',
  cardinality(accepted) || ' accepted ' || coalesce(array_to_string(accepted[1:8], ', '), ''), cardinality(accepted) = 0 from wall_run where who = 'supervisor';
insert into dry select 'W1b supervisor: stopped first by another trigger / check (inconclusive)', 'INFO', cardinality(other) || ' ' || coalesce(array_to_string(other[1:6], ' | '), ''), null from wall_run where who = 'supervisor';
insert into dry select 'W1c tables skipped: busy (NOWAIT / deadlock — never waited)', 'INFO', cardinality(busy) || ' ' || coalesce(array_to_string(busy[1:8], ', '), ''), null from wall_run where who = 'supervisor';
insert into dry select 'W2 normal user: the wall never fires (' || ran || ' updates ran)', '0 wall hits',
  cardinality(wallhits) || ' ' || coalesce(array_to_string(wallhits[1:8], ', '), ''), cardinality(wallhits) = 0 from wall_run where who = 'normal';
insert into dry select 'W3 cron / service, no JWT: the wall never fires (' || ran || ' updates ran)', '0 wall hits',
  cardinality(wallhits) || ' ' || coalesce(array_to_string(wallhits[1:8], ', '), ''), cardinality(wallhits) = 0 from wall_run where who = 'cron';
insert into dry values ('Z this transaction lasted (s)', 'INFO', round(extract(epoch from clock_timestamp() - now())::numeric, 1)::text, null);
select case when ok then 'PASS' when ok is null then 'INFO' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected
  from dry order by case when ok = false then 0 when ok is null then 2 else 1 end, step;
rollback;
-- ======================================================================= TRANSACTION 2
begin;
set local lock_timeout = '2s';
set local statement_timeout = '300s';
do $d$ begin perform set_config('deadlock_timeout', '50ms', true);   -- if allowed (superuser): in any lock cycle THIS session gives up first
exception when others then null; end $d$;
savepoint ss_live_guard;
create temp table dry(step text, expected text, actual text, ok boolean);
create temp table kv(k text primary key, v text);
do $t$
declare rec_admin uuid; rec_uid uuid; sup_admin uuid; sup_uid uuid; ws uuid; own_uid uuid;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- supervisor fixture: another plain account with NO extra role at all (the key is base-role only)
  select xr_a.id, xr_a.user_id into sup_admin, sup_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.id <> rec_admin
     and xr_a.role in ('nursing','customer_service','doctor_assistant','designer','page_manager')
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id)
   order by xr_a.created_at, xr_a.id
   limit 1;
  if sup_admin is null then raise exception 'no plain account for the supervisor fixture'; end if;
  -- the owner (an active super_admin with a login): role / switch changes are made AS the owner, like the real users screen
  -- (the live guard_admin_changes() refuses a role change unless is_super())
  select xr_s.user_id into own_uid
    from public.admins xr_s
   where xr_s.active and xr_s.user_id is not null
     and (xr_s.role = 'super_admin' or exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_s.id and xr_e.role = 'super_admin'))
   order by (xr_s.role = 'super_admin') desc, xr_s.created_at, xr_s.id
   limit 1;
  if own_uid is null then raise exception 'no active super_admin account with a login'; end if;
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.patients p where p.workspace_id = w.id) desc, w.id limit 1;
  if ws is null then raise exception 'no live reception workspace'; end if;
  insert into kv values ('rec_admin', rec_admin), ('rec_uid', rec_uid), ('sup_admin', sup_admin), ('sup_uid', sup_uid), ('own_uid', own_uid), ('ws', ws), ('phase', 'before');
end $t$;
-- >>> BEGIN step (a) without section 7 (verbatim) <<<
set local lock_timeout = '2s';

do $$ begin
  if to_regprocedure('public.is_supervisor()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.is_pilot_participant()') is null
     or to_regprocedure('clinic_reception.sync_catalog(uuid)') is null or to_regprocedure('clinic_reception.sync_catalog_for_read(uuid)') is null or to_regprocedure('clinic_reception.ws_is_live(uuid)') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('modreq.mgr()') is null or to_regprocedure('public.modification_request_list(text)') is null
     or to_regprocedure('public.modification_request_mine()') is null or to_regprocedure('public.modification_request_file_allowed(text,boolean)') is null
     or to_regclass('clinic_reception.workspaces') is null or to_regclass('storage.objects') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

-- identity helpers. ro_is_sup_user: ANY admins row of this JWT user with the key (active or not) → walled. is_supervisor: active → gets the reads.
create function public.ro_is_sup_user() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.role = 'system_supervisor')
$$;
create function public.is_supervisor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor')
$$;
create function public.sup_money() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_money); end $$;
create function public.sup_patients() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_patients); end $$;
-- grant-decision: public.is_supervisor
-- grant-decision: public.sup_money
-- grant-decision: public.sup_patients
revoke all on function public.ro_is_sup_user(), public.is_supervisor(), public.sup_money(), public.sup_patients() from public, anon;
grant execute on function public.ro_is_sup_user(), public.is_supervisor(), public.sup_money(), public.sup_patients() to authenticated, service_role;

-- base-role only + only the super admin changes the switches
create function public.ro_supervisor_role_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'admin_extra_roles' then
    if new.role = 'system_supervisor' then raise exception '«مشرف النظام» دور أساسي فقط ولا يُضاف كدور إضافي' using errcode = '42501'; end if;
    if exists (select 1 from public.admins a where a.id = new.admin_id and a.role = 'system_supervisor') then
      raise exception '«مشرف النظام» لا يُجمع مع أي دور آخر' using errcode = '42501'; end if;
    return new;
  end if;
  -- admins
  if new.role = 'system_supervisor' and (tg_op = 'INSERT' or old.role is distinct from 'system_supervisor') and public.ro_wall_missing() > 0 then
    raise exception 'لا يمكن تعيين «مشرف النظام» قبل اكتمال حماية كل الجداول (% جدول بدون حماية) — شغّل call public.ro_wall_attach_all();', public.ro_wall_missing()
      using errcode = '42501'; end if;
  if new.role = 'system_supervisor' and exists (select 1 from public.admin_extra_roles e where e.admin_id = new.id) then
    raise exception 'احذف الأدوار الإضافية أولًا: «مشرف النظام» لا يُجمع مع أي دور آخر' using errcode = '42501'; end if;
  if auth.uid() is not null and not public.has_role('super_admin')
     and (tg_op = 'INSERT' and (new.sup_money or new.sup_patients)
          or tg_op = 'UPDATE' and (new.sup_money is distinct from old.sup_money or new.sup_patients is distinct from old.sup_patients)) then
    raise exception 'مفاتيح «مشرف النظام» يغيّرها المالك فقط' using errcode = '42501'; end if;
  return new;
end $$;
revoke all on function public.ro_supervisor_role_guard() from public, anon, authenticated;
-- ===================================================================== 3. the write wall
create function clinic_reception.ro_is_training(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.training and w.mode = 'trial')
$$;
revoke all on function clinic_reception.ro_is_training(uuid) from public, anon, authenticated;

-- the ONLY writes a supervisor may make (everything else raises)
create function public.ro_wall_allows(p_schema text, p_table text, p_op text, p_new jsonb, p_old jsonb) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); f text := coalesce(current_setting('ssmpd.ro_ws', true), '');
begin
  if me is null then return false; end if;
  if p_schema = 'clinic_reception' then
    -- practice: a TRAINING workspace only, and never in a transaction that touched a live workspace
    if f = 'live' then return false; end if;
    if p_table = 'workspaces' then
      return (p_new is null or (coalesce((p_new->>'training')::boolean, false) and p_new->>'mode' = 'trial'))
         and (p_old is null or (coalesce((p_old->>'training')::boolean, false) and p_old->>'mode' = 'trial'));
    end if;
    if coalesce(p_new, p_old) ? 'workspace_id' then
      return (p_new is null or clinic_reception.ro_is_training(nullif(p_new->>'workspace_id', '')::uuid))
         and (p_old is null or clinic_reception.ro_is_training(nullif(p_old->>'workspace_id', '')::uuid));
    end if;
    return f = 'training';   -- child rows without workspace_id: only inside an RPC that passed access() on a training space
  end if;
  if p_schema = 'modreq' and p_op = 'INSERT' then
    if p_table = 'requests' then return (p_new->>'created_by')::uuid = me; end if;
    if p_table = 'status_log' then
      return (p_new->>'actor')::uuid = me and p_new->>'to_status' = 'new' and p_new->>'from_status' is null
         and exists (select 1 from modreq.requests r where r.id = (p_new->>'request_id')::uuid and r.created_by = me);
    end if;
    return false;
  end if;
  if p_schema = 'public' and p_table in ('login_sessions', 'usage_activity_log', 'notification_reads', 'comment_reads', 'personal_notice_reads', 'guide_reads') then
    return (p_new is null or (p_new->>'admin_id')::uuid = me) and (p_old is null or (p_old->>'admin_id')::uuid = me);
  end if;
  return false;
end $$;
revoke all on function public.ro_wall_allows(text, text, text, jsonb, jsonb) from public, anon, authenticated;

create function public.ro_wall() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
-- system_supervisor write wall (20261218610000)
declare k text := auth.uid()::text; c text;
begin
  if k is null then return coalesce(new, old); end if;                         -- cron / service_role / workers: untouched
  c := current_setting('ssmpd.ro', true);
  if c is distinct from k || ':1' then
    if c = k || ':0' then return coalesce(new, old); end if;                   -- normal user, cached for this transaction
    if not public.ro_is_sup_user() then perform set_config('ssmpd.ro', k || ':0', true); return coalesce(new, old); end if;
    perform set_config('ssmpd.ro', k || ':1', true);
  end if;
  if public.ro_wall_allows(tg_table_schema, tg_table_name, tg_op,
       case when tg_op <> 'DELETE' then to_jsonb(new) end, case when tg_op <> 'INSERT' then to_jsonb(old) end) then
    return coalesce(new, old);
  end if;
  raise exception 'حسابك للاطّلاع فقط — لا يمكن الحفظ على البيانات الحقيقية (%.%)', tg_table_schema, tg_table_name using errcode = '42501';
end $$;
revoke all on function public.ro_wall() from public, anon, authenticated;

-- which schemas are "app" schemas: everything except the platform ones (so a NEW app schema is covered too)
create function public.ro_wall_schema(p_schema text) returns boolean language sql immutable as $$
  select p_schema not in ('pg_catalog', 'information_schema', 'pg_toast', 'auth', 'storage', 'realtime', '_realtime', 'extensions', 'graphql', 'graphql_public',
                          'net', 'cron', 'vault', 'pgsodium', 'pgsodium_masks', 'supabase_functions', 'supabase_migrations', '_analytics', 'pgbouncer', 'pgtle', 'topology')
     and p_schema !~ '^pg_(temp|toast_temp)'
$$;
revoke all on function public.ro_wall_schema(text) from public, anon, authenticated;

-- how many app tables still have no wall (the role cannot be assigned until this is 0)
create function public.ro_wall_missing() returns integer language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return (select count(*) from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace
           where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
             and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall'));
end $$;
revoke all on function public.ro_wall_missing() from public, anon;
grant execute on function public.ro_wall_missing() to authenticated, service_role;

-- one table: NULL = walled (or already was); 'lock' = busy (NOWAIT / deadlock), retry later; anything else = the error
create function public.ro_wall_attach_one(p_schema text, p_table text) returns text language plpgsql set search_path = pg_catalog, public as $$
begin
  execute format('lock table %I.%I in share row exclusive mode nowait', p_schema, p_table);   -- never WAIT for the lock: busy = retry later
  execute format('create trigger _ro_wall before insert or update or delete on %I.%I for each row execute function public.ro_wall()', p_schema, p_table);
  return null;
exception when duplicate_object then return null;
  when lock_not_available or deadlock_detected then return 'lock';
  when others then return sqlerrm;
end $$;
revoke all on function public.ro_wall_attach_one(text, text) from public, anon, authenticated;

-- every app table without a wall, in ONE transaction (used by the event trigger and by later migrations that create a table — only their new tables);
-- raises if a table cannot get it
create function public.ro_wall_attach() returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; n int := 0; e text; bad text[] := '{}';
begin
  for r in select n2.nspname, c.relname from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace
            where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
              and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
            order by 1, 2 loop
    e := public.ro_wall_attach_one(r.nspname, r.relname);
    if e is null then n := n + 1; else bad := bad || (r.nspname || '.' || r.relname || ': ' || e); end if;
  end loop;
  if cardinality(bad) > 0 then raise exception 'الحائط لم يُركَّب على: %', array_to_string(bad, ' | '); end if;
  return n;
end $$;

-- the APPLY step (b): table by table, COMMIT after each (each holds its lock for one CREATE TRIGGER only); busy tables retried every 2 s, up to p_rounds.
-- No SET clause / SECURITY DEFINER on purpose: a procedure with either cannot COMMIT. Run as the migration owner: call public.ro_wall_attach_all();
create procedure public.ro_wall_attach_all(p_rounds integer default 30) language plpgsql as $$
declare r record; e text; rounds integer := 0; done integer := 0; bad text[]; left_ integer;
begin
  loop
    rounds := rounds + 1; bad := '{}';
    for r in select n2.nspname, c.relname from pg_catalog.pg_class c join pg_catalog.pg_namespace n2 on n2.oid = c.relnamespace
              where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
                and not exists (select 1 from pg_catalog.pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
              order by 1, 2 loop
      perform pg_catalog.set_config('lock_timeout', '2s', true);
      e := public.ro_wall_attach_one(r.nspname, r.relname);
      if e is null then done := done + 1; else bad := bad || (r.nspname || '.' || r.relname || ': ' || e); end if;
      commit;
    end loop;
    left_ := public.ro_wall_missing();
    exit when left_ = 0;
    if rounds >= p_rounds then
      raise exception 'الحائط لسه ناقص على % جدول بعد % محاولة: %', left_, rounds, array_to_string(bad[1:10], ' | ');
    end if;
    perform pg_catalog.pg_sleep(2);
    commit;
  end loop;
  raise notice 'ro_wall: % tables walled in % round(s); every app table has the wall', done, rounds;
end $$;
revoke all on procedure public.ro_wall_attach_all(integer) from public, anon, authenticated;
revoke all on function public.ro_wall_attach() from public, anon, authenticated;

-- ===================================================================== 4. reads (wrappers; the old bodies are untouched)
alter function clinic_reception.access(uuid, text) rename to access_before_supervisor;
revoke all on function clinic_reception.access_before_supervisor(uuid, text) from public, anon, authenticated;
create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
-- system_supervisor wrapper (20261218610000)
declare m text; tr boolean;
begin
  if public.ro_is_sup_user() then
    select w.mode, (w.training and w.training_archived_at is null) into m, tr from clinic_reception.workspaces w where w.id = p_workspace;
    if coalesce(tr, false) and m = 'trial' then
      if coalesce(current_setting('ssmpd.ro_ws', true), '') <> 'live' then perform set_config('ssmpd.ro_ws', 'training', true); end if;
      return clinic_reception.access_before_supervisor(p_workspace, p_action);   -- the practice wrapper gives him the reception rights there
    end if;
    perform set_config('ssmpd.ro_ws', 'live', true);                              -- sticky: no training write after this in the same transaction
    if m = 'live' and public.is_supervisor()
       and (p_action in ('view', 'book', 'execute', 'collect', 'manage', 'warehouse')
            or p_action in ('reports', 'review', 'finance_review') and public.sup_money()) then
      return public.my_admin_id();                                                -- he SEES; the wall refuses any write
    end if;
  end if;
  return clinic_reception.access_before_supervisor(p_workspace, p_action);
end $$;
revoke all on function clinic_reception.access(uuid, text) from public, anon, authenticated;

alter function clinic_reception.is_pilot_participant() rename to is_pilot_participant_before_supervisor;
create function clinic_reception.is_pilot_participant() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.is_supervisor() or clinic_reception.is_pilot_participant_before_supervisor()
$$;
do $$ begin
  -- keep whatever grants the old function had (it is called from client-facing wrappers only, but stay identical)
  if has_function_privilege('authenticated', 'clinic_reception.is_pilot_participant_before_supervisor()', 'execute') then
    grant execute on function clinic_reception.is_pilot_participant() to authenticated; else
    revoke all on function clinic_reception.is_pilot_participant() from public, anon, authenticated; end if;
end $$;

alter function clinic_reception.sync_catalog(uuid) rename to sync_catalog_before_supervisor;
create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() and clinic_reception.ws_is_live(p_workspace) then return; end if;   -- his reads never write; the next staff load syncs
  perform clinic_reception.sync_catalog_before_supervisor(p_workspace);
end $$;
revoke all on function clinic_reception.sync_catalog(uuid), clinic_reception.sync_catalog_before_supervisor(uuid) from public, anon, authenticated;
alter function clinic_reception.sync_catalog_for_read(uuid) rename to sync_catalog_for_read_before_supervisor;
create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() and clinic_reception.ws_is_live(p_workspace) then return; end if;   -- opening the snapshot writes catalog_read_syncs: not for him
  perform clinic_reception.sync_catalog_for_read_before_supervisor(p_workspace);
end $$;
revoke all on function clinic_reception.sync_catalog_for_read(uuid), clinic_reception.sync_catalog_for_read_before_supervisor(uuid) from public, anon, authenticated;

alter function clinic_finance.allowed(text) rename to allowed_before_supervisor;
create function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.is_supervisor() then public.sup_money() else clinic_finance.allowed_before_supervisor(p_action) end
$$;
do $$ begin
  if has_function_privilege('authenticated', 'clinic_finance.allowed_before_supervisor(text)', 'execute') then
    grant execute on function clinic_finance.allowed(text) to authenticated; else
    revoke all on function clinic_finance.allowed(text) from public, anon, authenticated; end if;
end $$;

alter function public.money_scope() rename to money_scope_before_supervisor;
create function public.money_scope() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.is_supervisor() then case when public.sup_money() then 'all' else 'none' end else public.money_scope_before_supervisor() end
$$;
revoke all on function public.money_scope(), public.money_scope_before_supervisor() from public, anon;
grant execute on function public.money_scope() to authenticated, service_role;
revoke all on function public.money_scope_before_supervisor() from authenticated;

-- edit requests: he reads ALL (list + screenshots), never changes a status (set_status / requeue keep modreq.mgr())
create function modreq.can_read_all() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select modreq.mgr() or public.is_supervisor()
$$;
revoke all on function modreq.can_read_all() from public, anon, authenticated;
create table modreq.ro_saved_defs(sig text primary key, def text not null);
alter table modreq.ro_saved_defs enable row level security;
revoke all on modreq.ro_saved_defs from public, anon, authenticated;
do $$
declare s text; d text; a text; b text; n int;
begin
  foreach s in array array['public.modification_request_list(text)', 'public.modification_request_file_allowed(text,boolean)', 'public.modification_request_mine()'] loop
    d := pg_get_functiondef(s::regprocedure);
    insert into modreq.ro_saved_defs values (s, d);
    if s like '%_list(%' then a := 'if not modreq.mgr() then raise exception'; b := 'if not modreq.can_read_all() then raise exception';
    elsif s like '%_file_allowed(%' then a := '(not p_write and modreq.mgr())'; b := '(not p_write and modreq.can_read_all())';
    else a := '''is_manager'', modreq.mgr(),'; b := '''is_manager'', modreq.mgr(), ''can_read_all'', modreq.can_read_all(),'; end if;
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception 'anchor % found % times in %', a, n, s; end if;
    execute replace(d, a, b);
  end loop;
end $$;

-- ===================================================================== 5. shaping wrappers (patients / payroll)
create schema ro_inner;
revoke all on schema ro_inner from public, anon, authenticated;
create table ro_inner.wrapped(sig text primary key, fname text not null, ia text not null, mode text not null, grants text[] not null);
alter table ro_inner.wrapped enable row level security;
revoke all on ro_inner.wrapped from public, anon, authenticated;
create table ro_inner.apply_log(step text not null, held_ms numeric not null, at timestamptz not null default now());   -- read by tests/system-supervisor-post-apply-check.sql
alter table ro_inner.apply_log enable row level security;
revoke all on ro_inner.apply_log from public, anon, authenticated;

-- «••••» for every patient identity field (any depth); a "name" only inside an object that is a patient (has file_no / patient_code)
create function public.ro_mask_patients(v jsonb) returns jsonb language plpgsql immutable set search_path = pg_catalog, public as $$
declare k text; x jsonb; o jsonb; is_pat boolean;
begin
  if v is null then return null; end if;
  if jsonb_typeof(v) = 'array' then
    return coalesce((select jsonb_agg(public.ro_mask_patients(e) order by i) from jsonb_array_elements(v) with ordinality t(e, i)), '[]'::jsonb);
  end if;
  if jsonb_typeof(v) <> 'object' then return v; end if;
  is_pat := v ? 'file_no' or v ? 'patient_code';
  o := '{}'::jsonb;
  for k, x in select * from jsonb_each(v) loop
    if k in ('patient_name', 'customer_name', 'lead_name', 'contact_name', 'guardian_name', 'holder_name', 'payer_name',
             'phone', 'phone2', 'phone_normalized', 'patient_phone', 'customer_phone', 'guardian_phone', 'contact_phone', 'mobile', 'whatsapp', 'wa_id',
             'national_id', 'national_id_hash', 'birth_date', 'dob', 'age', 'address', 'email', 'diagnosis', 'complaint', 'medical_history',
             'clinical_notes', 'doctor_notes', 'patient_notes', 'file_url', 'attachments')
       or (is_pat and k in ('name', 'full_name', 'first_name', 'last_name', 'notes')) then
      o := o || jsonb_build_object(k, case when jsonb_typeof(x) = 'null' then x when jsonb_typeof(x) in ('array', 'object') then 'null'::jsonb else to_jsonb('••••'::text) end);
    else
      o := o || jsonb_build_object(k, public.ro_mask_patients(x));
    end if;
  end loop;
  return o;
end $$;
revoke all on function public.ro_mask_patients(jsonb) from public, anon, authenticated;

-- payroll / employment never reach a supervisor (owner: HR = no)
create function public.ro_strip_payroll(v jsonb) returns jsonb language sql immutable set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(v) <> 'object' then v else
    (select coalesce(jsonb_object_agg(k, case when k = 'business_requests' and jsonb_typeof(x) = 'array'
              then coalesce((select jsonb_agg(e) from jsonb_array_elements(x) e
                              where coalesce(e->>'kind', '') not in ('employment', 'payroll', 'salary_payment', 'advance', 'statutory_payment')), '[]'::jsonb)
              else x end), '{}'::jsonb)
       from jsonb_each(v) t(k, x)
      where k !~ '^(employment|payroll|salar|employee_debt|staff_debt|hr_)')
  end
$$;
revoke all on function public.ro_strip_payroll(jsonb) from public, anon, authenticated;

create function public.ro_shape(p_mode text, v jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if v is null or not public.ro_is_sup_user() then return v; end if;
  if p_mode = 'finance' then v := public.ro_strip_payroll(v); end if;
  if not public.sup_patients() then v := public.ro_mask_patients(v); end if;
  return v;
end $$;
revoke all on function public.ro_shape(text, jsonb) from public, anon, authenticated;

create function public.ro_refuse_hr() returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() then raise exception 'الرواتب ومستحقات الموظفين غير متاحة لحسابك' using errcode = '42501'; end if;
end $$;
revoke all on function public.ro_refuse_hr() from public, anon, authenticated;

-- wrap: public.X(args) → ro_inner.X(args) (same body, moved + revoked); public.X = shape(inner(...)) with the SAME signature, volatility and grants
create function ro_inner.wrap(p_name text, p_mode text) returns integer language plpgsql set search_path = pg_catalog, public as $$
declare r record; g text[]; args text; vol text; body text; n int := 0;
begin
  for r in select p.oid, p.proname, p.pronargs, p.provolatile, pg_get_function_identity_arguments(p.oid) ia, pg_get_function_arguments(p.oid) fa
             from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname = p_name and p.prokind = 'f' and not p.proretset and p.prorettype = 'jsonb'::regtype loop
    g := array(select x from unnest(array['authenticated', 'service_role', 'anon']) x where has_function_privilege(x, r.oid, 'execute'));
    execute format('alter function public.%I(%s) set schema ro_inner', r.proname, r.ia);
    execute format('revoke all on function ro_inner.%I(%s) from public, anon, authenticated', r.proname, r.ia);
    args := coalesce((select string_agg('$' || i, ', ' order by i) from generate_series(1, r.pronargs) i), '');
    vol := case r.provolatile when 'i' then 'stable' when 's' then 'stable' else 'volatile' end;
    body := case when p_mode = 'deny' then format('begin perform public.ro_refuse_hr(); return ro_inner.%I(%s); end', r.proname, args)
                 else format('begin return public.ro_shape(%L, ro_inner.%I(%s)); end', p_mode, r.proname, args) end;
    execute format('create function public.%I(%s) returns jsonb language plpgsql %s security definer set search_path = pg_catalog, public as %L',
                   r.proname, r.fa, vol, body);
    execute format('revoke all on function public.%I(%s) from public, anon', r.proname, r.ia);
    if cardinality(g) > 0 then execute format('grant execute on function public.%I(%s) to %s', r.proname, r.ia, array_to_string(g, ', ')); end if;
    insert into ro_inner.wrapped values ('public.' || r.proname || '(' || r.ia || ')', r.proname, r.ia, p_mode, g);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function ro_inner.wrap(text, text) from public, anon, authenticated;

do $$
declare f text; n int; missing text[] := '{}';
begin
  -- reception / bookings screens (phase 1) — patient identity masked when sup_patients is off
  foreach f in array array['clinic_reception_snapshot', 'clinic_reception_directory', 'clinic_reception_patient_lookup', 'clinic_reception_patient_leads',
      'clinic_reception_links', 'clinic_reception_shared_records', 'clinic_reception_appointment_details', 'clinic_reception_booking_details',
      'clinic_reception_previous_services', 'clinic_reception_previous_services_full', 'clinic_reception_journey_snapshot', 'clinic_reception_journey_hub_snapshot',
      'clinic_reception_queue', 'clinic_reception_owed', 'clinic_reception_activity', 'clinic_reception_collect_review', 'clinic_reception_continuation_candidates',
      'clinic_reception_follow_ups', 'clinic_reception_follow_up', 'clinic_reception_holds', 'clinic_reception_family', 'clinic_reception_outbox_more',
      'clinic_reception_receipt_fix_context', 'clinic_reception_multi_payments', 'clinic_reception_payer_options', 'clinic_reception_payer_last_cards',
      'clinic_reception_execute_all_info', 'clinic_reception_finish_check', 'clinic_reception_booking_readiness', 'clinic_booking_snapshot'] loop
    n := ro_inner.wrap(f, 'patients'); if n = 0 then missing := missing || f; end if;
  end loop;
  -- treasury / accounts (sup_money) — payroll always stripped, patients masked when sup_patients is off
  foreach f in array array['clinic_finance_snapshot', 'clinic_finance_overview', 'clinic_finance_my_collections', 'clinic_finance_day_movements',
      'clinic_finance_shift_movements', 'clinic_finance_account_statement', 'clinic_finance_account_breakdown', 'clinic_finance_entry_people',
      'clinic_finance_entry_origin', 'clinic_finance_cash_vouchers', 'clinic_finance_approval_cases', 'clinic_finance_reports', 'clinic_rcm_day_summary'] loop
    n := ro_inner.wrap(f, 'finance'); if n = 0 then missing := missing || f; end if;
  end loop;
  -- payroll / staff debts: refused for him
  foreach f in array array['clinic_finance_hr_staff', 'clinic_finance_payroll_debt', 'clinic_finance_employee_debt'] loop
    n := ro_inner.wrap(f, 'deny'); if n = 0 then missing := missing || f; end if;
  end loop;
  if cardinality(missing) > 0 then raise notice 'not wrapped (absent or not jsonb): %', array_to_string(missing, ', '); end if;
end $$;

-- ===================================================================== 6. new tables + the wall (step b, after the commit)
-- new tables: an event trigger when this role may create one (superuser); otherwise CI + ro_wall_attach() keep the coverage (the live test reports which)
create function public.ro_wall_on_create() returns event_trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from pg_event_trigger_ddl_commands() d where d.object_type in ('table') and public.ro_wall_schema(d.schema_name)) then
    perform public.ro_wall_attach();
  end if;
end $$;
revoke all on function public.ro_wall_on_create() from public, anon, authenticated;
do $$ begin
  -- grant-decision: as  (the tag «CREATE TABLE AS» below is not a table)
  create event trigger ro_wall_on_create on ddl_command_end when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') execute function public.ro_wall_on_create();
exception when insufficient_privilege then raise notice 'event trigger not created (needs superuser) — new tables are covered by CI + public.ro_wall_attach()';
end $$;
-- >>> END step (a) without section 7 <<<
-- TEST ONLY, rolled back: the fixture account is the supervisor in this transaction without touching public.admins
create or replace function public.ro_is_sup_user() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and auth.uid()::text = current_setting('ssmpd_test.sup', true) $$;
create or replace function public.is_supervisor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and auth.uid()::text = current_setting('ssmpd_test.sup', true) $$;
create or replace function public.sup_money() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.is_supervisor() $$;   -- the owner's choice for this person: ON
create or replace function public.sup_patients() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select false $$;                    -- OFF
select set_config('ssmpd_test.sup', (select v from kv where k = 'sup_uid'), true) is not null as fixture_is_supervisor;
set local lock_timeout = '100ms';   -- from here on no wait longer than 100 ms
-- helpers (temp, gone at rollback): tables written so far in this transaction, as {relid: ins+upd+del}; the app table a relid belongs to
create function pg_temp.ss_counts() returns jsonb language sql as $f$
  select coalesce(jsonb_object_agg(relid::text, n_tup_ins + n_tup_upd + n_tup_del), '{}'::jsonb) from pg_stat_xact_all_tables $f$;
create function pg_temp.ss_written(s0 jsonb, s1 jsonb) returns text[] language sql as $f$
  select coalesce(array_agg(distinct x.t order by x.t), '{}') from (
    select format('%I.%I', n.nspname, c.relname) t
      from jsonb_each_text(s1) e
      join pg_class c on c.oid = coalesce(pg_partition_root(e.key::oid), e.key::oid)
      join pg_namespace n on n.oid = c.relnamespace
     where e.value is distinct from s0 ->> e.key and public.ro_wall_schema(n.nspname) and c.relkind in ('r', 'p')
       and not (n.nspname = 'pg_temp' or n.nspname like 'pg_temp_%')) x $f$;
create function pg_temp.ss_wall(tabs text[]) returns void language plpgsql as $f$
declare t text; begin
  foreach t in array tabs loop
    if not exists (select 1 from pg_trigger g where g.tgrelid = t::regclass and g.tgname = '_ro_wall') then
      execute format('lock table %s in share row exclusive mode nowait', t);   -- never wait for a table lock (no deadlock): busy = INFO
      execute format('create trigger _ro_wall before insert or update or delete on %s for each row execute function public.ro_wall()', t);
    end if;
  end loop; end $f$;
do $t$
declare n int; nt int;
begin
  select count(*), count(*) filter (where not exists (select 1 from pg_trigger g where g.tgrelid = c.oid and g.tgname = '_ro_wall')) into nt, n
    from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname);
  insert into dry values ('S1 app tables / without the wall during this dry-run (the wall is attached per table below)', 'INFO', nt || ' / ' || n, null);
  insert into dry values ('S2 event trigger for new tables', 'INFO', (select count(*) from pg_event_trigger where evtname = 'ro_wall_on_create')::text || ' (0 = not superuser: CI + ro_wall_attach() cover new tables)', null);
  insert into dry values ('S3 shaping wrappers', 'INFO', (select count(*) || ' wrapped: ' || coalesce(string_agg(fname || '/' || mode, ', ' order by fname), '') from ro_inner.wrapped), null);
  insert into dry values ('S4 ro_wall_missing() before step (b)', 'INFO', public.ro_wall_missing()::text, null);
end $t$;
-- R / X / P / M: RPCs as the supervisor (set local role authenticated + jwt)
create temp table rpc_case(kind text, sig text, q text);
insert into rpc_case values
  ('R', 'public.clinic_reception_workspaces()', $s$select public.clinic_reception_workspaces()$s$),
  ('R', 'public.clinic_reception_snapshot(uuid,date,date)', $s$select public.clinic_reception_snapshot(:ws, current_date, current_date)$s$),
  ('R', 'public.clinic_reception_directory(uuid,text)', $s$select public.clinic_reception_directory(:ws, '10')$s$),
  ('R', 'public.clinic_reception_links(uuid)', $s$select public.clinic_reception_links(:ws)$s$),
  ('R', 'public.clinic_reception_masters(uuid)', $s$select public.clinic_reception_masters(:ws)$s$),
  ('R', 'public.clinic_reception_journey_hub_snapshot(uuid,date)', $s$select public.clinic_reception_journey_hub_snapshot(:ws, current_date)$s$),
  ('R', 'public.clinic_reception_shift_watch()', $s$select public.clinic_reception_shift_watch()$s$),
  ('R', 'public.clinic_booking_snapshot(date,date)', $s$select public.clinic_booking_snapshot(current_date, current_date)$s$),
  ('R', 'public.clinic_finance_snapshot(date,date,integer)', $s$select public.clinic_finance_snapshot(current_date, current_date, 0)$s$),
  ('R', 'public.clinic_finance_overview()', $s$select public.clinic_finance_overview()$s$),
  ('R', 'public.clinic_finance_my_collections()', $s$select public.clinic_finance_my_collections()$s$),
  ('R', 'public.money_scope()', $s$select public.money_scope()$s$),
  ('R', 'public.modification_request_list(text)', $s$select public.modification_request_list(null)$s$),
  ('R', 'public.modification_request_mine()', $s$select public.modification_request_mine()$s$),
  ('X', 'public.clinic_reception_command(uuid,text,jsonb,uuid)', $s$select public.clinic_reception_command(:ws, 'cancel', jsonb_build_object('id', :appt, 'reason', 'dry-run'), gen_random_uuid())$s$),
  ('X', 'public.clinic_reception_command(uuid,text,jsonb,uuid)', $s$select public.clinic_reception_command(:ws, 'no_show', jsonb_build_object('id', :appt), gen_random_uuid())$s$),
  ('X', 'public.clinic_reception_command(uuid,text,jsonb,uuid)', $s$select public.clinic_reception_command(:ws, 'arrive', jsonb_build_object('id', :appt), gen_random_uuid())$s$),
  ('X', 'public.clinic_reception_journey_command(uuid,text,jsonb,uuid)', $s$select public.clinic_reception_journey_command(:ws, 'priority', jsonb_build_object('appointment_id', :appt, 'priority', 1), gen_random_uuid())$s$),
  ('X', 'public.clinic_reception_queue(uuid,text,jsonb)', $s$select public.clinic_reception_queue(:ws, 'call', jsonb_build_object('appointment_id', :appt))$s$),
  ('X', 'public.clinic_reception_arrival(uuid,text,jsonb)', $s$select public.clinic_reception_arrival(:ws, 'pay_later', jsonb_build_object('appointment_id', :appt))$s$),
  ('X', 'public.clinic_reception_holds(uuid,text,jsonb,uuid)', $s$select public.clinic_reception_holds(:ws, 'create', jsonb_build_object('appointment_id', :appt), gen_random_uuid())$s$),
  ('X', 'public.clinic_reception_follow_ups(uuid,text,jsonb)', $s$select public.clinic_reception_follow_ups(:ws, 'add', jsonb_build_object('appointment_id', :appt, 'note', 'dry-run'))$s$),
  ('X', 'public.clinic_reception_patient_basic(uuid,text,jsonb)', $s$select public.clinic_reception_patient_basic(:ws, 'save', jsonb_build_object('patient_id', :pat))$s$),
  ('X', 'public.clinic_booking_command(text,jsonb,uuid)', $s$select public.clinic_booking_command('receive', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_booking_shift(text,jsonb,uuid)', $s$select public.clinic_booking_shift('open', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_peer_handover(text,jsonb,uuid)', $s$select public.clinic_finance_peer_handover('accept', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_treasury_command(text,jsonb,uuid)', $s$select public.clinic_finance_treasury_command('transfer_request', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_main_custody(text,jsonb,uuid)', $s$select public.clinic_finance_main_custody('receive', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_corrections(text,jsonb,uuid)', $s$select public.clinic_finance_corrections('prepare', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_drawer_request(text,jsonb)', $s$select public.clinic_finance_drawer_request('request', '{}'::jsonb)$s$),
  ('X', 'public.clinic_finance_shift_expense(text,jsonb)', $s$select public.clinic_finance_shift_expense('add', '{}'::jsonb)$s$),
  ('X', 'public.clinic_finance_month_end(text,jsonb)', $s$select public.clinic_finance_month_end('add_item', '{}'::jsonb)$s$),
  ('X', 'public.clinic_finance_supplier_pay(text,jsonb)', $s$select public.clinic_finance_supplier_pay('request', '{}'::jsonb)$s$),
  ('X', 'public.clinic_finance_ledger_command(text,jsonb,uuid)', $s$select public.clinic_finance_ledger_command('draft_save', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_cash_voucher_command(text,jsonb,uuid)', $s$select public.clinic_finance_cash_voucher_command('create', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_collect(uuid,uuid,text,numeric,text,uuid)', $s$select public.clinic_finance_collect(:inv, null, 'cash', 1, null, gen_random_uuid())$s$),
  ('X', 'public.price_lists_command(text,jsonb)', $s$select public.price_lists_command('save', '{}'::jsonb)$s$),
  ('X', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)', $s$select public.clinic_reception_doctor_payout('pay', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_review_request(uuid,boolean,text)', $s$select public.clinic_finance_review_request(gen_random_uuid(), true, 'dry-run')$s$),
  ('X', 'public.clinic_finance_instapay(text,jsonb,uuid)', $s$select public.clinic_finance_instapay('confirm', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_case_settle(text,jsonb,uuid)', $s$select public.clinic_finance_case_settle('settle', '{}'::jsonb, gen_random_uuid())$s$),
  ('X', 'public.clinic_finance_doctor_payout_receipt(uuid)', $s$select public.clinic_finance_doctor_payout_receipt(gen_random_uuid())$s$),
  ('X', 'public.inventory_receive_invoice(uuid,jsonb,text,date,text,uuid)', $s$select public.inventory_receive_invoice(gen_random_uuid(), '[]'::jsonb, 'dry-run', current_date, null, gen_random_uuid())$s$),
  ('X', 'public.inventory_approve_count(uuid)', $s$select public.inventory_approve_count(gen_random_uuid())$s$),
  ('X', 'public.staff_commitment_decide(uuid,text,jsonb)', $s$select public.staff_commitment_decide(gen_random_uuid(), 'approve', '{}'::jsonb)$s$),
  ('X', 'public.price_quick_set(uuid,numeric,date,text)', $s$select public.price_quick_set((select id from public.pricing_services limit 1), 1, current_date, 'dry-run')$s$),
  ('X', 'public.social_reply_template_set(uuid,boolean,text)', $s$select public.social_reply_template_set(gen_random_uuid(), true, 'dry-run')$s$),
  ('X', 'direct: public.pricing_services insert', $s$insert into public.pricing_services(name, base_price) values ('dry-run', 1)$s$),
  ('X', 'public.hr_payroll_command(text,jsonb)', $s$select public.hr_payroll_command('save', '{}'::jsonb)$s$),
  ('X', 'public.clinic_finance_payroll_debt(text,date)', $s$select public.clinic_finance_payroll_debt('list', current_date)$s$),
  ('X', 'public.modification_request_set_status(uuid,text,text)', $s$select public.modification_request_set_status(:req, 'done', 'dry-run')$s$),
  ('X', 'public.modification_request_requeue(uuid)', $s$select public.modification_request_requeue(:req)$s$),
  ('X', 'direct: public.pricing_services', $s$update public.pricing_services set base_price = base_price$s$),
  ('X', 'direct: public.admins (own row)', $s$update public.admins set name = name where user_id = auth.uid()$s$),
  ('M', 'public.modification_request_submit(jsonb)', $s$select public.modification_request_submit('{"body":"تجربة مشرف النظام — اختبار متراجع","screen":"reception"}'::jsonb)$s$);
-- one RPC call as the supervisor: returns 'ok' or '<sqlstate> <message>'; tables written are put in kv('w')
create function pg_temp.ss_call(q text) returns text language plpgsql as $f$
declare s0 jsonb; err text; wt text := '';
begin
  perform set_config('ssmpd.ro', '', true); perform set_config('ssmpd.ro_ws', '', true);
  begin
    s0 := pg_temp.ss_counts();
    execute 'set local role authenticated';
    execute q;
    execute 'reset role';
    wt := array_to_string(pg_temp.ss_written(s0, pg_temp.ss_counts()), ',');   -- a variable survives the undo below; a row would not
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then err := 'ok';
    when others then execute 'reset role'; err := sqlstate || ' ' || sqlerrm;
  end;
  insert into kv values ('w', wt) on conflict (k) do update set v = excluded.v;
  return err;
end $f$;
do $t$
declare sup_uid uuid := (select v::uuid from kv where k = 'sup_uid'); ws uuid := (select v::uuid from kv where k = 'ws');
        appt text; pat text; inv text; req text; r record; q text; a text; b text; w text; walled text; snap jsonb; nm text; v jsonb; err text; ok boolean;
        p1 text; p2 text; p3 text; p1ok boolean;
begin
  appt := null; inv := null;
  if to_regclass('clinic_reception.appointments') is not null then
    begin execute 'select id::text from clinic_reception.appointments where workspace_id = $1 limit 1' into appt using ws; exception when others then appt := null; end; end if;
  if to_regclass('clinic_finance.invoices') is not null then
    begin execute 'select id::text from clinic_finance.invoices limit 1' into inv; exception when others then inv := null; end; end if;
  appt := quote_literal(coalesce(appt, gen_random_uuid()::text)) || '::uuid';
  pat := quote_literal(coalesce((select p.id::text from clinic_reception.patients p where p.workspace_id = ws limit 1), gen_random_uuid()::text)) || '::uuid';
  inv := quote_literal(coalesce(inv, gen_random_uuid()::text)) || '::uuid';
  req := quote_literal(coalesce((select x.id::text from modreq.requests x limit 1), gen_random_uuid()::text)) || '::uuid';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sup_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sup_uid::text, true);
  for r in select * from rpc_case loop
    if r.sig not like 'direct:%' and to_regprocedure(r.sig) is null then
      insert into dry values (r.kind || ' ' || r.sig, 'present', 'absent on this server', null); continue; end if;
    q := replace(replace(replace(replace(replace(r.q, ':ws', quote_literal(ws) || '::uuid'), ':appt', appt), ':pat', pat), ':inv', inv), ':req', req);
    delete from kv where k = 'w';
    a := pg_temp.ss_call(q);                                   -- 1st run: no wall (only the gates) — which tables would it write?
    w := coalesce((select x.v from kv x where x.k = 'w'), '');
    b := a; walled := '';
    if a = 'ok' and w <> '' then                               -- 2nd run with the wall on exactly those tables (attached + undone together)
      begin
        perform pg_temp.ss_wall(string_to_array(w, ','));
        b := pg_temp.ss_call(q); walled := w;
        raise exception 'undo' using errcode = 'P0099';
      exception when sqlstate 'P0099' then null;
        when lock_not_available then b := 'busy (lock_timeout) on ' || w;
      end;
    end if;
    if r.kind = 'R' then
      insert into dry values ('R ' || r.sig, 'reads without error, writes nothing', left(case when w <> '' then 'WRITES ' || w || ' → ' || b else a end, 150),
        a = 'ok' and w = '');
    elsif r.kind = 'M' then
      insert into dry values ('M1 he submits his own edit request (wall on ' || coalesce(nullif(walled, ''), '—') || ')', 'accepted', left(b, 150), b = 'ok' and walled <> '');
    else
      ok := case when b like 'busy%' then null
                 when b <> 'ok' and (b like '42501 %' or b like '%row-level security%' or b like '%permission denied%') then true
                 when b = 'ok' and w <> '' then false
                 else null end;
      insert into dry values ('X ' || r.sig || ' ' || coalesce(substring(r.q from $p$'([a-z_]+)'$p$), ''), 'refused (wall / gate)',
        left(case when b = 'ok' and w <> '' then 'ACCEPTED and wrote ' || w when b = 'ok' then 'accepted, no row changed (inconclusive)' else b end, 150), ok);
    end if;
  end loop;
  -- R2: patients masked in his live snapshot (sup_patients OFF)
  begin
    execute 'set local role authenticated';
    snap := public.clinic_reception_snapshot(ws, current_date, current_date);
    execute 'reset role';
  exception when others then execute 'reset role'; snap := null; end;
  nm := (select e->>'name' from jsonb_array_elements(coalesce(snap->'patients', '[]'::jsonb)) e where e ? 'name' limit 1);
  insert into dry values ('R2 patient names masked in his live snapshot', '••••', coalesce(case when nm = '••••' then '••••' else 'VISIBLE' end, 'no patient in range'), coalesce(nm = '••••', snap is not null));
  -- P: practice. 1st run finds the tables «open» writes; then ONE undone block: wall on them + clinic_reception.patients, open, training write, live write.
  -- results go to variables (rows written inside the undone block would vanish with it)
  delete from kv where k = 'w';
  a := pg_temp.ss_call($q$select public.clinic_reception_training('open')$q$);
  w := coalesce((select x.v from kv x where x.k = 'w'), '');
  p1 := 'not run'; p2 := null; p3 := null; p1ok := false;
  begin
    perform pg_temp.ss_wall(array_remove(string_to_array(w, ','), null) || array['clinic_reception.patients']);
    perform set_config('ssmpd.ro', '', true); perform set_config('ssmpd.ro_ws', '', true);
    begin
      execute 'set local role authenticated';
      v := public.clinic_reception_training('open');
      execute 'reset role'; err := null;
    exception when others then execute 'reset role'; err := sqlerrm; v := null; end;
    p1 := coalesce(left(err, 140), v->>'workspace_id'); p1ok := err is null and v ? 'workspace_id';
    if v ? 'workspace_id' then
      perform set_config('ssmpd.ro_ws', '', true);
      begin
        update clinic_reception.patients set file_no = file_no where ctid in (select ctid from clinic_reception.patients where workspace_id = (v->>'workspace_id')::uuid limit 5);
        p2 := 'ok';
      exception when others then p2 := left(sqlerrm, 140); end;
      begin
        update clinic_reception.patients set file_no = file_no where ctid in (select ctid from clinic_reception.patients where workspace_id = ws limit 1);
        p3 := 'ACCEPTED';
      exception when others then p3 := left(sqlerrm, 140); end;
    end if;
    raise exception 'undo' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
    when lock_not_available then p1 := 'busy (lock_timeout)'; p1ok := null;
  end;
  insert into dry values ('P1 he opens the training space (wall on ' || coalesce(nullif(w, ''), '—') || ')', 'workspace id', p1, p1ok);
  insert into dry values ('P2 a TRAINING row write is allowed for him', 'no error', coalesce(p2, 'not run'), p2 = 'ok');
  insert into dry values ('P3 a LIVE row write is still refused', 'wall', coalesce(p3, 'not run'), p3 like 'حسابك للاطّلاع فقط%');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
insert into dry values ('Z this transaction lasted (s)', 'INFO', round(extract(epoch from clock_timestamp() - now())::numeric, 1)::text, null);
select case when ok then 'PASS' when ok is null then 'INFO' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected
  from dry order by case when ok = false then 0 when ok is null then 2 else 1 end, step;
rollback;
-- ======================================================================= TRANSACTION 3
begin;
set local lock_timeout = '2s';
set local statement_timeout = '300s';
do $d$ begin perform set_config('deadlock_timeout', '50ms', true);   -- if allowed (superuser): in any lock cycle THIS session gives up first
exception when others then null; end $d$;
savepoint ss_live_guard;
create temp table dry(step text, expected text, actual text, ok boolean);
create temp table kv(k text primary key, v text);
do $t$
declare rec_admin uuid; rec_uid uuid; sup_admin uuid; sup_uid uuid; ws uuid; own_uid uuid;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- supervisor fixture: another plain account with NO extra role at all (the key is base-role only)
  select xr_a.id, xr_a.user_id into sup_admin, sup_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.id <> rec_admin
     and xr_a.role in ('nursing','customer_service','doctor_assistant','designer','page_manager')
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id)
   order by xr_a.created_at, xr_a.id
   limit 1;
  if sup_admin is null then raise exception 'no plain account for the supervisor fixture'; end if;
  -- the owner (an active super_admin with a login): role / switch changes are made AS the owner, like the real users screen
  -- (the live guard_admin_changes() refuses a role change unless is_super())
  select xr_s.user_id into own_uid
    from public.admins xr_s
   where xr_s.active and xr_s.user_id is not null
     and (xr_s.role = 'super_admin' or exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_s.id and xr_e.role = 'super_admin'))
   order by (xr_s.role = 'super_admin') desc, xr_s.created_at, xr_s.id
   limit 1;
  if own_uid is null then raise exception 'no active super_admin account with a login'; end if;
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.patients p where p.workspace_id = w.id) desc, w.id limit 1;
  if ws is null then raise exception 'no live reception workspace'; end if;
  insert into kv values ('rec_admin', rec_admin), ('rec_uid', rec_uid), ('sup_admin', sup_admin), ('sup_uid', sup_uid), ('own_uid', own_uid), ('ws', ws), ('phase', 'before');
end $t$;
-- >>> BEGIN migration body (step a, verbatim, without begin/commit) <<<
set local lock_timeout = '2s';

do $$ begin
  if to_regprocedure('public.is_supervisor()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.is_pilot_participant()') is null
     or to_regprocedure('clinic_reception.sync_catalog(uuid)') is null or to_regprocedure('clinic_reception.sync_catalog_for_read(uuid)') is null or to_regprocedure('clinic_reception.ws_is_live(uuid)') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null or to_regprocedure('public.money_scope()') is null
     or to_regprocedure('modreq.mgr()') is null or to_regprocedure('public.modification_request_list(text)') is null
     or to_regprocedure('public.modification_request_mine()') is null or to_regprocedure('public.modification_request_file_allowed(text,boolean)') is null
     or to_regclass('clinic_reception.workspaces') is null or to_regclass('storage.objects') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

-- identity helpers. ro_is_sup_user: ANY admins row of this JWT user with the key (active or not) → walled. is_supervisor: active → gets the reads.
create function public.ro_is_sup_user() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.role = 'system_supervisor')
$$;
create function public.is_supervisor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor')
$$;
create function public.sup_money() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_money); end $$;
create function public.sup_patients() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and a.role = 'system_supervisor' and a.sup_patients); end $$;
-- grant-decision: public.is_supervisor
-- grant-decision: public.sup_money
-- grant-decision: public.sup_patients
revoke all on function public.ro_is_sup_user(), public.is_supervisor(), public.sup_money(), public.sup_patients() from public, anon;
grant execute on function public.ro_is_sup_user(), public.is_supervisor(), public.sup_money(), public.sup_patients() to authenticated, service_role;

-- base-role only + only the super admin changes the switches
create function public.ro_supervisor_role_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'admin_extra_roles' then
    if new.role = 'system_supervisor' then raise exception '«مشرف النظام» دور أساسي فقط ولا يُضاف كدور إضافي' using errcode = '42501'; end if;
    if exists (select 1 from public.admins a where a.id = new.admin_id and a.role = 'system_supervisor') then
      raise exception '«مشرف النظام» لا يُجمع مع أي دور آخر' using errcode = '42501'; end if;
    return new;
  end if;
  -- admins
  if new.role = 'system_supervisor' and (tg_op = 'INSERT' or old.role is distinct from 'system_supervisor') and public.ro_wall_missing() > 0 then
    raise exception 'لا يمكن تعيين «مشرف النظام» قبل اكتمال حماية كل الجداول (% جدول بدون حماية) — شغّل call public.ro_wall_attach_all();', public.ro_wall_missing()
      using errcode = '42501'; end if;
  if new.role = 'system_supervisor' and exists (select 1 from public.admin_extra_roles e where e.admin_id = new.id) then
    raise exception 'احذف الأدوار الإضافية أولًا: «مشرف النظام» لا يُجمع مع أي دور آخر' using errcode = '42501'; end if;
  if auth.uid() is not null and not public.has_role('super_admin')
     and (tg_op = 'INSERT' and (new.sup_money or new.sup_patients)
          or tg_op = 'UPDATE' and (new.sup_money is distinct from old.sup_money or new.sup_patients is distinct from old.sup_patients)) then
    raise exception 'مفاتيح «مشرف النظام» يغيّرها المالك فقط' using errcode = '42501'; end if;
  return new;
end $$;
revoke all on function public.ro_supervisor_role_guard() from public, anon, authenticated;
-- ===================================================================== 3. the write wall
create function clinic_reception.ro_is_training(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.training and w.mode = 'trial')
$$;
revoke all on function clinic_reception.ro_is_training(uuid) from public, anon, authenticated;

-- the ONLY writes a supervisor may make (everything else raises)
create function public.ro_wall_allows(p_schema text, p_table text, p_op text, p_new jsonb, p_old jsonb) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); f text := coalesce(current_setting('ssmpd.ro_ws', true), '');
begin
  if me is null then return false; end if;
  if p_schema = 'clinic_reception' then
    -- practice: a TRAINING workspace only, and never in a transaction that touched a live workspace
    if f = 'live' then return false; end if;
    if p_table = 'workspaces' then
      return (p_new is null or (coalesce((p_new->>'training')::boolean, false) and p_new->>'mode' = 'trial'))
         and (p_old is null or (coalesce((p_old->>'training')::boolean, false) and p_old->>'mode' = 'trial'));
    end if;
    if coalesce(p_new, p_old) ? 'workspace_id' then
      return (p_new is null or clinic_reception.ro_is_training(nullif(p_new->>'workspace_id', '')::uuid))
         and (p_old is null or clinic_reception.ro_is_training(nullif(p_old->>'workspace_id', '')::uuid));
    end if;
    return f = 'training';   -- child rows without workspace_id: only inside an RPC that passed access() on a training space
  end if;
  if p_schema = 'modreq' and p_op = 'INSERT' then
    if p_table = 'requests' then return (p_new->>'created_by')::uuid = me; end if;
    if p_table = 'status_log' then
      return (p_new->>'actor')::uuid = me and p_new->>'to_status' = 'new' and p_new->>'from_status' is null
         and exists (select 1 from modreq.requests r where r.id = (p_new->>'request_id')::uuid and r.created_by = me);
    end if;
    return false;
  end if;
  if p_schema = 'public' and p_table in ('login_sessions', 'usage_activity_log', 'notification_reads', 'comment_reads', 'personal_notice_reads', 'guide_reads') then
    return (p_new is null or (p_new->>'admin_id')::uuid = me) and (p_old is null or (p_old->>'admin_id')::uuid = me);
  end if;
  return false;
end $$;
revoke all on function public.ro_wall_allows(text, text, text, jsonb, jsonb) from public, anon, authenticated;

create function public.ro_wall() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
-- system_supervisor write wall (20261218610000)
declare k text := auth.uid()::text; c text;
begin
  if k is null then return coalesce(new, old); end if;                         -- cron / service_role / workers: untouched
  c := current_setting('ssmpd.ro', true);
  if c is distinct from k || ':1' then
    if c = k || ':0' then return coalesce(new, old); end if;                   -- normal user, cached for this transaction
    if not public.ro_is_sup_user() then perform set_config('ssmpd.ro', k || ':0', true); return coalesce(new, old); end if;
    perform set_config('ssmpd.ro', k || ':1', true);
  end if;
  if public.ro_wall_allows(tg_table_schema, tg_table_name, tg_op,
       case when tg_op <> 'DELETE' then to_jsonb(new) end, case when tg_op <> 'INSERT' then to_jsonb(old) end) then
    return coalesce(new, old);
  end if;
  raise exception 'حسابك للاطّلاع فقط — لا يمكن الحفظ على البيانات الحقيقية (%.%)', tg_table_schema, tg_table_name using errcode = '42501';
end $$;
revoke all on function public.ro_wall() from public, anon, authenticated;

-- which schemas are "app" schemas: everything except the platform ones (so a NEW app schema is covered too)
create function public.ro_wall_schema(p_schema text) returns boolean language sql immutable as $$
  select p_schema not in ('pg_catalog', 'information_schema', 'pg_toast', 'auth', 'storage', 'realtime', '_realtime', 'extensions', 'graphql', 'graphql_public',
                          'net', 'cron', 'vault', 'pgsodium', 'pgsodium_masks', 'supabase_functions', 'supabase_migrations', '_analytics', 'pgbouncer', 'pgtle', 'topology')
     and p_schema !~ '^pg_(temp|toast_temp)'
$$;
revoke all on function public.ro_wall_schema(text) from public, anon, authenticated;

-- how many app tables still have no wall (the role cannot be assigned until this is 0)
create function public.ro_wall_missing() returns integer language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return (select count(*) from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace
           where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
             and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall'));
end $$;
revoke all on function public.ro_wall_missing() from public, anon;
grant execute on function public.ro_wall_missing() to authenticated, service_role;

-- one table: NULL = walled (or already was); 'lock' = busy (NOWAIT / deadlock), retry later; anything else = the error
create function public.ro_wall_attach_one(p_schema text, p_table text) returns text language plpgsql set search_path = pg_catalog, public as $$
begin
  execute format('lock table %I.%I in share row exclusive mode nowait', p_schema, p_table);   -- never WAIT for the lock: busy = retry later
  execute format('create trigger _ro_wall before insert or update or delete on %I.%I for each row execute function public.ro_wall()', p_schema, p_table);
  return null;
exception when duplicate_object then return null;
  when lock_not_available or deadlock_detected then return 'lock';
  when others then return sqlerrm;
end $$;
revoke all on function public.ro_wall_attach_one(text, text) from public, anon, authenticated;

-- every app table without a wall, in ONE transaction (used by the event trigger and by later migrations that create a table — only their new tables);
-- raises if a table cannot get it
create function public.ro_wall_attach() returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; n int := 0; e text; bad text[] := '{}';
begin
  for r in select n2.nspname, c.relname from pg_class c join pg_namespace n2 on n2.oid = c.relnamespace
            where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
              and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
            order by 1, 2 loop
    e := public.ro_wall_attach_one(r.nspname, r.relname);
    if e is null then n := n + 1; else bad := bad || (r.nspname || '.' || r.relname || ': ' || e); end if;
  end loop;
  if cardinality(bad) > 0 then raise exception 'الحائط لم يُركَّب على: %', array_to_string(bad, ' | '); end if;
  return n;
end $$;

-- the APPLY step (b): table by table, COMMIT after each (each holds its lock for one CREATE TRIGGER only); busy tables retried every 2 s, up to p_rounds.
-- No SET clause / SECURITY DEFINER on purpose: a procedure with either cannot COMMIT. Run as the migration owner: call public.ro_wall_attach_all();
create procedure public.ro_wall_attach_all(p_rounds integer default 30) language plpgsql as $$
declare r record; e text; rounds integer := 0; done integer := 0; bad text[]; left_ integer;
begin
  loop
    rounds := rounds + 1; bad := '{}';
    for r in select n2.nspname, c.relname from pg_catalog.pg_class c join pg_catalog.pg_namespace n2 on n2.oid = c.relnamespace
              where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n2.nspname)
                and not exists (select 1 from pg_catalog.pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
              order by 1, 2 loop
      perform pg_catalog.set_config('lock_timeout', '2s', true);
      e := public.ro_wall_attach_one(r.nspname, r.relname);
      if e is null then done := done + 1; else bad := bad || (r.nspname || '.' || r.relname || ': ' || e); end if;
      commit;
    end loop;
    left_ := public.ro_wall_missing();
    exit when left_ = 0;
    if rounds >= p_rounds then
      raise exception 'الحائط لسه ناقص على % جدول بعد % محاولة: %', left_, rounds, array_to_string(bad[1:10], ' | ');
    end if;
    perform pg_catalog.pg_sleep(2);
    commit;
  end loop;
  raise notice 'ro_wall: % tables walled in % round(s); every app table has the wall', done, rounds;
end $$;
revoke all on procedure public.ro_wall_attach_all(integer) from public, anon, authenticated;
revoke all on function public.ro_wall_attach() from public, anon, authenticated;

-- ===================================================================== 4. reads (wrappers; the old bodies are untouched)
alter function clinic_reception.access(uuid, text) rename to access_before_supervisor;
revoke all on function clinic_reception.access_before_supervisor(uuid, text) from public, anon, authenticated;
create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
-- system_supervisor wrapper (20261218610000)
declare m text; tr boolean;
begin
  if public.ro_is_sup_user() then
    select w.mode, (w.training and w.training_archived_at is null) into m, tr from clinic_reception.workspaces w where w.id = p_workspace;
    if coalesce(tr, false) and m = 'trial' then
      if coalesce(current_setting('ssmpd.ro_ws', true), '') <> 'live' then perform set_config('ssmpd.ro_ws', 'training', true); end if;
      return clinic_reception.access_before_supervisor(p_workspace, p_action);   -- the practice wrapper gives him the reception rights there
    end if;
    perform set_config('ssmpd.ro_ws', 'live', true);                              -- sticky: no training write after this in the same transaction
    if m = 'live' and public.is_supervisor()
       and (p_action in ('view', 'book', 'execute', 'collect', 'manage', 'warehouse')
            or p_action in ('reports', 'review', 'finance_review') and public.sup_money()) then
      return public.my_admin_id();                                                -- he SEES; the wall refuses any write
    end if;
  end if;
  return clinic_reception.access_before_supervisor(p_workspace, p_action);
end $$;
revoke all on function clinic_reception.access(uuid, text) from public, anon, authenticated;

alter function clinic_reception.is_pilot_participant() rename to is_pilot_participant_before_supervisor;
create function clinic_reception.is_pilot_participant() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.is_supervisor() or clinic_reception.is_pilot_participant_before_supervisor()
$$;
do $$ begin
  -- keep whatever grants the old function had (it is called from client-facing wrappers only, but stay identical)
  if has_function_privilege('authenticated', 'clinic_reception.is_pilot_participant_before_supervisor()', 'execute') then
    grant execute on function clinic_reception.is_pilot_participant() to authenticated; else
    revoke all on function clinic_reception.is_pilot_participant() from public, anon, authenticated; end if;
end $$;

alter function clinic_reception.sync_catalog(uuid) rename to sync_catalog_before_supervisor;
create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() and clinic_reception.ws_is_live(p_workspace) then return; end if;   -- his reads never write; the next staff load syncs
  perform clinic_reception.sync_catalog_before_supervisor(p_workspace);
end $$;
revoke all on function clinic_reception.sync_catalog(uuid), clinic_reception.sync_catalog_before_supervisor(uuid) from public, anon, authenticated;
alter function clinic_reception.sync_catalog_for_read(uuid) rename to sync_catalog_for_read_before_supervisor;
create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() and clinic_reception.ws_is_live(p_workspace) then return; end if;   -- opening the snapshot writes catalog_read_syncs: not for him
  perform clinic_reception.sync_catalog_for_read_before_supervisor(p_workspace);
end $$;
revoke all on function clinic_reception.sync_catalog_for_read(uuid), clinic_reception.sync_catalog_for_read_before_supervisor(uuid) from public, anon, authenticated;

alter function clinic_finance.allowed(text) rename to allowed_before_supervisor;
create function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.is_supervisor() then public.sup_money() else clinic_finance.allowed_before_supervisor(p_action) end
$$;
do $$ begin
  if has_function_privilege('authenticated', 'clinic_finance.allowed_before_supervisor(text)', 'execute') then
    grant execute on function clinic_finance.allowed(text) to authenticated; else
    revoke all on function clinic_finance.allowed(text) from public, anon, authenticated; end if;
end $$;

alter function public.money_scope() rename to money_scope_before_supervisor;
create function public.money_scope() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.is_supervisor() then case when public.sup_money() then 'all' else 'none' end else public.money_scope_before_supervisor() end
$$;
revoke all on function public.money_scope(), public.money_scope_before_supervisor() from public, anon;
grant execute on function public.money_scope() to authenticated, service_role;
revoke all on function public.money_scope_before_supervisor() from authenticated;

-- edit requests: he reads ALL (list + screenshots), never changes a status (set_status / requeue keep modreq.mgr())
create function modreq.can_read_all() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select modreq.mgr() or public.is_supervisor()
$$;
revoke all on function modreq.can_read_all() from public, anon, authenticated;
create table modreq.ro_saved_defs(sig text primary key, def text not null);
alter table modreq.ro_saved_defs enable row level security;
revoke all on modreq.ro_saved_defs from public, anon, authenticated;
do $$
declare s text; d text; a text; b text; n int;
begin
  foreach s in array array['public.modification_request_list(text)', 'public.modification_request_file_allowed(text,boolean)', 'public.modification_request_mine()'] loop
    d := pg_get_functiondef(s::regprocedure);
    insert into modreq.ro_saved_defs values (s, d);
    if s like '%_list(%' then a := 'if not modreq.mgr() then raise exception'; b := 'if not modreq.can_read_all() then raise exception';
    elsif s like '%_file_allowed(%' then a := '(not p_write and modreq.mgr())'; b := '(not p_write and modreq.can_read_all())';
    else a := '''is_manager'', modreq.mgr(),'; b := '''is_manager'', modreq.mgr(), ''can_read_all'', modreq.can_read_all(),'; end if;
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception 'anchor % found % times in %', a, n, s; end if;
    execute replace(d, a, b);
  end loop;
end $$;

-- ===================================================================== 5. shaping wrappers (patients / payroll)
create schema ro_inner;
revoke all on schema ro_inner from public, anon, authenticated;
create table ro_inner.wrapped(sig text primary key, fname text not null, ia text not null, mode text not null, grants text[] not null);
alter table ro_inner.wrapped enable row level security;
revoke all on ro_inner.wrapped from public, anon, authenticated;
create table ro_inner.apply_log(step text not null, held_ms numeric not null, at timestamptz not null default now());   -- read by tests/system-supervisor-post-apply-check.sql
alter table ro_inner.apply_log enable row level security;
revoke all on ro_inner.apply_log from public, anon, authenticated;

-- «••••» for every patient identity field (any depth); a "name" only inside an object that is a patient (has file_no / patient_code)
create function public.ro_mask_patients(v jsonb) returns jsonb language plpgsql immutable set search_path = pg_catalog, public as $$
declare k text; x jsonb; o jsonb; is_pat boolean;
begin
  if v is null then return null; end if;
  if jsonb_typeof(v) = 'array' then
    return coalesce((select jsonb_agg(public.ro_mask_patients(e) order by i) from jsonb_array_elements(v) with ordinality t(e, i)), '[]'::jsonb);
  end if;
  if jsonb_typeof(v) <> 'object' then return v; end if;
  is_pat := v ? 'file_no' or v ? 'patient_code';
  o := '{}'::jsonb;
  for k, x in select * from jsonb_each(v) loop
    if k in ('patient_name', 'customer_name', 'lead_name', 'contact_name', 'guardian_name', 'holder_name', 'payer_name',
             'phone', 'phone2', 'phone_normalized', 'patient_phone', 'customer_phone', 'guardian_phone', 'contact_phone', 'mobile', 'whatsapp', 'wa_id',
             'national_id', 'national_id_hash', 'birth_date', 'dob', 'age', 'address', 'email', 'diagnosis', 'complaint', 'medical_history',
             'clinical_notes', 'doctor_notes', 'patient_notes', 'file_url', 'attachments')
       or (is_pat and k in ('name', 'full_name', 'first_name', 'last_name', 'notes')) then
      o := o || jsonb_build_object(k, case when jsonb_typeof(x) = 'null' then x when jsonb_typeof(x) in ('array', 'object') then 'null'::jsonb else to_jsonb('••••'::text) end);
    else
      o := o || jsonb_build_object(k, public.ro_mask_patients(x));
    end if;
  end loop;
  return o;
end $$;
revoke all on function public.ro_mask_patients(jsonb) from public, anon, authenticated;

-- payroll / employment never reach a supervisor (owner: HR = no)
create function public.ro_strip_payroll(v jsonb) returns jsonb language sql immutable set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(v) <> 'object' then v else
    (select coalesce(jsonb_object_agg(k, case when k = 'business_requests' and jsonb_typeof(x) = 'array'
              then coalesce((select jsonb_agg(e) from jsonb_array_elements(x) e
                              where coalesce(e->>'kind', '') not in ('employment', 'payroll', 'salary_payment', 'advance', 'statutory_payment')), '[]'::jsonb)
              else x end), '{}'::jsonb)
       from jsonb_each(v) t(k, x)
      where k !~ '^(employment|payroll|salar|employee_debt|staff_debt|hr_)')
  end
$$;
revoke all on function public.ro_strip_payroll(jsonb) from public, anon, authenticated;

create function public.ro_shape(p_mode text, v jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if v is null or not public.ro_is_sup_user() then return v; end if;
  if p_mode = 'finance' then v := public.ro_strip_payroll(v); end if;
  if not public.sup_patients() then v := public.ro_mask_patients(v); end if;
  return v;
end $$;
revoke all on function public.ro_shape(text, jsonb) from public, anon, authenticated;

create function public.ro_refuse_hr() returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.ro_is_sup_user() then raise exception 'الرواتب ومستحقات الموظفين غير متاحة لحسابك' using errcode = '42501'; end if;
end $$;
revoke all on function public.ro_refuse_hr() from public, anon, authenticated;

-- wrap: public.X(args) → ro_inner.X(args) (same body, moved + revoked); public.X = shape(inner(...)) with the SAME signature, volatility and grants
create function ro_inner.wrap(p_name text, p_mode text) returns integer language plpgsql set search_path = pg_catalog, public as $$
declare r record; g text[]; args text; vol text; body text; n int := 0;
begin
  for r in select p.oid, p.proname, p.pronargs, p.provolatile, pg_get_function_identity_arguments(p.oid) ia, pg_get_function_arguments(p.oid) fa
             from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname = p_name and p.prokind = 'f' and not p.proretset and p.prorettype = 'jsonb'::regtype loop
    g := array(select x from unnest(array['authenticated', 'service_role', 'anon']) x where has_function_privilege(x, r.oid, 'execute'));
    execute format('alter function public.%I(%s) set schema ro_inner', r.proname, r.ia);
    execute format('revoke all on function ro_inner.%I(%s) from public, anon, authenticated', r.proname, r.ia);
    args := coalesce((select string_agg('$' || i, ', ' order by i) from generate_series(1, r.pronargs) i), '');
    vol := case r.provolatile when 'i' then 'stable' when 's' then 'stable' else 'volatile' end;
    body := case when p_mode = 'deny' then format('begin perform public.ro_refuse_hr(); return ro_inner.%I(%s); end', r.proname, args)
                 else format('begin return public.ro_shape(%L, ro_inner.%I(%s)); end', p_mode, r.proname, args) end;
    execute format('create function public.%I(%s) returns jsonb language plpgsql %s security definer set search_path = pg_catalog, public as %L',
                   r.proname, r.fa, vol, body);
    execute format('revoke all on function public.%I(%s) from public, anon', r.proname, r.ia);
    if cardinality(g) > 0 then execute format('grant execute on function public.%I(%s) to %s', r.proname, r.ia, array_to_string(g, ', ')); end if;
    insert into ro_inner.wrapped values ('public.' || r.proname || '(' || r.ia || ')', r.proname, r.ia, p_mode, g);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function ro_inner.wrap(text, text) from public, anon, authenticated;

do $$
declare f text; n int; missing text[] := '{}';
begin
  -- reception / bookings screens (phase 1) — patient identity masked when sup_patients is off
  foreach f in array array['clinic_reception_snapshot', 'clinic_reception_directory', 'clinic_reception_patient_lookup', 'clinic_reception_patient_leads',
      'clinic_reception_links', 'clinic_reception_shared_records', 'clinic_reception_appointment_details', 'clinic_reception_booking_details',
      'clinic_reception_previous_services', 'clinic_reception_previous_services_full', 'clinic_reception_journey_snapshot', 'clinic_reception_journey_hub_snapshot',
      'clinic_reception_queue', 'clinic_reception_owed', 'clinic_reception_activity', 'clinic_reception_collect_review', 'clinic_reception_continuation_candidates',
      'clinic_reception_follow_ups', 'clinic_reception_follow_up', 'clinic_reception_holds', 'clinic_reception_family', 'clinic_reception_outbox_more',
      'clinic_reception_receipt_fix_context', 'clinic_reception_multi_payments', 'clinic_reception_payer_options', 'clinic_reception_payer_last_cards',
      'clinic_reception_execute_all_info', 'clinic_reception_finish_check', 'clinic_reception_booking_readiness', 'clinic_booking_snapshot'] loop
    n := ro_inner.wrap(f, 'patients'); if n = 0 then missing := missing || f; end if;
  end loop;
  -- treasury / accounts (sup_money) — payroll always stripped, patients masked when sup_patients is off
  foreach f in array array['clinic_finance_snapshot', 'clinic_finance_overview', 'clinic_finance_my_collections', 'clinic_finance_day_movements',
      'clinic_finance_shift_movements', 'clinic_finance_account_statement', 'clinic_finance_account_breakdown', 'clinic_finance_entry_people',
      'clinic_finance_entry_origin', 'clinic_finance_cash_vouchers', 'clinic_finance_approval_cases', 'clinic_finance_reports', 'clinic_rcm_day_summary'] loop
    n := ro_inner.wrap(f, 'finance'); if n = 0 then missing := missing || f; end if;
  end loop;
  -- payroll / staff debts: refused for him
  foreach f in array array['clinic_finance_hr_staff', 'clinic_finance_payroll_debt', 'clinic_finance_employee_debt'] loop
    n := ro_inner.wrap(f, 'deny'); if n = 0 then missing := missing || f; end if;
  end loop;
  if cardinality(missing) > 0 then raise notice 'not wrapped (absent or not jsonb): %', array_to_string(missing, ', '); end if;
end $$;

-- ===================================================================== 6. new tables + the wall (step b, after the commit)
-- new tables: an event trigger when this role may create one (superuser); otherwise CI + ro_wall_attach() keep the coverage (the live test reports which)
create function public.ro_wall_on_create() returns event_trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from pg_event_trigger_ddl_commands() d where d.object_type in ('table') and public.ro_wall_schema(d.schema_name)) then
    perform public.ro_wall_attach();
  end if;
end $$;
revoke all on function public.ro_wall_on_create() from public, anon, authenticated;
do $$ begin
  -- grant-decision: as  (the tag «CREATE TABLE AS» below is not a table)
  create event trigger ro_wall_on_create on ddl_command_end when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') execute function public.ro_wall_on_create();
exception when insufficient_privilege then raise notice 'event trigger not created (needs superuser) — new tables are covered by CI + public.ro_wall_attach()';
end $$;

-- ===================================================================== 7. the only changes to existing tables (end of step a: held for milliseconds)
-- every table lock this part needs, in ONE statement, NOWAIT, retried for up to ~5 s: after this nothing below waits for a table lock while holding
-- another one, so step (a) cannot be part of a deadlock (a busy moment only makes it retry, then fail cleanly → re-run). Everything above takes no
-- lock on an existing table, so these three are held only for the few statements below (the time is kept in ro_inner.apply_log).
do $$ declare i integer := 0; begin
  loop
    begin
      lock table public.admins, public.admin_extra_roles, storage.objects in access exclusive mode nowait;
      perform set_config('ssmpd.apply_lock_at', clock_timestamp()::text, true);
      exit;
    exception when lock_not_available or deadlock_detected then
      i := i + 1;
      if i >= 100 then raise exception 'الجداول مشغولة دلوقتي (admins / admin_extra_roles / storage.objects) — أعد التشغيل في وقت أهدى' using errcode = '55P03'; end if;
      perform pg_sleep(0.05);
    end;
  end loop;
end $$;


-- ----- 7a. role key (both role checks get system_supervisor)
do $$
declare t text; c text; d text; vals text[];
begin
  foreach t in array array['public.admins:admins_role_check', 'public.admin_extra_roles:admin_extra_roles_role_check'] loop
    c := split_part(t, ':', 2);
    select pg_get_constraintdef(oid) into d from pg_constraint where conname = c and conrelid = split_part(t, ':', 1)::regclass;
    if d is null then raise exception 'constraint % not found', c; end if;
    if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
    else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
    if not 'page_manager' = any(vals) then raise exception 'unexpected % definition', c; end if;
    vals := array(select distinct x from unnest(vals || array['system_supervisor']) x order by 1);
    execute format('alter table %s drop constraint %I', split_part(t, ':', 1), c);
    execute format('alter table %s add constraint %I check (role = any (%L::text[]))', split_part(t, ':', 1), c, vals);
  end loop;
end $$;

-- ----- 7b. owner switches
alter table public.admins add column sup_money boolean not null default false, add column sup_patients boolean not null default false;
comment on column public.admins.sup_money is '«مشرف النظام»: يرى الأرقام المالية (المالك فقط يغيّرها)';
comment on column public.admins.sup_patients is '«مشرف النظام»: يرى بيانات المرضى كاملة (المالك فقط يغيّرها)';

-- base-role only + owner-only switches (function above)
create trigger ro_supervisor_role_guard before insert or update on public.admin_extra_roles for each row execute function public.ro_supervisor_role_guard();
create trigger ro_supervisor_role_guard before insert or update on public.admins for each row execute function public.ro_supervisor_role_guard();

-- storage (screenshots / receipts / proofs): a supervisor writes only his own edit-request screenshots
drop policy if exists ro_wall_storage_insert on storage.objects;
drop policy if exists ro_wall_storage_update on storage.objects;
drop policy if exists ro_wall_storage_delete on storage.objects;
create policy ro_wall_storage_insert on storage.objects as restrictive for insert to authenticated
  with check (not public.ro_is_sup_user() or (bucket_id = 'modification-requests' and public.modification_request_file_allowed(name, true)));
create policy ro_wall_storage_update on storage.objects as restrictive for update to authenticated using (not public.ro_is_sup_user());
create policy ro_wall_storage_delete on storage.objects as restrictive for delete to authenticated using (not public.ro_is_sup_user());

insert into ro_inner.apply_log(step, held_ms) values ('step a: admins / admin_extra_roles / storage.objects locked',
  round((extract(epoch from clock_timestamp() - current_setting('ssmpd.apply_lock_at')::timestamptz) * 1000)::numeric, 1));

notify pgrst, 'reload schema';
-- >>> END migration body <<<
set local lock_timeout = '100ms';   -- from here on no wait longer than 100 ms
-- G: the role is refused while tables are unwalled; then the fixture becomes a supervisor (guard off for this one update only); base-role-only + owner-only switches
do $t$
declare sup_admin uuid := (select v::uuid from kv where k = 'sup_admin'); rec_admin uuid := (select v::uuid from kv where k = 'rec_admin');
        rec_uid uuid := (select v::uuid from kv where k = 'rec_uid'); own_uid uuid := (select v::uuid from kv where k = 'own_uid'); err text;
begin
  -- as the OWNER (super_admin), the way the users screen does it: passes the live guard_admin_changes(), then hits ours
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_uid::text, true);
  begin update public.admins set role = 'system_supervisor' where id = sup_admin; err := 'ACCEPTED'; exception when others then err := sqlerrm; end;
  insert into dry values ('S0 the role is refused while app tables have no wall', 'refused', left(err, 150), err like 'لا يمكن تعيين «مشرف النظام» قبل اكتمال%');
  alter table public.admins disable trigger ro_supervisor_role_guard;
  update public.admins set role = 'system_supervisor', sup_money = true, sup_patients = false where id = sup_admin;
  alter table public.admins enable trigger ro_supervisor_role_guard;
  begin insert into public.admin_extra_roles(admin_id, role) values (sup_admin, 'reception'); err := 'ACCEPTED'; exception when others then err := sqlerrm; end;
  insert into dry values ('G1 a supervisor cannot get an extra role', 'refused', left(err, 150), err like '%لا يُجمع%');
  begin insert into public.admin_extra_roles(admin_id, role) values (rec_admin, 'system_supervisor'); err := 'ACCEPTED'; exception when others then err := sqlerrm; end;
  insert into dry values ('G2 the key is never an extra role', 'refused', left(err, 150), err like '%دور أساسي فقط%');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin update public.admins set sup_patients = true where id = sup_admin; err := 'ACCEPTED'; exception when others then err := sqlerrm; end;
  insert into dry values ('G3 only the owner changes the switches', 'refused', left(err, 150), err like '%المالك فقط%');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
-- X3: the two refusals that need section 7 (storage policies, role guard) — as the supervisor
do $t$
declare sup_uid uuid := (select v::uuid from kv where k = 'sup_uid'); err text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sup_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sup_uid::text, true);
  perform set_config('ssmpd.ro', '', true);
  begin
    execute 'set local role authenticated';
    insert into storage.objects(bucket_id, name) values ('payment-proofs', 'dry-run.png');
    execute 'reset role'; err := 'ACCEPTED';
  exception when others then execute 'reset role'; err := sqlstate || ' ' || sqlerrm; end;
  insert into dry values ('X3 storage.objects (other bucket): he cannot upload', 'refused', left(err, 150), err like '42501 %' or err like '%row-level security%');
  begin
    execute 'set local role authenticated';
    insert into public.admin_extra_roles(admin_id, role) values (public.my_admin_id(), 'super_admin');
    execute 'reset role'; err := 'ACCEPTED';
  exception when others then execute 'reset role'; err := sqlstate || ' ' || sqlerrm; end;
  insert into dry values ('X3 admin_extra_roles: he cannot give himself a role', 'refused', left(err, 150), err like '42501 %' or err like '%row-level security%' or err like '%permission denied%');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
insert into dry values ('Z admins / admin_extra_roles / storage.objects held so far (ms, from section 7 to here)', 'INFO',
  round((extract(epoch from clock_timestamp() - current_setting('ssmpd.apply_lock_at')::timestamptz) * 1000)::numeric, 1)::text, null);
insert into dry values ('Z this transaction lasted (s)', 'INFO', round(extract(epoch from clock_timestamp() - now())::numeric, 1)::text, null);
select case when ok then 'PASS' when ok is null then 'INFO' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected
  from dry order by case when ok = false then 0 when ok is null then 2 else 1 end, step;
rollback;
