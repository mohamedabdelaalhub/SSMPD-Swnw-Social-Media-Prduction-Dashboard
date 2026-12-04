// ci:fast
// «جهة التعاقد أو سونو» (20261205010000, PGlite): the REAL migrations 20261204100000 + 20261205010000 and the REAL rollback over a
// stand-in of clinic_finance_shift_movements (same 'wallet_kind' anchor). payer_names = the order quote entity, else the insurance
// claim entity, else the booking's contract / union name; a self-pay receipt / expense / doctor payout → null (the UI writes «سونو»).
// Every other key unchanged; helper closed to authenticated; rollback restores the previous body; applies again; once only;
// the live dry-run carries the exact migration body and runs as financial_manager, general_manager and super_admin.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const U = (n) => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
  const OLD = fs.readFileSync('supabase/migrations/20261201230000_treasury_statement_details.sql', 'utf8');
  const people = OLD.slice(OLD.indexOf('create function clinic_finance.statement_invoice_people'), OLD.indexOf('revoke all on function clinic_finance.statement_invoice_people'));
  await db.exec(`create role authenticated; create role anon;
    create schema clinic_finance; create schema clinic_reception;
    create table clinic_reception.patients(id uuid primary key, name text);
    create table clinic_reception.providers(id uuid primary key, name text, department text, branch text);
    create table clinic_reception.services(id uuid primary key, name text, department text);
    create table clinic_reception.appointments(id uuid primary key, payer_kind text, payer_entity_name text);
    create table clinic_reception.visits(id uuid primary key, appointment_id uuid);
    create table clinic_reception.orders(id uuid primary key, visit_id uuid, service_id uuid, provider_id uuid, snapshot jsonb, status text default 'done');
    create table clinic_reception.order_quotes(order_id uuid primary key, snapshot jsonb);
    create table clinic_reception.invoices(id uuid primary key, order_id uuid, visit_id uuid);
    create table clinic_reception.entities(id uuid primary key, name text);
    create table clinic_reception.claims(id uuid primary key default gen_random_uuid(), invoice_id uuid unique, entity_id uuid);
    create table clinic_reception.payments(id uuid primary key, patient_id uuid, wallet_kind text);
    create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), payment_id uuid, invoice_id uuid);
    create table clinic_reception.journal(id uuid primary key, dimensions jsonb);
    create table public.mv(at_time timestamptz, source_id uuid, direction text, title text, amount numeric);
    create function public.clinic_finance_shift_movements(p_shift uuid default null,p_from date default null,p_to date default null,p_cashier uuid default null,p_register uuid default null)
    returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
    declare v_rows jsonb; begin
     select coalesce(jsonb_agg(jsonb_build_object('at',a.at_time,'direction',a.direction,'title',a.title,'amount',a.amount,'source_id',a.source_id,'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id)) order by a.at_time),'[]')
       into v_rows from public.mv a;
     return jsonb_build_object('movements',v_rows);
    end $$;
    grant execute on function public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid) to authenticated;
    ${people}
    insert into clinic_reception.patients values ('${U(1)}','مريض أ'),('${U(2)}','مريض ب'),('${U(3)}','مريض ج'),('${U(4)}','مريض د');
    insert into clinic_reception.providers values ('${U(11)}','د. سامي','الباطنة','حدائق الأهرام'),('${U(12)}','د. هالة','الأشعة','حدائق الأهرام');
    insert into clinic_reception.services values ('${U(21)}','كشف باطنة','الباطنة'),('${U(22)}','سونار','الأشعة');
    insert into clinic_reception.appointments values ('${U(91)}','cash',null),('${U(92)}','contract','شركة من الحجز'),('${U(93)}','union','نقابة تجريبية'),('${U(94)}','contract','اسم قديم');
    insert into clinic_reception.visits values ('${U(41)}','${U(91)}'),('${U(42)}','${U(92)}'),('${U(43)}','${U(93)}'),('${U(44)}','${U(94)}');
    insert into clinic_reception.orders values ('${U(31)}','${U(41)}','${U(21)}','${U(11)}','{}','done'),('${U(32)}','${U(42)}','${U(22)}','${U(12)}','{}','done'),
      ('${U(33)}','${U(43)}','${U(21)}','${U(11)}','{}','done'),('${U(34)}','${U(44)}','${U(22)}','${U(12)}','{}','done');
    insert into clinic_reception.order_quotes values ('${U(32)}','{"entity_name":"شركة تأمين تجريبية"}');
    insert into clinic_reception.invoices values ('${U(51)}','${U(31)}','${U(41)}'),('${U(52)}','${U(32)}','${U(42)}'),('${U(53)}','${U(33)}','${U(43)}'),('${U(54)}','${U(34)}','${U(44)}');
    insert into clinic_reception.entities values ('${U(81)}','شركة تأمين تجريبية'),('${U(82)}','جهة المطالبة');
    insert into clinic_reception.claims(invoice_id, entity_id) values ('${U(52)}','${U(81)}');
    insert into clinic_reception.payments values ('${U(61)}','${U(1)}',null),('${U(62)}','${U(2)}',null),('${U(63)}','${U(3)}',null),('${U(64)}','${U(4)}',null);
    insert into clinic_reception.allocations(payment_id,invoice_id) values ('${U(61)}','${U(51)}'),('${U(62)}','${U(52)}'),('${U(63)}','${U(53)}'),('${U(64)}','${U(54)}');
    insert into clinic_reception.journal values ('${U(71)}','{"patient_id":"${U(2)}","invoice_id":"${U(52)}"}'),('${U(72)}','{"provider_id":"${U(12)}"}');
    insert into public.mv values ('2026-12-03 08:00Z','${U(61)}','in','مريض أ',500),('2026-12-03 09:00Z','${U(62)}','in','مريض ب',300),('2026-12-03 09:30Z','${U(63)}','in','مريض ج',700),
      ('2026-12-03 09:45Z','${U(64)}','in','مريض د',200),('2026-12-03 10:00Z','${U(71)}','out','مريض ب',-100),('2026-12-03 11:00Z','${U(72)}','out','صرف أتعاب طبيب',-300),('2026-12-03 12:00Z','${U(99)}','out','مصروف',-50);`);
  const mov = async () => (await db.query('select public.clinic_finance_shift_movements() r')).rows[0].r.movements;
  await db.exec(fs.readFileSync('supabase/migrations/20261204100000_movement_people_department.sql', 'utf8'));
  const before = await mov();
  const M = fs.readFileSync('supabase/migrations/20261205010000_movement_payer_name.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261205010000_movement_payer_name.rollback.sql', 'utf8');
  await db.exec(M);
  const after = await mov();
  after.forEach((r, i) => { const o = { ...r }; delete o.payer_names; assert.deepEqual(o, before[i], 'old keys unchanged, row ' + i); });
  assert.deepEqual(after.map((r) => r.payer_names), [null, 'شركة تأمين تجريبية', 'نقابة تجريبية', 'اسم قديم', 'شركة تأمين تجريبية', null, undefined],
    'self-pay → null (UI «سونو»); quote + claim + booking agree → one name; union; contract booking without quote; refund of the insured invoice; doctor payout → null; expense → no key');
  await db.exec(`update clinic_reception.claims set entity_id = '${U(82)}'`);
  assert.equal((await mov())[1].payer_names, 'شركة تأمين تجريبية', 'the order quote comes first');
  await db.exec(`delete from clinic_reception.order_quotes`);
  assert.equal((await mov())[1].payer_names, 'جهة المطالبة', 'no quote → the claim entity (before the booking name)');
  await db.exec(`delete from clinic_reception.claims`);
  assert.equal((await mov())[1].payer_names, 'شركة من الحجز', 'no quote, no claim → the booking contract name');
  await db.exec(`insert into clinic_reception.order_quotes values ('${U(32)}','{"entity_name":"شركة تأمين تجريبية"}'), ('${U(31)}','{"entity_name":"جهة ثانية"}');
    update clinic_reception.orders set visit_id = '${U(41)}' where id = '${U(32)}'; update clinic_reception.invoices set order_id = null where id = '${U(51)}'`);
  assert.equal((await mov())[0].payer_names.split('، ').sort().join('|'), ['جهة ثانية', 'شركة تأمين تجريبية'].sort().join('|'), 'a visit invoice with two entities → both, «، » between');
  await db.exec(`delete from clinic_reception.order_quotes where order_id = '${U(31)}'; update clinic_reception.orders set visit_id = '${U(42)}' where id = '${U(32)}';
    update clinic_reception.invoices set order_id = '${U(31)}' where id = '${U(51)}'; insert into clinic_reception.claims(invoice_id, entity_id) values ('${U(52)}','${U(81)}')`);
  assert.deepEqual((await mov()).map((r) => r.payer_names), [null, 'شركة تأمين تجريبية', 'نقابة تجريبية', 'اسم قديم', 'شركة تأمين تجريبية', null, undefined], 'data restored');
  const priv = async (f) => (await db.query(`select has_function_privilege('authenticated', '${f}', 'execute') p`)).rows[0].p;
  assert.equal(await priv('clinic_finance.movement_people(uuid)'), false, 'helper closed'); assert.equal(await priv('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'), true);
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/, 'once only'); await db.exec('rollback');
  await db.exec(R);
  assert.deepEqual(await mov(), before, 'rollback restores the previous body');
  assert.equal(await priv('clinic_finance.movement_people(uuid)'), false);
  await db.exec(M); assert.equal((await mov())[2].payer_names, 'نقابة تجريبية', 'applies again');
  // the old rollback of 20261204100000 still works on top (drops the helper + saved defs)
  await db.exec(fs.readFileSync('supabase/rollbacks/20261204100000_movement_people_department.rollback.sql', 'utf8'));
  assert.ok(!('payer_names' in (await mov())[0]) && !('patient_name' in (await mov())[0]), 'full rollback chain');
  const LIVE = fs.readFileSync('tests/movement-payer-name-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  ['financial_manager', 'general_manager', 'super_admin'].forEach((r) => assert.match(LIVE, new RegExp("'" + r + "'")));
  assert.match(LIVE, /f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb/); assert.match(LIVE, /\nrollback;\s*$/);
  console.log('movement-payer-name-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
