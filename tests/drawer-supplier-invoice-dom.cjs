// ci:fast
// «الفاتورة» on a supplier paid from a drawer (owner 2026-12-24, mig 20261224390000): every button pressed by the role that uses it.
// Desk: optional, «لسه ما اتسجلتش» by default, the picked invoices cover the amount by themselves. Accountant (accounts tab and «تشغيل اليوم»):
// no approval without an invoice and the parts equal the amount. Accounts: the old payments without an invoice, linked once. Invented data.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const rd = f => fs.readFileSync('assets/js/' + f, 'utf8'), tick = () => new Promise(r => setTimeout(r, 15));
function page(role, srv) {
  const dom = new JSDOM('<!doctype html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">x</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2></div></div></div></section><main id="fin"></main></body>', { runScripts: 'outside-only' });
  const w = dom.window, calls = [], loaded = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.toasts = []; w.SSMPDToast = { show: m => w.toasts.push(m), error: m => w.toasts.push(m) };
  w.SSMPDLazy = { script: l => { l.forEach(u => { loaded.push(u); w.eval(fs.readFileSync(u.split('?')[0], 'utf8')); }); return Promise.resolve(); }, css: () => Promise.resolve() };
  w.SSMPDDb = { client: { rpc: async (n, a) => { const p = JSON.parse(JSON.stringify((a && a.p) || {})); calls.push([n, a && a.p_action, p]); try { return { data: srv(n, a && a.p_action, p) }; } catch (e) { return { error: e }; } },
    auth: { getUser: async () => ({ data: { user: { id: 'uid-1' } } }) }, storage: { from: () => ({ upload: async p => { calls.push(['upload']); return { data: { path: p } }; } }) } } };
  w.SSMPDFinanceControls = { panel: t => 'prior:' + t }; w.eval(rd('finance/drawer-requests.js'));
  const $ = (s, r) => (r || w.document).querySelector(s), ev = (el, t) => el.dispatchEvent(new w.Event(t, { bubbles: true, cancelable: true }));
  const check = (box, id, on) => { const c = $('[data-dri-line="' + id + '"] [data-dri-chk]', box); c.checked = on !== false; ev(c, 'change'); };
  const type = (el, v) => { el.value = v; ev(el, 'input'); };
  return { w, d: w.document, calls, loaded, $, ev, check, type, of: a => calls.filter(c => c[1] === a) };
}
const inv = (id, reference, day, open, kind) => ({ id, kind: kind || 'invoice', reference, day, open });
const LINES = { s1: [inv('i1', '1042', '2026-12-20', 300), inv('i2', '1057', '2026-12-22', 1200), inv('op', 'رصيد افتتاحي', '2026-11-30', 80, 'opening')], s2: [],
  s4: [{ ...inv('fx', 'T-310', '2026-12-18', 900, 'expense'), title: 'صيانة جهاز تجربة' }, { ...inv('dv', 'T-77', '2026-12-19', 600, 'asset'), title: 'جهاز <b>تجربة</b>' }, inv('i4', '2001', '2026-12-20', 50)] };

(async () => {
  // ---------- 1) the desk ----------
  { const t = page('reception', (n, a, p) => {
      if (a === 'status') return { shift_id: 'sh', cash: 900, can_request: true, employees: [{ subject: 'E1', name: 'موظف تجريبي' }], suppliers: [{ id: 's1', name: 'مورد تجريبي' }, { id: 's2', name: 'صيدلية تجريبية' }], mine: [], inbox: [] };
      if (a === 'supplier_lines') return { lines: LINES[p.supplier_id] };
      if (a === 'request') return { id: 'q1' }; });
    const { w, $, ev, check, type, of, calls } = t;
    await w.SSMPDDrawerPayout.open(); const m = $('.rx-modal'), sel = $('[name=supplier_id]', m), box = $('[data-rdr-invbox]', m);
    assert.ok($('.modal-close', m), '✕'); assert.ok(box.hidden, 'an advance has no invoice box'); assert.equal(t.loaded.length, 0, 'the picker loads only when needed');
    $('[name=kind][value=supplier]', m).checked = true; $('[name=kind][value=supplier]', m).onchange(); assert.ok(box.hidden, 'nothing before a supplier is chosen');
    sel.value = 's1'; ev(sel, 'change'); await tick(); assert.equal(t.loaded.length, 1); assert.ok(!box.hidden);
    assert.match(box.textContent, /فاتورة 1042/); assert.match(box.textContent, /20\/12\/2026 · الباقي عليها 300/); assert.match(box.textContent, /رصيد افتتاحي/); assert.ok($('[data-dri-later-chk]', box).checked, '«لسه ما اتسجلتش» is the default');
    assert.ok(!$('[data-dri-amt]', box), 'the desk never types the parts');
    const file = $('[name=invoice]', m); Object.defineProperty(file, 'files', { value: [{ name: 'a.jpg', size: 9, type: 'image/jpeg' }] });
    const form = $('form', m); form.reportValidity = () => true; $('[name=reason]', m).value = 'أدوية'; const amt = $('[name=amount]', m); type(amt, '450');
    const send = async () => { ev(form, 'submit'); await tick(); await tick(); };
    // one invoice does not cover it: stopped before the photo is sent
    check(box, 'i1'); assert.ok(!$('[data-dri-later-chk]', box).checked, 'an invoice clears «لسه»'); assert.match($('[data-dri-sum]', box).textContent, /300(\.00)? من 450/);
    await send(); assert.match($('[data-rx-status]', m).textContent, /300.*بس.*لسه ما اتسجلتش/); assert.equal(of('request').length + calls.filter(c => c[0] === 'upload').length, 0);
    check(box, 'i2'); assert.match($('[data-dri-sum]', box).textContent, /450(\.00)? من 450.*✓/);
    type(amt, '500'); assert.match($('[data-dri-sum]', box).textContent, /500(\.00)? من 500.*✓/, 'the parts follow the amount'); type(amt, '450');
    await send(); assert.deepEqual(of('request')[0][2].invoices, [{ id: 'i1', amount: 300 }, { id: 'i2', amount: 150 }]); assert.equal($('.rx-modal'), null, 'sent and closed');
    // «لسه ما اتسجلتش» after a pick, and a supplier with nothing open: no invoices are sent
    for (const sup of ['s1', 's2']) { await w.SSMPDDrawerPayout.open(); const m2 = $('.rx-modal'), b2 = $('[data-rdr-invbox]', m2);
      $('[name=kind][value=supplier]', m2).checked = true; $('[name=kind][value=supplier]', m2).onchange(); const s2 = $('[name=supplier_id]', m2); s2.value = sup; ev(s2, 'change'); await tick();
      if (sup === 's1') { check(b2, 'i2'); const l = $('[data-dri-later-chk]', b2); l.checked = true; ev(l, 'change'); assert.ok(!$('[data-dri-line="i2"] [data-dri-chk]', b2).checked); }
      Object.defineProperty($('[name=invoice]', m2), 'files', { value: [{ name: 'a.jpg', size: 9 }] }); $('form', m2).reportValidity = () => true; $('[name=amount]', m2).value = '70'; $('[name=reason]', m2).value = 'أدوية';
      ev($('form', m2), 'submit'); await tick(); await tick(); const q = of('request').pop()[2]; assert.equal(q.supplier_id, sup); assert.ok(!('invoices' in q)); }
    // an advance after looking at a supplier sends no invoice
    await w.SSMPDDrawerPayout.open(); const m3 = $('.rx-modal'); $('[name=kind][value=supplier]', m3).checked = true; $('[name=kind][value=supplier]', m3).onchange(); const s3 = $('[name=supplier_id]', m3); s3.value = 's1'; ev(s3, 'change'); await tick(); check($('[data-rdr-invbox]', m3), 'i1');
    $('[name=kind][value=advance]', m3).checked = true; $('[name=kind][value=advance]', m3).onchange(); assert.ok($('[data-rdr-invbox]', m3).hidden); $('form', m3).reportValidity = () => true; $('[name=subject]', m3).value = 'E1'; $('[name=amount]', m3).value = '50'; $('[name=reason]', m3).value = 'سلفة';
    ev($('form', m3), 'submit'); await tick(); await tick(); assert.ok(!('invoices' in of('request').pop()[2])); }

  // ---------- 2) the accountant in the accounts ----------
  const req = o => Object.assign({ id: 'q1', kind: 'supplier', supplier_id: 's1', supplier: 'مورد تجريبي', amount: 450, reason: 'أدوية', by: 'موظف تجريبي', at: '2026-12-24T10:00:00Z', step: 'supplier', supplier_balance: 1500, invoices: [] }, o);
  { let row = req(), olds = [{ id: 'p1', supplier_id: 's1', supplier: 'مورد تجريبي', amount: 600, at: '2026-12-12T22:30:00Z', by: 'موظف تجريبي' }], refuse = true, can = true, many = 0;
    const t = page('accountant', (n, a, p) => {
      if (n === 'clinic_finance_supplier_pay') { assert.equal(a, 'link_old'); olds = []; return { linked: 380 }; }
      if (a === 'status') return { inbox: row ? [row] : [] }; if (a === 'list') return { items: [] };
      if (a === 'supplier_lines') return { lines: many ? Array.from({ length: many }, (_, i) => inv('m' + i, 'N' + (100 + i), '2026-12-01', 450)) : LINES[p.supplier_id] };
      if (a === 'unlinked') return { can_link: can, items: olds };
      if (a === 'review') { if (refuse) { refuse = false; throw new Error('المبلغ أكبر من الباقي على الفاتورة 1042 (200.00 جنيه)'); } row = null; return { id: 'q1', status: p.ok ? 'approved' : 'rejected' }; } });
    const { w, $, check, type, of } = t, tab = async () => { $('#fin').innerHTML = w.SSMPDFinanceControls.panel('drawer-requests', {}, {}); await tick(); await tick(); };
    await tab(); $('[data-rdr-ok]').click(); await tick(); await tick(); let m = $('[data-dri-win]');
    assert.match(m.textContent, /فاتورة مورد.*450(\.00)? ج\.م/s); assert.match(m.textContent, /المبلغ ده بيسدد إيه؟/); assert.equal($('[data-dri-later]', m), null, 'no «لسه» at the approval');
    $('[data-dri-x]', m).click(); assert.equal($('[data-dri-win]'), null, '✕ closes'); assert.equal(of('review').length, 0);
    $('[data-rdr-ok]').click(); await tick(); await tick(); m = $('[data-dri-win]'); const a = id => $('[data-dri-line="' + id + '"] [data-dri-amt]', m).value, ok = $('[data-dri-ok]', m), err = $('[data-dri-err]', m);
    ok.click(); assert.match(err.textContent, /اختار الفاتورة/); assert.equal(of('review').length, 0, 'no approval without an invoice');
    check(m, 'i1'); const a1 = $('[data-dri-line="i1"] [data-dri-amt]', m); assert.equal(a1.value, '300.00'); ok.click(); assert.match(err.textContent, /لازم يساوي/);
    check(m, 'i2'); const a2 = $('[data-dri-line="i2"] [data-dri-amt]', m); assert.equal(a2.value, '150.00', 'the rest goes to the next one');
    type(a1, '350'); type(a2, '100'); ok.click(); assert.match(err.textContent, /أكبر من الباقي/); type(a1, '300'); type(a2, '200'); ok.click(); assert.match(err.textContent, /أكبر من المبلغ/);
    type(a2, ''); ok.click(); assert.match(err.textContent, /اكتب المبلغ/); type(a2, '150'); assert.match($('[data-dri-sum]', m).textContent, /450(\.00)? من 450.*✓/); assert.equal(of('review').length, 0);
    ok.click(); await tick(); assert.match(err.textContent, /200.00/, 'the refusal of the server shows and the window stays'); assert.ok(!ok.disabled); $('[data-dri-again]', m).click(); await tick(); assert.ok(err.hidden); assert.equal(a('i2'), '150.00', 'reading the invoices again keeps the choice');
    ok.click(); await tick(); await tick(); assert.deepEqual(of('review').pop()[2], { id: 'q1', ok: true, invoices: [{ id: 'i1', amount: 300 }, { id: 'i2', amount: 150 }] }); assert.equal($('[data-dri-win]'), null);
    // «رفض» from the window goes through the same reason as before; the desk's own choice arrives ticked
    row = req({ invoices: [{ id: 'i2', kind: 'invoice', reference: '1057', amount: 450 }] }); await tab(); assert.match($('[data-rdr-card]').textContent, /الفاتورة: فاتورة 1057/);
    $('[data-rdr-ok]').click(); await tick(); await tick(); m = $('[data-dri-win]'); assert.equal($('[data-dri-line="i2"] [data-dri-amt]', m).value, '450.00');
    w.prompt = () => 'الفاتورة مش واضحة'; $('[data-dri-no]', m).click(); await tick(); await tick(); assert.deepEqual(of('review').pop()[2], { id: 'q1', ok: false, note: 'الفاتورة مش واضحة' });
    // a maintenance invoice and a device on credit (mig 20261224470000): named by what they are, a part of one may be paid
    row = req({ supplier_id: 's4', amount: 700, invoices: [{ id: 'fx', kind: 'expense', title: 'صيانة جهاز تجربة', reference: 'T-310', amount: 500 }, { id: 'dv', kind: 'asset', title: 'جهاز <b>تجربة</b>', reference: 'T-77', amount: 200 }] }); await tab();
    assert.match($('[data-rdr-card]').textContent, /الفاتورة: صيانة جهاز تجربة — فاتورة T-310 \(500(\.00)? ج\.م\)، جهاز <b>تجربة<\/b> — فاتورة T-77/, 'escaped');
    $('[data-rdr-ok]').click(); await tick(); await tick(); m = $('[data-dri-win]'); assert.match($('[data-dri-line="fx"]', m).textContent, /صيانة جهاز تجربة — فاتورة T-310.*مصروف · 18\/12\/2026 · الباقي عليها 900/); assert.match($('[data-dri-line="dv"]', m).textContent, /جهاز <b>تجربة<\/b> — فاتورة T-77.*أصل ثابت/);
    assert.deepEqual(['fx', 'dv'].map(id => $('[data-dri-line="' + id + '"] [data-dri-amt]', m).value), ['500.00', '200.00'], "the desk's choice arrives ticked"); type($('[data-dri-line="fx"] [data-dri-amt]', m), '901'); $('[data-dri-ok]', m).click(); assert.match($('[data-dri-err]', m).textContent, /أكبر من/);
    type($('[data-dri-line="fx"] [data-dri-amt]', m), '100'); type($('[data-dri-line="dv"] [data-dri-amt]', m), '600'); $('[data-dri-ok]', m).click(); await tick(); await tick(); assert.deepEqual(of('review').pop()[2].invoices, [{ id: 'fx', amount: 100 }, { id: 'dv', amount: 600 }]);
    // nothing recorded yet, then recorded; and a long list has a search by typing
    row = req({ supplier_id: 's2' }); await tab(); $('[data-rdr-ok]').click(); await tick(); await tick(); m = $('[data-dri-win]'); assert.match(m.textContent, /فاتورة أصناف: سجّلها في المخزن الأول/); assert.match(m.textContent, /صيانة أو جهاز: سجّلها من «مصروف أو أصل ثابت»/);
    $('[data-dri-ok]', m).click(); assert.match($('[data-dri-err]', m).textContent, /سجّل فاتورة المورد/); many = 12; $('[data-dri-retry]', m).click(); await tick(); type($('[data-dri-find]', m), '105');
    assert.equal([...m.querySelectorAll('[data-dri-line]')].filter(x => !x.hidden).length, 1); w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.equal($('[data-dri-win]'), null, 'Esc'); many = 0;

    // ---------- 3) old payments without an invoice ----------
    assert.match($('[data-rdr-old]').textContent, /\(1\)/); $('[data-rdr-old]').click(); await tick(); await tick(); m = $('[data-dri-win]');
    assert.match(m.textContent, /سداد من الدرج مش مربوط بفاتورة/); assert.match(m.textContent, /13\/12\/2026 · دفعها موظف تجريبي/, 'the Cairo day');
    $('[data-dri-link]', m).click(); await tick(); m = $('[data-dri-win]'); $('[data-dri-back]', m).click(); await tick(); m = $('[data-dri-win]'); assert.ok($('[data-dri-link]', m), '«رجوع» returns to the list');
    $('[data-dri-link]', m).click(); await tick(); m = $('[data-dri-win]'); check(m, 'i1'); check(m, 'op'); const sv = $('[data-dri-save]', m);
    sv.click(); assert.match($('[data-dri-err]', m).textContent, /220.*من غير فاتورة/); assert.equal(of('link_old').length, 0, 'less than the payment asks first');
    sv.click(); await tick(); await tick(); assert.deepEqual(of('link_old')[0][2], { supplier_id: 's1', kind: 'action', id: 'p1', invoices: [{ id: 'i1', amount: 300 }, { id: 'op', amount: 80 }] });
    m = $('[data-dri-win]'); assert.match(m.textContent, /مفيش سداد من غير فاتورة/); $('[data-dri-x]', m).click(); await tick(); assert.equal($('[data-rdr-old]'), null, 'the button leaves with the last one');
    // who may look but not link gets no link button
    olds = [{ id: 'p2', supplier_id: 's1', supplier: 'مورد تجريبي', amount: 5, at: '2026-12-12T09:00:00Z' }]; can = false; await tab(); $('[data-rdr-old]').click(); await tick(); await tick(); assert.equal($('[data-dri-link]'), null); }

  // ---------- 4) the accountant from «تشغيل اليوم» ----------
  { const t = page('accountant', (n, a, p) => {
      if (n === 'clinic_review_inbox') return { visible: true, can_review: true, treasury: null, shifts: [], open_shifts: [], handovers: [], counts: { total: 2 }, requests: [
        { source: 'drawer', id: 'q1', kind: 'supplier', step: 1, amount: 450, subject: 'مورد تجريبي', reason: 'أدوية', by: 'موظف تجريبي', at: new Date().toISOString(), mine: false },
        { source: 'drawer', id: 'q9', kind: 'advance', step: 2, amount: 60, subject: 'موظف تجريبي', reason: 'سلفة', by: 'موظف تجريبي', at: new Date().toISOString(), mine: false }] };
      if (a === 'status') return { inbox: [req()] }; if (a === 'supplier_lines') return { lines: LINES.s1 }; if (a === 'review') return { id: p.id }; });
    const { w, $, ev, check, of } = t; w.eval(rd('today/today-review-inbox.js')); await tick(); await tick();
    const go = id => { $('[data-tri-item="drawer:' + id + '"] [data-tri-do="approve"]').click(); return $('.tri-modal'); };
    let m = go('q1'); const f = $('form', m); f.elements.note.value = 'راجعت الفاتورة'; ev(f, 'submit'); assert.match($('[data-tri-err]', m).textContent, /لسه بتتحمّل/); await tick(); await tick();
    ev(f, 'submit'); assert.match($('[data-tri-err]', m).textContent, /اختار الفاتورة/); assert.equal(of('review').length, 0);
    check(m, 'i2'); assert.ok($('[data-tri-err]', m).hidden); ev(f, 'submit'); await tick(); await tick(); assert.deepEqual(of('review')[0][2], { id: 'q1', ok: true, note: 'راجعت الفاتورة', invoices: [{ id: 'i2', amount: 450 }] }); assert.equal($('.tri-modal'), null);
    m = go('q9'); assert.equal($('[data-tri-invoices]', m), null, 'an advance is decided as before'); $('form', m).elements.note.value = 'تمام'; ev($('form', m), 'submit'); await tick(); assert.deepEqual(of('review')[1][2], { id: 'q9', ok: true, note: 'تمام' }); }
  console.log('PASS drawer supplier invoice screens: desk (optional, covers itself), approval in the accounts and in «تشغيل اليوم» (required, equal), old payments linked once.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
