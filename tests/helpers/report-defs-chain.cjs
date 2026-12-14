// Rebuilds, in PGlite, the CURRENT definitions of the report functions that 20261214260000 (business date P2a) patches, by running the
// repo's own statements in migration order: each function's original `create function` (verbatim) and then every later in-place patch
// (the pg_temp.*_patch helpers and DO blocks, verbatim) — nothing is retyped here. Bodies are created with check_function_bodies off,
// so only the objects a patch needs at apply time are stubbed. Used by tests/business-date-p2a-sql.cjs.
const fs = require('fs'), path = require('path');
const MIG = path.join(__dirname, '..', '..', 'supabase', 'migrations');
const file = prefix => { const f = fs.readdirSync(MIG).find(x => x.startsWith(prefix)); if (!f) throw new Error('migration ' + prefix + ' missing'); return fs.readFileSync(path.join(MIG, f), 'utf8'); };

// split a migration into statements (dollar quotes, single quotes and -- comments respected)
function statements(sql) {
  const out = []; let cur = '', i = 0, tag = null;
  while (i < sql.length) {
    const c = sql[i];
    if (tag) { if (sql.startsWith(tag, i)) { cur += tag; i += tag.length; tag = null; } else { cur += c; i++; } continue; }
    if (c === '-' && sql[i + 1] === '-') { const e = sql.indexOf('\n', i); const j = e < 0 ? sql.length : e; cur += sql.slice(i, j); i = j; continue; }
    if (c === "'") { const m = /^'(?:[^']|'')*'/.exec(sql.slice(i)); cur += m[0]; i += m[0].length; continue; }
    if (c === '$') { const m = /^\$[A-Za-z_]*\$/.exec(sql.slice(i)); if (m) { tag = m[0]; cur += tag; i += tag.length; continue; } }
    if (c === ';') { out.push(cur.trim()); cur = ''; i++; continue; }
    cur += c; i++;
  }
  if (cur.trim()) out.push(cur.trim());
  return out.map(s => s.replace(/^(?:\s*--[^\n]*\n)+/, '').trim()).filter(Boolean);
}
// the one statement of a migration that starts with `head` (must be exactly one)
function pick(prefix, head) {
  const all = statements(file(prefix)).filter(s => s.startsWith(head));
  if (all.length !== 1) throw new Error(prefix + ': «' + head + '» found ' + all.length + ' times');
  return all[0] + ';';
}

// [migration prefix, statement heads] in migration order
const CHAIN = [
  ['20261119200000', ['create function public.report_unbilled_services(']],
  ['20261120010000', ['create function public.report_metric_meta(', 'create function public.report_metric_actual(', 'create function public.report_targets_admin(',
    'create function public.report_targets_vs_actual(', 'create function public.report_staff_productivity(', 'create function public.report_lead_response(',
    'create function public.report_ad_funnel(', 'create or replace function public.report_daily_flash(']],
  ['20261120040000', ['create function public.report_referral_efficiency(']],
  ['20261120180000', ['create function public.report_doctor_day(']],
  ['20261201200000', ['create function pg_temp.st_patch(', "select pg_temp.st_patch('public.report_metric_meta(text)'",
    "select pg_temp.st_patch('public.report_metric_actual(text,date,uuid,uuid,text,text)'", "select pg_temp.st_patch('public.report_targets_admin(text,jsonb)'"]],
  ['20261201220000', ['create function pg_temp.or_patch(', "do $$ declare def text := pg_get_functiondef('public.report_targets_admin(text,jsonb)'",
    "select pg_temp.or_patch('public.report_targets_admin(text,jsonb)'", "select pg_temp.or_patch('public.report_targets_vs_actual(date,uuid)'"]],
  ['20261205300000', ['create or replace function pg_temp.lk_patch(', "select pg_temp.lk_patch('public.report_metric_actual(text,date,uuid,uuid,text,text)'",
    "select pg_temp.lk_patch('public.report_staff_productivity(date,date,uuid)'", "select pg_temp.lk_patch('public.report_lead_response(date,date,uuid)'",
    "select pg_temp.lk_patch('public.report_daily_flash(date,uuid)'"]],
  ['20261210530000', ['create table public.reports_leads_branch_saved_defs', 'do $$\ndeclare r record; f regprocedure; d text; n int;']],
  ['20261213980000', ['create table clinic_finance.test_kind_saved_defs', 'do $$\ndeclare r record; d text; p text; i int; n int;']],
];
// the functions 20261214260000 patches (signature → the migration that first created it)
const SIGS = ['public.report_doctor_day(date,text)', 'public.report_metric_actual(text,date,uuid,uuid,text,text)', 'public.report_targets_vs_actual(date,uuid)',
  'public.report_targets_admin(text,jsonb)', 'public.report_staff_productivity(date,date,uuid)', 'public.report_referral_efficiency(date,date,uuid)',
  'public.report_unbilled_services(date,date,uuid)'];

// db: a PGlite with roles anon / authenticated, schemas clinic_reception / clinic_finance and public.report_orders(date,date,uuid) present
async function build(db) {
  await db.exec(`set check_function_bodies = off;
    create table if not exists clinic_finance.test_flags(record_type text, record_key text);
    create function public.lead_counts_booked(p_lead uuid) returns boolean language sql stable as $f$select false$f$;
    create function clinic_reception.lead_sourced(p_appt uuid) returns boolean language sql stable as $f$select true$f$;`);
  for (const [prefix, heads] of CHAIN) for (const h of heads) await db.exec(pick(prefix, h));
  await db.exec('reset check_function_bodies;');
  const defs = {};
  for (const s of SIGS) defs[s] = (await db.query('select pg_get_functiondef($1::regprocedure) d', [s])).rows[0].d;
  return defs;
}
module.exports = { build, statements, pick, SIGS, CHAIN };
