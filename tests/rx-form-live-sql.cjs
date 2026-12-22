// ci:fast
// The live dry-run of the prescription form (tests/rx-form-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict');
const { makeForm, read, MIG, RB } = require('./helpers/rx-form-db.cjs');
(async () => {
  const s = read('tests/rx-form-live-rollback.sql'), body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); };
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await makeForm({ bare: true }); await h.db.exec(`alter table public.patients alter column id set default gen_random_uuid(); alter table public.patients add column branch_id uuid; alter table public.admins add column created_at timestamptz default now(), add column has_archive_access boolean;
    create table if not exists public.admin_extra_roles(admin_id uuid, role text); update public.admins set role='super_admin' where role='general_manager'`);
  const res = await h.db.exec(s), t = res.filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  assert.deepEqual(t.filter(r => r.result !== 'PASS'), []); assert.ok(t.length >= 14, String(t.length));
  assert.equal((await h.db.query(`select count(*)::int n from public.patients`)).rows[0].n, 3); assert.equal((await h.db.query(`select count(*)::int n from pg_proc where proname='rx_form_context'`)).rows[0].n, 0);
  console.log('rx-form-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
