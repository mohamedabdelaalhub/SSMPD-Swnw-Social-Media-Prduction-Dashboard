// ci:fast
// The printed prescription in a real browser: every page is its own official form, text stays between 103mm and 246mm of each page, no word is lost,
// the exercises' title stays with the first exercise, and a short one is one page without a page number. Invented data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..');
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage(); await page.setContent('<!doctype html><html dir="rtl"><body></body></html>');
    await page.addScriptTag({ content: fs.readFileSync(path.join(ROOT, 'assets/js/patients/patient-rx-form.js'), 'utf8') });
    const run = rx => page.evaluate(async rx => {
      let html = ''; const win = { document: { open() {}, close() {}, write(x) { html = x; } } };
      await window.SSMPDRxForm.print({ full_name: 'مريض تجربة' }, rx, { bg: 'data:image/gif;base64,R0lGODlhAQABAAAAACw=', css: '', wait() {} }, win);
      const doc = new DOMParser().parseFromString(html, 'text/html'); document.head.innerHTML = '<style>' + doc.querySelector('style').textContent + '</style>'; document.body.innerHTML = doc.body.innerHTML;
      const mm = 96 / 25.4; return [...document.querySelectorAll('.rxp')].map(p => { const r = p.getBoundingClientRect(), t = p.querySelector('.t'), a = t.getBoundingClientRect(); return { h: Math.round(r.height / mm), top: Math.round((a.top - r.top) / mm), over: t.scrollHeight - t.clientHeight, img: !!p.querySelector('img'), text: t.textContent, no: (p.querySelector('.n') || {}).textContent || '', last: t.lastElementChild && t.lastElementChild.textContent }; });
    }, rx);
    const drug = i => ({ id: 'd' + i, kind: 'drug', name: 'Demo Drug ' + i, dose: 'قرص واحد', freq: 'd2', days: 14, note: 'بعد الأكل' }), words = Array.from({ length: 700 }, (_, i) => 'كلمة' + (i + 1));
    const head = { report_date: '2026-12-22', doctor_name: 'طبيب تجربة', specialty: '', diagnosis: 'تشخيص تجريبي' };
    const ok = (p, n) => { p.forEach((x, i) => { assert.equal(x.h, 297); assert.equal(x.top, 103); assert.ok(x.over <= 1, 'page ' + (i + 1) + ' overflows by ' + x.over); assert.ok(x.img); assert.equal(x.no, p.length > 1 ? `صفحة ${i + 1} من ${p.length}` : ''); }); if (n) assert.equal(p.length, n); };
    ok(await run({ ...head, lines: [drug(1), { ...drug(2), stopped: true }], rx_free_text: 'المتابعة بعد أسبوع.' }), 1);
    let p = await run({ ...head, lines: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14].map(drug).concat([{ id: 'x', kind: 'exercise', name: 'تمرين تجريبي', freq: 'd2', days: 7 }]), rx_free_text: words.join(' ') + '\nسطر أخير' });
    ok(p); assert.ok(p.length > 2); const all = p.map(x => x.text).join(' '); assert.deepEqual(all.match(/كلمة\d+/g), words, 'every word once, in order'); assert.match(all, /سطر أخير/); assert.ok(p.some(x => /التمارينتمرين تجريبي/.test(x.text)));
    for (let i = 1; i < 15; i++) assert.ok(new RegExp('\\b' + i + '\\)Demo Drug ' + i + 'قرص').test(all), 'medicine ' + i + ' whole');
    p = await run({ ...head, lines: [], rx_text: words.slice(0, 300).join(' ') + '\n\nسطر أخير' }); ok(p); assert.ok(p.length > 1, 'an old long text no longer runs over the form'); assert.deepEqual(p.map(x => x.text).join(' ').match(/كلمة\d+/g), words.slice(0, 300));
    console.log('rx-print-pages-ui: ok');
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message); process.exit(1); });
