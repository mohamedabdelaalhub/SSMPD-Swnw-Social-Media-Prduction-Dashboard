/* «رجوع فلوس المنصات» (the owner approved the picture 2026-12-25): the platforms' money that was counted with the drawer goes back to its envelope.
   Lazy (?v=1): the inbox opens review() on «افتح وراجع»; «الحسابات ← فروق الخزينة» opens ask() on «رجّعها للظرف».
   Server: clinic_finance_platform_repair (20261224460000): request, then review by another person, never the one in charge of the custody. */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function amt(v) { return '<bdi dir="ltr">' + Number(v || 0).toLocaleString('en-US', { maximumFractionDigits: 2 }) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function plain(v) { return Number(v || 0).toLocaleString('en-US', { maximumFractionDigits: 2 }) + ' ج.م'; }
  function uuid() { if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID(); return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function rpc(action, p, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc('clinic_finance_platform_repair', { p_action: action, p: p || {}, p_token: token || null })).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  function row(label, value, cls) { return '<div><span>' + label + '</span><b' + (cls ? ' class="' + cls + '"' : '') + '>' + value + '</b></div>'; }
  /* the figures, the same in both windows */
  function facts(x) {
    var h = '<div class="ppr-n"><small>من الخزنة الرئيسية لظرف المنصات</small><b>' + amt(x.share) + '</b></div><div class="ppr-kv">';
    if (x.finished) h += '<div><span>الفرق</span><span class="calm-word">اتقفل قبل كده</span></div>';
    else h += row('الزيادة في وردية ' + esc(x.cashier), amt(x.difference)) + row('منها فلوس المنصات', amt(x.share)) + (Number(x.remainder) > 0 ? row('يفضل لقرار لوحده', amt(x.remainder)) : '');
    if (Number(x.shortage) > 0) h += row('عجز قديم في نفس الدرج هيظهر', amt(x.shortage), 'calm-amt late');
    h += '</div>';
    if (Number(x.shortage) > 0) h += '<p data-ppr-short>فلوس المنصات كانت مغطّية عجز قديم في الدرج. لما ترجع لأصحابها، العجز هيتسجّل مصروف على المركز.</p>';
    return h;
  }
  function win(o) {
    var root = d.createElement('div'); root.className = 'calm calm-one ppr'; root.setAttribute('dir', 'rtl'); root.setAttribute('data-ppr', '');
    root.innerHTML = '<dialog class="calm-dlg" aria-labelledby="ppr-t"><div class="calm-dlg-h"><h3 id="ppr-t">رجوع فلوس المنصات</h3><button type="button" class="calm-icon-btn" data-ppr-x aria-label="إغلاق">✕</button></div>' +
      '<div class="calm-dlg-b">' + o.body + '<label data-ppr-note' + (o.note ? '' : ' hidden') + '>' + o.label + '<input class="calm-input" name="ppr_note" maxlength="300" autocomplete="off"></label><p class="calm-word no" data-ppr-err role="alert" hidden></p></div>' +
      '<div class="calm-dlg-f">' + o.foot + '</div></dialog>';
    d.body.appendChild(root);
    var dlg = root.querySelector('dialog'), before = d.activeElement, busy = false, W = {
      root: root, note: root.querySelector('[data-ppr-note]'), input: root.querySelector('input'),
      err: function (m) { var e = root.querySelector('[data-ppr-err]'); e.hidden = !m; e.textContent = m || ''; },
      close: function () { if (busy) return; root.remove(); if (before && before.focus) before.focus(); },
      /* one press at a time; a failure leaves the window open with what the server said */
      run: function (call, ok) {
        if (busy) return; busy = true; W.err(''); root.querySelectorAll('button').forEach(function (b) { b.disabled = true; });
        function free() { busy = false; root.querySelectorAll('button').forEach(function (b) { b.disabled = false; }); }
        call().then(function (r) { free(); W.close(); ok(r); }, function (e) { free(); W.err((e && e.message) || 'حصل خطأ'); if (o.onStale && (e.hint === 'stale' || e.hint === 'case_settled')) o.onStale(); });
      }
    };
    root.querySelector('[data-ppr-x]').onclick = W.close; dlg.addEventListener('cancel', function (e) { e.preventDefault(); W.close(); });
    if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', '');
    return W;
  }
  function need(W) { var v = W.input.value.trim(); if (v.length >= 3) return v; W.err('اكتب السبب (3 حروف على الأقل)'); W.input.focus(); return null; }

  /* the second person. it = the inbox row (source 'platform_repair') */
  function review(it, o) {
    o = o || {};
    var x = { share: it.amount, difference: it.difference, remainder: it.remainder, shortage: it.shortage, finished: it.finished, cashier: it.cashier }, refusing = false;
    var W = win({ onStale: o.onStale, label: 'سبب الرفض', body: facts(x) + '<p>قبل ما توافق، لازم ' + plain(it.amount) + ' تطلع من الخزنة وتتحط في ظرف المنصات.</p><p class="ppr-m">الطلب من: ' + esc(it.by) + (it.reason ? '. السبب: ' + esc(it.reason) : '') + '</p>',
      foot: '<button type="button" class="calm-btn primary" data-ppr-ok>الفلوس طلعت، أوافق</button><button type="button" class="calm-btn quiet" data-ppr-no>أرفض</button>' });
    function send(approve, note) { W.run(function () { return rpc('review', { id: it.id, approve: approve, note: note || '', shortage: Number(it.shortage || 0) }); }, function () { if (o.onDone) o.onDone(approve); }); }
    W.root.querySelector('[data-ppr-ok]').onclick = function () { send(true); };
    W.root.querySelector('[data-ppr-no]').onclick = function () {
      if (!refusing) { refusing = true; W.note.hidden = false; this.textContent = 'أكّد الرفض'; W.input.focus(); return; }
      var v = need(W); if (v) send(false, v);
    };
    return W.root;
  }
  /* the first person, from «فروق الخزينة». x = { id, share, difference, remainder, shortage, finished, cashier } */
  function ask(x, o) {
    o = o || {}; var token = uuid();
    var W = win({ note: true, onStale: o.onStale, label: 'السبب', body: facts(x) + '<p class="ppr-m">بعد الطلب، شخص تاني يوافق والفلوس تطلع من الخزنة الرئيسية. اللي ماسك عهدة المنصات ما يقدرش يوافق.</p>',
      foot: '<button type="button" class="calm-btn primary" data-ppr-send>اطلب رجوعها</button><button type="button" class="calm-btn quiet" data-ppr-back>رجوع</button>' });
    W.root.querySelector('[data-ppr-back]').onclick = W.close;
    W.root.querySelector('[data-ppr-send]').onclick = function () { var v = need(W); if (v) W.run(function () { return rpc('request', { id: x.id, note: v }, token); }, function (r) { if (o.onDone) o.onDone(r); }); };
    W.input.focus(); return W.root;
  }
  w.SSMPDPlatformRepair = { review: review, ask: ask };
})(window, document);
