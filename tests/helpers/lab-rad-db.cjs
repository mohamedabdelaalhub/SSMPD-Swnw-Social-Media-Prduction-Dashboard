// PGlite for the laboratory and radiology module: the bed board's base (accounts, branches, the real branch functions, invented patients) plus the doctors' request
// forms, and the module's migrations in order. boot({ parts: 2 }) applies the first two. Every person, test, range and number here is invented for the test only.
const fs = require('fs'), path = require('path'), base = require('./zamzam-beds-db.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', '..', f), 'utf8'), { ZM, SONO, id, cut, patient, swnwPatient } = base;
const DIR = path.join(__dirname, '..', '..', 'supabase', 'migrations');
const PARTS = fs.readdirSync(DIR).filter(f => /^202612303\d+_lab_rad_.*\.sql$/.test(f)).sort().map(f => ({ name: f.replace('.sql', ''), up: R('supabase/migrations/' + f), down: R('supabase/rollbacks/' + f.replace('.sql', '.rollback.sql')) }));
// the duties are given by the module itself; the accounts have ordinary roles
const PEOPLE = { tech1: 21, tech2: 22, manager: 23, manager2: 24, radTech: 25, radDoctor: 26, radDoctor2: 27, officer: 28, store: 29, nobody: 30, deputy: 31 };
const DUTY = { tech1: 'lab_tech', tech2: 'lab_tech', manager: 'lab_manager', manager2: 'lab_manager', radTech: 'rad_tech', radDoctor: 'rad_doctor', radDoctor2: 'rad_doctor', officer: 'device_officer', store: 'storekeeper', deputy: 'lab_deputy' };
const NAME = { tech1: 'فني تجريبي 1', tech2: 'فني تجريبي 2', manager: 'مدير معمل تجريبي 1', manager2: 'مدير معمل تجريبي 2', radTech: 'فني تجريبي 3', radDoctor: 'د. تجريبي 5', radDoctor2: 'د. تجريبي 6', officer: 'مسؤول أجهزة تجريبي', store: 'أمين مخزن تجريبي', nobody: 'موظف تجريبي 30', deputy: 'نائب معمل تجريبي' };
const EXTRA = `
  alter table public.patients add column age int, add column gender text, add column created_by uuid, alter column id set default gen_random_uuid();
  update public.patients set age = 30 + (right(patient_code, 2)::int % 40), gender = case when right(patient_code, 1)::int % 2 = 0 then 'female' else 'male' end;
  create table public.patient_lab_requests(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id), report_date date default current_date, doctor_name text default '', diagnosis text default '', tests jsonb default '[]', others_text text default '', created_at timestamptz default now());
  create table public.patient_radiology_requests(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id), report_date date default current_date, doctor_name text default '', diagnosis text default '', items jsonb default '[]', others_text text default '', created_at timestamptz default now());
  create table public.patient_files(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id), category text, file_name text, mime_type text);
  create table public.patient_echo_reports(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id), report_date date default current_date, doctor_name text);
  create table public.inventory_items(id uuid primary key default gen_random_uuid(), name text, base_unit text default 'وحدة', active boolean default true);
  create table public.inventory_locations(id uuid primary key default gen_random_uuid(), branch_id uuid, name text, active boolean default true);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, movement_type text, quantity_delta numeric, occurred_at timestamptz default now());
  create table public.inventory_count_sessions(id uuid primary key default gen_random_uuid(), location_id uuid, status text, approved_at timestamptz);
  create table public.inventory_count_lines(id uuid primary key default gen_random_uuid(), session_id uuid, item_id uuid, counted_quantity numeric);
  create schema clinic_labs; create table clinic_labs.price_versions(id uuid primary key default gen_random_uuid(), lab_name text); insert into clinic_labs.price_versions(lab_name) values ('معمل خارجي تجريبي 1');
  create table public.pricing_services(id uuid primary key default gen_random_uuid(), name text, base_price numeric, category text, active boolean default true); insert into public.pricing_services(name, base_price, category) values ('خدمة تحليل تجريبية', 100, 'التحاليل');
  create function clinic_labs.service_cost(p_service uuid) returns numeric language sql stable as $$ select case when p_service is not null then 50::numeric end $$;
  insert into public.admins(id, user_id, name, role) values ${Object.entries(PEOPLE).map(([k, n]) => `('${id(n)}', '${id(100 + n)}', '${NAME[k]}', 'nursing')`)};
  insert into public.admin_branches select id, '${ZM}' from public.admins where role = 'nursing';`;
async function boot({ clock = false, parts = PARTS.length } = {}) {
  const db = await base.boot({ clock, migrate: false }), t = s => clock ? s.replace(/\bnow\(\)/g, 'public.tnow()') : s;
  await db.exec(EXTRA); await db.exec(`select public.ro_wall_attach()`);
  db.up = async n => db.exec(t(PARTS[n].up)); db.down = async n => db.exec(PARTS[n].down);
  for (let i = 0; i < parts; i++) await db.up(i);
  const as = db.as; db.as = who => PEOPLE[who] ? db.query(`select set_config('test.uid', $1, false)`, [id(100 + PEOPLE[who])]) : as(who);
  db.id = who => id(PEOPLE[who]);
  db.fail = (f, m, note) => require('node:assert/strict').rejects(f, m, note);
  return db;
}
// the module on in Zamzam, every duty given, the parts open, a few invented tests
async function scene(db, on = ['lab_on', 'radiology_on', 'quality_on', 'devices_on', 'supplies_on']) {
  await db.exec(`update lab_rad.settings set enabled = true where branch_id = '${ZM}'`); await db.as('owner');
  const set = (a, p) => db.rpc('lab_rad_setup', { p_branch: ZM, p_action: a, p });
  for (const k of on) await set('part', { part: k, on: true });
  for (const [k, d] of Object.entries(DUTY)) await set('staff_add', { admin_id: id(PEOPLE[k]), duty: d });
  if ((await db.q(`select to_regprocedure('public.lab_rad_mode(uuid,text,jsonb)') f`))[0].f) await db.rpc('lab_rad_mode', { p_branch: ZM, p_action: 'mode', p: { mode: 'inside' } });
  const T = [['lab', 'hematology', 'صورة دم تجريبية', 'F-001', 'أنبوبة تجريبية 1', 'CBC'], ['lab', 'chemistry', 'تحليل تجريبي أ', 'F-002', 'أنبوبة تجريبية 2', ''], ['lab', 'chemistry', 'تحليل تجريبي ب', 'F-003', 'أنبوبة تجريبية 2', ''], ['lab', 'hormones', 'هرمون تجريبي', 'F-004', 'أنبوبة تجريبية 3', ''],
    ['xray', null, 'تصوير تجريبي', 'X-001', '', 'Chest X-Ray'], ['sonar', null, 'سونار تجريبي', 'U-001', '', ''], ['doppler', null, 'دوبلر تجريبي', 'D-001', '', ''], ['echo', null, 'إيكو تجريبي', 'E-001', '', '']];
  let v; for (const [kind, lab_unit, name, code, tube, request_names] of T) v = await set('test', { kind, lab_unit, name, code, tube, request_names });
  for (const [area, lab_unit, name] of [['lab', 'chemistry', 'جهاز تجريبي 1'], ['lab', 'hematology', 'جهاز تجريبي 2'], ['xray', null, 'جهاز أشعة تجريبي'], ['sonar', null, 'جهاز سونار تجريبي'], ['fridge', null, 'ثلاجة 1'], ['fridge', null, 'ثلاجة 2']]) v = await set('device', { area, lab_unit, name });
  db.test = Object.fromEntries(v.tests.map(t => [t.code, t.id])); db.device = Object.fromEntries(v.devices.map(t => [t.name, t.id]));
  db.sample = (a, p) => db.rpc('lab_rad_sample_act', { p_branch: ZM, p_action: a, p });
  db.order = async (n, code, o = {}) => (await db.sample('order', { patient_id: patient(n), test_ids: [db.test[code]], source: 'clinics', payer: 'cash', doctor: 'د. تجريبي 1', age_value: 40, age_unit: 'year', sex: 'male', ...o })).orders.find(x => x.file_no === 'ZM-P-' + String(n).padStart(4, '0') && x.code === code && x.status === 'waiting').id;
  // ordered, drawn and received by technician 1
  db.received = async (n, code, o) => { await db.as('tech1'); const i = await db.order(n, code, o), c = (await db.sample('collect', { id: i })).orders.find(x => x.id === i).sample.code; await db.sample('receive', { id: i, code: c }); return i; };
  return set;
}
// what must hold for every table and function of the module, whichever parts are applied
async function common(db, assert) {
  const t = await db.q(`select c.relname t, exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull) b, c.relrowsecurity rls, exists (select 1 from pg_trigger g where g.tgrelid = c.oid and g.tgname = '_ro_wall') wall,
      has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') au, has_table_privilege('anon', c.oid, 'select,insert,update,delete') an from pg_class c where c.relnamespace = 'lab_rad'::regnamespace and c.relkind = 'r'`);
  for (const c of t) assert.deepEqual([c.b, c.rls, c.wall, c.au, c.an], [true, true, true, false, false], c.t + ' has branch_id, row security, the wall, and no client right');
  const f = await db.q(`select n.nspname s, p.proname f, p.prosecdef d, p.proconfig::text c, has_function_privilege('authenticated', p.oid, 'execute') au, has_function_privilege('anon', p.oid, 'execute') an, p.proargnames a, p.oid::regprocedure::text sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'lab_rad' or p.proname like 'lab\\_rad%'`);
  for (const x of f) { assert.equal(x.an, false, x.f + ' closed to visitors'); assert.equal(x.au, x.s === 'public', x.f); assert.match(x.c || '', /search_path=pg_catalog/, x.f); if (x.s === 'public') assert.equal(x.d, true); }
  const pub = f.filter(x => x.s === 'public' && x.f !== 'lab_rad_branches');
  // no account, the wrong branch, no duty, and the clinics where the module does not exist: refused by every door
  for (const [who, br] of [[null, ZM], ['recSwnw', ZM], ['nobody', ZM], ['gmSwnw', ZM], ['fm', ZM], ['owner', SONO], ['manager', SONO]]) { await db.as(who);
    for (const x of pub) { const a = { p_branch: br }; if (/p_q/.test(x.a)) a.p_q = 'مريض'; if (/p_action/.test(x.a)) { a.p_action = 'view'; a.p = {}; } await assert.rejects(() => db.rpc(x.f, a), e => e.code === '42501', `${who} is refused by ${x.f} at ${br === ZM ? 'Zamzam' : 'Swnw'}`); } }
  return { tables: t.length, doors: pub.length + 1 };
}
// everything outside the module: functions, columns, triggers, rows
const outside = async db => JSON.stringify([
  await db.q(`select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance', 'clinic_people', 'clinic_labs', 'auth') and p.proname not like 'lab\\_rad%' order by 1`),
  await db.q(`select table_schema, table_name, column_name, data_type, column_default from information_schema.columns where table_schema not in ('lab_rad', 'pg_catalog', 'information_schema') order by 1, 2, 3`),
  await db.q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgrelid::regclass::text not like 'lab\\_rad.%' order by 1, 2`),
  await db.q(`select md5(string_agg(t::text, '' order by id)) h from public.patients t union all select md5(string_agg(t::text, '' order by id)) from public.admins t`)]);
module.exports = { boot, scene, common, outside, PARTS, PEOPLE, DUTY, NAME, ZM, SONO, id, cut, patient, swnwPatient };
