// ci:fast
// Payout cap counts the reception's held fees (20261207760000, PGlite): the REAL migration + rollback over stand-ins of the live pieces
// (doctor_held_fees from accounting allocations, desk_rx_fees with paid / unpaid reception lines, doctor_balance, the real
// doctor_payable_now body and the create check of clinic_finance_doctor_command('payout') with the same expression):
//   Dr. Dina's shape — balance 2,040, a reception case not paid yet (fee 500): before 2,000 passes (the hole); after 2,000 is refused and
//   1,540 passes; payable_now 2,040 → 1,540; tighten only (never higher, for any doctor); grants; guard; rollback = the previous figure.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261207760000_payout_cap_reception_held.sql', RB = 'supabase/rollbacks/20261207760000_payout_cap_reception_held.rollback.sql';
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance;
    create table clinic_finance.alloc(doctor_key text, earned numeric, paid boolean);
    insert into clinic_finance.alloc values ('EMP-46', 0, true), ('EMP-7', 120, false);
    create function clinic_finance.doctor_held_fees(p_key text) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
      select coalesce((select sum(earned) from clinic_finance.alloc where doctor_key = p_key and not paid), 0) $$;
    create table clinic_finance.rx(doctor_key text, fee numeric, paid boolean);
    insert into clinic_finance.rx values ('EMP-46', 500, false), ('EMP-46', 390, true), ('EMP-7', 80, true);
    create function clinic_finance.desk_rx_fees(p_doctor text) returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz, paid boolean)
      language sql stable as $$ select gen_random_uuid(), 'RX', '', 0::numeric, fee, now(), paid from clinic_finance.rx where doctor_key = p_doctor $$;
    create function clinic_finance.doctor_balance(p text) returns numeric language sql stable as $$ select case p when 'EMP-46' then 2040 when 'EMP-7' then 900 else 0 end::numeric $$;
    create function clinic_finance.doctor_payable_now(p_key text) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
      select greatest(0, clinic_finance.doctor_balance(p_key) - clinic_finance.doctor_held_fees(p_key)) $$;
    create table clinic_finance.pending(doctor_key text, gross numeric);
    -- the create check of public.clinic_finance_doctor_command('payout') (20261108260000), same expression
    create function clinic_finance.create_check(p_key text, gross numeric) returns text language plpgsql as $$
      declare bal numeric := clinic_finance.doctor_balance(p_key); held numeric := clinic_finance.doctor_held_fees(p_key); pay numeric := greatest(0, bal - held);
        pend numeric := coalesce((select sum(q.gross) from clinic_finance.pending q where q.doctor_key = p_key), 0);
      begin if gross + pend > pay then raise exception 'المبلغ يتجاوز المستحق للصرف الآن (المتاح %)', greatest(0, pay - pend); end if; return 'ok'; end $$;`);
  const one = async q => Object.values((await db.query(q)).rows[0])[0];
  const before = { dina: Number(await one(`select clinic_finance.doctor_payable_now('EMP-46')`)), other: Number(await one(`select clinic_finance.doctor_payable_now('EMP-7')`)) };
  assert.equal(before.dina, 2040); assert.equal(await one(`select clinic_finance.create_check('EMP-46', 2000)`), 'ok', 'the hole: 2,000 accepted before');
  const M = fs.readFileSync(MIG, 'utf8'); await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/);
  assert.equal(Number(await one(`select clinic_finance.doctor_payable_now('EMP-46')`)), 1540, 'payable now 1,540');
  await assert.rejects(() => db.query(`select clinic_finance.create_check('EMP-46', 2000)`), /يتجاوز المستحق للصرف الآن \(المتاح 1540\)/, '2,000 refused');
  assert.equal(await one(`select clinic_finance.create_check('EMP-46', 1540)`), 'ok', '1,540 passes');
  await assert.rejects(() => db.query(`select clinic_finance.create_check('EMP-46', 1540.01)`), /يتجاوز/);
  assert.equal(Number(await one(`select clinic_finance.doctor_payable_now('EMP-7')`)), before.other, 'paid reception lines are not held: unchanged');
  assert.equal(Number(await one(`select clinic_finance.doctor_held_fees('EMP-7')`)), 120, 'accounting held kept');
  const g = (await db.query(`select has_function_privilege('authenticated','clinic_finance.doctor_held_fees(text)','execute') a,
    has_function_privilege('authenticated','clinic_finance.doctor_held_fees_before_rx(text)','execute') b`)).rows[0];
  assert.deepEqual(g, { a: false, b: false }, 'internal, revoked');
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal(Number(await one(`select clinic_finance.doctor_payable_now('EMP-46')`)), 2040, 'rollback: the previous figure');
  await db.exec(M); assert.equal(Number(await one(`select clinic_finance.doctor_payable_now('EMP-46')`)), 1540, 're-apply');
  console.log('PASS payout cap reception held (mig 20261207760000): payable_now 2,040 → 1,540 for a doctor with an unpaid reception case, the create check refuses 2,000 and passes 1,540, paid reception lines unchanged, accounting held kept, revoked, guard, rollback, re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
