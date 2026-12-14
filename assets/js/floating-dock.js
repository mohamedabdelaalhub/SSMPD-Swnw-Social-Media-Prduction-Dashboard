/* One shelf for every floating button (owner 2026-11-30, help 412). Stacks the buttons that other scripts create, bottom→top, in a fixed order,
   by setting left+bottom inline (the buttons are NOT moved in the DOM, so no handler and no "already mounted" check breaks):
     ↑ back to top · ⚡ quick actions · ؟ ask the assistant · ✦ سيا (managers) · الجني · العصفورة · 💬 team chat — then shift reminder · approvals · coach.
   Nothing sits on top of anything else, the page gets bottom padding equal to the shelf, and the shelf hides while a modal is open.
   The ↑ slot is always reserved so the others never jump when it appears/disappears while scrolling. Long-press shows the name (touch). */
(function (w, d) {
  'use strict';
  if (w.__SWNWFloatingDock) return; w.__SWNWFloatingDock = true;
  var ICON = {
    bolt: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M13 2 4 14h7l-1 8 9-12h-7z"/></svg>',
    help: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9.5"/><path d="M9.3 9.2a2.8 2.8 0 0 1 5.4 1c0 1.9-2.7 2.4-2.7 4.1"/><path d="M12 17.6h.01"/></svg>'
  };
  /* sel: how to find it · tip: name shown on hover · acc: orange · reserve: keep its slot even when hidden · wide: pill with words · icon: injected when it has none */
  var ITEMS = [
    { sel: '#ssmpd-scroll-top', tip: 'لأول الصفحة', reserve: true },
    { sel: '[data-qa-fab]', tip: 'إجراءات سريعة', acc: true, icon: 'bolt' },
    { sel: '[data-sa-fab]', tip: 'اسأل المساعد', icon: 'help' },
    { sel: '[data-rxa-fab]', tip: '✦ مساعد الاستقبال — حجز وتحصيل' },   /* a circle like the others (owner 2026-12-08 «خليه زي اخواته»); its own calendar-✦ icon */
    { sel: '.ssmpd-aa-launch', tip: 'سيا — المساعد الإداري' },
    { sel: '[data-sia-fab]', tip: 'سيا — مهامك المتأخرة' },          /* الجني (owner 2026-12-14) */
    { sel: '[data-sia-bird-fab]', tip: 'العصفورة' },                 /* للمديرين بس */
    { sel: '[data-chat-launcher]', tip: 'دردشة الفريق' },
    { sel: '[data-shift-fab]', tip: 'تذكير الوردية' },
    { sel: '[data-dp-badge]', tip: 'اعتمادات صرف الأطباء', wide: true },
    { sel: '.ssmpd-ea-launch', tip: 'اسأل مساعد سونو' }
  ];
  var MODAL = '#ssmpd-refresh-notice,.rx-modal,.fc-modal,.mn-backdrop,.ma-backdrop,.modal-backdrop,.shift-reminder-backdrop,.sa-owner-pop,.wp-overlay,dialog[open],[aria-modal="true"]',
    NOT_MODAL = '.sa-panel,.rxa-panel,.ssmpd-aa-panel,.ssmpd-ea-panel,.dc-window',
    GAP = 10, SIZE = 46, raf = 0, press = null, longPressed = false;
  function mobile() { return w.innerWidth <= 640; }
  function shown(el) { return !!(el && el.isConnected && !el.hidden && el.getClientRects().length); }
  function anyModal() {
    var n = d.querySelectorAll(MODAL), i;
    for (i = 0; i < n.length; i++) { if (n[i].matches(NOT_MODAL) || n[i].closest(NOT_MODAL)) continue; if (shown(n[i]) && w.getComputedStyle(n[i]).visibility !== 'hidden') return true; }
    return false;
  }
  function adopt(el, it) {
    if (el.__fd) { var t0 = el.getAttribute('aria-label') || el.title || it.tip; if (el.getAttribute('data-fd-tip') !== t0) el.setAttribute('data-fd-tip', t0); return; }
    el.__fd = true; el.classList.add('fd-item'); if (it.acc) el.classList.add('fd-acc'); if (it.wide) el.classList.add('fd-wide');
    if (it.icon && !el.querySelector('svg')) el.innerHTML = ICON[it.icon];
    if (!el.getAttribute('aria-label')) el.setAttribute('aria-label', it.tip);
    el.setAttribute('data-fd-tip', el.getAttribute('aria-label') || it.tip);
    el.removeAttribute('title'); /* the tooltip is ours — no second native one */
    el.addEventListener('touchstart', function () { longPressed = false; clearTimeout(press); press = setTimeout(function () { longPressed = true; el.classList.add('fd-tip-on'); }, 450); }, { passive: true });
    var end = function () { clearTimeout(press); if (el.classList.contains('fd-tip-on')) setTimeout(function () { el.classList.remove('fd-tip-on'); }, 1600); };
    el.addEventListener('touchend', end, { passive: true }); el.addEventListener('touchcancel', end, { passive: true });
    /* a long press that only showed the name must not also press the button */
    el.addEventListener('click', function (e) { if (longPressed) { longPressed = false; e.stopImmediatePropagation(); e.preventDefault(); } }, true);
  }
  function layout() {
    raf = 0;
    var x = mobile() ? 12 : 16, y = (mobile() ? 12 : 18), any = false, i, el, it, h;
    d.body.classList.toggle('fd-modal', anyModal());
    for (i = 0; i < ITEMS.length; i++) {
      it = ITEMS[i]; el = d.querySelector(it.sel); if (!el) continue;
      adopt(el, it);
      if (el.hidden) { if (it.reserve) y += SIZE + GAP; continue; }
      any = true; h = el.offsetHeight || SIZE;
      el.style.setProperty('left', x + 'px', 'important');
      el.style.setProperty('bottom', 'calc(' + y + 'px + env(safe-area-inset-bottom,0px))', 'important');
      y += Math.max(h, SIZE) + GAP;
    }
    d.documentElement.style.setProperty('--fd-h', any ? (y - GAP) + 'px' : '0px');
    d.body.classList.toggle('fd-has-dock', any);
  }
  function schedule() { if (!raf) raf = w.requestAnimationFrame ? w.requestAnimationFrame(layout) : setTimeout(layout, 16); }
  function start() {
    layout();
    new MutationObserver(function (list) {
      for (var i = 0; i < list.length; i++) { var m = list[i]; if (m.type === 'childList' || m.attributeName === 'hidden' || m.attributeName === 'class') return schedule(); }
    }).observe(d.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['hidden', 'class'] });
    w.addEventListener('resize', schedule);
    w.setInterval(schedule, 700); /* modals that open by style only */
  }
  w.SSMPDFloatingDock = { layout: layout };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
