// ci:fast
// 20261204200000 «طالب فيزيتا شامل» from the website (owner 2026-12-04): requested_discount ('vezeeta' only) on customer_bookings and
// fallback_bookings; fallback_api 'book' validates + stores it; fallback_row shows it; nothing else changes. In-memory Postgres (PGlite),
// migration + rollback + re-apply. Also: booking-sync-ingest copies it (static), and the live-rollback test carries every migration statement.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261204200000_booking_requested_discount.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261204200000_booking_requested_discount.rollback.sql'), 'utf8');
(async () => {
  const db = new PGlite();
  await db.exec(`create role service_role; create role anon; create role authenticated; create schema clinic_reception;
    create table public.customer_bookings(id uuid primary key default gen_random_uuid(), booking_request_id text unique, status text default 'confirmed');
    create table clinic_reception.fallback_bookings(id uuid primary key default gen_random_uuid(), booking_request_id text unique, phone text, status text default 'pending');
    create function clinic_reception.fallback_row(f clinic_reception.fallback_bookings) returns jsonb language sql stable as $$ select jsonb_build_object('fallback_booking_id', f.id, 'status', f.status) $$;
    create function clinic_reception.fallback_api_before_payer(p_op text, p jsonb) returns jsonb language sql as $$ select '{}'::jsonb $$;
    create function clinic_reception.set_booking_discount_before_vezeeta_sms_only(a uuid, b uuid, c jsonb, d uuid) returns void language sql as $$ select $$;
    create function clinic_reception.fallback_api(p_op text, p jsonb) returns jsonb language plpgsql as $$ begin
      if p_op = 'book' then
        if p->>'payment_mode' = 'cash' then return jsonb_build_object('ok', false, 'error', 'invalid_payer'); end if;
        insert into clinic_reception.fallback_bookings(booking_request_id, phone) values (p->>'booking_request_id', p->>'phone') on conflict do nothing;
        return jsonb_build_object('ok', true, 'status', 'pending', 'seen', p); end if;
      return jsonb_build_object('ok', true, 'op', p_op, 'seen', p); end $$;
    insert into public.customer_bookings(booking_request_id) values ('b1');`);
  const apply = async () => { await db.exec(M); };
  await apply();
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/, 'second apply refused');
  await db.exec('rollback');

  // columns: null or 'vezeeta' only
  await db.exec("update public.customer_bookings set requested_discount = 'vezeeta' where booking_request_id = 'b1'");
  await db.exec("update public.customer_bookings set requested_discount = null where booking_request_id = 'b1'");
  await assert.rejects(() => db.exec("update public.customer_bookings set requested_discount = 'staff' where booking_request_id = 'b1'"), /check/i, 'customer_bookings: other value refused');
  await db.exec('rollback');
  await assert.rejects(() => db.exec("insert into clinic_reception.fallback_bookings(booking_request_id, requested_discount) values ('x', 'VEZEETA')"), /check/i, 'fallback_bookings: other value refused');
  await db.exec('rollback');

  const api = async (op, p) => (await db.query('select clinic_reception.fallback_api($1, $2::jsonb) r', [op, JSON.stringify(p)])).rows[0].r;
  const n = async (like) => (await db.query('select count(*)::int n from clinic_reception.fallback_bookings where booking_request_id like $1', [like])).rows[0].n;
  // other ops and bookings without the field: passed through untouched
  assert.deepEqual(await api('status', { requested_discount: 'bad', x: 1 }), { ok: true, op: 'status', seen: { requested_discount: 'bad', x: 1 } }, 'other ops untouched');
  const plain = await api('book', { booking_request_id: 'aaaa-1', phone: '01000000001' });
  assert.equal(plain.ok, true); assert.equal(plain.seen.requested_discount, undefined, 'payload not changed');
  assert.equal((await api('book', { booking_request_id: 'aaaa-2', phone: '01000000002', requested_discount: '' })).ok, true, 'empty = no request');
  assert.equal((await db.query("select count(*)::int n from clinic_reception.fallback_bookings where requested_discount is not null")).rows[0].n, 0);
  // any other value: ignored (recorded null) — the booking is never failed because of it
  for (const [i, bad] of ['staff', 'Vezeeta', '40', 'vezeeta;drop'].entries()) {
    assert.equal((await api('book', { booking_request_id: 'bbbb-' + i, phone: '01000000003', requested_discount: bad })).ok, true, bad);
  }
  assert.equal(await n('bbbb%'), 4, 'other values: still parked');
  assert.equal((await db.query("select count(*)::int n from clinic_reception.fallback_bookings where booking_request_id like 'bbbb%' and requested_discount is not null")).rows[0].n, 0, 'other values: recorded null');
  // valid: parked + flagged; the inner booking still sees the full payload (payer step keeps working)
  const ok = await api('book', { booking_request_id: 'cccc-1', phone: '01000000004', requested_discount: 'vezeeta' });
  assert.equal(ok.ok, true); assert.equal(ok.seen.requested_discount, 'vezeeta');
  assert.equal((await db.query("select requested_discount r from clinic_reception.fallback_bookings where booking_request_id = 'cccc-1'")).rows[0].r, 'vezeeta');
  // inner refusal (e.g. invalid payer): nothing parked, nothing flagged
  assert.deepEqual(await api('book', { booking_request_id: 'dddd-1', phone: '01000000005', requested_discount: 'vezeeta', payment_mode: 'cash' }), { ok: false, error: 'invalid_payer' });
  assert.equal(await n('dddd%'), 0);
  // the reception row keeps its old fields and adds requested_discount
  const row = async (id) => (await db.query('select clinic_reception.fallback_row(f) r from clinic_reception.fallback_bookings f where booking_request_id = $1', [id])).rows[0].r;
  const r1 = await row('cccc-1'); assert.equal(r1.requested_discount, 'vezeeta'); assert.ok(r1.fallback_booking_id && r1.status === 'pending', 'old fields kept');
  assert.equal((await row('aaaa-1')).requested_discount, null);
  // nobody but the wrappers' owner can call the inner bodies
  const priv = (await db.query(`select p.proname, has_function_privilege('authenticated', p.oid, 'execute') a, has_function_privilege('anon', p.oid, 'execute') b
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'clinic_reception' and p.proname in ('fallback_api','fallback_row','fallback_api_before_vezeeta_request','fallback_row_before_vezeeta_request')`)).rows;
  assert.equal(priv.length, 4); assert.ok(priv.every(x => !x.a && !x.b), 'no client execute');

  // rollback restores the previous functions, drops the columns; re-apply works
  await db.exec(RB);
  const cols = (await db.query("select count(*)::int n from information_schema.columns where column_name = 'requested_discount'")).rows[0].n;
  assert.equal(cols, 0, 'columns dropped');
  assert.equal((await db.query("select to_regprocedure('clinic_reception.fallback_api_before_vezeeta_request(text,jsonb)') r")).rows[0].r, null);
  assert.equal((await api('book', { booking_request_id: 'eeee-1', phone: '01000000006', requested_discount: 'anything' })).ok, true, 'old body back (ignores the field)');
  assert.equal((await row('eeee-1')).requested_discount, undefined, 'old row back');
  await apply();
  assert.equal((await row('cccc-1')).requested_discount, null, 're-applied (flags were dropped with the column)');

  // booking-sync-ingest copies the field, refuses any other value
  const ing = fs.readFileSync(path.join(ROOT, 'supabase/functions/booking-sync-ingest/index.ts'), 'utf8');
  assert.match(ing, /if \(body\.requested_discount === "vezeeta"\) \{\s*patch\.requested_discount = "vezeeta";\s*\}/, 'ingest copies vezeeta only');
  assert.ok(!/invalid_requested_discount/.test(ing), 'ingest never fails a booking because of it');

  // the live-rollback test contains every statement of the migration and ends in ROLLBACK
  const live = fs.readFileSync(path.join(ROOT, 'tests/booking-requested-discount-live-rollback.sql'), 'utf8');
  const strip = s => s.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ').trim();
  const body = strip(M).replace(/^begin; /i, '').replace(/ commit;$/i, '');
  assert.ok(strip(live).includes(body), 'live-rollback test carries the whole migration body');
  assert.match(strip(live), /rollback;[^;]*;?[^;]*;?[^;]*;?\s*$/i, 'ends with ROLLBACK (+ after-checks)');
  assert.ok(!/\bcommit\s*;/i.test(strip(live)), 'no COMMIT in the live test');
  console.log('booking-requested-discount-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
