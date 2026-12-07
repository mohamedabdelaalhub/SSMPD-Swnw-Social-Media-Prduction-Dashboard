/* SSMPD — «الحجز التلقائي اللي بيفضل مفتوح» (owner 2026-12-05 «اسأل الموظف قبل ما يتقفل»).
   Case: the booking agent made an auto-booking «الخدمة تتحدد عند الحضور» for a patient; at the desk the employee booked the real
   services on a NEW booking with the same doctor / جهة and registered the arrival on it → the auto-booking stayed «محجوز» (an extra
   card, «متأخر» / «لم يحضر», a reminder for a patient who is already here).
   Now, after ANY arrival (الحجز والاستقبال «تسجيل حضور», تشغيل اليوم «وصل», and «وصل — اختار الخدمة الأول»), when the same patient
   still has another «الخدمة تتحدد عند الحضور» booking that is «محجوز» with the same doctor / جهة the same Cairo day, a window asks:
        «الحجز التلقائي ده نفس الزيارة؟»
        «أيوه نفس الزيارة — اقفله» → the usual clinic_reception_command('cancel') with the reason «اتدمج مع زيارة الوصول»
                                    (the same cancel an employee does by hand; its reminders are cancelled with it)
        «لأ سيبه» (focused, the default) / ✕ / Esc / a click outside → nothing is sent.
   Never automatic, never blocks the arrival: any read error → no window. The server switch lab_merge_later_on() stays OFF.
   Hooks: wraps SSMPDArrivalCollect.afterArrive / onCommand (every arrival path already calls one of them). Live workspace only. */
(function (w) {
  'use strict';
  var d = w.document, LABEL = 'الخدمة تتحدد عند الحضور', REASON = 'اتدمج مع زيارة الوصول', asked = {};
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function day(v) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(v)); }
  function hm(v) { return new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }).format(new Date(v)); }
  function toast(m, k) { var T = w.SSMPDToast; try { if (T && typeof T.show === 'function') T.show(m, k); else if (typeof T === 'function') T(m, k); } catch (_) {} }
  function rpc(n, a) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(Error('no db'));
    return Promise.resolve(c.rpc(n, a)).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function live(c) {
    if (!c || c.sandbox) return false;
    var m = c.data && c.data.workspace && c.data.workspace.mode;
    return !m || m === 'live';
  }
  function wsOf(c, o) { return (o && o.workspace) || (c && (c.workspace || (c.data && c.data.workspace && c.data.workspace.id))) || null; }
  function isLater(a, svc) { return !!(a.service_later || (svc && (svc.placeholder || /^LATER-/.test(svc.code || '')))); }
  /* the other «الخدمة تتحدد عند الحضور» bookings still «محجوز» for the same patient / doctor / day */
  function find(ws, apptId) {
    var t = day(Date.now());
    return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: t, p_to: t }).then(function (s) {
      if (!s || !Array.isArray(s.appointments)) return [];
      var svc = {}; (s.services || []).forEach(function (x) { svc[x.id] = x; });
      var a = s.appointments.filter(function (x) { return x.id === apptId; })[0];
      if (!a) return [];
      var prov = {}; (s.providers || []).forEach(function (x) { prov[x.id] = x; });
      return s.appointments.filter(function (x) {
        return x.id !== a.id && x.status === 'booked' && x.patient_id === a.patient_id && x.provider_id === a.provider_id &&
          day(x.starts_at) === day(a.starts_at) && isLater(x, svc[x.service_id]);
      }).map(function (x) { return { id: x.id, starts_at: x.starts_at, provider: (prov[x.provider_id] || {}).name || '' }; });
    }, function () { return []; });
  }
  function anyModal() { return d.querySelector('.rx-modal, .emv-back, .lm-back, [data-ac-print]'); }
  function waitNoModal() {
    return new Promise(function (done) { var n = 0; (function look() { if (!anyModal() || ++n > 4500) { done(); return; } setTimeout(look, 400); })(); });
  }
  function css() {
    if (d.getElementById('later-merge-css')) return;
    var s = d.createElement('style'); s.id = 'later-merge-css';
    s.textContent = '.lm-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100001;padding:16px}' +
      '.lm{background:#fff;border-radius:16px;max-width:480px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden;font-family:inherit}' +
      '.lm-head{background:#0F369D;color:#fff;display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700}' +
      '.lm-x{background:rgba(255,255,255,.18);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}' +
      '.lm-body{padding:16px;display:grid;gap:14px}.lm-msg{margin:0;border:2px solid #F15A22;background:#FFF4EE;border-radius:12px;padding:12px;line-height:1.9;font-size:14px;color:#16212E}' +
      '.lm-btns{display:flex;gap:8px;flex-wrap:wrap}.lm-btns .btn{flex:1;min-width:150px}';
    d.head.appendChild(s);
  }
  /* list → Promise<boolean> (true only on «أيوه نفس الزيارة — اقفله») */
  function ask(list) {
    css();
    return new Promise(function (done) {
      var when = list.map(function (x) { return 'الساعة ' + hm(x.starts_at) + (x.provider ? ' مع ' + x.provider : ''); }).join(' و');
      var back = d.createElement('div'); back.className = 'lm-back'; back.setAttribute('data-later-merge', '');
      back.innerHTML = '<div class="lm" role="alertdialog" aria-modal="true" aria-labelledby="lm-title" aria-describedby="lm-msg">' +
        '<div class="lm-head"><span id="lm-title">الحجز التلقائي ده نفس الزيارة؟</span><button type="button" class="lm-x" data-lm-x aria-label="قفل">✕</button></div>' +
        '<div class="lm-body"><p class="lm-msg" id="lm-msg" data-lm-msg>المريض ده لسه عليه ' + (list.length > 1 ? list.length + ' حجوزات تلقائية' : 'حجز تلقائي') +
        ' النهارده ' + esc(when) + ' مكتوب عليه «' + LABEL + '» وحالته «محجوز». لو هو نفس الزيارة اللي اتسجّل وصولها دلوقتي، اقفله علشان ميبانش مريض مستنّي ولا يطلع عليه «لم يحضر» أو تذكير. هيتكتب عليه «' + REASON + '».</p>' +
        '<div class="lm-btns"><button type="button" class="btn" data-lm-keep>لأ سيبه</button>' +
        '<button type="button" class="btn btn-primary" data-lm-yes>أيوه نفس الزيارة — اقفله</button></div></div></div>';
      d.body.appendChild(back);
      function finish(v) { d.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish(false); } }
      d.addEventListener('keydown', key, true);
      back.querySelector('[data-lm-yes]').onclick = function () { finish(true); };
      back.querySelector('[data-lm-keep]').onclick = function () { finish(false); };
      back.querySelector('[data-lm-x]').onclick = function () { finish(false); };
      back.addEventListener('click', function (e) { if (e.target === back) finish(false); });
      var def = back.querySelector('[data-lm-keep]'); if (def && def.focus) def.focus();
    });
  }
  function close(ws, list) {
    return list.reduce(function (p, x) {
      return p.then(function (n) {
        return rpc('clinic_reception_command', { p_workspace: ws, p_action: 'cancel', p_payload: { id: x.id, reason: REASON }, p_token: w.crypto.randomUUID() })
          .then(function () { return n + 1; });
      });
    }, Promise.resolve(0)).then(function (n) {
      toast(n > 1 ? 'اتقفلت ' + n + ' حجوزات تلقائية — ' + REASON : 'اتقفل الحجز التلقائي — ' + REASON, 'success');
      return n;
    }, function (e) { toast((e && e.message) || 'ما اتقفلش الحجز التلقائي', 'error'); return 0; });
  }
  /* after an arrival: o = {c, workspace, appointment_id} → Promise<'none'|'kept'|number closed> */
  function after(o) {
    o = o || {}; var c = o.c, ws = wsOf(c, o), id = o.appointment_id;
    if (!ws || !id || !live(c)) return Promise.resolve('none');
    if (asked[id] && Date.now() - asked[id] < 120000) return Promise.resolve('none');
    asked[id] = Date.now();
    return find(ws, id).then(function (list) {
      if (!list.length) return 'none';
      return waitNoModal().then(function () { return ask(list); }).then(function (yes) {
        if (!yes) return 'kept';
        return close(ws, list).then(function (n) {
          try { if (c && typeof c.load === 'function') c.load(); } catch (_) {}
          return n;
        });
      });
    }).catch(function () { return 'none'; });
  }
  function hook() {
    var AC = w.SSMPDArrivalCollect; if (!AC || AC.__laterMerge) return !!AC;
    var aa = AC.afterArrive, oc = AC.onCommand;
    AC.afterArrive = function (o) {
      var r = aa ? aa.apply(this, arguments) : Promise.resolve(null);
      Promise.resolve(r).catch(function () {}).then(function () { return after(o); });
      return r;
    };
    AC.onCommand = function (action, payload, c) {
      var r = oc ? oc.apply(this, arguments) : null;
      if (action === 'arrive' && payload && payload.id) Promise.resolve(r).catch(function () {}).then(function () { return after({ c: c, appointment_id: payload.id }); });
      return r;
    };
    AC.__laterMerge = true; return true;
  }
  if (!hook()) d.addEventListener('DOMContentLoaded', hook);
  w.SSMPDLaterMerge = { after: after, find: find, ask: ask, close: close, hook: hook, REASON: REASON, _asked: asked };
})(window);
