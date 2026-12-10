// ci:fast
// 20261210490000 leads per branch, step B1b-1 (PGlite): the 10 definer RPCs of the leads screen, on their LIVE bodies (read 2026-12-10,
// md5 of each checked against the live pg_get_functiondef: tests/helpers/leads-rpcs-branch-live-defs.json):
//   - every anchor found exactly once; the patched bodies compile; second run refused; a changed body refused (nothing kept);
//   - lead_card_facts / lead_invoice_rows: reception (Sono) and the owner with Sono / «كل الفروع» unchanged while every lead is Sono;
//     a Zamzam lead → only with Zamzam picked or «كل الفروع»; another branch's lead → «الليد ده مش متاح لحسابك»;
//   - lead_row_in_scope: no lead = the default branch; exact rollback (all 10 bodies byte-identical); live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), crypto = require('crypto'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210490000_leads_rpcs_branch.sql'), RB = R('supabase/rollbacks/20261210490000_leads_rpcs_branch.rollback.sql');
const LIVE = R('tests/leads-rpcs-branch-live-rollback.sql');
const DEFS = JSON.parse(R('tests/helpers/leads-rpcs-branch-live-defs.json'));
const MD5 = { 'clinic_reception_patient_leads(uuid,uuid)': '29de1fab', 'lead_booking_funnel(date,date)': '7494e5ef', 'lead_booking_funnel_by(date,date,text)': '094e9c1a',
  'lead_card_facts(uuid[])': '8a6b65f5', 'lead_collected(uuid)': 'e5e49f67', 'lead_invoice_rows(uuid)': '318e2554', 'lead_latest_booking(uuid)': 'df289018',
  'lead_revenue_summary(date,date,text)': 'a35f0c6a', 'leads_activity_feed(uuid,date,date,integer)': 'b3ec43c1', 'leads_dashboard_kpis(date,date)': '19d37aad' };
for (const [k, v] of Object.entries(MD5)) assert.equal(crypto.createHash('md5').update(DEFS[k]).digest('hex').slice(0, 8), v, k + ': the live body (md5 from the live read)');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), REC = U(5), ZREC = U(6), LS = U(70), LZ = U(71);
const SETUP = `create role anon; create role authenticated; create schema clinic_reception;
  create table public.admins(id uuid primary key, role text, name text, email text);
  insert into public.admins values ('${SA}','super_admin','o',''),('${REC}','reception','r',''),('${ZREC}','reception','z','');
  create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
  create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
  create function public.has_role_for(a uuid, r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = a and role = r) $$;
  create function public.is_super() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
  create function public.can_access_leads() returns boolean language sql stable as $$ select true $$;
  create function public.has_leads_archive_grant() returns boolean language sql stable as $$ select false $$;
  create function public.money_scope() returns text language sql stable as $$ select case when public.has_role('super_admin') then 'all' else 'none' end $$;
  create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
  create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
  create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
  create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
  create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}','${ZM}']::uuid[]
    else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array['${SONO}'::uuid]) end $$;
  create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id() and branch_id = any(public.my_branch_ids())),
    case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
  create function public.branch_read_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then null
    when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id()) end $$;
  create table public.leads(id uuid primary key, branch_id uuid not null default '${SONO}', assigned_to uuid, current_status text, received_at timestamptz, created_at timestamptz default now(),
    patient_id uuid, source text, customer_name text, requested_department text, acquisition_type text, booking_date date, booked_by uuid);
  create function public.lead_in_scope(p_lead uuid) returns boolean language sql stable as $$
    select exists (select 1 from public.leads l, (select public.branch_read_ids() ids) s where l.id = p_lead and (s.ids is null or l.branch_id = any(s.ids))) $$;
  create table public.lead_attempts(lead_id uuid, result text, notes text, attempt_date timestamptz, next_follow_up_date date, employee_id uuid);
  create table public.lead_invoices(id uuid primary key default gen_random_uuid(), lead_id uuid, amount numeric, uploaded_at timestamptz default now());
  insert into public.leads(id, current_status) values ('${LS}', 'new');
  insert into public.lead_invoices(lead_id, amount) values ('${LS}', 100);`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP);
  for (const d of Object.values(DEFS)) await db.exec(d);
  const def = async k => (await db.query(`select pg_get_functiondef('public.${k}'::regprocedure) d`)).rows[0].d;
  for (const k of Object.keys(DEFS)) assert.equal(await def(k), DEFS[k], k + ': stand-in body = live body');
  const as = async (id, branch) => { await db.exec(`select set_config('test.me', '${id || ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`); };
  const q1 = async (sql) => (await db.query(sql)).rows[0].v;
  const facts = async ids => (await q1(`select public.lead_card_facts(array[${ids.map(i => `'${i}'`).join(',')}]::uuid[]) v`)).map(x => x.id).sort();
  const inv = async id => { try { return (await q1(`select public.lead_invoice_rows('${id}') v`)).length; } catch (e) { return e.message; } };
  const before = {};
  for (const [k, id, br] of [['rec', REC], ['all', SA, null], ['sono', SA, SONO]]) { await as(id, br); before[k] = JSON.stringify([await facts([LS]), await inv(LS)]); }
  await as(null); await db.exec(MIG);
  for (const [k, id, br] of [['rec', REC], ['all', SA, null], ['sono', SA, SONO]]) { await as(id, br); assert.equal(JSON.stringify([await facts([LS]), await inv(LS)]), before[k], k + ': unchanged while every lead is Sono'); }
  assert.equal((await q1(`select count(*)::int v from public.leads_rpcs_branch_saved_defs`)), 10, '10 bodies saved');
  for (const k of Object.keys(DEFS)) assert.match(await def(k), /branch_read_ids|lead_in_scope|lead_row_in_scope/, k + ': patched');
  await as(null); await db.exec(`insert into public.leads(id, branch_id, current_status) values ('${LZ}', '${ZM}', 'new'); insert into public.lead_invoices(lead_id, amount) values ('${LZ}', 50)`);
  await as(REC); assert.deepEqual(await facts([LS, LZ]), [LS], 'reception (Sono): Sono lead only'); assert.match(String(await inv(LZ)), /مش متاح لحسابك/, 'reception: Zamzam lead refused');
  await as(ZREC); assert.deepEqual(await facts([LS, LZ]), [LZ], 'Zamzam reception: Zamzam lead only'); assert.equal(await inv(LZ), 1); assert.match(String(await inv(LS)), /مش متاح لحسابك/);
  await as(SA, null); assert.deepEqual(await facts([LS, LZ]), [LS, LZ].sort(), 'owner «كل الفروع»: both');
  await as(SA, ZM); assert.deepEqual(await facts([LS, LZ]), [LZ], 'owner with Zamzam picked: Zamzam only'); assert.match(String(await inv(LS)), /مش متاح لحسابك/, 'owner on Zamzam: Sono lead refused');
  await as(SA, SONO); assert.deepEqual(await facts([LS, LZ]), [LS], 'owner with Sono picked: Sono only');
  const row = async l => q1(`select public.lead_row_in_scope(${l ? `'${l}'` : 'null'}) v`);
  await as(SA, ZM); assert.equal(await row(null), false, 'no lead = Sono: hidden on Zamzam'); assert.equal(await row(LZ), true);
  await as(SA, SONO); assert.equal(await row(null), true); assert.equal(await row(LZ), false);
  await as(SA, null); assert.equal(await row(null), true); assert.equal(await row(LZ), true);
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  for (const k of Object.keys(DEFS)) assert.equal(await def(k), DEFS[k], k + ': rollback byte-identical');
  assert.equal(await q1(`select to_regprocedure('public.lead_row_in_scope(uuid)')::text v`), null, 'rollback: helper dropped');
  // a body that changed since the live read → refused, nothing kept
  await db.exec(DEFS['lead_card_facts(uuid[])'].replace('(wide or x.assigned_to = me)),', '(wide or x.assigned_to = me) ),'));
  await assert.rejects(db.exec(MIG), /نقطة التعديل/); await db.exec('rollback');
  assert.equal(await q1(`select to_regclass('public.leads_rpcs_branch_saved_defs')::text v`), null, 'refused run keeps nothing');
  assert.equal(await def('lead_collected(uuid)'), DEFS['lead_collected(uuid)'], 'refused run: other bodies untouched');
  console.log('leads-rpcs-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
