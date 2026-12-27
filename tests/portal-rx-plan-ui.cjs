// ci:fast
// The portal's plan screen end to end: portal-medications.js → the edge function patient-portal-medications → the real SQL (PGlite). Every button is pressed:
// day, refresh, taken, not taken, take back, exercise, meal, the prescription sheets and back, the file picker of a family account; refusals are shown as text.
// PLAN_OUT=<file> also writes the page's states for screenshots (invented data only).
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), vm = require('vm'), { stripTypeScriptTypes } = require('node:module');
const { JSDOM } = require('./helpers/page-jsdom.cjs'), { make, U, P, ACC, id, read } = require('./helpers/rx-portal-db.cjs');
const A = id('d', 1), C = id('d', 2), X = id('d', 3), tick = () => new Promise(r => setTimeout(r, 60));
(async () => {
  const h = await make(), { q, as, at, root } = h; let user = ACC.self, broken = null;
  const INS = `insert into public.patient_prescriptions(patient_id,doctor_name,specialty,diagnosis,report_date,lines,rx_free_text) values ($1,'طبيب تجربة','تخصص تجريبي','تشخيص تجريبي','2026-12-22',$2,$3) returning *`;
  const lines = [{ id: A, name: 'Demo Drug A 500 mg', dose: 'قرص واحد', freq: 'd2', days: 5, start: '2026-12-22', times: ['08:00', '20:00'], note: 'بعد الأكل' }, { id: C, name: 'Demo Drug C 20 mg', dose: 'قرص واحد', freq: 'd1', days: 14, start: '2026-12-23', times: ['09:00'] },
    { id: X, kind: 'exercise', name: 'تمرين تجريبي أ', how: '3 مجموعات × 10 مرات', freq: 'd2', days: 7 }];
  await as(U.arch); const rx = (await q(INS, [P.one, JSON.stringify(lines), 'المتابعة بعد أسبوع.']))[0]; await q(INS, [P.two, JSON.stringify([{ ...lines[0], id: id('d', 7), name: '<img src=x onerror=alert(1)>' }]), null]);

  // the edge function, with its database calls served by PGlite as service_role
  const src = stripTypeScriptTypes(read('supabase/functions/patient-portal-medications/index.ts').replace(/^import .*;\n/gm, '')); let handler; const sent = [];
  const tables = { patient_accounts: () => [{ id: user, status: 'active', activation_completed_at: 'x' }], patient_account_access: () => [{ patient_id: P.one }] };
  const from = t => { const o = { select: () => o, eq: () => o, in: () => o, maybeSingle: async () => ({ data: (tables[t] ? tables[t]() : [])[0] || null }), then: (a, b) => Promise.resolve({ data: tables[t] ? tables[t]() : [] }).then(a, b) }; return o; };
  const rpc = async (fn, p) => { try { return { data: fn.endsWith('_plan') ? await h.plan(p.p_account) : await h.rec(p.p_account, p.p_source, p.p_item, p.p_key, p.p_status) }; } catch (e) { return { error: { message: e.message } }; } };
  vm.runInNewContext(src, { Request, Response, console: { error() {} }, Date, Intl, Set, Map, Array, JSON, Number, String, Math, Error, Deno: { env: { get: () => 'x' }, serve: f => { handler = f; } }, createClient: () => ({ auth: { getUser: async () => ({ data: { user: { id: 'u' } } }) }, from, rpc }) });
  const call = async (body, auth = 'Bearer t') => { const r = await handler(new Request('https://t.invalid', { method: 'POST', headers: { Authorization: auth }, body: JSON.stringify(body) })); return { status: r.status, body: await r.json() }; };

  // ---- the edge function alone
  assert.equal((await call({ op: 'plan' }, '')).status, 403); let r = await call({ op: 'plan' }); assert.equal(r.status, 200); assert.equal(r.body.patients[0].totals.total, 24);
  const item = r.body.patients[0].doses.find(d => d.name.includes('Drug A')).item, rec = o => call({ op: 'record', source: 'rx', item, key: '2026-12-22T20:00', status: 'taken', ...o });
  for (const o of [{ source: 'x' }, { item: 'x' }, { key: 5 }, { status: 'done' }, { key: 'x'.repeat(30) }]) assert.deepEqual([(await rec(o)).status, (await rec(o)).body.error], [400, 'INVALID_DOSE']);
  assert.deepEqual(await rec(), { status: 409, body: { error: 'DOSE_NOT_DUE' } });
  user = ACC.other; assert.deepEqual(await rec(), { status: 403, body: { error: 'NO_APPROVED_MEDICAL_ACCESS' } }); user = ACC.self;
  assert.deepEqual(await rec({ account: ACC.family, p_account: ACC.family, key: 'x' }), { status: 400, body: { error: 'DOSE_NOT_AVAILABLE' } });

  // ---- what the patient recorded in the first days
  const c = r.body.patients[0].doses.find(d => d.name.includes('Drug C')).item, e = r.body.patients[0].doses.find(d => d.kind === 'exercise').item;
  for (const [t, i, k, s] of [['2026-12-22T21:00', item, '2026-12-22T20:00', 'taken'], ['2026-12-23T21:00', item, '2026-12-23T08:00', 'taken'], ['2026-12-23T21:00', item, '2026-12-23T20:00', 'missed'], ['2026-12-23T21:00', e, '2026-12-23#1', 'taken'], ['2026-12-24T12:00', item, '2026-12-24T08:00', 'taken'], ['2026-12-24T12:00', c, '2026-12-24T09:00', 'taken'], ['2026-12-25T14:00', item, '2026-12-25T08:00', 'taken']]) { await at(t); await h.rec(ACC.self, 'rx', i, k, s); }

  // ---- the screen
  const dom = new JSDOM('<main id="portal-root"><nav class="profile-tabs"><button class="active">ملفي</button><button data-medical-tab="prescriptions"><span>الوصفات والأدوية</span></button></nav><section class="profile-content"></section></main>', { runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, doc = w.document;
  const meals = [{ id: 'm1', name: 'الفطور', ingredients: ['مكوّن تجريبي'] }, { id: 'm2', name: 'الغداء' }], done = { '2026-12-25': { m1: true } };
  w.SSMPD_CONFIG = { supabase: { url: 'x', anonKey: 'x' } };
  w.supabase = { createClient: () => ({ functions: { invoke: async (name, { body }) => {
    sent.push([name, body]); if (broken) return { error: { context: { json: async () => broken } } };
    if (name === 'patient-portal-medications') { const x = await call(body); return x.status === 200 ? { data: x.body } : { error: { context: { json: async () => x.body } } }; }
    if (name === 'patient-portal-nutrition' && body.op === 'daily_overview') return { data: body.offset ? { visits: [{ id: 'old', patient_id: P.one, visit_date: '2026-12-15', meals, completions: Object.entries(done[body.tracking_date] || {}).map(([meal_id, completed]) => ({ meal_id, completed })) }], next_offset: null } : { visits: [{ id: 'z', patient_id: P.two, visit_date: '2026-12-20', meals: [] }], next_offset: 20 } };
    if (name === 'patient-portal-nutrition') { (done[body.tracking_date] ||= {})[body.meal_id] = body.completed; return { data: { completion: { meal_id: body.meal_id, completed: body.completed } } }; }
    return { data: { records: [{ patient: { id: P.one }, prescriptions: [{ ...rx, report_date: '2026-12-22' }] }] } };
  } } }) };
  w.eval(read('patient-portal/portal-medications.js'));
  const $ = s => doc.querySelector(s), text = () => $('.profile-content').textContent, shots = {}, snap = n => { shots[n] = $('.profile-content').innerHTML; };
  const click = async s => { const b = typeof s === 'string' ? $(s) : s; assert.ok(b, 'button: ' + s); assert.equal(b.disabled, false); b.click(); await tick(); };
  const dose = (k, s) => $(`[data-key="${k}"][data-set="${s}"]`);
  await click('[data-medical-tab="prescriptions"]'); assert.ok($('[data-medical-tab="prescriptions"]').classList.contains('active'));
  const tiles = () => [...doc.querySelectorAll('.period-tile b')].map(b => b.textContent).join();
  assert.equal(tiles(), '24,5,3'); assert.match(text(), /خطة اليوم/); assert.match(text(), /نسبة الالتزام: 56% من الجرعات التي حان وقتها/);
  assert.deepEqual([...doc.querySelectorAll('.slot-head h3')].map(b => b.textContent), ['8:00 صباحًا', '9:00 صباحًا', '8:00 مساءً', 'التمارين', 'الوجبات']);
  assert.match(text(), /فات وقتها ولم تُسجَّل/); assert.match(text(), /حتى نهاية يوم السبت 26\/12/); assert.match(text(), /لم يحن موعدها بعد/); assert.match(text(), /المرة 1 من 2/); assert.match(text(), /الطبيب: طبيب تجربة/);
  assert.equal(doc.querySelectorAll('[data-strip] button').length, 6); assert.equal(doc.querySelectorAll('[data-strip] i.u').length, 3); assert.equal(dose('2026-12-25T20:00', 'taken'), null, 'no button for a dose whose time has not come'); snap('today');

  dose('2026-12-25T09:00', 'taken').focus(); await click(dose('2026-12-25T09:00', 'taken')); assert.equal(tiles(), '24,6,2'); assert.equal(dose('2026-12-25T09:00', 'taken').getAttribute('aria-pressed'), 'true'); assert.equal(doc.activeElement, dose('2026-12-25T09:00', 'taken'), 'focus stays');
  await click(dose('2026-12-25T09:00', 'missed')); assert.equal(tiles(), '24,5,2'); await click(dose('2026-12-25T09:00', 'missed')); assert.equal(tiles(), '24,5,3', 'pressing again takes it back');
  await click(dose('2026-12-25#1', 'taken')); assert.match(dose('2026-12-25#1', 'taken').textContent, /تم ✓/); assert.equal(dose('2026-12-25#1', 'missed'), null);
  assert.equal($('[data-meal="m1"]').getAttribute('aria-pressed'), 'true'); await click('[data-meal="m2"]'); assert.equal($('[data-meal="m2"]').getAttribute('aria-pressed'), 'true'); assert.deepEqual({ ...sent.at(-1)[1] }, { op: 'set_daily_completion', visit_id: 'old', meal_id: 'm2', tracking_date: '2026-12-25', completed: true });
  await click('[data-day="2026-12-24"]'); assert.match(text(), /خطة الخميس 24\/12/); assert.ok(dose('2026-12-24T20:00', 'taken'), 'yesterday is still open'); snap('yesterday');
  await click('[data-day="2026-12-23"]'); assert.equal($('[data-set]'), null, 'closed'); assert.match(text(), /انتهى وقت التسجيل\. سيرى طبيبك أنها لم تُسجَّل/); assert.match(text(), /سجّلت أنك لم تأخذها/); snap('closed');
  await click('[data-day="2026-12-26"]'); assert.equal($('[data-set],[data-meal]'), null, 'a future day is read-only');
  await click('[data-sheet]'); assert.match(text(), /1\) Demo Drug A 500 mg/); assert.match(text(), /22\/12\/2026/); snap('sheet'); await click('[data-back]'); assert.match(text(), /خطة السبت/);
  await click('[data-refresh]'); assert.match(text(), /خطة السبت/);

  // the day passes while the page is open: the server refuses and the patient reads why; then the network is down
  await click('[data-day="2026-12-24"]'); await at('2026-12-26T00:05'); await click(dose('2026-12-24T20:00', 'taken')); assert.match($('[data-status]').textContent, /انتهى وقت تسجيل هذه الجرعة/); assert.equal(dose('2026-12-24T20:00', 'taken'), null);
  await click('[data-day="2026-12-25"]'); broken = {}; await click(dose('2026-12-25T09:00', 'taken')); assert.match($('[data-err]').textContent, /تعذر الحفظ/); assert.equal(dose('2026-12-25T09:00', 'taken').disabled, false);
  await click('[data-medical-tab="prescriptions"]'); assert.match(text(), /تعذر تحميل خطة العلاج/); broken = null; await click('[data-refresh]'); assert.match(text(), /خطة اليوم/);

  // stopped, finished, the family account, nothing at all
  await as(U.arch); await q(`update public.patient_prescriptions set lines=$2 where id=$1`, [rx.id, JSON.stringify(rx.lines.map(l => l.id === A ? { ...l, stopped: true, stop_reason: 'سر الفريق' } : l))]);
  await click('[data-refresh]'); assert.match(text(), /أوقف طبيبك هذا الدواء يوم 26\/12/); assert.ok(!text().includes('سر الفريق')); snap('stopped');
  user = ACC.family; await click('[data-medical-tab="prescriptions"]'); assert.equal(doc.querySelectorAll('[data-person]').length, 2); await click(`[data-person="${P.two}"]`); assert.match(text(), /<img src=x/); assert.equal($('.medication-view img'), null, 'escaped'); assert.ok(!text().includes('Demo Drug C')); snap('family');
  await at('2027-01-20T10:00'); await click('[data-medical-tab="prescriptions"]'); assert.match(text(), /انتهت مدة العلاج/); assert.match(text(), /آخر جرعة: 27\/12\/2026/); snap('finished');
  user = ACC.other; await click('[data-medical-tab="prescriptions"]'); assert.match(text(), /لا توجد جرعات في هذا اليوم/); user = ACC.off; await click('[data-medical-tab="prescriptions"]'); assert.match(text(), /لا توجد سجلات طبية معتمدة/);
  $('.profile-content').innerHTML = 'تبويب آخر'; await tick(); assert.equal(text(), 'تبويب آخر');
  if (process.env.PLAN_OUT) fs.writeFileSync(process.env.PLAN_OUT, JSON.stringify(shots));
  dom.window.close(); console.log('portal-rx-plan-ui: ok');
})().catch(e => { console.error(e.message, '\n', (e.stack || '').split('\n').filter(l => /tests\//.test(l)).join('\n')); process.exit(1); });
