// ci:fast
// DOM test «مريض الدكتور نفسه» (20261202230000): the contract form (create + revise) has «نسبة الدكتور لمرضاه» for percent contracts only;
// it is sent as own_patient_rate (empty → not sent), validated 0–100, prefilled on revise, and shown in the list / review.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://test.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  let sent = null;
  let probe = true; w.SSMPDDb = { financeFixedFeeEnabled: async () => probe, financeLinesEnabled: async () => true, financeContractServices: async () => [], financeContractDepartments: async () => [], financeDoctorCommand: async (a, p, k) => { sent = { a, p, k }; return {}; } };
  w.eval(fs.readFileSync('assets/js/finance/finance-controls.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/finance/finance-doctors.js', 'utf8'));
  const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const btn = (a, id, text) => '<button type="button" data-fin-action="' + a + '" data-id="' + esc(id || '') + '">' + esc(text) + '</button>';
  const table = (hd, rows) => '<table><tbody>' + rows.map(r => '<tr>' + r.map(c => '<td>' + c + '</td>').join('') + '</tr>').join('') + '</tbody></table>';
  const field = (n, l, type, val, attrs) => '<label>' + l + '<input name="' + n + '" type="' + (type || 'text') + '" ' + (attrs || '') + '></label>';
  const select = (n, l, o) => '<label>' + l + '<select name="' + n + '">' + (o || []).map(x => '<option value="' + x[0] + '">' + x[1] + '</option>').join('') + '</select></label>';
  let form = null, submit = null;
  const modal = (title, body, fn) => { form = d.createElement('form'); form.innerHTML = body; const wrap = d.createElement('div'); wrap.className = 'fc-modal'; wrap.append(form); d.body.append(wrap); submit = fn; };
  const h = { esc, money: v => Number(v || 0).toFixed(2), btn, table, stamp: x => x, field, select, modal };
  const mk = (id, status, extra) => Object.assign({ id, doctor_key: 'EMP-1', doctor_name: 'د. أ', service_scope: '0001374', valid_from: '2027-01-01', valid_to: '2027-12-31', rate: 50, base_scope: 'service', deduction: 'none', basis: 'performed', status, created_by: 'maker' }, extra || {});
  const data = { today: '2026-11-08', me: 'checker', can_create: true, can_review: true, stock_catalog: [], invoices: [], doctor_allocations: [], doctor_payouts: [], doctor_balances: [],
    doctor_contracts: [mk('a1', 'active'), mk('a2', 'pending'), mk('a3', 'rejected'), mk('a4', 'superseded'), mk('a5', 'pending', { supersedes: 'a1' })] };
  const box = d.createElement('div'); box.innerHTML = w.SSMPDFinanceControls.panel('doctors', Object.assign({}, data, { doctor_contracts: [mk('m1', 'active', { rate: 60, own_patient_rate: 70, doctor_name: 'د. مريم' })] }), h); d.body.append(box);
  const tick = () => new Promise(r => setTimeout(r, 20));
  assert(box.textContent.includes('مريض الدكتور 70.00%'), 'list shows the own-patient rate: ' + box.textContent.slice(0, 300));
  const vals = f => Object.fromEntries(Array.from(f.elements).filter(e => e.name && !e.disabled).map(e => [e.name, e.value]));
  // ---- create form: percent with 70 for the doctor's own patients
  assert.equal(w.SSMPDFinanceControls.act('doctor-contract', '', data, h), true); await tick();
  let cf = form; const own = cf.elements.own_patient_rate, ownBox = cf.querySelector('[data-fee-own]');
  assert(own && !ownBox.hidden && !own.disabled, 'field shown for a percent contract'); assert(!own.required, 'optional');
  cf.elements.doctor_key.value = 'EMP-9'; cf.elements.rate.value = '60'; own.value = '70';
  let v = vals(cf); v.scope = 'DERM'; await submit(v, 'k1');
  assert.equal(sent.a, 'contract'); assert.equal(sent.p.rate, 60); assert.strictEqual(sent.p.own_patient_rate, 70);
  // empty → not sent (= the normal rate)
  own.value = ''; v = vals(cf); v.scope = 'DERM'; await submit(v, 'k2'); assert(!('own_patient_rate' in sent.p), 'empty is not sent');
  await assert.rejects(async () => { const bad = vals(cf); bad.scope = 'DERM'; bad.own_patient_rate = '150'; await submit(bad, 'k3'); }, /من 0 لـ 100/);
  // fixed contract: the field is hidden / disabled and never sent
  cf.elements.fee_kind.value = 'fixed'; cf.elements.fee_kind.onchange(); assert(ownBox.hidden && own.disabled, 'hidden for a fixed contract');
  cf.elements.fixed_amount.value = '100'; v = vals(cf); v.scope = 'HV'; v.own_patient_rate = '70'; await submit(v, 'k4'); assert(!('own_patient_rate' in sent.p), 'fixed never carries it');
  // ---- revise: prefilled
  d.querySelectorAll('.fc-modal').forEach(x => x.remove());
  const data2 = Object.assign({}, data, { doctor_contracts: [mk('m1', 'active', { rate: 60, own_patient_rate: 70 })] });
  assert.equal(w.SSMPDFinanceControls.act('doctor-contract-revise', 'm1', data2, h), true); await tick();
  const rf = form; assert.equal(rf.elements.own_patient_rate.value, '70', 'prefilled on revise');
  rf.elements.own_patient_rate.value = '75'; rf.elements.from.value = '2027-02-01'; rf.elements.reference.value = 'تعديل'; rf.elements.note.value = 'سبب';
  await submit(vals(rf), 'k5'); assert.equal(sent.a, 'contract_revise'); assert.strictEqual(sent.p.own_patient_rate, 75); assert.equal(sent.p.supersedes, 'm1');
  console.log('PASS own patient rate contract UI');
})().catch(e => { console.error(e); process.exit(1); });
