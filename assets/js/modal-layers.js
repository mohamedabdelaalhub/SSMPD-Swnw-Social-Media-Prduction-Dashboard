/* SSMPD — one rule for the floating layers (owner 2026-12-08, «كل ما افتح شاشة الاقيها بقت كده», accounts on a 390 phone).
   Every module builds its own popup (.tri-modal, .ba-backdrop, .modal-backdrop, .rd-sheet …) with its own z-index (1000 → 11000),
   so a corner notification (app-toasts, z 9000) ended up over some popups and under others. This file does not touch any module:
     - it finds the open popup: a visible, fixed layer that covers the screen (its class says modal / backdrop / overlay / scrim / sheet,
       or it holds an aria-modal dialog) — scrims faded to opacity 0 or click-through don't count;
     - while one is open: <html class="has-open-modal"> — the corner notifications WAIT (mobile-layers.css hides the dock; nothing is
       dismissed, they come back the moment the popup closes);
     - it tags the layer [data-ml-overlay] and its single card [data-ml-sheet] — on ≤860px mobile-layers.css turns that card into a
       full-width bottom sheet (no side shift, no clipping, scrolls inside).
   Read-only on the data: no RPC, no storage. */
(function (w, d) {
  'use strict';
  var SEL = '[aria-modal="true"],[role="dialog"],dialog[open],.modal-backdrop,[class*="modal"],[class*="backdrop"],[class*="overlay"],[class*="scrim"],[class*="sheet"]';
  var SKIP = '.atx-dock,#app-toasts,.fd-item,script,style,link,template';
  var queued = false;
  function shown(el) {
    if (!el || !el.isConnected || el.hidden) return false;
    var s = w.getComputedStyle(el);
    return s.display !== 'none' && s.visibility !== 'hidden' && parseFloat(s.opacity || '1') > 0.05 && s.pointerEvents !== 'none';
  }
  function covers(el) {
    var s = w.getComputedStyle(el); if (s.position !== 'fixed') return false;
    var r = el.getBoundingClientRect(), vw = w.innerWidth || d.documentElement.clientWidth, vh = w.innerHeight || d.documentElement.clientHeight;
    return r.width >= vw * 0.9 && r.height >= vh * 0.9;
  }
  function overlayOf(el) {
    for (var n = el; n && n !== d.body && n !== d.documentElement; n = n.parentElement) { if (n.matches && n.matches(SKIP)) return null; if (covers(n)) return n; }
    return null;
  }
  /* the card inside a full-screen layer: its only visible element child (the help chip and hidden bits don't count) */
  function cardOf(ov) {
    var kids = Array.prototype.filter.call(ov.children, function (c) { return !c.matches(SKIP) && !c.hasAttribute('data-dashboard-help') && shown(c); });
    return kids.length === 1 ? kids[0] : null;
  }
  function scan() {
    queued = false;
    var open = [];
    d.querySelectorAll(SEL).forEach(function (el) {
      if (el.closest(SKIP) || !shown(el)) return;
      var ov = overlayOf(el); if (!ov || !shown(ov) || open.indexOf(ov) !== -1) return;
      if (ov === d.getElementById('view-container') || ov.matches('.app-shell,.workspace,main')) return;
      open.push(ov);
    });
    d.querySelectorAll('[data-ml-overlay]').forEach(function (el) { if (open.indexOf(el) === -1) { el.removeAttribute('data-ml-overlay'); el.removeAttribute('data-ml-top'); } });
    d.querySelectorAll('[data-ml-sheet]').forEach(function (el) { var p = el.parentElement; if (!p || !p.hasAttribute('data-ml-overlay')) el.removeAttribute('data-ml-sheet'); });
    open.forEach(function (ov) {
      ov.setAttribute('data-ml-overlay', '');
      var c = cardOf(ov); if (c) { Array.prototype.forEach.call(ov.children, function (k) { if (k !== c) k.removeAttribute('data-ml-sheet'); }); c.setAttribute('data-ml-sheet', ''); }
    });
    /* stacked popups (e.g. «اعتماد» opened from «طلبات مستنية موافقتك»): only the top one keeps its «شرح النموذج» */
    var top = null, topZ = -Infinity;
    open.forEach(function (ov) { var z = parseInt(w.getComputedStyle(ov).zIndex, 10); if (isNaN(z)) z = 0; if (z >= topZ) { topZ = z; top = ov; } });
    open.forEach(function (ov) { if (ov === top) ov.setAttribute('data-ml-top', ''); else ov.removeAttribute('data-ml-top'); });
    d.querySelectorAll('[data-ml-top]').forEach(function (el) { if (open.indexOf(el) === -1) el.removeAttribute('data-ml-top'); });
    d.documentElement.classList.toggle('has-open-modal', open.length > 0);
    return open.length > 0;
  }
  function soon() { if (queued) return; queued = true; (w.requestAnimationFrame || w.setTimeout)(scan); }
  function start() {
    if (!d.body) return;
    new MutationObserver(soon).observe(d.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'hidden', 'open', 'aria-hidden', 'aria-modal', 'style'] });
    d.addEventListener('transitionend', soon, true); d.addEventListener('animationend', soon, true); w.addEventListener('resize', soon);
    w.setInterval(soon, 1500); /* inline style changes (display:none) are not observed: a light fallback */
    scan();
  }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  w.SSMPDModalLayers = { scan: scan, isOpen: function () { return d.documentElement.classList.contains('has-open-modal'); }, overlayOf: overlayOf, cardOf: cardOf };
})(window, document);
