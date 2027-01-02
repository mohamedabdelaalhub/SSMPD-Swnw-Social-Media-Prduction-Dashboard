// ci:fast
// «مشرف النظام (اطّلاع فقط)» (system_supervisor, owner-approved mockup 2026-12-18; server: migration 20261218610000): the real files, mocked Supabase (rule 9 / 10).
// - roles.js: the supervisor alone sees reception + bookings/cash + guides, + accounting ONLY with sup_money; lands on reception; never HR, users, reports …;
//   every other role is unchanged;
// - users screen (super admin): the base-role list offers it; his row shows the note + the two owner switches (each click = updateAdmin {sup_money}/{sup_patients},
//   a server refusal is shown and the box goes back) + the fixed HR / edit-request lines, and NO extra-role checkboxes; other rows never offer the key as an extra role;
// - system-supervisor.js (lazy): the «👁 اطّلاع فقط» strip with ✕; write buttons in the open screen locked with 🔒 + reason (their handler never runs);
//   view / close / search buttons untouched; practice mode (body.practice-on) unlocks them; it does nothing for any other account;
// - app.js loads it lazily only for the supervisor;
// - modification-request.js: «كل الطلبات» shows with can_read_all, without the status / note / save / resend controls (only is_manager gets them).
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
(async () => {
  // ---------------- roles + users screen
  { const dom = new JSDOM('<main id="root"></main>', { runScripts: 'outside-only' }), w = dom.window, d = w.document, errors = [], calls = [];
    w.alert = s => errors.push(s);
    const sup = { id: 's1', name: 'مساعد تجريبي', email: 's1@example.invalid', role: 'system_supervisor', active: true, user_id: 'auth-s1', extra_roles: [], sup_money: false, sup_patients: false };
    const rec = { id: 'r1', name: 'استقبال تجريبي', email: 'r1@example.invalid', role: 'reception', active: true, user_id: 'auth-r1', extra_roles: [] };
    w.SSMPDAuth = { currentAdmin: { id: 'super', role: 'super_admin' } };
    w.SSMPDDb = { listAdmins: async () => [sup, rec], getAppSettings: async () => ({}), listBrandLogos: async () => [],
      updateAdmin: async (id, p) => { calls.push(['update', id, p]); if (w.__refuse) throw new Error(w.__refuse); Object.assign(id === 's1' ? sup : rec, p); },
      addAdminExtraRole: async (id, r) => { calls.push(['add', id, r]); }, removeAdminExtraRole: async (id, r) => { calls.push(['remove', id, r]); } };
    for (const f of ['roles', 'render-admin']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
    const R = w.SSMPDRoles;
    const TABS = ['home', 'summary', 'production', 'review', 'design', 'publish', 'comments', 'clinic_info', 'performance', 'metaads', 'mediabuyer', 'leads', 'admin', 'reports', 'human_resources', 'training_evaluation', 'system_guides', 'tasks', 'archive', 'patients', 'accounting', 'inventory', 'my_kpi', 'reception_services', 'booking_cash', 'indicator_reports', 'staff_kpi', 'price_lists', 'org_legal', 'instinct', 'contracting_entities', 'inpatient_services'];
    const s0 = { id: 'a', role: 'system_supervisor', roles: ['system_supervisor'], active: true, sup_money: false }, s1 = Object.assign({}, s0, { sup_money: true });
    assert.deepEqual(TABS.filter(t => R.canSeeTab(s0, t)), ['system_guides', 'reception_services', 'booking_cash'], 'money off: reception + bookings/cash + guides');
    assert.deepEqual(TABS.filter(t => R.canSeeTab(s1, t)), ['system_guides', 'accounting', 'reception_services', 'booking_cash'], 'money on: + accounting');
    assert.equal(R.canSeeTab(Object.assign({}, s1, { active: false }), 'reception_services'), false, 'inactive: nothing');
    assert.equal(R.defaultTab(s0), 'reception_services'); assert.equal(R.isSupervisor(s0), true);
    assert.equal(R.canModuleAction(s1, 'accounting', 'view'), true); assert.equal(R.canModuleAction(s1, 'accounting', 'create'), false); assert.equal(R.canModuleAction(s0, 'accounting', 'view'), false);
    assert.equal(R.canModuleAction(s1, 'human_resources', 'view'), false, 'HR never');
    assert.equal(R.label('system_supervisor'), 'مشرف النظام (اطّلاع فقط)');
    for (const role of ['reception', 'accountant', 'general_manager', 'super_admin', 'nursing', 'page_manager']) {
      const a = { id: 'x', role, roles: [role], active: true };
      assert.equal(R.isSupervisor(a), false); assert.ok(TABS.some(t => R.canSeeTab(a, t)), role + ' still has tabs');
    }
    assert.equal(R.canSeeTab({ id: 'x', role: 'reception', roles: ['reception'], active: true }, 'leads'), true, 'reception unchanged');
    // users screen
    const root = d.querySelector('#root'); w.SSMPDRenderAdmin.render(root); await tick();
    assert.ok([...d.querySelectorAll('select[data-role] option')].some(o => o.value === 'system_supervisor' && o.textContent === 'مشرف النظام (اطّلاع فقط)'), 'offered as a base role');
    assert.equal(d.querySelectorAll('[data-extra-role-value="system_supervisor"]').length, 0, 'never offered as an extra role');
    assert.equal(d.querySelectorAll('[data-extra-role="s1"]').length, 0, 'the supervisor gets no extra-role checkboxes');
    assert.ok(d.querySelectorAll('[data-extra-role="r1"]').length > 5, 'other rows keep their extra roles');
    const box = d.querySelector('[data-supervisor-box]'); assert.ok(box, 'supervisor box');
    assert.match(box.textContent, /لا يُجمع مع أي دور آخر/); assert.match(box.textContent, /الموارد البشرية والرواتب — غير متاح/); assert.match(box.textContent, /طلبات التعديل — اطّلاع فقط/);
    assert.match(d.querySelector('[data-supervisor-note]').textContent, /ولا يستطيع الحفظ أو التعديل أو التحصيل أو الاعتماد/);
    const swm = () => d.querySelector('[data-sup-key="sup_money"]'), swp = () => d.querySelector('[data-sup-key="sup_patients"]');
    assert.equal(swm().checked, false); assert.equal(swp().checked, false, 'both off by default');
    swm().click(); await tick(); assert.equal(JSON.stringify(calls.pop()), JSON.stringify(['update', 's1', { sup_money: true }])); assert.equal(swm().checked, true, 'money on after the write');
    swp().click(); await tick(); assert.equal(JSON.stringify(calls.pop()), JSON.stringify(['update', 's1', { sup_patients: true }])); assert.equal(swp().checked, true);
    swp().click(); await tick(); assert.equal(JSON.stringify(calls.pop()), JSON.stringify(['update', 's1', { sup_patients: false }])); assert.equal(swp().checked, false);
    w.__refuse = 'مفاتيح «مشرف النظام» يغيّرها المالك فقط'; swm().click(); await tick();
    assert.ok(errors.some(e => /المالك فقط/.test(e)), 'server refusal shown'); assert.equal(swm().checked, true, 'box back to the real state');
    w.close(); }

  // ---------------- the lazy screen layer
  const SHELL = '<header class="topbar"><div class="topbar-tools"><button data-practice-toggle>ادخل وضع التجربة</button></div></header>' +
    '<div id="view-container"><h2>حجوزات اليوم</h2>' +
    '<button id="b-save">احفظ</button><button id="b-new">+ حجز جديد</button><button id="b-collect">تحصيل</button><button id="b-arrive">تسجيل وصول</button>' +
    '<button id="b-recv">استلام</button><button id="b-appr">اعتماد</button><button id="b-cancel-bk">إلغاء الحجز</button>' +
    '<button id="b-log">سجل التحصيلات</button><button id="b-view">عرض</button><button id="b-x">✕</button><button id="b-cancel">إلغاء</button><button id="b-search">بحث</button><button id="b-details">تفاصيل الحجز</button></div>';
  const mk = (admin) => { const dom = new JSDOM('<body>' + SHELL + '</body>', { url: 'https://x.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window;
    w.SSMPDAuth = { currentAdmin: admin }; for (const f of ['roles', 'system-supervisor']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8')); return w; };
  { const w = mk({ id: 's1', role: 'system_supervisor', roles: ['system_supervisor'], active: true }), d = w.document, ran = [];
    d.querySelectorAll('#view-container button').forEach(b => b.addEventListener('click', () => ran.push(b.id)));
    assert.equal(w.SSMPDSupervisor.mount(), true);
    assert.ok(d.body.classList.contains('sup-ro'));
    const strip = d.querySelector('[data-sup-strip]'); assert.ok(strip && !strip.hidden, 'strip shown');
    assert.match(strip.textContent, /👁 اطّلاع فقط/); assert.match(strip.textContent, /حسابك للاطّلاع فقط؛ أزرار الحفظ والتحصيل غير متاحة\. للتجربة استخدم «ادخل وضع التجربة»\./);
    const LOCK = ['b-save', 'b-new', 'b-collect', 'b-arrive', 'b-recv', 'b-appr', 'b-cancel-bk'], FREE = ['b-log', 'b-view', 'b-x', 'b-cancel', 'b-search', 'b-details'];
    for (const id of LOCK) { const b = d.getElementById(id); assert.equal(b.disabled, true, id + ' locked'); assert.match(b.textContent, /^🔒 /, id + ' 🔒'); assert.equal(b.title, 'غير متاح: حسابك للاطّلاع فقط.'); }
    for (const id of FREE) { const b = d.getElementById(id); assert.equal(b.disabled, false, id + ' free'); assert.doesNotMatch(b.textContent, /🔒/); }
    assert.equal(d.querySelector('[data-practice-toggle]').disabled, false, 'practice button (top bar) never locked');
    // a locked button never runs its handler, even if a screen re-enables it
    const s = d.getElementById('b-save'); s.disabled = false; s.click(); assert.ok(!ran.includes('b-save'), 'guard stops the handler');
    d.getElementById('b-view').click(); d.getElementById('b-x').click(); assert.deepEqual(ran, ['b-view', 'b-x'], 'free buttons work');
    // a screen drawn later gets locked too
    const late = d.createElement('button'); late.id = 'b-late'; late.textContent = 'تسليم الوردية'; d.getElementById('view-container').appendChild(late); await tick(60);
    assert.equal(late.disabled, true, 'later button locked');
    // practice mode: everything back, strip hidden
    d.body.classList.add('practice-on'); await tick(60);
    for (const id of LOCK.concat('b-late')) { const b = d.getElementById(id); assert.equal(b.disabled, false, id + ' free in practice'); assert.doesNotMatch(b.textContent, /🔒/); }
    assert.equal(strip.hidden, true, 'strip hidden in practice');
    d.getElementById('b-collect').click(); assert.ok(ran.includes('b-collect'), 'works in practice');
    d.body.classList.remove('practice-on'); await tick(60);
    assert.equal(d.getElementById('b-collect').disabled, true, 'locked again on live'); assert.equal(strip.hidden, false);
    // ✕ hides the strip (rule 10)
    strip.querySelector('[data-sup-close]').click(); assert.equal(strip.hidden, true, '✕ hides the strip'); await tick(60); assert.equal(strip.hidden, true, 'stays hidden');
    w.close(); }
  { const w = mk({ id: 'r1', role: 'reception', roles: ['reception'], active: true }), d = w.document;
    assert.equal(w.SSMPDSupervisor.mount(), false, 'nothing for another account');
    assert.equal(d.querySelector('[data-sup-strip]'), null); assert.equal(d.getElementById('b-save').disabled, false); w.close(); }

  // ---------------- app.js loads it lazily, only for the supervisor
  { const app = fs.readFileSync('assets/js/app.js', 'utf8');
    assert.match(app, /if \(R\.isSupervisor && R\.isSupervisor\(admin\) && window\.SSMPDLazy\) window\.SSMPDLazy\.script\('assets\/js\/system-supervisor\.js\?v=[\w-]+'\)/);
    assert.ok(!fs.readFileSync('index.html', 'utf8').includes('system-supervisor.js'), 'not on the first page load');
    assert.ok(!fs.existsSync('assets/index/system-supervisor.js.json'), 'lazy, no index entry'); }

  // ---------------- edit requests: read-all without controls
  const SRC = fs.readFileSync('assets/js/modification-request.js', 'utf8');
  const ITEM = { id: 'q1', number: 7, created_by: 'x', created_by_name: 'موظف تجريبي', created_by_title: 'استقبال', screen: 'reception_services', screen_label: 'الاستقبال', body: 'زرار الطباعة لا يظهر', image_path: null, status: 'in_progress', status_note: 'جارٍ العمل عليه', mail_status: 'failed', created_at: '2026-12-18T10:00:00Z' };
  const mr = me => { const dom = new JSDOM('<body><div class="topbar"><div class="topbar-tools"></div></div></body>', { url: 'https://x.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, calls = [];
    w.SSMPDAuth = { currentAdmin: { id: 's1', name: 'مساعد', roles: ['system_supervisor'] } }; w.SSMPDToast = { show: () => {} };
    const data = { modification_request_mine: Object.assign({ used_today: 0, daily_limit: 20, items: [] }, me), modification_request_list: { counts: { all: 1, in_progress: 1 }, items: [ITEM] } };
    w.SSMPDDb = { client: { rpc: (n, a) => { calls.push(n); return Promise.resolve({ data: data[n] || {}, error: null }); } } };
    w.eval(SRC); return { w, calls }; };
  { const { w, calls } = mr({ is_manager: false, can_read_all: true }), d = w.document;
    await w.SSMPDModRequest.open('form'); await tick();
    const allTab = d.querySelector('[data-mr-go="all"]'); assert.ok(allTab, '«كل الطلبات» tab with can_read_all'); assert.equal(allTab.textContent, 'كل الطلبات');
    allTab.click(); await tick(60);
    assert.ok(calls.includes('modification_request_list'), 'list loaded');
    const P = d.querySelector('[data-mr-panel]');
    assert.match(P.textContent, /زرار الطباعة لا يظهر/); assert.match(P.textContent, /رد الإدارة: جارٍ العمل عليه/);
    assert.equal(P.querySelectorAll('[data-mr-status],[data-mr-note],[data-mr-act="save"],[data-mr-act="resend"]').length, 0, 'no status / note / save / resend controls');
    assert.match(P.querySelector('[data-mr-ro]').textContent, /🔒 تغيير الحالة والرد على الموظف للمالك والمدير العام فقط\./);
    assert.ok(P.querySelector('[data-mr-go="form"]'), 'he can still write his own request');
    const x = P.querySelector('[data-mr-close]'); assert.ok(x); x.click(); assert.equal(d.querySelector('[data-mr-pop]').hidden, true, '✕ closes'); w.close(); }
  { const { w } = mr({ is_manager: false }), d = w.document;
    await w.SSMPDModRequest.open('all'); await tick(60);
    assert.equal(d.querySelector('[data-mr-go="all"]'), null, 'plain employee: no «كل الطلبات»'); w.close(); }
  { const { w } = mr({ is_manager: true, can_read_all: true }), d = w.document;
    await w.SSMPDModRequest.open('all'); await tick(60);
    assert.ok(d.querySelector('[data-mr-status="q1"]') && d.querySelector('[data-mr-act="save"]') && d.querySelector('[data-mr-act="resend"]'), 'managers keep their controls');
    assert.equal(d.querySelector('[data-mr-ro]'), null); w.close(); }
  // the conversation under a request (item-talk.js): he reads it, with no comment box (the server answers can_write = false); a manager writes
  for (const boss of [false, true]) { const { w, calls } = mr({ is_manager: boss, can_read_all: true }), d = w.document, base = w.SSMPDDb.client.rpc;
    w.SSMPDDb.client.rpc = (n, a) => n === 'modification_request_talks' ? (calls.push(n), Promise.resolve({ data: { decider: false, can_write: boss, items: [{ id: 'q1', talk: [{ id: 1, by: 'reply', at: '2026-12-26T10:00:00Z', text: 'تعليق تجريبي' }], people: [] }] }, error: null })) : base(n, a);
    w.eval(fs.readFileSync('assets/js/item-talk.js', 'utf8'));
    await w.SSMPDModRequest.open('all'); await tick(60);
    const li = d.querySelector('[data-mr-item]'), box = li.querySelector('[data-itk="request:q1"]');
    assert.ok(box, 'conversation inside its request'); assert.match(box.textContent, /تعليق تجريبي/);
    assert.equal(!!box.querySelector('[data-i-com]'), boss, 'comment box only when the server lets him write');
    assert.equal(!!box.querySelector('[data-i-send]'), boss); assert.equal(!!li.querySelector('[data-mr-ro]'), !boss); w.close(); }
  console.log('PASS system-supervisor UI: tabs per sup_money, users-screen box + owner switches (+ refusal), no extra roles, lazy strip + 🔒 write buttons (guarded, unlocked in practice, ✕), edit requests read-all without controls');
})().catch(e => { console.error(e); process.exit(1); });
