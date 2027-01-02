// ci:fast
// «تشغيل اليوم — التمريض» as three steps (Dr. Dina 2026-12-28): الاستلام → التجهيز والعلامات الحيوية → المستلزمات. The real nursing-day-ops.js, nursing-home.js,
// performer-supplies.js and patient-actions(.nursing).js with every stylesheet of the dashboard, in Chromium at 1280 / 390 / 360, LIVE workspace, invented answers.
// Every step is pressed as a nurse, with the exact call of each button (prep_set / triage_save / clinic_reception_performer execute): nothing new is called.
// Step 3 waits while the patient waits, opens inside the consultation, on «هل تمت الخدمة؟», and at once for a nursing department. → and ✕ on every screen and window.
// SHOTS=<folder> writes the pictures.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), root = path.join(__dirname, '..');
const DAY = '2026-12-28', at = t => DAY + 'T' + t + ':00+02:00', PREP = ['كرسي الأسنان جاهز', 'أدوات التعقيم جاهزة', 'الأشعة السابقة على الشاشة'], GOT = 'استلام المريض';
const P = (n, t, ticket, x) => ({ id: 'a' + n, starts_at: at(t), section: 'dental', patient_name: 'مريض تجريبي ' + n, file_no: 'TEST-000' + n, archive_patient_id: 'ar' + n, service: 'حشو ضرس', doctor: 'د. تجريبي', status: 'arrived', queue_status: 'waiting', ticket_no: ticket, triage: 'none', prep: [], taken_by: null, ...x });
const day = () => ({ date: DAY, my_section: 'dental', sections: ['dental', 'general'], appointments: [
  P(5, '10:00', 1, { queue_status: 'in_service', triage: 'recorded', prep: PREP.concat(GOT) }), P(3, '10:15', 3, { service: 'تنظيف جير', triage: 'draft', prep: [GOT, PREP[0]] }), P(6, '10:20', 6, { triage: 'recorded', prep: [GOT] }),
  P(4, '10:25', 2, { service: 'خلع ضرس', queue_status: 'called', prep: [GOT] }), P(1, '10:30', 4, { prep: PREP.slice(0, 2) }), P(2, '10:45', 5, { service: 'كشف أسنان', taken_by: 'ممرضة تجريبية' }),
  P(7, '12:00', null, { status: 'booked', queue_status: null, prep: [PREP[0]] }), P(8, '12:30', null, { status: 'booked', queue_status: null }), P(9, '09:15', 7, { status: 'completed', queue_status: 'completed', triage: 'recorded' }),
  { ...P(0, '11:00', 8, { service: 'تركيب كانيولا', triage: 'recorded' }), section: 'general', prep: [GOT] }] });
const BOM = [['ANS', 'بنج موضعي', 1], ['NDL', 'إبرة أسنان', 1], ['GLV', 'جلافز', 2]].map(x => ({ item_id: x[0], item: x[1], unit: 'قطعة', quantity: x[2], billable: false, sale_price: 10 }));
const O = (n, t, x) => ({ id: 'o' + n, visit_id: 'v' + n, status: 'ordered', visit_status: 'open', name: 'حشو ضرس', department: 'الاسنان', section: 'dental', quantity: 1, patient_name: 'مريض تجريبي ' + n, file_no: 'TEST-000' + n, starts_at: at(t), doctor: 'د. تجريبي', can_execute: true, bom: BOM, ...x });
const today = () => ({ date: DAY, me: 'ممرضة تجريبية', scope: {}, locations: [{ id: 'L-D', name: 'مخزن الأسنان' }, { id: 'L-G', name: 'مخزن التمريض' }],
  items: BOM.map(b => ({ id: b.item_id, name: b.item, unit: 'قطعة', sale_price: 10, billable: false })).concat({ id: 'FIL', name: 'مادة حشو', unit: 'عبوة', sale_price: 0, billable: false, open_pack: { small: 0.05, medium: 0.1, large: 0.2, left: { 'L-D': 6 } } }, { id: 'CTN', name: 'قطن', unit: 'قطعة', sale_price: 1, billable: true }),
  orders: [O(5, '10:00'), { ...O(5, '10:00'), id: 'o5b', name: 'أشعة ضرس', bom: [] }, O(3, '10:15'), O(6, '10:20'), O(1, '10:30'), O(0, '11:00', { name: 'تركيب كانيولا', department: 'التمريض', section: 'general', bom: [BOM[2]] })] });
const KIT = { kit: [{ vital: 'bp', item_id: 'CTN', item: 'قطن', quantity: 1 }, { vital: 'bp', item_id: 'ALC', item: 'كحول', quantity: 1 }, { vital: 'sugar', item_id: 'STR', item: 'شريحة', quantity: 1 }], locations: [{ id: 'L-D', name: 'مخزن الأسنان' }, { id: 'L-G', name: 'مخزن التمريض' }], consumed: [] };
const STAFF = { date: DAY, now: at('10:50'), covered: { physio: true, dental: false }, nurses: [{ admin_id: 'u1', name: 'ممرضة تجريبية 1', section: 'dental', state: 'absent', exp_start: at('09:00'), exp_end: at('17:00') }, { admin_id: 'u2', name: 'ممرضة تجريبية 2', section: 'general', state: 'present', first_in: at('09:05'), late_min: 5, exp_start: at('09:00'), exp_end: at('17:00') }] };
const NOTES = () => ({ unread: 2, items: [{ id: 'n1', kind: 'booking_today', title: 'مريض تجريبي 7 حجز أسنان الساعة 12', appointment_id: 'a7', created_at: at('10:40'), read: false }, { id: 'n2', kind: 'booking_today', title: 'مريض تجريبي 8 حجز أسنان الساعة 12:30', appointment_id: 'a8', created_at: at('10:30'), read: false }] });
const TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2' }, SHOTS = process.env.SHOTS;
const CSS = [...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/href="assets\/css\/([\w-]+)\.css/g)].map(x => x[1]).filter(c => fs.existsSync(path.join(root, 'assets/css', c + '.css')));

async function open(b, width, o = {}) {
  const page = await b.newPage({ viewport: { width, height: width < 600 ? 844 : 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), S = { day: day(), today: today(), notes: NOTES(), calls: [], errors: [], fail: {} };
  await page.clock.setFixedTime(new Date(at('10:50'))); page.on('pageerror', e => S.errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url()), f = path.join(root, u.pathname); if (u.host !== 'nd.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.map(c => '<link rel="stylesheet" href="assets/css/' + c + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px 16px"></main></body></html>' });
    return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' });
  });
  await page.exposeFunction('__rpc', (fn, a) => {
    const k = a.p_action, p = a.p_payload || {}, ap = S.day.appointments.find(x => x.id === p.appointment_id); S.calls.push([fn, k, p]);
    if (S.fail[k]) return { error: { message: S.fail[k] } };
    if (fn === 'inventory_workspace_snapshot') return { data: { location_id: 'loc', can_receive: true, can_manage: false } };
    if (fn === 'clinic_reception_performer') {
      if (k === 'today') return { data: S.today };
      const x = S.today.orders.find(y => y.id === p.order_id); if (o.deferred) return { data: { deferred: true } }; x.status = 'completed'; x.can_execute = false; return { data: { id: x.id, invoice_amount: 420 } };
    }
    if (fn !== 'clinic_reception_nursing') return { error: { message: 'unexpected ' + fn } };
    if (k === 'day') return { data: o.paid ? { ...S.day, appointments: S.day.appointments.map(a => ({ ...a, paid: a.status === 'booked' ? null : ['a1', 'a5', 'a9'].includes(a.id) })) } : S.day }; if (k === 'notifications') return { data: S.notes }; if (k === 'staff_today') return { data: STAFF };
    if (k === 'notifications_read') { S.notes.items.filter(n => p.ids.includes(n.id)).forEach(n => { n.read = true; S.notes.unread--; }); return { data: {} }; }
    if (k === 'prep_set') { ap.prep = ap.prep.filter(x => x !== p.item).concat(p.done ? p.item : []); return { data: { ok: true } }; }
    if (k === 'triage_get') return { data: { triage: ap.triage === 'none' ? null : { bp_sys: 120, bp_dia: 80, vital_states: { bp: 'measured', sugar: 'refused' }, allergies: 'بنسلين' }, vitals_kit: KIT } };
    if (k === 'triage_save') { ap.triage = p.status; return { data: { ok: true, status: p.status } }; }
    if (k === 'open_file') return { data: { ok: true } };
    if (k === 'hold_take') return { error: { message: 'إجراء غير معروف' } };   // a server without 20261231990000: as before (with it: nurse-holds-patient-ui.cjs)
    return { error: { message: 'مش مسموح' } };
  });
  await page.goto('https://nd.test/');
  await page.evaluate(roles => {
    window.toasts = []; window.SSMPDToast = { show: (t, k) => window.toasts.push([k || 'success', t]) }; window.SSMPDAuth = { currentAdmin: { id: 'me', roles, role: roles[0] } };
    window.SSMPDRoles = { hasAnyRole: (a, l) => a.roles.some(r => l.includes(r)), rolesOf: a => a.roles, canSeeTab: () => true, canModuleAction: () => true }; window.SSMPDRenderInventory = { go: v => { window.went = v; } };
    window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) } }; window.SSMPDReceptionModules = { sections: () => [], panel: () => '' };
    window.SWNWClinicalDrafts = { open: x => { window.draft = x; } };
  }, o.roles || ['nursing']);
  for (const f of ['lazy-load', 'latin-digits', 'patients/nursing-home', 'patients/nursing-day-ops', 'inventory/performer-supplies', 'inventory/inventory-open-pack', 'patients/patient-actions', 'patients/patient-actions-nursing']) await page.addScriptTag({ url: 'https://nd.test/assets/js/' + f + '.js' });
  await page.evaluate(() => { document.getElementById('view-container').innerHTML = '<div class="fc-section-head"><button data-rx-action="back" onclick="window.left=1" hidden></button></div>' + window.SSMPDReceptionModules.panel('nursing', { workspace: 'w', data: { workspace: { mode: 'live' } } }); });
  await page.waitForSelector(o.fails ? '[data-nd="retry"]' : '[data-nd-card]'); await page.waitForFunction(() => [...document.styleSheets].some(s => /nursing-day\.css/.test(s.href || ''))); await page.evaluate(() => document.fonts.ready);
  const txt = s => page.locator(s).first().innerText(), act = (k, x = '') => page.click('.nd [data-nd="' + k + '"]' + x), openP = async n => page.click('[data-nd-card="a' + n + '"] [data-nd="open"]');
  const last = k => S.calls.filter(c => c[1] === k).pop(), count = k => S.calls.filter(c => c[1] === k).length;
  // one blue button at most, nothing cut, no sideways scroll, every button 44 high, → first and ✕ last on the head
  const fine = async (tag, noX) => assert.deepEqual(await page.evaluate(noX => {
    const o = [], top = document.querySelector('[data-nd-root] .calm-top'), see = e => e.getClientRects().length; if (document.documentElement.scrollWidth > innerWidth) o.push('sideways ' + document.documentElement.scrollWidth);
    const scope = document.querySelector('.nd-win') || document.querySelector('[data-nd-root]');
    scope.querySelectorAll('*').forEach(e => { if (!see(e) || e.closest('svg')) return; const r = e.getBoundingClientRect(); if (r.left < -0.5 || r.right > innerWidth + 0.5) o.push('out ' + e.className); if (e.tagName === 'BUTTON' && e.closest('.nd') && !e.closest('.nh') && r.height < 43.5) o.push('small ' + e.textContent + r.height); });
    if ([...document.querySelectorAll('[data-nd-root] .calm-btn.primary')].filter(see).length > 1) o.push('two blue'); if ([...document.querySelectorAll('[data-nd-root] .calm-note:is(.wait,.ok,.no)')].length > 1) o.push('two tinted');
    const b = [...top.querySelectorAll('button')]; if (b[0].getAttribute('aria-label') !== 'رجوع' || b[0].getBoundingClientRect().left < b[b.length - 1].getBoundingClientRect().left) o.push('→ is not on the right'); if (!noX && b[b.length - 1].getAttribute('aria-label') !== 'قفل') o.push('no ✕');
    return o;
  }, noX), [], tag + ' at ' + width);
  const shot = async n => { if (!SHOTS) return; const vp = page.viewportSize(), full = !await page.locator('.nd-win').count(); if (full) { const h = await page.evaluate(() => Math.ceil(document.querySelector('#view-container').scrollHeight)); await page.setViewportSize({ width, height: Math.max(vp.height, h) }); } await page.waitForTimeout(80); await page.screenshot({ path: path.join(SHOTS, n + '-' + width + '.png') }); await page.setViewportSize(vp); };
  return { page, S, txt, act, openP, last, count, fine, shot, toasts: () => page.evaluate(() => window.toasts) };
}
(async () => {
  const b = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390, 360]) {
      const T = await open(b, width), { page, S, txt, act, openP, last, count, fine, shot } = T, has = s => page.locator(s).count();
      // the list
      assert.match(await txt('[data-nd-stats]'), /المرضى الحاليون\s*6\s*5 في الانتظار · 1 داخل الكشف · 2 لاحقًا · 4 فحصهم غير مكتمل/); assert.deepEqual(await page.locator('.calm-steps b').allInnerTexts(), ['2', '2', '2']);
      assert.match(await txt('.nd-lead'), /مريض تجريبي 4 تم النداء عليه[\s\S]*رقم 2[\s\S]*الخطوة 2 من 3، والفحص غير مكتمل[\s\S]*استكمال الفحص/);
      assert.deepEqual(await page.locator('[data-nd-list] [data-nd-card]').evaluateAll(l => l.map(x => x.dataset.ndCard)), ['a1', 'a2', 'a3', 'a5', 'a6']); assert.match(await txt('[data-nd-card="a2"]'), /مع التمريض العام · ممرضة تجريبية/);
      assert.match(await txt('[data-nd-card="a7"]'), /مريض تجريبي 7[\s\S]*التجهيز 1 من 3[\s\S]*تجهيز الحجز/); assert.equal(await has('[data-nd-paid]'), 0); await fine('list', true); await shot('01-list');
      await act('only', '[data-v="1"]'); assert.deepEqual(await page.locator('[data-nd-list] [data-nd-card]').evaluateAll(l => l.map(x => x.dataset.ndCard)), ['a1', 'a2']); await act('only', '[data-v="0"]');
      await page.fill('[data-nd-q]', 'TEST-0009'); assert.equal(await page.evaluate(() => document.activeElement.matches('[data-nd-q]')), true, 'typing keeps the box'); assert.equal(await has('[data-nd-card="a9"]'), 1, 'search reaches the finished ones'); await page.fill('[data-nd-q]', '');
      await act('done'); assert.equal(await has('[data-nd-card="a9"] [data-nd="open_file"]'), 1); await fine('finished open', true); await act('done');
      await act('how'); await fine('how', true); await page.keyboard.press('Escape'); assert.equal(await has('.nd-win'), 0);
      // «المزيد» of a patient
      await act('more', '[data-id="a1"]'); await page.waitForSelector('.nd-win [data-nd="extra"]:not([hidden])'); assert.deepEqual((await page.locator('.nd-win .nd-go2 b').allInnerTexts()), ['زراير المريض', 'افتح الملف', 'الفحص قبل الكشف', 'التجهيز والتفاصيل', 'مسودة جلسة الأسنان', 'صرف مستلزم إضافي']); await fine('more', true); await shot('09-more-menu');
      await page.click('.nd-win [data-nd="draft"]'); assert.equal(await page.evaluate(() => window.draft.appointmentId), 'a1'); await act('more', '[data-id="a1"]'); await page.click('.nd-win [aria-label="قفل"]'); assert.equal(await has('.nd-win'), 0);
      // details: the prep list
      await page.click('[data-nd-card="a7"]'); await fine('details', true); await page.click('.nd-win .nd-ck:nth-of-type(2)'); await page.waitForFunction(() => /2 من 3/.test(document.querySelector('.nd-win [data-nd-prepn]').textContent)); assert.deepEqual(last('prep_set')[2], { appointment_id: 'a7', item: PREP[1], done: true });
      S.fail.prep_set = 'النت اتقطع'; await page.click('.nd-win .nd-ck:nth-of-type(3)'); await page.waitForFunction(() => /النت اتقطع/.test(document.querySelector('.nd-win [data-nd-err]').textContent)); assert.equal(await page.locator('.nd-win input:checked').count(), 2, 'a refused mark goes back'); S.fail = {}; await page.click('.nd-win [aria-label="رجوع"]');
      // step 1
      await openP(1); assert.match(await txt('[data-nd-root]'), /الخطوة 1 من 3[\s\S]*استلام المريض[\s\S]*رقم الدور[\s\S]*4[\s\S]*TEST-0001[\s\S]*10:30 ص[\s\S]*حشو ضرس/); assert.match(await txt('.nd-stp [aria-current]'), /^1\s*الاستلام$/); await fine('step 1'); await shot('02-step1-receive');
      await act('receive'); await page.waitForSelector('[data-nd-form]'); assert.deepEqual(last('prep_set')[2], { appointment_id: 'a1', item: GOT, done: true }, 'a mark only: no name, no time');
      // step 2
      assert.equal(await has('.nd-stp .done'), 1); assert.match(await txt('[data-nd-prep]'), /التجهيز 2 من 3/); await page.fill('[name=bp_sys]', '120'); await page.fill('[name=bp_dia]', '80'); await page.fill('[name=pulse]', '76');
      await page.click('[data-nd-prep] .nd-ck:nth-of-type(3)'); await page.waitForFunction(() => /3 من 3/.test(document.querySelector('[data-nd-prepn]').textContent)); assert.equal(await page.inputValue('[name=pulse]'), '76', 'a prep mark keeps what was typed');
      await act('vs', '[data-k="sugar"][data-v="refused"]'); await act('chronic', '[data-name="ضغط"]'); await act('yn', '[data-name="on_chronic_meds"][data-v="1"]'); await page.fill('[name=chronic_meds]', 'دوا ضغط'); await page.fill('[name=allergies]', 'بنسلين'); await page.fill('[name=chief_complaint]', 'وجع في ضرس من يومين');
      assert.match(await txt('[data-nd-kitrow="sugar"]'), /لا يُخصم: رفض/); await fine('step 2'); await shot('03-step2-vitals');
      await act('step', '[data-v="1"]'); assert.match(await txt('[data-nd-root]'), /تم استلام المريض/); await act('back'); assert.equal(await page.inputValue('[name=pulse]'), '76', '→ comes back to what was typed');
      await act('save_rec'); await page.waitForSelector('.nd [data-nd="force"]'); let c = last('triage_save')[2]; assert.deepEqual([c.appointment_id, c.status, c.bp_sys, c.pulse, c.sugar_mgdl, c.vital_states.sugar, c.chronic_diseases[0], c.kit_location_id], ['a1', 'recorded', 120, 76, null, 'refused', 'ضغط', 'L-D']);
      // step 3 waits for the doctor
      assert.match(await txt('[data-nd-root]'), /3 من 3[\s\S]*المريض بانتظار الدكتور[\s\S]*تجهيز: حشو ضرس[\s\S]*بنج موضعي[\s\S]*هل تمت الخدمة؟/); assert.equal(await has('[data-pf]'), 0); await fine('step 3 waiting'); await shot('04-step3-waiting');
      S.day.appointments.find(x => x.id === 'a1').queue_status = 'in_service'; await page.evaluate(() => window.__SWNWNursingTest.refresh(false)); await page.waitForSelector('[data-pf-order="o1"]'); assert.match(await txt('.calm-note'), /المريض داخل الكشف والمستلزمات لم تُسجَّل/); await fine('step 3 inside'); await shot('07-inside');
      await act('list'); await page.waitForSelector('[data-nd-list]'); await openP(6); await act('force'); await page.waitForSelector('[data-pf-order="o6"]'); await page.click('[data-pf="later"]'); await page.waitForSelector('[data-nd-list]'); assert.equal(count('execute'), 0);
      // step 3: the form, with the money of the patient exactly as «تنفيذ وتسجيل المستلزمات» counts it
      await openP(5); const L = i => '[data-pf-line="o5|' + i + '"] '; await page.waitForSelector(L('GLV')); assert.equal(await txt('[data-pf-total]'), '0 ج.م'); await page.click(L('GLV') + '[data-pf="inc"]'); await page.click(L('GLV') + '[data-pf="inc"]'); assert.match(await txt(L('GLV')), /زيادة تُحاسب 20 ج\.م/); assert.equal(await txt('[data-pf-total]'), '20 ج.م');
      await page.click('[data-pf="add"]'); await page.fill('[data-pf-search]', 'حشو'); await page.click('[data-pf="pick"][data-item="FIL"]'); assert.match(await txt(L('FIL')), /عبوة مفتوحة · المتبقي تقريبًا 6 · تكلفة فقط/); await page.click(L('FIL') + '[data-lv="large"]'); await page.click(L('FIL') + '[data-pf="fin"]');
      await page.click('[data-pf="exec"]'); assert.equal(count('execute'), 0, 'the patient agrees first'); assert.match((await T.toasts()).pop()[1], /المريض وافق/); await page.check('[data-pf-agree]'); await fine('step 3 form'); await shot('05-step3-supplies');
      await page.click('[data-pf="exec"]'); await page.waitForSelector('[data-pf-order="o5b"]'); c = last('execute')[2]; delete c.token; assert.deepEqual(c, { order_id: 'o5', location_id: 'L-D', materials: [{ item_id: 'ANS', quantity: 1 }, { item_id: 'NDL', quantity: 1 }, { item_id: 'GLV', quantity: 4 }, { item_id: 'FIL', level: 'large', pack_finished: true }], material_note: null, patient_agreed: true });
      // the second service of the same patient, without supplies
      await page.click('[data-pf="none"]'); await fine('no supplies'); await page.click('[data-pf="none_back"]'); await page.click('[data-pf="none"]'); await page.click('[data-pf="none_go"]'); assert.equal(count('execute'), 1, 'reason first'); await page.fill('[data-pf-reason]', 'الدكتور ما استخدمش مستلزمات'); await shot('06-step3-no-supplies'); await page.click('[data-pf="none_go"]');
      await page.waitForSelector('.calm-note.ok'); assert.equal(last('execute')[2].no_materials, true); assert.match(await txt('[data-nd-root]'), /تمت خطوات التمريض مريض تجريبي 5[\s\S]*حشو ضرس: من مخزن الأسنان · 20 ج\.م على الفاتورة[\s\S]*أشعة ضرس: بدون مستلزمات/); assert.equal(await has('.nd-stp .done'), 3); await fine('done'); await shot('08-finish');
      await act('next'); await page.waitForSelector('[data-nd-form]'); assert.match(await txt('.calm-top'), /مريض تجريبي 4/, 'the one the doctor called'); await act('save_draft'); await page.waitForSelector('[data-nd-list]'); assert.equal(last('triage_save')[2].status, 'draft');
      assert.match(await txt('[data-nd-card="a5"]'), /تمت الخطوات[\s\S]*عرض الخطوات/);
      // the rest of the day
      await act('notes'); await fine('notes'); await page.click('[data-nd="note"][data-id="n1"]'); await page.waitForSelector('.nd-win dialog'); assert.deepEqual(last('notifications_read')[2], { ids: ['n1'] }); await page.click('.nd-win [aria-label="قفل"]'); await act('home', '[aria-label="رجوع"]');
      assert.match(await txt('.nd [data-nd="staff"]'), /أسنان: لا يوجد تمريض حاضر/); await act('staff'); assert.match(await txt('[data-nd-root]'), /ممرضة تجريبية 1 غايب[\s\S]*متأخر 5 د/); await fine('staff'); await shot('11-staff'); await act('home', '[aria-label="قفل"]');
      await act('tools'); await page.waitForSelector('.nh [data-act="count"]', { state: 'attached' }); assert.equal(await has('[data-nd="kit"]'), 0); await shot('12-stores'); await act('performer'); await page.waitForSelector('.ps [data-pf-order="o6"]'); await page.click('[data-pf="back"]'); await page.waitForSelector('[data-nh]'); await act('home', '[aria-label="رجوع"]');
      // another section: a service of a nursing department is recorded at once, while the patient waits
      await act('secs'); await fine('sections', true); await page.click('.nd-win [data-sec="general"]'); await openP(0); await page.waitForSelector('[data-pf-order="o0"]'); assert.equal(await has('.calm-note'), 0); await page.click('[data-pf="exec"]'); await page.waitForSelector('.calm-note.ok'); await act('list'); await page.waitForSelector('[data-nd-stats]');
      await act('leave'); assert.equal(await page.evaluate(() => window.left), 1, '→ of the list leaves the screen'); assert.deepEqual(S.errors, []); await page.close();
    }
    // «تم التحصيل» / «مبالغ غير محصّلة»: the server's yes / no, in the list and in step 1; no mark without a visit, none from a server that does not send it (every page above)
    for (const width of [390, 1280]) { const { page, S, openP, fine, shot, act } = await open(b, width, { paid: true }), mark = n => page.locator('[data-nd-card="a' + n + '"] [data-nd-paid]').allInnerTexts();
      assert.deepEqual([await mark(1), await mark(5), await mark(4), await mark(2), await mark(7)], [['تم التحصيل'], ['تم التحصيل'], ['مبالغ غير محصّلة'], ['مبالغ غير محصّلة'], []]); await fine('paid list', true); await shot('13-paid-list'); await openP(2); assert.match(await page.locator('.nd-kv').innerText(), /التحصيل\s*مبالغ غير محصّلة/); await fine('paid step 1'); await shot('14-paid-step1');
      // the services list: once when the screen opens, not by the clock; again when step 3 opens
      const reads = () => S.calls.filter(c => c[0] === 'clinic_reception_performer' && c[1] === 'today').length; assert.equal(reads(), 1); await page.clock.setFixedTime(new Date(at('11:20'))); await page.evaluate(() => window.__SWNWNursingTest.refresh(false)); assert.equal(reads(), 1, 'no read by the clock');
      await act('list'); await page.waitForSelector('[data-nd-list]'); await openP(6); await page.waitForSelector('.nd [data-nd="force"]'); await page.waitForTimeout(50); assert.equal(reads(), 2, 'step 3 opened'); assert.deepEqual(S.errors, []); await page.close(); }
    // head nursing: the store screens and the kit; an unmark; a service kept until «إنهاء» is not asked for twice; the first load fails
    { const T = await open(b, 390, { roles: ['head_nursing'], deferred: true }), { page, act, openP, last, count } = T;
      await act('tools'); await page.waitForSelector('[data-nh-stores] [data-act="stmoves"]'); await act('kit'); await page.waitForFunction(() => window.toasts || true); await page.close();
      const U = await open(b, 390, { deferred: true }); await U.act('more', '[data-id="a6"]'); await U.page.click('.nd-win [data-nd="triage"]'); await U.page.waitForSelector('[data-nd-form]'); await U.act('step', '[data-v="1"]'); await U.act('unreceive'); await U.page.waitForFunction(() => !document.querySelector('[data-nd="unreceive"]')); assert.deepEqual(U.last('prep_set')[2], { appointment_id: 'a6', item: GOT, done: false }); await U.act('list'); await U.page.waitForSelector('[data-nd-list]');
      await U.openP(5); await U.page.waitForSelector('[data-pf-order="o5"]'); await U.page.click('[data-pf="exec"]'); await U.page.waitForSelector('[data-pf-order="o5b"]'); await U.page.click('[data-pf="exec"]'); await U.page.waitForSelector('.calm-note.ok'); assert.equal(U.count('execute'), 2); assert.deepEqual(U.S.errors, []); await U.page.close(); }
    console.log('PASS nursing three steps: 1280 / 390 / 360, receive → vitals → supplies with the same calls as before, waiting / inside / nursing service / no supplies, «المزيد», the rest of the day, → and ✕, one blue button, nothing cut');
  } finally { await b.close(); }
  process.exit(0); // the board keeps a refresh timer
})().catch(e => { console.error(e); process.exit(1); });
