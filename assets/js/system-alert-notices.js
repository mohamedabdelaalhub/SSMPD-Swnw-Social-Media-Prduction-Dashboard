/* SSMPD — «تنبيه النظام» (owner 2026-12-09 via main chat 8: «اعمل التنبيه لو الربط وقع»; mig 20261209200000).
   The notice lives in the 🔔 bell (personal_home_inbox, type 'sys_alert'): «⚠️ تنبيه النظام: الربط مع ماسا واقع …». It reaches the
   super admin, the financial manager, the accountant (main or extra role) and the names in ops_private.system_alert_extra. This file:
   1) open(id): the bell click (app.js openHomeTarget) → public.system_alert_notice(id) (own only; marks it read) → a window with what
      happened, since when, and what to do meanwhile. ✕ / «تمام» / Esc / a click outside close it (rule 10).
   2) live: a realtime subscription on public.system_alert_notices (own rows) refreshes the bell the moment an alert lands. */
(function (w, d) {
  'use strict';
  var live = null, liveFor = null;
  var TITLE = { bridge_down: '⚠️ الربط مع ماسا واقع', bridge_reminder: '⚠️ الربط مع ماسا لسه واقع', bridge_up: '✅ الربط مع ماسا رجع' };
  var TODO = {
    bridge_down: 'الحجوزات الجديدة من ماسا (واتساب / ماسنجر / فيزيتا) مش بتوصل للداشبورد دلوقتي. لحد ما يرجع: سجّلوا أي حجز جديد يدوي من «الحجوزات»، وبلّغوا المسؤول عن جهاز الربط.',
    bridge_reminder: 'لسه الحجوزات الجديدة من ماسا مش بتوصل للداشبورد. كمّلوا تسجيل الحجوزات يدوي، واتأكدوا إن المسؤول عن جهاز الربط عرف.',
    bridge_up: 'الحجوزات بترجع توصل لوحدها. راجعوا الحجوزات اللي اتسجلت يدوي وقت الوقوع عشان مفيش حاجة تتكرر.'
  };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function when(t) { try { return new Date(t).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', weekday: 'long', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); } catch (e) { return String(t || ''); } }
  function css() {
    if (d.getElementById('sya-css')) return;
    var s = d.createElement('style'); s.id = 'sya-css';
    s.textContent = '.sya-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100002;padding:16px}' +
      '.sya{background:#fff;border-radius:16px;max-width:460px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden;font-family:inherit}' +
      '.sya-head{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700;color:#fff;background:#D0402A}' +
      '.sya.up .sya-head{background:var(--c-positive,#00B0BD)}' +
      '.sya-x{background:rgba(255,255,255,.2);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}' +
      '.sya-body{padding:16px;display:grid;gap:10px;font-size:14px;color:#16212E}.sya-row{display:grid;grid-template-columns:90px 1fr;gap:8px}.sya-row span{color:#5b6577}' +
      '.sya-todo{margin:0;border:2px solid #F15A22;background:#FEF1EA;border-radius:12px;padding:10px;line-height:1.8}.sya.up .sya-todo{border-color:var(--c-positive,#00B0BD);background:#E8F8F9}' +
      '.sya-btns{display:flex;gap:8px}.sya-btns .btn{flex:1}';
    d.head.appendChild(s);
  }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw r.error; return r && r.data; });
  }
  function show(n) {
    css();
    var up = n.kind === 'bridge_up', back = d.createElement('div');
    back.className = 'sya-back'; back.setAttribute('data-sya', n.id || '');
    back.innerHTML = '<div class="sya' + (up ? ' up' : '') + '" role="dialog" aria-modal="true" aria-labelledby="sya-title">' +
      '<div class="sya-head"><span id="sya-title">' + esc(TITLE[n.kind] || '⚠️ تنبيه النظام') + '</span><button type="button" class="sya-x" data-sya-x aria-label="قفل">✕</button></div>' +
      '<div class="sya-body">' +
      '<div class="sya-row"><span>التنبيه</span><b data-sya-msg>' + esc(n.message) + '</b></div>' +
      '<div class="sya-row"><span>امتى</span><b data-sya-at>' + esc(when(n.at)) + '</b></div>' +
      (n.down_since && !up ? '<div class="sya-row"><span>واقع من</span><b data-sya-since>' + esc(when(n.down_since)) + '</b></div>' : '') +
      '<p class="sya-todo" data-sya-todo>' + esc(TODO[n.kind] || '') + '</p>' +
      '<div class="sya-btns"><button type="button" class="btn" data-sya-ok>تمام</button></div></div></div>';
    d.body.appendChild(back);
    function close() { d.removeEventListener('keydown', key, true); back.remove(); }
    function key(e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } }
    d.addEventListener('keydown', key, true);
    back.querySelector('[data-sya-x]').onclick = close;
    back.querySelector('[data-sya-ok]').onclick = close;
    back.addEventListener('click', function (e) { if (e.target === back) close(); });
    var f = back.querySelector('[data-sya-ok]'); if (f && f.focus) f.focus();
    return back;
  }
  function open(id) {
    if (!/^[0-9a-f-]{36}$/i.test(String(id || ''))) return Promise.resolve(null);
    return rpc('system_alert_notice', { p_id: id }).then(function (n) {
      if (w.SSMPDPersonalHome && w.SSMPDPersonalHome.refreshNotifications) { try { w.SSMPDPersonalHome.refreshNotifications(true); } catch (e) {} }
      return n ? show(n) : null;
    }).catch(function (e) { toast((e && e.message) || 'تعذر فتح التنبيه', 'error'); return null; });
  }
  /* live: own rows only (RLS + filter) */
  function wire() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, c = w.SSMPDDb && w.SSMPDDb.client;
    if (!a || !a.id || !c || typeof c.channel !== 'function') { if (live && w.SSMPDDb && w.SSMPDDb.unsubscribe) { try { w.SSMPDDb.unsubscribe(live); } catch (e) {} } live = null; liveFor = null; return; }
    if (liveFor === a.id) return;
    if (live && w.SSMPDDb.unsubscribe) { try { w.SSMPDDb.unsubscribe(live); } catch (e) {} }
    liveFor = a.id;
    live = c.channel('system-alerts-' + a.id).on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'system_alert_notices', filter: 'recipient_admin_id=eq.' + a.id }, function () {
      if (w.SSMPDPersonalHome && w.SSMPDPersonalHome.refreshNotifications) { try { w.SSMPDPersonalHome.refreshNotifications(true); } catch (e) {} }
    }).subscribe();
  }
  var timer = w.setInterval(wire, 3000);
  w.SSMPDSystemAlerts = { open: open, show: show, wire: wire, _stop: function () { w.clearInterval(timer); } };
})(window, document);
