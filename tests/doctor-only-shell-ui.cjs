// ci:fast
// A pure «طبيب سونو» (role sono_doctor only, + archive access) in the REAL shell (every dashboard script, loaded like index.html —
// harness = test/smoke.js up to the boot). Owner 2026-12-21 («ليه طبيب سونو ظاهرله دا؟ ايه العك دا»):
//   * after login she opens «عيادتي اليوم» (not «الرئيسية الشخصية»);
//   * a big «عيادتي اليوم» button sits at the top of EVERY screen (landing, personal home, reports) and opens the cards;
//   * «عيادتي اليوم» is the FIRST menu item and pinned first in «الأكثر استخدامًا»;
//   * «خدمات العيادات الخارجية» (treasury, shift expenses, patient balances + phones) is hidden from her — nothing deleted;
//   * a doctor who ALSO has reception keeps that screen; the reception, nurse and owner landings are unchanged.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const smoke = fs.readFileSync(path.join(__dirname, '..', 'test', 'smoke.js'), 'utf8');
const cut = smoke.indexOf('// شغّل bootstrap');
if (cut < 0) throw new Error('smoke harness marker moved');
let prefix = smoke.slice(0, cut).replace("require('../tests/helpers/page-jsdom.cjs')", "require('./helpers/page-jsdom.cjs')")
  .replace('const ROOT = path.join(__dirname, "..");', 'const ROOT = path.join(__dirname, "..");')
  .replace(/role: "super_admin", active: true, created_at: now \};/, 'role: "sono_doctor", has_archive_access: true, active: true, created_at: now };');
if (!/role: "sono_doctor", has_archive_access: true/.test(prefix)) throw new Error('could not turn the smoke account into a doctor');
const LIST = { day: '2026-12-21', linked: true, doctor: 'د. تجربة', rows: [{ appointment_id: 'a1', time: '10:30', patient: 'تجربة', file_no: 'P-1', service: 'كشف', state: 'waiting', paid: true, triage: 'recorded', wait_min: 4 }], totals: { booked: 0, waiting: 1, in_visit: 0, done: 0, no_show: 0 } };
const run = new Function('require', '__dirname', 'process', 'LIST', 'FS', 'PATH', prefix + `
  ;const _rpc = fakeClient.rpc.bind(fakeClient);
  fakeClient.rpc = function (n, a) { if (n === 'doctor_day') return Promise.resolve({ data: a.p_action === 'list' ? LIST : { ok: true }, error: null }); return _rpc(n, a); };
  window.SSMPDLazy = Object.assign(window.SSMPDLazy || {}, { script: function (l) { [].concat(l).forEach(function (u) { if (/doctor-day\\.js/.test(u) && !window.SSMPDDoctorDay) window.eval(FS.readFileSync(PATH.join(__dirname, '..', 'assets/js/management/doctor-day.js'), 'utf8')); }); return Promise.resolve(); }, css: function () { return Promise.resolve(); } });
  window.document.dispatchEvent(new window.Event('DOMContentLoaded', { bubbles: true, cancelable: true }));
  return window;`);
const w = run(require, __dirname, process, LIST, fs, path);
setTimeout(() => {
  const doc = w.document, root = doc.getElementById('app-root');
  assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day', 'a pure doctor opens «عيادتي اليوم» after login');
  assert.ok(doc.querySelector('[data-dd]'), 'the doctor cards are drawn');
  assert.match(doc.getElementById('view-container').textContent, /عيادتي اليوم/);
  assert.equal(root.querySelector('.personal-home'), null, 'not the personal home');
  const qb = () => doc.getElementById('dd-quickbar');
  assert.equal(qb().hidden, false, 'big «عيادتي اليوم» button at the top (owner «زرار واضح جدا»)');
  assert.equal(qb().querySelector('[data-dd-quick]').getAttribute('aria-current'), 'page', 'marked as the current screen');
  const items = [...root.querySelectorAll('#user-dropdown .ud-item[data-goto]')].map(b => b.getAttribute('data-goto'));
  assert.equal(items[0], 'doctor_day', '«عيادتي اليوم» is the first menu item: ' + items.join());
  assert.equal(root.querySelector('#user-dropdown [data-goto="doctor_day"]').textContent.trim(), 'عيادتي اليوم');
  assert.ok(!items.includes('reception_services'), '«خدمات العيادات الخارجية» is hidden from a pure doctor');
  assert.ok(items.includes('home') && items.includes('patients') && items.includes('reports') && items.includes('tasks'), 'the rest stays: ' + items.join());
  const R = w.SSMPDRoles;
  assert.equal(R.canSeeTab({ id: 'x', role: 'sono_doctor' }, 'reception_services'), false);
  assert.equal(R.canSeeTab({ id: 'x', role: 'sono_doctor', roles: ['sono_doctor', 'reception'] }, 'reception_services'), true, 'doctor + reception keeps it');
  assert.equal(R.canSeeTab({ id: 'x', role: 'reception' }, 'reception_services'), true);
  assert.equal(R.canSeeTab({ id: 'x', role: 'nursing' }, 'reception_services'), true);
  assert.equal(R.canSeeTab({ id: 'x', role: 'reception' }, 'doctor_day'), false, 'only doctors get «عيادتي اليوم»');
  assert.equal(R.defaultTab({ role: 'sono_doctor' }), 'doctor_day');
  assert.equal(R.defaultTab({ role: 'reception' }), 'leads');
  // pinned first in «الأكثر استخدامًا» (needs two used items to show)
  w.localStorage.setItem('ssmpd_nav_recent_admin-1', JSON.stringify(['patients', 'my_kpi', 'home']));
  const tog = root.querySelector('.menu-toggle'); assert.ok(tog, 'menu button'); tog.click();
  const rec = [...doc.querySelectorAll('.nav-recent-btn')].map(b => b.getAttribute('data-recent'));
  assert.equal(rec[0], 'doctor_day', '«عيادتي اليوم» pinned first in «الأكثر استخدامًا», even while open: ' + rec.join());
  assert.ok(rec.includes('patients'), 'the used items follow');
  const pin = doc.querySelector('.nav-recent-btn[data-recent="doctor_day"]'); doc.getElementById('view-container').innerHTML = ''; pin.click();
  setTimeout(() => {
  assert.ok(doc.querySelector('[data-dd]'), 'the pinned tile opens the cards');
  const x = doc.querySelector('#user-dropdown .nav-menu-top button, #user-dropdown [aria-label="إغلاق"]'); if (x && doc.getElementById('user-dropdown').classList.contains('open')) x.click();
  // switch away and back through the menu: «عيادتي اليوم» stays reachable
  root.querySelector('#user-dropdown [data-goto="home"]').click();
  setTimeout(() => {
    assert.ok(doc.querySelector('.personal-home'), 'the personal home still opens from the menu');
    assert.equal(qb().hidden, false, 'the big button is on the personal home too');
    assert.equal(qb().querySelector('[data-dd-quick]').getAttribute('aria-current'), null);
    assert.match(qb().textContent, /عيادتي اليوم/);
    root.querySelector('#user-dropdown [data-goto="doctor_day"]').click();
    setTimeout(() => {
      assert.ok(doc.querySelector('[data-dd]'), 'the menu item opens the cards');
      doc.querySelector('[data-dd-back]').click();
      setTimeout(() => {
        assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'reports', '→ كل التقارير goes to the reports tab');
        assert.equal(qb().hidden, false, 'the big button is on the reports screen too');
        qb().querySelector('[data-dd-quick]').click();
        setTimeout(() => {
          assert.equal(w.sessionStorage.getItem('ssmpd_active_tab'), 'doctor_day', 'the big button opens «عيادتي اليوم»');
          assert.ok(doc.querySelector('[data-dd]'), 'cards drawn from the big button');
          // not shown to a non-doctor
          const nd = { id: 'n', role: 'reception', active: true };
          assert.equal(w.SSMPDRoles.hasRole(nd, 'sono_doctor'), false);
          console.log('PASS doctor-only-shell-ui'); process.exit(0);
        }, 150);
      }, 150);
    }, 150);
  }, 200);
  }, 150);
}, 600);
