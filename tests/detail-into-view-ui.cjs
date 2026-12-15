// ci:fast
// Owner 2026-12-15: «أي اسم أدوس عليه وليه تفاصيل ما يظهرش في آخر الصفحة، يظهر من فوق».
// Real browser (Playwright, real CSS): on a 390px phone, tapping an item in a list-with-details screen brings the details to the
// top of the screen with «→ رجوع للقايمة» above them; the back button returns to the tapped item; on a 1280px computer nothing changes.
// Covers assets/js/detail-into-view.js, assets/js/management/indicator-reports.js, assets/js/patients/patient360.js
// (hr-offboarding.js and service-mapping-review.js: tests/hr-offboarding-dom.cjs and tests/service-mapping-review-dom.cjs).
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.join(__dirname, '..'), read = f => fs.readFileSync(path.join(root, f), 'utf8');
const css = ['assets/css/styles.css', 'assets/css/indicator-reports.css', 'assets/css/patient360.css'].map(read).join('\n').replace(/url\([^)]*\)/g, 'none');

const indicatorMocks = `
const reports=[];for(let i=1;i<=14;i++)reports.push({id:'r'+i,title:'تقرير رقم '+i,branch:'أ',scope:'حجوزات',period_from:'2026-09-01',period_to:'2026-09-30',source_approved_at:'2026-10-01',snapshot:{kpis:{revenue:100*i},risks:[{title:'خطر '+i,finding:'25%'}],recommendations:[],plan:[]}});
const issues=[];for(let i=1;i<=10;i++)issues.push({id:'i'+i,title:'مشكلة '+i,status:'persistent',appearance_count:2,first_period:'2026-08-01',last_period:'2026-09-01',risk_key:'loss'});
window.SSMPDDb={operationsAIEnabled:async()=>true,operationsReports:async()=>reports,operationsReport:async id=>reports.find(r=>r.id===id),operationsIssues:async()=>issues,taskListProjects:async()=>[],taskPeople:async()=>[],
 operationsIssueDetail:async id=>({issue:issues.find(x=>x.id===id),report:reports[0],observations:[],actions:[],outcomes:[]})};`;
const p360Mocks = `
const contacts=[];for(let i=1;i<=16;i++)contacts.push({id:'c'+i,display_name:'عميل رقم '+i,channel:'whatsapp',external_key:'2012345678'+String(i).padStart(2,'0'),contact_consent:'unknown',do_not_contact:false,last_message_at:'2026-11-03T12:00:00Z'});
const fake={patient360_contacts:contacts,patient360_messages:[{id:'m1',contact_id:'c12',direction:'inbound',body:'ممكن أعرف مواعيد الخدمة؟',sent_at:'2026-11-03T12:00:00Z'}],patient360_insights:[],patient360_cases:[],patient360_followups:[]};
const query=t=>({select(){return this},eq(){return this},order(){return this},limit(){return Promise.resolve({data:fake[t]||[],error:null})},insert(){window.__writes=(window.__writes||0)+1;return Promise.resolve({data:null,error:null})}});
window.SSMPDAuth={currentAdmin:{id:'admin1',role:'super_admin'}};window.SSMPD_CONFIG={supabase:{url:'https://fixture.invalid',anonKey:'test'}};window.supabase={createClient:()=>({from:query})};`;

async function page(browser, width, mocks, scripts, body) {
  const p = await browser.newPage({ viewport: { width, height: 760 } });
  const errors = []; p.on('pageerror', e => errors.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>' + css + '</style></head><body>' + body + '</body></html>');
  await p.addScriptTag({ content: mocks });
  for (const f of scripts) await p.addScriptTag({ content: read(f) });
  p.errors = errors; return p;
}
const top = (p, sel) => p.evaluate(s => { const e = document.querySelector(s); return e ? Math.round(e.getBoundingClientRect().top) : null; }, sel);
const shots = process.env.DV_SHOTS;

(async () => {
  const browser = await chromium.launch();
  try {
    // ── indicator reports (management role) ──
    for (const width of [390, 1280]) {
      const p = await page(browser, width, indicatorMocks, ['assets/js/latin-digits.js', 'assets/js/detail-into-view.js', 'assets/js/management/indicator-reports.js'], '<main id="host"></main>');
      await p.evaluate(() => window.SSMPDIndicatorReports.render(document.getElementById('host')));
      await p.waitForSelector('[data-report="r12"]');
      await p.click('[data-report="r12"]');
      await p.waitForFunction(() => document.querySelector('[data-detail]') && document.querySelector('[data-detail]').textContent.includes('تقرير رقم 12'));
      await p.waitForTimeout(120);
      if (width === 390) {
        const barTop = await top(p, '[data-dv-back]'), detTop = await top(p, '[data-detail]');
        assert(barTop !== null, 'phone: «رجوع للقايمة» is above the details');
        assert(barTop >= -2 && barTop < 200, 'phone: the details come to the top of the screen, not under the list (bar top ' + barTop + ')');
        assert(detTop < 760, 'phone: the report is on screen (top ' + detTop + ')');
        assert.equal(await p.evaluate(() => document.activeElement && document.activeElement.hasAttribute('data-dv-panel')), true, 'focus moved to the details');
        assert.equal(await p.textContent('[data-dv-back-btn]'), '→ رجوع للقايمة');
        if (shots) await p.screenshot({ path: shots + '/indicator-after-390.png' });
        await p.click('[data-dv-back-btn]');
        await p.waitForTimeout(80);
        assert.equal(await p.$('[data-dv-back]'), null, 'back removes the bar');
        assert.equal(await p.evaluate(() => document.activeElement && document.activeElement.getAttribute('data-report')), 'r12', 'back returns to the tapped report');
        const t = await top(p, '[data-report="r12"]'); assert(t >= 0 && t < 760, 'tapped report is on screen after back (' + t + ')');
        // the issue list does the same
        await p.click('[data-issue="i9"]');
        await p.waitForFunction(() => document.querySelector('[data-detail]').textContent.includes('مشكلة 9'));
        await p.waitForTimeout(120);
        const b2 = await top(p, '[data-dv-back]'); assert(b2 >= -2 && b2 < 200, 'issue details come to the top (' + b2 + ')');
        await p.click('[data-dv-back-btn]'); await p.waitForTimeout(80);
        assert.equal(await p.evaluate(() => document.activeElement && document.activeElement.getAttribute('data-issue')), 'i9');
      } else {
        assert.equal(await p.$('[data-dv-back]'), null, 'computer: nothing added, details already beside the list');
        assert.equal(await p.evaluate(() => window.SSMPDDetailView.small()), false, 'computer: the helper stays off');
        assert.equal(await p.$('[data-dv-panel]'), null, 'computer: the details panel is untouched');
      }
      assert.deepEqual(p.errors, []);
      await p.close();
    }
    // ── patient 360 (super_admin) ──
    for (const width of [390, 1280]) {
      const body = '<div id="app-root"><div id="tabs-bar" style="display:none"></div><div id="mobile-menu"><div class="mm-tabs"></div></div><div id="user-dropdown"><div class="ud-items"></div></div><div id="brand-section-name"></div><main id="view-container"></main></div>';
      const p = await page(browser, width, p360Mocks, ['assets/js/latin-digits.js', 'assets/js/detail-into-view.js', 'assets/js/patients/patient360.js'], body);
      await p.evaluate(() => window.SSMPDPatient360.open());
      await p.waitForSelector('[data-p360-contact="c12"]');
      await p.click('[data-p360-contact="c12"]');
      await p.waitForFunction(() => (document.querySelector('[data-p360-details]') || {}).textContent && document.querySelector('[data-p360-details]').textContent.includes('مواعيد الخدمة'));
      await p.waitForTimeout(150);
      if (width === 390) {
        const barTop = await top(p, '[data-dv-back]');
        assert(barTop !== null && barTop >= -2 && barTop < 200, 'phone: the conversation comes to the top (bar top ' + barTop + ')');
        assert(await top(p, '[data-p360-details]') < 760);
        if (shots) await p.screenshot({ path: shots + '/p360-after-390.png' });
        await p.click('[data-dv-back-btn]'); await p.waitForTimeout(80);
        assert.equal(await p.$('[data-dv-back]'), null);
        assert.equal(await p.evaluate(() => document.activeElement && document.activeElement.getAttribute('data-p360-contact')), 'c12', 'back returns to the tapped contact');
      } else assert.equal(await p.$('[data-dv-back]'), null);
      assert.equal(await p.evaluate(() => window.__writes || 0), 0, 'viewing never writes');
      assert.deepEqual(p.errors, []);
      await p.close();
    }
  } finally { await browser.close(); }
  console.log('PASS details into view: on a 390px phone tapping a report/issue/contact brings its details to the top with «→ رجوع للقايمة» (back returns to the tapped item); on 1280px nothing changes.');
})().catch(e => { console.error(e); process.exit(1); });
