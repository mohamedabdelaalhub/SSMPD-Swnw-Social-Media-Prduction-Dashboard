// ci:fast
// public.rx_adherence on the real migrations: who may ask, only doses whose time has come, the three separate counts, exercises up to yesterday, which
// prescription is «the latest», stopped medicines, visit medicines, hidden / no account, 30 days, and the rollback. Invented rows only.
const assert = require('node:assert/strict');
const { makeAdherence, U, P, ACC, id, read, RB, MIG } = require('./helpers/rx-adherence-db.cjs');
(async () => {
  const h = await makeAdherence(), { db, root, as, at, q } = h, A = id('1', 1), X = id('1', 2);
  const ask = async (u, p = P.one, rx = null, v = null) => { await as(u); try { return (await q('select public.rx_adherence($1,$2,$3) v', [p, rx, v]))[0].v; } catch (e) { return e.code + ' ' + e.message; } finally { await root(); } };
  const admin = async u => (await q('select id from public.admins where user_id=$1', [u]))[0].id;
  const today = await admin(U.today), arch = await admin(U.arch);
  const write = async (p, lines, date, by = today) => { await root(); return (await q(`insert into public.patient_prescriptions(patient_id, created_by, report_date, doctor_name, lines) values ($1,$2,$3,'طبيب تجربة',$4) returning id`, [p, by, date, JSON.stringify(lines)]))[0].id; };
  const rec = async (acc, src, item, key, st) => { await root(); await db.exec('set role service_role'); const r = (await q('select public.patient_portal_rx_record($1,$2,$3,$4,$5) v', [acc, src, item, key, st]))[0].v; await root(); return r; };
  const items = async rx => { await root(); return q('select id, kind, name from public.patient_rx_items where prescription_id=$1 order by kind, created_at', [rx]); };
  const drug = { id: A, kind: 'drug', name: 'Demo Drug A', dose: 'قرص', freq: 'd2', days: 5, start: '2026-12-22', times: ['08:00', '20:00'] }, ex = { id: X, kind: 'exercise', name: 'تمرين تجريبي', freq: 'd2', days: 5 };

  await at('2026-12-22 14:00'); let a = await ask(U.today); assert.equal(a.id, undefined); assert.equal(a.now, '2026-12-22T14:00'); assert.equal(a.portal_active, true);
  const rx1 = await write(P.one, [drug, ex], '2026-12-22'); const [d1, e1] = await items(rx1);
  a = await ask(U.today); assert.deepEqual([a.id, a.total, a.drugs, a.exercises, a.doses], [rx1, 10, { due: 0, taken: 0, missed: 0, unrecorded: 0 }, { due: 0, done: 0 }, []]); assert.equal(a.can_edit, true); assert.equal(a.visible, true);

  await at('2026-12-23 09:00'); await rec(ACC.self, 'rx', d1.id, '2026-12-22T20:00', 'taken'); await rec(ACC.self, 'rx', d1.id, '2026-12-23T08:00', 'missed'); await rec(ACC.self, 'rx', e1.id, '2026-12-23#1', 'taken');
  a = await ask(U.today); assert.deepEqual([a.drugs, a.exercises], [{ due: 2, taken: 1, missed: 1, unrecorded: 0 }, { due: 0, done: 0 }], 'today\'s exercises are not counted yet');
  await at('2026-12-24 08:00'); a = await ask(U.today); assert.deepEqual([a.drugs, a.exercises], [{ due: 4, taken: 1, missed: 1, unrecorded: 2 }, { due: 2, done: 1 }], 'a dose is due at its own minute');
  assert.deepEqual(a.doses.map(x => [x.day, x.time, x.occ, x.status]), [['2026-12-24', '08:00', null, null], ['2026-12-23', '08:00', null, 'missed'], ['2026-12-23', '20:00', null, null], ['2026-12-23', null, 1, 'taken'], ['2026-12-23', null, 2, null], ['2026-12-22', '20:00', null, 'taken']]);
  assert.ok(!/stop_reason|phone|account_id|recorded/.test(JSON.stringify(a).replace('unrecorded', '')));

  // who
  for (const u of [U.arch, U.doc, U.today]) assert.equal((await ask(u)).id, rx1); assert.equal((await ask(U.leads)).can_edit, false); assert.equal((await ask(U.sup)).can_edit, false);
  for (const u of [U.doc, U.today]) assert.match(await ask(u, P.two), /^42501/, 'not his patient');
  await db.exec('set role anon'); await assert.rejects(q('select public.rx_adherence($1)', [P.one]), /permission denied/); await root();
  const rx2 = await write(P.two, [{ ...drug, start: '2026-12-24', times: ['06:00', '20:00'] }], '2026-12-24', arch);
  a = await ask(U.today, P.one, rx2); assert.equal(a.id, undefined, 'another patient\'s prescription by its id'); assert.equal((await ask(U.arch, P.two)).id, rx2);
  await root(); await db.exec(`update public.t_flags set ai=true where admin_id='${today}'`); assert.match(await ask(U.today), /^42501/, 'assistant account');
  await db.exec(`update public.t_flags set ai=false, scope='{${P.two}}' where admin_id='${today}'`); assert.match(await ask(U.today), /^42501/, 'outside his branches'); await db.exec(`update public.t_flags set scope=null`);

  // the newest with a due dose wins; a brand-new one does not hide the last record
  const rx3 = await write(P.one, [{ ...drug, start: '2026-12-26' }], '2026-12-24', arch); a = await ask(U.today); assert.equal(a.id, rx1); assert.equal((await ask(U.today, P.one, rx3)).total, 10);
  assert.equal((await ask(U.today, P.one, rx3)).can_edit, false, 'he did not write that one');
  await at('2026-12-26 09:00'); assert.equal((await ask(U.today)).id, rx3); await at('2026-12-24 08:00');

  // stopped: the record stays, nothing after the stop is counted
  await root(); await q(`update public.patient_prescriptions set lines=$2 where id=$1`, [rx1, JSON.stringify([{ ...drug, stopped: true, stop_reason: 'سبب سري' }, ex])]); await at('2026-12-26 07:00');
  a = await ask(U.today, P.one, rx1); assert.deepEqual([a.total, a.drugs], [4, { due: 4, taken: 1, missed: 1, unrecorded: 2 }]); assert.ok(!/سري/.test(JSON.stringify(a)));

  // hidden, and no active account
  await db.exec(`insert into public.patient_portal_visibility(patient_id, entity_type, entity_id, portal_status) values ('${P.one}','prescription','${rx1}','hidden')`); assert.equal((await ask(U.today, P.one, rx1)).visible, false);
  await db.exec(`update public.patient_accounts set activation_completed_at=null`); assert.equal((await ask(U.today)).portal_active, false); await db.exec(`update public.patient_accounts set activation_completed_at=now() where id<>'${ACC.off}'`);

  // a visit's medicines: by the visit, and as «the latest» for a patient without a followed prescription; the case doctor still cannot read the rows themselves
  const v = (await q(`insert into public.patient_visits(patient_id, doctor_name, visit_date) values ('${P.three}','طبيب تجربة ب','2026-12-20') returning id`))[0].id;
  const m = (await q(`insert into public.patient_visit_medications(visit_id, medicine_name, frequency_hours, duration_days, start_date, start_time) values ('${v}','Demo Drug V',12,60,'2026-11-10','08:00') returning id`))[0].id;
  await root(); await db.exec(`insert into public.today_case values ('${P.three}','${today}')`); await at('2026-12-24 09:00'); assert.ok(await rec(ACC.other, 'visit', m, '2026-12-24T08:00', 'taken'));
  a = await ask(U.today, P.three); assert.deepEqual([a.src, a.id, a.date, a.total, a.drugs.taken, a.drugs.due, a.can_edit, a.older], ['visit', v, '2026-12-20', 120, 1, 89, false, true]); assert.equal(a.doses.at(-1).day, '2026-11-25'); assert.equal(a.doses.length, 59);
  assert.equal((await ask(U.arch, P.three, null, v)).drugs.taken, 1); assert.equal((await ask(U.today, P.one, null, v)).id, undefined);
  await as(U.today); assert.equal((await q('select * from public.patient_visit_medications')).length, 0); assert.equal((await q('select * from public.patient_medication_dose_completions')).length, 0);

  await root(); await db.exec(read(RB)); assert.equal((await q(`select count(*)::int n from pg_proc where proname='rx_adherence'`))[0].n, 0); await db.exec(read(MIG)); await db.exec(read(MIG));
  console.log('rx-adherence-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
