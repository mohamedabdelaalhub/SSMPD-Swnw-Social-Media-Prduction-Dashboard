// ci:fast
// 20261224070000: the four branch functions answer exactly the same for every kind of account, with fewer nested calls; dry run and rollback run.
const fs = require('fs'), assert = require('assert'), crypto = require('crypto');
const { PGlite } = require('@electric-sql/pglite');
const read = f => fs.readFileSync(require('path').join(__dirname, '..', f), 'utf8');
const def = (file, name) => { const s = read('supabase/migrations/' + file), m = new RegExp(`create (?:or replace )?function public\\.${name}\\([^)]*\\)[\\s\\S]*?\\$(\\w*)\\$[\\s\\S]*?\\$\\1\\$;`).exec(s); assert(m, name); return m[0]; };
const B = [1, 2, 3].map(i => `00000000-0000-4000-8000-00000000000${i}`);
const FNS = ['my_branch_ids', 'active_branch_id', 'branch_read_ids', 'patient_branch_ids'];
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create schema auth; create schema clinic_finance;
    create function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::json->>'sub')::uuid $$;
    create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid unique, role text, active boolean);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.inventory_branches(id uuid primary key);
    create table public.branch_settings(branch_id uuid primary key, is_default boolean);
    create table clinic_finance.branch_list(id uuid primary key, sort int, active boolean);
    create table public.admin_branches(admin_id uuid, branch_id uuid, primary key (admin_id, branch_id));
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create table public.leads(id uuid primary key default gen_random_uuid(), branch_id uuid);
    create table public.patients(id uuid primary key default gen_random_uuid(), branch_id uuid);
    insert into public.inventory_branches values ('${B[0]}'), ('${B[1]}'), ('${B[2]}');
    insert into public.branch_settings values ('${B[0]}', true), ('${B[1]}', false), ('${B[2]}', false);
    insert into clinic_finance.branch_list values ('${B[0]}', 1, true), ('${B[1]}', 2, true), ('${B[2]}', 3, false);
    insert into public.leads(branch_id) values ('${B[0]}'), ('${B[1]}'), ('${B[2]}');
    insert into public.patients(branch_id) values ('${B[0]}'), ('${B[1]}'), ('${B[2]}');`);
  // the real definitions, from the files that define them
  await db.exec(def('20261124200000_instinct_assistant.sql', 'my_admin_id'));
  await db.exec(`create function public.has_role(p_role text) returns boolean language sql stable security definer set search_path = public as $$
    select exists (select 1 from public.admins where user_id = auth.uid() and active and role = p_role)
        or exists (select 1 from public.admin_extra_roles r join public.admins a on a.id = r.admin_id where a.user_id = auth.uid() and a.active and r.role = p_role) $$;`);
  for (const [f, n] of [['20261204230000_branches_foundation.sql', 'default_branch_id'], ['20261210120000_branch_visibility.sql', 'sees_all_branches'],
    ['20261204230000_branches_foundation.sql', 'my_branch_ids'], ['20261204230000_branches_foundation.sql', 'can_see_branch'], ['20261204230000_branches_foundation.sql', 'active_branch_id'],
    ['20261204230000_branches_foundation.sql', 'write_branch_id'], ['20261210460000_leads_branch.sql', 'branch_read_ids'], ['20261210460000_leads_branch.sql', 'lead_in_scope'],
    ['20261210410000_patients_branch_scope.sql', 'patient_branch_ids'], ['20261210410000_patients_branch_scope.sql', 'patient_branch_ok'], ['20261210410000_patients_branch_scope.sql', 'patient_in_scope']])
    await db.exec(def(f, n));
  // every kind of account: base role × active × extra role × assigned branches (also an inactive one) × picked branch
  const rows = [], extra = [], assigned = [], picked = [], users = [];
  for (const role of ['super_admin', 'financial_manager', 'reception', 'ai_assistant']) for (const active of [true, false]) for (const x of [null, 'super_admin', 'financial_manager'])
    for (let set = 0; set < 8; set++) for (const pick of [null, ...B]) {
      const id = crypto.randomUUID(), user = crypto.randomUUID(); users.push(user);
      rows.push(`('${id}','${user}','${role}',${active})`);
      if (x) extra.push(`('${id}','${x}')`);
      B.forEach((b, i) => { if (set >> i & 1) assigned.push(`('${id}','${b}')`); });
      if (pick) picked.push(`('${id}','${pick}')`);
    }
  users.push(crypto.randomUUID()); // no staff row
  await db.exec(`insert into public.admins values ${rows}; insert into public.admin_extra_roles values ${extra}; insert into public.admin_branches values ${assigned};
    insert into public.admin_active_branch values ${picked}; create table public.u(n int, id uuid); insert into public.u values ${users.map((u, i) => `(${i},'${u}')`)};`);
  await db.exec(`create table public.ans(phase text, n int, v text);
    create procedure public.answers(p text) language plpgsql as $$ declare r record; begin
      for r in select * from public.u loop
        perform set_config('request.jwt.claims', json_build_object('sub', r.id)::text, true);
        insert into public.ans values (p, r.n, concat_ws('|', public.my_branch_ids()::text, coalesce(public.active_branch_id()::text, '-'), coalesce(public.branch_read_ids()::text, '-'),
          coalesce(public.patient_branch_ids()::text, '-'), public.write_branch_id()::text,
          (select string_agg(coalesce(public.can_see_branch(id)::text, '-'), ',' order by id) from public.inventory_branches),
          (select string_agg(public.lead_in_scope(id)::text, ',' order by branch_id) from public.leads),
          (select string_agg(public.patient_in_scope(id)::text, ',' order by branch_id) from public.patients)));
      end loop; end $$;`);
  const total = async () => (await db.query(`select coalesce(sum(calls), 0)::int n from pg_stat_xact_user_functions where schemaname = 'public'`)).rows[0].n;
  const calls = async () => {   // nested function calls of ONE branch_read_ids() for a reception account
    await db.exec(`set track_functions = 'all'; begin; select set_config('request.jwt.claims', '{"sub":"${users[2 * 3 * 8 * 4 * 2 + 4]}"}', true);`);
    const was = await total(); await db.query('select public.branch_read_ids()'); const n = (await total()) - was;
    await db.exec('rollback; set track_functions = none'); return n;
  };
  await db.exec(`call public.answers('old')`);
  const before = await calls();
  const mig = read('supabase/migrations/20261224070000_branch_check_speed.sql');
  const dry = await db.exec(read('tests/branch-check-speed-live-rollback.sql'));
  const grid = Object.fromEntries(dry.filter(r => r.fields.some(f => f.name === 'line')).pop().rows.map(r => [r.line, r.value]));
  assert.strictEqual(grid['answers different (must be 0)'], '0');
  assert(+grid['answers compared'] > 100);
  await db.exec(mig);
  await db.exec(`call public.answers('new')`);
  const after = await calls();
  const diff = (await db.query(`select count(*)::int n from public.ans o join public.ans x on x.n = o.n and x.phase = 'new' where o.phase = 'old' and o.v is distinct from x.v`)).rows[0].n;
  assert.strictEqual((await db.query(`select count(*)::int n from public.ans where phase = 'new'`)).rows[0].n, users.length);
  assert.strictEqual(diff, 0, 'same answers for every account');
  assert(after * 2 <= before, `fewer nested calls: ${before} -> ${after}`);
  await assert.rejects(db.exec(mig), /is not the expected body/);
  await db.exec('rollback');
  await db.exec(read('supabase/rollbacks/20261224070000_branch_check_speed.rollback.sql'));
  for (const f of FNS) assert.strictEqual((await db.query(`select l.lanname from pg_proc p join pg_language l on l.oid = p.prolang where proname = $1`, [f])).rows[0].lanname, 'sql', 'rollback ' + f);
  console.log(`branch-check-speed-sql: OK (${users.length} accounts identical; nested calls ${before} -> ${after})`);
})().catch(e => { console.error(e.message || e); process.exit(1); });
