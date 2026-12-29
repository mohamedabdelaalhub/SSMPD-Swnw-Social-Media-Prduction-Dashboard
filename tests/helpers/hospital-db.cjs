// PGlite for the hospital support services: the bed board's pieces (zamzam-beds-db.cjs) + its real migration + the hospital files, in order. Every person is invented.
// boot({ upTo:'20261230110000' }) stops after that file · boot({ clock:true }) reads the time from db.at('2026-12-29T14:30') · boot({ open:['security'] }) opens the switch and those services.
// People: 1 owner · 2 GM with Zamzam · 4 reception (Swnw) · 5 reception (Zamzam) · 7 second owner, and 21…32: accounts of Zamzam with no duty until db.give(n, duty).
const fs = require('fs'), path = require('path'), base = require('./zamzam-beds-db.cjs');
const { ZM, SONO, id, cut } = base, DIR = 'supabase/migrations/';
const FILES = fs.readdirSync(DIR).filter(f => /^2026123\d+_hospital_/.test(f)).sort();
const PIC = 'data:image/jpeg;base64,', JPG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(400, 7)]).toString('base64');
const mig = f => fs.readFileSync(DIR + f, 'utf8'), rollback = f => fs.readFileSync('supabase/rollbacks/' + f.replace('.sql', '.rollback.sql'), 'utf8');
async function boot({ clock = false, upTo = '99', open = null } = {}) {
  const db = await base.boot({ clock }), T = s => clock ? s.replace(/\bnow\(\)/g, 'public.tnow()') : s;
  await require('./hospital-stores.cjs')(db);   // the stores the services read
  const roles = ['reception', 'nursing', 'customer_service'];
  await db.exec(`insert into public.admins(id, user_id, name, role) values ${Array.from({ length: 12 }, (_, i) => `('${id(21 + i)}', '${id(121 + i)}', 'موظف تجريبي ${21 + i}', '${roles[i % 3]}')`)};
    insert into public.admin_branches select id, '${ZM}' from public.admins where name ~ ' (2[1-9]|3[0-2])$'`);
  db.files = FILES.filter(f => f.slice(0, 14) <= upTo);
  if (upTo !== '0') for (const f of db.files) await db.exec(T(mig(f)));
  db.T = T;
  db.me = n => db.query(`select set_config('test.uid', $1, false)`, [n ? id(100 + n) : '']);
  db.give = (n, ...duties) => db.exec(duties.map(d => `insert into hospital.assignments(branch_id, duty, admin_id, given_by) values ('${ZM}', '${d}', '${id(n)}', '${id(1)}');`).join(''));
  db.admin = (a, p) => db.rpc('hospital_admin_act', { p_branch: ZM, p_action: a, p });
  if (open) { await db.exec(`update hospital.branches set support_on = true where branch_id = '${ZM}'`); await db.me(1); for (const s of open) await db.admin('service', { service: s, on: true }); }
  return db;
}
// everything outside the two hospital schemas: function bodies and rights, columns, constraints, triggers, policies
const outside = async db => JSON.stringify([
  await db.q(`select n.nspname, p.proname, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and p.proname not like 'hospital\\_%' order by 1, 2, 3`),
  await db.q(`select table_schema, table_name, column_name, data_type, column_default from information_schema.columns where table_schema not in ('hospital', 'pg_catalog', 'information_schema') order by 1, 2, 3`),
  await db.q(`select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where connamespace::regnamespace::text not in ('hospital', 'pg_catalog', 'information_schema') order by 1, 2`),
  await db.q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgrelid::regclass::text not like 'hospital.%' order by 1, 2`)]);
// what every table and function of these services must keep (catalogues have no branch)
const walls = async (db, assert) => {
  const t = await db.q(`select c.relname t, exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull) b, c.relrowsecurity rls, exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') wall,
      has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') au, has_table_privilege('anon', c.oid, 'select,insert,update,delete') an from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r'`);
  for (const c of t) assert.deepEqual([c.b || /^(services|duties|setting_keys)$/.test(c.t), c.rls, c.wall, c.au, c.an], [true, true, true, false, false], c.t);
  const f = await db.q(`select n.nspname s, p.proname f, p.prosecdef d, p.proconfig::text c, has_function_privilege('authenticated', p.oid, 'execute') au, has_function_privilege('anon', p.oid, 'execute') an from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\\_%'`);
  for (const x of f) { assert.equal(x.an, false, x.f + ' closed to visitors'); assert.equal(x.au, x.s === 'public', x.f); assert.match(x.c || '', /search_path=pg_catalog/, x.f); if (x.s === 'public') assert.equal(x.d, true, x.f); }
  return f.filter(x => x.s === 'public').map(x => x.f).sort();
};
// the live dry-run file holds the same body, and runs: every row ok
const dry = async (file, live, assert, upTo) => {
  const L = fs.readFileSync(live, 'utf8'), norm = s => s.replace(/\s+/g, ' ').trim();
  assert(norm(L).includes(norm(cut(mig(file), 'body', 'body'))), live + ' holds the same body'); assert.match(L.trim(), /rollback;$/);
  const db = await boot({ upTo });
  await db.exec(`create table if not exists auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); alter table public.admins add column if not exists email text; alter table public.patients alter column id set default gen_random_uuid(); alter table public.patients add column if not exists age int, add column if not exists created_by uuid;
    create or replace function auth.uid() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('test.uid', true), ''))::uuid $$`);
  const before = await outside(db), r = await db.exec(L), rows = r.filter(x => x.rows.length && 'ok' in x.rows[0]).pop().rows;
  assert(rows.length > 3); assert.deepEqual(rows.filter(x => x.ok !== true), [], live); assert.equal(await outside(db), before, 'nothing kept');
  return rows.length;
};
module.exports = { boot, outside, walls, dry, mig, rollback, FILES, JPG, pic: { mime: 'image/jpeg', b64: JPG }, SIG: 'M10 60L40 20L70 80L100 40L130 70', ZM, SONO, id, cut, patient: base.patient };
