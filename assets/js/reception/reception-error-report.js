/* «في غلطة» — the reception REPORTS a mistake on a visit to the accounts (owner 2026-12-06 «١أ ٢ب ٣ 30 يوم وخصم من الجاي»;
   mockup docs/ui-references/mockups/accounting-corrections.html, screen 1; server public.clinic_finance_corrections 'report' / 'mine',
   mig 20261206700000). The reception edits nothing: type (خدمة غلط / دوا غلط / سعر غلط / مصدر غلط / تاني) + what happened → «ابعت البلاغ».
   The accounts (Mariam) make the correction, the financial manager approves («بلاغات الغلطات», finance-corrections.js).
   Also the shared rule for the screens: receptionOnly() = a reception login without accountant / financial manager / GM / super admin —
   for it «تصحيح طريقة الدفع» / «تصحيح مبلغ إيصال» / «تصحيح المصدر» are hidden (the server refuses them: owner order 1أ).
   Entry points: fix-visit.js (panel «في غلط في زيارة أو حساب مريض») and patient-actions.js («إيه اللي غلط؟»). The sheet has ✕ and «رجوع». */
(function (w, d) {
  'use strict';
  if (w.SSMPDErrorReport) return;
  var KINDS = [['service', 'خدمة غلط'], ['medicine', 'دوا غلط'], ['price', 'سعر غلط'], ['source', 'مصدر غلط'], ['other', 'تاني']];
  var STATUS = { open: ['عند الحسابات', 'warn'], sent: ['اتعدّل — مستني اعتماد', 'warn'], done: ['اتصلّح ✓', 'ok'], refund_due: ['اتصلّح — الفلوس هترجع للمريض', 'ok'], no_fix: ['الحسابات قالت مفيش غلطة', 'info'] };
  var FINANCE = ['accountant', 'financial_manager', 'general_manager', 'super_admin'];
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function roles() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) return []; return w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; }
  function receptionOnly() { var r = roles(); return r.indexOf('reception') !== -1 && !FINANCE.some(function (x) { return r.indexOf(x) !== -1; }); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function rpc(action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_corrections', { p_action: action, p_payload: payload || {}, p_token: null }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r && r.data; });
  }
  function close() { var m = d.querySelector('[data-er]'); if (m) m.remove(); d.removeEventListener('keydown', onKey); }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function mineHtml(rows) {
    if (!rows || !rows.length) return '';
    return '<div class="er-mine" data-er-mine><b>بلاغاتك على الزيارة دي</b>' + rows.map(function (r) {
      var s = STATUS[r.status] || [r.status, 'info'], k = KINDS.filter(function (x) { return x[0] === r.kind; })[0];
      return '<div class="er-mi"><span class="er-st is-' + s[1] + '">' + esc(s[0]) + '</span><span>' + esc(k ? k[1] : r.kind) + ' · ' + esc(when(r.reported_at)) + '</span>' +
        (r.closed_note || r.decision_note ? '<small>' + esc(r.closed_note || r.decision_note) + '</small>' : '') + '</div>';
    }).join('') + '</div>';
  }
  /* open the sheet for one visit (appointment id). label = «المريض · الدكتور · الخدمة» shown under the title. */
  function open(appointmentId, label, opts) {
    close(); opts = opts || {};
    var m = d.createElement('div'); m.className = 'er-sheet calm'; m.setAttribute('data-er', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', 'في غلطة في الزيارة دي');
    m.innerHTML = '<div class="er-box"><div class="er-h"><div><b>في غلطة في الزيارة دي</b><small>' + esc(label || '') + '</small></div>' +
      '<button type="button" class="er-x" data-er-close aria-label="قفل">✕</button></div>' +
      '<div class="er-l">نوع الغلطة</div><div class="er-chips" data-er-kinds>' + KINDS.map(function (k) { return '<button type="button" class="er-chip" data-er-kind="' + k[0] + '" aria-pressed="false">' + esc(k[1]) + '</button>'; }).join('') + '</div>' +
      '<button type="button" class="er-btn primary" data-er-source hidden>صلّح المصدر بنفسك دلوقتي</button>' +
      '<label class="er-l" for="er-desc">اكتب اللي حصل <em>(إجباري)</em></label><textarea id="er-desc" class="er-in" data-er-desc rows="3" maxlength="500" placeholder="مثلاً: الحالة جاية من فيزيتا واتسجّلت «غير معروف»"></textarea>' +
      '<p class="er-hint">البلاغ بيروح للحسابات. إنت مش هتعدّل حاجة، والفاتورة والخزنة زي ما هم لحد ما المدير المالي يعتمد التعديل.</p>' +
      '<p class="er-err" data-er-err hidden></p>' +
      '<div class="er-foot"><button type="button" class="er-btn primary" data-er-send disabled>ابعت البلاغ</button><button type="button" class="er-btn" data-er-back>رجوع</button></div>' +
      '<div data-er-mine-host></div></div>';
    d.body.appendChild(m);
    var kind = null, desc = m.querySelector('[data-er-desc]'), send = m.querySelector('[data-er-send]'), err = m.querySelector('[data-er-err]');
    function paint() { send.disabled = !(kind && String(desc.value || '').trim().length >= 5); }
    /* owner 2026-12-24: the visit I opened in my open shift → I correct its source myself (source-fix.js); the server says whether it is mine */
    var S = w.SSMPDSourceFix, own = null, sb = m.querySelector('[data-er-source]');
    function source() {
      sb.hidden = true; if (kind !== 'source' || !receptionOnly() || !S || !S.direct) return;
      own = own || S.direct(appointmentId); own.then(function (ok) { sb.hidden = !(ok && kind === 'source'); });
    }
    sb.onclick = function () { close(); S.request(appointmentId, '', { label: label }); };
    m.querySelectorAll('[data-er-kind]').forEach(function (b) {
      b.onclick = function () { kind = b.getAttribute('data-er-kind'); m.querySelectorAll('[data-er-kind]').forEach(function (x) { var on = x === b; x.classList.toggle('on', on); x.setAttribute('aria-pressed', on ? 'true' : 'false'); }); source(); paint(); };
    });
    desc.oninput = paint;
    /* opened with the kind and the words already filled (fix-visit-money.js); the employee reads them and presses «ابعت البلاغ» */
    if (opts.text) desc.value = String(opts.text).slice(0, 500);
    if (opts.kind) { var pre = m.querySelector('[data-er-kind="' + opts.kind + '"]'); if (pre) pre.onclick(); }
    m.querySelector('[data-er-close]').onclick = close;
    m.querySelector('[data-er-back]').onclick = function () { close(); if (opts.onBack) opts.onBack(); };
    m.addEventListener('click', function (e) { if (e.target === m) close(); });
    d.addEventListener('keydown', onKey);
    send.onclick = function () {
      send.disabled = true; err.hidden = true;
      rpc('report', { appointment_id: appointmentId, kind: kind, description: String(desc.value || '').trim() }).then(function () {
        toast('البلاغ اتبعت للحسابات ✓');
        var box = m.querySelector('.er-box');
        box.innerHTML = '<div class="er-h"><div><b>البلاغ اتبعت للحسابات ✓</b><small>' + esc(label || '') + '</small></div><button type="button" class="er-x" data-er-close aria-label="قفل">✕</button></div>' +
          '<p class="er-done" data-er-done>الحسابات هتراجع وتعدّل، والمدير المالي يعتمد. مش محتاج تعمل حاجة تانية — حالة البلاغ بتظهر هنا.</p>' +
          '<div class="er-foot"><button type="button" class="er-btn primary" data-er-ok>تمام</button></div><div data-er-mine-host></div>';
        box.querySelector('[data-er-close]').onclick = close; box.querySelector('[data-er-ok]').onclick = close;
        loadMine(m, appointmentId);
        if (opts.onSent) opts.onSent();
      }, function (e) { err.hidden = false; err.textContent = e.message || 'حصل خطأ'; paint(); });
    };
    loadMine(m, appointmentId);
    setTimeout(function () { try { m.querySelector('[data-er-kind]').focus(); } catch (_) {} }, 0);
    return m;
  }
  function loadMine(m, appointmentId) {
    return rpc('mine', { appointment_id: appointmentId }).then(function (x) { var h = m.querySelector('[data-er-mine-host]'); if (h && m.isConnected) h.innerHTML = mineHtml(x && x.rows); }, function () {});
  }
  w.SSMPDErrorReport = { open: open, close: close, receptionOnly: receptionOnly, KINDS: KINDS };
})(window, document);
