// ci:fast
// «الرد على التعليقات والرسائل فقط» (comments_replier, migration 20261218430000): roles.js + the users screen (render-admin.js), real files, mocked Supabase (rule 9).
// - a user with ONLY the key sees exactly one tab «comments» (no home, no summary / production / review / publish / metaads / mediabuyer / admin / reports / guides / HR …) and lands on it;
// - the key on top of a base role (reception) keeps the base role's screens and adds only «comments»; the four original roles and everyone else are unchanged;
// - the users screen (super admin) shows the checkbox with its one-line explanation next to the other extra permissions; ticking / unticking calls addAdminExtraRole / removeAdminExtraRole;
// - the explanation text and the label are the owner-approved ones; the base-role list offers it too.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = () => new Promise(r => setTimeout(r, 20));
(async () => {
  const dom = new JSDOM('<main id="root"></main>', { runScripts: 'outside-only' }), w = dom.window, d = w.document, errors = [], calls = [];
  w.alert = s => errors.push(s); w.addEventListener('error', e => errors.push(e.message));
  const staff = { id: 'u1', name: 'مستخدم تجريبي', email: 'u1@example.invalid', role: 'reception', active: true, user_id: 'auth-u1', extra_roles: [] };
  w.SSMPDAuth = { currentAdmin: { id: 'super', role: 'super_admin' } };
  w.SSMPDDb = { listAdmins: async () => [staff], getAppSettings: async () => ({}), listBrandLogos: async () => [], updateAdmin: async (id, p) => { calls.push(['update', id, p]); Object.assign(staff, p); },
    addAdminExtraRole: async (id, r) => { calls.push(['add', id, r]); staff.extra_roles = [...staff.extra_roles, r]; }, removeAdminExtraRole: async (id, r) => { calls.push(['remove', id, r]); staff.extra_roles = staff.extra_roles.filter(x => x !== r); } };
  for (const f of ['roles', 'render-admin']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const R = w.SSMPDRoles;
  // --- roles: the one-screen user
  const only = { id: 'a', role: 'comments_replier', roles: ['comments_replier'], active: true };
  const TABS = ['home', 'summary', 'production', 'review', 'design', 'publish', 'comments', 'clinic_info', 'performance', 'metaads', 'mediabuyer', 'leads', 'admin', 'reports', 'human_resources', 'training_evaluation', 'system_guides', 'tasks', 'archive', 'patients', 'accounting', 'inventory', 'my_kpi', 'reception_services', 'booking_cash', 'indicator_reports', 'staff_kpi', 'price_lists', 'org_legal', 'instinct', 'contracting_entities', 'inpatient_services'];
  assert.deepEqual(TABS.filter(t => R.canSeeTab(only, t)), ['comments'], 'only «comments» for the key alone');
  assert.equal(R.defaultTab(only), 'comments'); assert.equal(R.isCommentsOnly(only), true);
  // --- on top of a base role: the base role's screens + comments, nothing else
  const rec = { id: 'b', role: 'reception', roles: ['reception', 'comments_replier'], active: true }, recPlain = { id: 'c', role: 'reception', roles: ['reception'], active: true };
  assert.equal(R.isCommentsOnly(rec), false); assert.equal(R.defaultTab(rec), R.defaultTab(recPlain), 'lands where a plain reception account lands');
  assert.deepEqual(TABS.filter(t => R.canSeeTab(rec, t) && !R.canSeeTab(recPlain, t)), ['comments'], 'the key adds exactly one tab');
  for (const t of ['production', 'review', 'design', 'publish', 'metaads', 'mediabuyer', 'admin', 'performance', 'summary']) assert.equal(R.canSeeTab(rec, t), false, 'reception + key does not open ' + t);
  // --- everyone else unchanged
  for (const [role, yes] of [['page_manager', true], ['approver', true], ['general_manager', true], ['super_admin', true], ['designer', false], ['reception', false], ['customer_service', false], ['accountant', false]])
    assert.equal(R.canSeeTab({ id: 'x', role, roles: [role], active: true }, 'comments'), yes, role + ' comments tab');
  assert.equal(R.label('comments_replier'), 'الرد على التعليقات والرسائل فقط'); assert.ok(Object.keys(R.ALL).includes('comments_replier'));
  // --- users screen
  w.SSMPDRenderAdmin.render(d.querySelector('#root')); await tick();
  const cb = d.querySelector('[data-extra-role-value="comments_replier"]'); assert.ok(cb, 'checkbox for the key'); assert.equal(cb.checked, false);
  const lab = cb.closest('label'); assert.match(lab.textContent, /الرد على التعليقات والرسائل فقط/);
  const note = d.querySelector('[data-comments-replier-note]'); assert.ok(note); assert.equal(note.textContent, 'تتيح للمستخدم قراءة التعليقات والرسائل على صفحات السوشيال ميديا والرد عليها فقط. لا تفتح له باقي أقسام المحتوى (الجدولة والإنتاج والنشر والإعدادات والتشغيل التلقائي).');
  assert.ok([...d.querySelectorAll('select[data-role] option')].some(o => o.value === 'comments_replier'), 'also offered as a base role');
  cb.click(); await tick(); assert.deepEqual(calls.pop(), ['add', 'u1', 'comments_replier']); assert.equal(d.querySelector('[data-extra-role-value="comments_replier"]').checked, true, 'ticked after the write');
  d.querySelector('[data-extra-role-value="comments_replier"]').click(); await tick(); assert.deepEqual(calls.pop(), ['remove', 'u1', 'comments_replier']); assert.equal(d.querySelector('[data-extra-role-value="comments_replier"]').checked, false);
  // a refusal from the server is shown and the box returns to its real state
  w.SSMPDDb.addAdminExtraRole = async () => { throw new Error('رفض السيرفر'); }; d.querySelector('[data-extra-role-value="comments_replier"]').click(); await tick();
  assert.ok(errors.some(e => /رفض السيرفر/.test(e)), 'server refusal shown'); assert.equal(d.querySelector('[data-extra-role-value="comments_replier"]').checked, false);
  errors.length = 0; assert.deepEqual(errors, []); w.close();
  console.log('PASS comments-replier UI: key alone = one tab «comments» and lands on it; on top of reception adds only that tab; other roles unchanged; users screen checkbox + explanation + add/remove + refusal');
})().catch(e => { console.error(e); process.exit(1); });
