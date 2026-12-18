/* SSMPD — «تحذير الزيارة الفاضية» (owner 2026-12-05 «اعمل تحذير الزيارة الفاضية»). A WARNING, never a block:
   1) «إنهاء الزيارة» / «خلص» when the visit has no service left (every order cancelled, or none at all) → a window:
        «مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك عايز تقفلها؟»
        «رجوع» (focused, the default) / ✕ / Esc / a click outside → nothing is sent;  «أيوه اقفلها» → the close goes on as before.
      Hooked inside SSMPDVisitSupplies.finishGuard, the one gate every finish button already passes (today board v1 + v2 and
      «تفاصيل الزيارة» → «إنهاء الزيارة»). The visit's orders come from the live read clinic_reception_visit_supplies('list')
      (cancelled orders are not in it). An order still waiting is not «empty»: the server either executes the simple primary
      service by itself or refuses the close until it is executed / cancelled. Any read error → no window (never blocks).
   2) «إلغاء الطلب» on a package session (order.entitlement_id) → before the reason form:
        «دي جلسة من باكيدج المريض — لو اتلغت مش هتتخصم من الباكيدج ومفيش نسبة للدكتور. متأكد؟»
        «رجوع» (default) / ✕ / Esc → no form;  «أيوه الغيها» → the usual «إلغاء خدمة لم تنفذ» form.
   3) «إنهاء الزيارة» while services still wait (owner 2026-12-05 «يطلعله زرار تنفيذ الخدمة في نفس التنبيه … يرجعه مباشرة للتحصيل في
      خطوة واحدة») → «فيه (N) خدمة لسه ماتنفّذتش: …» with «✓ نفّذ وحصّل» (main), «رجوع», «اقفل من غير تنفيذ» and ✕:
        «✓ نفّذ وحصّل» → the SAME «تنفيذ» window (one service) or «✓ تنفيذ الكل» (2+), prefilled as they already are (+ the store when
          there is only one) → after it succeeds the gate runs again (supplies check) and the caller closes the visit with no extra
          confirmation → «حصّل» opens by itself when there is an amount (SSMPDOwed.afterClose); nothing due → «تم».
        «اقفل من غير تنفيذ» → one reason → order_cancel for each waiting service (package-session text shown when one is) → close.
        «رجوع» / ✕ / Esc → nothing. A package session not deducted yet is a waiting service like any other.
   No server change. SSMPDEmptyVisit.ask / isEmpty / finishOk / cancelOk / askOpen / after are exposed for the tests. */
(function (w) {
  'use strict';
  var d = w.document;
  var TEXT = {
    empty: { title: '⚠ زيارة من غير ولا خدمة', msg: 'مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك عايز تقفلها؟', yes: 'أيوه اقفلها' },
    pkg: { title: '⚠ جلسة من الباكيدج', msg: 'دي جلسة من باكيدج المريض — لو اتلغت مش هتتخصم من الباكيدج ومفيش نسبة للدكتور. متأكد؟', yes: 'أيوه الغيها' }
  };
  function css() {
    if (d.getElementById('empty-visit-css')) return;
    var s = d.createElement('style'); s.id = 'empty-visit-css';
    s.textContent = '.emv-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100001;padding:16px}' +
      '.emv{background:#fff;border-radius:16px;max-width:460px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden;font-family:inherit}' +
      '.emv-head{background:#0F369D;color:#fff;display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700}' +
      '.emv-x{background:rgba(255,255,255,.18);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}' +
      '.emv-body{padding:16px;display:grid;gap:14px}' +
      '.emv-msg{margin:0;border:2px solid #F15A22;background:#FFF4EE;border-radius:12px;padding:12px;line-height:1.9;font-size:14px;color:#16212E;font-weight:700}' +
      '.emv-note{margin:0;font-size:13px;color:#16212E;line-height:1.8}.emv-btns{display:flex;gap:8px;flex-wrap:wrap}.emv-btns .btn{flex:1;min-width:140px}';
    d.head.appendChild(s);
  }
  /* kind: 'empty' | 'pkg' → Promise<boolean> (true only on «أيوه …») */
  function ask(kind) {
    var t = TEXT[kind] || TEXT.empty; css();
    return new Promise(function (done) {
      var back = d.createElement('div'); back.className = 'emv-back'; back.setAttribute('data-empty-visit', kind);
      back.innerHTML = '<div class="emv" role="alertdialog" aria-modal="true" aria-labelledby="emv-title" aria-describedby="emv-msg">' +
        '<div class="emv-head"><span id="emv-title">' + t.title + '</span><button type="button" class="emv-x" data-emv-x aria-label="قفل">✕</button></div>' +
        '<div class="emv-body"><p class="emv-msg" id="emv-msg" data-emv-msg>' + t.msg + '</p>' +
        '<div class="emv-btns"><button type="button" class="btn btn-primary" data-emv-back>رجوع</button>' +
        '<button type="button" class="btn btn-danger" data-emv-yes>' + t.yes + '</button></div></div></div>';
      d.body.appendChild(back);
      function finish(v) { d.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish(false); } }
      d.addEventListener('keydown', key, true);
      back.querySelector('[data-emv-yes]').onclick = function () { finish(true); };
      back.querySelector('[data-emv-back]').onclick = function () { finish(false); };
      back.querySelector('[data-emv-x]').onclick = function () { finish(false); };
      back.addEventListener('click', function (e) { if (e.target === back) finish(false); });
      var def = back.querySelector('[data-emv-back]'); if (def && def.focus) def.focus();
    });
  }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (ch) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  /* the visit's orders (cancelled excluded) from the live read; null on any doubt */
  function listOf(workspace, visitId) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c || !workspace || !visitId) return Promise.resolve(null);
    return Promise.resolve(c.rpc('clinic_reception_visit_supplies', { p_workspace: workspace, p_action: 'list', p_payload: { visit_id: visitId } }))
      .then(function (r) {
        if (!r || r.error || !r.data || !Array.isArray(r.data.orders)) return null;
        if (r.data.visit && r.data.visit.status && r.data.visit.status !== 'open') return null;
        return r.data.orders.filter(function (o) { return o && o.status !== 'cancelled'; });
      }, function () { return null; });
  }
  /* true when nothing is left on the visit (all cancelled / none); false on any doubt */
  function isEmpty(workspace, visitId) { return listOf(workspace, visitId).then(function (l) { return !!l && l.length === 0; }); }
  function pkgOf(c, id) { var o = ((c && c.data && c.data.orders) || []).filter(function (x) { return x.id === id; })[0]; return !!(o && o.entitlement_id); }
  /* «فيه (N) خدمة لسه ماتنفّذتش» → Promise<'execute'|'close'|'back'> */
  function askOpen(rows, pkg) {
    css();
    return new Promise(function (done) {
      var names = rows.map(function (o) { return o.name || 'خدمة'; }).join('، ');
      var back = d.createElement('div'); back.className = 'emv-back'; back.setAttribute('data-empty-visit', 'open');
      back.innerHTML = '<div class="emv" role="alertdialog" aria-modal="true" aria-labelledby="emv-title" aria-describedby="emv-msg">' +
        '<div class="emv-head"><span id="emv-title">⚠ فيه خدمة لسه ماتنفّذتش</span><button type="button" class="emv-x" data-emv-x aria-label="قفل">✕</button></div>' +
        '<div class="emv-body"><p class="emv-msg" id="emv-msg" data-emv-msg>فيه (' + rows.length + ') خدمة لسه ماتنفّذتش: ' + esc(names) + '</p>' +
        (pkg ? '<p class="emv-note" data-emv-pkg>فيها جلسة من باكيدج المريض لسه ماتخصمتش — بتتخصم لما تتنفّذ.</p>' : '') +
        '<div class="emv-btns"><button type="button" class="btn btn-primary" data-emv-exec>✓ نفّذ وحصّل</button>' +
        '<button type="button" class="btn" data-emv-back>رجوع</button>' +
        '<button type="button" class="btn btn-danger" data-emv-skip>اقفل من غير تنفيذ</button></div></div></div>';
      d.body.appendChild(back);
      function finish(v) { d.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish('back'); } }
      d.addEventListener('keydown', key, true);
      back.querySelector('[data-emv-exec]').onclick = function () { finish('execute'); };
      back.querySelector('[data-emv-back]').onclick = function () { finish('back'); };
      back.querySelector('[data-emv-skip]').onclick = function () { finish('close'); };
      back.querySelector('[data-emv-x]').onclick = function () { finish('back'); };
      back.addEventListener('click', function (e) { if (e.target === back) finish('back'); });
      var def = back.querySelector('[data-emv-exec]'); if (def && def.focus) def.focus();
    });
  }
  /* «حصّل» on a visit whose services still wait (owner 2026-12-18, variant A — mockup execute-before-collect.html): formal text,
     «✓ نفّذ وحصّل» (default) / «رجوع» / ✕ / Esc / a click outside → 'execute' | 'back'. No «اقفل من غير تنفيذ» here. */
  function askCollect(rows) {
    css();
    return new Promise(function (done) {
      var names = rows.map(function (o) { return o.name || 'خدمة'; }).join('، ');
      var back = d.createElement('div'); back.className = 'emv-back'; back.setAttribute('data-empty-visit', 'collect');
      back.innerHTML = '<div class="emv" role="alertdialog" aria-modal="true" aria-labelledby="emv-c-title" aria-describedby="emv-c-msg">' +
        '<div class="emv-head"><span id="emv-c-title">⚠ توجد (' + rows.length + ') خدمة لم تُنفَّذ بعد — نفِّذها أولاً</span><button type="button" class="emv-x" data-emv-x aria-label="إغلاق">✕</button></div>' +
        '<div class="emv-body"><p class="emv-msg" id="emv-c-msg" data-emv-msg>الخدمات غير المنفّذة: ' + esc(names) + '.</p>' +
        '<p class="emv-note" data-emv-collect-note>التحصيل يتم بعد تنفيذ الخدمة. المبلغ المحصّل عند الوصول (إن وُجد) يُخصم تلقائياً عند التنفيذ.</p>' +
        '<div class="emv-btns"><button type="button" class="btn btn-primary" data-emv-exec>✓ نفّذ وحصّل</button>' +
        '<button type="button" class="btn" data-emv-back>رجوع</button></div></div></div>';
      d.body.appendChild(back);
      function finish(v) { d.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish('back'); } }
      d.addEventListener('keydown', key, true);
      back.querySelector('[data-emv-exec]').onclick = function () { finish('execute'); };
      back.querySelector('[data-emv-back]').onclick = function () { finish('back'); };
      back.querySelector('[data-emv-x]').onclick = function () { finish('back'); };
      back.addEventListener('click', function (e) { if (e.target === back) finish('back'); });
      var def = back.querySelector('[data-emv-exec]'); if (def && def.focus) def.focus();
    });
  }
  /* wait for the window an action opens, then until it closes → Promise<boolean opened> */
  function watch(before) {
    return new Promise(function (done) {
      var t0 = Date.now(), el = null;
      (function tick() {
        if (!el) { var m = d.querySelector('.rx-modal'); if (m && m !== before) el = m; else if (Date.now() - t0 > 4000) return done(false); }
        if (el && !el.isConnected) return done(true);
        w.setTimeout(tick, 60);
      })();
    });
  }
  /* «✓ نفّذ وحصّل» → the existing «تنفيذ» / «✓ تنفيذ الكل» window; resolves {redo:true} once it executed, false otherwise */
  function executeStep(c, visitId, rows) {
    var ran = false, before = d.querySelector('.rx-modal');
    var c2 = Object.assign({}, c, { command: function (a, p, k) { return Promise.resolve(c.command(a, p, k)).then(function (r) { if (a === 'execute' || a === 'execute_many') ran = true; return r; }); } });
    var M = w.SSMPDReceptionModules, XA = w.SSMPDExecuteAll, known = ((c.data && c.data.orders) || []).some(function (o) { return o.id === rows[0].id; });
    var opened = false;
    try {
      if (rows.length > 1 && XA && XA.open) opened = XA.open(c2, visitId) !== false;
      else if (rows.length === 1 && known && M && M.act) { M.act('execute', rows[0].id, c2); opened = true; }
    } catch (e) { opened = false; }
    if (!opened) { toast('افتح «تفاصيل الزيارة» ونفّذ الخدمة من هناك', 'error'); return Promise.resolve(false); }
    w.setTimeout(function () {   /* one store only → choose it (prefill) */
      var m = d.querySelector('.rx-modal'), s = m && m.querySelector('select[name="location_id"]');
      if (s && !s.value) { var opts = Array.prototype.filter.call(s.options, function (o) { return o.value; }); if (opts.length === 1) { s.value = opts[0].value; s.dispatchEvent(new w.Event('change', { bubbles: true })); } }
    }, 120);
    return watch(before).then(function () { return ran ? { redo: true } : false; });
  }
  /* «اقفل من غير تنفيذ» → one reason → order_cancel for each waiting service → {direct:true}; closed → false */
  function cancelStep(c, rows, pkg) {
    if (!c || typeof c.modal !== 'function' || typeof c.command !== 'function') return Promise.resolve(false);
    var saved = false, before = d.querySelector('.rx-modal');
    var body = '<p data-wide data-emv-cancel-msg>الخدمات دي هتتلغي والزيارة تتقفل: ' + esc(rows.map(function (o) { return o.name || 'خدمة'; }).join('، ')) + '.</p>' +
      (pkg ? '<p data-wide class="emv-note">' + TEXT.pkg.msg + '</p>' : '') +
      '<label data-wide>سبب إلغاء الخدمات المستنية<input name="reason" type="text" required minlength="3"></label>';
    var m = c.modal('اقفل من غير تنفيذ', body, function (v) {
      var reason = String(v.reason || '').trim(); if (reason.length < 3) return Promise.reject(new Error('اكتب سبب الإلغاء'));
      return rows.reduce(function (p, o) { return p.then(function () { return c.command('order_cancel', { id: o.id, reason: reason }, w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : undefined); }); }, Promise.resolve())
        .then(function (r) { saved = true; return r; });
    }, function () {}, { ok: 'ألغي الخدمات واقفل', cancel: 'رجوع', danger: true });
    if (!m) return Promise.resolve(false);
    return watch(before).then(function () { return saved ? { direct: true } : false; });
  }
  /* finishGuard hook: chk = clinic_reception_finish_check result →
     Promise<false (stop) | true (go on as before) | {redo:true} (executed: run the gate again) | {direct:true} (close now)> */
  function finishOk(workspace, chk, c) {
    if (!chk || !chk.visit_id) return Promise.resolve(true);
    var visitId = chk.visit_id;
    return listOf(workspace, visitId).then(function (l) {
      if (!l) return true;
      if (l.length === 0) return ask('empty');
      var waiting = l.filter(function (o) { return o.status === 'ordered'; });
      if (!waiting.length || !c) return true;
      var pkg = waiting.some(function (o) { return pkgOf(c, o.id); });
      return askOpen(waiting, pkg).then(function (ans) {
        if (ans === 'execute') return executeStep(c, visitId, waiting);
        if (ans === 'close') return cancelStep(c, waiting, pkg);
        return false;
      });
    });
  }
  /* after a direct close: «حصّل» when there is an amount (SSMPDOwed.afterClose), otherwise «تم» */
  function after(o) {
    var O = w.SSMPDOwed;
    return Promise.resolve(O && O.afterClose ? O.afterClose(o) : null).then(function (r) { if (!r) toast('تم — الزيارة اتقفلت'); return r; }, function () { toast('تم — الزيارة اتقفلت'); return null; });
  }
  /* «إلغاء الطلب»: order → Promise<boolean> */
  function cancelOk(order) { return order && order.entitlement_id ? ask('pkg') : Promise.resolve(true); }
  w.SSMPDEmptyVisit = { ask: ask, isEmpty: isEmpty, finishOk: finishOk, cancelOk: cancelOk, askOpen: askOpen, after: after, TEXT: TEXT,
    askCollect: askCollect, executeStep: executeStep };
})(window);
