// ci:fast
// «التزام المريض بالروشتة» end to end: the REAL doctor-day.js, patient-rx-adherence.js, patient-rx-form.js, render-patients.js and db.js in jsdom on the REAL
// migrations (parts A, B, C) on PGlite, as today's case doctor under RLS. Every new button is pressed. FORM_OUT=<file> also writes the screens. Invented data only.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const { makeAdherence, U, P, ACC, id, read, RB, MIG } = require('./helpers/rx-adherence-db.cjs');
const wait = ms => new Promise(r => setTimeout(r, ms)), shots = {}, AP = id('7', 1);
(async () => {
  const h = await makeAdherence(), { db, root, at, q } = h, ctl = { user: U.today, broken: null, calls: [] }, real = require('./helpers/rx-client.cjs')(h, ctl);
  const admin = async u => { await root(); return (await q('select id, role from public.admins where user_id=$1', [u]))[0]; }, doc = await admin(U.today);
  const lines = [{ id: id('1', 1), kind: 'drug', name: 'Demo Drug A 500 mg', dose: 'قرص واحد', freq: 'd2', days: 5, start: '2026-12-22', times: ['08:00', '20:00'] }, { id: id('1', 2), kind: 'drug', name: 'Demo Drug C 20 mg', dose: 'قرص واحد', freq: 'd1', days: 7, start: '2026-12-23', times: ['09:00'] },
    { id: id('1', 3), kind: 'exercise', name: 'تمرين تجريبي أ', how: '3 مجموعات', freq: 'd2', days: 5 }];
  let cur = P.one, broken = 0;
  const client = { ...real, rpc: (n, a) => n === 'doctor_day' ? Promise.resolve({ data: a.p_action === 'patient' ? { appointment_id: AP, archive_patient_id: cur, patient: 'تجربة', full_name: 'مريض تجربة', file_no: 'P-1', allergies: 'دواء تجريبي د', chronic: [], visits: [{ day: '2026-12-22', service: 'كشف', doctor: 'طبيب تجربة' }], note: null }
      : { day: '2026-12-25', linked: true, doctor: 'طبيب تجربة', rows: [{ appointment_id: AP, time: '14:00', patient: 'تجربة', file_no: 'P-1', service: 'متابعة', state: 'in_visit', paid: true, triage: 'none' }], totals: { booked: 0, waiting: 0, in_visit: 1, done: 0, no_show: 0 } } })
    : n === 'rx_adherence' && broken ? (broken--, Promise.resolve({ data: null, error: { message: 'انقطع' } })) : real.rpc(n, a) };
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="v"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://example.test' }), w = dom.window, d = w.document, errs = [], toasts = [], loaded = {};
  w.addEventListener('error', e => errs.push(e.message)); w.addEventListener('unhandledrejection', e => errs.push(String(e.reason)));
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k || '']) }; w.SSMPDAuth = { currentAdmin: { ...doc, active: true } };
  w.SSMPD_CONFIG = { supabase: { url: 'https://example.test', anonKey: 'x' } }; w.supabase = { createClient: () => client };
  w.SSMPDLazy = { css: async () => {}, script: async l => { for (const f of l) { const k = f.split('?')[0]; if (!loaded[k]) { loaded[k] = 1; w.eval(read(k)); } } } };
  for (const f of ['roles.js', 'db.js', 'patients/render-patients.js', 'management/doctor-day.js']) w.eval(read('assets/js/' + f));
  const until = async (f, why) => { for (let i = 0; i < 300; i++) { const r = f(); if (r) return r; await wait(10); } throw Error('waited for: ' + why + ' ' + errs + JSON.stringify(toasts.slice(-1)) + d.body.textContent.slice(-300)); };
  const $ = s => d.querySelector(s), box = () => $('[data-dd-adherence]'), nums = el => [...el.querySelectorAll('.rxa-chips span')].map(x => +x.textContent.match(/\d+/)[0]), full = () => $('.rxf.rxa');
  const DD = w.SSMPDDoctorDay; assert.ok(DD, 'module'); DD.render($('#v')); (await until(() => $('[data-dd-card]'), 'card'));
  const sheet = async () => { const x = $('[data-dd-close]'); if (x) x.click(); $('[data-dd-card]').click(); await until(() => $('[data-dd-note]'), 'sheet'); await wait(80); };

  // nothing followed → the sheet looks as before
  await at('2026-12-22 14:00'); await sheet(); assert.equal(box().hidden, true); assert.equal(box().textContent, '');
  await h.as(U.today); const rx = (await q(`insert into public.patient_prescriptions(patient_id, created_by, report_date, doctor_name, lines) values ($1,$2,'2026-12-22','طبيب تجربة',$3) returning id`, [P.one, doc.id, JSON.stringify(lines)]))[0].id;
  await sheet(); assert.match(box().textContent, /لم يحن موعد أي جرعة بعد/); assert.equal($('[data-rxa-days]'), null); assert.ok(!/NaN|undefined|null/.test(box().textContent));

  await root(); const it = Object.fromEntries((await q('select id, name from public.patient_rx_items where prescription_id=$1', [rx])).map(x => [x.name.split(' ')[2] || x.name, x.id]));
  const A = it.A, C = it.C, E = Object.entries(it).find(([k]) => !['A', 'C'].includes(k))[1];
  const rec = async (t, i, key, st = 'taken') => { await at(t); await root(); await db.exec('set role service_role'); await q('select public.patient_portal_rx_record($1,$2,$3,$4,$5)', [ACC.self, 'rx', i, key, st]); await root(); };
  await rec('2026-12-22 21:00', A, '2026-12-22T20:00'); await rec('2026-12-23 21:00', A, '2026-12-23T08:00'); await rec('2026-12-23 21:00', A, '2026-12-23T20:00', 'missed'); await rec('2026-12-23 21:00', E, '2026-12-23#1');
  await rec('2026-12-24 12:00', A, '2026-12-24T08:00'); await rec('2026-12-24 12:00', C, '2026-12-24T09:00'); await rec('2026-12-24 12:00', E, '2026-12-24#1'); await rec('2026-12-24 12:00', E, '2026-12-24#2'); await rec('2026-12-25 13:00', A, '2026-12-25T08:00');
  await at('2026-12-25 14:00');

  // the box: right after the allergy, before the visits; three separate counts
  await sheet(); await until(() => box().querySelector('.rxa-chips'), 'counts'); assert.deepEqual(nums(box()), [5, 1, 3]); assert.match(box().textContent, /آخر روشتة كتبتَها22\/12\/2026.*56%.*أُخذت 5 من 9 جرعة.*التمارين: تم 3 من 4/);
  assert.ok($('[data-dd-allergy]').compareDocumentPosition(box()) & 4); assert.equal(box().nextElementSibling.querySelector('h3').textContent, 'آخر الزيارات'); assert.match(box().querySelector('.rxf-how').textContent, /ولا تثبت أنه لم يأخذ الجرعة/);
  shots.box = $('.dd-sheet').outerHTML;

  // «عرض الأيام»: day by day, then edit from there
  box().querySelector('[data-rxa-days]').click(); await until(() => full() && full().querySelector('.rxa-day'), 'days'); const t = full().textContent;
  assert.match(t, /روشتة 22\/12\/2026، طبيب تجربة\. حتى الآن: 9 جرعات حان وقتها من 17، ونسبة الالتزام 56%/); assert.deepEqual([...full().querySelectorAll('.rxa-day summary')].map(x => x.textContent), ['الجمعة 25/121 لم تُسجَّل', 'الخميس 24/121 لم تُسجَّل', 'الأربعاء 23/122 لم تُسجَّل', 'الثلاثاء 22/12']);
  const day = i => [...full().querySelectorAll('.rxa-day')[i].querySelectorAll(':scope > div')].map(x => x.textContent); assert.deepEqual(day(2), ['8:00 صباحًاDemo Drug A 500 mgأُخذت', '9:00 صباحًاDemo Drug C 20 mgلم تُسجَّل', '8:00 مساءًDemo Drug A 500 mgلم تؤخذ', 'تمرينتمرين تجريبي أ (1)تم', 'تمرينتمرين تجريبي أ (2)لم يُسجَّل']);
  shots.days = $('.rxf-back').outerHTML;
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); assert.equal(full(), null); assert.ok($('[data-dd-sheet]'), 'Esc closes the top screen only');
  box().querySelector('[data-rxa-days]').click(); await until(() => full(), 'again'); $('[data-rxa-x]').click(); assert.equal(full(), null);
  box().querySelector('[data-rxa-days]').click(); await until(() => $('[data-rxa-edit]'), 'edit'); $('[data-rxa-edit]').click(); await until(() => $('#rx-save'), 'the prescription form'); assert.match($('#rx-save').closest('.rxf').textContent, /تعديل الروشتة/);
  // stop a medicine there → the counts behind are read again
  const stop = [...d.querySelectorAll('.rxf button')].find(b => b.textContent.trim() === 'إيقاف الدواء' || b.textContent.trim() === 'إيقاف'); assert.ok(stop, 'stop button'); stop.click();
  const go = await until(() => [...d.querySelectorAll('.rxf button')].find(b => b.textContent.trim() === 'إيقاف الدواء' && b !== stop), 'stop sheet'); const before = ctl.calls.filter(x => x === 'rpc rx_adherence').length; go.click();
  await until(() => ctl.calls.some(x => x === 'update patient_prescriptions'), 'saved'); await wait(150);
  await root(); assert.equal((await q(`select count(*)::int n from public.patient_rx_items where prescription_id=$1 and ended_reason='stopped'`, [rx]))[0].n, 1);
  [...d.querySelectorAll('.rxf-back')].reverse().forEach(b => b.querySelector('[data-rxf-x],[data-rxa-x]').click()); await wait(50); d.querySelectorAll('.rxf-back').forEach(b => b.querySelector('[data-rxf-x],[data-rxa-x]').click()); assert.equal($('.rxf-back'), null);
  assert.ok(ctl.calls.filter(x => x === 'rpc rx_adherence').length > before, 'counts read again after the edit');

  // cannot record → said, instead of zeros; a lost connection → retry; an old server → nothing
  await root(); await db.exec(`update public.patient_portal_visibility set portal_status='hidden'`); await sheet(); assert.match(box().textContent, /مخفية عن المريض/); assert.ok(box().querySelector('.rxa-chips'), 'what was recorded stays'); assert.equal(box().querySelector('.rxa-pct'), null, 'no percentage when he cannot record');
  await root(); await db.exec(`update public.patient_accounts set activation_completed_at=null; delete from public.patient_rx_dose_records`); await sheet(); assert.match(box().textContent, /ليس له حساب مفعَّل/); assert.equal(box().querySelector('.rxa-chips'), null); assert.ok(!/%/.test(box().textContent)); shots.noaccount = $('.dd-sheet').outerHTML;
  broken = 1; await sheet(); assert.match(box().textContent, /تعذّر تحميل الالتزام/); box().querySelector('[data-rxa-again]').click(); await until(() => /ليس له حساب/.test(box().textContent), 'retry');
  broken = 1; box().querySelector('[data-rxa-days]').click(); await until(() => full() && full().querySelector('[data-rxa-again]'), 'full retry'); full().querySelector('[data-rxa-again]').click(); await until(() => full().querySelector('.rxa-day'), 'loaded'); assert.ok(!/%/.test(full().textContent), 'no 0% above the no-account warning'); $('[data-rxa-x]').click();
  await root(); await db.exec(read(RB)); await sheet(); assert.equal(box().hidden, true, 'the server has no rx_adherence yet'); await root(); await db.exec(read(MIG));

  // not his patient any more: refused by the server, no edit button
  await root(); await db.exec('delete from public.today_case'); w.SSMPDRxAdherence.open({ id: P.one }, { rx }); await until(() => /لا يمكنك عرض جرعات/.test(full().textContent), 'refused'); assert.equal($('[data-rxa-edit]'), null); $('[data-rxa-x]').click();
  assert.deepEqual(errs, []); if (process.env.FORM_OUT) fs.writeFileSync(process.env.FORM_OUT, JSON.stringify({ ...shots, ddcss: $('#dd-style').textContent }));
  console.log('rx-adherence-ui: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
