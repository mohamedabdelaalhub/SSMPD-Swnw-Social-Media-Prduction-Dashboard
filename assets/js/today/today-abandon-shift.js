/* «قفل وردية موظف ساب الشغل» (owner 2026-12-21 «موافق ابنيه» on the mockup) — the confirm sheet, lazy-loaded by today-review-inbox.js
   when a super admin presses «🔒 قفل (موظف ساب الشغل)» on an EMPTY open shift of someone else in «ورديات مستنية استلام».
   The server (public.clinic_finance_close_abandoned_shift, 20261221150000) checks everything again: super admin, not the main treasury,
   not your own shift, balance 0 on cash and every channel, nothing pending, reason 3–300. No money moves, no entry is posted. */
(function (w) {
  'use strict';
  var d = w.document;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }

  /* h = helpers from the inbox: { modal, rpc, toast, when, money, onDone } */
  function open(s, h) {
    var m = h.modal('<div class="tri-ch tri-dh"><h3>قفل وردية موظف ساب الشغل</h3><button type="button" class="tri-x" data-tri-x aria-label="قفل">✕</button></div>' +
      '<dl class="tri-ab-sum"><dt>الخزنة</dt><dd>' + esc(s.register || 'خزنة') + '</dd><dt>الموظف</dt><dd>' + esc(s.cashier || '') + '</dd>' +
      '<dt>مفتوحة من</dt><dd>' + esc(h.when(s.opened_at)) + '</dd><dt>الرصيد</dt><dd class="tri-ab-ok">' + esc(h.money(0)) + ' — نقدي ✓</dd></dl>' +
      '<p class="tri-note">اللي هيحصل: الوردية تتقفل بمعدود 0 من غير ما حد يعدّ، ويتسجّل اسمك والسبب في سجل الوردية. مفيش فلوس بتتحرك ومفيش قيد بيتعمل.</p>' +
      '<p class="tri-muted">ينفع بس لو (السيستم بيتأكد قبل القفل):</p><ul class="tri-ab-list"><li>الوردية مفتوحة ومش الخزنة الرئيسية ومش ورديتك</li><li>رصيدها صفر بالظبط (نقدي وكل القنوات)</li><li>مفيش عليها طلبات أو تسليمات مستنية</li></ul>' +
      '<form data-ab-form><label>السبب (إجباري)<textarea name="reason" maxlength="300" required rows="2" data-ab-reason placeholder="مثلاً: الموظفة سابت الشغل والوردية فاضية"></textarea></label>' +
      '<p class="tri-err" data-tri-err hidden></p><div class="tri-acts"><button type="submit" class="btn tri-no" data-ab-go>قفل الوردية</button><button type="button" class="btn" data-tri-cancel>رجوع</button></div></form>');
    m.classList.add('tri-ab-modal');
    var f = m.querySelector('form'), err = m.querySelector('[data-tri-err]');
    m.querySelector('[data-tri-x]').onclick = function () { m.remove(); }; /* rule 10 */
    m.querySelector('[data-tri-cancel]').onclick = function () { m.remove(); };
    f.elements.reason.oninput = function () { err.hidden = true; };
    f.onsubmit = function (e) {
      e.preventDefault();
      var reason = String(f.elements.reason.value || '').trim();
      if (reason.length < 3) { err.hidden = false; err.textContent = 'اكتب السبب (3 حروف على الأقل)'; return; }
      var b = f.querySelector('[data-ab-go]'); b.disabled = true; err.hidden = true;
      h.rpc('clinic_finance_close_abandoned_shift', { p_shift: s.id, p_reason: reason }).then(function () {
        m.remove(); h.toast('اتقفلت وردية ' + (s.cashier || '') + ' ✓ — واتسجّل السبب');
        if (h.onDone) h.onDone();
      }, function (e2) { b.disabled = false; err.hidden = false; err.textContent = (e2 && e2.message) || 'حصل خطأ'; });
    };
    setTimeout(function () { try { f.elements.reason.focus(); } catch (_) {} }, 0);
    return m;
  }
  w.SSMPDAbandonShift = { open: open };
})(window);
