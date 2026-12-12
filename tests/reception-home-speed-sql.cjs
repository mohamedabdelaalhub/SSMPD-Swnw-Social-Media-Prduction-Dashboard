// ci:fast
// 20261212970000 reception screen data + home page bell speed (PGlite), owner 2026-12-11 «أيوه ابدأ» (live profiles 2026-12-12: the
// reception read syncs the catalog every time, ≈ 0.4 s, changing nothing; the owner's bell checks access on all 1181 task notifications).
//   - bell: byte-identical result; the access check runs only on the newest notifications until 40 are kept; the reader's branch list is
//     read once per call (not once per staff-KPI alert);
//   - reception read: the catalog sync is skipped while nothing it reads changed (same clinic day, at most 5 minutes); the patients / shifts
//     mirror still runs every read; a change to price setup, price lists, an item switched on/off, the synced catalog or the workspace mode,
//     a new day or 5 minutes → it syncs again; an item's name change or the mirror's own updates → no extra sync;
//   - refused when an anchor is not found exactly once; second run refused; exact rollback (bodies byte-identical, counters gone);
//     the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261212970000_reception_home_speed.sql'), RB = R('supabase/rollbacks/20261212970000_reception_home_speed.rollback.sql');
const KPI = R('supabase/migrations/20261210480000_home_kpi_branch.sql'), LIVE = R('tests/reception-home-speed-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const BASE_SRC = R('supabase/migrations/20261112150000_task_cancelled_status.sql');
const b0 = BASE_SRC.indexOf('CREATE OR REPLACE FUNCTION clinic_finance.home_inbox_before_inventory_stages()');
const BASE = BASE_SRC.slice(b0, BASE_SRC.indexOf('end $function$;', b0) + 'end $function$;'.length);
// live body of the catalog layer (read 2026-12-12)
const CATALOG = `CREATE OR REPLACE FUNCTION clinic_reception.snapshot_before_management_pilot(p_workspace uuid, p_from date DEFAULT CURRENT_DATE, p_to date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$begin
 perform clinic_reception.access(p_workspace,'view');perform clinic_reception.sync_catalog(p_workspace);return clinic_reception.clinic_reception_snapshot_before_catalog(p_workspace,p_from,p_to);
end $function$;`;
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', OWNER = U(1), WS = U(50), IT = U(60), IT2 = U(61);
const SETUP = `do $$ begin create role anon; exception when duplicate_object then null; end $$;
  do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
  create schema clinic_finance; create schema clinic_reception; create schema clinic_prices;
  create sequence public.t_access; create sequence public.t_branch; create sequence public.t_sync; create sequence public.t_native;
  create table public.t_me(id uuid); insert into public.t_me values ('${OWNER}');
  create table public.t_day(d date); insert into public.t_day values ('2026-12-12');
  create table public.admins(id uuid primary key, role text, active boolean); insert into public.admins values ('${OWNER}', 'super_admin', true), ('${U(2)}', 'reception', true);
  create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.t_me $$;
  create function public.my_role() returns text language sql stable as $$ select role from public.admins where id = public.my_admin_id() $$;
  create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
  create function public.personal_home_tasks_allowed() returns boolean language sql stable as $$ select true $$;
  create function public.personal_home_content() returns table(id uuid, title text, stage text, bucket text, changed_at timestamptz) language sql stable as $$ select null::uuid, null::text, null::text, null::text, null::timestamptz where false $$;
  create function public.personal_home_supplies() returns jsonb language sql stable as $$ select '[]'::jsonb $$;
  create table public.personal_notice_reads(admin_id uuid, notice_key text);
  create table public.task_projects(id uuid primary key, archived_at timestamptz);
  create table public.tasks(id uuid primary key, project_id uuid, title text, status text);
  create table public.task_notifications(id uuid primary key, task_id uuid, recipient_id uuid, kind text, message text, read_at timestamptz, created_at timestamptz);
  create function public.task_can_access(p_task_id uuid) returns boolean language plpgsql stable security definer as $$ begin perform nextval('public.t_access');
    return exists (select 1 from public.tasks t where t.id = p_task_id and t.title not like 'سري%'); end $$;
  create table public.admin_branches(admin_id uuid, branch_id uuid, primary key (admin_id, branch_id));
  create function public.branch_read_ids() returns uuid[] language plpgsql stable security definer as $$ begin perform nextval('public.t_branch'); return null; end $$;
  create table public.staff_kpi_alerts(id uuid primary key default gen_random_uuid(), admin_id uuid not null, message text not null, created_at timestamptz not null, acknowledged_at timestamptz);
  insert into public.task_projects values ('${U(100)}', null), ('${U(101)}', now());
  insert into public.tasks select ('00000000-0000-4000-8000-' || lpad((1000 + g)::text, 12, '0'))::uuid, case when g % 17 = 0 then '${U(101)}' else '${U(100)}' end::uuid,
    case when g > 95 or g % 11 = 0 then 'سري ' else 'مهمة ' end || g, case when g % 13 = 0 then 'cancelled' else 'open' end from generate_series(1, 100) g;
  insert into public.task_notifications select gen_random_uuid(), ('00000000-0000-4000-8000-' || lpad((1000 + g)::text, 12, '0'))::uuid,
    case when g % 9 = 0 then '${U(2)}' else '${OWNER}' end::uuid, case when g % 2 = 0 then 'assigned' else 'update' end, 'رسالة ' || g,
    case when g % 3 = 0 then now() end, timestamptz '2026-12-01' + g * interval '1 hour' from generate_series(1, 100) g;
  insert into public.staff_kpi_alerts(admin_id, message, created_at) select '${U(2)}', 'تنبيه ' || g, now() - g * interval '1 hour' from generate_series(1, 25) g;
  insert into public.personal_notice_reads values ('${OWNER}', 'kpi:x');
  ${BASE}
  create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$ select clinic_finance.home_inbox_before_inventory_stages() $$;
  create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid); insert into clinic_reception.workspaces values ('${WS}', 'live', '${SONO}');
  create function clinic_reception.today() returns date language sql stable as $$ select d from public.t_day $$;
  create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language sql stable as $$ select public.my_admin_id() $$;
  create function clinic_reception.sync_native_links(p_workspace uuid) returns void language plpgsql security definer as $$ begin perform nextval('public.t_native');
    update clinic_reception.items set name = name where workspace_id = p_workspace; end $$;
  create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer as $$ begin perform nextval('public.t_sync');
    perform clinic_reception.sync_native_links(p_workspace);
    update clinic_reception.services set active = false where workspace_id = p_workspace and active and code is null; end $$;
  create function clinic_reception.clinic_reception_snapshot_before_catalog(p_workspace uuid, p_from date, p_to date) returns jsonb language plpgsql stable as $$
    begin return jsonb_build_object('workspace', p_workspace, 'services', (select count(*) from clinic_reception.services)); end $$;
  ${CATALOG}
  create function public.clinic_reception_snapshot(p_workspace uuid, p_from date, p_to date) returns jsonb language sql security definer as $$ select clinic_reception.snapshot_before_management_pilot(p_workspace, p_from, p_to) $$;
  create table clinic_prices.lists(id uuid primary key, name text); create table clinic_prices.items(id uuid primary key, list_id uuid, price numeric);
  create table public.pricing_services(id uuid primary key, active boolean, base_price numeric); create table public.pricing_supplies(id uuid primary key);
  create table public.pricing_packages(id uuid primary key); create table public.contracting_entity_contracts(id uuid primary key); create table public.contracting_entities(id uuid primary key);
  create table public.inventory_items(id uuid primary key, active boolean, name text); insert into public.inventory_items values ('${IT}', true, 'شاش'), ('${IT2}', true, 'قطن');
  insert into public.pricing_services values ('${U(70)}', true, 100);
  create table clinic_reception.items(id uuid primary key default gen_random_uuid(), workspace_id uuid, inventory_item_id uuid, name text);
  insert into clinic_reception.items(workspace_id, inventory_item_id, name) values ('${WS}', '${IT}', 'شاش');
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, active boolean);
  insert into clinic_reception.services(workspace_id, code, active) values ('${WS}', 'S1', true);
  create table clinic_reception.package_templates(id uuid primary key); create table clinic_reception.template_lines(id uuid primary key);
  create table clinic_reception.entity_contracts(id uuid primary key); create table clinic_reception.entities(id uuid primary key);`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP); await db.exec(KPI);
  const one = async sql => { const r = (await db.query(sql)).rows; if (!r.length) throw new Error("no row: " + sql); return Object.values(r[0])[0]; };
  const seq = async s => Number(await one(`select last_value - case when is_called then 0 else 1 end n from public.${s}`));
  const def = async f => one(`select pg_get_functiondef('${f}'::regprocedure) d`);
  const DEFS = { inbox: await def('clinic_finance.home_inbox_before_inventory_stages()'), catalog: await def('clinic_reception.snapshot_before_management_pilot(uuid,date,date)') };
  const inbox = async () => JSON.stringify(await one("select public.personal_home_inbox() - 'generated_at' v"));
  const read = async () => JSON.stringify(await one(`select public.clinic_reception_snapshot('${WS}', '2026-12-12', '2026-12-12') v`));
  // before
  const a0 = await seq('t_access'), r0 = await seq('t_branch');
  const INBOX0 = await inbox();
  const accessBefore = await seq('t_access') - a0, branchBefore = await seq('t_branch') - r0;
  const READ0 = await read();
  assert.equal(JSON.parse(INBOX0).notices.filter(n => n.type === 'task').length, 40, 'fixture: 40 tasks kept');
  assert.ok(accessBefore > 60 && branchBefore >= 25, `fixture: before, access checked ${accessBefore} times, branch list read ${branchBefore} times`);
  await db.exec(MIG);
  // bell
  const a1 = await seq('t_access'), r1 = await seq('t_branch');
  const INBOX1 = await inbox();
  assert.equal(INBOX1, INBOX0, 'bell byte-identical');
  const accessAfter = await seq('t_access') - a1, branchAfter = await seq('t_branch') - r1;
  assert.ok(accessAfter < 50 && accessAfter < accessBefore, `access checked only until 40 kept (${accessAfter} vs ${accessBefore})`);
  assert.equal(branchAfter, 1, 'branch list read once per call');
  await db.exec(`update public.t_me set id = '${U(2)}'`); assert.equal(JSON.parse(await inbox()).notices.filter(n => n.type === 'kpi').length, 0, 'reception: no staff-KPI part');
  await db.exec(`update public.t_me set id = '${OWNER}'`);
  // reception read
  const syncs = () => seq('t_sync'), natives = () => seq('t_native');
  const s0 = await syncs(), n0 = await natives();
  assert.equal(await read(), READ0, 'first read: same result'); assert.equal(await syncs(), s0 + 1, 'first read syncs');
  assert.equal(await read(), READ0, 'next read: same result'); assert.equal(await syncs(), s0 + 1, 'next read skips the catalog sync');
  assert.equal(await natives(), n0 + 2, 'the patients / shifts mirror runs on every read');
  const step = async (sql, synced, msg) => { const s = await syncs(); if (sql) await db.exec(sql); await read(); assert.equal(await syncs(), s + (synced ? 1 : 0), msg); };
  await step(`update public.pricing_services set base_price = 120`, true, 'price setup changed → sync');
  await step(null, false, 'then skipped again');
  await step(`update public.inventory_items set name = 'شاش طبي' where id = '${IT}'`, false, 'item renamed → no sync');
  await step(`update clinic_reception.items set name = name`, false, 'mirror update → no sync');
  await step(`update public.inventory_items set active = false where id = '${IT2}'`, true, 'item switched off → sync');
  await step(`insert into clinic_prices.items values ('${U(80)}', '${U(81)}', 50)`, true, 'price list changed → sync');
  await step(`insert into clinic_reception.services(workspace_id, code, active) values ('${WS}', 'S2', true)`, true, 'synced catalog changed → sync');
  await step(`update clinic_reception.workspaces set mode = 'live'`, true, 'workspace mode set → sync');
  await step(`update public.t_day set d = '2026-12-13'`, true, 'new clinic day → sync');
  await step(`update clinic_reception.catalog_read_syncs set synced_at = now() - interval '6 minutes'`, true, 'older than 5 minutes → sync');
  await step(null, false, 'then skipped again');
  await step(`begin; update public.pricing_services set base_price = 130; rollback;`, false, 'rolled-back change → no sync');
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal(await def('clinic_finance.home_inbox_before_inventory_stages()'), DEFS.inbox, 'rollback: bell body byte-identical');
  assert.equal(await def('clinic_reception.snapshot_before_management_pilot(uuid,date,date)'), DEFS.catalog, 'rollback: catalog layer byte-identical');
  assert.equal(Number(await one(`select count(*) n from pg_trigger where tgname like 'catalog_input_%'`)), 0, 'rollback: counters dropped');
  assert.equal(await one(`select to_regclass('clinic_reception.catalog_read_syncs') t`), null, 'rollback: table dropped');
  const s9 = await syncs(); await read(); await read(); assert.equal(await syncs(), s9 + 2, 'after rollback: every read syncs again');
  // anchor not found exactly once → refused, nothing kept
  const db2 = new PGlite(); await db2.exec(SETUP.replace("perform clinic_reception.sync_catalog(p_workspace);return", "perform clinic_reception.sync_catalog(p_workspace); return"));
  await db2.exec(KPI);
  await assert.rejects(db2.exec(MIG), /نقطة التعديل/); await db2.exec('rollback');
  assert.equal((await db2.query(`select to_regclass('clinic_reception.speed_saved_defs') t`)).rows[0].t, null, 'refused run keeps nothing');
  console.log('reception-home-speed-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
