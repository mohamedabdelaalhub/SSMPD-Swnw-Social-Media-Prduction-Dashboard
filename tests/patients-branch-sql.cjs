// ci:fast
// 20261210400000 «أرشيف المرضى لكل فرع» step A1 (PGlite), owner 2026-12-10 «كل فرع ليه أرشيف لوحده … يتسجل من اول وجديد»:
//   - existing patients all become Sono through the column default — no UPDATE (a BEFORE UPDATE guard that raises proves it), every
//     other column byte-identical (md5 before = after), codes unchanged;
//   - a new patient with no branch → Sono, code 'P-YYYY-NNNNNN' (today's behaviour, same sequence); Zamzam → its OWN counter
//     'ZM-P-YYYY-000001', 000002… (Sono's sequence never consumed: Sono codes stay consecutive);
//   - a Sono reception account into Zamzam → refused; a Zamzam-only account with the default → its own branch (ZM code);
//   - service (no signed-in person) unrestricted; the branch never changes on update; second run refused; exact rollback.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210400000_patients_branch.sql'), RB = R('supabase/rollbacks/20261210400000_patients_branch.rollback.sql');
const LIVE = R('tests/patients-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const SA = U(1), FM = U(2), REC = U(5), ZREC = U(6);
(async () => {
  const db = new PGlite();
  const as = async who => db.exec(`select set_config('test.me', '${who || ''}', false)`);
  const one = async q => (await db.query(q)).rows[0];
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text); insert into public.admins values ('${SA}','super_admin'),('${FM}','financial_manager'),('${REC}','reception'),('${ZREC}','reception');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي - حدائق الأهرام'),('${ZM}','زمزم'),('${GR}','إدارة المجموعة');
    create table public.branch_settings(branch_id uuid primary key, doc_prefix text, is_default boolean, sort int);
    insert into public.branch_settings values ('${SONO}',null,true,1),('${ZM}','ZM',false,2),('${GR}','GR',false,3);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.doc_prefix, s.is_default, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[]
      when public.has_role('super_admin') or public.has_role('financial_manager') then (select array_agg(id order by sort) from clinic_finance.branch_list)
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create table public.branch_doc_counters(branch_id uuid, kind text, year int, last bigint, primary key (branch_id, kind, year));
    create function public.branch_doc_no(p_branch uuid, p_kind text) returns text language plpgsql as $$ declare b record; y int := extract(year from now())::int; n bigint; begin
      select * into b from clinic_finance.branch_list where id = p_branch; if b.doc_prefix is null then raise exception 'no prefix'; end if;
      insert into public.branch_doc_counters values (b.id, p_kind, y, 1) on conflict (branch_id, kind, year) do update set last = public.branch_doc_counters.last + 1 returning last into n;
      return b.doc_prefix || '-' || p_kind || '-' || y || '-' || lpad(n::text, 6, '0'); end $$;
    create sequence public.patient_code_seq;
    create table public.patients(id uuid primary key default gen_random_uuid(),
      patient_code text not null unique default ('P-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.patient_code_seq')::text, 6, '0')),
      full_name text not null, phone text, status text not null default 'active', created_at timestamptz not null default now());
    create function public.no_update_during_backfill() returns trigger language plpgsql as $$ begin if current_setting('test.guard', true) = 'on' then raise exception 'an UPDATE fired'; end if; return new; end $$;
    create trigger patients_guard before update on public.patients for each row execute function public.no_update_during_backfill();
    insert into public.patients(full_name, phone) select 'مريض ' || g, '0100000' || lpad(g::text, 4, '0') from generate_series(1, 40) g;`);
  const sig = `select md5(string_agg(id::text || patient_code || full_name || coalesce(phone, '') || status || created_at::text, ',' order by id)) s, count(*) n from public.patients`;
  const before = await one(sig);
  await db.exec(`select set_config('test.guard', 'on', false)`);
  await db.exec(MIG);
  await db.exec(`select set_config('test.guard', '', false)`);
  const after = await one(sig);
  assert.deepEqual(after, before, 'every other column byte-identical, no row added or lost');
  assert.equal((await one(`select count(*)::int n from public.patients where branch_id = '${SONO}'`)).n, 40, 'every existing patient is Sono');
  // new patients
  await as(REC);
  let r = await one(`insert into public.patients(full_name) values ('جديد سونو') returning branch_id, patient_code`);
  assert.equal(r.branch_id, SONO); assert.match(r.patient_code, /^P-\d{4}-\d{6}$/, 'Sono code unchanged');
  await assert.rejects(db.query(`insert into public.patients(full_name, branch_id) values ('x', '${ZM}')`), /ليس لديك صلاحية على هذا الفرع/, 'Sono reception cannot create a Zamzam patient');
  await as(SA);
  r = await one(`insert into public.patients(full_name, branch_id) values ('جديد زمزم', '${ZM}') returning branch_id, patient_code`);
  assert.equal(r.branch_id, ZM); assert.match(r.patient_code, /^ZM-P-\d{4}-000001$/, 'Zamzam has its OWN counter starting at 000001');
  await as(ZREC);
  r = await one(`insert into public.patients(full_name) values ('زمزم بس') returning branch_id, patient_code`);
  assert.equal(r.branch_id, ZM, 'a Zamzam-only account → Zamzam'); assert.match(r.patient_code, /^ZM-P-\d{4}-000002$/, 'Zamzam counter continues');
  // Sono's sequence is never consumed by a Zamzam patient: two Sono codes around the Zamzam inserts are consecutive
  await as(REC);
  const seqOf = c => Number(c.slice(-6));
  const s1 = (await one(`insert into public.patients(full_name) values ('سونو بعد') returning patient_code`)).patient_code;
  const s0 = (await one(`select patient_code from public.patients where full_name = 'جديد سونو'`)).patient_code;
  assert.equal(seqOf(s1), seqOf(s0) + 1, 'Sono codes consecutive (' + s0 + ' → ' + s1 + ')');
  await assert.rejects(db.query(`insert into public.patients(full_name, branch_id) values ('x', '${GR}')`), /ليس لديك صلاحية/, 'not a branch they see');
  await as('');
  r = await one(`insert into public.patients(full_name, branch_id) values ('خدمة', '${ZM}') returning branch_id`);
  assert.equal(r.branch_id, ZM, 'service unrestricted');
  // the branch never changes; other updates still work
  await as(SA);
  await assert.rejects(db.query(`update public.patients set branch_id = '${ZM}' where full_name = 'جديد سونو'`), /فرع المريض مايتغيرش/);
  await db.exec(`update public.patients set phone = '01011112222' where full_name = 'جديد سونو'`);
  assert.equal((await one(`select branch_id from public.patients where full_name = 'جديد سونو'`)).branch_id, SONO);
  // second run refused; rollback exact
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(`delete from public.patients where full_name in ('جديد سونو','جديد زمزم','زمزم بس','خدمة','سونو بعد')`);
  await db.exec(RB);
  assert.match((await one(`insert into public.patients(full_name) values ('بعد التراجع') returning patient_code`)).patient_code, /^P-\d{4}-\d{6}$/, 'rollback brings the code default back');
  await db.exec(`delete from public.patients where full_name = 'بعد التراجع'`);
  assert.deepEqual(await one(sig), before, 'rollback leaves the archive as it was');
  assert.equal((await one(`select count(*)::int n from information_schema.columns where table_name = 'patients' and column_name = 'branch_id'`)).n, 0);
  assert.equal((await one(`select count(*)::int n from pg_proc where proname = 'patients_branch_stamp'`)).n, 0);
  assert.equal((await one(`select count(*)::int n from pg_class where relname = 'patients_branch_saved'`)).n, 0);
  console.log('patients-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
