// ci:fast
// 20270103301000: a credit note on a paid service cuts the referrer and the nurses like the performer. PGlite with the REAL bodies (tests/fixtures/order-shares-stand.cjs): the whole live dry-run
// file as written (it shows the fault first), the order of the two files and of their rollbacks, twice refused, the read-only count of old notes. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { stand, notes } = require('./fixtures/order-shares-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
const mig = n => R('supabase/migrations/' + n + '.sql'), back = n => R('supabase/rollbacks/' + n + '.rollback.sql'), A = '20270103300000_cancelled_service_shares', B = '20270103301000_paid_credit_note_shares';
const L = R('tests/paid-credit-note-shares-live-rollback.sql'), COUNT = R('supabase/ops/20270103_paid_credit_notes_count.sql');
assert.equal(between(L, 'body'), between(mig(B), 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(back(B), 'rollback'), 'live file rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L));
assert.ok(!/\b(insert|update|delete|alter|drop|create)\b/i.test(COUNT.replace(/--.*$/gm, '')), 'the count only reads');
(async () => {
  const db = await stand(new PGlite()); await notes(db); const q = async s => (await db.query(s)).rows;
  const defs = () => q(`select p.oid::regprocedure::text f, pg_get_functiondef(p.oid) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'clinic_reception') order by 1`);
  const start = await defs(); await assert.rejects(db.exec(mig(B)), /20270103300000/, 'needs the file before it'); await db.exec('rollback');
  await db.exec(mig(A)); const before = await defs(), rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows;
  for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, 16); assert.deepEqual(rows.filter(x => x.detail === 'skipped').map(x => x.chk.slice(0, 2)), ['10', '11', '12'], 'the settlement screen is only on the real database'); assert.deepEqual(await defs(), before, 'nothing is kept');

  // an old note, approved before this file: counted (10 referrer, 12.50 home nurse, 10 unit nurse), not corrected
  await db.exec(L.slice(L.indexOf('create temp table _w'), L.indexOf('-- ---------- the code before this file')).replace(/ on commit drop/g, '').replace(/create temp table _r[^;]*;/, ''));
  await db.exec(`select pg_temp.svc('old', 1, 400)`); assert.equal((await q(`select pg_temp.note('old', 100) m`))[0].m, null);
  const old = [['home nurse', 1, 12.5], ['referrer', 1, 10], ['unit nurse', 1, 10]], seen = async () => (await q(COUNT)).filter(x => Number(x.orders)).map(x => [x.party, Number(x.orders), Number(x.too_much)]);
  assert.deepEqual(await seen(), old);
  await db.exec(mig(B)); await assert.rejects(db.exec(mig(B)), /سبق تطبيق هذا الملف/); await db.exec('rollback');
  await db.exec(`select pg_temp.svc('new', 2, 400)`); assert.equal((await q(`select pg_temp.note('new', 100) m`))[0].m, null); assert.deepEqual(await seen(), old, 'a new note leaves nothing to count');
  // a materials note leaves them; «المركز يتحمّل» leaves them too (today's way) until the setting says otherwise
  const has = async p => Object.values((await q(`select pg_temp.has('${p}','ref') r, pg_temp.has('${p}','nurse') n, pg_temp.has('${p}','unit') u`))[0]).map(Number);
  await db.exec(`select pg_temp.svc('mat', 3, 400)`); assert.equal((await q(`select pg_temp.note('mat', 100, 'materials') m`))[0].m, null); assert.deepEqual(await has('mat'), [40, 50, 40]);
  const centre = async (p, n) => { await db.exec(`select pg_temp.svc('${p}', ${n}, 400)`); const v = (await q(`select pg_temp.rpc(pg_temp.w('maker'), 'select public.clinic_reception_command($4, $1, $2, $3)', 'request', jsonb_build_object('kind', 'credit_note', 'subject_id', pg_temp.w('${p}.i'), 'amount', '100', 'reason', 'تجربة', 'evidence', 'تجربة', 'settlement', jsonb_build_object('fee_policy', 'center')), gen_random_uuid(), pg_temp.w('ws')) v`))[0].v;
    const w = (await q(`select pg_temp.rpc(pg_temp.w('checker'), 'select public.clinic_reception_command($4, $1, $2, $3)', 'request_review', jsonb_build_object('id', '${v.id}', 'approve', true, 'note', 'تجربة'), gen_random_uuid(), pg_temp.w('ws')) v`))[0].v; assert.equal(w.error, undefined); return has(p); };
  assert.deepEqual(await centre('c1', 4), [40, 50, 40]); await db.exec('update clinic_reception.share_settings set others_cut_when_centre_bears = true'); assert.deepEqual(await centre('c2', 5), [30, 37.5, 30]);
  await assert.rejects(db.exec(back(A)), /note_shares_needs|depend/, 'the older file cannot go first'); await db.exec('rollback');
  await db.exec(back(B)); assert.deepEqual(await defs(), before, 'rollback: byte for byte'); await db.exec(back(A)); assert.deepEqual(await defs(), start);
  console.log('PASS paid-credit-note-shares-sql: the live file, the order of the two files, twice refused, the count, the exact rollbacks'); process.exit(0);
})().catch(e => { console.error(e.message || e, e.where || ''); process.exit(1); });
