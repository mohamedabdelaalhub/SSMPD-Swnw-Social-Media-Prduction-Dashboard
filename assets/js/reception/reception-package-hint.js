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
   Laser PULSES (owner 2026-12-24 «أيوه، جهّز التنبيه جنب الخدمة أم 800»): «جلسة ليزر … كانديلا (1000 نبضة)» and the package «1000 نبضة»
   are two different services — the package line is the per-pulse service × 1000 — so the same-code rule never saw it. A session service
   that names a laser device and N pulses matches a package made ONLY of that device's per-pulse service with a total of exactly N
   (per-pulse services = the server's list, SSMPDQtyCap; prices always from the data). The patient's own pulse package of that device
   gives the green box and «احجز من الباكج» picks the package's per-pulse service.
   What the patient would really pay: an offer the service can take on that day (clinic_reception_offers_for) counts. When it makes the
   session as cheap as the package, or when the offers can't be read, there is no amber box. Contract / insurance / union patients: no
   amber box.
   Hooks: SSMPDPackageHint.enhance(form, {data, appointment, sell(patientId, templateId)}) — reception-workspace.js bookModal;
   SSMPDPackageHint.visit(root, c, {visit | appointment}) + .linked(root, c, result, serviceId) — «إضافة خدمة» / «غيّر الخدمة» on an open
   visit (reception-services.js) and «ضيف خدمة» (today-operations-service-request-v3.js). There «احجز من الباكج» only marks the choice; after
   «حفظ» the added service is attached with the EXISTING 'order_use_package'. */
(function (w) {
  'use strict';
  var d = w.document, CSS_ID = 'rph-css';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n){return window.SSMPDMoney.format(n,{unit:'ج.م'});}
  function cairoDate() {
    try { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
    catch (_) { return new Date().toISOString().slice(0, 10); }
  }
  function day(v) { return v ? String(v).slice(0, 10) : ''; }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function count(n) { return num(n).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function lineCode(l) { var s = l && (l.snapshot || l.service_snapshot); return s && s.code ? String(s.code) : ''; }
  /* ---- laser pulses ---- */
  var DEVICES = [['candela', /كاند[يى]?لا|candela/], ['diode', /دا?يود|diode/], ['alex', /[اأ]?ل[يى]?كس|alex/], ['yag', /ياج|yag/]];
  var PLAIN = /^(سعر|ال)?(نبض[هة]|نبضات|واحد[هة]|واحد|جلس[هة]|جلسات|ليزر|جهاز|ل|من|علي|laser|pulse|shot|price)$/;
  function plain(v) {
    return String(v == null ? '' : v).toLowerCase().replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); })
      .replace(/[\u064b-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ى/g, 'ي').replace(/(\d)[,٬،](?=\d{3}(?!\d))/g, '$1');
  }
  function known(name) { var t = plain(name); return DEVICES.filter(function (x) { return x[1].test(t); }).map(function (x) { return x[0]; }); }
  function words(name) { return plain(name).split(/[^a-z\u0621-\u064a]+/).filter(function (x) { return x && !PLAIN.test(x); }); }
  /* the number of pulses a service name says («( 1000نبضة)», «5,000 نبضة»); two different numbers = we can't tell */
  function namedPulses(name) {
    var t = plain(name), out = [], m, re = /(\d+)\s*نبض|نبض[\u0621-\u064a]*\s*(\d+)(?!\s*نبض)/g;
    while ((m = re.exec(t))) { var n = Number(m[1] || m[2]); if (out.indexOf(n) < 0) out.push(n); }
    return out.length === 1 && out[0] > 1 ? out[0] : 0;
  }
  /* is this service a session of the device of that per-pulse service? One device each, the same one. */
  function sameDevice(service, pulseName) {
    var a = known(service.name), b = known(pulseName);
    if (a.length || b.length) return a.length === 1 && b.length === 1 && a[0] === b[0];
    var has = words(service.name), want = words(pulseName);   /* a device we have no name for: every word of it must be there */
    return want.length > 0 && want.every(function (x) { return has.indexOf(x) >= 0; });
  }
  function findService(data, l) {
    var list = data.services || [], code = lineCode(l);
    return list.find(function (s) { return s.id === l.service_id; }) || (code && list.find(function (s) { return String(s.code) === code && s.active !== false; })) || null;
  }
  function codeOf(data, l) { var s = lineCode(l) ? null : findService(data, l); return lineCode(l) || (s && String(s.code)) || ''; }
  function nameOf(data, l) { var s = l.snapshot || l.service_snapshot, f; if (s && s.name) return s.name; f = findService(data, l); return f ? f.name : ''; }
  function isPulse(codes, code) { return !!code && (codes || []).indexOf(code) >= 0; }
  /* a line of pulses this session service can take */
  function pulseLine(data, l, service, codes) {
    return isPulse(codes, codeOf(data, l)) && !isPulse(codes, String(service.code)) && namedPulses(service.name) > 0 && sameDevice(service, nameOf(data, l));
  }
  function css() {
    if (d.getElementById(CSS_ID)) return;
    var s = d.createElement('style'); s.id = CSS_ID;
    s.textContent = '.rph{grid-column:1/-1;border:1px solid var(--c-positive);background:var(--c-positive-tint);border-radius:12px;padding:10px 12px;margin:4px 0;color:var(--c-dark)}' +
      '.rx-form .rph[data-rph]{color:var(--c-dark)}' + /* the form paints every role=status red */
      '.rph[data-rph-kind="cheaper"]{border-color:var(--c-alert);background:var(--c-late-s)}' +
      '.rph b{display:block;font-size:14px;margin-bottom:2px}.rph p{margin:0 0 8px;font-size:13px;line-height:1.6}' +
      '.rph .rph-actions{display:flex;gap:8px;flex-wrap:wrap}.rph .rph-actions button{min-height:36px}';
    (d.head || d.documentElement).appendChild(s);
  }
  /* the patient's own active packages that still have a session of this service */
  function ownPackages(data, patientId, service, today, codes) {
    return (data.packages || []).filter(function (p) {
      return p && p.patient_id === patientId && p.status === 'active' && !(p.expires_on && day(p.expires_on) < today);
    }).map(function (p) {
      var left = 0, first = null, pulses = false;
      function add(l) { var r = num(l.quantity) - num(l.used); if (r > 0) { left += r; if (!first) first = l; } }
      (p.lines || []).forEach(function (l) { if (lineCode(l) === String(service.code)) add(l); });
      pulses = isPulse(codes, String(service.code));
      if (!first) { (p.lines || []).forEach(function (l) { if (pulseLine(data, l, service, codes)) add(l); }); pulses = !!first; }
      return first ? { pkg: p, left: left, visit: first.visit_no, line: first, pulses: pulses } : null;
    }).filter(Boolean);
  }
  /* the cheapest package that can be sold today, made of this service only, cheaper per session than the single session */
  function cheaperTemplate(data, service, today, codes) {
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
      lines.forEach(function (l) { qty += num(l && l.quantity) || 1; });
      var whole = !same && lines.every(function (l) { return l && codeOf(data, l) === codeOf(data, lines[0]) && pulseLine(data, l, service, codes); }) &&
        qty === namedPulses(service.name);
      if (!same && !whole) return;
      /* `unit` = what one booking of this service costs through the package: the whole package when it IS the N pulses of the session */
      var unit = whole ? num(t.price) : num(t.price) / (qty || 1);
      if (unit > 0 && unit < base && (!best || unit < best.unit)) best = { tpl: t, unit: unit, qty: qty, whole: whole, pulses: whole || isPulse(codes, String(service.code)) };
    });
    return best;
  }
  /* the lowest price of ONE unit with an offer this service can take; Infinity = no offer; null = could not be read */
  function bestOffer(args) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c || typeof c.rpc !== 'function') return Promise.resolve(null);
    return Promise.resolve(c.rpc('clinic_reception_offers_for', args)).then(function (r) {
      if (r && r.error) return /does not exist|could not find the function|schema cache/i.test(String(r.error.message || '')) ? Infinity : null;
      return ((r && r.data && r.data.offers) || []).reduce(function (m, o) { var n = o.unit_net != null ? o.unit_net : o.net; return n == null ? m : Math.min(m, num(n)); }, Infinity);
    }).catch(function () { return null; });
  }
  function enhance(form, ctx) {
    ctx = ctx || {};
    if (!form || !form.elements || !form.elements.service_id || !(form.elements.patient_id || ctx.patientId) || form.querySelector('[data-rph]')) return null;
    var data = ctx.data || {}, appointment = ctx.appointment || null, dismissed = {}, inVisit = !!ctx.visit;
    var ws = ctx.workspace || (data.workspace && data.workspace.id) || null, codes = [], offers = {}, picked = null;
    function patientId() { return form.elements.patient_id ? form.elements.patient_id.value : ctx.patientId; }
    /* contract / insurance / union: their own price list — a cash package is not «أرخص» for them */
    function entity() { var pk = form.getAttribute('data-payer') || (ctx.payer || ''); return !!pk && pk !== 'cash' && pk !== 'none'; }
    function value(n) { var el = form.elements[n]; return (el && el.value) || ''; }
    css();
    var box = d.createElement('div'); box.className = 'rph'; box.setAttribute('data-rph', ''); box.setAttribute('role', 'status'); box.hidden = true;
    var sel = form.elements.service_id, anchor = sel.closest('.rx-combo-field') || sel.closest('label') || sel;
    if (anchor.parentNode) anchor.parentNode.insertBefore(box, anchor.nextSibling); else form.appendChild(box);
    var current = null;
    function service() { var id = sel.value; return id ? (data.services || []).find(function (s) { return s.id === id; }) || null : null; }
    function hide() { box.hidden = true; box.innerHTML = ''; box.removeAttribute('data-rph-kind'); current = null; }
    function render() {
      var pid = patientId(), s = service(), pk = form.elements.package_id;
      if (!pid || !s) return hide();
      if (pk && pk.value) {
        var from = (data.packages || []).find(function (p) { return p && p.id === pk.value; });
        if (!from) return hide();
        current = null; box.setAttribute('data-rph-kind', 'from');
        box.innerHTML = '<b>الحجز ده من الباكج</b><p>«' + esc(from.name) + '»' + (form.elements.package_visit_no && form.elements.package_visit_no.value ? ' · زيارة رقم ' + esc(form.elements.package_visit_no.value) : '') + ' — ' + (isPulse(codes, String(s.code)) ? 'النبضات' : 'الجلسة') + ' بتتخصم من الباكج ومش بتتحاسب بسعر الخدمة.</p>';
        box.hidden = false; return;
      }
      if (picked && picked.service !== s.id) unpick();
      if (picked) {
        current = { kind: 'picked' }; box.setAttribute('data-rph-kind', 'from');
        box.innerHTML = '<b>هتتخصم من الباكج</b><p>«' + esc(picked.pkg.name) + '» — لما تدوس «حفظ» الخدمة بتتضاف وبتتخصم من الباكج، ومش بتتحاسب بسعر الخدمة.</p>' +
          '<div class="rph-actions"><button type="button" class="btn ghost" data-rph-undo>رجوع</button></div>';
        box.hidden = false; return;
      }
      var today = cairoDate(), key = pid + '|' + s.id;
      var own = inVisit && entity() ? [] : ownPackages(data, pid, s, today, codes).filter(usable);
      if (own.length) {
        var o = own[0];
        if (dismissed[key + '|own']) return hide();
        current = { kind: 'own', key: key + '|own', pkg: o.pkg, visit: o.visit, line: o.line, service: target(o.line, s) };
        box.setAttribute('data-rph-kind', 'own');
        box.innerHTML = '<b>المريض ده عنده باكج فيه الخدمة دي</b><p>«' + esc(o.pkg.name) + '» · فاضل له ' + count(o.left) + ' ' + (o.pulses ? 'نبضة' : o.left === 1 ? 'جلسة' : 'جلسات') +
          (o.pkg.expires_on ? ' · صالح لحد ' + esc(day(o.pkg.expires_on)) : '') + '. لو ' + (inVisit ? 'ضفت' : 'حجزت') + ' جلسة منفصلة هتتحاسب بسعر الخدمة العادي.</p>' +
          '<div class="rph-actions"><button type="button" class="btn btn-primary primary" data-rph-use>احجز من الباكج</button><button type="button" class="btn ghost" data-rph-skip>' + (inVisit ? 'ضيف جلسة منفصلة' : 'احجز جلسة منفصلة') + '</button></div>';
        box.hidden = false; return;
      }
      if (appointment || dismissed[key + '|cheaper'] || typeof ctx.sell !== 'function' || data.money_hidden === true || entity()) return hide();
      var c = cheaperTemplate(data, s, today, codes);
      if (!c) return hide();
      var pays = offerPrice(pid, s, today);
      if (pays == null || !(c.unit < pays)) return hide();   /* still asking / could not be read / an offer is as cheap */
      current = { kind: 'cheaper', key: key + '|cheaper', tpl: c.tpl, service: s };
      box.setAttribute('data-rph-kind', 'cheaper');
      box.innerHTML = '<b>الخدمة دي ليها باكج أرخص</b><p>«' + esc(c.tpl.name) + '» ' +
        (c.whole ? '(' + count(c.qty) + ' نبضة) بـ' + count(c.tpl.price) + ' بدل ' + money(s.price)
          : 'بـ' + money(c.tpl.price) + (c.qty > 1 ? ' (' + count(c.qty) + ' ' + (c.pulses ? 'نبضة' : 'جلسات') + ')' : '') + '، و' + (c.pulses ? 'النبضة' : 'الجلسة') + ' العادية بـ' + money(s.price)) +
        '. لو المريض عايز سعر الباكج، اعمله «تعاقد باكج» الأول وبعدين ' + (inVisit ? 'ضيف الخدمة من الباكج' : 'احجز منه') + '.</p>' +
        '<div class="rph-actions"><button type="button" class="btn btn-primary primary" data-rph-sell>تعاقد باكج</button><button type="button" class="btn ghost" data-rph-skip>كمّل بالسعر العادي</button></div>';
      box.hidden = false;
    }
    /* the service the package line is really on (a pulse package: its per-pulse service, not the session that was picked) */
    function target(l, s) { return lineCode(l) === String(s.code) ? s : (findService(data, l) || { id: l.service_id }); }
    /* on a visit the line must be free (one open service per line) and its service must be in the list */
    function usable(o) {
      if (!inVisit) return true;
      var id = target(o.line, service()).id;
      return !!o.line.id && Array.prototype.some.call(sel.options, function (x) { return x.value === id; }) &&
        !(data.orders || []).some(function (x) { return x.entitlement_id === o.line.id && (o.pulses ? x.status === 'ordered' : x.status !== 'cancelled'); });
    }
    function unpick() { picked = null; form.removeAttribute('data-rph-line'); form.removeAttribute('data-rph-service'); }
    /* what one session costs him with the best offer he can take that day: the plain price when there is none; null = not known yet */
    function offerPrice(pid, s, today) {
      var at = value('day') || today, k = [s.id, value('provider_id'), pid, at].join('|');
      if (!(k in offers)) {
        offers[k] = null;
        bestOffer({ p_workspace: ws, p_service: s.id, p_provider: value('provider_id') || null, p_patient: pid, p_day: at })
          .then(function (n) { offers[k] = n; if (n != null && form.isConnected) render(); });
      }
      return offers[k] == null ? null : Math.min(num(s.price), offers[k]);
    }
    function fire(el) { if (el) el.dispatchEvent(new Event('change', { bubbles: true })); }
    function useOwn(c) {
      if (inVisit) {
        var back = sel.value;
        if (sel.value !== c.service.id) { sel.value = c.service.id; fire(sel); }
        if (form.elements.quantity) { form.elements.quantity.value = '1'; fire(form.elements.quantity); }
        picked = { pkg: c.pkg, service: c.service.id, back: back };
        form.setAttribute('data-rph-line', c.line.id); form.setAttribute('data-rph-service', c.service.id);
        render(); return;
      }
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
      if (b.hasAttribute('data-rph-undo') && c.kind === 'picked') { var was = picked.back; unpick(); if (sel.value !== was) { sel.value = was; fire(sel); } render(); return; }
      if (b.hasAttribute('data-rph-use') && c.kind === 'own') { useOwn(c); return; }
      if (b.hasAttribute('data-rph-sell') && c.kind === 'cheaper') { ctx.sell(patientId(), c.tpl.id); }
    });
    ['patient_id', 'service_id', 'package_id', 'package_visit_no'].forEach(function (n) {
      var el = form.elements[n]; if (el && el.addEventListener) { el.addEventListener('change', function () { setTimeout(render, 0); }); el.addEventListener('input', function () { setTimeout(render, 0); }); }
    });
    form.addEventListener('change', function () { setTimeout(render, 0); });
    render();
    var Q = w.SSMPDQtyCap;
    if (Q && ws) Q.load(ws).then(function (e) { if (e && e.codes && e.codes.length) { codes = e.codes; if (form.isConnected) render(); } });
    return { render: render, box: box };
  }
  /* a service added to / changed on an OPEN visit: the same box and buttons. at = {visit: id} or {appointment: id} */
  function visit(root, c, at) {
    var form = root && root.querySelector && root.querySelector('form'), data = (c && c.data) || {};
    if (!form || !at) return null;
    var v = at.visit && (data.visits || []).find(function (x) { return x.id === at.visit; });
    var a = (data.appointments || []).find(function (x) { return x.id === (at.appointment || (v && v.appointment_id)); });
    var pid = (v && v.patient_id) || (a && a.patient_id);
    if (!pid) return null;
    return enhance(form, { data: data, workspace: c.workspace, visit: true, patientId: pid, payer: a && a.payer_kind,
      sell: typeof c.act === 'function' ? function (p, t) { root.remove(); c.act('package_sell', ''); prefillSale(p, t); } : null });
  }
  /* after the service is saved: «احجز من الباكج» was pressed → attach it to the package line. The service is already on the visit, so a
     refusal is shown and the usual «خصم من باكج المريض» stays available; the save itself never fails because of it. */
  function linked(root, c, r, serviceId) {
    var form = root && root.querySelector && root.querySelector('form'), line = form && form.getAttribute('data-rph-line'), id = r && (r.order_id || r.id);
    if (!line || !id || form.getAttribute('data-rph-service') !== serviceId) return Promise.resolve(r);
    function toast(m, k) { if (w.SSMPDToast) w.SSMPDToast.show(m, k); }
    return Promise.resolve(c.command('order_use_package', { order_id: id, entitlement_id: line }, w.crypto.randomUUID())).then(function (x) {
      toast(x && x.pulses ? 'اتربطت بنبضات الباكج ✓ — فاضل ' + count(x.remaining) + ' نبضة' : 'الخدمة اتضافت واتخصمت من الباكج ✓'); return r;
    }, function (e) { toast('الخدمة اتضافت، بس ما اتخصمتش من الباكج: ' + ((e && e.message) || 'حاول تاني') + ' — اعملها من «خصم من باكج المريض»', 'error'); return r; });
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
  w.SSMPDPackageHint = { enhance: enhance, prefillSale: prefillSale, _ownPackages: ownPackages, _cheaperTemplate: cheaperTemplate,
    visit: visit, linked: linked, _namedPulses: namedPulses, _sameDevice: sameDevice };
})(window);
