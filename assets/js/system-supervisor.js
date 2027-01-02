/* «مشرف النظام (اطّلاع فقط)» — the read-only account's screen layer (owner-approved mockup 2026-12-18, screens 2–6).
   Loaded lazily by app.js ONLY for an account whose role is system_supervisor (lazy-load.js); nobody else downloads it.
   The SERVER is the real lock (migration 20261218610000_system_supervisor: every write on live data is refused 42501, patient identity is
   masked unless the owner turned on «يرى بيانات المرضى», payroll is never sent). This file only makes the screens say so honestly:
     - a «👁 اطّلاع فقط» strip under the top bar with the reason and how to practise, and a ✕ to hide it (rule 10);
     - inside the open screen (#view-container) every button that would save / collect / hand over / approve on live data is shown
       disabled with 🔒 and the reason «غير متاح: حسابك للاطّلاع فقط.» (rule 9: a button that ends in a server refusal is not usable);
     - in practice mode (body.practice-on — the training workspace, where the server lets his writes through) nothing is locked. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSupervisor) return;
  var REASON = 'غير متاح: حسابك للاطّلاع فقط.';
  var STRIP_TEXT = 'حسابك للاطّلاع فقط؛ أزرار الحفظ والتحصيل غير متاحة. للتجربة استخدم «ادخل وضع التجربة».';
  var HIDE_KEY = 'ssmpd.supervisor.strip.hidden';
  // words that start a write on live data (save, collect, receive / hand over, approve, cancel a booking, arrive, book, add, delete, edit, …)
  var WRITE = /^(حفظ|احفظ|تحصيل|حصّل|اعتماد|اعتمد|استلام|استلم|تسليم|سلّم|إلغاء الحجز|الغي الحجز|ألغِ الحجز|تسجيل وصول|تسجيل الوصول|وصل المريض|حجز|احجز|إضافة|أضف|اضف|حذف|احذف|امسح|تعديل|عدّل|عدل|رفض|ارفض|صرف|اصرف|تأكيد|أكّد|أكد|فتح وردية|افتح|قفل الوردية|اقفل الوردية|إغلاق الوردية|إنهاء|نفّذ|نفذ|تنفيذ|ادفع|تحويل|حوّل|تسوية|سوّي|ترحيل|رحّل|استرداد|مرتجع|تبديل|انقل|سجّل|ارفع|استيراد|ابعت|إرسال|أرسل|ارسل|موافقة|وافق|قبول|اقبل|ابدأ|بدء|تم)(\s|$)/;
  // never locked: closing, going back, looking, searching, filtering, switching views
  var SAFE = /^(✕|×|→|←|رجوع|إغلاق|اغلاق|قفل|إلغاء|الغاء|عرض|تفاصيل|بحث|دوّر|فلتر|تحديث|حدّث|السابق|التالي|المزيد|اعرض|شوف|طباعة|اطبع)$/;
  var admin = null, strip = null, observer = null, busy = false;

  function practising() { return d.body.classList.contains('practice-on'); }
  // the visible words, without a leading 🔒 / + / icon / emoji, so «+ حجز جديد» reads «حجز جديد»
  function label(el) { return String(el.textContent || el.value || el.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim().replace(/^[^\u0600-\u06FF✕×→←]+/, '').trim(); }
  function isWrite(el) {
    if (el.hasAttribute('data-sup-free') || el.closest('[data-sup-free],[data-mr-panel],.mr-pop,[role="dialog"][data-help]')) return false;
    var t = label(el); if (!t || SAFE.test(t)) return false;
    return WRITE.test(t);
  }
  function lock(el) {
    if (el.getAttribute('data-sup-locked') === '1') return;
    el.setAttribute('data-sup-locked', '1');
    el.setAttribute('data-sup-was-disabled', el.disabled ? '1' : '0');
    el.disabled = true; el.setAttribute('aria-disabled', 'true');
    el.setAttribute('data-sup-title', el.getAttribute('title') || ''); el.title = REASON;
    if (el.tagName !== 'INPUT' && !/^🔒/.test(el.textContent.trim())) el.insertAdjacentText('afterbegin', '🔒 ');
  }
  function unlock(el) {
    if (el.getAttribute('data-sup-locked') !== '1') return;
    el.removeAttribute('data-sup-locked'); el.removeAttribute('aria-disabled');
    el.disabled = el.getAttribute('data-sup-was-disabled') === '1'; el.removeAttribute('data-sup-was-disabled');
    el.title = el.getAttribute('data-sup-title') || ''; el.removeAttribute('data-sup-title');
    var n = el.firstChild; if (n && n.nodeType === 3 && /^🔒 /.test(n.nodeValue)) n.nodeValue = n.nodeValue.replace(/^🔒 /, '');
  }
  function sweep() {
    if (busy) return; busy = true;
    try {
      var view = d.getElementById('view-container');
      if (practising()) { d.querySelectorAll('[data-sup-locked="1"]').forEach(unlock); if (strip) strip.hidden = true; return; }
      if (strip && !hidden()) strip.hidden = false;
      if (!view) return;
      view.querySelectorAll('button, [role="button"], input[type="submit"], input[type="button"]').forEach(function (el) { if (isWrite(el)) lock(el); });
    } finally { busy = false; }
  }
  function hidden() { try { return w.sessionStorage.getItem(HIDE_KEY) === '1'; } catch (e) { return false; } }
  var CSS = '.sup-strip{display:flex;align-items:center;gap:8px;flex-wrap:wrap;background:#fff4ee;border-bottom:1px solid #f8c7b0;padding:8px 12px;font-size:13px;color:var(--c-text,#16212E)}' +
    '.sup-strip[hidden]{display:none}.sup-badge{display:inline-flex;align-items:center;gap:6px;background:#fff;color:#b23d10;border:1px solid #f8c7b0;border-radius:999px;padding:2px 10px;font-size:12px;font-weight:700;white-space:nowrap}' +
    '.sup-text{flex:1;min-width:180px}.sup-x{margin-inline-start:auto;width:32px;height:32px;border-radius:10px;border:1px solid #f8c7b0;background:#fff;color:#b23d10;cursor:pointer;font-size:15px}' +
    'body.sup-ro [data-sup-locked="1"]{cursor:not-allowed;opacity:.65;border-style:dashed}';
  function style() { if (d.getElementById('sup-style')) return; var st = d.createElement('style'); st.id = 'sup-style'; st.textContent = CSS; (d.head || d.documentElement).appendChild(st); }
  function drawStrip() {
    if (strip && strip.isConnected) return;
    strip = d.createElement('div'); strip.className = 'sup-strip'; strip.setAttribute('data-sup-strip', ''); strip.setAttribute('role', 'note');
    strip.innerHTML = '<span class="sup-badge">👁 اطّلاع فقط</span><span class="sup-text"></span>' +
      '<button type="button" class="sup-x" data-sup-close aria-label="إخفاء" title="إخفاء">✕</button>';
    strip.querySelector('.sup-text').textContent = STRIP_TEXT;
    strip.querySelector('[data-sup-close]').onclick = function () { try { w.sessionStorage.setItem(HIDE_KEY, '1'); } catch (e) {} strip.hidden = true; };
    strip.hidden = hidden() || practising();
    var top = d.querySelector('.topbar, header'); if (top && top.parentNode) top.parentNode.insertBefore(strip, top.nextSibling); else d.body.prepend(strip);
  }
  // a locked button never runs its handler, even if a screen re-enables it before the next sweep
  function guard(ev) {
    var el = ev.target && ev.target.closest && ev.target.closest('[data-sup-locked="1"]');
    if (el && !practising()) { ev.preventDefault(); ev.stopImmediatePropagation(); }
  }
  function mount(a) {
    admin = a || (w.SSMPDAuth && w.SSMPDAuth.currentAdmin);
    if (!admin || !(w.SSMPDRoles && w.SSMPDRoles.isSupervisor(admin))) return false;
    d.body.classList.add('sup-ro'); style();
    drawStrip(); sweep();
    if (!observer) {
      var queued = false;   // many DOM changes in one frame → one sweep
      observer = new MutationObserver(function () { if (queued) return; queued = true;
        (w.requestAnimationFrame || w.setTimeout)(function () { queued = false; if (!strip || !strip.isConnected) drawStrip(); sweep(); }); });
      observer.observe(d.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
      d.addEventListener('click', guard, true);
    }
    return true;
  }
  w.SSMPDSupervisor = { mount: mount, sweep: sweep, isWrite: isWrite, REASON: REASON };
})(window, document);
