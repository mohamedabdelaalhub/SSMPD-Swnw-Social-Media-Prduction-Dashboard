// ci:fast
// 20261210480000 bell 🔔 staff-KPI alerts per branch (PGlite), owner «ليه اشعارات الحجوزات في سونو بتظهر في زمزم» (live read 2026-12-10: both
// owners on Zamzam got 20 Sono-staff «kpi» items each). The inbox is a stand-in that carries the exact live «kpis» line
// (20261112150000_task_cancelled_status.sql, clinic_finance.home_inbox_before_inventory_stages) behind a wrapper, like live:
//   - while every alert is Sono staff: byte-identical for the owner («كل الفروع» / Sono) and the GM;
//   - owner with Zamzam picked: Zamzam staff only; Sono picked: Sono only; «كل الفروع»: both; the GM (Sono) Sono only; tasks untouched;
//   - refused when the anchor is not found exactly once; second run refused; exact rollback (body byte-identical); live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210480000_home_kpi_branch.sql'), RB = R('supabase/rollbacks/20261210480000_home_kpi_branch.rollback.sql');
const LIVE = R('tests/home-kpi-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const LINE = R('supabase/migrations/20261112150000_task_cancelled_status.sql').split('\n').find(l => l.includes('from public.staff_kpi_alerts a where'));
assert.ok(LINE, 'the live kpis line is found in 20261112150000');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), GM = U(2), ST_S = U(5), ST_Z = U(6);
const SETUP = `create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text); insert into public.admins values ('${SA}','super_admin'),('${GM}','general_manager'),('${ST_S}','reception'),('${ST_Z}','reception');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.my_role() returns text language sql stable as $$ select role from public.admins where id = public.my_admin_id() $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid, primary key (admin_id, branch_id)); insert into public.admin_branches values ('${ST_Z}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_role() = 'super_admin' $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}','${ZM}']::uuid[]
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array['${SONO}'::uuid]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id() and branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.branch_read_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then null
      when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
      else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id()) end $$;
    create table public.staff_kpi_alerts(id uuid primary key default gen_random_uuid(), admin_id uuid not null, kpi text not null, period_end date not null, message text not null,
      created_at timestamptz not null default now(), acknowledged_at timestamptz);
    insert into public.staff_kpi_alerts(admin_id, kpi, period_end, message, created_at) values ('${ST_S}', 'k', '2026-12-01', 'موظف سونو', now() - interval '2 days');`;
const INBOX = `create function clinic_finance.home_inbox_before_inventory_stages() returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare kpis jsonb:='[]'; tasks jsonb:='[{"type":"task","key":"task:1"}]';
begin
 if public.my_role() in ('super_admin','general_manager') then
  select coalesce(jsonb_agg(to_jsonb(x)),'[]') into kpis from (
   select 'kpi:'||a.id::text key,'kpi' type,a.id id,a.created_at at,a.message message,(a.acknowledged_at is not null) native_read
${LINE}
 end if;
 return jsonb_build_object('notices', tasks||kpis);
end $function$;
create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$ select clinic_finance.home_inbox_before_inventory_stages() $$;`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP); await db.exec(INBOX);
  const DEF = (await db.query(`select pg_get_functiondef('clinic_finance.home_inbox_before_inventory_stages()'::regprocedure) d`)).rows[0].d;
  const as = async (id, branch) => { await db.exec(`select set_config('test.me', '${id || ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`); };
  const inbox = async () => (await db.query('select public.personal_home_inbox() v')).rows[0].v;
  const kpi = async () => (await inbox()).notices.filter(n => n.type === 'kpi').map(n => n.message).sort();
  const before = {}; for (const [k, id, br] of [['all', SA, null], ['sono', SA, SONO], ['gm', GM, undefined]]) { await as(id, br); before[k] = JSON.stringify(await inbox()); }
  await as(null); await db.exec(MIG);
  for (const [k, id, br] of [['all', SA, null], ['sono', SA, SONO], ['gm', GM, undefined]]) { await as(id, br); assert.equal(JSON.stringify(await inbox()), before[k], k + ': byte-identical while every alert is Sono staff'); }
  await as(SA, ZM); assert.deepEqual(await kpi(), [], 'owner with Zamzam picked: no Sono-staff alert');
  assert.equal((await inbox()).notices.filter(n => n.type === 'task').length, 1, 'tasks untouched');
  await as(null); await db.exec(`insert into public.staff_kpi_alerts(admin_id, kpi, period_end, message) values ('${ST_Z}', 'k', '2026-12-01', 'موظف زمزم')`);
  await as(SA, null); assert.deepEqual(await kpi(), ['موظف زمزم', 'موظف سونو'], 'owner «كل الفروع»: both');
  await as(SA, ZM); assert.deepEqual(await kpi(), ['موظف زمزم'], 'owner with Zamzam picked: Zamzam staff only');
  await as(SA, SONO); assert.deepEqual(await kpi(), ['موظف سونو'], 'owner with Sono picked: Sono staff only');
  await as(GM); assert.deepEqual(await kpi(), ['موظف سونو'], 'GM (Sono): Sono staff only');
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select pg_get_functiondef('clinic_finance.home_inbox_before_inventory_stages()'::regprocedure) d`)).rows[0].d, DEF, 'rollback: body byte-identical');
  assert.equal((await db.query(`select to_regprocedure('public.staff_in_scope(uuid)') f`)).rows[0].f, null, 'rollback: helper dropped');
  await as(SA, ZM); assert.equal((await kpi()).length, 2, 'after rollback: every branch again');
  // anchor not found exactly once → refused, nothing kept
  const db2 = new PGlite(); await db2.exec(SETUP);
  await assert.rejects(db2.exec(MIG), /نقطة التعديل/); await db2.exec('rollback');
  assert.equal((await db2.query(`select to_regclass('public.home_kpi_branch_saved_defs') t`)).rows[0].t, null, 'refused run keeps nothing');
  console.log('home-kpi-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
