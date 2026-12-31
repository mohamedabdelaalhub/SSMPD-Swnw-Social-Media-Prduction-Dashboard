// ci:fast
// Full screen check 2026-12-31: on a browser set to English the staff read «Please select an item in the list.» in almost every window.
// assets/js/form-messages-ar.js answers in Arabic for every form. Real Chromium in English; the look and the rules of the fields do not change.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const src = fs.readFileSync(path.join(__dirname, '../assets/js/form-messages-ar.js'), 'utf8');
const html = `<html lang="ar"><form onsubmit="event.preventDefault();window.saved=(window.saved||0)+1">
<select name="s" required><option value="">—</option><option value="1">1</option></select><input name="t" required><input name="n" type="number" min="1" max="50" step="1" value="2"><input name="m" type="number" step="0.01" value="1">
<input name="d" type="date" min="2027-01-05" value="2027-01-06"><input name="e" type="email" value="a@b.c"><label><input type="radio" name="r" value="a" required>أ</label><label><input type="radio" name="r" value="b">ب</label><input name="c" type="checkbox" required><input name="own"><button>احفظ</button></form></html>`;
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage({ locale: 'en-US' }); await page.setContent(html); await page.addScriptTag({ content: src });
    const f = (n, fn) => page.$eval('[name=' + n + ']', fn), msg = n => f(n, e => e.validationMessage), press = () => page.click('button'), set = (n, v) => page.evaluate(([n, v]) => { document.querySelector('[name=' + n + ']').value = v; }, [n, v]);
    await press(); assert.equal(await page.evaluate(() => window.saved), undefined, 'still refused');
    assert.deepEqual([await msg('s'), await msg('t'), await msg('r'), await msg('c')], ['اختار من القايمة', 'اكتب الخانة دي', 'اختار واحد من الاختيارات', 'علّم على المربع ده علشان تكمّل']);
    // filled by code, with no typing: the next press must not stay refused
    await set('s', '1'); await set('t', 'نص'); await page.evaluate(() => { document.querySelector('[name=r]').checked = true; document.querySelector('[name=c]').checked = true; }); await press(); assert.equal(await page.evaluate(() => window.saved), 1, 'a field filled by code passes');
    for (const [n, v, ok, m] of [['n', '0', '2', 'أقل رقم مسموح 1'], ['n', '99', '2', 'أكبر رقم مسموح 50'], ['n', '1.5', '2', 'اكتب رقم من غير كسور'], ['m', '1.005', '1', 'رقمين بس بعد العلامة العشرية'], ['d', '2027-01-01', '2027-01-06', 'اختار يوم 5/1/2027 أو بعده'], ['e', 'x', 'a@b.c', 'الإيميل مش مكتوب صح، مثال: name@example.com']]) {
      await set(n, v); await press(); assert.equal(await msg(n), m); await set(n, ok);
    }
    await press(); assert.equal(await page.evaluate(() => window.saved), 2);
    // typing takes the text off at once; a check by code works the same
    await set('t', ''); await press(); assert(await msg('t')); await page.type('[name=t]', 'ن'); assert.equal(await msg('t'), '');
    await set('t', ''); assert.equal(await page.evaluate(() => document.forms[0].reportValidity()), false); assert.equal(await msg('t'), 'اكتب الخانة دي'); await set('t', 'ن'); assert.equal(await page.evaluate(() => document.forms[0].checkValidity()), true);
    // a form's own text stays as it is and is never taken off by this file
    await f('own', e => e.setCustomValidity('الخدمة دي مقفولة')); await press(); assert.equal(await msg('own'), 'الخدمة دي مقفولة'); await press(); assert.equal(await msg('own'), 'الخدمة دي مقفولة'); await f('own', e => e.setCustomValidity(''));
    // the English interface keeps the browser's words
    await page.evaluate(() => { document.documentElement.lang = 'en'; }); await set('t', ''); await press(); assert.match(await msg('t'), /Please/);
    console.log('PASS browser form messages in Arabic, in every form, from one place');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
