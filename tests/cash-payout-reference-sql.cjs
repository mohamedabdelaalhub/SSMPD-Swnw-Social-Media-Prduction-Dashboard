// ci:fast
// «صلّح اعتماد صرف الدكاترة» (20261204235500, applied on live 2026-12-04 18:42Z), PGlite with the REAL original index definitions
// (20261017010341 / 20261017015715): before it, two approved CASH payouts with the same day reference «نقدي-DD-MM-YYYY» collide;
// after it they both approve, while a duplicate approved BANK reference (and bank vs instapay with the same number) is still refused;
// pending / rejected never collide; the rollback restores the original indexes; the migration applies again.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const ORIG1 = fs.readFileSync('supabase/migrations/20261017010341_clinic_doctor_settlements.sql', 'utf8').split('\n').find((l) => l.includes('create unique index if not exists doctor_paid_reference'));
  const ORIG2 = fs.readFileSync('supabase/migrations/20261017015715_clinic_register_directions_payments.sql', 'utf8').split('\n').find((l) => l.startsWith('create unique index finance_doctor_bank_reference'));
  assert.ok(ORIG1 && ORIG2, 'original index definitions found');
  await db.exec(`create schema clinic_finance;
    create table clinic_finance.doctor_payouts(id serial primary key, doctor_key text, method text, reference text, status text default 'pending');
    ${ORIG1}
    ${ORIG2}`);
  const add = (m, ref, st = 'pending') => db.query(`insert into clinic_finance.doctor_payouts(doctor_key, method, reference, status) values ('D1', '${m}', '${ref}', '${st}') returning id`).then((r) => r.rows[0].id);
  const approve = (id) => db.query(`update clinic_finance.doctor_payouts set status = 'approved' where id = ${id}`);
  // the bug, with the original indexes
  const c1 = await add('cash', 'نقدي-04-12-2026'), c2 = await add('cash', 'نقدي-04-12-2026'); await approve(c1);
  await assert.rejects(approve(c2), /duplicate key|unique/, 'before: the second same-day cash payout cannot be approved');
  // the fix
  const M = fs.readFileSync('supabase/migrations/20261204235500_cash_payout_reference_not_unique.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261204235500_cash_payout_reference_not_unique.rollback.sql', 'utf8');
  assert.match(M, /APPLIED ON LIVE 2026-12-04 18:42Z/);
  await db.exec(M);
  await approve(c2); const c3 = await add('cash', 'نقدي-04-12-2026', 'approved');
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.doctor_payouts where method = 'cash' and status = 'approved' and reference = 'نقدي-04-12-2026'`)).rows[0].n, 3, 'three same-day cash payouts approved');
  const b1 = await add('bank', 'TRX-77'); await approve(b1);
  const b2 = await add('bank', 'TRX-77'); await assert.rejects(approve(b2), /duplicate key|unique/, 'a duplicate bank reference is still refused');
  const i1 = await add('instapay', 'TRX-77'); await assert.rejects(approve(i1), /duplicate key|unique/, 'bank and instapay still share one namespace');
  await add('bank', 'TRX-77'); await add('bank', 'TRX-77', 'rejected'); // pending / rejected never collide
  const idx = (await db.query(`select indexname, indexdef from pg_indexes where schemaname = 'clinic_finance' order by indexname`)).rows;
  assert.deepEqual(idx.map((r) => r.indexname).filter((n) => n !== 'doctor_payouts_pkey'), ['doctor_paid_reference', 'finance_doctor_bank_reference']);
  assert.ok(idx.filter((r) => r.indexname !== 'doctor_payouts_pkey').every((r) => /UNIQUE/.test(r.indexdef) && /<> 'cash'/.test(r.indexdef)), 'both unique, cash excluded');
  // rollback: refuses while duplicates exist (documented), works once they are renamed
  await assert.rejects(db.exec(R), /could not create unique index|duplicate/); await db.exec('rollback');
  await db.exec(`update clinic_finance.doctor_payouts set reference = reference || '-' || id where method = 'cash'`);
  await db.exec(R);
  assert.ok((await db.query(`select indexdef from pg_indexes where indexname = 'doctor_paid_reference'`)).rows[0].indexdef.indexOf("<> 'cash'") < 0, 'rollback restores the original');
  await db.exec(M); console.log('cash-payout-reference-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
