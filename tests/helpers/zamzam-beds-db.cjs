// PGlite with the pieces the Zamzam bed board stands on: accounts, branches, the real branch functions (20261224070000), the real archive scope and one table
// + one function on the Swnw side to prove they do not change. Every person here is invented.
// boot({clock:true}) reads the time from a setting (db.at('2026-12-29T14:30')) so the rules about hours can be tried.
const fs = require('fs'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261229100000_zamzam_bed_board.sql'), RB = R('supabase/rollbacks/20261229100000_zamzam_bed_board.rollback.sql');
const cut = (s, a, b) => s.slice(s.indexOf('-- >>> ' + a + ' >>>') + a.length + 12, s.indexOf('-- <<< ' + b + ' <<<')).trim();
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const id = n => '00000000-0000-4000-9000-' + String(n).padStart(12, '0');
// 1 owner · 2 general manager with Zamzam · 3 general manager without it · 4 reception (Swnw) · 5 reception (Zamzam) · 6 financial manager · 7 second owner
const WHO = { owner: 1, gm: 2, gmSwnw: 3, recSwnw: 4, recZamzam: 5, fm: 6, owner2: 7 };
const scope = R('supabase/migrations/20261210410000_patients_branch_scope.sql');
const pick = (s, from) => { const i = s.indexOf(from), j = s.indexOf('$$;', i); return s.slice(i, j + 3); };
const speed = R('supabase/migrations/20261224070000_branch_check_speed.sql');
async function boot({ clock = false, migrate = true } = {}) {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema clinic_people; create schema auth;
    create table public.admins(id uuid primary key, user_id uuid unique, name text, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    insert into public.admins(id, user_id, name, role) values ${Object.entries({ 1: 'super_admin', 2: 'general_manager', 3: 'general_manager', 4: 'reception', 5: 'reception', 6: 'financial_manager', 7: 'super_admin' })
      .map(([n, r]) => `('${id(n)}','${id(100 + +n)}','موظف تجريبي ${n}','${r}')`)};
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() and active $$;
    create function public.has_role(p_role text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where user_id = auth.uid() and active and role = p_role)
      or exists (select 1 from public.admin_extra_roles r join public.admins a on a.id = r.admin_id where a.user_id = auth.uid() and a.active and r.role = p_role) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}', 'سونو'), ('${ZM}', 'زمزم');
    create table public.branch_settings(branch_id uuid primary key, doc_prefix text, is_default boolean, sort int);
    insert into public.branch_settings values ('${SONO}', null, true, 1), ('${ZM}', 'ZM', false, 2);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.doc_prefix, s.is_default, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${id(2)}', '${SONO}'), ('${id(2)}', '${ZM}'), ('${id(5)}', '${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable security definer as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
create function public.my_branch_ids() returns uuid[] language sql stable as $$ select '{}'::uuid[] $$;
    ${pick(R('supabase/migrations/20261204230000_branches_foundation.sql'), 'create function public.can_see_branch(')}`);
  for (const n of ['my_branch_ids', 'active_branch_id', 'patient_branch_ids']) { const i = speed.indexOf('create or replace function public.' + n + '('); await db.exec(speed.slice(i, speed.indexOf('end$fn$;', i) + 8)); }
  await db.exec(pick(scope, 'create function public.patient_branch_ok('));
  await db.exec(`create table public.patients(id uuid primary key, patient_code text unique, full_name text, phone text, status text default 'active', branch_id uuid not null references public.inventory_branches(id));
    insert into public.patients select ('00000000-0000-4000-a000-' || lpad(n::text, 12, '0'))::uuid, 'ZM-P-' || lpad(n::text, 4, '0'), 'مريض تجريبي ' || n, '0100000' || lpad(n::text, 4, '0'), 'active', '${ZM}' from generate_series(1, 60) n;
    insert into public.patients select ('00000000-0000-4000-b000-' || lpad(n::text, 12, '0'))::uuid, 'P-' || lpad(n::text, 4, '0'), 'مريض تجريبي سونو ' || n, '0111111' || lpad(n::text, 4, '0'), 'active', '${SONO}' from generate_series(1, 5) n;
    create table clinic_people.people(id uuid primary key default gen_random_uuid(), full_name text, kind text, status text default 'active', branch_id uuid);
    insert into clinic_people.people(full_name, kind, branch_id) select 'د. تجريبي ' || n, 'doctor', '${ZM}' from generate_series(1, 6) n; insert into clinic_people.people(full_name, kind, branch_id) values ('د. تجريبي سونو', 'doctor', '${SONO}');
    create table clinic_reception.rooms(id int primary key, name text); insert into clinic_reception.rooms values (1, 'غرفة سونو 1'), (2, 'غرفة سونو 2');
    create function public.swnw_rooms() returns jsonb language sql stable security definer as $$ select jsonb_agg(to_jsonb(r) order by id) from clinic_reception.rooms r $$;
    create function public.ro_wall() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
    create function public.ro_wall_attach() returns integer language plpgsql as $$ declare r record; n int := 0; begin
      for r in select x.nspname, c.relname from pg_class c join pg_namespace x on x.oid = c.relnamespace where c.relkind = 'r' and x.nspname not in ('pg_catalog', 'information_schema', 'auth') and x.nspname !~ '^pg_' and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') loop
        execute format('create trigger _ro_wall before insert or update or delete on %I.%I for each row execute function public.ro_wall()', r.nspname, r.relname); n := n + 1; end loop; return n; end $$;
    select public.ro_wall_attach();
    create function public.tnow() returns timestamptz language sql stable as $$ select coalesce(nullif(current_setting('test.now', true), '')::timestamptz, now()) $$;`);
  db.sql = clock ? MIG.replace(/\bnow\(\)/g, 'public.tnow()') : MIG;
  if (migrate) await db.exec(db.sql);
  db.q = async (s, a) => (await db.query(s, a)).rows;
  db.as = who => db.query(`select set_config('test.uid', $1, false)`, [who ? id(100 + WHO[who]) : '']);
  db.at = t => db.query(`select set_config('test.now', ($1::timestamp at time zone 'Africa/Cairo')::text, false)`, [t]);
  // as a signed-in browser: the role «authenticated», and only the public functions
  db.rpc = async (name, args) => {
    args = args || {}; const keys = Object.keys(args);
    await db.exec('set role authenticated');
    try { return (await db.query(`select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}`).join(', ')}) v`, keys.map(k => (args[k] && typeof args[k] === 'object' ? JSON.stringify(args[k]) : args[k])))).rows[0].v; }
    finally { await db.exec('reset role'); }
  };
  db.board = () => db.rpc('inpatient_board', { p_branch: ZM });
  db.act = (a, p) => db.rpc('inpatient_act', { p_branch: ZM, p_action: a, p });
  db.bed = (b, unit, name) => b.units.find(u => u.name === unit).beds.find(x => x.name === name);
  return db;
}
module.exports = { boot, MIG, RB, SONO, ZM, id, cut, patient: n => '00000000-0000-4000-a000-' + String(n).padStart(12, '0'), swnwPatient: n => '00000000-0000-4000-b000-' + String(n).padStart(12, '0') };
