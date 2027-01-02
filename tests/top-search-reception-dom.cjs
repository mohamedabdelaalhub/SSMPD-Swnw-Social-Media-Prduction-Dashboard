// ci:fast
// Full screen check 2026-12-31: the box at the top says «ابحث عن مريض أو شاشة…», but a registered patient gave the reception «مفيش نتائج» by name, phone
// or file number (they have no archive tab). It asks the reception's own search now and opens «ملفات المرضى» on that file. Who may not see patients gets
// no patient search and the box says «ابحث عن شاشة…». Real app.js, roles.js, search-destinations.js and header-layout.js in jsdom.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const read = f => fs.readFileSync(path.join(__dirname, '../assets/js', f), 'utf8'), tick = ms => new Promise(r => setTimeout(r, ms));
async function run(role, on = true) {
  const w = new JSDOM('<div id="app-root"></div>', { url: 'https://test.invalid', runScripts: 'outside-only', pretendToBeVisual: true }).window, d = w.document, calls = [], opened = [];
  w.HTMLElement.prototype.scrollIntoView = () => {}; w.scrollTo = () => {}; w.SSMPDAuth = { currentAdmin: { id: 'u', name: 'تجربة', role } }; w.SSMPD_CONFIG = { centerName: 'مركز', switches: { receptionPatientSearch: on } }; w.SSMPDPersonalHome = { render: el => { el.innerHTML = '<p>الرئيسية</p>'; }, mountNotifications() {} };
  w.SSMPDDb = { subscribeTable: () => null, unsubscribe() {}, listLeads: () => Promise.resolve({ leads: [] }), searchContentItems: () => Promise.resolve([]), listPatientsArchive: a => { calls.push(['archive', a.search]); return Promise.resolve({ patients: [] }); },
    receptionWorkspaces: () => { calls.push(['spaces']); return Promise.resolve([{ id: 't', mode: 'training' }, { id: 'live', mode: 'live' }]); },
    receptionDirectory: (s, q) => { calls.push(['directory', s, q]); return q === 'مرفوض' ? Promise.reject(Error('no')) : Promise.resolve([{ id: 'p1', full_name: 'مريضة <b>تجريبية</b>', patient_code: 'P-LAB-0002', phone: '01000000002' }]); } };
  w.SSMPDReception = { openSection: k => { opened.push(k); setTimeout(() => { d.getElementById('view-container').innerHTML = '<input data-archive-search>'; d.querySelector('[data-archive-search]').addEventListener('input', e => opened.push(e.target.value)); }, 150); return Promise.resolve(true); } };
  for (const f of ['roles.js', 'i18n-dictionary.js', 'i18n.js', 'ui-titles.js', 'search-destinations.js']) w.eval(read(f));
  const src = read('app.js'); w.eval(src.slice(0, src.indexOf('  // ---------- تشغيل ----------')) + 'window.__shell=renderShell;})();'); w.__shell();
  const find = async q => { d.getElementById('global-search-toggle').click(); const i = d.getElementById('global-search-input'); i.value = q; i.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); await tick(40); return d.getElementById('global-search-results'); };
  return { w, d, calls, opened, find };
}
(async () => {
  const t = await run('reception'); assert.equal(t.d.documentElement.getAttribute('data-gs-patients'), '1');
  let box = await t.find('مريضة'); const hit = box.querySelector('[data-type=desk]'); assert(hit, 'the patient shows'); assert.equal(box.querySelector('b'), null, 'names are text, not markup'); assert.match(hit.textContent, /P-LAB-0002 — تليفون آخره 0002/); assert(!/01000000002/.test(box.textContent), 'not the whole phone');
  assert.deepEqual(t.calls.filter(c => c[0] === 'directory').map(c => c.join()), ['directory,live,مريضة'], 'the live space only'); assert(!t.calls.some(c => c[0] === 'archive'));
  hit.click(); await tick(450); assert.deepEqual(t.opened, ['patients', 'P-LAB-0002'], 'opens «ملفات المرضى» on the file, nothing is attached');
  box = await t.find('مرفوض'); assert.match(box.textContent, /مفيش نتائج/, 'a refusal by the server is no result, the box still works'); t.w.close();
  const f = await run('financial_manager'); assert.equal(f.d.documentElement.getAttribute('data-gs-patients'), '0'); await f.find('مريضة'); assert(!f.calls.some(c => c[0] === 'directory' || c[0] === 'archive'), 'no patient search'); f.w.close();
  const o = await run('reception', false); assert.equal(o.d.documentElement.getAttribute('data-gs-patients'), '0'); await o.find('مريضة'); assert(!o.calls.some(c => c[0] === 'directory'), 'switch off (today): no patient search for the reception, and the box does not promise one'); o.w.close(); assert.match(fs.readFileSync(path.join(__dirname, '../config.js'), 'utf8'), /receptionPatientSearch: false/);
  assert.match(read('header-layout.js'), /data-gs-patients/); console.log('PASS the top search finds patients for the reception and promises none to who cannot see them');
})().catch(e => { console.error(e); process.exit(1); });
