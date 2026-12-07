/* «عهدة المنصات — شروق شلتوت» (owner 2026-12-07 «نفذ كل ده»; mockup docs/ui-references/mockups/platform-custody.html; server
   public.clinic_finance_platform_custody, mig 20261207100000).
   1) SSMPDPlatformShare — on the drawer's end-of-day screen («سلّم آخر الوردية» / «إنهاء الوردية» / «جرد وإغلاق الوردية»): a banner with the
      platform share of the drawer's cash («نسبة المنصات من درجك X — هتطلع لعهدة شروق، عدّ الدرج من غيرها»); hand(shift) takes it out of the
      drawer BEFORE the count (the server also does it on the end paths, so nothing is ever missed).
   2) Accounting tab 'platform-custody' «عهدة المنصات»: held per platform (received / in transit / paid / excess), «استلمت» on each
      handover in transit (the holder, or the FM / super admin in her place), «ادفع للمنصة» from the custody (كاش لمندوب / تحويل بنكي +
      reference → the existing «طلب سداد», approved by the FM or a super admin, never by her), «رجّع الزيادة للرئيسية», and the setup
      (FM / super admin: register, holder, start day). Every window has ✕ and «رجوع»; the page has «← رجوع». */
(function (w, d) {
  'use strict';
  var LABEL = { vezeeta: 'فيزيتا', clinidu: 'كلينيدو', akshef: 'اكشف', kafaret: 'كفارة وسلامتك' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function money(n) { return num(n).toLocaleString('en-US', { maximumFractionDigits: 2 }); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function today() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, function (c) { return (c ^ Math.random() * 16 >> c / 4).toString(16); }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); else if (k === 'error') w.alert(m); }
  function call(fn, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(fn, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر'); return r ? r.data : null; });
  }
  function rpc(a, p, t) { return call('clinic_finance_platform_custody', { p_action: a, p: p || {}, p_token: t || null }); }
  function pname(k) { return LABEL[k] || k; }

  /* ---------------- 1) the drawer's end-of-day banner ---------------- */
  var Share = {
    preview: function (shiftId) { return rpc('preview', shiftId ? { shift_id: shiftId } : {}); },
    hand: function (shiftId) { return rpc('hand', { shift_id: shiftId }); },
    /* fills host with the banner; resolves the preview (null when nothing is due / not configured) */
    banner: function (host, shiftId) {
      if (!host) return Promise.resolve(null);
      return Share.preview(shiftId).then(function (x) {
        if (!host.isConnected || !x || !x.configured || !(num(x.total) > 0)) { host.hidden = true; host.innerHTML = ''; return null; }
        host.hidden = false;
        host.innerHTML = '<div class="pcu-banner" data-pcu-banner><b>نسبة المنصات من درجك النهارده: <bdi dir="ltr">' + money(x.total) + '</bdi> ج</b>' +
          '<small>' + (x.lines || []).map(function (l) { return esc(l.label || pname(l.platform)) + ' ' + money(l.due); }).join(' · ') + '</small>' +
          '<span>المبلغ ده بيطلع من درجك لعهدة ' + esc(x.holder || 'شروق') + ' أوتوماتيك وما بيتحسبش عليك. حطّه في ظرف المنصات، وعدّ الدرج من غيره.</span></div>';
        return x;
      }, function () { host.hidden = true; host.innerHTML = ''; return null; });
    }
  };
  w.SSMPDPlatformShare = Share;

  /* ---------------- 2) the custody screen ---------------- */
  var prior = w.SSMPDFinanceControls; if (!prior) return;
  function win(title) {
    var old = d.querySelector('[data-pcu-win]'); if (old) old.remove();
    var m = d.createElement('div'); m.className = 'pcu-modal'; m.setAttribute('data-pcu-win', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', title);
    m.innerHTML = '<div class="pcu-box"><div class="pcu-mh"><b>' + esc(title) + '</b><button type="button" class="pcu-x" data-pcu-x aria-label="قفل">✕</button></div><div data-pcu-body></div></div>';
    d.body.appendChild(m);
    function close() { m.remove(); d.removeEventListener('keydown', key); } function key(e) { if (e.key === 'Escape') close(); }
    m.querySelector('[data-pcu-x]').onclick = close; m.addEventListener('click', function (e) { if (e.target === m) close(); }); d.addEventListener('keydown', key);
    return { el: m, body: m.querySelector('[data-pcu-body]'), close: close };
  }
  function foot(btn) { return '<p class="pcu-err" data-pcu-err hidden></p><div class="pcu-foot">' + btn + '<button type="button" class="btn ghost" data-pcu-cancel>رجوع</button></div>'; }
  function fail(W, e) { var el = W.body.querySelector('[data-pcu-err]'); el.hidden = false; el.textContent = (e && e.message) || 'حصل خطأ'; }

  function html(s) {
    var me = s.me || {}, held = s.held || [], tot = held.reduce(function (n, h) { return n + num(h.held); }, 0);
    var h = '<div class="pcu" data-pcu-ready><div class="pcu-head"><div><h3>عهدة المنصات</h3><small>' +
      (s.configured ? esc((s.custody || {}).register) + ' · مع ' + esc((s.custody || {}).holder) + ' · من ' + esc((s.custody || {}).start_date) : 'لسه ما اتحددتش') + '</small></div>' +
      '<div class="pcu-btns">' + (s.can_settings ? '<button type="button" class="btn ghost" data-pcu-settings>الإعداد</button>' : '') +
      '<button type="button" class="btn ghost" data-pcu-back aria-label="رجوع">← رجوع</button></div></div>';
    if (!s.configured) return h + '<p class="fc-empty">العهدة لسه ما اتحددتش — المدير المالي يدوس «الإعداد» ويختار الخزينة وصاحبة العهدة.</p></div>';
    if (!s.shift) h += '<p class="pcu-warn" data-pcu-noshift>مفيش وردية مفتوحة على العهدة — صاحبة العهدة تفتح وردية من «الخزائن والورديات» علشان تستلم وتدفع.</p>';
    h += '<div class="pcu-total"><small>معاها دلوقتي</small><b dir="ltr">' + money(tot) + '</b></div><div class="pcu-plats">' + held.map(function (p) {
      var canPay = me.holder && s.shift && s.shift.mine && num(p.free) > 0;
      return '<article class="pcu-plat" data-pcu-plat="' + esc(p.platform) + '"><div class="pcu-ph"><b>' + esc(p.label || pname(p.platform)) + '</b><b dir="ltr">' + money(p.held) + '</b></div>' +
        '<div class="pcu-kv"><span>اتسلّم</span><b dir="ltr">' + money(p.received) + '</b><span>في الطريق</span><b dir="ltr">' + money(p.in_transit) + '</b>' +
        '<span>اتدفع للمنصة</span><b dir="ltr">' + money(p.paid) + '</b><span>المستحق بعد «مراجعة الفترة»</span><b dir="ltr">' + money(p.due_after_audit) + '</b></div>' +
        (num(p.pending_pay) > 0 ? '<small class="pcu-note">مستني اعتماد سداد ' + money(p.pending_pay) + '</small>' : '') +
        (num(p.excess) > 0 ? '<small class="pcu-warn">زيادة ' + money(p.excess) + ' عن المحسوب (تصحيح مصدر) — ترجع للرئيسية آخر الشهر</small>' : '') +
        '<div class="pcu-acts">' + (canPay ? '<button type="button" class="btn" data-pcu-pay="' + esc(p.platform) + '">ادفع للمنصة</button>' : '') +
        (s.can_return && num(p.free) > 0 ? '<button type="button" class="btn ghost" data-pcu-return="' + esc(p.platform) + '">رجّع الزيادة للرئيسية</button>' : '') + '</div></article>';
    }).join('') + '</div>';
    var tr = s.in_transit || [];
    h += '<h4 class="pcu-h4">في الطريق لعهدتها (' + tr.length + ')</h4>' + (tr.length ? '<div class="pcu-list">' + tr.map(function (t) {
      return '<div class="pcu-row" data-pcu-row="' + esc(t.id) + '"><span><b dir="ltr">' + money(t.total) + '</b> — ' + esc(t.from || '') + ' · ' + esc(t.register || '') + ' · ' + esc(when(t.at)) +
        '<small>' + (t.lines || []).map(function (l) { return esc(pname(l.platform)) + ' ' + money(l.amount); }).join(' · ') + '</small></span>' +
        (s.can_receive ? '<button type="button" class="btn" data-pcu-receive="' + esc(t.id) + '">استلمت</button>' : '') + '</div>';
    }).join('') + '</div>' : '<p class="fc-empty">مفيش تسليمات مستنية.</p>');
    var rc = s.recent || [];
    if (rc.length) h += '<h4 class="pcu-h4">آخر الحركات</h4><div class="pcu-list">' + rc.slice(0, 30).map(function (r) {
      var t = r.kind === 'in' ? 'استلام من ' + esc(r.from || '') : r.kind === 'pay' ? 'سداد ' + esc(pname(r.platform)) + ' — ' + esc(r.reference || '') + ' (' + esc({ pending: 'مستني اعتماد', approved: 'اتعتمد', rejected: 'اترفض' }[r.status] || r.status) + ')' : 'رجوع للرئيسية — ' + esc(pname(r.platform)) + ' (' + esc({ pending: 'مستني الاستلام', approved: 'اتسلّم' }[r.status] || r.status) + ')';
      return '<div class="pcu-row"><span>' + t + '<small>' + esc(when(r.at)) + '</small></span><b dir="ltr">' + money(r.amount) + '</b></div>';
    }).join('') + '</div>';
    return h + '</div>';
  }
  function load(box) {
    return rpc('status', {}).then(function (s) { box.innerHTML = html(s || {}); wire(box, s || {}); return s; },
      function (e) { box.innerHTML = '<div class="pcu"><div class="pcu-head"><h3>عهدة المنصات</h3><button type="button" class="btn ghost" data-pcu-back aria-label="رجوع">← رجوع</button></div><p class="fc-empty">' + esc(e.message || 'تعذر التحميل') + '</p></div>';
        box.querySelector('[data-pcu-back]').onclick = function () { w.history.back(); }; });
  }
  function wire(box, s) {
    box.querySelector('[data-pcu-back]').onclick = function () { w.history.back(); };
    box.querySelectorAll('[data-pcu-receive]').forEach(function (b) { b.onclick = function () { b.disabled = true;
      rpc('receive', { id: b.getAttribute('data-pcu-receive') }).then(function () { toast('اتسجّل الاستلام ✓'); load(box); }, function (e) { b.disabled = false; toast(e.message, 'error'); }); }; });
    box.querySelectorAll('[data-pcu-pay]').forEach(function (b) { b.onclick = function () { pay(box, s, b.getAttribute('data-pcu-pay')); }; });
    box.querySelectorAll('[data-pcu-return]').forEach(function (b) { b.onclick = function () { ret(box, s, b.getAttribute('data-pcu-return')); }; });
    var st = box.querySelector('[data-pcu-settings]'); if (st) st.onclick = function () { settings(box, s); };
  }
  function row(s, k) { return (s.held || []).filter(function (h) { return h.platform === k; })[0] || {}; }
  /* «ادفع للمنصة»: the existing month-end request, from the custody shift */
  function pay(box, s, k) {
    var p = row(s, k), max = Math.min(num(p.free), num(p.due_after_audit)), W = win('سداد ' + pname(k) + ' من العهدة');
    W.body.innerHTML = '<p class="pcu-note">معاكي لـ' + esc(pname(k)) + ' <b dir="ltr">' + money(p.free) + '</b> · المستحق بعد «مراجعة الفترة» <b dir="ltr">' + money(p.due_after_audit) + '</b></p>' +
      (max <= 0 ? '<p class="pcu-warn">مفيش مستحق معتمد للمنصة دي لسه — «مراجعة الفترة» لازم تتعتمد الأول من «حسابات آخر الشهر».</p>' : '') +
      '<fieldset class="pcu-way"><legend>هتدفعي إزاي؟</legend><label><input type="radio" name="way" value="rep" checked> كاش لمندوب المنصة</label><label><input type="radio" name="way" value="bank"> تحويل بنكي لحساب المنصة</label></fieldset>' +
      '<label class="pcu-l">المبلغ (ج)<input class="pcu-in" type="number" data-pcu-amt min="0.01" step="0.01" inputmode="decimal" value="' + (max > 0 ? esc(max) : '') + '"></label>' +
      '<label class="pcu-l"><span data-pcu-ref-l>اسم المندوب ورقم إيصاله</span> <em>(إجباري)</em><input class="pcu-in" type="text" data-pcu-ref maxlength="100" placeholder="مثلاً: أحمد — إيصال 7781"></label>' +
      '<p class="pcu-note">الطلب بيروح للمدير المالي أو المالك يعتمده — إنتي مش بتعتمدي طلب إنتي عاملاه. الباقي (لو المستحق أكبر من اللي معاكي) يتدفع من الخزينة الرئيسية أو البنك.</p>' +
      foot('<button type="button" class="btn" data-pcu-send>ابعت للاعتماد</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    W.body.querySelectorAll('[name=way]').forEach(function (r) { r.onchange = function () { W.body.querySelector('[data-pcu-ref-l]').textContent = r.value === 'bank' && r.checked ? 'رقم التحويل البنكي' : 'اسم المندوب ورقم إيصاله'; }; });
    var send = W.body.querySelector('[data-pcu-send]'), tok = uuid();
    send.onclick = function () {
      var amt = num(W.body.querySelector('[data-pcu-amt]').value), ref = String(W.body.querySelector('[data-pcu-ref]').value || '').trim(), way = (W.body.querySelector('[name=way]:checked') || {}).value;
      if (!(amt > 0)) return fail(W, { message: 'اكتب المبلغ' }); if (amt > max) return fail(W, { message: 'المبلغ أكبر من ' + money(max) });
      if (ref.length < 2) return fail(W, { message: way === 'bank' ? 'اكتب رقم التحويل' : 'اكتب اسم المندوب ورقم إيصاله' });
      send.disabled = true;
      call('clinic_finance_month_end', { p_action: 'settle_request', p: { party: k, month: today(), amount: amt, method: 'cash', shift_id: s.shift.id,
        reference: (way === 'bank' ? 'تحويل بنكي من العهدة — ' : 'كاش لمندوب — ') + ref, note: 'من عهدة المنصات', token: tok } })
        .then(function () { toast('اتبعت للاعتماد ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); });
    };
  }
  /* «رجّع الزيادة للرئيسية» */
  function ret(box, s, k) {
    var p = row(s, k), W = win('رجّع زيادة ' + pname(k) + ' للخزينة الرئيسية');
    W.body.innerHTML = '<p class="pcu-note">معاكي لـ' + esc(pname(k)) + ' <b dir="ltr">' + money(p.free) + '</b>' + (num(p.excess) > 0 ? ' — منها زيادة ' + money(p.excess) + ' عن المحسوب' : '') + '</p>' +
      '<label class="pcu-l">المبلغ (ج)<input class="pcu-in" type="number" data-pcu-amt min="0.01" step="0.01" inputmode="decimal" value="' + esc(num(p.excess) > 0 ? Math.min(num(p.excess), num(p.free)) : '') + '"></label>' +
      '<label class="pcu-l">السبب <em>(إجباري)</em><input class="pcu-in" type="text" data-pcu-why maxlength="200" placeholder="مثلاً: خصم مراجعة الفترة / تصحيح مصدر"></label>' +
      '<p class="pcu-note">المبلغ بيروح للخزينة الرئيسية، واللي ماسكها يأكد الاستلام.</p>' + foot('<button type="button" class="btn" data-pcu-send>رجّع للرئيسية</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    var send = W.body.querySelector('[data-pcu-send]'), tok = uuid();
    send.onclick = function () {
      var amt = num(W.body.querySelector('[data-pcu-amt]').value), why = String(W.body.querySelector('[data-pcu-why]').value || '').trim();
      if (!(amt > 0) || amt > num(p.free)) return fail(W, { message: 'المبلغ لازم يكون أكبر من صفر ومش أكبر من ' + money(p.free) });
      if (why.length < 3) return fail(W, { message: 'اكتب السبب' });
      send.disabled = true;
      rpc('return', { platform: k, amount: amt, note: why }, tok).then(function () { toast('اتبعت للخزينة الرئيسية ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); });
    };
  }
  /* «الإعداد» (FM / super admin) */
  function settings(box, s) {
    var c = s.custody || {}, W = win('إعداد عهدة المنصات');
    /* owner 2026-12-07: no register picker — ONE separate register «عهدة المنصات»; the setup only changes who is in charge of it */
    W.body.innerHTML = '<div class="pcu-l">خزنة العهدة<p class="pcu-note" data-pcu-reg-auto>' +
        'خزنة واحدة منفصلة اسمها «عهدة المنصات» — السيستم بيعملها أول مرة، ومش بتتربط بخزنة أي موظف. تغيير المسؤول بيغيّره على نفس الخزنة (بعد ما ورديته عليها تتقفل).</p></div>' +
      '<label class="pcu-l">صاحبة العهدة<select class="pcu-in" data-pcu-holder>' + (s.people || []).map(function (a) { return '<option value="' + esc(a.id) + '"' + (a.id === c.holder_id ? ' selected' : '') + '>' + esc(a.name) + '</option>'; }).join('') + '</select></label>' +
      '<label class="pcu-l">من يوم<input class="pcu-in" type="date" data-pcu-start value="' + esc(c.start_date || today()) + '"></label>' +
      '<p class="pcu-note">من اليوم ده بس، نسبة المنصات من كاش كل درج بتطلع لعهدتها آخر يوم الدرج.</p>' + foot('<button type="button" class="btn" data-pcu-send>حفظ</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    var send = W.body.querySelector('[data-pcu-send]');
    send.onclick = function () { send.disabled = true;
      rpc('settings', { holder_id: W.body.querySelector('[data-pcu-holder]').value, start_date: W.body.querySelector('[data-pcu-start]').value })
        .then(function () { toast('اتحفظ ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); }); };
  }
  function fill() { d.querySelectorAll('[data-platform-custody]:not([data-ready])').forEach(function (b) { b.setAttribute('data-ready', ''); load(b); }); }
  function panel(tab, dd, h) { if (tab !== 'platform-custody') return prior.panel(tab, dd, h); setTimeout(fill, 0); return '<div data-platform-custody><p class="fc-empty">جاري التحميل…</p></div>'; }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel });
  w.SSMPDPlatformCustody = { load: load, html: html };
})(window, document);
