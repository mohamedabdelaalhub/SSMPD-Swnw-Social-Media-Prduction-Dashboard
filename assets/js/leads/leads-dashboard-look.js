/* «داشبورد الإدارة» in «إدارة الليدز والتواصل» — new look (owner 2026-12-02: «الشكل دا زفت نحسنه بقا» → mockup
   docs/ui-references/mockups/leads-dashboard-look.html → «موافق»). Same figures and sections as before, nothing removed:
   quick period pills, 4 tiles (open = hero / closed / booked / manual invoices), one-line overdue alert, status distribution as one
   segmented bar + 3 groups (working / booked / closed without booking) of meters, lead source as one segmented bar + 3 tiles,
   manual invoices by employee and by department as compact rows with a bar. Pure HTML builders; render-leads.js wires the data.
   Colours: working #F15A22, booked var(--c-positive), closed grey #98A2B3 / red var(--c-negative). All digits Western (0-9). */
(function (w) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(n) { return Number(n || 0).toLocaleString('en-US'); }
  function pct(a, b) { return b > 0 ? Math.round(a * 100 / b) + '%' : '—'; }
  var GROUPS = [
    { key: 'work', title: 'شغالة', color: '#F15A22', statuses: ['new', 'in_progress', 'interested_undecided', 'missing_data'] },
    { key: 'booked', title: 'اتحجزت', color: 'var(--c-positive)', statuses: ['booked', 'booked_on_system', 'service_done'] },
    { key: 'lost', title: 'اتقفلت من غير حجز', color: '#98A2B3', statuses: ['no_response', 'rejected', 'invalid_number'] }
  ];
  var RED = { rejected: 1, invalid_number: 1 };
  function cairoDay(d) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(d || new Date()); }
  // business day (owner 2026-11-27: the day ends at 04:00 Cairo, same as the reports) — 01:30 still belongs to yesterday
  function businessDay(now) { return cairoDay(new Date((now ? now.getTime() : Date.now()) - 4 * 3600000)); }
  // quick periods → {from, to}
  function period(key, now) {
    var today = businessDay(now), t = new Date(today + 'T12:00:00Z');
    if (key === 'today') return { from: today, to: today };
    if (key === 'week') { var s = new Date(t.getTime() - 6 * 86400000); return { from: s.toISOString().slice(0, 10), to: today }; }
    if (key === 'month') return { from: today.slice(0, 8) + '01', to: today };
    return { from: '', to: '' };
  }
  function activePeriod(d, now) {
    var keys = ['today', 'week', 'month', 'all'];
    // the pill that was pressed wins when two pills give the same dates (on day 7 «آخر 7 أيام» = «الشهر ده»)
    if (d.pk && keys.indexOf(d.pk) >= 0) { var q = period(d.pk, now); if (q.from === (d.from || '') && q.to === (d.to || '')) return d.pk; }
    for (var i = 0; i < keys.length; i++) { var p = period(keys[i], now); if (p.from === (d.from || '') && p.to === (d.to || '')) return keys[i]; }
    return '';
  }
  function pills(d, now) {
    var on = activePeriod(d, now);
    return [['today', 'اليوم'], ['week', 'آخر 7 أيام'], ['month', 'الشهر ده'], ['all', 'كل الوقت']].map(function (p) {
      return '<button type="button" class="ldl-pill' + (on === p[0] ? ' on' : '') + '" data-ldl-period="' + p[0] + '" aria-pressed="' + (on === p[0]) + '">' + p[1] + '</button>';
    }).join('');
  }
  // the period the tiles are on (owner 2026-12-04): chip name, or «من 29/11 إلى 05/12»; «الوضع الحالي» only when the
  // per-period server figures are not there (res.period_ok false)
  function dm(v) { var p = String(v || '').split('-'); return p.length === 3 ? p[2] + '/' + p[1] : String(v || ''); }
  function periodLabel(d, res, now) {
    if (res && res.period_ok === false) return 'الوضع الحالي';
    var k = activePeriod(d || {}, now);
    if (k) return { today: 'اليوم', week: 'آخر 7 أيام', month: 'الشهر ده', all: 'كل الوقت' }[k];
    if (d && d.from && d.to) return 'من ' + dm(d.from) + ' إلى ' + dm(d.to);
    if (d && d.from) return 'من ' + dm(d.from);
    if (d && d.to) return 'لحد ' + dm(d.to);
    return 'كل الوقت';
  }
  // edge stats (leads-list?stats=1) + per-period server figures (leads_dashboard_kpis): the period ones win when present
  function mergePeriod(stats, kpis) {
    var out = {}, k; stats = stats || {};
    for (k in stats) out[k] = stats[k];
    if (!kpis || typeof kpis !== 'object') { out.period_ok = false; return out; }
    ['open', 'closed', 'booked', 'by_status', 'by_acquisition_type', 'invoices_count', 'income_by_employee', 'income_by_department'].forEach(function (f) { if (kpis[f] != null) out[f] = kpis[f]; });
    if (kpis.money_hidden) { out.money_hidden = true; delete out.total_income; } else if (kpis.total_income != null) out.total_income = kpis.total_income;
    out.period_ok = true;
    return out;
  }
  function tiles(res, money, label) {
    label = label || 'الوضع الحالي';
    var tile = function (cls, label, value, sub, attr) {
      return '<div class="ldl-kpi' + cls + '"' + (attr || '') + '><span>' + label + '</span><b>' + value + '</b>' + (sub ? '<i>' + sub + '</i>' : '') + '</div>';
    };
    return '<div class="ldl-kpis" data-ldl-kpis>' +
      tile(' hero', 'ليدز مفتوحة', num(res.open), esc(label)) +
      tile('', 'ليدز مغلقة', num(res.closed), esc(label)) +
      tile('', 'تم الحجز', num(res.booked), esc(label)) +
      (money ? tile('', 'فواتير مسجّلة يدويًا', num(res.total_income) + ' <small>ج.م</small>', (res.invoices_count != null ? num(res.invoices_count) + ' فاتورة · ' : '') + esc(label))
             : tile('', 'عدد الفواتير المسجّلة يدويًا', num(res.invoices_count), esc(label), ' data-ld-money-hidden')) +
      '</div>';
  }
  function alertBox(list, hours, nameOf) {
    if (!list || !list.length) return '';
    return '<div class="ldl-alert" data-ldl-alert><div class="ldl-alert-h"><p><b>⚠ ' + num(list.length) + ' ليدز جديدة من غير أي رد لأكتر من ' + num(hours) + ' ساعة</b> — محتاجة متابعة عاجلة.</p>' +
      '<button type="button" class="ldl-alert-btn" data-ldl-alert-toggle aria-expanded="false">اعرضهم</button></div>' +
      '<ul class="ldl-alert-list" data-ldl-alert-list hidden>' + list.map(function (l) {
        // #1063 (2026-12-02): each name opens its lead
        return '<li>' + (l.id ? '<button type="button" class="ld-urgent-open" data-ld-urgent="' + esc(l.id) + '" title="افتح الليد">' + esc(nameOf(l)) + '</button>' : esc(nameOf(l))) + '</li>';
      }).join('') + '</ul></div>';
  }
  function seg(parts) {
    var total = parts.reduce(function (s, p) { return s + p.n; }, 0);
    return '<div class="ldl-seg" role="img" aria-label="' + esc(parts.map(function (p) { return p.label + ' ' + p.n; }).join('، ')) + '">' +
      (total ? parts.filter(function (p) { return p.n > 0; }).map(function (p) { return '<div style="flex:' + p.n + ';background:' + p.color + '" title="' + esc(p.label + ' ' + num(p.n)) + '"></div>'; }).join('') : '<div style="flex:1;background:#F1F4F8"></div>') +
      '</div><div class="ldl-legend">' + parts.map(function (p) { return '<span style="--c:' + p.color + '">' + esc(p.label) + ' ' + num(p.n) + '</span>'; }).join('') + '</div>';
  }
  function statusBlock(byStatus, labels) {
    byStatus = byStatus || {};
    var sums = GROUPS.map(function (g) { return g.statuses.reduce(function (s, k) { return s + (+byStatus[k] || 0); }, 0); });
    var total = sums.reduce(function (a, b) { return a + b; }, 0);
    // any status the groups do not know still shows (in «شغالة»)
    var known = {}; GROUPS.forEach(function (g) { g.statuses.forEach(function (k) { known[k] = 1; }); });
    var extra = Object.keys(labels).filter(function (k) { return !known[k]; });
    return '<section class="ldl-card" data-ldl-status><h3>توزيع حسب الحالة <small>— ' + num(total) + ' ليد</small></h3>' +
      seg(GROUPS.map(function (g, i) { return { label: g.title, n: sums[i], color: g.color }; })) +
      '<div class="ldl-groups">' + GROUPS.map(function (g, i) {
        var keys = g.statuses.concat(i === 0 ? extra : []);
        var max = Math.max.apply(null, keys.map(function (k) { return +byStatus[k] || 0; }).concat([1]));
        return '<div class="ldl-grp"><h4>' + g.title + ' <em>' + num(sums[i]) + '</em></h4>' + keys.map(function (k) {
          var n = +byStatus[k] || 0, c = RED[k] ? 'var(--c-negative)' : g.color;
          return '<div class="ldl-m" data-ldl-status-row="' + k + '" style="--c:' + c + '"><span>' + esc(labels[k] || k) + '</span><b>' + num(n) + '</b><div class="ldl-t"><i style="width:' + Math.round(n * 100 / max) + '%"></i></div></div>';
        }).join('') + '</div>';
      }).join('') + '</div></section>';
  }
  function sourceBlock(acq, labels) {
    acq = acq || {};
    var parts = [{ label: labels.organic, n: +acq.organic || 0, color: '#0F369D' }, { label: labels.ad, n: +acq.ad || 0, color: '#F15A22' }, { label: 'غير مصنّف', n: +acq.unknown || 0, color: '#98A2B3' }];
    var total = parts.reduce(function (s, p) { return s + p.n; }, 0);
    return '<section class="ldl-card" data-ldl-source><h3>مصدر الليدز</h3>' + seg(parts) +
      '<div class="ldl-src">' + parts.map(function (p) { return '<div><span>' + esc(p.label) + '</span><b>' + num(p.n) + ' <small>' + pct(p.n, total) + '</small></b></div>'; }).join('') + '</div>' +
      '<p class="ldl-note">كل الأرقام في الصفحة دي على الفترة اللي فوق (يوم الشغل بيقفل 4 الفجر): «مفتوحة» = ليدز اتسجلت في الفترة ولسه مفتوحة، «مغلقة» = اتقفلت في الفترة، «تم الحجز» = خدمة العملاء جابت حجزها في الفترة.</p></section>';
  }
  // rows: [{name, count, total}]; money=false → counts only
  function listBlock(title, head, rows, money, empty, attr, note) {
    var max = Math.max.apply(null, rows.map(function (r) { return money ? (+r.total || 0) : (+r.count || 0); }).concat([1]));
    return '<section class="ldl-card"' + attr + '><h3>' + title + '</h3>' + (!rows.length ? '<p class="ldl-note">' + empty + '</p>' :
      '<div class="ldl-list' + (money ? '' : ' nomoney') + '"><div class="ldl-row h"><div>' + head + '</div><div class="bh"></div><div class="cnt">عدد الفواتير</div>' + (money ? '<div class="amt">إجمالي الدخل</div>' : '') + '</div>' +
      rows.map(function (r) {
        var v = money ? (+r.total || 0) : (+r.count || 0), unk = /^(غير معروف|غير محدد|—)?$/.test(String(r.name || '').trim());
        return '<div class="ldl-row' + (unk ? ' unk' : '') + '" data-ldl-row><div class="n">' + esc(r.name || '—') + (r.sub ? '<small class="ldl-sub" data-ldl-sub>' + esc(r.sub) + '</small>' : '') + '</div><div class="t"><i style="width:' + Math.max(Math.round(v * 100 / max), v > 0 ? 1 : 0) + '%"></i></div>' +
          '<div class="cnt">' + num(r.count) + '</div>' + (money ? '<div class="amt">' + num(r.total) + ' ج.م</div>' : '') + '</div>';
      }).join('') + '</div>') + (note ? '<p class="ldl-note">' + note + '</p>' : '') + '</section>';
  }
  w.SSMPDLeadDash = { pills: pills, period: period, activePeriod: activePeriod, periodLabel: periodLabel, mergePeriod: mergePeriod, businessDay: businessDay, tiles: tiles, alertBox: alertBox, statusBlock: statusBlock, sourceBlock: sourceBlock, listBlock: listBlock };
})(window);
