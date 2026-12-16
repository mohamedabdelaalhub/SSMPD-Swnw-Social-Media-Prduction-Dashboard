// ci:fast
// 20261210550000 contracts per branch, step B2-2 (PGlite): the 9 definer RPCs behind the contracts screen, on their LIVE bodies (read 2026-12-10,
// md5 of each checked against the live pg_get_functiondef: tests/helpers/contracts-rpcs-branch-live-defs.json):
//   - every anchor found exactly once; second run refused; a changed body refused (nothing kept); exact rollback (9 bodies byte-identical);
//   - list_active_contracts_for_registration: reception (Sono) / owner on Sono → Sono only; owner «كل الفروع» → both; Zamzam-only → Zamzam only;
//   - delete_contracting_entity: another branch's entity → «غير موجودة» (nothing deleted); own branch → deleted;
//   - live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), crypto = require('crypto'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210550000_contracts_rpcs_branch.sql'), RB = R('supabase/rollbacks/20261210550000_contracts_rpcs_branch.rollback.sql');
const LIVE = R('tests/contracts-rpcs-branch-live-rollback.sql');
const DEFS = JSON.parse(R('tests/helpers/contracts-rpcs-branch-live-defs.json'));
const MD5 = { 'public.contracting_entities_overview_before_money_scope()': 'de6a8b29', 'public.contract_entity_financial_rows_before_money_scope(uuid)': 'c6ad9ede',
  'clinic_reception.contract_entity_financial_rows_before_reception(uuid)': 'bc4d2053', 'public.contracting_hub_rows(text,uuid)': '58f679d0', 'public.delete_contracting_entity(uuid)': '591a0d13',
  'public.contracting_contract_activate(uuid)': '34ec9d09', 'public.contracting_create_settlement_before_money_scope(uuid,date)': '835db5a5',
  'public.list_active_contracts_for_registration()': 'f75f05e1', 'public.list_contracts_for_patient_visit(uuid)': '65133464' };
assert.deepEqual(Object.keys(DEFS).sort(), Object.keys(MD5).sort(), 'the 9 live bodies');
for (const [k, v] of Object.entries(MD5)) assert.equal(crypto.createHash('md5').update(DEFS[k]).digest('hex').slice(0, 8), v, k + ': the live body (md5 from the live inventory)');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), REC = U(5), ZREC = U(6), ES = U(40), EZ = U(41), ES2 = U(42), EZ2 = U(43);
(async () => {
  const db = new PGlite();
  await db.exec(`set check_function_bodies = off; create role anon; create role authenticated; create schema clinic_reception; create schema clinic_prices;
    create table public.admins(id uuid primary key, role text); insert into public.admins values ('${SA}','super_admin'),('${REC}','reception'),('${ZREC}','reception');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_archive_access() returns boolean language sql stable as $$ select public.my_admin_id() is not null $$;
    create function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select public.my_admin_id() is not null $$;
    create function public.can_delete_contracting_entity() returns boolean language sql stable as $$ select true $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = 'super_admin') $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}','${ZM}']::uuid[]
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array['${SONO}'::uuid]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id() and branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.branch_read_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then null
      when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
      else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id()) end $$;
    create table public.contracting_entities(id uuid primary key, name text, branch_id uuid not null);
    create function public.contracting_entity_in_scope(p uuid) returns boolean language sql stable as $$ select exists (select 1 from public.contracting_entities e, (select public.branch_read_ids() ids) s where e.id = p and (s.ids is null or e.branch_id = any(s.ids))) $$;
    create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid, status text, start_date date, end_date date);
    create table public.contract_patient_links(contract_id uuid, patient_id uuid, linked_from date, linked_until date);
    create table public.patient_visits(contract_id uuid);
    create table public.contracting_settlements(id uuid, entity_id uuid); create table clinic_prices.lists(id uuid, status text);
    insert into public.contracting_entities values ('${ES}','جهة سونو','${SONO}'),('${EZ}','جهة زمزم','${ZM}'),('${ES2}','سونو ٢','${SONO}'),('${EZ2}','زمزم ٢','${ZM}');
    insert into public.contracting_entity_contracts(entity_id, status, start_date) select id, 'active', current_date - 1 from public.contracting_entities;`);
  for (const [k, d] of Object.entries(DEFS)) await db.exec(d);
  const def = async k => (await db.query(`select pg_get_functiondef('${k}'::regprocedure) d`)).rows[0].d;
  for (const k of Object.keys(DEFS)) assert.equal(await def(k), DEFS[k], k + ': stand-in body = live body');
  const as = async (id, branch) => { await db.exec(`select set_config('test.me', '${id || ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`); };
  const names = async () => (await db.query('select entity_name from public.list_active_contracts_for_registration()')).rows.map(r => r.entity_name).sort();
  const before = {}; for (const [k, id, br] of [['rec', REC], ['all', SA, null], ['sono', SA, SONO]]) { await as(id, br); before[k] = JSON.stringify(await names()); }
  await as(null); await db.exec(MIG);
  assert.equal((await db.query('select count(*)::int n from public.contracts_rpcs_branch_saved_defs')).rows[0].n, 9, '9 bodies saved');
  for (const k of Object.keys(DEFS)) assert.match(await def(k), /contracting_entity_in_scope/, k + ': patched');
  await as(REC); assert.deepEqual(await names(), ['جهة سونو', 'سونو ٢'], 'reception (Sono): Sono contracts only');
  await as(SA, SONO); assert.deepEqual(await names(), ['جهة سونو', 'سونو ٢'], 'owner on Sono: Sono only');
  await as(SA, null); assert.deepEqual(await names(), ['جهة زمزم', 'جهة سونو', 'زمزم ٢', 'سونو ٢'].sort(), 'owner «كل الفروع»: all');
  await as(ZREC); assert.deepEqual(await names(), ['جهة زمزم', 'زمزم ٢'], 'Zamzam-only: Zamzam only');
  await as(REC); await assert.rejects(db.query(`select public.delete_contracting_entity('${EZ}')`), /غير موجودة/, 'reception: a Zamzam entity cannot be deleted');
  assert.equal((await db.query(`select count(*)::int n from public.contracting_entities where id = '${EZ}'`)).rows[0].n, 1, 'still there');
  await db.exec(`delete from public.contracting_entity_contracts where entity_id = '${ES2}'`);
  assert.equal((await db.query(`select public.delete_contracting_entity('${ES2}') v`)).rows[0].v, ES2, 'reception: own-branch entity deleted');
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  for (const k of Object.keys(DEFS)) assert.equal(await def(k), DEFS[k], k + ': rollback byte-identical');
  await db.exec(DEFS['public.list_active_contracts_for_registration()'].replace("(c.start_date is null or c.start_date <= d)", "(c.start_date is null or c.start_date <= d )"));
  await assert.rejects(db.exec(MIG), /نقطة التعديل/); await db.exec('rollback');
  assert.equal((await db.query(`select to_regclass('public.contracts_rpcs_branch_saved_defs')::text t`)).rows[0].t, null, 'refused run keeps nothing');
  assert.equal(await def('public.delete_contracting_entity(uuid)'), DEFS['public.delete_contracting_entity(uuid)'], 'refused run: other bodies untouched');
  console.log('contracts-rpcs-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
