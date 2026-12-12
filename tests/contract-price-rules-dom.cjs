// DOM test for «قواعد التسعير» (assets/js/contracts/contract-price-rules.js): every button is clicked for the role that sees it, and the
// read-only role sees no write buttons. RPCs are mocked here; the live as-role dry run is tests/contract-price-rules-ui-live-rollback.sql.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = () => new Promise(r => setTimeout(r, 15));
function setup(canEdit, canFixed = true) {
  const dom = new JSDOM('<body></body>', { runScripts: 'outside-only', url: 'https://test.invalid' }), w = dom.window, calls = [], toasts = [];
  let rules = [{ group_code: 'lab', source: 'list', source_list_id: 'L1', adjust_percent: 10, rounding: 5 }], fee = 0;
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
  w.SSMPDDb = {
    listPricingServices: () => Promise.resolve([{ id: 'S1', name: 'CBC', code: '001', active: true }, { id: 'S2', name: 'CT Brain', active: true }]),
    client: { rpc: (name, args) => { calls.push([name, args]);
      if (name === 'contract_price_rules_contract') return Promise.resolve({ data: { can_edit: canEdit, can_map: false, can_fixed: canFixed, unmapped_services: 2,
        contract: { id: 'K1', entity_name: 'ميد نت', admin_fee_percent: fee },
        groups: [{ code: 'consult', name_ar: 'الكشف', services: 28 }, { code: 'lab', name_ar: 'المعمل', services: 879 }, { code: 'radiology', name_ar: 'الأشعة', services: 38 }],
        lists: [{ id: 'L1', name: 'نقابة الأطباء 2024', status: 'active' }], rules } });
      if (name === 'contract_price_rules_command') {
        const p = args.p_payload;
        if (args.p_action === 'set_rule') rules = rules.filter(r => r.group_code !== p.group_code).concat([{ group_code: p.group_code, source: p.source, source_list_id: p.source_list_id, fixed_price: p.fixed_price, adjust_percent: p.adjust_percent, rounding: p.rounding }]);
        if (args.p_action === 'delete_rule') rules = rules.filter(r => r.group_code !== p.group_code);
        if (args.p_action === 'set_admin_fee') fee = p.admin_fee_percent;
        return Promise.resolve({ data: {} });
      }
      if (name === 'contract_price_rules_preview') return Promise.resolve({ data: args.p_service === 'S1'
        ? { ok: true, result: { price: 45, reason: 'نقابة الأطباء 2024 + 10%', source_price: 43 } } : { ok: false, message: 'الخدمة مش في عقد الجهة — الاستقبال هيأكد' } });
      return Promise.resolve({ error: { message: 'unknown ' + name } });
    } }
  };
  w.eval(fs.readFileSync('assets/js/contracts/contract-price-rules.js', 'utf8'));
  return { w, d: w.document, calls, toasts };
}
(async () => {
  // contract_manager (can_edit): save a new rule, delete one, save admin fee, preview two services, close with ✕.
  let { w, d, calls, toasts } = setup(true);
  w.SSMPDContractPriceRules.open('K1'); await tick();
  const row = g => d.querySelector(`tr[data-group="${g}"]`);
  assert.equal(row('lab').querySelector('[data-f="source"]').value, 'list:L1');
  assert.equal(row('consult').querySelector('[data-f="source"]').value, '');
  assert(d.body.textContent.includes('2 خدمة لسه مش مربوطة'));
  const r = row('radiology'); r.querySelector('[data-f="source"]').value = 'center'; r.querySelector('[data-f="pct"]').value = '-30'; r.querySelector('[data-f="round"]').value = '5';
  r.querySelector('[data-act="save"]').click(); await tick();
  const set = calls.find(c => c[0] === 'contract_price_rules_command' && c[1].p_action === 'set_rule');
  assert.deepEqual(JSON.parse(JSON.stringify(set[1].p_payload)), { contract_id: 'K1', group_code: 'radiology', source: 'center', source_list_id: null, adjust_percent: -30, rounding: 5 });
  assert.equal(row('radiology').querySelector('[data-f="source"]').value, 'center', 'reloaded after save');
  row('lab').querySelector('[data-act="delete"]').click(); await tick();
  assert(calls.some(c => c[1] && c[1].p_action === 'delete_rule' && c[1].p_payload.group_code === 'lab'));
  assert.equal(row('lab').querySelector('[data-f="source"]').value, '');
  const c = row('consult'), cs = c.querySelector('[data-f="source"]'); cs.value = 'fixed'; cs.dispatchEvent(new w.Event('change'));
  assert(!c.querySelector('[data-fixed-box]').hidden && c.querySelector('[data-pct-box]').hidden);
  c.querySelector('[data-act="save"]').click(); await tick(); assert(toasts.some(t => t[0].includes('اكتب السعر الثابت')));
  c.querySelector('[data-f="fixed"]').value = '300'; c.querySelector('[data-act="save"]').click(); await tick();
  const fx = calls.find(x => x[1] && x[1].p_action === 'set_rule' && x[1].p_payload.source === 'fixed');
  assert.equal(fx[1].p_payload.fixed_price, 300); assert.equal(fx[1].p_payload.group_code, 'consult');
  assert.equal(row('consult').querySelector('[data-f="source"]').value, 'fixed', 'fixed rule reloaded');
  assert.equal(row('consult').querySelector('[data-f="fixed"]').value, '300');
  d.querySelector('#cpr-fee').value = '5'; d.querySelector('#cpr-fee-save').click(); await tick();
  assert(calls.some(c => c[1] && c[1].p_action === 'set_admin_fee' && c[1].p_payload.admin_fee_percent === 5));
  assert.equal(d.querySelector('#cpr-fee').value, '5');
  d.querySelector('#cpr-try').click(); await tick(); assert(toasts.some(t => t[0].includes('اختار خدمة')));
  d.querySelector('#cpr-service').value = 'S1'; d.querySelector('#cpr-try').click(); await tick();
  assert(d.querySelector('#cpr-result').textContent.includes('45 ج.م'));
  d.querySelector('#cpr-service').value = 'S2'; d.querySelector('#cpr-try').click(); await tick();
  assert(d.querySelector('#cpr-result').textContent.includes('مش في عقد الجهة'));
  d.querySelector('[data-contract-price-rules] .modal-close').click();
  assert(!d.querySelector('[data-contract-price-rules]'), '✕ closes');
  w.close();
  // read-only (finance view): no save/delete/fee buttons, inputs disabled, preview still works, ✕ closes.
  ({ w, d, calls } = setup(false));
  w.SSMPDContractPriceRules.open('K1'); await tick();
  assert.equal(d.querySelectorAll('[data-act="save"],[data-act="delete"],#cpr-fee-save').length, 0);
  assert(d.querySelector('tr[data-group="lab"] [data-f="source"]').disabled);
  d.querySelector('#cpr-service').value = 'S1'; d.querySelector('#cpr-try').click(); await tick();
  assert(d.querySelector('#cpr-result').textContent.includes('45'));
  assert(!calls.some(c => c[0] === 'contract_price_rules_command'));
  d.querySelector('[data-contract-price-rules] .modal-close').click(); assert(!d.querySelector('[data-contract-price-rules]'));
  w.close();
  // without can_fixed (20261128240000 not applied) the «سعر ثابت» option is not offered
  ({ w, d } = setup(true, false)); w.SSMPDContractPriceRules.open('K1'); await tick();
  assert(!d.querySelector('tr[data-group="consult"] [data-f="source"] option[value="fixed"]'), 'no fixed option without can_fixed');
  assert(d.querySelector('tr[data-group="consult"] [data-f="source"] option[value="center"]'));
  w.close();
  console.log('PASS contract price rules: save/delete rule, fixed group price, admin fee, preview ok/refused, ✕ close; read-only role has no write buttons; no fixed option without can_fixed.');
})().catch(e => { console.error(e); process.exit(1); });
