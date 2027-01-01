// ci:fast
// 20270104200000: a new month starts at midnight in Cairo for payroll, the month's depreciation and an old asset (it was refused until 02:00, 03:00 in summer: the month was the one in UTC).
// The server's own bodies (md5 pinned), with the clock set through clinic_finance.cairo_month. Invented data only.
const fs = require('fs'), assert = require('node:assert/strict'), { boot, FM, ACC, SA } = require('./fixtures/month-depreciation.cjs'), R = f => fs.readFileSync(f, 'utf8');
const N = '20270104200000_month_after_midnight', MIG = R(`supabase/migrations/${N}.sql`), RB = R(`supabase/rollbacks/${N}.rollback.sql`), LIVE = R('tests/month-after-midnight-live-rollback.sql');
const part = (s, k) => { const a = s.split(`-- >>> ${k} >>>\n`); assert.equal(a.length, 2, k); return a[1].split(`-- <<< ${k} <<<`)[0]; };
(async () => {
  assert.equal(part(LIVE, 'body'), part(MIG, 'body')); assert.equal(part(LIVE, 'rollback'), part(RB, 'rollback')); assert.match(LIVE, /\nbegin;\n/); assert.match(LIVE, /\nrollback;\n$/); assert.doesNotMatch(LIVE, /^commit;/m);
  const f = await boot(), { db, rows, cmd, call, one } = f, no = (p, re) => assert.rejects(p, re);
  await db.exec('set check_function_bodies = off; create table if not exists clinic_finance.legacy_assets(id uuid);' + R('tests/fixtures/legacy-asset-live.sql'));
  const shape = async () => JSON.stringify(await rows(`select oid::regprocedure::text a, md5(pg_get_functiondef(oid)) b, proacl::text c from pg_proc where prokind = 'f' and pronamespace::regnamespace::text in ('public', 'clinic_finance', 'clinic_people') order by 1`));
  const before = await shape(); await db.exec(MIG); await no(db.exec(MIG), /already exists|تم تطبيق/); await db.exec('rollback'); await db.exec(RB); assert.equal(await shape(), before, 'exact rollback'); await no(db.exec(RB), /مش مطبق/); await db.exec('rollback'); await db.exec(MIG);

  const m = async t => one(`select clinic_finance.cairo_month($1::timestamptz)::text`, [t]);
  assert.deepEqual([await m('2026-12-31 21:59+00'), await m('2026-12-31 22:00+00'), await m('2026-06-30 20:59+00'), await m('2026-06-30 21:00+00')], ['2026-12-01', '2027-01-01', '2026-06-01', '2026-07-01']);

  // 00:30 in Cairo on 1 January 2027: 22:30 on 31 December in UTC
  const clock = zone => db.exec(`create or replace function clinic_finance.cairo_month(p_now timestamptz default now()) returns date language sql stable set search_path = pg_catalog as $x$ select date_trunc('month', timestamptz '2026-12-31 22:30+00' at time zone '${zone}')::date $x$`);
  const con = await cmd(ACC, 'request', { kind: 'employment', subject: 'M-1', reference: 'M-C', note: 'تجربة', employee_name: 'موظف تجربة', base: 1000, from: '2026-11-01', to: '2027-12-31' }, f.tok());
  await cmd(FM, 'review', { id: con, approve: true, note: 'تجربة' }, f.tok());
  const asset = await f.asset('جهاز تجربة', 1200, 0, 12, '2027-01-01'); let k = 0;
  const pay = month => cmd(ACC, 'request', { kind: 'payroll', subject: 'M-1', contract_id: con, month, reference: 'M-P' + ++k, note: 'تجربة' }, f.tok());
  const dep = month => cmd(ACC, 'request', { kind: 'depreciation', subject: 'جهاز', asset_id: asset, month, reference: 'M-D' + ++k, note: 'تجربة' }, f.tok());
  await clock('UTC');   // as it was counted before
  await no(pay('2027-01-01'), /المستقبل/); await no(dep('2027-01-01'), /شهرًا بشهر/); await no(call(ACC, 'preview', { month: '2027-01' }), /لسه ماجاش/);
  await clock('Africa/Cairo');
  const v = await call(ACC, 'preview', { month: '2027-01' }); assert.deepEqual([v.current, v.count, Number(v.total)], ['2027-01-01', 1, 100]);
  assert.ok(await pay('2027-01-01')); assert.ok(await pay('2026-12-01')); await no(pay('2027-02-01'), /المستقبل/); assert.ok(await dep('2027-01-01')); await no(call(ACC, 'preview', { month: '2027-02' }), /لسه ماجاش/);
  assert.match(await one(`select pg_get_functiondef('public.clinic_finance_legacy_asset(text,jsonb,uuid)'::regprocedure)`), /make_interval\(months=>elapsed\)\)::date>clinic_finance\.cairo_month\(\)/);
  // nobody on the finance side of these three reads the month in UTC any more
  assert.equal(await one(`select count(*)::int from pg_proc where oid = any(array['clinic_people.finance_business_v1(text,jsonb,uuid)','public.clinic_finance_month_depreciation(text,jsonb)','public.clinic_finance_legacy_asset(text,jsonb,uuid)']::regprocedure[]) and prosrc ~ 'date_trunc\\(''month'',\\s*now\\(\\)\\)'`), 0);
  console.log('PASS month after midnight: payroll, depreciation, old asset; exact rollback'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
