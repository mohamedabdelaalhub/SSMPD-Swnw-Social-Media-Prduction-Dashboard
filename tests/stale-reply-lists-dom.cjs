// ci:fast
// Speed checklist item 20 (owner 2026-12-16), regression guard: when the search / page changes quickly, an older reply that arrives
// LATE must not overwrite the newer result. Audit result: these screens already draw each request into a fresh area, so a late reply
// lands in the old (detached) one and is never seen; this test keeps it that way. On these screens the list shows «بيحمّل…» while it loads; leaving the screen and coming back (or a
// refresh) while it loads starts a second request. Covers assets/js/patients/render-patients.js (أرشيف المرضى → تصفح) and assets/js/leads/render-leads.js
// (خدمة العملاء, الحجوزات الفعلية) in jsdom with the real modules: a search, then away and back while it loads; the second reply
// arrives first, then the first one — the screen keeps showing the newest result. A late error of an old request does not replace it either.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict');
const tick = (n = 40) => new Promise(r => setTimeout(r, n)), read = f => fs.readFileSync(f, 'utf8');
function gate() { const q = []; return { q, fn: params => new Promise((ok, fail) => q.push({ params, ok, fail })) }; }
function win(role) {
  const dom = new JSDOM('<main id="c"></main>', { url: 'https://x.test/', runScripts: 'outside-only' }), w = dom.window, errors = [];
  w.addEventListener('error', e => errors.push(e.message)); w.SSMPDToast = { show() {} }; w.confirm = () => false; w.alert = () => {};
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role, roles: [role], active: true } }; w.eval(read('assets/js/roles.js'));
  return { w, errors };
}
const lead = (id, name) => ({ id, customer_name: name, phone_raw: '0101234567' + id.slice(-1), source: 'whatsapp', current_status: 'booked', created_at: new Date().toISOString() });
const patient = (id, name) => ({ id, patient_code: 'P-2026-00000' + id.slice(-1), full_name: name, phone: '0101234567' + id.slice(-1), status: 'active', created_at: new Date().toISOString() });

async function search(c, input, btn, value) { c.querySelector(input).value = value; c.querySelector(btn).click(); await tick(10); }

(async () => {
  // ---- leads: «خدمة العملاء» and «الحجوزات الفعلية»
  for (const [sub, input, btn] of [['cs', '#cs-search', '#cs-search-btn'], ['booked', '#bk-search', '#bk-search-btn']]) {
    const { w, errors } = win('general_manager'), g = gate();
    const db = { listEmployees: async () => ({ employees: [] }), getLeadsStats: async () => ({ open: 0, closed: 0, booked: 0, by_status: [], by_acquisition_type: [], income_by_employee: [], income_by_department: [] }), getAppSettings: async () => ({}), listAllExperienceRatings: async () => [], listLeads: g.fn };
    w.SSMPDDb = new Proxy(db, { get: (t, k) => k in t ? t[k] : async () => ({}) }); w.SSMPDRenderPatients = { experienceRatingAvg: () => 0, openExperienceRatingFormModal() {} };
    w.eval(read('assets/js/leads/render-leads.js'));
    const c = w.document.querySelector('#c'); w.SSMPDRenderLeads.render(c); await tick();
    g.q.splice(0).forEach(x => x.ok({ leads: [lead('l0', 'أول تحميل')], total: 1 })); await tick();
    c.querySelector('[data-sub="' + sub + '"]').click(); await tick();
    g.q.splice(0).forEach(x => x.ok({ leads: [lead('l0', 'أول تحميل')], total: 1 })); await tick();
    assert.ok(c.querySelector(input), sub + ': search box');
    const other = sub === 'cs' ? 'booked' : 'cs', again = async () => { c.querySelector('[data-sub="' + other + '"]').click(); await tick(10); c.querySelector('[data-sub="' + sub + '"]').click(); await tick(10); };
    await search(c, input, btn, 'منى');
    await again();
    const pend = g.q.splice(0), mine = pend.filter(x => x.params.search === 'منى'), others = pend.filter(x => x.params.search !== 'منى');
    others.forEach(x => x.ok({ leads: [], total: 0 }));
    assert.equal(mine.length, 2, sub + ': two requests for this screen in flight'); const [older, newer] = mine;
    newer.ok({ leads: [lead('l2', 'نتيجة البحث الجديد')], total: 1 }); await tick();
    assert.match(c.textContent, /نتيجة البحث الجديد/);
    older.ok({ leads: [lead('l1', 'نتيجة البحث القديم')], total: 1 }); await tick();
    assert.match(c.textContent, /نتيجة البحث الجديد/, sub + ': the newer result stays');
    assert.doesNotMatch(c.textContent, /نتيجة البحث القديم/, sub + ': the late older reply is ignored');
    // a late error of an older request does not replace the newer result either
    await search(c, input, btn, 'كريم'); await again();
    { const p = g.q.splice(0), m = p.filter(x => x.params.search === 'كريم'); p.filter(x => x.params.search !== 'كريم').forEach(x => x.ok({ leads: [], total: 0 }));
      m[1].ok({ leads: [lead('l3', 'نتيجة ب')], total: 1 }); await tick(); m[0].fail(new Error('انقطع')); await tick(); }
    assert.match(c.textContent, /نتيجة ب/); assert.doesNotMatch(c.textContent, /انقطع/, sub + ': a late old error is ignored');
    // a single request still shows its error as before
    await search(c, input, btn, 'ج'); g.q.splice(0)[0].fail(new Error('خطأ حقيقي')); await tick();
    assert.match(c.textContent, /خطأ حقيقي/, sub + ': the current request still shows its error');
    assert.deepEqual(errors, []); w.close();
  }
  // ---- patients archive → تصفح
  {
    const { w, errors } = win('super_admin'), g = gate();
    const db = { getPatientArchiveStats: async () => ({ total_patients: 0, total_files: 0, pending_review: 0, recent_patients: [], recent_files: [] }), listPendingDoctorAssignments: async () => [], listAdminsBasic: async () => [], listPatientsArchive: g.fn };
    w.SSMPDDb = new Proxy(db, { get: (t, k) => k in t ? t[k] : async () => ({}) });
    w.eval(read('assets/js/patients/render-patients.js'));
    const c = w.document.querySelector('#c'); w.SSMPDRenderPatients.render(c); await tick(80);
    const browse = [...c.querySelectorAll('[data-sub]')].map(b => b.dataset.sub).find(t => /brows/i.test(t));
    c.querySelector('[data-sub="' + browse + '"]').click(); await tick();
    g.q.splice(0).forEach(x => x.ok({ patients: [patient('p0', 'أول تحميل')], total: 1 })); await tick(60);
    const dash = [...c.querySelectorAll('[data-sub]')].map(b => b.dataset.sub).find(t => t !== browse);
    await search(c, '#pt-search', '#pt-search-btn', 'منى');
    c.querySelector('[data-sub="' + dash + '"]').click(); await tick(10); c.querySelector('[data-sub="' + browse + '"]').click(); await tick(10);
    const mine = g.q.splice(0).filter(x => x.params.search === 'منى');
    assert.equal(mine.length, 2, 'patients: two requests in flight'); const [older, newer] = mine;
    newer.ok({ patients: [patient('p2', 'مريض البحث الجديد')], total: 1 }); await tick(60);
    older.ok({ patients: [patient('p1', 'مريض البحث القديم')], total: 1 }); await tick(60);
    assert.match(c.textContent, /مريض البحث الجديد/); assert.doesNotMatch(c.textContent, /مريض البحث القديم/, 'patients: the late older reply is ignored');
    assert.deepEqual(errors, []); w.close();
  }
  console.log('PASS stale replies: patients browse, leads customer service and booked keep the newest search result; a late older reply or error is ignored; the current request still shows its error.');
})().catch(e => { console.error(e); process.exit(1); });
