// ci:fast
// 20261210410000 «أرشيف المرضى لكل فرع» step A5 (PGlite) on the LIVE bodies (read 2026-12-10 through the mailbox:
// tests/helpers/patients-branch-scope-live-defs.json) — owner «كل فرع ليه أرشيف لوحده» / «الارشيف للاتنين الفرعين والملاك» /
// «المدير المالي ملوش علاقة ب ارشيف المرضي»:
//   - RLS (restrictive, on top of the existing permissive policies) on patients and a patient_* table:
//     reception (Sono) sees Sono only; a Zamzam-only account Zamzam only; super_admin both with «كل الفروع», one branch when picked;
//     the financial manager NOTHING; writes into another branch refused by WITH CHECK;
//   - search_patients_basic / psychology_lookup / patient_phone_peers: same scope (no cross-branch phone hint); clinic_reception_patient_lookup:
//     only the workspace's branch;
//   - before the migration everyone saw everything (the leak this closes); second run refused; exact rollback (bodies byte-identical).
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const A1 = R('supabase/migrations/20261210400000_patients_branch.sql');
const MIG = R('supabase/migrations/20261210410000_patients_branch_scope.sql'), RB = R('supabase/rollbacks/20261210410000_patients_branch_scope.rollback.sql');
const LIVE = R('tests/patients-branch-scope-live-rollback.sql');
const DEFS = JSON.parse(R('tests/helpers/patients-branch-scope-live-defs.json'));
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const SA = U(1), FM = U(2), REC = U(5), ZREC = U(6), GM = U(7), WS = U(90), WZ = U(91);
const UID = id => id.replace(/^00000000/, '11111111');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema psychcare; create schema auth;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, has_archive_access boolean default false, has_archive_review_access boolean default false, has_archive_reception_access boolean default false);
    insert into public.admins(id, user_id, role, has_archive_access) values ('${SA}','${UID(SA)}','super_admin',true),('${FM}','${UID(FM)}','financial_manager',false),('${REC}','${UID(REC)}','reception',false),('${ZREC}','${UID(ZREC)}','reception',false),('${GM}','${UID(GM)}','general_manager',false);
    create table public.admin_extra_roles(admin_id uuid, role text); insert into public.admin_extra_roles values ('${SA}','financial_manager');
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) or exists (select 1 from public.admin_extra_roles where admin_id = public.my_admin_id() and role = r) $$;
    create function public.is_controlled_finance() returns boolean language sql stable as $$ select false $$;
    create function public.finance_module_allowed(m text, a text) returns boolean language sql stable as $$ select true $$;
    create function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select false $$;
    create function public.can_manage_all_content() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql stable as $$ select false $$;
    create function psychcare.phone(p text) returns text language sql immutable as $$ select regexp_replace(coalesce(p, ''), '\\D', '', 'g') $$;
    create function psychcare.full_access(p uuid) returns boolean language sql stable as $$ select true $$;
    create function psychcare.own_patient(p uuid) returns boolean language sql stable as $$ select false $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','سونو'),('${ZM}','زمزم'),('${GR}','إدارة المجموعة');
    create table public.branch_settings(branch_id uuid primary key, doc_prefix text, is_default boolean, sort int);
    insert into public.branch_settings values ('${SONO}',null,true,1),('${ZM}','ZM',false,2),('${GR}','GR',false,3);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.doc_prefix, s.is_default, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[]
      when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
      else coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active where ab.admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create table public.branch_doc_counters(branch_id uuid, kind text, year int, last bigint, primary key (branch_id, kind, year));
    create function public.branch_doc_no(p_branch uuid, p_kind text) returns text language plpgsql as $$ declare b record; y int := extract(year from now())::int; n bigint; begin
      select * into b from clinic_finance.branch_list where id = p_branch;
      insert into public.branch_doc_counters values (b.id, p_kind, y, 1) on conflict (branch_id, kind, year) do update set last = public.branch_doc_counters.last + 1 returning last into n;
      return b.doc_prefix || '-' || p_kind || '-' || y || '-' || lpad(n::text, 6, '0'); end $$;
    create sequence public.patient_code_seq;
    create table public.patients(id uuid primary key default gen_random_uuid(), patient_code text not null unique default ('P-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.patient_code_seq')::text, 6, '0')),
      full_name text not null, phone text, age int, status text not null default 'active', phone_owner text, phone_owner_note text, created_at timestamptz not null default now());
    create table public.patient_visits(id uuid primary key default gen_random_uuid(), patient_id uuid references public.patients(id), note text);
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    insert into clinic_reception.workspaces values ('${WS}','live','${SONO}'),('${WZ}','live','${ZM}');
    create table clinic_reception.patients(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid);
    create function clinic_reception.access(w uuid, a text) returns void language sql as $$ select $$;
    create function clinic_reception.name_key(t text) returns text language sql immutable as $$ select lower(coalesce(t, '')) $$;`);
  for (const k of ['public.has_archive_access()', 'public.has_archive_review_access()', 'public.can_access_leads()', 'public.search_patients_basic(text)', 'public.psychology_lookup(text)', 'public.patient_phone_peers(text,uuid)', 'public.clinic_reception_patient_lookup(uuid,text)']) await db.exec(DEFS[k]);
  await db.exec(`alter table public.patients enable row level security; alter table public.patient_visits enable row level security;
    create policy "archive or leads read patients" on public.patients for select using (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(id));
    create policy "archive or leads write patients" on public.patients for insert with check (public.has_archive_access() or public.can_access_leads());
    create policy "visits read" on public.patient_visits for select using (true);
    grant usage on schema public, clinic_reception, psychcare, auth, clinic_finance to authenticated; grant select, insert, update on public.patients, public.patient_visits to authenticated;
    grant usage on sequence public.patient_code_seq to authenticated; grant select on all tables in schema clinic_finance, clinic_reception to authenticated;
    grant select on public.admins, public.admin_extra_roles, public.admin_branches, public.admin_active_branch, public.branch_settings, public.inventory_branches to authenticated;`);
  await db.exec(A1);
  await db.exec(`insert into public.patients(full_name, phone, age) values ('سونو أول', '01011110000', 30), ('سونو تاني', '01022220000', 40);
    insert into public.patients(full_name, phone, age, branch_id) values ('زمزم أول', '01011110000', 25, '${ZM}');
    insert into public.patient_visits(patient_id, note) select id, 'زيارة' from public.patients;`);
  const as = async (id, branch) => { await db.exec(`reset role; select set_config('test.uid', '${id ? UID(id) : ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`);
    if (id) await db.exec('set role authenticated'); };
  const names = async q => (await db.query(q)).rows.map(r => r.full_name || r.name || r.n).sort();
  const seen = async () => ({ p: await names('select full_name from public.patients'), v: (await db.query('select count(*)::int n from public.patient_visits')).rows[0].n });
  // before: the leak this closes — reception sees the Zamzam patient
  await as(REC); assert.deepEqual((await seen()).p, ['زمزم أول', 'سونو أول', 'سونو تاني'], 'before: everyone sees every branch');
  await as(null); await db.exec(MIG);
  // after
  await as(REC); assert.deepEqual(await seen(), { p: ['سونو أول', 'سونو تاني'], v: 2 }, 'reception: Sono only (archive + visits)');
  await assert.rejects(db.query(`insert into public.patients(full_name, phone, age, branch_id) values ('اختبار تالت', '01099990000', 30, '${ZM}')`), /ليس لديك صلاحية|row-level security/);
  await as(ZREC); assert.deepEqual(await seen(), { p: ['زمزم أول'], v: 1 }, 'Zamzam-only account: Zamzam only');
  await as(SA, null); assert.deepEqual((await seen()).p, ['زمزم أول', 'سونو أول', 'سونو تاني'], 'owner with «كل الفروع»: both');
  await as(SA, ZM); assert.deepEqual(await seen(), { p: ['زمزم أول'], v: 1 }, 'owner with Zamzam picked: Zamzam only');
  await as(SA, SONO); assert.deepEqual((await seen()).p, ['سونو أول', 'سونو تاني'], 'owner with Sono picked: Sono only');
  await as(FM, null); assert.deepEqual(await seen(), { p: [], v: 0 }, 'financial manager: no patient archive at all');
  await as(GM); await db.exec(`reset role`); // GM: no archive flags here — RLS permissive decides; scope only narrows
  // searches (SECURITY DEFINER)
  const search = async term => (await db.query(`select full_name from public.search_patients_basic('${term}')`)).rows.map(r => r.full_name).sort();
  await as(REC); assert.deepEqual(await search('01011110000'), ['سونو أول'], 'search: Sono only for reception');
  const peers = async () => (await db.query(`select jsonb_array_length(public.patient_phone_peers('01011110000')) n`)).rows[0].n;
  assert.equal(await peers(), 1, 'phone peers: no Zamzam hint for Sono reception');
  await as(SA, null); assert.deepEqual(await search('01011110000'), ['زمزم أول', 'سونو أول'], 'owner «كل الفروع»: both'); assert.equal(await peers(), 2);
  await as(SA, SONO); assert.equal(await peers(), 1, 'owner with Sono picked: no Zamzam hint');
  const psy = async () => (await db.query(`select jsonb_array_length(public.psychology_lookup('01011110000')) n`)).rows[0].n;
  await as(REC); assert.equal(await psy(), 1, 'psychology_lookup scoped');
  await as(FM, null); await assert.rejects(search('0101'), /not allowed/, 'FM: no archive search (role rule unchanged)');
  const look = async w => (await db.query(`select jsonb_array_length(public.clinic_reception_patient_lookup('${w}', '01011110000')) n`)).rows[0].n;
  await as(SA, null); assert.equal(await look(WS), 1, 'Sono workspace finds only Sono'); assert.equal(await look(WZ), 1, 'Zamzam workspace finds only Zamzam');
  // second run refused; exact rollback
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  for (const k of ['public.search_patients_basic(text)', 'public.psychology_lookup(text)', 'public.patient_phone_peers(text,uuid)', 'public.clinic_reception_patient_lookup(uuid,text)'])
    assert.equal((await db.query(`select pg_get_functiondef('${k}'::regprocedure) d`)).rows[0].d.trim(), DEFS[k].trim(), 'rollback restores ' + k + ' byte for byte');
  await as(REC); assert.equal((await seen()).p.length, 3, 'after rollback: no branch limit again');
  await as(null);
  assert.equal((await db.query(`select count(*)::int n from pg_policy where polname = 'patients_branch_scope'`)).rows[0].n, 0);
  console.log('patients-branch-scope-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
