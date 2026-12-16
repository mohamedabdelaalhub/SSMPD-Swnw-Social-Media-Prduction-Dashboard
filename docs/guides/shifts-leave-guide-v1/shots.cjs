// «دليل الورديات والإجازات والأذونات والسلف» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the
// phone screen with numbered call-outs, docs/guides/README.md). The REAL HR screens at 390 × 844, scale 2, with every stylesheet
// of index.html, same pattern as docs/guides/hr-branches-guide-v1/shots.cjs:
//   * HR manager: «الموارد البشرية» (workforce-prices.js + hr-navigation.js) → «الحضور اللحظي» (hr-attendance-hub.js) →
//     «الورديات» (hr-shifts.js + hr-shift-swaps.js) and «أجازات المركز» (hr-closures.js); «الإجازات والطلبات» (request form + review);
//   * an employee without HR access: «إجازاتي وطلباتي», «ملفي الوظيفي» (leave balance), «حضوري ووردياتي» (swaps).
// Fake server answering like hr_workspace / hr_shifts_workspace / hr_shift_swaps_list / center_closures (same shapes as
// tests/hr-shifts-dom.cjs, tests/hr-shift-swaps-dom.cjs, tests/hr-closures-dom.cjs, tests/hr-requests-polish.cjs).
// The hub is opened straight on «الورديات» through SSMPDNavState (the old 'shifts' section key → presence + shifts tab), so the
// «الآن (مباشر)» tab (hr-presence.js, live fingerprint data) is never mounted. Test data only: fake names («موظف تجربة 1»),
// no patient, no live database. Writes <name>.png into .guide-out/shifts-leave-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/shifts-leave-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'shifts-leave-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [];
const T1 = '11111111-1111-4111-8111-111111111111', T2 = '22222222-2222-4222-8222-222222222222', T3 = '33333333-3333-4333-8333-333333333333';

// ── fake data (test names only)
const person = (i, extra) => Object.assign({ id: 'p' + i, admin_id: 'a' + i, full_name: 'موظف تجربة ' + i, code: 'EMP-00010' + i, kind: 'employee', department: i <= 2 ? 'الاستقبال' : 'التمريض',
  job_title: i <= 2 ? 'موظف استقبال' : 'تمريض', branch: 'الفرع الرئيسي - حدائق الأهرام', status: 'active', revision: 1, leave_balance: 30 - i, phone: '0100000000' + i }, extra || {});
const PEOPLE = [person(1), person(2), person(3), person(4)];
const REQUESTS = [
  { id: 'r1', person_id: 'p1', kind: 'leave', leave_type: 'annual', from_date: '2026-12-20', to_date: '2026-12-21', units: 2, status: 'pending', created_by: 'a1', note: 'ظروف عائلية',
    rule_breaks: ['short_notice'], rule_break_labels: ['إخطار أقل من المطلوب'], notice_reason: 'مناسبة عائلية مفاجئة' },
  { id: 'r2', person_id: 'p3', kind: 'permission', from_date: '2026-12-16', to_date: '2026-12-16', units: 2, status: 'pending', created_by: 'a3', note: 'مشوار للبنك', rule_break_labels: [] },
  { id: 'r3', person_id: 'p2', kind: 'advance', from_date: '2026-12-15', to_date: '2026-12-15', units: 2000, status: 'approved', created_by: 'a2', note: 'مصاريف مدرسة', review_note: 'موافق — الصرف من الحسابات', rule_break_labels: [] },
];
const HR = { can_manage: true, people: PEOPLE, requests: REQUESTS, attendance: [], documents: [], accounts: [], doctor_keys: [], employee_keys: [] };
const SHIFTS = { can_manage: true, today: '2026-12-16', templates: [
  { id: T1, name: 'صباحي', start_time: '09:00', end_time: '17:00', grace_minutes: 10, color: '#0F369D', active: true, overnight: false },
  { id: T2, name: 'مسائي', start_time: '15:00', end_time: '23:00', grace_minutes: 10, color: '#F15A22', active: true, overnight: false },
  { id: T3, name: 'ليلي', start_time: '23:00', end_time: '07:00', grace_minutes: 15, color: '#09A0BE', active: true, overnight: true }],
  people: [
    { id: 'p1', code: 'EMP-000101', full_name: 'موظف تجربة 1', department: 'الاستقبال', since: '2026-12-01', days: { 6: T1, 0: T1, 1: T1, 2: T1, 3: T1, 4: T1, 5: null } },
    { id: 'p2', code: 'EMP-000102', full_name: 'موظف تجربة 2', department: 'الاستقبال', since: '2026-12-01', days: { 6: T2, 0: T2, 1: T2, 2: T2, 3: T2, 4: null, 5: T2 } },
    // night then morning next day → «راحة أقل من 11 ساعة»
    { id: 'p3', code: 'EMP-000103', full_name: 'موظف تجربة 3', department: 'التمريض', since: '2026-12-01', days: { 6: T3, 0: T1, 1: T1, 2: null, 3: T1, 4: T1, 5: T1 } },
    { id: 'p4', code: 'EMP-000104', full_name: 'موظف تجربة 4', department: 'التمريض', since: null, days: {} }] };
const SWAPS = (me, hr, myPerson) => ({ can_manage: hr, me, my_person_id: myPerson,
  people: PEOPLE.map(p => ({ id: p.id, full_name: p.full_name, code: p.code })),
  swaps: [
    { id: 's1', kind: 'same_day', status: 'pending_partner', requester_id: 'p1', partner_id: 'p2', requester_name: 'موظف تجربة 1', partner_name: 'موظف تجربة 2', requester_admin: 'a1', partner_admin: 'a2', created_by: 'a1', day_a: '2026-12-19', note: 'ميعاد دكتور الصبح', plan: [] },
    { id: 's2', kind: 'cross_day', status: 'pending_manager', requester_id: 'p3', partner_id: 'p4', requester_name: 'موظف تجربة 3', partner_name: 'موظف تجربة 4', requester_admin: 'a3', partner_admin: 'a4', created_by: 'a3', partner_by: 'a4', day_a: '2026-12-22', day_b: '2026-12-23',
      plan: [{ person_id: 'p3', day: '2026-12-22', off: true }, { person_id: 'p3', day: '2026-12-23', off: false, shift: 'صباحي 09:00–17:00' }, { person_id: 'p4', day: '2026-12-23', off: true }, { person_id: 'p4', day: '2026-12-22', off: false, shift: 'صباحي 09:00–17:00' }] }],
  credits: [] });
const CLOSURES = (me, review, mine) => ({ me, can_add: true, can_review: review, closures: [
  { id: 'c1', name: 'إجازة تجربة — عيد', from_date: '2027-03-20', to_date: '2027-03-22', note: 'المركز كله مقفول', status: 'pending', created_by: 'hr1', created_by_name: 'موظف تجربة موارد بشرية', mine }] });

// ── one page = the HR screen loaded with the real scripts
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }
const JS = ['latin-digits', 'money-format', 'roles', 'hr/workforce-prices', 'hr/hr-attendance-core', 'hr/hr-mission', 'hr/hr-actions', 'hr/hr-shift-swaps', 'hr/hr-shifts', 'hr/hr-closures', 'hr/hr-attendance-hub', 'hr/hr-navigation']
  .map(f => 'assets/js/' + f + '.js').filter(f => fs.existsSync(path.join(ROOT, f)));
async function open(browser, host, who) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://' + host + '/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="view-container" style="padding:12px"></main></body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  const manager = who === 'hr';
  const F = manager
    ? { hr: HR, shifts: SHIFTS, swaps: SWAPS('hr1', true, null), closures: CLOSURES('hr1', false, true) }
    : { hr: Object.assign({}, HR, { can_manage: false, people: [PEOPLE[1]], requests: [
          { id: 'm1', person_id: 'p2', kind: 'leave', leave_type: 'annual', from_date: '2026-12-08', to_date: '2026-12-09', units: 2, status: 'approved', created_by: 'a2', note: 'سفر', review_note: 'موافق', rule_break_labels: [] },
          { id: 'm2', person_id: 'p2', kind: 'permission', from_date: '2026-12-16', to_date: '2026-12-16', units: 1, status: 'pending', created_by: 'a2', note: 'مشوار', rule_break_labels: [] },
          { id: 'm3', person_id: 'p2', kind: 'advance', from_date: '2026-12-15', to_date: '2026-12-15', units: 1500, status: 'rejected', created_by: 'a2', note: 'ظرف طارئ', review_note: 'مفيش عقد مرتب مربوط', rule_break_labels: [] }] }),
        shifts: SHIFTS, swaps: Object.assign(SWAPS('a2', false, 'p2'), { swaps: SWAPS('a2', false, 'p2').swaps.slice(0, 1) }), closures: CLOSURES('a2', false, false) };
  const admin = manager ? { id: 'hr1', name: 'موظف تجربة موارد بشرية', role: 'reception', has_hr_access: true } : { id: 'a2', name: 'موظف تجربة 2', role: 'reception', has_hr_access: false };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:${JSON.stringify(admin)}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};window.confirm=()=>true;
    window.__nav={hr:{section:${JSON.stringify(manager ? 'shifts' : 'requests')}}};window.SSMPDNavState={get:k=>window.__nav[k],set:(k,v)=>{window.__nav[k]=v;}};
    window.F=${JSON.stringify(F)};const cp=x=>JSON.parse(JSON.stringify(x));
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{
      if(fn==='hr_workspace')return {data:cp(F.hr)};if(fn==='hr_shifts_workspace')return {data:cp(F.shifts)};
      if(fn==='hr_shift_swaps_list')return {data:cp(F.swaps)};if(fn==='center_closures')return {data:cp(F.closures)};
      if(fn==='center_closure_bookings')return {data:[{day:'2027-03-20',bookings:4},{day:'2027-03-21',bookings:2}]};
      return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};` });
  for (const f of JS) await page.addScriptTag({ path: path.join(ROOT, f) });
  await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
  await page.waitForTimeout(800); page.errors = errors; return page;
}
async function shot(page, name, marks, fn) {
  try {
    if (fn) await fn();
    await page.evaluate(() => { const a = document.activeElement; if (a && a !== document.body && a.blur) a.blur(); });
    await page.waitForTimeout(350); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    // every mark must be inside the phone screen, or the number lands outside the picture
    const off = await page.evaluate(ms => ms.filter(m => { const e = Array.from(document.querySelectorAll(m.sel)).filter(x => x.getClientRects().length)[m.nth || 0]; if (!e) return false; const r = e.getBoundingClientRect(); return r.bottom < 0 || r.top > innerHeight || r.right < 0 || r.left > innerWidth; }).map(m => m.sel), marks || []);
    if (off.length) throw new Error('off screen: ' + off.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center', inline: 'center' }));
// wide HR tables (.wp-table, min-width 560px) scroll sideways on a phone: bring a cell of the far (left) columns into view, no vertical move
const inl = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'nearest', inline: 'center' }));
const top = (page, sel, gap) => page.locator(sel).first().evaluate((e, g) => { e.scrollIntoView({ block: 'start' }); const box = e.closest('.wp-overlay'); if (box) [box].concat(Array.from(box.querySelectorAll('*'))).forEach(x => { if (x.scrollHeight > x.clientHeight + 4 && x.contains(e)) x.scrollTop -= g; }); else scrollBy(0, -g); }, gap == null ? 90 : gap);
// first field of a modal: scroll the modal back to its very top, so the label is not hidden under the sticky modal header
const inTop = page => page.evaluate(() => document.querySelectorAll('.wp-overlay, .wp-overlay *').forEach(x => { if (x.scrollHeight > x.clientHeight + 4) x.scrollTop = 0; }));
// scroll ONLY the nearest sideways-scrolling box (the wide table), and only as far as needed, so the rest of the screen keeps its place
const side = (page, sel) => page.locator(sel).first().evaluate(e => { for (let x = e.parentElement; x && x !== document.body; x = x.parentElement) { if (x.scrollWidth > x.clientWidth + 4 && /auto|scroll/.test(getComputedStyle(x).overflowX)) {
  const r = e.getBoundingClientRect(), b = x.getBoundingClientRect(); if (r.left < b.left + 6) x.scrollLeft += r.left - b.left - 6; else if (r.right > b.right - 6) x.scrollLeft += r.right - b.right + 6; return; } } });
const tall = (page, h) => page.setViewportSize({ width: W, height: Math.min(h, 1150) });
const closeModals = page => page.evaluate(() => document.querySelectorAll('.wp-overlay').forEach(m => m.remove()));
const M = s => '.wp-overlay ' + s;

async function manager(browser) {
  const page = await open(browser, 'gshl.test', 'hr');
  await page.waitForSelector('[data-shifts-schedule]', { timeout: 15000 });
  // 1. getting there: «اليوم» → «الحضور اللحظي» → «الورديات»
  await shot(page, 'open-shifts', [{ sel: '[data-hr-group=today]', n: 1 }, { sel: '[data-hr-open=presence]', n: 2 }, { sel: '[data-att-tab=shifts]', n: 3 }], () => page.evaluate(() => scrollTo(0, 0)));
  // 2. shift types: «إضافة وردية»
  await shot(page, 'shift-add', [{ sel: '[data-shifts-templates] [data-shifts=tpl][data-id=""]', n: 1 }, { sel: '[data-shifts-tpl]', n: 2 }], () => center(page, '[data-shifts-templates]'));
  await page.click('[data-shifts-templates] [data-shifts=tpl][data-id=""]'); await page.waitForSelector(M('[name=start_time]'));
  await page.fill(M('[name=name]'), 'صباحي قصير'); await page.fill(M('[name=start_time]'), '08:00'); await page.fill(M('[name=end_time]'), '14:00'); await page.fill(M('[name=grace_minutes]'), '10');
  await shot(page, 'shift-form', [{ sel: M('[name=name]'), n: 1 }, { sel: M('[name=start_time]'), n: 2 }, { sel: M('[name=end_time]'), n: 3 }, { sel: M('[name=grace_minutes]'), n: 4 }, { sel: M('button[type=submit]'), n: 5 }],
    () => center(page, M('[name=grace_minutes]')));
  await closeModals(page);
  // 3. weekly schedule per employee
  await shot(page, 'schedule-grid', [{ sel: '[data-shifts-person] td.n > button[data-shifts=sched]', n: 1 }, { sel: '[data-shifts-person] .sc', n: 2 }],
    () => center(page, '[data-shifts-schedule]'));
  await page.locator('[data-shifts-person] td.n > button[data-shifts=sched][data-id=p4]').click(); await page.waitForSelector(M('[name=fill]'));
  await page.selectOption(M('[name=fill]'), T1);
  await shot(page, 'schedule-form-1', [{ sel: M('[name=fill]'), n: 1 }, { sel: M('[name=d6]'), n: 2 }], () => inTop(page));
  await shot(page, 'schedule-form-2', [{ sel: M('[name=d5]'), n: 3 }, { sel: M('[name=valid_from]'), n: 4 }, { sel: M('button[type=submit]'), n: 5 }], () => center(page, M('[name=valid_from]')));
  await closeModals(page);
  // 4. the one-line alerts above the grid
  await shot(page, 'shift-alerts', [{ sel: '[data-shifts-alerts] summary', n: 1 }], async () => { await page.evaluate(() => { const d = document.querySelector('[data-shifts-alerts]'); if (d) d.open = true; }); await top(page, '[data-shifts-alerts]', 150); });
  await page.evaluate(() => { const d = document.querySelector('[data-shifts-alerts]'); if (d) d.open = false; });
  // 5. shift swaps (HR view)
  await shot(page, 'swap-list', [{ sel: '[data-hr-shift-swaps] [data-swap=new]', n: 1 }, { sel: '[data-swap=approve][data-id=s2]', n: 2 }, { sel: '[data-swap=reject][data-id=s2]', n: 3 }],
    async () => { await top(page, '[data-hr-shift-swaps]', 20); await inl(page, '[data-swap=approve][data-id=s2]'); });
  await page.click('[data-hr-shift-swaps] [data-swap=new]'); await page.waitForSelector(M('[name=requester_id]'));
  await page.selectOption(M('[name=kind]'), 'same_day'); await page.selectOption(M('[name=requester_id]'), 'p1'); await page.selectOption(M('[name=partner_id]'), 'p2'); await page.fill(M('[name=day_a]'), '2026-12-26');
  await shot(page, 'swap-form', [{ sel: M('[name=kind]'), n: 1 }, { sel: M('[name=requester_id]'), n: 2 }, { sel: M('[name=partner_id]'), n: 3 }, { sel: M('[name=day_a]'), n: 4 }], () => inTop(page));
  await closeModals(page);
  await page.click('[data-swap=approve][data-id=s2]'); await page.waitForSelector(M('[name=note]'));
  await page.fill(M('[name=note]'), 'نفس القسم والتغطية كاملة');
  await shot(page, 'swap-approve', [{ sel: M('[name=note]'), n: 1 }, { sel: M('button[type=submit]'), n: 2 }]);
  await closeModals(page);
  // 6. center holidays: HR adds …
  await page.click('[data-att-tab=holidays]'); await page.waitForSelector('[data-closure=c1]');
  await shot(page, 'holidays', [{ sel: '[data-att-tab=holidays]', n: 1 }, { sel: '[data-closures=add]', n: 2 }], () => page.evaluate(() => scrollTo(0, 0)));
  await page.click('[data-closures=add]'); await page.waitForSelector(M('[name=from_date]'));
  await page.fill(M('[name=name]'), 'عيد تجربة'); await page.fill(M('[name=from_date]'), '2027-03-20'); await page.fill(M('[name=to_date]'), '2027-03-22');
  await shot(page, 'holiday-form', [{ sel: M('[name=name]'), n: 1 }, { sel: M('[name=from_date]'), n: 2 }, { sel: M('[name=to_date]'), n: 3 }, { sel: M('button[type=submit]'), n: 4 }], () => top(page, M('[name=name]')));
  await closeModals(page);
  // … a different super admin / general manager approves (the server says can_review)
  await page.evaluate(() => { F.closures.can_review = true; F.closures.me = 'gm1'; F.closures.closures[0].mine = false; });
  await page.click('[data-att-tab=holidays]'); await page.waitForSelector('[data-closure=c1] [data-closures=approve]'); await page.waitForSelector('[data-closures-bookings]').catch(() => {});
  await shot(page, 'holiday-approve', [{ sel: '[data-closure=c1] [data-closures=approve]', n: 1 }, { sel: '[data-closure=c1] [data-closures=reject]', n: 2 }, { sel: '[data-closure=c1] [data-closures-bookings]', n: 3 }],
    () => center(page, '[data-closure=c1]'));

  // 7. «الإجازات والطلبات»
  await page.click('[data-hr-group=time]'); await page.waitForTimeout(300); await page.click('[data-hr-open=requests]'); await page.waitForSelector('[data-hr-section=requests] [name=person_for_request]');
  await page.selectOption('[data-hr-section=requests] [name=person_for_request]', 'p1');
  await shot(page, 'req-open', [{ sel: '[data-hr-group=time]', n: 1 }, { sel: '[data-hr-open=requests]', n: 2 }, { sel: '[data-hr-section=requests] [name=person_for_request]', n: 3 }, { sel: '[data-hr-section=requests] [data-wp=request]', n: 4 }],
    () => page.evaluate(() => scrollTo(0, 0)));
  await page.click('[data-hr-section=requests] [data-wp=request]'); await page.waitForSelector(M('[name=kind]'));
  await shot(page, 'req-types', [{ sel: M('[name=kind]'), n: 1 }, { sel: M('[name=leave_type]'), n: 2 }], () => inTop(page));
  await page.fill(M('[name=from_date]'), '2026-12-27'); await page.fill(M('[name=to_date]'), '2026-12-29');
  await shot(page, 'req-leave', [{ sel: M('[name=from_date]'), n: 1 }, { sel: M('[name=to_date]'), n: 2 }, { sel: M('[name=units]'), n: 3 }, { sel: M('[data-leave-days]'), n: 4 }], () => center(page, M('[name=units]')));
  await page.fill(M('[name=note]'), 'إجازة سنوية');
  await shot(page, 'req-leave-rules', [{ sel: M('[name=note]'), n: 1 }, { sel: M('[name=notice_reason]'), n: 2 }, { sel: M('[data-leave-rules]'), n: 3 }], () => top(page, M('[name=note]'), 130));
  await shot(page, 'req-save', [{ sel: M('button[type=submit]'), n: 1 }], () => center(page, M('button[type=submit]')));
  await page.selectOption(M('[name=kind]'), 'permission'); await page.fill(M('[name=from_date]'), '2026-12-17'); await page.fill(M('[name=to_date]'), '2026-12-17'); await page.fill(M('[name=units]'), '2'); await page.fill(M('[name=note]'), 'مشوار ضروري');
  await shot(page, 'req-permission', [{ sel: M('[name=kind]'), n: 1 }, { sel: M('[name=from_date]'), n: 2 }, { sel: M('[name=units]'), n: 3 }, { sel: M('[name=note]'), n: 4 }], () => inTop(page));
  await page.selectOption(M('[name=kind]'), 'advance'); await page.fill(M('[name=units]'), '2000'); await page.fill(M('[name=note]'), 'مصاريف مدرسة');
  await shot(page, 'req-advance', [{ sel: M('[name=kind]'), n: 1 }, { sel: M('[name=units]'), n: 2 }, { sel: M('.wp-form > p.wp-wide:last-child'), n: 3 }], () => inTop(page));
  await closeModals(page);
  // 8. review
  await shot(page, 'req-review-list', [{ sel: '[data-hr-section=requests] [data-wp=request-review][data-id=r1]', n: 1 }], () => center(page, '[data-hr-section=requests] [data-wp=request-review][data-id=r1]'));
  await page.click('[data-hr-section=requests] [data-wp=request-review][data-id=r1]'); await page.waitForSelector(M('[data-review-summary]'));
  await page.fill(M('[name=review_note]'), 'موافق — الشغل متغطي');
  await shot(page, 'req-review', [{ sel: M('[data-review-summary]'), n: 1 }, { sel: M('p.wp-note'), n: 2 }, { sel: M('[name=decision]'), n: 3 }, { sel: M('[name=review_note]'), n: 4 }, { sel: M('button[type=submit]'), n: 5 }],
    () => top(page, M('[data-review-summary]'), 20));
  await closeModals(page);
  if (page.errors.length) console.log('manager page errors', page.errors.slice(0, 8));
  await page.close();
}

async function employee(browser) {
  const page = await open(browser, 'gshe.test', 'emp');
  await page.waitForSelector('[data-hr-section=requests] [name=person_for_request]', { timeout: 15000 });
  await page.selectOption('[data-hr-section=requests] [name=person_for_request]', 'p2');
  await shot(page, 'my-requests', [{ sel: '[data-hr-open=requests]', n: 1 }, { sel: '[data-hr-section=requests] [name=person_for_request]', n: 2 }, { sel: '[data-hr-section=requests] [data-wp=request]', n: 3 }, { sel: '[data-hr-section=requests] [data-hmi-open=self]', n: 4 }],
    async () => { await tall(page, 1000); await page.evaluate(() => scrollTo(0, 0)); });
  await page.setViewportSize({ width: W, height: H });
  await shot(page, 'my-status', [{ sel: '[data-hr-section=requests] .wp-table tbody tr:nth-child(2) td:nth-child(5)', n: 1 }, { sel: '[data-hr-section=requests] .wp-table tbody tr:nth-child(3) td:nth-child(5)', n: 2 }],
    () => center(page, '[data-hr-section=requests] .wp-table tbody tr:nth-child(2) td:nth-child(5)'));
  await page.click('[data-hr-open=people]'); await page.waitForTimeout(400);
  await page.click('.wp-card[data-wp=person][data-id=p2]'); await page.waitForSelector('[data-hr-person-panel=overview] .wp-facts');
  await shot(page, 'my-balance', [{ sel: '.wp-card[data-wp=person][data-id=p2]', n: 1 }, { sel: '[data-hr-person-panel=overview] .wp-facts > div:nth-child(9)', n: 2 }], async () => {
    await tall(page, 1150); await page.locator('.wp-card[data-wp=person][data-id=p2]').evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -16); }); });
  await page.setViewportSize({ width: W, height: H });
  await page.click('[data-hr-open=attendance]'); await page.waitForSelector('[data-hr-shift-swaps] [data-swap]');
  await shot(page, 'my-swaps', [{ sel: '[data-hr-shift-swaps] .wp-note', n: 1 }, { sel: '[data-swap=accept][data-id=s1]', n: 2 }, { sel: '[data-swap=decline][data-id=s1]', n: 3 }, { sel: '[data-hr-shift-swaps] [data-swap=new]', n: 4 }],
    async () => { await top(page, '[data-hr-shift-swaps]', 20); await side(page, '[data-swap=accept][data-id=s1]'); });
  if (page.errors.length) console.log('employee page errors', page.errors.slice(0, 8));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await manager(browser); await employee(browser); } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exit(1); });
