// «الفلوس اتسلمت في وردية حد تاني» — SQL behaviour of 20261217600000_cross_shift_collect (PGlite, synthetic data).
const assert = require('node:assert/strict'), fs = require('node:fs'), boot = require('./helpers/reception.cjs'), { randomUUID } = require('crypto');
const MIG = 'supabase/migrations/20261217600000_cross_shift_collect.sql', RB = 'supabase/rollbacks/20261217600000_cross_shift_collect.rollback.sql';
(async () => {
  { const L = fs.readFileSync('tests/cross-shift-collect-live-rollback.sql', 'utf8'), M = fs.readFileSync(MIG, 'utf8');
    assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0], M.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body'); }
  const { db, as, rpc, id } = await boot(['reception_services_packages']);
  const w = await rpc('clinic_reception_bootstrap');
  const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  const cmd = (p_action, p_payload, p_token = randomUUID()) => rpc('clinic_reception_command', { p_workspace: w, p_action, p_payload, p_token });
  const xs = (p_action, p_payload = {}) => rpc('clinic_reception_cross_shift', { p_workspace: w, p_action, p_payload, p_token: randomUUID() });
  const q = async (sql, a = []) => { await db.exec('reset role'); return (await db.query(sql, a)).rows; };
  const s0 = await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: date, p_to: date });
  const provider = s0.providers[0].id;
  await db.exec('reset role');
  await db.exec(`alter table admins add column if not exists name text; update admins set name = 'موظف ' || right(id::text, 1);
    create table if not exists admin_extra_roles(admin_id uuid, role text);
    create table public.staff_notifications(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, kind text not null check (kind in ('booking_today','arrived')),
      appointment_id uuid, archive_patient_id uuid, title text not null, created_at timestamptz not null default now(), read_at timestamptz);
    insert into admins(id, role, active, name) values ('${id(4)}', 'accountant', true, 'محاسب');`);
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  await assert.rejects(() => db.exec(fs.readFileSync(MIG, 'utf8')), /من قبل/); await db.exec('rollback');
  await as(1);
  // admin 1 = morning (presser), admin 2 = night cashier, admin 3 = reception (no money rights here), admin 4 = accountant
  await cmd('member', { admin_id: id(2), capabilities: ['view', 'book', 'execute', 'collect'] });
  await cmd('member', { admin_id: id(4), capabilities: ['view'] });
  const service = (await cmd('service', { code: 'XS-1', name: 'خدمة تجربة', department: 'عيادة تجربة', price: 600, minutes: 20, bom: [] })).id;
  await cmd('availability', { provider_id: provider, starts_at: date + 'T05:00:00Z', ends_at: date + 'T21:00:00Z' });
  const reg = (await cmd('register', { name: 'خزينة الليل', direction: 'both' })).id, reg2 = (await cmd('register', { name: 'خزينة الصبح', direction: 'both' })).id;
  await as(2); const night = (await cmd('shift_open', { register_id: reg })).id;
  await as(1); const morning = (await cmd('shift_open', { register_id: reg2 })).id;
  const pts = (await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: date, p_to: date })).patients;
  const visitFor = async (n, hour) => { const a = (await cmd('book', { patient_id: pts[n].id, provider_id: provider, service_id: service, starts_at: date + 'T' + hour + ':00:00Z' })).id; return (await cmd('arrive', { id: a })).id; };
  const v1 = await visitFor(0, '06'), v2 = await visitFor(1 % pts.length, '07');

  // picker: last 48 h, not mine
  const list = await xs('shifts'); assert(list.some(s => s.id === night) && !list.some(s => s.id === morning), 'picker = others\' recent shifts');
  // refusals
  await assert.rejects(() => xs('request', { visit_id: v1, shift_id: night, amount: 600, method: 'instapay' }), /مش كاش/);
  await assert.rejects(() => xs('request', { visit_id: v1, shift_id: morning, amount: 600 }), /ورديتك/);
  await assert.rejects(() => xs('request', { visit_id: v1, shift_id: night, amount: 601 }), /المطلوب/);
  // 1) open target shift → request → only the night cashier can confirm → her own collect on her shift
  const r1 = await xs('request', { visit_id: v1, shift_id: night, amount: 600 });
  assert.equal(r1.status, 'pending'); assert.equal(r1.shift_open, true);
  await assert.rejects(() => xs('request', { visit_id: v1, shift_id: night, amount: 100 }), /مستني تأكيد/);
  assert.equal((await q("select count(*)::int c from public.staff_notifications where recipient_admin_id=$1 and kind='cross_shift_collect'", [id(2)]))[0].c, 1);
  await as(1); await assert.rejects(() => xs('confirm', { id: r1.id }), /صاحبة الوردية/);
  await as(2); const lst = await xs('list'); assert.equal(lst.for_me.length, 1);
  const c1 = await xs('confirm', { id: r1.id }); assert.equal(c1.status, 'confirmed');
  const pay = await q('select created_by, amount from clinic_reception.payments where patient_id=$1', [pts[0].id]);
  assert.equal(pay.length, 1); assert.equal(pay[0].created_by, id(2), 'booked by the night cashier herself'); assert.equal(Number(pay[0].amount), 600);
  assert.equal((await q('select count(*)::int c from clinic_reception.payments where created_by=$1', [id(1)]))[0].c, 0, 'the presser\'s shift is untouched');
  assert.equal((await xs('confirm', { id: r1.id })).status, 'confirmed', 'idempotent');
  // 2) deny → nothing posted, presser + accounts notified
  await as(1); const r2 = await xs('request', { visit_id: v2, shift_id: night, amount: 300 });
  await as(2); await assert.rejects(() => xs('deny', { id: r2.id }), /السبب/);
  assert.equal((await xs('deny', { id: r2.id, reason: 'مستلمتش حاجة' })).status, 'denied');
  assert.equal((await q("select count(*)::int c from clinic_reception.payments where patient_id=$1", [pts[1 % pts.length].id]))[0].c, pts.length > 1 ? 0 : 1);
  assert((await q("select count(*)::int c from public.staff_notifications where recipient_admin_id=$1", [id(4)]))[0].c >= 1, 'accounts alerted');
  // Finance 5's settle (stub): first a b3 refusal, later a success
  await db.exec('reset role'); await db.exec(`create schema if not exists clinic_finance; alter table clinic_reception.shifts add column if not exists finance_shift_id uuid;
    create table clinic_finance.settle_ok(ok boolean); insert into clinic_finance.settle_ok values (false);
    create function clinic_finance.cross_shift_collect_settle(p uuid) returns jsonb language plpgsql as $$ begin if not (select ok from clinic_finance.settle_ok) then raise exception 'no surplus case for this shift'; end if; return jsonb_build_object('mode','b1','request',p); end $$;`);
  await as(1);
  // 3) handed-over target shift → confirmed_closed → accounts queue; no finance settle yet → approve refused, refuse needs a note
  await as(2); await cmd('shift_close', { id: night, counted: 600 });
  await as(1); const r3 = await xs('request', { visit_id: v2, shift_id: night, amount: 300 });
  assert.equal(r3.shift_open, false);
  await as(2); assert.equal((await xs('confirm', { id: r3.id })).status, 'confirmed_closed', 'a b3 refusal does not undo her «أيوه»');
  assert.match((await q('select outcome->>\'settle_error\' e from clinic_reception.cross_shift_collects where id=$1', [r3.id]))[0].e, /no surplus case/);
  await as(4); const qd = await xs('list'); assert(qd.queue.some(x => x.id === r3.id), 'in the accounts queue');
  await as(3); await assert.rejects(() => xs('decide', { id: r3.id, approve: false, note: 'لا' }), /للحسابات/);
  await as(1); await assert.rejects(() => xs('decide', { id: r3.id, approve: false, note: 'رفض' }), /انت اللي قدّمته/, 'maker ≠ checker');
  // a stale pending request (> 24 h): approve refused (nobody confirmed), refuse allowed
  await as(1); const v3 = await visitFor(0, '08'); const r5 = await xs('request', { visit_id: v3, shift_id: night, amount: 100 });
  await q("update clinic_reception.cross_shift_collects set created_at = now() - interval '25 hours' where id = $1", [r5.id]);
  await as(4); await assert.rejects(() => xs('decide', { id: r5.id, approve: true }), /ما ردّتش/);
  assert.equal((await xs('decide', { id: r5.id, approve: false, note: 'محدش رد' })).status, 'refused');
  await as(4); await assert.rejects(() => xs('decide', { id: r3.id, approve: true }), /no surplus case/, 'b3: the accountant sees the reason');
  await q('update clinic_finance.settle_ok set ok = true'); await as(4);
  assert.equal((await xs('decide', { id: r3.id, approve: true })).status, 'settled');
  // 4) rollback keeps a backup of the requests, restores the bell constraint; re-apply works
  await db.exec('reset role'); await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal(Number((await db.query('select count(*) c from clinic_reception.cross_shift_collects_backup')).rows[0].c), 4);
  assert((await db.query("select pg_get_constraintdef(oid) d from pg_constraint where conname='staff_notifications_kind_check'")).rows[0].d.indexOf('cross_shift_collect') < 0);
  await db.exec('drop table clinic_reception.cross_shift_collects_backup'); await db.exec(fs.readFileSync(MIG, 'utf8'));
  console.log('PASS cross-shift collect SQL: picker, refusals, open shift confirm = her own collect, deny + alerts, handed-over → accounts, maker ≠ checker, settle hook, rollback.');
})().catch(e => { console.error(e); process.exit(1); });
