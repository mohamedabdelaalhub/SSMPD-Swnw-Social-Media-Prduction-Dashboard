// ci:fast
// 20261210540000 contracts per branch, step B2-1 (PGlite), owner 2026-12-10 «كل فرع لوحده … جهات التعاقد»:
//   - every existing contracting entity = Sono through the column default — no UPDATE fired (a raising BEFORE UPDATE guard proves it), every
//     other column byte-identical;
//   - restrictive RLS on contracting_entities + every contracting_* / contract_* table with a real FK to an entity / agreement / contract
//     (entity first, then agreement, then contract); a table with no such FK is left alone; a null link passes;
//   - reception (Sono) Sono only; Zamzam-only account Zamzam only; owner «كل الفروع» all, picked branch otherwise; children follow the entity;
//   - stamp: default = write branch; another branch refused; the branch never changes; second run refused; exact rollback; live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210540000_contracts_branch.sql'), RB = R('supabase/rollbacks/20261210540000_contracts_branch.rollback.sql');
const LIVE = R('tests/contracts-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), REC = U(5), ZREC = U(6);
const UID = id => id.replace(/^00000000/, '11111111');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema auth;
    create table public.admins(id uuid primary key, user_id uuid, role text);
    insert into public.admins values ('${SA}','${UID(SA)}','super_admin'),('${REC}','${UID(REC)}','reception'),('${ZREC}','${UID(ZREC)}','reception');
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text); insert into public.inventory_branches values ('${SONO}','سونو'),('${ZM}','زمزم');
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and public.has_role('super_admin') $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[]
      when public.sees_all_branches() then array['${SONO}','${ZM}']::uuid[]
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$ select coalesce(public.active_branch_id(),
      case when public.default_branch_id() = any(public.my_branch_ids()) then public.default_branch_id() end, (public.my_branch_ids())[1], public.default_branch_id()) $$;
    create function public.branch_read_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then null
      when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
      else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id()) end $$;
    create table public.contracting_entities(id uuid primary key default gen_random_uuid(), name text not null, created_at timestamptz not null default now());
    create table public.contracting_agreements(id uuid primary key default gen_random_uuid(), entity_id uuid references public.contracting_entities(id), title text);
    create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid not null references public.contracting_entities(id), status text);
    create table public.contracting_entity_contacts(id uuid primary key default gen_random_uuid(), entity_id uuid references public.contracting_entities(id), full_name text);
    create table public.contracting_activity_log(id uuid primary key default gen_random_uuid(), agreement_id uuid references public.contracting_agreements(id), entity_id uuid references public.contracting_entities(id), note text);
    create table public.contracting_agreement_versions(id uuid primary key default gen_random_uuid(), agreement_id uuid not null references public.contracting_agreements(id), v int);
    create table public.contract_patient_links(id uuid primary key default gen_random_uuid(), contract_id uuid references public.contracting_entity_contracts(id), patient_id uuid);
    create table public.contracting_partnership_settings(id int primary key, v text);
    create function public.no_update() returns trigger language plpgsql as $$ begin if current_setting('test.guard', true) = 'on' then raise exception 'an UPDATE fired'; end if; return new; end $$;
    create trigger guard before update on public.contracting_entities for each row execute function public.no_update();
    do $d$ declare t text; begin foreach t in array array['contracting_entities','contracting_agreements','contracting_entity_contracts','contracting_entity_contacts','contracting_activity_log',
      'contracting_agreement_versions','contract_patient_links','contracting_partnership_settings'] loop
      execute format('alter table public.%I enable row level security', t); execute format('create policy open on public.%I for all using (true) with check (true)', t);
      execute format('grant select, insert, update on public.%I to authenticated', t); end loop; end $d$;
    grant usage on schema public, auth to authenticated; grant select on public.admins, public.admin_branches, public.admin_active_branch, public.inventory_branches to authenticated;
    insert into public.contracting_partnership_settings values (1, 'x');
    insert into public.contracting_entities(name) select 'جهة ' || g from generate_series(1, 5) g;
    insert into public.contracting_agreements(entity_id, title) select id, 'اتفاق' from public.contracting_entities;
    insert into public.contracting_agreements(entity_id, title) values (null, 'اتفاق بدون جهة');
    insert into public.contracting_entity_contracts(entity_id, status) select id, 'active' from public.contracting_entities;
    insert into public.contracting_entity_contacts(entity_id, full_name) select id, 'مسؤول' from public.contracting_entities;
    insert into public.contracting_activity_log(entity_id, note) select id, 'حركة' from public.contracting_entities;
    insert into public.contracting_agreement_versions(agreement_id, v) select id, 1 from public.contracting_agreements;
    insert into public.contract_patient_links(contract_id) select id from public.contracting_entity_contracts;`);
  const one = async q => (await db.query(q)).rows[0];
  const sig = `select md5(string_agg(id::text || name || created_at::text, ',' order by id)) s, count(*)::int n from public.contracting_entities`;
  const before = await one(sig);
  await db.exec(`select set_config('test.guard', 'on', false)`); await db.exec(MIG); await db.exec(`select set_config('test.guard', '', false)`);
  assert.deepEqual(await one(sig), before, 'every other column byte-identical, no entity added or lost');
  assert.equal((await one(`select count(*)::int n from public.contracting_entities where branch_id = '${SONO}'`)).n, 5, 'every existing entity = Sono');
  const scoped = (await db.query(`select table_name, column_name, via from public.contracts_branch_scope_tables order by 1`)).rows.map(r => r.table_name + '.' + r.column_name + '→' + r.via);
  assert.deepEqual(scoped, ['contract_patient_links.contract_id→contracting_entity_contracts', 'contracting_activity_log.entity_id→contracting_entities',
    'contracting_agreement_versions.agreement_id→contracting_agreements', 'contracting_agreements.entity_id→contracting_entities',
    'contracting_entities.branch_id→own', 'contracting_entity_contacts.entity_id→contracting_entities', 'contracting_entity_contracts.entity_id→contracting_entities'],
    'exactly the tables with a real FK (entity first); settings left alone');
  await db.exec(`insert into public.contracting_entities(name, branch_id) values ('جهة زمزم', '${ZM}');
    insert into public.contracting_entity_contracts(entity_id, status) select id, 'active' from public.contracting_entities where branch_id = '${ZM}';
    insert into public.contracting_entity_contacts(entity_id, full_name) select id, 'مسؤول زمزم' from public.contracting_entities where branch_id = '${ZM}';
    insert into public.contracting_agreements(entity_id, title) select id, 'اتفاق زمزم' from public.contracting_entities where branch_id = '${ZM}';
    insert into public.contracting_agreement_versions(agreement_id, v) select id, 1 from public.contracting_agreements where title = 'اتفاق زمزم';
    insert into public.contract_patient_links(contract_id) select c.id from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where e.branch_id = '${ZM}';`);
  const as = async (id, branch) => { await db.exec(`reset role; select set_config('test.uid', '${id ? UID(id) : ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`);
    if (id) await db.exec('set role authenticated'); };
  const n = async t => (await one(`select count(*)::int n from public.${t}`)).n;
  const seen = async () => ({ e: await n('contracting_entities'), c: await n('contracting_entity_contracts'), k: await n('contracting_entity_contacts'),
    a: await n('contracting_agreements'), v: await n('contracting_agreement_versions'), p: await n('contract_patient_links'), s: await n('contracting_partnership_settings') });
  await as(REC); assert.deepEqual(await seen(), { e: 5, c: 5, k: 5, a: 6, v: 6, p: 5, s: 1 }, 'reception (Sono): Sono only (+ the agreement with no entity, + settings)');
  await as(ZREC); assert.deepEqual(await seen(), { e: 1, c: 1, k: 1, a: 2, v: 2, p: 1, s: 1 }, 'Zamzam-only account: Zamzam only');
  await as(SA, null); assert.deepEqual(await seen(), { e: 6, c: 6, k: 6, a: 7, v: 7, p: 6, s: 1 }, 'owner «كل الفروع»: all');
  await as(SA, ZM); assert.equal(await n('contracting_entities'), 1, 'owner with Zamzam picked: Zamzam only');
  await as(SA, SONO); assert.equal(await n('contracting_entities'), 5, 'owner with Sono picked: Sono only');
  // stamp
  await as(REC); assert.equal((await one(`insert into public.contracting_entities(name) values ('جديدة') returning branch_id`)).branch_id, SONO, 'reception: new entity → Sono');
  await assert.rejects(db.query(`insert into public.contracting_entities(name, branch_id) values ('x', '${ZM}')`), /ليس لديك صلاحية|row-level security/, 'reception cannot create a Zamzam entity');
  await as(ZREC); assert.equal((await one(`insert into public.contracting_entities(name) values ('جديدة زمزم') returning branch_id`)).branch_id, ZM, 'Zamzam-only: new entity → Zamzam');
  await as(SA, ZM); assert.equal((await one(`insert into public.contracting_entities(name) values ('جديدة من المالك') returning branch_id`)).branch_id, ZM, 'owner on Zamzam: new entity → Zamzam');
  await as(SA, null); await assert.rejects(db.query(`update public.contracting_entities set branch_id = '${ZM}' where branch_id = '${SONO}'`), /فرع جهة التعاقد مايتغيرش/);
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(`delete from public.contract_patient_links where contract_id in (select c.id from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where e.name <> all(array(select 'جهة ' || g from generate_series(1,5) g)));
    delete from public.contracting_agreement_versions where agreement_id in (select id from public.contracting_agreements where title = 'اتفاق زمزم');
    delete from public.contracting_agreements where title = 'اتفاق زمزم'; delete from public.contracting_entity_contacts where full_name = 'مسؤول زمزم';
    delete from public.contracting_entity_contracts where entity_id in (select id from public.contracting_entities where name not like 'جهة _');
    delete from public.contracting_entities where name not like 'جهة _'`);
  await db.exec(RB);
  assert.deepEqual(await one(sig), before, 'rollback leaves the entities as they were');
  assert.equal((await one(`select count(*)::int n from pg_policy where polname = 'contracts_branch_scope'`)).n, 0);
  assert.equal((await one(`select count(*)::int n from information_schema.columns where table_name = 'contracting_entities' and column_name = 'branch_id'`)).n, 0);
  console.log('contracts-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
