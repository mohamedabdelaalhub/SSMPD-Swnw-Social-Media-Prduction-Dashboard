/* «نظرة على المخزن» on all the stores (approved mockup 2026-12-28, docs/ui-references/mockups/2026-12-28-store-overview-all/; docs/SWNW-CALM-STYLE.md).
   The total on top, then one clear row per store (items with stock, items at the minimum, value at cost, «عرض المخزن»). One chosen store (hooks.one, the figures
   render-inventory.js computes for its own screen) has the same look: the total, the alerts and the items of that store, and no call to the server.
   Every figure of the stores and the total come from public.inventory_stores_overview (20261228150000), which gives each person the stores and the cost they already see;
   alerts, prices and quantities come from the snapshot the screen has already loaded. Read only, except «تمت المراجعة» (the button of the present screen).
   Loaded by render-inventory.js when the overview opens: SSMPDInventoryOverviewAll.mount(el, context, hooks). While the server does not have the function yet, hooks.off() opens
   one store. */
(function (w, d) {
  'use strict';
  if (w.SSMPDInventoryOverviewAll) return;
  var FIRST = 12, FOUND = 60, ALERTS = 3, LONG = 8;
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', more: '<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>', chev: '<path d="M6 9l6 6 6-6"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>',
    bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', down: '<path d="M12 4v11M7 11l5 5 5-5M5 20h14"/>', print: '<path d="M7 9V4h10v5M7 17H4V9h16v8h-3M7 14h10v6H7z"/>', home: '<path d="M4 20V10l8-6 8 6v10M9 20v-6h6v6"/>' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var x = Number(v); return isFinite(x) ? x : 0; }
  function n(v) { return num(v).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function m(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v) : num(v).toLocaleString('en-US', { maximumFractionDigits: 2 }); }
  var EGP = ' <span class="calm-u">ج.م</span>';
  function norm(v) { return String(v || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/\s+/g, ' ').trim(); }
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function icon(act, k, label) { return '<button type="button" class="calm-icon-btn" data-ova="' + act + '" aria-label="' + label + '">' + svg(k) + '</button>'; }
  function btn(cls, act, text, v) { return '<button type="button" class="' + cls + '" data-ova="' + act + '"' + (v != null ? ' data-v="' + esc(v) + '"' : '') + '>' + text + '</button>'; }
  function word(c, t) { return ' <span class="calm-word ' + c + '">' + t + '</span>'; }

  function mount(el, c, hooks) {
    var S = c.state, D = S.data, O = hooks.one || null, V = O ? null : D.__stores || null, ui = S.overviewAll = S.overviewAll || { q: '', alerts: false };
    var places = (D.locations || []).filter(function (l) { return l.can_view !== false; }), here = O && places.filter(function (l) { return l.id === D.location_id; })[0], hereName = here ? here.name : '';
    el.classList.add('ova-host');

    function head() {
      return '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<div class="ova-tt"><h2 tabindex="-1" data-inv-heading>نظرة على المخزن</h2><small>الحسابات › المخازن</small></div>' +
        '<div class="ova-hx">' + btn('calm-btn outline', 'place', '<span>المكان: ' + (O ? esc(hereName) : 'كل المخازن (' + n(places.length) + ')') + '</span>' + svg('chev')) + btn('calm-btn quiet', 'how', 'إزاي؟') + '</div>' + icon('more', 'more', 'المزيد') + icon('back', 'x', 'إغلاق') + '</header>';
    }
    function shell(body) { el.innerHTML = '<div class="calm calm-one ova" dir="rtl">' + head() + body + '</div>'; }
    function load() {
      shell('<p class="ova-wait" role="status">جارٍ التحميل…</p>');
      c.rpc('inventory_stores_overview').then(function (r) {
        if (!el.isConnected || S.data !== D) return;
        if (!r || !Array.isArray(r.stores)) return hooks.off();
        V = D.__stores = r; draw();
      }).catch(function (e) {
        if (!el.isConnected || S.data !== D) return;
        if (e && (e.code === 'PGRST202' || e.code === '42883')) return hooks.off();
        shell('<section class="calm-note no" role="alert"><span class="calm-cir">' + svg('bad') + '</span><h3>تعذر تحميل <em>أرقام المخازن</em></h3><p>أعد المحاولة، أو اختر مخزنًا من «المكان».</p><div class="calm-acts">' + btn('calm-go', 'retry', 'إعادة المحاولة') + '</div></section>');
      });
    }

    // filled stores first, the biggest first; the empty ones stay, each in its own row
    function stores() { return V.stores.slice().sort(function (a, b) { return (num(b.in_stock) > 0) - (num(a.in_stock) > 0) || num(b.value) - num(a.value) || num(b.in_stock) - num(a.in_stock); }); }
    function branches() { var seen = {}; V.stores.forEach(function (s) { if (s.branch_name) seen[s.branch_name] = 1; }); return Object.keys(seen).length > 1; }
    function named(s) { return esc(s.name) + (s.kind === 'central' && !/رئيسي|مركزي/.test(s.name) ? ' (الرئيسي)' : ''); }
    function cell(cls, label, v) { return '<span class="' + cls + '"><i>' + label + '</i>' + v + '</span>'; }

    function hero() {
      var t = O || V.total, cost = t.value != null, part = !O && cost && num(t.cost_stores) < V.stores.length;
      function step(k, v, label) { return '<button type="button" data-ova="kpi" data-v="' + k + '"' + (num(v) ? '' : ' class="zero"') + '><b>' + n(v) + '</b>' + label + '</button>'; }
      return '<section class="calm-card calm-hero" data-box="total">' + (cost ? '<small>قيمة المخزون بالتكلفة في ' + (O ? esc(hereName) : 'كل المخازن') + '</small>' + btn('ova-big', 'kpi', '<b data-total>' + m(t.value) + '</b>' + EGP, 'value') +
          '<p>' + btn('ova-lk', 'kpi', 'ربح مبيعات مسجل <b data-profit>' + m(t.profit) + ' ج.م</b>', 'sales') + (part ? '<span data-part>الإجمالي لـ ' + n(t.cost_stores) + ' من ' + n(V.stores.length) + ' مخازن، وفق صلاحية التكلفة لديك</span>' : '') + '</p>' : '') +
        '<div class="calm-steps' + (cost ? '' : ' first') + '">' + step('items', (O || V).items, 'أصناف نشطة') + step('low', t.low, 'أصناف عند الحد الأدنى') + step('expiring', t.expiring, 'قرب انتهاء الصلاحية') + step('pending', (O || V).pending, 'طلبات معلقة') + step('counts', t.counts, 'جرد مفتوح / متأخر') + '</div></section>';
    }
    function storeCard() {
      var cost = V.total.value != null, b = branches();
      return '<section class="calm-card" data-box="stores"><div class="calm-lh"><h3>المخازن <span class="calm-u">' + n(V.stores.length) + '</span></h3></div><div class="ova-r ova-s hd' + (cost ? '' : ' nc') + '"><span>المخزن</span><span>أصناف بها رصيد</span><span>عند الحد الأدنى</span>' + (cost ? '<span>القيمة بالتكلفة</span>' : '') + '<span></span></div>' +
        stores().map(function (s) {
          return '<div class="ova-r ova-s' + (cost ? '' : ' nc') + '" data-store="' + esc(s.id) + '"><h4>' + named(s) + (num(s.in_stock) ? '' : word('', 'لا يوجد رصيد')) + (b && s.branch_name ? '<small>' + esc(s.branch_name) + '</small>' : '') + '</h4>' + cell('c1', 'أصناف بها رصيد: ', n(s.in_stock)) + cell('c2', 'عند الحد الأدنى: ', n(s.low)) +
            (cost ? '<span class="pr">' + (s.value == null ? '—' : m(s.value) + EGP) + '<i>القيمة بالتكلفة</i></span>' : '') + '<span class="ac">' + btn('calm-go', 'open', 'عرض المخزن', s.id) + '</span></div>';
        }).join('') + '</section>';
    }
    function alerts() {
      var list = D.alerts || [], few = ui.alerts ? list : list.slice(0, ALERTS); if (!list.length) return '';
      return '<section class="calm-note wait" data-box="alerts"><span class="calm-cir">' + svg('bad') + '</span><h3>تنبيهات <em>تحتاج متابعة</em> <span class="calm-u">' + n(list.length) + '</span></h3><div class="ova-al">' +
        few.map(function (a) { return '<div><span>' + esc(a.message) + '</span>' + (D.can_manage ? btn('calm-btn quiet', 'done', 'تمت المراجعة', a.id) : '') + '</div>'; }).join('') + '</div>' +
        (list.length > ALERTS && !ui.alerts ? '<div class="calm-acts">' + btn('calm-go', 'alerts', 'كل التنبيهات (' + n(list.length) + ')') + '</div>' : '') + '</section>';
    }
    // one item over all the person's stores
    function items() {
      if (V.__items) return V.__items;
      var name = {}, at = {}, near = {}, held = {}; V.stores.forEach(function (s) { name[s.id] = s.name; }); (V.expiry || []).forEach(function (x) { near[x.item_id] = Math.round((Date.parse(x.expiry_date) - Date.parse(V.today)) / 864e5); });
      (D.balances || []).forEach(function (b) { if (name[b.location_id]) held[b.item_id] = 1; if (name[b.location_id] && Math.abs(num(b.quantity)) >= 0.0005) (at[b.item_id] = at[b.item_id] || []).push({ name: name[b.location_id], q: num(b.quantity) }); });
      return (V.__items = (D.items || []).map(function (i) { var a = (at[i.id] || []).sort(function (x, y) { return y.q - x.q; }); return { i: i, at: a, total: a.reduce(function (s, x) { return s + x.q; }, 0), days: near[i.id], held: !!held[i.id], key: norm(i.name + ' ' + (i.sku || '')) }; }));
    }
    // one store: the balance and the expiry the present screen shows
    function oneItems() { return O.list || (O.list = (D.items || []).map(function (i) { var x = O.expiry(i.id); return { i: i, at: [], total: num(i.on_hand), days: x == null ? undefined : x, held: true, key: norm(i.name + ' ' + (i.sku || '')) }; })); }
    function hits() { var q = norm(ui.q), all = O ? oneItems() : items(); return q ? all.filter(function (x) { return x.key.indexOf(q) >= 0; }) : all; }
    function itemRows() {
      var all = hits(), some = all.slice(0, norm(ui.q) ? FOUND : FIRST);
      if (!all.length) return '<div class="calm-empty"><b>' + (ui.q ? 'لا يوجد صنف مطابق' : 'لا توجد أصناف بعد') + '</b>' + (ui.q ? 'اكتب جزءًا من الاسم أو الكود' : '') + '</div>';
      return some.map(function (x) {
        var i = x.i, min = num(i.minimum_quantity), tags = (min > 0 && x.held && x.total <= min ? word('wait', 'عند الحد الأدنى') : '') + (x.days == null ? '' : word('wait', x.days < 0 ? 'منتهي منذ ' + n(-x.days) + ' يوم' : 'ينتهي خلال ' + n(x.days) + ' يوم'));
        return '<div class="ova-r ova-i" data-item="' + esc(i.id) + '"><h4>' + esc(i.name) + tags + (O ? '' : '<small>' + (x.at.length ? x.at.map(function (a) { return esc(a.name) + ': ' + n(a.q); }).join(' · ') : 'غير متوفر في أي مخزن') + '</small>') + '</h4>' +
          cell('c1', (O ? 'الرصيد' : 'الرصيد الكلي') + ': ', n(x.total) + ' ' + esc(i.base_unit)) + cell('c2', 'الحد الأدنى: ', n(min)) + '<span class="pr">' + m(i.current_sale_price) + EGP + '<i>سعر البيع</i></span></div>';
      }).join('') + '<div class="ova-ft"><span>' + (norm(ui.q) ? (all.length > FOUND ? 'أول ' + n(FOUND) + ' من ' : '') + n(all.length) + ' نتيجة' : 'أول الأصناف حسب الاسم') + '</span>' + btn('calm-go', 'kpi', 'كل الأصناف', 'items') + '</div>';
    }
    function draw() {
      shell(hero() + (O ? '' : storeCard()) + alerts() + '<label class="calm-search">' + svg('find') + '<input type="search" data-ova-q placeholder="ابحث في الأصناف" aria-label="' + (O ? 'ابحث في الأصناف' : 'ابحث في أصناف كل المخازن') + '" autocomplete="off" value="' + esc(ui.q) + '"></label>' +
        '<section class="calm-card" data-box="items"><div class="calm-lh"><h3>ملخص المخزون</h3></div><div class="ova-r ova-i hd"><span>الصنف</span><span>' + (O ? 'الرصيد' : 'الرصيد الكلي') + '</span><span>الحد الأدنى</span><span>سعر البيع</span></div><div data-rows aria-live="polite">' + itemRows() + '</div></section>' + (O ? '<div hidden>' + O.table + '</div>' : ''));
      el.querySelector('[data-ova-q]').oninput = function (e) { ui.q = e.target.value; el.querySelector('[data-rows]').innerHTML = itemRows(); };
    }

    /* ---------- windows: → and ✕, Esc, or a press outside close them ---------- */
    function win(title, body, foot) {
      var h = d.createElement('div'), from = d.activeElement; h.className = 'calm calm-one ova ova-win'; h.dir = 'rtl';
      h.innerHTML = '<dialog class="calm-dlg" aria-label="' + esc(title) + '"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-shut aria-label="رجوع">' + svg('back') + '</button><h3>' + esc(title) + '</h3><button type="button" class="calm-icon-btn" data-shut aria-label="إغلاق">' + svg('x') + '</button></div>' + body + (foot || '') + '</dialog>';
      d.body.appendChild(h); var g = h.firstChild;
      function shut() { h.remove(); if (from && from.isConnected) from.focus(); }
      g.addEventListener('cancel', function (e) { e.preventDefault(); shut(); }); g.addEventListener('click', function (e) { if (e.target === g || e.target.closest('[data-shut]')) return shut(); var b = e.target.closest('[data-ova]'); if (!b) return; shut(); act(b.dataset.ova, b.dataset.v); });
      if (g.showModal) g.showModal(); else g.setAttribute('open', ''); return g;
    }
    function menu(rows) { return '<div class="ova-mn">' + rows.join('') + '</div>'; }
    function placeWin() {
      var rows = places.map(function (l) { return { t: (l.branch_name ? l.branch_name + ' / ' : '') + l.name, h: btn(here === l ? 'on' : '', 'open', esc((l.branch_name ? l.branch_name + ' / ' : '') + l.name), l.id) }; });
      var g = win('المكان', (places.length > LONG ? '<div class="calm-dlg-b"><input type="search" class="calm-input" data-find placeholder="اكتب اسم المخزن" aria-label="اكتب اسم المخزن"></div>' : '') + menu((O ? (places.length > 1 ? [btn('', 'all', 'كل المخازن (' + n(places.length) + ')')] : []) : ['<button type="button" class="on" data-shut aria-current="true">كل المخازن (' + n(places.length) + ')</button>']).concat(rows.map(function (r) { return r.h; }))));
      var f = g.querySelector('[data-find]'); if (f) f.oninput = function () { var q = norm(f.value); g.querySelectorAll('[data-ova="open"]').forEach(function (b, k) { b.hidden = !!q && norm(rows[k].t).indexOf(q) < 0; }); };
    }
    // a figure of several stores: which store?
    var ASK = { low: ['low', 'أصناف عند الحد الأدنى'], expiring: ['expiring', 'قرب انتهاء الصلاحية'], counts: ['counts', 'جرد مفتوح / متأخر'] };
    function askStore(k) {
      var some = V.stores.filter(function (s) { return num(s[ASK[k][0]]) > 0; }).sort(function (a, b) { return num(b[ASK[k][0]]) - num(a[ASK[k][0]]); });
      win(ASK[k][1], some.length ? '<div class="calm-dlg-b"><p>اختر المخزن لعرض قائمته.' + (k === 'low' ? ' القائمة تشمل أيضًا الأصناف التي لم تدخل المخزن من قبل.' : '') + '</p></div>' + menu(some.map(function (s) { return btn('', 'open-' + k, '<span>' + named(s) + '</span><b>' + n(s[ASK[k][0]]) + '</b>', s.id); })) : '<div class="calm-empty">لا توجد بيانات في أي مخزن</div>');
    }
    function how() {
      if (O) return win('شرح الشاشة', '<div class="calm-dlg-b"><p>الرصيد والحركات والجرد تخص المخزن المختار من «المكان».</p>' + (places.length > 1 ? '<p>«كل المخازن» من «المكان» يعرض كل المخازن المسموح لك بها.</p>' : '') + '<p>اضغط أي رقم في الأعلى لعرض قائمته.</p><p>«عند الحد الأدنى» يشمل كل صنف له حد أدنى ورصيده في هذا المخزن مساوٍ له أو أقل، حتى إذا لم يدخل المخزن من قبل.</p><p>«ربح مبيعات مسجل» يُحسب من آخر 500 حركة في المخزن. القيمة والربح لمن لديه صلاحية التكلفة.</p></div>');
      win('شرح الشاشة', '<div class="calm-dlg-b"><p>لكل مخزن صف مستقل، والرقم الكبير في الأعلى هو مجموع الصفوف.</p><p>«عرض المخزن» أو «المكان» يفتح شاشة المخزن وحده. الرصيد والحركات والجرد فيها تخص المخزن المختار.</p>' +
        '<p>«عند الحد الأدنى» يُحسب لكل مخزن على حدة، ويشمل فقط الأصناف التي سبق تسجيل حركة لها فيه. الصنف الذي وصل للحد الأدنى في مخزنين يُحسب مرتين في الإجمالي.</p><p>شاشة المخزن الواحد تحسب أيضًا الأصناف التي لم تدخل المخزن من قبل، لذلك قد يكون رقمها أكبر.</p><p>في ملخص المخزون تُقارن كمية الصنف في كل المخازن معًا بالحد الأدنى.</p><p>«ربح مبيعات مسجل» يُحسب من آخر 500 حركة في كل مخزن.</p><p>تظهر المخازن المسموح لك بها فقط. القيمة والربح لمن لديه صلاحية التكلفة.</p></div>');
    }
    function more() {
      win('المزيد', menu([btn('', 'excel', svg('down') + 'تصدير Excel'), btn('', 'print', svg('print') + 'طباعة / PDF'), ].concat(places.length > 1 ? [btn('', 'search', svg('find') + 'البحث في كل المخازن')] : []).concat(D.can_setup ? [btn('', 'structure', svg('home') + 'إدارة الفروع والمخازن')] : [])));
    }
    function excel() {
      if (!V) return; if (!w.XLSX && w.SSMPDXlsx && !excel.wait) { excel.wait = 1; w.SSMPDXlsx.ready().then(excel, excel); return; } excel.wait = 0;
      if (!w.XLSX) return w.print();
      var X = w.XLSX, wb = X.utils.book_new(), cost = V.total.value != null, t = V.total; wb.Workbook = { Views: [{ RTL: true }] };
      X.utils.book_append_sheet(wb, X.utils.aoa_to_sheet([['المخزن', 'الفرع', 'أصناف بها رصيد', 'عند الحد الأدنى', 'قرب انتهاء الصلاحية', 'جرد مفتوح / متأخر'].concat(cost ? ['القيمة بالتكلفة', 'ربح مبيعات مسجل'] : [])].concat(
        stores().map(function (s) { return [s.name, s.branch_name || '', num(s.in_stock), num(s.low), num(s.expiring), num(s.counts)].concat(cost ? [s.value == null ? '—' : num(s.value), s.profit == null ? '—' : num(s.profit)] : []); }),
        [['الإجمالي', '', '', num(t.low), num(t.expiring), num(t.counts)].concat(cost ? [num(t.value), num(t.profit)] : [])])), 'المخازن');
      X.utils.book_append_sheet(wb, X.utils.aoa_to_sheet([['الصنف', 'الرصيد الكلي', 'الوحدة', 'الحد الأدنى', 'سعر البيع', 'أماكن الرصيد']].concat(hits().map(function (x) { return [x.i.name, x.total, x.i.base_unit, num(x.i.minimum_quantity), num(x.i.current_sale_price), x.at.map(function (a) { return a.name + ': ' + n(a.q); }).join(' · ')]; }))), 'ملخص المخزون');
      X.writeFile(wb, 'Swnw-overview-all.xlsx');
    }

    function act(a, v) {
      if (a === 'back') { if (w.SSMPDBackNav && w.SSMPDBackNav.back()) return; var h = d.querySelector('[data-acs-go="overview"]'); if (h) h.click(); }
      else if (a === 'place') placeWin(); else if (a === 'how') how(); else if (a === 'more') more(); else if (a === 'retry') load();
      else if (a === 'all') hooks.all(); else if (a === 'open') { if (here && here.id === v) return; hooks.open(v); } else if (/^open-/.test(a)) hooks.open(v, a.slice(5));
      else if (a === 'kpi') { if (O) hooks.kpi(v === 'value' ? 'items' : v); else if (v === 'value') { var s = el.querySelector('[data-box="stores"]'); if (s && s.scrollIntoView) s.scrollIntoView({ block: 'start' }); } else if (ASK[v]) askStore(v); else hooks.kpi(v); }
      else if (a === 'alerts') { ui.alerts = true; draw(); }
      else if (a === 'done') c.rpc('inventory_resolve_alert', { p_id: v }).then(c.refresh).catch(c.fail);
      else if (a === 'excel') { if (O) hooks.excel(); else excel(); } else if (a === 'print') w.print(); else if (a === 'search') hooks.search(); else if (a === 'structure') c.navigate('structure');
    }
    el.onclick = function (e) { var b = e.target.closest('[data-ova]'); if (b && el.contains(b)) act(b.dataset.ova, b.dataset.v); };
    if (O || V) draw(); else load();
  }
  w.SSMPDInventoryOverviewAll = { mount: mount };
})(window, document);
