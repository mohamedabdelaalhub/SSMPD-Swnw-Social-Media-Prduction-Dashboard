/* «إيرادات العملاء المحتملين» (owner 2026-11-29: «عايز كمان الاسعار اللي بنحصلها من الليد تبقى بتتسجل اوتوماتيك على ادارة الليدز
   والتواصل، وتسمع فيه الارباح منها»; mockup docs/ui-references/mockups/lead-revenue.html — «موافق»; clear formal labels — «بلاش اللغة
   السطحية في المسميات»). Managers' dashboard block: 4 tiles (bookings / collected / centre net / manually recorded invoices), the
   definitions, and «توزيع الإيرادات» by employee / department / contact source / ad campaign. Data: public.lead_revenue_summary(from, to,
   group) — the server refuses anyone but the general manager / super admin. All digits are Western (0-9).
   Hook: SSMPDLeadRevenue.mount(el, {from, to, manual}) from render-leads.js (managers only); .last() for the Excel export.
   2026-12-01 (owner: «ضيف تكلفة المستلزمات والإعلان على صافي الليد»; mockup docs/ui-references/mockups/lead-net-costs.html — «موافق»):
   the centre net also takes off the supplies cost and the ad spend; a calculation strip shows each step; the rows add «المستلزمات» and
   «الإعلانات», doctors' fees and commissions are one column; a negative net is red. */
(function (w) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(n) { return Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 2 }); }
  // a signed amount: negative → «−1,600» kept left-to-right inside Arabic text
  function signed(n) { n = Number(n || 0); return n < 0 ? '<bdi dir="ltr">−' + num(-n) + '</bdi>' : num(n); }
  function fees(r) { return Number(r.doctor || 0) + Number(r.referral || 0) + Number(r.platform || 0); }
  var GROUPS = [['agent', 'حسب الموظف', 'الموظف المسؤول'], ['department', 'حسب القسم', 'القسم'], ['source', 'حسب مصدر التواصل', 'مصدر التواصل'], ['campaign', 'حسب الحملة الإعلانية', 'الحملة الإعلانية']];
  var SRC = { whatsapp: 'واتساب', messenger: 'ماسنجر', facebook: 'فيسبوك', facebook_form: 'نموذج فيسبوك', instagram: 'إنستجرام', website: 'الموقع الإلكتروني',
    meta_form: 'نموذج ميتا', phone: 'الهاتف', referral: 'ترشيح', doctor_referral: 'تحويل من دكتور', own_patient: 'مريض الدكتور نفسه', walk_in: 'حضور مباشر', tiktok: 'تيك توك', google: 'جوجل' };
  var state = { group: 'agent', data: null };
  function rpc(from, to, group) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c || !c.rpc) return Promise.reject(new Error('الاتصال غير متاح'));
    return Promise.resolve(c.rpc('lead_revenue_summary', { p_from: from || null, p_to: to || null, p_group: group })).then(function (r) {
      if (r.error) throw new Error(r.error.message || 'تعذّر تحميل الإيرادات');
      return r.data;
    });
  }
  function label(row) { return state.group === 'source' && SRC[row.key] ? SRC[row.key] : row.label; }
  function tiles(t, manual) {
    return '<div class="ld-rev-tiles">' +
      '<div class="ld-rev-tile"><span>حجوزات العملاء المحتملين</span><b>' + num(t.bookings) + '</b></div>' +
      '<div class="ld-rev-tile"><span>إجمالي الإيرادات المحصّلة</span><b>' + num(t.collected) + ' <small>ج.م</small></b></div>' +
      '<div class="ld-rev-tile net' + (Number(t.net || 0) < 0 ? ' bad' : '') + '"><span>صافي ربح المركز</span><b>' + signed(t.net) + ' <small>ج.م</small></b></div>' +
      '<div class="ld-rev-tile old"><span>فواتير مسجّلة يدويًا</span><b>' + num(manual) + ' <small>ج.م</small></b></div></div>' +
      '<div class="ld-rev-calc" data-rev-calc>' +
      '<div><span>الإيرادات المحصّلة</span><b>' + num(t.collected) + '</b></div>' +
      '<div class="neg"><span>مستحقات الأطباء</span><b>' + signed(-Number(t.doctor || 0)) + '</b></div>' +
      '<div class="neg"><span>عمولات المنصات والإحالة</span><b>' + signed(-(Number(t.platform || 0) + Number(t.referral || 0))) + '</b></div>' +
      '<div class="neg"><span>تكلفة المستلزمات</span><b data-rev-supplies>' + signed(-Number(t.supplies || 0)) + '</b></div>' +
      '<div class="neg"><span>تكلفة الإعلانات</span><b data-rev-ads>' + signed(-Number(t.ads || 0)) + '</b></div>' +
      '<div class="eq' + (Number(t.net || 0) < 0 ? ' bad' : '') + '"><span>صافي ربح المركز</span><b>' + signed(t.net) + '</b></div></div>' +
      '<p class="ld-rev-note"><b>إجمالي الإيرادات المحصّلة:</b> المبالغ التي حصّلها الاستقبال فعليًا من زيارات العملاء المحتملين، بعد الخصومات. ' +
      '<b>صافي ربح المركز:</b> الإيرادات المحصّلة بعد خصم مستحقات الأطباء وعمولة المنصات وعمولة الإحالة وتكلفة المستلزمات وتكلفة الإعلانات. ' +
      '<b>تكلفة المستلزمات:</b> تكلفة شراء كل المستلزمات التي صُرفت في زيارات العملاء المحتملين، سواء كانت داخلة في سعر الخدمة أو مُحاسبًا عليها منفصلة. ' +
      '<b>تكلفة الإعلانات:</b> كل ما صُرف على الحملات الإعلانية في الفترة المحددة، حتى لو لم يحجز أغلب العملاء القادمين منها. ' +
      '<b>فواتير مسجّلة يدويًا:</b> الفواتير التي سجّلها الموظفون سابقًا، وتُعرض منفصلة حتى لا يُحتسب المبلغ مرتين.</p>';
  }
  function table(d) {
    var head = (GROUPS.find(function (g) { return g[0] === state.group; }) || GROUPS[0])[2];
    var rows = d.rows || [];
    return '<div class="ld-rev-tabs" role="group" aria-label="توزيع الإيرادات">' + GROUPS.map(function (g) {
        return '<button type="button" data-rev-group="' + g[0] + '" aria-pressed="' + (g[0] === state.group) + '"' + (g[0] === state.group ? ' class="on"' : '') + '>' + g[1] + '</button>';
      }).join('') + '</div>' +
      (rows.length ? '<div class="ld-rev-rows" data-rev-rows><div class="ld-rev-r h"><div>' + head + '</div><div>عدد الحجوزات</div><div>الإيرادات المحصّلة</div><div>مستحقات الأطباء والعمولات</div><div>المستلزمات</div><div>الإعلانات</div><div>صافي ربح المركز</div></div>' +
        rows.map(function (r) {
          return '<div class="ld-rev-r" data-rev-row><div class="n">' + esc(label(r)) + '</div><div data-l="عدد الحجوزات">' + num(r.bookings) + '</div><div data-l="الإيرادات المحصّلة">' + num(r.collected) +
            '</div><div data-l="مستحقات الأطباء والعمولات" class="fee">' + num(fees(r)) + '</div><div data-l="المستلزمات" class="fee">' + num(r.supplies) +
            '</div><div data-l="الإعلانات" class="fee">' + num(r.ads) + '</div><div data-l="صافي ربح المركز" class="' + (Number(r.net || 0) < 0 ? 'bad' : 'net') + '">' + signed(r.net) + '</div></div>';
        }).join('') + '</div>' : '<p class="ld-rev-note" data-rev-empty>لا توجد حجوزات أو إيرادات من العملاء المحتملين في هذه الفترة.</p>') +
      '<p class="ld-rev-note">يظهر الصافي السالب باللون الأحمر: المصروف أكبر من الإيرادات. وفي التوزيع حسب الموظف أو القسم أو مصدر التواصل، يتحمّل كل عميل نصيبه من مصروف حملته (مصروف الحملة ÷ عدد عملائها في الفترة)، والعملاء دون حملة إعلانية نصيبهم صفر. ' +
      'مصروف الحملات التي ليس لها عملاء في الفترة يظهر في سطر مستقل.</p>' +
      '<p class="ld-rev-note">تُحدَّث الأرقام تلقائيًا مع كل عملية تحصيل أو استرداد في الاستقبال، وتظهر أيضًا في ملف «تصدير إكسيل».</p>';
  }
  function mount(el, opts) {
    if (!el) return Promise.resolve(null);
    opts = opts || {};
    el.className = 'ld-rev';
    el.innerHTML = '<section class="ld-rev-box"><h3>لوحة الإدارة <span class="ld-rev-who">متاحة للمدير العام ومدير النظام فقط</span></h3><div data-rev-tiles><p class="ld-rev-note">جاري التحميل…</p></div></section>' +
      '<section class="ld-rev-box"><h3>توزيع الإيرادات <small>— للفترة المحددة أعلاه</small></h3><div data-rev-table></div></section>';
    var tilesBox = el.querySelector('[data-rev-tiles]'), tableBox = el.querySelector('[data-rev-table]');
    function load(group) {
      state.group = group;
      return rpc(opts.from, opts.to, group).then(function (d) {
        if (!el.isConnected) return null;
        state.data = d || { totals: {}, rows: [] };
        tilesBox.innerHTML = tiles(state.data.totals || {}, opts.manual);
        tableBox.innerHTML = table(state.data);
        tableBox.querySelectorAll('[data-rev-group]').forEach(function (b) {
          b.onclick = function () { b.disabled = true; load(b.getAttribute('data-rev-group')).finally(function () { b.disabled = false; }); };
        });
        return state.data;
      }).catch(function (e) {
        if (!el.isConnected) return null;
        tilesBox.innerHTML = '<p class="ld-rev-note err">تعذّر تحميل الإيرادات: ' + esc(e.message) + '</p>';
        tableBox.innerHTML = '';
        return null;
      });
    }
    return load(state.group);
  }
  // rows for the dashboard Excel export (current group)
  function sheet() {
    var d = state.data; if (!d) return null;
    var t = d.totals || {}, head = (GROUPS.find(function (g) { return g[0] === state.group; }) || GROUPS[0])[2];
    var out = [['المؤشر', 'القيمة'], ['حجوزات العملاء المحتملين', t.bookings || 0], ['إجمالي الإيرادات المحصّلة', t.collected || 0], ['مستحقات الأطباء', t.doctor || 0],
      ['عمولة المنصات', t.platform || 0], ['عمولة الإحالة', t.referral || 0], ['تكلفة المستلزمات', t.supplies || 0], ['تكلفة الإعلانات', t.ads || 0], ['صافي ربح المركز', t.net || 0], [],
      [head, 'عدد الحجوزات', 'الإيرادات المحصّلة', 'مستحقات الأطباء والعمولات', 'المستلزمات', 'الإعلانات', 'صافي ربح المركز']];
    (d.rows || []).forEach(function (r) { out.push([label(r), r.bookings || 0, r.collected || 0, fees(r), r.supplies || 0, r.ads || 0, r.net || 0]); });
    return out;
  }
  w.SSMPDLeadRevenue = { mount: mount, sheet: sheet, last: function () { return state.data; } };
})(window);
