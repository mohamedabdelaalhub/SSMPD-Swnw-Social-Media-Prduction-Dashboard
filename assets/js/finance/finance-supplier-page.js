/* «صفحة المورد» (owner 2026-12-24 «موافق، ابني صفحة المورد و«اللي علينا واللي لينا»», approved drawings): the suppliers list on top of الحسابات ← الموردين, and one page with
   everything about a supplier. Loaded with the section (finance-cash.js PAGES); what the section had stays under the list.
   Server: clinic_finance_supplier_page (20261224400000): list / page read only; save / file_add / file_remove = the supplier's new fields only.
   Every other button opens the flow that already exists, on this supplier: «سداد» and «اربطها» (SSMPDSupplierPay), «مرتجع» (SSMPDSupplierReturn), «فاتورة جديدة»
   (SSMPDInventoryDirectInvoice), an invoice and its papers (SSMPDSupplierInvoices), the review (SSMPDFinanceControls). A button the server would refuse is not drawn.
   mount(el, { data: fn → finance snapshot, only: supplier id (no list), onBack: fn }) */
(function (w, d) {
  'use strict';
  var METHOD = { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستاباي', cheque: 'شيك', outside: 'خارج الخزينة' }, BUCKET = 'payment-proofs', FEW = 6;
  var FILE = { contract: 'العقد', register: 'السجل التجاري', tax_card: 'البطاقة الضريبية', other: 'مستند تاني' }, TYPES = ['image/jpeg', 'image/png', 'image/webp', 'application/pdf'];
  var OVER = '.sinv-back,.fc-modal,.rx-sheet-back,.ec-overlay';   // the windows of the existing flows: when the last one closes, the page reads again
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney.format(v); }
  function n(v) { return '<span class="n">' + esc(v) + '</span>'; }
  function m(v) { v = Number(v) || 0; return '<span class="sp-m">' + n((v < 0 ? '−' : '') + money(Math.abs(v))) + ' <span class="calm-u">ج.م</span></span>'; }
  function bare(v) { v = Number(v) || 0; return n((v < 0 ? '−' : '') + money(Math.abs(v))); }   // inside a table whose title says ج.م
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s[2] + '/' + s[1] + '/' + s[0]; }
  function dayOf(v) { return v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }) : '—'; }
  function has(v) { return Math.round((Number(v) || 0) * 100) !== 0; }
  function sum(list, f) { return list.reduce(function (t, x) { return t + Math.round((Number(f(x)) || 0) * 100); }, 0) / 100; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }); }
  function note(e) { var t = (e && e.message) || ''; return /[\u0600-\u06FF]/.test(t) ? t : 'حصلت مشكلة. جرّب تاني.'; }
  function toast(t, k) { if (w.SSMPDToast) w.SSMPDToast.show(t, k || 'success'); }
  function rpc(fn, action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(fn, { p_action: action, p: p || {} })).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function call(action, p) { return rpc('clinic_finance_supplier_page', action, p); }
  // line icons, and the white circle of the main card
  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', truck: '<path d="M3 6h11v10H3zM14 10h4l3 3v3h-7"/><circle cx="7" cy="18" r="2"/><circle cx="17" cy="18" r="2"/>', pay: '<path d="M3 6h18v12H3z"/><circle cx="12" cy="12" r="2.5"/>', entity: '<path d="M12 3l7 3v5c0 5-3 8-7 10-4-2-7-5-7-10V6z"/>',
    find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>', filter: '<path d="M4 7h16M7 12h10M10 17h4"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function ic(k) { return '<span class="calm-cir" aria-hidden="true">' + svg(k) + '</span>'; }
  var WORD = { w: ' wait', ok: ' ok', bad: ' no', nx: ' next' };
  function tag(c, x) { return '<span class="calm-word' + (WORD[c] || '') + '">' + x + '</span>'; }
  // cls: primary = the one filled button, outline = the others, quiet = a word, go = the next step (a dark word and an arrow)
  function btn(act, text, cls, id) { return '<button type="button" class="' + (cls === 'go' ? 'calm-go' : 'calm-btn ' + (cls || 'quiet')) + '" data-sp="' + act + '"' + (id ? ' data-id="' + esc(id) + '"' : '') + '>' + text + '</button>'; }
  // «سداد من خارج الخزينة» (mig 20270103303000): the two windows, loaded when first pressed. Before the file is on the server, or while its switch is off, nothing of it shows
  function outside() { return w.SSMPDSupplierOutside ? Promise.resolve(w.SSMPDSupplierOutside) : w.SSMPDLazy.script(['assets/js/finance/finance-supplier-outside.js?v=h-000000000000']).then(function () { return w.SSMPDSupplierOutside; }); }
  function oops(what, e) { return '<section class="calm-note no" role="alert">' + ic('bad') + '<h3>ما قدرناش نفتح <em>' + what + '</em></h3><p class="sp-err">' + esc(note(e)) + '</p><div class="calm-acts">' + btn('retry', 'جرّب تاني', 'go') + '</div></section>'; }
  function row(a, s, e) { return '<div class="sp-r"><div>' + a + (s || []).filter(Boolean).map(function (x) { return '<small>' + x + '</small>'; }).join('') + '</div><div class="sp-e">' + e + '</div></div>'; }
  function head(title, how) {
    return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-sp="back" aria-label="رجوع">' + svg('back') + '</button><h2 tabindex="-1">' + title + '</h2>' + (how ? '<details class="sp-how"><summary>إزاي؟</summary><p>' + how + '</p></details>' : '') +
      '<button type="button" class="calm-icon-btn" data-sp="close" aria-label="قفل">' + svg('x') + '</button></header>';
  }
  /* a window of the one fixed look: → and ✕ (and Esc, and pressing outside) close it */
  function win(title, body, foot) {
    var h = d.createElement('div'); h.className = 'calm calm-one sp sp-win'; h.dir = 'rtl';
    h.innerHTML = '<dialog class="calm-dlg" aria-label="' + esc(title) + '"><form novalidate><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-x aria-label="رجوع">' + svg('back') + '</button><h3>' + esc(title) + '</h3><button type="button" class="calm-icon-btn" data-x aria-label="قفل">' + svg('x') + '</button></div><div class="calm-dlg-b">' + body + '</div>' + (foot ? '<div class="calm-dlg-f">' + foot + '</div>' : '') + '</form></dialog>';
    d.body.appendChild(h); var g = h.firstChild; function shut() { h.remove(); }
    g.addEventListener('close', shut); g.addEventListener('click', function (e) { if (e.target === g) shut(); }); h.querySelectorAll('[data-x]').forEach(function (b) { b.onclick = shut; });
    if (g.showModal) g.showModal(); else g.setAttribute('open', '');
    return { el: h, form: g.firstChild, shut: shut };
  }
  function search(at, ph, label, v) { return '<label class="calm-search">' + svg('find') + '<input type="search" ' + at + ' placeholder="' + ph + '" aria-label="' + label + '" value="' + esc(v || '') + '"></label>'; }
  // what a payment or a request is on: «لفاتورة 4602», «لفواتير 4602، 4655», «للرصيد الافتتاحي»
  function on(x) { return !x ? '' : x === 'الرصيد الافتتاحي' ? 'للرصيد الافتتاحي' : (x.indexOf('،') > 0 ? 'لفواتير ' : 'لفاتورة ') + '<bdi>' + esc(x) + '</bdi>'; }
  // a long list shows its first rows, the rest behind one button
  function few(rows, max) { max = max || FEW; return rows.length <= max + 1 ? rows.join('') : rows.slice(0, max).join('') + '<div data-sp-rest hidden>' + rows.slice(max).join('') + '</div>' + btn('more', 'كمان ' + n(rows.length - max), 'quiet sp-more'); }
  // o = place on a phone; fold = closed on a phone until pressed
  function box(id, o, fold, title, count, total, body) {
    var h = '<div class="calm-lh"><h3>' + title + (count != null ? ' <span class="calm-u">' + n(count) + '</span>' : '') + '</h3>' + '<span class="sp-sum">' + (total || '') + '</span>' + (fold ? '<i class="sp-chev" aria-hidden="true">⌄</i>' : '') + '</div>';
    return fold ? '<details class="calm-card sp-box" data-fold data-box="' + id + '" style="--o:' + o + '"><summary>' + h + '</summary>' + body + '</details>' : '<section class="calm-card sp-box" data-box="' + id + '" style="--o:' + o + '">' + h + body + '</section>';
  }

  /* ---------- list ---------- */
  // what to do about a supplier first: [colour, text, rank]
  function state(s) {
    if (Number(s.balance) < 0) return ['nx', 'حصّل أو اخصم من الجاي', 1];
    if (has(s.late)) return ['w', 'متأخر ' + m(s.late), 3];
    if (Number(s.can_link) > 0) return ['w', 'دفعة مش مربوطة ' + m(s.free), 2];
    if (has(s.pending_pay)) return ['w', 'سداد مستني الاعتماد ' + m(s.pending_pay), 2];
    if (has(over30(s)) && Number(s.balance) > 0) return ['w', 'ابدأ بيه', 3];
    if (!has(s.balance)) return ['mu', 'مفيش باقي', 0];
    return null;
  }
  function over30(s) { return (Number(s.a45) || 0) + (Number(s.a99) || 0); }
  function needs(s) { var t = state(s); return !!t && t[2] > 0; }
  function sorted(list) {
    return list.slice().sort(function (a, b) {
      var ao = Number(a.balance) > 0 ? over30(a) : 0, bo = Number(b.balance) > 0 ? over30(b) : 0;
      return (bo - ao) || (Number(b.balance) - Number(a.balance)) || String(a.name).localeCompare(String(b.name), 'ar');
    }).sort(function (a, b) { return group(a) - group(b); });
  }
  function group(s) { return Number(s.balance) > 0 ? 0 : needs(s) ? 1 : 2; }
  var CHIP = [['all', 'الكل', function () { return true; }], ['owe', 'علينا', function (s) { return Number(s.balance) > 0; }], ['do', 'محتاج إجراء', needs], ['ours', 'لينا عنده', function (s) { return Number(s.balance) < 0; }]];

  function mount(el, o) {
    o = o || {};
    var L = null, P = null, cur = o.only || '', chip = 'all', q = '', from = '', to = '', edit = false, folds = {}, seq = 0, over = false, ws = el.closest('.fc-workspace');
    el.classList.add('sp-host');
    function wait(t) { el.innerHTML = '<div class="calm calm-one sp" dir="rtl">' + head(t || 'الموردين') + '<p class="sp-mut" role="status">جاري التحميل…</p></div>'; }
    function fail(e) { el.innerHTML = '<div class="calm calm-one sp" dir="rtl">' + head(cur ? 'صفحة المورد' : 'الموردين') + oops(cur ? 'صفحة المورد' : 'الموردين', e) + '</div>'; }
    function setOpen(on) { if (ws) ws.classList.toggle('sp-open', !!on); }
    function load(quiet) {
      var me = ++seq, id = cur; setOpen(!!id);
      if (!quiet) wait(id ? 'صفحة المورد' : 'الموردين');
      return (id ? call('page', { supplier_id: id }) : call('list')).then(function (r) { if (me !== seq || !el.isConnected) return; if (id) { P = r; drawPage(); if (!quiet) stmt(); else stmt(true); readOutside(); } else { L = r; drawList(); } })
        .catch(function (e) { if (me === seq && el.isConnected) fail(e); });
    }
    // who paid which debt from outside the safe, and whether this person may record one
    var X = null;
    function readOutside() {
      var id = cur, me = seq; X = X && X.sup === id ? X : null;
      rpc('clinic_finance_supplier_outside', 'context', { supplier_id: id }).then(function (r) { if (me !== seq || !el.isConnected || !r || (!r.can_create && !(r.paid_by || []).length)) return; r.sup = id; var had = X && JSON.stringify(X); X = r; if (JSON.stringify(X) !== had && !edit) { drawPage(); stmt(true); } }).catch(function () { /* not on the server yet */ });
    }
    function paidBy(f) { return X && X.sup === cur ? (X.paid_by || []).filter(f) : []; }
    function byText(a) { return a.length ? 'دفعها ' + a.map(function (y) { return esc(y.name) + ' · ' + n(day(y.day)); }).join('، ') : ''; }
    function show(id) { cur = id; P = null; edit = false; from = to = ''; load(); try { w.scrollTo(0, 0); } catch (e) { /* no window scroll */ } if (w.SSMPDBackNav) w.SSMPDBackNav.repaint(); }
    function back() { if (cur && !o.only) { show(''); return; } if (o.onBack) { o.onBack(); return; } leave(); }
    function leave() { if (w.SSMPDBackNav && w.SSMPDBackNav.back()) return; var h = d.querySelector('[data-acs-go="overview"]'); if (h) h.click(); }
    if (!o.only) w.SSMPDInnerBack = { can: function () { return !!cur && el.isConnected && !!(ws && ws.classList.contains('sp-open')); }, back: back };

    function drawList() {
      var all = L.suppliers || [], need = norm(q), cnt = function (f) { return all.filter(f).length; }, old = sum(all.filter(function (s) { return Number(s.balance) > 0; }), over30);
      el.innerHTML = '<div class="calm calm-one sp" dir="rtl">' + head('الموردين', 'الترتيب: الأقدم والمحتاج إجراء الأول. دوس على المورد تفتح صفحته. «أقدم من 30 يوم» محسوبة من تاريخ الفاتورة.') +
        '<section class="calm-card sp-hero"><div class="sp-top">' + ic('truck') + '<div><small>علينا للموردين</small><div class="sp-big" data-owed>' + m(L.owed) + '</div></div></div><div class="sp-parts"><div class="sp-kv"><small>فواتير أقدم من ' + n(30) + ' يوم</small><b>' + m(old) + '</b></div>' +
        (has(L.owed_to_us) ? '<div class="sp-kv"><small>لينا عند موردين</small><b data-ours>' + m(L.owed_to_us) + '</b></div>' : '') + '</div><div class="calm-steps">' + CHIP.map(function (c) { var k = cnt(c[2]); return '<button type="button" data-chip="' + c[0] + '" aria-pressed="' + (chip === c[0]) + '"' + (k ? '' : ' class="zero"') + '><b>' + n(k) + '</b>' + c[1] + '</button>'; }).join('') + '</div></section>' +
        search('data-sp-q', 'ابحث باسم المورد أو رقم الفاتورة…', 'بحث في الموردين', q) +
        '<section class="calm-card sp-sl" data-sp-rows></section></div>';
      function rows() {
        var f = CHIP.filter(function (c) { return c[0] === chip; })[0][2];
        var list = sorted(all.filter(function (s) { return f(s) && (!need || norm(s.name + ' ' + s.refs).indexOf(need) >= 0); }));
        el.querySelector('[data-sp-rows]').innerHTML = !list.length ? '<div class="calm-empty"><b>مفيش موردين هنا</b>' + (need ? 'جرّب اسم تاني أو رقم فاتورة تاني.' : 'اختار «الكل» فوق.') + '</div>' : '<div class="sp-s hd"><span>المورد</span><span>علينا</span><span>أقدم من ' + n(30) + ' يوم</span><span>آخر سداد</span><span></span></div>' + list.map(function (s) {
          var t = state(s), ours = Number(s.balance) < 0, o30 = ours ? 0 : over30(s);
          return '<button type="button" class="sp-s" data-sup="' + esc(s.id) + '"><span class="sp-nm"><b>' + esc(s.name) + '</b>' + (t ? tag(t[0], t[1]) : '') + '</span><span class="sp-am">' + (ours ? '<small>لينا </small>' : '') + m(Math.abs(s.balance)) +
            '</span><span class="sp-ov"><span class="sp-l">أقدم من 30 يوم: </span>' + (has(o30) ? '<b>' + m(o30) + '</b>' : '—') + '</span><span class="sp-lp">' + (s.last_at ? '<span class="sp-l">آخر سداد: </span>' + m(s.last_amount) + ' <span class="sp-mut">· ' + n(dayOf(s.last_at).slice(0, 5)) + '</span>' : '<span class="sp-mut">لسه ما اتسددش</span>') +
            '</span><span class="sp-go" aria-hidden="true">‹</span></button>';
        }).join('');
        el.querySelectorAll('[data-sup]').forEach(function (b) { b.onclick = function () { show(b.getAttribute('data-sup')); }; });
      }
      el.querySelector('[data-sp-q]').oninput = function () { q = this.value; need = norm(q); rows(); };
      el.querySelectorAll('[data-chip]').forEach(function (b) { b.onclick = function () { chip = b.getAttribute('data-chip'); el.querySelectorAll('[data-chip]').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); }); rows(); }; });
      rows(); wire();
    }

    /* ---------- one supplier ---------- */
    // asset / expense = a device or a maintenance invoice «آجل على المورد» (mig 20261224480000): a name, no store document behind it
    function invoiceName(x) { return x.kind === 'opening' ? '<b>رصيد افتتاحي</b>' : x.kind !== 'invoice' ? '<b><bdi>' + esc(x.reference) + '</bdi></b>' : '<button type="button" class="sp-link" data-sp="invoice" data-id="' + esc(x.id) + '"><b>فاتورة ' + n(x.reference) + '</b></button>'; }
    function openRow(x) {
      var late = x.due && Number(x.late) > 0;
      return row(invoiceName(x) + ' ' + (late ? tag('w', 'متأخرة ' + n(x.late) + ' يوم') : '') + ' ' + tag(!late && x.age > 30 ? 'w' : 'mu', 'عمرها ' + n(x.age) + ' يوم'),
        [n(day(x.day)) + ' · قيمتها ' + m(x.total) + (has(x.returns) ? ' · مرتجع ' + m(x.returns) : '') + (has(x.paid) ? ' · اتسدد ' + m(x.paid) : ''), has(x.reserved) ? 'محجوز لطلب مستني ' + m(x.reserved) : '',
          'الاستحقاق: ' + (x.due ? n(day(x.due)) : 'مش متسجل')], '<small>الباقي</small><b' + (late ? ' class="calm-amt late"' : '') + '>' + m(x.left) + '</b>');
    }
    function settledRow(x) {
      return row(invoiceName(x), [x.platforms ? 'اتسددت من حساب المنصات · ' + n(dayOf(x.at)) : x.at ? 'اتسددت ' + n(dayOf(x.at)) + ' · ' + esc(METHOD[x.method] || 'سداد قديم') + (x.no ? ' · ' + n(x.no) : '') + (x.payments > 1 ? ' · على ' + n(x.payments) + ' دفعات' : '') : 'اترجعت كلها', byText(paidBy(function (y) { return y.status === 'approved' && y.debts.indexOf(x.id) >= 0; }))], '<b>' + m(Number(x.total) - Number(x.returns)) + '</b>' + tag('ok', x.at ? 'متسددة' : 'مرتجعة'));
    }
    function freeRow(x) {
      return '<div class="sp-r"><div>' + tag('w', x.can_link ? 'دفعة مش مربوطة بفاتورة' : 'باقي دفعة مش مربوط بفاتورة') + '<small>' + n(dayOf(x.at)) + ' · ' + esc(METHOD[x.method] || x.label) + (x.can_link ? '' : ' · أصلها ' + m(x.full)) + '</small></div><div class="sp-e"><b>' + m(x.amount) + '</b>' +
        (x.can_link && P.can_create ? btn('link', 'اربطها', 'go', x.kind + ':' + x.id) : '') + '</div></div>';
    }
    function payRow(x) {
      return row('<b>' + (x.cheque ? 'شيك ' + n(x.cheque) : esc(METHOD[x.method] || 'سداد قديم')) + '</b>' + (x.bounced ? ' ' + tag('bad', 'ارتد') : ''), [n(dayOf(x.at)) + (x.no ? ' · إذن <button type="button" class="sp-link" data-sp="voucher" data-id="' + esc(x.id) + '">' + n(x.no) + '</button>' : '') + ' · ' + on(x.for), byText(paidBy(function (y) { return y.id === x.id; })),
        Number(x.wht) > 0 ? 'منها ضريبة منبع ' + m(x.wht) : ''], '<b>' + m(x.amount) + '</b>');
    }
    var REQ = { supplier_payment: 'طلب سداد', supplier_refund: 'طلب تحصيل من المورد', supplier_return: 'طلب مرتجع', supplier_opening: 'طلب رصيد افتتاحي', drawer: 'طلب صرف من الدرج' };
    function reqRow(x) {
      var waits = x.status !== 'rejected', can = waits && P.can_review && !x.mine && (x.kind === 'supplier_payment' || x.kind === 'supplier_refund' || x.kind === 'supplier_return');
      return row('<b>' + (REQ[x.kind] || 'طلب') + ' ' + m(x.amount) + '</b>', [n(dayOf(x.at)) + (x.for ? ' · ' + (x.kind === 'supplier_return' ? 'من فاتورة ' + n(x.for) : on(x.for)) : ''), x.status === 'rejected' ? '<span class="sp-red">السبب: ' + esc(x.reason || 'مش مكتوب') + '</span>' : ''],
        tag(waits ? 'w' : 'bad', x.status === 'approved' ? 'معتمد ولسه ما اتصرفش' : waits ? 'مستني الاعتماد' : 'مرفوض') + (can ? '<div class="sp-more">' + btn('review', 'راجعه', 'go', (x.batch ? 'batch' : 'one') + ':' + x.id) + '</div>' : ''));
    }
    function itemRow(x) {
      var a = Number(x.price), b = x.before == null ? null : Number(x.before), pc = b ? Math.round((a - b) / b * 1000) / 10 : 0, f = function (v) { return '<span class="sp-m">' + n(w.SSMPDMoney.format(v, { fixed: true })) + ' <span class="calm-u">ج.م</span></span>'; };
      return row('<b>' + esc(x.name) + ' · ' + esc(x.unit || '') + '</b>', [n(day(x.day)) + ' · ' + (b == null ? 'أول مرة' : 'كان ' + f(b))], '<b>' + f(a) + '</b>' + (b == null ? '' : a > b ? tag('w', 'زاد' + (pc ? ' ' + n(pc + '%') : '')) : a < b ? tag('ok', 'قل' + (pc ? ' ' + n(Math.abs(pc) + '%') : '')) : tag('mu', 'زي ما هو')));
    }
    function dataBox() {
      var s = P.supplier, k = s.bank || {};
      if (edit) return box('data', 10, true, 'البيانات', null, '', '<form class="sp-form" data-sp-form><label>مهلة السداد (يوم)<input class="calm-input" name="credit_days" inputmode="numeric" maxlength="3" value="' + esc(s.credit_days == null ? '' : s.credit_days) + '" placeholder="فاضية = مفيش ميعاد"></label>' +
        '<label>العنوان<input class="calm-input" name="address" maxlength="300" value="' + esc(s.address) + '"></label><label>البنك<input class="calm-input" name="bank_name" maxlength="120" value="' + esc(k.name) + '"></label><label>اسم صاحب الحساب<input class="calm-input" name="bank_holder" maxlength="160" value="' + esc(k.holder) + '"></label>' +
        '<label>رقم الحساب أو IBAN<input class="calm-input" name="bank_account" maxlength="60" dir="ltr" autocomplete="off" value="' + esc(k.account) + '"></label><p class="sp-err" data-sp-err role="alert"></p><div class="sp-btns"><button type="submit" class="calm-btn primary">احفظ</button>' + btn('edit-off', 'إلغاء', 'outline') + '</div></form>');
      var v = function (x, ltr) { return x ? '<b>' + (ltr ? n(x) : esc(x)) + '</b>' : '<span class="sp-mut">مش متسجل</span>'; }, line = function (l, x) { return row('<b>' + l + '</b>', [], x); };
      return box('data', 10, true, 'البيانات', null, P.can_create ? btn('edit', 'تعديل', 'go') : '', line('التليفون', v(s.phone, 1)) + line('الرقم الضريبي', v(s.tax_no, 1)) + line('مهلة السداد', s.credit_days == null ? v('') : '<b>' + n(s.credit_days) + ' يوم</b>') + line('العنوان', v(s.address)) +
        (s.can_bank ? row('<b>حساب البنك</b>', [k.name ? esc(k.name) + (k.holder ? ' · ' + esc(k.holder) : '') : ''], v(k.account, 1)) : ''));
    }
    function docsBox() {
      var mine = {}, others = [], withDoc = [], without = [];
      (P.files || []).forEach(function (f) { if (f.receipt_id) (mine[f.receipt_id] = mine[f.receipt_id] || []).push(f); else others.push(f); });
      (P.invoice_docs || []).forEach(function (i) { ((i.url || mine[i.id]) ? withDoc : without).push(i); });
      var one = function (i) { return (i.url ? btn('url', n(i.reference), 'quiet', i.url) : '') + (mine[i.id] || []).map(function (f) { return btn('file', n(i.reference), 'quiet', f.id) + drop(f); }).join(''); };
      function drop(f) { return P.can_create ? '<button type="button" class="sp-link" data-sp="file-drop" data-id="' + esc(f.id) + '" aria-label="شيل ' + esc(f.name) + '">شيله</button>' : ''; }
      var up = function (id, kind) { return P.can_create ? btn('upload', 'ارفع', 'go', kind + ':' + id) : ''; };
      return box('docs', 11, true, 'المستندات', withDoc.length + others.length, '',
        (withDoc.length ? row('<b>صور الفواتير</b>', [withDoc.slice(0, 6).map(function (i) { return n(i.reference); }).join(' · ') + (withDoc.length > 6 ? ' …' : '')], btn('docs-open', 'فتح', 'quiet')) + '<div class="sp-files" data-sp-docs hidden>' + withDoc.map(one).join('') + '</div>' : '') +
        few(without.map(function (i) { return row('<b>فاتورة ' + n(i.reference) + '</b>', ['من غير صورة'], up(i.id, 'invoice')); }), 3) +
        others.map(function (f) { return row('<b>' + esc(FILE[f.kind] || 'مستند') + '</b>', [esc(f.name) + ' · ' + n(dayOf(f.at))], btn('file', 'فتح', 'quiet', f.id) + ' ' + drop(f)); }).join('') +
        (P.can_create || !others.length ? row('<b>العقد والسجل التجاري</b>', [others.length ? 'ضيف مستند تاني' : 'لسه مفيش'], up('', '')) : ''));
    }
    function drawPage() {
      var s = P.supplier, ours = Number(P.balance) < 0, all = P.payments || [], live = all.filter(function (x) { return !x.bounced; }), free = P.free || [], link = free.filter(function (x) { return x.can_link; });
      el.querySelectorAll('[data-fold]').forEach(function (x) { folds[x.getAttribute('data-box')] = x.open; });
      // one filled button on the screen: the first of these, unless the data form is open with its own
      var acts = [P.can_create && s.active && ['pay', 'سداد'], P.can_invoice && ['new', 'فاتورة جديدة'], P.can_return && ['return', 'مرتجع'], X && X.sup === cur && X.can_create && s.active && Number(P.balance) > 0 && ['outside', 'سداد من خارج الخزينة']].filter(Boolean).map(function (a, i) { return btn(a[0], a[1], i || edit ? 'outline' : 'primary'); }).join('');
      el.innerHTML = '<div class="calm calm-one sp" dir="rtl" data-sp-page="' + esc(s.id) + '">' + head(esc(s.name), 'علينا دلوقتي = الباقي في الفواتير ناقص الدفعات اللي لسه مش مربوطة بفاتورة. الربط ما بيحركش فلوس.') +
        '<section class="calm-card sp-hero"><div class="sp-top">' + ic('pay') + '<div><small>' + (ours ? 'لينا عنده دلوقتي' : 'علينا دلوقتي') + '</small><div class="sp-big" data-balance>' + m(Math.abs(P.balance)) + '</div></div></div><div class="sp-parts"><div class="sp-kv"><small>فواتير مفتوحة</small><b>' + m(P.lines) + '</b></div>' +
        (has(P.free_total) ? '<div class="sp-kv"><small>ناقص دفعة مش مربوطة</small><b>' + m(P.free_total) + '</b></div>' : '') + (has(P.other) ? '<div class="sp-kv"><small>' + (Number(P.other) > 0 ? 'زائد' : 'ناقص') + ' حركات تانية</small><b data-other>' + m(Math.abs(P.other)) + '</b></div>' : '') + '</div>' +
        (acts ? '<div class="sp-acts">' + acts + '</div>' : '') + '</section>' +
        '<div class="sp-tabs">' + [['open', 'المفتوح'], ['settled', 'المتسدد'], ['pay', 'الدفعات'], ['stmt', 'الكشف'], ['data', 'البيانات']].map(function (c, i) { return '<button type="button" data-go="' + c[0] + '" aria-pressed="' + !i + '">' + c[1] + '</button>'; }).join('') + '</div>' +
        '<div class="sp-cols"><div class="sp-col">' +
        box('open', 1, false, 'الفواتير المفتوحة', P.open.length, m(P.lines), P.open.length ? few(P.open.map(openRow), 10) : '<p class="sp-mut">مفيش فواتير مفتوحة</p>') +
        (P.other_rows.length ? box('other', 1, false, 'حركات تانية', P.other_rows.length, m(P.other), few(P.other_rows.map(function (x) { return row('<b>' + esc(x.label) + '</b>', [n(day(x.day))], '<b>' + m(x.amount) + '</b>'); }))) : '') +
        box('pay', 3, false, 'الدفعات', all.length + link.length, m(sum(live, function (x) { return x.amount; }) + sum(link, function (x) { return x.full; })), free.map(freeRow).join('') + (all.length ? few(all.map(payRow)) : free.length ? '' : '<p class="sp-mut">لسه ما اتسددش حاجة</p>')) +
        box('settled', 4, false, 'الفواتير المتسددة', P.settled.length, m(sum(P.settled, function (x) { return Number(x.total) - Number(x.returns); })), P.settled.length ? few(P.settled.map(settledRow)) : '<p class="sp-mut">لسه مفيش</p>') +
        box('stmt', 9, false, 'كشف الحساب', null, btn('print', 'طباعة'), '<div data-sp-stmt><p class="sp-mut" role="status">جاري التحميل…</p></div>') + '</div><div class="sp-col">' +
        (P.requests.length ? box('req', 2, false, 'الطلبات', P.requests.length, '', few(P.requests.map(reqRow))) : '') +
        (P.returns.length ? box('ret', 5, true, 'المرتجعات', P.returns.length, m(sum(P.returns, function (x) { return x.amount; })), few(P.returns.map(function (x) { return row('<b>من فاتورة ' + n(x.for || '—') + '</b>', [n(dayOf(x.at)) + (x.no ? ' · إشعار <button type="button" class="sp-link" data-sp="note" data-id="' + esc(x.id) + '">' + n(x.no) + '</button>' : '')], '<b>' + m(x.amount) + '</b>'); }))) : '') +
        (P.cheques.length ? box('chq', 6, true, 'الشيكات', P.cheques.length, m(sum(P.cheques.filter(function (x) { return x.status === 'open'; }), function (x) { return x.amount; })), few(P.cheques.map(function (x) {
          return row('<b>شيك ' + n(x.no) + '</b>', ['يستحق ' + n(day(x.due_date)) + ' · ' + esc(x.bank)], '<b>' + m(x.amount) + '</b>' + (x.waiting ? tag('w', 'مستني الاعتماد') : x.status === 'open' ? tag('w', 'تحت الصرف') : x.status === 'cleared' ? tag('ok', 'اتصرف') : tag('bad', 'ارتد'))); }))) : '') +
        (P.notices.length ? box('wht', 7, true, 'إشعارات الخصم من المنبع', P.notices.length, m(sum(P.notices, function (x) { return x.amount; })), few(P.notices.map(function (x) { return row('<b>' + n(x.no) + '</b>', [n(dayOf(x.at)) + ' · ' + n(Number(x.rate) + '%') + ' من ' + m(x.base) + ' = ' + m(x.amount)], btn('wht', 'طباعة', 'quiet', x.id)); }))) : '') +
        (P.items.length ? box('items', 8, true, 'الأصناف وآخر سعر', P.items.length, '', few(P.items.map(itemRow))) : '') + dataBox() + docsBox() + '</div></div></div>';
      var narrow = w.innerWidth <= 860;
      el.querySelectorAll('[data-fold]').forEach(function (x) { var k = x.getAttribute('data-box'); x.open = k === 'data' && edit ? true : folds[k] != null ? folds[k] : !narrow; });
      el.querySelectorAll('[data-go]').forEach(function (b) { b.onclick = function () {
        el.querySelectorAll('[data-go]').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); });
        var t = el.querySelector('[data-box="' + b.getAttribute('data-go') + '"]'); if (t.tagName === 'DETAILS') t.open = true; if (t.scrollIntoView) t.scrollIntoView({ behavior: 'smooth', block: 'center' }); }; });
      var f = el.querySelector('[data-sp-form]'); if (f) f.onsubmit = save;
      wire();
    }
    function save(ev) {
      ev.preventDefault(); var f = ev.currentTarget, p = { supplier_id: cur, revision: P.supplier.revision }, b = f.querySelector('[type=submit]');
      ['credit_days', 'address', 'bank_name', 'bank_holder', 'bank_account'].forEach(function (k) { p[k] = f.elements[k].value.trim(); }); b.disabled = true;
      call('save', p).then(function (r) { P = r; edit = false; drawPage(); stmt(true); toast('اتحفظت بيانات المورد'); }).catch(function (e) { b.disabled = false; f.querySelector('[data-sp-err]').textContent = note(e); });
    }

    /* the statement of a period: the existing one, for this supplier */
    var S = null;
    function stmt(keep) {
      var t = P && P.today; if (!t) return Promise.resolve();
      if (!to) to = t; if (!from) { var y = +t.slice(0, 4), mo = +t.slice(5, 7) - 1; if (!mo) { mo = 12; y--; } from = y + '-' + ('0' + mo).slice(-2) + '-01'; }
      var me = seq; if (keep && S) drawStmt();
      return rpc('clinic_finance_supplier_invoices', 'statement', { supplier_id: cur, from: from, to: to }).then(function (r) { if (me !== seq || !el.isConnected) return; S = r; drawStmt(); })
        .catch(function (e) { var h = el.querySelector('[data-sp-stmt]'); if (h && me === seq) { S = null; h.innerHTML = per() + '<p class="sp-err" role="alert">' + esc(note(e)) + '</p>' + btn('stmt', 'جرّب تاني', 'go'); wirePer(h); h.querySelector('[data-sp="stmt"]').onclick = function () { stmt(); }; } });
    }
    // the period, behind one button
    function per() { return '<div class="sp-per"><button type="button" class="calm-btn outline" data-per>' + svg('filter') + '<span>المدة: ' + n(day(from)) + ' - ' + n(day(to)) + '</span></button></div>'; }
    function wirePer(h) {
      h.querySelector('[data-per]').onclick = function () {
        var W = win('مدة كشف الحساب', '<label>من<input class="calm-input" type="date" data-from value="' + esc(from) + '" max="' + esc(P.today) + '"></label><label>إلى<input class="calm-input" type="date" data-to value="' + esc(to) + '" max="' + esc(P.today) + '"></label>', '<button type="submit" class="calm-btn primary">اعرض</button><button type="button" class="calm-btn outline" data-clear>امسح</button>');
        function show2(a, b) { from = a; to = b; W.shut(); stmt(); }
        W.form.onsubmit = function (e) { e.preventDefault(); show2(W.el.querySelector('[data-from]').value || from, W.el.querySelector('[data-to]').value || to); };
        W.el.querySelector('[data-clear]').onclick = function () { show2('', ''); };
      };
    }
    function drawStmt() {
      var h = el.querySelector('[data-sp-stmt]'); if (!h || !S) return;
      h.innerHTML = per() + '<table class="sp-st" data-acs-keep><thead><tr><th>التاريخ</th><th>البيان</th><th>الحركة (ج.م)</th><th>الرصيد (ج.م)</th></tr></thead><tbody><tr><td>' + n(day(S.from).slice(0, 5)) + '</td><td>رصيد أول المدة</td><td></td><td><b>' + bare(S.opening) + '</b></td></tr>' +
        (S.rows || []).map(function (r) { var v = Number(r.debit) - Number(r.credit); return '<tr><td>' + n(day(r.day).slice(0, 5)) + '</td><td>' + esc(r.label) + '</td><td>' + n((v < 0 ? '−' : '+') + money(Math.abs(v))) + '</td><td><b>' + bare(r.balance) + '</b></td></tr>'; }).join('') + '</tbody></table>';
      wirePer(h);
    }
    function printStmt() {
      var X = w.SSMPDPrint, win; if (!S) return;
      try { win = X.blank(); } catch (e) { toast(e.message, 'error'); return; }
      var rows = (S.rows || []).map(function (r) { return '<tr><td><span class="ltr">' + X.day(r.day) + '</span></td><td class="n">' + X.esc(r.label) + '</td><td><span class="ltr">' + X.esc(r.doc || '—') + '</span></td><td>' + (Number(r.debit) ? X.money(r.debit) : '') + '</td><td>' + (Number(r.credit) ? X.money(r.credit) : '') + '</td><td>' + X.money(r.balance) + '</td></tr>'; });
      X.open(X.documentHtml('كشف حساب مورد', X.flow(X.title('كشف حساب مورد') + X.meta([['المورد', P.supplier.name], ['من', X.day(S.from), 1], ['إلى', X.day(S.to), 1]].concat(P.supplier.tax_no ? [['الرقم الضريبي', P.supplier.tax_no, 1]] : [])) +
        X.table(['التاريخ', 'البيان', 'المستند', 'له', 'عليه', 'الرصيد'], ['<tr><td><span class="ltr">' + X.day(S.from) + '</span></td><td class="n">رصيد أول المدة</td><td></td><td></td><td></td><td>' + X.money(S.opening) + '</td></tr>'].concat(rows)) +
        '<div class="box">' + X.kv('الرصيد في آخر المدة', X.money(S.closing) + ' ج.م', 'big') + X.kv('المبلغ بالحروف', X.esc(X.words(Math.abs(S.closing)))) + '</div>' + X.sig([['المحاسب', 'الاسم والتوقيع'], ['المورد', 'الاسم والتوقيع'], ['ختم المركز', '']]) +
        '<div class="note">الرصيد الموجب مستحق للمورد. طُبع من لوحة التحكم بتاريخ <span class="ltr">' + X.esc(X.stamp(new Date().toISOString())) + '</span>.</div>')), win);
    }

    /* small windows of this page: the period of the statement, pick the invoice of a return, upload a file */
    function pickReturn() {
      var list = P.open.concat(P.settled).filter(function (x) { return x.kind === 'invoice' && Number(x.total) > Number(x.returns); }).sort(function (a, b) { return String(b.day).localeCompare(String(a.day)); });
      if (list.length === 1) { w.SSMPDSupplierReturn.open(list[0].id); return; }
      var W = win('مرتجع من أنهي فاتورة؟', search('data-q', 'ابحث برقم الفاتورة…', 'بحث') + '<div class="sp-pick" data-list></div>'), h = W.el.querySelector('[data-list]');
      function rows(t) {
        h.innerHTML = list.filter(function (x) { return norm(x.reference).indexOf(norm(t)) >= 0; }).slice(0, 60).map(function (x) { return '<button type="button" data-id="' + esc(x.id) + '"><b>فاتورة ' + n(x.reference) + '</b> · ' + n(day(x.day)) + ' · ' + m(x.total) + '</button>'; }).join('') || '<p class="sp-mut">مفيش فاتورة بالرقم ده</p>';
        h.querySelectorAll('[data-id]').forEach(function (b) { b.onclick = function () { w.SSMPDSupplierReturn.open(b.getAttribute('data-id')); W.shut(); }; });
      }
      W.el.querySelector('[data-q]').oninput = function () { rows(this.value); }; rows('');
    }
    function upload(key) {
      var kind = key.split(':')[0], rc = key.split(':')[1] || '', busy = false;
      var W = win(rc ? 'صورة الفاتورة' : 'مستند المورد', (rc ? '' : '<label>نوع المستند<select class="calm-input" name="kind">' + Object.keys(FILE).map(function (k) { return '<option value="' + k + '">' + FILE[k] + '</option>'; }).join('') + '</select></label>') +
        '<label>الملف (صورة أو PDF، لحد 10 ميجا)<input class="calm-input" type="file" name="file" accept="' + TYPES.join(',') + '"></label><p class="sp-err" data-err role="alert"></p>', '<button type="submit" class="calm-btn primary">ارفع</button>'), f = W.form;
      f.onsubmit = function (ev) {
        ev.preventDefault(); if (busy) return; var file = f.elements.file.files[0], err = f.querySelector('[data-err]'), b = f.querySelector('[type=submit]'), c = w.SSMPDDb.client, me = w.SSMPDAuth && w.SSMPDAuth.currentAdmin && w.SSMPDAuth.currentAdmin.id;
        if (!file) { err.textContent = 'اختار الملف'; return; }
        if (TYPES.indexOf(file.type) < 0 || file.size > 10 * 1024 * 1024) { err.textContent = 'صورة أو PDF بس، ولحد 10 ميجا'; return; }
        busy = b.disabled = true; err.textContent = '';
        var ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf' }[file.type], path = 'suppliers/' + cur + '/' + me + '/' + w.crypto.randomUUID() + '.' + ext;
        Promise.resolve(c.storage.from(BUCKET).upload(path, file, { upsert: false, contentType: file.type })).then(function (r) { if (r && r.error) throw r.error; return call('file_add', { supplier_id: cur, kind: rc ? kind : f.elements.kind.value, receipt_id: rc || null, name: file.name, path: path }); })
          .then(function (r) { P = r; W.shut(); drawPage(); stmt(true); toast('اترفع المستند'); }).catch(function (e) { busy = b.disabled = false; err.textContent = note(e); });
      };
    }
    function openFile(id) {
      var f = (P.files || []).filter(function (x) { return x.id === id; })[0], v = w.open('', '_blank'); if (!f) return;
      Promise.resolve(w.SSMPDDb.client.storage.from(BUCKET).createSignedUrl(f.path, 120)).then(function (r) { if (r.error) throw r.error; if (v) { v.opener = null; v.location.href = r.data.signedUrl; } else w.location.assign(r.data.signedUrl); })
        .catch(function (e) { if (v) v.close(); toast(note(e), 'error'); });
    }

    function act(a, id, b) {
      var I = w.SSMPDSupplierInvoices, Y = w.SSMPDSupplierPay, k;
      if (a === 'back') back(); else if (a === 'close') { if (cur && !o.only) show(''); else if (o.onBack) o.onBack(); else leave(); }
      else if (a === 'retry') load(); else if (a === 'more') { b.previousElementSibling.hidden = false; b.remove(); }
      else if (a === 'outside') outside().then(function (O) { O.open(cur, { onDone: function () { load(true); } }); }).catch(function (e) { toast(note(e), 'error'); });
      else if (a === 'pay') Y.openPay({ supplier_id: cur }); else if (a === 'link') { k = id.split(':'); Y.link(cur, k[0], k[1]); }
      else if (a === 'new') w.SSMPDInventoryDirectInvoice.open(function () { over = true; }, { supplier_id: cur }); else if (a === 'return') pickReturn();
      else if (a === 'invoice') I.open({ invoice: id }); else if (a === 'voucher') I._print('print_voucher', { id: id }, I._html.voucher); else if (a === 'note') I._print('print_dn', { id: id }, I._html.dn);
      else if (a === 'wht') Y.printNotice(id); else if (a === 'print') printStmt();
      else if (a === 'review') { k = id.split(':'); if (k[0] === 'batch') w.SSMPDSupplierReturn.pending(); else if (paidBy(function (y) { return y.id === k[1]; }).length) outside().then(function (O) { O.review(k[1], { onDone: function () { load(true); } }); }).catch(function (e) { toast(note(e), 'error'); }); else w.SSMPDFinanceControls.act('supplier-review', k[1], o.data ? o.data() : {}, w.SSMPDFinanceCash.helpers); }
      else if (a === 'edit') { edit = true; drawPage(); stmt(true); } else if (a === 'edit-off') { edit = false; drawPage(); stmt(true); }
      else if (a === 'docs-open') { var x = el.querySelector('[data-sp-docs]'); x.hidden = !x.hidden; b.textContent = x.hidden ? 'فتح' : 'اقفل'; }
      else if (a === 'url') { if (/^https?:\/\//i.test(id)) w.open(id, '_blank', 'noopener'); } else if (a === 'file') openFile(id); else if (a === 'upload') upload(id);
      else if (a === 'file-drop') { if (w.confirm('نشيل المستند ده من صفحة المورد؟')) call('file_remove', { supplier_id: cur, id: id }).then(function (r) { P = r; drawPage(); stmt(true); }).catch(function (e) { toast(note(e), 'error'); }); }
    }
    // a button inside a summary must not open or close its box
    function wire() { el.querySelectorAll('[data-sp]').forEach(function (b) { b.onclick = function (e) { if (b.closest('summary')) e.preventDefault(); act(b.getAttribute('data-sp'), b.getAttribute('data-id'), b); }; }); }
    if (w.MutationObserver) {
      var mo = new MutationObserver(function () {
        if (!el.isConnected) { mo.disconnect(); return; }
        var on = !!d.querySelector(OVER); if (over && !on && !edit) load(true); over = on;
      }); mo.observe(d.body, { childList: true });
    }
    load();
    return { show: show, reload: function () { return load(true); } };
  }
  w.SSMPDSupplierPage = { mount: mount };
})(window, document);
