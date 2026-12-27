// ci:fast
// «حسابي» (owner 2026-12-21 «وحسابي كمان علشان يعرف حسابه» / «طبّق 1676 وابني حسابي»): a pure sono_doctor in the REAL shell
// (every dashboard script, harness = test/smoke.js up to the boot) presses the big «💼 حسابي» button beside «🩺 عيادتي اليوم»,
// sees his own account (doctor_my_account, faked) exactly per the mockup, and every button is clicked as that doctor:
// the period chips (اليوم / أمس / هذا الشهر / الشهر الماضي / فترة محددة… + عرض), the branch picker, a day (open / close),
// ⟳ تحديث, → رجوع, the menu item «حسابي», and the big button back to «عيادتي اليوم». Refused (42501) → a clear message, no numbers.
// Not shown to reception / nursing. No phones; patient = first name + file no.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const smoke = fs.readFileSync(path.join(__dirname, '..', 'test', 'smoke.js'), 'utf8');
const cut = smoke.indexOf('// شغّل bootstrap');
if (cut < 0) throw new Error('smoke harness marker moved');
const prefix = smoke.slice(0, cut).replace("require('../tests/helpers/page-jsdom.cjs')", "require('./helpers/page-jsdom.cjs')")
  .replace(/role: "super_admin", active: true, created_at: now \};/, 'role: "sono_doctor", has_archive_access: true, active: true, created_at: now };');
if (!/role: "sono_doctor", has_archive_access: true/.test(prefix)) throw new Error('could not turn the smoke account into a doctor');
const LIST = { day: '2026-12-21', linked: true, doctor: 'د. تجربة', rows: [], totals: { booked: 0, waiting: 0, in_visit: 0, done: 0, no_show: 0 } };
const B1 = 'b0000000-0000-4000-8000-000000000001', B2 = 'b0000000-0000-4000-8000-000000000002';
const ACCOUNT = (a) => ({ doctor: 'د. تجربة', from: a.p_from || '2026-12-01', to: a.p_to || '2026-12-21', today: '2026-12-21', branch: a.p_branch || null,
  branches: [{ id: B1, name: 'حدائق الأهرام' }, { id: B2, name: 'فرع تجربة' }],
  summary: { cases: 3, top_services: [{ service: 'كشف باطنة', count: 2 }, { service: 'متابعة', count: 1 }], accrued: 625, adjustments: 0, share: 625,
    paid: 300, pay_count: 2, closing_balance: 525, opening_balance: 200, ready_now: 75, waiting_patient: 150, waiting_insurer: 250 },
  days: [
    { day: '2026-12-21', count: 2, share: 375, cases: [
      { service: 'كشف باطنة', patient: 'تجربة', file_no: 'P-1021', price: 500, quantity: 1, discount: 10, net: 450, share: 225, share_pct: 50, insured: false, status: 'ready' },
      { service: 'متابعة', patient: 'تجربة', file_no: 'P-1022', price: 300, quantity: 1, discount: 0, net: 300, share: 150, share_pct: 50, insured: false, status: 'waiting_patient' }] },
    { day: '2026-12-20', count: 1, share: 250, cases: [
      { service: 'كشف باطنة', patient: 'تجربة', file_no: 'P-1023', price: 500, quantity: 1, discount: 0, net: 500, share: 250, share_pct: 50, insured: true, status: 'waiting_insurer' }] }],
  payouts: [{ day: '2026-12-10', amount: 200, method: 'bank' }, { day: '2026-12-05', amount: 100, method: 'desk' }] });
const CALLS = [], MODE = { refuse: false };
const run = new Function('require', '__dirname', 'process', 'LIST', 'ACCOUNT', 'CALLS', 'MODE', 'FS', 'PATH', prefix + `
  ;const _rpc = fakeClient.rpc.bind(fakeClient);
  fakeClient.rpc = function (n, a) {
    if (n === 'doctor_day') return Promise.resolve({ data: a.p_action === 'list' ? LIST : { ok: true }, error: null });
    if (n === 'doctor_my_account') { CALLS.push(a); return Promise.resolve(MODE.refuse ? { data: null, error: { code: '42501', message: 'هذه الشاشة للطبيب المرتبط ملفه بحسابه فقط' } } : { data: ACCOUNT(a), error: null }); }
    return _rpc(n, a);
  };
  window.SSMPDLazy = Object.assign(window.SSMPDLazy || {}, { script: function (l) { [].concat(l).forEach(function (u) {
    if (/doctor-day\\.js/.test(u) && !window.SSMPDDoctorDay) window.eval(FS.readFileSync(PATH.join(__dirname, '..', 'assets/js/management/doctor-day.js'), 'utf8'));
    if (/doctor-account\\.js/.test(u) && !window.SSMPDDoctorAccount) { window.__lazyAccount = u; window.eval(FS.readFileSync(PATH.join(__dirname, '..', 'assets/js/management/doctor-account.js'), 'utf8')); }
  }); return Promise.resolve(); } });
  window.document.dispatchEvent(new window.Event('DOMContentLoaded', { bubbles: true, cancelable: true }));
  return window;`);
const w = run(require, __dirname, process, LIST, ACCOUNT, CALLS, MODE, fs, path);
const plain = (o) => JSON.parse(JSON.stringify(o));
const wait = (ms = 150) => new Promise(r => setTimeout(r, ms));
(async () => {
  await wait(300);
  const doc = w.document, root = doc.getElementById('app-root'), R = w.SSMPDRoles;
  const qb = () => doc.getElementById('dd-quickbar');
  const view = () => doc.getElementById('view-container');
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day', 'the doctor still lands on «عيادتي اليوم»');
  const btns = [...qb().querySelectorAll('[data-dd-quick]')];
  assert.deepEqual(btns.map(b => b.getAttribute('data-dd-quick')), ['doctor_day', 'doctor_account'], 'two big buttons: عيادتي اليوم + حسابي');
  assert.match(btns[1].textContent, /💼/); assert.match(btns[1].textContent, /حسابي/);
  // menu: «حسابي» right after «عيادتي اليوم»
  const items = [...root.querySelectorAll('#user-dropdown .ud-item[data-goto]')].map(b => b.getAttribute('data-goto'));
  assert.deepEqual(items.slice(0, 2), ['doctor_day', 'doctor_account'], 'menu: ' + items.join());
  // roles
  assert.equal(R.canSeeTab({ id: 'x', role: 'sono_doctor' }, 'doctor_account'), true);
  for (const r of ['reception', 'nursing', 'accountant', 'general_manager', 'super_admin']) assert.equal(R.canSeeTab({ id: 'x', role: r }, 'doctor_account'), false, r + ' does not get «حسابي»');

  // ---- the big «حسابي» button
  btns[1].click(); await wait();
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_account');
  assert.match(w.__lazyAccount || '', /doctor-account\.js\?v=[^&]+$/, 'lazy-loaded with a ?v= stamp');
  assert.equal(qb().querySelector('[data-dd-quick="doctor_account"]').getAttribute('aria-current'), 'page', '«حسابي» marked current');
  assert.equal(qb().querySelector('[data-dd-quick="doctor_day"]').getAttribute('aria-current'), null);
  assert.deepEqual(plain(CALLS[0]), { p_from: null, p_to: null, p_branch: null }, 'first call: the server picks this work month');
  const v = view(), txt = () => v.textContent;
  assert.ok(v.querySelector('[data-da]'), 'the account is drawn');
  assert.match(v.querySelector('[data-da-sub]').textContent, /^د\. تجربة · من 2026\/12\/01 إلى 2026\/12\/21 · كل الفروع$/);
  assert.equal(v.querySelector('[data-da-period="month"]').classList.contains('on'), true, '«هذا الشهر» on');
  assert.match(v.querySelector('[data-da-tile="cases"]').textContent, /عدد الحالات\s*3/);
  assert.match(v.querySelector('[data-da-tile="cases"]').textContent, /كشف باطنة 2 · متابعة 1/);
  assert.match(v.querySelector('[data-da-tile="share"]').textContent, /625 ج\.م/);
  assert.match(v.querySelector('[data-da-tile="paid"]').textContent, /300 ج\.م[\s\S]*مرتا صرف/);
  assert.match(v.querySelector('[data-da-tile="left"]').textContent, /525 ج\.م[\s\S]*رصيد أول الفترة 200 ج\.م/);
  assert.match(v.querySelector('[data-da-strip]').textContent, /جاهز للصرف الآن: 75 ج\.م[\s\S]*بانتظار تحصيل المريض: 150 ج\.م[\s\S]*بانتظار التأمين: 250 ج\.م/);
  // first day open with its cases, the second closed
  assert.equal(v.querySelectorAll('[data-da-case]').length, 2, 'first day open');
  assert.match(txt(), /حالتان/);
  assert.match(txt(), /كشف باطنة · تجربة · P-1021/);
  assert.match(txt(), /السعر 500 · خصم 10% · نصيبي 50%/);
  assert.match(txt(), /السعر 300 · بلا خصم · نصيبي 50%/);
  assert.match(txt(), /جاهز للصرف/); assert.match(txt(), /بانتظار تحصيل المريض/);
  assert.match(txt(), /2026\/12\/10 · تحويل بنكي/); assert.match(txt(), /2026\/12\/05 · نقدًا من الاستقبال/);
  assert.doesNotMatch(txt(), /[٠-٩]/, 'digits 0-9 only');
  assert.doesNotMatch(v.innerHTML, /phone|هاتف المريض:|01[0-9]{9}/, 'no phones');
  // open the second day, close the first
  v.querySelector('[data-da-day="2026-12-20"]').click(); await wait(20);
  assert.equal(view().querySelectorAll('[data-da-case]').length, 3, 'second day opened');
  assert.match(view().textContent, /السعر 500 · تأمين · نصيبي 50%/); assert.match(view().textContent, /بانتظار التأمين/);
  view().querySelector('[data-da-day="2026-12-21"]').click(); await wait(20);
  assert.equal(view().querySelectorAll('[data-da-case]').length, 1, 'first day closed');
  assert.equal(view().querySelector('[data-da-day="2026-12-21"]').getAttribute('aria-expanded'), 'false');

  // ---- period chips
  const chip = async (k) => { view().querySelector('[data-da-period="' + k + '"]').click(); await wait(30); return CALLS[CALLS.length - 1]; };
  assert.deepEqual(plain(await chip('today')), { p_from: '2026-12-21', p_to: '2026-12-21', p_branch: null });
  assert.equal(view().querySelector('[data-da-period="today"]').getAttribute('aria-pressed'), 'true');
  assert.deepEqual(plain(await chip('yesterday')), { p_from: '2026-12-20', p_to: '2026-12-20', p_branch: null });
  assert.deepEqual(plain(await chip('last_month')), { p_from: '2026-11-01', p_to: '2026-11-30', p_branch: null });
  assert.deepEqual(plain(await chip('month')), { p_from: '2026-12-01', p_to: '2026-12-21', p_branch: null });
  const n0 = CALLS.length;
  view().querySelector('[data-da-period="custom"]').click(); await wait(20);
  assert.equal(CALLS.length, n0, '«فترة محددة…» only opens the dates');
  const f = view().querySelector('[data-da-from]'), t = view().querySelector('[data-da-to]');
  f.value = '2026-12-15'; t.value = '2026-12-10';
  view().querySelector('[data-da-apply]').click(); await wait(20);
  assert.equal(CALLS.length, n0, 'start after end is not sent');
  assert.match(view().querySelector('[data-da-msg]').textContent, /البداية قبل النهاية/);
  view().querySelector('[data-da-from]').value = '2026-12-05'; view().querySelector('[data-da-to]').value = '2026-12-15';
  view().querySelector('[data-da-apply]').click(); await wait(30);
  assert.deepEqual(plain(CALLS[CALLS.length - 1]), { p_from: '2026-12-05', p_to: '2026-12-15', p_branch: null }, '«عرض» sends the chosen dates');
  assert.match(view().querySelector('[data-da-sub]').textContent, /من 2026\/12\/05 إلى 2026\/12\/15/);
  // branch picker
  const sel = view().querySelector('[data-da-branch]');
  assert.ok(sel, 'branch picker (2 branches)');
  sel.value = B2; sel.dispatchEvent(new w.Event('change')); await wait(30);
  assert.deepEqual(plain(CALLS[CALLS.length - 1]), { p_from: '2026-12-05', p_to: '2026-12-15', p_branch: B2 });
  assert.match(view().querySelector('[data-da-sub]').textContent, /فرع تجربة/);
  // ⟳ تحديث
  const n1 = CALLS.length; view().querySelector('[data-da-refresh]').click(); await wait(30);
  assert.equal(CALLS.length, n1 + 1, '⟳ تحديث asks again'); assert.deepEqual(plain(CALLS[CALLS.length - 1]), { p_from: '2026-12-05', p_to: '2026-12-15', p_branch: B2 });
  // → رجوع
  view().querySelector('[data-da-back]').click(); await wait();
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day', '→ رجوع goes to «عيادتي اليوم»');
  assert.ok(doc.querySelector('[data-dd]'), 'the cards are back');
  // the menu item «حسابي»
  root.querySelector('#user-dropdown [data-goto="doctor_account"]').click(); await wait();
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_account', 'the menu item opens «حسابي»');
  assert.ok(view().querySelector('[data-da]'));
  assert.deepEqual(plain(CALLS[CALLS.length - 1]), { p_from: null, p_to: null, p_branch: null }, 'a fresh open starts from this month');
  // the big «عيادتي اليوم» button from «حسابي»
  qb().querySelector('[data-dd-quick="doctor_day"]').click(); await wait();
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day');
  // refused (a doctor with no linked file): a clear message, no numbers, the back button still there
  MODE.refuse = true;
  qb().querySelector('[data-dd-quick="doctor_account"]').click(); await wait();
  assert.match(view().querySelector('[data-da-msg]').textContent, /المرتبط ملفه بحسابه فقط/);
  assert.equal(view().querySelector('[data-da-tile]'), null, 'no numbers when refused');
  view().querySelector('[data-da-back]').click(); await wait();
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day', '→ رجوع works on the refused screen too');
  console.log('PASS doctor-account-ui'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
setTimeout(() => { console.error('timeout'); process.exit(1); }, 20000);
