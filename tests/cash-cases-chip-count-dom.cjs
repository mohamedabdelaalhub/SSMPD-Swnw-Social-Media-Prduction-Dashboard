// ci:fast
// Owner 2026-12-17 «شوف العبث، بيقولي ١٦ وهو مفيش» — «الحسابات ← المراجعة والتسويات ← فروق الخزينة»: the pills said «اتقرر 16» but the list
// was empty. The pills were counted when the panel was drawn; SSMPDCaseSettleFill then moved decided cases whose balance is already settled
// (settle_amount ≤ 0) to «اتقفل» without recounting. The owner's numbers: 33 files = 16 decided-but-settled + 16 closed + 1 waiting approval.
// Checks, before and after the settle list arrives, for EVERY pill: its number == the rows it shows when pressed (and «الكل» == all rows);
// the search box still narrows inside a pill; the «مفيش ملفات» line only shows when a pill/search really has nothing.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
(async () => {
  const w = new JSDOM('<div id="b"></div>', { runScripts: 'outside-only', url: 'https://x.test/' }).window, doc = w.document;
  w.eval(fs.readFileSync('assets/js/finance/finance-controls.js', 'utf8'));
  const C = w.SSMPDFinanceControls;
  const esc = v => String(v == null ? '' : v).replace(/</g, '&lt;'), money = v => Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const btn = (a, id, t) => '<button type="button" class="btn ghost sm" data-fin-action="' + a + '" data-id="' + id + '">' + t + '</button>';
  const table = (head, rows) => '<table><thead><tr>' + head.map(x => '<th>' + x + '</th>').join('') + '</tr></thead><tbody>' + rows.map(r => '<tr>' + r.map(c => '<td>' + c + '</td>').join('') + '</tr>').join('') + '</tbody></table>';
  const h = { esc, money, btn, table, stamp: x => x, field: () => '', select: () => '', modal: () => {} };
  const cases = [];
  for (let i = 0; i < 16; i++) cases.push({ id: 'D' + i, register_name: 'خزنة ' + (i % 2 ? 'مريم' : 'الاستقبال'), cashier_name: 'مريم', cashier_id: 'C' + i, difference: i % 2 ? 50 : -50, status: 'decided', decision: 'no_employee_charge' });
  for (let i = 0; i < 16; i++) cases.push({ id: 'S' + i, register_name: 'خزنة مازن', cashier_name: 'مازن', cashier_id: 'M' + i, difference: 120, status: 'decided', settle_status: 'approved' });
  cases.push({ id: 'P', register_name: 'خزنة منار', cashier_name: 'منار', cashier_id: 'N', difference: -300, status: 'decided', settle_status: 'pending', settle_by: 'ACC' });
  const B = doc.getElementById('b');
  B.innerHTML = C.panel('cases', { cash_cases: cases, can_review: true, can_create: true, me: 'FM' }, h);
  // the server's settle list: every decided case's balance is already settled (0) — they become «اتقفل»
  w.SSMPDDb = { client: { rpc: (n, a) => Promise.resolve({ data: n === 'clinic_finance_case_settle' && a.p_action === 'list' ? cases.filter(c => c.id[0] === 'D').map(c => ({ id: c.id, settle_amount: 0, register_balance: 0 })) : [] }) } };
  const pills = () => [...B.querySelectorAll('[data-cs-filter]')].map(p => [p.getAttribute('data-cs-filter'), Number(p.querySelector('bdi').textContent)]);
  const visible = () => [...B.querySelectorAll('[data-cs-case]')].filter(a => !a.hidden).length;
  const press = k => { B.querySelector('[data-cs-filter="' + k + '"]').click(); };
  const checkAll = (tag) => {
    for (const [k, n] of pills()) {
      press(k);
      assert.equal(visible(), n, tag + ': pill «' + k + '» says ' + n + ' but shows ' + visible());
      assert.equal(B.querySelector('[data-cs-none]').hidden, n > 0, tag + ': «مفيش ملفات» only when the pill is empty (' + k + ')');
    }
    press('all');
  };
  const done = w.SSMPDCaseSettleFill(B, 'cases');   // wires the pills (as finance-cash.js does) and loads the settle list
  checkAll('before the settle list');
  assert.deepEqual(pills(), [['all', 33], ['waiting', 0], ['decided', 16], ['approval', 1], ['closed', 16]], 'as drawn');
  await done;
  checkAll('after the settle list');
  assert.deepEqual(pills(), [['all', 33], ['waiting', 0], ['decided', 0], ['approval', 1], ['closed', 32]], 'the 16 settled decided files counted as closed');
  // search inside a pill
  press('closed');
  const q = B.querySelector('[data-cs-q]'); q.value = 'مازن'; q.dispatchEvent(new w.Event('input', { bubbles: true }));
  assert.equal(visible(), 16, 'search narrows inside «اتقفل»');
  q.value = 'لا يوجد'; q.dispatchEvent(new w.Event('input', { bubbles: true }));
  assert.equal(visible(), 0); assert.equal(B.querySelector('[data-cs-none]').hidden, false, 'empty search → the «مفيش ملفات» line');
  console.log('PASS cash cases pills: every pill\'s number equals the rows it shows, before and after the settle list moves settled decided files to «اتقفل» (owner\'s 33 / 16 / 1 / 16 case), search inside a pill, empty line only when empty.');
})().catch(e => { console.error(e); process.exit(1); });
