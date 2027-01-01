/* «نقل أصناف» — simple store-to-store transfers. Owner 2026-12-20 «سهّل نقل المستلزمات والأدوية من مخزن لمخزن… مبدأ البساطة» and «موافق على
   التلاتة» (mig 20261220110000): same branch → one approval by the storekeeper of «من»; two branches → + a manager; the items leave «من» on the
   last approval (earliest expiry first); anyone of «إلى» with receive permission confirms («✓ استلمت» in one tap, or «الكمية مختلفة» + reason).
   Lazy (owner rule 2026-12-16): loaded by «التحويلات» (inventory-workspace.js) and by the orange inbox rows (today-review-inbox.js).
   API: SSMPDStoreTransfer.mount(host, {location, name}) — «النقلات»; .open({from, to, item_id}) — the one screen; .receive(id, {onDone}). */
(function (w, d) {
  'use strict';
  var S = { data: null, tab: 'all', host: null, opts: {} };
  var STATUS = { pending: ['مستني الموافقة', 'al'], approved: ['جاهز للصرف', 'pr'], in_transit: ['في الطريق', 'pr'], received: ['اتستلم', 'ok'], discrepancy: ['اتستلم بفرق', 'al'], rejected: ['مرفوض', 'mu'] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) {
    var s = String(v == null ? '' : v).trim().replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).replace(/[۰-۹]/g, function (c) { return '۰۱۲۳۴۵۶۷۸۹'.indexOf(c); }).replace(/٫/g, '.').replace(/[٬,]/g, '');
    return s === '' ? null : Number(s);
  }
  function fmt(n) { return Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function when(t) {
    if (!t) return ''; var x = new Date(t); if (isNaN(x)) return '';
    var o = { timeZone: 'Africa/Cairo' }, day = function (v) { return v.toLocaleDateString('en-CA', o); };
    var hm = x.toLocaleTimeString('ar-EG-u-nu-latn', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'Africa/Cairo' });
    return (day(x) === day(new Date()) ? 'النهارده' : x.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'numeric', timeZone: 'Africa/Cairo' })) + ' ' + hm;
  }
  function exp(v) { if (!v) return ''; var p = String(v).slice(0, 10).split('-'); return p[1] + '/' + p[0]; }
  function norm(v) { var f = w.SSMPDSelectSearch && w.SSMPDSelectSearch.norm; return f ? f(v) : String(v || '').toLowerCase(); }
  function toast(m, bad) { var T = w.SSMPDToast; if (!T) return; if (bad && T.error) T.error(m); else if (T.show) T.show(m, bad ? 'error' : 'success'); else if (!bad && T.success) T.success(m); }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null; });
  }
  function changed() { try { d.dispatchEvent(new w.CustomEvent('swnw:approval-decided', { detail: { from: 'store-transfer', source: 'inv_transfer' } })); } catch (_) {} }
  function load() { return rpc('inventory_transfers_list', { p_location: S.opts.location || null }).then(function (v) { S.data = v || { stores: [], transfers: [] }; return S.data; }); }
  function store(id) { return ((S.data && S.data.stores) || []).find(function (s) { return s.id === id; }) || {}; }
  // the server sends rule_branch (the central store counts as the Sono branch, owner 2026-12-20); two different ones = two approvals
  function crossOf(a, b) { var x = a.rule_branch || a.branch_id, y = b.rule_branch || b.branch_id; return !!(x && y && x !== y); }
  function units(t) { return (t.lines || []).reduce(function (a, l) { return a + Number(l.quantity || 0); }, 0); }
  function lotText(lots) {
    var xs = (lots || []).filter(function (l) { return l.lot_number || l.expiry; });
    if (!xs.length) return '';
    return xs.map(function (l) { return (l.lot_number ? 'تشغيلة ' + esc(l.lot_number) : 'بدون رقم') + (l.expiry ? ' · صلاحية ' + exp(l.expiry) : '') + ' (' + fmt(l.quantity) + ')'; }).join(' + ');
  }
  /* the step trail in one line: طلب › مسؤول المخزن › (المدير) › اتبعت › استلمت */
  function steps(t) {
    var s = [['طلب', true], ['مسؤول المخزن', !!t.storekeeper_at]];
    if (t.cross_branch || t.manager_at) s.push(['المدير', !!t.manager_at]);
    s.push(['اتبعت', !!t.dispatched_at], [t.status === 'discrepancy' ? 'اتستلم بفرق' : 'استلمت', !!t.received_at]);
    if (t.status === 'rejected') s = [['طلب', true], ['مرفوض', true]];
    return '<div class="stx-steps" data-stx-steps>' + s.map(function (x) { return '<span class="' + (x[1] ? 'on' : '') + '"><i></i>' + x[0] + '</span>'; }).join('<span class="stx-sep">›</span>') + '</div>';
  }
  function badge(t) {
    var b = STATUS[t.status] || [t.status, 'mu'], label = b[0];
    if (t.status === 'pending') label = t.cross_branch ? 'مستني الموافقتين' : 'مستني موافقة مسؤول المخزن';
    return '<span class="stx-badge ' + b[1] + '">' + esc(label) + '</span>';
  }

  /* ---------- «النقلات» ---------- */
  function receiveCard(t, inModal) {
    return '<article class="stx-card stx-rc" data-stx-receive="' + esc(t.id) + '">' +
      '<div class="stx-row"><b class="stx-big">وصلك نقل من ' + esc(t.from) + '</b>' + (inModal ? '' : badge(t)) + '</div>' +
      '<div class="stx-muted">اتبعت ' + esc(when(t.dispatched_at)) + (t.note ? ' · ملاحظة: ' + esc(t.note) : '') + (inModal ? ' · إلى ' + esc(t.to) : '') + '</div>' +
      (t.lines || []).map(function (l) {
        var lt = lotText(l.lots);
        return '<div class="stx-it" data-stx-line="' + esc(l.id) + '"><div class="stx-row"><b>' + esc(l.name) + '</b><b class="stx-q">' + fmt(l.sent != null ? l.sent : l.quantity) + ' ' + esc(l.unit) + '</b></div>' +
          (lt ? '<div class="stx-lot">' + lt + '</div>' : '') +
          '<label class="stx-got" hidden>الكمية اللي وصلت<input inputmode="decimal" data-stx-got="' + esc(l.id) + '" data-stx-max="' + esc(l.sent != null ? l.sent : l.quantity) + '" value="' + esc(fmt(l.sent != null ? l.sent : l.quantity)) + '"></label></div>';
      }).join('') +
      '<label class="stx-why" hidden>سبب الفرق (إجباري)<input data-stx-why maxlength="300" placeholder="مثال: كرتونة ناقصة"></label>' +
      '<p class="stx-err" data-stx-err hidden></p>' +
      '<div class="stx-foot" data-stx-foot-all><button type="button" class="btn btn-primary stx-btn" data-stx-got-all>✓ استلمت</button><button type="button" class="btn stx-btn" data-stx-diff>الكمية مختلفة</button></div>' +
      '<div class="stx-foot" data-stx-foot-diff hidden><button type="button" class="btn btn-primary stx-btn" data-stx-got-diff>تأكيد الاستلام</button><button type="button" class="btn stx-btn" data-stx-diff-back>رجوع</button></div>' +
      '</article>';
  }
  function card(t) {
    var acts = '';
    if (t.lane && !t.mine) acts = '<button type="button" class="btn btn-primary stx-sm" data-stx-ok="' + esc(t.id) + '">وافق</button><button type="button" class="btn stx-sm stx-no" data-stx-no="' + esc(t.id) + '">ارفض</button>';
    else if (t.lane && t.mine) acts = '<span class="stx-muted">طلبك — يوافق عليه غيرك</span>';
    return '<article class="stx-card" data-stx-card="' + esc(t.id) + '"><div class="stx-row"><b>' + esc(t.from) + ' ← ' + esc(t.to) + '</b>' + badge(t) + '</div>' +
      '<div class="stx-muted">' + (t.lines || []).length + ' صنف · ' + fmt(units(t)) + ' وحدة · ' + esc(when(t.created_at)) + (t.by ? ' · ' + esc(t.by) : '') + '</div>' +
      '<div class="stx-lines">' + (t.lines || []).map(function (l) { return esc(l.name) + ' × ' + fmt(l.quantity) + (l.received != null && Number(l.received) !== Number(l.sent) ? ' (وصل ' + fmt(l.received) + ')' : ''); }).join('، ') + '</div>' +
      steps(t) + (acts ? '<div class="stx-acts">' + acts + '</div>' : '') + '</article>';
  }
  function inTab(t) { return S.tab === 'all' || (S.tab === 'wait' ? ['pending', 'approved', 'in_transit'].indexOf(t.status) >= 0 : ['received', 'discrepancy'].indexOf(t.status) >= 0); }
  function render() {
    var h = S.host; if (!h) return;
    var list = (S.data && S.data.transfers) || [], canNew = ((S.data && S.data.stores) || []).some(function (s) { return s.can_request; });
    var recv = list.filter(function (t) { return t.can_receive; });
    var wait = list.filter(function (t) { return ['pending', 'approved', 'in_transit'].indexOf(t.status) >= 0; }).length, got = list.filter(function (t) { return ['received', 'discrepancy'].indexOf(t.status) >= 0; }).length;
    var shown = list.filter(function (t) { return !t.can_receive && inTab(t); });
    h.innerHTML = '<section class="stx" dir="rtl"><div class="stx-row stx-top"><h2>النقلات' + (S.opts.name ? ' — ' + esc(S.opts.name) : '') + '</h2>' +
      (canNew ? '<button type="button" class="btn btn-primary" data-stx-new>⇄ نقل</button>' : '') + '</div>' +
      (recv.length ? '<div class="stx-recv">' + recv.map(function (t) { return receiveCard(t, false); }).join('') + '</div>' : '') +
      '<div class="stx-tabs" role="tablist">' + [['all', 'الكل', list.length], ['wait', 'مستني', wait], ['got', 'اتستلم', got]].map(function (x) {
        return '<button type="button" role="tab" class="' + (S.tab === x[0] ? 'on' : '') + '" aria-selected="' + (S.tab === x[0]) + '" data-stx-tab="' + x[0] + '">' + x[1] + ' ' + x[2] + '</button>'; }).join('') + '</div>' +
      (shown.length ? shown.map(card).join('') : '<p class="stx-empty">مفيش نقلات هنا' + (canNew ? ' — اضغط «⇄ نقل» علشان تنقل أصناف من مخزن لمخزن.' : '.') + '</p>') + '</section>';
    wire(h);
  }
  function wire(h) {
    var nb = h.querySelector('[data-stx-new]'); if (nb) nb.onclick = function () { open({ to: S.opts.location }); };
    h.querySelectorAll('[data-stx-tab]').forEach(function (b) { b.onclick = function () { S.tab = b.getAttribute('data-stx-tab'); render(); }; });
    h.querySelectorAll('[data-stx-receive]').forEach(function (el) { wireReceive(el, find(el.getAttribute('data-stx-receive')), function () { refresh(); }); });
    h.querySelectorAll('[data-stx-ok]').forEach(function (b) { b.onclick = function () { review(find(b.getAttribute('data-stx-ok')), true); }; });
    h.querySelectorAll('[data-stx-no]').forEach(function (b) { b.onclick = function () { review(find(b.getAttribute('data-stx-no')), false); }; });
  }
  function find(id) { return ((S.data && S.data.transfers) || []).find(function (t) { return t.id === id; }); }
  function refresh() { if (!S.host || !S.host.isConnected) return Promise.resolve(); return load().then(render).catch(function (e) { toast(e.message, true); }); }
  function mount(host, opts) {
    S.host = host; S.opts = opts || {}; S.tab = 'all';
    host.innerHTML = '<p class="stx-empty">جاري تحميل النقلات…</p>';
    return load().then(render).catch(function (e) { host.innerHTML = '<p class="stx-err">' + esc(e.message) + '</p>'; });
  }

  /* ---------- receive: «✓ استلمت» (everything) / «الكمية مختلفة» (per line + reason) ---------- */
  function wireReceive(el, t, done) {
    if (!el || !t) return;
    var err = el.querySelector('[data-stx-err]');
    function fail(m) { err.hidden = false; err.textContent = m; }
    function busy(on) { el.querySelectorAll('button').forEach(function (b) { b.disabled = on; }); }
    function send(lines, note) {
      busy(true); err.hidden = true;
      return rpc('inventory_confirm_transfer', { p_id: t.id, p_lines: lines, p_note: note || '' }).then(function () {
        toast(lines ? 'اتسجّل الاستلام بالفرق — مسؤول مخزن «من» هيوصله' : 'اتسجّل الاستلام ✓ — الرصيد دخل مخزنك'); changed(); done();
      }, function (e) { busy(false); fail(e.message); });
    }
    el.querySelector('[data-stx-got-all]').onclick = function () { send(null, ''); };
    function mode(diff) {
      el.querySelectorAll('.stx-got').forEach(function (x) { x.hidden = !diff; });
      el.querySelector('.stx-why').hidden = !diff; el.querySelector('[data-stx-foot-all]').hidden = diff; el.querySelector('[data-stx-foot-diff]').hidden = !diff; err.hidden = true;
      if (diff) { var f = el.querySelector('[data-stx-got]'); if (f) try { f.focus(); f.select(); } catch (_) {} }
    }
    el.querySelector('[data-stx-diff]').onclick = function () { mode(true); };
    el.querySelector('[data-stx-diff-back]').onclick = function () { mode(false); };
    el.querySelector('[data-stx-got-diff]').onclick = function () {
      var lines = [], bad = null, same = true;
      el.querySelectorAll('[data-stx-got]').forEach(function (i) {
        var q = num(i.value), max = Number(i.getAttribute('data-stx-max'));
        if (q == null || !isFinite(q) || q < 0 || q > max) bad = bad || i; else { lines.push({ line_id: i.getAttribute('data-stx-got'), quantity: q }); if (q !== max) same = false; }
      });
      if (bad) { bad.setAttribute('aria-invalid', 'true'); bad.focus(); return fail('اكتب الكمية اللي وصلت: من صفر لحد الكمية المبعوتة'); }
      var why = String(el.querySelector('[data-stx-why]').value || '').trim();
      if (same) return send(null, why);
      if (why.length < 2) { el.querySelector('[data-stx-why]').focus(); return fail('اكتب سبب الفرق'); }
      send(lines, why);
    };
  }
  function modal(inner, cls) {
    var m = d.createElement('div'); m.className = 'stx-back'; m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('dir', 'rtl');
    m.innerHTML = '<section class="stx-panel ' + (cls || '') + '">' + inner + '</section>';
    function close() { m.remove(); d.removeEventListener('keydown', esc1); }
    function esc1(e) { if (e.key === 'Escape') close(); }
    m.addEventListener('click', function (e) { if (e.target === m) close(); });
    d.addEventListener('keydown', esc1); d.body.appendChild(m);
    var x = m.querySelector('[data-stx-x]'); if (x) x.onclick = close;
    m.close = close; return m;
  }
  function receive(id, opts) {
    opts = opts || {};
    var go = function () {
      var t = find(id);
      if (!t || !t.can_receive) { toast('النقل ده اتستلم أو مش متاح ليك دلوقتي', true); if (opts.onDone) opts.onDone(); return; }
      var m = modal('<div class="stx-head"><b>استلام نقل</b><button type="button" class="stx-x" data-stx-x aria-label="إغلاق">✕</button></div>' + receiveCard(t, true));
      wireReceive(m.querySelector('[data-stx-receive]'), t, function () { m.close(); refresh(); if (opts.onDone) opts.onDone(); });
    };
    return (S.host && S.data && find(id) ? Promise.resolve() : rpc('inventory_transfers_list', { p_location: null }).then(function (v) { if (!S.host) S.data = v; else S.data.transfers = ((S.data.transfers || []).filter(function (t) { return t.id !== id; })).concat((v.transfers || []).filter(function (t) { return t.id === id; })); }))
      .then(go, function (e) { toast(e.message, true); });
  }

  /* ---------- approve / reject from «النقلات» (the same RPC as the orange button) ---------- */
  function review(t, ok) {
    if (!t) return;
    var final = t.lane === 'storekeeper' ? (!t.cross_branch || !!t.manager_at) : (!!t.storekeeper_at || !t.cross_branch);
    var m = modal('<div class="stx-head"><b>' + (ok ? 'الموافقة على النقل' : 'رفض النقل') + '</b><button type="button" class="stx-x" data-stx-x aria-label="إغلاق">✕</button></div>' +
      '<p class="stx-muted">' + esc(t.from) + ' ← ' + esc(t.to) + ' · ' + (t.lines || []).map(function (l) { return esc(l.name) + ' × ' + fmt(l.quantity); }).join('، ') + '</p>' +
      '<p class="stx-note">' + (ok ? (final ? 'بموافقتك الأصناف بتخرج من «' + esc(t.from) + '» على طول (الأقرب انتهاءً الأول) وتبقى «في الطريق» لحد ما حد من «' + esc(t.to) + '» يأكد الاستلام.'
        : 'دي الموافقة الأولى من اتنين (النقل بين فرعين مختلفين): بعد موافقتك يستنى الموافقة التانية وبعدها الأصناف بتخرج.') : 'الرفض بيقفل طلب النقل كله، ومفيش حاجة بتتحرك من المخزن.') + '</p>' +
      '<label class="stx-lbl">' + (ok ? 'ملاحظة (اختياري)' : 'سبب الرفض (إجباري)') + '<input data-stx-note maxlength="300"></label><p class="stx-err" data-stx-err hidden></p>' +
      '<div class="stx-foot"><button type="button" class="btn ' + (ok ? 'btn-primary' : 'stx-no') + ' stx-btn" data-stx-go>' + (ok ? 'وافق' : 'ارفض') + '</button><button type="button" class="btn stx-btn" data-stx-cancel>رجوع</button></div>', 'stx-small');
    m.querySelector('[data-stx-cancel]').onclick = m.close;
    m.querySelector('[data-stx-go]').onclick = function () {
      var note = String(m.querySelector('[data-stx-note]').value || '').trim(), err = m.querySelector('[data-stx-err]'), b = this;
      if (!ok && note.length < 2) { err.hidden = false; err.textContent = 'اكتب سبب الرفض'; return; }
      b.disabled = true;
      rpc('inventory_review_transfer', { p_id: t.id, p_lane: t.lane, p_approve: ok, p_note: note }).then(function () {
        m.close(); toast(ok ? (final ? 'اتوافق — الأصناف خرجت وفي الطريق ✓' : 'اتسجّلت موافقتك ✓ — مستني الموافقة التانية') : 'اترفض النقل'); changed(); refresh();
      }, function (e) { b.disabled = false; err.hidden = false; err.textContent = e.message; });
    };
  }

  /* ---------- the one screen «نقل أصناف» ---------- */
  function open(opts) {
    opts = opts || {};
    return (S.data ? Promise.resolve(S.data) : load()).then(function (data) { form(data, opts); }, function (e) { toast(e.message, true); });
  }
  function form(data, opts) {
    var stores = data.stores || [], can = stores.filter(function (s) { return s.can_request; });
    if (!can.length) { toast('النقل لموظفي المخزن المستلم أو سينيور التمريض أو الإدارة', true); return; }
    var to = (can.find(function (s) { return s.id === opts.to; }) || can.find(function (s) { return s.mine; }) || can[0]).id;
    var from = (stores.find(function (s) { return s.id === opts.from && s.id !== to; }) || stores.find(function (s) { return s.central && s.id !== to; }) || stores.find(function (s) { return s.id !== to; }) || {}).id;
    var st = { from: from, to: to, stock: [], lines: [], q: '' }, want = opts.item_id || null;
    function opt(list, sel) { return list.map(function (s) { return '<option value="' + esc(s.id) + '"' + (s.id === sel ? ' selected' : '') + '>' + esc(s.name) + '</option>'; }).join(''); }
    var m = modal('<div class="stx-head"><b>نقل أصناف</b><button type="button" class="stx-x" data-stx-x aria-label="إغلاق">✕</button></div>' +
      '<div class="stx-ft"><label class="stx-lbl">من<select data-stx-from>' + opt(stores, from) + '</select></label><span class="stx-arrow" aria-hidden="true">←</span>' +
      '<label class="stx-lbl">إلى<select data-stx-to>' + opt(can, to) + '</select></label></div>' +
      '<div class="stx-sec">الأصناف</div><div data-stx-lines></div>' +
      '<div class="stx-add"><input data-stx-q placeholder="＋ أضف صنف (اكتب الاسم أو الكود)" autocomplete="off" aria-label="أضف صنف"><div class="stx-res" data-stx-res hidden></div></div>' +
      '<label class="stx-lbl">ملاحظة (اختياري)<input data-stx-note maxlength="500" placeholder="مثال: احتياج قسم الطوارئ للأسبوع"></label>' +
      '<div class="stx-ins" data-stx-ins></div><p class="stx-err" data-stx-err hidden></p>' +
      '<div class="stx-foot"><button type="button" class="btn btn-primary stx-btn" data-stx-send>ابعت النقل</button></div>', 'stx-form');
    var $ = function (s) { return m.querySelector(s); };
    function avail(id) { var x = st.stock.find(function (i) { return i.item_id === id; }); return x ? Number(x.available) : 0; }
    function fefo(item, q) {
      var out = [], left = q;
      (item.lots || []).forEach(function (l) { if (left <= 0) return; var take = Math.min(Number(l.quantity), left); left -= take; out.push({ lot_number: l.lot_number, expiry: l.expiry, quantity: take }); });
      return out;
    }
    function info() {
      var a = store(st.from), b = store(st.to), cross = crossOf(a, b);
      $('[data-stx-ins]').innerHTML = 'ℹ️ بعد الإرسال: ' + (cross ? 'موافقة مسؤول مخزن «من» + موافقة المدير (شخصين مختلفين، لأن المخزنين في فرعين مختلفين)' : 'موافقة مسؤول مخزن «من» بس') +
        '، وبعد آخر موافقة الأصناف بتخرج على طول. أي حد في مخزن «إلى» عنده صلاحية الاستلام يأكد إنها وصلت.';
    }
    function drawLines() {
      var host = $('[data-stx-lines]');
      if (!st.lines.length) { host.innerHTML = '<p class="stx-muted stx-pad">لسه مفيش أصناف — اكتب اسم الصنف تحت.</p>'; return check(); }
      host.innerHTML = st.lines.map(function (l, k) {
        var it = st.stock.find(function (i) { return i.item_id === l.item_id; }) || l.item, a = avail(l.item_id), over = l.qty > a;
        var lt = it && l.qty > 0 ? lotText(fefo(it, Math.min(l.qty, a))) : '';
        return '<div class="stx-it' + (over ? ' bad' : '') + '" data-stx-row="' + k + '"><div class="stx-row"><div><b>' + esc(l.item.name) + '</b>' + (l.item.kind === 'medicine' ? ' <span class="stx-badge pr">دواء</span>' : '') +
          '<div class="stx-muted">متاح في «من»: ' + fmt(a) + ' ' + esc(l.item.unit) + '</div></div>' +
          '<div class="stx-step"><button type="button" data-stx-minus="' + k + '" aria-label="أقل">−</button><input inputmode="decimal" data-stx-qty="' + k + '" value="' + esc(l.raw != null ? l.raw : fmt(l.qty)) + '" aria-label="الكمية"><button type="button" data-stx-plus="' + k + '" aria-label="أكتر">+</button></div>' +
          '<button type="button" class="stx-rm" data-stx-rm="' + k + '" aria-label="شيل الصنف">✕</button></div>' +
          (over ? '<div class="stx-warn">الكمية أكبر من المتاح في «من»</div>' : '') + (lt ? '<div class="stx-lot">' + lt + ' — الأقرب انتهاءً أولاً</div>' : '') + '</div>';
      }).join('');
      host.querySelectorAll('[data-stx-minus]').forEach(function (b) { b.onclick = function () { var l = st.lines[+b.getAttribute('data-stx-minus')]; l.qty = Math.max(1, Math.floor((l.qty || 1) - 1)); l.raw = null; drawLines(); }; });
      host.querySelectorAll('[data-stx-plus]').forEach(function (b) { b.onclick = function () { var l = st.lines[+b.getAttribute('data-stx-plus')]; l.qty = Math.floor((l.qty || 0) + 1); l.raw = null; drawLines(); }; });
      host.querySelectorAll('[data-stx-rm]').forEach(function (b) { b.onclick = function () { st.lines.splice(+b.getAttribute('data-stx-rm'), 1); drawLines(); }; });
      host.querySelectorAll('[data-stx-qty]').forEach(function (i) {
        i.oninput = function () { var l = st.lines[+i.getAttribute('data-stx-qty')], q = num(i.value); l.raw = i.value; l.qty = q == null || !isFinite(q) ? 0 : q; check(); };
        i.onchange = function () { var l = st.lines[+i.getAttribute('data-stx-qty')]; l.raw = null; drawLines(); };
      });
      check();
    }
    function check() {
      var ok = st.lines.length > 0 && st.lines.every(function (l) { return l.qty > 0 && l.qty <= avail(l.item_id) && Math.abs(l.qty * 1000 - Math.round(l.qty * 1000)) < 1e-6; }) && st.from && st.to && st.from !== st.to;
      $('[data-stx-send]').disabled = !ok; return ok;
    }
    function add(it) {
      var have = st.lines.find(function (l) { return l.item_id === it.item_id; });
      if (have) have.qty = Math.min(avail(it.item_id), (have.qty || 0) + 1); else st.lines.push({ item_id: it.item_id, item: it, qty: Math.min(1, Number(it.available)) || 1 });
      $('[data-stx-q]').value = ''; $('[data-stx-res]').hidden = true; drawLines();
    }
    function search() {
      var q = norm($('[data-stx-q]').value).trim(), res = $('[data-stx-res]');
      if (!q) { res.hidden = true; return; }
      var hits = st.stock.filter(function (i) { return norm(i.name + ' ' + (i.sku || '')).indexOf(q) >= 0; }).slice(0, 8);
      res.hidden = false;
      res.innerHTML = hits.length ? hits.map(function (i) { return '<button type="button" data-stx-pick="' + esc(i.item_id) + '"><b>' + esc(i.name) + '</b><span>' + (i.sku ? esc(i.sku) + ' · ' : '') + 'متاح ' + fmt(i.available) + ' ' + esc(i.unit) + '</span></button>'; }).join('')
        : '<p class="stx-muted stx-pad">مفيش صنف بالاسم ده متاح في «من»</p>';
      res.querySelectorAll('[data-stx-pick]').forEach(function (b) { b.onclick = function () { add(st.stock.find(function (i) { return i.item_id === b.getAttribute('data-stx-pick'); })); }; });
    }
    function loadStock() {
      $('[data-stx-lines]').innerHTML = '<p class="stx-muted stx-pad">جاري تحميل رصيد «من»…</p>';
      return rpc('inventory_transfer_stock', { p_source: st.from }).then(function (v) {
        st.stock = v || [];
        st.lines = st.lines.filter(function (l) { return st.stock.some(function (i) { return i.item_id === l.item_id; }); });
        if (want) { var it = st.stock.find(function (i) { return i.item_id === want; }); if (it) add(it); want = null; }
        drawLines(); search();
      }, function (e) { $('[data-stx-lines]').innerHTML = '<p class="stx-err">' + esc(e.message) + '</p>'; });
    }
    $('[data-stx-from]').onchange = function () { st.from = this.value; info(); loadStock(); };
    $('[data-stx-to]').onchange = function () { st.to = this.value; info(); check(); };
    $('[data-stx-q]').oninput = search;
    $('[data-stx-send]').onclick = function () {
      if (!check()) return;
      var b = this, err = $('[data-stx-err]'); b.disabled = true; err.hidden = true; b.textContent = 'جاري الإرسال…';
      rpc('inventory_create_transfer', { p_source: st.from, p_destination: st.to, p_receiver: null,
        p_lines: st.lines.map(function (l) { return { item_id: l.item_id, quantity: l.qty }; }), p_note: String($('[data-stx-note]').value || '').trim() })
        .then(function () {
          var a = store(st.from), c = store(st.to), cross = crossOf(a, c);
          m.close(); toast('اتبعت طلب النقل ✓ — مستني ' + (cross ? 'موافقة مسؤول مخزن «من» والمدير' : 'موافقة مسؤول مخزن «من»')); changed(); refresh();
        }, function (e) { b.disabled = false; b.textContent = 'ابعت النقل'; err.hidden = false; err.textContent = e.message; });
    };
    info(); if (st.from) loadStock(); else drawLines();
    setTimeout(function () { try { $('[data-stx-q]').focus(); } catch (_) {} }, 0);
    return m;
  }

  w.SSMPDStoreTransfer = { mount: mount, open: open, receive: receive, refresh: refresh, steps: steps };
})(window, document);
