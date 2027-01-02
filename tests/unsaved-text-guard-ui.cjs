// ci:fast
// Full screen check 2026-12-31: Esc, ✕, a press outside and Back threw away typed text in most windows without a word. assets/js/unsaved-text.js asks
// «عندك كلام ما اتحفظش» first, in every window, from one place. Real Chromium, the real unsaved-text.js and back-nav.js.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const js = f => fs.readFileSync(path.join(__dirname, '../assets/js', f), 'utf8');
const page0 = `<html lang="ar" dir="rtl"><body><div class="topbar"><div class="topbar-tools"></div></div><main id="view-container"></main><script>
window.SSMPD_CONFIG={switches:{askBeforeClosing:true}};window.SSMPDGotoTab=t=>SSMPDBackNav.record(t);window.closes=0;
window.openWin=(own)=>{document.querySelectorAll('.modal-backdrop').forEach(e=>e.remove());const b=document.createElement('div');b.className='modal-backdrop';b.style.cssText='position:fixed;inset:0;background:#0003;display:grid;place-items:center';
b.innerHTML='<div class="modal" style="background:#fff;padding:20px"><button type="button" class="modal-close" aria-label="إغلاق">×</button><input type="search" name="q"><input name="amount"><textarea name="why"></textarea><select name="k"><option>1</option><option>2</option></select><button type="button" class="btn-primary" id="save">احفظ</button></div>';
function leave(){b.remove();closes++;}b.querySelector('.modal-close').onclick=own?leave:()=>{b.remove();closes++;};b.onclick=e=>{if(e.target===b){b.remove();closes++;}};b.querySelector('#save').onclick=()=>{if(window.saveCloses)b.querySelector('.modal-close').click();};document.body.appendChild(b);};
document.addEventListener('keydown',e=>{const b=document.querySelector('.modal-backdrop');if(e.key==='Escape'&&b){b.remove();closes++;}});</script></body></html>`;
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage({ viewport: { width: 900, height: 700 } }), errors = []; page.on('pageerror', e => errors.push(e.message));
    await page.route('https://t.test/', r => r.fulfill({ contentType: 'text/html', body: page0 })); await page.goto('https://t.test/'); await page.addScriptTag({ content: js('back-nav.js') }); await page.addScriptTag({ content: js('toast.js') }); await page.addScriptTag({ content: js('unsaved-text.js') });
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
    // a save forgets the words only when it is accepted
    const save = (how, ms) => page.evaluate(([h, m]) => { document.getElementById('save').onclick = () => { const go = () => { if (h === 'ok') SSMPDToast.show('اتحفظ'); if (h === 'error') SSMPDToast.show('رفض السيرفر', 'error'); if (h === 'word') SSMPDToast.show('اكتب السبب'); }; if (m) setTimeout(go, m); else go(); }; }, [how, ms]), names = [['accepted, still open', 'ok', 40, false], ['refused by the server', 'error', 40, true], ['refused at once by the form, in plain words', 'word', 0, true], ['no answer at all', '', 0, true]];
    for (const [n, how, ms, asks] of names) { await fresh(); await type('why', 'ن'); await save(how, ms); await page.click('#save'); await page.waitForTimeout(90); await ways['✕'](); assert.equal(await asked(), asks, n); if (asks) { assert.equal(await val('why'), 'ن'); await page.click('[data-leave-go]'); } }
    await fresh(); await type('why', 'ن'); await save('ok', 60); await page.click('#save'); await type('why', ' وزيادة'); await page.waitForTimeout(120); await ways['✕'](); assert.equal(await asked(), true, 'what was typed after the press is still unsaved'); await page.click('[data-leave-go]');
    for (const name of ['قفل', 'اقفل']) { await fresh(); await page.evaluate(n => { const x = document.querySelector('.modal-close'); x.className = ''; x.setAttribute('aria-label', n); }, name); await type('why', 'ن'); await page.click('[aria-label="' + name + '"]'); assert.equal(await asked(), true, 'a ✕ named ' + name); await page.click('[data-leave-go]'); assert.equal(await isOpen(), false); }
    await page.evaluate(() => { SSMPD_CONFIG.switches.askBeforeClosing = false; }); for (const [name, go] of Object.entries(ways)) { await fresh(); await type('why', 'ن'); await go(); assert.deepEqual([await asked(), await isOpen()], [false, false], name + ': switch off = as it was'); } await page.evaluate(() => { SSMPD_CONFIG.switches.askBeforeClosing = true; });
    await fresh(true); await type('why', 'ن'); await ways['✕'](); assert.equal(await asked(), false, 'a form with its own question (guardForm) is left to it');
    await fresh(); await type('why', 'ن'); await page.evaluate(() => { const x = document.createElement('div'); x.innerHTML = '<button type="button" id="small" aria-label="إغلاق">✕</button>'; document.querySelector('.modal').appendChild(x); small.onclick = () => x.remove(); }); await page.click('#small'); assert.deepEqual([await asked(), await isOpen()], [false, true], 'the ✕ of a small box inside the window closes that box only');
    await fresh(); await page.evaluate(() => { const m = document.querySelector('.modal-backdrop'); m.className = 'mr-panel'; m.setAttribute('role', 'dialog'); }); await page.click('[name=why]'); await page.keyboard.type('ن'); await page.click('.modal-close'); assert.equal(await asked(), false, 'a window that keeps the words itself (طلب تعديل, support questions, meetings) is not asked about');
    const list = f => js(f).match(/CLOSE ?= ?'([^']+)'/)[1]; assert.equal(list('unsaved-text.js'), list('back-nav.js'), 'one list of ✕ names'); assert.match(fs.readFileSync(path.join(__dirname, '../config.js'), 'utf8'), /phoneBackInside: false, askBeforeClosing: false/);
    assert.deepEqual(errors, []); console.log('PASS typed text asks before Esc, ✕, outside and Back; never after a save, a search or a choice');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
