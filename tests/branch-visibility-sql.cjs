// ci:fast
// 20261210120000 «مين يشوف كل الفروع» (PGlite) on the LIVE bodies of public.sees_all_branches / my_branch_ids / active_branch_id /
// can_see_branch / report_gl (read 2026-12-09 through the mailbox): owner «كل واحد يشوف فرعه … الملاك والمدير المالي».
//   - before: super_admin + general_manager see all; after: super_admin + financial_manager (main or extra role) see all; the general manager,
//     the accountant and reception see their branch only (admin_branches row, else the default branch);
//   - report_gl: a scoped person asking for «all» or another branch gets only their own branch's lines; FM / SA everything; no signed-in
//     person (cron / service) unchanged;
//   - second run refused, exact rollback (GM sees all again), live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210120000_branch_visibility.sql'), RB = R('supabase/rollbacks/20261210120000_branch_visibility.rollback.sql');
const LIVE = R('tests/branch-visibility-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const SA = U(1), FM = U(2), GM = U(3), ACC = U(4), REC = U(5), ZREC = U(6), DINA = U(7);
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text, active boolean default true);
    insert into public.admins values ('${SA}','super_admin'),('${FM}','financial_manager'),('${GM}','general_manager'),('${ACC}','accountant'),('${REC}','reception'),('${ZREC}','reception'),('${DINA}','reception');
    create table public.admin_extra_roles(admin_id uuid, role text); insert into public.admin_extra_roles values ('${DINA}','financial_manager');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) or exists (select 1 from public.admin_extra_roles where admin_id = public.my_admin_id() and role = r) $$;
    create table public.branch_settings(branch_id uuid primary key, is_default boolean, sort int); insert into public.branch_settings values ('${SONO}',true,1),('${ZM}',false,2),('${GR}',false,3);
    create view clinic_finance.branch_list as select branch_id id, true active, sort from public.branch_settings;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    create table clinic_reception.journal(id uuid primary key, workspace_id uuid, finance_entry_id uuid);
    create table clinic_finance.accounts(code text primary key, name text, kind text); insert into clinic_finance.accounts values ('4111','إيراد','income'),('5201','إيجار','expense');
    create table clinic_finance.account_config(code text, parent_code text);
    create table clinic_finance.entries(id uuid primary key, source text, source_id uuid, business_date date, branch_id uuid);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    insert into clinic_finance.entries values ('${U(51)}','general_expense','${U(51)}',current_date,'${SONO}'),('${U(52)}','general_expense','${U(52)}',current_date,'${ZM}');
    insert into clinic_finance.lines values ('${U(51)}','5201',400,0),('${U(52)}','5201',250,0);`);
  for (const f of ['sees-all', 'my-branch-ids', 'active-branch', 'can-see']) await db.exec(R('tests/fixtures/branch-visibility-' + f + '-live.sql').replace(/\s*$/, ';'));
  // report_gl as it is after 20261210110000 (PR 2: the branch comes from entries.branch_id) — the order these run in
  const gl0 = R('tests/fixtures/branch-visibility-report-gl-live.sql'); assert.ok(gl0.includes('select e.id, e.business_date, w.branch_id'));
  await db.exec(gl0.replace('select e.id, e.business_date, w.branch_id', 'select e.id, e.business_date, coalesce(e.branch_id, w.branch_id) as branch_id').replace(/\s*$/, ';'));
  const as = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, p)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const seesAll = async w => (await as(w, 'select public.sees_all_branches() v'))[0].v;
  const mine = async w => (await as(w, 'select public.my_branch_ids() v'))[0].v.slice().sort();
  const gl = async (w, b) => (await as(w, 'select sum(debit)::numeric d from public.report_gl($1) where in_branch', [b]))[0].d;
  assert.equal(await seesAll(GM), true, 'before: GM sees all'); assert.equal(await seesAll(FM), false, 'before: FM scoped');
  const glBefore = await gl(null, null);
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  for (const [w, v] of [[SA, true], [FM, true], [DINA, true], [GM, false], [ACC, false], [REC, false], [ZREC, false]]) assert.equal(await seesAll(w), v, 'sees_all ' + w);
  assert.deepEqual(await mine(FM), [SONO, ZM, GR].sort()); assert.deepEqual(await mine(GM), [SONO]); assert.deepEqual(await mine(ACC), [SONO]); assert.deepEqual(await mine(ZREC), [ZM]);
  assert.equal(+await gl(FM, null), 650); assert.equal(+await gl(SA, ZM), 250);
  assert.equal(+await gl(GM, null), 400, 'GM asking «all» gets Sono only'); assert.equal(await gl(GM, ZM), null, 'GM asking Zamzam gets nothing');
  assert.equal(+await gl(ZREC, null), 250, 'a Zamzam person gets Zamzam only'); assert.equal(+await gl(ACC, SONO), 400);
  assert.equal(+await gl(null, null), +glBefore, 'no signed-in person (cron / service): unchanged');
  await db.exec(RB); assert.equal(await seesAll(GM), true, 'rollback: GM sees all again'); assert.equal(+await gl(GM, null), 650);
  assert.equal((await db.query("select to_regclass('public.branch_visibility_saved_defs') t")).rows[0].t, null);
  console.log('PASS branch visibility: sees all = super_admin + financial_manager (main or extra role); GM / accountant / reception scoped (admin_branches or Sono); report_gl scoped per person, cron unchanged; exact rollback; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
