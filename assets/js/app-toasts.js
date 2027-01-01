/* SSMPD — «إشعار حجز جديد / اعتماد الطلب» (owner 2026-12-06, design approved «تمام»; mockup
   docs/ui-references/mockups/booking-decision-toasts.html, mig 20261206110000).
   A white card in the corner, readable in full, for:
     - every new booking from an outside source (فيزيتا / اكشف / كلينيدو / ماسا / الموقع / وكيل الواتساب / بوابة المرضى) —
       reception, customer service, GM, super admin; a linked doctor sees his own bookings only (checked in the database);
     - every decision on MY request: «تم اعتماد …» / «اترفض …» (public.request_decision_notices, #1172).
   Each card: «فتح التفاصيل» (opens the booking / the decision) and ✕. Both close the card for good (app_toasts_dismiss, any device).
   Several at once → the OLDEST shows with an orange +N; +N opens the rest (search by typing, «افتح», ✕, Esc).
   «قفل الكل (N)» (owner 2026-12-29 «عايز زرار قفل كل النوتيفيكيشنز»): from two cards up, on the first card; closes every booking and
   decision card waiting now, for this person only. A card that arrives after the press still shows. The bookings and the 🔔 are not touched.
   Live through Realtime (booking_notices / request_decision_notices INSERT), with a 90 s refresh as a fallback. The 🔔 bell is unchanged. */
(function (w, d) {
  'use strict';
  var state = { me: null, bookings: [], decisions: [], list: null, q: '', live: [], timer: null, busy: false };
  var ICON = {
    booking: '<svg viewBox="0 0 24 24" fill="none" stroke="#16212E" stroke-width="2" stroke-linecap="round" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M3 10h18M8 3v4M16 3v4"/></svg>',
    approved: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="11" fill="#00B0BD"/><path d="M7 12.5l3.2 3L17 9" fill="none" stroke="#fff" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>',
    rejected: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="11" fill="#D0402A"/><path d="M8 8l8 8M16 8l-8 8" stroke="#fff" stroke-width="2.4" stroke-linecap="round"/></svg>'
  };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); if (!c) return Promise.reject(Error('no db')); return Promise.resolve(c.rpc(n, a || {})).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; }); }
  function cairoDay(ms) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(ms)); }
  function hm(v) { return new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }).format(new Date(v)); }
  function dayWord(v) {
    var k = cairoDay(new Date(v).getTime()), now = Date.now();
    if (k === cairoDay(now)) return 'النهارده'; if (k === cairoDay(now + 86400000)) return 'بكرة'; if (k === cairoDay(now - 86400000)) return 'امبارح';
    return new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', weekday: 'long', day: 'numeric', month: 'long' }).format(new Date(v));
  }
  function ago(v) { var m = Math.max(0, Math.round((Date.now() - new Date(v).getTime()) / 60000)); return m < 1 ? 'دلوقتي' : m < 60 ? 'من ' + m + ' دقيقة' : 'من ' + Math.round(m / 60) + ' ساعة'; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, ''); }
  function css() {
    if (d.getElementById('app-toasts-css')) return;
    var s = d.createElement('style'); s.id = 'app-toasts-css';
    s.textContent = '.atx-dock{position:fixed;top:72px;inset-inline-end:16px;z-index:9000;display:grid;gap:14px;width:min(440px,calc(100vw - 24px));pointer-events:none}' +
      '.atx{--tint:#8B95A1;position:relative;pointer-events:auto;background:#fff;border-radius:24px;padding:18px 18px 12px;display:grid;grid-template-columns:48px 1fr auto;gap:2px 14px;' +
      'box-shadow:0 1px 2px rgba(22,33,46,.06),0 14px 34px rgba(22,33,46,.16);overflow:hidden;font-family:inherit;color:#16212E;animation:atx-in .25s ease}' +
      '@keyframes atx-in{from{opacity:0;transform:translateY(-8px)}to{opacity:1;transform:none}}@media (prefers-reduced-motion:reduce){.atx{animation:none}}' +
      '.atx::before{content:"";position:absolute;top:0;inset-inline-start:0;width:220px;height:170px;pointer-events:none;background:radial-gradient(circle at 100% 0,color-mix(in srgb,var(--tint) 20%,transparent),transparent 70%)}' +
      '.atx>*{position:relative;z-index:1}.atx.ok{--tint:#00B0BD}.atx.no{--tint:#D0402A}' +
      '.atx-ic{grid-row:1/4;width:48px;height:48px;border-radius:50%;background:#fff;box-shadow:0 2px 8px rgba(22,33,46,.12);display:flex;align-items:center;justify-content:center}.atx-ic svg{width:22px;height:22px}' +
      '.atx-t{font-size:15.5px;font-weight:700;line-height:1.5;padding-top:2px}.atx-t em{font-style:normal;color:var(--tint)}.atx.bk .atx-t em{color:#F15A22}' +
      '.atx-m{grid-column:2;color:#6B7480;font-size:14px}.atx-s{grid-column:2;color:#6B7480;font-size:12.5px}' +
      '.atx-end{grid-row:1;grid-column:3;display:flex;align-items:center;gap:6px;align-self:start}' +
      '.atx-x{border:0;background:transparent;color:#4A5360;font-size:19px;line-height:1;width:32px;height:32px;border-radius:50%;cursor:pointer}.atx-x:hover{background:#F1F2F4}' +
      '.atx-n{min-width:30px;height:30px;padding:0 7px;border-radius:999px;background:#F15A22;color:#fff;font:inherit;font-weight:700;font-size:13px;display:flex;align-items:center;justify-content:center;direction:ltr;cursor:pointer;border:0}' +
      '.atx-a{grid-column:2/4;display:flex;margin-top:8px}' +
      '.atx-go{border:0;background:transparent;font:inherit;font-size:14.5px;padding:6px 10px;margin-inline-start:-10px;border-radius:10px;color:#16212E;font-weight:700;cursor:pointer;display:inline-flex;gap:8px;align-items:center;transition:background .15s}' +
      '.atx-all{margin-inline-start:auto;border:1px solid #D9DEE4;background:#fff;font:inherit;font-size:14px;font-weight:700;color:#16212E;padding:6px 14px;min-height:36px;border-radius:999px;cursor:pointer;white-space:nowrap}.atx-all:hover{background:#F1F2F4}.atx-all:focus-visible{outline:2px solid #F15A22;outline-offset:2px}' +
      '.atx-go::after{content:"←";transition:transform .15s}.atx-go:hover{background:#F1F2F4}.atx-go:hover::after{transform:translateX(-4px)}.atx-go:active{background:#E6E8EB}.atx-go:focus-visible{outline:2px solid #F15A22;outline-offset:2px}' +
      '.atx-list{pointer-events:auto;background:#fff;border-radius:24px;box-shadow:0 1px 2px rgba(22,33,46,.06),0 14px 34px rgba(22,33,46,.16);overflow:auto;max-height:70vh}' +
      '.atx-lh{display:flex;align-items:center;gap:10px;padding:16px 18px 6px}.atx-lh b{flex:1;font-size:15.5px}' +
      '.atx-q{display:block;width:calc(100% - 36px);margin:6px 18px 10px;border:1px solid #ECEEF1;background:#F7F8F9;border-radius:12px;padding:9px 12px;font:inherit}' +
      '.atx-row{display:flex;align-items:center;gap:12px;padding:11px 18px;border-top:1px solid #ECEEF1}.atx-row .w{flex:1;min-width:0}.atx-row b{display:block;font-size:13.5px}.atx-row small{color:#6B7480;font-size:12px}' +
      '.atx-src{font-size:11.5px;font-weight:700;color:#F15A22;background:#FFF4EE;border-radius:999px;padding:1px 9px;white-space:nowrap}.atx-src.ok{color:#00808A;background:#E6F7F8}.atx-src.no{color:#D0402A;background:#FDEDEA}' +
      '@media (max-width:600px){.atx-dock{top:62px;inset-inline:12px;width:auto}.atx{grid-template-columns:42px 1fr auto;padding:14px 14px 10px}.atx-ic{width:42px;height:42px}}' +
      '@media print{.atx-dock{display:none}}';
    d.head.appendChild(s);
  }
  function dock() {
    var el = d.getElementById('app-toasts'); if (el) return el;
    el = d.createElement('div'); el.id = 'app-toasts'; el.className = 'atx-dock'; el.setAttribute('aria-live', 'polite'); d.body.appendChild(el); return el;
  }
  /* «رسايل الحجز» (mig 20261206500000): a booking moved / cancelled by itself from a platform SMS is a card too (owner 2026-12-06) */
  function bkTitle(b) {
    return (b.event === 'moved' ? 'تم تغيير موعد حجز من ' : b.event === 'cancelled' ? 'تم إلغاء حجز من ' : 'حجز جديد من ');
  }
  function bkWhen(b) {
    var at = function (t) { return t ? dayWord(t) + ' ' + hm(t) : ''; };
    if (b.event === 'moved') return 'من ' + at(b.old_starts_at) + ' ← إلى ' + at(b.starts_at);
    if (b.event === 'cancelled') return 'كان ' + at(b.starts_at);
    return at(b.starts_at);
  }
  function allBtn(n) { return n > 1 ? '<button type="button" class="atx-all" data-atx-all>قفل الكل (' + n + ')</button>' : ''; }
  function bookingCard(b, more, all) {
    var who = [b.patient_name, [b.provider_name, b.department].filter(Boolean).join(' — ')].filter(Boolean).join(' · ');
    var when = b.starts_at ? bkWhen(b) : '';
    return '<div class="atx bk" role="status" data-atx="booking" data-id="' + esc(b.id) + '"><span class="atx-ic">' + ICON.booking + '</span>' +
      '<div class="atx-t">' + esc(bkTitle(b)) + '<em>' + esc(b.source_label) + '</em></div>' +
      '<div class="atx-end">' + (more ? '<button type="button" class="atx-n" data-atx-more="booking" aria-label="' + more + ' حجوزات تانية">+' + more + '</button>' : '') +
      '<button type="button" class="atx-x" data-atx-x aria-label="قفل">✕</button></div>' +
      '<div class="atx-m">' + esc(who) + '</div><div class="atx-s">' + esc([when, b.service_name, ago(b.created_at)].filter(Boolean).join(' · ')) + '</div>' +
      '<div class="atx-a"><button type="button" class="atx-go" data-atx-open>فتح التفاصيل</button>' + allBtn(all) + '</div></div>';
  }
  function decisionCard(n, more, all) {
    var ok = n.decision === 'approved';
    return '<div class="atx ' + (ok ? 'ok' : 'no') + '" role="status" data-atx="decision" data-id="' + esc(n.id) + '"><span class="atx-ic">' + (ok ? ICON.approved : ICON.rejected) + '</span>' +
      '<div class="atx-t">' + (ok ? 'تم اعتماد ' : 'اترفض ') + '<em>' + esc(n.kind_label || 'الطلب') + '</em></div>' +
      '<div class="atx-end">' + (more ? '<button type="button" class="atx-n" data-atx-more="decision" aria-label="' + more + ' طلبات تانية">+' + more + '</button>' : '') +
      '<button type="button" class="atx-x" data-atx-x aria-label="قفل">✕</button></div>' +
      '<div class="atx-m">' + esc([n.subject, n.decided_by_name ? (ok ? 'اعتمده ' : 'رفضه ') + n.decided_by_name : ''].filter(Boolean).join(' · ')) + '</div>' +
      '<div class="atx-s">' + esc([n.note ? (ok ? 'ملاحظة: ' : 'السبب: ') + n.note : '', hm(n.created_at)].filter(Boolean).join(' · ')) + '</div>' +
      '<div class="atx-a"><button type="button" class="atx-go" data-atx-open>فتح التفاصيل</button>' + allBtn(all) + '</div></div>';
  }
  function listHtml(kind) {
    var all = (kind === 'booking' ? state.bookings : state.decisions).slice(1), q = norm(state.q.trim());
    var rows = all.filter(function (x) { return !q || norm(JSON.stringify(x)).indexOf(q) !== -1; }).map(function (x) {
      if (kind === 'booking') return '<div class="atx-row"><span class="atx-src">' + esc((x.event === 'moved' ? 'تغيير ميعاد · ' : x.event === 'cancelled' ? 'إلغاء · ' : '') + x.source_label) + '</span><span class="w"><b>' + esc([x.patient_name, x.provider_name].filter(Boolean).join(' — ')) +
        '</b><small>' + esc([x.starts_at ? bkWhen(x) : '', x.service_name].filter(Boolean).join(' · ')) + '</small></span><button type="button" class="atx-go" data-atx-pick="' + esc(x.id) + '">افتح</button></div>';
      var ok = x.decision === 'approved';
      return '<div class="atx-row"><span class="atx-src ' + (ok ? 'ok' : 'no') + '">' + (ok ? 'اتقبل' : 'اترفض') + '</span><span class="w"><b>' + esc(x.kind_label) + '</b><small>' + esc([x.subject, hm(x.created_at)].filter(Boolean).join(' · ')) +
        '</small></span><button type="button" class="atx-go" data-atx-pick="' + esc(x.id) + '">افتح</button></div>';
    }).join('') || '<p style="margin:0;padding:12px 18px;color:#6B7480">مفيش نتيجة.</p>';
    var title = kind === 'booking' ? all.length + ' حجوزات جديدة تانية' : all.length + ' طلبات تانية';
    return '<div class="atx-list" role="dialog" aria-label="' + esc(title) + '" data-atx-list="' + kind + '"><div class="atx-lh"><b>' + esc(title) + '</b><button type="button" class="atx-x" data-atx-lx aria-label="قفل">✕</button></div>' +
      '<input type="search" class="atx-q" data-atx-q aria-label="دوّر في الإشعارات" placeholder="اكتب اسم المريض أو الدكتور…" value="' + esc(state.q) + '">' + rows + '</div>';
  }
  function paint() {
    if (!state.me) { var old = d.getElementById('app-toasts'); if (old) old.remove(); return; }
    css(); var el = dock(), b = state.bookings, n = state.decisions, all = b.length + n.length;
    el.innerHTML = (b.length ? bookingCard(b[0], b.length - 1, all) : '') + (state.list === 'booking' && b.length > 1 ? listHtml('booking') : '') +
      (n.length ? decisionCard(n[0], n.length - 1, b.length ? 0 : all) : '') + (state.list === 'decision' && n.length > 1 ? listHtml('decision') : '');
    wire(el);
  }
  function drop(kind, id) {
    var arr = kind === 'booking' ? state.bookings : state.decisions;
    for (var i = arr.length - 1; i >= 0; i--) if (arr[i].id === id) arr.splice(i, 1);
    if (arr.length < 2 && state.list === kind) { state.list = null; state.q = ''; }
    return rpc('app_toasts_dismiss', { p_kind: kind, p_ids: [id] }).catch(function () { /* stays closed here; the next refresh may show it again */ });
  }
  /* the feed brings 50 of a kind at most: what was already waiting behind them when the button was pressed is closed too (5 rounds at most) */
  function closeAll() {
    var till = Date.now();
    function round(left) {
      var was = function (x) { return !(new Date(x.created_at).getTime() > till); }, id = function (x) { return x.id; };
      var b = state.bookings.filter(was).map(id), n = state.decisions.filter(was).map(id);
      if (!left || !(b.length + n.length)) return Promise.resolve();
      state.bookings = state.bookings.filter(function (x) { return !was(x); }); state.decisions = state.decisions.filter(function (x) { return !was(x); });
      state.list = null; state.q = ''; paint();
      return Promise.all([b.length ? rpc('app_toasts_dismiss', { p_kind: 'booking', p_ids: b }) : null, n.length ? rpc('app_toasts_dismiss', { p_kind: 'decision', p_ids: n }) : null])
        .then(function () { return rpc('app_toasts_feed'); })
        .then(function (f) { state.bookings = (f && f.bookings) || []; state.decisions = (f && f.decisions) || []; paint(); return round(left - 1); });
    }
    return round(5).catch(function () { state.busy = false; return load(); });   // not saved: the cards come back instead of looking closed
  }
  function find(kind, id) { return (kind === 'booking' ? state.bookings : state.decisions).filter(function (x) { return x.id === id; })[0]; }
  function openItem(kind, id) {
    var x = find(kind, id); if (!x) return;
    state.list = null; state.q = ''; drop(kind, id); paint();
    if (kind === 'booking') {
      if (w.SSMPDReception && typeof w.SSMPDReception.openAppointment === 'function') Promise.resolve(w.SSMPDReception.openAppointment(x.appointment_id, x.day)).catch(function () {});
    } else if (w.SSMPDRequestDecisions && typeof w.SSMPDRequestDecisions.open === 'function') w.SSMPDRequestDecisions.open(x.id);
  }
  function wire(el) {
    el.querySelectorAll('[data-atx]').forEach(function (card) {
      var kind = card.getAttribute('data-atx'), id = card.getAttribute('data-id');
      card.querySelector('[data-atx-x]').onclick = function () { drop(kind, id); paint(); };
      card.querySelector('[data-atx-open]').onclick = function () { openItem(kind, id); };
      var more = card.querySelector('[data-atx-more]'); if (more) more.onclick = function () { state.list = state.list === kind ? null : kind; state.q = ''; paint(); var q = el.querySelector('[data-atx-q]'); if (q) q.focus(); };
    });
    var every = el.querySelector('[data-atx-all]'); if (every) every.onclick = closeAll;
    var list = el.querySelector('[data-atx-list]');
    if (list) {
      var kind = list.getAttribute('data-atx-list');
      list.querySelector('[data-atx-lx]').onclick = function () { state.list = null; state.q = ''; paint(); };
      list.querySelectorAll('[data-atx-pick]').forEach(function (b) { b.onclick = function () { openItem(kind, b.getAttribute('data-atx-pick')); }; });
      var q = list.querySelector('[data-atx-q]'); q.oninput = function () { state.q = q.value; var pos = q.selectionStart; paint(); var n = el.querySelector('[data-atx-q]'); if (n) { n.focus(); try { n.setSelectionRange(pos, pos); } catch (e) { /* old browsers */ } } };
    }
  }
  function load() {
    if (!state.me || state.busy) return Promise.resolve();
    state.busy = true;
    return rpc('app_toasts_feed').then(function (f) {
      state.bookings = (f && f.bookings) || []; state.decisions = (f && f.decisions) || []; paint();
    }, function () { /* not applied yet / offline: show nothing */ }).then(function () { state.busy = false; });
  }
  function unsub() { var D = w.SSMPDDb; state.live.forEach(function (ch) { try { if (D && D.unsubscribe) D.unsubscribe(ch); else if (ch && ch.unsubscribe) ch.unsubscribe(); } catch (e) {} }); state.live = []; }
  function check() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, id = a && a.id || null;
    if (id === state.me) return;
    unsub(); state.me = id; state.bookings = []; state.decisions = []; state.list = null; paint();
    if (!id) return;
    load();
    var c = client();
    if (c && typeof c.channel === 'function') {
      try {
        state.live.push(c.channel('app-toasts-b-' + id).on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'booking_notices' }, function () { load(); }).subscribe());
        state.live.push(c.channel('app-toasts-d-' + id).on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'request_decision_notices', filter: 'recipient_admin_id=eq.' + id }, function () { load(); }).subscribe());
      } catch (e) { /* the 90 s refresh still works */ }
    }
  }
  d.addEventListener('keydown', function (e) { if (e.key === 'Escape' && state.list) { state.list = null; state.q = ''; paint(); } });
  /* owner 2026-12-10 «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»: the feed is per branch on the server (20261210470000) — another branch picked
     in the top bar → reload at once so no other branch's booking stays on screen */
  w.addEventListener('ssmpd:branch-change', function () { if (!state.me) return; state.bookings = []; paint(); state.busy = false; load(); });
  w.setInterval(check, 3000);
  state.timer = w.setInterval(function () { if (d.visibilityState !== 'hidden') load(); }, 90000);
  check();
  w.SSMPDAppToasts = { load: load, check: check, state: state, paint: paint };
})(window, document);
