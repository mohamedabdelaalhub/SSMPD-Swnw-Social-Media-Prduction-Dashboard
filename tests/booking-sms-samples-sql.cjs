// ci:fast
// «رسايل الحجز» — the real samples from the center's phone (main chat 7, 2026-12-06; mig 20261206520000). Names / phones made up.
// Checks: فيزيتا «غدا ١٢/٦» (and «اليوم ١٢/٥», Latin name) → month/day; اكشف «اليوم 6/12 … دكتورة …، …»; كلينيدو doctor of several words;
// اكشف's monthly bill → «مش حجز» (ignored), out of reception's list, no card, no match; the older samples still read; rollback.
const boot = require('./helpers/reception.cjs'), assert = require('node:assert/strict'), fs = require('fs');
const MIG = 'supabase/migrations/20261206520000_booking_sms_samples.sql', RB = 'supabase/rollbacks/20261206520000_booking_sms_samples.rollback.sql';
(async () => {
  const { db, rpc, id, as } = await boot(['reception_services_packages', 'reception_contracts_controls']);
  await db.exec('reset role');
  await db.exec(`alter table admins add column if not exists name text; create role service_role nologin; grant usage on schema public to service_role;
    create table if not exists clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(), source text, appointment_id uuid, phone text, created_at timestamptz default now(),
      state text, ext_status text, starts_at timestamptz, review_kind text, reason text);
    create schema if not exists clinic_people; create table clinic_people.people(id uuid primary key default gen_random_uuid(), admin_id uuid, doctor_key text);
    create table public.request_decision_notices(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, source text, source_id uuid, decision text, kind_label text, subject text,
      decided_by uuid, decided_by_name text, note text, visit_id uuid, appointment_id uuid, appointment_day date, created_at timestamptz not null default now(), read_at timestamptz);`);
  await as(1); const ws = await rpc('clinic_reception_bootstrap'); await db.exec('reset role');
  await db.query("update clinic_reception.workspaces set mode='live' where id=$1", [ws]); await db.exec("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
  for (const f of ['20261206100000_vezeeta_sms_inbox', '20261206450000_booking_sms_sources', '20261206110000_app_toasts', '20261206500000_booking_sms_match'])
    await db.exec(fs.readFileSync('supabase/migrations/' + f + '.sql', 'utf8'));
  // an invoice stored before this file
  await db.exec('set role service_role');
  const early = (await db.query("select public.vezeeta_sms_ingest($1,'ekshef','تم اصدار فاتورة شهر اكتوبر بقيمة 990 ج.م الدفع والتفاصيل من هنا: https://ekshef.com/payment.php?x=0',now(),'akshef') r", ['1'.repeat(64)])).rows[0].r;
  await db.exec('reset role');
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  const q = async (sql, a) => (await db.query(sql, a)).rows;
  const parse = async (src, body, ref) => (await q('select clinic_reception.bsms_parse($1,$2,$3) p', [src, body, ref]))[0].p;
  const pick = p => [p.kind, p.patient_name, p.phone, p.day, p.time_from, p.time_to, p.doctor, p.branch];
  assert.deepEqual(pick(await parse('akshef', 'إكشف: لديك حجز جديد: سارة تجربة - 01112345678 - الميعاد: اليوم 6/12 من: 8:00 مساءً - الى:11:45 مساءً دكتورة دينا حسني، حدائق الاهرام', '2026-12-06T10:00:00Z')),
    ['booking', 'سارة تجربة', '01112345678', '2026-12-06', '20:00', '23:45', 'دينا حسني', 'حدائق الاهرام'], 'اكشف «اليوم» + «دكتورة» + «،»');
  assert.deepEqual(pick(await parse('vezeeta', 'حجز جديد: Sara Test - ٠١٠١٢٣٤٥٦٧٨ - غدا ١٢/٦ - ٨:٠٠ م - حدائق الأهرام - دكتورة دينا حسني', '2026-12-05T10:00:00Z')),
    ['booking', 'Sara Test', '01012345678', '2026-12-06', '20:00', null, 'دينا حسني', 'حدائق الأهرام'], 'فيزيتا «غدا ١٢/٦» = 6 Dec, Latin name');
  assert.deepEqual(pick(await parse('vezeeta', 'حجز جديد: منى تجربة - ٠١٠١٢٣٤٥٦٧٨ - اليوم ١٢/٥ - ٨:٠٠ م - حدائق الأهرام - دكتورة الهام قدري', '2026-12-05T10:00:00Z')),
    ['booking', 'منى تجربة', '01012345678', '2026-12-05', '20:00', null, 'الهام قدري', 'حدائق الأهرام']);
  assert.equal((await parse('vezeeta', 'حجز جديد: منى تجربة - ٠١٠١٢٣٤٥٦٧٨ - غداً ١/٢ - ٨:٠٠ م - حدائق الأهرام - دكتورة الهام قدري', '2026-12-31T10:00:00Z')).day, '2027-01-02', 'month/day across the year');
  assert.deepEqual(pick(await parse('clinidu', 'حجزجديد على عيادة عيادة الدكتور آيه مفتاح شعبان, 2026-12-04 من الساعه 06:00 م - 10:00 م, هدى تجربة, +201112345678', '2026-12-04T08:00:00Z')),
    ['booking', 'هدى تجربة', '01112345678', '2026-12-04', '18:00', '22:00', 'آيه مفتاح شعبان', null], 'كلينيدو doctor of several words');
  // the older samples still read the same
  assert.equal((await parse('vezeeta', 'حجز جديد: منى تجربة - ٠١٥١٢٣٤٥٦٧٨ - اليوم ١٢/٣ - ٨:٠٥ م - حدائق الأهرام - دكتورة دينا حسنى', '2026-12-03T08:00:00Z')).day, '2026-12-03');
  assert.equal((await parse('vezeeta', 'تغير حجز رحاب تجربة من غدا ١١/٢٧ إلى غدا ١١/٢٨ - حدائق الأهرام - دكتور أحمد سمير فى عيادات', '2026-11-26T18:00:00Z')).kind, 'change');
  assert.equal((await parse('vezeeta', 'ألغى رحاب تجربة موعد غدا ١١/٢٣ - حدائق الأهرام - دكتور أحمد سمير', '2026-11-22T18:00:00Z')).kind, 'cancel');
  // اكشف's bill → «مش حجز», out of the list, no card
  const bill = 'تم اصدار فاتورة شهر نوفمبر بقيمة 1320 ج.م الدفع والتفاصيل من هنا: https://ekshef.com/payment.php?x=1';
  assert.equal((await parse('akshef', bill, '2026-12-04T08:00:00Z')).kind, 'invoice');
  await db.exec('set role service_role'); const r = (await q("select public.vezeeta_sms_ingest($1,'ekshef',$2,now(),'akshef') r", ['2'.repeat(64), bill]))[0].r; await db.exec('reset role');
  const row = async i => (await q('select * from public.vezeeta_sms where id=$1', [i]))[0];
  for (const x of [await row(r.id), await row(early.id)]) assert.deepEqual([x.kind, x.status, x.match_note, x.parsed.kind], ['other', 'ignored', 'فاتورة من اكشف — مش حجز', 'invoice']);
  assert.equal((await q('select count(*)::int n from public.booking_notices'))[0].n, 0, 'no card');
  await as(1); await rpc('clinic_reception_command', { p_workspace: ws, p_action: 'member', p_payload: { admin_id: id(3), capabilities: ['view', 'book'] }, p_token: require('crypto').randomUUID() });
  await as(3); await q('select public.booking_sms_sweep($1)', [ws]); const list = (await q('select public.vezeeta_sms_list($1) r', [ws]))[0].r; await db.exec('reset role');
  assert.equal(list.length, 0, 'bills never reach reception\'s list');
  assert.equal((await row(r.id)).status, 'ignored', 'the sweep leaves it');
  // the live test carries the migration body; rollback
  const LIVE = fs.readFileSync('tests/booking-sms-samples-live-rollback.sql', 'utf8'), Mg = fs.readFileSync(MIG, 'utf8');
  assert.ok(LIVE.includes(Mg.slice(Mg.indexOf('begin;\n') + 7, Mg.lastIndexOf('commit;')).trim())); assert.match(LIVE.trim(), /rollback;$/);
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal(await parse('vezeeta', 'حجز جديد: Sara Test - ٠١٠١٢٣٤٥٦٧٨ - غدا ١٢/٦ - ٨:٠٠ م - حدائق الأهرام - دكتورة دينا حسني', '2026-12-05T10:00:00Z'), null, 'rollback = the 20261206500000 parser');
  console.log('PASS booking sms samples: فيزيتا «غدا ١٢/٦» + Latin name, اكشف «اليوم … دكتورة …،», كلينيدو long doctor name; اكشف bill → «مش حجز», out of the list, no card; older samples kept; rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
