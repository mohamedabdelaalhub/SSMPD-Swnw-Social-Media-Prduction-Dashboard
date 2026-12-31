// ci:fast
// «سحب الطلب»: only who asked for a doctor payout, and only while it waits; the review button of the others is as before. Invented rows.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://test.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const data = { today: '2026-11-08', me: 'me', can_create: true, can_review: true, active_shifts: [], doctor_payouts: [],
    doctor_contracts: [{ id: 'c1', status: 'active', doctor_key: 'DOC-1', doctor_name: 'د. اختبار', service_scope: 'X', rate: 50, basis: 'performed', base_scope: 'service', deduction: 'none', valid_from: '2026-01-01', valid_to: '2026-12-31', created_by: 'o' }] };
  const calls = [], toasts = [];
  let payable = { can_review_payouts: true, doctors: [{ doctor_key: 'DOC-1', available_now: 500 }] };
  w.SSMPDDb = { financeDoctorCommand: async (a, p, k) => { calls.push([a, p]); return 'id'; }, financeDoctorPayable: async () => payable };
  w.SSMPDToast = { show: (m) => toasts.push(m) };
  for (const f of ['finance/finance-controls', 'finance/finance-doctors', 'finance/finance-doctor-payout']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const field = (name, label, type, value, extra) => '<label class="fc-field">' + esc(label) + '<input name="' + name + '" type="' + (type || 'text') + '" value="' + esc(value || '') + '" ' + (extra || 'required') + '></label>';
  const select = (name, label, options) => '<label class="fc-field">' + esc(label) + '<select name="' + name + '" required><option value="">اختر</option>' + options.map(o => '<option value="' + esc(o[0]) + '">' + esc(o[1]) + '</option>').join('') + '</select></label>';
  const btn = (a, id, text) => '<button type="button" data-fin-action="' + a + '" data-id="' + esc(id || '') + '">' + esc(text) + '</button>';
  const table = (h, rows) => '<table>' + rows.map(r => '<tr>' + r.map(c => '<td>' + c + '</td>').join('') + '</tr>').join('') + '</table>';
  let saver;
  const modal = (title, body, save) => { saver = save; const root = d.createElement('div'); root.className = 'fc-modal'; root.innerHTML = '<form>' + body + '</form>'; d.body.append(root); };
  const h = { esc, money: v => Number(v || 0).toFixed(2), btn, table, stamp: x => x, field, select, modal };
  const C = () => w.SSMPDFinanceControls, form = () => d.querySelector('.fc-modal form');
  const set = (n, v, ev = 'input') => { form().elements[n].value = v; form().elements[n].dispatchEvent(new w.Event(ev, { bubbles: true })); };

  data.doctor_payouts = [['mine', 'me', 'pending'], ['other', 'o', 'pending'], ['done', 'me', 'approved'], ['gone', 'me', 'rejected']].map(x => ({ id: x[0], created_by: x[1], status: x[2], doctor_key: 'DOC-1', gross: 100, withheld: 0, reference: 'R-' + x[0] }));
  const box = d.createElement('div'); d.body.append(box);
  const show = () => { box.innerHTML = C().panel('doctors', data, h); return [...box.querySelectorAll('[data-fin-action^="doctor-payout-"]')].map(b => b.dataset.finAction + ':' + b.dataset.id).filter(x => /withdraw|review/.test(x)); };
  assert.deepEqual(show(), ['doctor-payout-withdraw:mine', 'doctor-payout-review:other']);
  data.can_review = false; assert.deepEqual(show(), ['doctor-payout-withdraw:mine'], 'who only creates may take back their own');
  assert.equal(C().act('doctor-payout-withdraw', 'mine', data, h), true); assert.ok(form().textContent.includes('من غير ما تخرج فلوس')); assert.ok(form().elements.note.required);
  await saver({ note: 'طلب مكرر' }, 'k1'); assert.deepEqual(JSON.parse(JSON.stringify(calls)), [['payout_withdraw', { id: 'mine', note: 'طلب مكرر' }]]);
  console.log('PASS payout withdraw: the requester sees «سحب الطلب» while it waits, sends the reason; the review button is unchanged.');
  dom.window.close();
})().catch(e => { console.error(e); process.exit(1); });
