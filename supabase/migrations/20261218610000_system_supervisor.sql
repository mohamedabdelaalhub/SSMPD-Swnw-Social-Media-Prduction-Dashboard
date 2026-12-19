-- 20261218610000 «مشرف النظام (اطّلاع فقط)» — base role key system_supervisor (owner 2026-12-18 via main chat 10: permission «موافق», 4 switches answered,
-- phone mockup approved «تمام»). Design: docs/system-supervisor/2026-12-18-inventory.md + 2026-12-18-ro-wall-design.md.
--   1. admins.role / admin_extra_roles.role accept 'system_supervisor' (both checks rebuilt from their LIVE lists + the key);
--      the key is BASE-ROLE ONLY: never an extra role, and a supervisor gets no extra role (so every other has_role() stays false for him).
--   2. owner switches on admins (default = most restrictive, only the super admin may change them): sup_money («يرى الأرقام المالية»),
--      sup_patients («يرى بيانات المرضى»). HR / payroll = never. Edit requests = read only (no reply).
--   3. THE WRITE WALL: public.ro_wall() — a BEFORE INSERT/UPDATE/DELETE row trigger "_ro_wall" on EVERY table of the app schemas (all schemas except the
--      platform ones). It fires inside SECURITY DEFINER RPCs too, so every write path (≈150 finance RPCs, ≈80 reception wrappers, 68 direct browser tables)
--      is covered without editing them. Line 1: no JWT user (cron / service_role / workers) → return; then a per-transaction cache (ssmpd.ro = '<uid>:0|1'),
--      so a normal user pays one GUC read per row. For a supervisor it raises 42501 «حسابك للاطّلاع فقط» unless: the row belongs to a TRAINING workspace
--      (practice), his own edit-request submit, or his own session logs (login_sessions / usage_activity_log / notification_reads / comment_reads).
--      New tables get the wall from an event trigger (when the migration role may create one) and CI (tests/system-supervisor-sql.cjs) checks every
--      later migration that creates a table; storage.objects gets a RESTRICTIVE policy (his own edit-request screenshot folder only).
--   4. READ (additive, by wrapping — old bodies untouched): clinic_reception.access passes him on the LIVE workspace for the screen actions (view / book /
--      execute / collect / manage / warehouse; reports / review / finance_review only with sup_money) — the wall stops the writes;
--      clinic_reception.is_pilot_participant (workspace list); clinic_finance.allowed (all actions only with sup_money); public.money_scope ('all' with
--      sup_money, else 'none'); modreq «كل الطلبات» + screenshots read (never set_status / requeue); clinic_reception.sync_catalog / sync_catalog_for_read are skipped for him on live.
--   5. SHAPING: the patient-facing read RPCs listed below are wrapped: for a supervisor WITHOUT sup_patients every patient identity field is replaced by
--      «••••» (names, phones, wa_id, national id, birth date, address, clinical text); payroll / employment rows are always stripped from finance
--      snapshots; payroll / staff-debt RPCs refuse him. Normal users get the inner result unchanged.
--   6. APPLY IN TWO STEPS (main chat 10, 2026-12-18: never lock all tables at once): (a) ONE short transaction (lock_timeout 2s) with everything above
--      except the wall triggers — it locks only admins / admin_extra_roles / storage.objects for a moment; (b) `call public.ro_wall_attach_all();` OUTSIDE any
--      transaction block (run this file with psql -f, NOT --single-transaction): it attaches the wall table by table, COMMIT after each one
--      (lock_timeout 2s each; a busy table is skipped and retried, up to 30 rounds). Until every app table is walled, assigning the role is REFUSED
--      (ro_supervisor_role_guard → public.ro_wall_missing()), so a half-applied wall can never be used. Read-only check after the apply:
--      tests/system-supervisor-post-apply-check.sql; pick the moment with tests/system-supervisor-preflight.sql.
-- Nothing removed. Rollback: supabase/rollbacks/20261218610000_system_supervisor.rollback.sql
-- PGlite: tests/system-supervisor-sql.cjs   Live dry-run (rolled back): tests/system-supervisor-live-rollback.sql
begin;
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
commit;

-- step (b): OUTSIDE a transaction block — one table per transaction (see 6. in the header)
call public.ro_wall_attach_all();

