// ci:fast
// The screens of 20261227130000 (a settlement the owner refused is approved by him only), live mode, sample data: «للمراجعة اليوم» as a financial
// manager (reason instead of «موافق», «رفض» still works) and as the owner («موافق» works; he is not offered to ask for it himself), and «فروق الخزينة».
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const R = f => fs.readFileSync(f, 'utf8'), tick = ms => new Promise(r => setTimeout(r, ms || 40)), now = new Date().toISOString(), BLOCK = 'المالك رفضها قبل كده — الموافقة ليه هو بس';
async function inbox(role, own) {
  const dom = new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">x</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, calls = [], ref = { at: now, note: 'مش مقتنع', me: own };
  const data = { visible: true, can_review: true, treasury: { configured: false }, shifts: [], open_shifts: [], handovers: [], counts: { requests: 3, total: 3 }, requests: [
    { source: 'cash_case_settle', kind: 'surplus_income', id: 's1', amount: 20, difference: 20, register: 'خزنة تجربة', by: 'محاسب', reason: 'سبب', at: now, mine: false, approve_blocked: own ? null : BLOCK, owner_refused: ref, note_required: true },
    { source: 'cash_case', id: 'k1', todo: 'settle', amount: 30, difference: 30, register: 'خزنة تجربة', by: 'كاشير', at: now, mine: false, kinds: ['surplus_income'], decision: 'no_employee_charge', owner_refused: ref },
    { source: 'cash_case', id: 'k2', amount: 40, difference: -40, register: 'خزنة تجربة', by: 'كاشير', at: now, mine: false, kinds: ['shortage_expense'], owner_refused: ref }] };
  if (!w.SSMPDMoney) w.eval(R('assets/js/money-format.js'));
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.SSMPDToast = { show() {}, error() {} };
  w.SSMPDLazy = { css: () => Promise.resolve(), script(l) { l.forEach(u => w.eval(R(u.split('?')[0]))); return Promise.resolve(); } };
  w.SSMPDDb = { client: { rpc: async (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); return { data: n === 'clinic_review_inbox' ? data : { ok: true }, error: null }; } } };
  w.eval(R('assets/js/today/today-review-inbox.js')); await tick();
  const f = w.document.querySelector('[data-tri-fold-toggle]'); if (f && f.getAttribute('aria-expanded') === 'false') f.click();
  const g = w.document.querySelector('[data-tri-grp="requests"]'); if (g && g.getAttribute('aria-expanded') === 'false') g.click();
  const item = k => w.document.querySelector('[data-tri-item="' + k + '"]');
  const go = async (k, act) => { item(k).querySelector('[data-tri-do="' + act + '"]').click(); await tick(); const form = [...w.document.querySelectorAll('.tri-modal form, form')].pop(); form.querySelector('textarea, input[name="note"]').value = 'سبب واضح'; form.dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await tick(); return calls.filter(c => c[0] === 'clinic_finance_case_settle').pop()[1]; };
  const picks = async k => { item(k).querySelector('[data-tri-case]').click(); await tick(); const s = w.document.querySelector('[data-tcc]'), p = [...s.querySelectorAll('[data-tcc-kind]')].map(b => b.getAttribute('data-tcc-kind')); s.querySelector('[data-tcc-x]').click(); assert.ok(!w.document.querySelector('[data-tcc]'), '✕ closes'); return p.join(); };
  return { item, go, picks };
}
async function cases(own) {
  const dom = new JSDOM('<!doctype html><body><main id="root"></main></body>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://x.test/' }), w = dom.window;
  const c = (id, o) => Object.assign({ id, shift_id: id, register_name: 'خزنة تجربة', cashier_name: 'كاشير', cashier_id: 'CSH', difference: 20, status: 'decided', decision: 'no_employee_charge', updated_at: now }, o);
  const list = [c('P1', { settle_status: 'pending', settle_kind: 'surplus_income', settle_by: 'ACC' }), c('P2', { settle_status: 'pending', settle_kind: 'surplus_income', settle_by: 'ACC' }), c('R1', { settle_status: 'rejected' }), c('R2', {})], ref = { at: now, note: 'x', me: own };
  w.SSMPDDb = { financeSnapshot: async () => ({ can_create: true, can_review: true, me: 'ME', shifts: [], cash_cases: list, people: [], invoices: [], payments: [], requests: [], trial: [], entries: [], audit: [], registers: [] }),
    client: { rpc: async (n, a) => ({ data: n === 'clinic_finance_case_settle' && a.p_action === 'list' ? list.map(x => ({ id: x.id, register_balance: -20, settle_amount: 20, owner_refused: /1$/.test(x.id) ? ref : null })) : [] }) } };
  w.SSMPDToast = { show() {} }; w.eval(R('assets/js/finance/finance-controls.js')); w.eval(R('assets/js/finance/finance-cash.js'));
  w.SSMPDFinanceCash.render(w.document.getElementById('root')); await tick(); w.SSMPDFinanceCash.navigate('cases'); await tick(120);
  return id => { const a = w.document.querySelector('[data-cs-case="' + id + '"] .cs-act'); return [a.querySelector('button') ? a.querySelector('button').textContent : null, !!a.querySelector('[data-cs-owner]')]; };
}
(async () => {
  let t = await inbox('financial_manager', false);
  assert.ok(!t.item('cash_case_settle:s1').querySelector('[data-tri-do="approve"]'), 'no button the server refuses'); assert.match(t.item('cash_case_settle:s1').textContent, /الموافقة ليه هو بس/);
  assert.equal((await t.go('cash_case_settle:s1', 'reject')).p_payload.approve, false); assert.equal(await t.picks('cash_case:k1'), 'center_surplus', 'others may ask'); assert.equal(await t.picks('cash_case:k2'), 'center_short,needs_review');
  t = await inbox('super_admin', true);
  assert.equal((await t.go('cash_case_settle:s1', 'approve')).p_payload.approve, true); assert.ok(!t.item('cash_case:k1').querySelector('[data-tri-case]')); assert.match(t.item('cash_case:k1').textContent, /حد تاني يطلبها وإنت تعتمدها/); assert.equal(await t.picks('cash_case:k2'), 'needs_review');
  let b = await cases(false); assert.deepEqual([b('P1'), b('P2'), b('R1'), b('R2')], [[null, true], ['راجع التسوية', false], ['سوّي الفرق', false], ['سوّي الفرق', false]]);
  b = await cases(true); assert.deepEqual([b('P1'), b('P2'), b('R1'), b('R2')], [['راجع التسوية', false], ['راجع التسوية', false], [null, true], ['سوّي الفرق', false]]);
  console.log('owner refusal approval screens: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
