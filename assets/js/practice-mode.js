/* «وضع التجربة» P2 (owner 2026-12-14 via main chat 9): a header button that moves any active employee into the branch's shared
   TRAINING space (public.clinic_reception_training, 20261214290000) — the real reception screen on a non-live workspace, so nothing
   reaches money, stock, messages, the approvals bell, leads / patients or reports (20261214280000 + finance f1–f5).
   While it is on: an orange banner says so on every screen, every other module / tab / bell / search is hidden, «✕ اخرج من التجربة»
   leaves (page reload = the normal dashboard again), and a super admin / general manager can start the space fresh.
   ON since 2026-12-15 (owner «افتح وضع التجربة»); window.SSMPD_PRACTICE_MODE = false before this file loads turns it off. */
(function (w, d) {
  'use strict';
  var KEY = 'ssmpd.practice', ws = null, banner = null, observer = null, resetArmed = false;
  if (w.SSMPD_PRACTICE_MODE === undefined) w.SSMPD_PRACTICE_MODE = false;  // OFF again 2026-12-15 — the training snapshot timed out on live; back ON with the fix
  function enabled() { return w.SSMPD_PRACTICE_MODE === true; }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function isManager() { var a = admin(), R = w.SSMPDRoles; if (!a) return false;
    return R && R.hasRole ? (R.hasRole(a, 'super_admin') || R.hasRole(a, 'general_manager')) : (a.role === 'super_admin' || a.role === 'general_manager'); }
  function rpc(name, args) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (!r || r.error) throw new Error((r && r.error && r.error.message) || 'حصل خطأ'); return r.data; }); }
  function saved() { try { var s = JSON.parse(sessionStorage.getItem(KEY) || 'null'), a = admin(); return s && a && s.admin === a.id && s.ws ? s : null; } catch (e) { return null; } }
  function save(id) { var a = admin(); ws = id; try { sessionStorage.setItem(KEY, JSON.stringify({ ws: id, admin: a && a.id })); } catch (e) {} }
  function clear() { ws = null; try { sessionStorage.removeItem(KEY); } catch (e) {} }

  function say(text, bad) { var m = banner && banner.querySelector('[data-practice-msg]'); if (m) { m.textContent = text || ''; m.classList.toggle('bad', !!bad); } }
  function drawBanner() {
    var shell = d.querySelector('.app-shell'); if (!shell) return;
    if (!banner) { banner = d.createElement('div'); banner.className = 'practice-banner'; banner.setAttribute('role', 'status'); banner.setAttribute('data-practice-banner', ''); }
    banner.innerHTML = '<b>وضع التجربة</b><span>أي حجز أو تنفيذ أو تحصيل هنا للتدريب بس — مش بيتحسب ولا بيوصل لحد</span>' +
      '<span class="practice-msg" data-practice-msg></span>' +
      (isManager() ? '<button type="button" class="btn sm practice-reset" data-practice-reset>ابدأ تدريب جديد</button>' : '') +
      '<button type="button" class="btn sm practice-exit" data-practice-exit aria-label="اخرج من التجربة">✕ اخرج من التجربة</button>';
    var top = shell.querySelector('.topbar'); if (top && top.nextSibling !== banner) top.parentNode.insertBefore(banner, top.nextSibling); else if (!top && banner.parentNode !== shell) shell.prepend(banner);
    banner.querySelector('[data-practice-exit]').onclick = exit;
    var rs = banner.querySelector('[data-practice-reset]');
    if (rs) rs.onclick = function () {
      if (!resetArmed) { resetArmed = true; rs.textContent = 'متأكد؟ اضغط تاني — كل التدريب هيتمسح'; return; }
      resetArmed = false; rs.disabled = true; say('بيتجهز تدريب جديد…');
      rpc('clinic_reception_training', { p_action: 'reset' }).then(function (r) { save(r.workspace_id); rs.disabled = false; rs.textContent = 'ابدأ تدريب جديد'; say('اتعمل تدريب جديد'); showReception(true); },
        function (e) { rs.disabled = false; rs.textContent = 'ابدأ تدريب جديد'; say(e.message, true); });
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
  function exit() { clear(); if (observer) { observer.disconnect(); observer = null; } d.body.classList.remove('practice-on'); if (banner) banner.remove(); banner = null; w.location.reload(); }
  function mountButton() {
    if (!enabled() || !admin()) return;
    var tools = d.querySelector('.topbar-tools'); if (!tools || tools.querySelector('[data-practice-toggle]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'btn ghost sm header-icon practice-toggle'; b.setAttribute('data-practice-toggle', '');
    b.title = 'وضع التجربة — اتدرّب على شاشة الاستقبال من غير ما حاجة تتحسب'; b.setAttribute('aria-label', 'وضع التجربة'); b.textContent = 'تجربة';
    b.onclick = function () { if (ws) return; enter(b).catch(function () {}); };
    tools.prepend(b);
    var s = saved(); if (s && !ws) { ws = s.ws; apply(); }
  }
  function start() { if (!enabled()) return; mountButton(); new MutationObserver(mountButton).observe(d.body, { childList: true, subtree: true }); }
  w.SSMPDPractice = { workspace: function () { return ws; }, enabled: enabled, enter: enter, exit: exit };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
