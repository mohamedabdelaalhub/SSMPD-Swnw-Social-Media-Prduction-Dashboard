// ci:fast
// 20261207740000 «حساب الطبيب» by work day (owner 2026-12-07 «نفّذ شكل يوم الشغل»). PGlite with stubs of the live objects
// (check_function_bodies on): every case / payout gets shift name + owner + work day; a case after midnight maps to the shift's
// work day; the executing employee's shift wins; no shift → business day of the case; work_from / work_to set in_range and
// work_days; money keys and the cases are untouched; grants copied, the kept body closed; customer service still refused;
// re-run refused; rollback restores.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = fs.readFileSync('supabase/migrations/20261207740000_doctor_account_workday.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261207740000_doctor_account_workday.rollback.sql', 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
const REC = U(1), CS = U(2), ACC = U(3), ZEINA = U(11), MAHMOUD = U(12), WS = U(20);
const INV = { a: U(31), late: U(32), past: U(33), noshift: U(34), fin: U(35) };
(async () => {
  const db = new PGlite(), q = (s, p) => db.query(s, p || []);
  const as = async (uid, sql) => {
    await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${uid || ''}', false); set role ${uid ? 'authenticated' : 'anon'};`);
    try { return (await q(sql)).rows; } finally { await db.exec('reset role'); }
  };
  const call = async (uid, action, payload) => (await as(uid, `select public.clinic_reception_doctor_payout('${action}', '${JSON.stringify(payload)}'::jsonb, null) r`))[0].r;
  await db.exec(`set check_function_bodies = on; create role anon; create role authenticated; create role service_role;
    create schema clinic_finance; create schema clinic_reception; grant usage on schema clinic_finance, clinic_reception to authenticated, anon;
    create table public.admins(id uuid primary key, user_id uuid, name text, email text, role text, active boolean default true);
    insert into public.admins values ('${REC}','${REC}','موظفة استقبال',null,'reception'),('${CS}','${CS}','خدمة عملاء',null,'customer_service'),
      ('${ACC}','${ACC}','محاسب',null,'accountant'),('${ZEINA}','${ZEINA}','زينة',null,'reception'),('${MAHMOUD}','${MAHMOUD}','',  'mahmoud@x','reception');
    create function public.my_admin_id() returns uuid language sql stable security definer set search_path = public as $$
      select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active limit 1 $$;
    create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable security definer set search_path = pg_catalog, public as $$
      select ((p_at at time zone 'Africa/Cairo') - interval '4 hours')::date $$;
    create table clinic_reception.registers(id uuid primary key, name text);
    create table clinic_finance.registers(id uuid primary key, name text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, opened_at timestamptz, closed_at timestamptz, status text default 'open');
    create table clinic_reception.shifts(id uuid primary key, workspace_id uuid, register_id uuid, cashier_id uuid, status text default 'open',
      opened_at timestamptz, closed_at timestamptz, is_main boolean default false, finance_shift_id uuid);
    create table clinic_reception.orders(id uuid primary key, executed_by uuid);
    create table clinic_reception.invoices(id uuid primary key, workspace_id uuid, order_id uuid, created_at timestamptz, invoice_no int);
    create table clinic_reception.payments(id uuid primary key, shift_id uuid, created_at timestamptz);
    create table clinic_reception.allocations(invoice_id uuid, payment_id uuid);
    create table clinic_finance.invoices(id uuid primary key, created_at timestamptz, created_by uuid);
    create table clinic_finance.payments(invoice_id uuid, shift_id uuid, created_at timestamptz);
    create table clinic_finance.doctor_payouts(id uuid primary key, shift_id uuid, created_at timestamptz, reviewed_at timestamptz);
    -- the money-scope layer that is live today (stand-in): same refusal, fixed amounts
    create function clinic_finance.doctor_payout_before_money_scope(p_action text, p_payload jsonb, p_token uuid) returns jsonb language sql as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
    language plpgsql security definer set search_path = pg_catalog, public as $$
    begin
      if (select role from public.admins where id = public.my_admin_id()) is distinct from 'reception' and (select role from public.admins where id = public.my_admin_id()) is distinct from 'accountant' then
        raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501'; end if;
      -- other answer shapes (the accountant's answer on live was not the reception one): passed through, never an error
      if p_payload->>'shape' = 'null' then return null; elsif p_payload->>'shape' = 'array' then return '[1, {"a": 2}]'::jsonb;
      elsif p_payload->>'shape' = 'string' then return '"x"'::jsonb;
      elsif p_payload->>'shape' = 'odd' then return jsonb_build_object('state', 'nothing', 'payable', 0, 'invoices', jsonb_build_object('a', 1), 'payouts', '"x"'::jsonb);
      elsif p_payload->>'shape' = 'mixed' then return jsonb_build_object('payable', 5, 'invoices', jsonb_build_array('x', 3, null, jsonb_build_object('fee', 5), jsonb_build_object('invoice_id', '${INV.a}', 'fee', 200)),
        'payouts', jsonb_build_array('y', jsonb_build_object('gross', 1), jsonb_build_object('id', '${U(41)}', 'gross', 500, 'invoices', 'z')));
      elsif p_payload->>'shape' = 'nolists' then return jsonb_build_object('state', 'unlinked', 'name', 'x');
      end if;
      if p_action = 'pending_list' and p_payload->>'shape' = 'items' then return jsonb_build_object('approver', false, 'items', jsonb_build_array('q', null)); end if;
      if p_action = 'detail' then return jsonb_build_object('state', 'ready', 'payable', 1930, 'held', 300, 'paid_today', 500, 'name', 'د. هالة',
        'invoices', jsonb_build_array(
          jsonb_build_object('invoice_id', '${INV.a}', 'reference', 'RX-5101', 'fee', 200, 'amount', 400, 'created_at', '2026-12-05T16:20:00Z'),
          jsonb_build_object('invoice_id', '${INV.late}', 'reference', 'RX-5117', 'fee', 480, 'amount', 1200, 'created_at', '2026-12-06T00:49:00Z'),
          jsonb_build_object('invoice_id', '${INV.past}', 'reference', 'RX-5042', 'fee', 250, 'amount', 500, 'created_at', '2026-12-04T18:15:00Z'),
          jsonb_build_object('invoice_id', '${INV.noshift}', 'reference', 'RX-5049', 'fee', 300, 'amount', 600, 'created_at', '2026-12-04T23:10:00Z'),
          jsonb_build_object('invoice_id', '${INV.fin}', 'reference', 'B-9', 'fee', 700, 'amount', 1400, 'created_at', '2026-12-05T19:00:00Z')),
        'payouts', jsonb_build_array(jsonb_build_object('id', '${U(41)}', 'gross', 500, 'invoices', jsonb_build_array(jsonb_build_object('invoice_id', '${INV.a}', 'fee', 200)))));
      elsif p_action = 'pending_list' then return jsonb_build_object('approver', true, 'items', jsonb_build_array(jsonb_build_object('id', '${U(41)}', 'gross', 500)));
      end if;
      return jsonb_build_object('ok', p_action);
    end $$;
    revoke all on function public.clinic_reception_doctor_payout(text,jsonb,uuid) from public, anon;
    grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
    -- fixture: Zeina's evening shift opened 5 Dec 18:00 Cairo (16:00Z) still open; Mahmoud's shift 4 Dec 18:00 → 5 Dec 01:30 Cairo;
    -- another shift open at the same time as Zeina's (the executing employee's must win)
    insert into clinic_reception.registers values ('${U(51)}', 'خزينة الاستقبال'), ('${U(52)}', 'خزينة 2');
    insert into clinic_finance.registers values ('${U(53)}', 'خزينة الاستقبال (حسابات)');
    insert into clinic_finance.shifts values ('${U(61)}', '${U(53)}', '${ZEINA}', '2026-12-05T16:00:00Z', null), ('${U(62)}', '${U(53)}', '${MAHMOUD}', '2026-12-04T16:00:00Z', '2026-12-04T23:30:00Z');
    insert into clinic_reception.shifts(id, workspace_id, register_id, cashier_id, opened_at, closed_at, is_main, finance_shift_id) values
      ('${U(71)}', '${WS}', '${U(51)}', '${ZEINA}', '2026-12-05T16:00:00Z', null, false, '${U(61)}'),
      ('${U(72)}', '${WS}', '${U(52)}', '${REC}', '2026-12-05T17:00:00Z', null, true, null),
      ('${U(73)}', '${WS}', '${U(51)}', '${MAHMOUD}', '2026-12-04T16:00:00Z', '2026-12-04T23:30:00Z', false, '${U(62)}');
    insert into clinic_reception.orders values ('${U(81)}', '${ZEINA}'), ('${U(82)}', '${ZEINA}'), ('${U(83)}', '${MAHMOUD}'), ('${U(84)}', null);
    insert into clinic_reception.invoices values ('${INV.a}', '${WS}', '${U(81)}', '2026-12-05T16:20:00Z', 5101), ('${INV.late}', '${WS}', '${U(82)}', '2026-12-06T00:49:00Z', 5117),
      ('${INV.past}', '${WS}', '${U(83)}', '2026-12-04T18:15:00Z', 5042), ('${INV.noshift}', '${WS}', '${U(84)}', '2026-12-04T23:40:00Z', 5049);
    insert into clinic_finance.invoices values ('${INV.fin}', '2026-12-05T19:00:00Z', '${ZEINA}');
    insert into clinic_finance.doctor_payouts values ('${U(41)}', '${U(62)}', '2026-12-04T23:00:00Z', '2026-12-04T23:20:00Z');`);
  const before = await call(REC, 'detail', { workspace_id: WS, provider_id: U(90) });

  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  // grants: copied from the previous public function; the kept body and the helpers are closed
  const can = async (role, sig) => (await q(`select has_function_privilege($1, $2, 'execute') x`, [role, sig])).rows[0].x;
  assert.equal(await can('authenticated', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'), true);
  assert.equal(await can('anon', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'), false);
  for (const s of ['clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)', 'clinic_finance.workday_case(uuid)', 'clinic_finance.workday_payout(uuid)',
    'clinic_finance.workday_info(timestamptz,uuid,uuid)', 'clinic_finance.workday_rx_shift(uuid,timestamptz,uuid)', 'clinic_finance.workday_cases(jsonb)', 'clinic_finance.workday_payout_json(jsonb)'])
    for (const r of ['authenticated', 'anon']) assert.equal(await can(r, s), false, r + ' ' + s);
  const defs = (await q(`select proname, prosecdef, proconfig from pg_proc where pronamespace = 'clinic_finance'::regnamespace and proname like 'workday%'`)).rows;
  assert.equal(defs.length, 6); for (const d of defs) { assert.ok(d.prosecdef, d.proname + ' definer'); assert.match(String(d.proconfig), /search_path=pg_catalog, public/); }

  // detail, no filter: same keys and values as before + the work-day keys
  const d = await call(REC, 'detail', { workspace_id: WS, provider_id: U(90) });
  for (const k of ['state', 'payable', 'held', 'paid_today', 'name']) assert.deepEqual(d[k], before[k], 'money key ' + k);
  assert.equal(d.invoices.length, before.invoices.length);
  d.invoices.forEach((x, i) => { for (const k of Object.keys(before.invoices[i])) assert.deepEqual(x[k], before.invoices[i][k], 'case key ' + k); assert.equal(x.in_range, true); assert.ok(x.work_day, 'work_day'); });
  const by = Object.fromEntries(d.invoices.map(x => [x.reference, x]));
  assert.deepEqual([by['RX-5101'].shift_owner, by['RX-5101'].shift_name, by['RX-5101'].work_day, by['RX-5101'].after_midnight], ['زينة', 'خزينة الاستقبال', '2026-12-05', false], 'executing employee shift wins over the main one');
  assert.deepEqual([by['RX-5117'].shift_owner, by['RX-5117'].work_day, by['RX-5117'].after_midnight], ['زينة', '2026-12-05', true], '2:49 am → work day 5 Dec');
  assert.deepEqual([by['RX-5042'].shift_owner, by['RX-5042'].work_day], ['mahmoud@x', '2026-12-04'], 'owner falls back to the email');
  assert.deepEqual([by['RX-5049'].shift_id, by['RX-5049'].shift_owner, by['RX-5049'].work_day, by['RX-5049'].after_midnight], [null, null, '2026-12-04', true], 'no shift → business day of the case (01:40 Cairo → 4 Dec)');
  assert.deepEqual([by['B-9'].shift_owner, by['B-9'].shift_name, by['B-9'].work_day], ['زينة', 'خزينة الاستقبال', '2026-12-05'], 'finance invoice → its reception shift');
  assert.equal(d.work_today, '2026-12-05', "the caller's open shift work day"); assert.equal(d.work_from, null);
  assert.deepEqual(d.payouts[0].gross, 500); assert.deepEqual([d.payouts[0].shift_owner, d.payouts[0].work_day, d.payouts[0].after_midnight], ['mahmoud@x', '2026-12-04', true]);
  assert.equal(d.payouts[0].invoices[0].shift_owner, 'زينة');
  // the filter: 5 Dec only
  const f = await call(REC, 'detail', { workspace_id: WS, provider_id: U(90), work_from: '2026-12-05', work_to: '2026-12-05' });
  assert.deepEqual(f.invoices.map(x => x.in_range), [true, true, false, false, true]);
  assert.deepEqual(f.work_days.map(w => [w.day, w.count, Number(w.fee), w.in_range]), [['2026-12-05', 3, 1380, true], ['2026-12-04', 2, 550, false]]);
  for (const k of ['payable', 'held', 'paid_today']) assert.deepEqual(f[k], before[k]);
  assert.equal(f.invoices.reduce((s, x) => s + x.fee, 0), before.invoices.reduce((s, x) => s + x.fee, 0), 'no case dropped');
  const one = await call(REC, 'detail', { workspace_id: WS, provider_id: U(90), work_to: '2026-12-04' });
  assert.deepEqual([one.work_from, one.work_to], ['2026-12-04', '2026-12-04']);
  await assert.rejects(() => call(REC, 'detail', { workspace_id: WS, work_from: 'x' }), /راجع يوم الشغل/);
  await assert.rejects(() => call(REC, 'detail', { workspace_id: WS, work_from: '2026-12-06', work_to: '2026-12-05' }), /لازم يبقى قبل/);
  // accountant: no open reception shift → business day of now
  const a = await call(ACC, 'detail', { workspace_id: WS });
  assert.equal(a.work_today, (await q(`select clinic_reception.business_day(now())::text d`)).rows[0].d);
  const pl = await call(ACC, 'pending_list', {});
  assert.equal(pl.items[0].shift_owner, 'mahmoud@x'); assert.equal(pl.items[0].gross, 500);
  assert.deepEqual(await call(REC, 'request', { x: 1 }), { ok: 'request' }, 'other actions unchanged');
  // any other answer shape passes through without an error (live dry-run 2026-12-07: «cannot call jsonb_each on a non-object»)
  for (const who of [ACC, REC]) {
    assert.equal(await call(who, 'detail', { workspace_id: WS, shape: 'null' }), null);
    assert.deepEqual(await call(who, 'detail', { workspace_id: WS, shape: 'array' }), [1, { a: 2 }]);
    assert.equal(await call(who, 'detail', { workspace_id: WS, shape: 'string' }), 'x');
    const odd = await call(who, 'detail', { workspace_id: WS, shape: 'odd' }); assert.deepEqual(odd.invoices, { a: 1 }); assert.equal(odd.payouts, 'x'); assert.deepEqual(odd.work_days, []);
    const mixed = await call(who, 'detail', { workspace_id: WS, shape: 'mixed' });
    assert.deepEqual(mixed.invoices.slice(0, 3), ['x', 3, null]); assert.equal(mixed.invoices[3].fee, 5); assert.equal(mixed.invoices[4].shift_owner, 'زينة');
    assert.equal(mixed.payouts[0], 'y'); assert.deepEqual(mixed.payouts[1], { gross: 1 }); assert.equal(mixed.payouts[2].invoices, 'z'); assert.equal(mixed.payouts[2].shift_owner, 'mahmoud@x');
    const nl = await call(who, 'detail', { workspace_id: WS, shape: 'nolists' }); assert.equal(nl.invoices, undefined); assert.equal(nl.state, 'unlinked'); assert.ok(nl.work_today);
    assert.deepEqual((await call(who, 'pending_list', { shape: 'items' })).items, ['q', null]);
  }
  await assert.rejects(() => call(CS, 'detail', { workspace_id: WS }), /متاح للاستقبال والحسابات بس/);
  await assert.rejects(() => as(null, `select public.clinic_reception_doctor_payout('detail', '{}'::jsonb, null)`), /permission denied/);

  // rollback restores the previous function and grants
  await db.exec(RB);
  assert.equal((await q(`select to_regprocedure('clinic_finance.doctor_payout_before_workday(text,jsonb,uuid)') x, to_regprocedure('clinic_finance.workday_case(uuid)') y`)).rows[0].x, null);
  assert.equal(await can('authenticated', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'), true);
  assert.equal(await can('anon', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'), false);
  assert.deepEqual(await call(REC, 'detail', { workspace_id: WS, provider_id: U(90) }), before);
  await db.exec(MIG);   // re-applies cleanly after the rollback

  // the live dry-run: its body is the migration verbatim, and every DO block / helper compiles as plpgsql
  const LIVE = fs.readFileSync('tests/doctor-account-workday-live-rollback.sql', 'utf8');
  const strip = t => t.replace(/^begin;\n/m, '').replace(/\nnotify pgrst, 'reload schema';\n/, '\n').replace(/commit;\s*$/, '');
  const mid = LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('-- <<< body <<<'));
  assert.equal(mid.trim(), strip(MIG.slice(MIG.indexOf('begin;\n'))).trim(), 'live test carries the migration body verbatim');
  assert.match(LIVE, /\nrollback;\s*$/); assert.doesNotMatch(LIVE.replace(/--[^\n]*/g, ''), /\bcommit\b/i);
  let k = 0;
  for (const m of LIVE.matchAll(/do (\$[a-z0-9_]*\$)([\s\S]*?)\1/g)) {
    const body = m[2].trim().replace(/\nend\s*$/, '\nend;');
    await db.exec(`create function pg_temp.live_do_${++k}() returns void language plpgsql as ${m[1]}${body}${m[1]};`);
  }
  for (const m of LIVE.matchAll(/create or replace function (pg_temp\.[a-z_]+\([^)]*\)) returns void language plpgsql as (\$[a-z0-9_]*\$)([\s\S]*?)\2/g)) {
    await db.exec(`create temp table if not exists wd_people(label text, admin_id uuid, user_id uuid); create temp table if not exists wd_calls(phase text, who text, call text, status text, val jsonb);
      create or replace function ${m[1]} returns void language plpgsql as ${m[2]}${m[3]}${m[2]};`); k++;
  }
  assert.ok(k >= 5, 'compiled ' + k + ' live blocks');
  console.log('PASS doctor account work day: shift name/owner/work day on every case and payout; after midnight → the shift\'s work day; executing employee first; no shift → business day; filter + work_days; money keys and cases unchanged; grants copied, kept body closed; refusal kept; re-run refused; rollback restores.');
})().catch(e => { console.error(e); process.exit(1); });
