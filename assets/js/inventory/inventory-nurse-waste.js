/* «تسجيل هالك القسم»: a nurse records waste herself (staff request 63; docs/SWNW-CALM-STYLE.md). The stock goes down at once; the head nurse reviews it in «الهالك»
   (inventory-nursing-stores.js). Everything goes through public.nurse_waste (20270103100000): the stores, the shelves and the rights are decided there, and no price comes back.
   Opened from «تشغيل اليوم — التمريض» (nursing-day-ops.js), loaded on the first press: SSMPDNurseWaste.mount(el, { back: fn }). */
(function (w, d) {
  'use strict';
  if (w.SSMPDNurseWaste) return;
  var WHY = [['broken', 'تمزق أو كسر'], ['opened', 'فُتح ولم يُستخدم'], ['expired', 'انتهاء الصلاحية'], ['other', 'سبب آخر']];
  var STATUS = { 'new': ['wait', 'قيد المراجعة'], seen: ['ok', 'تمت المراجعة'], wrong: ['no', 'غير صحيح'] }, ZONE = 'Africa/Cairo', MANY = 8;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function latin(v) { return String(v || '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/٫/g, '.').trim(); }
  function norm(v) { return latin(v).toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
  function day(iso) { var p = String(iso).split('-'); return p[2] + '/' + p[1] + '/' + p[0]; }
  function when(at) {
    var f = new Intl.DateTimeFormat('en-CA', { timeZone: ZONE, year: 'numeric', month: '2-digit', day: '2-digit' }), x = f.format(new Date(at));
    return (x === f.format(new Date()) ? 'اليوم' : x === f.format(new Date(Date.now() - 864e5)) ? 'أمس' : day(x).slice(0, 5)) + ' ' + new Date(at).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: ZONE, hour: 'numeric', minute: '2-digit' });
  }
  function token() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function icon(act, k, label) { return '<button type="button" class="calm-icon-btn" data-nw="' + act + '" aria-label="' + label + '">' + svg(k) + '</button>'; }

  function mount(el, o) {
    o = o || {};
    var data = null, error = '', f, root = d.createElement('div');
    function fresh() { f = { token: token(), q: '', pick: null, lot: '', qty: '1', why: '', note: '', err: '', open: false, busy: false }; }
    function call(action, p) { var c = w.SSMPDDb && w.SSMPDDb.client; return Promise.resolve(c ? c.rpc('nurse_waste', { p_action: action, p: p || {} }) : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }); }
    function say(e, plain) { if (w.console) w.console.warn('nurse_waste', e); return /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : plain; }
    function load() {
      error = ''; if (!data) paint();
      return call('context').then(function (v) { data = v; }, function (e) { if (!data) error = say(e, 'تعذر الاتصال بالخادم. لم يتم تسجيل أي بيانات.'); }).then(paint);
    }
    function shelf() { var out = []; data.stores.forEach(function (s) { s.items.forEach(function (i) { out.push({ store: s, item: i }); }); }); return out; }
    function lotOf() { return f.pick && f.pick.item.lots.filter(function (l) { return l.id === f.lot; })[0]; }
    function left() { var l = lotOf(); return f.pick ? Number(l ? l.quantity : f.pick.item.quantity) : 0; }
    function found() { var q = norm(f.q); return shelf().filter(function (x) { return !q || norm(x.item.name).indexOf(q) >= 0; }); }
    function options() {
      if (!f.open) return '';
      var list = found();
      return list.length ? list.slice(0, MANY).map(function (x) { return '<button type="button" data-nw="pick" data-v="' + esc(x.store.id + '|' + x.item.id) + '"><b>' + esc(x.item.name) + '</b><span>متاح ' + num(x.item.quantity) + ' ' + esc(x.item.unit) + ' · ' + esc(x.store.name) + '</span></button>'; }).join('') +
        (list.length > MANY ? '<p>و' + num(list.length - MANY) + ' أصناف أخرى. اكتب جزءًا من الاسم.</p>' : '') : '<p>لا يوجد صنف بهذا الاسم له رصيد في مخازنك.</p>';
    }
    function lots() {
      var all = f.pick ? f.pick.item.lots : []; if (!all.length) return '';
      return '<label>التشغيلة<select class="calm-input" name="lot"><option value="">الأقرب انتهاءً (تلقائي)</option>' + all.map(function (l) {
        return '<option value="' + esc(l.id) + '"' + (l.id === f.lot ? ' selected' : '') + '>' + esc(l.lot || 'بدون رقم') + (l.expiry ? ' · ' + (l.expired ? 'انتهت ' : 'تنتهي ') + day(l.expiry) : '') + ' · متاح ' + num(l.quantity) + '</option>'; }).join('') + '</select></label>';
    }
    function mine() {
      return '<section class="calm-card" data-box="mine"><div class="calm-lh"><h3>الهالك المسجل <span class="calm-u">' + num(data.mine.length) + '</span></h3></div>' + (data.mine.length ? data.mine.map(function (r) {
        var s = STATUS[r.status];
        return '<div class="ns-r"><h4>' + esc(r.item) + ' <span class="calm-word ' + s[0] + '">' + s[1] + '</span></h4><span class="q">' + num(r.quantity) + ' ' + esc(r.unit) + '</span><p>' + [esc(r.reason), when(r.at), esc(r.store)].join(' · ') +
          (r.status === 'wrong' ? '<br>أُعيد إلى المخزن ' + num(r.returned) + ' ' + esc(r.unit) + ' · الرد: ' + esc(r.review_note) : '') + '</p></div>'; }).join('') : '<p class="ns-line">لا يوجد هالك مسجل.</p>') + '</section>';
    }
    function form() {
      var p = f.pick;
      return '<form class="calm-card nw-f" novalidate><div class="nw-pick"><label>الصنف<span class="calm-search">' + svg('find') + '<input name="q" type="search" autocomplete="off" placeholder="اسم الصنف التالف" value="' + esc(f.q) + '"></span></label><div class="nw-opts" data-nw-opts' + (f.open ? '' : ' hidden') + '>' + options() + '</div></div>' + lots() +
        '<div class="nw-q"><b>الكمية</b><span class="nw-st"><button type="button" data-nw="less" aria-label="تقليل">−</button><input name="qty" inputmode="decimal" autocomplete="off" aria-label="الكمية" value="' + esc(f.qty) + '"><button type="button" data-nw="plus" aria-label="زيادة">+</button></span><p data-nw-left>' + avail(p) + '</p></div>' +
        '<div class="nw-why" role="group" aria-label="السبب"><span>السبب</span><div class="ns-ch">' + WHY.map(function (x) { return '<button type="button" data-nw="why" data-v="' + x[0] + '" aria-pressed="' + (x[0] === f.why) + '">' + x[1] + '</button>'; }).join('') + '</div></div>' +
        '<label><span data-nw-note>' + noteLabel() + '</span><input class="calm-input" name="note" maxlength="250" autocomplete="off" value="' + esc(f.note) + '"></label>' +
        '<p class="ns-err" role="alert" data-nw-err>' + esc(f.err) + '</p><div class="nw-go"><button type="submit" class="calm-btn primary"' + (f.busy ? ' disabled' : '') + '>' + (f.busy ? 'جارٍ التسجيل…' : 'تسجيل الهالك') + '</button><p>تُخصم الكمية من المخزن فورًا، ثم يراجعها رئيس التمريض.</p></div></form>';
    }
    function noteLabel() { return f.why === 'other' ? 'السبب (مطلوب)' : 'ملاحظة (اختياري)'; }
    function avail(p) { return p ? 'متاح ' + num(left()) + ' ' + esc(p.item.unit) + ' في ' + esc(p.store.name) : 'يرجى اختيار الصنف أولًا.'; }
    function paint() {
      if (!root.parentNode) return;
      var body = error ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + svg('bad') + '</span><h3>تعذر فتح <em>تسجيل هالك القسم</em></h3><p>' + esc(error) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-nw="retry">إعادة المحاولة</button></div></section>'
        : !data ? '<div class="calm-card calm-empty" role="status">جارٍ التحميل…</div>'
        : (shelf().length ? form() : '<div class="calm-card calm-empty" data-empty><span class="calm-cir">' + svg('box') + '</span><b>' + (data.stores.length ? 'لا يوجد رصيد في مخازنك' : 'لا يوجد مخزن متاح لك') + '</b>' + (data.stores.length ? 'يمكن التسجيل بعد إضافة أصناف إلى المخزن.' : 'يتم تحديد مخزن القسم من الإدارة.') + '</div>') + mine();
      root.innerHTML = '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<h2 tabindex="-1">تسجيل هالك القسم</h2>' + icon('close', 'x', 'قفل') + '</header>' + body;
    }
    function put(sel, html) { var x = root.querySelector(sel); if (x) x.innerHTML = html; }
    function list(open) { f.open = open; var x = root.querySelector('[data-nw-opts]'); if (x) { x.hidden = !open; x.innerHTML = options(); } }
    function fail(t) { f.err = t; var x = root.querySelector('[data-nw-err]'); if (x) x.textContent = t; }
    function step(n) { var v = Math.max(n > 0 ? 1 : 0, (Number(latin(f.qty)) || 0) + n); if (v <= 0) v = Number(latin(f.qty)) || 1; if (f.pick && n > 0) v = Math.min(v, left()); f.qty = String(Math.round(v * 1000) / 1000); root.querySelector('[name="qty"]').value = f.qty; fail(''); }
    function save() {
      var q = Number(latin(f.qty)), bad = !f.pick ? 'يرجى اختيار الصنف من القائمة' : !(q > 0) ? 'يجب أن تكون الكمية أكبر من صفر' : Math.abs(q * 1000 - Math.round(q * 1000)) > 1e-6 ? 'الحد الأقصى 3 أرقام عشرية' : q > left() ? 'الكمية المتاحة ' + num(left()) + ' ' + f.pick.item.unit + ' فقط' : !f.why ? 'يرجى اختيار السبب' : f.why === 'other' && f.note.trim().length < 3 ? 'يرجى كتابة السبب' : '';
      if (bad || f.busy) { if (bad) fail(bad); return; }
      f.busy = true; f.err = ''; f.open = false; paint();
      // the token stays the same until it is saved: pressing again after a cut connection never takes the stock twice
      call('save', { token: f.token, store: f.pick.store.id, item: f.pick.item.id, lot: f.lot || null, quantity: q, reason: f.why, note: f.note.trim() }).then(function () {
        if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show('تم تسجيل الهالك وخصمه من المخزن', 'success');
        fresh(); return load();
      }, function (e) { f.busy = false; f.err = say(e, 'انقطع الاتصال. البيانات محفوظة في الشاشة. اضغط «تسجيل الهالك» مرة أخرى، ولن يتكرر الخصم.'); paint(); });
    }

    fresh(); root.className = 'calm calm-one ns nw'; root.dir = 'rtl'; root.setAttribute('data-nw-screen', '');
    el.innerHTML = ''; el.classList.add('ns-host'); el.appendChild(root);
    root.addEventListener('click', function (e) {
      var b = e.target.closest('[data-nw]'); if (!b) { if (f.open && !e.target.closest('.nw-pick')) list(false); return; }
      var k = b.dataset.nw, v = b.dataset.v;
      if (k === 'back' || k === 'close') { if (o.back) o.back(); }
      else if (k === 'retry') load();
      else if (f.busy) return;
      else if (k === 'pick') {
        f.pick = shelf().filter(function (x) { return x.store.id + '|' + x.item.id === v; })[0]; var ls = f.pick.item.lots;
        f.q = f.pick.item.name; f.open = false; f.err = ''; f.lot = ls.length === 1 && Number(ls[0].quantity) === Number(f.pick.item.quantity) ? ls[0].id : ''; paint();
      } else if (k === 'less') step(-1);
      else if (k === 'plus') step(1);
      else if (k === 'why') { f.why = v; fail(''); b.parentNode.querySelectorAll('button').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); }); put('[data-nw-note]', noteLabel()); }
    });
    root.addEventListener('focusin', function (e) { if (e.target.name === 'q' && !f.open) list(true); });
    root.addEventListener('keydown', function (e) { if (e.key === 'Escape' && f.open) { e.stopPropagation(); list(false); } });
    root.addEventListener('input', function (e) {
      var t = e.target; f.err = ''; put('[data-nw-err]', '');
      if (t.name === 'q') { f.q = t.value; if (f.pick) { f.pick = null; f.lot = ''; put('[data-nw-left]', avail(null)); var s = root.querySelector('[name="lot"]'); if (s) s.closest('label').remove(); } list(true); }
      else if (t.name === 'qty') { if (/[٠-٩٫]/.test(t.value)) t.value = latin(t.value); f.qty = t.value; } else if (t.name === 'note') f.note = t.value;
    });
    root.addEventListener('change', function (e) { if (e.target.name === 'lot') { f.lot = e.target.value; put('[data-nw-left]', avail(f.pick)); } });
    root.addEventListener('submit', function (e) { e.preventDefault(); save(); });
    return load();
  }
  w.SSMPDNurseWaste = { mount: mount };
})(window, document);
