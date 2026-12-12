/* SSMPD — «تنبيه الباكج في الحجز» (owner 2026-12-12: «موضوع الجلسات والباكجات المفروض يبقى واضح عند الموظف بتاع الريسبشن. لو هو بيحجز
   خدمة والمريض اصلا ليه … باكج على نفس الخدمة، طب ما يوضح له. احنا ليه بنعتمد على ذاكرة الموظف واحنا عندنا داتابيز قد الدنيا؟»; sample
   approved «تمام كده»). Case: باكج ليزر كانديلا 5000 نبضة (2,200) was booked as the single session (3,000) and the price showed up at
   collection.
   In «حجز موعد» / «تعديل الحجز», right under «الخدمة» (step 3 of the booking wizard, and in «حجز سريع»), once the patient and the
   service are chosen and the booking is NOT already from a package:
     1. the patient has an ACTIVE, not expired package whose remaining visits include the SAME service (same code — owner 110) →
        green box «المريض ده عنده باكج فيه الخدمة دي» + «احجز من الباكج» (picks that package and its visit, exactly as picking it by
        hand in «الباكج إن وجد» — owner 117) / «احجز جلسة منفصلة» (hides the box for this patient + service).
     2. otherwise (new bookings only) a package that can be sold today is made of this service only and costs less per session than
        the service's own price → amber box «الخدمة دي ليها باكج أرخص» + «تعاقد باكج» (closes the booking and opens the usual
        «تعاقد باكج» form with the patient and the package already chosen) / «كمّل بالسعر العادي» (hides the box).
     3. the booking is already from a package → the box says so («الحجز ده من الباكج»), no buttons.
   Front end only, from the reception snapshot already on the page (data.packages / data.templates / data.services): no new RPC, no
   database change, nothing is saved by the box. Roles that see no prices never get box 2. Latin digits (CLAUDE rule 8).
   Hook: SSMPDPackageHint.enhance(form, {data, appointment, sell(patientId, templateId)}) — reception-workspace.js bookModal. */
(function (w) {
  'use strict';
  var d = w.document, CSS_ID = 'rph-css';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 }) + ' ج'; }
  function cairoDate() {
    try { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
    catch (_) { return new Date().toISOString().slice(0, 10); }
  }
  function day(v) { return v ? String(v).slice(0, 10) : ''; }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function lineCode(l) { var s = l && (l.snapshot || l.service_snapshot); return s && s.code ? String(s.code) : ''; }
  function css() {
    if (d.getElementById(CSS_ID)) return;
    var s = d.createElement('style'); s.id = CSS_ID;
    s.textContent = '.rph{grid-column:1/-1;border:1px solid var(--c-positive);background:var(--c-positive-tint);border-radius:12px;padding:10px 12px;margin:4px 0;color:var(--c-dark)}' +
      '.rph[data-rph-kind="cheaper"]{border-color:var(--c-alert);background:var(--c-late-s)}' +
      '.rph b{display:block;font-size:14px;margin-bottom:2px}.rph p{margin:0 0 8px;font-size:13px;line-height:1.6}' +
      '.rph .rph-actions{display:flex;gap:8px;flex-wrap:wrap}.rph .rph-actions button{min-height:36px}';
    (d.head || d.documentElement).appendChild(s);
  }
  /* the patient's own active packages that still have a session of this service */
  function ownPackages(data, patientId, service, today) {
    return (data.packages || []).filter(function (p) {
      return p && p.patient_id === patientId && p.status === 'active' && !(p.expires_on && day(p.expires_on) < today);
    }).map(function (p) {
      var left = 0, visit = null;
      (p.lines || []).forEach(function (l) {
        if (lineCode(l) !== String(service.code)) return;
        var r = num(l.quantity) - num(l.used);
        if (r > 0) { left += r; if (visit == null) visit = l.visit_no; }
      });
      return left > 0 ? { pkg: p, left: left, visit: visit } : null;
    }).filter(Boolean);
  }
  /* the cheapest package that can be sold today, made of this service only, cheaper per session than the single session */
  function cheaperTemplate(data, service, today) {
    var base = num(service.price);
    if (!(base > 0)) return null;
    var best = null;
    (data.templates || []).forEach(function (t) {
      if (!t || t.active === false || t.variable_visits || t.price == null) return;
      if (t.sell_from && day(t.sell_from) > today) return;
      if (t.sell_until && day(t.sell_until) < today) return;
      var lines = t.lines || [], qty = 0;
      if (!lines.length) return;
      var same = lines.every(function (l) { return l && (l.service_id === service.id || (lineCode(l) && lineCode(l) === String(service.code))); });
      if (!same) return;
      lines.forEach(function (l) { qty += num(l.quantity) || 1; });
      var unit = num(t.price) / (qty || 1);
      if (unit < base && (!best || unit < best.unit)) best = { tpl: t, unit: unit, qty: qty };
    });
    return best;
  }
  function enhance(form, ctx) {
    if (!form || !form.elements || !form.elements.service_id || !form.elements.patient_id || form.querySelector('[data-rph]')) return null;
    ctx = ctx || {}; var data = ctx.data || {}, appointment = ctx.appointment || null, dismissed = {};
    css();
    var box = d.createElement('div'); box.className = 'rph'; box.setAttribute('data-rph', ''); box.setAttribute('role', 'status'); box.hidden = true;
    var sel = form.elements.service_id, anchor = sel.closest('.rx-combo-field') || sel.closest('label') || sel;
    if (anchor.parentNode) anchor.parentNode.insertBefore(box, anchor.nextSibling); else form.appendChild(box);
    var current = null;
    function service() { var id = sel.value; return id ? (data.services || []).find(function (s) { return s.id === id; }) || null : null; }
    function hide() { box.hidden = true; box.innerHTML = ''; box.removeAttribute('data-rph-kind'); current = null; }
    function render() {
      var pid = form.elements.patient_id.value, s = service(), pk = form.elements.package_id;
      if (!pid || !s) return hide();
      if (pk && pk.value) {
        var from = (data.packages || []).find(function (p) { return p && p.id === pk.value; });
        if (!from) return hide();
        current = null; box.setAttribute('data-rph-kind', 'from');
        box.innerHTML = '<b>الحجز ده من الباكج</b><p>«' + esc(from.name) + '»' + (form.elements.package_visit_no && form.elements.package_visit_no.value ? ' · زيارة رقم ' + esc(form.elements.package_visit_no.value) : '') + ' — الجلسة بتتخصم من الباكج ومش بتتحاسب بسعر الخدمة.</p>';
        box.hidden = false; return;
      }
      var today = cairoDate(), key = pid + '|' + s.id;
      var own = ownPackages(data, pid, s, today);
      if (own.length) {
        var o = own[0];
        if (dismissed[key + '|own']) return hide();
        current = { kind: 'own', key: key + '|own', pkg: o.pkg, visit: o.visit, service: s };
        box.setAttribute('data-rph-kind', 'own');
        box.innerHTML = '<b>المريض ده عنده باكج فيه الخدمة دي</b><p>«' + esc(o.pkg.name) + '» · فاضل له ' + o.left + ' ' + (o.left === 1 ? 'جلسة' : 'جلسات') +
          (o.pkg.expires_on ? ' · صالح لحد ' + esc(day(o.pkg.expires_on)) : '') + '. لو حجزت جلسة منفصلة هتتحاسب بسعر الخدمة العادي.</p>' +
          '<div class="rph-actions"><button type="button" class="primary" data-rph-use>احجز من الباكج</button><button type="button" class="ghost" data-rph-skip>احجز جلسة منفصلة</button></div>';
        box.hidden = false; return;
      }
      if (appointment || dismissed[key + '|cheaper'] || typeof ctx.sell !== 'function') return hide();
      var c = cheaperTemplate(data, s, today);
      if (!c) return hide();
      current = { kind: 'cheaper', key: key + '|cheaper', tpl: c.tpl, service: s };
      box.setAttribute('data-rph-kind', 'cheaper');
      box.innerHTML = '<b>الخدمة دي ليها باكج أرخص</b><p>«' + esc(c.tpl.name) + '» بـ' + money(c.tpl.price) + (c.qty > 1 ? ' (' + c.qty + ' جلسات)' : '') +
        '، والجلسة العادية بـ' + money(s.price) + '. لو المريض عايز سعر الباكج، اعمله «تعاقد باكج» الأول وبعدين احجز منه.</p>' +
        '<div class="rph-actions"><button type="button" class="primary" data-rph-sell>تعاقد باكج</button><button type="button" class="ghost" data-rph-skip>كمّل بالسعر العادي</button></div>';
      box.hidden = false;
    }
    function fire(el) { if (el) el.dispatchEvent(new Event('change', { bubbles: true })); }
    function useOwn(c) {
      var pk = form.elements.package_id, vn = form.elements.package_visit_no;
      if (!pk) return;
      if (!Array.prototype.some.call(pk.options || [], function (o) { return o.value === c.pkg.id; })) {
        var o = d.createElement('option'); o.value = c.pkg.id; o.textContent = c.pkg.name; pk.appendChild(o);
      }
      pk.value = c.pkg.id; fire(pk);
      if (vn && c.visit != null) { vn.value = String(c.visit); fire(vn); }
      if (sel.value !== c.service.id) { sel.value = c.service.id; fire(sel); }
      /* booking wizard: the «باكج» payer tile shows the package fields (owner 123) */
      var tile = form.querySelector('[data-bw-pkg]');
      if (tile && !tile.classList.contains('is-on')) tile.click();
      var adv = pk.closest('details'); if (adv && !tile) adv.open = true;
      render();
    }
    box.addEventListener('click', function (e) {
      var b = e.target.closest && e.target.closest('button'); if (!b || !current) return;
      var c = current;
      if (b.hasAttribute('data-rph-skip')) { dismissed[c.key] = 1; hide(); return; }
      if (b.hasAttribute('data-rph-use') && c.kind === 'own') { useOwn(c); return; }
      if (b.hasAttribute('data-rph-sell') && c.kind === 'cheaper') { ctx.sell(form.elements.patient_id.value, c.tpl.id); }
    });
    ['patient_id', 'service_id', 'package_id', 'package_visit_no'].forEach(function (n) {
      var el = form.elements[n]; if (el && el.addEventListener) { el.addEventListener('change', function () { setTimeout(render, 0); }); el.addEventListener('input', function () { setTimeout(render, 0); }); }
    });
    form.addEventListener('change', function () { setTimeout(render, 0); });
    render();
    return { render: render, box: box };
  }
  /* «تعاقد باكج» from the box: the booking window closes, the usual package-sale form opens with the patient and the package picked */
  function prefillSale(patientId, templateId) {
    var tries = 0;
    (function go() {
      var f = d.querySelector('.rx-modal form'), t = f && f.elements.template_id, p = f && f.elements.patient_id;
      if (!t) { if (++tries < 20) setTimeout(go, 50); return; }
      if (p && patientId) {
        if (!Array.prototype.some.call(p.options || [], function (o) { return o.value === patientId; })) { /* patient not in the loaded list: leave it to the user */ }
        else { p.value = patientId; p.dispatchEvent(new Event('change', { bubbles: true })); }
      }
      if (Array.prototype.some.call(t.options || [], function (o) { return o.value === templateId; })) { t.value = templateId; t.dispatchEvent(new Event('change', { bubbles: true })); }
    })();
  }
  w.SSMPDPackageHint = { enhance: enhance, prefillSale: prefillSale, _ownPackages: ownPackages, _cheaperTemplate: cheaperTemplate };
})(window);
