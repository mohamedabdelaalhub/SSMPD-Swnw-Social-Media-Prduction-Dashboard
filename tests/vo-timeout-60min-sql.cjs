// ci:fast
// 20261208910000 Instinct voice: 60-minute timeout (owner 2026-12-08 «نخليها 45 دقيقة او ساعة»). Same 60 min in the sweep, the
// server worker and reelkit; the live test carries the migration body verbatim; PGlite: 45 min waits, 61 min times out;
// claude_design_requests.vo_wait (async resume) cannot be set by a staff insert; the rollback brings back the 30-minute body.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('assert/strict');
const MIG = 'supabase/migrations/20261208910000_vo_timeout_60min.sql', RB = 'supabase/rollbacks/20261208910000_vo_timeout_60min.rollback.sql';
const LIVE_F = 'tests/vo-timeout-60min-live-rollback.sql', ORIG = 'supabase/migrations/20261122100000_vo_jobs.sql';
const fnOf = (sql) => { const a = sql.indexOf('create or replace function ops_private.vo_sweep()'); return sql.slice(a, sql.indexOf('end $$;', a) + 7); };
(async () => {
  const M = fs.readFileSync(MIG, 'utf8'), LIVE = fs.readFileSync(LIVE_F, 'utf8'), R = fs.readFileSync(RB, 'utf8'), O = fs.readFileSync(ORIG, 'utf8');
  // files
  assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;')).trim()), 'live test carries the migration body verbatim');
  assert.match(LIVE.trim(), /rollback;$/); assert.match(LIVE, /PASS/); assert.match(LIVE, /FAIL/);
  assert.match(LIVE, /interval '45 minutes'/); assert.match(LIVE, /interval '61 minutes'/);
  assert.equal(fnOf(M), fnOf(O).replaceAll('30 minutes', '60 minutes'), 'vo_sweep: identical body, only 30 -> 60 minutes');
  assert.equal((fnOf(M).match(/60 minutes/g) || []).length, 2, 'interval + error text');
  assert.equal(fnOf(R), fnOf(O), 'the rollback restores the original 30-minute body');
  const vo = fs.readFileSync('ops/vo-worker/vo.py', 'utf8'), voices = fs.readFileSync('scripts/reelkit/voices.py', 'utf8');
  const build = fs.readFileSync('scripts/reelkit/build.py', 'utf8');
  assert.match(vo, /^DB_TIMEOUT = 60 \* 60\b/m); assert.doesNotMatch(vo, /30 minutes/);
  assert.match(voices, /"timeout": 60 \* 60/); assert.match(voices, /"wait": int\(os\.environ\.get\("RK_VO_WAIT"\) or 5 \* 60\)/);
  assert.match(build, /VO_PENDING_EXIT = 75/); assert.equal((build.match(/al = speak_line\(/g) || []).length, 2); assert.doesNotMatch(build, /al = V\.speak\(/);
  for (const d of ['docs/claude-content-style.md', 'docs/claude-character-videos.md', 'scripts/reelkit/README.md']) {
    const t = fs.readFileSync(d, 'utf8');
    assert.match(t, /60 (minutes|min)|٦٠ دقيقة/, d + ' says 60 minutes');
    assert.match(t, /vo_wait/, d + ' explains the async wait');
  }
  assert.doesNotMatch(fs.readFileSync('docs/claude-content-style.md', 'utf8'), /after 30 minutes|max 30 min|wait 30 min/);
  assert.doesNotMatch(fs.readFileSync('scripts/reelkit/README.md', 'utf8'), /٣٠ دقيقة/);

  // database
  const db = new PGlite();
  await db.exec('create role authenticated; create role anon; create role service_role;');
  await db.exec(O); await db.exec(fs.readFileSync('supabase/migrations/20261122101000_vo_jobs_clips.sql', 'utf8'));
  await db.exec(`create table public.claude_design_requests (id uuid primary key default gen_random_uuid(), content_id uuid not null,
    requested_by uuid, status text not null default 'pending', note text, updated_at timestamptz not null default now());
    grant select, insert, update on public.claude_design_requests to authenticated;`);
  await db.exec(M);
  const one = async (sql, args = []) => (await db.query(sql, args)).rows[0];
  const job = (min, status = 'sent') => one(`insert into ops_private.vo_jobs (script, status, created_at) values ('x', $1, now() - make_interval(mins => $2)) returning id`, [status, min]).then((r) => r.id);
  const get = (id) => one('select public.vo_job_get($1) r', [id]).then((r) => r.r);
  const j10 = await job(10), j45 = await job(45), j59 = await job(59, 'queued'), j61 = await job(61), j61l = await job(61, 'leased'), jd = await job(90, 'done');
  assert.equal((await get(j10)).status, 'sent'); assert.equal((await get(j45)).status, 'sent', '45 min: NOT timed out');
  assert.equal((await get(j59)).status, 'queued');
  const t = await get(j61); assert.equal(t.status, 'timeout'); assert.equal(t.error, 'no voice within 60 minutes');
  assert.equal((await get(j61l)).status, 'timeout'); assert.equal((await get(jd)).status, 'done');
  assert.equal((await one("select has_function_privilege('authenticated', 'ops_private.vo_sweep()', 'execute') p")).p, false);
  // vo_wait: staff insert cannot plant it; the queue (server role) can set and clear it
  await db.exec(`set role authenticated`);
  const rid = (await one(`insert into public.claude_design_requests (content_id, status, vo_wait) values (gen_random_uuid(), 'pending', '{"vo":{"job_id":"planted"}}') returning id, vo_wait`));
  assert.equal(rid.vo_wait, null, 'a staff insert never sets vo_wait');
  await db.query(`update public.claude_design_requests set vo_wait = '{"x":1}' where id = $1`, [rid.id]);
  await db.exec('reset role');
  assert.equal((await one('select vo_wait from public.claude_design_requests where id = $1', [rid.id])).vo_wait, null, 'nor a staff update');
  await db.query(`update public.claude_design_requests set status = 'working', vo_wait = jsonb_build_object('vo', jsonb_build_object('job_id', $2::text)) where id = $1`, [rid.id, j45]);
  assert.equal((await one(`select count(*)::int n from public.claude_design_requests where status = 'working' and vo_wait is not null`)).n, 1, 'resume query');
  // rollback: back to 30 minutes, column gone
  await db.exec(R);
  const j31 = await job(31); assert.equal((await get(j31)).status, 'timeout'); assert.equal((await get(j31)).error, 'no voice within 30 minutes');
  assert.equal((await one(`select count(*)::int n from information_schema.columns where table_name = 'claude_design_requests' and column_name = 'vo_wait'`)).n, 0);
  console.log('vo-timeout-60min-sql: OK');
})().catch((e) => { console.error(e); process.exit(1); });
