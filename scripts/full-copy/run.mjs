// The full test copy (docs/FULL-TEST-COPY.md): the whole system's database on an empty Postgres 17, with INVENTED data only.
//   platform.sql   what Supabase provides (roles, auth, storage, cron, net, vault), as stubs: nothing leaves the machine
//   baseline       the schema of live, no rows (FULL_COPY_BASELINE, a .sql, .sql.gz or .sql.xz; it is private and never in this repo) + the list of migrations already inside it
//   migrations     every file under supabase/migrations that the baseline does not hold yet: this is the change being tested
//   seed.sql       invented branch, staff, drawers, doctors, services, prices
//   scenarios      the full cash day + scenarios/*.sql, each begin … rollback, each printing (step, ok, detail)
//   breaks/*.sql   one rule broken on purpose; the full cash day must notice every one, or the job proves nothing
// Red when: a file does not load, a row is not ok and is not listed in known-open.json, a listed row is ok now, or a planted fault passes.
// Connection: PGHOST/PGPORT + the superuser FULL_COPY_ADMIN (default supabase_admin). Only ever a throwaway server.
import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync, existsSync, readFileSync, readdirSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';
import { basename, join } from 'node:path';

const root = new URL('../..', import.meta.url).pathname, here = join(root, 'scripts/full-copy');
const ADMIN = process.env.FULL_COPY_ADMIN || 'supabase_admin', DB = 'full_copy', BASELINE = process.env.FULL_COPY_BASELINE || '', COVERED = process.env.FULL_COPY_COVERED || BASELINE.replace(/\.sql(\.[gx]z)?$/, '.covered.txt');
const host = process.env.PGHOST || '';
if (!(host === 'localhost' || host === '127.0.0.1' || host.startsWith('/'))) { console.error('full copy: PGHOST must be this machine (localhost or a socket folder), never a real server'); process.exit(2); }

const out = []; const say = s => { console.log(s); out.push(s); };
const FS = '\x1f', RS = '\x1e';
function psql(user, db, args, input) {
  const r = spawnSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '-U', user, '-d', db, ...args], { input, encoding: 'utf8', maxBuffer: 1 << 30, env: { ...process.env, PGOPTIONS: '-c client_min_messages=warning' } });
  const err = (r.stderr || '').split('\n').filter(l => /ERROR|FATAL|HINT|CONTEXT|could not/.test(l)).slice(0, 4).join(' | ');
  return { ok: r.status === 0, out: r.stdout || '', err: err || (r.status === 0 ? '' : (r.stderr || r.error?.message || '').slice(0, 400)) };
}
const t0 = Date.now(); let last = t0; const took = () => { const n = Date.now(), s = ((n - last) / 1000).toFixed(1); last = n; return s + ' s'; };
let red = 0; const finish = () => { say(`\n${red ? 'RED' : 'GREEN'} · ${((Date.now() - t0) / 60000).toFixed(1)} min`); if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, '### Full test copy\n```\n' + out.join('\n') + '\n```\n'); process.exit(red ? 1 : 0); };
const must = (what, r) => { if (!r.ok) { say(`FAIL ${what}: ${r.err}`); red++; finish(); } };

// 1 ── build
if (!BASELINE || !existsSync(BASELINE)) { say('FAIL no baseline: set FULL_COPY_BASELINE to the schema of live (no rows)'); red++; finish(); }
must('empty database', psql(ADMIN, 'template1', ['-c', `drop database if exists ${DB}`, '-c', `create database ${DB}`]));
must('platform.sql', psql(ADMIN, DB, ['-f', join(here, 'platform.sql')])); say(`platform · ${took()}`);
let sql = readFileSync(BASELINE); if (BASELINE.endsWith('.gz')) sql = gunzipSync(sql); if (BASELINE.endsWith('.xz')) sql = execFileSync('xz', ['-dc', BASELINE], { maxBuffer: 1 << 28 }); sql = sql.toString('utf8');
if (/^COPY .* FROM stdin;$/m.test(sql) || /^INSERT INTO /m.test(sql)) { say('FAIL the baseline holds rows; it must be schema only'); red++; finish(); }
// what platform.sql already made, and what only a real Supabase server has
sql = sql.replace(/^(CREATE EXTENSION|COMMENT ON EXTENSION|CREATE PUBLICATION|ALTER PUBLICATION \S+ OWNER|CREATE SCHEMA public|CREATE EVENT TRIGGER|ALTER EVENT TRIGGER)\b[^;]*;$/gm, '').replace(/^\\(un)?restrict .*$/gm, '').replace(/^SET transaction_timeout.*$/gm, '');
must('baseline', psql(ADMIN, DB, ['-1', '-f', '-'], sql)); say(`baseline · ${took()}`);
if (existsSync(join(here, 'after-baseline.sql'))) must('after-baseline.sql', psql(ADMIN, DB, ['-f', join(here, 'after-baseline.sql')]));
const covered = new Set(readFileSync(COVERED, 'utf8').split('\n').map(s => s.trim()).filter(Boolean));
must('seed.sql', psql('postgres', DB, ['-1', '-f', join(here, 'seed.sql')])); say(`seed · ${took()}`);
const fresh = readdirSync(join(root, 'supabase/migrations')).filter(f => f.endsWith('.sql') && !covered.has(f)).sort();
for (const f of fresh) must('migration ' + f, psql('postgres', DB, ['-f', join(root, 'supabase/migrations', f)]));
say(`migrations not on live yet: ${fresh.length ? fresh.join(', ') : 'none'} · ${took()}`);

// 2 ── scenarios
const rows = (db, file) => {
  const r = psql('postgres', db, ['-A', '-t', '-F', FS, '-R', RS, '-f', file]);
  const list = r.out.split(RS).map(l => l.replace(/^\s+/, '').split(FS)).filter(c => c.length >= 3).map(c => ({ step: c[0].trim(), ok: c[1] === 't' ? true : c[1] === 'f' ? false : null, detail: c.slice(2).join(' ').trim() }));
  if (!r.ok) list.push({ step: basename(file) + ' stopped', ok: false, detail: r.err }); else if (!list.length) list.push({ step: basename(file) + ' printed no row', ok: false, detail: '' });
  return list;
};
const day = join(root, 'tests/cash-full-day-live-rollback.sql');
const known = JSON.parse(readFileSync(join(here, 'known-open.json'), 'utf8')), seen = new Set(), open = [];
for (const f of [day, ...readdirSync(join(here, 'scenarios')).filter(f => f.endsWith('.sql')).sort().map(f => join(here, 'scenarios', f))]) {
  const list = rows(DB, f); let bad = 0;
  const lines = list.map(r => {
    const why = known[r.step]; if (why !== undefined) seen.add(r.step);
    if (r.ok === null) return `  info  ${r.step} ${r.detail}`;
    if (r.ok && why === undefined) return `  ok    ${r.step}`;
    if (!r.ok && why !== undefined) { open.push(`${r.step}: ${why}`); return `  OPEN  ${r.step} — ${r.detail}`; }
    bad++; return r.ok ? `  FIXED ${r.step}: it is in known-open.json but passes now, take it off the list` : `  FAIL  ${r.step} — ${r.detail}`;
  });
  say(`\n${basename(f)}: ${bad ? bad + ' wrong' : 'as expected'} · ${took()}`); lines.forEach(say); red += bad;
}
for (const k of Object.keys(known)) if (!seen.has(k)) { say(`FAIL known-open.json names a row that no scenario prints: ${k}`); red++; }

// 3 ── the proof that the day can go red
const breaks = readdirSync(join(here, 'breaks')).filter(f => f.endsWith('.sql')).sort(); say('\nrules broken on purpose (each must turn the full day red):');
for (const f of breaks) {
  must('copy for ' + f, psql(ADMIN, 'template1', ['-c', `drop database if exists ${DB}_break`, '-c', `create database ${DB}_break template ${DB} owner postgres`]));
  must('break ' + f, psql('postgres', `${DB}_break`, ['-1', '-f', join(here, 'breaks', f)]));
  const hit = rows(`${DB}_break`, day).filter(r => r.ok === false && known[r.step] === undefined);
  if (hit.length) say(`  noticed  ${f} → ${hit[0].step.slice(0, 90)} · ${took()}`); else { say(`  MISSED   ${f}: the day stayed green`); red++; }
}
if (breaks.length < 3) { say('FAIL fewer than 3 planted faults'); red++; }
say(`\nKNOWN OPEN (${open.length}) — real faults, not hidden, waiting for their fix:`); (open.length ? open : ['none']).forEach(o => say('  ' + o));
finish();
