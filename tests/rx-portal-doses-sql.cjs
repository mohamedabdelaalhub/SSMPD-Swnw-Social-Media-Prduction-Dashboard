// ci:fast
// 20261222300000_rx_portal_doses on PGlite: prescription lines → dose schedules, an edit / stop applies from the next dose and never touches a record,
// who may write = today's RLS, the portal records only approved files, only due doses, only until the end of the next day (Cairo), the read-only wall.
const assert = require('node:assert/strict');
const { make, base, U, P, ACC, id, read, MIG, RB } = require('./helpers/rx-portal-db.cjs');
const A = id('d', 1), C = id('d', 2), X = id('d', 3), N = id('d', 4);
const drugA = { id: A, kind: 'drug', name: 'Demo Drug A 500 mg', dose: 'قرص واحد', freq: 'd2', days: '5', start: '2026-12-22', times: ['20:00', '08:00'], note: 'بعد الأكل' };
const drugC = { id: C, kind: 'drug', name: 'Demo Drug C 20 mg', dose: 'قرص واحد', freq: 'd1', days: 14, start: '2026-12-23', times: ['09:00'] };
const ex = { id: X, kind: 'exercise', name: 'تمرين تجريبي أ', how: '3 مجموعات × 10 مرات', freq: 'd2', days: 7, note: 'توقف عند الألم' };
const prn = { id: N, kind: 'drug', name: 'دواء مكتوب يدويًا', dose: 'ملعقة', freq: 'prn' };
const INS = `insert into public.patient_prescriptions(patient_id,doctor_name,lines,rx_free_text) values ($1,'طبيب تجربة',$2,$3) returning *`;

(async () => {
  // what is live today: visit medicines, dose records and one prescription, written before the migration
  const V0 = id('f', 1), M0 = id('f', 2), M1 = id('f', 3), R0 = id('f', 4); let was;
  const snap0 = d => d.query(`select (select jsonb_agg(to_jsonb(m) - 'dose_from' - 'dose_until' order by id) from public.patient_visit_medications m where visit_id='${V0}') m, (select jsonb_agg(to_jsonb(c) order by id) from public.patient_medication_dose_completions c where medication_id in ('${M0}','${M1}')) c`).then(r => r.rows[0]);
  const h = await make({ before: async d => { await d.exec(`insert into public.patient_visits(id,patient_id,doctor_name) values ('${V0}','${P.three}','طبيب تجربة');
    insert into public.patient_visit_medications(id,visit_id,medicine_name,frequency_hours,duration_days,start_date,start_time) values ('${M0}','${V0}','Demo Old A',12,30,'2026-12-10','08:00'),('${M1}','${V0}','Demo Old B',24,5,'2026-12-01','09:00');
    insert into public.patient_medication_dose_completions(medication_id,scheduled_key,scheduled_date,scheduled_time,status) values ('${M0}','2026-12-11T08:00','2026-12-11','08:00','taken'),('${M0}','2026-12-20T20:00','2026-12-20','20:00','missed'),('${M1}','2026-12-02T09:00','2026-12-02','09:00','taken');
    insert into public.patient_prescriptions(id,patient_id,rx_text) values ('${R0}','${P.three}','روشتة قديمة')`); was = await snap0(d); } }), { db, q, as, at, plan, rec, recNo, refused, root } = h;
  assert.match(h.cairo, /now\(\) at time zone 'Africa\/Cairo'/, 'the server clock is Cairo');
  const items = async rx => { await root(); return q(`select * from public.patient_rx_items where prescription_id=$1 order by name, created_at, dose_from`, [rx]); };
  const keys = async item => { await root(); return (await q(`select dose_key k from public.rx_item_doses($1) order by at, occ`, [item])).map(r => r.k); };

  // ---- the migration touches none of them, twice-saved visits neither; the old prescription gets no visibility row
  assert.deepEqual(await snap0(db), was); assert.equal((await q(`select count(*)::int n from public.patient_portal_visibility`))[0].n, 0);
  const old0 = (await q(`select medicine_name,strength,dosage,frequency_hours,duration_days,start_date::text,start_time,instructions,status from public.patient_visit_medications where visit_id=$1 order by medicine_name`, [V0]));
  await as(U.arch); for (let i = 0; i < 2; i++) await q(`select * from public.set_patient_visit_medications($1,$2)`, [V0, JSON.stringify(old0)]);
  await root(); { const now = await snap0(db), bare = l => l.map(({ updated_at, ...x }) => x); assert.deepEqual(bare(now.m), bare(was.m)); assert.deepEqual(now.c, was.c); }

  // ---- save, as the assigned doctor
  await as(U.doc);
  const rx = (await q(INS, [P.one, JSON.stringify([drugA, drugC, prn, ex, { id: id('d', 5), name: 'Demo Drug B 250 mg', dose: 'كبسولة واحدة' }]), 'المتابعة بعد أسبوع.']))[0];
  assert.equal(rx.rx_text, '1) Demo Drug A 500 mg\nقرص واحد، مرتان يوميًا، لمدة 5 أيام، بعد الأكل\n2) Demo Drug C 20 mg\nقرص واحد، مرة يوميًا، لمدة 14 يومًا\n3) دواء مكتوب يدويًا\nملعقة، عند اللزوم\n4) Demo Drug B 250 mg\nكبسولة واحدة\n\nالتمارين\nتمرين تجريبي أ، 3 مجموعات × 10 مرات، مرتان يوميًا، لمدة 7 أيام، توقف عند الألم\n\nالمتابعة بعد أسبوع.');
  let it = await items(rx.id);
  assert.deepEqual(it.map(i => i.name), ['Demo Drug A 500 mg', 'Demo Drug C 20 mg', 'تمرين تجريبي أ'], '«عند اللزوم» and the incomplete line are printed only');
  const [ia, ic, ix] = it;
  let k = await keys(ia.id);
  assert.equal(k.length, 10); assert.equal(k[0], '2026-12-22T20:00', 'the first dose is the next one, not one that passed before the prescription'); assert.equal(k[9], '2026-12-27T08:00');
  assert.equal((await keys(ic.id)).length, 14);
  k = await keys(ix.id); assert.equal(k.length, 14); assert.equal(k[0], '2026-12-23#1');
  assert.equal((await q(`select portal_status s from public.patient_portal_visibility where entity_type='prescription' and entity_id=$1`, [rx.id]))[0].s, 'approved', 'visible at once');

  // every 8 / 6 hours; a wrong line is refused with a message
  await as(U.doc);
  const h8 = (await q(INS, [P.one, JSON.stringify([{ ...drugA, id: id('d', 9), freq: 'h8', times: ['08:00'], days: 2 }]), null]))[0];
  k = await keys((await items(h8.id))[0].id); assert.deepEqual(k, ['2026-12-22T16:00', '2026-12-23T00:00', '2026-12-23T08:00', '2026-12-23T16:00', '2026-12-24T00:00', '2026-12-24T08:00']);
  await db.query('delete from public.patient_prescriptions where id=$1', [h8.id]);
  await as(U.doc);
  for (const [bad, re] of [[{ name: ' ' }, /اكتب اسم الدواء/], [{ days: '0' }, /عدد الأيام/], [{ days: '1.5' }, /عدد الأيام/], [{ freq: 'd9' }, /عدد المرات/], [{ times: ['08:00', '08:00'] }, /مكررة/], [{ times: ['8', '25:00'] }, /موعد غير صالح/], [{ start: 'x' }, /يوم البداية/]])
    await refused(INS, [P.one, JSON.stringify([{ ...drugA, ...bad }]), null], re);
  await refused(INS, [P.one, '[]', ''], /أضف دواءً/);
  await refused(INS, [P.one, JSON.stringify([drugA, drugA]), null], /مكرر/);

  // ---- who may write: exactly today's RLS
  await refused(INS, [P.two, JSON.stringify([drugA]), null], /row-level security/);
  await as(U.today); const own = (await q(INS, [P.one, JSON.stringify([{ ...drugC, id: id('d', 20) }]), null]))[0]; assert.ok(own, 'the case doctor of today inserts');
  assert.equal((await db.query(`update public.patient_prescriptions set lines='[]', rx_free_text='x' where id=$1`, [own.id])).affectedRows, 0, 'and still does not update (no policy was added)');
  await refused(INS, [P.two, JSON.stringify([drugA]), null], /row-level security/);
  await as(U.leads); assert.equal((await q(`select 1 from public.patient_rx_items where prescription_id=$1`, [rx.id])).length, 3, 'who reads the prescription reads its schedule');
  await refused(INS, [P.one, JSON.stringify([drugA]), null], /row-level security/);
  for (const s of [`insert into public.patient_rx_dose_records(item_id,dose_key,scheduled_at,status) values ('${ia.id}','2026-12-22T20:00','2026-12-22T20:00','taken')`, `update public.patient_rx_items set days=1`, `delete from public.patient_rx_dose_records`, `select public.patient_portal_rx_plan('${ACC.self}')`, `select public.patient_portal_rx_record('${ACC.self}','rx','${ia.id}','2026-12-22T20:00','taken')`, `select public.patient_portal_rx_patients('${ACC.self}')`])
    { await as(U.arch); await refused(s, [], /permission denied/); }
  await as(U.today); await db.query(`select 1`); await root(); await db.exec(`delete from public.today_case`);
  await as(U.today); assert.equal((await q(`select 1 from public.patient_rx_items`)).length, 0, 'not his patient any more: nothing');

  // ---- the read-only supervisor
  await as(U.sup); await refused(INS, [P.one, JSON.stringify([drugA]), null], /row-level security|للاطّلاع فقط/);
  await root(); await db.exec(`create policy sup_all on public.patient_prescriptions for all to authenticated using (true) with check (true)`);
  await as(U.sup); await refused(INS, [P.one, JSON.stringify([drugA]), null], /للاطّلاع فقط/); await refused(`update public.patient_prescriptions set rx_free_text='x' where id='${rx.id}'`, [], /للاطّلاع فقط/);
  await root(); await db.exec(`drop policy sup_all on public.patient_prescriptions; delete from public.patient_prescriptions where id='${own.id}'`);
  assert.equal((await q(`select count(*)::int n from pg_trigger where tgname='_ro_wall' and tgrelid in ('public.patient_rx_items'::regclass,'public.patient_rx_dose_records'::regclass)`))[0].n, 2, 'both new tables are behind the wall');

  // ---- the portal
  let v = await plan(ACC.self);
  assert.equal(v.today, '2026-12-22'); assert.equal(v.patients.length, 1); assert.equal(v.patients[0].totals.total, 24); assert.equal(v.patients[0].totals.due, 0);
  assert.equal(JSON.stringify(v).includes('stop_reason'), false);
  await recNo(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'taken', /DOSE_NOT_DUE/);
  await at('2026-12-22T20:00');
  assert.equal((await rec(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'taken')).status, 'taken');
  // someone else's file, pending / expired / revoked access, an account that is not activated, a random id: one answer
  for (const [acc, item] of [[ACC.other, ia.id], [ACC.off, ia.id], [ACC.expired, ia.id], [id('c', 99), ia.id], [ACC.self, id('e', 1)]]) await recNo(acc, 'rx', item, '2026-12-22T20:00', 'missed', /^NO_APPROVED_MEDICAL_ACCESS$/);
  assert.deepEqual((await plan(ACC.other)).patients.map(p => [p.id, [...new Set(p.doses.map(d => d.name))].sort()]), [[P.three, ['Demo Old A', 'Demo Old B']]]);
  assert.deepEqual((await plan(ACC.off)).patients, []); assert.deepEqual((await plan(ACC.expired)).patients, []);
  assert.deepEqual((await plan(ACC.family)).patients.map(p => p.id), [P.one, P.two], 'a family account gets each approved file apart');
  await recNo(ACC.self, 'rx', ia.id, '2026-12-22T21:00', 'taken', /DOSE_NOT_AVAILABLE/); await recNo(ACC.self, 'rx', ia.id, '2026-12-22T08:00', 'taken', /DOSE_NOT_AVAILABLE/);
  await recNo(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'done', /INVALID_DOSE/); await recNo(ACC.self, 'visit', ia.id, '2026-12-22T20:00', 'taken', /NO_APPROVED/);

  // until the end of the next day
  await at('2026-12-23T23:59'); await rec(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'missed'); await rec(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'clear'); await rec(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'taken');
  await rec(ACC.self, 'rx', ia.id, '2026-12-23T08:00', 'missed'); await rec(ACC.family, 'rx', ix.id, '2026-12-23#1', 'taken'); await recNo(ACC.self, 'rx', ix.id, '2026-12-23#2', 'missed', /INVALID_DOSE/); await recNo(ACC.self, 'rx', ix.id, '2026-12-23#3', 'taken', /NOT_AVAILABLE/); await recNo(ACC.self, 'rx', ix.id, '2026-12-24#1', 'taken', /NOT_DUE/);
  await at('2026-12-24T00:00'); await recNo(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'missed', /DOSE_CLOSED/); await recNo(ACC.self, 'rx', ia.id, '2026-12-22T20:00', 'clear', /DOSE_CLOSED/);
  await rec(ACC.self, 'rx', ia.id, '2026-12-23T20:00', 'taken');
  await at('2026-12-24T23:59'); await rec(ACC.self, 'rx', ix.id, '2026-12-23#2', 'taken'); await at('2026-12-25T00:00'); await recNo(ACC.self, 'rx', ix.id, '2026-12-23#2', 'clear', /DOSE_CLOSED/);

  // totals: only what is due counts, «not recorded» is not «not taken»
  await at('2026-12-25T14:00'); await rec(ACC.self, 'rx', ia.id, '2026-12-25T08:00', 'taken');
  let t = (await plan(ACC.self)).patients[0];
  assert.deepEqual(t.totals, { total: 24, due: 9, taken: 3, missed: 1, unrecorded: 5 });
  const dose = (n, kk) => t.doses.find(d => d.item === n && d.key === kk);
  assert.deepEqual([dose(ia.id, '2026-12-23T08:00').status, dose(ia.id, '2026-12-23T08:00').open, dose(ia.id, '2026-12-24T08:00').open, dose(ia.id, '2026-12-25T20:00').due], ['missed', false, true, false]);
  assert.deepEqual([t.finished, t.last_dose, t.first_day], [false, '2027-01-05T09:00', '2026-12-22']);

  // ---- an edit applies from the next dose; records stay
  const records = async () => { await root(); return q(`select item_id,dose_key,status,updated_at from public.patient_rx_dose_records order by 1,2`); };
  const before = await records();
  const lines = (await q(`select lines from public.patient_prescriptions where id=$1`, [rx.id]))[0].lines, setLines = async (u, l) => { await as(u); return q(`update public.patient_prescriptions set lines=$2 where id=$1 returning rx_text, lines`, [rx.id, JSON.stringify(l)]); };
  await setLines(U.doc, [...lines].reverse()); assert.equal((await items(rx.id)).length, 3, 'a new order changes no schedule');
  await setLines(U.doc, lines.map(l => l.id === A ? { ...l, times: ['10:00', '22:00'] } : l));
  let [a1, a2] = (await items(rx.id)).filter(i => i.line_id === A);
  assert.equal(a1.id, ia.id); assert.equal(a1.ended_reason, 'replaced');
  assert.deepEqual(await keys(a1.id), ['2026-12-22T20:00', '2026-12-23T08:00', '2026-12-23T20:00', '2026-12-24T08:00', '2026-12-24T20:00', '2026-12-25T08:00']);
  assert.deepEqual(await keys(a2.id), ['2026-12-25T22:00', '2026-12-26T10:00', '2026-12-26T22:00', '2026-12-27T10:00'], 'the same course, ten doses in all');
  assert.deepEqual(await records(), before, 'no record rewritten');
  await rec(ACC.self, 'rx', a1.id, '2026-12-24T20:00', 'missed');   // yesterday on the old times is still open
  await recNo(ACC.self, 'rx', a1.id, '2026-12-25T20:00', 'taken', /NOT_AVAILABLE/);
  // an old screen that knows only rx_text cannot make the text and the schedule disagree
  await as(U.arch); await refused(`update public.patient_prescriptions set rx_text='قديم' where id=$1`, [rx.id], /حدّث الصفحة/);
  await db.query(`update public.patient_prescriptions set diagnosis='تشخيص تجريبي' where id=$1`, [rx.id]);

  // ---- stop: from the next dose, with a reason only staff see; and it stays stopped
  const stopped = await setLines(U.doc, lines.map(l => l.id === C ? { ...l, stopped: true, stop_reason: 'سبب للفريق' } : l.id === A ? { ...l, times: ['10:00', '22:00'] } : l));
  assert.ok(!stopped[0].rx_text.includes('Demo Drug C')); const sl = stopped[0].lines.find(l => l.id === C); assert.deepEqual([sl.stopped, sl.stop_reason], [true, 'سبب للفريق']);
  assert.deepEqual(await keys(ic.id), ['2026-12-23T09:00', '2026-12-24T09:00', '2026-12-25T09:00']);
  t = (await plan(ACC.self)).patients[0]; assert.deepEqual(t.stopped, [{ kind: 'drug', name: 'Demo Drug C 20 mg', on: '2026-12-25' }]); assert.ok(!JSON.stringify(t).includes('سبب للفريق'));
  await rec(ACC.self, 'rx', ic.id, '2026-12-25T09:00', 'taken');
  await setLines(U.doc, stopped[0].lines.map(l => ({ ...l, stopped: false }))); assert.equal((await items(rx.id)).filter(i => i.line_id === C).length, 1, 'a stopped line is not restarted');
  // a line that becomes «عند اللزوم» is not announced as stopped; a removed exercise keeps what was recorded today
  await rec(ACC.self, 'rx', ix.id, '2026-12-25#1', 'taken');
  await setLines(U.doc, stopped[0].lines.filter(l => l.id !== X).map(l => l.id === A ? { ...l, freq: 'prn' } : l));
  t = (await plan(ACC.self)).patients[0]; assert.deepEqual(t.stopped.map(s => s.name).sort(), ['Demo Drug C 20 mg', 'تمرين تجريبي أ']);
  assert.deepEqual(t.doses.filter(d => d.item === ix.id && d.date === '2026-12-25').map(d => [d.key, d.status]), [['2026-12-25#1', 'taken']]);

  // ---- edited a second and a third time: no past dose comes back, none is renamed
  { const a = await records(), known = new Set((await items(rx.id)).map(i => i.id)), k0 = {}; for (const i of known) k0[i] = await keys(i);
    await at('2026-12-25T15:00'); for (const tm of [['07:00', '19:00'], ['06:00', '18:00']]) await setLines(U.doc, [...stopped[0].lines.filter(l => l.id !== A), { ...lines.find(l => l.id === A), times: tm }]);
    assert.deepEqual(await records(), a); for (const i of known) assert.deepEqual(await keys(i), k0[i]);
    const all = (await items(rx.id)).filter(i => !known.has(i.id)); for (const i of all) for (const x of await keys(i.id)) assert.ok(x > '2026-12-25T15:00' || x.startsWith('2026-12-26#'), 'no new dose in the past: ' + x); }

  // ---- hidden by staff → gone from the portal, reading and recording
  await root(); await db.exec(`update public.patient_portal_visibility set portal_status='hidden' where entity_id='${rx.id}'`);
  assert.deepEqual((await plan(ACC.self)).patients[0].doses, []);
  await setLines(U.doc, (await (await root(), q(`select lines from public.patient_prescriptions where id=$1`, [rx.id])))[0].lines.map(l => ({ ...l, note: 'ملاحظة' }))); await root(); assert.equal((await q(`select portal_status s from public.patient_portal_visibility where entity_id=$1`, [rx.id]))[0].s, 'hidden', 'an edit never shows a hidden prescription again');
  await recNo(ACC.self, 'rx', ic.id, '2026-12-25T09:00', 'missed', /NO_APPROVED/);
  await root(); await db.exec(`update public.patient_portal_visibility set portal_status='approved' where entity_id='${rx.id}'`);
  // ---- nothing recorded is deleted with the prescription; the patient's own deletion still works
  await as(U.arch); await refused(`delete from public.patient_prescriptions where id=$1`, [rx.id], /فلا يمكن حذفها/);

  // ---- finished course
  await as(U.arch); const short = (await q(INS, [P.two, JSON.stringify([{ ...drugA, id: id('d', 30), start: '2026-12-25', days: 1 }]), null]))[0]; await at('2026-12-30T10:00');
  t = (await plan(ACC.family)).patients[1]; assert.deepEqual([t.finished, t.last_dose, t.totals.unrecorded], [true, '2026-12-26T08:00', 2]);
  // a prescription in the old form still saves as it did
  await as(U.arch); const old = (await q(`insert into public.patient_prescriptions(patient_id,rx_text) values ($1,'نص قديم') returning *`, [P.two]))[0]; assert.deepEqual([old.rx_text, old.lines, old.rx_free_text], ['نص قديم', [], null]);
  await db.query(`update public.patient_prescriptions set rx_text='نص معدّل' where id=$1`, [old.id]); await db.query(`delete from public.patient_prescriptions where id=$1`, [short.id]);
  await root(); await db.exec(`delete from public.patients where id='${P.one}'`); assert.equal((await q(`select count(*)::int n from public.patient_rx_dose_records`))[0].n, 0);

  // ================= visit medicines (today's table)
  const visit = (await q(`insert into public.patient_visits(patient_id,doctor_name) values ($1,'طبيب تجربة') returning id`, [P.two]))[0].id;
  const med = o => ({ medicine_name: 'Demo Drug V', strength: '5 mg', dosage: 'قرص', frequency_hours: 12, duration_days: 3, start_date: '2026-12-30', start_time: '08:00', instructions: '', status: 'active', ...o });
  const setM = async l => { await as(U.arch); return q(`select * from public.set_patient_visit_medications($1,$2)`, [visit, JSON.stringify(l)]); };
  let m = await setM([med(), med({ medicine_name: 'Demo Drug W' })]); const mv = m.find(x => x.medicine_name === 'Demo Drug V');
  await rec(ACC.family, 'visit', mv.id, '2026-12-30T08:00', 'taken'); await recNo(ACC.self, 'visit', mv.id, '2026-12-30T08:00', 'taken', /NO_APPROVED/); await recNo(ACC.family, 'visit', mv.id, '2026-12-30T20:00', 'taken', /NOT_DUE/);
  await setM([med({ dosage: 'قرصان' }), med({ medicine_name: 'Demo Drug W', dosage: 'x' })]); await root();
  assert.deepEqual((await q(`select m.id, m.dosage from public.patient_visit_medications m join public.patient_medication_dose_completions c on c.medication_id=m.id where m.visit_id='${visit}'`)), [{ id: mv.id, dosage: 'قرصان' }], 'saving the visit again keeps the row and its record');
  m = await setM([med({ start_time: '10:00' })]);   // changed schedule: the old one is stopped and kept, W (no records) is deleted
  assert.deepEqual(m.map(x => [x.medicine_name, x.start_time.slice(0, 5), x.status]), [['Demo Drug V', '08:00', 'stopped'], ['Demo Drug V', '10:00', 'active']]);
  await root(); assert.deepEqual((await q(`select dose_key k from public.visit_medication_doses($1) order by at`, [m[1].id])).map(r => r.k).slice(0, 2), ['2026-12-30T22:00', '2026-12-31T10:00']);
  assert.deepEqual((await q(`select dose_key k, status from public.visit_medication_doses($1)`, [mv.id])), [{ k: '2026-12-30T08:00', status: 'taken' }]);
  m = await setM([med(), med({ start_time: '10:00' })]); assert.equal(m.length, 2, 'an old screen that sends the stopped medicine back does not restart it'); assert.equal(m.find(x => x.id === mv.id).status, 'stopped');
  m = await setM([]); assert.deepEqual(m.map(x => x.id), [mv.id]);
  await as(U.arch); await refused(`delete from public.patient_visit_medications where id=$1`, [mv.id], /فلا يمكن حذفه/);
  await as(U.doc); await refused(`select public.set_patient_visit_medications($1,'[]')`, [visit]);

  // ================= rollback, then apply again
  await root(); await db.exec(read(RB));
  assert.match((await q(`select prosrc s from pg_proc where proname='set_patient_visit_medications'`))[0].s, /delete from public\.patient_visit_medications where visit_id=p_visit_id;/);
  assert.equal((await q(`select count(*)::int n from pg_proc where proname like 'rx\\_%' and proname<>'rx_keep_records' or proname like 'patient_portal_rx%'`))[0].n, 0);
  assert.equal((await q(`select count(*)::int n from public.patient_medication_dose_completions`))[0].n, 4, 'records kept');
  await as(U.arch); await refused(`select public.set_patient_visit_medications($1,'[]')`, [visit], /فلا يمكن حذفه/);
  await root(); await db.exec(read(MIG)); await refused(read(MIG).match(/do \$\$ begin\n  if to_regclass[\s\S]*?end \$\$;/)[0], [], /تم تطبيق/);

  // ================= the live dry-run file: the same bodies, and it passes here (extra columns only where the test schema is smaller than the live one)
  const live = read('tests/rx-portal-doses-live-rollback.sql'), body = f => { const s = read(f); return s.slice(s.indexOf('\nbegin;\n') + 8, s.lastIndexOf('\ncommit;')); };
  assert.ok(live.includes(body(MIG)) && live.includes(body(RB)), 'regenerate the bodies in the live dry-run'); assert.match(live, /\nrollback;\n$/);
  const { PGlite } = require('@electric-sql/pglite'), d2 = new PGlite(); await base(d2);
  await d2.exec(`create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    alter table public.admins add column created_at timestamptz default now(), add column has_archive_access boolean; alter table public.patient_accounts add column auth_user_id uuid; alter table public.patient_account_access add column access_type text, add column relationship text; alter table public.patient_visits add column visit_date date;
    create table public.admin_extra_roles(admin_id uuid, role text); update public.admins set role='super_admin' where arch; grant select, insert on public.patients, public.patient_visits to authenticated; create policy w on public.patient_visits for insert with check (public.has_archive_access());`);
  await require('./helpers/live-patient-guards.cjs').livePatientGuards(d2);   // the live rules for a patient row
  await assert.rejects(d2.query(`insert into public.patients(full_name, phone, age) values ('مريض تجربة 1', '01900000001', 30)`), /كلمتين/); await assert.rejects(d2.query(`insert into public.patients(full_name) values ('مريض تجربة')`), /تليفون/);
  const dry = (await d2.exec(live)).filter(x => x.fields.some(f => f.name === 'result')).at(-1).rows;
  assert.deepEqual(dry.filter(x => x.result !== 'PASS'), []); assert.ok(dry.length >= 20, 'steps: ' + dry.length);
  assert.equal((await d2.query(`select to_regclass('public.patient_rx_items') t`)).rows[0].t, null, 'nothing kept');
  console.log('rx-portal-doses-sql: ok');
})().catch(e => { console.error(e.message, '\n', e.detail || '', e.where || '', e.position || '', '\n', (e.stack || '').split('\n').filter(l => /tests\//.test(l)).join('\n')); process.exit(1); });
