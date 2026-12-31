/* The browser's own «Please fill out this field.» bubbles, in Arabic, for every form of the dashboard (full screen check 2026-12-31).
   On a browser set to English the staff read «Please select an item in the list.» in almost every window. One place answers for all of them:
   the «invalid» event sets a short Arabic text on the field, and the browser shows its usual bubble with it. A form that set its own text
   (setCustomValidity) keeps it. Our text is taken off before the next check (a field changed by code never stays refused) and on any typing.
   The English interface keeps the browser's words. No look, no rule and no field is changed. */
(function (w, d) {
  'use strict';
  var ours = [], P = w.HTMLElement && w.HTMLFormElement; if (!P || w.SSMPDFormMessages) return;
  function n(v) { return String(v == null ? '' : v); }
  function day(v) { var m = /^(\d{4})-(\d\d)-(\d\d)/.exec(n(v)); return m ? +m[3] + '/' + +m[2] + '/' + m[1] : n(v); }
  function text(el) {
    var v = el.validity, t = (el.type || '').toLowerCase(), date = t === 'date' || t === 'datetime-local' || t === 'month';
    if (!v || v.valid) return '';
    if (v.badInput) return date ? 'كمّل التاريخ' : t === 'time' ? 'كمّل الوقت' : 'اكتب رقم صحيح';
    if (v.valueMissing) return el.tagName === 'SELECT' ? 'اختار من القايمة' : t === 'radio' ? 'اختار واحد من الاختيارات' : t === 'checkbox' ? 'علّم على المربع ده علشان تكمّل' : t === 'file' ? 'اختار الملف' : date ? 'اختار التاريخ' : t === 'time' ? 'اختار الوقت' : t === 'number' ? 'اكتب الرقم' : 'اكتب الخانة دي';
    if (v.typeMismatch) return t === 'email' ? 'الإيميل مش مكتوب صح، مثال: name@example.com' : 'اكتب اللينك كامل، بيبدأ بـ https://';
    if (v.rangeUnderflow) return date ? 'اختار يوم ' + day(el.min) + ' أو بعده' : t === 'time' ? 'اختار وقت من ' + n(el.min) : 'أقل رقم مسموح ' + n(el.min);
    if (v.rangeOverflow) return date ? 'اختار يوم ' + day(el.max) + ' أو قبله' : t === 'time' ? 'اختار وقت لحد ' + n(el.max) : 'أكبر رقم مسموح ' + n(el.max);
    if (v.stepMismatch) return !el.step || +el.step === 1 ? 'اكتب رقم من غير كسور' : +el.step === 0.01 ? 'رقمين بس بعد العلامة العشرية' : 'الرقم لازم يمشي بخطوة ' + n(el.step);
    if (v.tooShort) return 'اكتب ' + n(el.minLength) + ' حروف على الأقل';
    if (v.tooLong) return 'أقصى طول ' + n(el.maxLength) + ' حرف';
    if (v.patternMismatch) return el.title || 'المكتوب مش بالشكل المطلوب';
    return '';
  }
  function off(el) { ours = ours.filter(function (o) { if (o[0] !== el) return true; if (el.validationMessage === o[1]) el.setCustomValidity(''); return false; }); }
  function clear(root) { ours.map(function (o) { return o[0]; }).forEach(function (el) { if (!root || el === root || el.form === root || !el.isConnected) off(el); }); }
  d.addEventListener('invalid', function (e) {
    var el = e.target; if (!el || !el.setCustomValidity || d.documentElement.lang === 'en') return;
    if (el.validity.customError) return;
    var t = text(el); if (t) { el.setCustomValidity(t); ours.push([el, t]); }
  }, true);
  ['input', 'change'].forEach(function (k) { d.addEventListener(k, function (e) { var el = e.target; if (!el || !ours.length) return; if (el.type === 'radio') clear(el.form); else off(el); }, true); });
  /* before the browser's own check: a press on a submit button (Enter presses it too), or a check asked for by code */
  d.addEventListener('click', function (e) { var b = ours.length && e.target.closest && e.target.closest('button,input'); if (b && b.form && b.type === 'submit') clear(b.form); }, true);
  [w.HTMLFormElement, w.HTMLInputElement, w.HTMLSelectElement, w.HTMLTextAreaElement].forEach(function (T) {
    ['checkValidity', 'reportValidity', 'requestSubmit'].forEach(function (k) { var f = T && T.prototype[k]; if (f) T.prototype[k] = function () { if (ours.length) clear(this); return f.apply(this, arguments); }; });
  });
  w.SSMPDFormMessages = { text: text, clear: clear };
})(window, document);
