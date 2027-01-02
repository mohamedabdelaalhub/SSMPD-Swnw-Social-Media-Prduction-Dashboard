/* «الفاتورة» for a supplier paid from a drawer (owner 2026-12-24 «موافق على الخمسة», picture docs/ui-references/mockups/drawer-supplier-invoice.png, mig 20261224390000).
   One picker, three places:
     box(host, o)      inside «طلب صرف من الدرج» (o.later: «لسه ما اتسجلتش» allowed, amounts filled by themselves) and inside the approval in «تشغيل اليوم»;
     approve(x, o)     the accountant's window: no approval without an invoice, the parts add up to the amount;
     old(o)            «سداد من الدرج مش مربوط بفاتورة»: old payments, each linked once through «clinic_finance_supplier_pay» link_old.
   Loaded with its screen (SSMPDLazy) by finance/drawer-requests.js and today/today-review-inbox.js. The server repeats every check. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDrawerInvoices) return;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function cents(v) { var n = Number(v); return isFinite(n) ? Math.round(n * 100) : 0; }
  function money(v) { return w.SSMPDMoney.format(v); }
  function cash(v) { return ltr(money(v)) + ' ج.م'; }
  function ltr(v) { return '<bdi dir="ltr">' + esc(v) + '</bdi>'; }
  function day(v) {
    if (!v) return ''; var s = String(v);
    if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s.slice(8) + '/' + s.slice(5, 7) + '/' + s.slice(0, 4);
    var x = new Date(s); return isNaN(x) ? '' : x.toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' });
  }
  function norm(v) {
    return String(v == null ? '' : v).toLowerCase().replace(/[٠-٩]/g, function (c) { return String(c.charCodeAt(0) - 1632); })
      .replace(/[ً-ٰٟـ]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').trim();
  }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  function drawer(a, p) { return rpc('clinic_finance_drawer_request', { p_action: a, p: p }); }
  /* kinds: invoice (store goods), opening, and asset / expense = a device or a maintenance invoice recorded «آجل على المورد» in «مصروف أو أصل ثابت» (mig 20261224470000) */
  var CREDIT = { asset: 'أصل ثابت', expense: 'مصروف' };
  /* charge = a purchase on account that is not a store invoice, reception = a debt from the reception (mig 20270103302000): their words are enough */
  var WORDS = { charge: 1, reception: 1, refund: 1 };
  function name(l) { return l.kind === 'opening' ? 'رصيد افتتاحي' : WORDS[l.kind] ? esc(l.title || l.reference) : CREDIT[l.kind] ? esc(l.title) + ' — فاتورة ' + ltr(l.reference || 'من غير رقم') : 'فاتورة ' + ltr(l.reference || 'من غير رقم'); }

  /* o: supplier_id, request_id, amount() → the money to cover, preset [{id,amount}], later (desk), atMost (old payments) */
  function box(host, o) {
    host.classList.add('calm', 'dri');
    var later = !!o.later, ready = false, failed = '', lines = [], gone = false, picked = {}, order = [];
    var api = { value: value, refresh: refresh, load: load, destroy: function () { gone = true; host.innerHTML = ''; } };
    (o.preset || []).forEach(function (i) { picked[i.id] = cents(i.amount); order.push(i.id); });
    function need() { return cents(o.amount()); }
    function line(id) { return lines.filter(function (l) { return l.id === id; })[0]; }
    function total() { return order.reduce(function (s, id) { return s + (picked[id] || 0); }, 0); }
    // at the desk nobody types the parts: the invoices picked first are covered first
    function spread() { var left = need(); order.forEach(function (id) { var l = line(id); picked[id] = Math.max(0, Math.min(cents(l && l.open), left)); left -= picked[id]; }); }
    function load() {
      ready = false; failed = '';
      host.innerHTML = '<p class="dri-note" role="status">بنجيب فواتير المورد…</p>';
      return drawer('supplier_lines', { supplier_id: o.supplier_id, request_id: o.request_id || null }).then(function (r) {
        if (gone) return;
        lines = (r && r.lines) || [];
        order = order.filter(function (id) { return line(id); }); ready = true; draw();
      }, function (e) {
        if (gone) return; failed = e.message || 'تعذر تحميل الفواتير';
        host.innerHTML = '<p class="dri-note" role="alert">' + esc(failed) + (later ? ' تقدر تبعت الطلب، والمحاسب هيختار الفاتورة.' : '') + '</p><button type="button" class="dri-go" data-dri-retry>جرّب تاني</button>';
        host.querySelector('[data-dri-retry]').onclick = load;
      });
    }
    function draw() {
      if (!lines.length && !later) {
        host.innerHTML = '<b class="dri-h">' + esc(o.title || 'المبلغ ده بيسدد إيه؟') + '</b><p class="dri-note" data-dri-none>مفيش فواتير مفتوحة للمورد ده. فاتورة أصناف: سجّلها في المخزن الأول. صيانة أو جهاز: سجّلها من «مصروف أو أصل ثابت» آجل على المورد. وبعدين ارجع هنا.</p><button type="button" class="dri-go" data-dri-retry>سجلتها — حدّث</button>';
        host.querySelector('[data-dri-retry]').onclick = load; return;
      }
      if (later) spread();
      host.innerHTML = '<b class="dri-h">' + esc(o.title || (later ? 'الفاتورة' : 'المبلغ ده بيسدد إيه؟')) + '</b>' +
        (lines.length >= 9 ? '<input type="search" class="dri-find" data-dri-find placeholder="ابحث برقم الفاتورة أو التاريخ" aria-label="ابحث برقم الفاتورة أو التاريخ" autocomplete="off">' : '') +
        '<div class="dri-list">' + lines.map(function (l) {
          var on = order.indexOf(l.id) >= 0;
          return '<div class="dri-i' + (on ? ' on' : '') + '" data-dri-line="' + esc(l.id) + '" data-q="' + esc(norm([l.kind === 'opening' ? 'رصيد افتتاحي' : l.reference, l.title, CREDIT[l.kind], day(l.day)].join(' '))) + '">' +
            '<label><input type="checkbox" data-dri-chk' + (on ? ' checked' : '') + '><span>' + name(l) + '<small>' + (CREDIT[l.kind] ? CREDIT[l.kind] + ' · ' : '') + ltr(day(l.day)) + ' · <span style="white-space:nowrap">الباقي عليها ' + cash(l.open) + '</span>' + '</small></span></label>' +
            (later ? '' : '<input class="dri-amt" data-dri-amt inputmode="decimal" autocomplete="off" aria-label="المبلغ من الفاتورة دي"' + (on ? ' value="' + (picked[l.id] / 100).toFixed(2) + '"' : ' hidden') + '>') + '</div>'; }).join('') +
        (later ? '<div class="dri-i' + (order.length ? '' : ' on') + '" data-dri-later><label><input type="checkbox" data-dri-later-chk' + (order.length ? '' : ' checked') + '><span>لسه ما اتسجلتش<small>المحاسب هيختارها قبل الموافقة</small></span></label></div>' : '') +
        '</div><div class="dri-sum" data-dri-sum role="status"></div>';
      host.querySelectorAll('[data-dri-line]').forEach(function (el) {
        var id = el.getAttribute('data-dri-line'), chk = el.querySelector('[data-dri-chk]'), a = el.querySelector('[data-dri-amt]');
        chk.onchange = function () {
          if (chk.checked) { picked[id] = 0; order.push(id); picked[id] = Math.max(0, Math.min(cents(line(id).open), need() - total())); }
          else { order = order.filter(function (x) { return x !== id; }); delete picked[id]; }
          if (a) { a.hidden = !chk.checked; a.value = chk.checked ? (picked[id] / 100).toFixed(2) : ''; }
          refresh();
        };
        if (a) a.oninput = function () { picked[id] = cents(a.value); refresh(); };
      });
      var lt = host.querySelector('[data-dri-later-chk]');
      if (lt) lt.onchange = function () { if (lt.checked) { order = []; picked = {}; } refresh(); };
      var f = host.querySelector('[data-dri-find]');
      if (f) f.oninput = function () { var q = norm(f.value); host.querySelectorAll('[data-dri-line]').forEach(function (el) { el.hidden = !!q && el.getAttribute('data-q').indexOf(q) < 0 && order.indexOf(el.getAttribute('data-dri-line')) < 0; }); };
      refresh();
    }
    function refresh() {
      if (!ready) return; if (later) spread();
      host.querySelectorAll('[data-dri-line]').forEach(function (el) { var on = order.indexOf(el.getAttribute('data-dri-line')) >= 0; el.classList.toggle('on', on); el.querySelector('[data-dri-chk]').checked = on; });
      var lt = host.querySelector('[data-dri-later]'); if (lt) { lt.classList.toggle('on', !order.length); lt.querySelector('input').checked = !order.length; }
      var s = host.querySelector('[data-dri-sum]'); if (!s) return;
      var t = total(), n = need(), good = t === n && n > 0; s.hidden = !order.length;
      s.innerHTML = '<span>المختار من المبلغ</span><b class="' + (good ? 'ok' : 'no') + '">' + ltr(money(t / 100)) + ' من ' + cash(n / 100) + (good ? ' ✓' : '') + '</b>';
      if (o.onChange) o.onChange(api);
    }
    // → the parts for the server, or null at the desk when the invoice is not recorded yet; throws a plain message otherwise
    function value() {
      if (!ready) { if (later) return null; throw new Error(failed || 'استنى لحظة، الفواتير لسه بتتحمّل'); }
      if (later) spread();
      if (!order.length) { if (later) return null; throw new Error(lines.length ? 'اختار الفاتورة اللي المبلغ ده بيسددها' : 'سجّل فاتورة المورد الأول، وبعدين وافق'); }
      var t = total(), n = need();
      order.forEach(function (id) {
        var l = line(id), v = picked[id];
        if (!(v > 0)) throw new Error(later ? 'المبلغ متغطي من غير فاتورة ' + (l.reference || '') + '. شيل العلامة من عليها' : 'اكتب المبلغ من كل فاتورة اخترتها');
        if (v > cents(l.open)) throw new Error('المبلغ أكبر من الباقي على الفاتورة ' + (l.reference || '') + ' (' + money(l.open) + ')');
      });
      if (t > n) throw new Error('مجموع الفواتير (' + money(t / 100) + ') أكبر من المبلغ (' + money(n / 100) + ')');
      if (t < n && !o.atMost) throw new Error(later ? 'الباقي على الفواتير اللي اخترتها ' + money(t / 100) + ' بس. اختار فاتورة كمان، أو «لسه ما اتسجلتش»' : 'مجموع الفواتير (' + money(t / 100) + ') لازم يساوي المبلغ (' + money(n / 100) + ')');
      return order.map(function (id) { return { id: id, amount: picked[id] / 100 }; });
    }
    api.done = load(); return api;
  }

  /* one window at a time: ✕, Esc, or a press outside closes it (not while a request is on its way) */
  function win(title, back) {
    var old = d.querySelector('[data-dri-win]'); if (old && old._close) old._close();
    var root = d.createElement('div'), busy = false; root.className = 'modal-backdrop dri-back calm'; root.setAttribute('data-dri-win', '');
    root.innerHTML = '<section class="modal dri-win" dir="rtl" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><header class="dri-head">' + (back ? '<button type="button" class="dri-ic" data-dri-back aria-label="رجوع">→</button>' : '') +
      '<h3>' + esc(title) + '</h3><button type="button" class="dri-ic" data-dri-x aria-label="إغلاق">✕</button></header><div class="dri-body"></div></section>';
    function close() { root.remove(); d.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape' && !busy) close(); }
    root._close = close; d.addEventListener('keydown', key);
    root.querySelector('[data-dri-x]').onclick = function () { if (!busy) close(); };
    if (back) root.querySelector('[data-dri-back]').onclick = function () { if (!busy) back(); };
    root.addEventListener('click', function (e) { if (e.target === root && !busy) close(); });
    d.body.appendChild(root); root.querySelector('[data-dri-x]').focus();
    return { root: root, body: root.querySelector('.dri-body'), close: close, busy: function (v) { busy = v; root.querySelectorAll('.dri-act button').forEach(function (b) { b.disabled = v; }); } };
  }
  /* a refusal in plain words; after a refusal of the server the button next to it reads the invoices again (someone else may have paid) */
  function fail(m, text, again) {
    var e = m.body.querySelector('[data-dri-err]'); e.textContent = text; e.hidden = !text; if (!again) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'dri-go'; b.setAttribute('data-dri-again', ''); b.textContent = 'حدّث الفواتير ←'; b.onclick = again; e.appendChild(d.createTextNode(' ')); e.appendChild(b);
  }

  /* x = the request row; o: done(result), reject() */
  function approve(x, o) {
    var m = win('فاتورة مورد');
    m.body.innerHTML = '<div><b class="dri-big">' + cash(x.amount) + '</b><p class="dri-note">' + esc(x.supplier || '') + ' · الطلب من ' + esc(x.by || 'الاستقبال') + '</p></div><div data-dri-box></div><p class="dri-err" data-dri-err role="alert" hidden></p>' +
      '<div class="dri-act"><button type="button" class="calm-btn primary" data-dri-ok>موافقة</button><button type="button" class="calm-btn outline" data-dri-no>رفض</button></div>';
    var b = box(m.body.querySelector('[data-dri-box]'), { supplier_id: x.supplier_id, request_id: x.id, amount: function () { return x.amount; }, preset: x.invoices, onChange: function () { fail(m, ''); } });
    m.body.querySelector('[data-dri-no]').onclick = function () { m.close(); o.reject(); };
    m.body.querySelector('[data-dri-ok]').onclick = function () {
      var inv; try { inv = b.value(); } catch (e) { return fail(m, e.message); }
      m.busy(true); fail(m, '');
      drawer('review', { id: x.id, ok: true, invoices: inv }).then(function (r) { m.close(); o.done(r); }, function (e) { m.busy(false); fail(m, e.message || 'تعذر', function () { fail(m, ''); b.load(); }); });
    };
    return m.root;
  }

  function link(u, o) {
    var m = win('ربط السداد بالفواتير', function () { old(o); });
    m.body.innerHTML = '<div><b class="dri-big">' + cash(u.amount) + '</b><p class="dri-note">' + esc(u.supplier || '') + ' · ' + ltr(day(u.at)) + '<br>الربط مرة واحدة بس، ومفيش فلوس بتتحرك.</p></div><div data-dri-box></div><p class="dri-err" data-dri-err role="alert" hidden></p>' +
      '<div class="dri-act"><button type="button" class="calm-btn primary" data-dri-save>اربط</button></div>';
    var sure = false, save = m.body.querySelector('[data-dri-save]');
    var b = box(m.body.querySelector('[data-dri-box]'), { supplier_id: u.supplier_id, amount: function () { return u.amount; }, atMost: true,
      onChange: function () { fail(m, ''); sure = false; save.textContent = 'اربط'; } });
    save.onclick = function () {
      var inv; try { inv = b.value(); } catch (e) { return fail(m, e.message); }
      var rest = cents(u.amount) - inv.reduce(function (s, i) { return s + cents(i.amount); }, 0);
      if (rest > 0 && !sure) { sure = true; save.textContent = 'اربط كده'; return fail(m, 'هيفضل ' + money(rest / 100) + ' ج.م من السداد من غير فاتورة، والربط ما بيتكررش. لو ده المطلوب دوس «اربط كده».'); }
      m.busy(true); fail(m, '');
      rpc('clinic_finance_supplier_pay', { p_action: 'link_old', p: { supplier_id: u.supplier_id, kind: 'action', id: u.id, invoices: inv } })
        .then(function () { if (o.linked) o.linked(); return old(o); }, function (e) { m.busy(false); fail(m, e.message || 'تعذر', function () { fail(m, ''); b.load(); }); });
    };
  }
  function unlinked() { return drawer('unlinked', {}); }
  function old(o) {
    o = o || {}; var m = win('سداد من الدرج مش مربوط بفاتورة');
    m.body.innerHTML = '<p class="dri-note" role="status">جاري التحميل…</p>';
    return unlinked().then(function (r) {
      var items = (r && r.items) || [];
      m.body.innerHTML = '<p class="dri-note">' + (items.length ? 'الفلوس دي اتدفعت، بس فواتيرها لسه ظاهرة مفتوحة.' : 'مفيش سداد من غير فاتورة ✓') + '</p>' +
        (items.length >= 9 ? '<input type="search" class="dri-find" data-dri-find placeholder="ابحث باسم المورد أو التاريخ" aria-label="ابحث باسم المورد أو التاريخ" autocomplete="off">' : '') +
        '<div>' + items.map(function (u, i) {
          return '<div class="dri-old" data-dri-old="' + esc(u.id) + '" data-q="' + esc(norm([u.supplier, day(u.at), u.by, u.reason].join(' '))) + '"><b>' + esc(u.supplier) + '</b><b>' + cash(u.amount) + '</b><small>' + ltr(day(u.at)) + (u.by ? ' · دفعها ' + esc(u.by) : '') + '</small>' +
            (r.can_link ? '<button type="button" class="dri-go" data-dri-link="' + i + '">اربط بالفواتير ←</button>' : '<span></span>') + '</div>'; }).join('') + '</div>';
      m.body.querySelectorAll('[data-dri-link]').forEach(function (b) { b.onclick = function () { link(items[+b.getAttribute('data-dri-link')], o); }; });
      var f = m.body.querySelector('[data-dri-find]');
      if (f) f.oninput = function () { var q = norm(f.value); m.body.querySelectorAll('[data-dri-old]').forEach(function (el) { el.hidden = !!q && el.getAttribute('data-q').indexOf(q) < 0; }); };
    }, function (e) { m.body.innerHTML = '<p class="dri-err" role="alert">' + esc(e.message || 'تعذر التحميل') + '</p>'; });
  }
  w.SSMPDDrawerInvoices = { box: box, approve: approve, old: old, unlinked: unlinked };
})(window, document);
