// ci:fast
// 20261214980000 reception archive check once (PGlite), owner 2026-12-14 «دوّر على الاستقبال» / «جهّز التصليح». Runs the LIVE
// clinic_reception.bridge_snapshot (read 2026-12-14 after round 2, tests/fixtures/reception-archive-once-live-bridge.sql) before and after:
//   - the live body checks archive access once per patient (the planner pulls the one-row subquery up); after: once per read;
//   - the same patients list, order and archive link with and without access (a patient of another workspace, an unknown id, no id);
//   - refused when the anchor is not found exactly once (nothing changed); second run refused; exact rollback (body byte-identical);
//     the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261214980000_reception_archive_check_once.sql'), RB = R('supabase/rollbacks/20261214980000_reception_archive_check_once.rollback.sql');
const LIVE = R('tests/reception-archive-once-live-rollback.sql'), BRIDGE = R('tests/fixtures/reception-archive-once-live-bridge.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the migration body verbatim');
assert.match(LIVE.trim(), /rollback;$/);

const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const W = U(50), OTHER = U(51);
const SETUP = `do $$ begin create role anon; exception when duplicate_object then null; end $$;
  do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
  create schema clinic_reception;
  create table public.t_acc(ok boolean, review boolean); insert into public.t_acc values (true, false);
  create sequence public.t_arch;
  create function public.has_archive_access() returns boolean language plpgsql stable as $f$ begin perform nextval('public.t_arch'); return (select ok from public.t_acc); end $f$;
  create function public.has_archive_review_access() returns boolean language sql stable as $f$ select review from public.t_acc $f$;
  create function clinic_reception.access(p uuid, a text) returns uuid language sql as $f$ select '${U(1)}'::uuid $f$;
  create table public.admins(id uuid primary key, role text, name text);
  create table public.inventory_lots(id uuid primary key, item_id uuid, lot_number text, expiry_date date, unit_cost numeric);
  create table public.inventory_movements(lot_id uuid, location_id uuid, quantity_delta numeric);
  create table clinic_reception.settings(id boolean primary key, live_enabled boolean, communications_enabled boolean); insert into clinic_reception.settings values (true, true, false);
  create table clinic_reception.patients(id uuid primary key, workspace_id uuid, patient_id uuid, file_no text, name text, phone text, gender text, created_by uuid);
  create table clinic_reception.items(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, name text, unit text, inventory_item_id uuid, sale_price numeric);
  create table clinic_reception.locations(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, inventory_location_id uuid);
  create table clinic_reception.lots(id uuid primary key, inventory_lot_id uuid, workspace_id uuid);
  create table clinic_reception.audit(workspace_id uuid, actor_id uuid);
  create table clinic_reception.cutovers(id uuid, trial_workspace_id uuid, configuration jsonb);
  create table clinic_reception.consents(workspace_id uuid, note text);
  create table clinic_reception.invoices(id uuid, workspace_id uuid, order_id uuid);
  create table clinic_reception.movements(source_id uuid, workspace_id uuid, kind text, item_id uuid, quantity numeric, sale_price numeric);
  create function clinic_reception.controls_snapshot(p uuid, a date, b date) returns jsonb language sql stable as $f$
    select jsonb_build_object('workspace', jsonb_build_object('mode', 'live'), 'can_manage', false, 'patients',
      coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name desc) from clinic_reception.patients x where x.workspace_id = p), '[]')
      || jsonb_build_array(jsonb_build_object('id', '${U(999)}', 'name', 'unknown'), jsonb_build_object('id', '${U(305)}', 'name', 'other workspace'),
         jsonb_build_object('name', 'no id'))) $f$;
  insert into clinic_reception.patients select ('00000000-0000-4000-8000-' || lpad((300 + g)::text, 12, '0'))::uuid, '${W}',
    ('00000000-0000-4000-8000-' || lpad((200 + g)::text, 12, '0'))::uuid, 'F' || g, 'P' || lpad(g::text, 3, '0'), null, null, null from generate_series(6, 40) g;
  insert into clinic_reception.patients values ('${U(305)}', '${OTHER}', '${U(205)}', 'F5', 'Other ws', null, null, null);`;

(async () => {
  const db = new PGlite();
  await db.exec(SETUP); await db.exec('set check_function_bodies = off;\n' + BRIDGE);
  const one = async sql => Object.values((await db.query(sql)).rows[0])[0];
  const def = () => one(`select pg_get_functiondef('clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure)`);
  const read = async () => { const r = []; for (const [ok, review] of [[true, false], [false, true], [false, false]]) {
      await db.exec(`update public.t_acc set ok = ${ok}, review = ${review}`); const c0 = Number(await one(`select nextval('public.t_arch')`));
      const v = await one(`select clinic_reception.bridge_snapshot('${W}', date '2026-12-14', date '2026-12-14')::text`);
      r.push({ v, calls: Number(await one(`select nextval('public.t_arch')`)) - c0 - 1 }); } return r; };

  const d0 = await def(), before = await read(), rows = JSON.parse(before[0].v).patients.length;
  assert.equal(rows, 38, '35 own patients + unknown + other workspace + no id');
  assert.ok(before[0].calls >= rows, 'live body: archive access checked once per patient (' + before[0].calls + ' calls for ' + rows + ' rows)');
  assert.equal(JSON.parse(before[0].v).patients.filter(p => p.archive_patient_id).length, 35, 'with access: own patients linked');
  assert.equal(JSON.parse(before[1].v).patients.filter(p => p.archive_patient_id).length, 35, 'with review access: own patients linked');
  assert.equal(JSON.parse(before[2].v).patients.filter(p => p.archive_patient_id).length, 0, 'without access: none linked');

  // refused when the anchor is not found exactly once — nothing changes
  await db.exec(`set check_function_bodies = off; ` + BRIDGE.replace('ok) acc', 'ok ) acc'));
  const dx = await def();
  await assert.rejects(db.exec(MIG), /نقطة التعديل archive_check_once/); await db.exec('rollback');
  assert.equal(await def(), dx, 'a refused run changes nothing');
  assert.equal(await one(`select to_regclass('clinic_reception.speed3_saved_defs') is null`), true);
  await db.exec('set check_function_bodies = off;\n' + BRIDGE); assert.equal(await def(), d0);

  await db.exec(MIG);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await read();
  for (let i = 0; i < 3; i++) {
    assert.equal(after[i].v, before[i].v, 'same patients list, order and links, case ' + i);
    assert.equal(after[i].calls, 1, 'after: archive access checked once per read, case ' + i);
  }
  assert.deepEqual((await db.query(`select name from clinic_reception.speed3_saved_defs`)).rows.map(r => r.name), ['archive_check_once']);

  await db.exec(RB);
  assert.equal(await def(), d0, 'rollback: body byte-identical');
  assert.equal(await one(`select to_regclass('clinic_reception.speed3_saved_defs') is null`), true);
  await assert.rejects(db.exec(RB), /الملف مش متطبّق/); await db.exec('rollback');
  console.log('reception archive check once: ok (' + before[0].calls + ' checks -> 1 for ' + rows + ' patients)');
})().catch(e => { console.error(e); process.exit(1); });
