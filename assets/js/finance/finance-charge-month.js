/* «عن شهر» و«يتخصم من إيراد شهر» (owner 2027-01-01): two choices on a payout such as rent or salaries.
   - month_for   : the month the expense is for (month_to when one payment covers several months, split equally);
   - month_charge: the month whose revenue carries it. Profit and reports follow this one.
   The day the money leaves the safe never changes. The server decides (public.clinic_finance_charge_month, mig 20270101500000); this file draws the block.
   Loaded with the screen that needs it (SSMPDLazy). A screen leaves an empty <div data-chm-slot></div>, then:
     mount(slot, opts) → api {value(), set(x), refresh()}   opts: {closed, value:{for,to,charge}, lockFor, multi, amount():number, paid, forLabel, noun, onChange, past: no future month for «عن شهر»}
     review(slot, {source:'request'|'business', id}) → promise of an api (or null: nothing to choose) with decide(approve, note, token) — the months of a waiting
       request, which the approver may change, and what the profit of each month becomes;
     payload(api) → {month_for, month_to, month_charge}, or an Error with the sentence to show when no month is chosen. */
(function (w) {
  'use strict';
  var MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  function add(m, n) { var y = +m.slice(0, 4), k = +m.slice(5, 7) - 1 + n; y += Math.floor(k / 12); k = ((k % 12) + 12) % 12; return y + '-' + ('0' + (k + 1)).slice(-2); }
  function diff(a, b) { return (+b.slice(0, 4) - +a.slice(0, 4)) * 12 + (+b.slice(5, 7) - +a.slice(5, 7)); }
  function nm(m, y) { return m ? MON[+m.slice(5, 7) - 1] + (y === false ? '' : ' ' + m.slice(0, 4)) : ''; }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(n) : String(n); }
  function cairo() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }).slice(0, 7); }
  function shut(o, m) { return !!o.closed && m <= String(o.closed).slice(0, 7) && lastDay(m) <= String(o.closed).slice(0, 10); }
  function lastDay(m) { return m + '-' + ('0' + new Date(Date.UTC(+m.slice(0, 4), +m.slice(5, 7), 0)).getUTCDate()).slice(-2); }
  function css() {
    if (document.getElementById('chm-css')) return; var s = document.createElement('style'); s.id = 'chm-css';
    s.textContent = '.chm{display:grid;gap:14px;margin:4px 0;padding:14px 16px;border:1px solid var(--calm-line,#E9ECF1);border-radius:14px;background:#fff;color:#16212E;font-size:14px;line-height:1.6}.chm *{box-sizing:border-box}.chm [hidden]{display:none!important}' +
      '.chm-q{display:grid;gap:8px;min-width:0}.chm-q>b{font-size:14px;font-weight:700}.chm-c{display:flex;flex-wrap:wrap;gap:8px}' +
      '.chm-c button{min-height:44px;padding:0 14px;border:1px solid #DDE1E7;border-radius:12px;background:#fff;color:#16212E;font:inherit;font-size:14px;cursor:pointer}.chm-c button[aria-pressed=true]{border-color:#0F369D;box-shadow:inset 0 0 0 1px #0F369D;color:#0F369D;font-weight:700}.chm-c button[disabled]{color:#8A919C;background:#F6F7F9;cursor:not-allowed}.chm-c button[disabled][aria-pressed=true]{color:#16212E;background:#fff;border-color:#DDE1E7;box-shadow:none;cursor:default}' +
      '.chm-c button small{font-size:12px;font-weight:400}.chm-g{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;padding-top:4px}.chm-g .chm-y{grid-column:1/-1;display:flex;align-items:center;justify-content:space-between}.chm-g button{min-height:44px;border:1px solid #E9ECF1;border-radius:12px;background:#fff;font:inherit;font-size:13px;padding:0 2px;cursor:pointer;color:#16212E}.chm-g .chm-y button{min-width:44px;font-size:18px}.chm-g button[aria-pressed=true]{border-color:#0F369D;box-shadow:inset 0 0 0 1px #0F369D;color:#0F369D;font-weight:700}.chm-g button[disabled]{color:#B8BDC6;cursor:not-allowed}' +
      '.chm-s{display:grid;gap:4px;margin:0;padding:12px 0 0;border-top:1px solid #E9ECF1;color:#4A5261;font-size:13px}.chm-s b{color:#16212E}.chm-s .w{color:#B8410F;font-weight:700}.chm-e{margin-top:10px;gap:4px}.chm-er{display:flex;justify-content:space-between;gap:10px;min-height:36px;align-items:center;border-top:1px solid #E9ECF1}.chm-er s{color:#8A919C}.chm-bad{margin:10px 0 0;color:#D0402A;font-size:13px}[data-chm-slot]:not(:empty){grid-column:1/-1}';
    document.head.appendChild(s);
  }
  function html() { css();
    return '<div class="chm" data-chm>' +
      '<div class="chm-q" data-chm-q="for"></div><div class="chm-q" data-chm-q="charge"></div><p class="chm-s" data-chm-sum role="status"></p></div>'; }
  function wire(root, o) {
    var box = root.querySelector('[data-chm]'); if (!box) return null; o = o || {};
    var now = o.now || cairo(), v = o.value || {}, st = { f: v['for'] || '', t: v.to || '', c: v.charge || '', open: '', y: +(o.past ? add(now, -2) : now).slice(0, 4), touched: !!v.charge };
    function firstOpen(m) { while (shut(o, m)) m = add(m, 1); return m; }
    function chip(k, m, label, on, off) { return '<button type="button" data-k="' + k + '" data-m="' + m + '" aria-pressed="' + !!on + '"' + (off ? ' disabled' : '') + '>' + label + (off ? ' <small>مقفول</small>' : '') + '</button>'; }
    function grid(k) { var out = '<div class="chm-g"><div class="chm-y"><button type="button" data-y="-1" aria-label="السنة اللي قبلها">›</button><b>' + st.y + '</b><button type="button" data-y="1" aria-label="السنة اللي بعدها">‹</button></div>';
      for (var i = 0; i < 12; i++) { var m = st.y + '-' + ('0' + (i + 1)).slice(-2), far = Math.abs(diff(now, m)) > 12, off = far || (k === 'for' && o.past && m > now) || ((k === 'charge' || st.open === 'from') && shut(o, m)) || (k === 'to' && (m <= st.f || diff(st.f, m) > 11)); out += chip(k, m, MON[i], (k === 'for' ? st.f : k === 'to' ? st.t : st.c) === m, off).replace(' <small>مقفول</small>', ''); }
      return out + '</div>'; }
    function row(k) { var val = k === 'for' ? st.f : st.c, std = [now, add(now, -1)], other = val && std.indexOf(val) < 0, multi = k === 'for' && o.multi && (st.t || st.open === 'to' || st.open === 'from');
      var out = '<div class="chm-c">' + std.map(function (m) { return chip(k, m, nm(m), !multi && val === m, k === 'charge' && shut(o, m)); }).join('') +
        '<button type="button" data-more="' + k + '" aria-pressed="' + !!(other && !multi) + '">' + (other && !multi ? nm(val) : 'شهر تاني') + '</button>' +
        (k === 'for' && o.multi ? '<button type="button" data-more="from" aria-pressed="' + !!multi + '">' + (st.t ? 'من ' + nm(st.f, false) + ' لـ ' + nm(st.t) : 'أكتر من شهر') + '</button>' : '') + '</div>';
      if (st.open === k) out += grid(k); if (k === 'for' && st.open === 'from') out += '<span>من شهر</span>' + grid('for'); if (k === 'for' && st.open === 'to') out += '<span>من ' + nm(st.f) + ' لحد شهر</span>' + grid('to');
      return out; }
    function sum() { var n = st.t ? diff(st.f, st.t) + 1 : 1, a = o.amount ? Number(o.amount()) || 0 : 0, paid = o.paid ? '<span>' + o.paid + '</span>' : '';
      if (!st.f) return '<span>اختار الشهر علشان الربح يتحسب صح.</span>';
      if (st.t) return '<span>كل شهر من الـ ' + n + ' شهور بيشيل نصيبه' + (a ? ' <b>' + money(Math.round(a / n * 100) / 100) + ' ج.م</b>' : '') + ' من إيراده.</span>' + paid;
      return '<span>' + (st.c !== st.f ? (o.noun || 'المصروف') + ' عن ' + nm(st.f) + '، والربح' : 'الربح') + ' بيقل في <b>' + nm(st.c) + '</b>.</span>' + paid + (st.c !== st.f && shut(o, st.f) ? '<span class="w">حسابات ' + nm(st.f) + ' اتقفلت، فمش هينفع يتخصم منه.</span>' : ''); }
    function draw() { box.querySelector('[data-chm-q=for]').innerHTML = '<b>' + (o.forLabel || 'المصروف ده عن شهر') + '</b>' + (o.lockFor ? '<div class="chm-c"><button type="button" aria-pressed="true" disabled>' + nm(st.f) + '</button></div>' : row('for'));
      var q = box.querySelector('[data-chm-q=charge]'); q.hidden = !!st.t || !st.f || st.open === 'from' || st.open === 'to'; q.innerHTML = '<b>يتخصم من إيراد شهر</b>' + row('charge');
      box.querySelector('[data-chm-sum]').innerHTML = sum(); if (o.onChange) o.onChange({ 'for': st.f, to: st.t, charge: st.c }); }
    /* the block is drawn again after every choice: the keyboard stays where it was (Esc and Tab belong to the window around it) */
    function keep(b) { var q = b.closest('[data-chm-q]').getAttribute('data-chm-q'), d = b.dataset, s = d.y ? '[data-y="' + d.y + '"]' : d.more ? '[data-more="' + d.more + '"]' : '[data-m="' + d.m + '"]';
      draw(); var h = box.querySelector('[data-chm-q=' + q + ']'), n = h.querySelector(s) || h.querySelector('button[aria-pressed=true]') || h.querySelector('button'); if (n) n.focus({ preventScroll: true }); }
    box.addEventListener('click', function (e) { var b = e.target.closest('button'); if (!b || b.disabled) return;
      if (b.dataset.y) { st.y += +b.dataset.y; return keep(b); }
      if (b.dataset.more) { var k = b.dataset.more; st.open = st.open === k ? '' : k; if (k === 'from') { st.t = ''; } return keep(b); }
      var m = b.dataset.m, kk = b.dataset.k; if (!m) return;
      if (kk === 'for') { st.f = m; if (st.open === 'from') { st.t = ''; st.open = 'to'; } else { st.t = ''; st.open = ''; } if (!st.touched) st.c = firstOpen(m); }
      else if (kk === 'to') { st.t = m; st.open = ''; }
      else { st.c = m; st.touched = true; st.open = ''; }
      keep(b); });
    if (st.f && !st.c) st.c = firstOpen(st.f); draw();
    return { value: function () { return { month_for: st.f, month_to: st.t, month_charge: st.t ? '' : st.c }; }, refresh: draw, lock: function (on) { box.inert = !!on; },
      set: function (x) { st.f = x['for'] || ''; st.t = x.to || ''; st.c = x.charge || (st.f ? firstOpen(st.f) : ''); st.touched = !!x.charge; st.open = ''; draw(); } };
  }
  function mount(slot, o) { slot.innerHTML = html(); return wire(slot, o); }
  function payload(api) {
    var v = api && api.value(); if (!api) throw new Error('استنى لحظة، اختيار الشهر لسه بيتحمّل');
    if (!v.month_for) throw new Error('اختار ' + (api.what || 'المصروف ده') + ' عن شهر إيه');
    return { month_for: v.month_for, month_to: v.month_to || null, month_charge: v.month_charge || null };
  }
  function rpc(a, p) { var c = (w.SSMPDDb && w.SSMPDDb.client); return Promise.resolve(c.rpc('clinic_finance_charge_month', { p_action: a, p: p })).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; }); }
  function review(slot, it) {
    var key = '', api = null;
    function paint(r) {
      var box = slot.querySelector('[data-chm-effect]'); if (!box) return;
      if (r.problem) { box.innerHTML = '<p class="chm-bad" role="alert"></p>'; box.firstChild.textContent = r.problem; return; }
      box.innerHTML = (r.months || []).length ? '<div class="chm chm-e"><b>الربح بعد الاعتماد</b>' + r.months.map(function (m) {
        return '<div class="chm-er"><span>' + nm(m.month) + '</span><span><s>' + money(m.before) + '</s> ← <b>' + money(m.after) + '</b> ج.م</span></div>'; }).join('') + '</div>' : '';
    }
    function ask(x) {
      var k = [x['for'], x.to, x.charge].join(); if (k === key) return; key = k;
      if (!x['for']) return paint({});
      rpc('preview', { source: it.source, id: it.id, month_for: x['for'], month_to: x.to || null, month_charge: x.to ? null : x.charge }).then(function (r) { if (key === k) paint(r || {}); }, function (e) { if (key === k) paint({ problem: (e && e.message) || 'الربح بعد الاعتماد مش ظاهر دلوقتي' }); });
    }
    return rpc('preview', { source: it.source, id: it.id }).then(function (r) {
      if (!r || r.status !== 'pending' || r.kind === 'depreciation') { slot.innerHTML = ''; return null; }
      var pay = r.kind === 'payroll', v = { 'for': r.month_for || '', to: r.month_to || '', charge: r.month_charge || '' }; key = [v['for'], v.to, v.charge].join();
      slot.innerHTML = html() + '<div data-chm-effect></div>';
      api = wire(slot, { now: r.now, closed: r.closed, value: v, lockFor: pay, multi: !pay, amount: function () { return r.amount; }, forLabel: pay ? 'مرتب شهر' : '', noun: pay ? 'المرتب' : '',
        paid: pay ? 'صرف الفلوس للموظف بيفضل خطوة لوحده.' : 'الفلوس بتخرج يوم الموافقة زي ما هي.', onChange: ask });
      paint(r);
      api.decide = function (approve, note, token) { return rpc('review', Object.assign({ source: it.source, id: it.id, approve: approve, note: note, token: token || null }, approve ? payload(api) : {})); };
      return api;
    }).catch(function () { slot.innerHTML = ''; return null; });
  }
  w.SSMPDChargeMonth = { mount: mount, review: review, payload: payload, rpc: rpc, name: nm };
})(window);
