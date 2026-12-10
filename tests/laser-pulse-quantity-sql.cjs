// ci:fast
// 20261210990000 laser pulse quantity (PGlite) — owner 2026-12-10 «الحالة دي عملت ١٥٣ نبضة، مش راضي يعمل الكمية أكتر من ٩٩ نبضة».
// Stand-ins carry the exact quantity lines of the booking wrapper (20261120200000) and the arrival wrapper (20261121140000), like live.
//   - before: 153 refused by the wrapper and by CHECK appointments_quantity_range;
//   - after: a laser pulse service takes 153 / 9999 (booking + arrival); any other service still refuses 100 (trigger, clear message);
//     10000 refused; changing a 153-pulse booking to another service refused; 99 still fine everywhere;
//   - public.clinic_reception_quantity_caps: pulse codes + limits, access-checked; grants;
//   - anchors guarded (found ≠ 1 → refused, nothing left); second run refused;
//   - rollback refused while a booking holds > 99; then exact (bodies byte-identical, CHECK 1–99 back, trigger gone);
//   - the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210990000_laser_pulse_quantity.sql'), RB = R('supabase/rollbacks/20261210990000_laser_pulse_quantity.rollback.sql');
const LIVE = R('tests/laser-pulse-quantity-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const BK = R('supabase/migrations/20261120200000_reception_booking_qty_continuation_no_answer.sql').split('\n').slice(116, 122).join('\n');
const AR = R('supabase/migrations/20261121140000_reception_arrival_sessions.sql').split('\n').slice(50, 55).join('\n');
assert.ok(BK.includes("not between 1 and 99 then") && AR.includes("has_q and (("), 'live quantity lines found');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), PULSE = U(11), CROWN = U(12), A1 = U(21), A2 = U(22);
const SETUP = (bk, ar) => `create role anon; create role authenticated; create schema clinic_reception;
  create table clinic_reception.services(id uuid primary key, workspace_id uuid, code text);
  create table clinic_reception.laser_pulse_services(service_code text primary key);
  create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, service_id uuid, quantity integer not null default 1);
  alter table clinic_reception.appointments add constraint appointments_quantity_range check (quantity between 1 and 99);
  insert into clinic_reception.services values ('${PULSE}','${WS}','0009001'),('${CROWN}','${WS}','0000100');
  insert into clinic_reception.laser_pulse_services values ('0009001');
  insert into clinic_reception.appointments values ('${A1}','${WS}','${PULSE}',1),('${A2}','${WS}','${CROWN}',1);
  create function clinic_reception.access(p_workspace uuid, p_cap text) returns uuid language plpgsql stable as $$
  begin if current_setting('test.deny', true) = 'on' then raise exception 'not allowed' using errcode = '42501'; end if; return '${U(9)}'::uuid; end $$;
  -- booking wrapper stand-in (book / reschedule «عدد الخدمة»)
  create function clinic_reception.cmd_book(p_payload jsonb, p_id uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
  declare qty integer; has_q boolean := p_payload ? 'quantity';
  begin
${bk}
    update clinic_reception.appointments a set quantity = qty, service_id = coalesce(nullif(p_payload->>'service_id', '')::uuid, a.service_id) where a.id = p_id;
  end $$;
  -- arrival wrapper stand-in («عدد الجلسات / المناطق»)
  create function clinic_reception.cmd_arrive(p_payload jsonb, p_id uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
  declare qty integer; has_q boolean; has_a boolean;
  begin
${ar}
    update clinic_reception.appointments a set quantity = coalesce(qty, a.quantity) where a.id = p_id;
  end $$;`;
(async () => {
  const db = new PGlite();
  await db.exec(SETUP(BK, AR));
  const book = (q, id = A1, svc) => db.query(`select clinic_reception.cmd_book($1::jsonb, $2)`, [JSON.stringify(Object.assign({ quantity: String(q) }, svc ? { service_id: svc } : {})), id]);
  const arrive = (q, id = A1) => db.query(`select clinic_reception.cmd_arrive($1::jsonb, $2)`, [JSON.stringify({ quantity: String(q) }), id]);
  const qtyOf = async id => (await db.query(`select quantity from clinic_reception.appointments where id = $1`, [id])).rows[0].quantity;
  const defs = async () => (await db.query(`select pg_get_functiondef('clinic_reception.cmd_book(jsonb,uuid)'::regprocedure) b, pg_get_functiondef('clinic_reception.cmd_arrive(jsonb,uuid)'::regprocedure) a`)).rows[0];
  // before
  await assert.rejects(book(153), /من 1 لـ 99/);
  await assert.rejects(db.exec(`update clinic_reception.appointments set quantity = 153 where id = '${A1}'`), /appointments_quantity_range/);
  const defs0 = await defs();

  await db.exec(MIG);
  // booking «عدد الخدمة»: pulse up to 9999
  await book(153); assert.equal(await qtyOf(A1), 153, 'pulse booking 153');
  await book(9999); assert.equal(await qtyOf(A1), 9999);
  await assert.rejects(book(10000), /من 1 لـ 99 \(ونبضات الليزر لحد 9999\)/);
  await assert.rejects(book(0), /من 1 لـ 99/);
  await assert.rejects(book('12a'), /من 1 لـ 99/);
  // other services: 1–99 as before
  await book(99, A2); assert.equal(await qtyOf(A2), 99);
  await assert.rejects(book(100, A2), /أكتر من 99 مسموح بس لخدمات نبضات الليزر/);
  assert.equal(await qtyOf(A2), 99, 'unchanged after refusal');
  // switching a 153-pulse booking to another service is refused; to 99 it works
  await book(153); await assert.rejects(book(153, A1, CROWN), /نبضات الليزر/);
  await book(50, A1, CROWN); assert.equal(await qtyOf(A1), 50); await book(1, A1, PULSE);
  // arrival «عدد الجلسات / المناطق»
  await arrive(153); assert.equal(await qtyOf(A1), 153, 'arrival pulse 153');
  await assert.rejects(arrive(120, A2), /نبضات الليزر/);
  await arrive(7, A2); assert.equal(await qtyOf(A2), 7);
  await assert.rejects(arrive(10000), /عدد الجلسات \/ المناطق لازم يكون رقم صحيح من 1 لـ 99 \(ونبضات الليزر لحد 9999\)/);
  // direct writes are guarded too (CHECK 1–9999 + trigger)
  await assert.rejects(db.exec(`update clinic_reception.appointments set quantity = 10000 where id = '${A1}'`), /appointments_quantity_range|لحد 9999/);
  await assert.rejects(db.exec(`insert into clinic_reception.appointments values ('${U(23)}','${WS}','${CROWN}',150)`), /نبضات الليزر/);
  // caps RPC
  const caps = (await db.query(`select public.clinic_reception_quantity_caps('${WS}') v`)).rows[0].v;
  assert.deepEqual(caps, { max: 99, pulse_max: 9999, pulse_codes: ['0009001'] });
  await db.exec(`set test.deny = 'on'`); await assert.rejects(db.query(`select public.clinic_reception_quantity_caps('${WS}')`), /not allowed/); await db.exec(`set test.deny = 'off'`);
  const g = (await db.query(`select has_function_privilege('authenticated','public.clinic_reception_quantity_caps(uuid)','execute') a,
     has_function_privilege('anon','public.clinic_reception_quantity_caps(uuid)','execute') b,
     has_function_privilege('authenticated','clinic_reception.quantity_cap(uuid)','execute') c`)).rows[0];
  assert.deepEqual(g, { a: true, b: false, c: false });
  await assert.rejects(db.exec(MIG), /already exists/); await db.exec('rollback');

  // rollback refused while a booking holds > 99
  await assert.rejects(db.exec(RB), /أكتر من 99/); await db.exec('rollback');
  await db.exec(`update clinic_reception.appointments set quantity = 1 where id = '${A1}'`);
  await db.exec(RB);
  const defs1 = await defs();
  assert.equal(defs1.b, defs0.b, 'booking wrapper byte-identical after rollback'); assert.equal(defs1.a, defs0.a, 'arrival wrapper byte-identical after rollback');
  await assert.rejects(book(153), /العدد لازم يكون رقم صحيح من 1 لـ 99'?$/);
  await assert.rejects(db.exec(`update clinic_reception.appointments set quantity = 153 where id = '${A1}'`), /appointments_quantity_range/);
  const left = (await db.query(`select (select count(*) from pg_trigger where tgname = 'appointment_quantity_cap')::int t, to_regprocedure('public.clinic_reception_quantity_caps(uuid)') c,
     to_regclass('clinic_reception.laser_qty_saved_defs') s`)).rows[0];
  assert.deepEqual(left, { t: 0, c: null, s: null });
  await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');

  // anchors guarded: the arrival line in two functions → refused, nothing left behind
  const db2 = new PGlite();
  await db2.exec(SETUP(BK, AR));
  await db2.exec(`create function clinic_reception.cmd_arrive2(p_payload jsonb) returns void language plpgsql as $$ declare qty integer; has_q boolean; has_a boolean; begin
${AR}
  end $$;`);
  await assert.rejects(db2.exec(MIG), /arrival quantity anchor found 2 times/); await db2.exec('rollback');
  assert.equal((await db2.query(`select to_regclass('clinic_reception.laser_qty_saved_defs') t`)).rows[0].t, null);
  const db3 = new PGlite();
  await db3.exec(SETUP(BK.replace('1 لـ 99', '1 لـ ٩٩'), AR));
  await assert.rejects(db3.exec(MIG), /booking quantity anchor found 0 times/); await db3.exec('rollback');
  console.log('PASS laser pulse quantity (SQL): pulse services 1–9999 on booking + arrival, other services 1–99 (trigger), caps RPC, anchors guarded, rollback refused while >99 then exact.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
