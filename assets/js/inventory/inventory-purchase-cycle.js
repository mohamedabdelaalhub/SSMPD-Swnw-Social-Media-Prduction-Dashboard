/* «دورة الشراء» (agreed by Dr. Dina, the financial manager, the head of nursing and the general manager; draft 2026-12-31; mig 20270103200000).
     record (invoice, no stock and no balance) → sale price of new items → receive and approve (stock + supplier's account) → return, approved by somebody else.
   Loaded by approvals-banner.js only when public.purchase_cycle('status') says it is on for this person in this branch. The server decides everything: who, which branch, and what is
   answered (nursing gets no cost). Everything about money after the receipt stays on the supplier's own page (SSMPDSupplierPage). Look: docs/SWNW-CALM-STYLE.md.
   SSMPDPurchaseCycle.open(order id or nothing) */
(function (w, d) {
  'use strict';
  if (w.SSMPDPurchaseCycle) return;
  var S = null, at = 0, who = null, busy = false, box = null, view = null, trail = [], data = {}, bar = null, seq = 0, reads = false;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v) { var x = Number(String(v == null ? '' : v).replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/٫/g, '.').replace(/,/g, '')); return isFinite(x) ? x : 0; }
  function typed(v) { return String(v == null ? '' : v).trim() !== ''; }
  function r2(v) { return Math.round((n(v) + 1e-9) * 100) / 100; }
  function r3(v) { return Math.round(n(v) * 1000) / 1000; }
  function num(v) { return '<bdi>' + n(v).toLocaleString('en-US', { maximumFractionDigits: 3 }) + '</bdi>'; }
  function egp(v) { return '<bdi>' + w.SSMPDMoney.format(n(v)) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function day(v) { if (!v) return ''; var p = String(v).slice(0, 10).split('-'); return '<bdi>' + p[2] + '/' + p[1] + '/' + p[0] + '</bdi>'; }
  function moment(v) { return v ? new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }) : ''; }
  function today() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function dot(l) { return l.filter(Boolean).join(' · '); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function toast(m, bad) { if (w.SSMPDToast) w.SSMPDToast.show(m, bad ? 'error' : 'success'); }
  function said(e) { var t = (e && e.message) || ''; if (!/[\u0600-\u06FF]/.test(t)) { if (w.console) w.console.warn('purchase_cycle', e); t = 'تعذر الاتصال بالسيرفر. البيانات المكتوبة محفوظة على الشاشة، حاول مرة أخرى.'; } return t; }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('purchase_cycle', { p_action: action, p: p || {} })).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  /* quantities: the store counts small units; the invoice is written in packs */
  function qty(q, l) { var u = n(l.units) || 1; return u > 1 ? num(q / u) + ' ' + esc(l.pack_unit) + ' <span class="calm-u">(' + num(q) + ' ' + esc(l.unit) + ')</span>' : num(q) + ' ' + esc(l.unit); }
  function packName(l) { return n(l.units) > 1 ? l.pack_unit : l.unit; }

  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>',
    tag: '<path d="M4 4h8l8 8-8 8-8-8zM8.5 8.5h.01"/>', undo: '<path d="M9 7L4 12l5 5M4 12h11a5 5 0 0 1 0 10h-2"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function act(a, id) { return ' data-pur="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : ''); }
  function icon(k, label, a) { return '<button type="button" class="calm-icon-btn" aria-label="' + label + '"' + act(a) + '>' + svg(k) + '</button>'; }
  function btn(a, t, cls, id) { return '<button type="button" class="' + (cls === 'go' ? 'calm-go' : 'calm-btn ' + (cls || 'quiet')) + '"' + act(a, id) + '>' + t + '</button>'; }
  function word(c, t) { return t ? ' <span class="calm-word ' + c + '">' + t + '</span>' : ''; }
  function head(title, sub, how) { return '<header class="calm-top">' + icon('back', 'رجوع', 'back') + '<div class="pur-tt"><h2>' + title + '</h2>' + (sub ? '<small>' + sub + '</small>' : '') + '</div>' + (how ? btn('how', 'شرح', 'quiet', how) : '') + icon('x', 'إغلاق', 'close') + '</header>'; }
  function note(c, k, title, text, acts) { return '<section class="calm-note ' + c + '"' + (c === 'no' ? ' role="alert"' : '') + '><span class="calm-cir">' + svg(k) + '</span><h3>' + title + '</h3><p>' + text + '</p><div class="calm-acts">' + (acts || '') + '</div></section>'; }
  function empty(t, s) { return '<section class="calm-card calm-empty"><b>' + t + '</b>' + (s || '') + '</section>'; }
  function field(label, html, cls) { return '<label' + (cls ? ' class="' + cls + '"' : '') + '><span>' + label + '</span>' + html + '</label>'; }
  function input(name, v, more) { return '<input class="calm-input" name="' + name + '" value="' + esc(v == null ? '' : v) + '" ' + (more || '') + '>'; }
  var DEC = 'inputmode="decimal" autocomplete="off"';

  var HOW = {
    list: ['تسجيل فاتورة المورد لا يزيد المخزن ولا يضيف مبلغًا على حساب المورد. يحدث ذلك عند الاستلام فقط.', 'الاستلام لشخص غير من سجّل الفاتورة، وتُحسب الكمية المستلمة فعلًا.', 'الصنف الجديد لا يُصرف لمريض قبل اعتماد سعر بيعه.', 'المرتجع يُخصم من المخزن ومن حساب المورد بعد اعتماده من شخص آخر.'],
    record: ['اكتب الفاتورة كما وصلت من المورد: عدد العبوات وسعر شراء العبوة.', 'الصنف غير الموجود في القائمة يُضاف من «صنف جديد» في نفس الفاتورة.', 'بعد الحفظ يصل إشعار إلى رئيس التمريض للاستلام، وإشعار لاعتماد سعر بيع الأصناف الجديدة.'],
    prices: ['السعر المقترح يحسبه السيستم من سعر الشراء بنسب الربح المسجّلة عنده.', 'سعر بيع الدواء هو سعر الشراء نفسه، ولا يُغيَّر من هنا.', 'من سجّل الفاتورة لا يعتمد السعر.'],
    receive: ['راجع كل صنف مع الفاتورة الورقية، واكتب ما وصل فعلًا.', 'إذا كانت الكمية أقل فاكتب السبب. المبلغ الذي يُسجَّل للمورد هو قيمة المستلم فقط.', 'الكمية الأكبر من الفاتورة تُسجَّل في فاتورة أخرى.'],
    ret: ['اكتب الكمية المرتجعة بالوحدة الصغيرة وسبب المرتجع.', 'يصل الطلب إلى الإدارة والمدير المالي. بعد الاعتماد يُخصم من المخزن ومن حساب المورد بسعر الشراء.']
  };

  /* ---------- shell ---------- */
  function shell() {
    if (box && box.isConnected) return;
    box = d.createElement('div'); box.className = 'pur-full'; box.setAttribute('dir', 'rtl'); box.setAttribute('role', 'dialog'); box.setAttribute('aria-modal', 'true'); box.setAttribute('aria-label', 'دورة الشراء');
    box.innerHTML = '<div class="calm calm-one pur" data-pur-root></div>'; d.body.appendChild(box); d.documentElement.classList.add('pur-open');
    box.addEventListener('click', click); box.addEventListener('input', changed); box.addEventListener('change', changed); d.addEventListener('keydown', key);
  }
  function key(e) { if (e.key === 'Escape' && box && !d.querySelector('.sinv-back,.fc-modal,.rx-sheet-back')) back(); }
  function close() { if (box) box.remove(); box = null; view = null; trail = []; data = {}; d.documentElement.classList.remove('pur-open'); d.removeEventListener('keydown', key); refresh(true); }
  function go(v, keep) { if (view && !keep) trail.push(view); view = v; paint(true); }
  function back() { var v = trail.pop(); if (!v) return close(); view = v; if (v.k === 'list') load('list'); else if (v.k === 'order') load('order', v.id); else paint(true); }
  function root() { return box && box.querySelector('[data-pur-root]'); }
  function paint(top) { var r = root(); if (!r || !view) return; r.className = 'calm calm-one pur pur-' + view.k; r.innerHTML = VIEW[view.k](view); if (view.k === 'record' || view.k === 'receive' || view.k === 'ret' || view.k === 'item') sums(); if (top) box.scrollTop = 0; }
  function load(k, id) {
    var turn = ++seq; if (!view || view.k !== k || view.id !== id) view = { k: k, id: id }; view.error = ''; paint();
    return rpc(k === 'prices' ? 'prices' : k, id ? { order_id: id } : {}).then(function (v) { if (turn !== seq || !box) return; data[k] = v; paint(); }, function (e) { if (turn !== seq || !box || !view) return; view.error = said(e); paint(); });
  }
  function wait(v, title) { return head(title) + (v.error ? note('no', 'bad', 'تعذر فتح <em>' + title + '</em>', esc(v.error), btn('retry', 'إعادة المحاولة', 'go')) : '<section class="calm-card calm-empty" role="status">جارٍ التحميل…</section>'); }

  /* ---------- the list ---------- */
  function state(o) {
    if (o.status === 'cancelled') return ['', 'ملغاة']; if (o.status === 'recorded') return ['wait', 'بانتظار الاستلام'];
    if (o.return_state === 'waiting') return ['wait', 'مرتجع بانتظار الاعتماد']; if (o.return_state === 'all') return ['', 'مرتجعة بالكامل']; if (o.return_state === 'part') return ['ok', 'مستلمة، ومرتجع جزء منها'];
    return ['ok', o.short ? 'مستلمة بكمية مختلفة' : 'مستلمة'];
  }
  function next(o) { var c = (data.list || {}).can || {}; return o.status === 'recorded' && c.receive && !o.mine ? 'استلام واعتماد' : o.return_state === 'waiting' && c.return_review ? 'مراجعة المرتجع' : 'عرض التفاصيل'; }
  function orderRow(o) {
    var s = state(o);
    return '<div class="calm-row" data-pur-order="' + esc(o.id) + '"><h4>' + esc(o.supplier) + word(s[0], s[1]) + '</h4><div class="calm-amt">' + (o.total != null ? egp(o.status === 'received' ? o.posted : o.total) : num(o.items) + ' <span class="calm-u">أصناف</span>') + '</div><p>' +
      dot(['طلبية ' + num(o.no), 'فاتورة <bdi>' + esc(o.reference) + '</bdi>', day(o.invoice_date), o.prices_waiting && o.total != null ? '<em>أصناف بانتظار سعر البيع: ' + num(o.prices_waiting) + '</em>' : '']) + '</p><div class="calm-acts">' + btn('order', next(o), 'go', o.id) + '</div></div>';
  }
  function listView(v) {
    var L = data.list; if (!L || v.error) return wait(v, 'دورة الشراء');
    var c = L.can, all = L.orders, wr = all.filter(function (o) { return o.status === 'recorded'; }), rv = all.filter(function (o) { return o.return_state === 'waiting'; }), pr = all.reduce(function (t, o) { return t + (o.status === 'cancelled' ? 0 : n(o.prices_waiting)); }, 0);
    var on = v.step || 'all', q = String(v.q || '').trim(), rows = all.filter(function (o) { return (on === 'all' || (on === 'receive' ? wr : rv).indexOf(o) >= 0) && (!q || (o.supplier + ' ' + o.reference + ' ' + o.no + ' ' + o.names).indexOf(q) >= 0); });
    var st = function (k, count, t) { return '<button type="button"' + act('step', k) + ' aria-pressed="' + (on === k) + '"' + (count ? '' : ' class="zero"') + '><b>' + count + '</b>' + t + '</button>'; };
    return head('دورة الشراء', esc((S && S.branch) || ''), 'list') +
      '<section class="calm-card calm-hero"><small>طلبيات بانتظار الاستلام</small><b>' + wr.length + '</b><p>' + (L.money ? (pr ? '<em>' + num(pr) + '</em> من الأصناف الجديدة بانتظار سعر البيع' : 'لا توجد أصناف بانتظار سعر البيع') : 'لا يُضاف شيء إلى المخزن قبل الاستلام') + '</p><div class="calm-steps">' + st('all', all.length, 'الكل') + st('receive', wr.length, 'للاستلام') + st('review', rv.length, 'مرتجع للاعتماد') + '</div></section>' +
      ((c.price || c.record) && pr ? note('wait', 'tag', 'أصناف جديدة <em>بانتظار سعر البيع</em>', 'لا تُصرف لمريض قبل اعتماد السعر.', btn('prices', c.price ? 'اعتماد الأسعار' : 'عرض الأصناف', 'go')) : '') +
      (c.record ? '<div class="pur-main">' + btn('record', 'تسجيل فاتورة مورد', 'primary') + '</div>' : '') +
      (all.length > 5 ? '<label class="calm-search">' + svg('find') + '<input name="q" value="' + esc(v.q || '') + '" placeholder="ابحث بالمورد أو رقم الفاتورة أو الصنف" aria-label="بحث"></label>' : '') +
      (rows.length ? '<section class="calm-card" data-pur-list><div class="calm-lh"><h3>الطلبيات <span class="calm-u">' + rows.length + '</span></h3></div>' + rows.map(orderRow).join('') + '</section>' : empty('لا توجد طلبيات هنا', c.record ? 'سجّل أول فاتورة مورد من الزر أعلاه.' : 'تظهر الطلبية هنا بعد تسجيل فاتورة المورد.'));
  }

  /* ---------- 1) record ---------- */
  function draft() { return { k: 'record', token: uuid(), lines: [], f: { supplier: '', reference: '', date: today(), store: '', url: '' } }; }
  function figure(l) { var u = n(l.units) || 1, piece = n(l.cost) / u, q = r3(n(l.packs) * u); return { piece: piece, qty: q, total: r2(q * n(l.cost) / u), posted: r2(q * r2(piece)) }; }
  function recordView(v) {
    var c = data.context; if (!c) return wait(v, 'تسجيل فاتورة مورد');
    if (!v.f.store && c.stores.length) v.f.store = c.stores[0].id;
    var opts = function (list, on, first) { return (first ? '<option value="">' + first + '</option>' : '') + list.map(function (x) { return '<option value="' + esc(x.id) + '"' + (x.id === on ? ' selected' : '') + '>' + esc(x.name) + '</option>'; }).join(''); };
    var total = v.lines.reduce(function (t, l) { return r2(t + figure(l).total); }, 0), posted = v.lines.reduce(function (t, l) { return r2(t + figure(l).posted); }, 0);
    return head('تسجيل فاتورة مورد', 'لا يُضاف شيء إلى المخزن قبل الاستلام', 'record') + '<div class="pur-cols"><div>' +
      '<section class="calm-card pur-pad">' + field('المورد', '<select class="calm-input" name="supplier">' + opts(c.suppliers, v.f.supplier, 'اختر المورد') + '</select>') + '<div class="pur-two">' + field('رقم فاتورة المورد', input('reference', v.f.reference, 'maxlength="120" autocomplete="off"')) +
      field('تاريخ الفاتورة', input('date', v.f.date, 'type="date" max="' + c.today + '"')) + '</div>' + field('المخزن المستلم', '<select class="calm-input" name="store">' + opts(c.stores, v.f.store) + '</select>') + field('رابط صورة الفاتورة (اختياري)', input('url', v.f.url, 'type="url" dir="ltr" maxlength="2000"')) + '</section></div><div>' +
      '<section class="calm-card" data-pur-lines><div class="calm-lh"><h3>الأصناف <span class="calm-u">' + v.lines.length + '</span></h3>' + btn('add', 'إضافة صنف', 'outline') + '</div>' + (v.lines.length ? v.lines.map(function (l, i) {
        var g = figure(l); return '<div class="pur-ln"><div><b>' + esc(l.name) + '</b>' + (l.fresh ? word('wait', l.medicine ? 'دواء جديد' : 'صنف جديد') : '') + '<small>' + qty(g.qty, l) + ' × ' + egp(l.cost) + '</small></div><b>' + egp(g.total) + '</b><button type="button" class="calm-icon-btn" aria-label="حذف ' + esc(l.name) + '"' + act('drop', i) + '>' + svg('x') + '</button></div>';
      }).join('') : '<p class="pur-line">أضف أصناف الفاتورة، ومنها الأصناف الجديدة.</p>') +
      (v.lines.length ? '<div class="pur-sum"><span>إجمالي الفاتورة</span><b>' + egp(total) + '</b></div>' + (posted !== total ? '<p class="pur-line pur-warn">يُسجَّل للمورد <bdi>' + w.SSMPDMoney.format(posted) + '</bdi> ج.م بسبب تقريب سعر الوحدة إلى قرشين.</p>' : '') : '') + '</section>' +
      (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + '<div class="pur-main">' + btn('save', 'حفظ وإرسال للاستلام', 'primary') + '</div></div></div>';
  }
  function itemView(v) {
    var c = data.context, f = v.f;
    return head('إضافة صنف') + '<section class="calm-card pur-pad pur-narrow"><div class="pur-seg" role="group" aria-label="نوع الصنف"><button type="button"' + act('kind', 'old') + ' aria-pressed="' + !v.fresh + '">صنف مسجّل</button><button type="button"' + act('kind', 'new') + ' aria-pressed="' + !!v.fresh + '">صنف جديد</button></div>' +
      (v.fresh ? field('اسم الصنف', input('name', f.name, 'maxlength="180" autocomplete="off"')) + '<label class="pur-check"><input type="checkbox" name="medicine"' + (f.medicine ? ' checked' : '') + '><span>دواء (سعر بيعه هو سعر الشراء)</span></label>' +
        '<div class="pur-two">' + field('الوحدة الصغيرة', input('unit', f.unit, 'maxlength="60" list="pur-units"')) + field('العبوة', input('pack_unit', f.pack_unit, 'maxlength="60" list="pur-packs"')) + '</div><datalist id="pur-units"><option>قطعة<option>أمبول<option>قرص<option>زجاجة</datalist><datalist id="pur-packs"><option>علبة<option>كرتونة<option>قطعة</datalist>' +
        '<div class="pur-two">' + field('عدد الوحدات في العبوة', input('units', f.units, DEC)) + field('القسم', input('category', f.category, 'maxlength="80" list="pur-cats"')) + '</div><datalist id="pur-cats">' + c.categories.map(function (x) { return '<option value="' + esc(x) + '">'; }).join('') + '</datalist>' +
        '<label class="pur-check"' + (f.medicine ? ' hidden' : '') + '><input type="checkbox" name="track_lots"' + (f.track_lots ? ' checked' : '') + '><span>له تاريخ انتهاء</span></label>'
        : field('الصنف', input('item', f.item, 'list="pur-items" autocomplete="off" placeholder="ابحث باسم الصنف"')) + '<datalist id="pur-items">' + c.items.map(function (i) { return '<option value="' + esc(i.name) + '">'; }).join('') + '</datalist>') +
      '<div class="pur-two">' + field('<i data-pur-packs>العدد</i>', input('packs', f.packs, DEC)) + field('<i data-pur-cost>سعر الشراء</i> (ج.م)', input('cost', f.cost, DEC)) + '</div><p class="pur-line" data-pur-piece></p>' +
      (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + btn('put', 'إضافة إلى الفاتورة', 'primary') + '</section>';
  }
  function lineOf(v) {
    var f = v.f, m = !v.fresh && data.context.items.filter(function (i) { return i.name === String(f.item || '').trim(); })[0];
    if (!v.fresh) return m ? { item_id: m.id, name: m.name, unit: m.unit, pack_unit: m.pack_unit, units: m.units, packs: f.packs, cost: f.cost } : null;
    return { fresh: true, name: String(f.name || '').trim(), unit: String(f.unit || '').trim() || 'قطعة', pack_unit: String(f.pack_unit || '').trim() || 'علبة', units: n(f.units), category: String(f.category || '').trim(), medicine: !!f.medicine, track_lots: !!f.track_lots, packs: f.packs, cost: f.cost };
  }
  function put() {
    var v = view, l = lineOf(v), bad = '', rec = trail[trail.length - 1];
    if (!l) bad = 'اختر الصنف من القائمة، أو أضفه من «صنف جديد».'; else if (l.fresh && l.name.length < 2) bad = 'اكتب اسم الصنف.'; else if (!(n(l.units) > 0)) bad = 'اكتب عدد الوحدات في العبوة.';
    else if (!(n(l.packs) > 0)) bad = 'اكتب العدد.'; else if (!typed(l.cost) || !(n(l.cost) >= 0) || l.fresh && !(n(l.cost) > 0)) bad = 'اكتب سعر الشراء.'; else if (n(l.cost) !== r2(l.cost)) bad = 'سعر الشراء بقرشين على الأكثر.';
    else if (l.fresh && data.context.items.some(function (i) { return i.name === l.name; })) bad = 'هذا الصنف مسجّل بالفعل. اختره من «صنف مسجّل».';
    else if (rec.lines.some(function (x) { return x.name === l.name; })) bad = 'الصنف موجود في الفاتورة. احذفه وأضفه بالكمية الكاملة.';
    if (bad) { v.error = bad; return paint(); } rec.lines.push(l); trail.pop(); view = rec; rec.error = ''; paint(true);
  }
  function save() {
    var v = view, f = v.f, bad = !f.supplier ? 'اختر المورد.' : f.reference.trim().length < 2 ? 'اكتب رقم فاتورة المورد.' : !f.date ? 'اكتب تاريخ الفاتورة.' : !v.lines.length ? 'أضف صنفًا واحدًا على الأقل.' : '';
    if (bad) { v.error = bad; return paint(); }
    send('record', { token: v.token, supplier_id: f.supplier, location_id: f.store, reference: f.reference.trim(), invoice_date: f.date, document_url: f.url.trim(), lines: v.lines.map(function (l) {
      var o = { packs: n(l.packs), package_cost: n(l.cost) }; if (l.fresh) o.new = { name: l.name, unit: l.unit, pack_unit: l.pack_unit, units: n(l.units), category: l.category, medicine: l.medicine, track_lots: l.track_lots }; else o.item_id = l.item_id; return o; }) }, 'حُفظت الفاتورة، ووصل إشعار الاستلام إلى رئيس التمريض', function (o) { trail = trail.filter(function (x) { return x.k !== 'record'; }); view = null; load('order', o.id); });
  }
  function send(action, p, ok, then) {
    if (busy) return; busy = true; var v = view; v.error = ''; box.classList.add('pur-busy'); var b = box.querySelector('.calm-btn.primary'); if (b) b.disabled = true;
    rpc(action, p).then(function (r) { busy = false; if (!box) return; box.classList.remove('pur-busy'); toast(ok); refresh(true); then(r); }, function (e) { busy = false; if (!box) return; box.classList.remove('pur-busy'); v.error = said(e); paint(); var x = box.querySelector('.pur-err'); if (x && x.scrollIntoView) x.scrollIntoView({ block: 'center' }); });
  }

  /* ---------- the sale price of new items ---------- */
  function pricesView(v) {
    var P = data.prices; if (!P) return wait(v, 'سعر بيع الأصناف الجديدة'); var can = P.can.price;
    return head('سعر بيع الأصناف الجديدة', P.items.length ? num(P.items.length) + ' بانتظار الاعتماد' : '', 'prices') + (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + (P.items.length ? '<section class="calm-card">' + P.items.map(function (i) {
      var e = v.edit === i.item_id, p = i.suggested, gain = p == null ? null : r2(p - n(i.cost));
      return '<div class="pur-price" data-pur-price="' + esc(i.item_id) + '"><div class="pur-id"><h4>' + esc(i.name) + (i.medicine ? word('', 'دواء') : '') + '</h4><small>' + dot([esc(i.supplier), 'طلبية ' + num(i.no), i.received ? 'مستلمة' : 'لم تُستلم بعد', i.by ? 'سجّلها ' + esc(i.by) : '']) + '</small></div>' +
        '<div class="pur-three"><div><small>سعر الشراء (' + esc(i.unit) + ')</small><b>' + egp(i.cost) + '</b></div><div><small>' + (i.medicine ? 'سعر البيع' : 'السعر المقترح') + '</small><b class="pur-big">' + (p == null ? '—' : egp(p)) + '</b></div><div><small>' + (i.medicine ? 'القاعدة' : 'نسبة الربح') + '</small><b>' + (i.medicine ? 'سعر الشراء' : i.percent == null ? '—' : num(i.percent) + '%') + '</b></div></div>' +
        (e ? '<div class="pur-two">' + field('سعر البيع (ج.م لكل ' + esc(i.unit) + ')', input('price', v.price == null ? (p == null ? '' : p) : v.price, DEC)) + '<div class="pur-gain" data-pur-gain></div></div>' : '') +
        (i.mine || !can ? '<p class="pur-line">' + (i.mine && can ? 'الاعتماد لشخص غير من سجّل الفاتورة.' : 'بانتظار اعتماد السعر من المسؤول.') + '</p>' : '<div class="calm-acts">' + btn('approve', e ? 'اعتماد السعر المكتوب' : gain != null || i.medicine ? 'اعتماد السعر' : 'كتابة السعر', 'go', i.item_id) + (i.medicine ? '' : btn('edit', e ? 'إلغاء التغيير' : 'تغيير السعر', 'quiet', i.item_id)) + '</div>') + '</div>';
    }).join('') + '</section>' : empty('لا توجد أصناف بانتظار سعر البيع', 'تظهر هنا الأصناف الجديدة بعد تسجيل فاتورة المورد.'));
  }
  function approve(id) {
    var i = data.prices.items.filter(function (x) { return x.item_id === id; })[0], e = view.edit === id, p = { item_id: id, cost: i.cost, mode: 'suggested' };
    if (!e && i.suggested == null) { view.edit = id; view.price = null; return paint(); }
    if (e) { var v = box.querySelector('[name=price]').value; if (!(n(v) > 0) || n(v) !== r2(v)) { view.price = v; view.error = 'اكتب سعر بيع أكبر من صفر، وبقرشين على الأكثر.'; return paint(); } p.mode = 'fixed'; p.price = n(v); view.price = v; }
    send('price', p, 'اعتُمد سعر البيع', function () { view = { k: 'prices' }; load('prices'); });
  }

  /* ---------- one order ---------- */
  function track(o) {
    var got = o.status === 'received', st = [['done', 'سُجّلت الفاتورة'], [got ? 'done' : o.status === 'cancelled' ? '' : 'on', o.status === 'cancelled' ? 'أُلغيت' : got ? 'استُلمت واعتُمدت' : 'الاستلام والاعتماد'], [o.return_state === 'waiting' ? 'on' : o.return_state ? 'done' : '', o.return_state === 'waiting' ? 'مرتجع للاعتماد' : o.return_state ? 'مرتجع' : 'مرتجع (إن وُجد)']];
    return '<ol class="pur-track">' + st.map(function (s) { return '<li class="' + s[0] + '"' + (s[0] === 'on' ? ' aria-current="step"' : '') + '><i></i>' + s[1] + '</li>'; }).join('') + '</ol>';
  }
  function orderView(v) {
    var o = data.order; if (!o || o.id !== v.id) return wait(v, 'الطلبية'); var s = state(o), c = o.can, m = o.money;
    var left = o.lines.some(function (l) { return n(l.left) > 0; });
    return head('طلبية ' + num(o.no), esc(o.supplier), 'list') + '<section class="calm-card pur-pad">' + track(o) + (m ? '<div class="pur-total"><small>' + (o.status === 'received' ? 'المسجّل للمورد بعد الاستلام' : 'إجمالي الفاتورة') + '</small><b>' + egp(o.status === 'received' ? o.posted : o.total) + '</b>' + (o.status === 'received' && r2(o.posted) !== r2(o.total) ? '<small>إجمالي الفاتورة ' + egp(o.total) + '</small>' : '') + (n(o.returned_amount) ? '<small>مرتجع معتمد ' + egp(o.returned_amount) + '</small>' : '') + '</div>' : '') +
      '<dl class="pur-facts"><div><dt>الحالة</dt><dd>' + word(s[0], s[1]) + '</dd></div><div><dt>رقم الفاتورة</dt><dd><bdi>' + esc(o.reference) + '</bdi> · ' + day(o.invoice_date) + '</dd></div><div><dt>المخزن</dt><dd>' + esc(o.store) + '</dd></div><div><dt>سجّلها</dt><dd>' + esc(o.recorded_by) + ' · ' + esc(moment(o.recorded_at)) + '</dd></div>' +
      (o.received_at ? '<div><dt>استلمها واعتمدها</dt><dd>' + esc(o.received_by) + ' · ' + esc(moment(o.received_at)) + '</dd></div>' : '') + (o.status === 'cancelled' ? '<div><dt>ألغاها</dt><dd>' + esc(o.cancelled_by) + '، السبب: ' + esc(o.cancel_reason) + '</dd></div>' : '') + '</dl></section>' +
      (o.returns || []).map(function (r) {
        var wt = r.status === 'pending', mayReview = wt && o.can_review_return && !r.mine, word_ = wt ? 'بانتظار الاعتماد' : r.status === 'approved' ? 'معتمد' : 'مرفوض', lines = r.lines.map(function (x) { return esc(x.item) + ': ' + num(x.quantity) + ' ' + esc(x.unit); }).join('<br>');
        return note(wt ? 'wait' : r.status === 'approved' ? 'ok' : 'no', 'undo', 'مرتجع <em>' + word_ + '</em>' + (r.amount != null ? ' · ' + egp(r.amount) : ''), lines + '<br>السبب: ' + esc(r.reason) + '<br>' + dot(['سجّله ' + esc(r.by), wt ? '' : 'راجعه ' + esc(r.reviewed_by)]) + (r.status === 'rejected' && r.review_note ? '<br>سبب الرفض: ' + esc(r.review_note) : ''),
          mayReview ? '<div class="pur-review">' + field('ملاحظة المراجعة', input('note', v.note || '', 'maxlength="300"')) + (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + '<div>' + btn('ret-ok', 'اعتماد المرتجع', 'primary', r.id) + btn('ret-no', 'رفض', 'outline', r.id) + '</div></div>' : '').replace(' role="alert"', r.status === 'rejected' ? '' : ' role="alert"');
      }).join('') +
      '<section class="calm-card" data-pur-lines><div class="calm-lh"><h3>الأصناف <span class="calm-u">' + o.lines.length + '</span></h3></div>' + o.lines.map(function (l) {
        return '<div class="pur-ln"><div><b>' + esc(l.item) + '</b>' + (l.is_new ? word('', 'صنف جديد') : '') + (l.price_state === 'pending' ? word('wait', 'بانتظار سعر البيع') : '') + '<small>' + dot(['الفاتورة ' + qty(l.quantity, l), l.received != null ? 'المستلم ' + qty(l.received, l) : '', l.expiry ? 'ينتهي ' + day(l.expiry) : '']) +
          (l.reason ? '<br>سبب الاختلاف: ' + esc(l.reason) : '') + (n(l.returned) ? '<br>مرتجع معتمد: ' + num(l.returned) + ' ' + esc(l.unit) : '') + '</small></div>' + (m ? '<b>' + egp(l.received != null ? r2(n(l.received) * n(l.package_cost) / (n(l.units) || 1)) : l.amount) + '</b>' : '') + '</div>';
      }).join('') + '</section>' +
      '<div class="pur-main">' + (o.status === 'recorded' && c.receive && !o.mine ? btn('receive', 'استلام واعتماد', 'primary') : '') + (o.status === 'recorded' && (c.receive || c.record) ? btn('cancel', 'إلغاء الطلبية', 'outline') : '') +
      (o.status === 'received' && c['return'] && left ? btn('ret', 'مرتجع للمورد', 'outline') : '') + (m && o.supplier_id && w.SSMPDLazy ? btn('supplier', 'حساب المورد', 'outline', o.supplier_id) : '') + (m && o.prices_waiting && c.price ? btn('prices', 'اعتماد سعر البيع', 'outline') : '') + '</div>';
  }

  /* ---------- 2) receive ---------- */
  function receiveView(v) {
    var o = data.order;
    return head('استلام طلبية ' + num(o.no), dot([esc(o.supplier), 'فاتورة <bdi>' + esc(o.reference) + '</bdi>']), 'receive') + '<section class="calm-card">' + o.lines.map(function (l) {
      var x = v.f[l.id];
      return '<div class="pur-rec" data-pur-line="' + esc(l.id) + '"><div><h4>' + esc(l.item) + '</h4><small>في الفاتورة: ' + qty(l.quantity, l) + '</small></div>' + field('المستلم (' + esc(packName(l)) + ')', input('got', x.got, DEC + ' data-line="' + esc(l.id) + '"')) +
        (l.track_lots ? '<div class="pur-two">' + field('تاريخ الانتهاء', input('expiry', x.expiry, 'type="date" min="' + today() + '" data-line="' + esc(l.id) + '"')) + field('رقم التشغيلة (إن وُجد)', input('lot', x.lot, 'maxlength="80" data-line="' + esc(l.id) + '"')) + '</div>' : '') +
        '<div data-pur-why hidden>' + field('سبب اختلاف الكمية', input('reason', x.reason, 'maxlength="300" data-line="' + esc(l.id) + '"')) + '</div></div>';
    }).join('') + '</section><p class="pur-line" data-pur-state role="status"></p>' + (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + '<div class="pur-main">' + btn('receive-save', 'اعتماد الاستلام', 'primary') + '</div>';
  }
  function got(l) { return r3(n(view.f[l.id].got) * (n(l.units) || 1)); }
  function receiveSave() {
    var o = data.order, bad = ''; o.lines.forEach(function (l) { var x = view.f[l.id], q = got(l); if (bad) return;
      if (!typed(x.got) || q < 0) bad = 'اكتب المستلم من «' + l.item + '».'; else if (q > n(l.quantity)) bad = 'المستلم من «' + l.item + '» أكبر من الفاتورة. الزيادة تُسجَّل في فاتورة أخرى.'; else if (q < n(l.quantity) && x.reason.trim().length < 3) bad = 'اكتب سبب اختلاف كمية «' + l.item + '».'; else if (l.track_lots && q > 0 && !x.expiry) bad = 'اكتب تاريخ انتهاء «' + l.item + '».'; });
    if (!bad && !o.lines.some(function (l) { return got(l) > 0; })) bad = 'لم يُستلم أي صنف. استخدم «إلغاء الطلبية».';
    if (bad) { view.error = bad; return paint(); }
    send('receive', { order_id: o.id, token: view.token, lines: o.lines.map(function (l) { var x = view.f[l.id]; return { line_id: l.id, quantity: got(l), reason: x.reason.trim(), expiry_date: x.expiry || null, lot_number: x.lot.trim() }; }) }, 'تم الاستلام والاعتماد، ودخلت الأصناف إلى المخزن', done);
  }
  function done(o) { data.order = null; trail = trail.filter(function (x) { return x.k === 'list'; }); view = null; load('order', o.id); }

  /* ---------- 3) return, cancel ---------- */
  function retView(v) {
    var o = data.order;
    return head('مرتجع للمورد', dot(['طلبية ' + num(o.no), esc(o.supplier)]), 'ret') + '<section class="calm-card">' + o.lines.filter(function (l) { return n(l.left) > 0; }).map(function (l) {
      return '<div class="pur-rec" data-pur-line="' + esc(l.id) + '"><div><h4>' + esc(l.item) + '</h4><small>المتاح للإرجاع: ' + num(l.left) + ' ' + esc(l.unit) + '</small></div>' + field('المرتجع (' + esc(l.unit) + ')', input('back', v.f[l.id] || '', DEC + ' data-line="' + esc(l.id) + '" placeholder="0"')) + '</div>';
    }).join('') + '</section><section class="calm-card pur-pad">' + field('سبب المرتجع', input('why', v.why, 'maxlength="300"')) + '</section><p class="pur-line" data-pur-state role="status"></p>' + (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + '<div class="pur-main">' + btn('ret-save', 'إرسال المرتجع للاعتماد', 'primary') + '</div>';
  }
  function retSave() {
    var o = data.order, v = view, lines = o.lines.filter(function (l) { return n(v.f[l.id]) > 0; }), bad = !lines.length ? 'اكتب الكمية المرتجعة من صنف واحد على الأقل.' : v.why.trim().length < 3 ? 'اكتب سبب المرتجع.' : '';
    lines.forEach(function (l) { if (!bad && n(v.f[l.id]) > n(l.left)) bad = 'المرتجع من «' + l.item + '» أكبر من المتاح.'; });
    if (bad) { v.error = bad; return paint(); }
    send('return', { order_id: o.id, token: v.token, reason: v.why.trim(), lines: lines.map(function (l) { return { line_id: l.id, quantity: r3(v.f[l.id]) }; }) }, 'سُجّل المرتجع، ووصل للإدارة والمدير المالي', done);
  }
  function cancelView(v) { return head('إلغاء الطلبية ' + num(data.order.no), esc(data.order.supplier)) + '<section class="calm-card pur-pad pur-narrow"><p>لم يُضف شيء إلى المخزن أو إلى حساب المورد، والإلغاء يغلق الطلبية فقط.</p>' + field('سبب الإلغاء', input('why', v.why, 'maxlength="300"')) + (v.error ? '<p class="pur-err" role="alert">' + esc(v.error) + '</p>' : '') + btn('cancel-save', 'تأكيد الإلغاء', 'primary') + '</section>'; }
  function howView(v) { return head('شرح') + '<section class="calm-card pur-pad pur-narrow"><ul class="pur-how">' + HOW[v.id].map(function (x) { return '<li>' + x + '</li>'; }).join('') + '</ul></section>'; }
  function supplierView() { return '<div data-pur-supplier></div>'; }
  var VIEW = { list: listView, record: recordView, item: itemView, prices: pricesView, order: orderView, receive: receiveView, ret: retView, cancel: cancelView, how: howView, supplier: supplierView };

  /* the live words of a form: only what depends on what is being typed */
  function sums() {
    var r = root(), v = view, l, g;
    if (v.k === 'item') {
      l = lineOf(v); var f = v.f, u = l ? n(l.units) : 0, p = l ? packName(l) : 'العبوة';
      r.querySelector('[data-pur-packs]').textContent = l ? 'العدد (' + p + ')' : 'العدد'; r.querySelector('[data-pur-cost]').textContent = l ? 'سعر شراء ' + (p === 'علبة' ? 'العلبة' : p === 'قطعة' ? 'القطعة' : 'الـ' + p) : 'سعر الشراء';
      g = l && n(f.packs) > 0 && n(f.cost) > 0 && u > 0 ? figure(l) : null; r.querySelector('[data-pur-piece]').innerHTML = g ? dot([u > 1 ? 'سعر ' + esc(l.unit) + ': ' + egp(g.piece) : '', 'الإجمالي: ' + egp(g.total)]) : '';
    }
    if (v.k === 'receive') {
      var less = 0; data.order.lines.forEach(function (x) { var q = got(x), diff = typed(v.f[x.id].got) && q < n(x.quantity); if (diff) less++; r.querySelector('[data-pur-line="' + x.id + '"] [data-pur-why]').hidden = !diff; });
      r.querySelector('[data-pur-state]').innerHTML = less ? '<span class="calm-word wait">كمية مختلفة في ' + num(less) + ' من الأصناف</span>' : 'الكميات مطابقة للفاتورة';
    }
    if (v.k === 'ret') { l = data.order.lines.filter(function (x) { return n(v.f[x.id]) > 0; }).length; r.querySelector('[data-pur-state]').innerHTML = l ? 'مرتجع من ' + num(l) + ' من الأصناف. يُخصم بعد الاعتماد.' : ''; }
  }
  function changed(e) {
    var t = e.target, k = t.name, v = view; if (!v || !k || !t.closest('.pur')) return; var id = t.getAttribute('data-line'), val = t.type === 'checkbox' ? t.checked : t.value;
    if (v.k === 'list' && k === 'q') { v.q = val; if (e.type === 'input') { paint(); var q = box.querySelector('[name=q]'); if (q) { q.focus(); q.setSelectionRange(q.value.length, q.value.length); } } return; }
    if (v.error) { v.error = ''; var er = box.querySelector('.pur-err'); if (er) er.remove(); }
    if (v.k === 'record') v.f[k] = val; else if (v.k === 'item') { v.f[k] = val; if (k === 'medicine') { if (val && !v.f.touched) { v.f.category = v.f.category || 'أدوية'; } return paint(); } } else if (v.k === 'receive') { v.f[id][k] = val; } else if (v.k === 'ret') { if (k === 'back') v.f[id] = val; else v.why = val; } else if (v.k === 'cancel') v.why = val; else if (v.k === 'order') v.note = val;
    else if (v.k === 'prices') { v.price = val; var i = data.prices.items.filter(function (x) { return x.item_id === v.edit; })[0], g = r2(n(val) - n(i.cost)); box.querySelector('[data-pur-gain]').innerHTML = n(val) > 0 ? (g < 0 ? '<span class="pur-warn">أقل من سعر الشراء بمقدار ' + egp(-g) + '</span>' : '<small>الربح في الوحدة</small><b>' + egp(g) + '</b>') : ''; return; }
    if (v.k === 'item' || v.k === 'receive' || v.k === 'ret') sums();
  }
  function click(e) {
    var b = e.target.closest && e.target.closest('[data-pur]'); if (!b || busy) return; var a = b.getAttribute('data-pur'), id = b.getAttribute('data-id'), v = view, o = data.order, f = {};
    if (a === 'close') return close(); if (a === 'back') return back(); if (a === 'how') return go({ k: 'how', id: id }); if (a === 'retry') return load(v.k, v.id);
    if (a === 'step') { v.step = v.step === id ? 'all' : id; return paint(); }
    if (a === 'order') { trail.push(v); view = null; return load('order', id); }
    if (a === 'prices') { trail.push(v); view = null; return load('prices'); }
    if (a === 'record') { var dr = draft(); trail.push(v); view = dr; data.context = null; paint(true); return rpc('context').then(function (c) { data.context = c; if (view === dr) paint(); }, function (x) { if (view !== dr) return; dr.error = said(x); root().innerHTML = head('تسجيل فاتورة مورد') + note('no', 'bad', 'تعذر فتح <em>الشاشة</em>', esc(dr.error)); }); }
    if (a === 'add') return go({ k: 'item', fresh: false, f: { units: '1', unit: 'قطعة', pack_unit: 'علبة' } });
    if (a === 'kind') { v.fresh = id === 'new'; v.error = ''; return paint(); }
    if (a === 'drop') { v.lines.splice(+id, 1); return paint(); }
    if (a === 'put') return put(); if (a === 'save') return save(); if (a === 'approve') return approve(id);
    if (a === 'edit') { v.edit = v.edit === id ? null : id; v.price = null; v.error = ''; return paint(); }
    if (a === 'receive') { o.lines.forEach(function (l) { f[l.id] = { got: String(r3(n(l.quantity) / (n(l.units) || 1))), reason: '', expiry: '', lot: '' }; }); return go({ k: 'receive', id: o.id, token: uuid(), f: f }); }
    if (a === 'receive-save') return receiveSave(); if (a === 'ret') return go({ k: 'ret', id: o.id, token: uuid(), f: f, why: '' }); if (a === 'ret-save') return retSave();
    if (a === 'cancel') return go({ k: 'cancel', id: o.id, why: '' });
    if (a === 'cancel-save') { if (v.why.trim().length < 3) { v.error = 'اكتب سبب الإلغاء.'; return paint(); } return send('cancel', { order_id: o.id, reason: v.why.trim() }, 'أُلغيت الطلبية', done); }
    if (a === 'ret-ok' || a === 'ret-no') { if (String(v.note || '').trim().length < 3) { v.error = a === 'ret-ok' ? 'اكتب ملاحظة المراجعة (3 حروف على الأقل).' : 'اكتب سبب الرفض.'; return paint(); }
      return send('return_review', { order_id: o.id, return_id: id, approve: a === 'ret-ok', note: v.note.trim() }, a === 'ret-ok' ? 'اعتُمد المرتجع وخُصم من حساب المورد' : 'رُفض المرتجع', done); }
    if (a === 'supplier') { go({ k: 'supplier', id: id }); var host = root().querySelector('[data-pur-supplier]');
      w.SSMPDLazy.css('assets/css/supplier-page.css?v=h-2febed9005e6').catch(function () {});
      return w.SSMPDLazy.script(['assets/js/finance/finance-supplier-page.js?v=h-23efd146a6f9']).then(function () { if (host.isConnected) w.SSMPDSupplierPage.mount(host, { only: id, onBack: back }); }, function (x) { toast(said(x), true); back(); }); }
  }

  /* ---------- where it is opened from ---------- */
  function open(id) { shell(); trail = []; data = {}; view = null; if (id) { trail = [{ k: 'list' }]; load('order', id); } else load('list'); }
  function waiting() { var x = (S && S.on && S.waiting) || {}; return [[n(x.receive), 'طلبية شراء بانتظار الاستلام'], [n(x.price), 'أصناف جديدة بانتظار سعر البيع'], [n(x.return_review), 'مرتجع للمورد بانتظار الاعتماد']].filter(function (p) { return p[0]; }); }
  function paintBar() {
    var tabs = d.getElementById('tabs-bar'), l = waiting(); if (!l.length || !tabs) { if (bar) { bar.remove(); bar = null; } return; }
    if (!bar || !bar.isConnected) { bar = d.createElement('div'); bar.className = 'pur-bar'; bar.setAttribute('role', 'status'); bar.setAttribute('dir', 'rtl'); bar.setAttribute('data-pur-bar', ''); bar.innerHTML = '<b></b><button type="button">عرض دورة الشراء ←</button>'; bar.querySelector('button').onclick = function () { open(); }; tabs.after(bar); }
    var t = l.map(function (p) { return p[1] + ' (' + p[0] + ')'; }).join(' · '), b = bar.querySelector('b'); if (b.textContent !== t) b.textContent = t;
  }
  function entry(host, where, html) { if (!host || !host.parentNode || host.parentNode.querySelector('[data-pur-entry]')) return; var t = d.createElement('div'); t.innerHTML = html; var b = t.firstChild; b.setAttribute('data-pur-entry', ''); b.addEventListener('click', function () { open(); }); host.parentNode.insertBefore(b, where === 'after' ? host.nextSibling : host); }
  function paintEntries() {
    if (!S || !S.on) { d.querySelectorAll('[data-pur-entry]').forEach(function (b) { b.remove(); }); return; }
    entry(d.querySelector('[data-inv-direct-invoice]'), 'before', '<button type="button" class="btn">دورة الشراء</button>');
    entry(d.querySelector('.nd [data-nd="myuse"]'), 'after', '<button type="button" class="nd-go2"><span><b>دورة الشراء</b><small>استلام الطلبيات واعتمادها، ومرتجع المورد</small></span></button>');
    entry(d.querySelector('[data-fc-page="suppliers"]'), 'before', '<button type="button" class="btn ghost pur-fin">دورة الشراء: الفواتير قبل الاستلام ←</button>');
  }
  function refresh(now) {
    if (reads && !now) return; reads = true; at = Date.now();
    return rpc('status').then(function (r) { S = r; }, function () { S = null; }).then(function () { reads = false; paintBar(); paintEntries(); });
  }
  function tick() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) { S = null; if (box) close(); paintBar(); return; }
    if (who !== a.id) { who = a.id; S = null; at = 0; if (box) close(); }
    if (Date.now() - at > 60000) refresh(); else { paintBar(); paintEntries(); }
  }
  w.SSMPDPurchaseCycle = { open: open, close: close, tick: tick };
  tick();
})(window, document);
