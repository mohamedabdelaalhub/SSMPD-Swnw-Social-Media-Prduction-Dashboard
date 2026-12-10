// ci:fast
// «المستخدمون والصلاحيات» — one button per branch (owner 2026-12-10 via main chat 8: «عايز تصنيف الفروع في المستخدمين بحيث يبقي كل فرع
// ليه زرار جواه الموظفين»; migration 20261210600000 admin_users_branches; rules 9 / 11). The real render-admin.js (owner = super_admin,
// the only role with this screen) + admin-users-branches.js against a mocked admin_users_branches:
//   - buttons «كل الفروع (5)», «الفرع الرئيسي (n)», «زمزم (n)», «إدارة المجموعة (n)»; «كل الفروع» pressed by default = the full table;
//   - «زمزم» → only the Zamzam logins + the owner / FM (tagged «كل الفروع»);
//   - every row keeps all its controls (nothing removed); branch tags under the names; HR-file-on-another-branch warning;
//   - the choice is remembered (re-render opens on it); the server refusing → no buttons, the table unchanged.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('jsdom');
const tick = () => new Promise(r => setTimeout(r, 25));
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const admins = [
  { id: 'a-owner', name: 'المالك', email: 'o@example.invalid', role: 'super_admin', active: true, user_id: 'u1', extra_roles: [] },
  { id: 'a-fm', name: 'المدير المالي', email: 'f@example.invalid', role: 'financial_manager', active: true, user_id: 'u2', extra_roles: [] },
  { id: 'a-rec', name: 'استقبال سونو', email: 'r@example.invalid', role: 'reception', active: true, user_id: 'u3', extra_roles: [] },
  { id: 'a-zm', name: 'استقبال زمزم', email: 'z@example.invalid', role: 'reception', active: true, user_id: 'u4', extra_roles: [] },
  { id: 'a-move', name: 'ممرضة اتنقلت', email: 'm@example.invalid', role: 'nursing', active: true, user_id: 'u5', extra_roles: [] }];
const answer = { default_branch_id: SONO, branches: [{ id: SONO, name: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name: 'زمزم' }, { id: GR, name: 'إدارة المجموعة' }], rows: [
  { admin_id: 'a-owner', branch_ids: [SONO], explicit: false, sees_all: true, person_branch_id: null },
  { admin_id: 'a-fm', branch_ids: [SONO], explicit: false, sees_all: true, person_branch_id: null },
  { admin_id: 'a-rec', branch_ids: [SONO], explicit: false, sees_all: false, person_branch_id: SONO },
  { admin_id: 'a-zm', branch_ids: [ZM], explicit: true, sees_all: false, person_branch_id: ZM },
  { admin_id: 'a-move', branch_ids: [SONO], explicit: false, sees_all: false, person_branch_id: ZM }] };
async function page(refuse, store) {
  const dom = new JSDOM('<main id="root"></main>', { url: 'https://test.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document, errors = [], calls = [];
  if (store) for (const [k, v] of Object.entries(store)) w.localStorage.setItem(k, v);
  w.alert = s => errors.push(s); w.addEventListener('error', e => errors.push(e.message));
  w.SSMPDAuth = { currentAdmin: { id: 'a-owner', role: 'super_admin' } };
  w.SSMPDDb = { listAdmins: async () => admins.map(a => ({ ...a })), getAppSettings: async () => ({}), listBrandLogos: async () => [],
    client: { rpc: async (fn) => { calls.push(fn); return refuse ? { data: null, error: { message: 'ليس لديك صلاحية' } } : { data: answer, error: null }; } } };
  for (const f of ['roles', 'render-admin', 'admin-users-branches']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  w.SSMPDRenderAdmin.render(d.querySelector('#root')); await tick(); await tick();
  return { w, d, errors, calls, dom };
}
(async () => {
  let { w, d, errors, calls, dom } = await page(false);
  assert.deepEqual(calls, ['admin_users_branches']);
  const rows = () => [...d.querySelectorAll('#admin-users tr')].filter(tr => tr.querySelector('[data-role]'));
  const visible = () => rows().filter(tr => !tr.hidden).map(tr => tr.querySelector('[data-role]').getAttribute('data-role'));
  const controls = rows().map(tr => tr.querySelectorAll('input,select,button').length);
  const btn = t => [...d.querySelectorAll('[data-aub-branch]')].find(b => b.textContent.startsWith(t));
  assert.deepEqual([...d.querySelectorAll('[data-aub-branch]')].map(b => b.textContent), ['كل الفروع5', 'الفرع الرئيسي - حدائق الأهرام4', 'زمزم3', 'إدارة المجموعة2']);
  assert.equal(btn('كل الفروع').getAttribute('aria-pressed'), 'true', 'all by default'); assert.equal(visible().length, 5, 'full table');
  assert(d.querySelector('#admin-users h3').textContent.includes('كل المستخدمين (5)'), 'header unchanged');
  btn('زمزم').click();
  assert.deepEqual(visible(), ['a-owner', 'a-fm', 'a-zm'], 'Zamzam + see-all logins'); assert.equal(btn('زمزم').getAttribute('aria-pressed'), 'true');
  assert.equal(d.querySelector('[data-aub-empty]').hidden, true);
  btn('الفرع الرئيسي').click(); assert.deepEqual(visible(), ['a-owner', 'a-fm', 'a-rec', 'a-move']);
  btn('إدارة المجموعة').click(); assert.deepEqual(visible(), ['a-owner', 'a-fm']);
  btn('كل الفروع').click(); assert.equal(visible().length, 5);
  const tag = id => rows().find(tr => tr.querySelector(`[data-role="${id}"]`)).querySelector('td');
  assert.match(tag('a-owner').textContent, /كل الفروع/); assert.match(tag('a-zm').textContent, /زمزم/);
  assert.match(tag('a-move').textContent, /ملفه في الموارد البشرية على زمزم/, 'HR-file branch warning'); assert.equal(tag('a-rec').querySelector('[data-aub-warn]'), null);
  assert.deepEqual(rows().map(tr => tr.querySelectorAll('input,select,button').length), controls, 'every control kept');
  btn('زمزم').click(); assert.deepEqual(errors, []); dom.window.close();
  // remembered
  ({ d, dom } = await page(false, { 'ssmpd-admin-users-branch': ZM }));
  assert.equal([...d.querySelectorAll('[data-aub-branch]')].find(b => b.getAttribute('aria-pressed') === 'true').textContent.startsWith('زمزم'), true, 'remembered');
  dom.window.close();
  // refused → nothing added, table as before
  ({ d, dom, errors } = await page(true));
  assert.equal(d.querySelector('[data-aub-bar]'), null); assert.equal([...d.querySelectorAll('#admin-users tr')].filter(tr => tr.querySelector('[data-role]') && !tr.hidden).length, 5);
  assert.deepEqual(errors, []); dom.window.close();
  console.log('PASS admin users branches DOM: owner sees «كل الفروع (5)» + one button per branch with counts; each shows its logins (+ see-all owners / FM), tags + HR-file warning, every control kept, choice remembered, server refusal → table unchanged.');
})().catch(e => { console.error(e); process.exitCode = 1; });
