// ci:fast
// Laser pulse quantity (owner 2026-12-10 «الحالة دي عملت ١٥٣ نبضة، مش راضي يعمل الكمية أكتر من ٩٩ نبضة», mig 20261210990000) — DOM, real modules:
//   «عدد الخدمة» (booking / «تعديل الحجز», reception-booking-plus.js) and «عدد الجلسات / المناطق» (arrival, reception-workspace.js):
//   - a laser pulse service (code in clinic_reception_quantity_caps.pulse_codes): typing 153 stays 153, «+» goes past 99, total = 153 × 1;
//     never above 9999, never below 1;
//   - any other service: capped at 99 exactly as before (typing 150 → 99);
//   - before the caps arrive / RPC missing (before the migration): 99 as before — except an existing booking already above 99 stays valid;
//   - the caps RPC is called once per workspace with p_workspace.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = () => new Promise(r => setTimeout(r, 0));
(async () => {
  // ---------- booking window «عدد الخدمة» ----------
  const dom = new JSDOM(`<!doctype html><body><form id="f"><select name="patient_id"><option value="">-</option><option value="p1">م</option></select>
    <div class="rx-card"><div class="rx-combo-field"><label>الخدمة</label></div><select name="service_id"><option value="">-</option><option value="pulse">نبضة</option><option value="crown">طربوش</option></select></div></form></body>`, { runScripts: 'outside-only' });
  const w = dom.window, d = w.document, calls = [];
  let caps = { data: { max: 99, pulse_max: 9999, pulse_codes: ['0009001'] } };
  w.SSMPDDb = { client: { rpc: async (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a))]); if (n === 'clinic_reception_quantity_caps') return caps; return { data: [] }; } } };
  w.eval(fs.readFileSync('assets/js/reception/reception-qty-cap.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/reception/reception-booking-plus.js', 'utf8'));
  const P = w.SSMPDReceptionBookingPlus, f = d.getElementById('f');
  const data = { services: [{ id: 'pulse', code: '0009001', price: 1 }, { id: 'crown', code: '0000100', price: 4000 }] };
  const fire = (el, t) => el.dispatchEvent(new w.Event(t, { bubbles: true }));
  P.enhance(f, { data, workspace: 'ws1', mode: 'live' }); await tick(); await tick();
  assert.deepEqual(calls.filter(c => c[0] === 'clinic_reception_quantity_caps'), [['clinic_reception_quantity_caps', { p_workspace: 'ws1' }]], 'caps loaded once for the workspace');
  const qty = f.elements.quantity, tot = d.querySelector('.rbp-total');
  f.elements.service_id.value = 'pulse'; fire(f.elements.service_id, 'change');
  assert.equal(qty.max, '9999', 'pulse service: max 9999');
  qty.value = '153'; fire(qty, 'input'); fire(qty, 'change');
  assert.equal(qty.value, '153', 'typed 153 stays'); assert.equal(qty.checkValidity(), true, 'valid for the form');
  assert.match(tot.textContent, /153 × 1 ج.م/); assert.match(tot.textContent, /الإجمالي 153 ج.م/);
  d.querySelector('[data-rbp-step="1"]').click(); assert.equal(qty.value, '154', '«+» past 99');
  qty.value = '99'; fire(qty, 'change'); d.querySelector('[data-rbp-step="1"]').click(); assert.equal(qty.value, '100');
  qty.value = '12000'; fire(qty, 'change'); assert.equal(qty.value, '9999', 'never above 9999');
  qty.value = '0'; fire(qty, 'change'); assert.equal(qty.value, '1', 'never below 1');
  // another service: 99 as before
  f.elements.service_id.value = 'crown'; fire(f.elements.service_id, 'change');
  assert.equal(qty.max, '99');
  qty.value = '150'; fire(qty, 'change'); assert.equal(qty.value, '99', 'other service capped at 99');
  qty.value = '99'; d.querySelector('[data-rbp-step="1"]').click(); assert.equal(qty.value, '99', '«+» stops at 99');
  // a second form in the same workspace does not call the RPC again
  const f2 = d.createElement('form'); f2.innerHTML = '<div class="rx-card"><div class="rx-combo-field"><label>الخدمة</label></div><select name="service_id"><option value="pulse">نبضة</option></select></div>';
  d.body.appendChild(f2); P.enhance(f2, { data, workspace: 'ws1', mode: 'live' }); await tick();
  assert.equal(calls.filter(c => c[0] === 'clinic_reception_quantity_caps').length, 1, 'cached per workspace');

  // ---------- before the migration (RPC missing) → 99, but an existing booking above 99 stays valid ----------
  caps = { error: { message: 'Could not find the function public.clinic_reception_quantity_caps' } };
  const f3 = d.createElement('form'); f3.innerHTML = '<div class="rx-card"><div class="rx-combo-field"><label>الخدمة</label></div><select name="service_id"><option value="">-</option><option value="pulse">نبضة</option><option value="crown">طربوش</option></select></div>';
  d.body.appendChild(f3); P.enhance(f3, { data, workspace: 'ws2', mode: 'live' }); await tick(); await tick();
  f3.elements.service_id.value = 'pulse'; fire(f3.elements.service_id, 'change');
  assert.equal(f3.elements.quantity.max, '99', 'no caps → 99 as before'); f3.elements.quantity.value = '150'; fire(f3.elements.quantity, 'change'); assert.equal(f3.elements.quantity.value, '99');
  const f4 = d.createElement('form'); f4.innerHTML = '<div class="rx-card"><div class="rx-combo-field"><label>الخدمة</label></div><select name="service_id"><option value="pulse" selected>نبضة</option></select></div>';
  d.body.appendChild(f4); P.enhance(f4, { data, workspace: 'ws2', mode: 'live', appointment: { id: 'a9', service_id: 'pulse', quantity: 153 } }); await tick();
  assert.equal(f4.elements.quantity.value, '153'); assert.equal(f4.elements.quantity.checkValidity(), true, '«تعديل الحجز» of a 153-pulse booking stays valid');

  // ---------- arrival «عدد الجلسات / المناطق» ----------
  const src = fs.readFileSync('assets/js/reception/reception-workspace.js', 'utf8');
  const fn = src.slice(src.indexOf('function arrivalSessions('), src.indexOf('\nfunction fillServices('));
  const dom2 = new JSDOM('<body></body>', { runScripts: 'outside-only' }), w2 = dom2.window, d2 = w2.document;
  w2.SSMPDDb = { client: { rpc: async (n, a) => (n === 'clinic_reception_quantity_caps' ? { data: { max: 99, pulse_max: 9999, pulse_codes: ['0009001'] } } : { data: null }) } };
  w2.eval(fs.readFileSync('assets/js/reception/reception-qty-cap.js', 'utf8'));
  w2.eval("function esc(v){return String(v==null?'':v);}function money(n){return Number(n).toLocaleString('en-US');}var workspace='ws1',data={appointments:[{id:'a1',service_id:'pulse',quantity:1},{id:'a2',service_id:'crown',quantity:1},{id:'a3',service_id:'pulse',quantity:153}],services:[{id:'pulse',code:'0009001',name:'نبضة',price:1},{id:'crown',code:'0000100',name:'طربوش',price:4000}]};" + fn + ";window.AS=arrivalSessions;");
  const open = id => { d2.body.innerHTML = '<div><form><label>نوع الزيارة<select name="encounter_type"><option value="checkup">كشف</option><option value="session">جلسة</option></select></label></form></div>'; const r = d2.body.firstChild; w2.AS(r, id); return r.querySelector('form'); };
  let a = open('a1'); await tick(); await tick();
  a.elements.encounter_type.value = 'session'; a.elements.encounter_type.dispatchEvent(new w2.Event('change'));
  assert.equal(a.elements.quantity.max, '9999', 'arrival: pulse service max 9999');
  a.elements.quantity.value = '153'; a.elements.quantity.dispatchEvent(new w2.Event('input'));
  assert.equal(a.elements.quantity.checkValidity(), true); assert.match(a.querySelector('[data-aq-sum]').textContent, /× 153 = 153 ج/);
  a.querySelector('[data-aq="1"]').click(); assert.equal(a.elements.quantity.value, '154', 'arrival «+» past 99');
  a = open('a2'); await tick();
  a.elements.encounter_type.value = 'session'; a.elements.encounter_type.dispatchEvent(new w2.Event('change'));
  assert.equal(a.elements.quantity.max, '99', 'arrival: other service 99');
  a.elements.quantity.value = '99'; a.querySelector('[data-aq="1"]').click(); assert.equal(a.elements.quantity.value, '99', 'arrival «+» stops at 99');
  a = open('a3'); assert.equal(a.elements.quantity.value, '153'); assert.equal(a.elements.quantity.checkValidity(), true, 'a 153-pulse booking arrives with 153');
  console.log('PASS laser pulse quantity: pulse services take up to 9999 (typing + «+», total × price), other services stay 1–99, no caps → 99, existing >99 booking stays valid, caps cached per workspace.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
