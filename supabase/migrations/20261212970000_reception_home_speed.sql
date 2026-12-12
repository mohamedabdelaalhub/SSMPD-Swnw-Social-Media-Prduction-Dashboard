-- Speed: reception screen data + home page bell (owner 2026-12-11 «أيوه ابدأ» to speeding them up; 2026-12-12 «سرعة السيرفر اقرا القياسات»).
-- Live read-only profiles 2026-12-12 (both rolled back): public.clinic_reception_snapshot ≈ 2.3 s for reception; the catalog sync it runs on
-- EVERY read (clinic_reception.sync_catalog) ≈ 0.4 s and changed nothing (services +0, packages +0, contracts +0). The owner's
-- public.personal_home_inbox ≈ 3 s: its tasks part checks public.task_can_access for all 1181 of the owner's task notifications before
-- keeping the newest 40 (≈ 3 s), and the staff-KPI part calls public.staff_in_scope per alert, which re-reads the branch list each time (≈ 0.4 s).
-- Same results, same permissions — three changes:
--   1. Reception read: the services/packages/contracts catalog sync is skipped when nothing it reads has changed since the last sync of the same
--      workspace on the same clinic day (and at most 5 minutes ago). Anything that changes what it reads (price setup, price lists, supplies,
--      stock items being added / switched on or off, contracts, the synced catalog itself, the workspace's mode) bumps a counter, and the next read
--      syncs as before. The part that mirrors patients, shifts, registers and stock items (clinic_reception.sync_native_links) still runs on every
--      read. Booking commands are untouched (they keep syncing every time).
--   2. Bell, tasks part: the same newest-first list, but the access check runs on the newest notifications only until 40 are kept.
--      Notifications that share the same time (one action often notifies several at once) are now taken newest id first; before, which of
--      those tied at the 40th place made the list was left to the database plan (live dry-run 2026-12-12: 33 of the owner's newest 60 share
--      a time with another). Everything else is the same.
--   3. Bell, staff-KPI part: the reader's branch list is read once per call (public.staff_in_scope_ids), same rule as public.staff_in_scope.
-- Exact anchored patches (each anchor found once, in one function; previous bodies saved).
-- Rollback: supabase/rollbacks/20261212970000_reception_home_speed.rollback.sql — live dry-run: tests/reception-home-speed-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.speed_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.sync_catalog(uuid)') is null or to_regprocedure('clinic_reception.sync_native_links(uuid)') is null
     or to_regprocedure('clinic_reception.snapshot_before_management_pilot(uuid,date,date)') is null or to_regprocedure('clinic_reception.today()') is null
     or to_regprocedure('public.staff_in_scope(uuid)') is null or to_regprocedure('public.branch_read_ids()') is null
    then raise exception 'الكتالوج أو الجرس ناقص — راجع الترتيب'; end if;
end $$;

create table clinic_reception.speed_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.speed_saved_defs enable row level security;
revoke all on clinic_reception.speed_saved_defs from public, anon, authenticated;

-- 1. catalog: counter of changes to what the sync reads, and the last read-time sync of each workspace
create sequence clinic_reception.catalog_input_epoch;
select setval('clinic_reception.catalog_input_epoch', 1, true);
revoke all on sequence clinic_reception.catalog_input_epoch from public, anon, authenticated;
create table clinic_reception.catalog_read_syncs (workspace_id uuid primary key references clinic_reception.workspaces(id) on delete cascade,
  day date not null, epoch bigint not null, synced_at timestamptz not null);
alter table clinic_reception.catalog_read_syncs enable row level security;
revoke all on clinic_reception.catalog_read_syncs from public, anon, authenticated;

create function clinic_reception.catalog_input_changed() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform nextval('clinic_reception.catalog_input_epoch'); return null; end $$;
revoke all on function clinic_reception.catalog_input_changed() from public, anon, authenticated;

do $$
declare r record; t text;
begin
  for r in
    select format('%I.%I', n.nspname, c.relname) tbl, null::text cols from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'clinic_prices' and c.relkind in ('r', 'p') and not c.relispartition
    union all select x.tbl, x.cols from (values
      ('public.pricing_services', null), ('public.pricing_supplies', null), ('public.pricing_packages', null),
      ('public.contracting_entity_contracts', null), ('public.contracting_entities', null),
      ('public.inventory_items', 'id, active'),
      ('clinic_reception.items', 'id, workspace_id, inventory_item_id'),
      ('clinic_reception.services', null), ('clinic_reception.package_templates', null), ('clinic_reception.template_lines', null),
      ('clinic_reception.entity_contracts', null), ('clinic_reception.entities', null),
      ('clinic_reception.workspaces', 'mode')) x(tbl, cols)
  loop
    t := r.tbl;
    -- counted at commit (deferred), so a read never records a change that it could not see yet
    execute format('create constraint trigger catalog_input_changed after insert or delete or update%s on %s deferrable initially deferred for each row execute function clinic_reception.catalog_input_changed()',
                   case when r.cols is null then '' else ' of ' || r.cols end, t);
    execute format('create trigger catalog_input_truncated after truncate on %s for each statement execute function clinic_reception.catalog_input_changed()', t);
  end loop;
end $$;

create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare cur bigint; d date := clinic_reception.today(); m clinic_reception.catalog_read_syncs%rowtype;
begin
  select last_value into cur from clinic_reception.catalog_input_epoch;
  select * into m from clinic_reception.catalog_read_syncs where workspace_id = p_workspace;
  if found and m.day = d and m.epoch = cur and m.synced_at > clock_timestamp() - interval '5 minutes' then
    perform clinic_reception.sync_native_links(p_workspace);
    return;
  end if;
  perform clinic_reception.sync_catalog(p_workspace);
  insert into clinic_reception.catalog_read_syncs(workspace_id, day, epoch, synced_at) values (p_workspace, d, cur, clock_timestamp())
    on conflict (workspace_id) do update set day = excluded.day, epoch = excluded.epoch, synced_at = excluded.synced_at;
end $$;
revoke all on function clinic_reception.sync_catalog_for_read(uuid) from public, anon, authenticated;

do $$
declare a constant text := 'perform clinic_reception.sync_catalog(p_workspace);return clinic_reception.clinic_reception_snapshot_before_catalog(';
  b constant text := 'perform clinic_reception.sync_catalog_for_read(p_workspace);return clinic_reception.clinic_reception_snapshot_before_catalog(';
  f regprocedure := 'clinic_reception.snapshot_before_management_pilot(uuid,date,date)'::regprocedure; d text := pg_get_functiondef(f); n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل (مزامنة الكتالوج مع كل فتح) اتغيرت — لقيتها % مرة', n; end if;
  insert into clinic_reception.speed_saved_defs(name, oid, def) values ('catalog_read', f, d);
  execute replace(d, a, b);
end $$;

-- 3. bell staff-KPI part: same rule as public.staff_in_scope, with the reader's branch list passed in once
create function public.staff_in_scope_ids(p_admin uuid, p_ids uuid[]) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_ids is null or exists (select 1 from unnest(coalesce(nullif((select array_agg(ab.branch_id) from public.admin_branches ab where ab.admin_id = p_admin), '{}'),
                                                                array[public.default_branch_id()])) x where x = any(p_ids)) $$;
revoke all on function public.staff_in_scope_ids(uuid, uuid[]) from public, anon, authenticated;

-- 2 + 3. bell: tasks part and staff-KPI part of the base inbox
do $$
declare a1 constant text := E'   from public.task_notifications n join public.tasks t on t.id=n.task_id join public.task_projects p on p.id=t.project_id\n   where p.archived_at is null and n.recipient_id=me and t.status<>''cancelled'' and public.task_can_access(n.task_id)\n   order by n.created_at desc limit 40) x;';
  b1 constant text := E'   from (select n0.id,n0.task_id,n0.created_at,n0.kind,n0.message,n0.read_at,t0.title from public.task_notifications n0 join public.tasks t0 on t0.id=n0.task_id join public.task_projects p0 on p0.id=t0.project_id\n   where p0.archived_at is null and n0.recipient_id=me and t0.status<>''cancelled'' order by n0.created_at desc, n0.id desc offset 0) n cross join lateral (select n.title) t\n   where public.task_can_access(n.task_id)\n   limit 40) x;';
  a2 constant text := 'and public.staff_in_scope(a.admin_id) order by';
  b2 constant text := 'and public.staff_in_scope_ids(a.admin_id, (select public.branch_read_ids())) order by';
  f regprocedure; d text; n int;
begin
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname not in ('pg_catalog', 'information_schema') and p.prosrc like '%' || a1 || '%';
  if n <> 1 then raise exception 'نقطة التعديل (مهام الجرس) اتغيرت — لقيتها في % دالة', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 or (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1
    then raise exception 'نقطة التعديل في % اتغيرت — راجع', f; end if;
  insert into clinic_reception.speed_saved_defs(name, oid, def) values ('home_inbox', f, d);
  execute replace(replace(d, a1, b1), a2, b2);
end $$;
commit;
