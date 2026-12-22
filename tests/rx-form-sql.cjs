// ci:fast
// rx_form_context + "doctor day update" (20261222310000) on PGlite, as real roles: who gets the form's data, what fills itself (doctor never guessed), the recorded
// allergy text as written, and the access change: the doctor of today's case edits / stops only a prescription he wrote. Then the rollback.
const assert = require('node:assert/strict');
const { makeForm, U, P, id, read, MIG, RB, WS } = require('./helpers/rx-form-db.cjs');
(async () => {
  const h = await makeForm(), { db, q, as, root, refused } = h;
  const ctx = async (u, p, rx) => { await as(u); return (await q(`select public.rx_form_context($1,$2) v`, [p, rx || null]))[0].v; };
  const no = async (u, p, rx) => { await as(u); return refused(`select public.rx_form_context($1,$2)`, [p, rx || null], /لا يمكنك|غير موجودة|سجّل/); };
  const flag = async (u, set) => { await root(); await db.query(`update public.t_flags set ${set} where admin_id=(select id from public.admins where user_id=$1)`, [u]); };

  // ---- who
  for (const [u, p] of [[U.doc, P.two], [U.today, P.two], [U.leads, P.one], [U.sup, P.one], [id('a', 9), P.one]]) await no(u, p);
  await root(); await db.exec('set role anon'); await refused(`select public.rx_form_context('${P.one}')`, [], /permission denied/);
  await flag(U.today, 'ai=true'); await no(U.today, P.one); await flag(U.today, 'ai=false');
  await flag(U.arch, `scope='{${P.two}}'`); await no(U.arch, P.one); assert.ok((await ctx(U.arch, P.two)).now); await flag(U.arch, 'scope=null');

  // ---- what fills itself: today's case doctor / today's visit / nobody
  let c = await ctx(U.today, P.one);
  assert.deepEqual(c.doctor, { name: 'طبيب تجربة أ', specialty: 'تخصص تجريبي أ', source: 'case' }); assert.equal(c.now, '2026-12-22T14:00'); assert.equal(c.rx, null);
  assert.deepEqual(c.doctors.map(d => d.name), ['طبيب تجربة أ', 'طبيب تجربة ب'], 'the training doctor is not offered');
  assert.equal((await ctx(U.arch, P.one)).doctor.source, 'visit'); assert.equal((await ctx(U.arch, P.two)).doctor, null);
  await root(); await db.exec(`insert into clinic_reception.appointments(workspace_id, patient_id, provider_id) values ('${WS}','${id('9', 1)}','${id('e', 2)}')`);
  assert.equal((await ctx(U.arch, P.one)).doctor, null, 'two doctors today: chosen, not guessed'); assert.equal((await ctx(U.today, P.one)).doctor.source, 'case');
  await root(); await db.exec(`insert into public.doctor_keys select id, 'DB' from public.admins where user_id='${U.doc}'; delete from clinic_reception.appointments where provider_id='${id('e', 2)}'`);
  assert.deepEqual((await ctx(U.doc, P.one)).doctor, { name: 'طبيب تجربة ب', specialty: 'تخصص تجريبي ب', source: 'account' });

  // ---- allergies as written, portal, nutrition
  assert.deepEqual([c.allergies, c.portal_active, c.nutrition], [[], true, null]);
  await root(); await db.exec(`insert into public.patient_medical_profile values ('${P.one}','[{"name":"diabetes","has":true},{"name":"drug_allergies","has":true,"medication":" دواء تجريبي د "}]'),('${P.two}','[{"name":"drug_allergies","has":false,"medication":"x"}]'),('${P.three}','[{"name":"drug_allergies","has":true}]');
    insert into clinic_reception.visit_triage(workspace_id, patient_id, allergies, updated_at) values ('${WS}','${id('9', 1)}','قديم',now()-interval '2 day'),('${WS}','${id('9', 1)}','نص التمريض',now()),('${id('d', 2)}','${id('9', 1)}','تدريب',now()+interval '1 day');
    insert into public.patient_nutrition_visits(patient_id, visit_date, template_name_snapshot, meals) values ('${P.one}','2026-12-15','خطة تجربة','[{"name":"الفطور"}]'),('${P.one}','2026-12-20','','[]')`);
  c = await ctx(U.today, P.one);
  assert.deepEqual(c.allergies, [{ text: 'دواء تجريبي د', from: 'file' }, { text: 'نص التمريض', from: 'triage' }]); assert.deepEqual(c.nutrition, { date: '2026-12-15', name: 'خطة تجربة', meals: [{ name: 'الفطور' }] });
  assert.deepEqual((await ctx(U.arch, P.two)).allergies, []); assert.equal((await ctx(U.arch, P.three)).allergies[0].text, 'مسجَّلة بلا تفاصيل');
  await root(); await db.exec(`update public.patient_accounts set activation_completed_at=null`); assert.equal((await ctx(U.arch, P.one)).portal_active, false); await root(); await db.exec(`update public.patient_accounts set activation_completed_at=now()`);

  // ---- the saved prescription, and who may edit it
  const L = id('1', 1), ln = { id: L, kind: 'drug', name: 'Demo Drug A', freq: 'd2', days: 5, start: '2026-12-22', times: ['08:00', '20:00'] }, me = async u => { await root(); return (await q(`select id from public.admins where user_id=$1`, [u]))[0].id; };
  const save = async (u, p) => { const m = await me(u); await as(u); return (await q(`insert into public.patient_prescriptions(patient_id,created_by,lines) values ($1,$2,$3) returning id`, [p, m, JSON.stringify([ln])]))[0].id; };
  const mine = await save(U.today, P.one), other = await save(U.doc, P.one);
  c = await ctx(U.today, P.one, mine); assert.deepEqual(c.rx, { can_edit: true, portal_status: 'approved', items: [{ line_id: L, kind: 'drug', per_day: 2, left: 10, next: '2026-12-22T20:00' }] });
  assert.equal((await ctx(U.today, P.one, other)).rx.can_edit, false); assert.equal((await ctx(U.doc, P.one, mine)).rx.can_edit, true, 'the assigned doctor as before'); await no(U.arch, P.two, mine);
  const upd = async (u, rx, sql = `lines=jsonb_set(lines,'{0,stopped}','true')`) => { await as(u); return (await q(`update public.patient_prescriptions set ${sql} where id=$1 returning id`, [rx])).length; };
  assert.equal(await upd(U.today, other), 0, 'not a prescription of another doctor');
  await as(U.today); await refused(`update public.patient_prescriptions set patient_id='${P.two}' where id='${mine}'`, [], /row-level security/);
  await as(U.today); await refused(`update public.patient_prescriptions set created_by=null where id='${mine}'`, [], /row-level security/);
  await flag(U.today, 'ai=true'); assert.equal(await upd(U.today, mine), 0); await flag(U.today, 'ai=false');
  assert.equal(await upd(U.today, mine), 1, 'his own, for his case of today');
  c = await ctx(U.today, P.one, mine); assert.deepEqual(c.rx.items, [], 'stopped: nothing left');
  await root(); await db.exec(`delete from public.today_case`); assert.equal(await upd(U.today, mine, `diagnosis='x'`), 0, 'not after the case is over'); await no(U.today, P.one, mine);
  await root(); await db.exec(`insert into public.today_case select '${P.one}', id from public.admins where user_id='${U.today}'`);

  // ---- rollback: exactly as before, and again
  await db.exec(read(RB)); assert.equal(await upd(U.today, mine, `diagnosis='x'`), 0); await as(U.arch); await refused(`select public.rx_form_context('${P.one}')`, [], /does not exist/);
  await root(); await db.exec(read(MIG)); await db.exec(read(MIG)); assert.equal(await upd(U.today, mine, `diagnosis='x'`), 1);
  console.log('rx-form-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
