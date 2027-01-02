/* «قرار الفرق» — the cash-case sheet of the FM single inbox «للمراجعة اليوم» (P5, cashier-flow plan 2026-12-18 §P5, mockup screen 13,
   owner «موافق» 0141ed1). Lazy: today-review-inbox.js loads it on «قرّر».
   One number (this case's difference, signed) and clear choices:
     shortage → «مصروف على المركز» (center) · «على الموظف — دَين يظهر في المرتب» (employee, unless kinds[] leaves it out)
     surplus  → «إيراد فروق زيادة الخزينة» (center)
     «يحتاج مراجعة (اكتب السبب)» → needs_review (the note is recorded, the case stays open).
   One call: clinic_finance_case_decide(p_id, p_choice center|employee|needs_review, p_note ≥3, p_token) — Finance 6 #1582; it runs the
   missing case steps and files the settlement request. Settlement stays TWO people (owner 2026-12-18): a second reviewer approves it in
   the same inbox (source cash_case_settle, #1579). Rows: clinic_review_inbox requests[] source 'cash_case'. ✕ and «رجوع» always (rule 10). */
(function (w, d) {
  'use strict';
  var LOCALE = 'ar-EG-u-nu-latn';
  /* clinic_finance_case_decide p_choice (Finance 6 #1582): it runs the missing case steps, then files the settlement request */
  var CHOICE = {
    center_short: { choice: 'center', label: 'مصروف على المركز', hint: 'يتسجّل العجز مصروفًا على المركز («مصروف عجز الخزينة»).' },
    employee: { choice: 'employee', label: 'على الموظف — دَين يظهر في المرتب', hint: 'يُسجَّل العجز دَينًا على كاشير الوردية، ويظهر في شاشة المرتب ويُخصم منه.' },
    center_surplus: { choice: 'center', label: 'إيراد فروق زيادة الخزينة', hint: 'تتسجّل الزيادة إيرادًا («إيراد فروق زيادة الخزينة»).' },
    platform: { choice: 'platform', label: 'فلوس المنصات اتعدّت مع الدرج' },
    needs_review: { choice: 'needs_review', label: 'يحتاج مراجعة (اكتب السبب)', hint: 'تفضل الحالة مفتوحة، ويتسجّل السبب لحد ما تتراجع.' }
  };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v, { locale: LOCALE }) : String(v); }
  function signed(v) { var n = Number(v || 0); return '<bdi dir="ltr" class="' + (n < 0 ? 'tri-neg' : 'tri-pos') + '">' + (n < 0 ? '-' : n > 0 ? '+' : '') + money(Math.abs(n)) + '</bdi>'; }
  function uuid() { if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID(); return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  /* the choices for this case: a surplus → income or review; a shortage → center, employee (unless the server's kinds[] leave it out), review */
  var DECISION = { correct_records: 'طلب تصحيح السجلات', further_investigation: 'استكمال التحقيق', refer_management: 'إحالة للإدارة', no_employee_charge: 'عدم تحميل الموظف' };
  /* todo 'settle' (owner 2026-12-23): the decision was taken; only its settlement is missing — no new decision, only the kinds the server accepts */
  function settleOnly(it) { return it.todo === 'settle'; }
  /* 20270103305000: he refused its settlement → somebody else asks, he approves; so the owner himself is not offered a choice that files one */
  function choices(it) { var k = allChoices(it); return it.owner_refused && it.owner_refused.me ? k.filter(function (x) { return x === 'platform' || x === 'needs_review'; }) : k; }
  function allChoices(it) {
    if (settleOnly(it)) return Number(it.difference) > 0 ? (it.platform ? ['platform'] : []).concat(['center_surplus']) : ['center_short'].concat((it.kinds || []).indexOf('shortage_employee') >= 0 ? ['employee'] : []);
    if (Number(it.difference) > 0) return (it.platform ? ['platform'] : []).concat(['center_surplus', 'needs_review']);   /* platform (20261224460000): part of this surplus is the platforms' money, still in no one's hands */
    var emp = !Array.isArray(it.kinds) || it.kinds.indexOf('shortage_employee') >= 0;
    return ['center_short'].concat(emp ? ['employee'] : [], ['needs_review']);
  }
  function platformHint(p) {
    var rest = Number(p.remainder) > 0 ? '، والباقي ' + money(p.remainder) + ' يفضل لقرار لوحده' : '';
    return money(p.share) + ' ترجع لظرف المنصات ومش هتتسجّل إيراد' + rest + '.' + (Number(p.shortage) > 0 ? ' وهيظهر عجز قديم في نفس الدرج ' + money(p.shortage) + '.' : '');
  }
  function open(it, o) {
    o = o || {};
    var diff = Number(it.difference != null ? it.difference : -Number(it.amount || 0)), ks = choices(it);
    var facts = '';
    if (it.sent != null) facts += '<div class="tcc-row"><span>المُسلَّم</span>' + '<bdi dir="ltr">' + money(it.sent) + '</bdi></div>';
    if (it.counted != null) facts += '<div class="tcc-row"><span>المستلَم فعلًا' + (it.receiver ? ' (' + esc(it.receiver) + ')' : '') + '</span><bdi dir="ltr">' + money(it.counted) + '</bdi></div>';
    facts += '<div class="tcc-row tcc-diff"><span>' + (it.sent != null ? 'فرق هذا التسليم' : 'الفرق') + '</span>' + signed(diff) + '</div>';
    if (it.platform) facts += '<div class="tcc-row" data-tcc-platform><span>منها فلوس منصات محدش استلمها</span><bdi dir="ltr">' + money(it.platform.share) + '</bdi></div>';
    var picks = ks.map(function (k) { return '<button type="button" class="btn tcc-pick' + (k === 'needs_review' ? ' tcc-hold' : '') + '" data-tcc-kind="' + k + '" aria-pressed="false">' + esc(CHOICE[k].label) + '</button>'; }).join('');
    var st = settleOnly(it);
    var prev = (st ? '<div class="tri-note tcc-prev" data-tcc-decided><b>اتقرر قبل كده: ' + esc(DECISION[it.decision] || 'صدر قرار') + '</b>' + (it.decision_note ? '<br>«' + esc(it.decision_note) + '»' : '') + (it.decided_by ? '<br>صاحب القرار: ' + esc(it.decided_by) : '') +
      '<br>فاضل قيد التسوية بس. لو القرار نفسه لازم يتغيّر، أو الفرق غلطة تسجيل، أعد فتح الملف من «الحسابات» ← «فروق الخزينة».</div>' : '') +
      (it.settle_status === 'rejected' ? '<p class="tri-note tcc-prev">التسوية السابقة اترفضت' + (it.settle_review_note ? ': «' + esc(it.settle_review_note) + '»' : '') + (st ? '.' : ' — قرّر من جديد.') + '</p>' : '') + (it.last_note ? '<p class="tri-muted tcc-prev">آخر ملاحظة: «' + esc(it.last_note) + '»</p>' : '');
    var m = d.createElement('div'); m.className = 'tri-modal'; m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('dir', 'rtl'); m.setAttribute('data-tcc', '');
    m.innerHTML = '<div class="tri-box tcc-box"><div class="tri-ch tri-dh"><h3>' + (st ? 'تسوية فرق خزينة' : 'فرق خزينة') + ' — ' + esc(it.by || '') + '</h3><button type="button" class="tri-x" data-tcc-x aria-label="قفل">✕</button></div>' +
      '<p class="tri-muted">' + esc(it.register || '') + (it.shift_label ? ' · ' + esc(it.shift_label) : '') + '</p>' +
      '<div class="tcc-facts">' + facts + '</div>' +
      prev + '<div class="tcc-picks" role="group" aria-label="' + (st ? 'طريقة التسوية' : 'القرار') + '">' + picks + '</div>' +
      '<p class="tri-note" data-tcc-hint hidden></p>' +
      '<p class="tri-muted tcc-more">المسار الكامل للحالة في «الحسابات» ← «فروق الخزن».</p>' +
      '<form data-tcc-form hidden><label>' + (st ? 'سبب التسوية' : 'سبب القرار') + ' (إجباري)<input name="note" maxlength="300" placeholder="مثلًا: راجعت الوردية"></label>' +
      '<p class="tri-err" data-tcc-err hidden></p><div class="tri-acts"><button type="submit" class="btn tri-ok" data-tcc-go>تأكيد</button><button type="button" class="btn" data-tcc-back>رجوع</button></div></form>' +
      '<div class="tri-acts" data-tcc-foot><button type="button" class="btn" data-tcc-back>رجوع</button></div></div>';
    var close = function () { m.remove(); if (o.onClose) o.onClose(); };
    m.addEventListener('click', function (e) { if (e.target === m) close(); });
    d.body.appendChild(m);
    m.querySelector('[data-tcc-x]').onclick = close;
    Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-back]'), function (b) { b.onclick = close; });
    var f = m.querySelector('[data-tcc-form]'), hint = m.querySelector('[data-tcc-hint]'), err = m.querySelector('[data-tcc-err]'), foot = m.querySelector('[data-tcc-foot]'), pick = null, ptok = uuid();
    Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-kind]'), function (b) {
      b.onclick = function () {
        pick = b.getAttribute('data-tcc-kind');
        Array.prototype.forEach.call(m.querySelectorAll('[data-tcc-kind]'), function (x) { x.setAttribute('aria-pressed', x === b ? 'true' : 'false'); });
        hint.hidden = false; hint.textContent = (pick === 'platform' ? platformHint(it.platform) : CHOICE[pick].hint) + (pick === 'needs_review' ? '' : pick === 'platform' ? ' بعد «تأكيد» يعتمدها شخص تاني.' : ' بعد «تأكيد» يعتمدها شخص تاني من نفس الصندوق.');
        f.hidden = false; foot.hidden = true; err.hidden = true; f.elements.note.focus();
      };
    });
    f.onsubmit = function (e) {
      e.preventDefault(); if (!pick) return;
      var note = String(f.elements.note.value || '').trim();
      if (note.length < 3) { err.hidden = false; err.textContent = 'اكتب ' + (st ? 'سبب التسوية' : 'سبب القرار') + ' (3 حروف على الأقل)'; return; }
      var go = f.querySelector('[data-tcc-go]'); go.disabled = true; err.hidden = true;
      var call = pick === 'platform' ? rpc('clinic_finance_platform_repair', { p_action: 'request', p: { id: it.id, note: note }, p_token: ptok }) : rpc('clinic_finance_case_decide', { p_id: it.id, p_choice: CHOICE[pick].choice, p_note: note, p_token: uuid() });
      call.then(function (r) { m.remove(); if (o.onDone) o.onDone(CHOICE[pick].choice, r); }, function (er) {
        go.disabled = false; err.hidden = false; err.textContent = er.message || 'تعذّر تنفيذ الطلب';
        if (er.hint === 'case_settled' || er.hint === 'case_choice') { if (o.onStale) o.onStale(); } /* the case moved: show the message, then reload the inbox */
      });
    };
    return m;
  }
  w.SSMPDCashCase = { open: open, choices: choices };
})(window, document);
