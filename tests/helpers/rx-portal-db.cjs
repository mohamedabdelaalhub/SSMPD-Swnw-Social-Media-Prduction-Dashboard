// PGlite database for the prescription → portal doses tests: real policy shapes of patient_prescriptions / visit medicines, the real read-only
// supervisor wall (taken from its migration), then the migration itself. rx_now() is then replaced by a settable clock (t.now = Cairo wall-clock).
const fs = require('fs'), path = require('path');
const { PGlite } = require(require.resolve('@electric-sql/pglite', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd()] }));
const root = path.join(__dirname, '../..'), read = f => fs.readFileSync(path.join(root, f), 'utf8');
const MIG = 'supabase/migrations/20261222300000_rx_portal_doses.sql', RB = 'supabase/rollbacks/20261222300000_rx_portal_doses.rollback.sql';
const id = (p, n) => `${p}0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const U = { arch: id('a', 1), doc: id('a', 2), today: id('a', 3), leads: id('a', 4), sup: id('a', 5) };
const P = { one: id('b', 1), two: id('b', 2), three: id('b', 3) };
const ACC = { self: id('c', 1), family: id('c', 2), other: id('c', 3), off: id('c', 4), expired: id('c', 5) };

function wall() {   // the wall's own functions, verbatim
  const s = read('supabase/migrations/20261218610000_system_supervisor.sql');
  const fn = name => { const a = s.indexOf(`create function ${name}(`); if (a < 0) throw Error('wall: ' + name); return s.slice(a, s.indexOf('\n$$', a)) + '\n$$;\n'; };
  const one = name => { const a = s.indexOf(`create function ${name}(`); const b = s.indexOf('$$;', a); return s.slice(a, b + 3) + '\n'; };
  return fn('public.ro_is_sup_user').replace(/\n\$\$;$/, '\n$$;') + fn('clinic_reception.ro_is_training') + one('public.ro_wall_allows') + one('public.ro_wall') + one('public.ro_wall_schema') + one('public.ro_wall_attach_one') + one('public.ro_wall_attach');
}
async function base(db) {
  await db.exec(`create role anon; create role authenticated; create role service_role bypassrls; create schema auth; create schema clinic_reception;
  grant usage on schema auth, public to anon, authenticated, service_role;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
  create table clinic_reception.doctor_day_saved_defs(sig text primary key, def text not null);
  create table clinic_reception.workspaces(id uuid primary key, training boolean, mode text);
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, role text, active boolean default true, arch boolean default false, leads boolean default false);
  create table public.patients(id uuid primary key, full_name text);
  create table public.assigned(patient_id uuid, admin_id uuid); create table public.today_case(patient_id uuid, admin_id uuid);
  create function public.my_admin_id() returns uuid language sql security definer stable as $$ select id from public.admins where user_id=auth.uid() and active limit 1 $$;
  create function public.has_archive_access() returns boolean language sql security definer stable as $$ select coalesce((select arch from public.admins where user_id=auth.uid() and active),false) $$;
  create function public.has_archive_review_access() returns boolean language sql stable as $$ select false $$;
  create function public.can_access_leads() returns boolean language sql security definer stable as $$ select coalesce((select leads from public.admins where user_id=auth.uid() and active),false) $$;
  create function public.can_manage_all_content() returns boolean language sql stable as $$ select false $$;
  create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql security definer stable as $$ select exists(select 1 from public.assigned where patient_id=p and admin_id=public.my_admin_id()) $$;
  create function public.doctor_day_case_patient(p_patient uuid) returns boolean language sql security definer stable as $$ select exists(select 1 from public.today_case where patient_id=p_patient and admin_id=public.my_admin_id()) $$;
  create table public.patient_accounts(id uuid primary key, status text not null default 'active', activation_completed_at timestamptz);
  create table public.patient_account_access(account_id uuid references public.patient_accounts(id), patient_id uuid references public.patients(id) on delete cascade, verification_status text, expires_at timestamptz, revoked_at timestamptz);
  create table public.patient_portal_visibility(id uuid primary key default gen_random_uuid(), patient_id uuid not null references public.patients(id) on delete cascade, entity_type text, entity_id uuid, portal_status text, updated_by uuid, updated_at timestamptz default now(), unique(entity_type,entity_id));
  create table public.patient_portal_audit_log(id uuid primary key default gen_random_uuid(), account_id uuid, patient_id uuid references public.patients(id) on delete set null, actor_admin_id uuid, action text, entity_type text, entity_id uuid, metadata jsonb, created_at timestamptz default now());
  create table public.patient_visits(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id) on delete cascade, doctor_name text);
  create table public.patient_prescriptions(id uuid primary key default gen_random_uuid(), patient_id uuid not null references public.patients(id) on delete cascade, report_date date not null default current_date,
    doctor_name text not null default '', specialty text not null default '', diagnosis text not null default '', rx_text text not null default '', created_by uuid, created_at timestamptz default now(), updated_at timestamptz default now());
  alter table public.patient_prescriptions enable row level security; alter table public.patient_visits enable row level security;
  create policy r on public.patient_visits for select using (public.has_archive_access() or public.is_assigned_doctor_for_patient(patient_id));
  create policy "prescriptions read" on public.patient_prescriptions for select using (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id));
  create policy "prescriptions write" on public.patient_prescriptions for insert with check (public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(patient_id));
  create policy "prescriptions update" on public.patient_prescriptions for update using (public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(patient_id));
  create policy "prescriptions delete" on public.patient_prescriptions for delete using (public.has_archive_access() or public.can_manage_all_content());
  create policy "doctor day insert" on public.patient_prescriptions for insert to authenticated with check (public.doctor_day_case_patient(patient_id));
  create policy "doctor day read" on public.patient_prescriptions for select to authenticated using (public.doctor_day_case_patient(patient_id));
  insert into public.admins(user_id,role,arch,leads) values ('${U.arch}','general_manager',true,false),('${U.doc}','sono_doctor',false,false),('${U.today}','sono_doctor',false,false),('${U.leads}','customer_service',false,true),('${U.sup}','system_supervisor',false,true);
  insert into public.patients values ('${P.one}','مريض تجربة 1'),('${P.two}','مريض تجربة 2'),('${P.three}','مريض تجربة 3');
  insert into public.assigned select '${P.one}', id from public.admins where user_id='${U.doc}';
  insert into public.today_case select '${P.one}', id from public.admins where user_id='${U.today}';
  insert into public.patient_accounts values ('${ACC.self}','active',now()),('${ACC.family}','active',now()),('${ACC.other}','active',now()),('${ACC.off}','active',null),('${ACC.expired}','active',now());
  insert into public.patient_account_access values ('${ACC.self}','${P.one}','approved',null,null),('${ACC.family}','${P.one}','approved',null,null),('${ACC.family}','${P.two}','approved',null,null),
    ('${ACC.other}','${P.three}','approved',null,null),('${ACC.other}','${P.one}','pending',null,null),('${ACC.off}','${P.one}','approved',null,null),
    ('${ACC.expired}','${P.one}','approved',now()-interval '1 day',null),('${ACC.expired}','${P.two}','approved',null,now());`);
  await db.exec(read('supabase/migrations/20260916_visit_medications_and_vitals.sql').replace(/^alter table public\.patient_visits[^\n]*\n/, '').replace(/\\\\d/g, '\\d'))   // the live check has single backslashes (read 2026-12-22);
  await db.exec(`grant select,insert,update,delete on all tables in schema public to authenticated, service_role; revoke all on public.admins, public.patient_accounts, public.patient_account_access from authenticated; grant select on public.patients to authenticated;`);
  await db.exec(wall());
}
async function make(opts = {}) {
  const db = new PGlite(); await base(db);
  if (opts.before) await opts.before(db);
  await db.exec(read(MIG));
  const cairo = (await db.query(`select prosrc from pg_proc where proname='rx_now'`)).rows[0].prosrc;
  await db.exec(`create or replace function public.rx_now() returns timestamp language sql stable as $$ select current_setting('t.now')::timestamp $$`);
  const h = { db, cairo,
    at: t => db.query(`select set_config('t.now',$1,false)`, [t]),
    root: async () => { await db.exec('reset role'); await db.query(`select set_config('request.jwt.claim.sub','',false), set_config('ssmpd.ro','',false)`); },
    as: async u => { await h.root(); await db.query(`select set_config('request.jwt.claim.sub',$1,false)`, [u]); await db.exec('set role authenticated'); },
    portal: async () => { await h.root(); await db.exec('set role service_role'); },
    q: async (s, a) => (await db.query(s, a)).rows,
    refused: async (s, a, re) => { try { await db.query(s, a); } catch (e) { if (re && !re.test(e.message)) throw Error('wrong refusal: ' + e.message); return e; } throw Error('expected a refusal: ' + s); },
    plan: async acc => { await h.portal(); return (await db.query(`select public.patient_portal_rx_plan($1) v`, [acc])).rows[0].v; },
    rec: async (acc, src, item, key, st) => { await h.portal(); return (await db.query(`select public.patient_portal_rx_record($1,$2,$3,$4,$5) v`, [acc, src, item, key, st])).rows[0].v; },
    recNo: async (acc, src, item, key, st, re) => { await h.portal(); return h.refused(`select public.patient_portal_rx_record($1,$2,$3,$4,$5) v`, [acc, src, item, key, st], re); } };
  await h.at('2026-12-22T14:00');
  return h;
}
module.exports = { make, base, U, P, ACC, id, read, MIG, RB };
