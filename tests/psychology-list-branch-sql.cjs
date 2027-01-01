// ci:fast
// 20270101470000 on PGlite (check I-F27): the list of the psychology and speech screen holds the patients of the chosen branch only; the rights to open a file do not change; the way back is exact.
const assert = require('assert/strict'), fs = require('fs'), boot = require('./helpers/psychology.cjs'), F = '20270101470000_psychology_list_branch', body = (d, x) => fs.readFileSync(`supabase/${d}/${F}${x}.sql`, 'utf8');
(async () => {
  const { db, a, as, call } = await boot(), one = '00000000-0000-4000-a000-000000000001', two = '00000000-0000-4000-a000-000000000002', def = async () => (await db.query(`select pg_get_functiondef('public.psychology_snapshot(uuid)'::regprocedure) d`)).rows[0].d;
  await db.exec(`alter table public.patients add column if not exists branch_id uuid default '${one}'; create table if not exists public.t_branch(id uuid); insert into public.t_branch values ('${one}');
    create or replace function public.patient_branch_ok(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select p_branch = (select id from public.t_branch limit 1) $$; grant execute on function public.patient_branch_ok(uuid) to authenticated`);
  const was = await def(), cols = `full_name, phone, age, created_by, branch_id`; for (const [n, b] of [['مريض فرع أول', one], ['مريض فرع ثان', two]]) await db.query(`insert into public.patients(${cols}) values ($1, $2, 20, $3, $4)`, [n, '0100000000' + (b === one ? 1 : 2), a, b]);
  const list = async () => { await as(a); const l = (await call('psychology_snapshot')).patients.map(x => x.full_name).filter(x => /مريض فرع/.test(x)); await db.exec('reset role'); return l; }; assert.equal((await list()).length, 2, 'before: both branches');
  await db.exec(body('migrations', '')); assert.deepEqual(await list(), ['مريض فرع أول']); await db.exec(`update public.t_branch set id = '${two}'`); assert.deepEqual(await list(), ['مريض فرع ثان']);
  await assert.rejects(() => db.exec(body('migrations', ''))); await db.exec('rollback'); await db.exec(body('rollbacks', '.rollback')); assert.equal(await def(), was); assert.equal((await list()).length, 2); await db.exec(body('migrations', ''));
  console.log('psychology-list-branch-sql: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
