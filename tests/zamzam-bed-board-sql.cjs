// ci:fast
// 20261229100000 on PGlite: the Zamzam bed board. Isolation (a Swnw account gets a refusal and no data; the Swnw functions, tables and rows are the same before and
// after), 40 beds, states, the three-hour reserve, the two-hour lapse in the ward only, cleaning with two confirmations, day cases, moves, cancelling, overlaps
// refused by the database itself, setup mode, the live dry-run holding the same body, and the rollback.
const assert = require('node:assert/strict'), fs = require('fs');
const { boot, MIG, RB, SONO, ZM, id, cut, patient, swnwPatient } = require('./helpers/zamzam-beds-db.cjs');
const WARD = 'الإقامة الداخلية', ICU = 'الرعاية المركزة', MID = 'الرعاية المتوسطة';
const base = { doctor: 'د. تجريبي 1', source: 'direct', payer: 'cash' };
// everything outside the new schema: function bodies and rights, columns, constraints, triggers, policies, rows
const outside = async db => JSON.stringify([
  await db.q(`select n.nspname, p.proname, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance', 'clinic_people', 'auth') and p.proname not like 'inpatient\\_%' order by 1, 2, 3`),
  await db.q(`select table_schema, table_name, column_name, data_type, column_default from information_schema.columns where table_schema in ('public', 'clinic_reception', 'clinic_finance', 'clinic_people') order by 1, 2, 3`),
  await db.q(`select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where connamespace::regnamespace::text <> 'inpatient' and connamespace::regnamespace::text not in ('pg_catalog', 'information_schema') order by 1, 2`),
  await db.q(`select tgrelid::regclass::text t, tgname from pg_trigger where not tgisinternal and tgrelid::regclass::text not like 'inpatient.%' order by 1, 2`),
  await db.q(`select 'p', md5(string_agg(t::text, '' order by id)) h from public.patients t union all select 'r', md5(string_agg(t::text, '' order by id)) from clinic_reception.rooms t union all select 'h', md5(string_agg(t::text, '' order by full_name)) from clinic_people.people t
              union all select 'a', md5(string_agg(t::text, '' order by id)) from public.admins t union all select 'b', md5(string_agg(t::text, '' order by admin_id, branch_id)) from public.admin_branches t order by 1`)]);
(async () => {
  // ── the real file: apply, twice refused, isolation, rollback ──
  let db = await boot({ migrate: false });
  await db.as('recSwnw'); const roomsBefore = await db.rpc('swnw_rooms', {});
  const before = await outside(db);
  await db.exec(MIG);
  assert.equal(await outside(db), before, 'nothing outside the new schema changed');
  assert.deepEqual(await db.rpc('swnw_rooms', {}), roomsBefore, 'the Swnw rooms answer is the same');
  await assert.rejects(() => db.exec(MIG), /من قبل/); await db.exec('rollback');
  const cols = await db.q(`select c.relname t, exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull) b, c.relrowsecurity rls,
      exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') wall, has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') au, has_table_privilege('anon', c.oid, 'select,insert,update,delete') an
    from pg_class c where c.relnamespace = 'inpatient'::regnamespace and c.relkind = 'r'`);
  assert.equal(cols.length, 9);
  for (const c of cols) assert.deepEqual([c.b, c.rls, c.wall, c.au, c.an], [true, true, true, false, false], c.t + ' has branch_id, row security, the wall, and no client right');
  const fns = await db.q(`select n.nspname s, p.proname f, p.prosecdef d, p.proconfig::text c, has_function_privilege('authenticated', p.oid, 'execute') au, has_function_privilege('anon', p.oid, 'execute') an from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'inpatient' or p.proname like 'inpatient\\_%'`);
  for (const f of fns) { assert.equal(f.an, false, f.f + ' closed to visitors'); assert.equal(f.au, f.s === 'public', f.f); assert.match(f.c || '', /search_path=pg_catalog/, f.f + ' fixed search_path'); if (f.s === 'public') assert.equal(f.d, true); }
  assert.equal(fns.filter(f => f.s === 'public').length, 6);
  // who gets in
  const calls = br => [['inpatient_setup', { p_branch: br }], ['inpatient_board', { p_branch: br }], ['inpatient_patients', { p_branch: br, p_q: 'مريض' }], ['inpatient_log', { p_branch: br }], ['inpatient_act', { p_branch: br, p_action: 'book', p: {} }], ['inpatient_act', { p_branch: br, p_action: 'limits', p: {} }]];
  for (const who of [null, 'recSwnw', 'recZamzam', 'gmSwnw', 'fm']) { await db.as(who); for (const [f, a] of calls(ZM)) await assert.rejects(() => db.rpc(f, a), e => e.code === '42501', `${who} is refused by ${f}`); }
  for (const who of ['owner', 'gm', 'recSwnw']) { await db.as(who); for (const [f, a] of calls(SONO)) await assert.rejects(() => db.rpc(f, a), e => e.code === '42501', `${who}: the module does not exist for the Swnw branch (${f})`); }
  await db.as('recSwnw'); await db.exec('set role authenticated'); await assert.rejects(() => db.query('select * from inpatient.beds'), /permission denied/); await db.exec('reset role');
  // no row of another branch can exist, whoever writes
  await assert.rejects(() => db.query(`insert into inpatient.units(branch_id, code, name) values ('${SONO}', 'x', 'وحدة')`), /ليس فيه إقامة داخلية/);
  assert.deepEqual((await db.q('select branch_id::text b, inpatient_on o from inpatient.settings')), [{ b: ZM, o: true }], 'one switch, for one branch');
  // the list the screen asks for: only branches with the switch on, only for someone allowed
  await db.as(null); await assert.rejects(() => db.rpc('inpatient_branches', {}), e => e.code === '42501');
  for (const [who, n] of [['owner', 1], ['gm', 1], ['gmSwnw', 0], ['recSwnw', 0], ['recZamzam', 0], ['fm', 0]]) { await db.as(who); assert.equal((await db.rpc('inpatient_branches', {})).length, n, who); }
  await db.as('gm'); await assert.rejects(() => db.rpc('inpatient_setup', { p_branch: ZM }), e => e.code === '42501', 'the first setup is the super admin\'s'); await db.as('owner'); await assert.rejects(() => db.rpc('inpatient_setup', { p_branch: ZM }), /بالفعل/);
  // the owner with the Swnw branch picked sees no Zamzam names; with Zamzam or all branches he does
  await db.as('owner'); await db.q(`insert into public.admin_active_branch values ('${id(1)}', '${SONO}')`); await assert.rejects(() => db.board(), /اختر المستشفى/);
  await db.q(`update public.admin_active_branch set branch_id = '${ZM}'`); let b = await db.board();
  await db.q(`delete from public.admin_active_branch`); await db.as('gm'); await db.board();
  // 40 beds, the theatre apart, the shape the screen reads
  assert.deepEqual(b.units.map(u => [u.name, u.counted, u.beds.length]), [[WARD, true, 12], [MID, true, 10], [ICU, true, 6], ['الحضانات', true, 8], ['الطوارئ', true, 4], ['العمليات', false, 4]]);
  assert.equal(b.units.filter(u => u.counted).flatMap(u => u.beds).filter(x => x.state === 'free').length, 40);
  assert.equal(b.setup_mode, true); assert.deepEqual(b.settings, { cleaning_minutes: 60, lapse_minutes: 120, reserve_minutes: 180, alert_minutes: 15, day_case_minutes: 600, ready_before: 'reserved' });
  assert(b.doctors.includes('د. تجريبي 1') && !b.doctors.includes('د. تجريبي سونو'), 'only this branch\'s doctors');
  // patients: this branch only, no phone
  const found = await db.rpc('inpatient_patients', { p_branch: ZM, p_q: 'مريض تجريبي' });
  assert.equal(found.length, 20); assert(found.every(p => p.file_no.startsWith('ZM-'))); assert.deepEqual(Object.keys(found[0]).sort(), ['file_no', 'id', 'inside', 'name']);
  assert.deepEqual(await db.rpc('inpatient_patients', { p_branch: ZM, p_q: 'سونو' }), []); assert.deepEqual(await db.rpc('inpatient_patients', { p_branch: ZM, p_q: '0111111' }), []); assert.deepEqual(await db.rpc('inpatient_patients', { p_branch: ZM, p_q: '%%' }), []);
  // rollback: everything as it was
  await db.exec(RB); assert.equal(await outside(db), before, 'the rollback leaves nothing'); assert.equal((await db.q(`select to_regnamespace('inpatient') n`))[0].n, null);
  await db.exec(MIG);

  // ── a second hospital and a second clinic branch, both temporary: zero crossing ──
  {
    const T = await boot(), H2 = 'c0000000-0000-4000-8000-0000000000a1', C2 = 'c0000000-0000-4000-8000-0000000000a2', p2 = '00000000-0000-4000-c000-000000000001', pc = '00000000-0000-4000-c000-000000000002', u = n => id(100 + n);
    await T.exec(`insert into public.inventory_branches values ('${H2}', 'مستشفى تجريبي ثانٍ'), ('${C2}', 'فرع عيادات تجريبي'); insert into public.branch_settings values ('${H2}', 'HB', false, 5), ('${C2}', 'CB', false, 6);
      insert into public.admins(id, user_id, name, role) values ('${id(11)}', '${u(11)}', 'مدير تجريبي 11', 'general_manager'), ('${id(12)}', '${u(12)}', 'مدير تجريبي 12', 'general_manager'), ('${id(13)}', '${u(13)}', 'مدير تجريبي 13', 'general_manager');
      insert into public.admin_branches values ('${id(11)}', '${H2}'), ('${id(12)}', '${C2}'), ('${id(13)}', '${ZM}');
      insert into public.patients values ('${p2}', 'HB-P-0001', 'مريض تجريبي ثانٍ', '0122222222', 'active', '${H2}'), ('${pc}', 'CB-P-0001', 'مريض تجريبي عيادة', '0133333333', 'active', '${C2}')`);
    const me = n => T.query(`select set_config('test.uid', $1, false)`, [u(n)]), on = (br, f, a = {}) => T.rpc(f, { p_branch: br, ...a }), act = (br, a, p) => on(br, 'inpatient_act', { p_action: a, p }), no = e => e.code === '42501';
    // before its switch is on: refused, for the owner too
    await T.as('owner'); for (const br of [H2, C2, SONO]) { await assert.rejects(() => on(br, 'inpatient_setup'), no); await assert.rejects(() => on(br, 'inpatient_board'), no); }
    await T.exec(`insert into inpatient.settings(branch_id, inpatient_on, color) values ('${H2}', true, '#5B2A86'); insert into inpatient.settings(branch_id) values ('${C2}')`);
    await me(11); assert.deepEqual((await on(H2, 'inpatient_board')).units, []); await assert.rejects(() => on(H2, 'inpatient_setup'), no);
    await T.as('owner'); let h = await on(H2, 'inpatient_setup'); assert.equal(h.units.filter(x => x.counted).flatMap(x => x.beds).length, 40); assert.deepEqual(h.branch, { id: H2, name: 'مستشفى تجريبي ثانٍ', color: '#5B2A86' }); await assert.rejects(() => on(H2, 'inpatient_setup'), /بالفعل/);
    assert.deepEqual((await T.rpc('inpatient_branches', {})).map(x => x.id), [ZM, H2]); let z = await on(ZM, 'inpatient_board');
    const zb = z.units[0].beds, hb = h.units[0].beds, all = x => x.units.flatMap(y => y.beds.map(q => q.id)); assert.equal(all(z).filter(x => all(h).includes(x)).length, 0, 'no bed in both');
    const tomorrow = new Date(Date.now() + 864e5).toLocaleString('sv-SE', { timeZone: 'Africa/Cairo' }).slice(0, 16).replace(' ', 'T'), bk = (bed, p) => ({ ...base, bed_id: bed, patient_id: p, arrive: tomorrow, nights: 1 });
    await me(13); z = await act(ZM, 'book', bk(zb[0].id, patient(1))); await me(11); h = await act(H2, 'book', bk(hb[0].id, p2));
    // both ways: another branch's door, bed, patient, booking, unit, stay and cleaning
    for (const [n, mine, other, myP, otherP, myBed, otherB] of [[11, H2, ZM, p2, patient(2), hb[1].id, z], [13, ZM, H2, patient(2), p2, zb[1].id, h]]) {
      await me(n); assert.deepEqual((await T.rpc('inpatient_branches', {})).map(x => x.id), [mine]);
      for (const f of [['inpatient_board'], ['inpatient_log'], ['inpatient_patients', { p_q: 'مريض' }], ['inpatient_act', { p_action: 'book', p: {} }], ['inpatient_setup']]) await assert.rejects(() => on(other, ...f), no, f[0]);
      const ob = otherB.units[0].beds, k = otherB.bookings[0].id;
      await assert.rejects(() => act(mine, 'book', bk(ob[1].id, myP)), /السرير غير موجود/); await assert.rejects(() => act(mine, 'book', bk(myBed, otherP)), /أرشيف/); await assert.rejects(() => act(mine, 'arrive', { id: k, order_reviewed: true }), /الحجز غير موجود/); await assert.rejects(() => act(mine, 'cancel', { id: k, reason: 'patient', accounts_agreed: true }), /الحجز غير موجود/);
      await assert.rejects(() => act(mine, 'bed_add', { unit_id: otherB.units[0].id, name: 'سرير 99' }), /الوحدة/); await assert.rejects(() => act(mine, 'bed_edit', { bed_id: ob[1].id, name: 'سرير 99', active: true }), /السرير غير موجود/);
      const b0 = await on(mine, 'inpatient_board'), found = await on(mine, 'inpatient_patients', { p_q: 'مريض' }); assert.equal(b0.bookings.length, 1); assert(!JSON.stringify([b0, found, await on(mine, 'inpatient_log')]).includes(n === 11 ? 'ZM-' : 'HB-')); assert(!JSON.stringify(found).includes(otherP));
      await act(mine, 'limits', { cleaning_minutes: n === 11 ? 30 : 60, lapse_minutes: 120, reserve_minutes: 180, alert_minutes: 15, day_case_minutes: 600, ready_before: 'reserved' });
    }
    await me(11); assert.equal((await on(H2, 'inpatient_board')).settings.cleaning_minutes, 30); await me(13); assert.equal((await on(ZM, 'inpatient_board')).settings.cleaning_minutes, 60, 'each hospital has its own limits');
    // stays and cleaning, both ways
    await me(13); z = await act(ZM, 'arrive', { id: z.bookings[0].id, order_reviewed: true }); const zs = T.bed(z, WARD, 'سرير 1').stay.id; await me(11); h = await act(H2, 'arrive', { id: h.bookings[0].id, order_reviewed: true }); const hs = T.bed(h, WARD, 'سرير 1').stay.id;
    await assert.rejects(() => act(H2, 'move', { stay_id: zs, bed_id: hb[2].id, reason: 'تجربة' }), /الإقامة غير موجودة/); await assert.rejects(() => act(H2, 'move', { stay_id: hs, bed_id: zb[2].id, reason: 'تجربة' }), /السرير غير موجود/); await me(13); await assert.rejects(() => act(ZM, 'move', { stay_id: hs, bed_id: zb[2].id, reason: 'تجربة' }), /الإقامة غير موجودة/); await assert.rejects(() => act(ZM, 'move', { stay_id: zs, bed_id: hb[2].id, reason: 'تجربة' }), /السرير غير موجود/);
    z = await act(ZM, 'move', { stay_id: zs, bed_id: zb[2].id, reason: 'تجربة' }); const zc = T.bed(z, WARD, 'سرير 1').cleaning.id; await me(11); await assert.rejects(() => act(H2, 'clean', { id: zc, nursing: 'أ', supervision: 'ب' }), /من قبل/); h = await act(H2, 'move', { stay_id: hs, bed_id: hb[2].id, reason: 'تجربة' }); await me(13); await assert.rejects(() => act(ZM, 'clean', { id: T.bed(h, WARD, 'سرير 1').cleaning.id, nursing: 'أ', supervision: 'ب' }), /من قبل/);
    // the database itself: a bed of one hospital with the branch of the other
    await assert.rejects(() => T.query(`insert into inpatient.bookings(branch_id, bed_id, patient_id, arrive_at, until_at, doctor, source, payer, is_test, created_by) values ('${H2}', ${zb[5].id}, '${p2}', now() + interval '3 days', now() + interval '4 days', 'د. تجريبي', 'direct', 'cash', true, '${id(1)}')`), /foreign key/);
    // the clinic branch: refused everywhere, its row says no; and no unit can be added to it
    for (const who of [12, 1]) { await me(who); for (const [f, a] of calls(C2)) await assert.rejects(() => T.rpc(f, a), no, 'clinic: ' + f); } await me(12); assert.deepEqual(await T.rpc('inpatient_branches', {}), []); for (const br of [ZM, H2]) await assert.rejects(() => on(br, 'inpatient_board'), no);
    await assert.rejects(() => T.query(`insert into inpatient.units(branch_id, code, name) values ('${C2}', 'x', 'وحدة')`), /ليس فيه إقامة داخلية/);
    // the switch off again: the hospital closes at once, the other one does not notice
    await T.exec(`update inpatient.settings set inpatient_on = false where branch_id = '${H2}'`); await me(11); await assert.rejects(() => on(H2, 'inpatient_board'), no); await me(13); assert.equal((await on(ZM, 'inpatient_board')).units.length, 6);
  }

  // ── the rules about hours, on a clock we set ──
  db = await boot({ clock: true }); await db.as('gm');
  const bed = async (u, n) => db.bed(await db.board(), u, n), idOf = {};
  await db.at('2026-12-29T08:00'); b = await db.board(); for (const u of b.units) for (const x of u.beds) idOf[u.name + x.name] = x.id;
  const book = (u, n, p, arrive, nights = 1, more = {}) => db.act('book', { ...base, bed_id: idOf[u + n], patient_id: patient(p), arrive, nights, ...more });
  const day = (u, n, p, arrive, leave, more = {}) => db.act('day_case', { ...base, bed_id: idOf[u + n], patient_id: patient(p), procedure: 'إجراء تجريبي', arrive, leave, order_reviewed: true, ...more });
  // missing answers, another branch's patient, the theatre, a time that passed
  for (const [p, re] of [[{ doctor: ' ' }, /الطبيب/], [{ source: 'x' }, /مصدر/], [{ source: 'doctor' }, /اسم مصدر/], [{ payer: '' }, /الدفع/], [{ nights: '0' }, /الليالي/], [{ arrive: '' }, /التاريخ/], [{ arrive: '2026-12-29T07:00' }, /فات/], [{ patient_id: swnwPatient(1) }, /أرشيف/], [{ bed_id: idOf['العملياتغرفة 1'] }, /العمليات/]])
    await assert.rejects(() => book(WARD, 'سرير 1', 1, '2026-12-29T17:00', 1, p), re);
  await assert.rejects(() => db.query(`insert into inpatient.bookings(branch_id, bed_id, patient_id, arrive_at, until_at, doctor, source, payer, is_test, created_by) values ('${ZM}', 1, '${swnwPatient(1)}', now(), now() + interval '1 day', 'د. تجريبي', 'direct', 'cash', true, '${id(1)}')`), /أرشيف هذا الفرع/, 'the database itself refuses a Swnw patient');
  // reserved three hours before, not earlier
  await book(WARD, 'سرير 8', 40, '2026-12-29T17:00', 3);
  await db.at('2026-12-29T13:59'); assert.equal((await bed(WARD, 'سرير 8')).state, 'free');
  await db.at('2026-12-29T14:00'); let x = await bed(WARD, 'سرير 8'); assert.equal(x.state, 'reserved');
  // alert, then the lapse: two hours after the arrival, by itself, in the ward
  await book(ICU, 'سرير 3', 25, '2026-12-29T17:00');
  const st = async () => (await db.board()).bookings.map(k => [k.patient, k.state, !!k.lapses_at]);
  assert.deepEqual((await st()).sort(), [['مريض تجريبي 25', 'waiting', false], ['مريض تجريبي 40', 'waiting', true]]);
  await db.at('2026-12-29T17:30'); assert.deepEqual((await st()).map(k => k[1]), ['late', 'late']);
  await db.at('2026-12-29T18:46'); assert.equal((await st()).find(k => k[0].endsWith('40'))[1], 'soon');
  await db.at('2026-12-29T19:00'); b = await db.board();
  assert.deepEqual(b.bookings.map(k => [k.patient, k.state]), [['مريض تجريبي 25', 'late']], 'intensive care does not lapse'); assert.equal(db.bed(b, WARD, 'سرير 8').state, 'free'); assert.equal(db.bed(b, ICU, 'سرير 3').state, 'reserved');
  assert.equal(b.lapsed[0].patient, 'مريض تجريبي 40'); assert.equal((await db.q(`select status from inpatient.bookings where patient_id = '${patient(40)}'`))[0].status, 'booked', 'worked out on read');
  await assert.rejects(() => db.act('arrive', { id: b.lapsed[0].id, order_reviewed: true }), /انتهى تلقائيًا/);
  assert.equal((await db.q('select inpatient.lapse_due() n'))[0].n, 1, 'a scheduler may record it'); assert.equal((await db.q('select inpatient.lapse_due() n'))[0].n, 0);
  assert.equal((await db.board()).lapsed.length, 1);
  await assert.rejects(() => db.rpc('lapse_due', {}), /does not exist/);
  await book(WARD, 'سرير 8', 41, '2026-12-29T21:00');                       // the bed is free again
  // two bookings on one bed: refused by the function, and by the database when the function is not used
  await assert.rejects(() => book(WARD, 'سرير 8', 42, '2026-12-30T10:00'), /محجوز/); await assert.rejects(() => book(WARD, 'سرير 8', 42, '2026-12-30T22:00'), /محجوز/, 'cleaning and the reserve time are counted');
  await book(WARD, 'سرير 8', 42, '2026-12-31T01:00'); await assert.rejects(() => book(WARD, 'سرير 8', 43, '2026-12-29T19:30'), /محجوز|جاهز/);
  await db.exec('alter table inpatient.bookings disable trigger booking_guard; alter table inpatient.stay_beds disable trigger stay_bed_guard');
  await assert.rejects(() => db.query(`insert into inpatient.bookings(branch_id, bed_id, patient_id, arrive_at, until_at, doctor, source, payer, is_test, created_by) select branch_id, bed_id, patient_id, arrive_at + interval '1 hour', until_at, doctor, source, payer, true, created_by from inpatient.bookings where status = 'booked' and bed_id = ${idOf[WARD + 'سرير 8']} limit 1`), /bookings_no_overlap/);
  await db.exec('alter table inpatient.bookings enable trigger booking_guard; alter table inpatient.stay_beds enable trigger stay_bed_guard');
  // cancelling: a reason and the accounts answer
  const late = (await db.board()).bookings.find(k => k.patient.endsWith(' 25'));
  await assert.rejects(() => db.act('cancel', { id: late.id, accounts_agreed: true }), /سبب/); await assert.rejects(() => db.act('cancel', { id: late.id, reason: 'other', accounts_agreed: true }), /سبب/); await assert.rejects(() => db.act('cancel', { id: late.id, reason: 'patient' }), /حسابات/);
  b = await db.act('cancel', { id: late.id, reason: 'patient', accounts_agreed: true }); assert.equal(db.bed(b, ICU, 'سرير 3').state, 'free'); await assert.rejects(() => db.act('cancel', { id: late.id, reason: 'patient', accounts_agreed: true }), /لم يعد/);
  await assert.rejects(() => db.query(`update inpatient.bookings set status = 'cancelled', closed_at = now() where status = 'booked'`), /check constraint/, 'no cancelling without a reason, whoever writes');
  // arrival, one bed per patient
  await db.at('2026-12-29T20:30'); const k41 = (await db.board()).bookings.find(k => k.patient.endsWith(' 41'));
  await assert.rejects(() => db.act('arrive', { id: k41.id }), /أمر الدخول/);
  b = await db.act('arrive', { id: k41.id, order_reviewed: false, doctor: 'د. تجريبي 2' }); x = db.bed(b, WARD, 'سرير 8'); assert.equal(x.state, 'occupied'); assert.equal(x.stay.order_reviewed, false); assert.equal(x.stay.doctor, 'د. تجريبي 2');
  await assert.rejects(() => db.act('arrive', { id: k41.id, order_reviewed: true }), /من قبل/); await assert.rejects(() => book(WARD, 'سرير 2', 41, '2026-12-30T17:00'), /على سرير الآن/);
  assert.equal((await db.rpc('inpatient_patients', { p_branch: ZM, p_q: 'ZM-P-0041' }))[0].inside, true);
  const y41 = x.stay.id, b8 = idOf[WARD + 'سرير 8'];
  await assert.rejects(() => db.query(`insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values ('${ZM}', '${y41}', ${b8}, public.tnow(), '${id(1)}')`), /./);
  await db.exec('alter table inpatient.stay_beds disable trigger stay_bed_guard');
  await assert.rejects(() => db.query(`insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, ended_at, created_by) values ('${ZM}', '${y41}', ${b8}, public.tnow(), public.tnow() + interval '1 hour', '${id(1)}')`), /stay_beds_no_overlap/);
  await db.exec('alter table inpatient.stay_beds enable trigger stay_bed_guard');
  // moving: a reason, a free bed, the old one goes to cleaning
  await assert.rejects(() => db.act('move', { stay_id: y41, bed_id: idOf[MID + 'سرير 7'] }), /سبب النقل/); await assert.rejects(() => db.act('move', { stay_id: y41, bed_id: b8, reason: 'قرار الطبيب' }), /سريرًا آخر/); await assert.rejects(() => db.act('move', { stay_id: y41, bed_id: idOf['العملياتإفاقة 1'], reason: 'قرار الطبيب' }), /العمليات/);
  await book(MID, 'سرير 6', 50, '2026-12-29T22:00'); await assert.rejects(() => db.act('move', { stay_id: y41, bed_id: idOf[MID + 'سرير 6'], reason: 'قرار الطبيب' }), /محجوز/, 'a reserved bed is not a target');
  b = await db.act('move', { stay_id: y41, bed_id: idOf[MID + 'سرير 7'], reason: 'قرار الطبيب المعالج' }); assert.equal(db.bed(b, MID, 'سرير 7').state, 'occupied'); x = db.bed(b, WARD, 'سرير 8'); assert.equal(x.state, 'cleaning');
  assert.equal(new Date(x.cleaning.due_at) - new Date(x.cleaning.started_at), 3600e3); assert.deepEqual((await db.q(`select move_reason, to_char(started_at at time zone 'Africa/Cairo', 'HH24:MI') t from inpatient.stay_beds where ended_at is null`))[0], { move_reason: 'قرار الطبيب المعالج', t: '20:30' });
  // cleaning: free only after both, by two names; two accounts once setup mode is off
  await db.at('2026-12-29T23:00'); assert.equal((await bed(WARD, 'سرير 8')).state, 'cleaning', 'the hour alone does not free it');
  await assert.rejects(() => book(WARD, 'سرير 8', 51, '2026-12-29T23:10'), /./);
  await assert.rejects(() => db.act('clean', { id: x.cleaning.id }), /اسم/); await assert.rejects(() => db.act('clean', { id: x.cleaning.id, nursing: 'ممرض تجريبي 1', supervision: 'ممرض تجريبي 1' }), /مختلفين/);
  b = await db.act('clean', { id: x.cleaning.id, nursing: 'ممرض تجريبي 1' }); assert.equal(db.bed(b, WARD, 'سرير 8').state, 'cleaning');
  await assert.rejects(() => db.query(`update inpatient.cleanings set ended_at = now()`), /check constraint/, 'whoever writes');
  await db.q('update inpatient.settings set setup_mode = false'); await assert.rejects(() => db.act('clean', { id: x.cleaning.id, supervision: 'مشرف تجريبي 1' }), /حساب شخص آخر/);
  await db.as('owner'); b = await db.act('clean', { id: x.cleaning.id, supervision: 'مشرف تجريبي 1' }); assert.equal(db.bed(b, WARD, 'سرير 8').state, 'free'); await db.q('update inpatient.settings set setup_mode = true'); await db.as('gm');
  await assert.rejects(() => db.act('clean', { id: x.cleaning.id, nursing: 'أي اسم' }), /من قبل/);

  // ── day cases ──
  await db.at('2026-12-30T08:00');
  await assert.rejects(() => day(WARD, 'سرير 1', 10, '2026-12-30T08:00', '2026-12-30T18:01'), /أقصى مدة/); await assert.rejects(() => day(WARD, 'سرير 1', 10, '2026-12-30T08:00', '2026-12-30T07:00'), /بعد الدخول/); await assert.rejects(() => day(WARD, 'سرير 1', 10, '2026-12-30T08:00', '2026-12-30T12:00', { procedure: '' }), /الإجراء/);
  await book(WARD, 'سرير 1', 21, '2026-12-30T21:00');                        // reserved from 18:00, so the bed must be clean by 18:00 and empty by 17:00
  x = await bed(WARD, 'سرير 1'); assert.equal(x.state, 'free'); const cairo = t => new Date(t).toLocaleTimeString('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' });
  assert.equal(cairo(x.last_out), '17:00'); assert.equal(cairo(x.next.reserved_from), '18:00');
  await assert.rejects(() => day(WARD, 'سرير 1', 10, '2026-12-30T08:00', '2026-12-30T17:01'), /آخر موعد للخروج 30\/12 17:00/);
  b = await day(WARD, 'سرير 1', 10, '2026-12-30T08:00', '2026-12-30T17:00'); x = db.bed(b, WARD, 'سرير 1'); assert.equal(x.state, 'occupied'); assert.equal(x.stay.kind, 'day_case'); assert.equal(cairo(x.stay.max_end), '18:00');
  // the setting: clean before the arrival, not before the reserve time
  const lim = { cleaning_minutes: 60, lapse_minutes: 120, reserve_minutes: 180, alert_minutes: 15, day_case_minutes: 600, ready_before: 'arrival' };
  await book(WARD, 'سرير 3', 22, '2026-12-30T18:00'); await assert.rejects(() => day(WARD, 'سرير 3', 11, '2026-12-30T08:00', '2026-12-30T17:00'), /14:00/);
  await db.act('limits', lim); b = await day(WARD, 'سرير 3', 11, '2026-12-30T08:00', '2026-12-30T17:00'); assert.equal(db.bed(b, WARD, 'سرير 3').state, 'occupied');
  await db.act('limits', { ...lim, ready_before: 'reserved' });
  // a later day case is a booking, on any unit, and lapses only in the ward
  b = await day('الطوارئ', 'سرير 1', 12, '2026-12-30T12:00', '2026-12-30T22:00'); assert.equal(b.bookings.find(k => k.patient.endsWith(' 12')).kind, 'day_case');
  await db.at('2026-12-30T14:00'); b = await db.act('arrive', { id: b.bookings.find(k => k.patient.endsWith(' 12')).id, order_reviewed: true }); assert.equal(cairo(db.bed(b, 'الطوارئ', 'سرير 1').stay.expected_end), '22:00');
  await assert.rejects(() => db.query(`update inpatient.stays set expected_end = started_at + interval '11 hours' where kind = 'day_case'`), /أطول من الحد/);
  // the patient stayed over his time: the bed is still his, and the next booking cannot come in
  await db.at('2026-12-30T21:00'); const k21 = (await db.board()).bookings.find(k => k.patient.endsWith(' 21')); assert.equal((await bed(WARD, 'سرير 1')).state, 'occupied'); await assert.rejects(() => db.act('arrive', { id: k21.id, order_reviewed: true }), /مشغول/);
  // the discharge step's own door: closed to clients, the bed goes to cleaning
  await db.q(`select inpatient.leave_bed('${(await bed(WARD, 'سرير 1')).stay.id}', '${id(1)}')`); x = await bed(WARD, 'سرير 1'); assert.equal(x.state, 'cleaning'); assert.equal(x.cleaning.cause, 'left'); await assert.rejects(() => db.act('arrive', { id: k21.id, order_reviewed: true }), /التنظيف/);
  await db.act('clean', { id: x.cleaning.id, nursing: 'ممرض تجريبي 1', supervision: 'مشرف تجريبي 1' }); b = await db.act('arrive', { id: k21.id, order_reviewed: true }); assert.equal(db.bed(b, WARD, 'سرير 1').stay.patient, 'مريض تجريبي 21');

  // ── setup ──
  await assert.rejects(() => db.act('bed_add', { unit_id: b.units[3].id, name: 'حضانة 1' }), /بنفس الاسم/); await assert.rejects(() => db.act('bed_add', { unit_id: b.units[0].id, name: 'سرير 13', kind: 'capsule' }), /نوع/);
  b = await db.act('bed_add', { unit_id: b.units[3].id, name: 'حضانة 9', kind: 'capsule', room: 'غرفة الحضانات' }); x = db.bed(b, 'الحضانات', 'حضانة 9'); assert.equal(x.room, 'غرفة الحضانات');
  await assert.rejects(() => db.act('bed_edit', { bed_id: x.id, name: 'حضانة 9', active: false }), /سبب الإيقاف/);
  b = await db.act('bed_edit', { bed_id: x.id, name: 'حضانة تسعة', active: false, stop_reason: 'maintenance' }); x = db.bed(b, 'الحضانات', 'حضانة تسعة'); assert.equal(x.state, 'stopped'); assert.equal(x.kind, 'capsule');
  await assert.rejects(() => db.act('book', { ...base, bed_id: x.id, patient_id: patient(55), arrive: '2026-12-31T10:00', nights: 1 }), /متوقف/);
  await assert.rejects(() => db.act('bed_edit', { bed_id: idOf[WARD + 'سرير 1'], name: 'سرير 1', active: false, stop_reason: 'maintenance' }), /لا يمكن إيقاف/); await assert.rejects(() => db.query(`update inpatient.beds set active = false, stop_reason = 'other' where id = ${idOf[WARD + 'سرير 1']}`), /لا يمكن إيقاف/);
  b = await db.act('unit_add', { name: 'وحدة تجريبية' }); assert.equal(b.units.at(-1).name, 'العمليات'); await assert.rejects(() => db.act('unit_add', { name: 'وحدة تجريبية' }), /بنفس الاسم/);
  await assert.rejects(() => db.act('limits', { ...lim, alert_minutes: 200 }), /التنبيه/); await assert.rejects(() => db.act('limits', { ...lim, cleaning_minutes: 1 }), /خارج الحد/);
  b = await db.act('limits', { ...lim, setup_mode: false }); assert.equal(b.setup_mode, true, 'no action turns setup mode off'); assert.equal((await db.q(`select count(*)::int n from inpatient.bookings where not is_test`))[0].n, 0);
  await assert.rejects(() => db.act('whatever', {}), /./);
  const log = await db.rpc('inpatient_log', { p_branch: ZM }); assert(log.length > 5 && log[0].by === 'موظف تجريبي 2' && log.some(l => l.action === 'limits' && l.before.ready_before === 'reserved'));
  // never a phone number or an amount in any answer
  const all = JSON.stringify([await db.board(), log]); assert(!/0100000|phone|amount|price/.test(all));
  // the rollback refuses to drop a real booking
  await db.q(`update inpatient.stays set is_test = false`); await assert.rejects(() => db.exec(RB), /حقيقية/); await db.exec('rollback');

  // ── the live dry-run: the same two bodies, and it runs here with invented rows ──
  const LIVE = fs.readFileSync('tests/zamzam-bed-board-live-rollback.sql', 'utf8');
  assert.equal(cut(LIVE, 'body', 'body'), cut(MIG, 'body', 'body'), 'the live dry-run carries the exact migration body'); assert.equal(cut(LIVE, 'rollback', 'rollback'), cut(RB, 'rollback', 'rollback')); assert.match(LIVE.trim(), /rollback;$/);
  assert(!/^\s*commit\s*;/mi.test(LIVE.replace(/--[^\n]*/g, '')));
  db = await boot({ migrate: false }); await db.exec(`create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    alter table public.admins add column email text; alter table public.patients add column age int, add column created_by uuid, alter column id set default gen_random_uuid()`);
  const out = (await db.exec(LIVE.replace(/request\.jwt\.claim\.sub/g, 'test.uid'))).filter(r => r.rows && r.rows.length && 'result' in r.rows[0]).pop().rows;
  assert.deepEqual(out.filter(r => r.result !== 'PASS'), []); assert(out.length >= 14, 'rows ' + out.length);
  assert.equal((await db.q(`select to_regnamespace('inpatient') n`))[0].n, null, 'nothing is kept');
  console.log('zamzam-bed-board-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
