// ci:fast
// «اسم المريض / القسم / الطبيب» (owner 2026-12-04, 20261204100000, PGlite): the REAL migration + rollback over a stand-in of
// clinic_finance_shift_movements that carries the same 'wallet_kind' anchor, and the REAL statement_invoice_people of 20261201230000.
//   movements: a receipt → patient / doctors («، » between two) / departments / branch of its invoices; a refund journal line → its
//   patient + its invoice's doctor; a provider payout journal line → that doctor + department; an expense row → no new key at all;
//   every old key unchanged. statement_invoice_people: + department_names, doctor_names / service_names unchanged.
//   helpers closed to authenticated; the rollback restores both bodies and drops the helper; the migration applies again;
//   the live dry-run carries the exact migration body.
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
    create table clinic_reception.orders(id uuid primary key, visit_id uuid, service_id uuid, provider_id uuid, snapshot jsonb, status text default 'done');
    create table clinic_reception.invoices(id uuid primary key, order_id uuid, visit_id uuid);
    create table clinic_reception.payments(id uuid primary key, patient_id uuid, wallet_kind text);
    create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), payment_id uuid, invoice_id uuid);
    create table clinic_reception.journal(id uuid primary key, dimensions jsonb);
    create table public.mv(at_time timestamptz, source_id uuid, direction text, title text, amount numeric);
    create function public.clinic_finance_shift_movements(p_shift uuid default null,p_from date default null,p_to date default null,p_cashier uuid default null,p_register uuid default null)
    returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
    declare v_rows jsonb; begin
     select coalesce(jsonb_agg(jsonb_build_object('at',a.at_time,'direction',a.direction,'title',a.title,'amount',a.amount,'source_id',a.source_id,'receipt_no',null,'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id)) order by a.at_time),'[]')
       into v_rows from public.mv a;
     return jsonb_build_object('movements',v_rows);
    end $$;
    grant execute on function public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid) to authenticated;
    ${people}
    revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;
    insert into clinic_reception.patients values ('${U(1)}','مريض أ'),('${U(2)}','مريض ب');
    insert into clinic_reception.providers values ('${U(11)}','د. سامي','الباطنة','حدائق الأهرام'),('${U(12)}','د. هالة','الأشعة','حدائق الأهرام');
    insert into clinic_reception.services values ('${U(21)}','كشف باطنة','الباطنة'),('${U(22)}','سونار','الأشعة');
    insert into clinic_reception.orders values ('${U(31)}','${U(41)}','${U(21)}','${U(11)}','{"department":"الباطنة"}','done'),('${U(32)}','${U(41)}','${U(22)}','${U(12)}','{}','done'),
      ('${U(33)}','${U(41)}','${U(22)}','${U(12)}','{}','cancelled');
    insert into clinic_reception.invoices values ('${U(51)}','${U(31)}','${U(41)}'),('${U(52)}',null,'${U(41)}');
    insert into clinic_reception.payments values ('${U(61)}','${U(1)}',null),('${U(62)}','${U(2)}','vodafone');
    insert into clinic_reception.allocations(payment_id,invoice_id) values ('${U(61)}','${U(51)}'),('${U(62)}','${U(52)}');
    insert into clinic_reception.journal values ('${U(71)}','{"patient_id":"${U(1)}","invoice_id":"${U(51)}"}'),('${U(72)}','{"provider_id":"${U(12)}"}');
    insert into public.mv values ('2026-12-03 08:00Z','${U(61)}','in','مريض أ',500),('2026-12-03 09:00Z','${U(62)}','in','مريض ب',1000),
      ('2026-12-03 10:00Z','${U(71)}','out','مريض أ',-100),('2026-12-03 11:00Z','${U(72)}','out','صرف أتعاب طبيب',-300),('2026-12-03 12:00Z','${U(81)}','out','مصروف',-50);`);
  const mov = async () => (await db.query('select public.clinic_finance_shift_movements() r')).rows[0].r.movements;
  const sip = async (id) => (await db.query(`select clinic_finance.statement_invoice_people('${id}') r`)).rows[0].r;
  const before = await mov(), sipBefore = [await sip(U(51)), await sip(U(52))];
  const M = fs.readFileSync('supabase/migrations/20261204100000_movement_people_department.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261204100000_movement_people_department.rollback.sql', 'utf8');
  await db.exec(M);
  const after = await mov();
  const NEW = ['patient_name', 'doctor_names', 'department_names', 'branch'];
  after.forEach((r, i) => { const o = { ...r }; NEW.forEach((k) => delete o[k]); assert.deepEqual(o, before[i], 'old keys unchanged, row ' + i); });
  assert.deepEqual([after[0].patient_name, after[0].doctor_names, after[0].department_names, after[0].branch], ['مريض أ', 'د. سامي', 'الباطنة', 'حدائق الأهرام'], 'receipt on an order invoice');
  assert.equal(after[1].patient_name, 'مريض ب'); assert.deepEqual(after[1].doctor_names.split('، ').sort(), ['د. سامي', 'د. هالة'].sort(), 'visit invoice: two doctors, cancelled order ignored');
  assert.deepEqual(after[1].department_names.split('، ').sort(), ['الأشعة', 'الباطنة'].sort(), 'department from the order snapshot, else the service');
  assert.deepEqual([after[2].patient_name, after[2].doctor_names, after[2].department_names], ['مريض أ', 'د. سامي', 'الباطنة'], 'refund journal line');
  assert.deepEqual([after[3].patient_name, after[3].doctor_names, after[3].department_names], [null, 'د. هالة', 'الأشعة'], 'doctor payout journal line');
  assert.ok(NEW.every((k) => !(k in after[4])), 'expense: no new key');
  const s1 = await sip(U(51)), s2 = await sip(U(52));
  assert.equal(s1.department_names, 'الباطنة'); assert.equal(s1.doctor_names, sipBefore[0].doctor_names); assert.equal(s2.service_names, sipBefore[1].service_names);
  const priv = async (f) => (await db.query(`select has_function_privilege('authenticated', '${f}', 'execute') p`)).rows[0].p;
  assert.equal(await priv('clinic_finance.movement_people(uuid)'), false); assert.equal(await priv('clinic_finance.statement_invoice_people(uuid)'), false);
  assert.equal(await priv('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'), true, 'movements still callable');
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/, 'guard: once only'); await db.exec('rollback');
  await db.exec(R);
  assert.deepEqual(await mov(), before, 'rollback restores the movements'); assert.deepEqual([await sip(U(51)), await sip(U(52))], sipBefore, 'rollback restores the statement helper');
  assert.equal((await db.query(`select to_regprocedure('clinic_finance.movement_people(uuid)') p`)).rows[0].p, null);
  await db.exec(M); assert.equal((await mov())[0].department_names, 'الباطنة', 'applies again');
  const LIVE = fs.readFileSync('tests/movement-people-department-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  assert.match(LIVE, /f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb/); assert.match(LIVE, /dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3/); assert.match(LIVE, /financial_manager/); assert.match(LIVE, /\nrollback;\s*$/);
  console.log('movement-people-department-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
