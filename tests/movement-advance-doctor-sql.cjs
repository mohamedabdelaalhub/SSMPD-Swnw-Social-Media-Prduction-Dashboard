// ci:fast
// 20261230360000: the doctor on a receipt taken as «رصيد مقدم للمريض». The REAL movement_people (20261205010000) and the REAL statement helpers (20261228110000).
// Used later → the doctor(s) of the services it paid; else the visit written on it when it was taken; else «—». Never from the patient, the amount or another branch.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const name = '20261230360000_movement_advance_doctor', rd = f => fs.readFileSync(f, 'utf8');
const M = rd(`supabase/migrations/${name}.sql`), RB = rd(`supabase/rollbacks/${name}.rollback.sql`), L = rd('tests/movement-advance-doctor-live-rollback.sql');
const part = (s, n) => s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0], cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); assert.ok(i >= 0 && j > i, a); return s.slice(i, j); };
const U = n => '00000000-0000-0000-0000-' + Buffer.from(n).toString('hex').padStart(12, '0');
const P = rd('supabase/migrations/20261205010000_movement_payer_name.sql'), S = rd('supabase/migrations/20261228110000_statement_patient_names.sql');
const people = cut(P, 'create or replace function clinic_finance.movement_people', 'revoke all on function clinic_finance.movement_people');
const helpers = cut(S, 'create function clinic_finance.statement_orders_people', 'revoke all on function clinic_finance.statement_orders_people') + cut(S, 'create function clinic_finance.statement_visit_people', 'revoke all on function clinic_finance.statement_visit_people');
(async () => {
  assert.equal(part(L, 'body'), part(M, 'body'), 'live dry-run body == migration body'); assert.equal(part(L, 'rollback'), part(RB, 'rollback'), 'live dry-run rollback == rollback file');
  assert.match(L, /\nrollback;\s*$/); assert.ok(!/\bcommit;/i.test(L), 'never commits');
  const db = new PGlite(), R = 'clinic_reception.';
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_finance; create schema clinic_reception;
    create table clinic_finance.movement_people_saved_defs(name text primary key, def text not null);
    create table ${R}patients(id uuid primary key, name text); create table ${R}providers(id uuid primary key, name text, department text, branch text); create table ${R}services(id uuid primary key, name text, department text);
    create table ${R}appointments(id uuid primary key, provider_id uuid, service_id uuid, payer_kind text, payer_entity_name text);
    create table ${R}visits(id uuid primary key, workspace_id uuid, appointment_id uuid);
    create table ${R}orders(id uuid primary key, visit_id uuid, service_id uuid, provider_id uuid, status text, snapshot jsonb default '{}');
    create table ${R}order_quotes(order_id uuid primary key, snapshot jsonb); create table ${R}invoices(id uuid primary key, workspace_id uuid, visit_id uuid, order_id uuid);
    create table ${R}entities(id uuid primary key, name text); create table ${R}claims(invoice_id uuid, entity_id uuid);
    create table ${R}payments(id uuid primary key, workspace_id uuid, patient_id uuid, package_id uuid); create table ${R}allocations(id uuid primary key, payment_id uuid, invoice_id uuid);
    create table ${R}payment_visits(payment_id uuid primary key, visit_id uuid, how text); create table ${R}credit_uses(allocation_id uuid, payment_id uuid);
    create table ${R}journal(id uuid primary key, dimensions jsonb);
    ${people} revoke all on function clinic_finance.movement_people(uuid) from public; grant execute on function clinic_finance.movement_people(uuid) to service_role; ${helpers}`);
  const ins = (t, ...rows) => db.exec(`insert into ${R}${t} values ${rows.map(r => '(' + r.map(v => v === null ? 'null' : typeof v === 'object' ? `'${JSON.stringify(v)}'` : `'${v}'`).join(',') + ')').join(',')}`);
  await ins('patients', [U('p1'), 'مريض 1'], [U('p2'), 'مريض 2']);
  await ins('providers', [U('d1'), 'د. أ', 'أسنان', 'فرع أ'], [U('d2'), 'د. ب', 'جلدية', 'فرع أ'], [U('z1'), 'د. ز', 'أشعة', 'فرع ب']); await ins('services', [U('s1'), 'كشف', 'أسنان']);
  await ins('appointments', [U('a1'), U('d1'), U('s1'), null, null], [U('a2'), U('d2'), U('s1'), null, null], [U('a3'), U('z1'), U('s1'), null, null]);
  // wA = one branch, wZ = the other. v1 booking of d1, two services (d1, d2) + one cancelled; v2 booking of d2, its only service cancelled; v3 whole-visit invoice; vz the other branch
  await ins('visits', [U('v1'), U('wA'), U('a1')], [U('v2'), U('wA'), U('a2')], [U('v3'), U('wA'), U('a1')], [U('vz'), U('wZ'), U('a3')]);
  await ins('orders', [U('o1'), U('v1'), U('s1'), U('d1'), 'completed', {}], [U('o2'), U('v1'), U('s1'), U('d2'), 'ordered', {}], [U('o3'), U('v2'), U('s1'), U('d1'), 'cancelled', {}],
    [U('o4'), U('v3'), U('s1'), U('d2'), 'completed', {}], [U('o5'), U('v3'), U('s1'), U('d1'), 'cancelled', {}], [U('oz'), U('vz'), U('s1'), U('z1'), 'completed', {}]);
  await ins('invoices', [U('i1'), U('wA'), U('v1'), U('o1')], [U('i2'), U('wA'), U('v1'), U('o2')], [U('i3'), U('wA'), U('v3'), null], [U('iz'), U('wZ'), U('vz'), U('oz')]);
  const want = {}, pay = async (id, w, doc, o = {}) => { want[id] = doc; await ins('payments', [U(id), U(w), U(w === 'wA' ? 'p1' : 'p2'), o.pkg ? U('k1') : null]);
    if (o.vis || o.how) await ins('payment_visits', [U(id), o.vis ? U(o.vis) : null, o.how]); for (const [n, i] of (o.used || []).entries()) { await ins('allocations', [U(id + n), null, U(i)]); await ins('credit_uses', [U(id + n), U(id)]); }
    if (o.paid) await ins('allocations', [U(id + 'x'), U(id), U(o.paid)]); };
  await pay('y1', 'wA', 'د. أ، د. ب', { vis: 'v1', how: 'screen' });                       // taken for a visit: its doctors
  await pay('y2', 'wA', 'د. ب', { vis: 'v2', how: 'screen' });                             // no service left: the booking's doctor, not the cancelled service's
  await pay('y3', 'wA', 'د. ب', { vis: 'v2', how: 'screen', used: ['i3'] });               // used later on a whole-visit invoice: its live services
  await pay('y4', 'wA', 'د. أ', { vis: 'v2', how: 'screen', used: ['i1'] });               // used later: the service it paid, not the visit it was taken for, nor that visit's other service
  await pay('y5', 'wA', 'د. أ، د. ب', { used: ['i1', 'i2'] });                             // taken for nothing, used on two services
  await pay('y6', 'wA', null); await pay('y7', 'wA', null, { how: 'unknown' }); await pay('y8', 'wA', null, { how: 'group' });
  await pay('y9', 'wA', null, { vis: 'v1', how: 'one_visit' }); await pay('q1', 'wA', null, { vis: 'v1', how: 'same_amount' });   // worked out by the server: never shown
  await pay('q2', 'wA', null, { vis: 'v1', how: 'screen', pkg: true });                    // a package payment is not an advance
  await pay('q3', 'wA', 'د. أ', { vis: 'v2', how: 'screen', paid: 'i1' });                 // paid an invoice straight: exactly as before
  await pay('z2', 'wZ', 'د. ز', { vis: 'vz', how: 'screen' }); await pay('z3', 'wZ', 'د. ز', { used: ['iz'] });
  await pay('z4', 'wZ', null, { vis: 'v1', how: 'screen' }); await pay('z5', 'wZ', null, { used: ['i1'] }); await pay('q4', 'wA', null, { vis: 'vz', how: 'screen' }); await pay('q5', 'wA', null, { used: ['iz'] });   // a link into the other branch: nothing
  await ins('journal', [U('j1'), { patient_id: U('p1'), invoice_id: U('i1') }], [U('j2'), { provider_id: U('d2') }], [U('j3'), {}]);
  const ids = [...Object.keys(want), 'j1', 'j2', 'j3', 'no'], all = async () => Object.fromEntries((await db.query(`select x.id, clinic_finance.movement_people(x.id) v from unnest(array[${ids.map(i => `'${U(i)}'`)}]::uuid[]) x(id)`)).rows.map(r => [ids.find(i => U(i) === r.id), r.v]));
  const shape = async () => JSON.stringify((await db.query(`select p.oid::regprocedure::text n, md5(pg_get_functiondef(p.oid)) d, proacl::text g from pg_proc p join pg_namespace s on s.oid = pronamespace where nspname = 'clinic_finance' order by 1`)).rows);
  const bare = v => Object.fromEntries(Object.entries(v).map(([k, x]) => [k, x && Object.fromEntries(Object.entries(x).filter(([y]) => y !== 'doctor_names'))])), sort = s => s && s.split('، ').sort().join('، ');
  const s0 = await shape(), b0 = await all();
  assert.equal(b0.y1.doctor_names, null, 'before: an advance without a doctor'); assert.equal(b0.q3.doctor_names, 'د. أ');
  // another body on the server: nothing is applied
  const def = (await db.query(`select pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure) d`)).rows[0].d;
  await db.exec(def.replace('distinct pr.name', 'distinct  pr.name')); await assert.rejects(() => db.exec(M), /نص الدالة على السيرفر مختلف/); await db.exec('rollback'); await db.exec(def); assert.equal(await shape(), s0);
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const a = await all();
  for (const [k, d] of Object.entries(want)) assert.equal(sort(a[k].doctor_names), sort(d), k);
  assert.deepEqual(bare(a), bare(b0), 'patient, department, branch and payer are the same'); for (const k of ['j1', 'j2', 'j3', 'no', 'q3']) assert.deepEqual(a[k], b0[k], k + ' as before');
  const can = async (who, f) => (await db.query(`select has_function_privilege('${who}', 'clinic_finance.${f}(uuid)', 'execute') x`)).rows[0].x;
  for (const who of ['authenticated', 'anon', 'service_role']) assert.equal(await can(who, 'movement_advance_doctor'), false, who); assert.equal(await can('authenticated', 'movement_people'), false); assert.equal(await can('service_role', 'movement_people'), true, 'rights kept');
  await db.exec(RB); assert.equal(await shape(), s0, 'exact rollback'); assert.deepEqual(await all(), b0); await assert.rejects(() => db.exec(RB)); await db.exec('rollback'); await db.exec(M); assert.deepEqual(await all(), a, 'applies again');
  console.log('PASS the doctor on an advance: only from a record of the same branch'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
