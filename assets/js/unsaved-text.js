/* «عندك كلام ما اتحفظش»: ✕, Esc, a press outside and Back asked nothing and threw away what was typed in most windows (full screen check 2026-12-31).
   One guard for every window. It counts only what the person typed in a text box of that window and is still there; search boxes, choices and text put by
   the screen do not count. A press on save forgets nothing by itself: what was typed is forgotten when the
   save is accepted (the window closes, its box is emptied or drawn again, or a message that is not an error shows), so a refused save loses nothing. A window
   closed by its own code is never stopped. The words and the
   look are the patient forms' own question (patient-profile-ui.js); a form that asks by itself (guardForm, data-form-guard) is left to it,
   and so is a window that keeps the words itself till the next opening (KEEPS): there nothing is lost, so nothing is asked. */
(function (w, d) {
  'use strict';
  var OVERLAY = '.modal-backdrop,.rx-modal,.wp-overlay,dialog[open],[role="dialog"]', CLOSE = '[data-close],[data-rht-x],[data-hra-close],.modal-close,[data-x],button[aria-label="إغلاق"],button[aria-label="قفل"],button[aria-label="اقفل"],button[aria-label="قفل المحادثة"],button[aria-label="قفل المساعد"],button[aria-label="قفل التفاصيل"],button[aria-label="اقفل التفاصيل"],button[aria-label="إغلاق التفاصيل"],button[aria-label="إغلاق التقرير"],button[aria-label="إغلاق التعديل"],button[aria-label="إغلاق الإعدادات"],button[aria-label="إغلاق المساعدة"],button[aria-label="قفل الدليل"],button[aria-label="قفل الفهرس"]';   // the same list as back-nav.js
  var KEEPS = '.mr-panel,[data-mtg-panel]';   // «طلب تعديل», the support questions, the meetings
  function on() { var c = w.SSMPD_CONFIG; return !!(c && c.switches && c.switches.askBeforeClosing); }   // config.js: off = no question, as it was
  var SAVE = /حفظ|سج[ّ]?ل|ابعت|إرسال|أرسل|تأكيد|أكّ?د|اعتم|save|send|confirm/i, typed = [], sent = null, said = false, asking = false, finish = null, n = 0;
  function shown(e) { return !!(e && e.isConnected && !e.hidden && e.getClientRects().length); }
  function overlay(e) { var o = null; for (var x = e; x && x.closest; x = o.parentElement) { x = x.closest(OVERLAY); if (!x) break; o = x; } return o; }
  function text(e) { return /^(TEXTAREA|INPUT)$/.test(e.tagName || '') && !/^(search|checkbox|radio|file|password|hidden|button|submit|range|color)$/.test(e.type) && e.getAttribute('role') !== 'combobox' && !/^(ابحث|دوّر|دور |بحث|اكتب حرف)/.test(e.placeholder || ''); }
  function dirty(o, b) {   // b = the ✕ pressed: it must be the ✕ of its own window (not of a small box inside it), and that window must hold the words
    if (!o || o.hasAttribute('data-form-guard') || o.matches(KEEPS)) return false;
    var own = b ? b.closest(OVERLAY) : o; if (b && b.matches(CLOSE) && closer(own) !== b) return false;
    var x = o.querySelector('.modal-close'); if (x && x.onclick && x.onclick.name === 'leave') return false;   // guardForm() asks by itself
    typed = typed.filter(function (e) { return e.isConnected && e.value.trim(); });
    return typed.some(function (e) { return own.contains(e); });
  }
  function clean(o) { typed = typed.filter(function (e) { return !o.contains(e); }); }
  function closer(o) { return Array.prototype.filter.call(o.querySelectorAll(CLOSE), shown)[0]; }
  function top() { return overlay(Array.prototype.filter.call(d.querySelectorAll(OVERLAY), shown).pop()); }
  function ask(o, go) {
    if (asking) return; asking = true;
    var en = d.documentElement.lang === 'en', R = w.SSMPDRoles, say = function (a, b, f) { return en ? b : f && R && R.say ? R.say(a, f) : a; }, q = d.createElement('dialog'), id = 'unsaved-' + (++n), was = d.activeElement;
    q.className = 'pp-confirm'; q.dataset.formLeave = '1'; q.setAttribute('aria-labelledby', id);
    q.innerHTML = '<h3 id="' + id + '">' + say('عندك كلام ما اتحفظش', 'You have unsaved text', 'لديك نص لم يُحفظ') + '</h3><p>' + say('لو قفلت دلوقتي، اللي كتبته هيروح.', 'If you close now, what you typed is lost.', 'إذا أغلقت الآن فستفقد ما كتبته.') + '</p><div class="pp-confirm-actions"><button type="button" class="btn" data-leave-stay>' + say('كمّل الكتابة', 'Keep writing', 'متابعة الكتابة') + '</button><button type="button" class="btn ghost" data-leave-go>' + say('اقفل من غير حفظ', 'Close without saving', 'إغلاق دون حفظ') + '</button></div>';
    function end(leave) { if (!asking) return; asking = false; if (q.open && q.close) q.close(); q.remove(); if (leave) { clean(o); go(); } else if (was && was.isConnected) was.focus(); }
    finish = end; q.querySelector('[data-leave-stay]').onclick = function () { end(false); }; q.querySelector('[data-leave-go]').onclick = function () { end(true); };
    q.addEventListener('cancel', function (e) { e.preventDefault(); end(false); });
    d.body.appendChild(q); if (q.showModal) q.showModal(); else q.setAttribute('open', ''); q.querySelector('[data-leave-stay]').focus();
  }
  function halt(e) { e.preventDefault(); e.stopImmediatePropagation(); }
  /* the back arrow and the phone's Back press the window's ✕ by code: they ask here first. true = the question is up */
  function stops(btn) { var o = on() && overlay(btn); if (!o || !dirty(o, btn)) return false; ask(o, function () { btn.click(); }); return true; }
  d.addEventListener('input', function (e) { var el = e.target; if (e.isTrusted && el && text(el) && typed.indexOf(el) < 0 && overlay(el)) typed.push(el); }, true);
  w.addEventListener('click', function (e) {
    if (!e.isTrusted || !typed.length || !on() || !e.target.closest || e.target.closest('[data-form-leave]')) return;
    var b = e.target.closest(CLOSE), o = overlay(b || e.target); if (!o) return;
    if (b ? dirty(o, b) : e.target === o && dirty(o)) { b = b || closer(o); halt(e); ask(o, function () { if (b && b.isConnected) b.click(); else o.click(); }); return; }
    var press = !b && e.target.closest('button,[type="submit"],[role="button"]');
    if (press && (press.matches('[type="submit"],form button:not([type]),.btn-primary,.primary') || SAVE.test(press.textContent))) {
      var list = typed.filter(function (x) { return o.contains(x); }).map(function (x) { return [x, x.value]; }); sent = null; said = false;
      w.setTimeout(function () { if (!said && list.length) sent = { at: Date.now(), list: list }; }, 0);   // a message in the very moment of the press is the form refusing it: nothing was sent
    }
  }, true);
  w.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && asking) { halt(e); finish(false); return; }   // Esc on the question = keep writing; the window behind must not hear it
    if (e.key !== 'Escape' || !e.isTrusted || !typed.length || !on() || d.querySelector('[data-form-leave]') || (e.target.closest && e.target.closest('[aria-expanded="true"]'))) return;
    var o = top(); if (!dirty(o)) return; halt(e);
    ask(o, function () { var c = closer(o); if (c) c.click(); else d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); });
  }, true);
  /* a good message after the press = accepted: what was sent is no longer «unsaved»; what was typed after the press still is */
  if (w.MutationObserver) new w.MutationObserver(function (l) {
    var ok = false, bad = false;
    l.forEach(function (m) { Array.prototype.forEach.call(m.addedNodes, function (x) { if (x.nodeType !== 1 || !/(^|\s)toast(\s|$)/.test(x.className || '')) return; if (x.getAttribute('role') === 'alert' || /toast-error/.test(x.className)) bad = true; else ok = true; }); });
    if (!ok && !bad) return; var s = sent; sent = null; said = true;
    if (s && ok && !bad && Date.now() - s.at < 60000) typed = typed.filter(function (e) { return !s.list.some(function (p) { return p[0] === e && p[1] === e.value; }); });
  }).observe(d.body || d.documentElement, { childList: true });
  w.SSMPDUnsavedText = { stops: stops };
})(window, document);
