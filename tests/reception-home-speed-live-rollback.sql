-- Live dry-run for 20261212970000_reception_home_speed.sql (reception screen data + home page bell speed; owner 2026-12-11 «أيوه ابدأ»).
-- Run as postgres. Nothing is kept: the whole run ends in ROLLBACK, and every read runs inside its own sub-block that is rolled back as
-- soon as the read returns, so the locks that a read takes (the reception workspace row, the catalog tables while the change is in
-- place) are let go right after that read, not at the end of the run. The longest any lock is held is one sub-block: the change + one
-- screen read (about 2 s, about the same as one ordinary opening of the reception screen today). Every read starts from the same data,
-- because the earlier reads' writes are rolled back. The migration body is copied verbatim between the markers
-- (tests/reception-home-speed-sql.cjs checks it). Output: ONE table (step, ok, ms, detail) — ms / md5 / counts / field names only, no
-- patient data. Real accounts: the owner (bd5a528f…) and the first plain reception member of the live Sono workspace, each as their own JWT.
-- Expected: every ok = true (last row «all checks»): the bell and both screens hold the same result before / after (exact, or the same
-- entries in another order), and each "before (again)" control row shows how much two reads of the unchanged code already differ.
begin;
set local statement_timeout = '120s';
set local lock_timeout = '3s';
create temp table hs_res(n serial, step text, ok boolean, ms numeric, detail text) on commit drop;
create temp table hs_v(label text primary key, v jsonb) on commit drop;
create temp table hs_body(sql text) on commit drop;
grant all on hs_res, hs_v to public; grant usage on sequence hs_res_n_seq to public;
insert into hs_body values ($hsbody$
-- >>> body >>>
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
-- <<< body <<<
$hsbody$);
-- One read inside a sub-block that is always rolled back. p_change: apply the migration body first. p_warm: run the read-time catalog
-- sync once before the timed read (so the timed read is the ordinary next opening, which skips the sync). p_check: a query run before
-- the roll back whose one text value is reported.
create function pg_temp.hs_call(p_who text, p_call text, p_label text, p_change boolean default false, p_warm boolean default false,
                                p_check text default null) returns void language plpgsql as $f$
declare u uuid; ws uuid; v jsonb; t0 timestamptz; ms numeric; chk text; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  if p_who = 'owner' then select a.user_id into u from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  else select a.user_id into u from public.admins a
     where a.active and a.role = 'reception' and a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id
                        and e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
       and exists (select 1 from clinic_reception.members m where m.admin_id = a.id and m.workspace_id = ws)
     order by a.created_at limit 1;
  end if;
  if u is null then raise exception 'no % account to test with', p_who; end if;
  begin
    if p_change then execute (select sql from hs_body); end if;
    if p_warm then perform clinic_reception.sync_catalog_for_read(ws); end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u::text, true);
    t0 := clock_timestamp();
    perform set_config('role', 'authenticated', true);
    if p_call = 'snapshot' then v := public.clinic_reception_snapshot(ws, d, d);
    elsif p_call = 'tasks_ref' then
      -- the bell's tasks rule written out directly (as the bell's own owner, no row security): every notification the reader may see,
      -- newest first, ties newest id first; "above" = newer than the 40th, "tied" = at the 40th's time
      perform set_config('role', 'postgres', true);
      with e as (select n.id, n.created_at from public.task_notifications n join public.tasks t on t.id = n.task_id join public.task_projects p on p.id = t.project_id
                  where p.archived_at is null and n.recipient_id = public.my_admin_id() and t.status <> 'cancelled' and public.task_can_access(n.task_id)),
           top as (select * from e order by created_at desc, id desc limit 40), b as (select min(created_at) m from top)
      select jsonb_build_object('top', (select coalesce(jsonb_agg('task:' || id::text), '[]') from top),
                                'above', (select coalesce(jsonb_agg('task:' || e.id::text), '[]') from e, b where e.created_at > b.m),
                                'tied', (select coalesce(jsonb_agg('task:' || e.id::text), '[]') from e, b where e.created_at = b.m),
                                'eligible', (select count(*) from e)) into v;
    else v := public.personal_home_inbox(); end if;
    ms := round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
    perform set_config('role', 'postgres', true);
    if p_check is not null then execute p_check into chk; end if;
    raise exception 'hs_undo';
  exception when others then
    if sqlerrm <> 'hs_undo' then raise; end if;
  end;
  insert into hs_res(step, ms, detail) values (p_label, ms, 'md5 ' || md5(v::text) || ', bytes ' || pg_column_size(v));
  insert into hs_v values (p_label, v);
  if chk is not null then insert into hs_res(step, ok, detail) values ('checks while the change was in place', chk not like '%FAIL%', chk); end if;
end $f$;
create function pg_temp.hs_canon(j jsonb) returns jsonb language plpgsql immutable as $f$
declare r jsonb;
begin
  if jsonb_typeof(j) = 'object' then
    select coalesce(jsonb_object_agg(k, pg_temp.hs_canon(v)), '{}') into r from jsonb_each(j) e(k, v); return r;
  elsif jsonb_typeof(j) = 'array' then
    select coalesce(jsonb_agg(c order by c::text), '[]') into r from (select pg_temp.hs_canon(e) c from jsonb_array_elements(j) e) s; return r;
  end if;
  return j;
end $f$;
create function pg_temp.hs_diff(a jsonb, b jsonb) returns text language plpgsql as $f$
declare k text; parts text[] := '{}'; oa int; ob int; fields text; idk text; edge text;
begin
  if a = b then return 'identical'; end if;
  for k in select x from jsonb_object_keys(a) x where a->x is distinct from b->x order by x loop
    if pg_temp.hs_canon(a->k) = pg_temp.hs_canon(b->k) then parts := parts || (k || ': same entries, order only'); continue; end if;
    if jsonb_typeof(a->k) <> 'array' or jsonb_typeof(b->k) <> 'array' then parts := parts || (k || ': value differs'); continue; end if;
    select count(*) into oa from (select pg_temp.hs_canon(e)::text from jsonb_array_elements(a->k) e except all select pg_temp.hs_canon(e)::text from jsonb_array_elements(b->k) e) z;
    select count(*) into ob from (select pg_temp.hs_canon(e)::text from jsonb_array_elements(b->k) e except all select pg_temp.hs_canon(e)::text from jsonb_array_elements(a->k) e) z;
    idk := case when (a->k->0) ? 'key' then 'key' when (a->k->0) ? 'id' then 'id' end;
    fields := null; edge := '';
    if idk is not null then
      select string_agg(distinct f, ',' order by f) into fields
        from jsonb_array_elements(a->k) ea join jsonb_array_elements(b->k) eb on ea->>idk = eb->>idk
        cross join lateral (select x from jsonb_object_keys(ea || eb) x) f(f)
       where ea <> eb and ea->f is distinct from eb->f;
      if (a->k->0) ? 'at' then
        select ', entries only on one side at the oldest time shown: ' || count(*) filter (where e->>'at' = least((select min(x->>'at') from jsonb_array_elements(a->k) x), (select min(x->>'at') from jsonb_array_elements(b->k) x)))
               || ' of ' || count(*) into edge
          from (select e from jsonb_array_elements(a->k) e where not exists (select 1 from jsonb_array_elements(b->k) e2 where e2->>idk = e->>idk)
                union all select e from jsonb_array_elements(b->k) e where not exists (select 1 from jsonb_array_elements(a->k) e2 where e2->>idk = e->>idk)) z;
      end if;
    end if;
    parts := parts || (k || ': ' || jsonb_array_length(a->k) || ' vs ' || jsonb_array_length(b->k) || ' entries, ' || oa || ' only before, ' || ob || ' only after'
                       || coalesce(', changed fields: ' || fields, '') || edge);
  end loop;
  return array_to_string(parts, '; ');
end $f$;
-- Bell: the old list left the choice among notifications tied at the 40th task's time to the database plan; the new one takes the newest
-- id first. ok when every entry that is on one side only is one of those tied ones, the entries on both sides are identical, and the new
-- list's tasks are exactly the written-out rule's.
create function pg_temp.hs_bell(a jsonb, b jsonb, r jsonb) returns table(ok boolean, detail text) language plpgsql as $f$
declare only_a text[]; only_b text[]; tied text[]; top text[]; same_both boolean; new_tasks text[]; untied int;
begin
  select array_agg(x) into tied from jsonb_array_elements_text(r->'tied') x;
  select array_agg(x) into top from jsonb_array_elements_text(r->'top') x;
  select array_agg(e->>'key') into only_a from jsonb_array_elements(a->'notices') e where not exists (select 1 from jsonb_array_elements(b->'notices') f where f->>'key' = e->>'key');
  select array_agg(e->>'key') into only_b from jsonb_array_elements(b->'notices') e where not exists (select 1 from jsonb_array_elements(a->'notices') f where f->>'key' = e->>'key');
  select bool_and(pg_temp.hs_canon(e) = pg_temp.hs_canon(f)) into same_both from jsonb_array_elements(a->'notices') e join jsonb_array_elements(b->'notices') f on f->>'key' = e->>'key';
  select array_agg(e->>'key') into new_tasks from jsonb_array_elements(b->'notices') e where e->>'type' = 'task';
  select count(*) into untied from unnest(coalesce(only_a, '{}') || coalesce(only_b, '{}')) k where not (k = any(coalesce(tied, '{}')));
  ok := coalesce(same_both, true) and untied = 0 and coalesce(new_tasks <@ top, true)
        and a->'limited' = b->'limited' and jsonb_array_length(a->'notices') = jsonb_array_length(b->'notices');
  detail := format('%s eligible task notifications, %s tied at the 40th time; on one side only: %s before, %s after, %s of them not tied; '
                   || 'entries on both sides identical: %s; new tasks = the rule: %s; unread %s / %s',
                   r->>'eligible', coalesce(array_length(tied, 1), 0), coalesce(array_length(only_a, 1), 0), coalesce(array_length(only_b, 1), 0), untied,
                   coalesce(same_both, true), coalesce(new_tasks <@ top, true), a->>'unread', b->>'unread');
  return next;
end $f$;
-- before: each read twice (the second is the control)
select pg_temp.hs_call('owner', 'inbox', 'before: owner bell');
select pg_temp.hs_call('owner', 'inbox', 'before: owner bell (again)');
select pg_temp.hs_call('owner', 'tasks_ref', 'bell tasks rule (no lock, read only)');
select pg_temp.hs_call('reception', 'snapshot', 'before: reception snapshot');
select pg_temp.hs_call('reception', 'snapshot', 'before: reception snapshot (again)');
select pg_temp.hs_call('owner', 'snapshot', 'before: owner snapshot');
select pg_temp.hs_call('owner', 'snapshot', 'before: owner snapshot (again)');
-- after: the change applied inside each sub-block, then rolled back with it
select pg_temp.hs_call('owner', 'inbox', 'after: owner bell', true);
select pg_temp.hs_call('reception', 'snapshot', 'after: reception snapshot (first read, syncs)', true);
select pg_temp.hs_call('reception', 'snapshot', 'after: reception snapshot (next read, skips the sync)', true, true,
  $c$select concat_ws(', ',
     case when (select count(*) from clinic_reception.catalog_read_syncs) = 1 then 'sync recorded for the live workspace' else 'FAIL sync not recorded' end,
     case when (select count(*) from pg_trigger where tgname in ('catalog_input_changed', 'catalog_input_truncated')) >= 30
          then (select count(*) from pg_trigger where tgname in ('catalog_input_changed', 'catalog_input_truncated'))::text || ' change counters' else 'FAIL change counters missing' end,
     case when (select string_agg(name, ',' order by name) from clinic_reception.speed_saved_defs) = 'catalog_read,home_inbox' then 'previous bodies saved' else 'FAIL previous bodies not saved' end)$c$);
select pg_temp.hs_call('owner', 'snapshot', 'after: owner snapshot (next read)', true, true);
-- same result: exact (byte-identical), else the same entries in another order. Each "before (again)" row shows how much two reads of
-- the unchanged code already differ, so a difference that also shows there is not from this change.
insert into hs_res(step, ok, detail)
select 'same result: ' || x.b, pg_temp.hs_canon(va.v) = pg_temp.hs_canon(vb.v),
       case when va.v = vb.v then 'byte-identical' else pg_temp.hs_diff(va.v, vb.v) end
  from (values (1, 'before: owner bell', 'before: owner bell (again)'), (2, 'before: reception snapshot', 'before: reception snapshot (again)'),
               (3, 'before: owner snapshot', 'before: owner snapshot (again)'),
               (5, 'before: reception snapshot (again)', 'after: reception snapshot (first read, syncs)'),
               (6, 'before: reception snapshot (again)', 'after: reception snapshot (next read, skips the sync)'), (7, 'before: owner snapshot (again)', 'after: owner snapshot (next read)')) x(o, a, b)
  join hs_v va on va.label = x.a join hs_v vb on vb.label = x.b order by x.o;
insert into hs_res(step, ok, detail)
select 'same result: after: owner bell (ties at the 40th task aside)', z.ok, z.detail
  from pg_temp.hs_bell((select v from hs_v where label = 'before: owner bell (again)'), (select v from hs_v where label = 'after: owner bell'),
                       (select v from hs_v where label = 'bell tasks rule (no lock, read only)')) z;
-- the owner's task notifications that share their time with another one (the bell keeps the newest 40, so a tie at the 40th can go either way)
insert into hs_res(step, detail)
select 'owner task notifications sharing a time (newest 60)', (count(*) - count(distinct created_at))::text || ' of ' || count(*)
  from (select n.created_at from public.task_notifications n join public.admins a on a.id = n.recipient_id
         where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' order by n.created_at desc limit 60) z;
insert into hs_res(step, ok, detail) select 'all checks', bool_and(ok), count(*) filter (where ok is false)::text || ' failed' from hs_res where ok is not null;
select step, ok, ms, detail from hs_res order by n;
rollback;
