// ci:fast
// 20261210420000 «خزينة الاستقبال والحجوزات» registers per branch (PGlite) on the LIVE body of
// clinic_finance.treasury_booking_snapshot_base (read 2026-12-10 through the mailbox: tests/helpers/booking-registers-branch-live-defs.json):
//   - before: everyone gets every branch's registers (the leak the finance chat found);
//   - after: reception (Sono) gets the Sono registers only, byte-identical snapshot when every register is Sono; a Zamzam-only account
//     the Zamzam ones; the owner every branch with «كل الفروع», only the picked branch otherwise; no signed-in person unchanged;
//   - second run refused; exact rollback (body byte-identical); live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210420000_booking_registers_branch.sql'), RB = R('supabase/rollbacks/20261210420000_booking_registers_branch.rollback.sql');
const LIVE = R('tests/booking-registers-branch-live-rollback.sql');
const DEF = JSON.parse(R('tests/helpers/booking-registers-branch-live-defs.json'))['clinic_finance.treasury_booking_snapshot_base(date,date)'];
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), REC = U(5), ZREC = U(6);
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text); insert into public.admins values ('${SA}','super_admin'),('${REC}','reception'),('${ZREC}','reception');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[] when public.has_role('super_admin') then array['${SONO}','${ZM}']::uuid[]
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array['${SONO}'::uuid]) end $$;
    create function public.can_see_branch(b uuid) returns boolean language sql stable as $$ select b = any(public.my_branch_ids()) $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id() and branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function clinic_finance.booking_access(a text) returns uuid language sql stable as $$ select public.my_admin_id() $$;
    create function clinic_finance.allowed(a text) returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create function clinic_finance.advance_available(id uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create table clinic_finance.registers(id uuid primary key, name text, operation_mode text, branch_id uuid);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text, counted numeric, opened_at timestamptz);
    create table clinic_finance.advances(id uuid primary key, created_by uuid, status text, created_at timestamptz, patient_ref text, method text);
    create table clinic_finance.advance_uses(id uuid primary key, advance_id uuid, created_by uuid, status text, created_at timestamptz);
    create table public.customer_bookings(id uuid primary key, booking_request_id text, booking_reference text, customer_name text, phone text, wa_id text, doctor_name text, doctor_id text, appointment_date date, appointment_time text, status text);
    create table clinic_finance.booking_messages(id uuid primary key, booking_id uuid, version text, created_at timestamptz);
    insert into clinic_finance.registers values ('${U(10)}','خزنة الاستقبال','shared','${SONO}'),('${U(11)}','خزنة الحسابات','personal','${SONO}');`);
  await db.exec(DEF);
  const as = async (id, branch) => { await db.exec(`select set_config('test.me', '${id || ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`); };
  const snap = async () => (await db.query(`select clinic_finance.treasury_booking_snapshot_base('2026-12-01', '2026-12-10') v`)).rows[0].v;
  const regs = async () => (await snap()).registers.map(r => r.name).sort();
  // every register is Sono today → byte-identical
  await as(REC); const recBefore = JSON.stringify(await snap());
  await as(SA, null); const saBefore = JSON.stringify(await snap());
  await as(null); await db.exec(MIG);
  await as(REC); assert.equal(JSON.stringify(await snap()), recBefore, 'reception: snapshot byte-identical while every register is Sono');
  await as(SA, null); assert.equal(JSON.stringify(await snap()), saBefore, 'owner «كل الفروع»: byte-identical');
  // a Zamzam register appears
  await as(null); await db.exec(`insert into clinic_finance.registers values ('${U(12)}','خزنة زمزم','shared','${ZM}')`);
  await as(REC); assert.deepEqual(await regs(), ['خزنة الاستقبال', 'خزنة الحسابات'], 'reception: Sono registers only');
  await as(ZREC); assert.deepEqual(await regs(), ['خزنة زمزم'], 'Zamzam-only account: Zamzam registers only');
  await as(SA, null); assert.equal((await regs()).length, 3, 'owner «كل الفروع»: every register');
  await as(SA, ZM); assert.deepEqual(await regs(), ['خزنة زمزم'], 'owner with Zamzam picked: Zamzam only');
  await as(SA, SONO); assert.equal((await regs()).length, 2, 'owner with Sono picked: Sono only');
  await as(null); assert.equal((await regs()).length, 3, 'no signed-in person: unchanged');
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure) d`)).rows[0].d.trim(), DEF.trim(), 'rollback: body byte-identical');
  await as(REC); assert.equal((await regs()).length, 3, 'after rollback: every register again');
  console.log('booking-registers-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
