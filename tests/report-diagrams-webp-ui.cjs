// ci:fast
// Speed checklist item 2 (owner 2026-12-16): the dental chart and the physio body diagram in the report forms are the same pictures as
// lossless WebP (360 KB → 118 KB, 181 KB → 103 KB; every pixel identical); the printed reports keep the PNG. Covers
// assets/js/patients/render-patients.js (openDentalReportFormModal / openPhysioReportFormModal) in Chromium at 390 and 1280:
//   - the picture loads at its full size from the .webp;
//   - tapping the picture still places a mark at the tapped spot (dental: a tooth note row; physio: a pain point);
//   - the WebP files decode to exactly the PNG's pixels (checked in the browser on a canvas);
//   - ✕ closes the form (rule 10).
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
(async () => {
  for (const f of ['dental-teeth-chart', 'physio-body-diagram']) {
    const png = fs.statSync(path.join(root, 'assets/img', f + '.png')).size, webp = fs.statSync(path.join(root, 'assets/img', f + '.webp')).size;
    assert(webp < png * 0.7, f + ': the WebP is clearly smaller (' + webp + ' vs ' + png + ')');
  }
  const src = fs.readFileSync(path.join(root, 'assets/js/patients/render-patients.js'), 'utf8');
  assert.match(src, /PRINT_SITE_BASE \+ 'assets\/img\/dental-teeth-chart\.png"/, 'the printed dental report keeps the PNG');
  assert.match(src, /PRINT_SITE_BASE \+ 'assets\/img\/physio-body-diagram\.png"/, 'the printed physio report keeps the PNG');
  const browser = await chromium.launch();
  try {
    for (const width of [390, 1280]) {
      const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('**/*', r => { const u = new URL(r.request().url()); const f = path.join(root, decodeURIComponent(u.pathname));
        if (u.hostname === 'dx.test' && f.startsWith(root) && fs.existsSync(f) && fs.statSync(f).isFile()) return r.fulfill({ path: f });
        return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="c"></main></body></html>' }); });
      await page.goto('https://dx.test/');
      await page.addStyleTag({ path: path.join(root, 'assets/css/styles.css') });
      await page.evaluate(() => { window.SSMPDToast = { show() {} }; window.SSMPDAuth = { currentAdmin: { id: 'd1', role: 'super_admin', roles: ['super_admin'] } };
        window.SSMPDDb = new Proxy({ getAppSettings: async () => ({}) }, { get: (t, k) => k in t ? t[k] : async () => ({}) }); });
      for (const f of ['assets/js/latin-digits.js', 'assets/js/roles.js', 'assets/js/patients/render-patients.js']) await page.addScriptTag({ path: path.join(root, f) });
      for (const [kind, img, w0, h0] of [['dental', '#td-img', 1099, 636], ['physio', '#pp-img', 378, 410]]) {
        await page.evaluate(k => window.SSMPDRenderPatients.reportForms[k]({ id: 'p1', full_name: 'مريض تجريبي' }, null, () => {}), kind);
        await page.waitForSelector(img);
        await page.waitForFunction(s => { const i = document.querySelector(s); return i && i.complete && i.naturalWidth > 0; }, img);
        const info = await page.evaluate(s => { const i = document.querySelector(s); return { src: i.getAttribute('src'), w: i.naturalWidth, h: i.naturalHeight }; }, img);
        assert.match(info.src, /\.webp$/, kind + ': loads the WebP'); assert.equal(info.w, w0); assert.equal(info.h, h0);
        // same pixels as the PNG (decoded by the browser)
        const same = await page.evaluate(async ([s, png]) => { const a = document.querySelector(s), b = new Image(); b.src = png; await b.decode();
          const px = im => { const c = document.createElement('canvas'); c.width = im.naturalWidth; c.height = im.naturalHeight; const x = c.getContext('2d'); x.drawImage(im, 0, 0); return x.getImageData(0, 0, c.width, c.height).data; };
          const p = px(a), q = px(b); if (p.length !== q.length) return false; let diff = 0; for (let i = 0; i < p.length; i += 4) { if (p[i + 3] === 0 && q[i + 3] === 0) continue; /* fully transparent: no colour to compare */ for (let k = 0; k < 4; k++) if (Math.abs(p[i + k] - q[i + k]) > 1) { diff++; break; } } return diff; }, [img, info.src.replace('.webp', '.png')]);
        assert.equal(same, 0, kind + ': WebP pixels = PNG pixels');
        // tapping the picture still places a mark where it was tapped
        const before = await page.evaluate(() => document.querySelectorAll('.modal-backdrop .modal input, .modal-backdrop .modal [data-td-note], .modal-backdrop .modal [data-pp-note]').length);
        await page.locator(img).scrollIntoViewIfNeeded(); const box = await page.locator(img).boundingBox(); await page.mouse.click(box.x + box.width * 0.4, box.y + box.height * 0.5);
        await page.waitForTimeout(100);
        const after = await page.evaluate(() => document.querySelectorAll('.modal-backdrop .modal input, .modal-backdrop .modal [data-td-note], .modal-backdrop .modal [data-pp-note]').length);
        assert(after > before, kind + ': a mark was added by tapping the picture @' + width);
        // ✕ closes
        await page.click('.modal-backdrop .modal-close'); await page.waitForTimeout(100);
        assert.equal(await page.locator(img).count(), 0, kind + ': ✕ closes the form');
      }
      assert.deepEqual(errors, []); await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS report diagrams: the dental chart and physio diagram load as lossless WebP (same pixels as the PNG, much smaller), tapping still places a mark, ✕ closes, prints keep the PNG (390 + 1280).');
})().catch(e => { console.error(e); process.exit(1); });
