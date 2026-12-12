// ci:fast
// Owner 2026-12-06 «اظبط الشكل ياعم» (phone, 390 px). Real browser, real reception screen (every reception script + stylesheet of
// index.html via tests/helpers/booking-wizard-harness.cjs: assets/js/reception/reception-workspace.js + assets/css/reception-workspace.css),
// real server functions (PGlite), LIVE workspace, RECEPTION member, real data shapes:
//   a booking with a long name «محمد محمد صلاح جاد سعد عبد الرحمن» + «خصم 30٪ · نقابة المهندسين», and a plain one.
// Before: that pill became a ~440 px circle (208 px tall), the name broke one word per line, the page was 386 px wide at 360.
// Now at 360 / 390 / 1280: no horizontal page scroll; the name is ONE line (ellipsis if needed); the discount tag is inside the pill
// (a second line on a phone); the pill is not taller than 2 lines; pressing the pill (reception) opens its card; the header
// (app.js renderShell + every stylesheet) fits: no scroll, 🔍 does not cover «خدمات العيادات الخارجية».
const assert = require('node:assert/strict'), fs = require('fs'), { chromium } = require('./helpers/page-playwright.cjs');
const { openBooking } = require('./helpers/booking-wizard-harness.cjs');
const LONG = 'محمد محمد صلاح جاد سعد عبد الرحمن';
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [360, 390, 1280]) {
      const seed = async ({ cmd, snap, at, db }) => {
        const pr = snap.providers[0].id, sv = snap.services[0].id, p = snap.patients[0].id;
        await db.exec('reset role'); await db.query('update clinic_reception.patients set name=$1 where id=$2', [LONG, p]);
        const a = (await cmd('book', { patient_id: p, provider_id: pr, service_id: sv, starts_at: at('10:00'), source: 'phone' })).id;
        await cmd('book', { patient_id: (snap.patients[1] || snap.patients[0]).id, provider_id: pr, service_id: sv, starts_at: at('10:30'), source: 'phone' });
        await db.exec('reset role');
        await db.query("update clinic_reception.appointments set discount_kind='syndicate',discount_percent=30,discount_org_type='syndicate',discount_org_name='نقابة المهندسين',discount_card_no='12345',discount_card_expiry='2030-01-01',discount_card_path='x/card.jpg' where id=$1", [a]);
      };
      const h = await openBooking(browser, { width, height: 844, seed }); const page = h.page;
      await page.locator('[data-rx-section="appointments"]').click();
      const pill = page.locator('.rx-tl-name', { hasText: 'نقابة المهندسين' }); await pill.waitFor();
      const r = await page.evaluate(() => {
        const b = [...document.querySelectorAll('.rx-tl-name')].find(x => /نقابة المهندسين/.test(x.textContent)), n = b.querySelector('.rx-tl-pn'), t = b.querySelector('.rx-disc-tag');
        const bb = b.getBoundingClientRect(), nb = n.getBoundingClientRect(), tb = t.getBoundingClientRect(), lh = parseFloat(getComputedStyle(n).lineHeight) || 24;
        return { sw: document.documentElement.scrollWidth, iw: innerWidth, h: bb.height, w: bb.width, left: bb.left, right: bb.right, nameH: nb.height, lh,
                 ws: getComputedStyle(n).whiteSpace, tagIn: tb.left >= bb.left - 1 && tb.right <= bb.right + 1 && tb.bottom <= bb.bottom + 1, radius: getComputedStyle(b).borderTopLeftRadius };
      });
      assert.ok(r.sw <= r.iw, width + ': no horizontal page scroll (' + r.sw + ' > ' + r.iw + ')');
      assert.ok(r.left >= 0 && r.right <= r.iw, width + ': the pill is inside the screen');
      assert.equal(r.ws, 'nowrap', 'the name never breaks'); assert.ok(r.nameH <= r.lh * 1.6, width + ': the name is ONE line (' + r.nameH + ')');
      assert.ok(r.tagIn, width + ': the discount tag is inside the pill'); assert.ok(r.h < 100, width + ': not a big circle (' + r.h + ' px tall)');
      assert.ok(r.w > r.h * 2, width + ': a wide pill, not a circle (' + r.w + '×' + r.h + ')'); assert.equal(r.radius, '18px');
      await pill.click(); assert.equal(await pill.getAttribute('aria-expanded'), 'true', 'reception presses the pill → its card opens');
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), width + ': still no scroll with the card open');
      assert.deepEqual(h.errors, []);
      await page.close();
    }
    // the header: app.js renderShell + every stylesheet of index.html, reception section, bell 74
    const css = [...fs.readFileSync('index.html', 'utf8').matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
    for (const width of [360, 390, 1280]) {
      const page = await browser.newPage({ viewport: { width, height: 800 } });
      await page.route('https://header.test/assets/**', r => r.fulfill({ path: new URL(r.request().url()).pathname.slice(1) }));
      await page.route('https://header.test/', r => r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><div id="app-root"></div></body></html>' }));
      await page.goto('https://header.test/'); for (const f of css) await page.addStyleTag({ content: fs.readFileSync(f, 'utf8') });
      await page.addScriptTag({ content: "window.SSMPDAuth={currentAdmin:{id:'me',name:'نهى (استقبال)',role:'reception',active:true}};window.SSMPD_CONFIG={centerName:'سونو'};window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){}};" });
      for (const f of ['roles', 'i18n-dictionary', 'i18n']) await page.addScriptTag({ content: fs.readFileSync('assets/js/' + f + '.js', 'utf8') });
      let app = fs.readFileSync('assets/js/app.js', 'utf8'); app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
      await page.addScriptTag({ content: app });
      await page.evaluate(() => { __header.shell(); document.getElementById('brand-section-name').innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">خدمات العيادات الخارجية</span>';
        const n = document.getElementById('notif-bell-btn'); n.hidden = false; const g = document.getElementById('notif-badge'); g.hidden = false; g.textContent = '74'; });
      await page.addScriptTag({ content: fs.readFileSync('assets/js/back-nav.js', 'utf8') }); await page.waitForTimeout(200);
      const r = await page.evaluate(() => { const t = document.querySelector('.brand-section').getBoundingClientRect(), s = document.getElementById('global-search-toggle').getBoundingClientRect();
        return { sw: document.documentElement.scrollWidth, iw: innerWidth, overlap: !(s.right <= t.left || s.left >= t.right || s.bottom <= t.top || s.top >= t.bottom) /* mobile header B (owner 2026-12-08): the search pill is in row 2 under the title, so only a real 2-D overlap counts */, tl: t.left, tr: t.right }; });
      assert.ok(r.sw <= r.iw, 'header ' + width + ': no horizontal scroll'); assert.equal(r.overlap, false, 'header ' + width + ': 🔍 does not cover the title');
      assert.ok(r.tl >= 0 && r.tr <= r.iw, 'header ' + width + ': the title is inside the screen');
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS reception mobile: long name + «خصم 30٪ · نقابة المهندسين» → one-line name, tag inside, no circle, no page scroll at 360 / 390 / 1280; pill opens its card (reception); header fits, 🔍 off the title.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
