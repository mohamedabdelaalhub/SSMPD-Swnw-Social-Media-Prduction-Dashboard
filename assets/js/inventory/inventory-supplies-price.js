/* Supplies: the purchase price on its own screen, then the sale price approved (Dr. Dina's three screens, 2026-12-29;
   mig 20261228180000). Loaded by approvals-banner.js only where it is used.
     1) «تسجيل سعر الشراء» — from «طلبات التوريد والصرف»; saves through the existing direct supplier invoice.
     2) the alert «أصناف بانتظار التسعير» for the general / financial manager.
     3) «سعر البيع» — percentage or fixed price; public.supply_price_review (the server computes the stored price).
   Until the migration is applied the server has no such function and nothing is shown. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSupplyPrices) return;
  var APPROVERS = ['super_admin', 'general_manager', 'financial_manager'];
  var count = 0, at = 0, busy = false, available = null, who = null, bar = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v) { var x = Number(v); return isFinite(x) ? x : 0; }
  function money(v) { return w.SSMPDMoney.format(n(v)); }
  function egp(v) { return '<bdi>' + money(v) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function r2(v) { return Math.round(n(v) * 100) / 100; }
  /* preview of the server's unit rounding (clinic_prices.round_unit): under 1 as is, under 50 to a quarter, else to the pound */
  function unit(v) { v = r2(v); return v < 1 ? v : v < 50 ? Math.round(v * 4) / 4 : Math.round(v); }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function review(action, payload) { return rpc('supply_price_review', { p_action: action, p_payload: payload || {} }); }
  function toast(m, bad) {
    if (!w.SSMPDToast || !w.SSMPDToast.show) return;
    w.SSMPDToast.show(m, bad ? 'error' : 'success');
    /* an open modal window covers the page's toasts: show this one inside it */
    var open = d.querySelectorAll('dialog[open]'), t = d.querySelector('body > .toast');
    if (open.length && t) open[open.length - 1].appendChild(t);
  }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function today() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function me() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function approver() { var a = me(); if (!a) return false; var r = w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; return APPROVERS.some(function (x) { return r.indexOf(x) >= 0; }); }

  var ICON = { back: 'M5 12h14M13 6l6 6-6 6', x: 'M6 6l12 12M18 6L6 18', tag: 'M4 4h8l8 8-8 8-8-8zM8.5 8.5h.01' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + ICON[k] + '"/></svg>'; }
  function iconBtn(k, label, attr) { return '<button type="button" class="calm-icon-btn" aria-label="' + label + '" ' + attr + '>' + svg(k) + '</button>'; }
  function head(title, sub) { return '<header class="calm-top">' + iconBtn('back', 'رجوع', 'data-spr-close') + '<div class="spr-tt"><h2>' + title + '</h2><small data-spr-sub>' + sub + '</small></div>' + iconBtn('x', 'قفل', 'data-spr-close') + '</header>'; }
  function dialog(cls, html, label) {
    var el = d.createElement('dialog'); el.className = cls; el.setAttribute('dir', 'rtl'); el.setAttribute('aria-label', label);
    el.innerHTML = '<div class="calm calm-one spr">' + html + '</div>';
    d.body.appendChild(el);
    el.addEventListener('close', function () { el.remove(); });
    el.addEventListener('click', function (e) { if (e.target.closest && e.target.closest('[data-spr-close]')) el.close(); });
    el.showModal();
    return el;
  }
  /* a small window: title, body, buttons */
  function ask(title, body, okLabel, onOk) {
    var el = dialog('spr-win', '<div class="calm-dlg-h">' + iconBtn('back', 'رجوع', 'data-spr-close') + '<h3>' + title + '</h3>' + iconBtn('x', 'قفل', 'data-spr-close') + '</div><div class="calm-dlg-b">' + body +
      '</div><div class="calm-dlg-f"><button type="button" class="calm-btn primary" data-spr-ok>' + okLabel + '</button><button type="button" class="calm-btn outline" data-spr-close>إلغاء</button></div>', title);
    el.querySelector('[data-spr-ok]').onclick = function () { el.close(); onOk(); };
  }

  /* ---------- 2) the alert ---------- */
  function paintBar() {
    var tabs = d.getElementById('tabs-bar');
    if (!count || !approver() || !tabs) { if (bar) { bar.remove(); bar = null; } return; }
    if (!bar || !bar.isConnected) {
      bar = d.createElement('div'); bar.className = 'spr-bar'; bar.setAttribute('data-spr-bar', ''); bar.setAttribute('role', 'status'); bar.setAttribute('dir', 'rtl');
      bar.innerHTML = '<b data-spr-n></b><button type="button" data-spr-open>عرض الأصناف ←</button>';
      bar.querySelector('button').onclick = alertWindow; tabs.after(bar);
    }
    var t = 'أصناف بانتظار التسعير (' + count + ')', b = bar.querySelector('[data-spr-n]'); if (b.textContent !== t) b.textContent = t;
  }
  function refresh() {
    if (busy) return Promise.resolve(); busy = true; at = Date.now();
    return review('count').then(function (r) { available = true; count = n(r && r.count); }, function (e) {
      count = 0; available = !(e && e.code === 'PGRST202');   // the function exists; this person just does not approve
    }).then(function () { busy = false; paintBar(); paintEntry(); });
  }
  function alertWindow() {
    review('list').then(function (rows) {
      rows = rows || [];
      dialog('spr-win', '<div class="spr-winhead">' + iconBtn('back', 'رجوع', 'data-spr-close') + iconBtn('x', 'قفل', 'data-spr-close') + '</div>' +
        '<section class="calm-note wait"><span class="calm-cir">' + svg('tag') + '</span><h3>أصناف <em>بانتظار التسعير</em> (' + rows.length + ')</h3><p style="grid-column:2/4">يلزم اعتمادها ووضع سعر بيع لها.</p>' +
        '<div class="spr-list">' + rows.map(function (r) {
          return '<div class="spr-ln"><div><b>' + esc(r.name) + '</b><small>' + money(r.quantity) + ' ' + esc(r.unit) + (r.by_name ? ' · ' + esc(r.by_name) : '') + ' · ' + esc(day(r.created_at)) + '</small></div><b>' + egp(r.cost) + ' <span class="calm-u">للوحدة</span></b></div>';
        }).join('') + '</div><div class="calm-acts">' + (rows.length ? '<button type="button" class="calm-go" data-spr-price>تسعير الأصناف</button>' : '') + '</div></section>', 'أصناف بانتظار التسعير')
        .addEventListener('click', function (e) { if (e.target.closest('[data-spr-price]')) { this.close(); salePrices(); } });
    }).catch(function (e) { toast(e.message || 'تعذر التحميل', true); });
  }
  function day(v) { var t = new Date(v); return isNaN(t) ? '' : t.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', timeZone: 'Africa/Cairo' }); }

  /* ---------- 3) sale prices ---------- */
  function priceOf(it) { return it.mode === 'fixed' ? unit(it.price) : it.pct === '' ? 0 : it.suggested_price != null && n(it.pct) === n(it.percent) ? n(it.suggested_price) : unit(n(it.cost) * (1 + n(it.pct) / 100)); }
  function boxLike(it) { return n(it.current_price) > 0 && n(it.cost) > n(it.current_price); }
  function warnText(it) {
    var p = priceOf(it), out = [];
    if (p > 0 && p < n(it.cost)) out.push('سعر البيع أقل من سعر الشراء بمقدار <bdi>' + money(n(it.cost) - p) + '</bdi> ج.م');
    if (boxLike(it)) out.push('سعر الشراء أعلى من سعر البيع الحالي: قد يكون سعر الشراء للوحدة الكبيرة (العلبة) وسعر البيع للوحدة الصغيرة (القطعة). راجع عدد القطع في العلبة');
    return out.join(' · ');
  }
  function result(it) {
    var p = priceOf(it);
    return '<div><small>سعر البيع</small><b>' + (p > 0 ? egp(p) : '—') + '</b></div><div><small>الربح في الوحدة</small><b>' + (p > 0 ? egp(r2(p - n(it.cost))) : '—') + '</b></div>' +
      '<div><small>السعر الحالي</small><b>' + (n(it.current_price) > 0 ? egp(it.current_price) : 'لا يوجد') + '</b></div>';
  }
  function itemHtml(it) {
    var fixed = it.mode === 'fixed';
    return '<div class="spr-item" data-spr-item="' + esc(it.id) + '"><div class="spr-id"><div><h4>' + esc(it.name) + '</h4></div><div class="spr-buy"><small>سعر شراء الوحدة (' + esc(it.unit) + ')</small><b>' + egp(it.cost) + '</b>' +
      (n(it.per_big) > 1 ? '<em>العلبة = <bdi>' + money(it.per_big) + '</bdi> ' + esc(it.unit) + '</em>' : '') +
      (r2(it.last_cost) !== r2(it.cost) ? '<em>أعلى سعر شراء · آخر شراء <bdi>' + money(it.last_cost) + '</bdi></em>' : '') + '</div></div>' +
      '<div class="spr-set"><div class="spr-seg" role="group" aria-label="طريقة التسعير"><button type="button" data-spr-mode="percent" aria-pressed="' + !fixed + '">نسبة</button><button type="button" data-spr-mode="fixed" aria-pressed="' + fixed + '">سعر ثابت</button></div>' +
      '<label><span data-spr-label>' + label(it) + '</span><input class="calm-input" inputmode="decimal" data-spr-val value="' + esc(fixed ? it.price : it.pct) + '"></label></div>' +
      '<div class="spr-res" data-spr-res>' + result(it) + '</div><div class="spr-warn" role="alert" data-spr-warn' + (warnText(it) ? '' : ' hidden') + '>' + warnText(it) + '</div>' +
      '<div class="spr-act"><button type="button" class="calm-go" data-spr-approve>اعتماد السعر</button></div></div>';
  }
  function label(it) { return it.mode === 'fixed' ? 'سعر البيع (ج.م)' : it.percent != null && n(it.pct) === n(it.percent) ? (it.dental ? 'نسبة الأسنان %' : 'النسبة المقترحة %') : 'نسبة الربح %'; }
  function salePrices() {
    var rows = [];
    var el = dialog('spr-full', head('سعر البيع', 'جارٍ التحميل…') + '<section class="calm-card" data-spr-box></section>', 'سعر البيع');
    var box = el.querySelector('[data-spr-box]');
    function row(node) { var id = node.closest('[data-spr-item]').getAttribute('data-spr-item'); return rows.filter(function (r) { return r.id === id; })[0]; }
    function ready() { return rows.filter(function (r) { return r.suggested_price != null && !boxLike(r); }); }
    function draw() {
      el.querySelector('[data-spr-sub]').textContent = rows.length + ' بانتظار التسعير';
      box.innerHTML = rows.length ? rows.map(itemHtml).join('') + (ready().length ? '<div class="spr-all"><button type="button" class="calm-btn primary spr-wide" data-spr-allbtn>اعتماد الكل بالسعر المقترح</button></div>' : '')
        : '<div class="calm-empty"><b>لا توجد أصناف بانتظار التسعير</b></div>';
    }
    function load() {
      return review('list').then(function (list) {
        rows = (list || []).map(function (r) { r.mode = 'percent'; r.pct = r.percent == null ? '' : String(Number(r.percent)); r.price = n(r.current_price) > 0 ? String(Number(r.current_price)) : ''; return r; });
        draw();
      }).catch(function (e) { box.innerHTML = '<div class="calm-empty"><b>تعذر تحميل الأصناف</b>' + esc(e.message || '') + '<br><button type="button" class="calm-go" data-spr-retry>إعادة المحاولة</button></div>'; });
    }
    function send(items) {
      el.querySelectorAll('[data-spr-approve],[data-spr-allbtn]').forEach(function (b) { b.disabled = true; });
      review('approve', { items: items }).then(function (r) { toast('تم اعتماد ' + n(r && r.approved) + ' من الأسعار'); }, function (e) { toast(e.message || 'تعذر الاعتماد', true); })
        .then(load).then(refresh);
    }
    function payload(it, mode, value) { var o = { id: it.id, mode: mode, cost: it.cost }; o[mode === 'fixed' ? 'price' : 'percent'] = value; return o; }
    box.addEventListener('input', function (e) {
      if (!e.target.hasAttribute('data-spr-val')) return;
      var it = row(e.target), node = e.target.closest('[data-spr-item]'), v = e.target.value.trim();
      if (it.mode === 'fixed') it.price = v; else it.pct = v;
      node.querySelector('[data-spr-res]').innerHTML = result(it);
      node.querySelector('[data-spr-label]').textContent = label(it);
      var wn = node.querySelector('[data-spr-warn]'); wn.innerHTML = warnText(it); wn.hidden = !wn.innerHTML;
    });
    box.addEventListener('click', function (e) {
      var t = e.target.closest('button'); if (!t) return;
      if (t.hasAttribute('data-spr-retry')) return load();
      if (t.hasAttribute('data-spr-allbtn')) {
        var list = ready(), left = rows.length - list.length;
        return ask('اعتماد ' + list.length + ' من الأسعار', '<div>' + list.map(function (r) { return '<div class="spr-ln"><div>' + esc(r.name) + '</div><b>' + egp(r.suggested_price) + '</b></div>'; }).join('') + '</div>' +
          (left ? '<p>' + left + ' من الأصناف تحتاج مراجعة منفردة وتظل في الانتظار.</p>' : ''), 'تأكيد الاعتماد',
          function () { send(list.map(function (r) { return payload(r, 'percent', Number(r.percent)); })); });
      }
      var it = row(t);
      if (t.hasAttribute('data-spr-mode')) { it.mode = t.getAttribute('data-spr-mode'); t.closest('[data-spr-item]').outerHTML = itemHtml(it); return; }
      if (t.hasAttribute('data-spr-approve')) {
        var value = it.mode === 'fixed' ? it.price : it.pct;
        if (value === '' || !(Number(value) >= 0) || !(priceOf(it) > 0)) return toast(it.mode === 'fixed' ? 'اكتب سعر البيع' : 'اكتب نسبة الربح', true);
        var go = function () { send([payload(it, it.mode, Number(value))]); };
        if (warnText(it)) return ask('تنبيه', '<p><b>' + esc(it.name) + '</b></p><p class="spr-warn">' + warnText(it) + '</p><div class="spr-ln"><div>سعر البيع</div><b>' + egp(priceOf(it)) + '</b></div>', 'اعتماد رغم التنبيه', go);
        go();
      }
    });
    load();
  }

  /* ---------- 1) purchase price ---------- */
  function paintEntry() {
    var old = d.querySelector('[data-inv-direct-invoice]');
    if (!available || !old || old.parentNode.querySelector('[data-spr-purchase]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'btn'; b.setAttribute('data-spr-purchase', ''); b.textContent = 'تسجيل سعر الشراء';
    b.onclick = purchase; old.parentNode.insertBefore(b, old);
  }
  function purchase() {
    var st = { ctx: null, prices: {}, unit: 'box', token: uuid(), busy: false };
    var el = dialog('spr-full', head('تسجيل سعر الشراء', 'استلام بضاعة · ' + day(new Date())) + '<div data-spr-body><div class="calm-card calm-empty">جارٍ التحميل…</div></div>', 'تسجيل سعر الشراء');
    var body = el.querySelector('[data-spr-body]');
    function f(name) { return body.querySelector('[name="' + name + '"]'); }
    function item() { var v = f('item').value.trim(); return st.ctx.items.filter(function (i) { return i.name === v; })[0]; }
    function figures() {
      var it = item(), box = st.unit === 'box', per = box ? n(f('per').value) : 1, boxes = n(f('boxes').value), price = n(f('price').value);
      var upp = it ? n(it.units_per_pack) || 1 : 1, pack = per > 0 ? r2(price / per * upp) : 0, qty = Math.round(boxes * per * 1000) / 1000;
      return { it: it, box: box, per: per, boxes: boxes, price: price, piece: per > 0 ? price / per : 0, qty: qty, pack: pack, total: r2(boxes * price), recorded: r2(qty * pack / upp), upp: upp };
    }
    /* the store counts this item in the big unit itself: splitting it here would multiply the stock */
    function bigStock(g) { return !!g.it && g.box && g.per > 1 && /علبة|عبوة|كرتونة/.test(g.it.unit); }
    function sync() {
      var g = figures(), name = g.it ? g.it.unit : 'قطعة', p = g.it && st.prices[g.it.id];
      body.querySelector('[data-spr-per]').hidden = !g.box;
      body.querySelector('[data-spr-boxes]').textContent = g.box ? 'عدد العلب' : 'العدد (' + name + ')';
      body.querySelector('[data-spr-pricelabel]').textContent = g.box ? 'سعر شراء العلبة الواحدة (ج.م)' : 'سعر شراء الوحدة (' + name + ') بالجنيه';
      body.querySelector('[data-spr-lots]').hidden = !(g.it && g.it.track_lots);
      body.querySelector('[data-spr-piece]').innerHTML = g.piece > 0 ? '<bdi>' + money(g.piece) + '</bdi>' : '—';
      body.querySelector('[data-spr-piecelabel]').textContent = 'تكلفة الوحدة الواحدة (' + name + ')';
      body.querySelector('[data-spr-sum]').innerHTML = g.total > 0 ? (g.box ? '<bdi>' + money(g.price) + '</bdi> ج.م ÷ <bdi>' + money(g.per) + '</bdi><br>' : '') + 'الإجمالي: <bdi>' + money(g.recorded) + '</bdi> ج.م · <bdi>' + money(g.qty) + '</bdi> ' + esc(name) : '';
      var warn = [];
      if (p && n(p.sale_price) > 0 && g.piece > n(p.sale_price)) warn.push('تكلفة الوحدة أعلى من سعر البيع الحالي (' + money(p.sale_price) + ' ج.م): قد يكون سعر الشراء للوحدة الكبيرة (العلبة) وسعر البيع للوحدة الصغيرة (القطعة). اختر «علبة» واكتب عدد القطع فيها.');
      if (bigStock(g)) warn.push('وحدة هذا الصنف في المخزن «' + g.it.unit + '»، وهي الوحدة الكبيرة. صحّح وحدة الصنف إلى الوحدة الصغيرة أولًا.');
      if (g.total > 0 && g.recorded !== g.total) warn.push('الإجمالي المسجل يختلف عن إجمالي الفاتورة (' + money(g.total) + ' ج.م) بسبب التقريب.');
      if (g.it && g.box && g.per > 0 && g.upp > 1 && g.per !== g.upp) warn.push('العبوة المسجلة للصنف فيها ' + money(g.upp) + '. تأكد من العدد.');
      var w0 = body.querySelector('[data-spr-pwarn]'); w0.textContent = warn.join(' '); w0.hidden = !warn.length;
    }
    function form() {
      var c = st.ctx;
      function opts(list) { return list.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join(''); }
      body.innerHTML = '<div class="spr-cols"><div><section class="calm-card spr-card">' +
        '<label>الصنف<input class="calm-input" name="item" list="spr-items" autocomplete="off" placeholder="ابحث باسم الصنف"><datalist id="spr-items">' + c.items.map(function (i) { return '<option value="' + esc(i.name) + '">'; }).join('') + '</datalist></label>' +
        '<div class="spr-fld">وحدة الشراء<div class="spr-seg" role="group" aria-label="وحدة الشراء"><button type="button" data-spr-unit="box" aria-pressed="true">علبة</button><button type="button" data-spr-unit="piece" aria-pressed="false">قطعة</button></div></div>' +
        '<div class="spr-two"><label data-spr-per>عدد القطع في العلبة<input class="calm-input" name="per" inputmode="numeric"></label><label><span data-spr-boxes></span><input class="calm-input" name="boxes" inputmode="numeric"></label></div>' +
        '<label><span data-spr-pricelabel></span><input class="calm-input" name="price" inputmode="decimal"></label>' +
        '<div class="spr-two" data-spr-lots hidden><label>رقم التشغيلة (إن وجد)<input class="calm-input" name="lot"></label><label>تاريخ الانتهاء<input class="calm-input" type="date" name="expiry"></label></div></section>' +
        '<section class="calm-card spr-card"><label>المورد<select class="calm-input" name="supplier"><option value="">اختر المورد</option>' + opts(c.suppliers) + '</select></label>' +
        '<div class="spr-two"><label>رقم فاتورة المورد<input class="calm-input" name="reference" maxlength="120"></label><label>تاريخ فاتورة الشراء<input class="calm-input" type="date" name="date" value="' + today() + '" max="' + today() + '"></label></div>' +
        '<label>المخزن المستلم للبضاعة<select class="calm-input" name="location">' + opts(c.locations) + '</select></label></section></div>' +
        '<div><section class="calm-card spr-card spr-cost" style="gap:0"><small data-spr-piecelabel></small><b><span data-spr-piece></span> <span class="calm-u">ج.م</span></b><p data-spr-sum></p><p class="spr-warn" role="alert" data-spr-pwarn hidden></p></section>' +
        '<button type="button" class="calm-btn primary spr-wide" data-spr-save>حفظ وإرسال للتسعير</button><p class="spr-hint">يزيد رصيد المخزن ويُسجَّل المبلغ على حساب المورد. يحدد المدير المالي سعر البيع.</p></div></div>';
      sync();
    }
    function save(button) {
      var g = figures(), lot = f('lot').value.trim(), expiry = f('expiry').value || null;
      if (!g.it) return toast('اختر الصنف من القائمة', true);
      if (!(g.per > 0)) return toast('اكتب عدد القطع في العلبة', true);
      if (!(g.boxes > 0)) return toast('اكتب العدد', true);
      if (bigStock(g)) return toast('صحّح وحدة الصنف في المخزن إلى الوحدة الصغيرة أولًا', true);
      if (!(g.price > 0) || !(g.pack > 0)) return toast('اكتب سعر الشراء', true);
      if (!f('supplier').value) return toast('اختر المورد', true);
      if (f('reference').value.trim().length < 2) return toast('اكتب رقم فاتورة المورد', true);
      if (g.it.track_lots && !expiry) return toast('اكتب تاريخ الانتهاء', true);
      st.busy = true; button.disabled = true;
      rpc('inventory_direct_invoice', { p_action: 'save', p_payload: { supplier_id: f('supplier').value, location_id: f('location').value, reference: f('reference').value.trim(), invoice_date: f('date').value, document_url: '', token: st.token,
        lines: [{ item_id: g.it.id, quantity: g.qty, package_cost: g.pack, lot_number: lot, lot_code_missing: !!g.it.track_lots && !lot, expiry_date: expiry }] } })
        .then(function () {
          /* how many small units the box holds, kept with the waiting item (nothing to keep for a medicine) */
          return g.box ? review('pack', { item_id: g.it.id, per_big: g.per }).catch(function () { toast('لم يُسجَّل عدد القطع في العلبة', true); }) : null;
        })
        .then(function () {
          var kind = (st.prices[g.it.id] || {}).pricing_kind;
          toast(kind === 'medicine' || kind === 'shortage' ? 'تم الحفظ. الدواء لا يحتاج إلى اعتماد سعر.' : 'تم الحفظ وإرسال الصنف للتسعير');
          st.busy = false; st.token = uuid(); form(); refresh();
        }, function (e) { st.busy = false; button.disabled = false; toast(e.message || 'تعذر الحفظ', true); });
    }
    body.addEventListener('input', sync);
    body.addEventListener('change', function (e) {
      if (e.target.name === 'item') { var it = item(); if (it && st.unit === 'box') f('per').value = n(it.units_per_pack) > 1 ? Number(it.units_per_pack) : ''; }
      sync();
    });
    body.addEventListener('click', function (e) {
      var t = e.target.closest('button'); if (!t) return;
      if (t.hasAttribute('data-spr-unit')) { st.unit = t.getAttribute('data-spr-unit'); body.querySelectorAll('[data-spr-unit]').forEach(function (b) { b.setAttribute('aria-pressed', String(b === t)); }); sync(); }
      if (t.hasAttribute('data-spr-save') && !st.busy) save(t);
    });
    Promise.all([rpc('inventory_direct_invoice', { p_action: 'context', p_payload: {} }), rpc('inventory_pricing_list')]).then(function (r) {
      st.ctx = r[0]; (r[1] || []).forEach(function (p) { st.prices[p.id] = p; }); form();
    }).catch(function (e) { body.innerHTML = '<div class="calm-card calm-empty"><b>تعذر فتح الشاشة</b>' + esc(e.message || '') + '</div>'; });
  }

  function tick() {
    var a = me(); if (!a) return;
    if (who !== a.id) { who = a.id; count = 0; at = 0; available = null; }
    if (Date.now() - at > 60000) refresh(); else { paintBar(); paintEntry(); }
  }
  w.SSMPDSupplyPrices = { tick: tick, alert: alertWindow, salePrices: salePrices, purchase: purchase };
  tick();
})(window, document);
