// ci:fast
// «مرفقات تصميم Claude: صور أو فيديو» (owner 2026-12-06, mockup docs/ui-references/mockups/video-attachments.html).
// Real design-inputs.js + db.js over a mocked Supabase client; storage uploads go through the real XHR path and are
// intercepted here, so the test sees the exact storage URL (videos carry «-video-»). No live server is touched.
const assert = require('node:assert/strict'), fs = require('node:fs'), http = require('node:http'), path = require('node:path');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const FX = path.join(__dirname, 'fixtures', 'video');
const SHOTS = process.env.VIDEO_ATTACH_SHOTS || '';

(async () => {
  const server = http.createServer((req, res) => {
    if (req.url === '/__blank') { res.setHeader('Content-Type', 'text/html'); return res.end('<!doctype html><title>t</title>'); }
    const file = path.resolve(root, '.' + decodeURIComponent(req.url.split('?')[0]));
    if (!file.startsWith(root + path.sep)) return res.writeHead(403).end();
    fs.readFile(file, (e, b) => {
      if (e) return res.writeHead(404).end();
      const type = file.endsWith('.js') ? 'text/javascript; charset=utf-8' : file.endsWith('.css') ? 'text/css; charset=utf-8' : file.endsWith('.woff2') ? 'font/woff2' : 'text/html';
      res.setHeader('Content-Type', type); res.end(b);
    });
  }).listen(0);
  const base = 'http://127.0.0.1:' + server.address().port;
  let browser;
  try {
    browser = await chromium.launch({ headless: true });
    for (const [role, width] of [['page_manager', 1280], ['page_manager', 390], ['designer', 1280], ['approver', 390], ['super_admin', 390]]) {
      const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 });
      const errors = []; page.on('pageerror', e => errors.push(e.message));
      const uploads = []; let holdUploads = false, failNext = 0, releaseUpload;
      await page.route('https://api.test/storage/v1/object/**', async route => {
        const url = route.request().url(), cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*', 'Access-Control-Allow-Methods': 'POST,OPTIONS' };
        if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
        uploads.push(decodeURIComponent(url.replace('https://api.test/storage/v1/object/', '')));
        if (failNext > 0) { failNext--; return route.abort('failed'); }
        if (holdUploads) await new Promise(r => { releaseUpload = r; });
        return route.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: '{"Key":"ok"}' });
      });
      await page.route('https://files.test/**', route => {
        const p = route.request().url();
        const f = /video/.test(p) ? 'short-4s.webm' : 'photo.png';
        return route.fulfill({ status: 200, contentType: /webm/.test(f) ? 'video/webm' : 'image/png', body: fs.readFileSync(path.join(FX, f)) });
      });
      await page.goto(base + '/__blank');
      await page.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="background:#EEF0F3;padding:16px"><div id="modal" style="max-width:880px;margin:0 auto;background:#fff;border-radius:20px;padding:16px"></div></body></html>');
      for (const css of ['styles', 'swnw-calm', 'design-inputs']) await page.addStyleTag({ url: base + '/assets/css/' + css + '.css' });
      await page.evaluate(({ role }) => {
        window.SSMPD_CONFIG = { supabase: { url: 'https://api.test', anonKey: 'anon' } };
        window.dbRows = []; window.dbCalls = [];
        const builder = table => {
          const q = { table, op: 'select', filters: {} };
          const api = {
            select() { return api; }, order() { return api; }, single() { q.single = true; return api; },
            eq(k, v) { q.filters[k] = v; return api; },
            insert(row) { q.op = 'insert'; q.row = row; return api; },
            delete() { q.op = 'delete'; return api; },
            then(ok, bad) {
              dbCalls.push({ table: q.table, op: q.op, filters: q.filters });
              let data;
              if (q.op === 'insert') { data = Object.assign({ id: 'r' + (dbRows.length + 1), created_at: new Date().toISOString() }, q.row); dbRows.push(data); }
              else if (q.op === 'delete') { dbRows = dbRows.filter(r => r.id !== q.filters.id); data = null; }
              else data = dbRows.filter(r => r.content_id === q.filters.content_id);
              return Promise.resolve({ data, error: null }).then(ok, bad);
            }
          };
          return api;
        };
        window.supabase = { createClient: () => ({
          auth: { getSession: async () => ({ data: { session: { access_token: 'tok-' + role } } }) },
          from: builder, rpc: async () => ({ data: null, error: null }), functions: { invoke: async () => ({ data: {} }) },
          storage: { from: b => ({
            upload: async () => ({ data: {}, error: null }), remove: async paths => { dbCalls.push({ storage: b, remove: paths }); return { data: {}, error: null }; },
            createSignedUrl: async p => ({ data: { signedUrl: 'https://files.test/' + p }, error: null })
          }) },
          channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {}
        }) };
        window.SSMPDAuth = { currentAdmin: { id: role === 'page_manager' ? 'pm1' : role + '-1', role } };
      }, { role });
      for (const js of ['latin-digits', 'db', 'content/design-inputs']) await page.addScriptTag({ url: base + '/assets/js/' + js + '.js' });
      await page.evaluate(() => { SSMPDDb.mirrorToServer = () => {}; });

      if (role === 'page_manager') {
        // ── «مادة جديدة»: pick files before saving, ✕ removes, errors in plain Arabic, then upload with progress after save.
        await page.evaluate(() => { document.getElementById('modal').innerHTML = SSMPDDesignInputs.createHtml(); });
        assert.deepEqual(await page.locator('.ci-zone > b').allTextContents(), ['صور أو فيديو تتستخدم في التصميم', 'مثال للشكل المطلوب']);
        assert.match(await page.getAttribute('#cf-ci-use', 'accept'), /video\/mp4/);
        assert.match(await page.getAttribute('#cf-ci-use', 'accept'), /video\/quicktime/);
        await page.setInputFiles('#cf-ci-use', [path.join(FX, 'short-4s.webm'), path.join(FX, 'photo.png')]);
        await page.waitForFunction(() => document.querySelectorAll('[data-ci-pending-tile]').length === 2);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-new-' + (width > 600 ? 'desktop' : 'mobile') + '.png'), fullPage: true });
        await page.setInputFiles('#cf-ci-reference', [{ name: 'جولة طويلة.webm', mimeType: 'video/webm', buffer: fs.readFileSync(path.join(FX, 'long-70s.webm')) }, { name: 'عرض سعر.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF') }]);
        await page.waitForFunction(() => document.querySelectorAll('[data-claude-inputs-new] .ci-note.err').length === 2);
        let errs = await page.locator('[data-claude-inputs-new] .ci-note.err').allInnerTexts();
        assert(errs.some(t => t.includes('الحد دقيقة')), 'long video rejected: ' + errs);
        assert(errs.some(t => t.includes('مش صورة ولا فيديو')), 'pdf rejected');
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-error-' + (width > 600 ? 'desktop' : 'mobile') + '.png'), fullPage: true });
        // a 51MB MOV (built in the page: Playwright can't pass >50MB buffers)
        await page.evaluate(() => { const dt = new DataTransfer(); dt.items.add(new File([new ArrayBuffer(51 * 1024 * 1024)], 'حفلة.mov', { type: 'video/quicktime' })); const i = document.getElementById('cf-ci-reference'); i.files = dt.files; i.dispatchEvent(new Event('change', { bubbles: true })); });
        await page.waitForFunction(() => /الحد 50MB/.test(document.querySelector('[data-claude-inputs-new] .ci-errs').innerText));
        await page.setInputFiles('#cf-ci-reference', { name: 'جولة في العيادة.mp4', mimeType: 'video/mp4', buffer: Buffer.alloc(26 * 1024 * 1024) });
        await page.waitForFunction(() => document.querySelectorAll('[data-ci-pending-tile]').length === 3);
        assert.equal(await page.locator('[data-ci-warn]').count(), 1, '>25MB video shows the Wi-Fi pill');
        // name + extension pill, no bidi flip
        assert.deepEqual((await page.locator('[data-ci-pending-tile] .ci-ext').allTextContents()).sort(), ['mp4', 'png', 'webm']);
        assert.deepEqual((await page.locator('[data-ci-pending-tile] .ci-name bdi').allTextContents()).sort(), ['photo', 'short-4s', 'جولة في العيادة']);
        assert.equal(await page.evaluate(() => SSMPDDesignInputs.pendingError(document)), '');
        // ✕ removes one before saving (rule 10/11: nothing uploaded for it)
        await page.click('[data-ci-pending-tile="1"] [data-ci-remove]');
        assert.equal(await page.locator('[data-ci-pending-tile]').count(), 2);
        holdUploads = true;
        const done = page.evaluate(() => SSMPDDesignInputs.uploadPending(document, 'c1', 'pm1'));
        await page.waitForFunction(() => document.querySelector('[data-ci-bar]:not([hidden])'));
        await page.waitForTimeout(200);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-uploading-' + (width > 600 ? 'desktop' : 'mobile') + '.png'), fullPage: true });
        holdUploads = false; releaseUpload && releaseUpload();
        assert.deepEqual(await done, []);
        assert.equal(uploads.length, 2);
        assert(uploads.every(u => u.startsWith('video-inputs/pm1/claude-inputs/c1/')), uploads.join());
        assert(/\/use-video-\d+-\w+-short-4s\.webm$/.test(uploads[0]), 'video path carries -video-: ' + uploads[0]);
        assert(/\/reference-video-\d+-\w+-/.test(uploads[1]), 'reference video carries -video-: ' + uploads[1]);
        assert.deepEqual(await page.evaluate(() => dbRows.map(r => [r.content_id, r.kind, r.created_by])), [['c1', 'use', 'pm1'], ['c1', 'reference', 'pm1']]);
        // image naming unchanged
        uploads.length = 0;
        await page.evaluate(() => { document.getElementById('modal').innerHTML = SSMPDDesignInputs.createHtml(); });
        await page.setInputFiles('#cf-ci-use', path.join(FX, 'photo.png'));
        await page.waitForFunction(() => document.querySelectorAll('[data-ci-pending-tile]').length === 1);
        await page.evaluate(() => SSMPDDesignInputs.uploadPending(document, 'c1', 'pm1'));
        assert(/\/use-\d+-\w+-photo\.png$/.test(uploads[0]) && !/-video-/.test(uploads[0]), 'image path unchanged: ' + uploads[0]);
      } else {
        await page.evaluate(() => {
          dbRows = [
            { id: 'r1', content_id: 'c1', kind: 'use', storage_path: 'pm1/claude-inputs/c1/use-video-1-a-device.webm', file_name: 'جهاز العلاج الطبيعي.webm', created_by: 'pm1' },
            { id: 'r2', content_id: 'c1', kind: 'use', storage_path: 'pm1/claude-inputs/c1/use-2-b-photo.png', file_name: 'صورة الجهاز.png', created_by: 'pm1' },
            { id: 'r3', content_id: 'c1', kind: 'reference', storage_path: 'pm1/claude-inputs/c1/reference-3-c-old.png', file_name: 'مثال بوست عرض.png', created_by: 'pm1' }
          ];
        });
      }

      // ── saved item box (review / designer / production item modal)
      await page.evaluate(() => { document.getElementById('modal').innerHTML = SSMPDDesignInputs.html({ id: 'c1', content_format: 'image_post' }); SSMPDDesignInputs.wire(document, { id: 'c1' }); });
      await page.waitForFunction(() => document.querySelectorAll('[data-ci-row]').length >= 2);
      const canDelete = role === 'page_manager' || role === 'super_admin';
      assert.equal(await page.locator('[data-ci-del]').count() > 0, canDelete, role + ' delete visibility');
      const videoBtn = page.locator('[data-ci-row] [data-ci-open]', { hasText: 'شغّل' }).first();
      assert.equal(await videoBtn.count(), 1, 'video tile has «شغّل»');
      assert(await page.locator('[data-ci-row] [data-ci-open]', { hasText: 'فتح' }).count() >= 1, 'image keeps «فتح»');
      await page.waitForTimeout(400);
      if (SHOTS && (role === 'designer' || role === 'approver')) await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-done-' + (width > 600 ? 'desktop' : 'mobile') + '.png'), fullPage: true });
      // player dialog: opens, plays from the signed URL, ✕ closes (rule 10); Esc and outside click also close
      await videoBtn.click();
      await page.waitForSelector('[data-ci-player] video');
      assert.match(await page.getAttribute('[data-ci-player] video', 'src'), /^https:\/\/files\.test\/pm1\/claude-inputs\/c1\/use-video-/);
      assert.equal(await page.getAttribute('[data-ci-player-tab]', 'target'), '_blank');
      await page.waitForFunction(() => document.querySelector('[data-ci-player] video').readyState >= 1);
      if (SHOTS && (role === 'designer' || role === 'approver')) await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-player-' + (width > 600 ? 'desktop' : 'mobile') + '.png') });
      await page.click('[data-ci-player-close]');
      assert.equal(await page.locator('[data-ci-player]').count(), 0, '✕ closes the player');
      await videoBtn.click(); await page.waitForSelector('[data-ci-player]'); await page.keyboard.press('Escape');
      assert.equal(await page.locator('[data-ci-player]').count(), 0, 'Esc closes');
      await page.locator('[data-ci-row] [data-ci-open]', { hasText: 'فتح' }).first().click();
      await page.waitForSelector('[data-ci-player] img');
      await page.mouse.click(5, 5);
      assert.equal(await page.locator('[data-ci-player]').count(), 0, 'outside click closes');

      // upload from the saved item: progress → ✕ cancel; failure → «جرّب تاني» succeeds; dismiss ✕
      uploads.length = 0; holdUploads = true;
      await page.setInputFiles('#ci-use-c1', path.join(FX, 'short-4s.webm'));
      await page.waitForSelector('[data-ci-cancel]');
      await page.click('[data-ci-cancel]');
      await page.waitForFunction(() => !document.querySelector('[data-ci-up]'));
      holdUploads = false; releaseUpload && releaseUpload();
      const before = await page.evaluate(() => dbRows.length);
      failNext = 1;
      await page.setInputFiles('#ci-reference-c1', path.join(FX, 'short-4s.webm'));
      await page.waitForSelector('[data-ci-retry]');
      if (SHOTS && role === 'designer') await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-failed-desktop.png'), fullPage: true });
      if (SHOTS && role === 'approver') await page.screenshot({ path: path.join(SHOTS, 'video-attachments-built-failed-mobile.png'), fullPage: true });
      assert.equal(await page.evaluate(() => dbRows.length), before, 'failed upload adds no row');
      await page.click('[data-ci-retry]');
      await page.waitForFunction(n => dbRows.length === n + 1, before);
      assert(uploads.filter(u => /reference-video-/.test(u)).length >= 2, 'retry re-sends the same file with -video-');
      await page.waitForFunction(() => !document.querySelector('[data-ci-up]'));
      failNext = 1;
      await page.setInputFiles('#ci-use-c1', path.join(FX, 'photo.png'));
      await page.waitForSelector('[data-ci-dismiss]');
      await page.click('[data-ci-dismiss]');
      assert.equal(await page.locator('[data-ci-up]').count(), 0, '✕ dismisses a failed upload');
      // delete still works for the roles that may delete
      if (canDelete) {
        const n = await page.evaluate(() => dbRows.length);
        await page.locator('[data-ci-del]').first().click();
        await page.waitForFunction(m => dbRows.length === m - 1, n);
      }
      // the same tables only: claude_design_inputs + storage video-inputs
      assert.deepEqual([...new Set(await page.evaluate(() => dbCalls.filter(c => c.table).map(c => c.table)))], ['claude_design_inputs']);
      // English digits and no page overflow
      assert(await page.evaluate(() => !/[٠-٩]/.test(document.body.innerText)), 'English digits');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no overflow @' + width);
      assert.deepEqual(errors, []);
      await page.close();
    }
    console.log('PASS design inputs video: picks images + MP4/MOV, rejects >60s / >50MB / non-media in plain Arabic, Wi-Fi pill >25MB, ✕ before save, per-file progress + cancel, «جرّب تاني», videos stored with -video- (images unchanged), «شغّل» player with ✕/Esc/outside, delete per role (page_manager/designer/approver/super_admin @1280/390); same claude_design_inputs + video-inputs only.');
  } finally { if (browser) await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
