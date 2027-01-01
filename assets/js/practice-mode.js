/* «وضع التجربة» P2 (owner 2026-12-14 via main chat 9): a header button that moves any active employee into the branch's shared
   TRAINING space (public.clinic_reception_training, 20261214290000) — the real reception screen on a non-live workspace, so nothing
   reaches money, stock, messages, the approvals bell, leads / patients or reports (20261214280000 + finance f1–f5).
   While it is on: an orange banner says so on every screen, every other module / tab / bell / search is hidden, «✕ اخرج من التجربة»
   leaves (page reload = the normal dashboard again), and a super admin / general manager can start the space fresh.
   ON since 2026-12-15 (owner «افتح وضع التجربة»); window.SSMPD_PRACTICE_MODE = false before this file loads turns it off.
   Keep data (owner 2026-12-17, 20261217700000): nothing is wiped automatically — a reload / closing the browser brings the employee back
   to the same space (localStorage per admin, re-checked with 'open'); «🗑️ مسح الداتا كلها» (any employee, confirm) wipes only their own
   space and starts them a fresh own one ('wipe'); «🧹 تنظيف نظام التجربة كله» (super admin / general manager, type «امسح») wipes every
   training space of the branch ('reset'). */
(function (w, d) {
  'use strict';
  var KEY = 'ssmpd.practice', ws = null, banner = null, observer = null, dlg = null;
  if (w.SSMPD_PRACTICE_MODE === undefined) w.SSMPD_PRACTICE_MODE = true;   // ON — owner 2026-12-15 «افتح وضع التجربة» (via main chat 9)
  function enabled() { return w.SSMPD_PRACTICE_MODE === true; }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function isManager() { var a = admin(), R = w.SSMPDRoles; if (!a) return false;
    return R && R.hasRole ? (R.hasRole(a, 'super_admin') || R.hasRole(a, 'general_manager')) : (a.role === 'super_admin' || a.role === 'general_manager'); }
  function rpc(name, args) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (!r || r.error) throw new Error((r && r.error && r.error.message) || 'حصل خطأ'); return r.data; }); }
  function store() { try { return w.localStorage; } catch (e) { return null; } }
  function saved() { try { var st = store(), s = JSON.parse((st && st.getItem(KEY)) || 'null'), a = admin(); return s && a && s.admin === a.id && s.ws ? s : null; } catch (e) { return null; } }
  function save(id) { var a = admin(), st = store(); ws = id; try { if (st) st.setItem(KEY, JSON.stringify({ ws: id, admin: a && a.id })); } catch (e) {} }
  function clear() { ws = null; try { var st = store(); if (st) st.removeItem(KEY); } catch (e) {} }

  function say(text, bad) { var m = banner && banner.querySelector('[data-practice-msg]'); if (m) { m.textContent = text || ''; m.classList.toggle('bad', !!bad); } }
  function drawBanner() {
    var shell = d.querySelector('.app-shell'); if (!shell) return;
    if (!banner) { banner = d.createElement('div'); banner.className = 'practice-banner'; banner.setAttribute('role', 'status'); banner.setAttribute('data-practice-banner', ''); }
    banner.innerHTML = '<b>وضع التجربة</b><span>أي حجز أو تنفيذ أو تحصيل هنا للتدريب بس — مش بيتحسب ولا بيوصل لحد</span>' +
      '<span class="practice-msg" data-practice-msg>دي مساحة التجربة بتاعتك — محفوظة لحد ما تمسحها بنفسك</span>' +
      '<button type="button" class="btn sm practice-wipe" data-practice-wipe>🗑️ مسح الداتا كلها</button>' +
      (isManager() ? '<button type="button" class="btn sm practice-reset" data-practice-reset>🧹 تنظيف نظام التجربة كله</button>' : '') +
      '<button type="button" class="btn sm practice-exit" data-practice-exit aria-label="اخرج من التجربة">✕ اخرج من التجربة</button>';
    var top = shell.querySelector('.topbar'); if (top && top.nextSibling !== banner) top.parentNode.insertBefore(banner, top.nextSibling); else if (!top && banner.parentNode !== shell) shell.prepend(banner);
    banner.querySelector('[data-practice-exit]').onclick = exit;
    banner.querySelector('[data-practice-wipe]').onclick = function () { confirmBox('wipe'); };
    var rs = banner.querySelector('[data-practice-reset]'); if (rs) rs.onclick = function () { confirmBox('reset'); };
  }
  function closeBox() { if (dlg) dlg.remove(); dlg = null; }
  // one confirm window for both wipes: nothing is sent before «أيوه امسح» / «نضّف كله» (the manager one also needs «امسح» typed)
  function confirmBox(kind) {
    closeBox(); var all = kind === 'reset';
    dlg = d.createElement('div'); dlg.className = 'practice-dlg-back'; dlg.setAttribute('data-practice-dlg', kind);
    dlg.innerHTML = '<div class="practice-dlg" role="dialog" aria-modal="true" aria-labelledby="practice-dlg-t">' +
      '<div class="practice-dlg-head"><b id="practice-dlg-t">' + (all ? '🧹 تنظيف نظام التجربة كله' : '🗑️ مسح الداتا كلها') + '</b>' +
      '<button type="button" class="btn sm" data-practice-dlg-x aria-label="اقفل">✕</button></div>' +
      (all ? '<p class="practice-dlg-warn">هتتمسح كل بيانات التجربة لكل الموظفين من السيرفر، ومش هترجع. كل المساحات (المشتركة والخاصة) هتتمسح ويبدأ نظام التجربة من الأول.</p>' +
             '<label class="practice-dlg-type">اكتب «امسح» علشان تأكّد<input type="text" data-practice-dlg-word autocomplete="off"></label>'
           : '<p class="practice-dlg-warn">كل بيانات التجربة بتاعتك هتتمسح ومش هترجع — متأكد؟ الحجوزات والمرضى التجريبيين والتحصيلات اللي عملتها في التجربة هتتمسح من السيرفر، وتبدأ مساحة تجربة جديدة فاضية.</p>' +
             '<p class="practice-dlg-note">ده بيمسح شغل التجربة بتاعك إنت بس ويبدأ لك مساحة لوحدك. شغل زمايلك في التجربة مش بيتأثر، والشغل الحقيقي مش بيتأثر خالص.</p>') +
      '<p class="practice-dlg-err" data-practice-dlg-err></p>' +
      '<div class="practice-dlg-btns"><button type="button" class="btn danger" data-practice-dlg-yes' + (all ? ' disabled' : '') + '>' + (all ? 'نضّف كله' : 'أيوه امسح') + '</button>' +
      '<button type="button" class="btn" data-practice-dlg-no>لأ، رجوع</button></div></div>';
    d.body.appendChild(dlg);
    var yes = dlg.querySelector('[data-practice-dlg-yes]'), word = dlg.querySelector('[data-practice-dlg-word]'), err = dlg.querySelector('[data-practice-dlg-err]');
    dlg.querySelector('[data-practice-dlg-x]').onclick = closeBox; dlg.querySelector('[data-practice-dlg-no]').onclick = closeBox;
    dlg.addEventListener('click', function (e) { if (e.target === dlg) closeBox(); });
    dlg.addEventListener('keydown', function (e) { if (e.key === 'Escape') closeBox(); });
    if (word) { word.oninput = function () { yes.disabled = word.value.trim() !== 'امسح'; }; word.focus(); } else yes.focus();
    yes.onclick = function () {
      if (all && word.value.trim() !== 'امسح') return;
      yes.disabled = true; err.textContent = ''; say(all ? 'بيتنضف نظام التجربة…' : 'بيتمسح…');
      rpc('clinic_reception_training', { p_action: kind }).then(function (r) {
        closeBox(); save(r.workspace_id); say(all ? 'اتنضف نظام التجربة كله ✓ — بدأ من الأول' : 'اتمسحت ✓ — بدأت مساحة تجربة جديدة'); showReception(true);
      }, function (e) { yes.disabled = false; err.textContent = e.message; say(e.message, true); });
    };
  }
  function showReception(force) {
    var view = d.getElementById('view-container'); if (!view || !w.SSMPDReception || !w.SSMPDReception.render) return;
    if (!force && view.getAttribute('data-practice-view') === ws) return;
    var fresh = view.cloneNode(false); fresh.setAttribute('data-practice-view', ws); view.replaceWith(fresh); w.SSMPDReception.render(fresh);
    var sec = d.querySelector('#brand-section-name .brand-section'); if (sec) sec.textContent = 'وضع التجربة — خدمات العيادات الخارجية';
  }
  function apply() {
    d.body.classList.add('practice-on'); drawBanner(); showReception(false);
    if (!observer) { observer = new MutationObserver(function () { if (!ws) return; if (!banner || !banner.isConnected) drawBanner();
        var v = d.getElementById('view-container'); if (v && v.getAttribute('data-practice-view') !== ws) showReception(false); });
      observer.observe(d.body, { childList: true, subtree: true }); }
  }
  function enter(btn) {
    if (btn) btn.disabled = true;
    return rpc('clinic_reception_training', { p_action: 'open' }).then(function (r) { save(r.workspace_id); if (btn) btn.disabled = false; apply(); },
      function (e) { if (btn) { btn.disabled = false; btn.title = e.message; } throw e; });
  }
  function exit() { clear(); closeBox(); if (observer) { observer.disconnect(); observer = null; } d.body.classList.remove('practice-on'); if (banner) banner.remove(); banner = null; w.location.reload(); }
  function mountButton() {
    if (!enabled() || !admin()) return;
    var tools = d.querySelector('.topbar-tools'); if (!tools || tools.querySelector('[data-practice-toggle]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'btn ghost sm header-icon practice-toggle'; b.setAttribute('data-practice-toggle', '');
    b.title = 'ادخل وضع التجربة — اتدرّب على شاشة الاستقبال من غير ما حاجة تتحسب. الزرار ده بيختفي وانت جوّه التجربة؛ لو شايفه يبقى انت على الشغل الحقيقي'; b.setAttribute('aria-label', 'ادخل وضع التجربة'); b.textContent = 'ادخل وضع التجربة';   // owner 2026-12-18: an action, not a status (it is hidden while practice is on)
    b.onclick = function () { if (ws) return; enter(b).catch(function () {}); };
    tools.prepend(b);
    // back after a reload / a closed browser: same space at once, then 'open' re-checks it (an archived or wiped space → the server's current one)
    var s = saved(); if (s && !ws) { ws = s.ws; apply();
      rpc('clinic_reception_training', { p_action: 'open' }).then(function (r) { if (ws && r && r.workspace_id && r.workspace_id !== ws) { save(r.workspace_id); showReception(true); } }, function () {}); }
  }
  function start() { if (!enabled()) return; mountButton(); new MutationObserver(mountButton).observe(d.body, { childList: true, subtree: true }); }
  w.SSMPDPractice = { workspace: function () { return ws; }, enabled: enabled, enter: enter, exit: exit };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
