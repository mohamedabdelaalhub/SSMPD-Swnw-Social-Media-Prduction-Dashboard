// ci:fast
// 20261210130000 «خزينة رئيسية لكل فرع» (PGlite) on the LIVE bodies of the 15 functions it patches (read 2026-12-10 through the mailbox,
// tests/fixtures/branch-main-treasury-functions-live.sql), owner 2026-12-04 «كل فرع ليه خزنته الرئيسية»:
//   - before: a second (Zamzam) main breaks the handover screen (scalar subquery → «more than one row»);
//   - after: the handover screen, main count status, open drawers and the main balance give the main of the person's branch — Sono for
//     everyone today (no branch rows / no selection / cron), Zamzam for a Zamzam person or an FM who picked Zamzam;
//   - the end-of-shift handover target, the «open main shift» lookups (month-end, partner, drawer float, expense claims) are filtered on
//     the branch (exact text);
//   - registers: explicit branch wins over the selector; a sub-register on another branch than its main is refused (insert and update);
//   - second run refused, exact rollback, refused rollback with two mains, live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210130000_branch_main_treasury.sql'), RB = R('supabase/rollbacks/20261210130000_branch_main_treasury.rollback.sql');
const LIVE = R('tests/branch-main-treasury-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const FX = R('tests/fixtures/branch-main-treasury-functions-live.sql').split('\n-- ---\n');
assert.equal(FX.length, 15);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const FM = U(1), SREC = U(2), ZREC = U(3), SMAIN = U(11), ZMAIN = U(12);
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true);
    insert into public.admins values ('${FM}','financial_manager','مدير مالي تجربة'),('${SREC}','reception','استقبال سونو تجربة'),('${ZREC}','reception','استقبال زمزم تجربة');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    -- same resolution order as the live public.write_branch_id (selection → default when allowed → first allowed → default)
    create function public.write_branch_id() returns uuid language sql stable as $$
      select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id()),
                      (select branch_id from public.admin_branches where admin_id = public.my_admin_id() limit 1), public.default_branch_id()) $$;
    create table clinic_finance.accounts(code text primary key, name text, kind text);
    create table clinic_finance.account_config(code text primary key, parent_code text, is_system boolean default false, active boolean default true, archived boolean default false, is_postable boolean default true);
    insert into clinic_finance.accounts values ('0102010101','الخزينة الرئيسية','asset'),('0102010203','الخزينة الرئيسية — زمزم','asset'),('0102010204','تحصيل زمزم','asset'),('0102010205','تحصيل سونو','asset');
    insert into clinic_finance.account_config(code, parent_code) values ('0102010101','01020102'),('0102010203','01020102'),('0102010204','01020102'),('0102010205','01020102');
    create table clinic_finance.cash_accounts(code text primary key);
    create table clinic_finance.registers(id uuid primary key default gen_random_uuid(), name text not null, petty_limit numeric not null default 0, created_by uuid not null default '${FM}',
      created_at timestamptz not null default now(), operation_mode text not null default 'both', treasury_kind text not null default 'unconfigured', account_code text, assigned_to uuid,
      parent_register_id uuid, revision int not null default 1, responsible_role text, notes text not null default '', branch_id uuid not null);
    create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(), register_id uuid, cashier_id uuid, status text default 'open', opened_at timestamptz default now(),
      ended_at timestamptz, closed_at timestamptz, counted numeric, reviewed_by uuid, is_main boolean default false, end_counted numeric, end_expected numeric, branch_id uuid not null);
    create table clinic_finance.treasury_transfers(id uuid primary key default gen_random_uuid(), from_shift uuid, to_register uuid, amount numeric, status text, reference text, created_by uuid, created_at timestamptz default now(), branch_id uuid);
    create table clinic_finance.entries(id uuid primary key, shift_id uuid, created_at timestamptz, description text, event_no bigint, branch_id uuid);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0, branch_id uuid);
    create table clinic_finance.invoices(id uuid primary key, branch_id uuid);
    create function clinic_finance.require_access(text) returns uuid language sql stable as $$ select public.my_admin_id() $$;
    create function clinic_finance.allowed(text) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.main_custodian() returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.shift_cash(uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create function clinic_finance.treasury_balance(uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create function clinic_finance.is_cash_account(text) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.treasury_booking_snapshot_base(date, date) returns jsonb language sql stable as $$ select '{"shifts":[],"registers":[]}'::jsonb $$;
    set check_function_bodies = off;`);
  for (const f of FX) await db.exec(f);
  await db.exec(`create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.registers for each row execute function clinic_finance.stamp_branch();
    create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.shifts for each row execute function clinic_finance.stamp_branch();
    create trigger treasury_register_guard before insert or update on clinic_finance.registers for each row execute function clinic_finance.register_guard();
    create unique index treasury_one_main on clinic_finance.registers(branch_id) where treasury_kind = 'main';
    insert into clinic_finance.registers(id, name, treasury_kind, account_code, created_at, branch_id) values ('${SMAIN}','الخزينة الرئيسية','main','0102010101', now() - interval '60 days', '${SONO}');`);
  const as = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, p)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const view = async who => {
    const [h] = await as(who, "select clinic_finance.handover_booking_base(current_date, current_date)->'treasury_main'->>'id' v");
    const [c] = await as(who, "select public.clinic_finance_main_count_status()->>'register_id' v");
    const [o] = await as(who, "select public.clinic_finance_open_drawers()->'main_register'->>'id' v");
    const [b] = await as(who, "select clinic_finance.main_treasury_balance_pre_names()->>'register_id' v");
    return [h.v, c.v, o.v, b.v];
  };
  const before1 = await view(SREC);
  assert.deepEqual(before1, [SMAIN, SMAIN, SMAIN, SMAIN], 'one main: everyone gets Sono');
  // Zamzam main, given its branch explicitly (the data script does the same)
  await db.exec(`insert into clinic_finance.registers(id, name, treasury_kind, account_code, branch_id) values ('${ZMAIN}','الخزينة الرئيسية — زمزم','main','0102010203','${ZM}')`);
  assert.equal((await db.query(`select branch_id from clinic_finance.registers where id = '${ZMAIN}'`)).rows[0].branch_id, ZM, 'explicit branch wins');
  await assert.rejects(() => as(SREC, "select clinic_finance.handover_booking_base(current_date, current_date)"), /more than one row/, 'before: a second main breaks the handover screen');
  await assert.rejects(() => db.exec(RB), /الملف ده مش متطبق/); await db.exec('rollback');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  assert.deepEqual(await view(SREC), before1, 'Sono person: Sono main, as before');
  assert.deepEqual(await view(null), before1, 'no signed-in person (cron / service): Sono main');
  assert.deepEqual(await view(FM), before1, 'FM on «all branches»: Sono main');
  assert.deepEqual(await view(ZREC), [ZMAIN, ZMAIN, ZMAIN, ZMAIN], 'Zamzam person: Zamzam main');
  await db.exec(`insert into public.admin_active_branch values ('${FM}','${ZM}')`);
  assert.deepEqual(await view(FM), [ZMAIN, ZMAIN, ZMAIN, ZMAIN], 'FM who picked Zamzam: Zamzam main');
  await db.exec(`delete from public.admin_active_branch`);
  // the other lookups: exact branch filter text
  const def = async f => (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d;
  assert.ok((await def('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)')).includes("where treasury_kind='main' and id<>s.register_id and branch_id=s.branch_id;"), 'handover target = main of the shift branch');
  for (const [f, n] of [['clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', 2], ['public.clinic_finance_month_end(text,jsonb)', 1], ['public.clinic_finance_partner(text,jsonb)', 1], ['public.clinic_finance_drawer_float(text,jsonb,uuid)', 1]]) {
    const d = await def(f); assert.equal(d.split("r.treasury_kind = 'main' and r.branch_id = public.write_branch_id() and s.status = 'open'").length - 1, n, f);
    assert.ok(!/r\.treasury_kind = 'main' and s\.status = 'open'/.test(d), f + ': no unfiltered lookup left');
  }
  assert.ok((await def('public.clinic_finance_expenses_claims(text,jsonb)')).includes("rg.treasury_kind = 'main' and rg.branch_id = public.write_branch_id() and s.status = 'open'"));
  assert.ok((await def('public.clinic_finance_main_custody(text,jsonb,uuid)')).includes("where treasury_kind = 'main' and branch_id = public.write_branch_id() order by created_at limit 1"));
  assert.ok((await def('public.clinic_finance_main_count(jsonb,text,uuid)')).includes("where treasury_kind = 'main' and branch_id = public.write_branch_id() order by created_at limit 1"));
  assert.ok((await def('clinic_finance.handover_snapshot_base(date,date,integer)')).includes("where treasury_kind='main' and branch_id=public.write_branch_id()),'treasury_transfers'"));
  // registers: a sub-register follows its main; another branch is refused (insert with explicit branch, later parent change)
  await db.exec(`insert into clinic_finance.registers(id, name, treasury_kind, account_code, assigned_to, parent_register_id) values ('${U(21)}','تحصيل زمزم','collection','0102010204','${ZREC}','${ZMAIN}')`);
  assert.equal((await db.query(`select branch_id from clinic_finance.registers where id = '${U(21)}'`)).rows[0].branch_id, ZM, 'sub-register takes its main branch');
  await assert.rejects(() => db.exec(`insert into clinic_finance.registers(name, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values ('غلط','collection','0102010205','${SREC}','${ZMAIN}','${SONO}')`), /الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع/);
  await assert.rejects(() => db.exec(`update clinic_finance.registers set parent_register_id = '${SMAIN}' where id = '${U(21)}'`), /الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع/);
  await db.exec(`insert into clinic_finance.registers(id, name, treasury_kind, account_code, assigned_to, parent_register_id) values ('${U(22)}','تحصيل سونو','collection','0102010205','${SREC}','${SMAIN}')`);
  assert.equal((await db.query(`select branch_id from clinic_finance.registers where id = '${U(22)}'`)).rows[0].branch_id, SONO, 'Sono sub-register unchanged');
  // rollback refused while two mains exist, exact once only one
  await assert.rejects(() => db.exec(RB), /فيه أكتر من خزينة رئيسية/); await db.exec('rollback');
  await db.exec(`delete from clinic_finance.registers where id in ('${U(21)}','${ZMAIN}')`);
  await db.exec(RB);
  for (const [i, f] of FX.entries()) {
    const name = f.match(/CREATE OR REPLACE FUNCTION ([\w.]+)\(/)[1], sig = (await db.query(`select p.oid::regprocedure::text s from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = $1`, [name])).rows[0].s;
    assert.equal((await def(sig)).trim(), f.replace(/^(--[^\n]*\n)+/, '').trim().replace(/;$/, ''), 'rollback exact: ' + name + ' #' + i);
  }
  assert.equal((await db.query("select to_regclass('clinic_finance.branch_main_saved_defs') t")).rows[0].t, null);
  // the data script (scripts/sql/zamzam-main-treasury-2026-12-10.sql): refused without the migration; with it → one Zamzam main, explicit
  // branch, own account under 01020102, audit; second run writes nothing. Its last line ROLLBACK → COMMIT the way main applies it.
  const SCRIPT = R('scripts/sql/zamzam-main-treasury-2026-12-10.sql');
  assert.match(SCRIPT.trim(), /rollback;$/); const APPLY = SCRIPT.replace(/rollback;\s*$/, 'commit;');
  await db.exec(`insert into public.admins values ('bd5a528f-af8d-4ada-afe9-ce64e68b1d92','super_admin','المالك تجربة');
    insert into clinic_finance.account_config(code, parent_code, is_postable) values ('01020102','010201',false);
    create table public.branch_names(id uuid primary key, name text); insert into public.branch_names values ('${SONO}','الفرع الرئيسي - حدائق الأهرام'),('${ZM}','زمزم');
    create view clinic_finance.branch_list as select id, name as name_ar, true as active from public.branch_names;
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);`);
  await assert.rejects(() => db.exec(APPLY), /طبّق migration 20261210130000_branch_main_treasury الأول/); await db.exec('rollback');
  await db.exec(MIG);
  const dry = await db.exec(SCRIPT); assert.equal((await db.query(`select count(*)::int n from clinic_finance.registers where branch_id = '${ZM}' and treasury_kind = 'main'`)).rows[0].n, 0, 'dry-run keeps nothing');
  const check = dry.find(x => x.rows && x.rows[0] && x.rows[0].step === 'check').rows[0];
  assert.deepEqual([check.zamzam_has_one_main, check.sono_main_unchanged, check.own_account, check.handover_screen_works], [true, true, true, true], 'dry-run checks');
  await db.exec(APPLY);
  const z = (await db.query(`select r.*, c.parent_code from clinic_finance.registers r join clinic_finance.account_config c on c.code = r.account_code where r.branch_id = '${ZM}' and r.treasury_kind = 'main'`)).rows;
  assert.equal(z.length, 1); assert.equal(z[0].name, 'الخزينة الرئيسية — زمزم'); assert.equal(z[0].parent_code, '01020102'); assert.equal(z[0].responsible_role, 'financial_manager');
  assert.equal(+z[0].petty_limit, 10000); assert.equal(z[0].parent_register_id, null);
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.audit where action = 'register_created_branch_main' and entity_id = '${z[0].id}'`)).rows[0].n, 1);
  assert.deepEqual(await view(SREC), before1, 'after the script: Sono people still get Sono main');
  assert.deepEqual(await view(ZREC), [z[0].id, z[0].id, z[0].id, z[0].id], 'after the script: Zamzam people get Zamzam main');
  await db.exec(APPLY); assert.equal((await db.query(`select count(*)::int n from clinic_finance.registers where treasury_kind = 'main'`)).rows[0].n, 2, 'second run writes nothing');
  console.log('PASS branch main treasury: second main broke the handover screen before; after, every main lookup = the main of the person / shift branch (Sono for everyone today, cron too), Zamzam for a Zamzam person or an FM on Zamzam; sub-register on another branch refused (insert + update); rollback refused with two mains, exact otherwise; data script refused before the migration, one Zamzam main after (explicit branch, own account, audit), idempotent; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
