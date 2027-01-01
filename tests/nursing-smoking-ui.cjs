// ci:fast
// «التدخين» (request #54): the wording, the nurse's card and window on the pre-visit check (back arrow + ✕, refusals, what is sent), and no card for other accounts. Mocked RPC, invented names.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const sleep = ms => new Promise(r => setTimeout(r, ms)), until = async f => { for (let i = 0; i < 100 && !f(); i++) await sleep(10); assert.ok(f(), String(f)); };
const DAY = { date: '2026-12-27', my_section: 'general', sections: ['general'], unread: 0, appointments: [{ id: 'a1', starts_at: '2026-12-27T07:00:00Z', section: 'general', patient_name: 'مريض تجربة', file_no: 'P-1', archive_patient_id: 'ar1', service: 'كشف', doctor: 'د. تجربة', status: 'arrived', queue_status: 'waiting', ticket_no: 1, triage: 'none', prep: [] }] };
function mk(smoke) {
  const d = new JSDOM('<body><div id="h"></div></body>', { url: 'https://x.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = d.window, calls = [];
  w.scrollTo = () => {}; w.__t = []; w.SSMPDToast = { show: m => w.__t.push(m) }; w.SSMPDRoles = { hasAnyRole: (a, l) => (a.roles || []).some(r => l.includes(r)) }; w.SSMPDAuth = { currentAdmin: { roles: ['nursing'] } };
  w.SSMPDDb = { client: { rpc: async (name, args) => {
    if (name === 'nursing_smoking') { calls.push(JSON.parse(JSON.stringify(args))); return smoke(args); }
    const a = args.p_action; return { data: a === 'day' ? DAY : a === 'triage_get' ? { triage: null } : a === 'staff_today' || a === 'notifications' ? {} : { ok: true }, error: null }; } } };
  w.SSMPDReceptionModules = { sections: () => [], panel: () => '' };
  w.eval(fs.readFileSync('assets/js/patients/patient-smoking.js', 'utf8')); w.eval(fs.readFileSync('assets/js/patients/nursing-day-ops.js', 'utf8'));
  return { w, calls, q: s => w.document.querySelector(s) };
}
async function openForm(h) { h.q('#h').innerHTML = h.w.SSMPDReceptionModules.panel('nursing', { workspace: 'w1', data: { workspace: { mode: 'live' } } }); await until(() => h.q('[data-nd="more"]')); h.q('[data-nd="more"]').click(); h.q('.nd-win [data-nd="triage"]').click(); await until(() => h.q('[data-nd-form]')); }
(async () => {
  // ---- one wording for every screen
  { const h = mk(async () => ({ data: {} })), S = h.w.SSMPDSmoking;
    assert.equal(S.line(null), ''); assert.equal(S.line({ name: 'smoking', has: false }), '', 'an empty old box is not «مش مدخن»');
    assert.equal(S.line({ name: 'التدخين', has: true }), 'مدخن — الكمية مش مسجّلة');
    assert.equal(S.line({ status: 'current', per_day: 20, since_years: 10 }, true), 'مدخن — 20 سيجارة في اليوم · من 10 سنة');
    assert.equal(S.line({ status: 'current', per_day: 2, kind: 'shisha' }), 'مدخن — 2 حجر شيشة في اليوم');
    assert.equal(S.line({ status: 'quit', per_day: 10 }), 'بطّل التدخين — كان 10 سيجارة في اليوم'); assert.equal(S.line({ status: 'never' }), 'مش مدخن');
    assert.equal(S.entry([{ name: 'smoking', has: false }, { name: 'التدخين', has: true }]).name, 'التدخين'); }
  // ---- a doctor reads formal Arabic (with or without Roles.say); the nurse and everybody else the usual wording
  for (const withSay of [false, true]) { const h = mk(async () => ({ data: {} })), w = h.w, S = w.SSMPDSmoking;
    w.SSMPDAuth.currentAdmin = { roles: ['sono_doctor'] }; w.SSMPDRoles = { hasRole: (a, r) => a.roles.includes(r), ...(withSay ? { say: (u, f) => f } : {}) };
    assert.equal(S.line({ status: 'current', per_day: 20, since_years: 10 }, true), 'مدخّن — 20 سيجارة يوميًا · منذ 10 سنة'); assert.equal(S.line({ status: 'never' }), 'غير مدخّن');
    assert.equal(S.line({ status: 'quit', per_day: 10 }), 'أقلع عن التدخين — كان يدخّن 10 سيجارة يوميًا'); assert.equal(S.notAsked(), 'لم يُسأل المريض'); assert.equal(S.problem(null), 'اختر: مدخّن / أقلع عن التدخين / غير مدخّن');
    const box = w.document.createElement('div'); S.fields(box, { status: 'current' }); assert.match(box.textContent, /مدخّن.*غير مدخّن.*الكمية يوميًا.*سجائر.*منذ كم سنة/); assert.doesNotMatch(box.textContent, /مش|كام|بيدخن|سجاير/);
    w.SSMPDAuth.currentAdmin = { roles: ['nursing'] }; if (!withSay) assert.equal(S.notAsked(), 'ما اتسألش'); }
  // ---- the nurse
  let fail = null, saved = null;
  const h = mk(async a => { if (!a.p_value) return { data: { smoking: saved } }; if (fail) return { error: { message: fail } }; saved = Object.assign({ name: 'smoking' }, a.p_value); return { data: { ok: true, smoking: saved } }; });
  await openForm(h); const { q, w, calls } = h;
  await until(() => q('[data-nd-smoking]')); assert.match(q('[data-nd-smoking]').textContent, /لم يُسأل المريض/); assert.deepEqual(calls[0], { p_appointment: 'a1' });
  const form = () => q('[data-nd-form]').elements; form().pulse.value = '76';
  const open = () => q('[data-nd="smoking"]').click(), win = () => q('[data-smk-window]'), pick = (n, v) => q('[data-smk="' + n + '"][data-v="' + v + '"]').click(), save = () => q('[data-smk-save]').click(), err = () => q('.smk-err').textContent,
    type = (n, v) => { const i = q('[data-smk-in="' + n + '"]'); i.value = v; i.dispatchEvent(new w.Event('input', { bubbles: true })); return i; };
  // back arrow and ✕ both close, nothing is sent
  for (const label of ['رجوع', 'إغلاق']) { open(); assert.ok(win()); win().querySelector('[aria-label="' + label + '"]').click(); assert.ok(!win(), label); }
  open(); w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.ok(!win()); assert.equal(calls.length, 1);
  open(); save(); assert.match(err(), /اختر/); pick('status', 'current'); save(); assert.match(err(), /الكمية/); assert.equal(calls.length, 1);
  assert.equal(type('per_day', '٢٠').value, '20', 'Arabic digits become English'); pick('kind', 'cigarettes'); assert.equal(q('[data-smk-in="per_day"]').value, '20', 'kept across a redraw'); type('since_years', '10');
  fail = 'هذه الزيارة ليست من زيارات اليوم في قسمك'; save(); await until(() => err() === fail); assert.ok(win(), 'stays open on a refusal'); assert.ok(!q('[data-smk-save]').disabled);
  fail = null; save(); await until(() => !win());
  assert.deepEqual(calls.at(-1), { p_appointment: 'a1', p_value: { status: 'current', per_day: 20, kind: 'cigarettes', since_years: 10 } });
  await until(() => /مدخن — 20 سيجارة/.test(q('[data-nd-smoking]').textContent)); assert.equal(q('[data-nd="smoking"]').textContent, 'تعديل'); assert.equal(form().pulse.value, '76', 'what was typed in the check stays');
  assert.ok(w.__t.includes('اتسجل التدخين'));
  open(); assert.equal(q('[data-smk="status"][data-v="current"]').getAttribute('aria-pressed'), 'true'); pick('status', 'never'); assert.ok(!q('[data-smk-in]'), 'no amounts for a non-smoker'); save(); await until(() => !win());
  assert.deepEqual(calls.at(-1).p_value, { status: 'never', per_day: null, kind: null, since_years: null });
  // ---- not a nurse (doctor assistant, manager) or a server without the function: no card at all
  for (const code of ['42501', 'PGRST202']) { const o = mk(async () => ({ error: { code, message: 'x' } })); await openForm(o); await sleep(60); assert.ok(!o.q('[data-nd-smoking]'), code); }
  // any other failure is said, with «إعادة المحاولة»
  let down = true; const e = mk(async () => down ? { error: { message: 'انقطع الاتصال' } } : { data: { smoking: null } }); await openForm(e); await until(() => e.q('[data-nd-smoking]'));
  assert.match(e.q('[data-nd-smoking]').textContent, /انقطع الاتصال/); down = false; e.q('[data-nd="smoking_retry"]').click(); await until(() => /لم يُسأل/.test(e.q('[data-nd-smoking]').textContent));
  console.log('nursing-smoking-ui: ok'); process.exit(0);
})().catch(e => { console.error(e.message, (e.stack || '').split('\n').filter(l => /tests/.test(l)).slice(0, 3).join('\n')); process.exit(1); });
