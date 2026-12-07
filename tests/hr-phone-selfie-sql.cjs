// ci:fast
// 20261207450000 «حضور بالموبايل» + selfie + archive (PGlite on the HR stub of tests/hr-phone-attendance-sql.cjs + a minimal
// storage schema): a punch without a selfie / with someone else's folder / with a used or missing photo is refused and logged
// (no punch); a fresh photo in the caller's own folder lets the previous checks run unchanged and the path is stored on the log
// row (accepted AND refused); 'archive' is HR-only, 'my_archive' returns only the caller's rows; the storage policies exist with
// no update / delete; the bucket is private; the previous function is kept and nobody can call it; the rollback brings it back.
const fs = require('fs'), assert = require('node:assert/strict'); const { PGlite } = require('@electric-sql/pglite');
const HR = '00000000-0000-0000-0000-0000000000a1', EMP = '00000000-0000-0000-0000-0000000000a2', EMP2 = '00000000-0000-0000-0000-0000000000a3';
const P1 = '00000000-0000-0000-0000-00000000000e', P2 = '00000000-0000-0000-0000-00000000000f';
const path = (p, n) => `${p}/2026-12-07/00000000-0000-4000-8000-${String(n).padStart(12, '0')}.jpg`;
(async () => {
  const db = new PGlite(), q = async (s, p) => (await db.query(s, p || [])).rows;
  const as = (u, ip) => db.query("select set_config('t.me', $1, false), set_config('request.headers', $2, false)", [u, JSON.stringify({ 'cf-connecting-ip': ip || '41.33.1.1' })]);
  const rpc = async (a, p) => (await q('select public.hr_phone_attendance($1, $2::jsonb) r', [a, JSON.stringify(p || {})]))[0].r;
  const err = async (a, p) => { try { await rpc(a, p); return null; } catch (e) { return e.message; } };
  const obj = (name, ago) => q(`insert into storage.objects(bucket_id, name, owner, created_at) values ('hr-phone-selfies', $1, gen_random_uuid(), now() - ($2 || ' minutes')::interval)`, [name, String(ago || 0)]);
  const at = { kind: 'in', lat: 29.9792, lng: 31.1342, accuracy: 15, device_key: 'aaaaaaaaaaaaaaaaaaaa' };
  try {
    await db.exec(fs.readFileSync('tests/fixtures/hr-phone-attendance-stub.sql', 'utf8'));
    await db.exec(`create schema storage;
      create table storage.buckets(id text primary key, name text not null, public boolean default false, file_size_limit bigint, allowed_mime_types text[]);
      create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id), name text, owner uuid, created_at timestamptz default now(), unique(bucket_id, name));
      alter table storage.objects enable row level security;
      set check_function_bodies = on;`);
    await db.exec(fs.readFileSync('supabase/migrations/20261206600000_hr_phone_attendance.sql', 'utf8'));
    await db.exec(fs.readFileSync('supabase/migrations/20261207450000_hr_phone_selfie.sql', 'utf8'));
    await assert.rejects(db.exec(fs.readFileSync('supabase/migrations/20261207450000_hr_phone_selfie.sql', 'utf8')), /من قبل/, 'second apply refused');
    await db.exec('rollback');
    const b = (await q("select public, file_size_limit, allowed_mime_types from storage.buckets where id = 'hr-phone-selfies'"))[0];
    assert.deepEqual([b.public, Number(b.file_size_limit), b.allowed_mime_types], [false, 614400, ['image/jpeg', 'image/webp']], 'private bucket');
    const pol = await q("select policyname, cmd from pg_policies where schemaname = 'storage' and tablename = 'objects' order by 1");
    assert.deepEqual(pol.map((x) => x.policyname + ':' + x.cmd), ['hr_phone_selfies_insert:INSERT', 'hr_phone_selfies_select:SELECT'], 'only insert + select policies');
    const priv = (await q("select has_function_privilege('authenticated', 'clinic_people.hr_phone_attendance_before_selfie(text,jsonb)', 'execute') old, has_function_privilege('authenticated', 'public.hr_phone_attendance(text,jsonb)', 'execute') new, has_function_privilege('anon', 'public.hr_phone_attendance(text,jsonb)', 'execute') anon"))[0];
    assert.deepEqual([priv.old, priv.new, priv.anon], [false, true, false], 'grants');

    // HR sets up (unchanged actions through the wrapper)
    await as(HR);
    await rpc('settings_set', { lat: 29.9792, lng: 31.1342 }); await rpc('network_add', { label: 'المركز' });
    await rpc('set_person', { person_id: P1, enabled: true, reason: 'الجهاز مش بيقرا بصمتها' });
    // employee
    await as(EMP);
    const st = await rpc('status');
    assert(st.enabled && st.selfie_required === true && st.person_id === P1, 'status: selfie_required + person_id');
    // storage policy helper
    const allowed = async (n, w) => (await q('select public.hr_phone_selfie_allowed($1, $2) a', [n, w]))[0].a;
    assert.equal(await allowed(path(P1, 1), true), true, 'own folder write');
    assert.equal(await allowed(path(P2, 1), true), false, 'other folder write refused');
    assert.equal(await allowed(path(P2, 1), false), false, 'other folder read refused');
    assert.equal(await allowed(P1 + '/x.png', true), false, 'bad path refused');
    let r = await rpc('punch', at);
    assert(!r.ok && /لازم صورة سيلفي/.test(r.reason), 'no selfie refused: ' + JSON.stringify(r));
    await obj(path(P2, 9));
    r = await rpc('punch', { ...at, selfie_path: path(P2, 9) });
    assert(!r.ok && /مش في ملفك/.test(r.reason), 'other folder refused');
    r = await rpc('punch', { ...at, selfie_path: path(P1, 2) });
    assert(!r.ok && /مش واصلة/.test(r.reason), 'missing object refused');
    await obj(path(P1, 3), 10);
    r = await rpc('punch', { ...at, selfie_path: path(P1, 3) });
    assert(!r.ok && /قديمة/.test(r.reason), 'old object refused');
    assert.equal((await q('select count(*)::int n from clinic_people.device_punches'))[0].n, 0, 'no punch yet');
    // far away with a good selfie → refused by the previous checks, selfie stored on that refusal
    await obj(path(P1, 4));
    r = await rpc('punch', { ...at, lat: 29.99, selfie_path: path(P1, 4) });
    assert(!r.ok && /على بعد/.test(r.reason) && r.selfie_path === path(P1, 4), 'far + selfie stored: ' + JSON.stringify(r));
    await obj(path(P1, 5));
    r = await rpc('punch', { ...at, selfie_path: path(P1, 5) });
    assert(r.ok && r.bound_now && r.selfie_ok && r.selfie_path === path(P1, 5), 'accepted: ' + JSON.stringify(r));
    assert.equal((await q('select count(*)::int n from clinic_people.device_punches where punch = 0'))[0].n, 1, 'punch recorded');
    assert.equal((await q('select count(*)::int n from clinic_people.phone_att_log where ok and selfie_path = $1', [path(P1, 5)]))[0].n, 1, 'path on ok row');
    await q("update clinic_people.phone_att_log set at = at - interval '2 minutes'");
    r = await rpc('punch', { ...at, kind: 'out', selfie_path: path(P1, 5) });
    assert(!r.ok && /اتستخدمت/.test(r.reason), 'reuse refused');
    const mine = await rpc('my_archive', {});
    assert(mine.rows.length === 7 && mine.rows.every((x) => x.person_id === P1) && mine.rows.filter((x) => x.selfie_path).length === 2 && mine.people.length === 0, 'my_archive own rows: ' + mine.rows.length);
    assert(/للموارد البشرية/.test(await err('archive', {})), 'employee: archive refused');
    // a second employee (not switched on): previous answer first; sees nothing of the first one
    await as(EMP2);
    r = await rpc('punch', at); assert(!r.ok && /مش متفعّل/.test(r.reason), 'not switched on: previous answer');
    const m2 = await rpc('my_archive', {}); assert(m2.rows.length === 1 && m2.rows[0].person_id === P2, 'my_archive only own');
    // HR archive
    await as(HR);
    let a = await rpc('archive', {});
    assert(a.total === 8 && a.rows.length === 8 && a.people.length === 2, 'archive all: ' + a.total);
    assert.equal(a.rows.filter((x) => x.selfie_path).length, 2, 'archive returns paths');
    assert(!JSON.stringify(a).includes('http'), 'no URLs');
    a = await rpc('archive', { q: 'شهد' }); assert(a.total === 7 && a.rows.every((x) => x.name === 'شهد'), 'search by name');
    a = await rpc('archive', { q: 'emp-2' }); assert.equal(a.total, 1, 'search by code');
    a = await rpc('archive', { person_id: P1, result: 'ok' }); assert(a.total === 1 && a.rows[0].ok, 'filter person + ok');
    a = await rpc('archive', { result: 'refused', limit: 2, offset: 2 }); assert(a.total === 7 && a.rows.length === 2, 'paging');
    a = await rpc('archive', { from: '2020-01-01', to: '2020-01-31' }); assert.equal(a.total, 0, 'date range');
    assert(/بعد تاريخ النهاية/.test(await err('archive', { from: '2026-12-08', to: '2026-12-01' })), 'bad range');
    assert(/أقصى مدة/.test(await err('archive', { from: '2024-01-01', to: '2026-12-01' })), 'max range');
    assert.equal(await allowed(path(P1, 5), false), true, 'HR reads any folder');
    // unchanged actions
    assert((await rpc('admin')).can_manage === true, 'admin unchanged');
    assert(/إجراء غير معروف/.test(await err('nope')), 'unknown action');
    // rollback
    await db.exec(fs.readFileSync('supabase/rollbacks/20261207450000_hr_phone_selfie.rollback.sql', 'utf8'));
    const rb = (await q("select to_regprocedure('clinic_people.hr_phone_attendance_before_selfie(text,jsonb)') is null saved_gone, to_regprocedure('public.hr_phone_attendance(text,jsonb)') is not null back, has_function_privilege('authenticated', 'public.hr_phone_attendance(text,jsonb)', 'execute') g, (select count(*)::int from pg_policies where schemaname = 'storage') pol, (select count(*)::int from clinic_people.device_punches) n, exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'phone_att_log' and column_name = 'selfie_path') col"))[0];
    assert.deepEqual([rb.saved_gone, rb.back, rb.g, rb.pol, rb.n, rb.col], [true, true, true, 0, 1, false], 'rollback');
    await as(EMP); assert.equal((await rpc('status')).selfie_required, undefined, 'previous status back');
    console.log('PASS hr phone selfie SQL: no / foreign / missing / old / reused selfie refused and logged, previous checks unchanged with the path stored (ok + refused), archive HR-only with search / person / result / dates / paging, my_archive own rows, private bucket, insert + select policies only, saved function locked, rollback.');
  } finally { await db.close(); }
})().catch((e) => { console.error(e); process.exit(1); });
