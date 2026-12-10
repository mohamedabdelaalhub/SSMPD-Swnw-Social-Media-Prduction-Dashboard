// ci:fast
// Ops 2026-12-10 supabase/ops/20261210_active_branch_reset_sono(.sql | _dry_run.sql) (PGlite): the two admins picked on «زمزم» go back to Sono
// with one audit row each; the dry-run keeps nothing; a re-run changes nothing; any other row (another admin, or one on another branch) is left alone.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync('supabase/ops/20261210_active_branch_reset_sono' + f + '.sql', 'utf8');
const APPLY = R(''), DRY = R('_dry_run');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const A1 = 'fefb0277-bc1b-4cfe-a4a2-91a4d9d5689c', A2 = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', OTHER = '00000000-0000-4000-8000-0000000000aa';
assert.equal(DRY.replace(/^-- DRY-RUN.*\n/m, '').replace(/rollback;\s*$/, ''), APPLY.replace(/^-- APPLY\. Dry-run first.*\n/m, '').replace(/commit;\s*$/, ''), 'the dry-run carries the apply body');
assert.match(DRY.trim(), /rollback;$/); assert.match(APPLY.trim(), /commit;$/); assert(!/[؀-ۿ]{3,}\s+[؀-ۿ]{3,}\s*\(admin/.test(APPLY));
(async () => {
  const db = new PGlite();
  await db.exec(`create schema clinic_finance; create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid, updated_at timestamptz);
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    insert into public.admin_active_branch values ('${A1}','${ZM}',now()),('${A2}','${ZM}',now()),('${OTHER}','${ZM}',now());`);
  const rows = async () => (await db.query('select admin_id, branch_id from public.admin_active_branch order by admin_id')).rows.map(r => [r.admin_id, r.branch_id]);
  const start = await rows();
  const okOf = r => r.filter(x => x.rows && x.rows.length && 'all_ok' in x.rows[0])[0].rows[0].all_ok;
  assert.equal(okOf(await db.exec(DRY)), true); assert.deepEqual(await rows(), start, 'dry-run keeps nothing');
  assert.equal((await db.query('select count(*)::int n from clinic_finance.audit')).rows[0].n, 0);
  assert.equal(okOf(await db.exec(APPLY)), true);
  assert.deepEqual(await rows(), [[OTHER, ZM], [A2, SONO], [A1, SONO]].sort((a, b) => a[0] < b[0] ? -1 : 1), 'the two admins on Sono, anyone else untouched');
  assert.equal((await db.query("select count(*)::int n from clinic_finance.audit where action = 'active_branch_reset_sono'")).rows[0].n, 2, 'one audit row each');
  assert.equal(okOf(await db.exec(APPLY)), true); assert.equal((await db.query('select count(*)::int n from clinic_finance.audit')).rows[0].n, 2, 're-run changes nothing');
  console.log('PASS active branch reset ops: the two admins Zamzam → Sono with audit, dry-run keeps nothing, idempotent, others untouched.');
})().catch(e => { console.error(e); process.exit(1); });
