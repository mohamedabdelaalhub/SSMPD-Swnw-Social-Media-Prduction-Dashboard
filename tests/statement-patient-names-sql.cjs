// ci:fast
// 20261228110000 «كشف الخزينة»: every row that is a patient's money has the patient, and the doctor / department / service of the visit, service or booking
// the money is tied to; tied to nothing = «—»; nothing that was there changes. The REAL statement and detail functions, behind the read-only wall and without it.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const name = '20261228110000_statement_patient_names', rd = f => fs.readFileSync(f, 'utf8');
const M = rd(`supabase/migrations/${name}.sql`), RB = rd(`supabase/rollbacks/${name}.rollback.sql`), L = rd('tests/statement-patient-names-live-rollback.sql');
const part = (s, n) => s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0], cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); assert.ok(i >= 0 && j > i, a); return s.slice(i, j); };
const U = n => '00000000-0000-0000-0000-' + Buffer.from(n).toString('hex').padStart(12, '0');
const SIG = 'clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)';
const D = rd('supabase/migrations/20261201230000_treasury_statement_details.sql'), P = rd('supabase/migrations/20261204100000_movement_people_department.sql');
const invoicePeople = cut(P, 'create or replace function clinic_finance.statement_invoice_people', 'revoke all on function clinic_finance.statement_invoice_people');
const details = cut(D, 'create function clinic_finance.statement_entry_details', 'revoke all on function clinic_finance.statement_entry_details'), body = cut(D, 'create function public.clinic_finance_account_statement', '-- the new function gets the grants');

async function run(wall) {
  const db = new PGlite();
  try {
    await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema ro_inner;
      create function public.money_scope() returns text language sql stable as $$ select coalesce(nullif(current_setting('test.scope', true), ''), 'all') $$;
      create table clinic_finance.entries(id uuid primary key, source text, source_id uuid, n serial, amount numeric);
      create table clinic_finance.shifts(id uuid primary key, register_id uuid);
      create table clinic_finance.advances(id uuid primary key, booking_id uuid); create table clinic_finance.advance_uses(id uuid primary key, advance_id uuid);
      create table public.customer_bookings(id uuid primary key, customer_name text, doctor_name text, needed_service text, specialty_name text);
      create table clinic_reception.workspaces(id uuid primary key, mode text); create table clinic_reception.patients(id uuid primary key, name text);
      create table clinic_reception.providers(id uuid primary key, name text, department text); create table clinic_reception.services(id uuid primary key, name text, department text);
      create table clinic_reception.appointments(id uuid primary key, provider_id uuid, service_id uuid); create table clinic_reception.visits(id uuid primary key, appointment_id uuid);
      create table clinic_reception.orders(id uuid primary key, visit_id uuid, service_id uuid, provider_id uuid, status text, snapshot jsonb default '{}');
      create table clinic_reception.invoices(id uuid primary key, patient_id uuid, visit_id uuid, order_id uuid);
      create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid); create table clinic_reception.allocations(id uuid, invoice_id uuid, payment_id uuid);
      create table clinic_reception.payment_visits(payment_id uuid primary key, visit_id uuid); create table clinic_reception.credit_uses(allocation_id uuid, payment_id uuid);
      create table clinic_reception.cancel_refunds(id uuid primary key, order_ids uuid[]);
      create table clinic_reception.payments(id uuid primary key, workspace_id uuid, patient_id uuid, method text, shift_id uuid, amount numeric, reference text, created_at timestamptz);
      create table clinic_reception.journal(id uuid primary key, source text, source_id uuid, dimensions jsonb default '{}');
      create function clinic_finance.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) returns jsonb language sql stable as $$
        select jsonb_build_object('closing', (select sum(amount) from clinic_finance.entries), 'rows', (select jsonb_agg(jsonb_build_object('entry_id', id, 'source', source, 'amount', amount) order by n) from clinic_finance.entries)) $$;
      ${invoicePeople} ${details} revoke all on function clinic_finance.statement_entry_details(uuid) from public; ${body} grant execute on function public.${SIG} to authenticated;`);
    if (wall) await db.exec(`alter function public.${SIG} set schema ro_inner; revoke all on function ro_inner.${SIG} from public, authenticated;
      create function public.clinic_finance_account_statement(p_code text, p_from date, p_to date, p_children boolean default true, p_register uuid default null, p_offset integer default 0, p_limit integer default 200, p_asof bigint default null)
      returns jsonb language plpgsql stable security definer as $$ begin return ro_inner.clinic_finance_account_statement(p_code, p_from, p_to, p_children, p_register, p_offset, p_limit, p_asof); end $$;`);
    const ins = (t, ...rows) => db.exec(`insert into ${t} values ${rows.map(r => '(' + r.map(v => v === null ? 'null' : typeof v === 'object' ? (Array.isArray(v) ? `array[${v.map(x => `'${x}'`)}]::uuid[]` : `'${JSON.stringify(v)}'`) : typeof v === 'number' ? v : `'${v}'`).join(',') + ')').join(',')}`);
    const R = 'clinic_reception.', F = 'clinic_finance.';
    await ins(R + 'workspaces', [U('w'), 'live']); await ins(R + 'patients', [U('p1'), 'مريض 1'], [U('p2'), 'مريض 2']);
    await ins(R + 'providers', [U('d1'), 'د. أ', 'أسنان'], [U('d2'), 'د. ب', 'جلدية']); await ins(R + 'services', [U('s1'), 'كشف', 'أسنان'], [U('s2'), 'ليزر', 'جلدية']);
    await ins(R + 'appointments', [U('a1'), U('d1'), U('s1')], [U('a2'), U('d2'), U('s2')]);
    await ins(R + 'visits', [U('v1'), U('a1')], [U('v2'), U('a2')], [U('v3'), null], [U('v4'), U('a1')]);
    // v1 one service; v2 its only service was cancelled (the booking has the names); v3 no booking, cancelled; v4 two services, one of them cancelled and one more
    await ins(R + 'orders', [U('o1'), U('v1'), U('s1'), U('d1'), 'completed', { department: 'عيادة الأسنان' }], [U('o2'), U('v2'), U('s1'), U('d1'), 'cancelled', {}], [U('o3'), U('v3'), U('s2'), U('d2'), 'cancelled', {}],
      [U('o4'), U('v4'), U('s1'), U('d1'), 'ordered', {}], [U('o5'), U('v4'), U('s2'), U('d2'), 'cancelled', {}], [U('o6'), U('v4'), U('s2'), U('d2'), 'ordered', {}]);
    await ins(R + 'invoices', [U('i1'), U('p1'), U('v1'), U('o1')]);
    const pay = (id, pt, method = 'cash', shift = null) => [U(id), U('w'), U(pt), method, shift, 10, 'REF-' + id, '2026-12-10 12:00+02'];
    await ins(R + 'payments', pay('y1', 'p1'), pay('y2', 'p1'), pay('y3', 'p2'), pay('y4', 'p1'), pay('y5', 'p2'), pay('y6', 'p2', 'instapay', U('x1')), pay('y7', 'p1', 'wallet', U('x1')), pay('y8', 'p1', 'pos', U('x1')));
    await ins(F + 'shifts', [U('f1'), U('r1')]); await ins(R + 'shifts', [U('x1'), U('f1')]);
    // y1 paid i1; y2 for v4; y3 for v2; y4 old: no visit, later used on i1; y5 old: nothing; y6 InstaPay for v1, unused; y7 wallet, nothing; y8 card on i1
    await ins(R + 'payment_visits', [U('y2'), U('v4')], [U('y3'), U('v2')], [U('y6'), U('v1')], [U('y5'), null]);
    await ins(R + 'allocations', [U('l1'), U('i1'), U('y1')], [U('l2'), U('i1'), null], [U('l3'), U('i1'), U('y8')]); await ins(R + 'credit_uses', [U('l2'), U('y4')]);
    await ins(R + 'cancel_refunds', [U('c1'), [U('o5')]]);
    await ins('public.customer_bookings', [U('b1'), 'اسم الحجز', 'د. حجز', 'سونار', 'أشعة']); await ins(F + 'advances', [U('m1'), U('b1')], [U('m2'), null]); await ins(F + 'advance_uses', [U('n1'), U('m1')]);
    const rows = []; let k = 0;
    const entry = async (want, src, sid, dims, amount = 10) => { k++; rows.push([src + ' #' + k, want]); if (dims) { await ins(R + 'journal', [U('j' + k), src, sid, dims]); await db.exec(`insert into ${F}entries(id, source, source_id, amount) values ('${U('e' + k)}', 'reception_${src}', '${U('j' + k)}', ${amount})`); }
      else await db.exec(`insert into ${F}entries(id, source, source_id, amount) values ('${U('e' + k)}', '${src}', '${sid}', ${amount})`); };
    const p1 = { patient_id: U('p1') }, p2 = { patient_id: U('p2') }, V1 = ['مريض 1', 'د. أ', 'كشف', 'عيادة الأسنان'];
    await entry(V1, 'invoice_payment', U('y1'), { ...p1, invoice_id: U('i1') });
    await entry(['مريض 1', 'د. أ، د. ب', 'كشف، ليزر', 'أسنان، جلدية'], 'patient_credit', U('y2'), { ...p1, payment_id: U('y2') });
    await entry(['مريض 2', 'د. ب', 'ليزر', 'جلدية'], 'patient_credit', U('y3'), p2);                     // everything cancelled: what was booked
    await entry(V1, 'patient_credit', U('y4'), p1);                                                       // an old one, by the invoice it paid later
    await entry(['مريض 2'], 'patient_credit', U('y5'), p2);                                               // tied to nothing: never a guess
    await entry(['مريض 1', 'د. ب', 'ليزر', 'جلدية'], 'refund', U('q1'), { ...p1, payment_id: U('y2'), visit_id: U('v4'), cancel_refund: U('c1') }, -10);   // the cancelled service, not the visit's others
    await entry(V1, 'refund', U('q2'), { ...p1, payment_id: U('y1') }, -10);
    await entry(['مريض 2', 'د. ب', 'ليزر', 'جلدية'], 'arrival_void', U('q3'), { ...p2, visit_id: U('v3') }, -10);
    await entry(V1, 'service_void_credit', U('q4'), { ...p1, order_id: U('o1') });
    await entry(V1, 'method_fix', U('q5'), { payment_id: U('y1') });                                      // no patient written: the receipt's
    await entry(['مريض 1'], 'package_payment', U('y7'), { ...p1, package_id: U('k1') });
    await entry(V1, 'credit_apply', U('q6'), { ...p1, invoice_id: U('i1') });
    await entry(['اسم الحجز', 'د. حجز', 'سونار', 'أشعة'], 'advance_receipt', U('m1')); await entry(['اسم الحجز', 'د. حجز', 'سونار', 'أشعة'], 'advance_refund', U('n1'), null, -10); await entry([], 'advance_receipt', U('m2'));
    await entry([], 'doctor_payout', U('q7'), { provider_id: U('d1') }, -10); await entry([], 'shift_expense', U('q8'), null, -5); await entry([], 'supplier_payout', U('q9'), { patient_id: 'not-an-id', payment_id: null }, -5);
    await db.exec(`insert into ${F}entries(id, source, source_id, amount) values ('${U('ez')}', 'reception_patient_credit', '${U('gone')}', 1)`); rows.push(['no journal line', []]);
    const st = async () => (await db.query(`select public.clinic_finance_account_statement(null, '2026-12-10', '2026-12-10', true, '${U('r1')}') v`)).rows[0].v;
    const KEYS = ['patient_name', 'doctor_names', 'service_names', 'department_names'], bare = v => ({ ...v, rows: v.rows.map(r => Object.fromEntries(Object.entries(r).filter(([x]) => !KEYS.includes(x)))), noncash: v.noncash && { ...v.noncash, rows: v.noncash.rows.map(r => Object.fromEntries(Object.entries(r).filter(([x]) => !KEYS.includes(x)))) } });
    const shape = async () => JSON.stringify((await db.query(`select p.oid::regprocedure::text n, md5(pg_get_functiondef(p.oid)) d, proacl::text g from pg_proc p join pg_namespace s on s.oid = pronamespace where nspname in ('public', 'ro_inner', 'clinic_finance') order by 1`)).rows);
    const s0 = await shape(), b0 = await st(); await db.exec(`set test.scope = 'none'`); const none0 = await st(); await db.exec(`set test.scope = ''`);
    assert.equal(b0.rows[1].patient_name, undefined, 'before: a credit without a name');
    // an unknown body: nothing is applied
    const where = wall ? 'ro_inner' : 'public', def = (await db.query(`select pg_get_functiondef('${where}.${SIG}'::regprocedure) d`)).rows[0].d;
    await db.exec(def.replaceAll('where a.payment_id = p.id) z', 'where a.payment_id = p.id and true) z')); await assert.rejects(() => db.exec(M), /0 مرة بدل 1/); await db.exec('rollback'); await db.exec(def); assert.equal(await shape(), s0);
    await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
    const a = await st(), split = s => (s || '').split('، ').sort().join('، ');
    assert.equal(a.rows.length, rows.length); rows.forEach(([what, want], i) => KEYS.forEach((x, n) => assert.equal(split(a.rows[i][x]), split(want[n]), what + ' ' + x)));
    assert.deepEqual(bare(a), bare(b0), 'amounts, balances, methods and order are the same');
    b0.rows.forEach((r, i) => KEYS.forEach(x => { if (r[x] != null) assert.equal(a.rows[i][x], r[x], 'a name that was there stays'); }));
    const nc = Object.fromEntries(a.noncash.rows.map(r => [r.reference, KEYS.slice(0, 3).map(x => r[x])]));
    assert.deepEqual(nc, { 'REF-y6': ['مريض 2', 'د. أ', 'كشف'], 'REF-y7': ['مريض 1', null, null], 'REF-y8': ['مريض 1', 'د. أ', 'كشف'] });
    await db.exec(`set test.scope = 'none'`); assert.deepEqual(await st(), none0, 'without the finance scope: the answer of before, no name'); await db.exec(`set test.scope = ''`); assert.ok(!JSON.stringify(none0).includes('مريض'));
    for (const f of ['statement_entry_details(uuid)', 'statement_entry_details_invoice(uuid)', 'statement_entry_patient(uuid)', 'statement_payment_people(uuid)', 'statement_visit_people(uuid)', 'statement_orders_people(uuid[])'])
      assert.equal((await db.query(`select has_function_privilege('authenticated', 'clinic_finance.${f}', 'execute') x`)).rows[0].x, false, f + ' closed');
    await db.exec(RB); assert.equal(await shape(), s0, 'exact rollback'); assert.deepEqual(await st(), b0); await db.exec(M); assert.deepEqual(await st(), a, 'applies again');
  } finally { await db.close(); }
}
(async () => {
  assert.equal(part(L, 'body'), part(M, 'body'), 'live dry-run body == migration body'); assert.equal(part(L, 'rollback'), part(RB, 'rollback'), 'live dry-run rollback == rollback file');
  assert.match(L, /\nrollback;\s*$/); assert.ok(!/\bcommit;/i.test(L), 'never commits');
  await run(true); await run(false);
  console.log('PASS every row of a patient\'s money has the patient, and the doctor and service it is tied to'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
