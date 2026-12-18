// ci:fast
// Owner rule 2026-12-16 «موافق على القاعدة» (a new feature's JS loads with its screen): covers assets/js/lazy-load.js in Chromium —
// files load in order (a later file may use an earlier one), each file once per page whatever its ?v=, nothing is fetched until a
// screen asks, a failed file rejects with a plain Arabic message, its tag is removed, and the next call retries; css() adds a
// stylesheet once; a file already on the page is not fetched again.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
(async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage(), errors = [], fetched = []; let failB = true;
    page.on('pageerror', e => errors.push(e.message));
    await page.route('**/*', r => {
      const u = new URL(r.request().url());
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html><head><meta charset="utf-8"><script src="/already.js?v=h-1"></script></head><body></body></html>' });
      fetched.push(u.pathname);
      if (u.pathname === '/already.js') return r.fulfill({ contentType: 'application/javascript', body: 'window.already=1;' });
      if (u.pathname === '/assets/js/lazy-load.js') return r.fulfill({ path: path.join(root, 'assets/js/lazy-load.js') });
      if (u.pathname === '/f/a.js') return r.fulfill({ contentType: 'application/javascript', body: 'window.order=(window.order||[]).concat("a");window.A={n:1};' });
      if (u.pathname === '/f/b.js') return failB ? r.abort() : r.fulfill({ contentType: 'application/javascript', body: 'window.order=(window.order||[]).concat("b:"+window.A.n);' });
      if (u.pathname === '/f/s.css') return r.fulfill({ contentType: 'text/css', body: 'body{--lazy-ok:1}' });
      return r.fulfill({ status: 404, body: '' });
    });
    await page.goto('https://lazy.test/');
    await page.addScriptTag({ url: '/assets/js/lazy-load.js' });
    assert.deepEqual(fetched.filter(p => p.startsWith('/f/')), [], 'nothing fetched until a screen asks');
    // b fails the first time: plain message, tag removed
    const r1 = await page.evaluate(() => SSMPDLazy.script(['/f/a.js?v=1', '/f/b.js?v=1']).then(() => 'ok', e => e.message));
    assert.equal(r1, 'ملف الشاشة ما اتحمّلش. اتأكد إن النت شغال وجرّب تاني.');
    assert.equal(await page.locator('script[src^="/f/b.js"]').count(), 0, 'the failed tag is removed');
    // retry: a is not fetched again, b loads after a and can use it
    failB = false;
    const r2 = await page.evaluate(() => SSMPDLazy.script(['/f/a.js?v=2', '/f/b.js?v=1']).then(() => window.order.join(',')));
    assert.equal(r2, 'a,b:1', 'in order, b uses a');
    assert.equal(fetched.filter(p => p === '/f/a.js').length, 1, 'a fetched once (any ?v=)');
    assert.equal(fetched.filter(p => p === '/f/b.js').length, 2, 'b retried once after the failure');
    // the same files again: no new request
    await page.evaluate(() => SSMPDLazy.script('/f/b.js?v=9'));
    assert.equal(fetched.filter(p => p.startsWith('/f/')).length, 3);
    // a file already on the page is not fetched again
    await page.evaluate(() => SSMPDLazy.script('/already.js?v=h-2'));
    assert.equal(fetched.filter(p => p === '/already.js').length, 1);
    // css once
    await page.evaluate(() => Promise.all([SSMPDLazy.css('/f/s.css?v=1'), SSMPDLazy.css('/f/s.css?v=1')]));
    assert.equal(await page.locator('link[rel=stylesheet][href^="/f/s.css"]').count(), 1);
    assert.equal(await page.evaluate(() => getComputedStyle(document.body).getPropertyValue('--lazy-ok').trim()), '1');
    assert.deepEqual(errors, []);
  } finally { await browser.close(); }
  console.log('PASS lazy load: nothing until asked, in order, once per file, failure → Arabic message + retry, css once, files already on the page reused.');
})().catch(e => { console.error(e); process.exit(1); });
