/* «مستلزمات المريض» (staff request 63, questions 158 and 1050; docs/SWNW-CALM-STYLE.md): the nurse records what she used for a patient the moment she uses it, and it reaches reception.
   Everything goes through public.nurse_supplies (20270103110000): the services, the stores, the shelf and the rights are decided there, no price comes back, and nothing leaves the stock
   or reaches the bill before reception confirms it. Opened from «تشغيل اليوم — التمريض» (nursing-day-ops.js) while the switch is on, loaded on the first press:
   SSMPDNursePatientSupplies.mount(el, { workspace, id: appointment, back: fn }) and .parked(el, { workspace, back: fn }) for head nursing and the managers. */
(function (w, d) {
  'use strict';
  if (w.SSMPDNursePatientSupplies) return;
  var KIND = { patient: 'على حساب المريض', included: 'في سعر الخدمة', no_price: '<span class="calm-word wait">بدون سعر بيع</span>' }, MANY = 8;
  var STATUS = { waiting: ['wait', 'لدى الاستقبال'], confirmed: ['ok', 'أكده الاستقبال'], added: ['ok', 'أُضيف إلى الحساب'], refused: ['no', 'لم يُضَف'], parked: ['wait', 'في انتظار سعر'], settled: ['', 'تمت المراجعة'] };
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>', ok: '<path d="M5 12.5l4.5 4.5L19 7.5"/>' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function latin(v) { return String(v || '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/٫/g, '.').trim(); }
  function norm(v) { return latin(v).toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
  function clock(at) { return new Date(at).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); }
  function date(at) { return new Date(at).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo', day: '2-digit', month: '2-digit' }); }
  function token() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function icon(act, k, label) { return '<button type="button" class="calm-icon-btn" data-np="' + act + '" aria-label="' + label + '">' + svg(k) + '</button>'; }
  function top(title, sub) { return '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<div class="ttl"><h2 tabindex="-1">' + title + '</h2>' + (sub ? '<small>' + sub + '</small>' : '') + '</div>' + icon('back', 'x', 'إغلاق') + '</header>'; }
  function trouble(text) { return '<section class="calm-note no" role="alert"><span class="calm-cir">' + svg('bad') + '</span><h3>تعذر فتح <em>المستلزمات</em></h3><p>' + esc(text) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-np="load">إعادة المحاولة</button></div></section>'; }
  function plain(e, other) { return /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : other; }
  function call(ws, action, p) { var c = w.SSMPDDb && w.SSMPDDb.client; return Promise.resolve(c ? c.rpc('nurse_supplies', { p_workspace: ws, p_action: action, p: p || {} }) : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }); }
  function host(el, name) { var r = d.createElement('div'); r.className = 'calm calm-one np'; r.dir = 'rtl'; r.setAttribute(name, ''); el.innerHTML = ''; el.appendChild(r); return r; }

  function mount(el, o) {
    o = o || {};
    var data = null, error = '', f = { order: '', store: '', q: '', open: false, rows: [], token: token(), err: '', seen: false, busy: false, fix: null, fixQty: '' }, root = host(el, 'data-np-screen');
    function order() { return data.orders.filter(function (x) { return x.id === f.order; })[0]; }
    function stores() { var x = order(); return x ? data.stores.filter(function (s) { return x.stores.indexOf(s.id) >= 0; }) : []; }
    function shelf() { var s = stores().filter(function (x) { return x.id === f.store; })[0]; return s ? s.items : []; }
    function item(id) { return shelf().filter(function (x) { return x.id === id; })[0]; }
    function kind(id) { var x = order(); return KIND[(x && x.kinds && x.kinds[id]) || 'included'] || KIND.included; }
    function settle() {
      if (!data.orders.some(function (x) { return x.id === f.order; })) f.order = data.orders.length === 1 ? data.orders[0].id : '';
      var s = stores(); if (!s.some(function (x) { return x.id === f.store; })) f.store = s[0] ? s[0].id : '';
      f.rows = f.rows.filter(function (r) { return item(r.id); });
    }
    function take(v) { data = v; error = ''; settle(); }
    function load() { error = ''; if (!data) paint(); return call(o.workspace, 'context', { appointment_id: o.id }).then(take, function (e) { if (!data) error = plain(e, 'انقطع الاتصال أو لم يستجب الخادم. لم يُسجَّل شيء.'); }).then(paint); }
    function options() {
      if (!f.open) return '';
      var q = norm(f.q), list = shelf().filter(function (x) { return (!q || norm(x.name).indexOf(q) >= 0) && !f.rows.some(function (r) { return r.id === x.id; }); });
      return list.length ? list.slice(0, MANY).map(function (x) { return '<button type="button" data-np="pick" data-v="' + esc(x.id) + '"><b>' + esc(x.name) + '</b><span>متاح ' + num(x.free) + ' ' + esc(x.unit) + '</span></button>'; }).join('') + (list.length > MANY ? '<p>و' + num(list.length - MANY) + ' أصناف أخرى. اكتب جزءًا من الاسم.</p>' : '') : '<p>لا يوجد صنف بهذا الاسم له رصيد في هذا المخزن.</p>';
    }
    function lines() {
      if (!data.lines.length) return '';
      return '<section class="calm-card" data-box="lines"><div class="calm-lh"><h3>المسجل لهذا المريض <span class="calm-u">' + num(data.lines.length) + '</span></h3></div>' + data.lines.map(function (x) {
        var s = STATUS[x.status] || ['', ''], fixing = f.fix === x.id;
        return '<div class="np-r"><h4>' + esc(x.item) + ' <span class="calm-word ' + s[0] + '">' + s[1] + '</span></h4><span class="q">' + num(x.quantity) + ' <small>' + esc(x.unit) + '</small></span><p>' + [esc(x.service), clock(x.at), x.mine ? 'سجّلته أنت' : esc(x.by)].join(' · ') + (x.note ? '<br>رد الاستقبال: ' + esc(x.note) : '') + '</p>' +
          (!x.can_undo ? '' : fixing ? '<div class="acts"><span class="np-st"><button type="button" data-np="fixless" aria-label="تقليل">−</button><input name="fix" inputmode="decimal" autocomplete="off" aria-label="الكمية بعد التصحيح" value="' + esc(f.fixQty) + '"><button type="button" data-np="fixmore" aria-label="زيادة">+</button></span><button type="button" class="calm-btn outline" data-np="fixsave">حفظ الكمية</button><button type="button" class="calm-btn quiet" data-np="fixdrop">حذف الصنف</button></div>'
            : '<div class="acts"><button type="button" class="calm-go" data-np="fix" data-v="' + esc(x.id) + '">تصحيح خطأ</button></div>') + '</div>'; }).join('') + '</section>';
    }
    function form() {
      var O = data.orders, S = stores();
      if (!data.open) return '<section class="calm-note"><span class="calm-cir">' + svg('box') + '</span><h3>لا يمكن التسجيل الآن</h3><p>' + esc(data.why || '') + '</p></section>';
      if (!O.length) return '<div class="calm-card calm-empty" data-empty><span class="calm-cir">' + svg('box') + '</span><b>لا توجد خدمات لقسمك</b>تظهر الخدمة هنا عندما يضيفها الاستقبال إلى الزيارة.</div>';
      return '<section class="calm-card" data-box="form"><div class="calm-lh"><h3>ما الذي استخدمته؟</h3><button type="button" class="calm-btn quiet" data-np="how" aria-expanded="' + !!f.how + '">شرح</button></div>' +
        (f.how ? '<p class="np-line" data-np-how>سجّل الصنف فور استخدامه. يصل إلى الاستقبال، فيراجعه ويضيفه إلى حساب المريض، ووقتها يُخصم من المخزن مرة واحدة. ما هو «في سعر الخدمة» يُخصم ولا يدفع المريض مقابله. الصنف «بدون سعر بيع» يُسجَّل، ويقرر الاستقبال ما يتم بشأنه. المستلزمات التي تسجلها مع «نفّذت» لا تُسجَّل هنا مرة أخرى.</p>' : '') +
        '<div class="np-f">' + (O.length > 1 ? '<label>الخدمة<select class="calm-input" name="order"><option value="">اختر الخدمة</option>' + O.map(function (x) { return '<option value="' + esc(x.id) + '"' + (x.id === f.order ? ' selected' : '') + '>' + esc(x.name) + '</option>'; }).join('') + '</select></label>' : '<p class="np-one">الخدمة: <b>' + esc(O[0].name) + '</b></p>') +
        (f.order ? S.length ? '<label>أُخذ من مخزن<select class="calm-input" name="store">' + S.map(function (x) { return '<option value="' + esc(x.id) + '"' + (x.id === f.store ? ' selected' : '') + '>' + esc(x.name) + '</option>'; }).join('') + '</select></label><label>الصنف<span class="calm-search">' + svg('find') + '<input name="q" type="search" autocomplete="off" placeholder="اسم المستلزم" value="' + esc(f.q) + '"></span></label>' : '<p class="np-err">لا يوجد مخزن محدد لقسم هذه الخدمة. راجع رئيس التمريض.</p>' : '') + '</div>' +
        '<div class="np-o" data-np-o' + (f.open && f.order ? '' : ' hidden') + '>' + options() + '</div>' +
        f.rows.map(function (r) { var i = item(r.id); return '<div class="np-r" data-np-row="' + esc(r.id) + '"><h4>' + esc(i.name) + '</h4><span class="np-st"><button type="button" data-np="less" data-v="' + esc(r.id) + '" aria-label="تقليل">−</button><input name="qty" data-v="' + esc(r.id) + '" inputmode="decimal" autocomplete="off" aria-label="كمية ' + esc(i.name) + '" value="' + esc(r.qty) + '"><button type="button" data-np="more" data-v="' + esc(r.id) + '" aria-label="زيادة">+</button></span><p>' + kind(r.id) + ' · متاح ' + num(i.free) + ' ' + esc(i.unit) + '</p></div>'; }).join('') + '</section>' +
        '<div class="np-go"><p class="np-err" role="alert" data-np-err>' + esc(f.err) + '</p>' + (f.seen ? '<button type="button" class="calm-btn outline" data-np="again">نعم، كمية أخرى. سجّلها</button>' : '') +
        '<button type="button" class="calm-btn primary" data-np="save"' + (f.rows.length && !f.busy ? '' : ' disabled') + '>' + (f.busy ? 'جارٍ التسجيل…' : 'تسجيل وإرسال إلى الاستقبال') + '</button><span>كل صنف يُخصم ويُحسب مرة واحدة فقط.</span></div>';
    }
    function paint() {
      var p = data && data.patient;
      root.innerHTML = top('مستلزمات المريض', p ? esc(p.name) + (p.file_no ? ' · ملف <bdi dir="ltr">' + esc(p.file_no) + '</bdi>' : '') : '') + (error ? trouble(error) : !data ? '<div class="calm-card calm-empty" role="status">جارٍ التحميل…</div>' : form() + lines());
    }
    function say(t) { f.err = t || ''; f.seen = false; }
    function qty(v) { var n = Number(latin(v)); return n > 0 && Math.abs(n * 1000 - Math.round(n * 1000)) < 1e-6 ? n : 0; }
    function save(again) {
      var bad = f.rows.filter(function (r) { return !qty(r.qty) || qty(r.qty) > Number(item(r.id).free); })[0];
      if (bad) { say(qty(bad.qty) ? 'المتاح من «' + item(bad.id).name + '» في هذا المخزن ' + num(item(bad.id).free) : 'اكتب كمية «' + item(bad.id).name + '»'); paint(); return; }
      say(''); f.busy = true; paint();
      call(o.workspace, 'save', { appointment_id: o.id, token: f.token, order_id: f.order, location_id: f.store, again: !!again, lines: f.rows.map(function (r) { return { item_id: r.id, quantity: qty(r.qty) }; }) }).then(function (v) {
        f.busy = false; f.rows = []; f.token = token(); f.q = ''; f.open = false; take(v); if (w.SSMPDToast) w.SSMPDToast.show('سُجّلت المستلزمات ووصلت إلى الاستقبال', 'success'); paint();
      }, function (e) { f.busy = false; f.err = plain(e, 'انقطع الاتصال. ما كتبته موجود، أعد المحاولة ولن يُسجَّل مرتين.'); f.seen = !!(e && e.hint === 'nurse_supplies_seen'); paint(); });
    }
    function undo(q) {
      var id = f.fix; if (q === 0) { say('اكتب الكمية الصحيحة أو احذف الصنف'); paint(); return; } if (f.busy) return; f.busy = true;
      call(o.workspace, 'undo', q ? { id: id, quantity: q } : { id: id }).then(function (v) { f.fix = null; say(''); take(v); }, function (e) { say(plain(e, 'تعذر الحفظ. أعد المحاولة.')); return call(o.workspace, 'context', { appointment_id: o.id }).then(take, function () {}); }).then(function () { f.busy = false; paint(); });
    }
    function step(id, n) { var r = f.rows.filter(function (x) { return x.id === id; })[0], v = (qty(r.qty) || 0) + n; if (v <= 0) { f.rows = f.rows.filter(function (x) { return x !== r; }); } else r.qty = num(v).replace(/,/g, ''); }
    root.addEventListener('input', function (e) {
      var t = e.target;
      if (t.name === 'q') { f.q = t.value; f.open = true; var x = root.querySelector('[data-np-o]'); x.hidden = false; x.innerHTML = options(); }
      else if (t.name === 'qty') { f.rows.filter(function (r) { return r.id === t.dataset.v; })[0].qty = t.value; } else if (t.name === 'fix') f.fixQty = t.value;
    });
    root.addEventListener('focusin', function (e) { if (e.target.name === 'q' && !f.open) { f.open = true; var x = root.querySelector('[data-np-o]'); x.hidden = false; x.innerHTML = options(); } });
    root.addEventListener('change', function (e) { var t = e.target; if (t.name === 'order') { f.order = t.value; say(''); settle(); paint(); } else if (t.name === 'store') { f.store = t.value; say(''); settle(); paint(); } });
    root.addEventListener('click', function (e) {
      var b = e.target.closest('[data-np]'); if (!b || b.disabled) return; var k = b.dataset.np, v = b.dataset.v;
      if (k === 'back') { if (o.back) o.back(); } else if (k === 'load') load(); else if (f.busy) return;
      else if (k === 'how') { f.how = !f.how; paint(); } else if (k === 'pick') { f.rows.push({ id: v, qty: '1' }); f.q = ''; f.open = false; say(''); paint(); }
      else if (k === 'less') { step(v, -1); say(''); paint(); } else if (k === 'more') { step(v, 1); say(''); paint(); }
      else if (k === 'save') save(false); else if (k === 'again') save(true);
      else if (k === 'fix') { f.fix = v; f.fixQty = num(data.lines.filter(function (x) { return x.id === v; })[0].quantity).replace(/,/g, ''); paint(); }
      else if (k === 'fixless') { f.fixQty = String(Math.max(0, (qty(f.fixQty) || 0) - 1)); paint(); } else if (k === 'fixmore') { f.fixQty = String((qty(f.fixQty) || 0) + 1); paint(); }
      else if (k === 'fixsave') undo(qty(f.fixQty)); else if (k === 'fixdrop') undo();
    });
    return load();
  }

  function parked(el, o) {
    var rows = null, error = '', on = null, note = '', err = '', root = host(el, 'data-np-parked');
    function load() { error = ''; return call(o.workspace, 'parked').then(function (v) { rows = v.rows; }, function (e) { error = plain(e, 'انقطع الاتصال أو لم يستجب الخادم.'); }).then(paint); }
    function paint() {
      root.innerHTML = top('أصناف بلا سعر', 'سجّلها التمريض لمرضى ولم تُضَف إلى حساب') + (error ? trouble(error) : !rows ? '<div class="calm-card calm-empty" role="status">جارٍ التحميل…</div>' : !rows.length ? '<div class="calm-card calm-empty" data-empty><span class="calm-cir">' + svg('ok') + '</span><b>لا توجد أصناف تنتظر سعرًا</b></div>' :
        '<section class="calm-card"><div class="calm-lh"><h3>تنتظر المراجعة <span class="calm-u">' + num(rows.length) + '</span></h3></div>' + rows.map(function (x) {
          return '<div class="np-r"><h4>' + esc(x.item) + (x.priced ? ' <span class="calm-word ok">حُدد سعره</span>' : '') + '</h4><span class="q">' + num(x.quantity) + ' <small>' + esc(x.unit) + '</small></span><p>' + [esc(x.service), 'ملف <bdi dir="ltr">' + esc(x.file_no) + '</bdi>', date(x.at) + ' ' + clock(x.at), esc(x.by), esc(x.store)].join(' · ') + '<br>لم يُخصم من المخزن.</p><div class="acts">' +
            (on === x.id ? '<label style="flex:1 1 100%">ما الذي تم؟<input class="calm-input" name="note" maxlength="250" autocomplete="off" value="' + esc(note) + '"></label><p class="np-err" role="alert">' + esc(err) + '</p><button type="button" class="calm-btn primary" data-np="settle">حفظ</button><button type="button" class="calm-btn quiet" data-np="drop">رجوع</button>' : '<button type="button" class="calm-go" data-np="open" data-v="' + esc(x.id) + '">تمت المراجعة</button>') + '</div></div>'; }).join('') + '</section>');
    }
    root.addEventListener('input', function (e) { if (e.target.name === 'note') note = e.target.value; });
    root.addEventListener('click', function (e) {
      var b = e.target.closest('[data-np]'); if (!b) return; var k = b.dataset.np;
      if (k === 'back') { if (o.back) o.back(); } else if (k === 'load') load(); else if (k === 'open') { on = b.dataset.v; note = ''; err = ''; paint(); } else if (k === 'drop') { on = null; paint(); }
      else if (k === 'settle') { b.disabled = true; call(o.workspace, 'settle', { id: on, note: note }).then(function () { on = null; return load(); }, function (x) { err = plain(x, 'تعذر الحفظ. أعد المحاولة.'); paint(); }); }
    });
    paint(); return load();
  }
  w.SSMPDNursePatientSupplies = { mount: mount, parked: parked };
})(window, document);
