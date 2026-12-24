/* «اللي علينا واللي لينا» (owner 2026-12-24, approved drawing): the first item of «الصرف والمستحقات». Suppliers by age beside entity claims by age, the next step under each name; a supplier opens
   his page (finance-supplier-page.js), an entity opens its own. Loaded with the section (finance-cash.js PAGES).
   Server: clinic_finance_owe (20261224410000), read only. «تحصيل», «مطالبة جديدة» and a claim open the existing entity-claims window on this entity; «متابعة» the existing follow-up form. */
(function (w, d) {
  'use strict';
  var METHOD = { cash: 'نقدي', pos: 'فيزا', bank: 'تحويل بنكي', instapay: 'إنستاباي', wallet: 'محفظة' }, FEW = 8;
  var ST = { draft: ['mu', 'مسودة'], review: ['w', 'مستنية المراجعة'], approved: ['', 'معتمدة للإرسال'], submitted: ['', 'اتقدمت'], returned: ['w', 'مرتجعة للتصحيح'] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v) { return '<span class="n">' + esc(v) + '</span>'; }
  function m(v) { v = Number(v) || 0; return n((v < 0 ? '−' : '') + w.SSMPDMoney.format(Math.abs(v))); }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s[2] + '/' + s[1] + '/' + s[0]; }
  function dayOf(v) { return v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }) : '—'; }
  function has(v) { return Math.round((Number(v) || 0) * 100) > 0; }
  function sum(l, f) { return l.reduce(function (t, x) { return t + Math.round((Number(f(x)) || 0) * 100); }, 0) / 100; }
  function note(e) { var t = (e && e.message) || ''; return /[\u0600-\u06FF]/.test(t) ? t : 'حصلت مشكلة. جرّب تاني.'; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }); }
  function call(a, p) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال')); return Promise.resolve(c.rpc('clinic_finance_owe', { p_action: a, p: p || {} })).then(function (r) { if (r && r.error) throw r.error; return r.data; }); }
  function tag(c, x) { return '<span class="sp-t ' + c + '">' + x + '</span>'; }
  function btn(a, t, cls, id) { return '<button type="button" class="btn ' + (cls || 'sm') + '" data-owe="' + a + '"' + (id ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function row(a, s, e) { return '<div class="sp-r"><div>' + a + (s || []).filter(Boolean).map(function (x) { return '<small>' + x + '</small>'; }).join('') + '</div><div class="sp-e">' + e + '</div></div>'; }
  function few(l, max) { max = max || FEW; return l.length <= max + 1 ? l.join('') : l.slice(0, max).join('') + '<div data-owe-rest hidden>' + l.slice(max).join('') + '</div>' + btn('more', 'كمان ' + n(l.length - max), 'sm sp-more'); }
  function head(t, how) { return '<div class="sp-h"><button type="button" class="sp-ib" data-owe="back" aria-label="رجوع">→</button><h1>' + t + '</h1>' + (how ? '<details class="sp-how"><summary>إزاي؟</summary><p>' + how + '</p></details>' : '') + '<button type="button" class="sp-ib" data-owe="close" aria-label="قفل">✕</button></div>'; }
  function bar(a, b, c) { return '<span class="sp-bar" aria-hidden="true">' + [[a, 1], [b, 2], [c, 3]].filter(function (x) { return Number(x[0]) > 0; }).map(function (x) { return '<i class="sp-a' + x[1] + '" style="flex:' + Number(x[0]) + '"></i>'; }).join('') + '</span>'; }
  function ages(a, b, c) { return bar(a, b, c) + '<div class="sp-ages"><div><small><i class="sp-a1"></i>' + n('0-30') + ' يوم</small><b>' + m(a) + '</b></div><div><small><i class="sp-a2"></i>' + n('31-45') + ' يوم</small><b>' + m(b) + '</b></div><div><small><i class="sp-a3"></i>فوق ' + n(45) + ' يوم</small><b>' + m(c) + '</b></div></div>'; }
  function item(kind, id, name, t, next, amount, g) { return '<button type="button" class="sp-en" data-' + kind + '="' + esc(id) + '"><span><b>' + esc(name) + '</b> ' + t + '<span class="sp-nx">' + next + '</span></span><span class="sp-am">' + m(amount) + '</span>' + bar(g[0], g[1], g[2]) + '</button>'; }

  // the next step for a supplier / for an entity
  function supNext(s) {
    if (has(s.late)) return ['bad', 'متأخر', 'سدد المتأخر الأول ' + m(s.late)];
    if (Number(s.can_link) > 0) return ['', '', 'اربط دفعة ' + m(s.free)];
    if (has(s.pending_pay)) return ['', '', 'اعتمد طلب سداد ' + m(s.pending_pay)];
    if (has(s.a45) || has(s.a99)) return ['', '', 'سدد الأقدم الأول'];
    return ['', '', 'مفيش حاجة مستعجلة'];
  }
  function entNext(e) {
    if (!e.linked) return ['mu', 'محتاجة تتربط بجهة', 'مكتوبة بالاسم بس من ' + n(e.wait_oldest != null ? e.wait_oldest : e.oldest) + ' يوم'];
    if (has(e.late)) return ['bad', 'متأخرة', 'كلّمهم: فات الميعاد من ' + n(e.late_days) + ' يوم'];
    if (has(e.returned)) return ['w', 'مرتجعة للتصحيح', 'صلّحها وابعتها تاني'];
    if (has(e.approved)) return ['', 'معتمدة للإرسال', 'ابعتها للجهة'];
    if (has(e.review)) return ['w', 'مستنية المراجعة', 'راجع المطالبة'];
    if (has(e.draft)) return ['mu', 'مسودة', 'كمّلها وابعتها للمراجعة'];
    if (has(e.loose)) return ['mu', 'من غير مطالبة', 'اعمل مطالبة'];
    return ['', 'اتقدمت', e.next_due ? 'ميعادهم ' + n(day(e.next_due)) : 'مستنيين الرد'];
  }

  function mount(el, o) {
    o = o || {};
    var V = null, E = null, key = '', sup = '', seq = 0, over = false, ws = el.closest('.fc-workspace'); el.classList.add('sp-host');
    if (ws) ws.classList.add('sp-open');   // the section is this screen only
    function shell(title, body) { el.innerHTML = '<div class="sp" dir="rtl">' + head(title) + body + '</div>'; wire(); }
    function load(quiet) {
      if (sup) return Promise.resolve(); var me = ++seq, k = key;
      if (!quiet) shell(k ? 'صفحة الجهة' : 'اللي علينا واللي لينا', '<p class="sp-mut" role="status">جاري التحميل…</p>');
      return (k ? call('entity', { key: k }) : call('overview')).then(function (r) { if (me !== seq || !el.isConnected) return; if (k) { E = r; drawEntity(); } else { V = r; draw(); } })
        .catch(function (e) { if (me === seq && el.isConnected) shell('اللي علينا واللي لينا', '<section class="sp-box"><p class="sp-err" role="alert">' + esc(note(e)) + '</p>' + btn('retry', 'جرّب تاني') + '</section>'); });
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
      var left = !V.suppliers_seen ? '' : '<section class="sp-box" data-side="owe"><h2>علينا للموردين<span class="sp-sum sp-tot" data-owed>' + m(V.owed) + '</span></h2>' + ages(t('a30'), t('a45'), t('a99')) +
        (free ? '<div class="sp-r sp-flag"><div><b>دفعات مش مربوطة بفواتير</b><small>متشالة من الإجمالي</small></div><div class="sp-e"><b data-free>' + m(-free) + '</b></div></div>' : '') +
        (other ? '<div class="sp-r sp-flag"><div><b>حركات تانية على الموردين</b><small>تفاصيلها في صفحة كل مورد</small></div><div class="sp-e"><b data-other>' + m(other) + '</b></div></div>' : '') +
        (pos.length ? few(pos.map(function (s) { var x = supNext(s); return item('sup', s.id, s.name, x[1] ? tag(x[0], x[1]) : '', x[2], s.balance, [s.a30, s.a45, s.a99]); })) : '<p class="sp-mut">مفيش حاجة علينا للموردين</p>') +
        (V.platforms || []).map(function (p) { return row('<b>' + esc(p.name) + '</b>', ['منصة حجز، لوحدها مش جوه الإجمالي'], '<b data-platform>' + m(p.balance) + '</b>'); }).join('') + '</section>';
      var right = '<section class="sp-box" data-side="ours"><h2>لينا عند الجهات<span class="sp-sum sp-tot" data-claims>' + m(V.claims) + '</span></h2>' + (V.own_only ? '<p class="sp-sub">المطالبات اللي إنت سجلتها بس</p>' : '') +
        ages(g('a30'), g('a45'), g('a99')) + (wait ? '<div class="sp-wait" data-wait><div><b>لسه ما اتقدمتش</b><b>' + m(wait) + '</b></div><small>من يوم الخدمة: ' + [['0-30', g('w30')], ['31-45', g('w45')], ['فوق 45', g('w99')]].filter(function (x) { return x[1]; }).map(function (x) { return '<bdi>' + x[0] + '</bdi> يوم ' + m(x[1]); }).join(' · ') + '</small><small>أقدمها من ' + n(old) + ' يوم</small></div>' : '') +
        (ent.length ? few(ent.map(function (e) { var x = entNext(e); return item('ent', e.key, e.name, tag(x[0], x[1]), x[2], e.total, [Number(e.a30) + Number(e.w30), Number(e.a45) + Number(e.w45), Number(e.a99) + Number(e.w99)]); })) : '<p class="sp-mut">مفيش مطالبات مفتوحة</p>') +
        (desk.length ? '<details class="sp-desk"><summary>' + row('<b>في الاستقبال، لسه ما دخلتش المطالبات</b>', ['مش جوه الإجمالي · دوس تشوف الجهات'], '<b data-desk>' + m(sum(desk, function (x) { return x.amount; })) + '</b>') + '</summary>' + desk.map(function (x) { return row('<button type="button" class="sp-link" data-ent="' + esc(x.key) + '"><b>' + esc(x.name) + '</b></button>', [n(x.count) + ' فاتورة · أقدمها من ' + n(x.oldest) + ' يوم'], '<b>' + m(x.amount) + '</b>'); }).join('') + '</details>' : '') +
        (has(V.gone) ? row('<b>على مطالبات ملغية</b>', ['لسه محسوبة في شاشة التأمين، مش جوه الإجمالي'], '<b data-gone>' + m(V.gone) + '</b>') : '') +
        (ours.length ? row('<b>لينا عند موردين</b>', [ours.map(function (s) { return '<button type="button" class="sp-link" data-sup="' + esc(s.id) + '">' + esc(s.name) + '</button>'; }).join('، ') + '، مش جوه الإجمالي'], '<b data-ours>' + m(V.owed_to_us) + '</b>') : '') + '</section>';
      el.innerHTML = '<div class="sp" dir="rtl">' + head('اللي علينا واللي لينا', 'عمر فاتورة المورد من تاريخها. عمر المطالبة من يوم ما اتقدمت، واللي لسه ما اتقدمتش من يوم الخدمة. دوس على أي اسم تفتح صفحته.') + '<div class="sp-two">' + left + right + '</div></div>';
      wire();
    }

    function drawEntity() {
      var L = E.loose, open = E.batches.filter(function (b) { return has(b.left); }), done = E.batches.filter(function (b) { return !has(b.left); });
      var acts = E.can_create ? (E.targets.length ? btn('collect', 'تحصيل', '') : '') + (E.linked ? btn('new', 'مطالبة جديدة', '') : '') + (E.targets.length ? btn('follow', 'متابعة', '') : '') : '';
      function claim(b) {
        var s = ST[b.status] || ['', b.status], late = Number(b.late) > 0, z = !has(b.left);
        return row('<button type="button" class="sp-link" data-owe="batch" data-id="' + esc(b.id) + '"><b>مطالبة ' + n(b.reference) + '</b></button> ' + (z ? tag('ok', 'اتحصلت') : late ? tag('bad', 'متأخرة ' + n(b.late) + ' يوم') : tag(s[0], s[1])),
          ['من ' + n(day(b.from).slice(0, 5)) + ' لـ ' + n(day(b.to).slice(0, 5)) + ' · ' + (b.submitted ? 'اتقدمت ' + n(day(b.submitted)) + (z ? '' : ' · عمرها ' + n(b.age) + ' يوم') : 'لسه ما اتقدمتش · أقدم خدمة من ' + n(b.age) + ' يوم') + (b.due_date && !late && !z ? ' · ميعادها ' + n(day(b.due_date)) : ''),
            'قيمتها ' + m(b.claimed) + (has(b.collected) ? ' · اتحصل ' + m(b.collected) : '') + (has(b.cut) ? ' · خصموا ' + m(b.cut) : '')], '<b>' + m(b.left) + '</b>');
      }
      var loose = L.count ? (E.linked ? row('<b>فواتير من غير مطالبة</b> ' + tag('mu', n(L.count) + ' فاتورة'), ['لسه ما اتقدمتش · من ' + n(day(L.from))], '<b>' + m(L.amount) + '</b>' + (E.can_create ? btn('new', 'اعمل مطالبة', 'sm btn-primary') : ''))
        : few(L.rows.map(function (x) { return row('<b>' + n(x.reference) + '</b>', [n(day(x.day)) + ' · عمرها ' + n(x.age) + ' يوم' + (has(x.collected) ? ' · اتحصل ' + m(x.collected) : '')], '<b>' + m(x.left) + '</b>'); }))) : '';
      el.innerHTML = '<div class="sp" dir="rtl" data-owe-page="' + esc(E.key) + '">' + head(esc(E.name)) + (E.linked ? '' : '<div class="sp-flag"><b>محتاجة تتربط بجهة</b><small class="sp-mut" style="display:block">الاسم ده مكتوب بالإيد في مطالبات قديمة.</small></div>') +
        '<section class="sp-box sp-hero"><div><small>لينا عندهم</small><div class="sp-big" data-total>' + m(E.total) + ' ج.م</div></div>' + (has(E.late) ? '<div class="sp-kv"><small>فات ميعاده</small><b data-late>' + m(E.late) + '</b></div>' : '') + (acts ? '<div class="sp-acts">' + acts + '</div>' : '') + '</section>' + (E.own_only ? '<p class="sp-mut" style="margin:0">المطالبات اللي إنت سجلتها بس</p>' : '') +
        '<div class="sp-two"><section class="sp-box"><h2>المطالبات</h2>' + (open.map(claim).join('') + loose || '<p class="sp-mut">مفيش مطالبات مفتوحة</p>') + (has(E.desk.amount) ? row('<b>في الاستقبال، لسه ما دخلتش المطالبات</b>', [n(E.desk.count) + ' فاتورة · مش جوه الإجمالي'], '<b>' + m(E.desk.amount) + '</b>') : '') + few(done.map(claim), 3) + '</section>' +
        '<section class="sp-box"><h2>اتحصل واتخصم</h2>' + (few(E.money.map(function (x) { return row('<b>' + esc(METHOD[x.method] || 'تحصيل') + '</b>', [n(dayOf(x.at)) + ' · من ' + n(x['for']) + ' · ' + n(x.reference)], '<b>' + m(x.amount) + '</b>'); })) +
          few(E.cuts.map(function (x) { return row('<b>خصم من الجهة</b> ' + (x.waiting ? tag('w', 'مستني الاعتماد') : ''), [n(dayOf(x.at)) + ' · السبب: ' + esc(x.reason)], '<b class="sp-red">' + m(x.amount) + '</b>'); })) || '<p class="sp-mut">لسه مفيش</p>') +
          (E.followup ? row('<b>آخر متابعة</b>', [n(dayOf(E.followup.at)) + ' · ' + esc(E.followup.note)], E.followup.next_date ? '<small>القادمة</small><b>' + n(day(E.followup.next_date).slice(0, 5)) + '</b>' : '') : '') + '</section></div></div>';
      wire();
    }

    // one of the entity's open claims, searched by typing; a single one needs no question
    function pick(title, list, done) {
      if (list.length === 1) { done(list[0]); return; }
      if (w.SSMPDSupplierInvoices && w.SSMPDSupplierInvoices._css) w.SSMPDSupplierInvoices._css();
      var b = d.createElement('div'); b.className = 'sinv-back sp-win'; b.innerHTML = '<div class="sinv sp" role="dialog" aria-modal="true" aria-label="' + esc(title) + '" style="max-width:520px"><header><h3>' + esc(title) + '</h3><button type="button" class="x" data-x aria-label="قفل">✕</button></header><input type="search" class="sp-srch" data-q placeholder="ابحث بالرقم…" aria-label="بحث"><div class="sp-pick" data-list></div></div>';
      function shut() { b.remove(); d.removeEventListener('keydown', k); } function k(e) { if (e.key === 'Escape') shut(); }
      function rows(t) { var h = b.querySelector('[data-list]'), l = list.filter(function (x) { return norm(x.label).indexOf(norm(t)) >= 0; }); h.innerHTML = l.slice(0, 60).map(function (x) { return '<button type="button" data-id="' + esc(x.id) + '"><b>' + n(x.label) + '</b> · ' + m(x.left) + '</button>'; }).join('') || '<p class="sp-mut">مفيش مطالبة بالرقم ده</p>'; h.querySelectorAll('[data-id]').forEach(function (z) { z.onclick = function () { var x = list.filter(function (y) { return y.id === z.getAttribute('data-id'); })[0]; done(x); shut(); }; }); }
      b.addEventListener('click', function (e) { if (e.target === b) shut(); }); b.querySelector('[data-x]').onclick = shut; b.querySelector('[data-q]').oninput = function () { rows(this.value); }; d.addEventListener('keydown', k); d.body.appendChild(b); rows('');
    }
    function act(a, id, b) {
      var C = w.SSMPDEntityClaims;
      if (a === 'back') back(); else if (a === 'close') { if (key) back(); else leave(); } else if (a === 'retry') load(); else if (a === 'more') { b.previousElementSibling.hidden = false; b.remove(); }
      else if (a === 'batch') C.open({ entityId: E.entity_id, batchId: id });
      else if (a === 'collect') pick('التحصيل على أنهي مطالبة؟', E.batches.filter(function (x) { return has(x.left); }).map(function (x) { return { id: x.id, label: x.reference, left: x.left, batch: true }; }).concat(E.loose.rows.map(function (x) { return { id: x.id, label: x.reference, left: x.left }; })), function (x) { if (x.batch) C.open({ entityId: E.entity_id, batchId: x.id }); else C.collect(x.id, x.left); });
      else if (a === 'new') { var y = new Date(Date.parse(E.today) - 365 * 864e5).toISOString().slice(0, 10), f = E.loose.from ? String(E.loose.from).slice(0, 10) : E.today.slice(0, 8) + '01'; C.open({ entityId: E.entity_id, tab: 'invoices', from: f < y ? y : f }); }
      else if (a === 'follow') pick('المتابعة على أنهي مطالبة؟', E.targets, function (x) { w.SSMPDFinanceControls.act('claim-followup', x.id, { claim_tracking: [{ id: x.id, due_date: String(x.due_date).slice(0, 10), batch: x.batch, next_date: x.next_date }] }, w.SSMPDFinanceCash.helpers); });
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
