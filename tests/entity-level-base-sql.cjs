// ci:fast
// The entity level (20261229500000) on PGlite: the whole live dry-run runs here on a small copy with the real branch functions, then the files themselves: applied, refused twice, rolled back,
// applied again, and a rollback refused once it holds decisions. Invented people and branches. The rule for later migrations is tests/branch-rules-guard.mjs.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const root = path.resolve(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8'), V = '20261229500000_entity_level_base';
const up = R('supabase/migrations/' + V + '.sql'), down = R('supabase/rollbacks/' + V + '.rollback.sql'), live = R('tests/entity-level-base-live-rollback.sql');
const block = (s, a, b) => { const i = s.indexOf(a + '\n'), j = s.indexOf(b, i); assert(i >= 0 && j > i, a); return s.slice(i + a.length + 1, j); };
assert.equal(block(live, `-- >>> body ${V} >>>`, '-- <<< body'), block(up, '-- >>> body >>>', '-- <<< body'), 'the live dry-run holds the file');
assert.equal(block(live, `-- >>> rollback ${V} >>>`, '-- <<< rollback'), block(down, '-- >>> rollback >>>', '-- <<< rollback'), 'and its rollback');
assert.match(live, /^begin;$/m); assert.match(live, /\nrollback;\n$/); assert(!/^commit;/m.test(live), 'the live dry-run never commits');
assert(!/create or replace|drop (function|policy|table)|alter (function|policy)|(create|alter) policy/i.test(up.replace(/--[^\n]*/g, '')), 'nothing that exists is replaced');
assert(!/-0000-4000-8000-/.test(up), 'no branch is known by its id');
const cut = (f, re) => { const m = R('supabase/migrations/' + f).match(re); assert(m, f + ' ' + re); return m[0]; };
const speed = '20261224070000_branch_check_speed.sql', base = '20261204230000_branches_foundation.sql', wall = '20261218610000_system_supervisor.sql';
const D = '00000000-0000-4000-8000-000000000002', Z = 'b0000000-0000-4000-8000-000000000002', G = 'b0000000-0000-4000-8000-000000000003', N = '0c000000-0000-4000-8000-00000000000c';
(async () => {
  const db = new PGlite(), q = async s => (await db.query(s)).rows, refused = async (s, why) => { await assert.rejects(() => db.exec(s), why); await db.exec('rollback'); };
  await db.exec(`create role anon; create role authenticated; create role service_role; create schema auth; create schema clinic_finance; create schema clinic_reception;
    create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid unique references auth.users(id), name text, email text, role text not null, active boolean not null default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() and active $$;
    create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where user_id = auth.uid() and active and role = r) $$;
    create table public.inventory_branches(id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true);
    insert into public.inventory_branches(id, name) values ('${D}', 'فرع أ'), ('${Z}', 'فرع ب'), ('${G}', 'فرع ج'), ('${N}', 'فرع بلا إعدادات');
    ${cut(base, /create table public\.branch_settings \([\s\S]*?\n\);\ncreate unique index[^\n]*\ncreate unique index[^\n]*/)}
    insert into public.branch_settings(branch_id, kind, doc_prefix, is_default, sort) values ('${D}', 'branch', null, true, 1), ('${Z}', 'branch', 'ZM', false, 2), ('${G}', 'group_office', 'GR', false, 3);
    ${cut(base, /create view clinic_finance\.branch_list as[\s\S]*?;/)}
    ${cut(base, /create table public\.admin_branches [^\n]*\ncreate table public\.admin_active_branch [^\n]*/)}
    ${cut(base, /create function public\.default_branch_id\(\)[\s\S]*?\$\$;/)}
    ${cut('20261210120000_branch_visibility.sql', /create or replace function public\.sees_all_branches\(\)[\s\S]*?\$\$;/)}
    ${['my_branch_ids', 'active_branch_id', 'branch_read_ids', 'patient_branch_ids'].map(f => cut(speed, new RegExp(`create or replace function public\\.${f}\\(\\)[\\s\\S]*?\\$fn\\$;`))).join('\n')}
    ${cut(base, /create function public\.write_branch_id\(\)[\s\S]*?\$\$;/)}
    create table clinic_finance.x_doc(id int, branch_id uuid); create table clinic_reception.x_visit(id int, workspace_id uuid); create table public.x_old(id int); create table public.x_saved_defs(name text);
    create function public.ro_wall() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
    ${['ro_wall_schema', 'ro_wall_missing', 'ro_wall_attach_one', 'ro_wall_attach'].map(f => cut(wall, new RegExp(`create function public\\.${f}\\([\\s\\S]*?\\n(?:end )?\\$\\$;`))).join('\n')}
    select public.ro_wall_attach();`);
  for (const [i, role] of ['super_admin', 'financial_manager', 'general_manager', 'reception', 'nursing', 'designer'].entries()) await db.exec(`with u as (insert into auth.users(id) values (gen_random_uuid()) returning id), a as (insert into public.admins(user_id, role, name) select id, '${role}', 'x' from u returning id)
    ${i === 2 ? `insert into public.admin_branches select id, '${Z}' from a` : i === 0 ? `insert into public.admin_active_branch(admin_id, branch_id) select id, '${Z}' from a` : 'select 1'};`);

  const run = (await db.exec(live)).flatMap(r => r.rows || []).filter(r => r.result);
  if (process.env.SHOW) for (const r of run) console.log(r.result, r.what);
  assert.deepEqual(run.filter(r => !['PASS', 'INFO'].includes(r.result)), [], 'the live dry-run'); assert.equal(run.filter(r => r.result === 'PASS').length, 25);
  assert.equal((await q("select to_regclass('public.org_entities') t"))[0].t, null, 'and leaves nothing');

  await db.exec(up); await refused(up, /من قبل/);
  assert.deepEqual(await q(`select s.branch_id, e.kind from public.branch_settings s join public.org_entities e on e.id = s.entity_id order by s.sort`), [{ branch_id: D, kind: 'clinic' }, { branch_id: Z, kind: 'hospital' }, { branch_id: G, kind: 'management' }]);
  assert.deepEqual(await q("select table_name, rule from public.branch_rules where table_name ~ '[.]x_' order by 1"),
    [{ table_name: 'clinic_finance.x_doc', rule: 'branch' }, { table_name: 'clinic_reception.x_visit', rule: 'workspace' }, { table_name: 'public.x_old', rule: 'debt' }, { table_name: 'public.x_saved_defs', rule: 'technical' }]);
  assert.deepEqual((await q('select public.branch_rule_report() r'))[0].r.branches_undecided, [N]);
  for (const s of ['select public.entity_of(null)', 'select public.branch_rule_report()', 'select * from public.org_entities', "select public.branch_rule_set('public.x_old','branch')"]) { await db.exec('begin; set local role authenticated'); await refused(s, /permission denied/); }
  await db.exec('begin; set local role service_role'); assert.equal((await q('select public.branch_rule_missing() n'))[0].n, 0, 'the nightly check may count'); await db.exec('rollback');

  await db.exec(down); assert.equal((await q("select count(*)::int n from information_schema.columns where column_name = 'entity_id' and table_name = 'branch_settings'"))[0].n, 0); await refused(down, /غير مطبق/);
  await db.exec(up);
  const held = async (s, undo) => { await db.exec(s); await refused(down, /لا يمكن الرجوع/); await db.exec(undo); };
  await held("insert into public.group_access(admin_id, mode) select id, 'manage' from public.admins limit 1", 'delete from public.group_access');
  await held("insert into public.org_entities(name_ar, kind) values ('مستشفى آخر', 'hospital')", "delete from public.org_entities where name_ar = 'مستشفى آخر'");
  await held(`insert into public.branch_settings(branch_id, entity_id) select '${N}', public.entity_of('${D}')`, `delete from public.branch_settings where branch_id = '${N}'`);
  await db.exec("select public.branch_rule_set('public.x_old', 'shared', 'one list')"); await refused(down, /لا يمكن الرجوع/);

  // a branch with settings that nothing places: refused as a whole, never guessed
  const db2 = db; await db2.exec(`update public.branch_rules set updated_at = (select min(created_at) from public.org_entities)`); await db2.exec(down);
  await db2.exec(`insert into public.branch_settings(branch_id, doc_prefix) values ('${N}', 'QQ')`); await refused(up, /ولم يُحدد كيانه/);
  assert.equal((await q("select to_regclass('public.org_entities') t"))[0].t, null, 'nothing was applied');
  console.log('entity-level-base-sql: ok (' + run.length + ' rows of the dry-run)');
})().catch(e => { console.error(e); process.exit(1); });
