/* «مرضى محتاجين رد» — the end-of-shift list (owner 2026-12-24 «ابني التلاتة», third picture:
   docs/ui-references/mockups/2026-12-24-shift-replies/). Bookings whose time has passed and nobody recorded «جه» or «ماجاش».
   Lazy: reception-drawer.js loads it only while the cashier's own shift is open.
     mount(host, after) → the card inside «درجي»; nothing waiting, or any read error → no card. It never blocks «سلّمت الفلوس» / «اقفل ورديتي وسلّم».
     open(after)        → the list: one tap per patient, and what was recorded stays on screen with its next step.
   Look: the one calm look (docs/SWNW-CALM-STYLE.md, owner 2026-12-25), pieces from assets/css/swnw-calm.css.
   Server: public.clinic_reception_shift_replies (20261224210000) for list / came / undo; «ماجاش» and «اتأجل» are the existing
   clinic_reception_journey_command('no_show') and clinic_reception_journey_reschedule. «حصّل» opens the usual collect window of the visit
   (SSMPDArrivalCollect.collectVisit); the amount is the server's (clinic_reception_arrival 'due'). */
(function (w, d) {
  'use strict';
  if (w.SSMPDShiftReplies) return;
  /* only what the shared pieces do not have: the wrappers take no room of their own, and a row inside a window keeps its phone layout */
  var CSS = '.calm-one.sr-root{display:contents}.sr-root [hidden]{display:none}.calm-one.sr-card{max-width:none;margin:0 0 12px;padding:0;gap:0;justify-items:start}.sr-card.last{margin:0}' +
    '.sr-h{display:flex;align-items:baseline;justify-content:space-between;gap:12px;width:100%}.sr-h h3{font-size:16px;color:var(--calm-ink)}.calm-one .sr-mut{font-size:13px;color:var(--calm-mut)}' +
    '.calm-one.sr-root .calm-row{grid-template-columns:minmax(0,1fr) auto;padding:12px 20px 6px;align-items:baseline}.calm-one.sr-root .calm-row>p{grid-column:1/-1;grid-row:auto}.calm-one.sr-root .calm-row .calm-acts{grid-column:1/-1;grid-row:auto;align-items:center}' +
    '.sr-root .calm-row:first-child{border-top:0}.sr-root .calm-row:not(:has(.calm-acts)){padding-bottom:14px}.sr-err{color:var(--calm-red)!important;font-weight:700}.sr-pad{padding:4px 20px 12px}.sr-list{padding-bottom:8px}' +
    '@media(max-width:600px){.calm-one.sr-root .calm-row{padding-inline:16px}.sr-pad{padding-inline:16px}}';
  var BACK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>', X = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>';
  var cache = null, day = { weekday: 'long' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function money(v) { return '<bdi>' + esc(w.SSMPDMoney.format(v)) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function fmt(v, o) { o = Object.assign({ timeZone: 'Africa/Cairo' }, o); var t = new Date(v); return isNaN(t) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', o).format(t); }
  function hhmm(v) { return fmt(v, { hour: 'numeric', minute: '2-digit' }); }
  function key(v) { return new Date(v).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  /* «السبت 5:00 م»; more than six days ahead also says which Saturday */
  function when(v) { return fmt(v, new Date(v) - Date.now() > 6 * 864e5 ? Object.assign({ day: 'numeric', month: 'numeric' }, day) : day) + ' ' + hhmm(v); }
  function folded(v) { return String(v || '').replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').toLowerCase(); }
  function css() {
    if (!d.getElementById('sr-css')) { var s = d.createElement('style'); s.id = 'sr-css'; s.textContent = CSS; d.head.appendChild(s); }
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
      var n = waiting(v.rows); home.querySelectorAll('[data-sr-card],[data-sr-foot]').forEach(function (x) { x.remove(); }); if (!n) return null;
      css();
      var box = d.createElement('div'), send = home.querySelector('[data-ss-send-open]'); box.className = 'calm calm-one sr-card'; box.setAttribute('data-sr-card', '');
      box.innerHTML = '<div class="sr-h"><h3>مرضى محتاجين رد</h3><span class="calm-word wait" data-sr-count>' + people(n) + '</span></div>' +
        '<p class="sr-mut">ميعادهم عدّى ومحدش سجّل جم ولا لأ.</p><button type="button" class="calm-go" data-sr-open>افتح القايمة</button>';
      var note = d.createElement('p'); note.className = 'sr-mut'; note.setAttribute('data-sr-note', ''); note.textContent = 'التسليم شغّال عادي حتى لو القايمة لسه فيها أسماء.';
      if (send) { var foot = d.createElement('div'); foot.className = 'calm calm-one sr-card last'; foot.appendChild(note); foot.setAttribute('data-sr-foot', ''); send.parentNode.insertBefore(box, send); send.parentNode.insertBefore(foot, send.nextSibling); }
      else { box.appendChild(note); home.insertBefore(box, home.querySelector('.rd-st,.rd-tiles') || null); }
      box.querySelector('[data-sr-open]').onclick = function () { open(after || function () { mount(host, after); }); };
      return box;
    }, function () { return null; });
  }
  function people(n) { return n === 1 ? 'مريض واحد' : n === 2 ? 'مريضين' : n + (n > 10 ? ' مريض' : ' مرضى'); }

  /* ---------- the list ---------- */
  function open(after) {
    if (d.querySelector('[data-sr-sheet]')) return Promise.resolve(null);
    css();
    var back = d.activeElement, root = d.createElement('div'), touched = false; root.className = 'calm calm-one sr-root'; root.setAttribute('data-sr-sheet', ''); root.setAttribute('dir', 'rtl');
    root.innerHTML = '<dialog class="calm-dlg" aria-labelledby="sr-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-sr-home aria-label="رجوع">' + BACK + '</button><h3 id="sr-t">مرضى محتاجين رد</h3><button type="button" class="calm-icon-btn" data-sr-x aria-label="إغلاق">' + X + '</button></div>' +
      '<div data-sr-body><p class="sr-mut sr-pad">بنحمّل القايمة…</p></div><form data-sr-new hidden></form></dialog>';
    d.body.appendChild(root);
    var dlg = root.querySelector('dialog'), body = root.querySelector('[data-sr-body]'), view = root.querySelector('[data-sr-new]'), leave = null, rows = [], ws = null;
    function close() { if (!root.isConnected) return; root.remove(); d.removeEventListener('keydown', esc_); if (back && back.isConnected && back.focus) back.focus(); if (touched) { cache = null; if (after) after(); } }
    function esc_(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); close(); } }
    d.addEventListener('keydown', esc_);
    dlg.addEventListener('cancel', function (e) { e.preventDefault(); close(); });
    dlg.addEventListener('click', function (e) { if (e.target === dlg) close(); });
    root.querySelector('[data-sr-x]').onclick = close; root.querySelector('[data-sr-home]').onclick = function () { if (leave) leave(); else close(); };
    if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); root.querySelector('[data-sr-x]').focus();
    function title() { if (leave) return; root.querySelector('#sr-t').textContent = 'مرضى محتاجين رد (' + waiting(rows) + ')'; }

    function load() {
      return list(true).then(function (v) {
        if (!root.isConnected) return; ws = v.ws; rows = v.rows; title();
        body.innerHTML = (rows.length > 8 ? '<div class="sr-pad"><label class="calm-search"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg><input type="search" data-sr-q placeholder="اكتب اسم من القايمة" aria-label="دوّر في مرضى محتاجين رد"></label></div>' : '') +
          (rows.length ? '<div class="sr-list"></div>' : '<div class="calm-empty" data-sr-none><b>مفيش مرضى محتاجين رد</b>كل حجوزات النهارده اتسجّلت.</div>');
        rows.forEach(function (r) { var el = d.createElement('div'); el.className = 'calm-row'; el.setAttribute('data-sr-row', r.id); body.querySelector('.sr-list').appendChild(el); paint(el, r); });
        var q = body.querySelector('[data-sr-q]'); if (q) q.oninput = function () { var x = folded(q.value.trim()); rows.forEach(function (r, i) { body.querySelectorAll('[data-sr-row]')[i].hidden = !!x && folded(r.name).indexOf(x) < 0; }); };
      }, function (e) {
        if (!root.isConnected) return;
        body.innerHTML = '<div class="sr-pad"><p class="sr-err" role="alert">' + esc(e.message) + '</p><button type="button" class="calm-go" data-sr-again>جرّب تاني</button></div>';
        body.querySelector('[data-sr-again]').onclick = load;
      });
    }
    function name(r, tag, cls) { return '<h4>' + esc(r.name) + '</h4><span class="calm-word ' + cls + '">' + tag + '</span>'; }
    function err(el, m) { var p = el.querySelector('[data-sr-err]'); if (p) { p.textContent = m || ''; p.hidden = !m; } }
    var ERR = '<p class="sr-err" role="alert" data-sr-err hidden></p>';
    /* one tap: the row is locked until the answer; a retry after a lost connection sends the same token, so nothing is recorded twice */
    function tap(el, r, kind, send, done, at) {
      at = at || el; var bs = at.querySelectorAll('button'); r.tokens = r.tokens || {}; var t = r.tokens[kind] = r.tokens[kind] || uuid();
      err(at, ''); bs.forEach(function (b) { b.disabled = true; });
      return send(t).then(function (x) { delete r.tokens[kind]; touched = true; done(x); if (at !== el) shut(); title(); paint(el, r); var f = el.querySelector('button'); if (f && root.isConnected) f.focus(); },
        function (e) { bs.forEach(function (b) { b.disabled = false; }); err(at, e.message); });
    }
    function due(el, r) {
      r.due = undefined; return call('clinic_reception_arrival', { p_workspace: ws, p_action: 'due', p_payload: { appointment_id: r.id } }).then(function (i) { r.due = i && i.visit_id ? i : null; }, function () { r.due = null; }).then(function () { if (el.isConnected) paint(el, r); });
    }
    function line(r) { return [hhmm(r.starts_at), r.service, r.provider].filter(Boolean).join(' · '); }
    function paint(el, r) {
      if (r.state === 'arrived') {
        var i = r.due, amt = i ? Number(i.to_collect) || 0 : 0;
        el.innerHTML = name(r, 'جه', 'ok') + (i === undefined ? '<p>بنشوف المطلوب منه…</p>'
          : i === null ? '<p>المطلوب منه ما اتقراش.</p><div class="calm-acts"><button type="button" class="calm-go" data-sr-due>جرّب تاني</button></div>'
          : i.employee_debt ? '<p>على حساب الموظف: ' + money(amt) + '</p>'
          : amt > 0 ? '<p>لسه متحصّلش منه ' + money(amt) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-sr-collect><span>حصّل ' + money(amt) + '</span></button></div>'
          : i.has_due ? '<p>لسه عليه فلوس. حصّلها من الزيارة.</p>' : '<p>مفيش فلوس مطلوبة منه دلوقتي.</p>');
        var c = el.querySelector('[data-sr-collect]'), a = el.querySelector('[data-sr-due]');
        if (c) c.onclick = function () { close(); collect(r, i.visit_id); }; if (a) a.onclick = function () { due(el, r); paint(el, r); };
        return;
      }
      if (r.state === 'no_show') {
        el.innerHTML = name(r, 'ماجاش', 'wait') + '<p>' + (r.now ? 'اتسجّل دلوقتي' : 'اتسجّل في ورديتك') + '</p><div class="calm-acts"><button type="button" class="calm-go" data-sr-undo>رجّعها، دوست غلط</button></div>' + ERR;
        el.querySelector('[data-sr-undo]').onclick = function () { tap(el, r, 'undo', function (t) { return call('clinic_reception_shift_replies', { p_workspace: ws, p_action: 'undo', p_payload: { id: r.id }, p_token: t }); }, function () { r.state = 'booked'; r.now = false; }); };
        return;
      }
      if (r.state === 'moved') { el.innerHTML = name(r, 'اتأجل', '') + '<p>الميعاد الجديد: ' + esc(when(r.starts_at)) + '</p>'; return; }
      el.innerHTML = '<h4>' + esc(r.name) + '</h4><p>' + esc(line(r)) + '</p>' +
        '<div class="calm-acts"><button type="button" class="calm-go" data-sr-came>جه</button><button type="button" class="calm-btn quiet" data-sr-no>ماجاش</button><button type="button" class="calm-btn quiet" data-sr-move>اتأجل</button></div>' + ERR;
      el.querySelector('[data-sr-came]').onclick = function () {
        if (r.needs_service) { toast('الحجز ده من غير خدمة. اختار الخدمة وسجّل حضوره من الحجز.', 'info'); close(); show(r).catch(function (e) { toast(e.message, 'error'); }); return; }
        tap(el, r, 'came', function (t) { return call('clinic_reception_shift_replies', { p_workspace: ws, p_action: 'came', p_payload: { id: r.id }, p_token: t }); }, function () { r.state = 'arrived'; due(el, r); });
      };
      el.querySelector('[data-sr-no]').onclick = function () {
        tap(el, r, 'no', function (t) { return call('clinic_reception_journey_command', { p_workspace: ws, p_action: 'no_show', p_payload: { appointment_id: r.id, reason: 'المريض ماجاش', metadata: { from: 'shift_replies' } }, p_token: t }); }, function () { r.state = 'no_show'; r.now = true; });
      };
      el.querySelector('[data-sr-move]').onclick = function () { move(el, r); };
    }
    /* «اتأجل»: the day and the free times of the same doctor (the existing reschedule), in the same window with its one save button */
    function shut() { leave = null; view.hidden = true; view.innerHTML = ''; body.hidden = false; title(); }
    function move(el, r) {
      var p = view, today = key(Date.now()); err(el, '');
      leave = function () { shut(); el.querySelector('[data-sr-move]').focus(); };
      body.hidden = true; p.hidden = false; root.querySelector('#sr-t').textContent = 'ميعاد جديد';
      p.innerHTML = '<div class="calm-dlg-b"><p><b>' + esc(r.name) + '</b><br><span class="sr-mut">' + esc(line(r)) + '</span></p><label>يوم الميعاد الجديد<input type="date" class="calm-input" data-sr-day min="' + today + '" value="' + today + '"></label><label>الساعة<select class="calm-input" data-sr-time></select></label><p class="sr-mut" data-sr-hint hidden></p>' + ERR + '</div>' +
        '<div class="calm-dlg-f"><button type="submit" class="calm-btn primary" data-sr-save disabled>احفظ الميعاد الجديد</button><button type="button" class="calm-btn outline" data-sr-back>رجوع</button></div>';
      var di = p.querySelector('[data-sr-day]'), sel = p.querySelector('[data-sr-time]'), save = p.querySelector('[data-sr-save]'), hint = p.querySelector('[data-sr-hint]'), run = 0;
      function say(m) { hint.textContent = m || ''; hint.hidden = !m; }
      function fill() {
        var n = ++run; sel.disabled = save.disabled = true; sel.innerHTML = '<option value="">بنحمّل المواعيد…</option>'; say('');
        if (!di.value) { sel.innerHTML = '<option value="">اختار اليوم الأول</option>'; return; }
        call('clinic_reception_journey_reschedule_slots', { p_workspace: ws, p_appointment: r.id, p_day: di.value }).then(function (x) {
          if (n !== run || !di.isConnected) return; var s = ((x && x.slots) || []).filter(function (o) { return new Date(o.starts_at) > Date.now(); });
          sel.innerHTML = '<option value="">اختار الساعة</option>' + s.map(function (o) { return '<option value="' + esc(o.starts_at) + '">' + esc(hhmm(o.starts_at)) + '</option>'; }).join(''); sel.disabled = !s.length;
          if (!s.length) say('مفيش مواعيد فاضية للدكتور في اليوم ده. اختار يوم تاني.');
        }, function (e) { if (n !== run || !di.isConnected) return; sel.innerHTML = '<option value="">مفيش مواعيد</option>'; say(e.message); });
      }
      di.onchange = fill; sel.onchange = function () { save.disabled = !sel.value; };
      p.querySelector('[data-sr-back]').onclick = leave;
      p.onsubmit = function (e) { e.preventDefault(); var to = sel.value; if (!to || save.disabled) return; di.disabled = sel.disabled = true;
        tap(el, r, 'move:' + to, function (t) { return call('clinic_reception_journey_reschedule', { p_workspace: ws, p_appointment: r.id, p_starts_at: to, p_token: t }); }, function (x) { r.state = 'moved'; r.starts_at = x && x.starts_at || to; }, p).then(function () { if (di.isConnected) di.disabled = sel.disabled = false; }); };
      fill(); di.focus();
    }
    return load().then(function () { return root; });
  }
  function show(r) { var R = w.SSMPDReception; return R && R.openAppointment ? Promise.resolve(R.openAppointment(r.id, r.day)) : Promise.reject(new Error('افتح الحجز من «خدمات العيادات الخارجية»')); }
  /* a booking of before midnight answered after it: its visit belongs to today, so the booking's own day does not carry it. Bring that one visit
     (with its services and invoices) from today's list into the open screen; only what is missing is added, and the next refresh replaces it */
  function bring(c, visit) {
    var day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
    return Promise.resolve(w.SSMPDDb.receptionSnapshot(c.workspace, day, day)).then(function (t) {
      var mine = ((t && t.visits) || []).filter(function (v) { return v.id === visit; }), orders = ((t && t.orders) || []).filter(function (o) { return o.visit_id === visit; });
      if (!mine.length) return;
      var ids = orders.map(function (o) { return o.id; }), put = function (k, rows) {
        var list = c.data[k] || (c.data[k] = []); rows.forEach(function (x) { if (!list.some(function (y) { return y.id === x.id; })) list.push(x); });
      };
      put('orders', orders); put('invoices', ((t && t.invoices) || []).filter(function (i) { return i.visit_id === visit || ids.indexOf(i.order_id) !== -1; })); put('visits', mine);
    });
  }
  /* the usual collect window needs the visit loaded: open the booking on its day, then press its own «حصّل» */
  function collect(r, visit) {
    return show(r).then(function () {
      var end = Date.now() + 12000, asked = null;
      return new Promise(function (ok) { (function tick() {
        var c = w.SSMPDReception.ctx && w.SSMPDReception.ctx(), A = w.SSMPDArrivalCollect, has = function (k, id) { return ((c.data && c.data[k]) || []).some(function (x) { return x.id === id; }); };
        if (c && asked !== c.data && has('appointments', r.id) && !has('visits', visit)) { asked = c.data; bring(c, visit).catch(function () {}).then(function () { end = Date.now() + 12000; tick(); }); return; }
        if (!d.querySelector('.rx-modal') && c && A && A.collectVisit && has('visits', visit)) { ok(A.collectVisit(c, visit)); return; }
        if (Date.now() > end) { toast('الزيارة اتفتحت. دوس «حصّل» من هناك.', 'info'); ok('none'); return; } setTimeout(tick, 150);
      })(); });
    }).catch(function (e) { toast(e.message || 'الزيارة ما اتفتحتش. جرّب تاني.', 'error'); return 'none'; });
  }
  w.SSMPDShiftReplies = { mount: mount, open: open, list: list, reset: function () { cache = null; } };
})(window, document);
