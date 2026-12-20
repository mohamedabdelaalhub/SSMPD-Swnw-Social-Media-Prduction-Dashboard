// Owner 2026-11-30 (two reports, personal home on a phone): (1) WORK-status colours use the approved palette — on time/done = #00B0BD (--c-positive, «وحد الدرجة دي»), late/waiting = #F15A22,
// stopped/overdue = #D0402A — instead of the attendance palette (#00B0BD / #FF8800 / #FF0000, which stays for attendance only); (2) the «وصلت تحديثات …» notice
// (both versions) sits above the floating shelf: the shelf hides while it shows and the notice buttons are really clickable (not covered by the round buttons).
const { chromium } = require('./helpers/page-playwright.cjs'), path = require('path'), assert = require('node:assert/strict'), fs = require('fs');
const css = f => fs.readFileSync('assets/css/' + f, 'utf8'), js = f => path.resolve('assets/js/' + f);
const rgb = h => { const n = parseInt(h.slice(1), 16); return 'rgb(' + (n >> 16) + ', ' + ((n >> 8) & 255) + ', ' + (n & 255) + ')'; };
(async () => {
  /* static: the work-status rules no longer carry the attendance palette */
  const tv = css('tasks-v2.css'), sv = css('summary-v2.css'), ph = css('personal-home.css'), hc = fs.readFileSync('assets/js/home-charts.js', 'utf8');
  assert.match(tv, /--tv2-teal:var\(--c-positive\);--tv2-or:#F15A22;--tv2-red:#D0402A/); assert.match(sv, /--sv-pos:var\(--c-positive\);--sv-neg:#D0402A;--sv-warn:#F15A22/);
  assert.ok(!/\.ph2-seg\.ph2-(ok|late|stop)\{background:#(00B0BD|FF8800|FF0000)/i.test(ph), 'home task bars no longer use the attendance palette');
  assert.match(css('styles.css'), /--c-positive:#00B0BD;/); assert.ok(!/3E8F68/i.test(sv + hc + css('staff-kpi.css') + fs.readFileSync('assets/js/summary-v2.js', 'utf8')), 'the off-palette green is gone');
  assert.match(hc, /var TS = \{ ok: 'var\(--c-positive\)', late: '#F15A22', stop: '#D0402A', none: '#98A2B3' \}/); assert.match(hc, /var ST = \{ ok: '#00B0BD', late: '#FF8800', stop: '#FF0000' \}/, 'attendance palette stays for the attendance meter');
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const page = await browser.newPage({ viewport: { width, height: 800 } });
      await page.setContent('<!doctype html><html dir="rtl" lang="ar"><head><style>' + ['styles.css', 'personal-home.css', 'floating-dock.css', 'update-notice.css'].map(css).join('\n') + '</style></head><body><div id="r"></div>' +
        '<button class="sa-fab" data-sa-fab>✦ اسأل المساعد</button><button class="shift-fab" data-shift-fab><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/></svg></button><button class="ssmpd-ea-launch"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/></svg></button></body></html>');
      await page.addScriptTag({ path: js('home-charts.js') }); await page.addScriptTag({ path: js('floating-dock.js') });
      /* (1) the real tasks-per-employee card */
      await page.evaluate(() => { const card = SSMPDHomeCharts.loadCard([{ assignee_name: 'محمد عبدالعال', open: 7, late: 2, blocked: 1, department: 'الإدارة' }, { assignee_name: 'Claude Creative', open: 5, late: 0, blocked: 0, department: '' }]); document.getElementById('r').appendChild(card); document.querySelectorAll('.ph2-seg').forEach(s => { s.style.transform = 'none'; s.style.transition = 'none'; }); });
      const cols = await page.evaluate(() => ({ ok: getComputedStyle(document.querySelector('.ph2-seg.ph2-ok')).backgroundColor, late: getComputedStyle(document.querySelector('.ph2-seg.ph2-late')).backgroundColor, stop: getComputedStyle(document.querySelector('.ph2-seg.ph2-stop')).backgroundColor,
        leg: [...document.querySelectorAll('.ph2-legend i')].map(i => getComputedStyle(i).backgroundColor) }));
      assert.deepEqual([cols.ok, cols.late, cols.stop], [rgb('#00B0BD'), rgb('#F15A22'), rgb('#D0402A')], width + ': bars use the approved palette'); assert.deepEqual(cols.leg, [rgb('#00B0BD'), rgb('#F15A22'), rgb('#D0402A')], width + ': legend matches the bars');
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'colors-after-' + width + '.png') });
      /* (2) both versions of the notice */
      await page.waitForTimeout(300); const before = await page.evaluate(() => [...document.querySelectorAll('.fd-item')].filter(e => getComputedStyle(e).visibility !== 'hidden').length); assert.ok(before >= (width <= 768 ? 1 : 2), width + ': shelf visible before the notice (folded into «الأدوات» on phones, owner 2026-12-20)');
      for (const kind of ['trial', 'legacy']) {
        await page.evaluate(k => { const n = document.createElement(k === 'trial' ? 'section' : 'div'); n.id = 'ssmpd-refresh-notice';
          if (k === 'trial') { n.className = 'update-notice'; n.innerHTML = '<b>وصلت تحديثات تخص القسم المفتوح</b><p>اختر تحديث القسم الآن.</p><div class="update-notice-actions"><button type="button" id="nu-now">تحديث القسم</button><button type="button" id="nu-later">لاحقاً</button></div>'; }
          else { n.style.cssText = 'position:fixed;bottom:18px;left:18px;z-index:90;display:flex;gap:10px;align-items:center;padding:10px 12px;background:#fff;border:1px solid #cdd6e3'; n.innerHTML = '<span>وصلت تحديثات للبيانات</span><button type="button" id="nu-now">تحديث</button>'; }
          document.body.appendChild(n); }, kind);
        await page.waitForTimeout(900);
        const st = await page.evaluate(() => ({ hidden: [...document.querySelectorAll('.fd-item')].every(e => getComputedStyle(e).visibility === 'hidden'), z: getComputedStyle(document.getElementById('ssmpd-refresh-notice')).zIndex,
          hit: (() => { const b = document.getElementById('nu-now').getBoundingClientRect(); const e = document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2); return e && (e.id === 'nu-now'); })() }));
        assert.equal(st.hidden, true, width + ' ' + kind + ': the shelf hides while the notice shows'); assert.equal(st.hit, true, width + ' ' + kind + ': the notice button is on top (clickable)'); assert.equal(st.z, '1250', width + ' ' + kind + ': notice above the shelf');
        if (process.env.SHOTS && kind === 'trial') await page.screenshot({ path: path.join(process.env.SHOTS, 'notice-after-' + width + '.png') });
        await page.evaluate(() => document.getElementById('ssmpd-refresh-notice').remove()); await page.waitForTimeout(900);
        assert.equal(await page.evaluate(() => [...document.querySelectorAll('.fd-item')].some(e => getComputedStyle(e).visibility === 'visible')), true, width + ' ' + kind + ': shelf back after the notice goes');
      }
      await page.close();
    }
    console.log('PASS status colours + update notice (390/1280): task bars/legend, tasks & summary palettes on the approved colours, attendance palette untouched; notice (trial + legacy) above the shelf, shelf hides, button clickable, shelf returns.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
