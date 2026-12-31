// ci:fast
// Full screen check 2026-12-31: Esc, ✕, a press outside and Back threw away typed text in most windows without a word. assets/js/unsaved-text.js asks
// «عندك كلام ما اتحفظش» first, in every window, from one place. Real Chromium, the real unsaved-text.js and back-nav.js.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const js = f => fs.readFileSync(path.join(__dirname, '../assets/js', f), 'utf8');
const page0 = `<html lang="ar" dir="rtl"><body><div class="topbar"><div class="topbar-tools"></div></div><main id="view-container"></main><script>
window.SSMPDGotoTab=t=>SSMPDBackNav.record(t);window.closes=0;
window.openWin=(own)=>{document.querySelectorAll('.modal-backdrop').forEach(e=>e.remove());const b=document.createElement('div');b.className='modal-backdrop';b.style.cssText='position:fixed;inset:0;background:#0003;display:grid;place-items:center';
b.innerHTML='<div class="modal" style="background:#fff;padding:20px"><button type="button" class="modal-close" aria-label="إغلاق">×</button><input type="search" name="q"><input name="amount"><textarea name="why"></textarea><select name="k"><option>1</option><option>2</option></select><button type="button" class="btn-primary" id="save">احفظ</button></div>';
function leave(){b.remove();closes++;}b.querySelector('.modal-close').onclick=own?leave:()=>{b.remove();closes++;};b.onclick=e=>{if(e.target===b){b.remove();closes++;}};b.querySelector('#save').onclick=()=>{if(window.saveCloses)b.querySelector('.modal-close').click();};document.body.appendChild(b);};
document.addEventListener('keydown',e=>{const b=document.querySelector('.modal-backdrop');if(e.key==='Escape'&&b){b.remove();closes++;}});</script></body></html>`;
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage({ viewport: { width: 900, height: 700 } }), errors = []; page.on('pageerror', e => errors.push(e.message));
    await page.route('https://t.test/', r => r.fulfill({ contentType: 'text/html', body: page0 })); await page.goto('https://t.test/'); await page.addScriptTag({ content: js('back-nav.js') }); await page.addScriptTag({ content: js('unsaved-text.js') });
    const isOpen = () => page.evaluate(() => !!document.querySelector('.modal-backdrop')), asked = () => page.evaluate(() => !!document.querySelector('[data-form-leave]')), val = n => page.inputValue('.modal-backdrop [name=' + n + ']');
    const fresh = async (own) => page.evaluate(o => { window.saveCloses = false; openWin(o); }, own || false), type = (n, t) => page.click('.modal-backdrop [name=' + n + ']').then(() => page.keyboard.type(t));
    const ways = { Escape: () => page.keyboard.press('Escape'), '✕': () => page.click('.modal-close'), outside: () => page.mouse.click(5, 690), Back: () => page.evaluate(() => { SSMPDBackNav.back(); }) };
    await page.evaluate(() => SSMPDBackNav.record('home'));
    for (const [name, go] of Object.entries(ways)) {
      await fresh(); await go(); assert.deepEqual([await asked(), await isOpen()], [false, false], name + ': nothing typed → closes at once');
      await fresh(); await type('why', 'كلام مهم'); await go(); assert.deepEqual([await asked(), await isOpen()], [true, true], name + ': asks'); assert.match(await page.textContent('[data-form-leave]'), /عندك كلام ما اتحفظش/);
      await page.click('[data-leave-stay]'); assert.deepEqual([await asked(), await val('why')], [false, 'كلام مهم'], name + ': the text is still there');
      await go(); assert(await asked()); await page.keyboard.press('Escape'); assert.deepEqual([await asked(), await isOpen()], [false, true], name + ': Esc on the question = keep writing');
      await go(); const n = await page.evaluate(() => closes); await page.click('[data-leave-go]'); assert.deepEqual([await asked(), await isOpen(), await page.evaluate(() => closes)], [false, false, n + 1], name + ': leaves, once');
    }
    await fresh(); await type('q', 'بحث'); await page.selectOption('.modal-backdrop select', { index: 1 }); await ways.Escape(); assert.equal(await asked(), false, 'a search or a choice is not text');
    await fresh(); await type('amount', '5'); await page.keyboard.press('Backspace'); await ways['✕'](); assert.equal(await asked(), false, 'erased again');
    await fresh(); await page.evaluate(() => { document.querySelector('[name=why]').value = 'من الشاشة'; }); await ways['✕'](); assert.equal(await asked(), false, 'text put by the screen');
    await fresh(); await type('why', 'ن'); await page.evaluate(() => { window.saveCloses = true; }); await page.click('#save'); assert.deepEqual([await asked(), await isOpen()], [false, false], 'a window its own save closes is never stopped');
    await fresh(); await type('why', 'ن'); await page.click('#save'); await ways['✕'](); assert.equal(await asked(), false, 'saved and still open');
    await fresh(true); await type('why', 'ن'); await ways['✕'](); assert.equal(await asked(), false, 'a form with its own question (guardForm) is left to it');
    await fresh(); await type('why', 'ن'); await page.evaluate(() => { const x = document.createElement('div'); x.innerHTML = '<button type="button" id="small" aria-label="إغلاق">✕</button>'; document.querySelector('.modal').appendChild(x); small.onclick = () => x.remove(); }); await page.click('#small'); assert.deepEqual([await asked(), await isOpen()], [false, true], 'the ✕ of a small box inside the window closes that box only');
    await fresh(); await page.evaluate(() => { const m = document.querySelector('.modal-backdrop'); m.className = 'mr-panel'; m.setAttribute('role', 'dialog'); }); await page.click('[name=why]'); await page.keyboard.type('ن'); await page.click('.modal-close'); assert.equal(await asked(), false, 'a window that keeps the words itself (طلب تعديل, support questions, meetings) is not asked about');
    assert.deepEqual(errors, []); console.log('PASS typed text asks before Esc, ✕, outside and Back; never after a save, a search or a choice');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
