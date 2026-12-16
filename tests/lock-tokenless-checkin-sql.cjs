// ci:fast
// 20261216700000 SECURITY: anon loses EXECUTE on the tokenless check-in search / check-in (phone only) and on both set_brand_logo
// signatures. PGlite with stub functions of the live signatures and the live grant shape (explicit anon + authenticated + service_role,
// the 3-argument wrapper reachable through PUBLIC): anon ✗ on the four; authenticated / service_role unchanged; the token pages stay open;
// second run refused; rollback re-grants exactly; the live dry-run body is the migration body and the live dry-run passes on the stub.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..');
const MIG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261216700000_lock_tokenless_checkin.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261216700000_lock_tokenless_checkin.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(__dirname, 'lock-tokenless-checkin-live-rollback.sql'), 'utf8');
{ const i = LIVE.indexOf('<<<\n', LIVE.indexOf('-- >>> BEGIN migration body')) + 4, j = LIVE.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  assert.equal(LIVE.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
  assert.match(LIVE, /\nrollback;\s*$/, 'live test ends in rollback'); }
const CLOSE = ['public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)',
  'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)',
  'public.set_brand_logo(text,text,text,text)', 'public.set_brand_logo(text,text,text)'];
const OPEN = ['public.clinic_reception_checkin_public(uuid,double precision,double precision,double precision)',
  'public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)',
  'public.clinic_reception_checkin_static_screen(uuid,uuid,text,double precision,double precision,double precision)',
  'public.clinic_reception_display_qr_rotate(uuid)', 'public.clinic_reception_my_turn(uuid)', 'public.clinic_reception_queue_display(uuid)'];
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role;
    create table public.security_grant_saved(migration text not null, obj text not null, grantee text not null, privilege text not null,
      col text not null default '', saved_at timestamptz not null default now(), primary key (migration, obj, grantee, privilege, col));
    create function public.clinic_reception_checkin_candidates(p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision) returns jsonb language sql security definer as $$ select '[]'::jsonb $$;
    create function public.clinic_reception_checkin_static(p_appointment uuid, p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.set_brand_logo(p_brand text, p_variant text, p_storage_path text, p_file_name text) returns jsonb language plpgsql security definer as $$ begin raise exception 'super admin only'; end $$;
    create function public.set_brand_logo(p_brand text, p_storage_path text, p_file_name text) returns jsonb language sql as $$ select public.set_brand_logo(p_brand, 'primary', p_storage_path, p_file_name) $$;
    create function public.clinic_reception_checkin_public(uuid, double precision, double precision, double precision) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_checkin_candidates_screen(p_screen_token uuid, p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision) returns jsonb language plpgsql security definer as $$ begin raise exception 'الكود انتهى'; end $$;
    create function public.clinic_reception_checkin_static_screen(uuid, uuid, text, double precision, double precision, double precision) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_display_qr_rotate(uuid) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_my_turn(uuid) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    create function public.clinic_reception_queue_display(uuid) returns jsonb language sql security definer as $$ select '{}'::jsonb $$;
    grant execute on function ${[...CLOSE.slice(0, 2), ...OPEN].join(', ')} to anon, authenticated, service_role;
    grant execute on function public.set_brand_logo(text,text,text,text) to authenticated;   -- live: anon still reaches it through PUBLIC`);
  const can = async (role, sig) => (await db.query('select has_function_privilege($1, $2, $3) x', [role, sig, 'EXECUTE'])).rows[0].x;
  for (const s of CLOSE) assert.equal(await can('anon', s), true, 'before: anon can ' + s);
  const before = {}; for (const s of CLOSE) before[s] = [await can('authenticated', s), await can('service_role', s)];
  // the live dry-run on this stub: every step PASS, nothing kept
  { const res = await db.exec(LIVE), rows = res.filter(x => x.rows && x.rows.length && x.rows[0].result !== undefined).pop().rows;
    assert.deepEqual(rows.filter(r => r.result !== 'PASS'), [], 'live dry-run: every step PASS');
    assert.equal(rows.length, 7, 'live dry-run: 7 steps');
    for (const s of CLOSE) assert.equal(await can('anon', s), true, 'live dry-run kept nothing: ' + s); }
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused'); await db.exec('rollback');
  for (const s of CLOSE) {
    assert.equal(await can('anon', s), false, 'closed for anon: ' + s);
    assert.deepEqual([await can('authenticated', s), await can('service_role', s)], before[s], 'staff / service unchanged: ' + s);
  }
  for (const s of OPEN) assert.equal(await can('anon', s), true, 'token page still open: ' + s);
  await db.exec('set role anon');
  await assert.rejects(() => db.query("select public.clinic_reception_checkin_candidates('01000000000', 30, 31, 10)"), /permission denied/);
  await db.exec('reset role');
  await db.exec(RB);
  for (const s of CLOSE) assert.equal(await can('anon', s), true, 'rollback: anon can ' + s);
  assert.equal((await db.query("select count(*)::int n from public.security_grant_saved where migration = '20261216700000'")).rows[0].n, 0);
  await db.close();
  console.log('lock-tokenless-checkin-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
