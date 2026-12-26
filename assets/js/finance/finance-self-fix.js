/* «الموظف يصلّح غلطته بنفسه» (owner 2026-12-24; his yes on the picture the same day). Lazy: fix-visit-money.js (receipts) and
   reception-shift-expenses.js (expenses) load it. Server: public.clinic_reception_self_fix (20261224140000) — my own receipt / my own shift
   expense, my shift still open, a written reason; it is corrected at once and the finance manager reviews it afterwards.
     method(ctx, ws, done)   «طريقة الدفع غلط»: one sheet, one button «صلّح دلوقتي». A non-cash method needs its number and photo.
     expense(x, ws, done)    «إلغاء مصروف»: the money goes back to the drawer's book.
   Every sheet has ✕; Esc and a tap outside close it too. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSelfFix) return;
  var METHOD = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', wallet: 'محفظة', bank: 'تحويل بنكي' };
  var PLACE = { cash: 'الدرج', pos: 'الفيزا', instapay: 'إنستا باي', wallet: 'المحفظة', bank: 'البنك' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney.format(Number(n) || 0, { unit: 'ج.م' }); }
  function time(v) { var t = new Date(v); return isNaN(t) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }).format(t); }
  function uuid() { return w.crypto.randomUUID(); }
  function rpc(ws, action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc('clinic_reception_self_fix', { p_workspace: ws, p_action: action, p_payload: payload, p_token: token }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r && r.data; });
  }
  function css() {
    if (w.SSMPDLazy && w.SSMPDLazy.css) w.SSMPDLazy.css('assets/css/simple-shifts.css?v=h-e38a7da63bed').catch(function () {});
    if (d.getElementById('slf-css')) return;
    var s = d.createElement('style'); s.id = 'slf-css';
    s.textContent = '.ss-dim.slf{z-index:100002}.slf form,.slf .slf-l{display:grid;gap:12px}.slf .slf-l{gap:6px;font-weight:700;font-size:13.5px}' +
      '.slf-o{display:flex;justify-content:space-between;align-items:center;gap:8px;border:1px solid var(--c-border);border-radius:12px;padding:10px 14px;min-height:48px;background:#fff;width:100%;font:inherit;text-align:start;color:var(--c-dark)}' +
      'button.slf-o{cursor:pointer}.slf-o[aria-pressed="true"]{border:2px solid var(--c-primary);background:#F3F6FD}.slf-o b{display:block;font-size:15px}.slf-o small{color:#5B6472;font-size:12.5px;font-weight:400}' +
      '.slf-c{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}.slf-c button{min-height:46px;border:1px solid var(--c-border);border-radius:12px;background:#fff;font:inherit;font-weight:700;font-size:14px;color:var(--c-dark);cursor:pointer}' +
      '.slf-c button[aria-pressed="true"]{background:var(--c-primary);color:#fff;border-color:var(--c-primary)}.slf-c button:disabled{opacity:.45;cursor:default}' +
      '.slf .slf-in{min-height:46px;border:1px solid var(--c-border);border-radius:12px;padding:0 12px;font:inherit;font-size:14.5px;font-weight:400;width:100%;box-sizing:border-box;background:#fff}.slf [hidden]{display:none!important}';
    d.head.appendChild(s);
  }
  function sheet(title) {
    css(); var old = d.querySelector('[data-slf]'), from = d.activeElement; if (old) old.remove();
    var m = d.createElement('div'); m.className = 'ss-dim slf'; m.setAttribute('data-slf', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', title); m.dir = 'rtl';
    m.innerHTML = '<section class="ss-sheet"><header><h2>' + esc(title) + '</h2><button type="button" class="ss-x" data-slf-x aria-label="قفل">✕</button></header><div class="ss-body" data-slf-b></div></section>';
    function close() { d.removeEventListener('keydown', key, true); m.remove(); try { from.focus(); } catch (_) {} }
    function key(e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } }
    d.body.appendChild(m); d.addEventListener('keydown', key, true);
    m.querySelector('[data-slf-x]').onclick = close; m.addEventListener('click', function (e) { if (e.target === m) close(); });
    return { el: m, body: m.querySelector('[data-slf-b]'), close: close };
  }
  function finished(W, text, done) {
    W.body.innerHTML = '<div class="ss-done" data-slf-done><i aria-hidden="true">✓</i><h3>اتصلّح</h3><p>' + esc(text) + '</p><p class="ss-mut">المدير المالي هيراجعها بعدين. مش محتاج تعمل حاجة تانية.</p></div>' +
      '<button type="button" class="ss-btn" data-slf-ok>تمام</button>';
    var ok = W.body.querySelector('[data-slf-ok]'); ok.onclick = W.close; ok.focus();
    if (done) done();
  }
  /* one key for one set of answers: a retry after a lost connection cannot correct twice, and a changed answer is a new operation */
  function keys() { var last = '', k = ''; return function (p) { var s = JSON.stringify(p); if (s !== last) { last = s; k = uuid(); } return k; }; }
  function fail(form, e) { var p = form.querySelector('[data-slf-err]'); p.textContent = (e && e.message) || 'حصل خطأ'; p.hidden = false; }

  function method(ctx, ws, done) {
    var W = sheet('طريقة الدفع غلط'), mine = ctx.self || {}, list = (ctx.receipts || []).filter(function (r) { return mine[r.id]; }), cur = list[0], key = keys(), P = w.SSMPDPaymentProof;
    if (!cur) { W.body.innerHTML = '<p>مفيش إيصال ليك في ورديتك على الزيارة دي.</p>'; return W; }
    W.body.innerHTML = '<form novalidate><div class="slf-l" data-slf-list>' + list.map(function (r) {
      var tag = list.length > 1 ? 'button type="button"' : 'div';
      return '<' + tag + ' class="slf-o" data-slf-rc="' + esc(r.id) + '"><span><b>إيصال <bdi dir="ltr">' + esc(r.receipt_no || '') + '</bdi></b><small>مسجّل ' + esc(METHOD[r.method] || r.method) + ' · ' + esc(time(r.created_at)) + '</small></span><b>' + esc(money(r.amount)) + '</b></' + tag.split(' ')[0] + '>';
    }).join('') + '</div>' +
      '<div class="slf-l" role="group" aria-label="الصح إيه؟"><span>الصح إيه؟</span><div class="slf-c">' + Object.keys(METHOD).map(function (k) { return '<button type="button" data-slf-m="' + k + '" aria-pressed="false">' + METHOD[k] + '</button>'; }).join('') + '</div></div>' +
      '<input type="hidden" name="method" value="cash"><input type="hidden" name="patient_file" value="' + esc(ctx.file_no || '') + '">' +
      '<label class="slf-l" data-slf-ref hidden>رقم العملية<input class="slf-in" name="reference" maxlength="80" autocomplete="off"></label>' + P.field() +
      '<label class="slf-l">السبب<input class="slf-in" name="reason" maxlength="300" autocomplete="off" placeholder="مثلاً: المريض حوّل، وأنا كتبتها كاش"></label>' +
      '<p class="ss-err" data-slf-err role="alert" hidden></p><button type="submit" class="ss-btn">صلّح دلوقتي</button><p class="ss-mut" data-slf-calc hidden></p></form>';
    var f = W.body.querySelector('form'), chosen = '', send = f.querySelector('[type=submit]');
    P.bind(f);
    function paint() {
      f.querySelectorAll('button[data-slf-rc]').forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-slf-rc') === cur.id)); });
      f.querySelectorAll('[data-slf-m]').forEach(function (b) { var k = b.getAttribute('data-slf-m'); b.disabled = k === cur.method; b.setAttribute('aria-pressed', String(k === chosen)); });
      f.querySelector('[data-slf-ref]').hidden = !chosen || chosen === 'cash';
      var c = f.querySelector('[data-slf-calc]'); c.hidden = !chosen;
      if (chosen) c.textContent = PLACE[cur.method] + ' هيقل ' + money(cur.amount) + '، و' + PLACE[chosen] + ' هيزيد ' + money(cur.amount) + '.';
    }
    function choose(k) { chosen = k; f.elements.method.value = k || 'cash'; f.elements.method.dispatchEvent(new w.Event('change', { bubbles: true })); paint(); }
    f.querySelectorAll('button[data-slf-rc]').forEach(function (b) { b.onclick = function () { cur = list.filter(function (r) { return r.id === b.getAttribute('data-slf-rc'); })[0]; choose(''); }; });
    f.querySelectorAll('[data-slf-m]').forEach(function (b) { b.onclick = function () { choose(b.getAttribute('data-slf-m')); }; });
    f.onsubmit = function (e) {
      e.preventDefault(); f.querySelector('[data-slf-err]').hidden = true;
      var why = f.elements.reason.value.trim(), ref = f.elements.reference.value.trim(), file = f.elements.proof_file.files && f.elements.proof_file.files[0], rc = cur, to = chosen;
      if (!to) return fail(f, new Error('اختار طريقة الدفع الصح'));
      if (to !== 'cash' && ref.length < 3) return fail(f, new Error('اكتب رقم العملية'));
      if (to !== 'cash' && !file) return fail(f, new Error('ارفع صورة إيصال الماكينة أو التحويل'));
      if (why.length < 5) return fail(f, new Error('اكتب السبب (5 حروف على الأقل)'));
      send.disabled = true;
      Promise.resolve(to === 'cash' ? '' : P.upload(ws, to, ref, file)).then(function (r) {
        var p = { id: rc.id, method: to, reason: why }; if (to !== 'cash') p.reference = r;
        return rpc(ws, 'method', p, key(p));
      }).then(function () { finished(W, 'إيصال ' + (rc.receipt_no || '') + ' بقى ' + METHOD[to] + ' بدل ' + METHOD[rc.method] + '.', done); }, function (x) { send.disabled = false; fail(f, x); });
    };
    paint();
    return W;
  }

  function expense(x, ws, done) {
    var W = sheet('إلغاء مصروف'), key = keys();
    W.body.innerHTML = '<form novalidate><div class="slf-o"><span><b>' + esc(x.item || 'مصروف') + '</b><small>' + esc([x.reason, time(x.at)].filter(Boolean).join(' · ')) + '</small></span><b>' + esc(money(x.amount)) + '</b></div>' +
      '<label class="slf-l">السبب<input class="slf-in" name="reason" maxlength="300" autocomplete="off" placeholder="مثلاً: اتسجل مرتين"></label>' +
      '<p class="ss-err" data-slf-err role="alert" hidden></p><button type="submit" class="ss-btn">إلغاء المصروف</button><p class="ss-mut">الـ ' + esc(money(x.amount)) + ' هترجع لحساب الدرج.</p></form>';
    var f = W.body.querySelector('form'), send = f.querySelector('[type=submit]');
    f.onsubmit = function (e) {
      e.preventDefault(); f.querySelector('[data-slf-err]').hidden = true;
      var why = f.elements.reason.value.trim(); if (why.length < 5) return fail(f, new Error('اكتب السبب (5 حروف على الأقل)'));
      var p = { id: x.id, reason: why }; send.disabled = true;
      rpc(ws, 'expense', p, key(p)).then(function () { finished(W, 'المصروف اتلغى، والـ ' + money(x.amount) + ' رجعت لحساب الدرج.', done); }, function (z) { send.disabled = false; fail(f, z); });
    };
    f.elements.reason.focus();
    return W;
  }
  w.SSMPDSelfFix = { method: method, expense: expense };
})(window, document);
