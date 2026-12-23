// ci:fast
// The box a doctor sees at a follow-up visit (owner 2026-12-23): his OWN latest prescription, its medicines and one percentage without a tap; one line when another doctor
// wrote a newer one; the reason in place of the percentage when the patient has no portal account; else an old visit's medicines, view only. REAL doctor-day.js,
// patient-rx-adherence.js and db.js on the REAL migrations (PGlite, RLS, today's case doctor). FORM_OUT=<file> writes the screens. Invented data only.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const { makeAdherence, U, P, ACC, id, read } = require('./helpers/rx-adherence-db.cjs');
const wait = ms => new Promise(r => setTimeout(r, ms)), shots = {}, AP = id('7', 1);
(async () => {
  const h = await makeAdherence(), { db, root, at, q } = h, ctl = { user: U.today, broken: null, calls: [] }, real = require('./helpers/rx-client.cjs')(h, ctl);
  await root(); const doc = (await q('select id, role from public.admins where user_id=$1', [U.today]))[0], other = (await q('select id from public.admins where user_id=$1', [U.arch]))[0].id;
  const client = { ...real, rpc: (n, a) => n === 'doctor_day' ? Promise.resolve({ data: a.p_action === 'patient' ? { appointment_id: AP, archive_patient_id: P.one, patient: 'مريض تجريبي', full_name: 'مريض تجريبي', file_no: 'P-0000-000000', chronic: [], visits: [{ day: '08/12/2026', service: 'كشف', doctor: 'د. طبيب تجريبي (أ)' }], note: null }
    : { day: '2026-12-22', linked: true, doctor: 'طبيب تجريبي (أ)', rows: [{ appointment_id: AP, time: '18:30', patient: 'مريض تجريبي', file_no: 'P-0000-000000', service: 'إعادة كشف', state: 'in_visit', paid: true, triage: 'none' }], totals: {} } }) : real.rpc(n, a) };
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="v"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://example.test' }), w = dom.window, d = w.document, errs = [], loaded = {};
  w.addEventListener('error', e => errs.push(e.message)); w.addEventListener('unhandledrejection', e => errs.push(String(e.reason)));
  w.SSMPDToast = { show: (m, k) => { if (k === 'error') errs.push(m); } }; w.SSMPDAuth = { currentAdmin: { ...doc, active: true } }; w.SSMPD_CONFIG = { supabase: { url: 'https://example.test', anonKey: 'x' } }; w.supabase = { createClient: () => client };
  w.SSMPDLazy = { css: async () => {}, script: async l => { for (const f of l) { const k = f.split('?')[0]; if (!loaded[k]) { loaded[k] = 1; w.eval(read(k)); } } } };
  for (const f of ['roles.js', 'db.js', 'patients/render-patients.js', 'management/doctor-day.js']) w.eval(read('assets/js/' + f));
  const until = async (f, why) => { for (let i = 0; i < 300; i++) { const r = f(); if (r) return r; await wait(10); } throw Error('waited for: ' + why + ' ' + errs); };
  const $ = s => d.querySelector(s), box = () => $('[data-dd-adherence]'), full = () => $('.rxf.rxa'), txt = () => box().textContent, names = el => [...el.querySelectorAll('.rxa-meds b')].map(x => x.textContent);
  w.SSMPDDoctorDay.render($('#v')); await until(() => $('[data-dd-card]'), 'card');
  const sheet = async () => { const x = $('[data-dd-close]'); if (x) x.click(); $('[data-dd-card]').click(); await until(() => $('[data-dd-note]'), 'sheet'); await wait(120); assert.ok(!/NaN|undefined|null/.test(txt()), txt()); };
  const add = async (by, day, name, lines, text) => { await root(); return (await q(`insert into public.patient_prescriptions(patient_id, created_by, report_date, doctor_name, lines, rx_text) values ($1,$2,$3,$4,$5,$6) returning id`, [P.one, by, day, name, JSON.stringify(lines || []), text || null]))[0].id; };
  const L = (n, name, dose, freq, days, start, times, x) => ({ id: id('1', n), kind: 'drug', name, dose, freq, days, start, times, ...x });
  const record = async (rx, taken, missed) => { await root(); await db.exec('begin'); const all = await q(`select i.id, x.dose_key k, x.at from public.patient_rx_items i, lateral public.rx_item_doses(i.id) x where i.prescription_id=$1 and x.at <= public.rx_now() order by x.at, i.id`, [rx]);
    for (const [i, x] of all.slice(0, taken + missed).entries()) await q(`insert into public.patient_rx_dose_records(item_id, dose_key, scheduled_at, status) values ($1,$2,$3,$4)`, [x.id, x.k, x.at, i < taken ? 'taken' : 'missed']); await db.exec('commit'); return all.length; };

  // 4. only an old visit's medicines (another doctor's): the visit's doctor, the names, the percentage; nothing to edit
  await at('2026-12-08 12:00'); await root(); const v = (await q(`insert into public.patient_visits(patient_id, doctor_name, visit_date) values ($1,'طبيب تجريبي (ج)','2026-12-08') returning id`, [P.one]))[0].id;
  const m = (await q(`insert into public.patient_visit_medications(visit_id, medicine_name, strength, frequency_hours, duration_days, start_date, start_time) values ($1,'دواء تجريبي (د)','10 مجم',12,7,'2026-12-09','08:00') returning id`, [v]))[0].id;
  await at('2026-12-22 18:30'); await root(); const vd = await q('select at from public.visit_medication_doses($1) order by at', [m]); assert.equal(vd.length, 14);
  for (const x of vd.slice(0, 11)) await q(`insert into public.patient_medication_dose_completions(medication_id, scheduled_key, scheduled_date, scheduled_time, status) values ($1, to_char($2::timestamp,'YYYY-MM-DD"T"HH24:MI'), $2::timestamp::date, $2::timestamp::time, 'taken')`, [m, x.at]);
  await sheet(); await until(() => box().querySelector('.rxa-pct'), 'visit'); assert.match(txt(), /أدوية زيارة سابقة08\/12\/2026طبيب الزيارة: د\. طبيب تجريبي \(ج\)79%نسبة الالتزام بأدوية الزيارةأُخذت 11 من 14/); assert.deepEqual(names(box()), ['دواء تجريبي (د) 10 مجم']);
  box().querySelector('[data-rxa-days]').click(); await until(() => full() && full().querySelector('.rxa-day'), 'days'); assert.equal($('[data-rxa-edit]'), null); $('[data-rxa-x]').click(); assert.equal(full(), null); shots['4-old-visit'] = $('.dd-sheet').outerHTML;

  // 1. his own: the medicines as he wrote them, a stopped one marked, one percentage; the visit steps back
  await at('2026-12-08 12:00'); await h.as(U.today);
  const lines = [L(1, 'دواء تجريبي (أ) 500 مجم', 'قرص واحد', 'd2', 7, '2026-12-09', ['08:00', '20:00']), L(2, 'دواء تجريبي (ب) 20 مجم', 'كبسولة واحدة', 'd1', 10, '2026-12-09', ['09:00']), L(3, 'دواء تجريبي (ج)', 'قرص واحد', 'h8', 5, '2026-12-09', ['06:00'])];
  const mine = await add(doc.id, '2026-12-08', 'طبيب تجريبي (أ)', lines); await at('2026-12-10 22:30'); await h.as(U.today); lines[2].stopped = true;
  await q('update public.patient_prescriptions set lines=$2 where id=$1', [mine, JSON.stringify(lines)]); await at('2026-12-22 18:30'); assert.equal(await record(mine, 22, 2), 30);
  await sheet(); await until(() => box().querySelector('.rxa-pct'), 'own'); assert.match(txt(), /^آخر روشتة كتبتَها08\/12\/202673%نسبة الالتزام بالروشتةأُخذت 22 من 30 جرعة حان وقتهاأُخذت 22سجّل أنها لم تؤخذ 2لم تُسجَّل 6/);
  assert.deepEqual(names(box()), lines.map(x => x.name)); assert.match(txt(), /قرص واحد، مرتان يوميًا، لمدة 7 أيام/); assert.equal(box().querySelector('.off i').textContent, 'أُوقف 10/12/2026'); assert.equal(box().querySelectorAll('.off').length, 1); assert.equal($('[data-rxa-other]'), null);
  assert.equal(box().querySelector('.rxf-how').open, false); shots['1-own'] = $('.dd-sheet').outerHTML; box().querySelector('.rxf-how').open = true; shots['1b-own-how'] = $('.dd-sheet').outerHTML;
  box().querySelector('[data-rxa-days]').click(); await until(() => $('[data-rxa-edit]'), 'his own can be edited'); $('[data-rxa-x]').click();

  // the same words as the prescription form
  await w.SSMPDLazy.script(['assets/js/patients/patient-rx-form.js']); for (const f of ['d1', 'd2', 'd3', 'h12', 'h8', 'h6', 'prn', '']) for (const n of [0, 1, 2, 7, 10, 11, 60]) { const x = { dose: 'قرص', how: '', freq: f, days: n || '', note: 'بعد الأكل' }; assert.equal(w.SSMPDRxAdherence.use(x), w.SSMPDRxForm.use(x)); }

  // 2. another doctor wrote a newer one: one line on top, his own stays; «فتحها» lists it, view only, ✕ closes
  await at('2026-12-15 12:00'); const b = await add(other, '2026-12-15', 'طبيب تجريبي (ب)', [L(4, 'دواء تجريبي (هـ)', 'قرص واحد', 'd1', 5, '2026-12-16', ['09:00'])]); await at('2026-12-22 18:30'); await sheet(); await until(() => $('[data-rxa-other]'), 'newer');
  assert.match(txt(), /^توجد روشتة أحدث لطبيب آخرد\. طبيب تجريبي \(ب\)، 15\/12\/2026فتحهاآخر روشتة كتبتَها08\/12\/202673%/); shots['2-newer-other'] = $('.dd-sheet').outerHTML;
  $('[data-rxa-other]').click(); await until(() => full() && full().querySelector('.rxa-day'), 'the other one'); assert.deepEqual(names(full()), ['دواء تجريبي (هـ)']); assert.match(full().textContent, /روشتة 15\/12\/2026/); assert.equal($('[data-rxa-edit]'), null); shots.other = $('.rxf-back').outerHTML; $('[data-rxa-x]').click(); assert.equal(full(), null);
  // … and when it is old free text: its text, no percentage. Without a known author it is not called another doctor's.
  await root(); await q('delete from public.patient_prescriptions where id=$1', [b]); const t = await add(null, '2026-12-16', '', [], 'نص <b>تجريبي</b> قديم'); await sheet(); await until(() => $('[data-rxa-other]'), 'text one'); assert.match(txt(), /^توجد روشتة أحدث16\/12\/2026/);
  $('[data-rxa-other]').click(); await until(() => full() && /لا توجد في هذه الروشتة جرعات تُتابَع/.test(full().textContent), 'text'); assert.equal(full().querySelector('.rxa-txt').textContent, 'نص <b>تجريبي</b> قديم'); assert.ok(!/%/.test(full().textContent)); $('[data-rxa-x]').click(); await root(); await q('delete from public.patient_prescriptions where id=$1', [t]);

  // written during this very visit: nothing due yet, so the previous one stays in view and the new one is mentioned
  await h.as(U.today); const now = await add(doc.id, '2026-12-22', 'طبيب تجريبي (أ)', [L(5, 'دواء تجريبي (و)', 'قرص واحد', 'd1', 5, '2026-12-23', ['09:00'])]); await sheet(); await until(() => box().querySelector('.rxa-pct'), 'previous'); assert.match(txt(), /^روشتتك السابقة08\/12\/2026لك روشتة أحدث بتاريخ 22\/12\/2026، وليست فيها جرعات حان وقتها\.73%/); await root(); await q('delete from public.patient_prescriptions where id=$1', [now]);

  // 3. no portal account: the reason, no percentage, the medicines stay
  await root(); await db.exec('update public.patient_accounts set activation_completed_at=null; delete from public.patient_rx_dose_records'); await sheet(); await until(() => /لا توجد نسبة التزام: المريض ليس له حساب مفعَّل في البوابة/.test(txt()), 'no account'); assert.ok(!/%/.test(txt().split('كيف؟')[0])); assert.equal(names(box()).length, 3); shots['3-no-account'] = $('.dd-sheet').outerHTML;

  // no author on record is nobody's own; another doctor's alone → named, with its percentage
  await root(); await db.exec(`alter table public.patient_prescriptions disable trigger user`); await q('update public.patient_prescriptions set created_by=$2 where id=$1', [mine, other]); await db.exec(`alter table public.patient_prescriptions enable trigger user; update public.patient_accounts set activation_completed_at=now()`);
  await sheet(); await until(() => box().querySelector('.rxa-pct'), 'another doctor alone'); assert.match(txt(), /^آخر روشتة08\/12\/2026الطبيب: د\. طبيب تجريبي \(أ\)0%/); assert.equal(names(box()).length, 3);
  assert.deepEqual(errs, []); if (process.env.FORM_OUT) fs.writeFileSync(process.env.FORM_OUT, JSON.stringify({ ...shots, ddcss: $('#dd-style').textContent }));
  console.log('rx-followup-box-ui: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
