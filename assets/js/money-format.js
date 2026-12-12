/* «شكل المبالغ» — one place for how an amount of money is written on the dashboard (owner 2026-12-12 «ابدأ ترتيب الكود»,
   refactor area 1). Before this, ~89 files each kept their own copy of money(): same amount, different look.
   Every screen calls window.SSMPDMoney.format(v, opts); a file never re-implements the number formatting.

   The look on every screen (owner 2026-12-12 «شكل المبالغ انا متفق معاك»): a whole amount has no decimals
   (1,500 ج.م), an amount with piastres has two (1,250.50 ج.م). Printed invoices and receipts (swnw-print.js and
   the *-print.js files, CLAUDE.md rule 7) keep their approved 1,500.00 — they pass fixed: true.

   opts (all optional):
     fixed    true  → always two decimals (1,500.00) — printed documents only.
     max      up to this many decimals (1,250.5 with max 2); only where a screen needs another precision
              (unit prices 3–4 decimals, whole-pound totals 0). Without fixed and max: the screen look above.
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
    var n = num(v), f;
    if (o.fixed) f = { minimumFractionDigits: 2, maximumFractionDigits: 2 };
    else if (o.max != null) f = { maximumFractionDigits: o.max };
    else f = Math.round(n * 100) % 100 === 0 ? { maximumFractionDigits: 0 } : { minimumFractionDigits: 2, maximumFractionDigits: 2 };
    return n.toLocaleString(o.locale || 'en-US', f) + (o.unit ? ' ' + o.unit : '');
  }
  w.SSMPDMoney = { format: format, num: num };
})(typeof window !== 'undefined' ? window : globalThis);
