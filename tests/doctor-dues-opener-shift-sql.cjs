// ci:fast
// 20261219300000 «حساب الطبيب» by the LEDGER day (owner 2026-12-19 «مشّيها بيوم الوصول زي الدفاتر»). PGlite with stubs of the live objects
// (check_function_bodies on); the real 20261207740000 applied first and the real clinic_finance.work_day copied from 20261214240000.
// Mirrors the live RX-424 / RX-425 seen by Main 10 on 2026-12-19: before = 12-13 under the latest-opened drawer (Mariam); after = the
// arrival day 12-10 under the visit opener's 12-10 shift, «arrived_day / done_day» added; RX-425 (same day, executor's shift) unchanged;
// a case on a pending payout unchanged; beyond max_back_days → the done day, labelled executor → opener → main → latest; no visit /
// finance invoice unchanged; the public answer keeps every amount; grants closed; the 3-argument workday_rx_shift untouched; re-run
// refused; the whole live dry-run file runs here (every check true, nothing kept); rollback restores every previous answer exactly.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const BASE = fs.readFileSync('supabase/migrations/20261207740000_doctor_account_workday.sql', 'utf8');
const BD = fs.readFileSync('supabase/migrations/20261214240000_business_date.sql', 'utf8');
const WORK_DAY = BD.slice(BD.indexOf('create function clinic_finance.work_day('), BD.indexOf('$$;', BD.indexOf('create function clinic_finance.work_day(')) + 3);
const MIG = fs.readFileSync('supabase/migrations/20261219300000_doctor_dues_opener_shift.sql', 'utf8');
const LIVE = fs.readFileSync('tests/doctor-dues-opener-shift-live-rollback.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261219300000_doctor_dues_opener_shift.rollback.sql', 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
const MANAR = U(1), ZEINA = U(2), MARIAM = U(3), GM = U(4), WS = U(20);
// the live shift ids' 8-character prefixes (Main 10's probe) where the live file checks them
const SH = { manar: 'd5d5edb6-0000-0000-0000-000000000061', zeina: '12b8e986-0000-0000-0000-000000000062', mariam: '2a98592b-0000-0000-0000-000000000063',
  manar10: U(65), zeina10: U(66) };
const INV = { r424: U(31), r425: U(32), requested: U(33), old: U(34), fin: U(35), noVisit: U(36) };
(async () => {
  const db = new PGlite(), q = async (s, p) => (await db.query(s, p || [])).rows;
  const wc = async id => (await q(`select clinic_finance.workday_case($1::uuid) r`, [id]))[0].r;
  assert.match(WORK_DAY, /max_back_days/, 'the real ledger rule was copied');
  await db.exec(`set check_function_bodies = on; create role anon; create role authenticated; create role service_role;
    create schema clinic_finance; create schema clinic_reception;
    create table public.admins(id uuid primary key, user_id uuid, name text, email text, role text, active boolean default true);
    insert into public.admins values ('${MANAR}','${MANAR}','منار',null,'reception'),('${ZEINA}','${ZEINA}','زينة',null,'reception'),
      ('${MARIAM}','${MARIAM}','مريم',null,'accountant'),('${GM}','${GM}','مدير',null,'general_manager');
    create function public.my_admin_id() returns uuid language sql stable security definer set search_path = public as $$
      select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active limit 1 $$;
    create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable security definer set search_path = pg_catalog, public as $$
      select ((p_at at time zone 'Africa/Cairo') - interval '4 hours')::date $$;
    create table clinic_finance.business_date_settings(id boolean primary key default true, max_back_days int not null default 7);
    insert into clinic_finance.business_date_settings values (true, 7);
    ${WORK_DAY}
    create table clinic_reception.registers(id uuid primary key, name text);
    create table clinic_finance.registers(id uuid primary key, name text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, opened_at timestamptz, closed_at timestamptz, status text default 'open');
    create table clinic_reception.shifts(id uuid primary key, workspace_id uuid, register_id uuid, cashier_id uuid, status text default 'open',
      opened_at timestamptz, closed_at timestamptz, is_main boolean default false, finance_shift_id uuid);
    create table clinic_reception.visits(id uuid primary key, workspace_id uuid, opened_by uuid not null, opened_at timestamptz not null default now(), closed_at timestamptz);
    create table clinic_reception.orders(id uuid primary key, executed_by uuid, doctor_fee numeric(14,2) not null default 0);
    create table clinic_reception.invoices(id uuid primary key, workspace_id uuid, visit_id uuid, order_id uuid, created_at timestamptz, invoice_no bigint);
    create table clinic_reception.payments(id uuid primary key, shift_id uuid, created_at timestamptz);
    create table clinic_reception.allocations(invoice_id uuid, payment_id uuid);
    create table clinic_finance.invoices(id uuid primary key, created_at timestamptz, created_by uuid);
    create table clinic_finance.payments(id uuid primary key default gen_random_uuid(), invoice_id uuid, shift_id uuid, created_at timestamptz);
    create table clinic_finance.doctor_payouts(id uuid primary key, shift_id uuid, status text not null, created_at timestamptz, reviewed_at timestamptz);
    create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric(14,2));
    create table clinic_finance.doctor_payout_invoices(payout_id uuid, invoice_id uuid, doctor_key text, fee numeric(14,2));
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, debit numeric, credit numeric);
    insert into clinic_finance.entries(source, debit, credit) values ('x', 38.7, 0), ('x', 0, 38.7);
    create function clinic_finance.doctor_payout_before_money_scope(p_action text, p_payload jsonb, p_token uuid) returns jsonb language sql as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
    language plpgsql security definer set search_path = pg_catalog, public as $$
    begin
      if p_action = 'detail' then return jsonb_build_object('state', 'ready', 'payable', 77.4, 'held', 0, 'paid_today', 0,
        'invoices', jsonb_build_array(jsonb_build_object('invoice_id', '${INV.r424}', 'reference', 'RX-424', 'fee', 38.7),
                                      jsonb_build_object('invoice_id', '${INV.r425}', 'reference', 'RX-425', 'fee', 38.7)),
        'payouts', jsonb_build_array(jsonb_build_object('id', '${U(41)}', 'gross', 20, 'invoices', jsonb_build_array(jsonb_build_object('invoice_id', '${INV.requested}', 'fee', 20)))));
      end if;
      return jsonb_build_object('ok', p_action);
    end $$;
    revoke all on function public.clinic_reception_doctor_payout(text,jsonb,uuid) from public, anon;
    grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
    insert into clinic_reception.registers values ('${U(51)}','خزينة منار'),('${U(52)}','خزينة زينة'),('${U(53)}','خزينة مريم — الحسابات');
    -- Cairo = UTC+2. 12-10: Manar 09:00 + Zeina 17:00 (main). 12-13: Manar 11:22, Zeina 17:02, Mariam 17:05 (latest, not main)
    insert into clinic_reception.shifts(id, workspace_id, register_id, cashier_id, opened_at, closed_at, is_main) values
      ('${SH.manar10}','${WS}','${U(51)}','${MANAR}','2026-12-10T07:00:00Z','2026-12-10T19:00:00Z',false),
      ('${SH.zeina10}','${WS}','${U(52)}','${ZEINA}','2026-12-10T15:00:00Z','2026-12-10T21:00:00Z',true),
      ('${SH.manar}','${WS}','${U(51)}','${MANAR}','2026-12-13T09:22:00Z',null,false), ('${SH.zeina}','${WS}','${U(52)}','${ZEINA}','2026-12-13T15:02:00Z',null,false),
      ('${SH.mariam}','${WS}','${U(53)}','${MARIAM}','2026-12-13T15:05:00Z',null,false);
    insert into clinic_reception.visits values ('${U(71)}','${WS}','${MANAR}','2026-12-10T15:54:00Z',null), ('${U(72)}','${WS}','${ZEINA}','2026-12-13T16:30:00Z',null),
      ('${U(73)}','${WS}','${MANAR}','2026-12-11T10:00:00Z',null), ('${U(74)}','${WS}','${MANAR}','2026-12-01T10:00:00Z',null);
    insert into clinic_reception.orders values ('${U(81)}','${GM}',38.7),('${U(82)}','${ZEINA}',38.7),('${U(83)}','${GM}',20),('${U(84)}','${GM}',15),('${U(85)}','${GM}',5);
    insert into clinic_reception.invoices values
      ('${INV.r424}','${WS}','${U(71)}','${U(81)}','2026-12-13T17:02:00Z',424), ('${INV.r425}','${WS}','${U(72)}','${U(82)}','2026-12-13T17:02:00Z',425),
      ('${INV.requested}','${WS}','${U(73)}','${U(83)}','2026-12-13T17:02:00Z',426), ('${INV.old}','${WS}','${U(74)}','${U(84)}','2026-12-13T17:02:00Z',427),
      ('${INV.noVisit}','${WS}',null,'${U(85)}','2026-12-13T17:02:00Z',428);
    insert into clinic_finance.invoices values ('${INV.fin}','2026-12-13T17:02:00Z','${GM}');
    insert into clinic_finance.doctor_payouts values ('${U(41)}', null, 'pending', '2026-12-13T19:00:00Z', null), ('${U(42)}', null, 'approved', '2026-12-13T19:00:00Z', null);
    insert into clinic_finance.desk_payout_rx values ('${U(41)}','${INV.requested}','dr',20);
    insert into clinic_finance.doctor_payout_invoices values ('${U(42)}','${INV.fin}','dr',70);`);
  await db.exec(BASE);
  const ids = Object.values(INV), before = {};
  for (const id of ids) before[id] = await wc(id);
  const detailBefore = (await q(`select public.clinic_reception_doctor_payout('detail', '{}'::jsonb, null) r`))[0].r;
  const old3 = (await q(`select md5(pg_get_functiondef('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid)'::regprocedure)) m`))[0].m;
  assert.equal(before[INV.r424].shift_id, SH.mariam, 'live bug reproduced: RX-424 under the latest drawer');
  assert.equal(before[INV.r424].work_day, '2026-12-13');

  // the live dry-run file, verbatim: body + rollback copied exactly, every check true, nothing kept
  const mb = MIG.split('copied verbatim into tests/doctor-dues-opener-shift-live-rollback.sql) >>>\n')[1].split('-- <<< body <<<')[0];
  const rbb = RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
  assert.ok(LIVE.includes('-- >>> body >>>\n' + mb + '-- <<< body <<<'), 'live file carries the body verbatim');
  assert.ok(LIVE.includes('-- >>> rollback >>>\n' + rbb + '-- <<< rollback <<<'), 'live file carries the rollback verbatim');
  const out = (await db.exec(LIVE)).find(r => r.fields.some(f => f.name === 'chk')).rows;
  for (const r of out) assert.equal(r.ok, true, r.chk + ': ' + r.detail);
  const row = p => out.find(r => r.chk.startsWith(p)).detail;
  assert.match(row('02'), /after 00000000 2026-12-10 \(the visit opener's shift\)/);
  assert.equal(row('08 displayed day changes: not requested'), '1 cases · doctor_fee 38.70');
  assert.equal(row('08 displayed day changes: requested'), '0 cases · doctor_fee 0');
  assert.equal(row('08 displayed day changes: paid'), '0 cases · doctor_fee 0');
  assert.ok(out.some(r => r.chk === '999 all checks'));
  assert.equal((await q(`select to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') p`))[0].p, null, 'live file keeps nothing');

  await db.exec(MIG);
  const after = {};
  for (const id of ids) after[id] = await wc(id);
  // RX-424: arrival day + the opener's shift on that day
  assert.equal(after[INV.r424].work_day, '2026-12-10');
  assert.equal(after[INV.r424].shift_id, SH.manar10);
  assert.equal(after[INV.r424].shift_owner, 'منار');
  assert.equal(after[INV.r424].arrived_day, '2026-12-10');
  assert.equal(after[INV.r424].done_day, '2026-12-13');
  assert.equal(after[INV.r424].after_midnight, false);
  // RX-425: same day, executor's own shift — unchanged (+ the two day keys)
  assert.deepEqual(after[INV.r425], { ...before[INV.r425], arrived_day: '2026-12-13', done_day: '2026-12-13' });
  // already requested (pending payout): exactly as before (+ the two day keys)
  assert.deepEqual(after[INV.requested], { ...before[INV.requested], arrived_day: '2026-12-11', done_day: '2026-12-13' });
  // beyond max_back_days (12 days): the done day; executor (GM) has no shift → the visit opener's 12-13 shift, not the latest drawer
  assert.equal(after[INV.old].work_day, '2026-12-13');
  assert.equal(after[INV.old].shift_id, SH.manar);
  assert.equal(before[INV.old].shift_id, SH.mariam);
  // no visit / finance invoice: unchanged
  assert.deepEqual(after[INV.noVisit], before[INV.noVisit]);
  assert.deepEqual(after[INV.fin], before[INV.fin]);
  // the public answer: every amount unchanged; RX-424 now under 12-10
  const detail = (await q(`select public.clinic_reception_doctor_payout('detail', '{}'::jsonb, null) r`))[0].r;
  for (const k of ['state', 'payable', 'held', 'paid_today', 'work_from', 'work_to']) assert.deepEqual(detail[k], detailBefore[k], k);
  assert.deepEqual(detail.invoices.map(i => [i.reference, i.fee]), detailBefore.invoices.map(i => [i.reference, i.fee]));
  assert.deepEqual(detail.invoices.map(i => i.work_day), ['2026-12-10', '2026-12-13']);
  assert.equal(detail.work_days.reduce((s, d) => s + Number(d.fee), 0), detailBefore.work_days.reduce((s, d) => s + Number(d.fee), 0), 'same total fee');
  assert.deepEqual(detail.payouts[0].invoices[0].work_day, detailBefore.payouts[0].invoices[0].work_day, 'payout case keeps its day');
  assert.equal(detail.payouts[0].gross, 20);
  // grants closed; the 3-argument workday_rx_shift untouched
  for (const f of ['clinic_finance.workday_case(uuid)', 'clinic_finance.workday_case_before_opener(uuid)', 'clinic_finance.workday_rx_shift(uuid,timestamptz,uuid,uuid)'])
    for (const r of ['anon', 'authenticated']) assert.equal((await q(`select has_function_privilege($1, $2, 'execute') g`, [r, f]))[0].g, false, f + ' ' + r);
  assert.equal((await q(`select md5(pg_get_functiondef('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid)'::regprocedure)) m`))[0].m, old3);
  // re-run refused
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // rollback restores the previous answers exactly
  await db.exec(RB);
  for (const id of ids) assert.deepEqual(await wc(id), before[id], 'rollback ' + id);
  assert.equal((await q(`select to_regprocedure('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid,uuid)') p`))[0].p, null);
  await db.exec(MIG);   // applies again cleanly after the rollback
  assert.equal((await wc(INV.r424)).work_day, '2026-12-10');
  console.log('doctor-dues-opener-shift-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
