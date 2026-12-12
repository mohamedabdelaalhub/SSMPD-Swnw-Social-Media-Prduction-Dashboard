// ci:fast
// Reel cover maker in a real browser, loaded from its real place in assets/js (owner 2026-12-04, modules moved into folders).
// reel-cover.js finds its fonts and logos relative to its own <script> URL (new URL('../…', document.currentScript.src)),
// so a wrong depth after a folder move breaks the covers on live. This renders both brands and fails on any font/logo
// request that is not 200, or a render that rejects.
const assert = require('assert/strict'), fs = require('fs'), path = require('path'), http = require('http');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const rel = fs.readdirSync(path.join(root, 'assets/js'), { recursive: true }).find(f => path.basename(f) === 'reel-cover.js');
assert.ok(rel, 'reel-cover.js not found under assets/js');
const types = { '.js': 'text/javascript', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.png': 'image/png', '.webp': 'image/webp', '.css': 'text/css' };
(async () => {
  const server = http.createServer((req, res) => {
    const url = decodeURIComponent(req.url.split('?')[0]);
    if (url === '/test.html') { res.setHeader('Content-Type', 'text/html'); res.end('<!DOCTYPE html><html dir="rtl"><head><meta charset="utf-8"></head><body><canvas id="c"></canvas><script src="/assets/js/' + rel.split(path.sep).join('/') + '"></script></body></html>'); return; }
    const file = path.join(root, url);
    if (!file.startsWith(root + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) { res.statusCode = 404; res.end('missing'); return; }
    res.setHeader('Content-Type', types[path.extname(file)] || 'application/octet-stream'); fs.createReadStream(file).pipe(res);
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  let browser;
  try {
    browser = await chromium.launch();
    const page = await browser.newPage();
    const assetsSeen = [];
    page.on('response', r => { const u = new URL(r.url()).pathname; if (/^\/assets\/(fonts|design-templates)\//.test(u) || /\/(fonts|design-templates)\//.test(u)) assetsSeen.push([u, r.status()]); });
    await page.goto(base + '/test.html');
    for (const brand of ['sono', 'dr_dina']) {
      const out = await page.evaluate(async b => {
        const c = document.getElementById('c');
        try { await window.SSMPDReelCover.render(c, { brand: b, title: 'عنوان الريل', subtitle: 'سطر', tag: 'جديد' }); return { ok: true, w: c.width, h: c.height }; }
        catch (e) { return { ok: false, err: String(e && e.message || e) }; }
      }, brand);
      assert.ok(out.ok, brand + ' cover render failed: ' + out.err);
      assert.deepEqual([out.w, out.h], [1080, 1920], brand + ' cover size');
    }
    const fonts = assetsSeen.filter(([u]) => /\/fonts\//.test(u)), logos = assetsSeen.filter(([u]) => /\/design-templates\/reel-cover\//.test(u));
    assert.ok(fonts.length >= 5, 'reel cover fonts were requested: ' + JSON.stringify(assetsSeen));
    assert.ok(logos.length >= 2, 'both brand logos were requested: ' + JSON.stringify(assetsSeen));
    const bad = assetsSeen.filter(([u, s]) => s !== 200 || !u.startsWith('/assets/'));
    assert.deepEqual(bad, [], 'every reel-cover font/logo resolves under /assets/ with 200 (assets/js/' + rel + ')');
    console.log('reel-cover-assets-ui: OK (assets/js/' + rel + ', ' + fonts.length + ' fonts, ' + logos.length + ' logos)');
  } finally { if (browser) await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });
