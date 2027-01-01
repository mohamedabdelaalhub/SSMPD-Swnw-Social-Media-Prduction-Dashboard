// ci:fast
// 20261216580000: the catalog sync no longer retires MANUAL orthodontic templates (live 2026-12-16: ORTHO-0000131..134 switched off).
// PGlite with a sync_catalog stand-in that carries the exact live retire line; everything else must still be retired as before.
const assert = require('node:assert/strict'), fs = require('node:fs'), { PGlite } = require('@electric-sql/pglite');
const MIG = 'supabase/migrations/20261216580000_ortho_templates_survive_sync.sql', RB = 'supabase/rollbacks/20261216580000_ortho_templates_survive_sync.rollback.sql';
(async () => {
  { const L = fs.readFileSync('tests/ortho-templates-survive-sync-live-rollback.sql', 'utf8'), M = fs.readFileSync(MIG, 'utf8');
    assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0], M.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body'); }
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.pricing_packages(id uuid primary key, active boolean, booking_enabled boolean);
    create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, version int, active boolean,
      pricing_package_id uuid, orthodontic boolean not null default false);
    create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql as $f$
    begin
     update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists(select 1 from public.pricing_packages p where p.id=r.pricing_package_id and p.active and p.booking_enabled));
    end $f$;`);
  const w = '00000000-0000-4000-8000-000000000001', w2 = '00000000-0000-4000-8000-000000000002', pp = '00000000-0000-4000-8000-0000000000aa';
  await db.query("insert into public.pricing_packages values ($1, true, true)", [pp]);
  const ins = (code, ver, active, pkg, ortho, ws = w) => db.query('insert into clinic_reception.package_templates(workspace_id, code, version, active, pricing_package_id, orthodontic) values ($1,$2,$3,$4,$5,$6)', [ws, code, ver, active, pkg, ortho]);
  await ins('ORTHO-0000131', 1, false, null, true);          // switched off by the old sync
  await ins('ORTHO-0000132', 1, false, null, true); await ins('ORTHO-0000132', 2, false, null, true);  // only v2 comes back
  await ins('MANUAL-OTHER', 1, true, null, false);           // manual, not ortho → still retired
  await ins('PRICED', 1, true, pp, false);                   // backed by an active pricing package → stays
  await ins('PRICED-ORTHO-GONE', 1, true, '00000000-0000-4000-8000-0000000000bb', true); // ortho but linked to a missing pricing package → retired as before
  await ins('ORTHO-0000133', 1, true, null, true, w2);      // another workspace untouched by a sync of w
  const before = (await db.query("select md5(pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure)) m")).rows[0].m;
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  await assert.rejects(() => db.exec(fs.readFileSync(MIG, 'utf8')), /من قبل/); await db.exec('rollback');
  const state = async () => Object.fromEntries((await db.query("select code||':'||version k, active from clinic_reception.package_templates")).rows.map(r => [r.k, r.active]));
  let s = await state();
  assert.equal(s['ORTHO-0000131:1'], true, 're-activated'); assert.equal(s['ORTHO-0000132:2'], true); assert.equal(s['ORTHO-0000132:1'], false, 'older version stays off');
  await db.query('select clinic_reception.sync_catalog($1)', [w]);
  s = await state();
  assert.equal(s['ORTHO-0000131:1'], true, 'manual ortho survives the sync'); assert.equal(s['ORTHO-0000132:2'], true);
  assert.equal(s['MANUAL-OTHER:1'], false, 'other manual templates retired as before');
  assert.equal(s['PRICED:1'], true); assert.equal(s['PRICED-ORTHO-GONE:1'], false, 'a priced template whose package is gone is retired as before');
  assert.equal(s['ORTHO-0000133:1'], true);
  // another patch of sync_catalog applied AFTER this one (like #1510's price line) must survive this rollback
  { const d = (await db.query("select pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure) d")).rows[0].d;
    assert(d.includes('update clinic_reception.package_templates r set')); await db.exec(d.replace('update clinic_reception.package_templates r set', 'perform 1; -- other patch\n update clinic_reception.package_templates r set')); }
  // rollback: only the retire line goes back; the other patch stays; the old sync retires them again
  await db.exec(fs.readFileSync(RB, 'utf8'));
  { const d = (await db.query("select pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure) d")).rows[0].d;
    assert(d.includes('-- other patch'), 'the other patch is kept'); assert(!d.includes('coalesce(r.orthodontic,false)'), 'retire line restored');
  }
  void before;
  await db.query('select clinic_reception.sync_catalog($1)', [w]);
  assert.equal((await state())['ORTHO-0000131:1'], false);
  console.log('PASS ortho templates survive the catalog sync: manual ortho kept, others retired as before, latest version re-activated, exact rollback.');
})().catch(e => { console.error(e); process.exit(1); });
