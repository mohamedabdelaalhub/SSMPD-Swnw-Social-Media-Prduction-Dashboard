// ci:fast
// «التقارير» for a person locked to branches (20270103520000): Chromium at 390 px, the real render-reports.js and its sections plugin, mocked RPCs.
// One branch (the main one, then another): its name, no list, no «كل الفروع», every request carries it, no totals of other branches.
// Two branches, one of them a temporary extra: only theirs in the list, opens on the picked one. All branches: as before.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const HTML = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/assets/css/reports-center.css"><style>body{margin:0;background:#F3F4F7;font-family:system-ui}main{padding:16px}</style></head><body><main id="v"></main></body></html>`;
const ALL = [{ id: 'b1', name: 'الفرع الأول' }, { id: 'b2', name: 'الفرع الثاني' }, { id: 'b9', name: 'فرع مؤقت' }];
(async () => {
  const browser = await chromium.launch();
  try {
    const open = async (cat) => {
      const page = await browser.newPage({ viewport: { width: 390, height: 844 } }); page.errors = []; page.on('pageerror', e => page.errors.push(e.message));
      await page.route('**/*', r => { const u = new URL(r.request().url()); if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: HTML });
        const f = path.join(root, u.pathname); return f.startsWith(root) && fs.existsSync(f) ? r.fulfill({ path: f }) : r.fulfill({ status: 404, body: '' }); });
      await page.goto('https://reports.test/');
      for (const s of ['assets/js/lazy-load.js', 'assets/js/money-format.js', 'assets/js/management/render-reports.js']) await page.addScriptTag({ url: '/' + s });
      await page.evaluate((c) => {
        window.calls = []; const rep = ['branch_pnl', 'revenue_by_doctor', 'case_statement'].map(x => ({ code: x, title: x === 'branch_pnl' ? 'قائمة الدخل للفرع' : 'تقرير ' + x, area: 'statements', allowed: true }));
        const rev = { rows: [{ specialty: 'الأسنان', provider_id: 'd1', doctor: 'طبيب', visits: 1, services: 1, gross: 100, discount: 0, net: 100, insurance: 0, patient: 100 }], totals: { net: 100, gross: 100 }, by_specialty: [], options: {} };
        window.SSMPDDb = { client: { rpc: (n, a) => { window.calls.push([n, a || {}]); const d = { report_catalog: { reports: rep, is_owner: false, ...c }, report_target_can_propose: false, report_case_filters: {}, report_revenue_by_doctor: rev,
          report_branch_pnl: { rows: [], totals: { revenue: 5 }, previous: {}, unposted: 0, unallocated: a && a.p_branch ? { revenue: 777, expense: 888 } : null } }[n]; return Promise.resolve({ data: d === undefined ? {} : d }); } } };
        window.SSMPDRenderReports.render(document.getElementById('v'));
      }, cat);
      await page.waitForSelector('.rc-open'); return page;
    };
    const asked = (page, n) => page.evaluate(x => window.calls.filter(c => c[0] === x).map(c => c[1].p_branch), n);
    const pnl = async (page) => { await page.click('.rc-open[data-code="branch_pnl"]'); await page.waitForSelector('#rc-body .rc-tiles'); };
    const shot = async (page, n) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, n + '.png') }); };

    for (const b of [ALL[0], ALL[1], ALL[2]]) {
      const p = await open({ branches: [b], branch_locked: true, branch_id: b.id }); await pnl(p);
      assert.equal(await p.locator('select[data-f="branch"]').count(), 0); assert.equal(await p.locator('[data-branch-fixed] b').textContent(), b.name);
      const t = await p.locator('#v').innerText(); assert.ok(!/كل الفروع|جميع الفروع/.test(t)); assert.ok(!/777|888/.test(t), 'no totals of other branches, even if the server sent them'); assert.match(await p.locator('#rc-body').innerText(), new RegExp(b.name));
      assert.deepEqual(await asked(p, 'report_branch_pnl'), [b.id]); await shot(p, 'one-' + b.id);
      await p.click('[data-act="home"]'); await p.click('.rs-open-sec[data-sec="dist"]'); assert.equal(await p.locator('.rs-bar [data-branch-fixed] b').textContent(), b.name); assert.ok(!/جميع الفروع/.test(await p.locator('#v').innerText()));
      await p.click('.rs-item[data-title*="القسم"]'); await p.waitForSelector('#rs-dist .rc-tiles'); assert.match(await p.locator('.rc-ph p').innerText(), new RegExp('الفرع: ' + b.name));
      assert.ok((await asked(p, 'report_revenue_by_doctor')).every(x => x === b.id)); assert.ok((await asked(p, 'report_case_filters')).every(x => x === b.id));
      await p.click('[data-rs="home"]'); await p.waitForSelector('.rc-open'); assert.deepEqual(p.errors, []); await p.close();
    }
    const two = await open({ branches: [ALL[1], ALL[2]], branch_locked: true, branch_id: 'b9' }); await pnl(two);
    const sel = two.locator('select[data-f="branch"]'); assert.deepEqual(await sel.locator('option').allTextContents(), ['الفرع الثاني', 'فرع مؤقت']); assert.equal(await sel.inputValue(), 'b9');
    await shot(two, 'two'); await sel.selectOption('b2'); await two.waitForFunction(() => window.calls.filter(c => c[0] === 'report_branch_pnl').length === 2); assert.deepEqual(await asked(two, 'report_branch_pnl'), ['b9', 'b2']);
    await two.click('[data-act="home"]'); await two.click('.rs-open-sec[data-sec="cases"]'); assert.deepEqual(await two.locator('select[data-sf="branch"] option').allTextContents(), ['الفرع الثاني', 'فرع مؤقت']); assert.equal(await two.locator('select[data-sf="branch"]').inputValue(), 'b9');
    assert.deepEqual(two.errors, []); await two.close();

    for (const flag of [{ branch_locked: false, branch_id: null }, {}]) { // {} = the server before the migration
      const o = await open({ branches: ALL, ...flag }); await pnl(o); const s = o.locator('select[data-f="branch"]');
      assert.deepEqual(await s.locator('option').allTextContents(), ['كل الفروع', ...ALL.map(b => b.name)]); assert.equal(await s.inputValue(), ''); assert.deepEqual(await asked(o, 'report_branch_pnl'), [null], 'opens on «كل الفروع» (owner 2026-12-06)');
      await s.selectOption('b2'); await o.waitForSelector('.rc-notice'); assert.match(await o.locator('.rc-notice').first().innerText(), /777/, 'whoever sees all branches keeps the note'); await shot(o, 'all'); assert.deepEqual(o.errors, []); await o.close();
    }
    console.log('PASS reports branch lock screens: one branch fixed, two branches only theirs, all branches unchanged');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
