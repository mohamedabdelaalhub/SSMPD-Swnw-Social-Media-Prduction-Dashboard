/* «اللي علينا واللي لينا» (owner 2026-12-24, approved drawing): the first item of «الصرف والمستحقات». Suppliers by age beside entity claims by age, the next step under each name; a supplier opens
   his page (finance-supplier-page.js), an entity opens its own. Loaded with the section (finance-cash.js PAGES).
   Server: clinic_finance_owe (20270103304000), read only. «تحصيل», «مطالبة جديدة» and a claim open the existing entity-claims window on this entity; «متابعة» the existing follow-up form. */
(function (w, d) {
  'use strict';
  var METHOD = { cash: 'نقدي', pos: 'فيزا', bank: 'تحويل بنكي', instapay: 'إنستاباي', wallet: 'محفظة' }, FEW = 8;
  var ST = { draft: ['mu', 'مسودة'], review: ['w', 'بانتظار المراجعة'], approved: ['', 'معتمدة للإرسال'], submitted: ['', 'قُدّمت'], returned: ['w', 'مرتجعة للتصحيح'] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v) { return '<span class="n">' + esc(v) + '</span>'; }
  function m(v) { v = Number(v) || 0; return '<span class="sp-m">' + n((v < 0 ? '−' : '') + w.SSMPDMoney.format(Math.abs(v))) + ' <span class="calm-u">ج.م</span></span>'; }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s[2] + '/' + s[1] + '/' + s[0]; }
  function dayOf(v) { return v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }) : '—'; }
  function has(v) { return Math.round((Number(v) || 0) * 100) > 0; }
  function sum(l, f) { return l.reduce(function (t, x) { return t + Math.round((Number(f(x)) || 0) * 100); }, 0) / 100; }
  function note(e) { var t = (e && e.message) || ''; return /[\u0600-\u06FF]/.test(t) ? t : 'حدثت مشكلة. حاول مرة أخرى.'; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }); }
  function call(a, p) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال')); return Promise.resolve(c.rpc('clinic_finance_owe', { p_action: a, p: p || {} })).then(function (r) { if (r && r.error) throw r.error; return r.data; }); }
  // line icons, and the white circle of the main card
  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', truck: '<path d="M3 6h11v10H3zM14 10h4l3 3v3h-7"/><circle cx="7" cy="18" r="2"/><circle cx="17" cy="18" r="2"/>', pay: '<path d="M3 6h18v12H3z"/><circle cx="12" cy="12" r="2.5"/>', entity: '<path d="M12 3l7 3v5c0 5-3 8-7 10-4-2-7-5-7-10V6z"/>',
    find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>', filter: '<path d="M4 7h16M7 12h10M10 17h4"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function ic(k) { return '<span class="calm-cir" aria-hidden="true">' + svg(k) + '</span>'; }
  var WORD = { w: ' wait', ok: ' ok', bad: ' no', nx: ' next' };
  function tag(c, x) { return '<span class="calm-word' + (WORD[c] || '') + '">' + x + '</span>'; }
  function btn(act, text, cls, id) { return '<button type="button" class="' + (cls === 'go' ? 'calm-go' : 'calm-btn ' + (cls || 'quiet')) + '" data-owe="' + act + '"' + (id ? ' data-id="' + esc(id) + '"' : '') + '>' + text + '</button>'; }
  function oops(what, e) { return '<section class="calm-note no" role="alert">' + ic('bad') + '<h3>تعذر فتح <em>' + what + '</em></h3><p class="sp-err">' + esc(note(e)) + '</p><div class="calm-acts">' + btn('retry', 'حاول مرة أخرى', 'go') + '</div></section>'; }
  function row(a, s, e) { return '<div class="sp-r"><div>' + a + (s || []).filter(Boolean).map(function (x) { return '<small>' + x + '</small>'; }).join('') + '</div><div class="sp-e">' + e + '</div></div>'; }
  function few(l, max) { max = max || FEW; return l.length <= max + 1 ? l.join('') : l.slice(0, max).join('') + '<div data-owe-rest hidden>' + l.slice(max).join('') + '</div>' + btn('more', 'عرض ' + n(l.length - max) + ' أخرى', 'quiet sp-more'); }
  function head(t, how) { return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-owe="back" aria-label="رجوع">' + svg('back') + '</button><h2>' + t + '</h2>' + (how ? '<details class="sp-how"><summary>شرح</summary><p>' + how + '</p></details>' : '') + '<button type="button" class="calm-icon-btn" data-owe="close" aria-label="إغلاق">' + svg('x') + '</button></header>'; }
  function ages(a, b, c) { return '<div class="sp-ages">' + [['0-30', a], ['31-45', b], ['', c]].map(function (x) { return '<div><small>' + (x[0] ? n(x[0]) : 'فوق ' + n(45)) + ' يوم</small><b>' + m(x[1]) + '</b></div>'; }).join('') + '</div>'; }
  // one line of ages under a name, the empty ones left out
  function old(g) { return ['<bdi>0-30</bdi>', '<bdi>31-45</bdi>', 'فوق 45'].map(function (t, i) { return has(g[i]) ? t + ' يوم ' + m(g[i]) : ''; }).filter(Boolean).join(' · '); }
  function item(kind, id, name, t, next, amount, g) { return '<button type="button" class="sp-en" data-' + kind + '="' + esc(id) + '"><span><b>' + esc(name) + '</b> ' + t + '<span class="sp-nx' + (/^لا يوجد|^بانتظار الرد|^موعد السداد|^مسجّلة/.test(next) ? '' : ' go') + '">' + next + '</span><span class="sp-old">' + old(g) + '</span></span><span class="sp-am">' + m(amount) + '</span></button>'; }

  /* a window of the one fixed look: → and ✕ (and Esc, and pressing outside) close it */
  function win(title, body, foot) {
    var h = d.createElement('div'); h.className = 'calm calm-one sp sp-win'; h.dir = 'rtl';
    h.innerHTML = '<dialog class="calm-dlg" aria-label="' + esc(title) + '"><form novalidate><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-x aria-label="رجوع">' + svg('back') + '</button><h3>' + esc(title) + '</h3><button type="button" class="calm-icon-btn" data-x aria-label="إغلاق">' + svg('x') + '</button></div><div class="calm-dlg-b">' + body + '</div>' + (foot ? '<div class="calm-dlg-f">' + foot + '</div>' : '') + '</form></dialog>';
    d.body.appendChild(h); var g = h.firstChild; function shut() { h.remove(); }
    g.addEventListener('close', shut); g.addEventListener('click', function (e) { if (e.target === g) shut(); }); h.querySelectorAll('[data-x]').forEach(function (b) { b.onclick = shut; });
    if (g.showModal) g.showModal(); else g.setAttribute('open', '');
    return { el: h, form: g.firstChild, shut: shut };
  }
  function search(at, ph, label, v) { return '<label class="calm-search">' + svg('find') + '<input type="search" ' + at + ' placeholder="' + ph + '" aria-label="' + label + '" value="' + esc(v || '') + '"></label>'; }
  // the next step for a supplier / for an entity
  function supNext(s) {
    if (has(s.late)) return ['w', 'متأخر', 'سدّد المتأخر أولًا ' + m(s.late)];
    if (Number(s.can_link) > 0) return ['', '', 'اربط دفعة ' + m(s.free)];
    if (has(s.pending_pay)) return ['', '', 'اعتمد طلب سداد ' + m(s.pending_pay)];
    if (has(s.a45) || has(s.a99)) return ['', '', 'سدّد الأقدم أولًا'];
    return ['', '', 'لا يوجد ما يستدعي الاستعجال'];
  }
  function entNext(e) {
    if (!e.linked) return ['w', 'تحتاج إلى ربطها بجهة', 'مسجّلة بالاسم فقط منذ ' + n(e.wait_oldest != null ? e.wait_oldest : e.oldest) + ' يوم'];
    if (has(e.late)) return ['w', 'متأخرة', 'تواصل معهم: تأخر السداد ' + n(e.late_days) + ' يوم'];
    if (has(e.returned)) return ['w', 'مرتجعة للتصحيح', 'صحّحها وأعد إرسالها'];
    if (has(e.approved)) return ['', 'معتمدة للإرسال', 'أرسلها إلى الجهة'];
    if (has(e.review)) return ['w', 'بانتظار المراجعة', 'راجع المطالبة'];
    if (has(e.draft)) return ['mu', 'مسودة', 'أكملها وأرسلها للمراجعة'];
    if (has(e.loose)) return ['mu', 'دون مطالبة', 'أنشئ مطالبة'];
    return ['', 'قُدّمت', e.next_due ? 'موعد السداد ' + n(day(e.next_due)) : 'بانتظار الرد'];
  }

  function mount(el, o) {
    o = o || {};
    var V = null, E = null, key = '', sup = '', seq = 0, over = false, ws = el.closest('.fc-workspace'); el.classList.add('sp-host');
    if (ws) ws.classList.add('sp-open');   // the section is this screen only
    function shell(title, body) { el.innerHTML = '<div class="calm calm-one sp" dir="rtl">' + head(title) + body + '</div>'; wire(); }
    function load(quiet) {
      if (sup) return Promise.resolve(); var me = ++seq, k = key;
      if (!quiet) shell(k ? 'صفحة الجهة' : 'اللي علينا واللي لينا', '<p class="sp-mut" role="status">جارٍ التحميل…</p>');
      return (k ? call('entity', { key: k }) : call('overview')).then(function (r) { if (me !== seq || !el.isConnected) return; if (k) { E = r; drawEntity(); } else { V = r; draw(); } })
        .catch(function (e) { if (me === seq && el.isConnected) shell('اللي علينا واللي لينا', oops(k ? 'صفحة الجهة' : 'اللي علينا واللي لينا', e)); });
    }
    function top() { try { w.scrollTo(0, 0); } catch (e) { /* no window scroll */ } if (w.SSMPDBackNav) w.SSMPDBackNav.repaint(); }
    function showSup(id) { sup = id; seq++; el.innerHTML = ''; var h = d.createElement('div'); el.appendChild(h); w.SSMPDSupplierPage.mount(h, { data: o.data, only: id, onBack: function () { back(); } }); top(); }
    function showEnt(k) { key = k; E = null; load(); top(); }
    function back() { if (sup || key) { sup = key = ''; load(); top(); return; } leave(); }
    function leave() { if (w.SSMPDBackNav && w.SSMPDBackNav.back()) return; var h = d.querySelector('[data-acs-go="overview"]'); if (h) h.click(); }
    w.SSMPDInnerBack = { can: function () { return !!(sup || key) && el.isConnected; }, back: back };

    function draw() {
      var pos = V.suppliers.filter(function (s) { return Number(s.balance) > 0 || (Number(s.balance) === 0 && (has(s.lines) || has(s.free))); }), t = function (k) { return sum(pos, function (s) { return s[k]; }); }, free = t('free'), other = t('other'), ours = V.suppliers.filter(function (s) { return Number(s.balance) < 0; });
      var ent = V.entities, g = function (k) { return sum(ent, function (e) { return e[k]; }); }, wait = g('wait'), old = ent.reduce(function (a, e) { return Math.max(a, Number(e.wait_oldest) || 0); }, 0), desk = V.desk || [];
      pos = pos.slice().sort(function (a, b) { return Number(b.balance) - Number(a.balance); });
      var left = !V.suppliers_seen ? '' : '<section class="calm-card sp-box sp-first" data-side="owe"><div class="sp-top">' + ic('truck') + '<div><small>علينا للموردين</small><div class="sp-big" data-owed>' + m(V.owed) + '</div></div></div>' + ages(t('a30'), t('a45'), t('a99')) +
        (free ? '<div class="sp-r"><div>' + tag('w', 'دفعات غير مرتبطة بفواتير') + '<small>مخصومة من الإجمالي</small></div><div class="sp-e"><b data-free>' + m(-free) + '</b></div></div>' : '') +
        (other ? '<div class="sp-r"><div><b>حركات أخرى على الموردين</b><small>تفاصيلها في صفحة كل مورد</small></div><div class="sp-e"><b data-other>' + m(other) + '</b></div></div>' : '') +
        (pos.length ? few(pos.map(function (s) { var x = supNext(s); return item('sup', s.id, s.name, x[1] ? tag(x[0], x[1]) : '', x[2], s.balance, [s.a30, s.a45, s.a99]); })) : '<p class="sp-mut">لا توجد مستحقات للموردين</p>') +
        (V.platforms || []).map(function (p) { return row('<b>' + esc(p.name) + '</b>', ['منصة حجز، لا تدخل في الإجمالي'], '<b data-platform>' + m(p.balance) + '</b>'); }).join('') + '</section>';
      var right = '<section class="calm-card sp-box" data-side="ours"><div class="sp-top">' + ic('entity') + '<div><small>لينا عند الجهات</small><div class="sp-tot" data-claims>' + m(V.claims) + '</div></div></div>' + (V.own_only ? '<p class="sp-sub">المطالبات التي سجّلتها أنت فقط</p>' : '') +
        ages(g('a30'), g('a45'), g('a99')) + (wait ? '<div class="sp-wait" data-wait><div><b>لم تُقدَّم بعد</b><b>' + m(wait) + '</b></div><small>من يوم الخدمة: ' + [['0-30', g('w30')], ['31-45', g('w45')], ['فوق 45', g('w99')]].filter(function (x) { return x[1]; }).map(function (x) { return '<bdi>' + x[0] + '</bdi> يوم ' + m(x[1]); }).join(' · ') + '</small><small>أقدمها منذ ' + n(old) + ' يوم</small></div>' : '') +
        (ent.length ? few(ent.map(function (e) { var x = entNext(e); return item('ent', e.key, e.name, tag(x[0], x[1]), x[2], e.total, [Number(e.a30) + Number(e.w30), Number(e.a45) + Number(e.w45), Number(e.a99) + Number(e.w99)]); })) : '<p class="sp-mut">لا توجد مطالبات مفتوحة</p>') +
        (desk.length ? '<details class="sp-desk"><summary>' + row('<b>في الاستقبال، لم تدخل المطالبات بعد</b>', ['لا تدخل في الإجمالي · اضغط لعرض الجهات'], '<b data-desk>' + m(sum(desk, function (x) { return x.amount; })) + '</b>') + '</summary>' + desk.map(function (x) { return row('<button type="button" class="sp-link" data-ent="' + esc(x.key) + '"><b>' + esc(x.name) + '</b></button>', [n(x.count) + ' فاتورة · أقدمها منذ ' + n(x.oldest) + ' يوم'], '<b>' + m(x.amount) + '</b>'); }).join('') + '</details>' : '') +
        (has(V.gone) ? row('<b>على مطالبات ملغية</b>', ['ما زالت محسوبة في شاشة التأمين، لا تدخل في الإجمالي'], '<b data-gone>' + m(V.gone) + '</b>') : '') +
        (ours.length ? row('<b>لينا عند موردين</b>', [ours.map(function (s) { return '<button type="button" class="sp-link" data-sup="' + esc(s.id) + '">' + esc(s.name) + '</button>'; }).join('، ') + '، لا تدخل في الإجمالي'], '<b data-ours>' + m(V.owed_to_us) + '</b>') : '') + '</section>';
      var away = (V.elsewhere || []).length ? '<p class="sp-mut" data-elsewhere>هذه الشاشة لفرع واحد. توجد مستحقات مفتوحة في: ' + V.elsewhere.map(esc).join('، ') + '. اختر الفرع من أعلى الصفحة لعرضها.</p>' : '';
      el.innerHTML = '<div class="calm calm-one sp" dir="rtl">' + head('اللي علينا واللي لينا', 'عمر فاتورة المورد من تاريخها. عمر المطالبة من يوم تقديمها، وما لم يُقدَّم من يوم الخدمة. اضغط على أي اسم لفتح صفحته.') + '<div class="sp-two">' + left + right + '</div>' + away + '</div>';
      wire();
    }

    function drawEntity() {
      var L = E.loose, open = E.batches.filter(function (b) { return has(b.left); }), done = E.batches.filter(function (b) { return !has(b.left); });
      // one filled button on the screen: the first of these
      var acts = (E.can_create ? [E.targets.length && ['collect', 'تحصيل'], E.linked && ['new', 'مطالبة جديدة'], E.targets.length && ['follow', 'متابعة']] : []).filter(Boolean).map(function (a, i) { return btn(a[0], a[1], i ? 'outline' : 'primary'); }).join('');
      function claim(b) {
        var s = ST[b.status] || ['', b.status], late = Number(b.late) > 0, z = !has(b.left);
        return row('<button type="button" class="sp-link" data-owe="batch" data-id="' + esc(b.id) + '"><b>مطالبة ' + n(b.reference) + '</b></button> ' + (z ? tag('ok', 'حُصّلت') : late ? tag('w', 'متأخرة ' + n(b.late) + ' يوم') : tag(s[0], s[1])),
          ['من ' + n(day(b.from).slice(0, 5)) + ' إلى ' + n(day(b.to).slice(0, 5)) + ' · ' + (b.submitted ? 'قُدّمت ' + n(day(b.submitted)) + (z ? '' : ' · عمرها ' + n(b.age) + ' يوم') : 'لم تُقدَّم بعد · أقدم خدمة منذ ' + n(b.age) + ' يوم') + (b.due_date && !late && !z ? ' · موعدها ' + n(day(b.due_date)) : ''),
            'قيمتها ' + m(b.claimed) + (has(b.collected) ? ' · حُصّل ' + m(b.collected) : '') + (has(b.cut) ? ' · خُصم ' + m(b.cut) : '')], '<b' + (late && !z ? ' class="calm-amt late"' : '') + '>' + m(b.left) + '</b>');
      }
      var loose = L.count ? (E.linked ? row('<b>فواتير دون مطالبة</b> ' + tag('mu', n(L.count) + ' فاتورة'), ['لم تُقدَّم بعد · من ' + n(day(L.from))], '<b>' + m(L.amount) + '</b>' + (E.can_create ? btn('new', 'أنشئ مطالبة', 'go') : ''))
        : few(L.rows.map(function (x) { return row('<b>' + n(x.reference) + '</b>', [n(day(x.day)) + ' · عمرها ' + n(x.age) + ' يوم' + (has(x.collected) ? ' · حُصّل ' + m(x.collected) : '')], '<b>' + m(x.left) + '</b>'); }))) : '';
      el.innerHTML = '<div class="calm calm-one sp" dir="rtl" data-owe-page="' + esc(E.key) + '">' + head(esc(E.name)) + (E.linked ? '' : '') +
        '<section class="calm-card sp-hero"><div class="sp-top">' + ic('entity') + '<div><small>المستحق لدينا عندهم</small><div class="sp-big" data-total>' + m(E.total) + '</div></div></div>' + (has(E.late) || !E.linked ? '<div class="sp-parts">' + (has(E.late) ? '<div class="sp-kv"><small>تجاوز الموعد</small><b class="calm-amt late" data-late>' + m(E.late) + '</b></div>' : '') +
        (E.linked ? '' : '<div><span class="calm-word wait">تحتاج إلى ربطها بجهة</span><small class="sp-mut" style="display:block">هذا الاسم مكتوب يدويًا في مطالبات قديمة.</small></div>') + '</div>' : '') + (acts ? '<div class="sp-acts">' + acts + '</div>' : '') + '</section>' + (E.own_only ? '<p class="sp-mut" style="margin:0">المطالبات التي سجّلتها أنت فقط</p>' : '') +
        '<div class="sp-two"><section class="calm-card sp-box"><div class="calm-lh"><h3>المطالبات</h3></div>' + (open.map(claim).join('') + loose || '<p class="sp-mut">لا توجد مطالبات مفتوحة</p>') + (has(E.desk.amount) ? row('<b>في الاستقبال، لم تدخل المطالبات بعد</b>', [n(E.desk.count) + ' فاتورة · لا تدخل في الإجمالي'], '<b>' + m(E.desk.amount) + '</b>') : '') + few(done.map(claim), 3) + '</section>' +
        '<section class="calm-card sp-box"><div class="calm-lh"><h3>المحصّل والمخصوم</h3></div>' + (few(E.money.map(function (x) { return row('<b>' + esc(METHOD[x.method] || 'تحصيل') + '</b>', [n(dayOf(x.at)) + ' · من ' + n(x['for']) + ' · ' + n(x.reference)], '<b>' + m(x.amount) + '</b>'); })) +
          few(E.cuts.map(function (x) { return row('<b>خصم من الجهة</b> ' + (x.waiting ? tag('w', 'بانتظار الاعتماد') : ''), [n(dayOf(x.at)) + ' · السبب: ' + esc(x.reason)], '<b>' + m(x.amount) + '</b>'); })) || '<p class="sp-mut">لا يوجد بعد</p>') +
          (E.followup ? row('<b>آخر متابعة</b>', [n(dayOf(E.followup.at)) + ' · ' + esc(E.followup.note)], E.followup.next_date ? '<small>القادمة</small><b>' + n(day(E.followup.next_date).slice(0, 5)) + '</b>' : '') : '') + '</section></div></div>';
      wire();
    }

    // one of the entity's open claims, searched by typing; a single one needs no question
    function pick(title, list, done) {
      if (list.length === 1) { done(list[0]); return; }
      var W = win(title, search('data-q', 'ابحث بالرقم…', 'بحث') + '<div class="sp-pick" data-list></div>'), b = W.el, shut = W.shut;
      function rows(t) { var h = b.querySelector('[data-list]'), l = list.filter(function (x) { return norm(x.label).indexOf(norm(t)) >= 0; }); h.innerHTML = l.slice(0, 60).map(function (x) { return '<button type="button" data-id="' + esc(x.id) + '"><b>' + n(x.label) + '</b> · ' + m(x.left) + '</button>'; }).join('') || '<p class="sp-mut">لا توجد مطالبة بهذا الرقم</p>'; h.querySelectorAll('[data-id]').forEach(function (z) { z.onclick = function () { var x = list.filter(function (y) { return y.id === z.getAttribute('data-id'); })[0]; done(x); shut(); }; }); }
      b.querySelector('[data-q]').oninput = function () { rows(this.value); }; rows('');
    }
    function act(a, id, b) {
      var C = w.SSMPDEntityClaims;
      if (a === 'back') back(); else if (a === 'close') { if (key) back(); else leave(); } else if (a === 'retry') load(); else if (a === 'more') { b.previousElementSibling.hidden = false; b.remove(); }
      else if (a === 'batch') C.open({ entityId: E.entity_id, batchId: id });
      else if (a === 'collect') pick('التحصيل على أي مطالبة؟', E.batches.filter(function (x) { return has(x.left); }).map(function (x) { return { id: x.id, label: x.reference, left: x.left, batch: true }; }).concat(E.loose.rows.map(function (x) { return { id: x.id, label: x.reference, left: x.left }; })), function (x) { if (x.batch) C.open({ entityId: E.entity_id, batchId: x.id }); else C.collect(x.id, x.left); });
      else if (a === 'new') { var y = new Date(Date.parse(E.today) - 365 * 864e5).toISOString().slice(0, 10), f = E.loose.from ? String(E.loose.from).slice(0, 10) : E.today.slice(0, 8) + '01'; C.open({ entityId: E.entity_id, tab: 'invoices', from: f < y ? y : f }); }
      else if (a === 'follow') pick('المتابعة على أي مطالبة؟', E.targets, function (x) { w.SSMPDFinanceControls.act('claim-followup', x.id, { claim_tracking: [{ id: x.id, due_date: String(x.due_date).slice(0, 10), batch: x.batch, next_date: x.next_date }] }, w.SSMPDFinanceCash.helpers); });
    }
    function wire() {
      el.querySelectorAll('[data-owe]').forEach(function (b) { b.onclick = function () { act(b.getAttribute('data-owe'), b.getAttribute('data-id'), b); }; });
      el.querySelectorAll('[data-sup]').forEach(function (b) { b.onclick = function () { showSup(b.getAttribute('data-sup')); }; }); el.querySelectorAll('[data-ent]').forEach(function (b) { b.onclick = function () { showEnt(b.getAttribute('data-ent')); }; });
    }
    // an existing window closed over this screen: read again (the supplier's page does it for itself)
    if (w.MutationObserver) { var mo = new MutationObserver(function () { if (!el.isConnected) { mo.disconnect(); return; } var on = !!d.querySelector('.sinv-back,.fc-modal,.ec-overlay'); if (over && !on && !sup) load(true); over = on; }); mo.observe(d.body, { childList: true }); }
    load();
    return { reload: function () { return load(true); } };
  }
  w.SSMPDOwe = { mount: mount };
})(window, document);
