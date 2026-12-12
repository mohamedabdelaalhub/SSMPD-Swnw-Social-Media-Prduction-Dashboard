// ci:fast
// Owner 2026-12-06 «الزرار دا مبوظ عرض الشاشة علي الموبايل بالكامل»: «🔎 زيارات مصدرها غير معروف» (assets/js/source-fix.js +
// assets/css/source-fix.css) next to «حجز موعد» in the reception week head, in a REAL browser with the real reception CSS,
// as the RECEPTION role:
//  - 390 / 360: no horizontal page scroll, the button is inside the screen, 🔎 only (the name stays in aria-label / title);
//  - 1280: the full name shows; no horizontal scroll;
//  - at 390 the button is pressed → the «زيارات مصدرها غير معروف» window opens (clinic_reception_source_fix 'list'), ✕ closes it.
// Before the fix the page was 440 px wide on a 390 px phone.
const assert = require('assert/strict'), fs = require('fs'), path = require('path'), http = require('http');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const page = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/reception-workspace.css"><link rel="stylesheet" href="/assets/css/source-fix.css"></head>
<body><main class="rx-shell"><section class="rx-tl"><div class="rx-tl-head"><div><h2 class="rx-tl-title">خدمات العيادات الخارجية</h2><p>الأسبوع ده</p></div>
<div class="rx-tl-nav"><button type="button" class="btn ghost rx-tl-arrow" aria-label="الأسبوع اللي فات">→</button><button type="button" class="btn ghost rx-tl-arrow" aria-label="الأسبوع الجاي">←</button>
<details class="rx-tl-menu"><summary class="btn ghost rx-tl-arrow" aria-label="المزيد">…</summary></details><button type="button" class="btn btn-primary rx-tl-book" data-rx-action="book">حجز موعد</button></div></div>
<div style="height:200px"></div></section></main>
<script>window.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};window.SSMPDRoles={rolesOf:function(a){return [a.role];}};window.__calls=[];
window.SSMPDDb={client:{rpc:function(n,a){window.__calls.push([n,a&&a.p_action]);return Promise.resolve({data:{from:'2026-11-01',to:'2026-12-06',can_request:true,can_review:false,counts:{total:0,suggested:0,pending:0},rows:[]},error:null});}}};</script>
<script src="/assets/js/source-fix.js"></script></body></html>`;
const types = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' };
(async () => {
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(req.url.split('?')[0]);
    if (url === '/t.html') { res.setHeader('Content-Type', 'text/html; charset=utf-8'); res.end(page); return; }
    const file = path.join(root, url);
    if (!file.startsWith(root + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) { res.statusCode = 404; res.end(''); return; }
    res.setHeader('Content-Type', types[path.extname(file)] || 'application/octet-stream'); fs.createReadStream(file).pipe(res);
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const browser = await chromium.launch();
  try {
    for (const width of [390, 360, 1280]) {
      const p = await browser.newPage({ viewport: { width, height: 700 } });
      await p.goto(base + '/t.html'); await p.waitForSelector('[data-sf-open]');
      const r = await p.evaluate(() => {
        const x = document.querySelector('[data-sf-open]'), b = x.getBoundingClientRect();
        return { sw: document.documentElement.scrollWidth, iw: innerWidth, left: b.left, right: b.right, label: x.getAttribute('aria-label'), title: x.title,
                 text: getComputedStyle(x.querySelector('.sf-open-t')).display, icon: x.querySelector('.sf-open-i').textContent };
      });
      assert.ok(r.sw <= r.iw, width + ': no horizontal page scroll (page ' + r.sw + ' > ' + r.iw + ')');
      assert.ok(r.left >= 0 && r.right <= r.iw, width + ': the button is inside the screen (' + r.left + '..' + r.right + ')');
      assert.equal(r.label, 'زيارات مصدرها غير معروف'); assert.equal(r.title, 'زيارات مصدرها غير معروف'); assert.equal(r.icon, '🔎');
      assert.equal(r.text === 'none', width < 900, width + ': ' + (width < 900 ? '🔎 only' : 'full name') + ' (' + r.text + ')');
      if (width === 390) {
        await p.click('[data-sf-open]'); await p.waitForSelector('[data-sf-modal]');
        assert.deepEqual(await p.evaluate(() => window.__calls[0]), ['clinic_reception_source_fix', 'list'], 'the window loads its list');
        const x = await p.$('[data-sf-modal] .sf-x, [data-sf-modal] [data-sf-close], [data-sf-modal] button[aria-label="إغلاق"], [data-sf-modal] button[aria-label="قفل"]');
        assert.ok(x, '✕ in the window (rule 10)'); await x.click(); await p.waitForTimeout(100);
        assert.equal(await p.$('[data-sf-modal]'), null, '✕ closes');
        assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'still no horizontal scroll after the window');
      }
      await p.close();
    }
  } finally { await browser.close(); server.close(); }
  console.log('PASS source-fix mobile: 390 / 360 → 🔎 only inside the screen, no horizontal scroll; 1280 → full name; reception presses it at 390 → the window opens, ✕ closes.');
})().catch(e => { console.error(e); process.exit(1); });
