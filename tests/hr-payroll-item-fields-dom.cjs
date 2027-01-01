// ci:fast
// «بند مرتب للمراجعة»: a deduction or a bonus shows only its own fields and «السبب والفترة»; the service, basis and percent fields show for
// «نسبة خدمة لموظف» only. What is sent to the server stays the same.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = () => new Promise(r => setTimeout(r, 25));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://test.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document, calls = [];
  const people = [{ id: 'p1', admin_id: 'x', full_name: 'موظف تجربة', code: 'EMP-000001', kind: 'employee', status: 'active', revision: 1, leave_balance: 5 }];
  w.SSMPDAuth = { currentAdmin: { id: 'hr', role: 'super_admin', has_hr_access: true } }; w.SSMPDToast = { show: () => {} };
  w.eval(fs.readFileSync('assets/js/roles.js', 'utf8'));
  w.SSMPDDb = { client: { rpc: async (fn, args) => {
    if (fn === 'hr_workspace') return { data: { can_manage: true, people, requests: [], attendance: [], documents: [], accounts: [], doctor_keys: [], employee_keys: [] } };
    if (fn === 'hr_payroll_command') { calls.push(args); return { data: 'x' }; }
    return { data: { rules: [], adjustments: [], devices: [], imports: [], services: [{ id: 's1', name: 'خدمة تجربة', code: 'S1' }] } }; } } };
  for (const f of ['hr/workforce-prices', 'hr/hr-payroll-workspace', 'hr/hr-navigation']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  w.SSMPDHumanResources.render(d.querySelector('main')); await tick();
  const PCT = ['service_id', 'basis_amount', 'percent'];
  const open = async () => { d.querySelector('[data-hrp=adjust]').click(); await tick(); await tick(); return d.querySelector('.wp-modal form'); };
  const set = (f, n, v) => { f.elements[n].value = v; f.elements[n].dispatchEvent(new w.Event('change', { bubbles: true })); };
  const shown = (f, n) => !f.elements[n].closest('[hidden]'), caption = f => f.elements.note.closest('label').firstChild.nodeValue;
  const send = async f => { f.dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(); await tick(); return JSON.parse(JSON.stringify(calls.at(-1).p_payload)); };
  const plain = (f, kind) => {
    for (const n of PCT) assert.equal(shown(f, n), false, kind + ': hidden ' + n);
    for (const n of ['person_id', 'kind', 'month', 'amount', 'reference', 'note']) assert.equal(shown(f, n), true, kind + ': shown ' + n);
    assert.equal(caption(f), 'السبب والفترة'); assert.equal(f.elements.note.placeholder, 'مثال: تأخير، من 1 لـ 15 ديسمبر'); assert.equal(shown(f, 'note'), true);
    assert.equal(f.querySelector('[data-adjust-percent-note]').hidden, true, kind + ': no percent explanation'); };

  let f = await open(); assert(f, 'the window opens'); assert.equal(f.elements.person_id.value, '', 'nobody is picked'); assert(f.elements.person_id.required); set(f, 'person_id', 'p1'); plain(f, 'bonus (the first choice)'); set(f, 'kind', 'deduction'); plain(f, 'deduction');
  // a percent typed by mistake, then back to a deduction: nothing hidden is saved or stops the save
  set(f, 'kind', 'commission'); for (const n of PCT) assert.equal(shown(f, n), true, 'percent: shown ' + n);
  assert.equal(caption(f), 'تفاصيل المستند والخدمات والفترة'); assert.equal(f.elements.note.placeholder, ''); assert.equal(f.querySelector('[data-adjust-percent-note]').hidden, false);
  set(f, 'service_id', 's1'); set(f, 'basis_amount', '900'); set(f, 'percent', '150'); set(f, 'kind', 'deduction'); plain(f, 'deduction again');
  set(f, 'month', '2026-12-01'); set(f, 'amount', '75'); set(f, 'note', 'تأخير، من 1 لـ 15 ديسمبر');
  assert.deepEqual(await send(f), { person_id: 'p1', kind: 'deduction', month: '2026-12-01', amount: '75', service_id: '', basis_amount: '0', percent: '0', reference: 'خصم-EMP-000001-2026-12-01', note: 'تأخير، من 1 لـ 15 ديسمبر' }, 'the same data as before');
  f = await open(); set(f, 'person_id', 'p1'); set(f, 'kind', 'commission'); set(f, 'month', '2026-12-01'); set(f, 'service_id', 's1'); set(f, 'basis_amount', '900'); set(f, 'percent', '10'); set(f, 'note', 'كشف تجربة');
  assert.deepEqual(await send(f), { person_id: 'p1', kind: 'commission', month: '2026-12-01', amount: '0', service_id: 's1', basis_amount: '900', percent: '10', reference: 'نسبة-EMP-000001-2026-12-01', note: 'كشف تجربة' });
  console.log('PASS payroll item: deduction / bonus show «السبب والفترة» without the service and percent fields; the percent type keeps them; same data sent.');
})().catch(e => { console.error(e); process.exit(1); });
