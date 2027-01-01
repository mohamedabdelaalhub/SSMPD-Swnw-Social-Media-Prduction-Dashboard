// PGlite for the case file and its open account: the bed board, the hospital services and the laboratory with their REAL migrations, then the two files of this module. Every person, price
// and number is invented. boot({ upTo: 0|1|2 }) applies that many of its files · clock: db.at('2026-12-29T14:30') · open: true turns the switch on and gives the duties.
// answers: true = also the operations (20261231300000) and the medical director's answers (20270102100000). Under the clock every now() is rewritten, so the check of the functions' text is left out there.
// People (hospital-db.cjs): 1 and 7 owners · 2 general manager · 4 reception (Swnw) · 5 reception (Zamzam) · 6 financial manager · 21… accounts of Zamzam. 21, 22 patient accounts · 23 cash.
const fs = require('fs'), H = require('./hospital-db.cjs'), { ZM, SONO, id, cut, patient } = H, DIR = 'supabase/migrations/';
const FILES = fs.readdirSync(DIR).filter(f => /^20261231\d+_case_file_/.test(f)).sort(), LAB = fs.readdirSync(DIR).filter(f => /^202612303\d+_lab_rad_/.test(f)).sort();
const ANSWERS = ['20261231300000_operations_to_account.sql', '20270102100000_case_file_answers.sql'], noPins = s => s.replace(/-- >>> pins >>>[^]*?-- <<< pins <<<\n/, '');
// what the laboratory's files read outside themselves (its own helper builds the same)
const READS = `alter table public.patients add column if not exists age int, add column if not exists gender text, add column if not exists created_by uuid, alter column id set default gen_random_uuid();
  create table public.patient_lab_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, report_date date default current_date, doctor_name text default '', diagnosis text default '', tests jsonb default '[]', others_text text default '', created_at timestamptz default now());
  create table public.patient_radiology_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, report_date date default current_date, doctor_name text default '', diagnosis text default '', items jsonb default '[]', others_text text default '', created_at timestamptz default now());
  create table public.patient_files(id uuid primary key default gen_random_uuid(), patient_id uuid, category text, file_name text, mime_type text);
  create table public.patient_echo_reports(id uuid primary key default gen_random_uuid(), patient_id uuid, report_date date default current_date, doctor_name text);
  alter table public.inventory_movements add column if not exists movement_type text, add column if not exists occurred_at timestamptz default now();
  create table public.inventory_count_sessions(id uuid primary key default gen_random_uuid(), location_id uuid, status text, approved_at timestamptz);
  create table public.inventory_count_lines(id uuid primary key default gen_random_uuid(), session_id uuid, item_id uuid, counted_quantity numeric);
  create schema clinic_labs; create table clinic_labs.price_versions(id uuid primary key default gen_random_uuid(), lab_name text);
  create table public.pricing_services(id uuid primary key default gen_random_uuid(), name text, base_price numeric, category text, active boolean default true);
  create function clinic_labs.service_cost(p_service uuid) returns numeric language sql stable as $$ select null::numeric $$; select public.ro_wall_attach();`;
async function boot({ clock = false, upTo = FILES.length, open = false, answers = false } = {}) {
  const db = await H.boot({ clock }); await db.exec(READS); for (const f of LAB) await db.exec(db.T(H.mig(f)));
  for (const f of FILES.slice(0, upTo)) await db.exec(db.T(H.mig(f)));
  if (answers) for (const f of ANSWERS) await db.exec(db.T(clock ? noPins(H.mig(f)) : H.mig(f)));
  const doors = (fn, extra) => (a, p) => db.rpc(fn, { p_branch: ZM, ...(a === undefined ? {} : { p_action: a, p: p || {} }), ...extra });
  db.setup = doors('case_file_setup_act'); db.act_ = doors('case_file_act'); db.board_ = () => db.rpc('case_file', { p_branch: ZM }); db.one = a => db.rpc('case_file_one', { p_branch: ZM, p_account: a });
  db.file = async n => (await db.board_()).files.find(f => f.patient === 'مريض تجريبي ' + n);
  // a patient onto a bed at a moment, as the admission office does it
  db.admit = async (bed, n, t, o = {}) => { await db.at(t); await db.me(1); const b = await db.board(), k = (u => b.units.find(x => x.name === (o.unit || 'الإقامة الداخلية')).beds[bed].id)(); const { unit, ...rest } = o;
    const r = await db.act('book', { doctor: 'د. تجريبي 1', source: 'direct', payer: 'cash', nights: 3, bed_id: k, patient_id: patient(n), arrive: t, ...rest }); await db.act('arrive', { id: r.bookings.find(x => x.patient === 'مريض تجريبي ' + n).id, order_reviewed: true });
    return (await db.q(`select id from inpatient.stays where patient_id = '${patient(n)}' and ended_at is null`))[0].id; };
  db.leave = async (stay, t) => { await db.at(t); await db.exec(`select inpatient.leave_bed('${stay}', '${id(1)}')`); };
  if (open) { await db.exec(`update case_file.branches set case_on = true where branch_id = '${ZM}'`); await db.me(1); for (const [n, d] of [[21, 'patient_accounts'], [22, 'patient_accounts'], [23, 'hospital_cash']]) await db.setup('assign', { duty: d, admin_id: id(n) }); }
  return db;
}
const outside = async db => JSON.stringify([
  await db.q(`select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname not in ('pg_catalog', 'information_schema', 'case_file') and p.proname not like 'case\\_file%' order by 1`),
  await db.q(`select table_schema, table_name, column_name, data_type, column_default from information_schema.columns where table_schema not in ('case_file', 'pg_catalog', 'information_schema') order by 1, 2, 3`),
  await db.q(`select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where connamespace::regnamespace::text not in ('case_file', 'pg_catalog', 'information_schema') order by 1, 2`),
  await db.q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgrelid::regclass::text not like 'case\\_file.%' order by 1, 2`)]);
module.exports = { boot, outside, FILES, ANSWERS, noPins, mig: H.mig, rollback: H.rollback, ZM, SONO, id, cut, patient };
