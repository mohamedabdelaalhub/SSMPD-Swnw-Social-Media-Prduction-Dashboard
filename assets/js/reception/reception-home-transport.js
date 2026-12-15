/* «🏠 مواصلات زيارة منزلية» on the appointment card (owner 2026-12-15 via main 9, mockup docs/ui-references/mockups/home-visit-transport.html,
   mig 20261215900000): the transport paid from a drawer for this home visit — a COST to the centre, NOT charged to the patient — and
   the visit's net after it (before doctor / nurse fees). Read-only (public.clinic_reception_home_transport); no money scope → no amounts. */
(function (w, d) {
  'use strict';
  if (w.SSMPDHomeTransport) return;
  var cache = { key: '', data: null, flight: null, at: 0 }, timer = 0;
  function ctx() { return w.SSMPDReception && w.SSMPDReception.ctx ? w.SSMPDReception.ctx() : null; }
  function money(v) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(v) : Number(v || 0).toLocaleString('en-US'); }
  function hhmm(ts) { try { return new Date(ts).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' }); } catch (e) { return ''; } }
  function rpc(n, a) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(n, a)).then(function (r) { if (!r || r.error) throw new Error((r && r.error && r.error.message) || 'حصل خطأ'); return r.data; }); }
  function load(force) {
    var c = ctx(); if (!c || !c.workspace || !c.from || !c.to) return Promise.resolve(null);
    var key = c.workspace + '|' + c.from + '|' + c.to;
    if (!force && cache.key === key && cache.data && Date.now() - cache.at < 60000) return Promise.resolve(cache.data);
    if (cache.flight && cache.key === key) return cache.flight;
    cache.key = key;
    cache.flight = rpc('clinic_reception_home_transport', { p_workspace: c.workspace, p_from: c.from, p_to: c.to })
      .then(function (r) { cache.data = r; cache.at = Date.now(); cache.flight = null; return r; }, function () { cache.flight = null; return null; });
    return cache.flight;
  }
  function text(list, hidden) {
    var parts = list.map(function (x) { return (hidden ? '' : money(x.amount) + ' ') + 'من درج ' + (x.by || '') + ' ' + hhmm(x.at) + (x.status === 'pending' ? ' (مستني اعتماد)' : ''); });
    var t = '🏠 مواصلات: ' + parts.join(' + ') + ' — تكلفة على المركز، مش على المريض';
    if (!hidden) { var sum = list.reduce(function (a, x) { return a + Number(x.amount || 0); }, 0), tot = Number(list[0].visit_total || 0);
      t += ' · صافي الزيارة بعد المواصلات ' + money(tot - sum) + ' (قبل الأتعاب)'; }
    return t;
  }
  function paint() {
    var r = cache.data; if (!r || !r.items) return;
    var by = {}; r.items.forEach(function (x) { (by[x.appointment_id] = by[x.appointment_id] || []).push(x); });
    Object.keys(by).forEach(function (ap) {
      d.querySelectorAll('[data-tl-card="' + ap + '"]').forEach(function (card) {
        var p = card.querySelector('[data-home-transport]'), t = text(by[ap], r.money_hidden);
        if (!p) { p = d.createElement('p'); p.className = 'rx-home-transport'; p.setAttribute('data-home-transport', ap);
          var f = card.querySelector('footer'); if (f) f.parentNode.insertBefore(p, f); else card.appendChild(p); }
        if (p.textContent !== t) p.textContent = t;
      });
    });
  }
  function tick() { clearTimeout(timer); timer = setTimeout(function () { if (!d.querySelector('[data-tl-card]')) return; load(false).then(paint); }, 300); }
  new MutationObserver(tick).observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDHomeTransport = { refresh: function () { return load(true).then(function (r) { paint(); return r; }); }, text: text };
})(window, document);
