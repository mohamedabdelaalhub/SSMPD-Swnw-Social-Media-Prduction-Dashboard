/* «الورديات البسيطة» — the cashier's «سلّمت الفلوس» and the receiver's «فلوس مستنية استلامك» (owner 2026-12-23 «موافق، ابدأ بناء
   الورديات»; mockup docs/ui-references/mockups/2026-12-23-simple-shifts/, screens home / count / done / receive).
   Server: public.clinic_finance_hand_in(action, payload, token) — 20261223120000. Lazy: reception-drawer.js loads it only when the switch
   is ON and the cashier has something to show; peer-handover.js loads it only when money waits for the signed-in person.
   No amount is hidden (owner 2026-12-23, 20261226010000): the cashier sees «المفروض في الدرج» of their own drawer, the receiver sees what the giver
   counted («سلّم») before counting it, both with the live difference. A figure an older server doesn't send is simply not shown. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSimpleShifts) return;
  var DEN = ['200', '100', '50', '20', '10', '5', '1', '0.5', '0.25'], incoming = [], seen = {}, pill = null, inboxEl = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return '<bdi>' + esc(w.SSMPDMoney.format(v)) + '</bdi> ج.م'; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function fmt(v, o) { o.timeZone = 'Africa/Cairo'; var t = new Date(v); return isNaN(t) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', o).format(t); }
  function hhmm(v) { return fmt(v, { hour: 'numeric', minute: '2-digit' }); }
  function dayKey(v) { return new Date(v).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function when(v) { var k = dayKey(v), n = Date.now(); return (k === dayKey(n) ? 'النهارده' : k === dayKey(n - 864e5) ? 'امبارح' : k === dayKey(n + 864e5) ? 'بكرة' : fmt(v, { day: 'numeric', month: 'numeric' })) + ' ' + hhmm(v); }
  function rpc(action, p, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc('clinic_finance_hand_in', { p_action: action, p: p || {}, p_token: token || null })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'حصلت مشكلة، جرّب تاني'); return r ? r.data : null;
    });
  }
  /* the amount as typed: Arabic digits are accepted, a thousands comma is ignored; null when it is not an amount */
  function latin(v) { return String(v || '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/٫/g, '.'); }
  function amount(v) {
    var s = latin(v).replace(/[,٬\s]/g, '');
    return /^\d{1,9}(\.\d{1,2})?$/.test(s) ? Number(s) : null;
  }

  /* ---------- a bottom sheet with ✕ (rule 10); focus goes back where it was ---------- */
  function sheet(title, attr) {
    var root = d.createElement('div'), back = d.activeElement; root.className = 'ss-dim'; root.setAttribute(attr, ''); root.setAttribute('dir', 'rtl');
    root.innerHTML = '<section class="ss-sheet" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><header><h2></h2><button type="button" class="ss-x" data-ss-x aria-label="إغلاق">✕</button></header><div class="ss-body" data-ss-body></div></section>';
    d.body.appendChild(root);
    var api = { root: root, body: root.querySelector('[data-ss-body]'), onclose: null,
      title: function (t) { root.querySelector('h2').textContent = t; root.querySelector('.ss-sheet').setAttribute('aria-label', t); },
      close: function () { if (!root.isConnected) return; root.remove(); d.removeEventListener('keydown', key); if (back && back.isConnected && back.focus) back.focus(); if (api.onclose) api.onclose(); } };
    function key(e) { if (e.key === 'Escape') api.close(); }
    d.addEventListener('keydown', key); api.title(title);
    root.addEventListener('click', function (e) { if (e.target === root) api.close(); });
    /* digits are always written 0-9 (rule 8), and the message goes away once the person types again */
    root.addEventListener('input', function (e) { var i = e.target; if (i.getAttribute('inputmode') && latin(i.value) !== i.value) { var p = i.selectionStart; i.value = latin(i.value); i.setSelectionRange(p, p); } var x = i.closest('form') && i.closest('form').querySelector('[data-ss-err]'); if (x) { x.hidden = true; x.textContent = ''; } }, true);
    root.querySelector('[data-ss-x]').onclick = api.close; return api;
  }
  function err(host, m) { var e = host.querySelector('[data-ss-err]'); e.textContent = m || ''; e.hidden = !m; }
  function how(title, lines) {
    var s = sheet(title, 'data-ss-how');
    s.body.innerHTML = '<ol class="ss-how">' + lines.map(function (l) { return '<li>' + esc(l) + '</li>'; }).join('') + '</ol><button type="button" class="ss-btn lt" data-ss-ok>تمام</button>';
    s.body.querySelector('[data-ss-ok]').onclick = s.close; s.body.querySelector('[data-ss-ok]').focus();
  }
  var HOW = ['دوس «سلّمت الفلوس» وعدّ الكاش اللي معاك. الفيزا والمحافظ مش بتتعدّ.', 'فوق الخانة مكتوب «المفروض في الدرج». اكتب اللي عدّيته إنت، والفرق بيظهر تحته.', 'دوس «أكّد التسليم». ورديتك بتتقفل في ساعتها. لو فيه فرق بيسألك مرة واحدة، والإدارة تراجعه.', 'إدّي الفلوس للمستلم. هو بيعدّ ويأكد من عنده، ومش محتاج تستناه.', 'لو عدّيت غلط، صلّح العدّ طول ما المستلم لسه ما أكّدش.'];

  /* «المفروض في الدرج» above the empty field, and the difference under it while typing. x = null (an older server): nothing is shown */
  function r2(v) { return Math.round(v * 100) / 100; }
  function gap(v) { return v < 0 ? 'ناقص ' + money(-v) : 'زيادة ' + money(v); }
  function known(v) { return v == null || v === '' || isNaN(Number(v)) ? null : r2(Number(v)); }
  function target(host, c, x, label) {
    var top = d.createElement('div'), live = d.createElement('p'); x = known(x);
    top.className = 'ss-exp'; top.setAttribute('data-ss-expected', ''); live.className = 'ss-gap'; live.setAttribute('data-ss-gap', ''); live.setAttribute('role', 'status');
    host.insertBefore(top, host.firstChild); host.querySelector('.ss-f').insertAdjacentElement('afterend', live);
    var api = { value: function () { return x; }, diff: function (a) { return x === null || a === null ? 0 : r2(a - x); },
      set: function (v) { x = known(v); top.hidden = x === null; top.innerHTML = x === null ? '' : '<span>' + (label || 'المفروض في الدرج') + '</span><b>' + money(x) + '</b>'; api.paint(); },
      paint: function () { var v = c.value(), g = v ? api.diff(v.amount) : 0; live.hidden = x === null || !v; live.className = 'ss-gap' + (g ? ' no' : ' ok'); live.innerHTML = live.hidden ? '' : g ? gap(g) : 'مظبوط ✓'; } };
    host.addEventListener('input', api.paint); host.addEventListener('click', api.paint); api.set(x); return api;
  }
  /* one amount field + «عدّ بالفئات»; value() → {amount, counts} or null */
  function counter(host, label) {
    host.innerHTML = '<label class="ss-f">' + esc(label) + '<input type="text" inputmode="decimal" autocomplete="off" data-ss-amount></label>' +
      '<div class="ss-row"><span class="ss-mut">الفيزا والمحافظ مش بتتعدّ</span><button type="button" class="ss-link" data-ss-den aria-expanded="false">عدّ بالفئات</button></div>' +
      '<div class="ss-dens" data-ss-dens hidden>' + DEN.map(function (n) { return '<label><span>' + n + '</span><input type="text" inputmode="numeric" autocomplete="off" data-ss-n="' + n + '" aria-label="عدد فئة ' + n + '"></label>'; }).join('') + '</div>';
    var inp = host.querySelector('[data-ss-amount]'), box = host.querySelector('[data-ss-dens]'), tog = host.querySelector('[data-ss-den]');
    function counts() { var o = {}, any = false; box.querySelectorAll('[data-ss-n]').forEach(function (i) { var n = amount(i.value); if (n && n % 1 === 0) { o[i.getAttribute('data-ss-n')] = n; any = true; } }); return any ? o : null; }
    box.addEventListener('input', function () { var o = counts() || {}, t = 0; Object.keys(o).forEach(function (k) { t += Number(k) * o[k]; }); inp.value = Object.keys(o).length ? String(Math.round(t * 100) / 100) : ''; });
    tog.onclick = function () { box.hidden = !box.hidden; tog.setAttribute('aria-expanded', String(!box.hidden)); inp.readOnly = !box.hidden; tog.textContent = box.hidden ? 'عدّ بالفئات' : 'اكتب المجموع بس'; if (box.hidden) { box.querySelectorAll('input').forEach(function (i) { i.value = ''; }); inp.focus(); } else box.querySelector('input').focus(); };
    return { input: inp, clear: function () { inp.value = ''; box.querySelectorAll('input').forEach(function (i) { i.value = ''; }); (box.hidden ? inp : box.querySelector('input')).focus(); },
      value: function () { var a = amount(inp.value); return a === null ? null : { amount: a, counts: box.hidden ? null : counts() }; } };
  }

  /* ---------- the cashier: count → close ---------- */
  /* a handover nobody confirmed yet (20261223160000): it no longer blocks, but the cashier must know what not to count.
     both ways with the amount; an older server sends the names only of what waits for them */
  function notes(st) {
    var out = (st.unconfirmed_out || []).map(function (h) { return money(h.amount) + ' سلّمتها لـ' + esc(h.to_name) + ' ولسه ما أكّدش: ما تعدّهاش. هتفضل «في الطريق» لحد ما يستلمها.'; })
      .concat((st.unconfirmed_in_rows || (st.unconfirmed_in || []).map(function (n) { return { name: n }; })).map(function (h) { return (h.amount == null ? 'فلوس ' + esc(h.name) + ' اللي' : money(h.amount) + ' من ' + esc(h.name)) + ' مستنية تأكيدك: ما تعدّهاش مع درجك. هتستلمها لوحدها بعدين.'; }));
    return out.length ? '<div class="ss-sure" data-ss-notes>' + out.map(function (t) { return '<p>' + t + '</p>'; }).join('') + '</div>' : '';
  }
  /* a shift that ended by itself at 04:00 without a count (20261223170000): the same sheet for its money only. It comes before today's money */
  function openLate(st, u, onDone) { return openSend({ shift: { id: u.id, expected: u.expected }, late: u, receiver: { name: u.to_name }, advance: st.advance }, onDone); }
  /* pre-service cash on the cashier's name, today's or left by an earlier close (20261223220000, 20261223233000): in no drawer, so it is never counted here and the receiver never gets it */
  function advanceNote(a) { return a && Number(a.amount) > 0 ? '<p data-ss-advance-note>معاك كمان ' + money(a.amount) + ' كاش قبل الخدمة: ما تعدّهاش. دي بتفضل باسمك.</p>' : ''; }
  function carried(st) { return st.advance && Number(st.advance.carried) > 0 ? st.advance : null; }
  function openSend(st, onDone, env) {
    if (d.querySelector('[data-ss-send]')) return null;
    if (st && !st.late && (st.uncounted || []).length) { toast('فيه وردية قبلها من غير عدّ. ابدأ بفلوسها.', 'info'); return openLate(st, st.uncounted[0], onDone); }
    if (!st || !st.shift) { toast('مفيش وردية مفتوحة باسمك', 'info'); return null; }
    /* «الظرف قبل العدّ» (2026-12-25): the platforms' envelope leaves the drawer before the sheet opens */
    var PS = !st.late && w.SSMPDPlatformShare; if (PS && !env) { PS.before(st.shift.id).then(function (x) { openSend(st, onDone, x); }, function (e) { if (!(e && e.cancelled)) toast(e && e.message || 'جرّب تاني', 'error'); }); return null; }
    var s = sheet(st.late ? 'عدّ فلوس وردية ' + when(st.late.opened_at) : 'عدّ الكاش اللي معاك', 'data-ss-send'), token = uuid(), to = null, sent = false, people = st.colleagues || [];
    s.onclose = function () { if (sent && onDone) onDone(); };
    s.body.innerHTML = '<form novalidate>' + (st.late ? '<div class="ss-sure" data-ss-late-note><p>عدّ كاش الوردية دي بس، ومعاه فلوس المنصات لو فيه. فلوس النهارده ما تتعدّش هنا.</p>' + advanceNote(st.advance) + '</div>' : notes(st) + (advanceNote(st.advance) ? '<div class="ss-sure">' + advanceNote(st.advance) + '</div>' : '')) + '<div data-ss-pcu>' + (PS ? PS.line(env.total) : '') + '</div><div data-ss-counter></div>' +
      '<div class="ss-row"><span>هتسلّم لـ <b data-ss-to></b></span>' + (people.length ? '<button type="button" class="ss-link" data-ss-other aria-expanded="false">حد تاني؟</button>' : '') + '</div>' +
      '<div class="ss-people" data-ss-people hidden>' + (people.length >= 9 ? '<input type="search" class="ss-q" placeholder="اكتب الاسم" aria-label="دوّر على زميل" data-ss-q>' : '') + '<div data-ss-list></div></div>' +
      '<p class="ss-err" role="alert" data-ss-err hidden></p><div class="ss-sure" data-ss-differs-sure hidden><p data-ss-differs-text></p><button type="button" class="ss-btn" data-ss-differs-go>أيوه، ده اللي معايا</button><button type="button" class="ss-link" data-ss-differs-no>أعدّ تاني</button></div><button type="submit" class="ss-btn" data-ss-confirm>أكّد التسليم</button></form>';
    var f = s.body.querySelector('form'), c = counter(f.querySelector('[data-ss-counter]'), advanceNote(st.advance) ? 'كاش الدرج بالجنيه' : 'الكاش كله بالجنيه'), btn = f.querySelector('[data-ss-confirm]'), pp = f.querySelector('[data-ss-people]'), other = f.querySelector('[data-ss-other]'), list = f.querySelector('[data-ss-list]'), exp = target(f.querySelector('[data-ss-counter]'), c, st.shift.expected), ask = f.querySelector('[data-ss-differs-sure]');
    function unask() { ask.hidden = true; btn.hidden = false; }
    c.input.form.addEventListener('input', unask);
    ask.querySelector('[data-ss-differs-no]').onclick = function () { unask(); c.clear(); exp.paint(); };
    ask.querySelector('[data-ss-differs-go]').onclick = function () { unask(); send(true); };
    function paint() {
      f.querySelector('[data-ss-to]').textContent = to ? to.name : st.receiver && st.receiver.name || 'لسه محدش متحدد';
      list.innerHTML = (st.receiver && st.receiver.name ? [{ id: '', name: st.receiver.name }] : []).concat(people).map(function (p) { var on = (to ? to.id : '') === p.id; return '<button type="button" data-ss-p="' + esc(p.id) + '" aria-pressed="' + on + '">' + esc(p.name) + '</button>'; }).join('');
      list.querySelectorAll('[data-ss-p]').forEach(function (b) { b.onclick = function () { var v = b.getAttribute('data-ss-p'); to = v ? people.filter(function (p) { return p.id === v; })[0] : null; pp.hidden = true; if (other) { other.setAttribute('aria-expanded', 'false'); other.focus(); } paint(); }; });
    }
    paint();
    if (other) other.onclick = function () { pp.hidden = !pp.hidden; other.setAttribute('aria-expanded', String(!pp.hidden)); };
    var q = f.querySelector('[data-ss-q]'); if (q) q.oninput = function () { var v = q.value.trim(); list.querySelectorAll('[data-ss-p]').forEach(function (b) { b.hidden = !!v && b.textContent.indexOf(v) < 0; }); };
    f.onsubmit = function (e) { e.preventDefault(); send(false); };
    /* a count that differs from «المفروض» is confirmed once; the difference is recorded for the management, never accepted by itself */
    function send(sure) {
      err(f, '');
      var v = c.value(); if (!v) { err(f, 'اكتب المبلغ اللي عدّيته. لو مفيش كاش اكتب 0.'); c.input.focus(); return; }
      var g = exp.diff(v.amount), x = exp.value();
      if (g && !sure) { ask.querySelector('[data-ss-differs-text]').innerHTML = 'العدّ ' + gap(g) + '. لو متأكد هيتسجّل كده، والإدارة تراجعه.'; ask.hidden = false; btn.hidden = true; ask.querySelector('[data-ss-differs-go]').focus(); return; }
      btn.disabled = true; btn.textContent = 'بنسجّل…';
      var p = { shift_id: st.shift.id, amount: v.amount }; if (v.counts) p.counts = v.counts; if (to) p.to_admin = to.id; if (x !== null) { p.seen = x; if (g) p.sure = true; }
      /* a share that became due while counting: aside too, then count again */
      (PS ? PS.again(st.shift.id).catch(function (e) { if (e.env) { f.querySelector('[data-ss-pcu]').innerHTML = PS.line(e.env.total); c.clear(); exp.paint(); } throw e; }) : Promise.resolve())
      .then(function () { return rpc('send', p, token); }).then(function (r) {   // the same token on a retry after a lost connection: the server returns the first hand-in
        btn.disabled = false; btn.textContent = 'أكّد التسليم';
        if (r && r.status === 'recount') { token = uuid(); c.clear(); err(f, 'الرقم مش مظبوط. عدّ الكاش تاني واكتب المجموع.'); return; }
        /* money moved on the shift while it was being counted: the new figure, and nothing was recorded */
        if (r && (r.status === 'changed' || r.status === 'differs')) { exp.set(r.expected); err(f, 'اتسجّلت حركة على درجك وإنت بتعدّ. المفروض دلوقتي ' + w.SSMPDMoney.format(r.expected) + ' ج.م. راجع العدّ وأكّد تاني.'); return; }
        sent = true; done(s, r.hand_in, st.late);
      }, function (x) { btn.disabled = false; btn.textContent = 'أكّد التسليم'; err(f, x.message); });
    }
    c.input.focus(); return s;
  }
  function done(s, h, late) {
    s.title('تم التسليم');
    s.body.innerHTML = '<div class="ss-done"><i aria-hidden="true">✓</i><h3 tabindex="-1">' + (late ? 'خلصت، فلوس الوردية اتسجّلت' : 'خلصت، ورديتك اتقفلت') + '</h3>' +
      (h.status === 'nothing' ? '<p>سجّلنا إن مفيش كاش معاك.</p>' : '<p>سجّلنا إنك سلّمت ' + money(h.amount) + ' لـ<b>' + esc(h.to_name) + '</b> <span class="ss-nw">الساعة ' + esc(hhmm(h.sent_at)) + '.</span></p><p class="ss-mut">مش محتاج تستنى. ' + esc(h.to_name) + ' بيأكد الاستلام من عنده.</p>') + '</div>' +
      '<button type="button" class="ss-btn" data-ss-ok>تمام</button>' + (h.can_fix ? '<button type="button" class="ss-link" data-ss-fix>عدّيت غلط؟ صلّح العدّ</button>' : '');
    s.body.querySelector('[data-ss-ok]').onclick = s.close; s.body.querySelector('h3').focus();
    var fx = s.body.querySelector('[data-ss-fix]'); if (fx) fx.onclick = function () { fixIn(s, h); };
  }
  function fixIn(s, h) {
    s.title('صلّح العدّ');
    s.body.innerHTML = '<form novalidate><p class="ss-mut">كتبت ' + money(h.amount) + '. اكتب المبلغ الصح اللي سلّمته لـ' + esc(h.to_name) + '.</p><div data-ss-counter></div><p class="ss-err" role="alert" data-ss-err hidden></p><button type="submit" class="ss-btn" data-ss-fix-go>احفظ العدّ</button></form>';
    var f = s.body.querySelector('form'), c = counter(f.querySelector('[data-ss-counter]'), 'المبلغ الصح بالجنيه'), btn = f.querySelector('[data-ss-fix-go]'); target(f.querySelector('[data-ss-counter]'), c, h.expected);
    f.onsubmit = function (e) {
      e.preventDefault(); err(f, ''); var v = c.value(); if (!v) { err(f, 'اكتب المبلغ اللي عدّيته'); c.input.focus(); return; }
      var p = { id: h.id, amount: v.amount }; if (v.counts) p.counts = v.counts; btn.disabled = true;
      rpc('fix', p).then(function (r) { toast('العدّ اتصلّح'); done(s, r.hand_in); }, function (x) { btn.disabled = false; err(f, x.message); });
    };
    c.input.focus();
  }
  function openFix(h, onDone) { if (d.querySelector('[data-ss-send]')) return; var s = sheet('صلّح العدّ', 'data-ss-send'); s.onclose = onDone || null; fixIn(s, h); }

  /* the card inside «درجي». onSend = the drawer's own «end» action (it lists open visits first, as today) */
  function card(host, st, onSend, onDone) {
    var old = host.querySelector('[data-ss-card]'); if (old) old.remove();
    var wait = (st.mine || []).filter(function (h) { return h.status === 'waiting'; }), way = st.on_way || [], diff = st.differs || [], unc = st.uncounted || [], adv = carried(st), box = d.createElement('div'); if (!st.shift && !wait.length && !way.length && !unc.length && !adv) return;
    box.className = 'ss-cards'; box.setAttribute('data-ss-card', '');
    box.innerHTML = unc.map(function (u) { return '<div class="ss-card" data-ss-late="' + esc(u.id) + '"><div class="ss-row"><h3>وردية ' + esc(when(u.opened_at)) + '</h3><span class="ss-tag o">من غير عدّ</span></div><p class="ss-mut">اتقفلت لوحدها. عدّ فلوسها وسلّمها' + (u.to_name ? ' لـ' + esc(u.to_name) : '') + '. آخر ميعاد: ' + esc(when(u.due_at)) + '.</p><button type="button" class="ss-btn" data-ss-late-open>عدّ وسلّم</button></div>'; }).join('') +
      (adv ? '<div class="ss-card" data-ss-advance><div class="ss-row"><h3>' + money(adv.carried) + '</h3><span class="ss-tag b">كاش قبل الخدمة</span></div><p class="ss-mut">ورديتك اتقفلت والفلوس دي لسه باسمك. رجّعها للمريض، أو حوّلها لإيصال بعد الخدمة، أو سلّمها لزميل. هتلاقيها في الاستقبال: «تحصيل قبل إجراء الخدمة معايا».</p></div>' : '') +
      (st.shift ? '<div class="ss-card"><div class="ss-row"><h3>ورديتك</h3><span class="ss-tag g">شغّالة</span></div><p class="ss-mut">اتفتحت ' + esc(when(st.shift.opened_at)) + '</p>' + (diff.length ? '<p class="ss-mut" data-ss-differs>فيه فرق في فلوس استلمها ' + diff.map(esc).join(' و') + '. اتسجّل على درجك، والإدارة بتراجعه بعد العدّ.</p>' : '') + '<button type="button" class="ss-btn" data-ss-send-open>سلّمت الفلوس</button><button type="button" class="ss-link" data-ss-how-open>إزاي؟</button></div>' : '') +
      wait.map(function (h) { return '<div class="ss-card" data-ss-wait="' + esc(h.id) + '"><div class="ss-row"><h3>سلّمت ' + money(h.amount) + '</h3><span class="ss-tag b">مستني استلام</span></div><p class="ss-mut">لـ' + esc(h.to_name) + ' · ' + esc(when(h.sent_at)) + '. ورديتك اتقفلت، ومش محتاج تعمل حاجة.</p><button type="button" class="ss-link" data-ss-fix-open>عدّيت غلط؟ صلّح العدّ</button></div>'; }).join('') +
      way.map(function (h) { return '<div class="ss-card" data-ss-way="' + esc(h.id) + '"><div class="ss-row"><h3>' + money(h.amount) + '</h3><span class="ss-tag b">في الطريق</span></div><p class="ss-mut">سلّمتها لـ' + esc(h.to_name) + ' · ' + esc(when(h.sent_at)) + '. لسه ما أكّدش الاستلام.</p><button type="button" class="ss-link" data-ss-back>الفلوس رجعت لي</button>' +
        '<div class="ss-sure" data-ss-back-sure hidden><p>هنرجّع ' + money(h.amount) + ' على درجك. اعمل كده بس لو الفلوس في إيدك.</p><p class="ss-err" role="alert" data-ss-err hidden></p><button type="button" class="ss-btn lt" data-ss-back-go>أيوه، الفلوس معايا</button><button type="button" class="ss-link" data-ss-back-no>رجوع</button></div></div>'; }).join('');
    host.insertBefore(box, host.querySelector('.rd-st,.rd-tiles,.rd-closed') || null);
    var b = box.querySelector('[data-ss-send-open]'), hw = box.querySelector('[data-ss-how-open]'); if (b) b.onclick = onSend; if (hw) hw.onclick = function () { how('إزاي تسلّم الفلوس؟', HOW); };
    box.querySelectorAll('[data-ss-late]').forEach(function (el, i) { el.querySelector('[data-ss-late-open]').onclick = function () { openLate(st, unc[i], onDone); }; });
    box.querySelectorAll('[data-ss-wait]').forEach(function (el, i) { el.querySelector('[data-ss-fix-open]').onclick = function () { openFix(wait[i], onDone); }; });
    box.querySelectorAll('[data-ss-way]').forEach(function (el, i) {
      var ask = el.querySelector('[data-ss-back]'), sure = el.querySelector('[data-ss-back-sure]'), go = el.querySelector('[data-ss-back-go]');
      ask.onclick = function () { sure.hidden = false; ask.hidden = true; go.focus(); };
      el.querySelector('[data-ss-back-no]').onclick = function () { sure.hidden = true; ask.hidden = false; ask.focus(); };
      go.onclick = function () { go.disabled = true; err(el, ''); rpc('take_back', { id: way[i].id }).then(function () { toast('رجعت على درجك'); if (onDone) onDone(); }, function (x) { go.disabled = false; err(el, x.message); }); };
    });
  }

  /* ---------- the receiver ---------- */
  function paintPill() {
    var bell = d.getElementById('notif-bell-btn'), host = bell && bell.parentNode, n = incoming.length;
    if (!n || !host) { if (pill) { pill.remove(); pill = null; } return; }
    if (!pill || !pill.isConnected) { pill = d.createElement('button'); pill.type = 'button'; pill.className = 'ss-pill'; pill.setAttribute('data-ss-pill', ''); pill.onclick = function (e) { e.stopPropagation(); openInbox(); }; host.appendChild(pill); }
    pill.textContent = String(n); pill.title = 'فلوس مستنية استلامك'; pill.setAttribute('aria-label', 'فلوس مستنية استلامك: ' + n);
  }
  function paintInbox(openId) {
    if (!inboxEl) return; var b = inboxEl.body;
    if (!incoming.length) { b.innerHTML = '<p class="ss-mut">مفيش فلوس مستنياك دلوقتي.</p><button type="button" class="ss-btn lt" data-ss-ok>تمام</button>'; b.querySelector('[data-ss-ok]').onclick = inboxEl.close; return; }
    var cur = incoming.some(function (h) { return h.id === openId; }) ? openId : incoming[0].id;
    b.innerHTML = incoming.map(function (h) {
      var top = '<div class="ss-row"><h3>من ' + esc(h.from_name) + '</h3><span class="ss-tag ' + (h.late ? 'o' : 'b') + '">' + (h.late ? 'متأخر · ' : '') + esc(when(h.sent_at)) + '</span></div>';
      if (h.id !== cur) return '<div class="ss-card" data-ss-in="' + esc(h.id) + '">' + top + (known(h.amount) === null ? '' : '<p class="ss-mut" data-ss-gave>سلّم ' + money(h.amount) + '</p>') + '<button type="button" class="ss-btn lt" data-ss-expand>عدّ واستلم</button></div>';
      return '<form class="ss-card" novalidate data-ss-in="' + esc(h.id) + '">' + top + '<div class="ss-in" data-ss-target><label class="ss-f">عدّيت كام؟<input type="text" inputmode="decimal" autocomplete="off" data-ss-amount></label></div><p class="ss-err" role="alert" data-ss-err hidden></p><button type="submit" class="ss-btn" data-ss-got>استلمت</button>' +
        '<div class="ss-row"><span class="ss-mut">آخر ميعاد: ' + esc(when(h.due_at)) + '</span><button type="button" class="ss-link" data-ss-none>ما وصلنيش حاجة</button></div>' +
        '<div class="ss-sure" data-ss-sure hidden><p>هنسجّل إن ' + esc(h.from_name) + ' ما سلّمكش حاجة، والمبلغ يفضل عليه لحد ما الإدارة تراجع.</p><button type="button" class="ss-btn lt" data-ss-none-go>أيوه، ما وصلنيش حاجة</button><button type="button" class="ss-link" data-ss-none-no>رجوع</button></div></form>';
    }).join('') + '<button type="button" class="ss-link" data-ss-how-open>إزاي؟</button>';
    b.querySelector('[data-ss-how-open]').onclick = function () { how('إزاي تستلم الفلوس؟', ['فوق الخانة مكتوب المبلغ اللي زميلك سلّمه.', 'عدّ الفلوس اللي وصلتك بنفسك، واكتب اللي عدّيته. الفرق بيظهر تحته.', 'دوس «استلمت». المبلغ بيدخل خزنتك زي ما عدّيته.', 'لو ما وصلكش حاجة، دوس «ما وصلنيش حاجة».', 'لو فيه فرق، الإدارة بتراجعه بعدين. مش مطلوب منك سبب.']); };
    b.querySelectorAll('[data-ss-expand]').forEach(function (x) { x.onclick = function () { paintInbox(x.closest('[data-ss-in]').getAttribute('data-ss-in')); }; });
    var f = b.querySelector('form'), inp = f.querySelector('[data-ss-amount]'), sure = f.querySelector('[data-ss-sure]'), none = f.querySelector('[data-ss-none]');
    inboxEl.exp = target(f.querySelector('[data-ss-target]'), { value: function () { var a = amount(inp.value); return a === null ? null : { amount: a }; } }, incoming.filter(function (h) { return h.id === cur; })[0].amount, 'سلّم'); inboxEl.cur = cur;
    function go(v) {
      err(f, ''); f.querySelectorAll('button').forEach(function (x) { x.disabled = true; });
      rpc('receive', { id: cur, amount: v }).then(function () { toast(v ? 'اتسجّل الاستلام' : 'اتسجّل إن ما وصلكش حاجة'); incoming = incoming.filter(function (h) { return h.id !== cur; }); paintPill(); if (w.SSMPDShiftReminder && w.SSMPDShiftReminder.refresh) w.SSMPDShiftReminder.refresh(); if (inboxEl) { if (incoming.length) paintInbox(); else inboxEl.close(); } },
        function (x) { f.querySelectorAll('button').forEach(function (y) { y.disabled = false; }); err(f, x.message); });
    }
    f.onsubmit = function (e) { e.preventDefault(); var v = amount(inp.value); if (v === null) { err(f, 'اكتب المبلغ اللي عدّيته'); inp.focus(); return; } if (v === 0) { sure.hidden = false; return; } go(v); };
    none.onclick = function () { sure.hidden = false; f.querySelector('[data-ss-none-go]').focus(); };
    f.querySelector('[data-ss-none-no]').onclick = function () { sure.hidden = true; none.focus(); };
    f.querySelector('[data-ss-none-go]').onclick = function () { go(0); }; inp.focus();
  }
  function openInbox() {
    if (inboxEl) return inboxEl; incoming.forEach(function (h) { seen[h.id] = 1; });
    inboxEl = sheet('فلوس مستنية استلامك', 'data-ss-inbox'); inboxEl.onclose = function () { inboxEl = null; }; paintInbox(); return inboxEl;
  }
  /* every poll result of peer-handover.js. A hand-in opens the window by itself once, and never over another open window;
     after ✕ the count next to 🔔 stays until it is received. An open window is not redrawn, so nothing typed is lost; only «سلّم» follows a corrected count. */
  function feed(list) {
    incoming = list || []; paintPill();
    if (inboxEl && inboxEl.exp) incoming.forEach(function (h) { if (h.id === inboxEl.cur && known(h.amount) !== inboxEl.exp.value()) inboxEl.exp.set(h.amount); });
    if (!inboxEl && incoming.some(function (h) { return !seen[h.id]; }) && !d.querySelector('[role="dialog"],[aria-modal="true"]')) openInbox();
  }
  w.SSMPDSimpleShifts = { card: card, openSend: openSend, openFix: openFix, feed: feed, openInbox: openInbox, openLate: openLate, _t: { amount: amount },
    ui: { esc: esc, money: money, uuid: uuid, toast: toast, when: when, sheet: sheet, err: err, how: how, counter: counter, target: target, gap: gap } };
})(window, document);
