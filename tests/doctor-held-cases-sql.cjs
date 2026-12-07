// ci:fast
// «محجوز لحد ما المرضى يدفعوا» → the held cases (20261207750000, PGlite): the REAL migration + rollback over stand-ins of the live pieces
// (rx_dues / desk_held from the same lines as live, doctor_accruals + finance invoices, invoice_fully_paid, the previous
// public.clinic_reception_doctor_payout with its access check):
//   - 'detail' keeps every key it had and ADDS held_cases[]: the unpaid reception case (RX, date, fee, what the patient owes, the reason)
//     and the unpaid accounting invoice; paid cases are not in it; the list adds up to clinic_finance.desk_held (= «held»);
//   - the reason follows who still owes: patient / insurer / both;
//   - other actions are byte-identical; a refused caller is still refused (the previous body runs first);
//   - grants (authenticated only; the saved body and the helper revoked), guard, rollback = the previous function again.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261207750000_doctor_held_cases.sql', RB = 'supabase/rollbacks/20261207750000_doctor_held_cases.rollback.sql';
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_reception; create schema clinic_finance;
    create table clinic_reception.workspaces(id uuid primary key, mode text); insert into clinic_reception.workspaces values ('${U(9)}', 'live');
    create table clinic_reception.providers(id uuid primary key, doctor_key text, workspace_id uuid);
    insert into clinic_reception.providers values ('${U(1)}', 'EMP-1', '${U(9)}'), ('${U(2)}', null, '${U(9)}');
    create table clinic_reception.patients(id uuid primary key, name text, file_no text); insert into clinic_reception.patients values ('${U(31)}', 'مريض تجربة 5', 'F-5');
    create table clinic_reception.orders(id uuid primary key, snapshot jsonb); insert into clinic_reception.orders values ('${U(41)}', '{"name":"كشف"}');
    create table clinic_reception.invoices(id uuid primary key, invoice_no int, created_at timestamptz, patient_id uuid, order_id uuid, description text);
    insert into clinic_reception.invoices values ('${U(25)}', 189, '2026-11-30T12:00Z', '${U(31)}', '${U(41)}', 'كشف'), ('${U(26)}', 186, '2026-11-30T11:00Z', '${U(31)}', '${U(41)}', 'كشف');
    create table clinic_reception.requests(id uuid primary key, reason text); insert into clinic_reception.requests values ('${U(51)}', 'الخدمة اتسجلت بالغلط');
    create table clinic_reception.journal(id uuid primary key, workspace_id uuid, created_at timestamptz, dimensions jsonb);
    create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    insert into clinic_reception.journal values ('${U(61)}', '${U(9)}', '2026-11-30T12:00Z', '{"invoice_id":"${U(25)}","provider_id":"${U(1)}"}'),
      ('${U(62)}', '${U(9)}', '2026-12-02T14:16Z', '{"invoice_id":"${U(25)}","provider_id":"${U(1)}","request_id":"${U(51)}"}'),
      ('${U(63)}', '${U(9)}', '2026-11-30T11:00Z', '{"invoice_id":"${U(26)}","provider_id":"${U(1)}"}');
    insert into clinic_reception.journal_lines values ('${U(61)}', '2120', 0, 500), ('${U(62)}', '2120', 500, 0), ('${U(63)}', '2120', 0, 300);
    create table clinic_finance.doctor_payouts(id uuid primary key, status text, created_at timestamptz); insert into clinic_finance.doctor_payouts values ('${U(71)}', 'approved', '2026-12-01T10:00Z'), ('${U(72)}', 'rejected', '2026-12-01T09:00Z');
    create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric);
    insert into clinic_finance.desk_payout_rx values ('${U(71)}', '${U(25)}', 'EMP-1', 500), ('${U(71)}', '${U(26)}', 'EMP-1', 300), ('${U(72)}', '${U(25)}', 'EMP-1', 500);
    create function clinic_finance.doctor_balance(p text) returns numeric language sql stable as $$ select case when p = 'EMP-1' then 2040::numeric else 0 end $$;
    create table clinic_finance.invoices(id uuid primary key, reference text, description text, created_at timestamptz, voided boolean default false, paid boolean);
    create table clinic_finance.doctor_accruals(doctor_key text, invoice_id uuid, delta numeric);
    insert into clinic_finance.invoices values ('${U(11)}', 'INV-1', 'كشف حسابات', '2026-12-01T10:00Z', false, false), ('${U(12)}', 'INV-2', 'كشف مدفوع', '2026-12-02T10:00Z', false, true);
    insert into clinic_finance.doctor_accruals values ('EMP-1', '${U(11)}', 120), ('EMP-1', '${U(12)}', 80);
    create function clinic_finance.invoice_fully_paid(p uuid) returns boolean language sql stable as $$ select paid from clinic_finance.invoices where id = p $$;
    create table clinic_finance.rx(doctor_key text, invoice_id uuid, reference text, created_at timestamptz, fee numeric, left_fee numeric, paid boolean, patient_open numeric, insurer_open numeric, insurer text, patient_ref text, service text);
    insert into clinic_finance.rx values
      ('EMP-1', '${U(21)}', 'RX-256', '2026-12-03T12:00Z', 500, 500, false, 1000, 0, null, 'مريض تجربة — F-1', 'كشف'),
      ('EMP-1', '${U(22)}', 'RX-300', '2026-12-04T12:00Z', 200, 200, false, 0, 300, 'شركة تجربة', 'مريض تجربة 2 — F-2', 'أشعة'),
      ('EMP-1', '${U(23)}', 'RX-301', '2026-12-05T12:00Z', 100, 100, false, 50, 70, 'شركة تجربة', 'مريض تجربة 3 — F-3', 'تحليل'),
      ('EMP-1', '${U(24)}', 'RX-339', '2026-12-07T12:00Z', 500, 500, true, 0, 0, null, 'مريض تجربة 4 — F-4', 'كشف'),
      ('EMP-1', '${U(27)}', 'RX-338', '2026-12-07T11:00Z', 350, 350, true, 0, 0, null, 'مريض تجربة 6 — F-6', 'كشف');
    create function clinic_finance.rx_dues(p_doctor text) returns table(invoice_id uuid, reference text, created_at timestamptz, fee numeric, left_fee numeric,
      paid boolean, pending boolean, approved numeric, patient_open numeric, insurer_open numeric, insurer text, patient_ref text, service text)
      language sql stable as $$ select invoice_id, reference, created_at, fee, left_fee, paid, false, 0, patient_open, insurer_open, insurer, patient_ref, service from clinic_finance.rx where doctor_key = p_doctor $$;
    create function clinic_finance.desk_held(p_doctor text) returns numeric language sql stable as $$
      select coalesce((select sum(a.delta) from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor and not clinic_finance.invoice_fully_paid(a.invoice_id)), 0)
           + coalesce((select sum(fee) from clinic_finance.rx where doctor_key = p_doctor and not paid), 0) $$;
    create function clinic_finance.desk_payable(p_doctor text) returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz, src text)
      language sql stable as $$ select invoice_id, reference, '', 0::numeric, case when reference = 'RX-339' then 390::numeric else 0 end, created_at, 'reception' from clinic_finance.rx where doctor_key = p_doctor and paid and reference = 'RX-339' $$;
    create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb language plpgsql stable as $$
      begin if current_setting('test.refuse', true) = '1' then raise exception 'ممنوع'; end if;
        return jsonb_build_object('invoices', '[]'::jsonb, 'dues', jsonb_build_object('payable_total', 2040, 'pending_payouts', 0, 'available_now', 2040)); end $$;
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
      language plpgsql security definer set search_path = pg_catalog, public as $$
      begin
        if current_setting('test.refuse', true) = '1' then raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس'; end if;
        if p_action = 'detail' then return jsonb_build_object('name', 'د. تجربة', 'state', 'ready', 'payable', 2000, 'held',
             clinic_finance.desk_held((select doctor_key from clinic_reception.providers where id = (p_payload->>'provider_id')::uuid)), 'invoices', '[]'::jsonb); end if;
        return jsonb_build_object('action', p_action, 'payload', p_payload);
      end $$;
    revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
    grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
    grant usage on schema public, clinic_finance, clinic_reception to authenticated;`);
  const call = async (a, p) => { await db.exec('set role authenticated'); try { return (await db.query('select public.clinic_reception_doctor_payout($1, $2::jsonb, null) v', [a, JSON.stringify(p)])).rows[0].v; } finally { await db.exec('reset role'); } };
  const before = { detail: await call('detail', { provider_id: U(1) }), board: await call('board', { workspace_id: U(9) }) };
  const M = fs.readFileSync(MIG, 'utf8'); await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/);
  const d = await call('detail', { provider_id: U(1) });
  const { held_cases: cases, overpaid_cases: _o, overpaid_total: _t, not_today: _n, limit: _l, ...rest } = d; assert.deepEqual(rest, before.detail, 'every key it had, unchanged');
  assert.deepEqual(cases.map(c => c.reference), ['INV-1', 'RX-256', 'RX-300', 'RX-301'], 'unpaid cases only, by date (paid RX-339 / INV-2 not in it)');
  assert.equal(cases.reduce((t, c) => t + Number(c.fee), 0), Number(d.held), 'adds up to «held»');
  const rx = Object.fromEntries(cases.map(c => [c.reference, c]));
  assert.deepEqual([rx['RX-256'].source, rx['RX-256'].invoice_id, Number(rx['RX-256'].fee), Number(rx['RX-256'].patient_open), rx['RX-256'].reason, rx['RX-256'].case, rx['RX-256'].service],
    ['reception', U(21), 500, 1000, 'المريض لسه ما دفعش', 'مريض تجربة — F-1', 'كشف']);
  assert.equal(rx['RX-300'].reason, 'مستني شركة التأمين'); assert.equal(rx['RX-301'].reason, 'المريض لسه ما دفعش ومستني شركة التأمين');
  assert.deepEqual([rx['INV-1'].source, rx['INV-1'].reason, Number(rx['INV-1'].fee)], ['finance', 'الفاتورة لسه ما اتدفعتش بالكامل', 120]);
  { const n = await call('detail', { provider_id: U(2) }); assert.deepEqual([n.held_cases, n.overpaid_cases, n.not_today], [[], [], []], 'no doctor key → empty lists'); }
  assert.deepEqual(await call('board', { workspace_id: U(9) }), before.board, 'other actions unchanged');
  await db.exec("set test.refuse = '1'"); await assert.rejects(() => call('detail', { provider_id: U(1) }), /متاح للاستقبال والحسابات بس/, 'still refused'); await db.exec("set test.refuse = '0'");
  // overpaid: RX-189 paid 500 in an approved payout, voided after it; RX-186 paid 300 and still 300 → not overpaid; the rejected payout does not count
  assert.deepEqual(d.overpaid_cases.map(c => [c.reference, Number(c.paid), Number(c.fee_now), Number(c.overpaid), c.reason, c.case]),
    [['RX-189', 500, 0, 500, 'الخدمة اتسجلت بالغلط', 'مريض تجربة 5 — F-5']]);
  assert.equal(Number(d.overpaid_total), 500); assert.match(d.overpaid_cases[0].voided_at, /^2026-12-02/); assert.match(d.overpaid_cases[0].paid_at, /^2026-12-01T10/, 'paid_at = the approved payout');
  // not today: RX-338 whole, RX-339 110 of 500
  assert.deepEqual(d.not_today.map(c => [c.reference, Number(c.left_out), Number(c.in_today)]), [['RX-338', 350, 0], ['RX-339', 110, 390]]);
  assert.equal(d.not_today[0].reason, 'الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح');
  assert.deepEqual(Object.fromEntries(Object.entries(d.limit).map(([k, v]) => [k, Number(v)])), { balance: 2040, held: 920, finance: 0, cap: 1120 });
  // accounting dues: same overpaid; «يتصرف له دلوقتي» with the reception held too; the earlier figure kept
  const dues = (await db.query(`select clinic_finance.doctor_dues('EMP-1', '2026-11-01', '2026-12-31') v`)).rows[0].v;
  assert.equal(Number(dues.overpaid_total), 500); assert.equal(dues.overpaid_cases[0].reference, 'RX-189');
  assert.deepEqual([Number(dues.dues.available_now), Number(dues.dues.available_now_before), Number(dues.dues.held_all), Number(dues.dues.payable_total)], [1120, 2040, 920, 2040]);
  await db.exec("set test.refuse = '1'"); await assert.rejects(() => db.query(`select clinic_finance.doctor_dues('EMP-1', '2026-11-01', '2026-12-31')`), /ممنوع/, 'dues: same check first'); await db.exec("set test.refuse = '0'");
  const g = (await db.query(`select has_function_privilege('authenticated','public.clinic_reception_doctor_payout(text,jsonb,uuid)','execute') pub,
      has_function_privilege('anon','public.clinic_reception_doctor_payout(text,jsonb,uuid)','execute') anon,
      has_function_privilege('authenticated','clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)','execute') saved,
      has_function_privilege('authenticated','clinic_finance.desk_held_cases(text)','execute') helper,
      has_function_privilege('authenticated','clinic_finance.desk_overpaid_cases(text)','execute') ov,
      has_function_privilege('authenticated','clinic_finance.desk_not_today(text)','execute') nt,
      has_function_privilege('authenticated','clinic_finance.doctor_dues(text,date,date)','execute') dues,
      has_function_privilege('authenticated','clinic_finance.doctor_dues_before_overpaid(text,date,date)','execute') dues0`)).rows[0];
  assert.deepEqual(g, { pub: true, anon: false, saved: false, helper: false, ov: false, nt: false, dues: false, dues0: false }, 'grants');
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.deepEqual(await call('detail', { provider_id: U(1) }), before.detail, 'rollback: the previous answer');
  assert.equal((await db.query(`select to_regprocedure('clinic_finance.desk_held_cases(text)') r`)).rows[0].r, null);
  assert.equal(Number((await db.query(`select clinic_finance.doctor_dues('EMP-1', '2026-11-01', '2026-12-31') v`)).rows[0].v.dues.available_now), 2040, 'rollback: dues as before');
  await db.exec(M); assert.equal((await call('detail', { provider_id: U(1) })).held_cases.length, 4, 'applies again after the rollback');
  console.log('PASS doctor held cases (mig 20261207750000): detail keeps every key and adds held_cases, overpaid_cases (paid then voided, reason, rejected payouts ignored), not_today (whole / part), limit; accounting dues: same overpaid + available_now with the reception held (previous kept); (unpaid reception + accounting cases, by date, sum = held, patient owes + reason patient / insurer / both), other actions unchanged, still refused when refused, grants, guard, rollback, re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
