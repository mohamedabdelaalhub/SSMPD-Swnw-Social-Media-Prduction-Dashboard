/* «المخازن» (the owner approved the picture 2026-12-26): every store with the value of its goods, what is inside a store, adding a store and editing it.
   Lazy (?v=1): «الحسابات ← الأستاذ العام ← المخازن» and «المخازن وقيمتها» in the inventory header open it.
   «حساب لكل مخزن»: a preview only, store_accounts_preview (20270103230000), for the financial manager and the general manager.
   Server: inventory_stores (20270103210000). Nothing here moves goods or writes an entry. */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v, most) { return Number(v || 0).toLocaleString('en-US', { maximumFractionDigits: most == null ? 2 : most }); }
  function two(v) { return Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }); }
  function ltr(v) { return '<bdi dir="ltr">' + v + '</bdi>'; }
  function amt(v) { return ltr(n(v)) + ' <span class="calm-u">ج.م</span>'; }
  function kinds(v) { v = Number(v) || 0; var r = v % 100; return !v ? 'لا توجد أصناف' : v === 1 ? 'صنف واحد' : v === 2 ? 'صنفان' : n(v) + (r >= 3 && r <= 10 ? ' أصناف' : ' صنف'); }
  function expiry(v) { var m = /^(\d{4})-(\d{2})/.exec(v || ''); return m ? m[2] + '/' + m[1] : ''; }
  function plain(s) { return String(s || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي'); }
  function place(s) { return s.branch || 'المركز كله'; }
  function rpc(action, p) { return ask('inventory_stores', { p_action: action, p: p || {} }); }
  function ask(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال بالسيرفر'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حدث خطأ'); return r ? r.data : null; });
  }
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + p + '"/></svg>'; }
  function search(label) { return '<label class="calm-search"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg><input type="search" placeholder="' + label + '" aria-label="' + label + '"></label>'; }
  var BACK = '<button type="button" class="calm-icon-btn" data-sto-back aria-label="رجوع">' + svg('M5 12h14M13 6l6 6-6 6') + '</button>', X = svg('M6 6l12 12M18 6L6 18');

  /* the printed sheet and the Excel file hold what the screen shows, with the same total */
  var HEAD = ['م', 'الصنف', 'الكود', 'الوحدة', 'الصلاحية', 'الكمية', 'متوسط التكلفة', 'القيمة'];
  function printHtml(s) {
    var P = w.SSMPDPrint, e = P.esc, t = 'رصيد ' + s.name;
    return P.documentHtml(t, P.flow(P.title(t) + P.meta([['الفرع', place(s)], ['تاريخ الطباعة', P.stamp(new Date()), 1], ['عدد الأصناف', n(s.items), 1]]) +
      P.table(HEAD, s.rows.map(function (r, i) { return '<tr>' + [i + 1, e(r.item), ltr(e(r.code || '—')), e(r.unit), ltr(expiry(r.expiry) || '—'), ltr(n(r.quantity, 3)), ltr(two(r.cost)), ltr(two(r.value))].map(function (c, k) { return '<td' + (k === 1 ? ' class="n"' : k ? '' : ' style="width:6%"') + '>' + c + '</td>'; }).join('') + '</tr>'; }),
        '<tr><td colspan="7"><b>الإجمالي</b></td><td><b>' + ltr(two(s.value)) + '</b></td></tr>')));
  }
  function workbook(XLSX, s) {
    var wb = XLSX.utils.book_new(), ws = XLSX.utils.aoa_to_sheet([['رصيد ' + s.name], ['الفرع', place(s)], ['التاريخ', new Date(s.at || Date.now()).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' })], HEAD]
      .concat(s.rows.map(function (r, i) { return [i + 1, r.item, r.code || '', r.unit, expiry(r.expiry), Number(r.quantity), Number(r.cost), Number(r.value)]; }), [['', 'الإجمالي', '', '', '', '', '', Number(s.value)]]));
    ws['!cols'] = [5, 36, 13, 11, 11, 11, 14, 14].map(function (x) { return { wch: x }; });
    XLSX.utils.book_append_sheet(wb, ws, String(s.name).replace(/[\[\]:*?\/\\]/g, ' ').trim().slice(0, 28) || 'مخزن'); wb.Workbook = { Views: [{ RTL: true }] }; return wb;
  }

  function open(o) {
    o = o || {};
    var root = d.createElement('div'), before = d.activeElement, data = null, store = null, view = 'list', seq = 0, q = '';
    root.className = 'calm calm-one sto'; root.setAttribute('dir', 'rtl'); root.setAttribute('data-sto', '');
    root.innerHTML = '<dialog class="sto-page" aria-labelledby="sto-t"><div class="sto-in"><header class="calm-top">' + BACK + '<h2 id="sto-t">المخازن</h2><button type="button" class="calm-icon-btn" data-sto-x aria-label="إغلاق">' + X + '</button></header><div class="sto-b" data-sto-body></div><p class="calm-word no sto-c" data-sto-err role="alert" hidden></p></div></dialog>';
    d.body.appendChild(root);
    var page = root.querySelector('.sto-page'), box = root.querySelector('[data-sto-body]'), title = root.querySelector('h2');
    function err(m) { var e = root.querySelector('[data-sto-err]'); e.hidden = !m; e.textContent = m || ''; }
    function close() { seq++; root.remove(); if (before && before.focus) before.focus(); }
    function back() { err(''); if (view !== 'list') { seq++; list(); } else close(); }
    function wait() { box.innerHTML = '<p class="sto-m sto-c" role="status">جارٍ التحميل…</p>'; }
    function failed(e, again) { box.innerHTML = '<section class="calm-card calm-empty"><b>تعذر فتح الشاشة</b><p>' + esc(e.message) + '</p><button type="button" class="calm-btn outline" data-sto-again>إعادة المحاولة</button></section>'; box.querySelector('[data-sto-again]').onclick = again; }
    function said(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, 'success'); }

    function load() { var my = ++seq; view = 'list'; title.textContent = 'المخازن'; wait(); rpc('list').then(function (r) { if (my !== seq) return; data = r; list(); }, function (e) { if (my === seq) failed(e, load); }); }
    function hero() {
      var goods = Number(data.value) + Number(data.moving || 0), gap = Math.round((goods - Number(data.ledger || 0)) * 100) / 100;
      return '<section class="calm-card calm-hero"><small>قيمة البضاعة في ' + (data.all ? 'كل المخازن' : 'المخازن المسموح لك بعرضها') + '</small><b>' + amt(goods) + '</b>' +
        (data.all ? '<p>' + (Number(data.moving) > 0 ? 'منها ' + ltr(n(data.moving)) + ' ج.م في الطريق بين مخزنين<br>' : '') + 'رقم المخزون في الحسابات: ' + ltr(n(data.ledger)) + ' ج.م، ' + (gap ? '<span class="calm-word wait">الفرق ' + ltr(n(Math.abs(gap))) + ' ج.م</span>' : 'لا يوجد فرق') + '</p>' : '') +
        (o.statement || data.all ? '<div class="sto-hx">' + (o.statement ? '<button type="button" class="calm-go" data-sto-statement>كشف حساب المخزون</button>' : '') + (data.all ? '<button type="button" class="calm-go" data-sto-accounts>حساب لكل مخزن</button>' : '') + '</div>' : '') + '</section>';
    }
    function list() {
      view = 'list'; store = null; title.textContent = 'المخازن';
      box.innerHTML = hero() + '<div class="sto-tools">' + search('ابحث باسم المخزن') + (data.can_save ? '<button type="button" class="calm-btn primary" data-sto-add>إضافة مخزن</button>' : '') + '</div><section class="calm-card" data-sto-list></section>';
      var host = box.querySelector('[data-sto-list]'), input = box.querySelector('input'), st = box.querySelector('[data-sto-statement]'), add = box.querySelector('[data-sto-add]');
      function draw() {
        q = input.value; var t = plain(q.trim()), got = data.stores.filter(function (s) { return !t || plain(s.name + ' ' + place(s)).indexOf(t) >= 0; });
        host.innerHTML = '<div class="calm-lh"><h3>المخازن <span class="calm-u">' + n(got.length) + '</span></h3>' + (w.SSMPDDashboardHelp ? '<button type="button" class="calm-btn quiet" data-sto-how>شرح</button>' : '') + '</div>' +
          (got.length ? got.map(function (s) {
            return '<div class="sto-row" data-sto-store="' + esc(s.id) + '"><h4>' + esc(s.name) + ' <span class="calm-word' + (s.active ? ' ok">يعمل' : '">موقوف') + '</span></h4><b class="calm-amt">' + amt(s.value) + '</b><p>' + esc(place(s)) + ' · ' + (s.central ? 'المخزن المركزي' : s.main ? 'رئيسي' : 'فرعي') + ' · ' + kinds(s.items) + (s.notes ? '<br>' + esc(s.notes) : '') + '</p>' +
              '<div class="calm-acts"><button type="button" class="calm-go" data-sto-open="' + esc(s.id) + '">عرض الأصناف</button>' + (data.can_save ? '<button type="button" class="calm-btn quiet" data-sto-edit="' + esc(s.id) + '">تعديل</button>' : '') + '</div></div>';
          }).join('') : '<p class="sto-m sto-c sto-none">' + (data.stores.length ? 'لا يوجد مخزن بهذا الاسم' : 'لا توجد مخازن هنا') + '</p>');
        var how = host.querySelector('[data-sto-how]'); if (how) how.onclick = function () { close(); w.SSMPDDashboardHelp.open('stores-screens'); };
        host.querySelectorAll('[data-sto-open]').forEach(function (b) { b.onclick = function () { stock(b.getAttribute('data-sto-open')); }; });
        host.querySelectorAll('[data-sto-edit]').forEach(function (b) { b.onclick = function () { form(data.stores.find(function (s) { return s.id === b.getAttribute('data-sto-edit'); })); }; });
      }
      input.value = q; input.oninput = draw; draw(); if (st) st.onclick = function () { close(); o.statement(); }; var ac = box.querySelector('[data-sto-accounts]'); if (ac) ac.onclick = accounts; if (add) add.onclick = function () { form(null); };
    }

    /* one account per store: what each store would take from today's single account. Nothing is posted from here */
    function accounts() {
      var my = ++seq; err(''); view = 'accounts'; title.textContent = 'حساب لكل مخزن'; wait();
      ask('store_accounts_preview', {}).then(function (r) { if (my === seq) split(r); }, function (e) { if (my === seq) failed(e, accounts); });
    }
    function split(r) {
      var N = r.needs || {}, gap = Number(r.difference), word = function (t) { return ' · <span class="calm-word wait">' + t + '</span>'; }, need = [
        N.opening_entry && 'اعتماد قيد الرصيد الافتتاحي للمخزون: يطلبه المحاسب أو المدير المالي، ويعتمده المدير العام.',
        N.approver && 'تحديد من يعتمد الجرد في المخازن التي ليس لها مسؤول (' + n(N.approver) + ')، من «إدارة الفروع والمخازن».',
        N.count && 'جرد فعلي معتمد لكل مخزن به بضاعة (' + n(N.count) + ').', N.below_zero && 'مراجعة الأرصدة الأقل من الصفر (' + n(N.below_zero) + ').',
        N.no_cost && 'تسجيل تكلفة الأرصدة التي ليس لها تكلفة (' + n(N.no_cost) + ').', N.moving && 'استلام البضاعة التي في الطريق بين مخزنين.', N.unread && 'تحديد مخزن القيود التي لا يظهر مخزنها.'].filter(Boolean);
      function row(name, v, text, key) { return '<div class="sto-row" data-sto-acc="' + esc(key) + '"><h4>' + esc(name) + '</h4><b class="calm-amt">' + amt(v) + '</b><p>' + text + '</p></div>'; }
      box.innerHTML = '<section class="calm-card calm-hero"><small>رصيد المخزون في الحسابات اليوم</small><b>' + amt(r.ledger) + '</b><p>مجموع المخازن بعد التقسيم: ' + ltr(n(r.total)) + ' ج.م، ' + (gap ? '<span class="calm-word wait">الفرق ' + ltr(n(gap)) + ' ج.م</span>' : 'لا يوجد فرق') + '<br>' + (r.on ? 'الحسابات المستقلة تعمل.' : 'معاينة فقط، ولم يُسجَّل أي قيد.') + '</p></section>' +
        '<section class="calm-card"><div class="calm-lh"><h3>رصيد بداية كل مخزن <span class="calm-u">' + n(r.stores.length) + '</span></h3>' + (w.SSMPDDashboardHelp ? '<button type="button" class="calm-btn quiet" data-sto-how>شرح</button>' : '') + '</div>' + r.stores.map(function (s) {
          return row(s.name, s.opening, 'حساب ' + ltr(esc(s.account)) + ' · قيمة البضاعة ' + ltr(n(s.goods)) + ' ج.م' + (Number(s.waiting) ? word('بانتظار القيد الافتتاحي ' + ltr(n(s.waiting)) + ' ج.م') : '') + (Number(s.difference) ? word('الفرق ' + ltr(n(s.difference)) + ' ج.م') : '') +
            (s.items ? (s.counted_at ? ' · آخر جرد معتمد ' + ltr(new Date(s.counted_at).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' })) : word(s.counting ? 'الجرد مفتوح' : 'لم يُجرد')) + (s.approvers.length ? '' : word('لا يوجد من يعتمد الجرد')) : ''), s.id);
        }).join('') + (Number(r.moving) ? row('بضاعة في الطريق بين مخزنين', r.moving, 'تبقى في الحساب العام حتى الاستلام', 'moving') : '') +
        (r.unread_from.length ? row('قيود لا يظهر مخزنها', r.unread, 'عدد القيود: ' + n(r.unread_from.reduce(function (t, u) { return t + Number(u.entries); }, 0)) + '، وتبقى في الحساب العام', 'unread') : '') + '</section>' +
        '<section class="calm-card" data-sto-needs><div class="calm-lh"><h3>المطلوب قبل فصل الحسابات</h3></div><ul class="sto-ul">' + (need.length ? need : ['لا يوجد مطلوب. يبدأ الفصل بقرار منفصل.']).map(function (t) { return '<li>' + t + '</li>'; }).join('') + '</ul></section>';
      var how = box.querySelector('[data-sto-how]'); if (how) how.onclick = function () { close(); w.SSMPDDashboardHelp.open('store-accounts'); };
    }

    function stock(id) {
      var my = ++seq, s = data.stores.find(function (x) { return x.id === id; }); err(''); view = 'stock'; title.textContent = s.name; wait();
      rpc('stock', { id: id }).then(function (r) { if (my !== seq) return; store = r; goods(); }, function (e) { if (my === seq) failed(e, function () { stock(id); }); });
    }
    function goods() {
      var none = !store.rows.length;
      box.innerHTML = '<section class="calm-card calm-hero"><small>قيمة المخزون الآن</small><b>' + amt(store.value) + '</b><p>' + kinds(store.items) + ' · ' + esc(place(store)) + '</p></section>' +
        (none ? '' : '<div class="sto-tools sto-t3">' + search('ابحث باسم الصنف') + '<button type="button" class="calm-btn outline" data-sto-print>طباعة / PDF</button><button type="button" class="calm-btn outline" data-sto-excel>Excel</button></div>') + '<section class="calm-card" data-sto-goods></section>';
      var host = box.querySelector('[data-sto-goods]'), input = box.querySelector('input');
      if (none) { host.innerHTML = '<div class="calm-empty"><b>المخزن فارغ</b><p>لا توجد بضاعة في هذا المخزن الآن.</p></div>'; return; }
      function draw() {
        var t = plain(input.value.trim()), got = store.rows.filter(function (r) { return !t || plain(r.item + ' ' + (r.code || '')).indexOf(t) >= 0; }), sum = t ? got.reduce(function (a, r) { return a + Number(r.value); }, 0) : store.value;
        host.innerHTML = got.length ? '<table class="sto-tb"><thead><tr><th>الصنف</th><th>الوحدة</th><th>الصلاحية</th><th>الكمية</th><th>متوسط التكلفة</th><th>القيمة</th></tr></thead><tbody>' + got.map(function (r) {
          return '<tr><td>' + esc(r.item) + '</td><td>' + esc(r.unit) + '</td><td>' + (expiry(r.expiry) ? '<span class="sto-w">صلاحية </span>' + ltr(expiry(r.expiry)) : '<span class="sto-w">بدون صلاحية</span><span class="sto-d">بدون</span>') + '</td><td>' + ltr(n(r.quantity, 3)) + '</td><td>' + ltr(two(r.cost)) + '</td><td>' + amt(r.value) + '</td></tr>';
        }).join('') + '</tbody><tfoot><tr><td colspan="5">الإجمالي</td><td>' + amt(sum) + '</td></tr></tfoot></table>' : '<p class="sto-m sto-c sto-none">لا يوجد صنف بهذا الاسم</p>';
      }
      input.oninput = draw; draw();
      box.querySelector('[data-sto-print]').onclick = function () { err(''); try { w.SSMPDPrint.open(printHtml(store)); } catch (e) { err(e.message); } };
      box.querySelector('[data-sto-excel]').onclick = function () { var s = store; err(''); if (!w.SSMPDXlsx) { err('حدّث الصفحة ثم حاول مرة أخرى'); return; } w.SSMPDXlsx.ready().then(function (XLSX) { XLSX.writeFile(workbook(XLSX, s), ('رصيد ' + s.name).replace(/[\/\\:*?"<>|]/g, ' ') + '.xlsx'); }).catch(function (e) { err(e.message); }); };
    }

    /* add / edit. The branch is chosen once; the kind of an existing store and stopping it show only to who may change them */
    function form(s) {
      var f = d.createElement('dialog'), from = d.activeElement, busy = false, boss = data.can_stop, kind = !s || (boss && !s.central); f.className = 'calm-dlg'; f.setAttribute('aria-labelledby', 'sto-ft');
      f.innerHTML = '<form novalidate><div class="calm-dlg-h">' + BACK + '<h3 id="sto-ft">' + (s ? 'تعديل المخزن' : 'إضافة مخزن') + '</h3><button type="button" class="calm-icon-btn" data-sto-fx aria-label="إغلاق">' + X + '</button></div><div class="calm-dlg-b">' +
        '<label>اسم المخزن<input class="calm-input" name="store_name" maxlength="120" autocomplete="off" value="' + esc(s ? s.name : '') + '"></label>' +
        (s ? '<p class="sto-m">الفرع: ' + esc(place(s)) + '. لا يتغير الفرع بعد الإضافة.</p>' : '<label>الفرع<select class="calm-input" name="store_branch">' + (data.branches.length === 1 ? '' : '<option value="">اختر الفرع</option>') + data.branches.map(function (b) { return '<option value="' + esc(b.id) + '">' + esc(b.name) + '</option>'; }).join('') + '</select></label>') +
        (kind ? '<label>نوع المخزن<select class="calm-input" name="store_kind"><option value="">فرعي، تابع للمخزن الرئيسي</option><option value="1"' + (s && s.main ? ' selected' : '') + '>رئيسي، يستقبل فواتير الموردين</option></select></label>' : '') +
        '<details class="sto-more"' + (s ? ' open' : '') + '><summary>المزيد</summary>' + (s && boss && !s.central ? '<label class="sto-chk"><input type="checkbox" name="store_active"' + (s.active ? ' checked' : '') + '>المخزن يعمل</label><p class="sto-m">يتوقف المخزن عندما يكون فارغًا ولا يوجد عليه طلب أو نقل مفتوح.</p>' : '') +
        '<label>ملاحظات على المخزن<input class="calm-input" name="store_notes" maxlength="500" autocomplete="off" value="' + esc(s ? s.notes : '') + '"></label></details>' +
        (s ? '' : '<p class="sto-m">المسؤول عن المخزن يحدده المدير العام من «إدارة الفروع والمخازن».</p>') + '<p class="calm-word no" data-sto-ferr role="alert" hidden></p></div><div class="calm-dlg-f"><button type="submit" class="calm-btn primary">حفظ</button><button type="button" class="calm-btn outline" data-sto-cancel>إلغاء</button></div></form>';
      root.appendChild(f);
      var el = f.querySelector('form').elements;
      function shut() { if (busy) return; f.remove(); if (from && from.isConnected) from.focus(); }
      function bad(m, field) { var e = f.querySelector('[data-sto-ferr]'); e.hidden = !m; e.textContent = m || ''; if (field) field.focus(); }
      f.querySelector('[data-sto-back]').onclick = f.querySelector('[data-sto-fx]').onclick = f.querySelector('[data-sto-cancel]').onclick = shut;
      f.addEventListener('cancel', function (e) { e.preventDefault(); shut(); });
      f.querySelector('form').onsubmit = function (e) {
        e.preventDefault(); if (busy) return; bad('');
        var name = el.store_name.value.trim(), p = { name: name, notes: el.store_notes.value.trim() };
        if (name.length < 2) return bad('اكتب اسم المخزن', el.store_name);
        if (s) p.id = s.id; else { p.branch = el.store_branch.value; if (!p.branch) return bad('اختر الفرع', el.store_branch); }
        if (el.store_kind) p.main = el.store_kind.value === '1'; if (el.store_active) p.active = el.store_active.checked;
        busy = true; f.querySelectorAll('button').forEach(function (b) { b.disabled = true; });
        rpc('save', p).then(function () { busy = false; f.remove(); said(s ? 'تم الحفظ' : 'تمت إضافة المخزن'); if (o.onChange) o.onChange(); if (root.isConnected) load(); },
          function (x) { busy = false; f.querySelectorAll('button').forEach(function (b) { b.disabled = false; }); bad(x.message); });
      };
      if (f.showModal) f.showModal(); else f.setAttribute('open', ''); el.store_name.focus();
    }
    root.querySelector('[data-sto-x]').onclick = close; root.querySelector('[data-sto-back]').onclick = back;
    page.addEventListener('cancel', function (e) { e.preventDefault(); back(); });
    if (page.showModal) page.showModal(); else page.setAttribute('open', '');
    load(); return root;
  }
  w.SSMPDInventoryStores = { open: open, printHtml: printHtml, workbook: workbook };
})(window, document);
