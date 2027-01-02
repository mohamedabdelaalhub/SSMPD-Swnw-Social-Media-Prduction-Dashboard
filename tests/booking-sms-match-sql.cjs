// ci:fast
// «مطابقة رسايل الحجز مع ماسا» (owner 2026-12-06; mig 20261206500000). PGlite + the real reception functions, LIVE workspace.
// The 3 real sample FORMATS from the owner (names and phones replaced by made-up ones — none real in the repo):
//   اكشف «إكشف: لديك حجز جديد: … - 015… - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد احمد, حدائق الاهرام»
//   فيزيتا «حجز جديد: … - ٠١٥… - اليوم ١٢/٣ - ٨:٠٥ م - حدائق الأهرام - دكتورة دينا حسنى»  (Arabic digits, month/day)
//   كلينيدو «حجزجديد على عيادة عيادة الدكتور دينا حسني, 2026-12-03  من الساعه 08:00 م - 11:59 م, …, +2011…»
// Checks: the parser on the exact samples; matching on phone + day + doctor (حسني/حسنى, «د.»); one match → «موجود في ماسا ✓», done,
// the booking's 'unknown' source becomes the platform, a chosen source stays; none → pending → 30 min → unmatched; a late Masa
// booking matches by itself; two bookings → ambiguous; an unknown text → unread (never fails); the sweep is reception-only;
// «تغيير ميعاد» / «إلغاء» (no phone/hour: name + doctor + day) moved / cancelled by themselves on one sure booking, else «راجعه»; rollback.
const boot = require('./helpers/reception.cjs'), assert = require('node:assert/strict'), fs = require('fs'), { randomUUID } = require('crypto');
const M1 = 'supabase/migrations/20261206100000_vezeeta_sms_inbox.sql', M2 = 'supabase/migrations/20261206450000_booking_sms_sources.sql',
  MIG = 'supabase/migrations/20261206500000_booking_sms_match.sql', RB = 'supabase/rollbacks/20261206500000_booking_sms_match.rollback.sql';
const AR = s => s.replace(/[0-9]/g, d => '٠١٢٣٤٥٦٧٨٩'[d]);
(async () => {
  const { db, rpc, id, as } = await boot(['reception_services_packages', 'reception_contracts_controls']);
  await db.exec('reset role');
  await db.exec(`alter table admins add column if not exists name text; create role service_role nologin; grant usage on schema public to service_role;
    create table if not exists clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(), source text, appointment_id uuid, phone text, created_at timestamptz default now(),
      state text default 'booked', ext_status text default 'active', starts_at timestamptz, review_kind text, reason text);
    alter table admins add column if not exists user_id uuid;
    create or replace function my_admin_id() returns uuid language sql stable as $$ select coalesce((select a.id from admins a where a.user_id::text = nullif(current_setting('request.jwt.claim.sub', true), '')),
      nullif(current_setting('test.admin', true), '')::uuid) $$;
    create schema if not exists clinic_people; create table clinic_people.people(id uuid primary key default gen_random_uuid(), admin_id uuid, doctor_key text);
    create table public.request_decision_notices(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, source text, source_id uuid, decision text, kind_label text, subject text,
      decided_by uuid, decided_by_name text, note text, visit_id uuid, appointment_id uuid, appointment_day date, created_at timestamptz not null default now(), read_at timestamptz);
    create table clinic_reception.auto_book_settings(id boolean primary key default true, enabled boolean, workspace_id uuid, system_admin_id uuid);`);
  await as(1); const ws = await rpc('clinic_reception_bootstrap');
  const cmd = (a, p) => rpc('clinic_reception_command', { p_workspace: ws, p_action: a, p_payload: p, p_token: randomUUID() });
  const cairo = ms => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(ms));
  const today = cairo(Date.now()), tomorrow = cairo(Date.now() + 86400000), at = (day, hm) => new Date(day + 'T' + hm + ':00' + new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',timeZoneName:'longOffset'}).format(new Date(day+'T12:00:00Z')).slice(-6)).toISOString();
  let s = await rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: today, p_to: today });
  const prov = s.providers[0].id, dept = s.providers[0].department, svc = (await cmd('service', { code: 'CHK', name: 'كشف', department: dept, price: 300, minutes: 15, bom: [] })).id;
  await db.exec('reset role');
  await db.query("update clinic_reception.providers set name='د. دينا حسني' where id=$1", [prov]);
  const prov2 = (await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch) select workspace_id,'د. عمر خالد',department,branch from clinic_reception.providers where id=$1 returning id", [prov])).rows[0].id;
  const pats = s.patients.map(p => p.id);
  await db.query("update clinic_reception.patients set phone='01512345678' where id=$1", [pats[0]]);
  await db.query("update clinic_reception.patients set phone='+20 111 234 5678' where id=$1", [pats[1] || pats[0]]);
  await db.query("update clinic_reception.workspaces set mode='live' where id=$1", [ws]); await db.exec("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
  await db.query("insert into admins(id,role,active) values($1,'designer',true)", [id(6)]);
  await as(1); for (const pv of [prov, prov2]) for (const dd of [today, tomorrow]) await cmd('availability', { provider_id: pv, starts_at: at(dd, '07:00'), ends_at: at(dd, '23:30') });
  await db.exec('reset role');
  for (const f of [M1, M2, 'supabase/migrations/20261206110000_app_toasts.sql']) await db.exec(fs.readFileSync(f, 'utf8'));
  const SYS_USER = '7a000000-0000-4000-8000-000000000001';
  await db.query('update admins set user_id=$1 where id=$2', [SYS_USER, id(1)]);
  await db.query('insert into clinic_reception.auto_book_settings values (true, true, $1, $2)', [ws, id(1)]);
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  await assert.rejects(() => db.exec(fs.readFileSync(MIG, 'utf8')), /من قبل/); await db.exec('rollback');
  const q = async (sql, a) => (await db.query(sql, a)).rows;
  // 1) the parser on the EXACT sample texts (fixed reference days)
  const parse = async (src, body, ref) => (await q('select clinic_reception.bsms_parse($1,$2,$3) p', [src, body, ref]))[0].p;
  let p = await parse('akshef', 'إكشف: لديك حجز جديد: سارة تجربة - 01512345678 - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد احمد, حدائق الاهرام', '2026-12-06T10:00:00Z');
  assert.deepEqual([p.day, p.time_from, p.time_to, p.doctor, p.phone, p.patient_name, p.branch], ['2026-12-07', '18:00', '21:00', 'عمر خالد احمد', '01512345678', 'سارة تجربة', 'حدائق الاهرام']);
  p = await parse('vezeeta', 'حجز جديد: منى تجربة - ٠١٥١٢٣٤٥٦٧٨ - اليوم ١٢/٣ - ٨:٠٥ م - حدائق الأهرام - دكتورة دينا حسنى', '2026-12-03T08:00:00Z');
  assert.deepEqual([p.day, p.time_from, p.doctor, p.phone, p.patient_name], ['2026-12-03', '20:05', 'دينا حسنى', '01512345678', 'منى تجربة'], 'Arabic digits, 12/3 = 3 Dec');
  p = await parse('clinidu', 'حجزجديد على عيادة عيادة الدكتور دينا حسني, 2026-12-03  من الساعه 08:00 م - 11:59 م, هدى تجربة, +201112345678', '2026-12-03T08:00:00Z');
  assert.deepEqual([p.day, p.time_from, p.time_to, p.doctor, p.phone, p.patient_name], ['2026-12-03', '20:00', '23:59', 'دينا حسني', '01112345678', 'هدى تجربة']);
  assert.equal(await parse('vezeeta', 'تم إلغاء حجزك', '2026-12-03T08:00:00Z'), null, 'unknown text → null (never fails)');
  assert.equal((await parse('vezeeta', 'إكشف: لديك حجز جديد: سارة - 01512345678 - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد, x', '2026-12-06T10:00:00Z')).format, 'akshef', 'a wrong src falls back to the other formats');
  assert.equal((await q("select clinic_reception.bsms_same_doctor('د. دينا حسني','دكتورة دينا حسنى') a, clinic_reception.bsms_same_doctor('د. عمر خالد','عمر خالد احمد') b, clinic_reception.bsms_same_doctor('د. دينا حسني','دينا محمد') c"))[0].a, true);
  // 2) bookings (Masa-like: source unknown) and live SMS made from today's dates
  await as(1);
  const bk1 = (await cmd('book', { patient_id: pats[0], provider_id: prov2, service_id: svc, starts_at: at(today, '18:00'), source: 'unknown' })).id;
  const bkChosen = (await cmd('book', { patient_id: pats[1] || pats[0], provider_id: prov, service_id: svc, starts_at: at(today, '20:00'), source: 'phone' })).id;
  const [y, mo, d] = today.split('-').map(Number), wdName = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'][new Date(today + 'T12:00:00Z').getUTCDay()];
  const ing = async (src, body, key) => { await db.exec('reset role'); await db.query("select set_config('test.admin', '', false)"); await db.exec('set role service_role'); const r = (await q('select public.vezeeta_sms_ingest($1,$2,$3,now(),$4) r', [key.repeat(64), 'Sender', body, src]))[0].r; await db.exec('reset role'); return r; };
  const row = async id_ => (await q('select * from public.vezeeta_sms where id=$1', [id_]))[0];
  let r = await ing('akshef', `إكشف: لديك حجز جديد: سارة تجربة - 01512345678 - الميعاد: ${wdName} ${d}/${mo} من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد احمد, حدائق الاهرام`, 'a');
  let v = await row(r.id);
  assert.deepEqual([v.source, v.match_state, v.status, v.appointment_id, v.match_note], ['akshef', 'matched', 'done', bk1, 'موجود في ماسا ✓'], 'akshef → its Masa booking');
  assert.equal((await q('select source from clinic_reception.appointments where id=$1', [bk1]))[0].source, 'akshef', 'unknown source → the platform');
  r = await ing('clinidu', `حجزجديد على عيادة عيادة الدكتور دينا حسني, ${today}  من الساعه 08:00 م - 11:59 م, هدى تجربة, +201112345678`, 'b');
  v = await row(r.id); assert.deepEqual([v.match_state, v.appointment_id], ['matched', bkChosen]);
  assert.equal((await q('select source from clinic_reception.appointments where id=$1', [bkChosen]))[0].source, 'phone', 'a source a person chose stays');
  // none yet → pending; after 30 min → unmatched (the sweep); a late Masa booking → matched by itself
  const [ty, tm, td] = tomorrow.split('-').map(Number);
  r = await ing('vezeeta', AR(`حجز جديد: منى تجربة - 01512345678 - اليوم ${tm}/${td} - 8:05 م - حدائق الأهرام - دكتورة دينا حسنى`), 'c');
  v = await row(r.id); assert.deepEqual([v.source, v.match_state, v.status, (v.parsed || {}).day], ['vezeeta', 'pending', 'new', tomorrow]);
  await q("update public.vezeeta_sms set created_at = now() - interval '31 minutes' where id=$1", [r.id]);
  await as(1); await cmd('member', { admin_id: id(3), capabilities: ['view', 'book'] });
  await as(6); await assert.rejects(() => db.query('select public.booking_sms_sweep($1)', [ws]), /./, 'a designer cannot sweep'); await db.exec('reset role');
  await as(3); const sw = (await q('select public.booking_sms_sweep($1) r', [ws]))[0].r; assert.equal(sw.ok, true);
  await db.exec('reset role'); v = await row(r.id); assert.deepEqual([v.match_state, v.match_note], ['unmatched', 'مش لاقيه في ماسا — راجعه'], '30 min → unmatched');
  await db.exec('begin'); await as(1);
  const late = (await cmd('book', { patient_id: pats[0], provider_id: prov, service_id: svc, starts_at: at(tomorrow, '20:05'), source: 'unknown' })).id;
  await db.exec('reset role'); await db.exec('commit');
  v = await row(r.id); assert.deepEqual([v.match_state, v.appointment_id], ['matched', late], 'a late Masa booking matches by itself');
  assert.equal((await q('select source from clinic_reception.appointments where id=$1', [late]))[0].source, 'vezeeta');
  // two bookings → ambiguous
  await as(1);
  await cmd('book', { patient_id: pats[0], provider_id: prov2, service_id: svc, starts_at: at(tomorrow, '10:00'), source: 'unknown' });
  await cmd('book', { patient_id: pats[0], provider_id: prov2, service_id: svc, starts_at: at(tomorrow, '12:00'), source: 'unknown', same_day_ok: true });
  await db.exec('reset role');
  const wd2 = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'][new Date(tomorrow + 'T12:00:00Z').getUTCDay()];
  r = await ing('akshef', `إكشف: لديك حجز جديد: سارة تجربة - 01512345678 - الميعاد: ${wd2} ${td}/${tm} من: 10:00 صباحاً - الى:1:00 مساءً دكتور عمر خالد, حدائق الاهرام`, 'd');
  v = await row(r.id); assert.equal(v.match_state, 'ambiguous'); assert.equal(v.status, 'new');
  // «تغيير ميعاد» / «إلغاء» (main chat 7, owner «يغير المعاد … ويبعت اشعار» / «يلغيه لوحده ويبعت إشعار»): exact sample formats, names made up
  p = await parse('vezeeta', AR('تغير حجز رحاب تجربة من غدا 11/27 إلى غدا 11/28 - حدائق الأهرام - دكتور أحمد سمير فى عيادات عيادات سونو التخصصية'), '2026-11-26T18:00:00Z');
  assert.deepEqual([p.kind, p.patient_name, p.old_day, p.new_day, p.day, p.doctor, p.branch, p.phone], ['change', 'رحاب تجربة', '2026-11-27', '2026-11-28', '2026-11-27', 'أحمد سمير', 'حدائق الأهرام', null]);
  p = await parse('akshef', 'تغير حجز رحاب تجربة من اليوم 12/31 إلى غدا 1/2 - حدائق الأهرام - دكتورة دينا حسنى فى عيادات سونو', '2026-12-31T08:00:00Z');
  assert.deepEqual([p.old_day, p.new_day, p.doctor], ['2026-12-31', '2027-01-02', 'دينا حسنى'], 'the year crosses (Dec → Jan), any src');
  p = await parse('vezeeta', AR('ألغى رحاب تجربة موعد غدا 11/23 - حدائق الأهرام - دكتور أحمد سمير'), '2026-11-22T18:00:00Z');
  assert.deepEqual([p.kind, p.patient_name, p.day, p.doctor, p.branch], ['cancel', 'رحاب تجربة', '2026-11-23', 'أحمد سمير', 'حدائق الأهرام']);
  p = await parse('clinidu', 'قام المريض رحاب تجربة بإلغاء موعده في عيادة عيادة الدكتور دينا حسني بتاريخ 03-12-2026', '2026-12-02T18:00:00Z');
  assert.deepEqual([p.kind, p.patient_name, p.day, p.doctor], ['cancel', 'رحاب تجربة', '2026-12-03', 'دينا حسني'], 'clinidu d-m-y');
  const P2 = pats[1]; assert.ok(P2 && P2 !== pats[0], 'two demo patients');
  await q("update clinic_reception.patients set name='سارة أحمد تجربة' where id=$1", [pats[0]]);
  await q("update clinic_reception.patients set name='هدى سمير تجربة' where id=$1", [P2]);
  const appt = async a_ => (await q('select * from clinic_reception.appointments where id=$1', [a_]))[0];
  const hhmm = ms => new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date(ms));
  const after = cairo(Date.now() + 2 * 86400000), [, am, ad] = after.split('-').map(Number);
  const chg = `تغير حجز سارة احمد تجربة من غدا ${tm}/${td} إلى غدا ${am}/${ad} - حدائق الأهرام - دكتورة دينا حسنى فى عيادات عيادات سونو التخصصية`;
  // 1) the new day has no schedule for the doctor → nothing moves, «راجعه»
  r = await ing('vezeeta', AR(chg), '1'); v = await row(r.id);
  assert.deepEqual([v.kind, v.match_state, v.status, v.appointment_id], ['change', 'matched', 'new', late]); assert.match(v.match_note, /^تغيير ميعاد من فيزيتا — مقدرتش أنقله لوحدي \(.+\)، راجعه$/);
  let A = await appt(late); assert.equal(cairo(Date.parse(A.starts_at)), tomorrow, 'not moved');
  // 2) schedule added → the next sweep moves it: same hour + doctor, as the auto-booking account, card for reception
  await as(1); await cmd('availability', { provider_id: prov, starts_at: at(after, '07:00'), ends_at: at(after, '23:30') });
  await as(3); await q('select public.booking_sms_sweep($1)', [ws]); await db.exec('reset role');
  v = await row(r.id); A = await appt(late);
  assert.deepEqual([v.match_state, v.status, v.sms_action, v.match_note], ['matched', 'done', 'moved', 'اتنقل تلقائي ✓']);
  assert.deepEqual([cairo(Date.parse(A.starts_at)), hhmm(Date.parse(A.starts_at)), A.provider_id, A.status], [after, '20:05', prov, 'booked'], 'moved to the new day, same hour + doctor');
  const audMove = await q("select actor_id from clinic_reception.audit where entity_id=$1 order by created_at desc limit 1", [late]);
  assert.equal(audMove[0] && audMove[0].actor_id, id(1), 'through the reception command chain, as the auto-booking account');
  let nt = await q("select * from public.booking_notices where appointment_id=$1 and event='moved'", [late]);
  assert.equal(nt.length, 1); assert.equal(cairo(Date.parse(nt[0].old_starts_at)), tomorrow); assert.equal(nt[0].source_label, 'فيزيتا');
  // 3) Masa sync never moves it back: a re-queue while Masa still has the old day is held; Masa on the new day passes
  const eb = (await q("insert into clinic_reception.external_bookings(source, appointment_id, state, starts_at) values ('masa',$1,'booked',$2) returning id", [late, at(tomorrow, '20:05')]))[0].id;
  await q("update clinic_reception.external_bookings set state='pending', starts_at=$2 where id=$1", [eb, at(tomorrow, '21:00')]);
  assert.equal((await q('select state from clinic_reception.external_bookings where id=$1', [eb]))[0].state, 'booked', 'held');
  assert.equal((await row(r.id)).match_note, 'اتنقل تلقائي ✓ — بس ماسا لسه على الميعاد القديم، حدّث ماسا');
  await q("update clinic_reception.external_bookings set state='pending', starts_at=$2 where id=$1", [eb, at(after, '20:05')]);
  assert.equal((await q('select state from clinic_reception.external_bookings where id=$1', [eb]))[0].state, 'pending', 'Masa on the new day passes');
  // the SAME SMS delivered twice (same key) → stored once, acted once
  const again = await ing('vezeeta', AR(chg), '1'); assert.equal(again.created, false, 'a repeated delivery is not a new row');
  assert.equal((await q("select count(*)::int n from public.booking_notices where appointment_id=$1 and event='moved'", [late]))[0].n, 1, 'one move, one card');
  assert.equal(cairo(Date.parse((await appt(late)).starts_at)), after, 'not moved a second time');
  // the guard holds ONLY a booking an SMS moved / cancelled: a normal Masa edit on another booking still re-queues
  const ebOther = (await q("insert into clinic_reception.external_bookings(source, appointment_id, state, starts_at) values ('masa',$1,'booked',$2) returning id", [bk1, at(today, '18:00')]))[0].id;
  await q("update clinic_reception.external_bookings set state='pending', starts_at=$2 where id=$1", [ebOther, at(today, '19:00')]);
  assert.equal((await q('select state from clinic_reception.external_bookings where id=$1', [ebOther]))[0].state, 'pending', 'other bookings untouched');
  // the same change SMS again → already on the new day → done, no second move
  r = await ing('vezeeta', AR(chg) + ' ', '3'); v = await row(r.id);
  assert.deepEqual([v.status, v.match_note, v.sms_action], ['done', 'الميعاد الجديد متسجّل خلاص ✓', null]);
  // 4) cancel: one sure booking, no check-in / money → cancelled with the reason + card
  r = await ing('clinidu', `قام المريض هدى سمير تجربة بإلغاء موعده في عيادة عيادة الدكتور دينا حسني بتاريخ ${String(d).padStart(2, '0')}-${String(mo).padStart(2, '0')}-${y}`, '4'); v = await row(r.id);
  A = await appt(bkChosen);
  assert.deepEqual([v.kind, v.status, v.sms_action, v.match_note, v.appointment_id, A.status], ['cancel', 'done', 'cancelled', 'اتلغى تلقائي ✓', bkChosen, 'cancelled']);
  const aud = await q("select actor_id, detail::text d from clinic_reception.audit where entity_id=$1 order by created_at desc limit 1", [bkChosen]);
  assert.equal(aud[0].actor_id, id(1)); assert.equal(A.cancel_reason, 'إلغاء من كلينيدو (رسالة)');
  assert.equal((await q("select count(*)::int n from public.booking_notices where appointment_id=$1 and event='cancelled'", [bkChosen]))[0].n, 1);
  r = await ing('clinidu', `قام المريض هدى سمير تجربة بإلغاء موعده في عيادة عيادة الدكتور دينا حسني بتاريخ ${String(d).padStart(2, '0')}-${String(mo).padStart(2, '0')}-${y} `, '5');
  assert.deepEqual([(await row(r.id)).status, (await row(r.id)).match_note], ['done', 'الحجز ملغي خلاص ✓'], 'cancelled already');
  const eb2 = (await q("insert into clinic_reception.external_bookings(source, appointment_id, state, starts_at) values ('masa',$1,'booked',$2) returning id", [bkChosen, at(today, '20:00')]))[0].id;
  await q("update clinic_reception.external_bookings set state='pending', starts_at=$2 where id=$1", [eb2, at(today, '20:30')]);
  assert.equal((await q('select state from clinic_reception.external_bookings where id=$1', [eb2]))[0].state, 'booked', 'Masa never re-books a cancelled one');
  await q("update clinic_reception.external_bookings set state='pending', ext_status='cancelled' where id=$1", [eb2]);
  assert.equal((await q('select state from clinic_reception.external_bookings where id=$1', [eb2]))[0].state, 'pending', 'a Masa cancel passes');
  // 5) a checked-in booking (visit) is never cancelled → «راجعه»
  await as(1); const bkV = (await cmd('book', { patient_id: P2, provider_id: prov, service_id: svc, starts_at: at(tomorrow, '09:00'), source: 'unknown' })).id; await db.exec('reset role');
  await q('insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values ($1,$2,$3,$4)', [ws, bkV, P2, id(1)]);
  r = await ing('vezeeta', AR(`ألغى هدى سمير تجربة موعد غدا ${tm}/${td} - حدائق الأهرام - دكتورة دينا حسني`), '6'); v = await row(r.id);
  assert.deepEqual([v.status, v.appointment_id, v.match_note, (await appt(bkV)).status], ['new', bkV, 'إلغاء من فيزيتا — الحجز ده عليه حضور أو فلوس، راجعه بنفسك', 'booked']);
  // 6) two possible bookings → nothing cancelled, «راجعه»
  r = await ing('vezeeta', AR(`ألغى سارة احمد تجربة موعد غدا ${tm}/${td} - حدائق الأهرام - دكتور عمر خالد`), '7'); v = await row(r.id);
  assert.deepEqual([v.match_state, v.status, v.match_note], ['ambiguous', 'new', 'إلغاء من فيزيتا — فيه أكتر من حجز ممكن، راجعه']);
  assert.equal((await q("select count(*)::int n from clinic_reception.appointments where provider_id=$1 and status='booked' and patient_id=$2", [prov2, pats[0]]))[0].n >= 2, true, 'nothing cancelled');
  // 7) none → «بيدوّر» → 30 min → «مش لاقي»
  r = await ing('vezeeta', 'تغير حجز نادية مجهولة من غدا 1/1 إلى غدا 1/2 - حدائق الأهرام - دكتور عمر خالد فى عيادات', '2'); v = await row(r.id);
  assert.deepEqual([v.kind, v.status, v.appointment_id], ['change', 'new', null]); assert.match(v.match_note, /^تغيير ميعاد من فيزيتا/);
  await q("update public.vezeeta_sms set created_at = now() - interval '31 minutes' where id=$1", [r.id]);
  await as(3); await q('select public.booking_sms_sweep($1)', [ws]);
  const feed = (await q('select public.app_toasts_feed() f'))[0].f; await db.exec('reset role');
  v = await row(r.id); assert.deepEqual([v.match_state, v.match_note], ['unmatched', 'تغيير ميعاد من فيزيتا — مش لاقي الحجز في ماسا، راجعه']);
  // reception's corner cards carry the event + the old time
  assert.ok(feed.bookings.some(b => b.event === 'moved' && b.appointment_id === late && b.old_starts_at), 'moved card');
  assert.ok(feed.bookings.some(b => b.event === 'cancelled' && b.appointment_id === bkChosen), 'cancelled card');
  // unknown text → unread, never fails
  r = await ing('vezeeta', 'فيزيتا: تم إلغاء الحجز رقم 123', 'e'); v = await row(r.id);
  assert.deepEqual([v.kind, v.match_state, v.status], ['other', 'unread', 'new']);
  // the list returns the match fields
  await as(3); const list = (await q('select public.vezeeta_sms_list($1) r', [ws]))[0].r; await db.exec('reset role');
  assert.ok(list.every(x => 'match_state' in x && 'appointment_id' in x));
  // the live test carries the migration body; rollback
  const LIVE = fs.readFileSync('tests/booking-sms-match-live-rollback.sql', 'utf8'), Mg = fs.readFileSync(MIG, 'utf8');
  assert.ok(LIVE.includes(Mg.slice(Mg.indexOf('begin;\n') + 7, Mg.lastIndexOf('commit;')).trim())); assert.match(LIVE.trim(), /rollback;$/);
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal((await q("select count(*)::int n from information_schema.columns where table_name='vezeeta_sms' and column_name='match_state'"))[0].n, 0);
  assert.equal((await q("select count(*)::int n from pg_proc where proname like 'bsms_%' or proname='booking_sms_sweep'"))[0].n, 0);
  assert.equal((await q("select count(*)::int n from information_schema.columns where table_name='booking_notices' and column_name='event'"))[0].n, 0);
  assert.equal((await q("select count(*)::int n from public.booking_notices where appointment_id=$1", [late]))[0].n <= 1, true);
  await db.exec('set role service_role'); assert.equal((await q("select public.vezeeta_sms_ingest($1,'S','x',now(),'akshef') r", ['f'.repeat(64)]))[0].r.source, 'akshef', 'ingest works after the rollback'); await db.exec('reset role');
  console.log('PASS booking sms match: the 3 real formats parsed (Arabic digits, d/m vs m/d, weekday, ranges, +20); phone+day+doctor match → «موجود في ماسا ✓» + platform source (chosen source kept); pending → unmatched → late Masa booking matches; ambiguous; unread; «تغيير ميعاد» / «إلغاء» done by themselves on one sure booking (same hour, system account, cards), held for no schedule / check-in / two / none, Masa sync held; rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
