// Full screen check 2026-12-31, real Chromium and the real app.js + back-nav.js:
//  - sign-in: Enter in the password box did nothing (only a mouse press on «دخول»);
//  - a screen opened part-way down the page (the scroll of the screen before it stayed); now it opens from the top and the old place comes back
//    with the back arrow only;
//  - the phone's / browser's Back left the dashboard from any screen; now it closes the open window, steps back a screen, and only on the last
//    screen a second press leaves. A step a screen adds itself (the patient's page, the tasks) is left to that screen.
const fs = require('node:fs'), path = require('node:path'), http = require('node:http'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs'), root = path.resolve(__dirname, '..');
const html = `<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"></head><body><div id="app-root"></div><script>
window.logins=[];window.SSMPD_CONFIG={centerName:'مركز تجريبي',switches:{phoneBackInside:!location.search}};window.SSMPDI18n={textHtml:s=>s,buttonHtml:()=>'<button type="button" data-language-switch>English</button>'};window.SSMPDToast={msgs:[],show(m){this.msgs.push(m);},error(){}};
window.SSMPDAuth={currentAdmin:{id:'gm',name:'مدير تجربة',role:'general_manager'},signIn:(e,p)=>{logins.push([e,p]);return Promise.reject(Error('Invalid login credentials'));}};
window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:()=>Promise.resolve({data:null})}};
const tall=n=>({render:r=>{r.innerHTML='<h1>'+n+'</h1><div style="height:3000px"></div>';}});
window.SSMPDPersonalHome={render:tall('home').render,mountNotifications(){}};window.SSMPDRenderTasks=tall('tasks');window.SSMPDHR=tall('hr');window.SSMPDRenderLeads=tall('leads');
</script><script src="/assets/js/roles.js"></script><script src="/assets/js/back-nav.js"></script><script src="/assets/js/app.js"></script></body></html>`;
(async () => {
  const server = http.createServer((q, r) => { const u = q.url.split('?')[0]; if (u === '/') { r.setHeader('content-type', 'text/html; charset=utf-8'); return r.end(html); } const p = path.join(root, u); if (!p.startsWith(root) || !fs.existsSync(p)) { r.statusCode = 404; return r.end(); }
    r.setHeader('content-type', p.endsWith('.css') ? 'text/css; charset=utf-8' : 'text/javascript; charset=utf-8'); let s = fs.readFileSync(p);
    if (u === '/assets/js/app.js') { s = String(s); s = s.slice(0, s.indexOf('  // ---------- تشغيل ----------')) + 'window.__app={shell:renderShell,go:switchTab,login:()=>showAuthScreen("login")};})();'; } r.end(s); }).listen(0);
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const page = await browser.newPage({ viewport: { width, height: 844 } }), errors = []; page.on('pageerror', e => errors.push(e.message)); const url = 'http://localhost:' + server.address().port + '/';
      await page.goto(url);
      // Enter signs in, once
      await page.evaluate(() => __app.login()); await page.fill('#auth-email', 'user@example.test'); await page.fill('#auth-pass', 'secret'); await page.press('#auth-pass', 'Enter');
      await page.waitForSelector('.err-msg'); assert.deepEqual(await page.evaluate(() => logins), [['user@example.test', 'secret']], 'Enter = «دخول»'); assert.equal(page.url(), url, 'the page itself does not submit');
      await page.fill('#auth-email', 'user@example.test'); await page.fill('#auth-pass', 'secret'); await page.click('#auth-submit'); await page.waitForFunction(() => logins.length === 2); await page.waitForSelector('.err-msg');
      // a new screen opens from its top; the arrow brings the old place back
      await page.evaluate(() => __app.shell()); const tabs = await page.evaluate(() => ['tasks', 'leads'].filter(t => SSMPDRoles.canSeeTab(SSMPDAuth.currentAdmin, t))); assert.equal(tabs.length, 2);
      const at = () => page.evaluate(() => [SSMPDBackNav._t.current(), Math.round(scrollY)]), click = async t => { await page.mouse.click(width / 2, 840); await page.evaluate(t => __app.go(t), t); };
      await page.evaluate(() => { __app.go('home'); scrollTo(0, 900); }); await click('tasks'); assert.deepEqual(await at(), ['tasks', 0], 'opens from the top');
      await page.evaluate(() => scrollTo(0, 500)); await page.evaluate(() => __app.go('tasks')); assert.equal((await at())[1], 500, 'the same screen again keeps its place');
      await click('leads'); assert.deepEqual(await at(), ['leads', 0]);
      await page.evaluate(() => SSMPDBackNav.back()); await page.waitForFunction(() => scrollY === 500); assert.equal((await at())[0], 'tasks', 'arrow: the screen before, where it was left');
      // the browser's Back does the same
      await click('leads'); await page.goBack(); await page.waitForFunction(() => SSMPDBackNav._t.current() === 'tasks'); assert.equal(page.url(), url);
      // an open window closes first and the screen stays
      await page.evaluate(() => { const m = document.createElement('div'); m.className = 'modal-backdrop'; m.innerHTML = '<button class="modal-close" style="width:40px;height:40px">×</button>'; m.firstChild.onclick = () => m.remove(); document.body.appendChild(m); });
      await page.goBack(); await page.waitForFunction(() => !document.querySelector('.modal-backdrop')); await page.waitForTimeout(150); assert.equal((await at())[0], 'tasks');
      // every name the windows give their ✕ is known, and a window without a ✕ never lets the screen behind it change
      for (const name of ['قفل', 'اقفل', 'قفل التفاصيل', 'إغلاق التقرير']) { await page.mouse.click(width / 2, 840); await page.evaluate(n => { const m = document.createElement('div'); m.setAttribute('role', 'dialog'); m.id = 'win'; m.style.cssText = 'position:fixed;inset:20px;background:#fff'; m.innerHTML = '<button style="width:40px;height:40px" aria-label="' + n + '">✕</button>'; m.firstChild.onclick = () => m.remove(); document.body.appendChild(m); }, name);
        await page.goBack(); await page.waitForFunction(() => !document.getElementById('win')); await page.waitForTimeout(120); assert.equal((await at())[0], 'tasks', name); }
      await page.evaluate(() => { const m = document.createElement('div'); m.className = 'rx-modal'; m.id = 'win'; m.style.cssText = 'position:fixed;inset:20px;background:#fff'; m.innerHTML = '<p>نافذة</p>'; document.body.appendChild(m); });
      await page.goBack(); await page.waitForTimeout(200); assert.deepEqual([(await at())[0], await page.evaluate(() => !!document.getElementById('win'))], ['tasks', true], 'no ✕: the screen behind stays'); assert((await page.evaluate(() => SSMPDToast.msgs)).some(m => /اقفل النافذة/.test(m))); await page.evaluate(() => document.getElementById('win').remove());
      // a step that a screen added for itself is its own business
      await page.evaluate(() => history.pushState(history.state, '', location.pathname + '#own=1')); await page.goBack(); await page.waitForTimeout(150); assert.equal((await at())[0], 'tasks'); assert.equal(await page.evaluate(() => location.hash), '');
      // a link that sets the address («زيارات المريض» of the nursing day: location.hash = '#patient=…') goes forward: the screen stays, the address stays, and Back leaves it
      await page.evaluate(() => { location.hash = '#patient=1'; }); await page.waitForTimeout(150); assert.equal(await page.evaluate(() => location.hash), '#patient=1', 'the address is not undone'); assert.equal((await at())[0], 'tasks', 'and it is not read as Back');
      await page.goBack(); await page.waitForTimeout(150); assert.equal((await at())[0], 'tasks'); assert.equal(await page.evaluate(() => location.hash), '');
      await page.goBack(); await page.waitForFunction(() => SSMPDBackNav._t.current() === 'home');
      await page.goBack(); await page.waitForTimeout(200); assert.equal(page.url(), url, 'the last screen: one more press to leave'); assert((await page.evaluate(() => SSMPDToast.msgs)).some(m => /رجوع مرة كمان/.test(m)));
      await page.goBack().catch(() => {}); assert.notEqual(page.url(), url, 'and it does leave');
      assert.deepEqual(errors, []); await page.close();
      // the switch off = today: the phone's Back adds no step of its own, and the arrow still closes a window named «قفل»
      const off = await browser.newPage({ viewport: { width, height: 844 } }); await off.goto(url + '?off=1'); await off.evaluate(() => __app.shell()); await off.evaluate(() => __app.go('home')); await off.mouse.click(width / 2, 840); await off.evaluate(() => __app.go('tasks')); await off.mouse.click(width / 2, 840);
      assert.equal(await off.evaluate(() => history.state && history.state.ssmpdNav), null); await off.evaluate(() => { const m = document.createElement('div'); m.setAttribute('role', 'dialog'); m.id = 'win'; m.innerHTML = '<button style="width:40px;height:40px" aria-label="قفل">✕</button>'; m.firstChild.onclick = () => m.remove(); document.body.appendChild(m); SSMPDBackNav.back(); });
      assert.deepEqual(await off.evaluate(() => [!!document.getElementById('win'), SSMPDBackNav._t.current()]), [false, 'tasks']); await off.evaluate(() => SSMPDBackNav.back()); assert.equal(await off.evaluate(() => SSMPDBackNav._t.current()), 'home'); await off.close();
    }
    console.log('PASS Enter signs in; screens open from the top; arrow and browser Back step back inside the dashboard (1280/390)');
  } finally { await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });
