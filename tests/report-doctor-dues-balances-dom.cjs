// ci:fast
// «مستحقات الدكاترة» screen: opening / closing / today's balance columns, totals, hero tile, drill-down and back (reports audit fix 3).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
(async () => {
  const calls = [];
  const dom = new JSDOM('<body><div id="v"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window;
  const catalog = { reports: [{ code: 'doctor_dues', title: 'مستحقات الدكاترة', area: 'doctors', sensitive: true, allowed: true }], branches: [{ id: 'b1', name: 'حدائق الأهرام' }], is_owner: false };
  const dues = { rows: [
      { provider_id: 'p1', doctor: 'د.سما', doctor_key: 'SAMA', opening_balance: 0, accrued: 1280, adjustments: 0, paid: 800, closing_balance: 480, balance: 484 },
      { provider_id: 'p2', doctor: 'د.دينا', doctor_key: 'DINA', opening_balance: 0, accrued: 10775, adjustments: 3800, paid: 6975, closing_balance: 0, balance: 40 }],
    lines: [], totals: { accrued: 12055, adjustments: 3800, paid: 7775, balance: 524, opening_balance: 0, closing_balance: 480 },
    options: { doctors: [{ id: 'p1', name: 'د.سما' }, { id: 'p2', name: 'د.دينا' }] } };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); return Promise.resolve(n === 'report_catalog' ? { data: catalog } : n === 'report_doctor_dues' ? { data: dues } : { data: {} }); } } };
  w.SSMPDRoles = { label: r => r };
  w.eval(fs.readFileSync('assets/js/management/render-reports.js', 'utf8'));
  const v = w.document.getElementById('v'); w.SSMPDRenderReports.render(v); await tick();
  v.querySelector('[data-code="doctor_dues"]').click(); await tick();
  const call = calls.filter(c => c[0] === 'report_doctor_dues').pop();
  assert.equal(call[1].p_from.slice(0, 8), call[1].p_to.slice(0, 8), 'month to date'); assert.equal(call[1].p_provider, null);
  const heads = [...v.querySelectorAll('thead th')].map(t => t.textContent.trim());
  assert.deepEqual(heads, ['الدكتور', 'رصيد أول الفترة', 'المستحق', 'التسويات', 'المصروف', 'رصيد آخر الفترة', 'الرصيد النهارده']);
  const first = [...v.querySelectorAll('tbody tr')[0].querySelectorAll('td')].map(t => t.textContent.trim());
  assert.deepEqual(first, ['د.سما', '0', '1,280', '0', '800', '480', '484'], 'row adds up: 0 + 1,280 − 0 − 800 = 480');
  assert.match(v.querySelector('tfoot').textContent, /480[\s\S]*524/, 'totals: closing 480, today 524');
  const hero = v.querySelector('.rc-hero'); assert.match(hero.textContent, /رصيد آخر الفترة/); assert.match(hero.textContent, /480/); assert.match(hero.textContent, /الرصيد النهارده 524/);
  assert.match(v.textContent, /رصيد أول الفترة \+ المستحق − التسويات − المصروف = رصيد آخر الفترة/, 'the screen explains the sum');
  // drill-down still works and the back button returns to the list
  v.querySelector('[data-prov="p1"]').click(); await tick();
  assert.equal(calls.filter(c => c[0] === 'report_doctor_dues').pop()[1].p_provider, 'p1', 'doctor statement');
  const back = [...v.querySelectorAll('button')].find(b => /كل التقارير/.test(b.textContent)); assert.ok(back, 'back button «كل التقارير» shown (rule 10)');
  back.click(); await tick(); assert.ok(v.querySelector('[data-code="doctor_dues"]'), 'back to the list');
  console.log('PASS report doctor dues balances DOM: columns, row sum, totals, hero, drill-down, back.');
  w.close();
})().catch(e => { console.error(e); process.exit(1); });
