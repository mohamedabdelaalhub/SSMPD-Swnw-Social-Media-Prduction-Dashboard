// ci:fast
// 20261210100000 «ترقيم المستندات بالفرع» (PGlite) on the LIVE bodies (read 2026-12-09 through the mailbox): payment_numbering,
// invoice_print_before_referrer, next_doc_no, branch_doc_no — over stand-ins of the tables they touch.
//   - Sono (default branch) and the trial workspaces (no branch): numbers byte-identical to before — same counter, «RC-2026-000204» after
//     «RC-2026-000203», «T-RC-…», «INV-…», «T-INV-…»;
//   - a Zamzam workspace (doc_prefix ZM): «ZM-RC-<year>-000001», «ZM-INV-<year>-000001», its own counter; Sono's counter untouched;
//   - a branch with no finance setup is refused (no silent Sono number); the rest of both bodies is unchanged (only the anchor line);
//   - a second run is refused; the rollback restores the exact bodies; the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210100000_branch_doc_numbering.sql'), RB = R('supabase/rollbacks/20261210100000_branch_doc_numbering.rollback.sql');
const LIVE = R('tests/branch-doc-numbering-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', KZ = U(77);
const WS = U(10), WT = U(11), WZ = U(12), WK = U(13), Y = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }).slice(0, 4);
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, name text); insert into public.admins values ('${U(1)}', 'موظف تجربة 1');
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي',true),('${ZM}','زمزم',true),('${KZ}','فرع بدون حسابات',true);
    create table public.branch_settings(branch_id uuid primary key, kind text default 'branch', license_label text default '', doc_prefix text, is_default boolean default false, sort int default 50);
    insert into public.branch_settings values ('${SONO}','branch','',null,true,1),('${ZM}','branch','','ZM',false,2);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.kind, s.license_label, s.doc_prefix, s.is_default, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.branch_doc_counters(branch_id uuid, kind text, year int, last bigint, primary key (branch_id, kind, year));
    create table clinic_reception.doc_counters(kind text, year int, last bigint, primary key (kind, year));
    insert into clinic_reception.doc_counters values ('RC', ${Y}, 203), ('INV', ${Y}, 8);
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    insert into clinic_reception.workspaces values ('${WS}','live','${SONO}'),('${WT}','trial',null),('${WZ}','live','${ZM}'),('${WK}','live','${KZ}');
    create table clinic_reception.payment_proofs(id uuid default gen_random_uuid(), workspace_id uuid, admin_id uuid, reference text, payment_id uuid, created_at timestamptz default now(), path text);
    create table clinic_reception.payments(id uuid primary key default gen_random_uuid(), workspace_id uuid, receipt_no text unique, method text default 'cash', proof_path text, reference text default '',
      created_by uuid, amount numeric default 100, note text, created_at timestamptz default now());
    create table clinic_reception.patients(id uuid primary key, name text, file_no text, phone text); insert into clinic_reception.patients values ('${U(31)}','مريض تجربة 1','F-1','0100');
    create table clinic_reception.visits(id uuid primary key, workspace_id uuid, patient_id uuid, invoice_no text unique, opened_at timestamptz default now());
    create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(), visit_id uuid, created_at timestamptz default now(), invoice_no bigint generated always as identity, description text, amount numeric, payer_amount numeric default 0, order_id uuid);
    create table clinic_reception.orders(id uuid primary key, price numeric, quantity numeric, discount numeric, snapshot jsonb, provider_id uuid);
    create table clinic_reception.providers(id uuid primary key, name text, department text);
    create table clinic_reception.allocations(payment_id uuid, invoice_id uuid, amount numeric);
    create function clinic_reception.access(p uuid, a text) returns uuid language sql as $$ select '${U(1)}'::uuid $$;
    create function clinic_reception.due(p uuid) returns numeric language sql as $$ select 0::numeric $$;`);
  for (const f of ['next-doc-no', 'branch-doc-no', 'payment-numbering', 'invoice-print']) await db.exec(R('tests/fixtures/branch-numbering-' + f + '-live.sql').replace(/\s*$/, ';'));
  await db.exec(`create trigger payment_numbering before insert on clinic_reception.payments for each row execute function clinic_reception.payment_numbering();`);
  for (const [v, w] of [[U(41), WS], [U(42), WT], [U(43), WZ], [U(44), WZ], [U(45), WK]]) { await db.query('insert into clinic_reception.visits(id, workspace_id, patient_id) values ($1,$2,$3)', [v, w, U(31)]); await db.query("insert into clinic_reception.invoices(visit_id, description, amount) values ($1, 'كشف', 300)", [v]); }
  const defs = async () => (await db.query(`select pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure) p, pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure) i`)).rows[0];
  const pay = async ws => (await db.query("insert into clinic_reception.payments(workspace_id, created_by) values ($1, $2) returning receipt_no", [ws, U(1)])).rows[0].receipt_no;
  const print = async (ws, v) => (await db.query('select clinic_reception.invoice_print_before_referrer($1,$2) r', [ws, v])).rows[0].r.invoice_no;
  // before: what Sono gets today
  const before = await defs();
  assert.equal(await pay(WS), `RC-${Y}-000204`); assert.equal(await pay(WT), `T-RC-${Y}-000001`); assert.equal(await pay(WZ), `RC-${Y}-000205`, 'today Zamzam would continue Sono');
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await defs();
  assert.equal(after.p.replace(/public\.branch_doc_no\(\(select w\.branch_id from clinic_reception\.workspaces w where w\.id = new\.workspace_id\), /, 'clinic_reception.next_doc_no('), before.p, 'payment_numbering: only the numbering call changed');
  assert.equal(after.i.replace(/public\.branch_doc_no\(\(select w\.branch_id from clinic_reception\.workspaces w where w\.id = p_workspace\), /, 'clinic_reception.next_doc_no('), before.i, 'invoice print: only the numbering call changed');
  // Sono / trial byte-identical, same counters
  assert.equal(await pay(WS), `RC-${Y}-000206`); assert.equal(await pay(WT), `T-RC-${Y}-000002`);
  assert.equal(await print(WS, U(41)), `INV-${Y}-000009`); assert.equal(await print(WT, U(42)), `T-INV-${Y}-000001`);
  assert.equal(await print(WS, U(41)), `INV-${Y}-000009`, 'a reprint keeps its number');
  // Zamzam: its own counter and prefix
  assert.equal(await pay(WZ), `ZM-RC-${Y}-000001`); assert.equal(await pay(WZ), `ZM-RC-${Y}-000002`);
  assert.equal(await print(WZ, U(43)), `ZM-INV-${Y}-000001`); assert.equal(await print(WZ, U(44)), `ZM-INV-${Y}-000002`);
  assert.equal(await pay(WS), `RC-${Y}-000207`, 'Sono counter not touched by Zamzam');
  assert.deepEqual((await db.query("select kind, last from public.branch_doc_counters order by kind")).rows.map(r => [r.kind, +r.last]), [['INV', 2], ['RC', 2]]);
  // a branch without finance setup: refused, never a Sono number
  await assert.rejects(() => pay(WK), /الفرع غير موجود/); await assert.rejects(() => print(WK, U(45)), /الفرع غير موجود/);
  // rollback: exact bodies, Sono continues, Zamzam back on the old path
  await db.exec(RB); const back = await defs(); assert.equal(back.p, before.p); assert.equal(back.i, before.i);
  assert.equal(await pay(WS), `RC-${Y}-000208`);
  assert.equal((await db.query("select to_regclass('clinic_reception.branch_numbering_saved_defs') t")).rows[0].t, null);
  console.log('PASS branch doc numbering: Sono / trial byte-identical (RC / T-RC / INV / T-INV on the same counters), Zamzam ZM-RC / ZM-INV on its own yearly counter, unknown branch refused, only the call line changed, exact rollback, live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
