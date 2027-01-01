/* «إلغاء واسترداد» on the visit card (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»; server public.clinic_reception_cancel_refund,
   mig 20261222110000). One button, one sheet, two questions: «هتلغي إيه؟» and — only when something was paid — «الفلوس تروح فين؟».
   The server decides everything: what may be cancelled, how much comes back and which ways are open; the screen only shows it.
     • service not performed → cancelled now, money as credit / cash / the same card, no approval («لا طالما ماعملش الخدمة لا ظاعي للاعتماد»);
     • performed → one request, one approval; • Visa / InstaPay → reception does it on the machine, then types the NEW number here.
   Loads with the first card that has [data-cr-open] / [data-cr-status] (reception-workspace.js, today-operations.js); scan(root) shows
   the button only where the server says this person may use it, and the operation's status under the card.
     • «هدفعها من درجي» (owner 2026-12-23, mig 20261223230000): simple shifts only — a colleague of the same branch with an open drawer
       takes a waiting cash refund onto that drawer; two taps on the same line, no window; somebody else still approves it.
   Owner 2026-12-21: no long text on the screen — one line of what will happen + «إزاي؟» that opens the help article. */
(function (w, d) {
  'use strict';
  if (w.SSMPDCancelRefund) return;
  var REASONS = [['changed_mind', 'المريض مش عايز يكمّل'], ['wrong_service', 'الخدمة اتسجلت غلط'], ['doctor_excused', 'الدكتور اعتذر'], ['other', 'سبب تاني']];
  var WAY = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', bank: 'تحويل بنكي', wallet: 'محفظة' };
  var STATE = { free: 'لسه ما اتعملتش', performed: 'اتعملت', kept: 'اتعملت', started: 'المريض عند الدكتور', closed: 'الزيارة مقفولة', pending: 'فيه طلب مستني', blocked: 'مش من هنا' };
  var cards = {}, timer = null, take = null;   /* take: { id, token, busy } while the colleague is asked «متأكد؟» on the line */

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return '<bdi>' + esc(w.SSMPDMoney ? w.SSMPDMoney.format(v) : (Math.round((+v || 0) * 100) / 100).toFixed(2)) + ' ج.م</bdi>'; }
  function when(v) { if (!v) return ''; try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function toast(m, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? 'error' : 'success'); }
  function ctx() { try { return (w.SSMPDReception && w.SSMPDReception.ctx && w.SSMPDReception.ctx()) || (w.SSMPDTodayOps && w.SSMPDTodayOps.context && w.SSMPDTodayOps.context()) || null; } catch (e) { return null; } }
  function wsId() { var c = ctx(); return c && (c.workspace || (c.data && c.data.workspace && c.data.workspace.id)) || null; }
  function rpc(action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_cancel_refund', { p_workspace: wsId(), p_action: action, p_payload: payload || {}, p_token: token || null }))
      .then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function msg(e) { return (e && e.message) || 'حصل خطأ — جرّب تاني'; }
  function help(id) { if (w.SSMPDDashboardHelp) w.SSMPDDashboardHelp.open(id); }
  function how(id, label) { return w.SSMPDDashboardHelp ? '<button type="button" class="cxr-link" data-cr-help="' + id + '">' + label + '</button>' : ''; }

  /* ---------- the cards ---------- */
  function slots(root) { return [].slice.call((root || d).querySelectorAll('[data-cr-status]')); }
  function paint(root) {
    [].forEach.call((root || d).querySelectorAll('[data-cr-open]'), function (b) { var r = cards[b.getAttribute('data-cr-open')]; b.hidden = !(r && r.can); });
    slots(root).forEach(function (s) { var r = cards[s.getAttribute('data-cr-status')], html = r ? (r.items || []).map(statusHtml).join('') : ''; s.hidden = !html; if (s.__cr !== html) { s.innerHTML = html; s.__cr = html; } });
  }
  function scan(root, fresh) {
    paint(root);
    var ids = slots(root).map(function (s) { return s.getAttribute('data-cr-status'); }).filter(function (x, i, a) { return a.indexOf(x) === i && (fresh || !cards[x] || Date.now() - cards[x].at > 15000); });
    if (!ids.length || !wsId()) return Promise.resolve();
    return rpc('board', { appointment_ids: ids }).then(function (r) {
      ids.forEach(function (id) { cards[id] = { at: Date.now(), can: false, items: [] }; });
      ((r && r.rows) || []).forEach(function (x) { cards[x.appointment_id] = { at: Date.now(), can: !!x.can, items: x.items || [], act: !!r.can }; (x.items || []).forEach(function (i) { i.act = !!r.can; }); });
      paint(root && root.isConnected !== false ? root : null);
    }).catch(function () { /* server part not there yet, or no access: the button stays hidden */ });
  }
  function back(x) { return x.settle === 'cash' ? 'كاش' : 'بنفس طريقة الدفع (' + (WAY[x.settle] || '') + ')'; }
  function statusHtml(x) {
    var t = '', s = '', tone = 'w', act = '', paid = +x.amount > 0 && WAY[x.settle];
    if (x.status === 'waiting_approval') { t = 'مستني اعتماد المدير المالي'; s = 'إلغاء ' + esc(x.services) + (paid ? ' ورجوع ' + money(x.amount) + ' ' + esc(back(x)) : +x.amount > 0 ? ' و' + money(x.amount) + ' رصيد للمريض' : '') + ' · اتبعت ' + esc(when(x.at));
      if (x.payer) s += '<br><strong data-cr-payer>' + (x.payer_me ? 'هتتدفع من درجك. ما تدفعش قبل الاعتماد.' : 'هيدفعها ' + esc(x.payer) + ' من درجه بعد الاعتماد.') + '</strong>';
      else if (x.can_take && x.act) {
        if (take && take.id === x.id) { s = money(x.amount) + ' هتطلع من درجك بعد الاعتماد. ما تدفعش دلوقتي.'; t = 'هتدفعها إنت؟';
          act = '<span class="cxr-take"><button type="button" class="calm-btn outline" data-cr-take-no' + (take.busy ? ' disabled' : '') + '>رجوع</button><button type="button" class="calm-btn primary" data-cr-take-yes="' + esc(x.id) + '"' + (take.busy ? ' disabled' : '') + '>' + (take.busy ? 'لحظة…' : 'أيوه، من درجي') + '</button></span>'; }
        else act = '<button type="button" class="calm-btn soft" data-cr-take="' + esc(x.id) + '">هدفعها من درجي</button>';
      } }
    else if (x.status === 'awaiting_machine') {
      t = 'رجّع ' + money(x.amount) + ' ' + esc(back(x)); s = esc(x.services) + ' اتلغت، والمبلغ مستني رقم العملية';
      act = x.act ? '<button type="button" class="calm-btn soft" data-cr-finish="' + esc(x.id) + '">اكتب رقم العملية</button>' : '';
    }
    else if (x.status === 'rejected') { tone = 'r'; t = 'المدير المالي رفض'; s = esc(x.note || '') + ' · كل حاجة زي ما هي'; }
    else if (x.status === 'kept_credit') { tone = 'g'; t = 'اتلغت'; s = money(x.amount) + ' رصيد للمريض'; }
    else if (x.status === 'done') { tone = 'g'; t = x.performed && !x.direct ? 'المدير المالي اعتمد' : 'اتلغت'; s = esc(x.services) + (paid ? ' · رجع للمريض ' + money(x.amount) + ' ' + esc(WAY[x.settle]) + (x.payer ? ' من درج ' + esc(x.payer) : '') : +x.amount > 0 ? ' · ' + money(x.amount) + ' رصيد للمريض' : '') + (x.done_at ? ' · ' + esc(when(x.done_at)) : ''); }
    else return '';
    return '<div class="cxr-st ' + tone + ' calm" data-cr-item="' + esc(x.status) + '"><span><b>' + t + '</b><small>' + s + '</small></span>' + act + '</div>';
  }
  function item(id) { var f = null; Object.keys(cards).forEach(function (k) { (cards[k].items || []).forEach(function (i) { if (i.id === id) f = i; }); }); return f; }
  function refresh() {
    cards = {}; var c = ctx();
    try { if (c && typeof c.load === 'function') Promise.resolve(c.load()).catch(function () {}); } catch (e) {}
    try { if (w.SWNTodayOperations && d.querySelector('[data-journey-root]')) w.SWNTodayOperations.refresh(); } catch (e) {}
    clearTimeout(timer); timer = setTimeout(function () { scan(d, true); }, 400);
  }

  function takeTap(b) {
    if (take && take.busy) return;
    if (b.hasAttribute('data-cr-take')) { take = { id: b.getAttribute('data-cr-take'), token: uuid() }; paint(d); var y = d.querySelector('[data-cr-take-yes]'); if (y) y.focus(); return; }
    if (b.hasAttribute('data-cr-take-no')) { var id = take && take.id; take = null; paint(d); var o = id && d.querySelector('[data-cr-take="' + id + '"]'); if (o) o.focus(); return; }
    if (!take) return; take.busy = true; paint(d);
    rpc('take', { id: take.id }, take.token).then(function () { toast('بقت على درجك. ادفعها بعد الاعتماد.'); }, function (e) { toast(msg(e), true); }).then(function () { take = null; refresh(); });
  }

  /* ---------- the sheet ---------- */
  function shell(title) {
    var old = d.querySelector('[data-cr-sheet]'); if (old) old.remove();
    var o = d.createElement('div'), from = d.activeElement; o.className = 'dp-backdrop cxr-backdrop'; o.setAttribute('data-cr-sheet', '');
    o.innerHTML = '<div class="dp-modal cxr-modal calm" role="dialog" aria-modal="true" aria-labelledby="cxr-title"><header><h2 id="cxr-title"></h2>' +
      '<button type="button" class="dp-x" data-cr-close aria-label="إغلاق">✕</button></header><div class="dp-body cxr-body"><p role="status">جاري التحميل…</p></div></div>';
    o.querySelector('h2').textContent = title; d.body.appendChild(o);
    function close() { o.remove(); d.removeEventListener('keydown', key); if (from && from.isConnected && from.focus) from.focus(); }
    function key(e) { if (e.key === 'Escape' && !d.querySelector('.dh-backdrop')) close(); }
    d.addEventListener('keydown', key);
    o.addEventListener('click', function (e) { if (e.target === o || e.target.closest('[data-cr-close]')) close(); var h = e.target.closest('[data-cr-help]'); if (h) help(h.getAttribute('data-cr-help')); });
    o.querySelector('.dp-x').focus();
    return { el: o, body: o.querySelector('.cxr-body'), close: close };
  }
  function name(ap) { var c = ctx() || {}, a = ((c.data && c.data.appointments) || []).find(function (x) { return x.id === ap; }), p = a && ((c.data && c.data.patients) || []).find(function (x) { return x.id === a.patient_id; });
    if (p && p.name) return p.name; var t = w.SSMPDTodayOps && w.SSMPDTodayOps.appointments ? w.SSMPDTodayOps.appointments().find(function (x) { return x.id === ap; }) : null; return t ? t.patient_name : ''; }
  function pick(on, kind, attr, title, small, end, off) {
    return '<button type="button" class="cxr-pick' + (on ? ' on' : '') + '" role="' + kind + '" aria-checked="' + !!on + '"' + (off ? ' disabled' : '') + ' ' + attr + '><span class="cxr-box ' + kind + '" aria-hidden="true"></span><span class="cxr-g"><b>' + title + '</b>' + (small ? '<small>' + small + '</small>' : '') + '</span>' + (end || '') + '</button>';
  }

  function open(ap) {
    var who = name(ap), S = shell('إلغاء واسترداد' + (who ? ' — ' + who : '')), data = null, sel = [], settle = '', reason = '', text = '', err = '', busy = false, token = uuid(), seq = 0;
    function load(first) {
      var n = ++seq; busy = true; if (!first) draw();
      return rpc('context', first ? { appointment_id: ap } : { appointment_id: ap, order_ids: sel }).then(function (r) {
        if (n !== seq || !S.el.isConnected) return; data = r; busy = false;
        if (first) { var ok = usable(); if (ok.length === 1) { sel = [ok[0].order_id]; return load(false); } }
        var q = data.quote; if (q && !(q.options || []).some(function (o) { return o.settle === settle && o.ok; })) settle = '';
        draw();
      }).catch(function (e) { if (n !== seq || !S.el.isConnected) return; busy = false; err = msg(e); if (data) draw(); else S.body.innerHTML = '<p class="cxr-err" role="alert">' + esc(err) + '</p><footer class="cxr-foot"><button type="button" class="calm-btn outline" data-cr-close>رجوع</button></footer>'; });
    }
    function usable() { return (data.services || []).filter(function (s) { return s.state === 'free' || s.state === 'performed'; }); }
    function q() { return data && data.quote || null; }
    function ofPack() { return (data.services || []).some(function (s) { return s.package && sel.indexOf(s.order_id) >= 0; }); }
    function label() {
      var x = q(); if (!x || x.direct) return 'الغي الخدمة'; if (x.performed) return 'ابعت الطلب';
      if (+x.amount > 0 && settle === 'credit') return 'الغي وخلّيها رصيد';
      return (+x.amount > 0 && settle === 'cash') || +x.hold_return > 0 ? 'الغي ورجّع الفلوس' : sel.length > 1 ? 'الغي الخدمات' : 'الغي الخدمة';
    }
    /* performed and nothing collected (server: quote.direct, mig 20261224160000): cancelled now with a written reason, no approval */
    function wrote() { var x = q(), n = x && x.direct ? 5 : reason === 'other' ? 3 : 0; return text.trim().length >= n; }
    function line() {
      var x = q(); if (!x || busy) return ''; if (!x.ok) return '<div class="cxr-line r" data-cr-line><b>' + esc(x.why) + '</b></div>';
      var a = +x.amount, t;
      if (a > 0 && !settle) return '';
      if (x.direct) t = 'هتتلغي دلوقتي من غير اعتماد، وأتعاب الدكتور' + (+x.payer_amount > 0 ? ' و' + money(x.payer_amount) + ' اللي على الجهة' : '') + ' يتلغوا معاها. المدير المالي هيراجعها بعدين.';
      else if (x.performed) t = 'هيتبعت طلب واحد للمدير المالي: إلغاء الخدمة' + (a > 0 ? (settle === 'credit' ? ' و' + money(a) + ' رصيد للمريض' : ' ورجوع ' + money(a) + ' ' + esc(back({ settle: settle }))) : '') + (ofPack() ? '، والجلسة ترجع للباكج.' : '. ما تدفعش حاجة قبل الاعتماد.');
      else if (+x.hold_return > 0) t = 'هتتلغي دلوقتي، ورجّع ' + money(+x.hold_return + (settle === 'cash' ? a : 0)) + ' كاش للمريض على طول.';
      else if (a <= 0) t = ofPack() ? 'هتتلغي دلوقتي، والجلسة تفضل في الباكج.' : 'هتتلغي دلوقتي.';
      else if (settle === 'credit') t = 'هتتلغي دلوقتي، و' + money(a) + ' تبقى رصيد للمريض.';
      else if (settle === 'cash') t = 'هتتلغي دلوقتي، ورجّع ' + money(a) + ' كاش من درجك.';
      else t = 'هتتلغي دلوقتي، وبعدها رجّع ' + money(a) + ' ' + esc(back({ settle: settle })) + ' واكتب رقم العملية الجديد.';
      if (+x.keeps_for_rest > 0) t += ' الباقي من المدفوع لحاجات تانية في الزيارة.';
      if (+x.hold_stays > 0) t += ' كاش قبل الخدمة (' + money(x.hold_stays) + ') فاضل للخدمة الباقية.';
      return '<div class="cxr-line ' + (x.performed && !x.direct ? 'w' : 'g') + '" data-cr-line><b>' + t + '</b></div>';
    }
    function draw() {
      var x = q(), free = (data.services || []).filter(function (s) { return s.state === 'free'; }), all = free.length > 1 && free.every(function (s) { return sel.indexOf(s.order_id) >= 0; }), focus = d.activeElement && S.el.contains(d.activeElement) && d.activeElement.getAttribute('data-k');
      var h = '<section class="cxr-q"><p class="cxr-l" id="cxr-l1">هتلغي إيه؟ <i>*</i></p><div class="cxr-list" role="group" aria-labelledby="cxr-l1">' + (data.services || []).map(function (s) {
        var on = sel.indexOf(s.order_id) >= 0, can = s.state === 'free' || s.state === 'performed';
        return pick(on, 'checkbox', 'data-k="s-' + esc(s.order_id) + '" data-cr-svc="' + esc(s.order_id) + '"', esc(s.name), STATE[s.state] + (s.package && can ? ' · من باكج' : '') + (s.state === 'performed' && +s.paid > 0 ? ' · مدفوعة' : '') + (can ? '' : ' — ' + esc(s.why)), '<b class="cxr-n">' + (s.package ? 'باكج' : money(s.amount)) + '</b>', !can);
      }).join('') + ((data.services || []).length ? '' : '<p class="cxr-note">مفيش خدمة تتلغي في الزيارة دي.</p>') + '</div>' +
        (free.length > 1 ? '<button type="button" class="cxr-link" data-k="all" data-cr-all>' + (all ? 'شيل الاختيار' : 'اختار كل اللي ما اتعملش') + '</button>' : '') + '</section>';
      if (x && x.ok && +x.amount > 0) h += '<section class="cxr-q"><p class="cxr-l" id="cxr-l2">الـ' + money(x.amount) + ' تروح فين؟ <i>*</i></p><div class="cxr-list" role="radiogroup" aria-labelledby="cxr-l2">' + x.options.map(function (o) {
        return pick(settle === o.settle, 'radio', 'data-k="w-' + o.settle + '" data-cr-way="' + o.settle + '"', o.settle === 'credit' ? 'تفضل رصيد للمريض' : o.settle === 'cash' ? 'ترجع كاش' : 'ترجع بنفس طريقة الدفع (' + esc(WAY[o.settle] || '') + ')', o.ok ? '' : esc(o.why), '', !o.ok);
      }).join('') + '</div>' + (x.other_money && x.performed && ofPack() ? '<p class="cxr-note">دي فلوس المستلزمات الزيادة — بتفضل رصيد للمريض. قيمة الجلسة نفسها بترجع للباكج.</p>' : x.other_money ? '<p class="cxr-note">المبلغ مدفوع بأكتر من طريقة أو من قبل الزيارة — خليه رصيد، أو كلّم الحسابات.</p>' : '') + (settle === 'pos' ? how('cancel-refund-card-machine', 'طريقة الإلغاء من ماكينة الفيزا') : '') + '</section>';
      if (sel.length) h += '<section class="cxr-q"><p class="cxr-l" id="cxr-l3">السبب <i>*</i></p><div class="cxr-chips" role="radiogroup" aria-labelledby="cxr-l3">' + REASONS.map(function (r) { return '<button type="button" class="cxr-chip' + (reason === r[0] ? ' on' : '') + '" role="radio" aria-checked="' + (reason === r[0]) + '" data-k="r-' + r[0] + '" data-cr-reason="' + r[0] + '">' + r[1] + '</button>'; }).join('') + '</div>' +
        (reason === 'other' || (x && x.direct) ? '<label class="cxr-f"><span>' + (x && x.direct ? 'إيه الغلطة اللي بتصلّحها؟' : 'اكتب سبب الإلغاء') + ' <i>*</i></span><input class="calm-input" name="cr_reason" data-k="text" data-cr-text maxlength="300" value="' + esc(text) + '" autocomplete="off"></label>' : '') + '</section>';
      h += '<div data-cr-result aria-live="polite">' + line() + '</div><p class="cxr-err" role="alert" data-cr-err>' + esc(err) + '</p><footer class="cxr-foot">' + how('cancel-refund', 'إزاي؟') + '<span class="cxr-sp"></span><button type="button" class="calm-btn outline" data-cr-close>رجوع</button>' +
        '<button type="button" class="calm-btn danger" data-k="go" data-cr-go' + (ready() ? '' : ' disabled') + '>' + (busy === 'send' ? 'جاري التنفيذ…' : label()) + '</button></footer>';
      S.body.innerHTML = h; var f = focus && S.body.querySelector('[data-k="' + focus + '"]'); if (f) f.focus();
    }
    function ready() { var x = q(); return !busy && !!x && x.ok && sel.length > 0 && !!reason && wrote() && (+x.amount <= 0 || !!settle); }
    function changed() { token = uuid(); err = ''; }
    S.body.addEventListener('input', function (e) { if (e.target.hasAttribute('data-cr-text')) { text = e.target.value; changed(); S.body.querySelector('[data-cr-go]').disabled = !ready(); } });
    S.body.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b || b.disabled || busy === 'send' || !data) return; var v;
      if ((v = b.getAttribute('data-cr-svc'))) {
        var svc = data.services.find(function (s) { return s.order_id === v; }), on = sel.indexOf(v) >= 0;
        /* a performed service goes alone */
        sel = on ? sel.filter(function (z) { return z !== v; }) : svc.state === 'performed' ? [v] : sel.filter(function (z) { return data.services.some(function (s) { return s.order_id === z && s.state === 'free'; }); }).concat(v);
        changed(); again();
      } else if (b.hasAttribute('data-cr-all')) {
        var free = data.services.filter(function (s) { return s.state === 'free'; }).map(function (s) { return s.order_id; });
        sel = free.every(function (z) { return sel.indexOf(z) >= 0; }) ? [] : free; changed(); again();
      } else if ((v = b.getAttribute('data-cr-way'))) { settle = v; changed(); draw(); }
      else if ((v = b.getAttribute('data-cr-reason'))) { reason = v; changed(); draw(); if (v === 'other') S.body.querySelector('[data-cr-text]').focus(); }
      else if (b.hasAttribute('data-cr-go')) send();
    });
    function again() { if (sel.length) load(false); else { seq++; busy = false; data.quote = null; settle = ''; draw(); } }
    function send() {
      if (!ready()) return; var x = q(); busy = 'send'; err = ''; draw();
      rpc('submit', { visit_id: data.visit_id, order_ids: sel, settle: +x.amount > 0 ? settle : 'none', reason_code: reason, reason_text: reason === 'other' || x.direct ? text.trim() : null, expect_amount: x.amount }, token).then(function (r) {
        S.close(); refresh();
        if (r.status === 'waiting_approval') toast('الطلب اتبعت للمدير المالي');
        else if (r.status === 'awaiting_machine') { r.act = true; finish(r); }
        else toast(+r.hold_returned > 0 || (r.settle === 'cash' && +r.amount > 0) ? 'اتلغت — رجّع الكاش للمريض' : r.settle === 'credit' ? 'اتلغت، والمبلغ بقى رصيد للمريض' : 'اتلغت');
      }).catch(function (e) { busy = false; err = msg(e); if (e && e.hint === 'amount_changed') { token = uuid(); load(false); } else draw(); });
    }
    load(true);
  }

  /* the machine / the transfer was done: type its NEW number — only then is the refund booked */
  function finish(x) {
    var S = shell('رجوع الفلوس — ' + (WAY[x.settle] || '')), op = '', ref = '', keep = false, why = '', err = '', busy = false, pos = x.settle === 'pos', token = uuid();
    function ok() { return !busy && (keep ? why.trim().length >= 3 : ref.trim().length >= 4 && (!pos || !!op)); }
    function draw() {
      S.body.innerHTML = keep
        ? '<div class="cxr-line g"><b>' + money(x.amount) + ' هتبقى رصيد للمريض، ومش هترجع على ' + esc(WAY[x.settle]) + '.</b></div><label class="cxr-f"><span>سبب إنها تفضل رصيد <i>*</i></span><input class="calm-input" name="cr_keep" data-cr-why maxlength="300" value="' + esc(why) + '" autocomplete="off"></label>'
        : '<div class="cxr-line g"><b>رجّع ' + money(x.amount) + ' ' + (pos ? 'على نفس الكارت من الماكينة' : esc(back(x))) + '، واكتب الرقم الجديد هنا.</b></div>' +
          (pos ? '<section class="cxr-q"><p class="cxr-l" id="cxr-l4">عملت إيه على الماكينة؟ <i>*</i></p><div class="cxr-seg" role="radiogroup" aria-labelledby="cxr-l4">' + [['void', 'إلغاء عملية', 'نفس يوم الدفع'], ['refund', 'رد عملية', 'يوم تاني']].map(function (o) { return '<button type="button" role="radio" aria-checked="' + (op === o[0]) + '" class="' + (op === o[0] ? 'on' : '') + '" data-cr-op="' + o[0] + '"><b>' + o[1] + '</b><small>' + o[2] + '</small></button>'; }).join('') + '</div>' + (x.pay_day ? '<p class="cxr-note">اتدفعت ' + esc(when(x.pay_day)) + '</p>' : '') + how('cancel-refund-card-machine', 'طريقة الإلغاء من ماكينة الفيزا') + '</section>' : '') +
          '<label class="cxr-f"><span>' + (pos ? 'رقم العملية من الإيصال الجديد' : 'رقم التحويل') + ' <i>*</i></span><input class="calm-input" name="cr_reference" data-cr-ref inputmode="text" dir="ltr" maxlength="80" value="' + esc(ref) + '" autocomplete="off"></label>';
      S.body.innerHTML += '<p class="cxr-err" role="alert">' + esc(err) + '</p><footer class="cxr-foot"><button type="button" class="cxr-link" data-cr-keep>' + (keep ? 'لأ، هرجّعها' : 'خلّيها رصيد بدل كده') + '</button><span class="cxr-sp"></span><button type="button" class="calm-btn outline" data-cr-close>رجوع</button><button type="button" class="calm-btn primary" data-cr-done' + (ok() ? '' : ' disabled') + '>' + (busy ? 'جاري الحفظ…' : keep ? 'خلّيها رصيد' : 'تم، الفلوس رجعت') + '</button></footer>';
    }
    S.body.addEventListener('input', function (e) { if (e.target.hasAttribute('data-cr-ref')) ref = e.target.value; else if (e.target.hasAttribute('data-cr-why')) why = e.target.value; else return; S.body.querySelector('[data-cr-done]').disabled = !ok(); });
    S.body.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b || b.disabled || busy) return;
      if (b.hasAttribute('data-cr-op')) { op = b.getAttribute('data-cr-op'); err = ''; draw(); S.body.querySelector('[data-cr-op="' + op + '"]').focus(); }
      else if (b.hasAttribute('data-cr-keep')) { keep = !keep; err = ''; draw(); }
      else if (b.hasAttribute('data-cr-done')) {
        busy = true; err = ''; draw();
        rpc(keep ? 'keep_credit' : 'finish', keep ? { id: x.id, reason: why.trim() } : { id: x.id, op: pos ? op : 'transfer', reference: ref.trim() }, token).then(function () { S.close(); toast(keep ? 'المبلغ بقى رصيد للمريض' : 'اتسجّل رجوع الفلوس'); refresh(); })
          .catch(function (e2) { busy = false; err = msg(e2); draw(); });
      }
    });
    draw();
  }

  d.addEventListener('click', function (e) {
    var b = e.target.closest && e.target.closest('[data-cr-open],[data-cr-finish],[data-cr-take],[data-cr-take-no],[data-cr-take-yes]'); if (!b || b.disabled) return; e.preventDefault();
    if (!b.hasAttribute('data-cr-open') && !b.hasAttribute('data-cr-finish')) { takeTap(b); return; }
    if (b.hasAttribute('data-cr-open')) open(b.getAttribute('data-cr-open')); else { var x = item(b.getAttribute('data-cr-finish')); if (x) finish(x); }
  });
  w.SSMPDCancelRefund = { scan: scan, open: open, finish: finish };
})(window, document);
