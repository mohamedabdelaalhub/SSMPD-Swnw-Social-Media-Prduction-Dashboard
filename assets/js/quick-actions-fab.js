/* «⚡ إجراءات سريعة» — fixed button right above «✦ اسأل المساعد» (owner approved 2026-11-29, mockup fix-visit-money-options @ afcfcba7:
   «يبقى زرار ثابت فوق زرار اسأل المساعد على طول … ويفتح نفس القايمة»). Same bottom corner and same pill style as .sa-fab, orange to
   tell them apart. It opens the SAME sheet as «درجي» ← «إجراءات سريعة» (SSMPDReceptionDrawer.want) — the old entry points stay.
   Shown only to the people that sheet serves (SSMPDReceptionDrawer.sheetEligible: reception with the booking-cash tab, and — owner 2026-11-30 — the super admin / general manager). The page gets extra
   bottom space while it is shown, so the last row is never hidden behind the two buttons (desktop and phone). */
(function (w, d) {
  'use strict';
  if (w.__SWNWQuickFab) return; w.__SWNWQuickFab = true;
  var btn = null;
  function css() {
    if (d.getElementById('qa-fab-css')) return;
    var s = d.createElement('style'); s.id = 'qa-fab-css';
    s.textContent = '.qa-fab{position:fixed;left:18px;bottom:74px;z-index:90;display:inline-flex;align-items:center;gap:8px;min-height:48px;padding:0 18px;border:0;border-radius:999px;background:#F15A22;color:#fff;font:inherit;font-weight:700;box-shadow:0 10px 28px rgba(241,90,34,.35);cursor:pointer}' +
      'body.qa-has-fab{padding-bottom:140px!important}' +
      '@media(max-width:760px){.qa-fab{bottom:134px}body.qa-has-fab{padding-bottom:200px!important}}' +
      '@media print{.qa-fab{display:none}}';
    d.head.appendChild(s);
  }
  function eligible() {
    var D = w.SSMPDReceptionDrawer, a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin;
    return !!(D && D.want && a && (D.sheetEligible ? D.sheetEligible(a) : D.eligible && D.eligible(a)));  // + super admin / general manager (owner 2026-11-30)
  }
  function sync() {
    var on = eligible();
    if (on && !btn) {
      css(); btn = d.createElement('button'); btn.type = 'button'; btn.className = 'qa-fab'; btn.setAttribute('data-qa-fab', '');
      btn.textContent = '⚡ إجراءات سريعة'; btn.setAttribute('aria-label', 'إجراءات سريعة');
      btn.onclick = function () { if (w.SSMPDReceptionDrawer && w.SSMPDReceptionDrawer.want) w.SSMPDReceptionDrawer.want(); };
      d.body.appendChild(btn); d.body.classList.add('qa-has-fab');
    } else if (!on && btn) { btn.remove(); btn = null; d.body.classList.remove('qa-has-fab'); }
  }
  function start() { sync(); w.setInterval(sync, 2000); }
  w.SSMPDQuickFab = { sync: sync };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
