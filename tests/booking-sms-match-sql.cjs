// ci:fast
// «مطابقة رسايل الحجز مع ماسا» (owner 2026-12-06; mig 20261206500000). PGlite + the real reception functions, LIVE workspace.
// The 3 real sample FORMATS from the owner (names and phones replaced by made-up ones — none real in the repo):
//   اكشف «إكشف: لديك حجز جديد: … - 015… - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد احمد, حدائق الاهرام»
//   فيزيتا «حجز جديد: … - ٠١٥… - اليوم ١٢/٣ - ٨:٠٥ م - حدائق الأهرام - دكتورة دينا حسنى»  (Arabic digits, month/day)
//   كلينيدو «حجزجديد على عيادة عيادة الدكتور دينا حسني, 2026-12-03  من الساعه 08:00 م - 11:59 م, …, +2011…»
// Checks: the parser on the exact samples; matching on phone + day + doctor (حسني/حسنى, «د.»); one match → «موجود في ماسا ✓», done,
// the booking's 'unknown' source becomes the platform, a chosen source stays; none → pending → 30 min → unmatched; a late Masa
// booking matches by itself; two bookings → ambiguous; an unknown text → unread (never fails); the sweep is reception-only;
// «تغيير ميعاد» from فيزيتا (no phone/hour: name + doctor + old day, never moves the booking); rollback.
const boot = require('./helpers/reception.cjs'), assert = require('node:assert/strict'), fs = require('fs'), { randomUUID } = require('crypto');
const M1 = 'supabase/migrations/20261206100000_vezeeta_sms_inbox.sql', M2 = 'supabase/migrations/20261206450000_booking_sms_sources.sql',
  MIG = 'supabase/migrations/20261206500000_booking_sms_match.sql', RB = 'supabase/rollbacks/20261206500000_booking_sms_match.rollback.sql';
const AR = s => s.replace(/[0-9]/g, d => '٠١٢٣٤٥٦٧٨٩'[d]);
(async () => {
  const { db, rpc, id, as } = await boot(['reception_services_packages', 'reception_contracts_controls']);
  await db.exec('reset role');
  await db.exec(`alter table admins add column if not exists name text; create role service_role nologin; grant usage on schema public to service_role;
    create table if not exists clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(), source text, appointment_id uuid, phone text, created_at timestamptz default now());`);
  await as(1); const ws = await rpc('clinic_reception_bootstrap');
  const cmd = (a, p) => rpc('clinic_reception_command', { p_workspace: ws, p_action: a, p_payload: p, p_token: randomUUID() });
  const cairo = ms => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(ms));
  const today = cairo(Date.now()), tomorrow = cairo(Date.now() + 86400000), at = (day, hm) => new Date(day + 'T' + hm + ':00+02:00').toISOString();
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
  for (const f of [M1, M2]) await db.exec(fs.readFileSync(f, 'utf8'));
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
  const ing = async (src, body, key) => { await db.exec('set role service_role'); const r = (await q('select public.vezeeta_sms_ingest($1,$2,$3,now(),$4) r', [key.repeat(64), 'Sender', body, src]))[0].r; await db.exec('reset role'); return r; };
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
  // «تغيير ميعاد» من فيزيتا (main chat 7): the exact sample format (name made up), m/d after «غدا», year from the received time
  p = await parse('vezeeta', AR('تغير حجز رحاب تجربة من غدا 11/27 إلى غدا 11/28 - حدائق الأهرام - دكتور أحمد سمير فى عيادات عيادات سونو التخصصية'), '2026-11-26T18:00:00Z');
  assert.deepEqual([p.kind, p.patient_name, p.old_day, p.new_day, p.day, p.doctor, p.branch, p.phone], ['change', 'رحاب تجربة', '2026-11-27', '2026-11-28', '2026-11-27', 'أحمد سمير', 'حدائق الأهرام', null]);
  p = await parse('akshef', 'تغير حجز رحاب تجربة من اليوم 12/31 إلى غدا 1/2 - حدائق الأهرام - دكتورة دينا حسنى فى عيادات سونو', '2026-12-31T08:00:00Z');
  assert.deepEqual([p.old_day, p.new_day, p.doctor], ['2026-12-31', '2027-01-02', 'دينا حسنى'], 'the year crosses (Dec → Jan), any src');
  await q("update clinic_reception.patients set name='سارة أحمد تجربة' where id=$1", [pats[0]]);
  const after = cairo(Date.now() + 2 * 86400000), [, am, ad] = after.split('-').map(Number);
  const chg = `تغير حجز سارة احمد تجربة من غدا ${tm}/${td} إلى غدا ${am}/${ad} - حدائق الأهرام - دكتورة دينا حسنى فى عيادات عيادات سونو التخصصية`;
  r = await ing('vezeeta', AR(chg), '1'); v = await row(r.id);
  assert.deepEqual([v.kind, v.match_state, v.status, v.appointment_id, v.match_note], ['change', 'matched', 'new', late, 'تغيير ميعاد من فيزيتا — حدّث ماسا/الحجز'],
    'name + doctor + OLD day → the booking, and it stays new for reception');
  assert.equal(cairo(Date.parse((await q('select starts_at from clinic_reception.appointments where id=$1', [late]))[0].starts_at)), tomorrow, 'the SMS never moves the booking');
  await q("update clinic_reception.appointments set starts_at = starts_at + interval '1 day', ends_at = ends_at + interval '1 day' where id=$1", [late]);   // Masa moved it
  await as(3); await q('select public.booking_sms_sweep($1)', [ws]); await db.exec('reset role');
  v = await row(r.id); assert.deepEqual([v.match_state, v.status, v.appointment_id, v.match_note], ['matched', 'done', late, 'الميعاد الجديد متسجّل في ماسا ✓'], 'already on the new day → done');
  r = await ing('vezeeta', 'تغير حجز نادية مجهولة من غدا 1/1 إلى غدا 1/2 - حدائق الأهرام - دكتور عمر خالد فى عيادات', '2'); v = await row(r.id);
  assert.deepEqual([v.kind, v.status, v.appointment_id], ['change', 'new', null]); assert.match(v.match_note, /^تغيير ميعاد/);
  await q("update public.vezeeta_sms set created_at = now() - interval '31 minutes' where id=$1", [r.id]);
  await as(3); await q('select public.booking_sms_sweep($1)', [ws]); await db.exec('reset role');
  v = await row(r.id); assert.deepEqual([v.match_state, v.match_note], ['unmatched', 'تغيير ميعاد — مش لاقي الحجز القديم في ماسا، راجعه']);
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
  await db.exec('set role service_role'); assert.equal((await q("select public.vezeeta_sms_ingest($1,'S','x',now(),'akshef') r", ['f'.repeat(64)]))[0].r.source, 'akshef', 'ingest works after the rollback'); await db.exec('reset role');
  console.log('PASS booking sms match: the 3 real formats parsed (Arabic digits, d/m vs m/d, weekday, ranges, +20); phone+day+doctor match → «موجود في ماسا ✓» + platform source (chosen source kept); pending → unmatched → late Masa booking matches; ambiguous; unread; «تغيير ميعاد» (name + doctor + old day → stays new; already moved → done; none → unmatched; year wrap); rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
