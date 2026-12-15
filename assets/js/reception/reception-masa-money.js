/* «من ماسا» (owner 2026-12-15 «ابدأ عرض مبلغ وخصم ماسا جنب الموعد»): what Masa recorded for a booking — price, discount, net, what
   was paid and how, receipt number — shown on the dashboard appointment it became, read-only (public.clinic_reception_masa_money,
   20261215520000). Plus «من ماسا (N)» on the bookings toolbar: the period's Masa payments, first the ones with NO appointment here
   (a booking Masa took that the mirror skipped / day-only), so a paid visit is never invisible. Nothing is posted or written.
   money_hidden (no money scope) → the same lines without amounts. */
(function (w, d) {
  'use strict';
  var cache = { key: '', data: null, flight: null, at: 0 }, timer = 0;
  function ctx() { return w.SSMPDReception && w.SSMPDReception.ctx ? w.SSMPDReception.ctx() : null; }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(v) : Number(v || 0).toLocaleString('en-US'); }
  function rpc(n, a) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(n, a)).then(function (r) { if (!r || r.error) throw new Error((r && r.error && r.error.message) || 'حصل خطأ'); return r.data; }); }
  function load(force) {
    var c = ctx(); if (!c || !c.workspace || !c.from || !c.to) return Promise.resolve(null);
    var key = c.workspace + '|' + c.from + '|' + c.to;
    if (!force && cache.key === key && cache.data && Date.now() - cache.at < 120000) return Promise.resolve(cache.data);
    if (cache.flight && cache.key === key) return cache.flight;
    cache.key = key;
    cache.flight = rpc('clinic_reception_masa_money', { p_workspace: c.workspace, p_from: c.from, p_to: c.to })
      .then(function (r) { cache.data = r; cache.at = Date.now(); cache.flight = null; return r; }, function () { cache.flight = null; return null; });
    return cache.flight;
  }
  function methods(it) {
    var m = {}; (it.receipts || []).forEach(function (r) { (r.lines || []).forEach(function (l) { var k = l.label || 'غير معروف'; m[k] = (m[k] || 0) + Number(l.amount || 0); }); });
    return m;
  }
  function hhmm(ts) { try { return new Date(ts).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' }); } catch (e) { return ''; } }
  function receiptNos(it) { return (it.receipts || []).map(function (r) { return r.receipt_no; }).filter(Boolean); }
  function text(it, hidden) {
    var parts = [], inv = it.invoice, nos = receiptNos(it), m = methods(it), ks = Object.keys(m);
    if (inv && !hidden) {
      if (inv.price != null) parts.push(money(inv.price) + (Number(inv.discount) > 0 ? ' − خصم ' + money(inv.discount) + ' = ' + money(inv.net) : ''));
      if (inv.insured) parts.push('تأمين' + (inv.insurance_name ? ': ' + inv.insurance_name : ''));
    } else if (inv) parts.push('فاتورة ' + (inv.invoice_no || ''));
    if (it.receipts && it.receipts.length) {
      if (hidden) parts.push('اتدفع (' + (ks.join(' + ') || '—') + ')');
      else parts.push('اتدفع ' + (ks.length ? ks.map(function (k) { return money(m[k]) + ' ' + k; }).join(' + ') : money(it.paid_total)));
    } else if (inv && !hidden && Number(inv.remaining) > 0) parts.push('لسه مادفعش في ماسا ' + money(inv.remaining));
    return 'من ماسا: ' + parts.join(' · ') + (nos.length ? ' (إيصال ' + nos.join('، ') + ')' : '');
  }
  function paint() {
    var r = cache.data; if (!r || !r.items) return;
    r.items.forEach(function (it) {
      /* its own appointment, or — when Masa's booking was skipped here — the patient's ONE appointment that day */
      var other = !it.appointment_id && it.same_day && it.same_day.length === 1, target = it.appointment_id || (other ? it.same_day[0].appointment_id : null);
      if (!target) return;
      var key = it.official_booking_id || receiptNos(it).join('-') || target;
      d.querySelectorAll('[data-tl-card="' + target + '"]').forEach(function (card) {
        var p = card.querySelector('[data-masa-money="' + key + '"]'), t = text(it, r.money_hidden) + (other ? ' — من حجز ماسا تاني لنفس المريض' : '');
        if (!p) { p = d.createElement('p'); p.className = 'rx-masa-money'; p.setAttribute('data-masa-money', key);
          var f = card.querySelector('footer'); if (f) f.parentNode.insertBefore(p, f); else card.appendChild(p); }
        if (p.textContent !== t) p.textContent = t;
      });
    });
    var tools = d.querySelector('.rx-tl-tools');
    if (tools) {
      var b = tools.querySelector('[data-masa-list]'), loose = r.items.filter(function (x) { return !x.appointment_id; }).length;
      if (!r.items.length) { if (b) b.remove(); return; }
      if (!b) { b = d.createElement('button'); b.type = 'button'; b.className = 'btn ghost sm rx-masa-btn'; b.setAttribute('data-masa-list', ''); b.onclick = openList; tools.appendChild(b); }
      var label = 'من ماسا (' + r.items.length + ')' + (loose ? ' · ' + loose + ' مش محجوزين هنا' : '');
      if (b.textContent !== label) b.textContent = label;
      b.classList.toggle('rx-masa-btn-warn', loose > 0);
    }
  }
  function openList() {
    var r = cache.data; if (!r) return;
    var old = d.querySelector('[data-masa-panel]'); if (old) old.remove();
    var items = r.items.slice().sort(function (a, b) { return (a.appointment_id ? 1 : 0) - (b.appointment_id ? 1 : 0); });
    var shade = d.createElement('div'); shade.className = 'modal-backdrop rx-masa-shade'; shade.setAttribute('data-masa-panel', '');
    shade.innerHTML = '<section class="rx-masa-panel" role="dialog" aria-modal="true" aria-label="من ماسا"><header><h3>من ماسا — الفلوس اللي اتسجّلت في ماسا</h3>' +
      '<button type="button" class="btn ghost sm" data-masa-close aria-label="قفل">✕</button></header>' +
      '<p class="rx-masa-note">للعرض بس — مفيش حاجة بتتسجّل هنا. اللي «مش محجوز هنا» اتدفع في ماسا ومالوش حجز على الداشبورد.</p>' +
      '<input type="search" class="rx-masa-search" data-masa-search placeholder="ابحث بالاسم أو رقم الملف أو الإيصال أو الدكتور" aria-label="بحث">' +
      '<ul class="rx-masa-list">' + items.map(function (it) {
        var st = it.appointment_id ? '<span class="rx-masa-ok">محجوز هنا</span>' : '<span class="rx-masa-warn">مش محجوز هنا' + (it.booking && it.booking.reason ? ' — ' + esc(it.booking.reason) : '') + '</span>' +
          (it.same_day && it.same_day.length ? '<br><span class="rx-masa-maybe">' + (it.same_day.length === 1 ? 'اتحط على زيارة نفس المريض: ' : 'ممكن يخص: ') +
            it.same_day.map(function (x) { return esc(hhmm(x.starts_at) + ' ' + (x.doctor || '')); }).join(' / ') + '</span>' : '');
        var hay = [it.patient_name, it.masa_patient_id, it.doctor, receiptNos(it).join(' '), it.invoice && it.invoice.invoice_no].join(' ');
        return '<li data-masa-item data-hay="' + esc(hay) + '"><div><b>' + esc(it.patient_name || 'بدون اسم') + '</b> <span class="rx-masa-file">ملف ' + esc(it.masa_patient_id || '—') + '</span> · ' +
          esc(it.doctor || 'دكتور غير معروف') + ' · ' + esc(it.day || '') + '</div><div>' + esc(text(it, r.money_hidden)) + '</div><div>' + st + '</div></li>';
      }).join('') + '</ul></section>';
    d.body.appendChild(shade);
    function close() { shade.remove(); d.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape') close(); }
    shade.querySelector('[data-masa-close]').onclick = close;
    shade.addEventListener('click', function (e) { if (e.target === shade) close(); });
    d.addEventListener('keydown', key);
    var fold = function (s) { return String(s || '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, '').replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).toLowerCase(); };
    shade.querySelector('[data-masa-search]').oninput = function () { var q = fold(this.value.trim());
      shade.querySelectorAll('[data-masa-item]').forEach(function (li) { li.hidden = !!q && fold(li.getAttribute('data-hay')).indexOf(q) < 0; }); };
  }
  function tick() { clearTimeout(timer); timer = setTimeout(function () { if (!d.querySelector('[data-tl-card], .rx-tl-tools')) return; load(false).then(paint); }, 250); }
  new MutationObserver(tick).observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDMasaMoney = { refresh: function () { return load(true).then(function (r) { paint(); return r; }); }, text: text };
})(window, document);
