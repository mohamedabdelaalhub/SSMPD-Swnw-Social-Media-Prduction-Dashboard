// ci:fast
// 20261210970000 reception snapshot light (PGlite) — owner report «canceling statement due to statement timeout» (2026-12-10).
// Stand-ins carry the exact 'services' line of workspace_snapshot (20261017041224) and the exact 'outbox' line of controls_snapshot
// (20261122020000), like live. Checks:
//   - services: every column kept, pricing_evidence keeps its plain values (source stays) and drops nested objects/arrays only;
//   - outbox: messages about period appointments + last 14 days before the period + drafts of not-long-past appointments; outbox_older;
//   - clinic_reception_outbox_more pages exactly the rest (no overlap, nothing lost), access-checked like the snapshot;
//   - every other key byte-identical; refused when an anchor is not found exactly once; exact rollback (bodies byte-identical);
//   - the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210970000_reception_snapshot_light.sql'), RB = R('supabase/rollbacks/20261210970000_reception_snapshot_light.rollback.sql');
const LIVE = R('tests/reception-snapshot-light-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const SVC = R('supabase/migrations/20261017041224_reception_workspace.sql').split('\n').find(l => l.startsWith(" 'services',(select"));
const OUT = R('supabase/migrations/20261122020000_reception_requests_names.sql').split('\n').find(l => l.startsWith(" 'outbox',(select"));
assert.ok(SVC && OUT, 'the live services / outbox lines are found');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), WS2 = U(2), ME = U(9);
const SETUP = (svc, out) => `create role anon; create role authenticated; create schema clinic_reception;
  create table clinic_reception.workspaces(id uuid primary key, mode text);
  insert into clinic_reception.workspaces values ('${WS}','live'),('${WS2}','live');
  create table clinic_reception.services(id uuid primary key, workspace_id uuid, code text, name text, price numeric, active boolean, pricing_evidence jsonb);
  create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, starts_at timestamptz);
  create table clinic_reception.outbox(id uuid primary key, workspace_id uuid, appointment_id uuid, kind text, body text, status text, created_at timestamptz);
  create table clinic_reception.tasks(id uuid primary key, workspace_id uuid, subject text);
  create function clinic_reception.access(p_workspace uuid, p_cap text) returns uuid language plpgsql stable as $$
  begin if current_setting('test.deny', true) = 'on' then raise exception 'not allowed' using errcode = '42501'; end if; return '${ME}'::uuid; end $$;
  create function clinic_reception.workspace_snapshot(p_workspace uuid,p_from date,p_to date) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare me uuid:=clinic_reception.access(p_workspace,'view');v jsonb;
begin
 v:=jsonb_build_object('workspace',p_workspace);
 return v||jsonb_build_object(
${svc}
 'appointments',(select coalesce(jsonb_agg(to_jsonb(x) order by id),'[]') from clinic_reception.appointments x where workspace_id=p_workspace and (starts_at at time zone 'Africa/Cairo')::date between p_from and p_to));
end $$;
  create function clinic_reception.controls_snapshot(p_workspace uuid,p_from date,p_to date) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare me uuid:=clinic_reception.access(p_workspace,'view');v jsonb;
begin
 v:=clinic_reception.workspace_snapshot(p_workspace,p_from,p_to);
 return v||jsonb_build_object(
 'tasks',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from clinic_reception.tasks x where workspace_id=p_workspace),
${out}
 'attributions','[]'::jsonb);
end $$;`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP(SVC, OUT));
  const ev = { source: 'offer', list_id: 'L1', list_name: 'عرض الشتا', price: 250, terms: { allow_extra_discount: false, notes: 'x'.repeat(500) }, history: [{ a: 1 }, { a: 2 }] };
  await db.query(`insert into clinic_reception.services values ($1,$2,'0000005','أشعة أسنان',300,true,$3),($4,$2,'0000006','كشف',200,true,null),($5,$2,'0000007','قديم',100,false,$3),($6,$7,'0000005','أشعة',300,true,$3)`,
    [U(11), WS, JSON.stringify(ev), U(12), U(13), U(14), WS2]);
  // period 2026-12-10; appointments: one in the period, one long before
  await db.query(`insert into clinic_reception.appointments values ($1,$2,'2026-12-10 09:00+02'),($3,$2,'2026-10-01 09:00+02'),($4,$2,'2026-12-20 09:00+02')`, [U(21), WS, U(22), U(23)]);
  await db.exec(`insert into clinic_reception.tasks values ('${U(31)}','${WS}','متابعة')`);
  const msgs = [
    [U(41), U(22), 'draft', '2026-09-01 10:00+02'],      // old draft of a long-past appointment → older (paged, keeps its button)
    [U(48), U(23), 'draft', '2026-09-01 09:00+02'],      // old draft of an upcoming appointment → kept
    [U(42), U(22), 'approved', '2026-09-01 10:00+02'],   // old, other appointment → older
    [U(43), U(21), 'approved', '2026-09-02 10:00+02'],   // old but about a period appointment → kept
    [U(44), U(22), 'approved', '2026-11-27 00:30+02'],   // 13 days before the period start → kept
    [U(45), U(22), 'cancelled', '2026-11-25 10:00+02'],  // 15 days before → older
    [U(46), U(22), 'approved', '2026-08-01 10:00+02'],   // older
  ];
  for (const [id, ap, st, at] of msgs) await db.query(`insert into clinic_reception.outbox values ($1,$2,$3,'reminder','نص',$4,$5)`, [id, WS, ap, st, at]);
  await db.query(`insert into clinic_reception.outbox values ($1,$2,null,'reminder','نص','approved','2026-01-01')`, [U(47), WS2]);
  const snap = async () => (await db.query(`select clinic_reception.controls_snapshot('${WS}','2026-12-10','2026-12-10') v`)).rows[0].v;
  const defs = async () => (await db.query(`select pg_get_functiondef('clinic_reception.workspace_snapshot(uuid,date,date)'::regprocedure) w, pg_get_functiondef('clinic_reception.controls_snapshot(uuid,date,date)'::regprocedure) c`)).rows[0];
  const before = await snap(), defs0 = await defs();
  assert.equal(before.outbox.length, 7);

  await db.exec(MIG);
  const after = await snap();
  // keys: same + outbox_older
  assert.deepEqual(Object.keys(after).sort(), [...Object.keys(before), 'outbox_older'].sort());
  for (const k of Object.keys(before)) if (!['services', 'outbox'].includes(k)) assert.deepEqual(after[k], before[k], 'key unchanged: ' + k);
  // services: same rows, every column the same except pricing_evidence (plain values only)
  assert.deepEqual(after.services.map(s => s.id).sort(), before.services.map(s => s.id).sort());
  for (const s of after.services) {
    const o = before.services.find(x => x.id === s.id);
    for (const k of Object.keys(o)) if (k !== 'pricing_evidence') assert.deepEqual(s[k], o[k], 'service column ' + k);
    if (o.pricing_evidence) {
      assert.deepEqual(s.pricing_evidence, { source: 'offer', list_id: 'L1', list_name: 'عرض الشتا', price: 250 }, 'plain evidence values kept, nested dropped');
      assert.equal(s.pricing_evidence.source, o.pricing_evidence.source, '«عرض» flag the screens read is unchanged');
    } else assert.equal(s.pricing_evidence, null);
  }
  assert.ok(JSON.stringify(after.services).length < JSON.stringify(before.services).length, 'services lighter');
  // outbox: the right subset + the count of the rest
  assert.deepEqual(after.outbox.map(x => x.id).sort(), [U(43), U(44), U(48)].sort(), 'period appointments + last 14 days + drafts of upcoming appointments');
  for (const x of after.outbox) assert.deepEqual(x, before.outbox.find(o => o.id === x.id), 'kept rows unchanged');
  assert.equal(after.outbox_older, 4);
  // «تحميل رسائل أقدم»: pages the rest, newest first, nothing lost, no overlap
  const more = async (off, lim) => (await db.query(`select public.clinic_reception_outbox_more('${WS}','2026-12-10','2026-12-10',${off},${lim}) v`)).rows[0].v;
  const p1 = await more(0, 2), p2 = await more(2, 2);
  assert.deepEqual(p1.rows.map(x => x.id), [U(45), U(41)], 'newest first (ties by id)');
  assert.equal(p1.total, 4); assert.equal(p1.remaining, 2);
  assert.deepEqual(p2.rows.map(x => x.id), [U(42), U(46)]); assert.equal(p2.remaining, 0);
  assert.ok(p1.rows.some(x => x.status === 'draft'), 'an old draft is paged (its «اعتماد المسودة» button shows in the same table)');
  const all = [...after.outbox, ...p1.rows, ...p2.rows];
  assert.deepEqual(all.map(x => x.id).sort(), before.outbox.map(x => x.id).sort(), 'snapshot + pages = every message');
  for (const x of [...p1.rows, ...p2.rows]) assert.deepEqual(x, before.outbox.find(o => o.id === x.id), 'paged rows unchanged');
  // other workspace's messages never leak in
  assert.ok(!all.some(x => x.id === U(47)));
  // access check like the snapshot
  await db.exec(`set test.deny = 'on'`);
  await assert.rejects(more(0, 10), /not allowed/);
  await assert.rejects(snap(), /not allowed/);
  await db.exec(`set test.deny = 'off'`);
  // grants: authenticated may call the page RPC; helpers not exposed
  const g = (await db.query(`select has_function_privilege('authenticated','public.clinic_reception_outbox_more(uuid,date,date,integer,integer)','execute') a,
     has_function_privilege('anon','public.clinic_reception_outbox_more(uuid,date,date,integer,integer)','execute') b,
     has_function_privilege('authenticated','clinic_reception.snapshot_light_service(jsonb)','execute') c,
     has_function_privilege('authenticated','clinic_reception.outbox_in_snapshot(uuid,text,timestamptz,uuid,date,date)','execute') d`)).rows[0];
  assert.deepEqual(g, { a: true, b: false, c: false, d: false });
  // second run refused
  await assert.rejects(db.exec(MIG), /already exists/); await db.exec('rollback');

  // exact rollback
  await db.exec(RB);
  const defs1 = await defs();
  assert.equal(defs1.w, defs0.w, 'workspace_snapshot body byte-identical after rollback');
  assert.equal(defs1.c, defs0.c, 'controls_snapshot body byte-identical after rollback');
  assert.deepEqual(await snap(), before, 'snapshot identical after rollback');
  const left = (await db.query(`select to_regprocedure('public.clinic_reception_outbox_more(uuid,date,date,integer,integer)') a, to_regclass('clinic_reception.snapshot_light_saved_defs') b,
     to_regprocedure('clinic_reception.snapshot_light_service(jsonb)') c, to_regprocedure('clinic_reception.outbox_in_snapshot(uuid,text,timestamptz,uuid,date,date)') d`)).rows[0];
  assert.deepEqual(left, { a: null, b: null, c: null, d: null });
  await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');

  // refused when an anchor is not found exactly once (live body drifted)
  const db2 = new PGlite();
  await db2.exec(SETUP(SVC.replace('and active', 'and active and true'), OUT));
  await assert.rejects(db2.exec(MIG), /services anchor found 0 times/);
  const db3 = new PGlite();
  await db3.exec(SETUP(SVC, OUT + '\n' + OUT));
  await assert.rejects(db3.exec(MIG), /outbox anchor found 2 times/); await db3.exec('rollback');
  assert.equal((await db3.query(`select to_regclass('clinic_reception.snapshot_light_saved_defs') t`)).rows[0].t, null, 'nothing left behind on refusal');
  console.log('PASS reception snapshot light: services evidence trimmed (source kept), outbox window + outbox_older, «تحميل رسائل أقدم» pages the rest, other keys identical, anchors guarded, exact rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
