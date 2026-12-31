/* «عندك كلام ما اتحفظش»: ✕, Esc, a press outside and Back asked nothing and threw away what was typed in most windows (full screen check 2026-12-31).
   One guard for every window. It counts only what the person typed in a text box of that window and is still there; search boxes, choices and text put by
   the screen do not count. Pressing the window's own save clears it, and a window closed by its own code (after a save) is never stopped. The words and the
   look are the patient forms' own question (patient-profile-ui.js); a form that asks by itself (guardForm, data-form-guard) is left to it,
   and so is a window that keeps the words itself till the next opening (KEEPS): there nothing is lost, so nothing is asked. */
(function (w, d) {
  'use strict';
  var OVERLAY = '.modal-backdrop,.rx-modal,.wp-overlay,dialog[open],[role="dialog"]', CLOSE = '[data-close],[data-rht-x],[data-hra-close],.modal-close,[data-x],button[aria-label="إغلاق"],button[aria-label="قفل"]';
  var KEEPS = '.mr-panel,[data-mtg-panel]';   // «طلب تعديل», the support questions, the meetings
  var typed = [], asking = false, finish = null, n = 0;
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
  function stops(btn) { var o = overlay(btn); if (!dirty(o, btn)) return false; ask(o, function () { btn.click(); }); return true; }
  d.addEventListener('input', function (e) { var el = e.target; if (e.isTrusted && el && text(el) && typed.indexOf(el) < 0 && overlay(el)) typed.push(el); }, true);
  w.addEventListener('click', function (e) {
    if (!e.isTrusted || !typed.length || !e.target.closest || e.target.closest('[data-form-leave]')) return;
    var b = e.target.closest(CLOSE), o = overlay(b || e.target); if (!o) return;
    if (b ? dirty(o, b) : e.target === o && dirty(o)) { b = b || closer(o); halt(e); ask(o, function () { if (b && b.isConnected) b.click(); else o.click(); }); return; }
    if (!b && e.target.closest('[type="submit"],form button:not([type]),.btn-primary,.primary')) { var at = o; w.setTimeout(function () { clean(at); }, 0); }
  }, true);
  w.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && asking) { halt(e); finish(false); return; }   // Esc on the question = keep writing; the window behind must not hear it
    if (e.key !== 'Escape' || !e.isTrusted || !typed.length || d.querySelector('[data-form-leave]') || (e.target.closest && e.target.closest('[aria-expanded="true"]'))) return;
    var o = top(); if (!dirty(o)) return; halt(e);
    ask(o, function () { var c = closer(o); if (c) c.click(); else d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); });
  }, true);
  w.SSMPDUnsavedText = { stops: stops };
})(window, document);
