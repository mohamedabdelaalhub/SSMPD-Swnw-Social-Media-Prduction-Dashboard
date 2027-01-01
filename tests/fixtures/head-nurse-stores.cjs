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
const NONE = { moves: p => ({ today: TODAY, ...p, sections: ['general', 'dental', 'physio', 'beauty'].map(key => ({ key, issued: 0, wasted: 0, services: 0, recorded: 0 })), people: [], missing: [], moves_total: 0, moves: [] }),
  waste: p => ({ today: TODAY, ...p, total: 0, rows: [], last_at: null }), expiry: () => ({ today: TODAY, until: '2027-03-27', rows: [] }) };
const TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2', '.svg': 'image/svg+xml' };
// every stylesheet of the dashboard, in its order: the look is checked as staff see it
const CSS = [...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/href="assets\/css\/([\w-]+)\.css/g)].map(x => x[1]);
async function open(browser, o) {
  const page = await browser.newPage({ viewport: { width: o.width, height: o.width < 600 ? 844 : 900 }, deviceScaleFactor: o.scale || 1 }), errors = [], calls = [], asked = [], answer = { moves, waste, expiry, ...o.answer };
  await page.clock.setFixedTime(new Date(TODAY + 'T11:30:00+02:00'));
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url()), f = path.join(root, u.pathname); if (u.host !== 'ns.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.filter(c => fs.existsSync(path.join(root, 'assets/css', c + '.css'))).map(c => '<link rel="stylesheet" href="assets/css/' + c + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px 16px"></main></body></html>' });
    asked.push(u.pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' });
  });
  await page.exposeFunction('__rpc', (fn, a) => {
    if (fn === 'nursing_stores') { calls.push([a.p_action, a.p]); try { return { data: answer[a.p_action](a.p) }; } catch (e) { return { error: { message: e.message } }; } }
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
  return { page, errors, calls, asked, answer, go: async k => { await page.click('[data-act="' + k + '"]'); await page.waitForSelector('[data-ns-screen] :is(.calm-hero,.calm-note,[data-empty])'); } };
}
module.exports = { open, NONE, TODAY, move, moves, waste, expiry };
