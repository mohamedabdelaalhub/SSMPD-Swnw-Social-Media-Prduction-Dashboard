// ci:fast
// 20261205290000 patient file «زيارات الاستقبال» + source (owner 2026-12-04, old leads). PGlite:
//  * lead_sourced: CS «احجز للمريض» link = lead; auto-link (removed trigger) = lead ONLY with a real CS contact attempt before the
//    booking was created (system lines, non-CS employees, attempts after the booking don't count); no link = «من غير تواصل».
//  * patient_reception_visits: live workspace only, cancelled hidden, newest first, agent name only for lead bookings,
//    42501 without archive / archive review / leads / assigned-doctor access; nothing written; rollback + re-apply; live test body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205290000_patient_reception_visits.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205290000_patient_reception_visits.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/patient-reception-visits-live-rollback.sql'), 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, email text);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.leads(id uuid primary key, booked_by uuid, assigned_to uuid);
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid, employee_id uuid, attempt_date timestamptz default now(), result text, notes text);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.patients(id uuid primary key, workspace_id uuid, patient_id uuid);
    create table clinic_reception.providers(id uuid primary key, name text);
    create table clinic_reception.services(id uuid primary key, name text);
    create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, patient_id uuid, provider_id uuid, service_id uuid, starts_at timestamptz, status text, source text default 'unknown', created_by uuid, created_at timestamptz);
    create table clinic_reception.visits(appointment_id uuid, visit_no bigint);
    create table clinic_reception.attributions(appointment_id uuid primary key, lead_id uuid, snapshot jsonb default '{}');
    create function public.has_archive_access() returns boolean language sql stable as $$ select current_setting('t.acc', true) = 'archive' $$;
    create function public.has_archive_review_access() returns boolean language sql stable as $$ select current_setting('t.acc', true) = 'review' $$;
    create function public.can_access_leads() returns boolean language sql stable as $$ select current_setting('t.acc', true) = 'leads' $$;
    create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql stable as $$ select current_setting('t.acc', true) = 'doctor:' || p $$;
    create function clinic_reception.lead_booking_agent(p_appointment uuid) returns uuid language sql stable as $$
      select l.booked_by from clinic_reception.attributions t join public.leads l on l.id = t.lead_id where t.appointment_id = p_appointment $$;
    insert into public.admins(id, role, name, email) values ('${U(1)}', 'customer_service', 'سارة', 'cs@x'), ('${U(2)}', 'reception', 'مازن', 'rx@x'), ('${U(3)}', 'nursing', 'إيمان', 'n@x'), ('${U(4)}', 'customer_service', null, 'hidden@x');
    insert into public.admin_extra_roles values ('${U(3)}', 'customer_service');
    insert into clinic_reception.workspaces values ('${U(10)}', 'live'), ('${U(11)}', 'trial');
    insert into clinic_reception.patients values ('${U(20)}', '${U(10)}', '${U(900)}'), ('${U(21)}', '${U(11)}', '${U(900)}'), ('${U(22)}', '${U(10)}', '${U(901)}');
    insert into clinic_reception.providers values ('${U(30)}', 'د. تجربة');
    insert into clinic_reception.services values ('${U(40)}', 'كشف باطنة');
    insert into public.leads values ('${U(50)}', '${U(1)}', '${U(1)}'), ('${U(51)}', '${U(1)}', '${U(1)}'), ('${U(52)}', '${U(2)}', '${U(2)}'), ('${U(53)}', '${U(1)}', '${U(1)}'), ('${U(54)}', '${U(3)}', '${U(3)}'), ('${U(55)}', '${U(4)}', '${U(4)}');`);
  const ap = async (n, opts) => db.exec(`insert into clinic_reception.appointments values ('${U(n)}', '${opts.ws || U(10)}', '${opts.p || U(20)}', '${U(30)}', '${U(40)}', '2026-11-${String(n % 28 + 1).padStart(2, '0')} 10:00+02', '${opts.st || 'completed'}', '${opts.src || 'walk_in'}', '${U(2)}', '2026-11-01 09:00+02')`);
  // 101 walk-in, no link
  await ap(101, {});
  // 102 CS booked from the lead (manual link)
  await ap(102, { src: 'facebook' }); await db.exec(`insert into clinic_reception.attributions values ('${U(102)}', '${U(50)}', '{}'); insert into clinic_reception.visits values ('${U(102)}', 77)`);
  // 103 auto-linked, CS called before the booking
  await ap(103, {}); await db.exec(`insert into clinic_reception.attributions values ('${U(103)}', '${U(51)}', '{"auto":"true"}'); insert into public.lead_attempts(lead_id, employee_id, attempt_date, result, notes) values ('${U(51)}', '${U(1)}', '2026-10-30 12:00+02', 'answered', 'اتصلت ووافقت')`);
  // 104 auto-linked, only system lines / a reception employee before, a CS call AFTER the booking
  await ap(104, {}); await db.exec(`insert into clinic_reception.attributions values ('${U(104)}', '${U(52)}', '{"auto":"true"}');
    insert into public.lead_attempts(lead_id, employee_id, attempt_date, result, notes) values
      ('${U(52)}', '${U(1)}', '2026-10-30 12:00+02', 'other', 'حجز تلقائي من الاستقبال: د. تجربة — 2026-11-05 10:00'),
      ('${U(52)}', '${U(1)}', '2026-10-30 12:00+02', 'answered', 'حجز: د. تجربة — 2026-11-05 10:00'),
      ('${U(52)}', '${U(1)}', '2026-10-30 12:00+02', 'no_answer', 'الاستقبال اتصل لتأكيد الحجز ولم يرد (المحاولة 1)'),
      ('${U(52)}', '${U(1)}', '2026-10-30 12:00+02', 'other', 'تمت الخدمة في الاستقبال — الحجز: …'),
      ('${U(52)}', null, '2026-10-30 12:00+02', 'other', '[ملخص آلي لمحادثة ماسنجر] …'),
      ('${U(52)}', '${U(2)}', '2026-10-30 12:00+02', 'answered', 'موظف استقبال كلمه'),
      ('${U(52)}', '${U(1)}', '2026-11-02 12:00+02', 'answered', 'اتصلت بعد الحجز')`);
  // 105 auto-linked, contact by a nurse who has the customer_service EXTRA role → counts
  await ap(105, {}); await db.exec(`insert into clinic_reception.attributions values ('${U(105)}', '${U(54)}', '{"auto":"true"}'); insert into public.lead_attempts(lead_id, employee_id, attempt_date, result, notes) values ('${U(54)}', '${U(3)}', '2026-10-31 12:00+02', 'answered', 'تواصل')`);
  // 106 cancelled (hidden), 107 trial workspace (hidden), 108 other patient (not listed), 109 lead with CS agent without a name
  await ap(106, { st: 'cancelled' }); await ap(107, { ws: U(11), p: U(21) }); await ap(108, { p: U(22) });
  await ap(109, { st: 'booked' }); await db.exec(`insert into clinic_reception.attributions values ('${U(109)}', '${U(55)}', '{}')`);
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const ls = async n => (await db.query(`select clinic_reception.lead_sourced('${U(n)}') r`)).rows[0].r;
  assert.equal(await ls(101), false, 'no link');
  assert.equal(await ls(102), true, 'CS booked from the lead');
  assert.equal(await ls(103), true, 'auto + CS call before');
  assert.equal(await ls(104), false, 'auto + only system lines / reception / CS after');
  assert.equal(await ls(105), true, 'auto + CS extra role before');
  const list = async acc => { await db.exec(`select set_config('t.acc', '${acc}', false)`); return (await db.query(`select public.patient_reception_visits('${U(900)}') r`)).rows[0].r; };
  const rows = await list('archive');
  assert.deepEqual(rows.map(r => r.appointment_id), [U(109), U(105), U(104), U(103), U(102), U(101)].sort((a, b) => { const k = id => rows.find(r => r.appointment_id === id).starts_at; return k(b) < k(a) ? -1 : 1; }), 'newest first');
  assert.ok(!rows.some(r => [U(106), U(107), U(108)].includes(r.appointment_id)), 'cancelled / trial / other patient hidden');
  const by = id => rows.find(r => r.appointment_id === U(id));
  assert.deepEqual([by(102).lead_sourced, by(102).agent, by(102).visit_no, by(102).booking_source, by(102).doctor, by(102).service], [true, 'سارة', 77, 'facebook', 'د. تجربة', 'كشف باطنة']);
  assert.deepEqual([by(101).lead_sourced, by(101).agent], [false, null]);
  assert.deepEqual([by(104).lead_sourced, by(104).agent], [false, null]);
  assert.equal(by(109).agent, 'خدمة العملاء', 'no email leaks when the agent has no name');
  for (const acc of ['review', 'leads', 'doctor:' + U(900)]) assert.equal((await list(acc)).length, 6, acc);
  await assert.rejects(() => list('none'), e => e.code === '42501', 'no access');
  await assert.rejects(() => list('doctor:' + U(901)), e => e.code === '42501', 'other patient\'s doctor');
  await db.exec("select set_config('t.acc', 'archive', false)");
  assert.deepEqual((await db.query('select public.patient_reception_visits(null) r')).rows[0].r, []);
  // client roles cannot call the internal helpers
  for (const f of ["clinic_reception.lead_sourced('" + U(101) + "')", "clinic_reception.lead_cs_contact_before('" + U(51) + "', now())"]) {
    await db.exec('set role authenticated'); await assert.rejects(() => db.query('select ' + f), /permission denied/, f); await db.exec('reset role');
  }
  await db.exec('set role anon'); await assert.rejects(() => db.query(`select public.patient_reception_visits('${U(900)}')`), /permission denied/); await db.exec('reset role');
  assert.equal((await db.query('select count(*)::int n from public.lead_attempts')).rows[0].n, 9, 'nothing written');
  await db.exec(RB);
  assert.equal((await db.query("select to_regprocedure('public.patient_reception_visits(uuid)') r")).rows[0].r, null);
  await db.exec(M);
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(body.trim()), 'live test carries the whole migration body');
  assert.match(LIVE.trim(), /rollback;$/);
  console.log('PASS patient_reception_visits: lead only when booked from the lead, or auto-linked after a real CS contact (system lines / reception / after-booking calls don\'t count); live workspace, cancelled hidden, newest first, agent name only for lead bookings (no email), archive / review / leads / own doctor only (42501 otherwise), helpers not callable, nothing written, rollback + re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
