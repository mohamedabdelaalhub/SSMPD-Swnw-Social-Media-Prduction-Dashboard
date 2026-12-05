/* SSMPD — «إشعار بقرار الطلب» (owner 2026-12-05 «ظبط الإشعار باعتماد الطلبات»; mig 20261205430000).
   The notice itself lives in the 🔔 bell (personal_home_inbox, type 'rq_decision'): «طلبك (النوع — الفاتورة / المريض) اتقبل من
   الاسم — الساعة» / «… اترفض من الاسم — الساعة: السبب». This file:
   1) open(id): the bell click (app.js openHomeTarget) → public.clinic_reception_decision_notice(id) (own only; marks it read) →
      a window with the decision, who, when, the reason, and «افتح الحجز» (SSMPDReception.openAppointment) when it is linked to a
      booking. ✕ / «تمام» / Esc / a click outside close it (rule 10).
   2) live: a realtime subscription on public.request_decision_notices (own rows) refreshes the bell the moment a decision lands
      (the bell then shows its usual toast + sound for a new notice). */
(function (w, d) {
  'use strict';
  var live = null, liveFor = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function when(t) { try { return new Date(t).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', weekday: 'long', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); } catch (e) { return String(t || ''); } }
  function css() {
    if (d.getElementById('rqd-css')) return;
    var s = d.createElement('style'); s.id = 'rqd-css';
    s.textContent = '.rqd-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100002;padding:16px}' +
      '.rqd{background:#fff;border-radius:16px;max-width:460px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden;font-family:inherit}' +
      '.rqd-head{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700;color:#fff;background:#0F369D}' +
      '.rqd.no .rqd-head{background:#D0402A}.rqd.ok .rqd-head{background:var(--c-positive,#00B0BD)}' +
      '.rqd-x{background:rgba(255,255,255,.2);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}' +
      '.rqd-body{padding:16px;display:grid;gap:10px;font-size:14px;color:#16212E}.rqd-row{display:grid;grid-template-columns:90px 1fr;gap:8px}.rqd-row span{color:#5b6577}' +
      '.rqd-note{margin:0;border:2px solid #D0402A;background:#FDECEA;border-radius:12px;padding:10px;line-height:1.8}' +
      '.rqd-btns{display:flex;gap:8px;flex-wrap:wrap}.rqd-btns .btn{flex:1;min-width:130px}';
    d.head.appendChild(s);
  }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw r.error; return r && r.data; });
  }
  function show(n) {
    css();
    var ok = n.decision === 'approved', back = d.createElement('div');
    back.className = 'rqd-back'; back.setAttribute('data-rqd', n.id || '');
    var canOpen = !!(n.appointment_id && n.day && w.SSMPDReception && w.SSMPDReception.openAppointment);
    back.innerHTML = '<div class="rqd ' + (ok ? 'ok' : 'no') + '" role="dialog" aria-modal="true" aria-labelledby="rqd-title">' +
      '<div class="rqd-head"><span id="rqd-title">' + (ok ? '✅ طلبك اتقبل' : '⛔ طلبك اترفض') + '</span><button type="button" class="rqd-x" data-rqd-x aria-label="قفل">✕</button></div>' +
      '<div class="rqd-body">' +
      '<div class="rqd-row"><span>الطلب</span><b data-rqd-kind>' + esc(n.kind) + '</b></div>' +
      (n.subject ? '<div class="rqd-row"><span>على</span><b data-rqd-subject>' + esc(n.subject) + '</b></div>' : '') +
      '<div class="rqd-row"><span>' + (ok ? 'قبله' : 'رفضه') + '</span><b data-rqd-by>' + esc(n.by || '—') + '</b></div>' +
      '<div class="rqd-row"><span>امتى</span><b data-rqd-at>' + esc(when(n.at)) + '</b></div>' +
      (!ok ? '<p class="rqd-note" data-rqd-note><b>السبب:</b> ' + esc(n.note || 'من غير سبب مكتوب') + '</p>' : '') +
      '<div class="rqd-btns">' + (canOpen ? '<button type="button" class="btn btn-primary" data-rqd-open>افتح الحجز</button>' : '') +
      '<button type="button" class="btn" data-rqd-ok>تمام</button></div></div></div>';
    d.body.appendChild(back);
    function close() { d.removeEventListener('keydown', key, true); back.remove(); }
    function key(e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } }
    d.addEventListener('keydown', key, true);
    back.querySelector('[data-rqd-x]').onclick = close;
    back.querySelector('[data-rqd-ok]').onclick = close;
    back.addEventListener('click', function (e) { if (e.target === back) close(); });
    var o = back.querySelector('[data-rqd-open]');
    if (o) o.onclick = function () {
      close();
      Promise.resolve(w.SSMPDReception.openAppointment(n.appointment_id, n.day)).catch(function (e) { toast((e && e.message) || 'تعذر فتح الحجز', 'error'); });
    };
    var f = back.querySelector('[data-rqd-ok]'); if (f && f.focus) f.focus();
    return back;
  }
  function open(id) {
    if (!/^[0-9a-f-]{36}$/i.test(String(id || ''))) return Promise.resolve(null);
    return rpc('clinic_reception_decision_notice', { p_id: id }).then(function (n) {
      if (w.SSMPDPersonalHome && w.SSMPDPersonalHome.refreshNotifications) { try { w.SSMPDPersonalHome.refreshNotifications(true); } catch (e) {} }
      return n ? show(n) : null;
    }).catch(function (e) { toast((e && e.message) || 'تعذر فتح الإشعار', 'error'); return null; });
  }
  /* live: own rows only (RLS + filter) */
  function wire() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, c = w.SSMPDDb && w.SSMPDDb.client;
    if (!a || !a.id || !c || typeof c.channel !== 'function') { if (live && w.SSMPDDb && w.SSMPDDb.unsubscribe) { try { w.SSMPDDb.unsubscribe(live); } catch (e) {} } live = null; liveFor = null; return; }
    if (liveFor === a.id) return;
    if (live && w.SSMPDDb.unsubscribe) { try { w.SSMPDDb.unsubscribe(live); } catch (e) {} }
    liveFor = a.id;
    live = c.channel('request-decisions-' + a.id).on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'request_decision_notices', filter: 'recipient_admin_id=eq.' + a.id }, function () {
      if (w.SSMPDPersonalHome && w.SSMPDPersonalHome.refreshNotifications) { try { w.SSMPDPersonalHome.refreshNotifications(true); } catch (e) {} }
    }).subscribe();
  }
  var timer = w.setInterval(wire, 3000);
  w.SSMPDRequestDecisions = { open: open, show: show, wire: wire, _stop: function () { w.clearInterval(timer); } };
})(window, document);
