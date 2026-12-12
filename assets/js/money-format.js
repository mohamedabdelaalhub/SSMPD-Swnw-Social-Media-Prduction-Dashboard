/* «شكل المبالغ» — one place for how an amount of money is written on the dashboard (owner 2026-12-12 «ابدأ ترتيب الكود»,
   refactor area 1). Before this, ~89 files each kept their own copy of money(): same amount, different look.
   Every screen calls window.SSMPDMoney.format(v, opts); a file never re-implements the number formatting.

   opts (all optional):
     fixed    true  → always two decimals (1,500.00). Otherwise up to `max` decimals (default 2: 1,500 / 1,250.5).
     max      maximum decimals when not fixed (default 2).
     unit     text after the number, joined with one space ('ج.م', 'ج', …). None by default.
     dash     true  → '—' for a missing amount (null / undefined / '').
     hideZero true  → '—' for a zero amount while the role's money is hidden (window.SSMPDMoneyHidden, «فصل الأرقام المالية»).
     locale   Intl locale (default 'en-US'); digits are always 0-9 (rule 8, latin-digits.js).
   A value that is not a number counts as 0 (never «NaN» on a screen). */
(function (w) {
  'use strict';
  function num(v) { var n = Number(v || 0); return n === n ? n : 0; }
  function format(v, o) {
    o = o || {};
    if (o.dash && (v == null || v === '')) return '—';
    if (o.hideZero && w.SSMPDMoneyHidden && !(Number(v) > 0 || Number(v) < 0)) return '—';
    var f = o.fixed ? { minimumFractionDigits: 2, maximumFractionDigits: 2 } : { maximumFractionDigits: o.max == null ? 2 : o.max };
    return num(v).toLocaleString(o.locale || 'en-US', f) + (o.unit ? ' ' + o.unit : '');
  }
  w.SSMPDMoney = { format: format, num: num };
})(typeof window !== 'undefined' ? window : globalThis);
