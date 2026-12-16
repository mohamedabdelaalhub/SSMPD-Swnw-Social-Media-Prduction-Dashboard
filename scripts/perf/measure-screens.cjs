#!/usr/bin/env node
/* Dashboard speed baseline (owner 2026-12-16, performance checklist item 16).
   Opens the REAL index.html (every <script>/<link> as the page has it, blocking order unchanged) from a local HTTPS server that behaves
   like GitHub Pages (HTTP/2, gzip, Cache-Control max-age=600, ETag/304), on a throttled phone: Slow 4G (150 ms RTT, 1.6 Mbps down, 750 kbps up)
   + CPU ×4, 390×844. The backend is the smoke test's in-memory fixture (test/smoke.js) appended to the real supabase-js UMD bundle, so
   no request leaves the machine and no live data is read. The two CDN files (supabase-js, SheetJS) are served with their real bytes:
   pass their folder with CDN_DIR (npm pack @supabase/supabase-js@2 xlsx@0.18.5; see the README block at the end).
   For each screen (home, leads, reception, finance=accounting, ads=metaads), as super_admin:
     cold = empty cache: navigation → the screen's content is painted (#view-container has text and no loading marker, stable 300 ms)
     warm = same, second visit (HTTP cache filled, 304s / max-age)
   plus transfer bytes, request count, scripts/styles count, long-task total. Prints a markdown table; JSON with OUT=<file>.
   Usage: CDN_DIR=<dir> node scripts/perf/measure-screens.cjs [runs=3]
   Options (env): ONLY=<tab> one screen · OUT=<file.json> raw numbers · SSMPD_ROOT=<checkout> measure another checkout (before/after)
     FAST=1 no throttling (call counts only) · SETTLE=<ms> keep counting data calls that long after «ready»
     MAXAGE=<s> Cache-Control max-age (0 = every warm open revalidates, as after 10 min on the live server)
   CDN_DIR holds the real CDN files: supabase.js, xlsx.full.min.js, jspdf.umd.min.js, html2canvas.min.js (npm pack, see the end).
   Read-only: no file in the repo is written (unless OUT points into it). */
'use strict';
const fs = require('fs'), path = require('path'), http2 = require('http2'), zlib = require('zlib'), crypto = require('crypto'), { execFileSync } = require('child_process');
const { chromium } = require(path.join(process.env.SSMPD_ROOT || path.resolve(__dirname, '..', '..'), 'tests', 'helpers', 'page-playwright.cjs'));
const ROOT = process.env.SSMPD_ROOT || path.resolve(__dirname, '..', '..'), RUNS = +(process.argv[2] || 3), CDN_DIR = process.env.CDN_DIR || '';
const SCREENS = (process.env.ONLY ? (s => s.filter(x => x[0] === process.env.ONLY)) : (s => s))([['home', 'الرئيسية'], ['leads', 'الليدز'], ['reception_services', 'الاستقبال والخدمات'], ['accounting', 'الحسابات'], ['metaads', 'الإعلانات']]);
const PROFILE = process.env.FAST ? { latency: 0, downloadThroughput: -1, uploadThroughput: -1, cpu: 1 } : { latency: 150, downloadThroughput: 1.6 * 1024 * 1024 / 8, uploadThroughput: 750 * 1024 / 8, cpu: 4 };

// ── fixture backend (smoke test) appended to the real supabase-js bundle ──
const smoke = fs.readFileSync(path.join(ROOT, 'test/smoke.js'), 'utf8');
const mocks = smoke.slice(smoke.indexOf('const now ='), smoke.indexOf('// ---------- jsdom ----------'));
function cdnFile(rel) {
  const real = path.join(CDN_DIR, rel.includes('supabase') ? 'supabase.js' : rel.includes('jspdf') ? 'jspdf.umd.min.js' : rel.includes('html2canvas') ? 'html2canvas.min.js' : rel.includes('xlsx') ? 'xlsx.full.min.js' : '__none__');
  let body = fs.existsSync(real) ? fs.readFileSync(real, 'utf8') : '/* CDN_DIR not set: size not counted */';
  // request log (items 3/12/14/21): every table read / RPC the screen makes, with its columns and filters, and when it started
  const log = 'window.__calls=[];var __sel=FakeQuery.prototype.select,__exec=FakeQuery.prototype._exec;' +
    'FakeQuery.prototype.select=function(c){this.__cols=c||"*";return __sel.apply(this,arguments)};' +
    'FakeQuery.prototype._exec=function(){window.__calls.push({k:"from",n:this.table,c:this.__cols||"",f:JSON.stringify(this._filters),t:Math.round(performance.now())});return __exec.apply(this,arguments)};' +
    'var __rpc=fakeClient.rpc;fakeClient.rpc=function(n,a){window.__calls.push({k:"rpc",n:n,c:"",f:JSON.stringify(a||{}),t:Math.round(performance.now())});return __rpc.apply(this,arguments)};';
  if (rel.includes('supabase')) body += '\n;(function(){' + mocks + ';' + log + 'window.supabase={createClient:function(){return fakeClient}};})();';
  return Buffer.from(body);
}

// ── GitHub-Pages-like static server (HTTP/2, gzip, max-age=600, ETag) on HTTPS ──
const tmp = fs.mkdtempSync(path.join(require('os').tmpdir(), 'ssmpd-perf-'));
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', tmp + '/k.pem', '-out', tmp + '/c.pem', '-days', '1', '-subj', '/CN=dash.test'], { stdio: 'ignore' });
const TYPES = { '.js': 'application/javascript', '.css': 'text/css', '.html': 'text/html', '.json': 'application/json', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png', '.ico': 'image/x-icon' };
const server = http2.createSecureServer({ key: fs.readFileSync(tmp + '/k.pem'), cert: fs.readFileSync(tmp + '/c.pem'), allowHTTP1: true }, (req, res) => {
  const host = req.headers[':authority'] || req.headers.host || ''; const u = new URL(req.url, 'https://' + host); let body, type;
  if (/jsdelivr|cdnjs/.test(host)) { body = cdnFile(u.pathname); type = TYPES['.js']; }
  else if (!/^dash\.test(:|$)/.test(host)) { // any other host (edge functions, live API): answered here, nothing leaves the machine
    res.writeHead(req.method === 'OPTIONS' ? 204 : 200, { 'Content-Type': 'application/json', 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', 'Access-Control-Allow-Methods': '*', 'Cache-Control': 'no-store' });
    return res.end(req.method === 'OPTIONS' ? '' : '{"ok":true}'); }
  else {
    let f = path.join(ROOT, decodeURIComponent(u.pathname)); if (u.pathname.endsWith('/')) f = path.join(f, 'index.html');
    if (!f.startsWith(ROOT) || !fs.existsSync(f) || !fs.statSync(f).isFile()) { res.writeHead(404); return res.end(); }
    body = fs.readFileSync(f); type = TYPES[path.extname(f)] || 'application/octet-stream';
  }
  const etag = '"' + crypto.createHash('md5').update(body).digest('hex') + '"';
  const h = { 'Content-Type': type, 'Cache-Control': process.env.MAXAGE ? 'max-age=' + process.env.MAXAGE : 'max-age=600', ETag: etag, 'Access-Control-Allow-Origin': '*' };
  if (req.headers['if-none-match'] === etag) { res.writeHead(304, h); return res.end(); }
  if (/gzip/.test(req.headers['accept-encoding'] || '') && /javascript|css|html|json|svg/.test(type)) { body = zlib.gzipSync(body); h['Content-Encoding'] = 'gzip'; }
  res.writeHead(200, h); res.end(body);
});

async function measure(browser, port, tab, warmPage) {
  const ctx = warmPage ? warmPage.context() : await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1, isMobile: true, hasTouch: true, ignoreHTTPSErrors: true, timezoneId: 'Africa/Cairo',
    userAgent: 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36' });
  const page = warmPage || await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  await cdp.send('Network.enable'); await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: PROFILE.latency, downloadThroughput: PROFILE.downloadThroughput, uploadThroughput: PROFILE.uploadThroughput });
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: PROFILE.cpu });
  let bytes = 0, reqs = 0; const onDone = e => { bytes += e.encodedDataLength || 0; reqs++; }; cdp.on('Network.loadingFinished', onDone);
  await page.addInitScript(([t]) => { try { sessionStorage.setItem('ssmpd_active_tab', t); sessionStorage.setItem('ssmpd_active_tab_owner', 'admin-1'); localStorage.setItem('ssmpd_usage_notice_v1_admin-1', 'perf'); } catch (_) {}
    window.__lt = 0; try { new PerformanceObserver(l => l.getEntries().forEach(e => { window.__lt += Math.max(0, e.duration - 50); })).observe({ type: 'longtask', buffered: true }); } catch (_) {} }, [tab]);
  await page.addInitScript(() => { const f = window.fetch; window.__edge = []; window.fetch = function (u) { try { const x = new URL(String(u && u.url || u), location.href); if (x.hostname !== location.hostname) window.__edge.push({ k: 'edge', n: x.pathname.split('/').pop(), c: '', f: x.search, t: Math.round(performance.now()) }); } catch (_) {} return f.apply(this, arguments); }; });
  const t0 = Date.now();
  await page.goto('https://dash.test:' + port + '/index.html', { waitUntil: 'domcontentloaded', timeout: 180000 });
  const dcl = Date.now() - t0;
  // painted = the screen's content is there and quiet for 300 ms
  await page.waitForFunction(() => { const v = document.getElementById('view-container'); if (!v) return false;
    const txt = (v.innerText || '').trim(), busy = v.querySelector('.loading,.spinner,.skeleton,[aria-busy="true"],.ssmpd-loading');
    const sig = txt.length + ':' + v.querySelectorAll('*').length; const now = performance.now();
    if (txt.length < 20 || busy) { window.__sig = null; return false; }
    if (window.__sig !== sig) { window.__sig = sig; window.__sigAt = now; return false; } return now - window.__sigAt >= 300; }, null, { timeout: 180000, polling: 50 });
  const ready = Date.now() - t0 - 300;
  if (process.env.SETTLE) await page.waitForTimeout(+process.env.SETTLE);
  const calls = await page.evaluate(() => (window.__calls || []).concat(window.__edge || []));
  const fcp = await page.evaluate(() => { const e = performance.getEntriesByName('first-contentful-paint')[0]; return e ? Math.round(e.startTime) : -1; });
  const info = await page.evaluate(() => ({ scripts: document.scripts.length, styles: document.querySelectorAll('link[rel=stylesheet]').length, longTasks: Math.round(window.__lt || 0),
    title: (document.querySelector('#view-container h1,#view-container h2,#view-container h3') || {}).textContent || '' }));
  cdp.off('Network.loadingFinished', onDone);
  return { page, ctx, dcl, ready, bytes, reqs, calls, fcp, ...info };
}

(async () => {
  await new Promise(r => server.listen(0, '127.0.0.1', r)); const port = server.address().port;
  const browser = await chromium.launch({ args: ['--host-resolver-rules=MAP * 127.0.0.1:' + port, '--ignore-certificate-errors', '--no-proxy-server'],
    env: Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(https?|all|no)_proxy$/i.test(k))) });
  const rows = [];
  try {
    for (const [tab, label] of SCREENS) {
      const cold = [], warm = []; let last;
      for (let i = 0; i < RUNS; i++) {
        const c = await measure(browser, port, tab); cold.push(c);
        const w = await measure(browser, port, tab, c.page); warm.push(w); last = w; await c.ctx.close();
      }
      const med = (a, k) => { const v = a.map(x => x[k]).sort((x, y) => x - y); return v[Math.floor(v.length / 2)]; };
      rows.push({ tab, label, coldReady: med(cold, 'ready'), coldDcl: med(cold, 'dcl'), warmReady: med(warm, 'ready'), coldKB: Math.round(med(cold, 'bytes') / 1024), coldReqs: med(cold, 'reqs'),
        warmKB: Math.round(med(warm, 'bytes') / 1024), scripts: last.scripts, styles: last.styles, longTaskMs: med(cold, 'longTasks'), heading: last.title.trim().slice(0, 40) });
      rows[rows.length - 1].calls = cold[0].calls;
      process.stderr.write('measured ' + tab + ' fcp(cold)=' + cold.map(c=>c.fcp).join(',') + ' fcp(warm)=' + warm.map(c=>c.fcp).join(',') + '\n');
    }
  } finally { await browser.close(); server.close(); }
  const s = ms => (ms / 1000).toFixed(1) + ' s';
  console.log('Profile: 390×844 phone, HTTP/2, Slow 4G (150 ms RTT, 1.6 Mbps), CPU ×4, gzip + max-age=600, median of ' + RUNS + ' runs' + (CDN_DIR ? '' : ' (CDN_DIR not set: the two CDN files are NOT counted)'));
  console.log('| Screen | Cold: ready | Cold: DOMContentLoaded | Warm: ready | Cold transfer | Requests | Warm transfer | <script> | stylesheets | Long tasks (cold) |');
  console.log('|---|---|---|---|---|---|---|---|---|---|');
  for (const r of rows) console.log(`| ${r.label} (${r.tab}) | ${s(r.coldReady)} | ${s(r.coldDcl)} | ${s(r.warmReady)} | ${r.coldKB} KB | ${r.coldReqs} | ${r.warmKB} KB | ${r.scripts} | ${r.styles} | ${s(r.longTaskMs)} |`);
  // data calls made while opening each screen (first cold run): total, identical repeats, reads of every column
  console.log('\n| Screen | Data calls | Identical repeats | Tables read with select(*) | Calls |');
  console.log('|---|---|---|---|---|');
  for (const r of rows) { const c = r.calls || [], seen = {}; let dup = 0; c.forEach(x => { const k = x.k + x.n + x.c + x.f; if (seen[k]) dup++; seen[k] = 1; });
    const star = [...new Set(c.filter(x => x.k === 'from' && (x.c === '*' || x.c === '')).map(x => x.n))];
    const names = Object.entries(c.reduce((m, x) => (m[x.n] = (m[x.n] || 0) + 1, m), {})).map(([n, k]) => k > 1 ? n + '×' + k : n).join(', ');
    console.log(`| ${r.label} | ${c.length} | ${dup} | ${star.join(', ') || '—'} | ${names} |`); }
  if (process.env.OUT) fs.writeFileSync(process.env.OUT, JSON.stringify({ profile: PROFILE, runs: RUNS, rows }, null, 1));
})().catch(e => { console.error(e); server.close(); process.exit(1); });
/* README — CDN files: mkdir cdn && cd cdn && npm pack @supabase/supabase-js@2 xlsx@0.18.5 && tar xzf *supabase*.tgz && cp package/dist/umd/supabase.js . &&
   rm -rf package && tar xzf xlsx-*.tgz && cp package/dist/xlsx.full.min.js . (same for jspdf@2.5.1 dist/jspdf.umd.min.js and
   html2canvas@1.4.1 dist/html2canvas.min.js) — then CDN_DIR=$PWD/cdn. */
