// ci:fast
// 20261211100000 «سلّمت الفلوس للدكتور» (PGlite) on the exact payout_branch_guard body of 20261210140000:
//   - before: an UPDATE on desk_payouts (handover / receipt) fails «record "new" has no field "status"»;
//   - after: the handover and the receipt save; branch_id still can't change on either table; approving a doctor_payouts row over the
//     branch balance is still refused and within the balance still passes;
//   - anchor exactly once (second run refused), the rollback restores the body byte for byte.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const SRC = R('supabase/migrations/20261210140000_doctor_balance_per_branch.sql');
const a = SRC.indexOf('create function clinic_finance.payout_branch_guard()'), b = SRC.indexOf('end $$;', a) + 7;
const GUARD = SRC.slice(a, b);
const MIG = R('supabase/migrations/20261211100000_desk_payout_handover_fix.sql'), RB = R('supabase/rollbacks/20261211100000_desk_payout_handover_fix.rollback.sql');
const B1 = '00000000-0000-4000-8000-000000000002', B2 = 'b0000000-0000-4000-8000-000000000002';
const P1 = '00000000-0000-4000-8000-000000000101', W1 = '00000000-0000-4000-8000-000000000201';
const err = async (p, re, m) => { let e = null; try { await p; } catch (x) { e = x; } assert.ok(e, m + ': should fail'); assert.match(e.message, re, m); };
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_finance;
    create table clinic_finance.doctor_payouts(id uuid primary key, doctor_key text, gross numeric, status text, branch_id uuid, shift_id uuid, payload jsonb default '{}');
    create table clinic_finance.desk_payouts(payout_id uuid primary key, workspace_id uuid, branch_id uuid, handed_at timestamptz, handed_by uuid, receipt_path text);
    create table clinic_finance.bal(doctor_key text, branch_id uuid, amount numeric);
    create function clinic_finance.doctor_balance(k text, br uuid[]) returns numeric language sql stable as $$ select coalesce(sum(amount),0) from clinic_finance.bal where doctor_key = k and branch_id = any(br) $$;
    create function clinic_finance.ws_branch(w uuid) returns uuid language sql stable as $$ select '${B1}'::uuid $$;
    create function clinic_finance.payout_branch(s uuid, h uuid) returns uuid language sql stable as $$ select coalesce(h, '${B1}'::uuid) $$;
    ${GUARD}
    create trigger aa_payout_branch before insert or update on clinic_finance.doctor_payouts for each row execute function clinic_finance.payout_branch_guard();
    create trigger aa_desk_payout_branch before insert or update on clinic_finance.desk_payouts for each row execute function clinic_finance.payout_branch_guard();
    insert into clinic_finance.bal values ('EMP-1','${B1}',1000);
    insert into clinic_finance.doctor_payouts(id, doctor_key, gross, status) values ('${P1}','EMP-1',825,'approved');
    insert into clinic_finance.desk_payouts(payout_id, workspace_id) values ('${P1}','${W1}');`);
  const body = async () => (await db.query(`select pg_get_functiondef('clinic_finance.payout_branch_guard()'::regprocedure) d`)).rows[0].d;
  const before = await body();
  await err(db.query(`update clinic_finance.desk_payouts set handed_at = now() where payout_id = '${P1}'`), /record "new" has no field "status"/, 'the bug before the fix');

  await db.exec(MIG);
  await db.query(`update clinic_finance.desk_payouts set handed_at = now() where payout_id = '${P1}'`);
  await db.query(`update clinic_finance.desk_payouts set receipt_path = '${P1}/r.jpg' where payout_id = '${P1}'`);
  const r = (await db.query(`select handed_at is not null h, receipt_path p, branch_id from clinic_finance.desk_payouts`)).rows[0];
  assert.ok(r.h); assert.equal(r.p, P1 + '/r.jpg'); assert.equal(r.branch_id, B1, 'desk row keeps the payout branch');
  await err(db.query(`update clinic_finance.desk_payouts set branch_id = '${B2}'`), /فرع الصرف ثابت/, 'desk branch fixed');
  await err(db.query(`update clinic_finance.doctor_payouts set branch_id = '${B2}'`), /فرع الصرف ثابت/, 'payout branch fixed');
  const P2 = '00000000-0000-4000-8000-000000000102', P3 = '00000000-0000-4000-8000-000000000103';
  await db.query(`insert into clinic_finance.doctor_payouts(id, doctor_key, gross, status) values ('${P2}','EMP-1',100,'rejected'),('${P3}','EMP-1',5000,'rejected')`);
  await db.query(`update clinic_finance.doctor_payouts set status = 'approved' where id = '${P2}'`);
  await err(db.query(`update clinic_finance.doctor_payouts set status = 'approved' where id = '${P3}'`), /أقل من مبلغ الصرف/, 'approval over the branch balance still refused');
  await err(db.exec(MIG), /already exists|موجودة 0 مرة/, 'second run refused'); await db.exec('rollback');

  await db.exec(RB);
  assert.equal(await body(), before, 'rollback restores the body exactly');
  await err(db.query(`update clinic_finance.desk_payouts set handed_at = now()`), /has no field "status"/, 'rollback brings the old behaviour back');
  console.log('desk-payout-handover-fix-sql: PASS');
})().catch(e => { console.error(e); process.exit(1); });
// the live dry-run carries the exact body
{ const L = R('tests/desk-payout-handover-fix-live-rollback.sql');
  assert.equal(L.slice(L.indexOf('-- >>> body >>>\n') + 16, L.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  assert.match(L.trim(), /rollback;$/); }
