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
    create table clinic_reception.providers(id uuid primary key, doctor_key text);
    insert into clinic_reception.providers values ('${U(1)}', 'EMP-1'), ('${U(2)}', null);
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
      ('EMP-1', '${U(24)}', 'RX-339', '2026-12-07T12:00Z', 500, 500, true, 0, 0, null, 'مريض تجربة 4 — F-4', 'كشف');
    create function clinic_finance.rx_dues(p_doctor text) returns table(invoice_id uuid, reference text, created_at timestamptz, fee numeric, left_fee numeric,
      paid boolean, pending boolean, approved numeric, patient_open numeric, insurer_open numeric, insurer text, patient_ref text, service text)
      language sql stable as $$ select invoice_id, reference, created_at, fee, left_fee, paid, false, 0, patient_open, insurer_open, insurer, patient_ref, service from clinic_finance.rx where doctor_key = p_doctor $$;
    create function clinic_finance.desk_held(p_doctor text) returns numeric language sql stable as $$
      select coalesce((select sum(a.delta) from clinic_finance.doctor_accruals a where a.doctor_key = p_doctor and not clinic_finance.invoice_fully_paid(a.invoice_id)), 0)
           + coalesce((select sum(fee) from clinic_finance.rx where doctor_key = p_doctor and not paid), 0) $$;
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
  const { held_cases: cases, ...rest } = d; assert.deepEqual(rest, before.detail, 'every key it had, unchanged');
  assert.deepEqual(cases.map(c => c.reference), ['INV-1', 'RX-256', 'RX-300', 'RX-301'], 'unpaid cases only, by date (paid RX-339 / INV-2 not in it)');
  assert.equal(cases.reduce((t, c) => t + Number(c.fee), 0), Number(d.held), 'adds up to «held»');
  const rx = Object.fromEntries(cases.map(c => [c.reference, c]));
  assert.deepEqual([rx['RX-256'].source, rx['RX-256'].invoice_id, Number(rx['RX-256'].fee), Number(rx['RX-256'].patient_open), rx['RX-256'].reason, rx['RX-256'].case, rx['RX-256'].service],
    ['reception', U(21), 500, 1000, 'المريض لسه ما دفعش', 'مريض تجربة — F-1', 'كشف']);
  assert.equal(rx['RX-300'].reason, 'مستني شركة التأمين'); assert.equal(rx['RX-301'].reason, 'المريض لسه ما دفعش ومستني شركة التأمين');
  assert.deepEqual([rx['INV-1'].source, rx['INV-1'].reason, Number(rx['INV-1'].fee)], ['finance', 'الفاتورة لسه ما اتدفعتش بالكامل', 120]);
  assert.deepEqual((await call('detail', { provider_id: U(2) })).held_cases, [], 'no doctor key → empty list');
  assert.deepEqual(await call('board', { workspace_id: U(9) }), before.board, 'other actions unchanged');
  await db.exec("set test.refuse = '1'"); await assert.rejects(() => call('detail', { provider_id: U(1) }), /متاح للاستقبال والحسابات بس/, 'still refused'); await db.exec("set test.refuse = '0'");
  const g = (await db.query(`select has_function_privilege('authenticated','public.clinic_reception_doctor_payout(text,jsonb,uuid)','execute') pub,
      has_function_privilege('anon','public.clinic_reception_doctor_payout(text,jsonb,uuid)','execute') anon,
      has_function_privilege('authenticated','clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid)','execute') saved,
      has_function_privilege('authenticated','clinic_finance.desk_held_cases(text)','execute') helper`)).rows[0];
  assert.deepEqual(g, { pub: true, anon: false, saved: false, helper: false }, 'grants');
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.deepEqual(await call('detail', { provider_id: U(1) }), before.detail, 'rollback: the previous answer');
  assert.equal((await db.query(`select to_regprocedure('clinic_finance.desk_held_cases(text)') r`)).rows[0].r, null);
  await db.exec(M); assert.equal((await call('detail', { provider_id: U(1) })).held_cases.length, 4, 'applies again after the rollback');
  console.log('PASS doctor held cases (mig 20261207750000): detail keeps every key and adds held_cases (unpaid reception + accounting cases, by date, sum = held, patient owes + reason patient / insurer / both), other actions unchanged, still refused when refused, grants, guard, rollback, re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
