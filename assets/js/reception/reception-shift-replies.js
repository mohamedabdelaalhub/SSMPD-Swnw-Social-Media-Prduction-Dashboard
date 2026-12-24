/* «مرضى محتاجين رد» — the end-of-shift list (owner 2026-12-24 «ابني التلاتة», third picture:
   docs/ui-references/mockups/2026-12-24-shift-replies/). Bookings whose time has passed and nobody recorded «جه» or «ماجاش».
   Lazy: reception-drawer.js loads it only while the cashier's own shift is open.
     mount(host, after) → the card inside «درجي»; nothing waiting, or any read error → no card. It never blocks «سلّمت الفلوس» / «اقفل ورديتي وسلّم».
     open(after)        → the list: one tap per patient, and what was recorded stays on screen with its next step.
   Server: public.clinic_reception_shift_replies (20261224210000) for list / came / undo; «ماجاش» and «اتأجل» are the existing
   clinic_reception_journey_command('no_show') and clinic_reception_journey_reschedule. «حصّل» opens the usual collect window of the visit
   (SSMPDArrivalCollect.collectVisit); the amount is the server's (clinic_reception_arrival 'due'). */
(function (w, d) {
  'use strict';
  if (w.SSMPDShiftReplies) return;
  var CSS = '.sr-list{display:grid;gap:14px}.sr-it{display:grid;gap:10px;border-top:1px solid var(--c-border);padding-top:14px}.sr-it:first-child{border:0;padding-top:0}' +
    '.sr-n{font-weight:700;font-size:16px;color:var(--c-dark)}.sr-a{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}' +
    '.sr-a button,.sr-one{min-height:48px;border:1px solid var(--c-border);border-radius:12px;background:#fff;font:inherit;font-weight:700;font-size:14px;color:var(--c-dark);padding:0 4px;cursor:pointer}' +
    '.sr-a .y,.sr-one{background:var(--c-primary);border-color:var(--c-primary);color:#fff}.sr-one{width:100%}.sr-a button:disabled,.sr-one:disabled{opacity:.6;cursor:default}' +
    '.sr-it .ss-row .ss-link{margin-block:-10px}.sr-card{margin-bottom:12px}.sr-note{margin:0}.sr-move{display:grid;gap:12px}.sr-move [hidden],.sr-it[hidden]{display:none}';
  var cache = null, day = { weekday: 'long' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function money(v) { return '<bdi>' + esc(w.SSMPDMoney.format(v)) + '</bdi> ج.م'; }
  function fmt(v, o) { o = Object.assign({ timeZone: 'Africa/Cairo' }, o); var t = new Date(v); return isNaN(t) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', o).format(t); }
  function hhmm(v) { return fmt(v, { hour: 'numeric', minute: '2-digit' }); }
  function key(v) { return new Date(v).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  /* «السبت 5:00 م»; more than six days ahead also says which Saturday */
  function when(v) { return fmt(v, new Date(v) - Date.now() > 6 * 864e5 ? Object.assign({ day: 'numeric', month: 'numeric' }, day) : day) + ' ' + hhmm(v); }
  function folded(v) { return String(v || '').replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').toLowerCase(); }
  function css() {
    if (!d.getElementById('sr-css')) { var s = d.createElement('style'); s.id = 'sr-css'; s.textContent = CSS; d.head.appendChild(s); }
    if (w.SSMPDLazy && w.SSMPDLazy.css) w.SSMPDLazy.css('assets/css/simple-shifts.css?v=h-e38a7da63bed').catch(function () {});
  }
  function call(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصلت مشكلة، جرّب تاني'); return r ? r.data : null; });
  }
  function workspace() {
    return Promise.resolve(w.SSMPDDb && w.SSMPDDb.receptionWorkspaces ? w.SSMPDDb.receptionWorkspaces() : []).then(function (l) {
      var x = (l || []).filter(function (s) { return s.mode === 'live'; })[0]; return x ? x.id : null; });
  }
  /* → {ws, rows} ; rejects on a read error */
  function list(force) {
    if (!force && cache && Date.now() - cache.at < 30000) return Promise.resolve(cache.v);
    return workspace().then(function (ws) {
      if (!ws) return { ws: null, rows: [] };
      return call('clinic_reception_shift_replies', { p_workspace: ws, p_action: 'list', p_payload: {}, p_token: null }).then(function (r) {
        if (!r || !Array.isArray(r.rows)) throw new Error('القايمة ما اتحمّلتش');
        var v = { ws: ws, rows: r.rows }; cache = { at: Date.now(), v: v }; return v;
      });
    });
  }
  function waiting(rows) { return rows.filter(function (r) { return r.state === 'booked'; }).length; }

  /* ---------- the card in «درجي» ---------- */
  function mount(host, after) {
    return list(false).then(function (v) {
      var home = host.isConnected && host.querySelector('[data-rd-home]'); if (!home) return null;
      var n = waiting(v.rows); home.querySelectorAll('[data-sr-card],[data-sr-note]').forEach(function (x) { x.remove(); }); if (!n) return null;
      css();
      var box = d.createElement('div'), send = home.querySelector('[data-ss-send-open]'); box.className = 'ss-cards' + (send ? '' : ' sr-card'); box.setAttribute('data-sr-card', '');
      box.innerHTML = '<div class="ss-card"><div class="ss-row"><h3>مرضى محتاجين رد</h3><span class="ss-tag o" data-sr-count>' + people(n) + '</span></div>' +
        '<p class="ss-mut">ميعادهم عدّى ومحدش سجّل جم ولا لأ.</p><button type="button" class="ss-btn lt" data-sr-open>افتح القايمة</button></div>';
      var note = d.createElement('p'); note.className = 'ss-mut sr-note'; note.setAttribute('data-sr-note', ''); note.textContent = 'التسليم شغّال عادي حتى لو القايمة لسه فيها أسماء.';
      if (send) { send.parentNode.insertBefore(box, send); send.parentNode.insertBefore(note, send.nextSibling); } else { box.appendChild(note); home.insertBefore(box, home.querySelector('.rd-st,.rd-tiles') || null); }
      box.querySelector('[data-sr-open]').onclick = function () { open(after || function () { mount(host, after); }); };
      return box;
    }, function () { return null; });
  }
  function people(n) { return n === 1 ? 'مريض واحد' : n === 2 ? 'مريضين' : n + (n > 10 ? ' مريض' : ' مرضى'); }

  /* ---------- the list ---------- */
  function open(after) {
    if (d.querySelector('[data-sr-sheet]')) return Promise.resolve(null);
    css();
    var back = d.activeElement, root = d.createElement('div'), touched = false; root.className = 'ss-dim'; root.setAttribute('data-sr-sheet', ''); root.setAttribute('dir', 'rtl');
    root.innerHTML = '<section class="ss-sheet" role="dialog" aria-modal="true" aria-labelledby="sr-t"><header><h2 id="sr-t">مرضى محتاجين رد</h2><button type="button" class="ss-x" data-sr-x aria-label="إغلاق">✕</button></header><div class="ss-body" data-sr-body><p class="ss-mut">بنحمّل القايمة…</p></div></section>';
    d.body.appendChild(root);
    var body = root.querySelector('[data-sr-body]'), rows = [], ws = null;
    function close() { if (!root.isConnected) return; root.remove(); d.removeEventListener('keydown', esc_); if (back && back.isConnected && back.focus) back.focus(); if (touched) { cache = null; if (after) after(); } }
    function esc_(e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } }
    d.addEventListener('keydown', esc_);
    root.addEventListener('click', function (e) { if (e.target === root) close(); });
    root.querySelector('[data-sr-x]').onclick = close; root.querySelector('[data-sr-x]').focus();
    function title() { root.querySelector('#sr-t').textContent = 'مرضى محتاجين رد (' + waiting(rows) + ')'; }

    function load() {
      return list(true).then(function (v) {
        if (!root.isConnected) return; ws = v.ws; rows = v.rows; title();
        body.innerHTML = (rows.length > 8 ? '<input type="search" class="ss-q" data-sr-q placeholder="اكتب اسم من القايمة" aria-label="دوّر في مرضى محتاجين رد">' : '') + (rows.length ? '<div class="sr-list"></div>' : '<p class="ss-mut" data-sr-none>مفيش مرضى محتاجين رد.</p>');
        rows.forEach(function (r) { var el = d.createElement('div'); el.className = 'sr-it'; el.setAttribute('data-sr-row', r.id); body.querySelector('.sr-list').appendChild(el); paint(el, r); });
        var q = body.querySelector('[data-sr-q]'); if (q) q.oninput = function () { var x = folded(q.value.trim()); rows.forEach(function (r, i) { body.querySelectorAll('[data-sr-row]')[i].hidden = !!x && folded(r.name).indexOf(x) < 0; }); };
      }, function (e) {
        if (!root.isConnected) return;
        body.innerHTML = '<p class="ss-err" role="alert">' + esc(e.message) + '</p><button type="button" class="ss-btn lt" data-sr-again>جرّب تاني</button>';
        body.querySelector('[data-sr-again]').onclick = load;
      });
    }
    function name(r, tag, cls) { return '<div class="ss-row"><div class="sr-n">' + esc(r.name) + '</div><span class="ss-tag ' + cls + '">' + tag + '</span></div>'; }
    function err(el, m) { var p = el.querySelector('[data-sr-err]'); if (p) { p.textContent = m || ''; p.hidden = !m; } }
    var ERR = '<p class="ss-err" role="alert" data-sr-err hidden></p>';
    /* one tap: the row is locked until the answer; a retry after a lost connection sends the same token, so nothing is recorded twice */
    function tap(el, r, kind, send, done) {
      var bs = el.querySelectorAll('button'); r.tokens = r.tokens || {}; var t = r.tokens[kind] = r.tokens[kind] || uuid();
      err(el, ''); bs.forEach(function (b) { b.disabled = true; });
      return send(t).then(function (x) { delete r.tokens[kind]; touched = true; done(x); title(); paint(el, r); var f = el.querySelector('button'); if (f && root.isConnected) f.focus(); },
        function (e) { bs.forEach(function (b) { b.disabled = false; }); err(el, e.message); });
    }
    function due(el, r) {
      r.due = undefined; return call('clinic_reception_arrival', { p_workspace: ws, p_action: 'due', p_payload: { appointment_id: r.id } }).then(function (i) { r.due = i && i.visit_id ? i : null; }, function () { r.due = null; }).then(function () { if (el.isConnected) paint(el, r); });
    }
    function paint(el, r) {
      if (r.state === 'arrived') {
        var i = r.due, amt = i ? Number(i.to_collect) || 0 : 0;
        el.innerHTML = name(r, 'جه', 'g') + (i === undefined ? '<div class="ss-mut">بنشوف المطلوب منه…</div>'
          : i === null ? '<div class="ss-row"><span class="ss-mut">المطلوب منه ما اتقراش.</span><button type="button" class="ss-link" data-sr-due>جرّب تاني</button></div>'
          : i.employee_debt ? '<div class="ss-mut">على حساب الموظف: ' + money(amt) + '</div>'
          : amt > 0 ? '<div class="ss-mut">لسه متحصّلش منه ' + money(amt) + '</div><button type="button" class="sr-one" data-sr-collect>حصّل ' + money(amt) + '</button>'
          : i.has_due ? '<div class="ss-mut">لسه عليه فلوس. حصّلها من الزيارة.</div>' : '<div class="ss-mut">مفيش فلوس مطلوبة منه دلوقتي.</div>');
        var c = el.querySelector('[data-sr-collect]'), a = el.querySelector('[data-sr-due]');
        if (c) c.onclick = function () { close(); collect(r, i.visit_id); }; if (a) a.onclick = function () { due(el, r); paint(el, r); };
        return;
      }
      if (r.state === 'no_show') {
        el.innerHTML = name(r, 'ماجاش', 'o') + '<div class="ss-row"><span class="ss-mut">' + (r.now ? 'اتسجّل دلوقتي' : 'اتسجّل في ورديتك') + '</span><button type="button" class="ss-link" data-sr-undo>رجّعها، دوست غلط</button></div>' + ERR;
        el.querySelector('[data-sr-undo]').onclick = function () { tap(el, r, 'undo', function (t) { return call('clinic_reception_shift_replies', { p_workspace: ws, p_action: 'undo', p_payload: { id: r.id }, p_token: t }); }, function () { r.state = 'booked'; r.now = false; }); };
        return;
      }
      if (r.state === 'moved') { el.innerHTML = name(r, 'اتأجل', 'b') + '<div class="ss-mut">الميعاد الجديد: ' + esc(when(r.starts_at)) + '</div>'; return; }
      el.innerHTML = '<div><div class="sr-n">' + esc(r.name) + '</div><div class="ss-mut">' + esc([hhmm(r.starts_at), r.service, r.provider].filter(Boolean).join(' · ')) + '</div></div>' +
        '<div class="sr-a"><button type="button" class="y" data-sr-came>جه</button><button type="button" data-sr-no>ماجاش</button><button type="button" data-sr-move>اتأجل</button></div>' + ERR + '<div data-sr-panel hidden></div>';
      el.querySelector('[data-sr-came]').onclick = function () {
        if (r.needs_service) { toast('الحجز ده من غير خدمة. اختار الخدمة وسجّل حضوره من الحجز.', 'info'); close(); show(r).catch(function (e) { toast(e.message, 'error'); }); return; }
        tap(el, r, 'came', function (t) { return call('clinic_reception_shift_replies', { p_workspace: ws, p_action: 'came', p_payload: { id: r.id }, p_token: t }); }, function () { r.state = 'arrived'; due(el, r); });
      };
      el.querySelector('[data-sr-no]').onclick = function () {
        tap(el, r, 'no', function (t) { return call('clinic_reception_journey_command', { p_workspace: ws, p_action: 'no_show', p_payload: { appointment_id: r.id, reason: 'المريض ماجاش', metadata: { from: 'shift_replies' } }, p_token: t }); }, function () { r.state = 'no_show'; r.now = true; });
      };
      el.querySelector('[data-sr-move]').onclick = function () { move(el, r); };
    }
    /* «اتأجل»: the day and the free times of the same doctor (the existing reschedule), inside the row */
    function move(el, r) {
      var p = el.querySelector('[data-sr-panel]'), today = key(Date.now()), acts = el.querySelector('.sr-a'); err(el, '');
      p.className = 'sr-move ss-sure'; p.hidden = false; acts.hidden = true; acts.style.display = 'none';
      p.innerHTML = '<label class="ss-s">يوم الميعاد الجديد<input type="date" data-sr-day min="' + today + '" value="' + today + '"></label><label class="ss-s">الساعة<select data-sr-time></select></label><p class="ss-mut" data-sr-hint hidden></p>' +
        '<button type="button" class="sr-one" data-sr-save disabled>احفظ الميعاد الجديد</button><button type="button" class="ss-link" data-sr-back>رجوع</button>';
      var di = p.querySelector('[data-sr-day]'), sel = p.querySelector('[data-sr-time]'), save = p.querySelector('[data-sr-save]'), hint = p.querySelector('[data-sr-hint]'), run = 0;
      function say(m) { hint.textContent = m || ''; hint.hidden = !m; }
      function fill() {
        var n = ++run; sel.disabled = save.disabled = true; sel.innerHTML = '<option value="">بنحمّل المواعيد…</option>'; say('');
        if (!di.value) { sel.innerHTML = '<option value="">اختار اليوم الأول</option>'; return; }
        call('clinic_reception_journey_reschedule_slots', { p_workspace: ws, p_appointment: r.id, p_day: di.value }).then(function (x) {
          if (n !== run || !p.isConnected) return; var s = ((x && x.slots) || []).filter(function (o) { return new Date(o.starts_at) > Date.now(); });
          sel.innerHTML = '<option value="">اختار الساعة</option>' + s.map(function (o) { return '<option value="' + esc(o.starts_at) + '">' + esc(hhmm(o.starts_at)) + '</option>'; }).join(''); sel.disabled = !s.length;
          if (!s.length) say('مفيش مواعيد فاضية للدكتور في اليوم ده. اختار يوم تاني.');
        }, function (e) { if (n !== run || !p.isConnected) return; sel.innerHTML = '<option value="">مفيش مواعيد</option>'; say(e.message); });
      }
      di.onchange = fill; sel.onchange = function () { save.disabled = !sel.value; };
      p.querySelector('[data-sr-back]').onclick = function () { paint(el, r); el.querySelector('[data-sr-move]').focus(); };
      save.onclick = function () { var to = sel.value; if (!to) return; di.disabled = sel.disabled = true;
        tap(el, r, 'move:' + to, function (t) { return call('clinic_reception_journey_reschedule', { p_workspace: ws, p_appointment: r.id, p_starts_at: to, p_token: t }); }, function (x) { r.state = 'moved'; r.starts_at = x && x.starts_at || to; }).then(function () { if (di.isConnected) di.disabled = sel.disabled = false; }); };
      fill(); di.focus();
    }
    return load().then(function () { return root; });
  }
  function show(r) { var R = w.SSMPDReception; return R && R.openAppointment ? Promise.resolve(R.openAppointment(r.id, r.day)) : Promise.reject(new Error('افتح الحجز من «خدمات العيادات الخارجية»')); }
  /* the usual collect window needs the visit loaded: open the booking on its day, then press its own «حصّل» */
  function collect(r, visit) {
    return show(r).then(function () {
      var end = Date.now() + 12000;
      return new Promise(function (ok) { (function tick() {
        var c = w.SSMPDReception.ctx && w.SSMPDReception.ctx(), A = w.SSMPDArrivalCollect;
        if (!d.querySelector('.rx-modal') && c && A && A.collectVisit && ((c.data && c.data.visits) || []).some(function (v) { return v.id === visit; })) { ok(A.collectVisit(c, visit)); return; }
        if (Date.now() > end) { toast('الزيارة اتفتحت. دوس «حصّل» من هناك.', 'info'); ok('none'); return; } setTimeout(tick, 150);
      })(); });
    }).catch(function (e) { toast(e.message || 'الزيارة ما اتفتحتش. جرّب تاني.', 'error'); return 'none'; });
  }
  w.SSMPDShiftReplies = { mount: mount, open: open, list: list, reset: function () { cache = null; } };
})(window, document);
