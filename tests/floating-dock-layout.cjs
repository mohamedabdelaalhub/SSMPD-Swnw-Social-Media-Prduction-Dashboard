// Owner 2026-11-30 (dock mockup, help 412): ONE shelf for every floating button, in a real browser at 1280 and 390, with the REAL stylesheets of
// each button and the REAL scripts (scroll-top, quick-actions-fab, administrative-assistant + sia-ui, floating-dock). Checks, for a reception user
// and for the owner (super_admin): no two buttons overlap, same left edge, fixed order bottom→top (↑ · ⚡ · ؟ · سيا · 💬 · shift · approvals · coach),
// «سيا» absent for reception and present for the owner, every button is clicked and opens its own thing, hover = scale + full colour + name,
// the ↑ appearing never moves the others, the last row of the page ends above the shelf, and the shelf hides while a modal is open.
// At 390 (≤768px, owner 2026-12-20) the shelf is folded into ONE «الأدوات» button: closed = only it on screen; open = the same buttons in the
// same order above it with their names; ↑ stays out of the list, right above «الأدوات»; each button is pressed from the open list.
const { chromium } = require('./helpers/page-playwright.cjs'), path = require('path'), assert = require('node:assert/strict'), fs = require('fs');
const css = f => fs.readFileSync('assets/css/' + f, 'utf8'), js = f => path.resolve('assets/js/' + f);
const SAFE = '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>';
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['reception', 'super_admin']) for (const width of [1280, 390]) {
      const tag = role + '@' + width, page = await browser.newPage({ viewport: { width, height: 800 } });
      const rows = Array.from({ length: 40 }, (_, i) => '<div style="height:44px;border:1px solid #ccd;margin:4px 0">صف ' + (i + 1) + '</div>').join('');
      await page.setContent('<!doctype html><html dir="rtl" lang="ar"><head><style>' + ['styles.css', 'staff-assistant.css', 'administrative-assistant.css', 'digital-team-chat.css', 'employee-assistant.css', 'scroll-top.css', 'floating-dock.css'].map(css).join('\n') +
        '</style></head><body style="margin:0;padding:16px"><div id="app-root">' + rows + '<div id="last" style="height:44px;border:1px solid #ccd">آخر صف</div></div>' +
        '<button class="sa-fab" data-sa-fab>✦ اسأل المساعد</button>' +
        (role === 'super_admin' ? '<button class="dc-launcher" data-chat-launcher><span class="dc-launch-icon"><svg viewBox="0 0 24 24"><path d="M21 11.5a8.4 8.4 0 0 1-9 8.4L3 21l1.9-5.7"/></svg></span><span>دردشة الفريق</span></button>' +
          '<button class="ssmpd-ea-launch" aria-label="اسأل مساعد سونو"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/></svg></button>' : '') +
        '<button class="shift-fab is-safe" data-shift-fab>' + SAFE + '</button><button class="dp-badge" data-dp-badge>3 اعتمادات صرف</button></body></html>');
      await page.evaluate(r => {
        window.__clicks = {}; window.SSMPDAuth = { currentAdmin: { id: 'a1', role: r } };
        window.SSMPDReceptionDrawer = { eligible: () => r === 'reception', want: () => { window.__clicks.qa = 1; } };
        document.querySelectorAll('[data-sa-fab],[data-chat-launcher],.ssmpd-ea-launch,[data-shift-fab],[data-dp-badge]').forEach(b => { b.onclick = () => { window.__clicks[b.getAttribute('data-sa-fab') !== null ? 'sa' : b.hasAttribute('data-chat-launcher') ? 'chat' : b.classList.contains('ssmpd-ea-launch') ? 'ea' : b.hasAttribute('data-shift-fab') ? 'shift' : 'dp'] = 1; }; });
      }, role);
      for (const f of ['scroll-top.js', 'quick-actions-fab.js', 'management/administrative-assistant.js', 'sia-ui.js', 'floating-dock.js']) await page.addScriptTag({ path: js(f) });
      await page.waitForTimeout(1900); /* administrative-assistant mounts on its 700ms poll */
      const sia = await page.locator('.ssmpd-aa-launch').count();
      if (role === 'reception') assert.equal(sia, 0, tag + ': «سيا» is not shown to reception'); else assert.equal(sia, 1, tag + ': «سيا» is shown to the owner');
      if (role === 'super_admin') assert.match(await page.locator('.ssmpd-aa-launch').innerHTML(), /M12 3l1\.6 4\.4/, 'sparkles icon, not the robot');
      const fold = width <= 768, openList = async () => { if (fold && (await page.getAttribute('[data-fd-toggle]', 'aria-expanded')) !== 'true') { await page.click('[data-fd-toggle]'); await page.mouse.move(width - 5, 5); await page.waitForTimeout(250); } };
      if (fold) {
        assert.deepEqual(await page.evaluate(() => [...document.querySelectorAll('.fd-item')].filter(e => !e.hidden && e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden').map(e => e.getAttribute('aria-label'))), ['الأدوات'], tag + ': folded — only «الأدوات» on screen');
        await openList();
      }
      const boxes = async () => page.evaluate(() => [...document.querySelectorAll('.fd-item')].filter(e => !e.hidden && e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden').map(e => { const r = e.getBoundingClientRect(); return { n: e.id || e.getAttribute('data-sa-fab') !== null && 'sa' || e.className.split(' ')[0], x: r.x, y: r.y, w: r.width, h: r.height, tip: e.getAttribute('data-fd-tip') }; }));
      const b = (await boxes()).sort((p, q) => q.y - p.y), names = b.map(x => x.n);
      const want = (fold ? ['fd-item'] : []).concat(role === 'reception' ? ['qa-fab', 'sa', 'shift-fab', 'dp-badge'] : ['sa', 'ssmpd-aa-launch', 'dc-launcher', 'shift-fab', 'dp-badge', 'ssmpd-ea-launch']);
      assert.deepEqual(names, want, tag + ': bottom→top order ' + names.join(','));
      for (let i = 0; i < b.length; i++) {
        assert.ok(b[i].x >= 0 && b[i].x + b[i].w <= width && b[i].y >= 0, tag + ': inside the screen ' + b[i].n);
        if (b[i].n !== 'dp-badge') assert.ok(Math.abs(b[i].w - 46) < 1 && Math.abs(b[i].h - 46) < 1, tag + ': 46px circle ' + b[i].n + ' ' + b[i].w + 'x' + b[i].h);
        assert.ok(Math.abs(b[i].x - b[0].x) < 1, tag + ': same left edge ' + b[i].n);
        for (let j = i + 1; j < b.length; j++) assert.ok(b[i].y + b[i].h <= b[j].y + 0.5 || b[j].y + b[j].h <= b[i].y + 0.5, tag + ': no overlap ' + b[i].n + '/' + b[j].n);
      }
      assert.ok(b.every(x => x.tip), tag + ': every button has its name tooltip');
      if (fold) {   /* open list: the names show next to the icons */
        const lab = await page.evaluate(() => [...document.querySelectorAll('.fd-in-list')].filter(e => e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden').map(e => [e.getAttribute('data-fd-tip'), getComputedStyle(e, '::after').content]));
        for (const [t, c] of lab) assert.equal(c, JSON.stringify(t), tag + ': name next to ' + t);
        assert.ok(b[0].y - (b[1].y + b[1].h) >= 46, tag + ': the ↑ slot is kept between «الأدوات» and the list');
        await page.keyboard.press('Escape'); await page.waitForTimeout(250);
      }
      /* ↑ appears only while scrolling down and never moves the others */
      const before = (await boxes()).sort((p, q) => q.y - p.y); await page.mouse.wheel(0, 600);
      /* the wheel lands a few frames later, and later still on a busy runner: wait for the button itself, not for a fixed 150 ms (it must still come within 5 s) */
      await page.waitForFunction(() => { const e = document.getElementById('ssmpd-scroll-top'); return e && !e.hidden; }, null, { timeout: 5000, polling: 'raf' }).catch(() => {});
      const up = await page.evaluate(() => { const e = document.getElementById('ssmpd-scroll-top'); return !e.hidden && e.getBoundingClientRect().toJSON(); });
      assert.ok(up, tag + ': ↑ shows while scrolling down'); const after = await boxes();
      for (const x of before) { const y2 = after.find(a => a.n === x.n); assert.ok(Math.abs(y2.y - x.y) < 1, tag + ': ' + x.n + ' did not jump when ↑ appeared'); }
      if (fold) assert.ok(up.y + up.height <= before[0].y + 3 && before[0].y - (up.y + up.height) <= 14 && Math.abs(up.x + up.width / 2 - before[0].x - before[0].w / 2) < 1, tag + ': ↑ sits right above «الأدوات» ' + JSON.stringify([up, before]));
      else assert.ok(up.y >= before[0].y + before[0].h && up.y + up.height <= 800 && Math.abs(up.x - before[0].x) < 1, tag + ': ↑ sits at the bottom of the same column');
      await page.click('#ssmpd-scroll-top'); await page.waitForTimeout(500);
      /* last row visible above the shelf at the bottom of the page */
      await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight)); await page.waitForTimeout(200);
      const last = await page.locator('#last').boundingBox(), top = Math.min(...(await boxes()).map(x => x.y));
      assert.ok(last.y + last.height <= top, tag + ': last row ends above the shelf (' + (last.y + last.height) + ' ≤ ' + top + ')');
      await page.evaluate(() => window.scrollTo(0, 0)); await page.waitForTimeout(150);
      /* hover: scale + full colour + tooltip */
      const hoverSel = role === 'reception' ? '[data-qa-fab]' : '.ssmpd-aa-launch';
      if (width > 600) {
        await page.hover(hoverSel); await page.waitForTimeout(250);
        const h = await page.evaluate(s => { const e = document.querySelector(s), c = getComputedStyle(e), t = getComputedStyle(e, '::after'); return { bg: c.backgroundColor, tr: c.transform, op: t.opacity, txt: t.content }; }, hoverSel);
        assert.equal(h.bg, role === 'reception' ? 'rgb(241, 90, 34)' : 'rgb(15, 54, 157)', tag + ': hover = full colour');
        assert.notEqual(h.tr, 'none', tag + ': hover scales'); assert.equal(h.op, '1', tag + ': name tooltip visible'); assert.match(h.txt, role === 'reception' ? /إجراءات سريعة/ : /سيا/);
        await page.mouse.move(5, 5);
      }
      /* every button is pressed and opens its own thing */
      for (const [sel, key] of [['[data-qa-fab]', 'qa'], ['[data-sa-fab]', 'sa'], ['[data-chat-launcher]', 'chat'], ['.ssmpd-ea-launch', 'ea'], ['[data-shift-fab]', 'shift'], ['[data-dp-badge]', 'dp']]) {
        if (!(await page.locator(sel).count())) continue;
        await openList(); await page.click(sel); assert.equal(await page.evaluate(k => window.__clicks[k], key), 1, tag + ': ' + sel + ' opens its own');
        if (fold) { await page.waitForTimeout(60); assert.equal(await page.getAttribute('[data-fd-toggle]', 'aria-expanded'), 'false', tag + ': picking ' + sel + ' closes the list'); }
      }
      if (role === 'super_admin') { await openList(); await page.click('.ssmpd-aa-launch'); assert.equal(await page.evaluate(() => !document.querySelector('.ssmpd-aa-panel').hidden), true, tag + ': سيا opens its panel'); await page.evaluate(() => { document.querySelector('.ssmpd-aa-panel').hidden = true; }); }
      /* a modal hides the shelf, closing it brings it back */
      await page.evaluate(() => { const m = document.createElement('div'); m.className = 'rx-modal'; m.style.cssText = 'position:fixed;inset:0;background:#0006;z-index:2000'; m.innerHTML = '<button id="mx">✕</button>'; document.body.appendChild(m); });
      await page.waitForTimeout(900);
      assert.equal(await page.evaluate(() => [...document.querySelectorAll('.fd-item')].every(e => getComputedStyle(e).visibility === 'hidden')), true, tag + ': shelf hidden while a modal is open');
      await page.evaluate(() => document.querySelector('.rx-modal').remove()); await page.waitForTimeout(900);
      assert.equal(await page.evaluate(() => [...document.querySelectorAll('.fd-item')].some(e => getComputedStyle(e).visibility === 'visible')), true, tag + ': shelf back after the modal closes');
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'dock-' + role + '-' + width + '.png') });
      await page.close();
    }
    console.log('PASS floating dock (reception + owner, 1280/390): one shelf (folded into «الأدوات» at 390, names in the open list), fixed order, no overlap, سيا only for the owner, ↑ never shifts the rest, last row visible, hover/tooltip, every button opens its own, hides under a modal.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
