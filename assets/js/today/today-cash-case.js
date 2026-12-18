/* «قرار الفرق» — the cash-case sheet of the FM single inbox «للمراجعة اليوم» (P5, cashier-flow plan 2026-12-18 §P5, mockup screen 13,
   owner «موافق» 0141ed1). Lazy: today-review-inbox.js loads it on «قرّر».
   One number (this case's difference, signed) and clear choices:
     shortage → «مصروف على المركز» (shortage_expense) · «على الموظف — دَين يظهر في المرتب» (shortage_employee, only when the server allows it)
     surplus  → «إيراد فروق زيادة الخزينة» (surplus_income)
     «يحتاج مراجعة (اكتب السبب)» → only when the server offers it (row.can_hold), otherwise a pointer to «فروق الخزن».
   Settlement stays TWO people (owner 2026-12-18): «قرّر» files the request (clinic_finance_case_settle 'request' {id, kind, note}); a second
   reviewer approves it in the same inbox (source cash_case_settle). Rows come from clinic_review_inbox requests[] with source 'cash_case'
   (provisional name, Finance 6). ✕ and «رجوع» always (rule 10). */
(function (w, d) {
  'use strict';
  var LOCALE = 'ar-EG-u-nu-latn';
  var KIND = {
    shortage_expense: { label: 'مصروف على المركز', hint: 'يتسجّل العجز مصروفًا على المركز («مصروف عجز الخزينة»).' },
    shortage_employee: { label: 'على الموظف — دَين يظهر في المرتب', hint: 'يُنشأ دَين باسم الموظف يظهر في شاشة المرتب ويُخصم منه.' },
    surplus_income: { label: 'إيراد فروق زيادة الخزينة', hint: 'تتسجّل الزيادة إيرادًا («إيراد فروق زيادة الخزينة»).' }
  };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v, { locale: LOCALE }) : String(v); }
  function signed(v) { var n = Number(v || 0); return '<bdi dir="ltr" class="' + (n < 0 ? 'tri-neg' : 'tri-pos') + '">' + (n < 0 ? '-' : n > 0 ? '+' : '') + money(Math.abs(n)) + '</bdi>'; }
  function uuid() { if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID(); return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  /* the kinds this case accepts: the server's list when it sends one, else by the sign (employee only when the server says so) */
  function kinds(it) {
    if (Array.isArray(it.kinds) && it.kinds.length) return it.kinds.filter(function (k) { return KIND[k]; });
    return Number(it.difference) > 0 ? ['surplus_income'] : ['shortage_expense'];
  }
  function open(it, o) {
    o = o || {};
    var diff = Number(it.difference != null ? it.difference : -Number(it.amount || 0)), ks = kinds(it), hold = it.can_hold === true;
    var facts = '';
    if (it.sent != null) facts += '<div class="tcc-row"><span>المُسلَّم</span>' + '<bdi dir="ltr">' + money(it.sent) + '</bdi></div>';
    if (it.counted != null) facts += '<div class="tcc-row"><span>المستلَم فعلًا' + (it.receiver ? ' (' + esc(it.receiver) + ')' : '') + '</span><bdi dir="ltr">' + money(it.counted) + '</bdi></div>';
    facts += '<div class="tcc-row tcc-diff"><span>' + (it.sent != null ? 'فرق هذا التسليم' : 'الفرق') + '</span>' + signed(diff) + '</div>';
    var choices = ks.map(function (k) { return '<button type="button" class="btn tcc-pick" data-tcc-kind="' + k + '" aria-pressed="false">' + esc(KIND[k].label) + '</button>'; }).join('') +
      (hold ? '<button type="button" class="btn tcc-pick tcc-hold" data-tcc-kind="hold" aria-pressed="false">يحتاج مراجعة (اكتب السبب)</button>' : '');
    var m = d.createElement('div'); m.className = 'tri-modal'; m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('dir', 'rtl'); m.setAttribute('data-tcc', '');
    m.innerHTML = '<div class="tri-box tcc-box"><div class="tri-ch tri-dh"><h3>فرق خزينة — ' + esc(it.by || '') + '</h3><button type="button" class="tri-x" data-tcc-x aria-label="قفل">✕</button></div>' +
      '<p class="tri-muted">' + esc(it.register || '') + (it.shift_label ? ' · ' + esc(it.shift_label) : '') + '</p>' +
      '<div class="tcc-facts">' + facts + '</div>' +
      '<div class="tcc-picks" role="group" aria-label="القرار">' + choices + '</div>' +
      '<p class="tri-note" data-tcc-hint hidden></p>' +
      (hold ? '' : '<p class="tri-muted tcc-more">للمراجعة التفصيلية: «الحسابات» ← «فروق الخزن».</p>') +
      '<form data-tcc-form hidden><label>سبب القرار (إجباري)<input name="note" maxlength="300" placeholder="مثلًا: راجعت الوردية"></label>' +
      '<p class="tri-err" data-tcc-err hidden></p><div class="tri-acts"><button type="submit" class="btn tri-ok" data-tcc-go>تأكيد</button><button type="button" class="btn" data-tcc-back>رجوع</button></div></form>' +
      '<div class="tri-acts" data-tcc-foot><button type="button" class="btn" data-tcc-back>رجوع</button></div></div>';
    var close = function () { m.remove(); if (o.onClose) o.onClose(); };
    m.addEventListener('click', function (e) { if (e.target === m) close(); });
    d.body.appendChild(m);
    m.querySelector('[data-tcc-x]').onclick = close;
    Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-back]'), function (b) { b.onclick = close; });
    var f = m.querySelector('[data-tcc-form]'), hint = m.querySelector('[data-tcc-hint]'), err = m.querySelector('[data-tcc-err]'), foot = m.querySelector('[data-tcc-foot]'), pick = null;
    Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-kind]'), function (b) {
      b.onclick = function () {
        pick = b.getAttribute('data-tcc-kind');
        Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-kind]'), function (x) { x.setAttribute('aria-pressed', x === b ? 'true' : 'false'); });
        hint.hidden = false; hint.textContent = pick === 'hold' ? 'تفضل الحالة مفتوحة مع السبب لحد ما تتراجع.' : KIND[pick].hint + ' بعد «تأكيد» يعتمدها شخص تاني من نفس الصندوق.';
        f.hidden = false; foot.hidden = true; err.hidden = true; f.elements.note.focus();
      };
    });
    f.onsubmit = function (e) {
      e.preventDefault(); if (!pick) return;
      var note = String(f.elements.note.value || '').trim();
      if (note.length < 3) { err.hidden = false; err.textContent = 'اكتب سبب القرار (3 حروف على الأقل)'; return; }
      var go = f.querySelector('[data-tcc-go]'); go.disabled = true; err.hidden = true;
      var call = pick === 'hold' ? rpc('clinic_finance_case_settle', { p_action: 'hold', p_payload: { id: it.id, note: note }, p_token: uuid() })
        : rpc('clinic_finance_case_settle', { p_action: 'request', p_payload: { id: it.id, kind: pick, note: note }, p_token: uuid() });
      call.then(function () { m.remove(); if (o.onDone) o.onDone(pick); }, function (er) { go.disabled = false; err.hidden = false; err.textContent = er.message || 'تعذّر تنفيذ الطلب'; });
    };
    return m;
  }
  w.SSMPDCashCase = { open: open, kinds: kinds };
})(window, document);
