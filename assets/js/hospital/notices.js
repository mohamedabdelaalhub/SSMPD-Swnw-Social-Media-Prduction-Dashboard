/* A hospital notice for the person who has the duty (a critical incident → the administrative manager), on any screen, while the hospital branch is picked (owner 2026-12-29).
   Loaded only when hospital_home answered with a service for this account. One card at a time, the urgent one first; ✕ closes it for this person. */
(function (w, d) {
  'use strict';
  var box = null, timer = 0, busy = false;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) { return Promise.resolve(w.SSMPDDb.client.rpc(n, a || {})).then(function (r) { if (r.error) throw r.error; return r.data; }); }
  function here() { var s = w.SSMPDBranchScope && w.SSMPDBranchScope.current(); return function (b) { return s && !s.isDefault && (s.all || s.id === b.id); }; }
  function paint(l) {
    var b = (l || []).filter(here()).filter(function (x) { return (x.notices || []).length; })[0], n = b && (b.notices.find(function (x) { return x.urgent; }) || b.notices[0]);
    if (!n || d.querySelector('[data-hospital]')) { if (box) box.remove(); box = null; return; }   /* the service's own screen shows it */
    if (!box) { box = d.createElement('div'); d.body.appendChild(box); }
    box.className = 'calm calm-one hsp hsp-toast'; box.dir = 'rtl'; box.setAttribute('role', 'status'); box.setAttribute('data-hospital-notice', n.id);
    box.innerHTML = '<section class="calm-note ' + (n.urgent ? 'no' : '') + '"><span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/></svg></span><h3>' + esc(n.title) + '</h3><button type="button" class="calm-icon-btn" data-x aria-label="إغلاق الإشعار"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button><p>' + esc(b.name) + ' · ' + esc(n.body) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-go>فتح التفاصيل</button></div></section>';
    box.querySelector('[data-x]').onclick = function () { rpc('hospital_notice_seen', { p_branch: b.id, p_id: n.id }).then(function (left) { b.notices = left; paint(l); }, function () { box.remove(); box = null; }); };
    box.querySelector('[data-go]').onclick = function () { box.remove(); box = null; w.SSMPDGotoTab('hospital_support'); };
  }
  function load() { if (busy || d.hidden || !w.SSMPDAuth || !w.SSMPDAuth.currentAdmin) return; busy = true; rpc('hospital_home').then(function (l) { busy = false; paint(l); }, function () { busy = false; }); }
  w.SSMPDHospitalNotices = { start: function (first) { clearInterval(timer); timer = setInterval(load, 60000); paint(first); } };
})(window, document);
