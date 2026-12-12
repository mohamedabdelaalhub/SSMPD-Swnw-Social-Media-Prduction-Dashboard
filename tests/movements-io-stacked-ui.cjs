// «الوارد والمنصرف» print / PDF layout (owner 2026-12-04, screenshot: «الإجراءات» rendered «ل‌اجرا ءات», «كشف الاستشاري» split, «P-2026-002228»
// over 3 lines; verbatim «خلي الوارد بالعرض كله والمنصرف تحته بالعرض كله برضه علشان الداتا تبقي واخدة مساحتها»). Real Chromium, the REAL
// swnw-print.js + finance-shift-movements.js ioHtml, A4 width (794 CSS px), the owner's long values:
//   - «الوارد» full width, «المنصرف» full width UNDER it, each with its total row;
//   - no Arabic word breaks: every word of every cell lies on ONE line (per-word client rects), header «الإجراءات» stays one piece;
//   - short columns (م / رقم الإيصال / رقم الملف / التاريخ / القيمة) on one line; nothing sticks out of the page.
// SHOTS=<dir> saves the after screenshot.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const long = (i, o) => Object.assign({ at: '2026-12-04T0' + (i % 9) + ':10:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'in', kind: 'self', title: 'مريض تجريبي ' + i,
  detail: 'كشف الاستشاري · ملف P-2026-002228', method: 'cash', reference: 'CC-0-04-12-2026-00222' + i, receipt_no: 'RC-2026-12-04-0' + i, amount: 1250 + i, patient_name: 'مريض تجريبي باسم ثلاثي ' + i,
  department_names: 'الإجراءات', doctor_names: 'د. شيماء خليفة', payer_name: 'الشركة المصرية للتأمين الطبي' }, o || {});
const MV = [long(1), long(2, { method: 'pos' }), long(3, { kind: 'insurance' }), long(4),
  { at: '2026-12-04T10:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'صرف أتعاب طبيب', detail: 'أتعاب كشوفات الاستشاري لليوم', method: 'cash', reference: 'DP-2026-12-04-0005', amount: -300 },
  { at: '2026-12-04T11:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'مصروف', detail: 'مستلزمات الإجراءات', method: 'instapay', reference: 'EX-2026-0001', amount: -50 }];
(async () => {
  const b = await chromium.launch({ args: ['--no-sandbox'] }); try {
    const p = await b.newPage({ viewport: { width: 794, height: 1123 } }), errors = []; p.on('pageerror', (e) => errors.push(e.message));
    await p.route('https://io.test/', (r) => r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><body></body></html>' }));
    await p.route('**/*.woff2', (r) => { const f = 'assets/fonts/' + path.basename(new URL(r.request().url()).pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: 'font/woff2' }) : r.abort(); });
    await p.route('**/assets/img/**', (r) => { const f = new URL(r.request().url()).pathname.replace(/^\//, ''); return fs.existsSync(f) ? r.fulfill({ path: f }) : r.fulfill({ body: '' }); });
    await p.goto('https://io.test/');
    await p.addScriptTag({ content: 'window.SSMPD_CONFIG={centerName:"مركز"};' + fs.readFileSync('assets/js/swnw-print.js', 'utf8') + ';' + fs.readFileSync('assets/js/finance/finance-shift-movements.js', 'utf8') });
    const html = await p.evaluate((mv) => window.SSMPDShiftMovements.ioHtml(mv, { from: '2026-12-04', to: '2026-12-04', printedBy: 'مازن', who: 'مازن' }), MV);
    await p.setContent(html.replace('<head>', '<head><base href="https://io.test/">'), { waitUntil: 'load' }); await p.waitForTimeout(300);
    const blocks = await p.$$eval('section.io-blk', (n) => n.map((x) => { const r = x.getBoundingClientRect(); return { c: x.className, top: r.top, w: r.width }; }));
    assert.deepEqual(blocks.map((x) => x.c), ['io-blk io-in', 'io-blk io-out']); assert.ok(blocks[1].top > blocks[0].top, 'المنصرف under الوارد');
    assert.ok(Math.abs(blocks[0].w - blocks[1].w) < 2 && blocks[0].w > 600, 'both full width');
    assert.equal(await p.$$eval('section.io-blk tr.gt', (n) => n.length), 2, 'a total row under each block');
    const broken = await p.evaluate(() => {
      const bad = []; document.querySelectorAll('.io-t th, .io-t td').forEach((cell) => {
        const w = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT); let t;
        while ((t = w.nextNode())) { const s = t.textContent; let re = /\S+/g, m; while ((m = re.exec(s))) {
          const r = document.createRange(); r.setStart(t, m.index); r.setEnd(t, m.index + m[0].length);
          const tops = new Set([...r.getClientRects()].filter((q) => q.width > 0).map((q) => Math.round(q.top))); if (tops.size > 1) bad.push(m[0]); } }
      }); return bad; });
    assert.deepEqual(broken, [], 'no word broken across lines');
    const nw = await p.evaluate(() => [...document.querySelectorAll('.io-t td.nw, .io-t td.amt, .io-t th')].filter((c) => { const r = document.createRange(); r.selectNodeContents(c); const tops = new Set([...r.getClientRects()].filter((q) => q.width > 0).map((q) => Math.round(q.top))); return tops.size > 1 && !c.classList.contains('dt'); }).map((c) => c.textContent));
    assert.deepEqual(nw, [], 'short columns and headers on one line');
    assert.ok(await p.evaluate(() => [...document.querySelectorAll('.io-t')].every((t) => t.getBoundingClientRect().right <= innerWidth + 1 && t.getBoundingClientRect().left >= -1)), 'tables inside the page');
    const over = await p.evaluate(() => [...document.querySelectorAll('.io-t td')].filter((c) => c.scrollWidth > c.clientWidth + 1).map((c) => c.className + ' «' + c.textContent.slice(0, 30) + '» ' + c.scrollWidth + '/' + c.clientWidth)); assert.deepEqual(over, [], 'no cell overflows');
    if (process.env.SHOTS) await p.screenshot({ path: process.env.SHOTS + '/io-after.png', fullPage: true });
    assert.deepEqual(errors, []);
    console.log('PASS movements IO stacked: الوارد full width then المنصرف full width with totals; no word broken, short columns one line, nothing outside the A4 page');
  } finally { await b.close(); }
})().catch((e) => { console.error(e); process.exit(1); });
