/* «مواعيد الإشعارات» (owner 2026-12-27 «خلي مواعيد الاشعارات اعداد في لوحة التحكم اقدر اتحكم فيها انا»; help 'push-hours'): when the phone notifications of
   «كلود بيسألك» may arrive. The window behind the card in «لوحة التحكم» (management/admin-workspace.js adds the card only when the server answers
   claude_push_hours, which it does for the owner's account alone, and loads this file at the first press).
   - The team: «في أي وقت», or from / to. A start after the end = until that hour of the next day. His own notifications: any time, unless he switches his own hours on.
   - «شغال دلوقتي» is what the server has saved, never what is being typed. → / ✕ / Esc / a press outside close it, nothing is saved without «حفظ».
   Server: 20261227180000 (claude_push_hours, claude_push_hours_save); it checks everything again and writes who changed what. */
(function (w, d) {
  'use strict';
  if (w.SSMPDPushHours) return;
  var S = { now: null, set: null, busy: false, wait: false, err: '', ok: false, how: false }, dlg = null, from = null;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var BACK = svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), X = svg('<path d="M6 6l12 12M18 6L6 18"/>');
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function rpc(name, a) { return Promise.resolve(w.SSMPDDb.client.rpc(name, a || {})).then(function (r) { if (r.error) throw new Error(r.error.message || ''); return r.data; }); }
  function say(e, t) { return /[\u0600-\u06ff]/.test(e && e.message || '') ? e.message : t; }   // the server's own words; anything technical → ours

  /* 14:30 → «2:30 الضهر» */
  function hour(t) {
    var h = +t.slice(0, 2), m = t.slice(3, 5);
    return (h % 12 || 12) + (m === '00' ? '' : ':' + m) + ' ' + (h < 3 ? 'بالليل' : h < 5 ? 'الفجر' : h < 12 ? 'الصبح' : h < 15 ? 'الضهر' : h < 18 ? 'العصر' : h < 20 ? 'المغرب' : 'بالليل');
  }
  function span(a, b) { return 'من ' + hour(a) + ' لـ ' + hour(b) + (a > b && b !== '00:00' ? ' (تاني يوم)' : ''); }
  function nowLine() { var n = S.now; return '<p>الفريق: <b>' + (n.any ? 'في أي وقت' : span(n.from, n.to)) + '</b></p><p>إنت: <b>' + (n.own ? span(n.own_from, n.own_to) : 'في أي وقت') + '</b></p>'; }

  function sw(k, on, label) { return '<div class="phr-sw"><span id="phr-' + k + '">' + label + '</span><button type="button" class="preferences-toggle" role="switch" data-phr="' + k + '" aria-labelledby="phr-' + k + '" aria-checked="' + on + '"></button></div>'; }
  /* each time has its own spoken name (and its own help): «من» alone would be the same field of another screen */
  function time(word, input, k) { return '<div><span aria-hidden="true">' + word + '</span>' + input + ' name="' + k + '" value="' + esc(S.set[k]) + '"></div>'; }
  function teamTimes() { return '<div class="phr-times">' + time('من', '<input type="time" class="calm-input" aria-label="إشعارات الفريق من الساعة"', 'from') + time('إلى', '<input type="time" class="calm-input" aria-label="إشعارات الفريق لحد الساعة"', 'to') + '</div>'; }
  function ownTimes() { return '<div class="phr-times">' + time('من', '<input type="time" class="calm-input" aria-label="إشعاراتك إنت من الساعة"', 'own_from') + time('إلى', '<input type="time" class="calm-input" aria-label="إشعاراتك إنت لحد الساعة"', 'own_to') + '</div>'; }
  function same() { return ['any', 'from', 'to', 'own', 'own_from', 'own_to'].every(function (k) { return S.set[k] === S.now[k]; }); }
  function body() {
    if (!S.now) return S.err ? '<p class="calm-word no" role="alert">' + esc(S.err) + '</p><button type="button" class="calm-btn outline" data-phr="again">جرّب تاني</button>' : '<p class="phr-mut" role="status">بيحمّل…</p>';
    return '<section class="phr-now"><h4>شغال دلوقتي</h4>' + nowLine() + '</section>' +
      '<section class="phr-part"><h4>إشعارات الفريق</h4>' + sw('any', S.set.any, 'في أي وقت') + (S.set.any ? '' : teamTimes()) + '</section>' +
      '<section class="phr-part"><h4>إشعاراتك إنت</h4>' + sw('own', S.set.own, 'مواعيد محددة ليا') + (S.set.own ? ownTimes() : '') + '</section>' +
      '<details class="phr-how"' + (S.how ? ' open' : '') + '><summary>إزاي؟</summary><p>دي مواعيد إشعارات الموبايل لأسئلة الدعم الفني بس. السؤال نفسه بيظهر في الداشبورد على طول.</p><p>السؤال اللي ييجي بره المواعيد ما بيضيعش: إشعاره بيوصل أول ما المواعيد تبدأ، لو لسه من غير رد.</p><p>لو «إلى» قبل «من»، يبقى لحد تاني يوم. مثلاً من 2 الضهر لـ 2 بالليل.</p><p>لو حددت مواعيد ليك، تذكير 9 الصبح بيستنى لحد ما مواعيدك تبدأ. لو مواعيدك بتخلص قبل 9 الصبح، التذكير مش هيوصل على الموبايل، وهتلاقيه في الجرس.</p></details>';
  }
  function foot() { return S.now ? '<p class="phr-say" role="status">' + (S.err ? '<span class="calm-word no">' + esc(S.err) + '</span>' : S.ok ? '<span class="calm-word ok">اتحفظ</span>' : '') + '</p><button type="button" class="calm-btn primary" data-phr="save"' + (S.busy || same() ? ' disabled' : '') + '>' + (S.busy ? 'لحظة…' : 'حفظ') + '</button>' : ''; }
  function paint(focus) {
    if (!dlg) return; dlg.querySelector('.calm-dlg-b').innerHTML = body(); paintFoot();
    var el = focus && dlg.querySelector('[data-phr="' + focus + '"]'); if (el) el.focus();
  }
  function paintFoot() { var f = dlg.querySelector('.calm-dlg-f'); f.innerHTML = foot(); f.hidden = !S.now; }
  function copy(o) { return { any: o.any, from: o.from, to: o.to, own: o.own, own_from: o.own_from, own_to: o.own_to }; }

  function load() {
    if (S.wait) return Promise.resolve(); S.wait = true; S.now = null; S.err = ''; S.ok = false; paint();
    return rpc('claude_push_hours').then(function (r) { if (!r) throw new Error('مواعيد الإشعارات من حساب المالك بس'); S.now = copy(r); S.set = copy(r); }).catch(function (e) { S.err = say(e, 'ما قدرناش نجيب المواعيد. اتأكد إن النت شغال وجرّب تاني.'); })
      .then(function () { S.wait = false; paint(); });
  }
  function save() {
    if (S.busy || !S.now || same()) return Promise.resolve(); var s = S.set; S.err = ''; S.ok = false;
    // a pair that is not in use is not his to fix now: what is saved stays
    if (s.any && (!s.from || !s.to || s.from === s.to)) { s.from = S.now.from; s.to = S.now.to; }
    if (!s.own && (!s.own_from || !s.own_to || s.own_from === s.own_to)) { s.own_from = S.now.own_from; s.own_to = S.now.own_to; }
    if (!s.from || !s.to || !s.own_from || !s.own_to) { S.err = 'اكتب الوقت «من» و«إلى»'; paintFoot(); return Promise.resolve(); }
    if (s.from === s.to || s.own_from === s.own_to) { S.err = 'وقت البداية والنهاية زي بعض. غيّر واحد منهم' + (s.from === s.to ? '، أو اختار «في أي وقت».' : '.'); paintFoot(); return Promise.resolve(); }
    S.busy = true; paintFoot(); dlg.querySelectorAll('.calm-dlg-b input,.calm-dlg-b [role=switch]').forEach(function (x) { x.disabled = true; });
    return rpc('claude_push_hours_save', { p_any: s.any, p_from: s.from, p_to: s.to, p_own: s.own, p_own_from: s.own_from, p_own_to: s.own_to }).then(function (r) { S.now = copy(r); S.set = copy(r); S.ok = true; })
      .catch(function (e) { S.err = say(e, 'ما اتحفظش. اتأكد إن النت شغال وجرّب تاني.'); }).then(function () { S.busy = false; paint(); });
  }

  function build() {
    if (dlg && dlg.isConnected) return;
    var root = d.createElement('div'); root.className = 'calm calm-one phr-root';
    root.innerHTML = '<dialog class="calm-dlg" data-push-hours aria-labelledby="phr-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-phr="close" aria-label="رجوع" title="رجوع">' + BACK + '</button><h3 id="phr-t">مواعيد الإشعارات</h3><button type="button" class="calm-icon-btn" data-phr="close" aria-label="قفل" title="قفل">' + X + '</button></div><div class="calm-dlg-b"></div><div class="calm-dlg-f"></div></dialog>';
    d.body.appendChild(root); dlg = root.firstChild;
    dlg.addEventListener('click', function (e) {
      if (e.target === dlg) { var r = dlg.getBoundingClientRect(); if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) close(); return; }
      var b = e.target.closest('[data-phr]'), k = b && b.getAttribute('data-phr'); if (!k || b.disabled) return;
      if (k === 'close') return close(); if (k === 'again') return load(); if (k === 'save') return save();
      S.set[k] = !S.set[k]; S.err = ''; S.ok = false; paint(k);
    });
    dlg.addEventListener('input', function (e) { if (!e.target.name || !(e.target.name in S.set)) return; S.set[e.target.name] = e.target.value.slice(0, 5); S.err = ''; S.ok = false; paintFoot(); });
    dlg.addEventListener('toggle', function (e) { if (e.target.matches('.phr-how')) S.how = e.target.open; }, true);
    dlg.addEventListener('close', function () { if (from && from.isConnected) from.focus(); });
  }
  function open() { build(); from = d.activeElement; S.how = false; if (!dlg.open) { if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); } return load(); }
  function close() { if (!dlg) return; if (dlg.close) dlg.close(); else dlg.removeAttribute('open'); }
  w.SSMPDPushHours = { open: open, close: close, span: span };
})(window, document);
