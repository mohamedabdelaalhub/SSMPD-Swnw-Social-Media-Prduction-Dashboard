// ci:fast
// The live dry-run of the laboratory and radiology module: it carries the exact body and rollback of every part, ends in rollback, and passes here with invented rows.
const assert = require('node:assert/strict'), fs = require('fs'), { boot, PARTS, cut } = require('./helpers/lab-rad-db.cjs');
(async () => {
  const LIVE = fs.readFileSync('tests/lab-rad-live-rollback.sql', 'utf8'); assert.match(LIVE.trim(), /rollback;$/); assert(!/^\s*commit\s*;/mi.test(LIVE.replace(/--[^\n]*/g, '')));
  for (const p of PARTS) { assert(LIVE.includes(cut(p.up, 'body', 'body')), p.name + ' body'); assert(LIVE.includes(cut(p.down, 'rollback', 'rollback')), p.name + ' rollback'); }
  const db = await boot({ parts: 0 }); await db.exec(`create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); alter table public.admins add column email text; alter table public.patients alter column patient_code set default 'T-' || left(gen_random_uuid()::text, 8)`);
  const out = (await db.exec(LIVE.replace(/request\.jwt\.claim\.sub/g, 'test.uid'))).filter(r => r.rows && r.rows.length && 'check' in r.rows[0]).pop().rows;
  assert.deepEqual(out.filter(r => !r.ok), []); assert(out.length >= 12, 'rows ' + out.length); assert.equal((await db.q(`select to_regnamespace('lab_rad') n`))[0].n, null, 'nothing is kept');
  console.log('lab-rad-live-sql: ok (' + out.length + ' checks)'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
