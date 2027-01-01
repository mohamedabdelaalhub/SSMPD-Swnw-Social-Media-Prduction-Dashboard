// ci:fast
// «caller checks for internal reports» (20261224000000): an active staff row (or a server caller) is required, scheduler-only
// functions are not callable by client roles, the lead status log is written by its trigger only, staff answers unchanged.
// PGlite stand-in built from the live bodies in the rollback file; the live proof is tests/caller-checks-live-rollback.sql.
const fs = require('fs'), assert = require('node:assert/strict'), crypto = require('crypto'), { PGlite } = require('@electric-sql/pglite');
const NAME = '20261224000000_caller_checks';
const MIG = fs.readFileSync(`supabase/migrations/${NAME}.sql`, 'utf8'), RB = fs.readFileSync(`supabase/rollbacks/${NAME}.rollback.sql`, 'utf8');
const SCHED = ['claude_autoschedule_ready', 'task_generate_due_recurrences', 'inventory_maintenance', 'staff_kpi_scan_alerts', 'task_notify_due_soon', 'weekly_midweek_nudge'];
const fns = sql => Object.fromEntries([...sql.matchAll(/create or replace function public\.(\w+)\([\s\S]*?\bas\s+(\$\w*\$)([\s\S]*?)\2/gi)].map(m => [m[1], m[3]]));

// 1. the only change in every body is the check (and coalesce around my_role): staff answers cannot change
const before = fns(RB), after = fns(MIG), readers = Object.keys(before).filter(n => n !== 'leads_activity_manager');
assert.equal(readers.length, 15);
for (const n of readers) {
  const undone = after[n].replace(/\n  (perform|select) public\.require_staff_caller\(\);/, '').replace("not public.is_server_caller() and coalesce(public.my_role(), '') not in", 'public.my_role() not in');
  assert.notEqual(after[n], before[n], n + ' is guarded');
  assert.equal(undone.replace(/^\n/, ''), before[n].replace(/^\n/, ''), n + ': nothing else changed');
}
// 2. new migrations never compare my_role() without coalesce. The search anchor of an in-place patch ($a$old$a$, $b$new$b$) is the text
// being REMOVED, so it is skipped; the replacement and everything else are read.
const BARE = /(?<!coalesce\()(public\.)?my_role\(\)\s*(not\s+in\b|<>|!=)/i;
const readable = sql => sql.replace(/--.*$/gm, '').replace(/\$a\$(?:(?!\$a\$)[\s\S])*\$a\$(?=\s*,\s*\$b\$)/g, "''");
const OLD = "public.my_role() not in ('x')", FIXED = "coalesce(public.my_role(), '') not in ('x')";
assert.doesNotMatch(readable(`array['f', $a$if ${OLD} then$a$,\n $b$if ${FIXED} then$b$]`), BARE, 'the removed text is not a finding');
assert.match(readable(`array['f', $a$if ${FIXED} then$a$,\n $b$if ${OLD} then$b$]`), BARE, 'a bare replacement is caught');
assert.match(readable(`create function public.f() returns void language plpgsql as $a$begin if ${OLD} then end if; end$a$;`), BARE, 'a body quoted with $a$ is still read');
for (const f of fs.readdirSync('supabase/migrations').filter(f => f.endsWith('.sql') && f > '20261223240000'))
  assert.doesNotMatch(readable(fs.readFileSync('supabase/migrations/' + f, 'utf8')), BARE, f + ': wrap my_role() in coalesce');

(async () => {
  const db = new PGlite(), id = () => crypto.randomUUID(), STAFF = id(), OTHER = id(), LEAD = id();
  await db.exec(`set check_function_bodies = off;
    create role anon; create role authenticated; create role service_role bypassrls; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$select nullif(nullif(current_setting('request.jwt.claims', true), '')::json->>'sub', '')::uuid$$;
    create function auth.role() returns text language sql stable as $$select nullif(current_setting('request.jwt.claims', true), '')::json->>'role'$$;
    grant usage on schema auth, public to anon, authenticated, service_role;
    create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, role text, active boolean, name text, email text);
    insert into public.admins(user_id, role, active) values ('${STAFF}', 'super_admin', true), ('${OTHER}', 'designer', false);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_role() returns text language sql stable security definer as $$select role from public.admins where user_id = auth.uid() and active limit 1$$;
    create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id = auth.uid() and active limit 1$$;
    create function public.is_super() returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where user_id = auth.uid() and active and role = 'super_admin')$$;
    create table public.leads(id uuid primary key, current_status text);
    create table public.lead_status_log(id uuid primary key default gen_random_uuid(), lead_id uuid, changed_by uuid, old_status text, new_status text, changed_at timestamptz default now());
    create function public.log_lead_status_change() returns trigger language plpgsql security definer set search_path = public as $$begin
      if new.current_status is distinct from old.current_status then insert into public.lead_status_log(lead_id, changed_by, old_status, new_status) values (new.id, public.my_admin_id(), old.current_status, new.current_status); end if; return new; end$$;
    create trigger t after update on public.leads for each row execute function public.log_lead_status_change();
    insert into public.leads values ('${LEAD}', 'new'); grant select, update on public.leads to authenticated;
    grant all on public.lead_status_log to anon, authenticated; alter table public.lead_status_log enable row level security;
    create policy "lead_status_log select" on public.lead_status_log for select using (true);
    create policy "lead_status_log insert" on public.lead_status_log for insert with check (true);
    create function public.lead_row_in_scope(uuid) returns boolean language sql as $$select true$$;
    create function public.money_scope() returns text language sql as $$select 'all'$$;
    create table public.ai_clip_jobs(id uuid, status text, updated_at timestamptz);
    create table public.ai_clip_settings(enabled boolean, default_model text, clip_seconds int);
    create table public.task_recurrences(id uuid);
    create table public.content_items(id uuid, brand text, title text, content_format text, cta_type text, specialty text, created_by uuid, created_at timestamptz);
    create table public.automation_media_usage(media_key text, provider text, media_kind text, search_query text, prompt text, content_id uuid, used_at timestamptz, brand text);
    create table public.post_insights(content_id uuid, published_at timestamptz, fb_reach int, ig_reach int, fb_reactions int, fb_comments int, fb_shares int, ig_likes int, ig_comments int, ig_saves int, ig_shares int);
    create table public.content_ratings(content_id uuid, rating text);
    create table public.operational_actions(id uuid, task_id uuid, title text, brief text, expected_output text, brand text, specialty text, active boolean, kind text);
    create table public.tasks(id uuid, assignee_id uuid, status text, due_at timestamptz);
    create table public.patient_visits(follow_up_status text, follow_up_status_at timestamptz, follow_up_date date);
    create function public.ads_limits_status_before_money_scope() returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, committed numeric, remaining numeric, pct integer) language sql as $$select null::uuid,'l','b','p',1::numeric,null::date,null::date,0::numeric,1::numeric,0$$;
    create function public.ads_actual_limits_status_before_money_scope() returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, spent numeric, pct integer) language sql as $$select null::uuid,'l','b','p',1::numeric,null::date,null::date,0::numeric,0$$;
    create function public.leads_activity_events(timestamptz, timestamptz) returns table(admin_id uuid, at timestamptz, action text, lead_id uuid, detail text) language sql as $$select null::uuid, now(), 'status', null::uuid, '' where false$$;
    ${SCHED.map(n => `create function public.${n}() returns int language sql security definer as $$select 1$$; grant execute on function public.${n}() to authenticated, service_role;`).join('\n')}`);
  await db.exec(RB.slice(0, RB.indexOf('grant execute on function')));   // the live bodies, as they are today
  await db.exec('grant execute on all functions in schema public to authenticated, service_role');
  await db.exec(MIG);                                                     // its own md5 check accepts them

  const as = async (role, sub, sql) => {
    await db.exec(`reset role; select set_config('request.jwt.claims', '${role ? JSON.stringify({ role, sub }) : ''}', false)`);
    if (role) await db.exec('set role ' + role);
    try { return { rows: (await db.query(sql)).rows }; } catch (e) { return { code: e.code, message: e.message }; } finally { await db.exec('reset role'); }
  };
  const A = id(), calls = {
    leads_activity_report: `select public.leads_activity_report()`, leads_activity_feed: `select public.leads_activity_feed(null,null,null,5)`,
    staff_kpis: `select * from public.staff_kpis(now(), now())`, meta_job_retry: `select public.meta_job_retry('${A}')`, ai_clip_cancel: `select public.ai_clip_cancel('${A}')`,
    ai_clip_request: `select public.ai_clip_request('${A}')`, claude_alerts_data: `select public.claude_alerts_data(65)`, claude_daily_brief_data: `select public.claude_daily_brief_data()`,
    weekly_marketing_report_data: `select public.weekly_marketing_report_data(7)`, content_performance: `select * from public.content_performance(60)`,
    automation_recent_media: `select * from public.automation_recent_media('sono',5)`, ads_limits_status: `select * from public.ads_limits_status()`,
    ads_actual_limits_status: `select * from public.ads_actual_limits_status()`, operations_agent_brief: `select public.operations_agent_brief('${A}')`,
    refresh_overdue_followups: `select public.refresh_overdue_followups()` };
  assert.deepEqual(Object.keys(calls).sort(), [...readers].sort(), 'every guarded function is called');
  for (const [n, q] of Object.entries(calls)) {
    for (const who of [id(), OTHER]) assert.equal((await as('authenticated', who, q)).code, '42501', n + ': no active staff row is refused');
    assert.equal((await as('anon', null, q)).code, '42501', n + ': anon refused');
    for (const caller of [['authenticated', STAFF], ['service_role', null]]) assert.notEqual((await as(...caller, q)).message, 'غير مصرح', n + ': ' + caller[0] + ' passes the check');
  }
  assert.equal((await as('authenticated', id(), 'select public.leads_activity_manager() v')).rows[0].v, false, 'manager helper is false, never NULL');
  assert.equal((await as('authenticated', STAFF, 'select public.leads_activity_manager() v')).rows[0].v, true);
  assert.equal((await as('authenticated', STAFF, 'select * from public.ads_limits_status()')).rows.length, 1);
  assert.ok((await as(null, null, 'select * from public.ads_limits_status()')).rows.length, 'cron / direct SQL keeps working');
  for (const n of SCHED) {
    assert.equal((await as('authenticated', STAFF, `select public.${n}()`)).code, '42501', n + ': not for clients');
    assert.ok((await as('service_role', null, `select public.${n}()`)).rows, n + ': server keeps it');
    assert.ok((await as(null, null, `select public.${n}()`)).rows, n + ': cron keeps it');
  }
  for (const r of [['anon', null], ['authenticated', STAFF]]) assert.equal((await as(...r, `insert into public.lead_status_log(lead_id) values ('${LEAD}')`)).code, '42501', r[0] + ' cannot write the log');
  assert.ok((await as('authenticated', STAFF, `update public.leads set current_status = 'contacted' where id = '${LEAD}'`)).rows);
  assert.equal((await as('authenticated', STAFF, 'select new_status from public.lead_status_log')).rows[0].new_status, 'contacted', 'the trigger still logs a staff edit');

  await db.exec(`select set_config('request.jwt.claims', '', false)`); await db.exec(RB);
  assert.equal((await db.query(`select to_regprocedure('public.require_staff_caller()') f`)).rows[0].f, null, 'rollback removes the check');
  await db.exec(MIG);   // and the migration applies again on top of the rolled-back state
  // the live dry-run file runs end to end on the rolled-back state and changes nothing
  await db.exec(`insert into public.leads values ('${id()}', 'new')`);
  await db.exec(RB);
  const out = await db.exec(fs.readFileSync('tests/caller-checks-live-rollback.sql', 'utf8'));
  const report = out.filter(r => r.fields.some(f => f.name === 'step')).pop().rows;
  const bad = report.filter(r => !r.ok && !/^staff unchanged|claude_|weekly_|staff_kpis/.test(r.step));
  assert.deepEqual(bad, [], 'dry-run rows');
  console.log('PASS caller checks: no-staff and anon refused by 15 functions, staff / service / cron unchanged, scheduler functions closed to clients, lead log written by the trigger only, rollback ok');
  process.exit(0);
})().catch(e => { console.error(e.message || e); process.exit(1); });
