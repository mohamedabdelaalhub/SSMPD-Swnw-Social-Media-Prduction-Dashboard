// ci:fast
// 20270103520000 — a person locked to branches reads only their branches in «التقارير» (PGlite, the real bodies on main):
//   - four people: all branches, the main branch, another branch, and two branches; plus a temporary extra branch made in the test
//   - no branch asked for = own branch; outside = refused; the owner's answers do not change; no totals of other branches in the income statement
//   - every report a signed-in person can call with a branch passes the gate; a changed function stops the file; exact rollback
const fs = require('node:fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20270103520000_reports_branch_lock.sql'), RB = R('supabase/rollbacks/20270103520000_reports_branch_lock.rollback.sql');
const LIVES = ['', '-2', '-3'].map(n => R('tests/reports-branch-lock' + n + '-live-rollback.sql'));
const cut = s => s.slice(s.indexOf('-- >>> body >>>'), s.indexOf('-- <<< body <<<'));
for (const l of LIVES) { assert.equal(cut(l), cut(MIG), 'each live dry-run carries the exact body'); assert.match(l.trim(), /\nrollback;$/); assert.ok(!/^commit;/m.test(l)); assert.match(l, /entity_id/); }
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const B = { main: U(901), other: U(902), extra: U(903) }, P = { owner: U(1), main: U(2), other: U(3), two: U(4) };
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_reception; create schema clinic_finance; create schema clinic_people;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true, created_at timestamptz default now());
    create table public.branch_settings(branch_id uuid, is_default boolean, sort int);
    create view clinic_finance.branch_list as select b.id, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create table public.admins(id uuid primary key, role text, name text);
    create table public.admin_branches(admin_id uuid, branch_id uuid); create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function public.is_super() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create function public.lead_counts_booked(p uuid) returns boolean language sql stable as $$ select false $$;
    create function public.report_allowed(p text) returns boolean language sql stable as $$ select true $$;
    create function public.report_require(p text) returns void language sql stable as $$ select $$;
    create table public.report_registry(code text, title text, area text, sort int, sensitive boolean, active boolean); insert into public.report_registry values ('branch_pnl', 'x', 'statements', 1, false, true);
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    create table clinic_reception.journal(id uuid primary key, workspace_id uuid, finance_entry_id uuid);
    create table clinic_finance.accounts(code text primary key, name text, kind text); insert into clinic_finance.accounts values ('1111','c','asset'),('1210','d','asset'),('2141','t','liability'),('4111','i','income'),('5211','e','expense');
    create table clinic_finance.account_config(code text, parent_code text); create table clinic_finance.tax_types(name text, liability_account text);
    create table clinic_finance.entries(id uuid primary key, source text, source_id uuid, business_date date, branch_id uuid);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table public.leads(id uuid primary key default gen_random_uuid(), source text, assigned_to uuid, current_status text, received_at timestamptz, branch_id uuid);
    create table public.lead_attempts(lead_id uuid, attempt_date timestamptz);
    create table public.inventory_locations(id uuid primary key, name text, kind text, branch_id uuid);
    insert into public.admins(id, role) values ('${P.owner}','super_admin'),('${P.main}','general_manager'),('${P.other}','accountant'),('${P.two}','accountant');
    insert into public.inventory_branches(id, name) values ('${B.main}','MAIN'),('${B.other}','OTHER'),('${B.extra}','EXTRA');
    insert into public.branch_settings values ('${B.main}',true,1),('${B.other}',false,2),('${B.extra}',false,3);
    insert into public.admin_branches values ('${P.other}','${B.other}'),('${P.two}','${B.other}'),('${P.two}','${B.extra}');
    insert into public.inventory_locations values ('${U(20)}','CENTRAL','central',null),('${U(21)}','S1','substore','${B.main}'),('${U(22)}','S2','substore','${B.other}');`);
  let n = 100; // each branch has its own power of ten, so any mix shows
  for (const [id, v] of [[B.main, 1], [B.other, 10], [B.extra, 100]]) {
    for (const [d, c] of [['5211', '1111'], ['1111', '4111'], ['1210', '2141']]) { const e = U(n++), a = c === '4111' ? v * 3 : v;
      await db.exec(`insert into clinic_finance.entries values ('${e}','general_expense','${e}',current_date,'${id}'); insert into clinic_finance.lines values ('${e}','${d}',${a},0),('${e}','${c}',0,${a});`); }
    for (let i = 0; i < v; i++) await db.exec(`insert into public.leads(source, received_at, branch_id, current_status) values ('phone', now() - interval '1 hour', '${id}', 'new')`);
  }
  await db.exec('set check_function_bodies = off;' + R('tests/fixtures/reports-branch-lock-functions-main.sql'));
  const as = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); return (await db.query(sql, p)).rows[0].v; };
  const pnl = (w, b) => as(w, 'select public.report_branch_pnl(current_date - 3, current_date, $1) v', [b]);
  const asOf = (w, f, b) => as(w, `select public.${f}($1) v`.replace('($1)', f === 'report_balance_sheet' ? '(current_date, $1)' : '(current_date - 3, current_date, $1)'), [b]);
  const all = async () => { const o = {}; for (const w of [P.owner, null]) for (const b of [null, B.main, B.other, B.extra]) for (const f of ['report_branch_pnl', 'report_balance_sheet', 'report_fixed_assets', 'report_tax_position', 'report_gna_expenses', 'report_lead_response'])
    o[[w, b, f]] = await asOf(w, f, b); return JSON.stringify(o); };
  const text = async () => (await db.query("select proname, md5(pg_get_functiondef(oid)) m from pg_proc where pronamespace = 'public'::regnamespace order by oid::regprocedure::text")).rows;
  const before = await all(), textBefore = await text();
  // before
  assert.equal(+(await pnl(P.other, B.other)).unallocated.revenue, 303);
  assert.equal(+(await asOf(P.other, 'report_tax_position', B.other)).totals.payable, 111); assert.equal(+(await asOf(P.other, 'report_lead_response', null)).totals.leads, 111);
  assert.equal((await as(P.other, 'select public.report_catalog() v')).branches.length, 3);

  // a changed function stops the file
  const gna = (await db.query("select pg_get_functiondef('public.report_gna_expenses(date,date,uuid)'::regprocedure) d")).rows[0].d;
  await db.exec(gna.replace("perform public.report_require('gna_expenses');", "perform public.report_require('gna_expenses'); -- x"));
  await assert.rejects(() => db.exec(MIG), /report_gna_expenses.*مختلف عن المتوقع/); await db.exec('rollback'); await db.exec(gna);
  // the three live dry-run files run as they are, on these stand-ins: no FAIL, nothing stays
  await db.exec(`create schema if not exists auth; create table auth.users(id uuid, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    alter table public.admins alter column id set default gen_random_uuid(), add column user_id uuid, add column email text, add column active boolean default true; alter table public.branch_settings add column kind text; create table if not exists public.report_access(report_code text, admin_id uuid, unique(report_code, admin_id));`);
  const mine = (await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d, kept = await text();
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$");
  for (const [i, l] of LIVES.entries()) {
    const rows = (await db.exec(l)).filter(z => z.fields.some(c => c.name === 'result')).pop().rows; if (process.env.SHOW) console.log(rows.map(z => z.result + ' ' + z.line).join('\n'));
    // the third asks every report there is; the stand-in has the tables of six of them, so only those six are judged here. On the server all of them are
    const six = /report_(branch_pnl|balance_sheet|fixed_assets|tax_position|gna_expenses|lead_response) /; assert.deepEqual(rows.filter(z => z.result === 'FAIL' && (i < 2 || six.test(z.line + ' '))), [], 'live file ' + (i + 1));
    if (i < 2) assert.equal(rows.filter(z => z.result === 'PASS').length, 1); assert.ok(rows.some(z => /^RESULT: /.test(z.line)), 'live file ' + (i + 1) + ' reached its end');
  }
  await db.exec(mine); assert.deepEqual(await text(), kept, 'the live files keep nothing');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  assert.equal(await all(), before, 'whoever sees all branches, and a job with no person: identical');
  const open = (await db.query(`select proname from pg_proc where pronamespace = 'public'::regnamespace and proname like 'report\\_%' and 'p_branch' = any(proargnames) and prolang = (select oid from pg_language where lanname = 'plpgsql')
    and proname <> 'report_branch_for' and prosrc !~ '^[^;]*(;[^;]*)?;?\\s*begin\\n  p_branch := public\\.report_branch_for\\(p_branch\\);' and prosrc !~ '\\n\\s*begin\\n  p_branch := public\\.report_branch_for\\(p_branch\\);'`)).rows;
  assert.deepEqual(open, [], 'every report passes the gate'); assert.ok(textBefore.length > 55);
  const money = { [B.main]: 1, [B.other]: 10, [B.extra]: 100 };
  for (const [w, own] of [[P.main, [B.main]], [P.other, [B.other]], [P.two, [B.other, B.extra]]]) {
    const cat = await as(w, 'select public.report_catalog() v'); assert.deepEqual(cat.branches.map(b => b.id).sort(), [...own].sort()); assert.equal(cat.branch_locked, true); assert.equal(cat.branch_id, own[0]);
    for (const b of Object.values(B)) for (const f of ['report_branch_pnl', 'report_balance_sheet', 'report_fixed_assets', 'report_tax_position', 'report_gna_expenses', 'report_lead_response']) {
      if (!own.includes(b)) { await assert.rejects(() => asOf(w, f, b), /هذا التقرير متاح لفرعك فقط/, f); continue; }
      const r = await asOf(w, f, b), v = money[b];
      if (f === 'report_branch_pnl') { assert.equal(+r.totals.revenue, 3 * v); assert.equal(+r.totals.gna, v); assert.equal(r.unallocated, null, 'nothing about the other branches'); }
      if (f === 'report_balance_sheet') { assert.equal(+r.totals.assets, 3 * v); assert.equal(+r.totals.difference, 0, 'one branch still balances'); assert.equal(r.scope, 'branch'); }
      if (f === 'report_fixed_assets') assert.equal(+r.totals.cost, v); if (f === 'report_tax_position') assert.equal(+r.totals.payable, v);
      if (f === 'report_gna_expenses') assert.equal(+r.totals.current, v); if (f === 'report_lead_response') assert.equal(+r.totals.leads, v);
      if (b === own[0]) assert.deepEqual(await asOf(w, f, null), r, 'no branch asked for = own branch');
    }
  }
  assert.equal((await as(P.owner, 'select public.report_catalog() v')).branch_locked, false);
  // the picked branch of a person with two
  await db.exec(`insert into public.admin_active_branch values ('${P.two}','${B.extra}')`);
  assert.equal(+(await pnl(P.two, null)).totals.revenue, 300); assert.equal((await as(P.two, 'select public.report_catalog() v')).branch_id, B.extra);
  // a pick left from a branch they no longer have does not open it
  await db.exec(`update public.admin_active_branch set branch_id = '${B.main}'`); assert.equal(+(await pnl(P.two, null)).totals.revenue, 30);
  // the central store has no branch: it stays with the people of the main branch
  const stores = (w, b) => as(w, "select string_agg(location, ',' order by location) v from public.report_locations_for($1)", [b]);
  assert.equal(await stores(P.main, B.main), 'CENTRAL,S1'); assert.equal(await stores(P.other, B.other), 'S2'); assert.equal(await stores(P.owner, B.main), 'S1'); assert.equal(await stores(P.owner, null), 'CENTRAL,S1,S2');
  // the ledger works the person out once, not per line
  const src = (await db.query("select prosrc from pg_proc where proname = 'report_gl'")).rows[0].prosrc; assert.match(src, /\(select public\.sees_all_branches\(\)\)/); assert.ok(!/ any\(public\.my_branch_ids\(\)\)/.test(src));
  assert.equal((await db.query("select has_function_privilege('authenticated', 'public.report_branch_for(uuid)', 'execute') p")).rows[0].p, false);

  await db.exec(RB); assert.deepEqual(await text(), textBefore, 'exact rollback'); assert.equal(await all(), before);
  assert.equal((await db.query("select to_regclass('public.reports_branch_lock_saved_defs') t")).rows[0].t, null);
  console.log('PASS reports branch lock: one, another and two branches plus a temporary one; outside refused; owner identical; guard and exact rollback');
})().catch(e => { console.error(e); process.exit(1); });
