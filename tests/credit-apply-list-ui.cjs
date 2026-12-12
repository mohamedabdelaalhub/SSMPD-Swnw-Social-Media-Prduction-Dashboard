// Owner 2026-11-29 (on the phone: «استخدام رصيد سابق للمريض» ← «الفاتورة» listed EVERY invoice, mostly paid — «انت عايز رائد فضاء…»).
// Real browser at 390 and 1440, role RECEPTION, LIVE workspace, real reception-workspace / reception-services / reception-look /
// select-search + the dashboard CSS. The list holds ONLY invoices still owed by a patient who has credit, each line
// «المريض — الخدمة — باقي X — رصيده Y», those the credit fully covers first; choosing one fills min(credit, due); typing a name or a
// file number in «اكتب للبحث…» filters it; no match at all → «مفيش مريض عليه فلوس وليه رصيد دلوقتي»; ✕ closes; no page overflow.
// Sample data only.
const { chromium } = require('./helpers/page-playwright.cjs'), path = require('path'), fs = require('fs'), assert = require('node:assert/strict');
const ROOT = path.resolve(__dirname, '..');
// every stylesheet the real page loads, in index.html order (the screen behind the window needs its own look CSS too)
const CSS = [...fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8').matchAll(/href="(assets\/css\/[^"?]+\.css)/g)].map(m => m[1])
  .filter(f => fs.existsSync(path.join(ROOT, f))).map(f => fs.readFileSync(path.join(ROOT, f), 'utf8')).join('\n');
const DATA = { workspace: { id: 'w', mode: 'live' },
  patients: [{ id: 'p1', file_no: 'F-101', name: 'هاجر تجريبية', phone: '01000000001', due: 360, credit: 600 },
    { id: 'p2', file_no: 'F-102', name: 'خلود تجريبية', phone: '01000000002', due: 0, credit: 0 },
    { id: 'p3', file_no: 'F-103', name: 'باسم تجريبي', phone: '01000000003', due: 0, credit: 50 },
    { id: 'p4', file_no: 'F-104', name: 'منى تجريبية', phone: '01000000004', due: 500, credit: 100 },
    { id: 'p5', file_no: 'F-105', name: 'كريم تجريبي', phone: '01000000005', due: 200, credit: 0 }],
  invoices: [{ id: 'i1', patient_id: 'p1', description: 'كشف استشاري', amount: 360, due: 360, created_at: '2026-11-29T09:00:00Z' },
    { id: 'i2', patient_id: 'p2', description: 'جلسة', amount: 300, due: 0, created_at: '2026-11-29T10:00:00Z' },
    { id: 'i3', patient_id: 'p3', description: 'تحليل', amount: 100, due: 0, created_at: '2026-11-28T10:00:00Z' },
    { id: 'i4', patient_id: 'p4', description: 'أشعة', amount: 500, due: 500, created_at: '2026-11-29T11:00:00Z' },
    { id: 'i5', patient_id: 'p5', description: 'كشف', amount: 200, due: 200, created_at: '2026-11-29T12:00:00Z' }],
  services: [], providers: [], visits: [], orders: [], packages: [], appointments: [], availability: [], catalog_unavailable: [], shifts: [], registers: [], can_manage: false };
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1440]) {
      for (const scenario of ['list', 'empty']) {
        const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
        page.on('pageerror', e => errors.push(e.message));
        const data = JSON.parse(JSON.stringify(DATA)); if (scenario === 'empty') data.patients.forEach(p => { p.credit = 0; });
        const html = '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>' + CSS + '</style></head><body><main id="view-container"></main></body></html>';
        await page.route('https://reception.test/**', r => r.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: html }));
        await page.goto('https://reception.test/');   // a secure origin (crypto.randomUUID), like the real site
        await page.evaluate(d => {
          window.SSMPDAuth = { currentAdmin: { id: 'me', role: 'reception' } };
          window.SSMPDRoles = { canSeeTab: () => true, rolesOf: a => [a.role], hasRole: (a, r) => r === 'reception', hasAnyRole: (a, l) => l.includes('reception') };
          window.__cmds = [];
          window.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w', mode: 'live' }], receptionBootstrap: async () => 'w', receptionSnapshot: async () => JSON.parse(JSON.stringify(d)),
            receptionCommand: async (ws, a, p) => { window.__cmds.push([a, p]); return { id: 'x' }; } };
          try { localStorage.setItem('swnw-reception-guide-v2:me:live', 'done'); } catch (e) {}
        }, data);
        for (const f of ['select-search', 'reception/reception-workspace', 'reception/reception-services', 'reception/reception-look']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
        await page.evaluate(() => window.SSMPDReception.render(document.getElementById('view-container')));
        await page.click('[data-rx-section="operations"]'); await page.click('[data-rx-action="operations-tab"][data-id="summary"]');
        await page.click('.rv-top-actions [data-rx-action="credit_apply"]'); await page.waitForSelector('.rx-modal');
        assert.ok(await page.locator('.rx-modal .modal-close').count(), width + ' ✕');
        if (scenario === 'empty') {
          assert.match(await page.locator('.rx-modal').innerText(), /مفيش مريض عليه فلوس وليه رصيد دلوقتي/, width + ' empty sentence');
          assert.equal(await page.locator('.rx-modal select[name="invoice_id"]').count(), 0, width + ' no empty list');
          await page.click('.rx-modal .modal-close'); assert.equal(await page.locator('.rx-modal').count(), 0);
        } else {
          const opts = await page.$$eval('.rx-modal select[name="invoice_id"] option', o => o.filter(x => x.value).map(x => [x.value, x.textContent]));
          assert.deepEqual(opts.map(o => o[0]), ['i1', 'i4'], width + ': only owed + has credit, fully covered first: ' + JSON.stringify(opts));
          assert.match(opts[0][1], /^هاجر تجريبية — كشف استشاري — باقي 360.* — رصيده 600/, width + ' line format');
          assert.ok(!opts.some(o => /خلود|باسم|كريم/.test(o[1])), width + ' paid / no-credit patients hidden');
          // «اكتب للبحث…» filters by file number and by name
          await page.waitForSelector('.rx-modal [data-ss-q]', { timeout: 5000 }); const q = page.locator('.rx-modal [data-ss-q]');   // select-search adds it right after the window opens
          await q.fill('F-104'); let left = await page.$$eval('.rx-modal select[name="invoice_id"] option', o => o.filter(x => x.value).map(x => x.value));
          assert.deepEqual(left, ['i4'], width + ' file number filters'); await q.fill('هاجر');
          left = await page.$$eval('.rx-modal select[name="invoice_id"] option', o => o.filter(x => x.value).map(x => x.value)); assert.deepEqual(left, ['i1'], width + ' name filters');
          await page.selectOption('.rx-modal select[name="invoice_id"]', 'i1');
          assert.equal(await page.inputValue('.rx-modal [name="amount"]'), '360', width + ' amount = min(600, 360)');
          await q.fill(''); await page.selectOption('.rx-modal select[name="invoice_id"]', 'i4');
          assert.equal(await page.inputValue('.rx-modal [name="amount"]'), '100', width + ' amount = min(100, 500)');
          const over = await page.evaluate(() => { const vw = document.documentElement.clientWidth, wide = [...document.querySelectorAll('body *')].filter(e => e.getBoundingClientRect().right > vw + 0.5 || e.getBoundingClientRect().left < -0.5).slice(0, 5).map(e => e.tagName + '.' + (e.className || '') + ' ' + Math.round(e.getBoundingClientRect().left) + '..' + Math.round(e.getBoundingClientRect().right));
            return { px: document.documentElement.scrollWidth - vw, wide }; });
          assert.ok(over.px <= 0, width + ' no page overflow (' + over.px + 'px: ' + over.wide.join(' | ') + ')');
          if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'credit-apply-' + width + '.png') });
          await page.click('.rx-modal [type="submit"]'); await page.waitForFunction(() => window.__cmds.length === 1);
          const [a, p] = await page.evaluate(() => window.__cmds[0]); assert.equal(a, 'credit_apply'); assert.equal(p.invoice_id, 'i4'); assert.equal(p.amount, '100');
        }
        assert.deepEqual(errors, [], width + ' page errors');
        await page.close();
      }
    }
    console.log('PASS credit apply list (reception, live, 390/1440): only owed invoices of patients with credit, «المريض — الخدمة — باقي — رصيده», covered first; search by file/name filters; choosing fills min(credit, due); none → plain sentence; ✕; no overflow.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
