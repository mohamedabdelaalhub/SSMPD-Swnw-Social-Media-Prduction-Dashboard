// Invented answers of public.nursing_stores (20261227190000) in its exact shape (tests/head-nurse-stores-sql.cjs pins the keys), and a page with the real nursing screen around it.
const fs = require('fs'), path = require('path'), root = path.join(__dirname, '..', '..');
const TODAY = '2026-12-27', at = (d, t) => d + 'T' + t + ':00+02:00', move = n => new Date(Date.parse(TODAY + 'T12:00:00Z') + n * 864e5).toISOString().slice(0, 10);
const nurse = n => ({ id: 'n' + n, name: 'ممرضة تجربة ' + n });
function moves(p) {
  const S = (key, issued, wasted, services, recorded) => ({ key, issued, wasted, services, recorded });
  const P = (n, section, recorded, total, t, saves) => ({ ...nurse(n), section, total, recorded, saves: saves == null ? recorded : saves, last_at: t && at(TODAY, t) });
  const M = (t, kind, item, quantity, section, n, x) => ({ at: at(TODAY, t), kind, item, unit: 'قطعة', quantity, store: 'مخزن التمريض', to_store: null, section, who: 'ممرضة تجربة ' + n, reason: null, ...x });
  const list = [M('11:24', 'issue', 'شاش معقم تجربة', 4, 'dental', 4), M('11:10', 'waste', 'جوانتي تجربة', 2, 'dental', 3, { reason: 'العلبة اتقطعت' }), M('10:52', 'issue', 'سرنجة تجربة', 1, 'general', 1),
    M('10:30', 'transfer', 'كريم تجربة', 3, 'general', 1, { to_store: 'مخزن التجميل' }), M('10:05', 'issue', 'قطن تجربة', 2.5, 'physio', 6), M('09:40', 'back', 'بلاستر تجربة', 1, 'beauty', 5), M('09:20', 'expired', 'محلول تجربة', 1, 'general', 2)];
  const miss = (n, section, k) => Array.from({ length: k }, (_, i) => ({ nurse: n && 'n' + n, section, service: 'خدمة تجربة ' + (i + 1), file_no: 'T-10' + n + i, at: at(TODAY, '0' + (8 + i % 2) + ':1' + i) }));
  return { today: TODAY, from: p.from, to: p.to, sections: [S('general', 26, 1, 14, 13), S('dental', 19, 2, 10, 7), S('physio', 8, 0, 9, 9), S('beauty', 6, 0, 5, 2)],
    people: [P(3, 'dental', 3, 6, '10:05'), P(5, 'beauty', 2, 5, '09:40'), P(2, 'general', 5, 6, '11:02'), P(1, 'general', 8, 8, '10:52'), P(6, 'physio', 9, 9, '11:20'), P(4, 'dental', 4, 4, '11:24'), P(7, 'general', 0, 0, '08:15', 2)],
    missing: [...miss(3, 'dental', 3), ...miss(5, 'beauty', 3), ...miss(2, 'general', 1)], moves_total: list.length, moves: list };
}
function waste(p) {
  const W = (d, t, item, quantity, unit, section, n, reason, x) => ({ at: at(d, t), kind: reason ? 'waste' : 'expired', item, unit, quantity, store: section === 'dental' ? 'مخزن الأسنان' : 'مخزن التمريض', section, reason, who: 'ممرضة تجربة ' + n, ...x });
  const rows = [W(TODAY, '11:10', 'جوانتي تجربة', 2, 'حتة', 'dental', 3, 'العلبة اتقطعت'), W(TODAY, '09:35', 'بنج تجربة', 1, 'أمبول', 'dental', 4, 'انكسر'), W(TODAY, '09:10', 'شاش معقم تجربة', 1, 'علبة', 'general', 1, 'اتفتحت وما استخدمتش'),
    W('2026-12-24', '14:15', 'دواء تجربة 1', 6, 'أمبول', 'general', 2, null, { store: 'مخزن الأدوية' }), W('2026-12-22', '16:40', 'جل تجربة', 1, 'عبوة', 'physio', 6, 'وقعت'), W('2026-12-20', '12:00', 'دواء تجربة 7', 2, 'علبة', 'general', 2, null, { store: 'مخزن الأدوية' }), W('2026-12-02', '10:00', 'كريم تجربة', 1, 'أنبوبة', 'beauty', 5, 'اتفتح غلط')]
    .filter(r => r.at.slice(0, 10) >= p.from && r.at.slice(0, 10) <= p.to);
  return { today: TODAY, from: p.from, to: p.to, total: rows.length, rows, last_at: at(TODAY, '11:10') };
}
function expiry() {
  const until = '2027-03-27', E = (item, quantity, unit, date, store, lot, medicine) => ({ item, unit, quantity, store, lot, expiry: date, days: date ? Math.round((Date.parse(date) - Date.parse(TODAY)) / 864e5) : null, medicine, state: !date ? 'none' : date < TODAY ? 'expired' : date <= until ? 'soon' : 'later' });
  const rows = [E('دواء تجربة 1', 3, 'علبة', '2026-12-20', 'مخزن الأدوية', 'T-101', true), E('دواء تجربة 2', 8, 'أمبول', '2027-01-12', 'مخزن الأدوية', 'T-114', true), E('دواء تجربة 3', 2, 'علبة', '2027-01-31', 'مخزن الأسنان', 'T-120', true),
    E('شاش تجربة', 12, 'علبة', '2027-02-28', 'مخزن التمريض', 'T-131', false), E('دواء تجربة 5', 5, 'علبة', '2027-03-15', 'مخزن الأدوية', 'T-133', true)];
  for (let i = 0; i < 23; i++) rows.push(E('صنف تجربة ' + (i + 6), 20 + i, 'قطعة', '2027-0' + (6 + i % 4) + '-1' + (i % 9), i % 2 ? 'مخزن التمريض' : 'مخزن الأدوية', 'T-' + (140 + i), i % 2 === 0));
  rows.sort((a, b) => a.expiry < b.expiry ? -1 : 1);
  rows.push(E('جوانتي تجربة', 40, 'حتة', null, 'مخزن التمريض', 'T-190', false), E('قطن تجربة', 9, 'علبة', null, 'مخزن الأسنان', null, false));
  return { today: TODAY, until, rows };
}
// a small public.nurse_waste (20270103100000) in its exact shape (tests/nurse-waste-entry-sql.cjs pins the keys). It keeps the shelf, so the screen is seen after a save.
function nurseWaste(o) {
  const items = () => [{ id: 'i1', name: 'جوانتي تجربة', unit: 'حتة', quantity: 30, lots: [] }, { id: 'i2', name: 'بنج تجربة', unit: 'أمبول', quantity: 9, lots: [{ id: 'l1', lot: 'T-101', expiry: '2026-12-20', expired: true, quantity: 2 }, { id: 'l2', lot: 'T-114', expiry: '2027-06-10', expired: false, quantity: 7 }] },
    { id: 'i3', name: 'شاش معقم تجربة', unit: 'علبة', quantity: 1.5, lots: [{ id: 'l3', lot: null, expiry: '2027-03-01', expired: false, quantity: 1.5 }] }, ...Array.from({ length: 9 }, (_, i) => ({ id: 'x' + i, name: 'صنف تجربة ' + (i + 1), unit: 'قطعة', quantity: 5 + i, lots: [] }))];
  const E = (id, d, t, item, quantity, unit, n, reason, status, x) => ({ id, at: at(d, t), item, unit, quantity, store: 'مخزن الأسنان', lot: null, reason, who: 'ممرضة تجربة ' + n, status, review_note: null, reviewed_at: null, reviewer: null, returned: 0, ...x });
  const db = { stores: [{ id: 's1', name: 'مخزن الأسنان', items: items() }, { id: 's2', name: 'مخزن الأدوية', items: [{ id: 'i2', name: 'بنج تجربة', unit: 'أمبول', quantity: 40, lots: [{ id: 'l2', lot: 'T-114', expiry: '2027-06-10', expired: false, quantity: 40 }] }] }], can_review: true, saved: {}, ...o,
    rows: [E('e1', TODAY, '11:10', 'جوانتي تجربة', 2, 'حتة', 3, 'تمزق أو كسر — العلبة اتقطعت', 'new'), E('e2', TODAY, '09:35', 'بنج تجربة', 1, 'أمبول', 4, 'تمزق أو كسر', 'new', { lot: 'T-114' }), E('e3', TODAY, '09:10', 'شاش معقم تجربة', 1, 'علبة', 1, 'فُتح ولم يُستخدم', 'seen', { store: 'مخزن التمريض' }),
      E('e4', '2026-12-22', '16:40', 'جل تجربة', 1, 'عبوة', 6, 'وقعت', 'wrong', { store: 'مخزن التمريض', review_note: 'العبوة لسه سليمة', returned: 1 })] };
  return p => {
    const a = p.p_action, x = p.p;
    if (a === 'context') return { today: TODAY, stores: db.stores, mine: db.mine || db.rows.slice(1, 4) };
    if (a === 'list') return { can_review: db.can_review, waiting: db.rows.filter(r => r.status === 'new'), rows: db.rows.filter(r => r.at.slice(0, 10) >= x.from && r.at.slice(0, 10) <= x.to) };
    if (a === 'save') {
      if (db.saved[x.token]) return db.saved[x.token];
      const s = db.stores.find(z => z.id === x.store), i = s.items.find(z => z.id === x.item), l = i.lots.find(z => z.id === x.lot); if (x.quantity > (l || i).quantity) throw Error('الرصيد المتاح في المخزن لا يكفي أو التشغيلات منتهية');
      i.quantity -= x.quantity; if (l) l.quantity -= x.quantity; const r = E('n' + db.rows.length, TODAY, '11:30', i.name, x.quantity, i.unit, 3, x.note || 'كلام', 'new', { store: s.name }); db.rows.unshift(r); db.mine = [r, ...(db.mine || db.rows.slice(2, 5))]; return db.saved[x.token] = r;
    }
    const r = db.rows.find(z => z.id === x.id); if (a === 'seen') r.status = 'seen'; else Object.assign(r, { status: 'wrong', review_note: x.reason, returned: x.quantity }); return r;
  };
}
const NONE = { moves: p => ({ today: TODAY, ...p, sections: ['general', 'dental', 'physio', 'beauty'].map(key => ({ key, issued: 0, wasted: 0, services: 0, recorded: 0 })), people: [], missing: [], moves_total: 0, moves: [] }),
  waste: p => ({ today: TODAY, ...p, total: 0, rows: [], last_at: null }), expiry: () => ({ today: TODAY, until: '2027-03-27', rows: [] }) };
const TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2', '.svg': 'image/svg+xml' };
// every stylesheet of the dashboard, in its order: the look is checked as staff see it
const CSS = [...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/href="assets\/css\/([\w-]+)\.css/g)].map(x => x[1]);
async function open(browser, o) {
  const page = await browser.newPage({ viewport: { width: o.width, height: o.width < 600 ? 844 : 900 }, deviceScaleFactor: o.scale || 1 }), errors = [], calls = [], asked = [], answer = { moves, waste, expiry, ...o.answer }, nurse = []; answer.nurse = answer.nurse || (() => ({ can_review: true, waiting: [], rows: [], stores: [], mine: [], today: TODAY }));
  await page.clock.setFixedTime(new Date(TODAY + 'T11:30:00+02:00'));
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url()), f = path.join(root, u.pathname); if (u.host !== 'ns.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.filter(c => fs.existsSync(path.join(root, 'assets/css', c + '.css'))).map(c => '<link rel="stylesheet" href="assets/css/' + c + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px 16px"></main></body></html>' });
    asked.push(u.pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' });
  });
  await page.exposeFunction('__rpc', (fn, a) => {
    if (fn === 'nursing_stores') { calls.push([a.p_action, a.p]); try { return { data: answer[a.p_action](a.p) }; } catch (e) { return { error: { message: e.message } }; } }
    if (fn === 'nurse_waste') { nurse.push([a.p_action, a.p]); try { return { data: answer.nurse(a) }; } catch (e) { return { error: { message: e.message } }; } }
    if (fn === 'clinic_reception_nursing' && a.p_action === 'day') return { data: { date: TODAY, sections: ['general'], my_section: 'general', appointments: [] } };
    if (fn === 'clinic_reception_nursing' && a.p_action === 'notifications') return { data: { unread: 0, items: [] } };
    return { error: { message: 'x' } };
  });
  await page.goto('https://ns.test/');
  await page.evaluate(roles => {
    window.toasts = []; window.SSMPDToast = { show: (t, k) => window.toasts.push([k, t]) }; window.SSMPDAuth = { currentAdmin: { id: 'me', roles } }; window.SSMPDRoles = { hasAnyRole: (a, l) => a.roles.some(r => l.includes(r)) };
    window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) } }; window.SSMPDReceptionModules = { sections: () => [], panel: () => '' };
  }, o.roles);
  for (const f of ['lazy-load', 'latin-digits', 'select-search', 'patients/nursing-home', 'patients/nursing-day-ops']) await page.addScriptTag({ url: 'https://ns.test/assets/js/' + f + '.js' });
  await page.evaluate(() => { document.getElementById('view-container').innerHTML = window.SSMPDReceptionModules.panel('nursing', { workspace: 'w', data: { workspace: { mode: 'live' } } }); });
  await page.click('[data-nd="tools"]'); await page.waitForSelector('[data-nh]');
  return { page, errors, calls, nurse, asked, answer, go: async k => { await page.click('[data-act="' + k + '"]'); await page.waitForSelector('[data-ns-screen] :is(.calm-hero,.calm-note,[data-empty])'); } };
}
module.exports = { open, nurseWaste, NONE, TODAY, move, moves, waste, expiry };
