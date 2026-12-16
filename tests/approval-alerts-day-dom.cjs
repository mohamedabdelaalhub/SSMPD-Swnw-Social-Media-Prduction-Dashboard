// ci:fast
// RCM phase 1e — «موافقات التأمين — دفع مؤقت لحد الموافقة» card in «حركات اليوم» (finance-day-rcm.js, layer on SSMPDShiftMovements.mount):
//   - asks clinic_rcm_day_summary with the SAME shift / period the screen asks clinic_finance_shift_movements for, and again on reload
//   - the four items (count + total for money roles; counts only when the server says amounts=false) + 🔔 day 7 / day 12 chips
//   - the existing screen is unchanged: summary tiles + tabs still there, the «كل الحركات» view still mounted
//   - server without the function / error → the card stays hidden (nothing else breaks); read-only: no buttons in the card
//   - Latin digits only. Names and numbers invented.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
(async () => {
  const d = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, doc = w.document, errors = [];
  w.addEventListener('error', e => errors.push(e.message));
  for (const f of ['money-format', 'swnw-print', 'finance/finance-shift-movements', 'finance/finance-day-movements', 'finance/finance-day-rcm'])
    if (fs.existsSync('assets/js/' + f + '.js')) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const tick = () => new Promise(r => setTimeout(r, 20)), sq = t => t.replace(/\s+/g, ' ').trim();
  const day = { manager: false, blind_count: false, can_set_blind: false, shifts: [{ id: 's1', register_name: 'خزينة الاستقبال 1', cashier_name: 'سارة يوسف', status: 'open', opening_book: 0 }], channels: {}, payouts: [], visits: [] };
  const money = { from: '2026-12-13', to: '2026-12-13', amounts: true, whole: false,
    pending: { count: 2, total: 3000 }, started: { count: 3 }, converted: { count: 1, total: 1000 }, refunds: { count: 1, total: 300 },
    late: { count: 0, open_total: 1 }, age: { d7: 1, d12: 0 } };
  const calls = [];
  function make(answer) {
    return (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
      if (n === 'clinic_rcm_day_summary') return typeof answer === 'function' ? answer(a) : Promise.resolve(answer);
      return Promise.resolve(n === 'clinic_finance_day_movements' ? day : { shifts: day.shifts, movements: [], manager: false }); };
  }
  // 1) cashier, money role
  let host = doc.createElement('div'); doc.body.append(host);
  let h = w.SSMPDShiftMovements.mount(host, { rpc: make(money) }); await tick();
  const card = host.querySelector('[data-rcmd]');
  assert.ok(card && !card.hidden, 'card shown');
  assert.equal(card.parentNode, host.querySelector('.dm-wrap'), 'inside the day-movements wrapper, above it');
  const t = sq(card.textContent);
  assert.match(t, /موافقات التأمين — دفع مؤقت لحد الموافقة/); assert.match(t, /يوم 13\/12 · ورديتك/);
  for (const lab of ['مدفوعات مؤقتة لحد الموافقة (مستنية)', 'أرصدة اتحوّلت لتأمين', 'ردود فرق موافقة (تحويل بنكي)', 'موافقات متأخرة — مرفوضة']) assert.ok(t.includes(lab), lab);
  assert.match(t, /3,000/); assert.match(t, /1,000/); assert.match(t, /300/); assert.match(t, /من البنك مش الدرج/); assert.match(t, /الإجمالي المفتوح 1/);
  assert.match(sq(card.querySelector('[data-rcmd-d7]').textContent), /عدّت 7 أيام من تنفيذ الخدمة: 1/);
  assert.ok(card.querySelector('[data-rcmd-d7]').classList.contains('o')); assert.ok(!card.querySelector('[data-rcmd-d12]').classList.contains('r'));
  assert.equal(card.querySelectorAll('button,a,input,select').length, 0, 'read-only card');
  assert.ok(!/[٠-٩]/.test(card.textContent), 'Latin digits only');
  // same arguments as the movements call
  const mvCall = calls.find(c => c[0] === 'clinic_finance_shift_movements'), smCall = calls.find(c => c[0] === 'clinic_rcm_day_summary');
  assert.deepEqual(smCall[1], { p_shift: mvCall[1].p_shift || null, p_from: mvCall[1].p_from || null, p_to: mvCall[1].p_to || null, p_cashier: mvCall[1].p_cashier || null });
  // the existing screen is still there
  assert.ok(host.querySelector('[data-dm-top]') && host.querySelector('[data-dm-orig]'), 'day movements unchanged');
  assert.ok(host.querySelector('[data-dm-tab=patients]'), 'tabs still there');
  // reload asks again
  const before = calls.filter(c => c[0] === 'clinic_rcm_day_summary').length;
  if (h && h.reload) { h.reload(); await tick(); assert.ok(calls.filter(c => c[0] === 'clinic_rcm_day_summary').length > before, 'reload refreshes the card'); }

  // 2) counts only (money_scope none) + manager whole branch over a period
  host = doc.createElement('div'); doc.body.append(host);
  w.SSMPDShiftMovements.mount(host, { rpc: make(Object.assign({}, money, { amounts: false, whole: true, from: '2026-12-07', to: '2026-12-13',
    pending: { count: 2, total: null }, converted: { count: 1, total: null }, refunds: { count: 1, total: null }, age: { d7: 2, d12: 1 } })) }); await tick();
  const c2 = host.querySelector('[data-rcmd]'), t2 = sq(c2.textContent);
  assert.ok(!c2.hidden); assert.match(t2, /من 7\/12 لـ 13\/12 · كل الفرع/);
  assert.ok(!/ج\.م/.test(t2), 'no amounts'); assert.match(t2, /2 حالة/);
  assert.ok(c2.querySelector('[data-rcmd-d12]').classList.contains('r'));

  // 3) server without the function → hidden, the screen still works
  host = doc.createElement('div'); doc.body.append(host);
  w.SSMPDShiftMovements.mount(host, { rpc: make(() => Promise.reject(new Error('function public.clinic_rcm_day_summary does not exist'))) }); await tick();
  assert.ok(host.querySelector('[data-rcmd]').hidden, 'hidden on error');
  assert.ok(host.querySelector('[data-dm-top]'), 'screen still mounted');
  assert.deepEqual(errors, []);
  console.log('PASS finance-day-rcm: card in «حركات اليوم» with the four items + day 7 / day 12 chips, same shift / period args, counts-only, hidden on error, read-only, screen unchanged');
})().catch(e => { console.error(e); process.exit(1); });
