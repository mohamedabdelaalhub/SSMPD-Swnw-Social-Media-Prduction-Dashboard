// ci:fast
// «مستلزمات المريض» (request 63) in a real browser at 1280 and 390 with invented answers: step 3 of «تشغيل اليوم — التمريض» offers it only while the switch is on; recording, the
// same item asked twice, one token per request, correcting, no amount for nursing; then reception before «إنهاء الزيارة»: amounts, no price, already recorded, a cancelled service,
// refusing with a reason, the amount sent back is the one shown, closing the window keeps the visit open; «أصناف بلا سعر». SHOTS=<dir> writes pictures.
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), { chromium } = require('./helpers/page-playwright.cjs'), root = path.join(__dirname, '..');
const SHOTS = process.env.SHOTS, NOW = '2027-01-03T11:30:00+02:00', CSS = [...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/href="assets\/css\/([\w-]+)\.css/g)].map(x => x[1]), TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2' };
const ITEMS = [['i1', 'شاش معقم تجربة', 'قطعة', 48], ['i2', 'جوانتي تجربة باسم طويل للتأكد من عدم الخروج عن الشاشة', 'زوج', 30], ['i3', 'محلول تجربة', 'زجاجة', 6]].map(x => ({ id: x[0], name: x[1], unit: x[2], free: x[3] }));
function server(o) {
  const S = { on: o.on, lines: [], calls: [], n: 0, tokens: {} };
  const ctx = () => ({ open: true, visit_id: 'v1', patient: { name: 'مريض تجربة أول', file_no: 'T-101' }, orders: [{ id: 'o1', name: 'غيار تجربة', done: true, stores: ['s1'], kinds: { i1: 'patient', i2: 'included', i3: 'no_price' } }, { id: 'o2', name: 'كشف تجربة', done: false, stores: ['s1'], kinds: { i1: 'patient', i2: 'patient', i3: 'no_price' } }],
    stores: [{ id: 's1', name: 'مخزن التمريض', items: ITEMS }], lines: S.lines.filter(x => x.status !== 'withdrawn').map(x => ({ ...x, mine: true, can_undo: x.status === 'waiting' })) });
  S.rpc = (fn, a) => {
    if (fn === 'clinic_reception_nursing') return a.p_action === 'day' ? { data: { date: '2027-01-03', sections: ['general'], my_section: 'general', appointments: [{ id: 'a1', starts_at: NOW, section: 'general', patient_name: 'مريض تجربة أول', file_no: 'T-101', service: 'كشف تجربة', doctor: 'طبيبة تجربة', status: 'arrived', queue_status: 'in_service', ticket_no: 3, triage: 'recorded', paid: false, prep: ['استلام المريض'] }] } } : a.p_action === 'notifications' ? { data: { unread: 0, items: [] } } : { error: { message: 'x' } };
    if (fn === 'clinic_reception_performer') return { data: { orders: [], locations: [], items: [] } };
    if (fn === 'clinic_reception_finish_check') { S.calls.push(['check']); return { data: { visit_id: 'v1', missing: [], employee: 'استقبال تجربة' } }; }
    if (fn !== 'nurse_supplies') return { error: { message: 'x' } };
    const p = a.p; S.calls.push([a.p_action, p]);
    if (a.p_action === 'state') return { data: { on: S.on, record: true, confirm: false, parked: 2 } };
    if (a.p_action === 'context') return { data: ctx() };
    if (a.p_action === 'save') {
      if (S.cut) { S.cut = false; return { error: { message: 'Failed to fetch' } }; }
      const again = p.lines.some(l => S.lines.some(x => x.item_id === l.item_id && x.status !== 'withdrawn'));
      if (again && !p.again) return { error: { message: 'صنف «شاش معقم تجربة» مسجل من قبل في هذه الزيارة. أكّد أنها كمية أخرى.', hint: 'nurse_supplies_seen' } };
      if (!S.tokens[p.token]) { S.tokens[p.token] = 1; p.lines.forEach(l => { const i = ITEMS.find(z => z.id === l.item_id); S.lines.unshift({ id: 'L' + (++S.n), item_id: i.id, item: i.name, unit: i.unit, quantity: l.quantity, store: 'مخزن التمريض', service: 'غيار تجربة', by: 'ممرضة تجربة', at: NOW, status: 'waiting', note: null }); }); }
      return { data: ctx() };
    }
    if (a.p_action === 'undo') { const l = S.lines.find(x => x.id === p.id); l.status = 'withdrawn'; if (p.quantity) S.lines.unshift({ ...l, id: 'L' + (++S.n), quantity: p.quantity, status: 'waiting' }); return { data: ctx() }; }
    if (a.p_action === 'waiting') return { data: { visit_id: 'v1', open: true, orders: [{ id: 'o1', name: 'غيار تجربة' }], lines: S.desk || [] } };
    if (a.p_action === 'confirm') { if (S.price) { S.price = false; S.desk[0].unit_price = 12; S.desk[0].amount = 48; return { error: { message: 'تغيّر سعر «شاش معقم تجربة» بعد فتح القائمة. راجعها مرة أخرى.', hint: 'nurse_supplies_price' } }; } S.desk = []; return { data: { added: p.lines.length } }; }
    if (a.p_action === 'refuse' || a.p_action === 'park') { S.desk = S.desk.filter(x => x.id !== p.id); return { data: { ok: true } }; }
    if (a.p_action === 'parked') return { data: { rows: S.parked } };
    if (a.p_action === 'settle') { if ((p.note || '').length < 3) return { error: { message: 'اكتب ما تم بخصوص الصنف' } }; S.parked = []; return { data: { ok: true } }; }
  };
  return S;
}
async function open(br, width, S, roles) {
  const page = await br.newPage({ viewport: { width, height: width < 600 ? 844 : 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [], asked = [];
  await page.clock.setFixedTime(new Date(NOW)); page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => { const u = new URL(r.request().url()), f = path.join(root, u.pathname); if (u.host !== 'np.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.filter(c => fs.existsSync(path.join(root, 'assets/css', c + '.css'))).map(c => '<link rel="stylesheet" href="assets/css/' + c + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px 16px"></main></body></html>' });
    asked.push(u.pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' }); });
  await page.exposeFunction('__rpc', (fn, a) => S.rpc(fn, a)); await page.goto('https://np.test/');
  await page.evaluate(roles => { window.toasts = []; window.SSMPDToast = { show: (t, k) => window.toasts.push([k, t]) }; window.SSMPDAuth = { currentAdmin: { id: 'me', roles } }; window.SSMPDRoles = { hasAnyRole: (a, l) => a.roles.some(r => l.includes(r)) };
    window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) } }; window.SSMPDReceptionModules = { sections: () => [], panel: () => '' }; }, roles);
  for (const f of ['lazy-load', 'latin-digits', 'money-format', 'inventory/performer-supplies', 'patients/nursing-day-ops', 'reception/reception-visit-supplies']) await page.addScriptTag({ url: 'https://np.test/assets/js/' + f + '.js' });
  const fine = async (sel, what, money) => { await page.waitForTimeout(150); assert.deepEqual(await page.evaluate(([s, m]) => { const r = document.querySelector(s), bad = []; if (document.scrollingElement.scrollWidth > innerWidth + 1 || r.scrollWidth > r.clientWidth + 1) bad.push('sideways'); r.querySelectorAll('button,select').forEach(b => { const z = b.getBoundingClientRect(); if (z.width && (z.height < 44 || z.width < 44)) bad.push('small ' + b.textContent); }); if (/undefined|null|NaN|[٠-٩]/.test(r.innerText) || !m && /ج\.م/.test(r.innerText)) bad.push('words'); if (r.querySelectorAll('.calm-btn.primary').length > 1) bad.push('two blue'); return bad; }, [sel, money]), [], what + ' ' + width); };
  const shot = async n => { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, n + '-' + width + '.png') }); };
  return { page, errors, asked, fine, shot, txt: s => page.locator(s).first().innerText() };
}
const nursing = p => p.evaluate(() => { document.getElementById('view-container').innerHTML = window.SSMPDReceptionModules.panel('nursing', { workspace: 'w', data: { workspace: { mode: 'live' } } }); });
(async () => {
  const br = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    { const S = server({ on: false }), x = await open(br, 390, S, ['nursing']); await nursing(x.page); await x.page.click('[data-nd="open"]'); await x.page.waitForSelector('.nd-foot'); await x.page.waitForTimeout(200); assert.equal(await x.page.locator('[data-nd="psup"]').count(), 0, 'switch off: nothing is offered'); assert.equal(S.calls.filter(c => c[0] === 'state').length, 1); assert(!x.asked.some(f => /nursing-patient-supplies/.test(f))); assert.deepEqual(x.errors, []); await x.page.close(); }
    for (const width of [1280, 390]) {
      const S = server({ on: true }), x = await open(br, width, S, ['nursing']), { page } = x, R = '[data-np-screen]';
      await nursing(page); await page.click('[data-nd="open"]'); await page.waitForSelector('[data-nd="psup"]'); await x.shot('1-step3'); await page.click('[data-nd="psup"]'); await page.waitForSelector(R + ' [data-box="form"]');
      assert.match(await x.txt(R), /مريض تجربة أول · ملف T-101/); assert(await page.locator('[data-np="save"]').isDisabled());
      await page.selectOption('[name="order"]', 'o1'); await page.fill('[name="q"]', 'معقم'); assert.equal(await page.locator('[data-np="pick"]').count(), 1); await page.click('[data-np="pick"]');
      await page.click('[name="q"]'); await page.click('[data-np="pick"][data-v="i2"]'); await page.click('[name="q"]'); await page.click('[data-np="pick"][data-v="i3"]'); await page.click('[data-np="more"][data-v="i1"]');
      assert.match(await x.txt('[data-np-row="i1"]'), /على حساب المريض · متاح 48/); assert.match(await x.txt('[data-np-row="i2"]'), /في سعر الخدمة/); assert.match(await x.txt('[data-np-row="i3"]'), /بدون سعر بيع/); await x.fine(R, 'form'); await x.shot('2-nurse-form');
      await page.fill('[name="qty"][data-v="i3"]', '٧'); await page.click('[data-np="save"]'); assert.match(await x.txt('[data-np-err]'), /المتاح من «محلول تجربة» في هذا المخزن 6/); assert.equal(S.calls.filter(c => c[0] === 'save').length, 0); await page.fill('[name="qty"][data-v="i3"]', '1');
      S.cut = true; await page.click('[data-np="save"]'); await page.waitForFunction(() => /انقطع الاتصال/.test(document.querySelector('[data-np-err]').textContent)); assert.equal(await page.locator('[data-np-row]').count(), 3, 'what she wrote is still there'); await page.click('[data-np="save"]'); await page.waitForSelector('[data-box="lines"]');
      const sv = S.calls.filter(c => c[0] === 'save').map(c => c[1]); assert.equal(sv[0].token, sv[1].token, 'the same request again'); assert.deepEqual(sv[1].lines, [{ item_id: 'i1', quantity: 2 }, { item_id: 'i2', quantity: 1 }, { item_id: 'i3', quantity: 1 }]); assert.equal(sv[1].again, false);
      assert.match(await x.txt('[data-box="lines"]'), /لدى الاستقبال/); await x.fine(R, 'lines'); await x.shot('3-nurse-sent');
      await page.click('[name="q"]'); await page.click('[data-np="pick"][data-v="i1"]'); await page.click('[data-np="save"]'); await page.waitForSelector('[data-np="again"]'); await x.fine(R, 'asked'); await page.click('[data-np="again"]'); await page.waitForFunction(() => document.querySelectorAll('[data-box="lines"] .np-r').length === 4); assert.equal(S.calls.filter(c => c[0] === 'save').pop()[1].again, true); assert.notEqual(S.calls.filter(c => c[0] === 'save').pop()[1].token, sv[0].token);
      await page.locator('[data-np="fix"]').first().click(); await page.click('[data-np="fixmore"]'); await page.click('[data-np="fixsave"]'); await page.waitForSelector('[name="fix"]', { state: 'detached' }); assert.equal(S.calls.filter(c => c[0] === 'undo')[0][1].quantity, 2);
      await page.locator('[data-np="fix"]').first().click(); await page.click('[data-np="fixdrop"]'); await page.waitForFunction(() => document.querySelectorAll('[data-box="lines"] .np-r').length === 3); assert(!('quantity' in S.calls.filter(c => c[0] === 'undo')[1][1]));
      { const k = S.lines.filter(l => l.status === 'waiting'); k[0].status = 'added'; k[1].status = 'refused'; k[1].note = 'نفس الكمية المسجلة من قبل'; } await page.locator('[data-np="back"]').first().click(); await page.click('[data-nd="psup"]'); await page.waitForSelector('[data-box="lines"]'); assert.match(await x.txt('[data-box="lines"]'), /أُضيف إلى الحساب[\s\S]*لم يُضَف[\s\S]*رد الاستقبال: نفس الكمية المسجلة من قبل/); assert.equal(await page.locator('[data-np="fix"]').count(), 1);
      assert.deepEqual(x.errors, []); await page.close();

      // reception, before «إنهاء الزيارة»
      const D = server({ on: true }), y = await open(br, width, D, ['reception']), q = y.page, W = '[data-ns-review] .calm-dlg', L = (id, item, kind, more) => ({ id, item, unit: 'قطعة', quantity: 1, store: 'مخزن التمريض', order_id: 'o1', service: 'غيار تجربة', order_status: 'completed', by: 'ممرضة تجربة', mine: false, at: NOW, again: false, kind, unit_price: null, amount: 0, seen: [], ...more });
      const finish = () => q.evaluate(() => { window.out = undefined; window.SSMPDVisitSupplies.finishGuard({ c: { modal: () => null }, workspace: 'w', payload: { appointment_id: 'a1' } }).then(g => { window.out = g; }, e => { window.out = 'E ' + e.message; }); });
      const out = async () => { await q.waitForFunction(() => window.out !== undefined); return q.evaluate(() => window.out); };
      D.desk = []; await finish(); assert.equal((await out()).ack, false); assert(!y.asked.some(f => /reception-nurse-supplies/.test(f)), 'nothing waits: nothing is loaded');
      const fill = () => { D.desk = [L('1', 'شاش معقم تجربة', 'patient', { quantity: 4, unit_price: 10, amount: 40 }), L('2', 'جوانتي تجربة', 'included', { quantity: 2 }), L('3', 'محلول تجربة', 'no_price'), L('4', 'قطن تجربة', 'patient', { unit_price: 7.5, amount: 7.5, again: true, seen: [{ how: 'service', service: 'غيار تجربة', by: 'ممرضة تجربة ثانية', at: NOW, quantity: 1 }] }), L('5', 'دواء تجربة', 'no_price_stop')]; };
      fill(); await finish(); await q.waitForSelector(W); await y.fine(W, 'desk', true); await y.shot('4-desk');
      assert.match(await y.txt(W), /شاش معقم تجربة × 4[\s\S]*40(\.00)? ج\.م[\s\S]*في سعر الخدمة[\s\S]*بدون سعر[\s\S]*الصنف مسجل من قبل في هذه الزيارة[\s\S]*ممرضة تجربة ثانية[\s\S]*لا يمكن إضافته قبل تحديد سعره/);
      assert(await q.locator('[data-ns="go"]').isDisabled(), 'undecided lines'); await q.locator('[data-ns="close"]').first().click(); assert.equal(await out(), null, 'closing the window keeps the visit open'); assert.equal(D.calls.filter(c => c[0] === 'confirm').length, 0);
      await finish(); await q.waitForSelector(W); await q.click('[data-ns="park"][data-v="5"]'); await q.waitForSelector('[data-ns-line="5"]', { state: 'detached' });
      await q.click('[data-ns="refuse"][data-v="4"]'); await q.click('[data-ns="refuse_go"]'); assert.match(await y.txt(W + ' .np-err'), /السبب/); await q.click('[data-ns="why"] >> nth=0'); await y.fine(W, 'refuse', true); await q.click('[data-ns="refuse_go"]'); await q.waitForSelector('[data-ns-line="4"]', { state: 'detached' }); assert.equal(D.calls.find(c => c[0] === 'refuse')[1].reason, 'نفس الكمية المسجلة من قبل');
      assert(await q.locator('[data-ns="go"]').isDisabled(), 'no price: she must say so'); await q.click('[data-ns="free"]'); assert(await q.locator('[data-ns="go"]').isDisabled(), 'the patient is told first'); await q.check('[name="agree"]'); assert.match(await y.txt('[data-ns="go"]'), /إضافة 40(\.00)? ج\.م إلى الحساب/); await y.shot('5-desk-ready');
      D.price = true; await q.click('[data-ns="go"]'); await q.waitForFunction(() => /تغيّر سعر/.test(document.querySelector('[data-ns-review] .np-err').textContent)); assert.match(await y.txt('[data-ns-total]'), /48/); assert.equal(await q.isChecked('[name="agree"]'), false, 'another amount is told again'); await q.check('[name="agree"]'); await q.click('[data-ns="go"]');
      const g = await out(); assert.equal(g.ack, false); const c = D.calls.filter(z => z[0] === 'confirm'); assert.deepEqual(c.map(z => z[1].lines[0].amount), [40, 48]); assert.deepEqual(c[1][1].lines.map(z => [z.id, z.again, z.free, z.order_id]), [['1', false, false, null], ['2', false, false, null], ['3', false, true, null]]); assert.equal(D.calls[D.calls.length - 1][0], 'check', 'the finish check runs again after the bill changed');
      D.desk = [L('6', 'شاش معقم تجربة', 'patient', { unit_price: 10, amount: 10, order_status: 'cancelled', order_id: 'o9' }), L('7', 'لاصق تجربة', 'patient', { unit_price: 5, amount: 5, mine: true })]; await finish(); await q.waitForSelector(W); assert.match(await y.txt(W), /أُلغيت الخدمة[\s\S]*سجّلته بنفسك/); await q.selectOption('[name="order"]', 'o1'); await y.fine(W, 'cancelled', true); assert(await q.locator('[data-ns="go"]').isDisabled(), 'her own line is for a colleague'); await q.keyboard.press('Escape'); assert.equal(await out(), null);
      assert.deepEqual(y.errors, []); await q.close();

      const P = server({ on: true }), z = await open(br, width, P, ['head_nursing']); P.parked = [{ id: 'p1', item: 'دواء تجربة', unit: 'علبة', quantity: 1, store: 'مخزن التمريض', service: 'غيار تجربة', file_no: 'T-101', by: 'ممرضة تجربة', parked_by: 'استقبال تجربة', at: NOW, priced: false }];
      await nursing(z.page); await z.page.click('[data-nd="tools"]'); await z.page.click('[data-nd="parked"]'); await z.page.waitForSelector('[data-np-parked] .np-r'); await z.page.click('[data-np="open"]'); await z.page.click('[data-np="settle"]'); await z.page.waitForFunction(() => /اكتب ما تم/.test(document.querySelector('[data-np-parked]').innerText)); await z.fine('[data-np-parked]', 'parked'); await z.shot('6-parked'); await z.page.fill('[name="note"]', 'حُدد السعر'); await z.page.click('[data-np="settle"]'); await z.page.waitForSelector('[data-empty]'); assert.deepEqual(z.errors, []); await z.page.close();
    }
    console.log('PASS «مستلزمات المريض» 1280/390: switch off, recording, asked twice, one token, correcting, reception review, no price, parked, closing keeps the visit open');
  } finally { await br.close(); }
})().catch(e => { console.error(e); process.exit(1); });
