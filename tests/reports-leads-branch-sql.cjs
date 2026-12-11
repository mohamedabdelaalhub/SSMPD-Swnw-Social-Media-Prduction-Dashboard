// ci:fast
// 20261210530000 leads per branch, step B1b-3 (PGlite): the leads parts of report_daily_flash / report_lead_response /
// report_staff_productivity / report_ad_funnel follow the report's own «الفرع» filter (p_branch) like their clinic parts. The live bodies
// (read 2026-12-10) are long; the stand-ins here carry the EXACT live lines the migration patches (one per anchor), so:
//   - p_branch null («كل الفروع») and Sono: byte-identical while every lead is Sono; Zamzam: only Zamzam leads, no Sono ad spend;
//   - every anchor found exactly once; second run refused; a changed body refused (nothing kept); exact rollback; live body verbatim in the dry-run.
// One fixed «today» (12:00 Cairo, tests/helpers/fixed-day.cjs), required before PGlite: the rows are stamped now() and read back by
// current_date, and from 22:00 UTC the Cairo day is already tomorrow — main went red on the 2026-12-10 22:00 UTC run (issue #1373).
require('./helpers/fixed-day.cjs');
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210530000_reports_leads_branch.sql'), RB = R('supabase/rollbacks/20261210530000_reports_leads_branch.rollback.sql');
const LIVE = R('tests/reports-leads-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const FN = `
create function public.report_daily_flash(p_day date default null, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare d date := coalesce(p_day,(now() at time zone 'Africa/Cairo')::date - 1); v jsonb;
begin
  select jsonb_build_object('day', d,
    'leads_new', (select count(*) from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date = d))
  into v; return v;
end $f$;
create function public.report_lead_response(p_from date, p_to date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare v jsonb;
begin
  with l as (select l.id,l.source,l.assigned_to from public.leads l where (l.received_at at time zone 'Africa/Cairo')::date between p_from and p_to)
  select jsonb_build_object('totals', (select jsonb_build_object('leads',count(*)) from l)) into v; return v;
end $f$;
create function public.report_staff_productivity(p_from date, p_to date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare v jsonb;
begin
  with la as (select employee_id id, count(*) n, count(distinct lead_id) leads, count(*) filter (where result='answered') answered from public.lead_attempts where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to group by employee_id),
  lb as (select assigned_to id, count(*) assigned from public.leads where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to group by assigned_to)
  select jsonb_build_object('lead_attempts', coalesce((select sum(n) from la),0), 'leads_assigned', coalesce((select sum(assigned) from lb),0)) into v; return v;
end $f$;
create function public.report_ad_funnel(p_from date, p_to date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare v jsonb;
begin
  with ads as (select coalesce(campaign_id,'none') campaign_id, sum(spend) spend from public.meta_ads_daily where day between p_from and p_to group by coalesce(campaign_id,'none'))
  select jsonb_build_object('spend', coalesce((select sum(spend) from ads),0)) into v; return v;
end $f$;`;
const SIGS = ['report_daily_flash(date,uuid)', 'report_lead_response(date,date,uuid)', 'report_staff_productivity(date,date,uuid)', 'report_ad_funnel(date,date,uuid)'];
const SETUP = `create role anon; create role authenticated;
  create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
  create table public.leads(id uuid primary key default gen_random_uuid(), branch_id uuid not null default '${SONO}', assigned_to uuid, received_at timestamptz default now(), source text);
  create table public.lead_attempts(lead_id uuid, employee_id uuid, result text, attempt_date timestamptz default now());
  create table public.meta_ads_daily(campaign_id text, day date, spend numeric);
  insert into public.leads(id, assigned_to) values ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000e1');
  insert into public.lead_attempts(lead_id, employee_id, result) values ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000e1', 'answered');
  insert into public.meta_ads_daily values ('c1', current_date, 100);`;
(async () => {
  const db = new PGlite(); await db.exec(SETUP); await db.exec(FN);
  const def = async s => (await db.query(`select pg_get_functiondef('public.${s}'::regprocedure) d`)).rows[0].d;
  const DEFS = {}; for (const s of SIGS) DEFS[s] = await def(s);
  const calls = br => [`public.report_daily_flash(current_date, ${br})`, `public.report_lead_response(current_date - 30, current_date, ${br})`,
    `public.report_staff_productivity(current_date - 30, current_date, ${br})`, `public.report_ad_funnel(current_date - 30, current_date, ${br})`];
  const run = async br => { const out = []; for (const c of calls(br)) out.push((await db.query(`select ${c} v`)).rows[0].v); return out; };
  const before = { all: JSON.stringify(await run('null')), sono: JSON.stringify(await run(`'${SONO}'`)) };
  await db.exec(MIG);
  assert.equal(JSON.stringify(await run('null')), before.all, '«كل الفروع»: byte-identical');
  assert.equal(JSON.stringify(await run(`'${SONO}'`)), before.sono, 'Sono in the report: byte-identical');
  let z = await run(`'${ZM}'`);
  assert.deepEqual([z[0].leads_new, z[1].totals.leads, z[2].lead_attempts, z[2].leads_assigned, z[3].spend], [0, 0, 0, 0, 0], 'Zamzam: no Sono lead, attempt or ad spend');
  await db.exec(`insert into public.leads(id, branch_id, assigned_to) values ('00000000-0000-4000-8000-0000000000a2', '${ZM}', '00000000-0000-4000-8000-0000000000e2');
    insert into public.lead_attempts(lead_id, employee_id, result) values ('00000000-0000-4000-8000-0000000000a2', '00000000-0000-4000-8000-0000000000e2', 'busy')`);
  z = await run(`'${ZM}'`);
  assert.deepEqual([z[0].leads_new, z[1].totals.leads, z[2].lead_attempts, z[2].leads_assigned, z[3].spend], [1, 1, 1, 1, 0], 'Zamzam: its own lead only');
  assert.equal(JSON.stringify(await run(`'${SONO}'`)), before.sono, 'Sono: still unchanged with a Zamzam lead');
  const all = await run('null'); assert.deepEqual([all[0].leads_new, all[1].totals.leads, all[2].lead_attempts, all[3].spend], [2, 2, 2, 100], '«كل الفروع»: both');
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  for (const s of SIGS) assert.equal(await def(s), DEFS[s], s + ': rollback byte-identical');
  await db.exec(`create or replace function public.report_ad_funnel(p_from date, p_to date, p_branch uuid default null) returns jsonb language sql as $$ select '{}'::jsonb $$`);
  await assert.rejects(db.exec(MIG), /نقطة التعديل/); await db.exec('rollback');
  assert.equal((await db.query(`select to_regclass('public.reports_leads_branch_saved_defs')::text t`)).rows[0].t, null, 'refused run keeps nothing');
  assert.equal(await def(SIGS[0]), DEFS[SIGS[0]], 'refused run: other bodies untouched');
  console.log('reports-leads-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
