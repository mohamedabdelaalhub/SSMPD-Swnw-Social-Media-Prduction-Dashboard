/* «تسليمات بانتظارك» — the receiving side of the simplified cash cycle (owner «موافق» 2026-12-18; mockup
   docs/ui-references/mockups/cashier-flow-simplified.html screens 7–8; build plan docs/audits/2026-12-18-cashier-flow-build-plan.md P2).
   One component, loaded lazily (owner 2026-12-16), used by:
     - the intermediate treasury page (finance-intermediate.js) — a card above the lists;
     - the 🔔 bell — a small count next to the bell on every screen, opening the same list in a window (✕ / Esc / outside);
     - the incoming popup of peer-handover.js for handovers TO the intermediate treasury.
   Data: the existing clinic_finance_peer_handover 'inbox' (incoming[]) and 'accept' {id, counted, note}; no fork of peer-handover.js.
   Blind receipt (owner «موافق» 2026-12-18): once the server takes any count (inbox.caps.accept_counted, or caps.blind_receipt) each row
   shows no amount and has «عُدّ واستلم» (a sheet: the counted amount + an optional note) and «استلمت 0»; no difference is shown to the
   receiver and no reason is asked — the difference goes to the financial review. The receiver's «رفض» is then hidden (owner order,
   hidden not deleted, rule 11). On today's server (counted must equal amount) the row keeps the amount, «استلمت» and «رفض».
   Until then the row keeps today's «رفض» (with a reason), so a difference always has a path. */
(function (w, d) {
  'use strict';
  if (w.SSMPDHandoverInbox) return;
  var holder = null, holderAt = 0, last = null, badge = null, win = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney.format(n); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function dt(iso) { try { return new Date(iso).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }); } catch (_) { return ''; } }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : String(Date.now()) + Math.random(); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(action, payload, token) {
    var c = client(); if (!c) return Promise.reject(new Error('تعذّر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_peer_handover', { p_action: action, p_payload: payload || {}, p_token: token || null })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'تعذّر تنفيذ الطلب'); return r ? r.data : null;
    });
  }
  /* the intermediate register (name + holder), cached 5 minutes — to tell handovers to the intermediate from peer ones */
  function prep() {
    if (holder && Date.now() - holderAt < 300000) return Promise.resolve(holder);
    var c = client(); if (!c) return Promise.resolve(null);
    return Promise.resolve(c.rpc('clinic_finance_intermediate_holder', {})).then(function (r) { holder = (r && !r.error && r.data) || null; holderAt = Date.now(); return holder; }, function () { return holder; });
  }
  function mine(h) { if (!h) return false; if (typeof h.to_intermediate === 'boolean') return h.to_intermediate;   // #1564 marks every row
    return !!holder && !!holder.register && h.to_register === holder.register; }   // older server: match the register name
  function caps(inbox, h) { return !!((h && h.accept_counted === true) || (inbox && inbox.caps && inbox.caps.accept_counted === true)); }
  /* owner «سيب العدّ الأعمى زي ما هو»: if the server asks for a blind receipt, the sent amount is not shown before the count */
  function blind(inbox, h) { return caps(inbox, h) || !!(inbox && inbox.caps && inbox.caps.blind_receipt === true); }   // owner «موافق»: blind by default once the server takes any count
  function list(inbox) { return ((inbox && inbox.incoming) || []).filter(mine); }

  function accept(h, counted, note) {
    return rpc('accept', { id: h.id, counted: counted, note: note || '' }, uuid()).then(function (r) {
      toast('تم تسجيل الاستلام من ' + (h.from_name || 'المُسلِّم') + ' — شكرًا');   // the receiver's answer carries no amount (blind, #1564)
      if (w.SSMPDShiftReminder && w.SSMPDShiftReminder.refresh) w.SSMPDShiftReminder.refresh();
      return r;
    });
  }
  function reject(h, note) { return rpc('reject', { id: h.id, note: note }, uuid()).then(function () { toast('تم رفض التسليم، وبقي المبلغ على وردية ' + h.from_name); }); }

  /* ---------- a row ---------- */
  function row(h, inbox) {
    var bl = blind(inbox, h), zero = !bl && num(h.amount) === 0;
    return '<li class="hib-row" data-hib-row="' + esc(h.id) + '"><div class="hib-who"><b>' + esc(h.from_name || '') + '</b><small>' + esc(h.from_register || '') +
      (h.created_at ? ' · ' + esc(dt(h.created_at)) : '') + (h.end_of_shift ? ' · نهاية الوردية' : '') + (zero && !bl ? ' · تسليم بصفر' : '') + '</small>' +
      (h.note ? '<small class="hib-note">ملاحظة المُسلِّم: ' + esc(h.note) + '</small>' : '') + '</div>' +
      (bl ? '' : '<div class="hib-amt"><b dir="ltr">' + money(h.amount) + '</b><i>ج.م</i></div>') + '<div class="hib-acts">' +
      (bl ? '<button type="button" class="calm-btn primary" data-hib-count>عُدّ واستلم</button><button type="button" class="calm-btn soft" data-hib-zero>استلمت 0</button>'
        : zero ? '<button type="button" class="calm-btn primary" data-hib-zero>استلمت 0</button>'
        : '<button type="button" class="calm-btn primary" data-hib-ok>استلمت</button><button type="button" class="calm-btn outline" data-hib-reject>رفض</button>') +
      '</div></li>';
  }
  function cardHtml(inbox) {
    var l = list(inbox), c = l.some(function (h) { return blind(inbox, h); });
    return '<section class="int-card hib-card" data-hib-card><h4>تسليمات بانتظارك <span>' + l.length + '</span></h4>' +
      (holder && holder.open === false ? '<p class="hib-foot" data-hib-closed>افتحي ورديتك أولًا لاستلام التسليمات.</p>' : '') +
      (l.length ? '<ul class="hib-list">' + l.map(function (h) { return row(h, inbox); }).join('') + '</ul>' +
        (c ? '<p class="hib-foot">عُدّي المبلغ المُسلَّم واكتبيه؛ يدخل خزينتك ما عددتِه، وتتولى المراجعة المالية أي فرق. «استلمت 0» إذا لم يصلك مبلغ فعليًا.</p>' : '')
        : '<p class="fc-empty">لا توجد تسليمات بانتظارك الآن.</p>') + '</section>';
  }
  /* wire one host (card or window); after any decision → onDone() reloads the caller */
  function wire(host, rows, onDone) {
    var byId = {}; rows.forEach(function (h) { byId[h.id] = h; });
    Array.prototype.forEach.call(host.querySelectorAll('[data-hib-row]'), function (li) {
      var h = byId[li.getAttribute('data-hib-row')]; if (!h) return;
      var busy = function (on) { Array.prototype.forEach.call(li.querySelectorAll('button'), function (b) { b.disabled = on; }); };
      var go = function (p) { busy(true); p.then(function () { onDone && onDone(); }, function (e) { busy(false); toast(e.message || 'تعذّر تنفيذ الطلب', 'error'); }); };
      var cnt = li.querySelector('[data-hib-count]'), ok = li.querySelector('[data-hib-ok]'), zero = li.querySelector('[data-hib-zero]'), rej = li.querySelector('[data-hib-reject]');
      if (ok) ok.onclick = function () { go(accept(h, num(h.amount))); };
      if (zero) zero.onclick = function () { go(accept(h, 0)); };
      if (cnt) cnt.onclick = function () { sheet(h, onDone); };
      if (rej) rej.onclick = function () { rejectSheet(h, onDone); };
    });
  }

  /* ---------- «استلمت مبلغًا مختلفًا» ---------- */
  function modal(title, body, attr) {
    var root = d.createElement('div'); root.className = 'modal-backdrop int-modal hib-modal calm'; root.setAttribute(attr, ''); root.setAttribute('dir', 'rtl');
    root.innerHTML = '<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>' + esc(title) + '</h3><button type="button" class="modal-close" data-hib-close aria-label="إغلاق">✕</button></header>' + body + '</section>';
    d.body.appendChild(root);
    var close = function () { root.remove(); d.removeEventListener('keydown', onKey); };
    function onKey(e) { if (e.key === 'Escape') close(); }
    d.addEventListener('keydown', onKey);
    root.addEventListener('click', function (e) { if (e.target === root) close(); });
    Array.prototype.forEach.call(root.querySelectorAll('[data-hib-close]'), function (b) { b.onclick = close; });
    root.__close = close; return root;
  }
  /* «عُدّ واستلم» — blind receipt (owner «موافق» 2026-12-18 via the main chat): the receiver sees neither the sent amount nor any
     difference, before or after, and is asked no reason (she cannot know it differs). The note is optional. */
  /* generic blind count sheet — P2 (peer handovers to the intermediate) and P4 (handovers to the main treasury) */
  function countSheet(o) {
    var root = modal(o.title, '<form class="int-form hib-form">' +
      '<label>المبلغ المعدود فعلًا<input name="counted" type="number" min="0" step="0.01" required inputmode="decimal" data-hib-counted></label>' +
      '<label>ملاحظة (اختيارية)<input name="note" maxlength="500" data-hib-note></label>' +
      '<p class="hib-explain">' + esc(o.explain || 'يدخل الخزينة المبلغ المعدود.') + '</p>' +
      '<p class="int-err" role="alert"></p><footer><button type="submit" class="calm-btn primary" data-hib-confirm>تأكيد الاستلام</button><button type="button" class="calm-btn outline" data-hib-close>رجوع</button></footer></form>', 'data-hib-sheet');
    var f = root.querySelector('form'), inp = f.elements.counted;
    Array.prototype.forEach.call(root.querySelectorAll('[data-hib-close]'), function (b) { b.onclick = root.__close; });
    f.onsubmit = function (e) {
      e.preventDefault(); var v = inp.value === '' ? NaN : Math.round(num(inp.value) * 100) / 100, err = f.querySelector('.int-err');
      if (!(v >= 0)) { err.textContent = 'اكتب المبلغ المعدود'; inp.focus(); return; }
      var btn = f.querySelector('[data-hib-confirm]'); btn.disabled = true;
      Promise.resolve(o.submit(v, (f.elements.note.value || '').trim())).then(function () { root.__close(); o.onDone && o.onDone(); }, function (er) { btn.disabled = false; err.textContent = er.message || 'تعذّر تنفيذ الطلب'; if (o.onError) o.onError(er, err, root); });
    };
    inp.focus(); return root;
  }
  /* P4: «افتح وردية الخزينة الرئيسية باسمك قبل الاستلام» → a «افتح الوردية» button next to the message (the caller opens it) */
  function needsShift(er, text) { return !!(er && er.hint === 'open_main_shift') || /افتح وردية/.test(text || (er && er.message) || ''); }
  function openShiftButton(errEl, root, open, er) {
    if (!needsShift(er, errEl.textContent) || errEl.querySelector('[data-hib-open-shift]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'calm-btn outline'; b.setAttribute('data-hib-open-shift', ''); b.textContent = 'افتح الوردية';
    b.onclick = function () { root.__close(); open(); }; errEl.appendChild(d.createTextNode(' ')); errEl.appendChild(b);
  }
  function sheet(h, onDone) { return countSheet({ title: 'استلام تسليم ' + (h.from_name || ''), submit: function (v, note) { return accept(h, v, note); }, onDone: onDone }); }
  /* today's «رفض» (until the server takes a different counted) — same RPC and the same required reason as peer-handover.js */
  function rejectSheet(h, onDone) {
    var root = modal('رفض التسليم', '<form class="int-form hib-form"><p>رفض تسليم ' + esc(h.from_name || '') + ' (<b dir="ltr">' + money(h.amount) + ' ج.م</b>) يُبقي المبلغ على ورديته.</p>' +
      '<label>سبب الرفض<input name="note" required minlength="3" maxlength="500"></label><p class="int-err" role="alert"></p>' +
      '<footer><button type="submit" class="calm-btn primary" data-hib-reject-go>تأكيد الرفض</button><button type="button" class="calm-btn outline" data-hib-close>رجوع</button></footer></form>', 'data-hib-reject-sheet');
    var f = root.querySelector('form');
    Array.prototype.forEach.call(root.querySelectorAll('[data-hib-close]'), function (b) { b.onclick = root.__close; });
    f.onsubmit = function (e) {
      e.preventDefault(); var n = (f.elements.note.value || '').trim(); if (n.length < 3) { f.querySelector('.int-err').textContent = 'اكتب سبب الرفض'; return; }
      var btn = f.querySelector('[data-hib-reject-go]'); btn.disabled = true;
      reject(h, n).then(function () { root.__close(); onDone && onDone(); }, function (er) { btn.disabled = false; f.querySelector('.int-err').textContent = er.message || 'تعذّر تنفيذ الطلب'; });
    };
    return root;
  }

  /* ---------- the card on the intermediate page ---------- */
  function mount(host, onChange) {
    if (!host) return Promise.resolve();
    return Promise.all([prep(), rpc('inbox', {})]).then(function (r) {
      last = r[1]; paintBell(); if (!host.isConnected) return;
      host.innerHTML = cardHtml(r[1]);
      wire(host, list(r[1]), function () { refresh(); if (onChange) onChange(); else mount(host); });
    }, function (e) { host.innerHTML = '<section class="int-card hib-card" data-hib-card><h4>تسليمات بانتظارك</h4><p class="fc-empty">' + esc(e.message || 'تعذّر التحميل') + '</p></section>'; });
  }

  /* ---------- the bell: a count next to 🔔 + a window with the same rows ---------- */
  function paintBell() {
    var b = d.getElementById('notif-bell-btn'), host = b && b.parentNode, n = list(last).length;
    if (!n || !host) { if (badge) { badge.remove(); badge = null; } return; }
    if (!badge || !badge.isConnected) { badge = d.createElement('button'); badge.type = 'button'; badge.className = 'hib-bell'; badge.setAttribute('data-hib-bell', ''); badge.onclick = function (e) { e.stopPropagation(); openWindow(); }; host.appendChild(badge); }
    var lab = n === 1 ? 'تسليم بانتظار استلامك' : n === 2 ? 'تسليمان بانتظار استلامك' : n + ' تسليمات بانتظار استلامك';
    if (badge.textContent !== String(n)) { badge.textContent = String(n); badge.title = lab; badge.setAttribute('aria-label', lab + ' — افتح التسليمات'); }
  }
  function paintWindow() {
    if (!win || !win.isConnected) return; var body = win.querySelector('[data-hib-win-body]');
    body.innerHTML = cardHtml(last); wire(body, list(last), function () { refresh().then(paintWindow); });
  }
  function openWindow() {
    if (win && win.isConnected) return win;
    win = modal('تسليمات بانتظارك', '<div class="hib-win" data-hib-win-body></div>', 'data-hib-window');
    paintWindow(); refresh().then(paintWindow); return win;
  }
  function refresh() { return Promise.all([prep(), rpc('inbox', {})]).then(function (r) { last = r[1]; paintBell(); return last; }, function () { return last; }); }
  /* peer-handover.js hands over every poll result (no extra request) */
  function feed(inbox) { last = inbox; paintBell(); if (win && win.isConnected) paintWindow(); }
  /* the global popup for ONE handover to the intermediate: the same row + «لاحقًا» */
  function popup(h, inbox, later) {
    if (d.querySelector('[data-hib-popup]')) return null;
    var root = modal('تسليم بانتظار استلامك', '<div class="hib-win"><ul class="hib-list">' + row(h, inbox) + '</ul>' +
      (blind(inbox, h) ? '<p class="hib-foot">عُدّي المبلغ المُسلَّم واكتبيه؛ تتولى المراجعة المالية أي فرق.</p>' : '') +
      '<footer><button type="button" class="calm-btn outline" data-hib-later>لاحقًا</button></footer></div>', 'data-hib-popup');
    var x = root.querySelector('[data-hib-close]'); x.onclick = function () { if (later) later(); root.__close(); };
    root.querySelector('[data-hib-later]').onclick = function () { if (later) later(); root.__close(); };
    wire(root, [h], function () { root.__close(); refresh(); });
    return root;
  }

  w.SSMPDHandoverInbox = { prep: prep, mine: mine, caps: caps, list: list, cardHtml: cardHtml, mount: mount, feed: feed, popup: popup, open: openWindow, sheet: sheet, countSheet: countSheet, openShiftButton: openShiftButton, needsShift: needsShift, refresh: refresh };
})(window, document);
