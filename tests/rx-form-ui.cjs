// ci:fast
// The doctor's prescription form end to end: the REAL render-patients.js + db.js + patient-rx-form.js in jsdom, talking to the REAL migrations (parts A and B) on PGlite
// as today's case doctor under RLS. Every button is pressed. FORM_OUT=<file> also writes the screens for screenshots (invented data only).
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const { makeForm, U, P, id, read, MIG, WS } = require('./helpers/rx-form-db.cjs');
const wait = ms => new Promise(r => setTimeout(r, ms)), shots = {};
(async () => {
  const h = await makeForm(), { db, root, as, at, q } = h;
  await db.exec(`insert into public.patient_medical_profile values ('${P.one}','[{"name":"drug_allergies","has":true,"medication":"دواء تجريبي د"}]');
    insert into public.patient_nutrition_visits(patient_id, visit_date, template_name_snapshot, meals) values ('${P.one}','2026-12-15','خطة تغذية تجريبية','[{"id":"m1","name":"الفطور","ingredients":["صنف تجريبي 1","صنف تجريبي 2"]}]');
    update public.patients set full_name='مريض تجربة' where id='${P.one}'`);
  const admin = async u => { await root(); return (await q(`select id, role from public.admins where user_id=$1`, [u]))[0]; };

  // ---- a supabase client that runs on PGlite as the signed-in user
  let user = U.today, broken = null, chain = Promise.resolve(); const calls = [];
  const run = (label, fn) => (chain = chain.then(async () => {
    calls.push(label); if (broken) return { data: null, error: { message: broken } };
    try { await as(user); return { data: JSON.parse(JSON.stringify((await fn()).rows)), error: null }; } catch (e) { return { data: null, error: { message: e.message, code: e.code } }; } }));
  const val = v => v !== null && typeof v === 'object' ? JSON.stringify(v) : v;
  const client = {
    rpc: (n, a) => run('rpc ' + n, () => db.query(`select public.${n}(${Object.keys(a).map((k, i) => k + ' => $' + (i + 1)).join(',')}) v`, Object.values(a))).then(r => { if (r.error && /does not exist/.test(r.error.message)) r.error = { code: 'PGRST202', message: 'Could not find the function public.' + n }; return r.error ? r : { data: r.data[0].v, error: null }; }),
    from: t => { const s = { w: [], one: false }; const o = new Proxy({}, { get: (_, k) => {
      if (k === 'then') return (f, g) => run((s.op || 'select') + ' ' + t, () => {
        const args = [], p = v => { args.push(val(v)); return '$' + args.length; }; const ks = s.row && Object.keys(s.row);
        const set = s.op === 'insert' ? `insert into public.${t}(${ks}) values (${ks.map(x => p(s.row[x]))})` : s.op === 'update' ? `update public.${t} set ${ks.map(x => x + '=' + p(s.row[x]))}` : `select * from public.${t}`;
        const wh = s.w.length ? ' where ' + s.w.map(([a, b]) => `${a}=${p(b)}`).join(' and ') : ''; return db.query(set + wh + (s.op ? ' returning *, report_date::text' : ''), args); }).then(r => !r.error && s.one ? { data: r.data[0], error: r.data[0] ? null : { message: 'no rows' } } : r).then(f, g);
      return (...a) => { if (k === 'insert' || k === 'update') { s.op = k; s.row = JSON.parse(JSON.stringify(a[0])); } else if (k === 'eq') s.w.push(a); else if (k === 'single') s.one = true; return o; }; } }); return o; },
    auth: { onAuthStateChange: () => ({ data: { subscription: {} } }), getSession: async () => ({ data: { session: null } }) } };

  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="root"></div></body></html>', { runScripts: 'outside-only', url: 'https://example.test' }), w = dom.window, d = w.document, toasts = [], errs = [], opened = [];
  w.addEventListener('error', e => errs.push(e.message)); w.addEventListener('unhandledrejection', e => errs.push(String(e.reason)));
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k || '']) }; w.SSMPDAuth = { currentAdmin: { ...(await admin(U.today)), active: true, has_archive_view_only: true } };
  w.SSMPD_CONFIG = { supabase: { url: 'https://example.test', anonKey: 'x' }, url: 'https://example.test', anonKey: 'x' }; w.supabase = { createClient: () => client };
  w.open = () => { const o = { html: '', document: { open() {}, close() {}, images: [], write(x) { o.html += x; } }, focus() {}, print() { o.printed = true; }, addEventListener() {}, setTimeout: w.setTimeout.bind(w) }; opened.push(o); return o; };
  let lazyFail = false; const loaded = {};
  w.SSMPDLazy = { css: async () => {}, script: async l => { if (lazyFail) throw Error('ملف الشاشة لم يُحمَّل'); for (const f of l) { const k = f.split('?')[0]; if (!loaded[k]) { loaded[k] = 1; w.eval(read(k)); } } } };
  w.eval(read('assets/js/roles.js')); w.eval(read('assets/js/db.js')); w.eval(read('assets/js/patients/render-patients.js'));
  const F = w.SSMPDRenderPatients.clinicalForms, patient = { id: P.one, full_name: 'مريض تجربة' };
  const $ = s => d.querySelector('.rxf ' + s), $$ = s => [...d.querySelectorAll('.rxf ' + s)], text = () => ($('.rxf-body') || {}).textContent || '';
  const until = async (f, why) => { for (let i = 0; i < 300; i++) { if (f()) return; await wait(10); } throw Error('waited for: ' + why + '\n' + text().slice(0, 400) + JSON.stringify(toasts.slice(-2)) + errs); };
  const type = (el, v) => { assert.ok(el, 'field'); el.value = v; el.dispatchEvent(new w.Event(el.tagName === 'SELECT' ? 'change' : 'input', { bubbles: true })); };
  const btn = (t, box) => { const b = [...(box || d.querySelector('.rxf')).querySelectorAll('button')].filter(x => x.textContent.trim() === t); assert.equal(b.length, 1, 'one button «' + t + '»: ' + b.length); return b[0]; };
  const ln = i => $$('[data-line]')[i], k = (i, key) => ln(i).querySelector(`[data-k="${key}"]`), t = (i, n) => ln(i).querySelector(`[data-t="${n}"]`), tr = i => ln(i).querySelector('[data-tr]').textContent;
  const title = () => d.querySelector('.rxf h3').textContent, x = () => d.querySelector('[data-rxf-x]');
  const snap = n => { $$('input').forEach(e => e.setAttribute('value', e.value)); $$('textarea').forEach(e => { e.textContent = e.value; }); $$('select').forEach(e => [...e.options].forEach(o => o.toggleAttribute('selected', o.selected))); shots[n] = d.querySelector('.rxf-back').outerHTML; };
  let closed = []; const open = async rx => { F.prescription(patient, rx || null, r => closed.push(r)); await until(() => $('#rx-save'), 'the form'); };
  const rows = async () => { await root(); return q(`select *, report_date::text report_date, updated_at::text u from public.patient_prescriptions order by created_at`); };

  // ---- the header fills itself; nothing else does
  await open(); assert.equal(title(), 'روشتة جديدة'); assert.match($('.rxf-auto').textContent, /مريض تجربة.*طبيب تجربة أ، تخصص تجريبي أ.*22\/12\/2026.*تُملأ تلقائيًا/);
  assert.match($('[data-rxf-allergy]').textContent, /المسجَّل في الملف: «دواء تجريبي د»/); assert.match(text(), /خطة تغذية تجريبية، من زيارة 15\/12\/2026/); assert.match($('.rxf-food').textContent, /الفطور.*صنف تجريبي 1، صنف تجريبي 2/);
  assert.equal($('#rx-diagnosis').value, ''); assert.equal($('[data-q]'), null, 'no medicine list → no search box');
  btn('حفظ').click(); assert.match(toasts.at(-1)[0], /أضف دواءً أو تمرينًا/); assert.ok(!calls.some(c => /insert/.test(c)));

  // ---- a medicine: every field empty, the line says what is missing, then what will be followed
  btn('إضافة دواء').click(); for (const key of ['name', 'dose', 'freq', 'days', 'note']) assert.equal(k(0, key).value, '', key + ' is never filled');
  assert.match(tr(0), /ينقصها: عدد المرات، عدد الأيام/); btn('حفظ').click(); assert.match(toasts.at(-1)[0], /اكتب اسم الدواء/);
  type(k(0, 'name'), 'Demo Drug A 500 mg'); type(k(0, 'dose'), 'قرص واحد'); type(k(0, 'freq'), 'd2'); assert.equal(k(0, 'start').value, ''); assert.deepEqual([t(0, 0).value, t(0, 1).value], ['', '']);
  type(k(0, 'days'), '٥'); type(k(0, 'note'), 'بعد الأكل'); assert.match(tr(0), /ينقصها: يوم البداية، مواعيد الجرعات/);
  type(k(0, 'start'), '2026-12-22'); type(t(0, 0), '08:00'); type(t(0, 1), '08:00'); assert.match(tr(0), /مكررة/); btn('حفظ').click(); assert.match(toasts.at(-1)[0], /مكررة/);
  type(t(0, 1), '20:00'); assert.equal(tr(0), 'تُتابَع في البوابة: 10 جرعات، أولها اليوم 8:00 مساءً.');
  snap('line'); type(k(0, 'days'), '400'); assert.match(tr(0), /من 1 إلى 365/); type(k(0, 'days'), '5'); btn('تم', ln(0)).click(); assert.match(ln(0).textContent, /قرص واحد، مرتان يوميًا، لمدة 5 أيام، بعد الأكل/);
  // every 8 hours
  btn('إضافة دواء').click(); type(k(1, 'name'), 'Demo Drug C 20 mg'); type(k(1, 'freq'), 'h8'); assert.equal(ln(1).querySelectorAll('[data-t]').length, 1); type(k(1, 'days'), '14'); type(k(1, 'start'), '2026-12-23'); type(t(1, 0), '07:00');
  assert.equal(tr(1), 'تُتابَع في البوابة: 42 جرعة، أولها غدًا 7:00 صباحًا.');
  btn('إضافة دواء').click(); type(k(2, 'name'), 'Demo Drug E 5 mg'); type(k(2, 'dose'), 'ملعقة'); type(k(2, 'freq'), 'prn'); assert.match(tr(2), /عند اللزوم: تُطبع، ولا تُتابَع/); assert.equal(ln(2).querySelectorAll('[data-t],[data-k="start"]').length, 0);
  btn('تم', ln(2)).click();
  // order, remove, undo
  ln(2).querySelector('[data-act="up"]').click(); assert.match(ln(1).textContent, /Demo Drug E/); ln(1).querySelector('[data-act="down"]').click(); assert.match(ln(2).textContent, /Demo Drug E/); assert.ok(ln(0).querySelector('[data-act="up"]').disabled && ln(2).querySelector('[data-act="down"]').disabled);
  btn('إزالة', ln(1)).click(); assert.equal($$('[data-line]').length, 2); assert.match($('.rxf-undo').textContent, /Demo Drug C/); btn('تراجع').click(); assert.match(ln(1).textContent, /Demo Drug C/); assert.equal($('.rxf-undo'), null);
  // an exercise and the free text
  btn('إضافة تمرين').click(); type(k(3, 'name'), 'تمرين تجريبي أ'); type(k(3, 'how'), '3 مجموعات'); assert.equal(k(3, 'freq').options.length, 4); type(k(3, 'freq'), 'd2'); type(k(3, 'days'), '7'); assert.equal(tr(3), 'تُتابَع في البوابة: مرتان يوميًا، من غدًا.');
  type($('#rx-diagnosis'), 'تشخيص تجريبي'); type($('#rx-body'), 'المتابعة بعد أسبوع.'); snap('form');

  // ---- closing asks first; ✕, Esc and outside do the same
  x().click(); assert.match(text(), /لم تُحفظ الروشتة بعد/); btn('متابعة الكتابة').click(); assert.ok($('#rx-save')); d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); assert.match(text(), /لم تُحفظ/); btn('متابعة الكتابة').click();
  // a failed save keeps everything
  broken = 'انقطع الاتصال'; btn('حفظ').click(); await until(() => /انقطع الاتصال/.test(toasts.at(-1)[0]), 'error'); assert.ok(!btn('حفظ').disabled); assert.equal($('#rx-body').value, 'المتابعة بعد أسبوع.'); broken = null;
  const ins = () => calls.filter(c => c === 'insert patient_prescriptions').length, n0 = ins(); btn('حفظ').click(); btn('حفظ').click(); await until(() => title() === 'حُفظت الروشتة', 'saved'); assert.equal(ins(), n0 + 1, 'two presses, one save');
  assert.match(text(), /تظهر للمريض في البوابة الآن/); assert.match(text(), /Demo Drug A 500 mg10 جرعات، أولها اليوم 8:00 مساءً/); assert.match(text(), /Demo Drug C 20 mg42 جرعة، أولها غدًا 7:00 صباحًا/); assert.match(text(), /تمرين تجريبي أمرتان يوميًا، من غدًا/);
  assert.match($('.rxf-wn').textContent, /تُطبع فقط، بلا متابعةDemo Drug E 5 mg/); assert.match(text(), /الوجباتمن خطة التغذية الحالية/); snap('saved');
  let [r1] = await rows(); assert.equal(r1.doctor_name, 'طبيب تجربة أ'); assert.equal(r1.specialty, 'تخصص تجريبي أ'); assert.equal(r1.diagnosis, 'تشخيص تجريبي'); assert.equal(r1.report_date, '2026-12-22'); assert.equal(r1.lines.length, 4); assert.equal(r1.lines[0].days, 5); assert.equal(r1.created_by, (await admin(U.today)).id);

  // ---- preview and print: names, usage, exercises, free text; ← goes back
  btn('طباعة').click(); await until(() => $('.rxf-pg'), 'preview'); assert.equal(x().getAttribute('aria-label'), 'رجوع'); const page = $('.rxp').textContent; for (const s of ['1)', 'Demo Drug A 500 mg', 'قرص واحد، مرتان يوميًا، لمدة 5 أيام، بعد الأكل', '3)', 'التمارين', '3 مجموعات', 'المتابعة بعد أسبوع.', 'تشخيص تجريبي', '22/12/2026']) assert.ok(page.includes(s), s);
  snap('print'); btn('طباعة').click(); await until(() => opened.length === 1 && /rxp/.test(opened[0].html), 'print window'); assert.match(opened[0].html, /prescription-full\.jpg/); assert.match(opened[0].html, /Demo Drug A/); x().click(); assert.equal(title(), 'حُفظت الروشتة');

  // ---- edit: new times are confirmed old → new, start from the next dose, nothing old is touched
  await at('2026-12-24T14:00'); btn('تعديل').click(); await until(() => $('#rx-save'), 'edit form'); assert.equal(title(), 'تعديل الروشتة'); assert.equal($('#rx-diagnosis').value, 'تشخيص تجريبي'); assert.equal(tr(0), 'تُتابَع في البوابة: باقي 6 جرعات، القادمة اليوم 8:00 مساءً.');
  btn('تعديل', ln(0)).click(); type(t(0, 0), '10:00'); type(t(0, 1), '22:00'); assert.match(tr(0), /تبدأ من الجرعة القادمة/); btn('حفظ التعديل').click(); assert.match(text(), /8:00 صباحًا و8:00 مساءً، لمدة 5 أيام.*بعد الحفظ.*10:00 صباحًا و10:00 مساءً/); snap('edit');
  btn('رجوع').click(); assert.equal(t(0, 0).value, '10:00', 'back keeps what was typed'); btn('حفظ التعديل').click(); btn('حفظ التعديل').click(); await until(() => title() === 'حُفظت الروشتة', 'edit saved'); assert.match(text(), /باقي 6 جرعات، القادمة اليوم 10:00 مساءً/);
  await root(); assert.equal((await q(`select count(*)::int n from public.patient_rx_items where prescription_id=$1 and name like 'Demo Drug A%'`, [r1.id]))[0].n, 2);

  // ---- stop: said before, saved at once, other typed changes stay
  btn('تعديل').click(); await until(() => $('#rx-save'), 'edit form'); type($('#rx-body'), 'نص لم يُحفظ بعد'); btn('إيقاف الدواء', ln(0)).click(); assert.match(text(), /سيتوقف من الجرعة القادمة: اليوم 10:00 مساءً/); btn('رجوع').click(); assert.equal($('#rx-body').value, 'نص لم يُحفظ بعد');
  btn('إيقاف الدواء', ln(0)).click(); type($('#rx-stop-why'), 'سبب تجريبي'); snap('stop'); btn('إيقاف الدواء').click(); await until(() => $('#rx-save') && $('.rxf-ln.off'), 'stopped'); assert.match($('.rxf-ln.off').textContent, /أُوقف في 24\/12\/2026. السبب: سبب تجريبي/); assert.equal($('#rx-body').value, 'نص لم يُحفظ بعد');
  [r1] = await rows(); assert.equal(r1.lines[0].stopped, true); assert.equal(r1.rx_free_text, 'المتابعة بعد أسبوع.', 'only the stop was saved'); assert.doesNotMatch(r1.rx_text, /Demo Drug A/);
  btn('حفظ التعديل').click(); await until(() => title() === 'حُفظت الروشتة', 'saved 3'); [r1] = await rows(); assert.equal(r1.rx_free_text, 'نص لم يُحفظ بعد'); assert.equal(r1.lines.length, 4); assert.doesNotMatch(text(), /Demo Drug A/);
  assert.deepEqual(closed, []); x().click(); assert.equal(d.querySelector('.rxf'), null); assert.equal(closed.length, 1); assert.equal(closed[0].shown, true);

  // ---- somebody else changed it meanwhile: refused, nothing lost
  const row = () => rows().then(l => JSON.parse(JSON.stringify(l[0]))); await open({ ...(await row()) }); await root(); await db.query(`update public.patient_prescriptions set updated_at=now()+interval '1 minute' where id=$1`, [r1.id]);
  type($('#rx-body'), 'تعديل متأخر'); btn('حفظ التعديل').click(); await until(() => /من شاشة أخرى/.test(toasts.at(-1)[0]), 'conflict'); assert.equal((await rows())[0].rx_free_text, 'نص لم يُحفظ بعد'); x().click(); btn('إغلاق بدون حفظ').click(); assert.equal(d.querySelector('.rxf'), null);

  // ---- a prescription of another doctor: read, print, no «تعديل»; hidden / no account say so
  await root(); await db.exec(`update public.patient_accounts set activation_completed_at=null`); await open(); btn('إضافة دواء').click(); type(k(0, 'name'), 'Demo Drug B'); btn('حفظ').click(); await until(() => title() === 'حُفظت الروشتة', 'saved'); assert.match(text(), /ليس له حساب مفعَّل/); assert.doesNotMatch(text(), /تظهر للمريض في البوابة الآن|الوجبات/); snap('noaccount');
  const r2 = (await rows()).at(-1); await root(); await db.query(`update public.patient_prescriptions set created_by=null where id=$1`, [r2.id]); await db.exec(`update public.patient_accounts set activation_completed_at=now(); update public.patient_portal_visibility set portal_status='hidden' where entity_id='${r2.id}'`); x().click();
  user = U.arch; w.SSMPDAuth.currentAdmin = await admin(U.arch); await open(JSON.parse(JSON.stringify((await rows()).at(-1)))); type($('#rx-body'), 'ن'); btn('حفظ التعديل').click(); await until(() => title() === 'حُفظت الروشتة', 'saved'); assert.match(text(), /لا تظهر للمريض في البوابة/); assert.ok(btn('تعديل')); x().click(); user = U.today;
  { const F2 = w.SSMPDRxForm; void F2; await as(U.today); const c = (await q(`select public.rx_form_context($1,$2) v`, [P.one, r2.id]))[0].v; assert.equal(c.rx.can_edit, false); }

  // ---- nobody to fill in: the doctor is chosen; changing the header by hand still works
  user = U.arch; patient.id = P.two; await open(); assert.ok($('#rx-doctor-pick')); assert.equal($('#rx-doctor-pick').value, ''); assert.match($('[data-rxf-allergy]').textContent, /لا يعني عدم وجودها/); btn('إضافة دواء').click(); type(k(0, 'name'), 'Demo'); btn('حفظ').click(); assert.match(toasts.at(-1)[0], /اختر الطبيب/);
  type($('#rx-doctor-pick'), '1'); assert.equal($('#rx-specialty').value, 'تخصص تجريبي ب'); type($('#rx-doctor-pick'), 'other'); type($('#rx-doctor'), 'طبيب زائر'); type($('#rx-date'), '2026-12-20'); btn('حفظ').click(); await until(() => title() === 'حُفظت الروشتة', 'saved'); { const l = (await rows()).at(-1); assert.deepEqual([l.doctor_name, l.report_date], ['طبيب زائر', '2026-12-20']); } x().click(); patient.id = P.one; user = U.today;

  // ---- a medicine list loaded later: the search appears by itself
  w.SSMPDRxDrugs = { items: [{ name: 'Demo Drug A 500 mg', name_ar: 'دواء تجريبي أ', form: 'أقراص' }, { name: 'Demo Drug B', name_ar: 'دواء تجريبي ب', form: 'شراب' }] };
  await open(); type($('[data-q]'), 'تجريبى ٥٠٠'); assert.equal($$('[data-hit]').length, 1); $('[data-hit]').click(); assert.match(ln(0).textContent, /Demo Drug A 500 mg.*دواء تجريبي أ، أقراص/); assert.equal(k(0, 'dose').value, ''); assert.equal(k(0, 'name'), null); type($('[data-q]'), 'zzz'); assert.match(text(), /لا يوجد دواء بهذا الاسم/); btn('الدواء غير موجود؟ اكتبه يدويًا').click(); assert.equal(k(1, 'name').value, 'zzz'); x().click(); btn('إغلاق بدون حفظ').click(); delete w.SSMPDRxDrugs;

  // ---- an old free-text prescription opens with its text; a network error offers a retry; no server function → the old form
  await root(); await db.exec(`insert into public.patient_prescriptions(patient_id, doctor_name, rx_text, created_by) select '${P.one}', 'طبيب تجربة أ', 'نص قديم\nسطر ثانٍ', id from public.admins where user_id='${U.today}'`); await open(JSON.parse(JSON.stringify((await rows()).at(-1)))); assert.equal($('#rx-body').value, 'نص قديم\nسطر ثانٍ'); x().click(); assert.equal(d.querySelector('.rxf'), null, 'nothing typed → closes at once');
  broken = 'لا يوجد اتصال'; F.prescription(patient, null, () => {}); await until(() => $('[data-rxf-again]'), 'retry'); broken = null; btn('إعادة المحاولة').click(); await until(() => $('#rx-save'), 'form after retry'); x().click();
  await root(); await db.exec('drop function public.rx_form_context(uuid, uuid)'); F.prescription(patient, null, () => closed.push('old')); await until(() => d.querySelector('.modal #rx-body'), 'the old form'); assert.equal(d.querySelector('.rxf'), null); d.querySelector('.modal .modal-close').click();
  lazyFail = true; opened.length = 0; F.printPrescription(patient, { rx_text: 'نص', report_date: '2026-12-22' }); await until(() => opened[0] && /نص/.test(opened[0].html), 'old print when the file cannot load');
  assert.deepEqual(errs, []);
  if (process.env.FORM_OUT) fs.writeFileSync(process.env.FORM_OUT, JSON.stringify(shots));
  console.log('rx-form-ui: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests|<anon/.test(l)).slice(0, 4).join('\n')); process.exit(1); });
