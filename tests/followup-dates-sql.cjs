// ci:fast
// 20261224360000 on PGlite with the real booking commands: the doctor's follow-up dates (who, several, remove, reason, saved with the note / the end of the visit or not at all, never over a
// booked or closed one), «مستنية حجز», the today board, booking from a date, the 3-day automatic link, cancelling, «المريض مش عايز», rights, the old reminders unchanged, the rollback.
const assert = require('node:assert/strict'), boot = require('./helpers/reception.cjs'), { randomUUID } = require('crypto'), { install, MIG, RB, read, cairo, plus } = require('./helpers/followup-dates-db.cjs');
(async () => {
  const h = await boot(['reception_services_packages', 'reception_contracts_controls', 'reception_booking_qty_continuation_no_answer', 'reception_booking_confirm_duration', 'reception_weekly_schedule_walk_in']), { db, as, rpc, id } = h;
  const w = await rpc('clinic_reception_bootstrap'), T = cairo(), D = n => plus(T, n), cmd = (a, p) => rpc('clinic_reception_command', { p_workspace: w, p_action: a, p_payload: p, p_token: randomUUID() });
  const snap = await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: T, p_to: T }), provider = snap.providers[0].id, provider2 = (snap.providers[1] || {}).id, [A, B] = snap.patients.map(p => p.id), svc = snap.services.find(s => s.department === snap.providers[0].department).id;
  await cmd('member', { admin_id: id(3), capabilities: ['view', 'book', 'execute', 'collect'] });
  for (const n of [0, 1, 6, 7, 8, 14, 15, 16, 31]) await cmd('availability', { provider_id: provider, starts_at: D(n) + 'T00:05:00Z', ends_at: D(n) + 'T21:50:00Z' });
  await install(h, { workspace: w, provider, bare: true });
  const q = async (s, a) => { await db.exec('reset role'); return (await db.query(s, a)).rows; };
  const no = async (n, f, re) => { await as(n); await assert.rejects(f, re); };
  let slot = 0; const at = n => `${D(n)}T${String(8 + Math.floor(slot / 2)).padStart(2, '0')}:${slot++ % 2 ? '30' : '00'}:00Z`;
  await as(1); const today = async p => { await as(1); return (await cmd('book', { patient_id: p, provider_id: provider, service_id: svc, starts_at: at(0), same_day_ok: true })).id; };
  const ap = await today(A), apB = await today(B);
  await as(3); const fu = async (n, a, p = {}) => { await as(n); return rpc('clinic_reception_follow_ups', { p_workspace: w, p_action: a, p_payload: p }); };
  // a reminder made by reception before the change
  const old = (await fu(3, 'create', { patient_id: B, provider_id: provider, weeks: 1, note: 'تذكير قديم' })).id;
  await q('select 1'); await db.exec(read(MIG)); await assert.rejects(db.exec(read(MIG)), /تم تطبيق/); await db.exec('rollback');
  assert.equal((await q('select doctor_request d from clinic_reception.follow_ups where id=$1', [old]))[0].d, false);

  const dd = async (n, a, p) => { await as(n); return (await db.query('select public.doctor_day($1,$2) v', [a, JSON.stringify(p)])).rows[0].v; };
  const set = (items, reason = '', x = {}, act = 'note_save', n = 4) => dd(n, act, { appointment_id: ap, follow_ups: { items: items.map(i => typeof i === 'number' ? { date: D(i) } : i), reason }, ...x });
  const rows = async () => q(`select id, due_date::text d, status, close_reason, note, booked_appointment_id b from clinic_reception.follow_ups where doctor_request and source_appointment_id=$1 order by due_date, created_at`, [ap]), openDays = async () => (await rows()).filter(r => r.status === 'open').map(r => r.d);

  // ---- the doctor: dates alone, several, sent twice, one off, the reason
  let r = await set([7, 15, 7], ' تحليل قبل الحضور '); assert.deepEqual(r.follow_ups.visit.map(x => [x.date, x.status, x.reason]), [[D(7), 'open', 'تحليل قبل الحضور'], [D(15), 'open', 'تحليل قبل الحضور']]); assert.equal((await q('select count(*)::int n from clinic_reception.doctor_visit_notes'))[0].n, 0, 'dates alone need no note');
  await set([7, 15], 'تحليل قبل الحضور'); assert.equal((await rows()).length, 2, 'sent twice: once');
  let [f7, f15] = await rows(); await set([{ id: f7.id, date: f7.d }, 31], 'سبب آخر', { note: 'نص سري للطبيب', diagnosis: 'تشخيص سري' }); assert.deepEqual(await openDays(), [D(7), D(31)]); assert.equal((await rows())[0].note, 'سبب آخر'); assert.equal((await q('select note from clinic_reception.doctor_visit_notes'))[0].note, 'نص سري للطبيب');
  assert.equal((await rows()).find(x => x.id === f15.id).status, 'closed', 'taken off, kept in the log');
  await set([{ id: f7.id, date: f7.d }, 15, 31], 'سبب آخر', {}, 'done'); assert.equal((await q('select count(*)::int n from public.t_journey'))[0].n, 1); assert.deepEqual(await openDays(), [D(7), D(15), D(31)]); f15 = (await rows()).find(x => x.d === D(15) && x.status === 'open'); const f31 = (await rows()).find(x => x.d === D(31));
  // refused: nothing at all is saved
  for (const [items, re] of [[[0], /بعد اليوم/], [[-3], /بعد اليوم/], [[800], /بعيد/], [Array.from({ length: 13 }, (_, i) => i + 1), /12/], [[{ date: 'x' }], /غير صالحة/]]) await no(4, () => set(items, '', { note: 'لا يُحفظ' }), re);
  await q(`insert into public.t_stop values ('فيه مستلزم ناقص')`); await no(4, () => set([7], '', { note: 'لا يُحفظ' }, 'done'), /مستلزم/); await q('delete from public.t_stop'); assert.deepEqual(await openDays(), [D(7), D(15), D(31)]); assert.equal((await q('select note from clinic_reception.doctor_visit_notes'))[0].note, 'نص سري للطبيب');
  // only the doctor of that visit
  for (const n of [3, 5, 6, 7]) await no(n, () => set([9], '', {}, 'note_save', n), /ليست من/);
  await as(3); for (const s of ['select 1 from clinic_reception.follow_ups', 'select clinic_reception.doctor_follow_ups(null)', "select clinic_reception.doctor_follow_ups_save(null,'{}',null)", 'select clinic_reception.follow_up_link(null,null,null)', "select clinic_reception.doctor_day_before_followups('list','{}')"]) await assert.rejects(db.query(s), /permission denied/);

  // ---- reception and customer service: the list and the board, never the note
  for (const n of [3, 5]) { const l = await fu(n, 'list', { scope: 'waiting' }); assert.equal(l.counts.waiting, 4); assert.deepEqual(l.rows.map(x => x.due_date), [D(7), D(7), D(15), D(31)], 'by day, also beyond two weeks'); const mine = l.rows.find(x => x.id === f7.id); assert.deepEqual([mine.doctor_request, mine.days, mine.note], [true, 7, 'سبب آخر']); assert.doesNotMatch(JSON.stringify(l), /سري/); }
  let m = await fu(3, 'board', {}); assert.deepEqual(Object.keys(m), [ap], 'only the doctor\'s dates'); assert.deepEqual(m[ap].map(x => x.due_date), [D(7), D(15), D(31)]); assert.doesNotMatch(JSON.stringify(m), /سري/); assert.deepEqual(await fu(3, 'board', { day: D(9) }), {});

  // ---- booking
  const book = async (n, x = {}, who = 3) => { await as(who); return (await cmd('book', { patient_id: A, provider_id: provider, service_id: svc, starts_at: at(n), same_day_ok: true, ...x })).id; }, st = async i => (await rows()).find(x => x.id === i);
  const b1 = await book(1); assert.deepEqual(await openDays(), [D(7), D(15), D(31)], 'a visit tomorrow answers none of them');
  const b14 = await book(14, { doctor_follow_up_id: f31.id }); assert.deepEqual([(await st(f31.id)).b, (await st(f15.id)).status], [b14, 'open'], 'booked from that date: that date, though another one is nearer');
  const b8 = await book(8); assert.deepEqual([(await st(f7.id)).status, (await st(f7.id)).b], ['booked', b8], 'within 3 days: by itself');
  const other = await book(16, { doctor_follow_up_id: old }); assert.equal((await q('select status from clinic_reception.follow_ups where id=$1', [old]))[0].status, 'open', 'another patient\'s follow-up is not linked'); assert.equal((await st(f15.id)).b, other);
  // the doctor sees the booking and cannot change it
  let s = await dd(4, 'patient', { appointment_id: ap }); assert.deepEqual(s.follow_ups.visit.map(x => x.status), ['booked', 'booked', 'booked']); assert.equal(s.follow_ups.visit[0].booked_day, D(8)); assert.match(s.follow_ups.visit[0].booked_time, /^\d\d:\d\d$/);
  await set([], ''); assert.deepEqual((await rows()).filter(x => x.status === 'booked').length, 3, 'booked dates stay');
  // cancelled → waiting again; undone → booked again; a cancelled reminder of reception stays as before
  await as(3); await cmd('cancel', { id: b8, reason: 'المريض اعتذر' }); assert.deepEqual([(await st(f7.id)).status, (await st(f7.id)).b], ['open', null]);
  await q(`update clinic_reception.appointments set status='booked' where id=$1`, [b8]); assert.equal((await st(f7.id)).b, b8); await as(3); await cmd('cancel', { id: b8, reason: 'المريض اعتذر' });
  { await as(3); const x = (await cmd('book', { patient_id: B, provider_id: provider, service_id: svc, starts_at: at(6), same_day_ok: true })).id; assert.equal((await q('select status from clinic_reception.follow_ups where id=$1', [old]))[0].status, 'booked', 'the old reminder links as before'); await as(3); await cmd('cancel', { id: x, reason: 'تجربة إلغاء' }); assert.equal((await q('select status from clinic_reception.follow_ups where id=$1', [old]))[0].status, 'booked', '… and keeps its old rule'); }
  // «link» (from «مريض جاي متابعة»)
  { const x = await book(31, {}, 5); assert.equal((await st(f7.id)).status, 'open'); assert.equal((await fu(5, 'link', { id: f7.id, appointment_id: x })).linked, true); assert.equal((await st(f7.id)).b, x); assert.equal((await fu(5, 'link', { id: f7.id, appointment_id: x })).linked, true); await as(3); await cmd('cancel', { id: x, reason: 'المريض اعتذر' }); }

  // ---- «المريض مش عايز», and what reception may not do
  await no(3, () => fu(3, 'postpone', { id: f7.id, due_date: D(20) }), /الدكتور بس/); await no(6, () => fu(6, 'close', { id: f7.id, reason: 'سبب كافي' }), /للاستقبال/); await no(3, () => fu(3, 'close', { id: f7.id, reason: '' }), /سبب/); await fu(3, 'attempt', { id: f7.id, note: 'مردش' });
  await fu(5, 'close', { id: f7.id, reason: 'هيتابع في مكان تاني' }); s = await dd(4, 'patient', { appointment_id: ap }); const c = s.follow_ups.visit.find(x => x.id === f7.id); assert.deepEqual([c.status, c.close_reason], ['closed', 'هيتابع في مكان تاني'], 'the doctor sees why');
  await set([{ id: f7.id, date: f7.d }]); assert.equal((await st(f7.id)).status, 'closed', 'an old sheet does not reopen it'); await set([7]); assert.deepEqual(await openDays(), [D(7)], 'he may ask for it again');
  // reception had booked that very day before the doctor wrote it
  { const x = await book(1); await q(`delete from clinic_reception.follow_ups where booked_appointment_id = $1`, [b1]); await set([1, 7]); const l = (await rows()).filter(y => y.d === D(1)); assert.equal(l.length, 1); assert.ok([x, b1].includes(l[0].b), 'already booked'); }
  // another visit of the same patient: the earlier dates are «past», and stay out of this visit's set
  const ap2 = await today(A); s = await dd(4, 'patient', { appointment_id: ap2 }); assert.equal(s.follow_ups.visit.length, 0); assert.ok(s.follow_ups.past.length >= 4); assert.ok(!s.follow_ups.past.some(x => x.close_reason === 'ألغاه الطبيب')); await dd(4, 'note_save', { appointment_id: ap2, follow_ups: { items: [], reason: '' } }); assert.ok((await openDays()).includes(D(7)), 'clearing this visit leaves the earlier one alone');
  assert.deepEqual((await dd(4, 'list', {})).linked, true); { const x = await dd(4, 'note_save', { appointment_id: apB, note: 'ملاحظة فقط' }); assert.ok(x.ok && !('follow_ups' in x), 'without dates: as before'); } await no(4, () => dd(4, 'note_save', { appointment_id: ap2, note: '' }), /اكتب الملاحظة/);
  assert.ok((await q(`select count(*)::int n from clinic_reception.follow_up_events e join clinic_reception.follow_ups f on f.id = e.follow_up_id where f.doctor_request and e.actor_id is null`))[0].n === 0, 'every step has its author');

  // ---- rollback: the old functions word for word, the dates stay as reminders; the file applies again
  const bodies = async () => q(`select p.proname, regexp_replace(p.prosrc, '\\s+', ' ', 'g') s from pg_proc p where p.proname in ('clinic_reception_follow_ups','follow_up_link_booking','doctor_day') order by 1`), n0 = (await q('select count(*)::int n from clinic_reception.follow_ups'))[0].n;
  await db.exec(read(RB)); const now = await bodies(); assert.equal(now.length, 3); assert.ok(read('supabase/migrations/20261121120000_reception_follow_ups.sql').replace(/\s+/g, ' ').includes(now[0].s.trim()) && read('supabase/migrations/20261121120000_reception_follow_ups.sql').replace(/\s+/g, ' ').includes(now[2].s.trim()) && read('supabase/migrations/20261221310000_doctor_day_icd_rx.sql').replace(/\s+/g, ' ').includes(now[1].s.trim()));
  assert.equal((await q('select count(*)::int n from clinic_reception.follow_ups'))[0].n, n0); assert.equal((await fu(3, 'list', { scope: 'all' })).rows.length > 0, true); await book(1); await q('select 1'); await db.exec(read(MIG)); assert.equal((await fu(3, 'list', { scope: 'waiting' })).counts.waiting >= 0, true);
  console.log('followup-dates-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
