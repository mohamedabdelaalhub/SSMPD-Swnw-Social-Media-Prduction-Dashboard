/* «التارجت والالتزام» (owner 2026-12-01, mockup docs/ui-references/mockups/20261201/targets.html, help 423).
 * - «التارجت بتاعي»: card for reception / nursing / customer service — RPC staff_targets_my(period).
 * - «التارجت والالتزام»: owner / general manager / super admin / HR — RPC staff_targets_board(month);
 *   targets via report_targets_admin (propose → owner approves), incentives + settings via staff_targets_admin,
 *   decisions via staff_commitment_decide (notify / approve / reject; «CAP:» = over the monthly cap → explicit confirmation).
 * The server checks every permission; a button is shown only to the roles the server accepts. English digits everywhere. */
(function () {
  'use strict';
  var STAFF = ['reception', 'nursing', 'customer_service'], MANAGERS = ['super_admin', 'general_manager'];
  var DEPTS = ['reception', 'nursing', 'customer_service', 'center'];
  var COUNT_UNIT = { reception: 'تسجيل وصول', nursing: 'خدمة منفّذة', customer_service: 'محاولة تواصل', center: 'زيارة' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v, frac) { if (v == null || v === '' || isNaN(Number(v))) return '—'; return Number(v).toLocaleString('en-US', { maximumFractionDigits: frac || 0 }); }
  function day(v) { return v ? String(v).slice(0, 10) : ''; }
  // percentages / money are isolated so RTL never reorders «5% / 7.5% / 10%» (owner screenshot 2026-12-04)
  function pct(v) { return v == null || v === '' || isNaN(Number(v)) ? '—' : '<bdi dir="ltr">' + num(v, 2) + '%</bdi>'; }
  function money(v) { return v == null || v === '' || isNaN(Number(v)) ? '—' : window.SSMPDMoney.format(v, { max: 0, unit:'ج.م' }); }
  // «إزاي بيتحسب» — owner 2026-12-04 «الرقم دا من الصافي مش من الريفنيو» / «بعد كل المصروفات» / overhead «علي الاقسام»
  var HOW = 'اللي دخل من شغل القسم − نصيب الأطباء والمنفّذين − نسبة المنصات والترشيحات − تكلفة المستلزمات − نصيب القسم من المصاريف العامة (مرتبات، إيجار، كهربا…). ' +
    'المصاريف العامة بتتوزع على الأقسام التلاتة على قد اللي دخل من كل قسم، ونصيب الموظف = صافي قسمه على قد اللي دخل من شغله هو. الخصم للمريض مش بيتخصم تاني لأن اللي دخل محسوب بعده.';
  function isNet(label) { return /^صافي الربح/.test(String(label || '')); }
  function shortLabel(label) { return isNet(label) ? 'صافي الربح' : label; }
  function howHtml() { return '<p class="st-how" data-st-how><b>إزاي بيتحسب صافي الربح:</b> ' + esc(HOW) + '</p>'; }
  function netBox(b) {
    var prov = b && b.provisional ? '<p class="st-muted st-small" data-st-provisional>رقم الشهر ده «لحد النهارده» — الشهر لسه ما اتقفلش، والمصاريف اللي بتتسجل آخر الشهر (زي المرتبات) هتغيّره.</p>' : '';
    if (b && b.amounts) {
      var row = function (l, v, cls) { return '<div class="st-eq-row' + (cls ? ' ' + cls : '') + '"><span>' + l + '</span><b>' + money(v) + '</b></div>'; };
      return '<div class="st-eq" data-st-net-amounts>' + row('اللي دخل من شغلك', b.revenue) + row('− نصيب الأطباء والمنفّذين', b.performer_fees) + row('− نسبة المنصات والترشيحات', b.cuts) +
        row('− مستلزمات', b.supplies) + row('− نصيبك من المصاريف العامة', b.overhead_share) + row('صافي الربح', b.net, 'st-eq-tot') + '</div>' + howHtml() + prov;
    }
    return howHtml() + prov;
  }
  function monthName(y, m) { return new Date(Date.UTC(y, m, 15)).toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', timeZone: 'UTC' }); }
  function monthLabel(v) { var d = new Date(String(v).slice(0, 10) + 'T12:00:00'); return d.toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', year: 'numeric' }); }
  function rpc(name, args) {
    var c = window.SSMPDDb && window.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return c.rpc(name, args || {}).then(function (r) { if (r.error) throw r.error; return r.data; });
  }
  function msg(e) { var m = (e && (e.message || e.msg)) || String(e || ''); return m.replace(/^CAP:\s*/, ''); }
  function toast(t) { if (window.SSMPDToast && window.SSMPDToast.show) window.SSMPDToast.show(t); }
  function roles(a) { var R = window.SSMPDRoles; return R && R.rolesOf ? R.rolesOf(a) : [a && a.role]; }
  function hasAny(a, list) { return roles(a).some(function (r) { return list.indexOf(r) >= 0; }); }
  function isStaff(a) { return hasAny(a, STAFF); }
  function isManager(a) { return !!a && (hasAny(a, MANAGERS) || a.has_hr_access === true); }
  var X_ICON = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="m6 6 12 12M18 6 6 18"/></svg>';

  function openDialog(cls, title) {
    var d = document.createElement('dialog');
    d.className = 'st-dialog ' + cls; d.setAttribute('aria-label', title); d.setAttribute('dir', 'rtl');
    d.innerHTML = '<header class="st-head"><h2>' + esc(title) + '</h2><button type="button" class="st-x" data-st-close aria-label="إغلاق">' + X_ICON + '</button></header><div class="st-body" data-st-body><p class="st-muted" role="status">جاري التحميل…</p></div>';
    document.body.appendChild(d);
    d.querySelector('[data-st-close]').onclick = function () { d.close(); };
    d.addEventListener('close', function () { d.remove(); });
    d.addEventListener('click', function (e) { if (e.target === d) { var r = d.getBoundingClientRect(); if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) d.close(); } });
    if (d.showModal) d.showModal(); else d.setAttribute('open', '');
    return d;
  }

  /* ---------- «التارجت بتاعي» ---------- */
  var PERIODS = [['month', 'الشهر'], ['quarter', '3 شهور'], ['year', 'السنة']];
  function metricHtml(m, data) {
    // nursing / customer service: the server sends the amount target as a percentage only (owner 2026-12-01) — no money here
    if (m.percent_only) {
      var ach = m.achievement == null ? null : Number(m.achievement), w = ach == null ? 0 : Math.min(100, ach), ep = m.expected_pct == null ? null : Math.min(100, Number(m.expected_pct));
      var pchip = ach == null ? '<span class="st-chip st-grey">مفيش تارجت معتمد لسه</span>' : m.state === 'on_track' ? '<span class="st-chip st-ok">ماشي في معادك</span>' : '<span class="st-chip st-late">متأخر عن المفروض</span>';
      return '<div class="st-metric" data-st-metric="' + esc(m.metric) + '" data-st-percent-only><div class="st-row"><b>' + esc(m.label) + '</b><span class="st-v">' +
        (ach == null ? '—' : 'حققت ' + num(ach, 1) + '% من تارجت المبلغ') + '</span></div>' +
        '<div class="st-bar"><i class="' + (m.state === 'late' ? 'st-bar-late' : 'st-bar-ok') + '" style="width:' + w.toFixed(1) + '%"></i>' +
        (ep != null ? '<span class="st-pace" style="right:' + ep.toFixed(1) + '%" title="المفروض النهارده"></span>' : '') + '</div>' +
        '<div class="st-row st-muted st-small"><span>' + (ep != null ? 'المفروض النهارده: ' + num(ep) + '%' : '') + '</span>' + pchip + '</div></div>';
    }
    var target = m.target, actual = Number(m.actual || 0), money = m.unit === 'money';
    var pct = target > 0 ? Math.min(100, 100 * actual / target) : 0, pace = target > 0 && m.expected != null ? Math.min(100, 100 * m.expected / target) : null;
    var chip = m.state === 'on_track' ? '<span class="st-chip st-ok">ماشي في معادك</span>'
      : m.state === 'late' ? '<span class="st-chip st-late">متأخر ' + num(m.gap) + '</span>' : '<span class="st-chip st-grey">مفيش تارجت معتمد لسه</span>';
    return '<div class="st-metric" data-st-metric="' + esc(m.metric) + '"><div class="st-row"><b>' + esc(m.label) + '</b><span class="st-v">' + num(actual, money ? 2 : 0) +
      (target != null ? ' من ' + num(target, 0) : '') + '</span></div>' +
      '<div class="st-bar"><i class="' + (m.state === 'late' ? 'st-bar-late' : 'st-bar-ok') + '" style="width:' + pct.toFixed(1) + '%"></i>' +
      (pace != null ? '<span class="st-pace" style="right:' + pace.toFixed(1) + '%" title="المفروض النهارده"></span>' : '') + '</div>' +
      '<div class="st-row st-muted st-small"><span>' + (m.expected != null ? 'المفروض النهارده: ' + num(m.expected) : '') + '</span>' + chip + '</div></div>';
  }
  function daysLabel(d) { d = Number(d); return d === 0.5 ? 'نص يوم' : d === 1 ? 'يوم' : d === 2 ? 'يومين' : num(d, 1) + ' يوم'; }
  // owner 2026-12-01: 1 تنبيه لفظي، 2 تنبيه لفظي، 3 نص يوم، 4 يوم، 5 يومين (the 6th — a proposed dismissal — goes to the management only)
  var LADDER = [['verbal_warning', 'تنبيه لفظي أول'], ['verbal_warning', 'تنبيه لفظي تاني'], ['deduction', 'خصم نص يوم'], ['deduction', 'خصم يوم'], ['deduction', 'خصم يومين']];
  function commitmentHtml(c) {
    if (!c || !c.enabled) return '<section class="st-card"><h3>الالتزام</h3><p class="st-muted">قاعدة الالتزام مش متفعّلة لقسمك.</p></section>';
    var ev = (c.events || []).filter(function (e) { return e.status !== 'rejected' && e.action !== 'dismissal'; });
    var line = function (on, text) { return '<div class="st-warn"><span class="st-dot' + (on ? ' st-dot-on' : '') + '"></span>' + text + '</div>'; };
    return '<section class="st-card" data-st-commitment><h3>الالتزام</h3><p class="st-muted st-small">3 أيام شغل ورا بعض من غير ولا حالة، وزميل في قسمك ونفس ورديتك سجّل حالات = خطوة. لو الوردية كلها كانت هادية أو كنت لوحدك فيها، اليوم مش بيتحسب. والتحصيل ملوش دعوة بالخصم.</p>' +
      LADDER.map(function (l, i) {
        var e = ev.filter(function (x) { return Number(x.occurrence) === i + 1 && x.kind !== 'week'; })[0];
        var text = e ? (e.action === 'deduction' ? 'خصم ' + daysLabel(e.days) : l[1]) + ' — ' + esc(day(e.to)) + (e.action === 'deduction' ? ' (' + (e.status === 'approved' ? 'اتعتمد' : 'مستني قرار') + ')' : '') : l[1];
        return line(!!e, text);
      }).join('') +
      '<p class="st-muted st-small">أسبوع شغل كامل من غير حالات بيطلّع الخطوة لدرجة أعلى. العدّاد بيبدأ من الأول كل 3 شهور (من ' + esc(day(c.quarter_start)) + ')</p></section>';
  }
  // incentive = % of the salary (owner 2026-12-01): monthly on the month's salary, yearly on the last month of the year
  function incentiveHtml(x, tiers) {
    if (x.period === 'quarter' || !tiers.length) return '<p class="st-muted st-small" data-st-incentive>الحافز شهري وسنوي — اختار «الشهر» أو «السنة» عشان تشوفه.</p>';
    // «التارجت من أول يناير» (owner 2026-12-05): a period before target_start is a trial — numbers shown, no incentive
    var trial = x.trial ? '<p class="st-trial st-small" data-st-trial>فترة تجريبية: التارجت بيبدأ يتحسب من ' + esc(day(x.target_start)) + '. الأرقام دي للمتابعة بس، ومفيش حافز عن الفترة دي.</p>' : '';
    return '<div data-st-incentive>' + trial + '<p class="st-muted st-small">' + (x.incentive_kind === 'year' ? 'الحافز السنوي (نسبة من راتب آخر شهر في السنة)' : 'الحافز الشهري (نسبة من راتبك)') + '</p>' +
      '<div class="st-tiers">' + tiers.map(function (t) {
        return '<div class="' + (t.reached ? 'st-got' : '') + '">' + pct(t.tier) + '<br><b>' + pct(t.pct) + ' من الراتب</b>' + (t.amount != null ? '<br><span class="st-small">= ' + money(t.amount) + '</span>' : '') + '</div>';
      }).join('') + '</div>' + (x.salary_known === false ? '<p class="st-muted st-small">مرتبك مش متسجّل في عقد عمل معتمد — اسأل الموارد البشرية.</p>' : '') + '</div>';
  }
  function openMine() {
    var d = openDialog('st-mine', 'التارجت بتاعي'), body = d.querySelector('[data-st-body]'), period = 'month';
    function load() {
      body.setAttribute('aria-busy', 'true');
      rpc('staff_targets_my', { p_period: period }).then(function (x) {
        if (!d.isConnected) return;
        var days = x.days || {}, tiers = x.incentives || [];
        body.innerHTML = '<section class="st-card"><h3>' + esc(period === 'month' ? monthLabel(x.month) : day(x.from) + ' ← ' + day(x.to)) + '</h3>' +
          '<p class="st-muted st-small">أيام شغلك الشهر ده ' + num(days.work) + ' يوم' + (days.leave ? ' (إجازتك ' + num(days.leave) + ' يوم مش محسوبة)' : '') +
          (days.quiet ? ' · ' + num(days.quiet) + ' يوم هادي مش محسوب' : '') + '</p>' +
          '<div class="st-seg" role="group" aria-label="المدة">' + PERIODS.map(function (p) { return '<button type="button" data-st-period="' + p[0] + '"' + (p[0] === period ? ' class="st-on" aria-pressed="true"' : ' aria-pressed="false"') + '>' + p[1] + '</button>'; }).join('') + '</div>' +
          (x.metrics || []).map(function (m) { return metricHtml(m, x); }).join('') +
          ((x.metrics || []).some(function (m) { return isNet(m.label); }) ? '<div data-st-net>' + (period === 'month' ? '' : howHtml()) + '</div>' : '') +
          incentiveHtml(x, tiers) +
          '</section>' + commitmentHtml(x.commitment);
        body.querySelectorAll('[data-st-period]').forEach(function (b) { b.onclick = function () { period = b.getAttribute('data-st-period'); load(); }; });
        var nb = body.querySelector('[data-st-net]');
        if (nb && period === 'month') rpc('staff_net_breakdown', { p_month: x.month }).then(function (b) { if (nb.isConnected) nb.innerHTML = netBox(b); })
          .catch(function () { if (nb.isConnected) nb.innerHTML = howHtml(); });
      }).catch(function (e) { if (d.isConnected) body.innerHTML = '<p class="st-error" role="alert">' + esc(msg(e)) + '</p>'; })
        .then(function () { body.removeAttribute('aria-busy'); });
    }
    load();
    return d;
  }

  /* ---------- «التارجت والالتزام» ---------- */
  function openBoard() {
    var d = openDialog('st-board', 'التارجت والالتزام'), body = d.querySelector('[data-st-body]'), tab = 'targets', data = null, month = null, query = '';
    function showErr(m) { var el = body.querySelector('[data-st-err]'); if (el) { el.textContent = m; el.hidden = !m; } }
    function act(p, okText) {
      showErr('');
      return p.then(function () { if (okText) toast(okText); return load(); }).catch(function (e) { showErr(msg(e)); });
    }
    // quarter / year: the explicit target when the owner set one, else the sum of the months (owner 2026-12-01)
    function periodCell(mc, ma, k, unit) {
      var c = mc[k + '_explicit'] != null ? mc[k + '_explicit'] : mc[k], a = ma[k + '_explicit'] != null ? ma[k + '_explicit'] : ma[k];
      return '<div class="st-pv"><span class="st-cnt">' + (c != null ? num(c) + ' ' + unit : '—') + '</span><b class="st-amt">' + money(a) + '</b>' +
        (mc[k + '_explicit'] != null || ma[k + '_explicit'] != null ? '<span class="st-muted st-small">تارجت صريح</span>' : '') + '</div>';
    }
    // calendar quarter / year (owner 2026-12-04 «بالتقويم»)
    function ranges() {
      var d = new Date(String(data.month).slice(0, 10) + 'T12:00:00Z'), y = d.getUTCFullYear(), q = Math.floor(d.getUTCMonth() / 3) * 3;
      return { q: monthName(y, q) + '–' + monthName(y, q + 2), y: monthName(y, 0) + '–' + monthName(y, 11) + ' ' + y, first: q === d.getUTCMonth() ? null : monthName(y, q) };
    }
    function strip(list) {
      if (!list || !list.length) return '—';
      return '<div class="st-strip" data-st-strip>' + [100, 110, 120].map(function (t, i) { return '<span><i>' + pct(t) + '</i><b>' + pct(list[i]) + '</b></span>'; }).join('') + '</div>';
    }
    function targetsTab() {
      var rows = (data.depts || []).map(function (dp) {
        var mc = dp.metrics[0] || {}, ma = dp.metrics[1] || {}, inc = {}, pend = [];
        (dp.incentives || []).forEach(function (i) { if (i.status === 'approved') inc[i.tier] = i.amount; else pend.push(i); });
        dp.metrics.forEach(function (m) { (m.pending || []).forEach(function (p) { pend.push({ id: p.id, target: p.target, by: p.by, metric: m.label, isTarget: true }); }); });
        var rg = ranges();
        return '<tr data-st-dept="' + esc(dp.dept) + '"><td class="st-dn" data-l=""><b>' + esc(dp.label) + '</b><small>' + (dp.dept === 'center' ? 'الفرع كله' : 'لكل موظف') + '</small></td>' +
          '<td data-l="العدد (شهري)">' + (mc.month != null ? num(mc.month) + ' ' + COUNT_UNIT[dp.dept] : '—') + '</td><td data-l="' + esc(shortLabel(ma.label) || 'المبلغ') + ' (شهري)" class="st-num">' + money(ma.month) + '</td>' +
          '<td data-l="الربع · ' + esc(rg.q) + '">' + periodCell(mc, ma, 'quarter', COUNT_UNIT[dp.dept]) + '</td><td data-l="السنة · ' + esc(rg.y) + '">' + periodCell(mc, ma, 'year', COUNT_UNIT[dp.dept]) + '</td>' +
          '<td data-l="الحافز الشهري">' + (dp.dept === 'center' ? '—' : strip(data.settings && data.settings.incentive_month_pct)) + '</td>' +
          '<td class="st-act">' + (data.can_propose ? '<button type="button" class="st-btn" data-st-edit="' + esc(dp.dept) + '">تعديل</button>' : '') + '</td></tr>' +
          pend.map(function (p) {
            return '<tr class="st-pending"><td colspan="5">مستني اعتماد المالك: ' + (p.isTarget ? esc(p.metric) + ' = ' + num(p.target) : 'حافز ' + p.tier + '% = ' + num(p.amount)) + (p.by ? ' — اقتراح ' + esc(p.by) : '') + '</td><td colspan="2">' +
              (data.is_approver ? '<button type="button" class="st-btn st-p" data-st-approve="' + esc(p.id) + '" data-st-kind="' + (p.isTarget ? 'target' : 'incentive') + '">اعتمد</button><button type="button" class="st-btn st-r" data-st-reject-proposal="' + esc(p.id) + '" data-st-kind="' + (p.isTarget ? 'target' : 'incentive') + '">ارفض</button>' : '<span class="st-chip st-late">مستني اعتماد</span>') + '</td></tr>';
          }).join('');
      }).join('');
      var s = data.settings || {};
      var rg = ranges(), money0 = ((data.depts || [])[0] || { metrics: [] }).metrics[1] || {};
      return '<div class="st-table-wrap"><table class="st-table st-grid"><thead><tr><th>القسم</th><th>العدد (شهري)</th><th>' + esc(shortLabel(money0.label) || 'المبلغ') + ' (شهري)</th><th>الربع<small>' + esc(rg.q) + '</small></th><th>السنة<small>' + esc(rg.y) + '</small></th><th>الحافز الشهري</th><th></th></tr></thead><tbody>' + rows + '</tbody></table></div>' +
        (isNet(money0.label) ? howHtml() + '<div data-st-board-prov></div>' : '') +
        '<p class="st-muted st-small" data-st-cal-note>الربع والسنة بالتقويم = مجموع شهورهم (' + esc(rg.q) + ' · ' + esc(rg.y) + '). الشهر اللي مالوش تارجت مش بيتحسب — فلو التارجت بدأ في نص الربع، الربع = الشهور اللي بعد البداية بس.</p>' +
        '<p class="st-muted st-small">إنت اللي بتحط الأرقام. التارجت الشخصي بيصغر على قد أيام الإجازة والغياب والأيام الهادية. أي تعديل من حد غيرك بيستنى اعتمادك. الحافز السنوي: ' +
          (s.incentive_year_pct ? [100, 110, 120].map(function (t, i) { return pct(s.incentive_year_pct[i]) + ' عند ' + pct(t); }).join(' · ') : '—') + ' من راتب آخر شهر في السنة.</p>' +
        '<div data-st-editor></div>' +
        (data.can_settings ? '<details class="st-adv" data-st-settings><summary>خيارات متقدمة — إعدادات الالتزام</summary><form data-st-settings-form class="st-form">' +
          '<label>اليوم الهادي — أقل عدد حالات لزميل في نفس القسم عشان يوم الصفر يتحسب<input type="number" min="1" name="peer_min_cases" value="' + esc(s.peer_min_cases == null ? '' : s.peer_min_cases) + '"></label>' +
          '<label>حد اليوم الهادي القديم (زيارات المركز كله) — اتستبدل بمقارنة الزملاء ومش مستخدم<input type="number" min="1" name="quiet_day_visits" value="' + esc(s.quiet_day_visits == null ? '' : s.quiet_day_visits) + '" disabled></label>' +
          '<label>أسبوع شغل كامل من غير حالات بيطلّع الخطوة كام درجة (0 = مفيش)<input type="number" min="0" max="3" name="week_extra_steps" value="' + esc(s.week_extra_steps == null ? '' : s.week_extra_steps) + '"></label>' +
          '<fieldset' + (data.is_approver ? '' : ' disabled') + '><legend>الحافز الشهري — نسبة من الراتب' + (data.is_approver ? '' : ' (المالك بس)') + '</legend>' + [0, 1, 2].map(function (i) { return '<label class="st-tier-in"><span>عند ' + pct([100, 110, 120][i]) + '</span><input type="number" min="0" max="100" step="0.5" name="mpct' + i + '" aria-label="الحافز الشهري ' + [100, 110, 120][i] + '%" value="' + esc(s.incentive_month_pct ? s.incentive_month_pct[i] : '') + '"></label>'; }).join('') + '</fieldset>' +
          '<fieldset' + (data.is_approver ? '' : ' disabled') + '><legend>الحافز السنوي — نسبة من راتب آخر شهر' + (data.is_approver ? '' : ' (المالك بس)') + '</legend>' + [0, 1, 2].map(function (i) { return '<label class="st-tier-in"><span>عند ' + pct([100, 110, 120][i]) + '</span><input type="number" min="0" max="100" step="0.5" name="ypct' + i + '" aria-label="الحافز السنوي ' + [100, 110, 120][i] + '%" value="' + esc(s.incentive_year_pct ? s.incentive_year_pct[i] : '') + '"></label>'; }).join('') + '</fieldset>' +
          '<label>سقف الخصم في الشهر (أيام — قانون العمل)<input type="number" min="0.5" step="0.5" name="deduction_cap_days" value="' + esc(s.deduction_cap_days == null ? '' : s.deduction_cap_days) + '" placeholder="فاضي = من غير سقف"></label>' +
          '<label>«أسبوع شغل كامل» = كام يوم تقويم<input type="number" min="5" max="14" name="week_calendar_days" value="' + esc(s.week_calendar_days) + '"></label>' +
          '<label>بداية العدّ (أي يوم قبله مش بيتحسب)<input type="date" name="start_day" value="' + esc(day(s.start_day)) + '"></label>' +
          '<fieldset><legend>الأقسام اللي عليها قاعدة الالتزام</legend>' + STAFF.map(function (k) { return '<label class="st-check"><input type="checkbox" name="dept" value="' + k + '"' + ((s.enabled_depts || []).indexOf(k) >= 0 ? ' checked' : '') + '>' + { reception: 'الاستقبال', nursing: 'التمريض', customer_service: 'خدمة العملاء' }[k] + '</label>'; }).join('') + '</fieldset>' +
          '<label>الحافز بيتحسب على<select name="incentive_basis" data-ss-off><option value="both"' + (s.incentive_basis === 'both' ? ' selected' : '') + '>العدد والمبلغ مع بعض</option><option value="count"' + (s.incentive_basis === 'count' ? ' selected' : '') + '>العدد بس</option><option value="amount"' + (s.incentive_basis === 'amount' ? ' selected' : '') + '>المبلغ بس</option></select></label>' +
          '<label>سبب التعديل<input type="text" name="reason" required minlength="3"></label>' +
          '<button type="submit" class="st-btn st-p" data-st-save-settings>حفظ الإعدادات</button>' +
          (s.updated_by ? '<p class="st-muted st-small">آخر تعديل: ' + esc(s.updated_by) + ' — ' + esc(String(s.updated_at || '').slice(0, 16).replace('T', ' ')) + '</p>' : '') +
          '</form></details>' : '');
    }
    function editor(dept) {
      var dp = (data.depts || []).filter(function (x) { return x.dept === dept; })[0]; if (!dp) return;
      var box = body.querySelector('[data-st-editor]'), inc = {};
      (dp.incentives || []).forEach(function (i) { if (i.status === 'approved') inc[i.tier] = i.amount; });
      box.innerHTML = '<form class="st-form st-card" data-st-edit-form><div class="st-form-head"><h3>تارجت ' + esc(dp.label) + ' — ' + esc(monthLabel(data.month)) + '</h3><button type="button" class="st-x" data-st-edit-close aria-label="إغلاق التعديل">' + X_ICON + '</button></div>' +
        dp.metrics.map(function (m) {
          var who = dept === 'center' ? '' : '، لكل موظف';
          return '<label>' + esc(m.label) + ' (شهري' + who + ')<input type="number" min="0" step="any" name="' + esc(m.metric) + '" value="' + esc(m.month == null ? '' : m.month) + '"></label>' +
            '<label>' + esc(m.label) + ' (3 شهور' + who + ')<input type="number" min="0" step="any" name="' + esc(m.metric) + '__quarter" value="' + esc(m.quarter_explicit == null ? '' : m.quarter_explicit) + '" placeholder="فاضي = مجموع الشهور"></label>' +
            '<label>' + esc(m.label) + ' (السنة' + who + ')<input type="number" min="0" step="any" name="' + esc(m.metric) + '__year" value="' + esc(m.year_explicit == null ? '' : m.year_explicit) + '" placeholder="فاضي = مجموع الشهور"></label>';
        }).join('') +
        '<p class="st-muted st-small">الحافز بقى نسبة من الراتب (من «خيارات متقدمة»)، مش مبلغ ثابت.</p>' +
        '<label>ملاحظة<input type="text" name="note" maxlength="300"></label><button type="submit" class="st-btn st-p" data-st-save-targets>' + (data.is_approver ? 'حفظ واعتماد' : 'ابعت للاعتماد') + '</button></form>';
      box.querySelector('[data-st-edit-close]').onclick = function () { box.innerHTML = ''; };
      box.querySelector('form').onsubmit = function (e) {
        e.preventDefault(); var f = e.target, note = f.note.value, jobs = [];
        dp.metrics.forEach(function (m) {
          var v = f[m.metric].value; if (v === '' || Number(v) === Number(m.month)) return;
          var p = { metric: m.metric, target: Number(v), month: data.month, note: note }; if (dept !== 'center') p.role = dept;
          jobs.push(function () { return rpc('report_targets_admin', { p_action: 'set', p_payload: p }); });
        });
        dp.metrics.forEach(function (m) {
          ['quarter', 'year'].forEach(function (k) {
            var v = f[m.metric + '__' + k].value; if (v === '' || Number(v) === Number(m[k + '_explicit'])) return;
            var p = { metric: m.metric, target: Number(v), month: data.month, period: k, note: note }; if (dept !== 'center') p.role = dept;
            jobs.push(function () { return rpc('report_targets_admin', { p_action: 'set', p_payload: p }); });
          });
        });
        if (!jobs.length) { box.innerHTML = ''; return; }
        act(jobs.reduce(function (p, j) { return p.then(j); }, Promise.resolve()), data.is_approver ? 'اتحفظ واتعتمد' : 'اتبعت للمالك يعتمده');
      };
    }
    function norm(t) { return String(t || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
    function peopleRows() {
      var rows = (data.people || []).filter(function (p) { return !query || norm(p.name + ' ' + p.dept_label).indexOf(norm(query)) >= 0; });
      return rows.length ? rows.map(function (p) {
          var a = p.achievement, cls = a == null ? 'st-grey' : a >= 100 ? 'st-ok' : 'st-late';
          return '<tr><td>' + esc(p.name) + '</td><td>' + esc(p.dept_label) + '</td><td>' + num(p.count) + (p.count_target != null ? ' من ' + num(p.count_target) : '') + '</td><td>' + num(p.amount) + (p.amount_target != null ? ' من ' + num(p.amount_target) : '') +
            '</td><td><span class="st-chip ' + cls + '">' + (a == null ? 'مفيش تارجت' : num(a, 1) + '%') + '</span></td><td>' + num(p.work) + ' من ' + num(p.scheduled) + (p.leave ? ' (إجازة ' + num(p.leave) + ')' : '') + '</td></tr>';
        }).join('') : '<tr><td colspan="6" class="st-muted">مفيش موظفين مطابقين</td></tr>';
    }
    function peopleTab() {
      return '<label class="st-search"><span>بحث</span><input type="search" data-st-search placeholder="اكتب اسم الموظف أو القسم" value="' + esc(query) + '"></label>' +
        '<div class="st-table-wrap"><table class="st-table"><thead><tr><th>الموظف</th><th>القسم</th><th>العدد</th><th>المبلغ</th><th>الإنجاز</th><th>أيام الشغل</th></tr></thead><tbody data-st-people-body>' +
        peopleRows() + '</tbody></table></div>';
    }
    function actionChip(e) {
      if (e.action === 'dismissal') return '<span class="st-chip st-neg st-dismiss">فصل مقترح</span><div class="st-small st-neg-text">لازم إجراءات قانونية — راجع المستشار. السيستم ما بينفّذش فصل.</div>';
      return e.action === 'verbal_warning' ? '<span class="st-chip st-late">تنبيه لفظي</span>' : '<span class="st-chip st-neg">خصم ' + daysLabel(e.days) + '</span>';
    }
    var ORD = ['الأولى', 'التانية', 'التالتة', 'الرابعة', 'الخامسة', 'السادسة'];
    function queueTab() {
      var q = data.queue || [], cap = data.settings && data.settings.deduction_cap_days;
      return '<h3 class="st-sub">التنبيهات والخصومات — محتاجة قرارك</h3><div class="st-table-wrap"><table class="st-table"><thead><tr><th>الموظف</th><th>القسم</th><th>الأيام</th><th>المرة</th><th>الإجراء</th><th></th></tr></thead><tbody>' +
        (q.length ? q.map(function (e) {
          var over = cap != null && e.action === 'deduction' && Number(e.month_days) + Number(e.days) > Number(cap);
          return '<tr data-st-event="' + esc(e.id) + '"><td>' + esc(e.name) + '</td><td>' + esc(e.dept_label) + '</td><td>' + esc(day(e.from)) + ' ← ' + esc(day(e.to)) + ' (' + num(e.work_days) + ' أيام شغل، 0 حالة)</td><td>' + (ORD[e.occurrence - 1] || num(e.occurrence)) + '</td><td>' + actionChip(e) +
            (e.amount_preview != null ? '<div class="st-muted st-small">' + num(e.amount_preview, 2) + ' ج.م</div>' : '') + (over ? '<div class="st-chip st-neg st-small">هيعدّي السقف</div>' : '') + '</td><td class="st-actions">' +
            (e.action === 'dismissal' ? '<button type="button" class="st-btn st-r" data-st-notify="' + esc(e.id) + '">اطّلعت</button>'
              : e.action === 'verbal_warning' ? '<button type="button" class="st-btn" data-st-notify="' + esc(e.id) + '">اتبلّغ</button>'
              : '<button type="button" class="st-btn st-p" data-st-ok="' + esc(e.id) + '">اعتمد</button><button type="button" class="st-btn st-r" data-st-no="' + esc(e.id) + '">ارفض</button>') + '</td></tr>';
        }).join('') : '<tr><td colspan="6" class="st-muted">مفيش حاجة مستنية قرار</td></tr>') + '</tbody></table></div>' +
        '<div data-st-confirm></div>' +
        '<details class="st-adv"><summary>اللي اتقرر قبل كده (' + num((data.history || []).length) + ')</summary><div class="st-table-wrap"><table class="st-table"><tbody>' + (data.history || []).map(function (h) {
          return '<tr><td>' + esc(h.name) + '</td><td>' + esc(day(h.from)) + ' ← ' + esc(day(h.to)) + '</td><td>' + actionChip(h) + '</td><td>' + ({ notified: h.action === 'dismissal' ? 'اطّلعت' : 'اتبلّغ', approved: 'اتعتمد' + (h.amount != null ? ' — ' + num(h.amount, 2) + ' ج.م' : ''), rejected: 'اترفض' }[h.status] || esc(h.status)) + (h.over_cap ? ' (فوق السقف)' : '') + '</td><td>' + esc(h.decided_by || '') + '</td><td>' + esc(h.note || '') + '</td></tr>';
        }).join('') + '</tbody></table></div></details>' +
        '<div class="st-note">الخطوات جوه الـ3 شهور: تنبيه لفظي، تنبيه لفظي، خصم نص يوم، خصم يوم، خصم يومين، وبعدين «فصل مقترح» (تنبيه ليك وللموارد البشرية بس، ومحتاج إجراءات قانونية). مش بيتحسب: أيام الإجازة والغياب المسجّل والإجازات الرسمية، والأيام اللي القسم كله كان فيها هادي أو الموظف كان لوحده. الخصم ما بيتنفذش غير لما إنت أو الموارد البشرية تعتمده، وبيدخل المرتب من مسار الجزاءات. قانون العمل حاطط سقف للخصم في الشهر — حطّه من «خيارات متقدمة» بعد ما تراجعه مع المستشار.</div>';
    }
    function incentTab() {
      var list = data.incentives_due || [], ts = data.settings && data.settings.target_start;
      return '<h3 class="st-sub">الحوافز المستحقة — ' + esc(monthLabel(data.month)) + '</h3>' +
        (ts && String(data.month || '') < String(ts) ? '<p class="st-trial st-small" data-st-trial>فترة تجريبية: التارجت بيبدأ يتحسب من ' + esc(day(ts)) + '، فمفيش حوافز عن الشهر ده.</p>' : '') + '<div class="st-table-wrap"><table class="st-table"><thead><tr><th>الموظف</th><th>القسم</th><th>النوع</th><th>التحقيق</th><th>الحافز</th><th></th></tr></thead><tbody>' +
        (list.length ? list.map(function (x) {
          return '<tr data-st-incent="' + esc(x.admin_id) + '"><td>' + esc(x.name) + '</td><td>' + esc(x.dept_label) + '</td><td>' + (x.kind === 'year' ? 'سنوي' : 'شهري') + '</td><td>' + num(x.achievement, 1) + '% (مستوى ' + num(x.tier) + '%)</td><td>' +
            num(x.pct, 2) + '% = ' + (x.amount != null ? num(x.amount, 2) + ' ج.م' : '<span class="st-chip st-grey">مفيش عقد عمل بمرتب</span>') + '</td><td class="st-actions">' +
            (x.status ? '<span class="st-chip st-ok">اتسجّل في المرتب (' + ({ pending: 'مستني مراجعة', approved: 'اتعتمد', rejected: 'اترفض' }[x.status] || esc(x.status)) + ')</span>'
              : x.amount != null ? '<button type="button" class="st-btn st-p" data-st-pay="' + esc(x.admin_id) + '" data-st-pay-kind="' + esc(x.kind) + '">اعتمد الحافز</button>' : '') + '</td></tr>';
        }).join('') : '<tr><td colspan="6" class="st-muted">مفيش حوافز مستحقة للشهر ده (أو الشهر لسه ما خلصش)</td></tr>') + '</tbody></table></div>' +
        '<p class="st-muted st-small">الحافز ما بيتصرفش لوحده: «اعتمد الحافز» بيسجّله في المرتب كحافز مستني مراجعة الموارد البشرية زي أي إضافة. السنوي بيظهر في شهر ديسمبر بعد ما السنة تخلص.</p>';
    }
    function confirmBox(text, yes, onYes) {
      var box = body.querySelector('[data-st-confirm]');
      box.innerHTML = '<div class="st-confirm st-card" role="alertdialog" aria-label="تأكيد"><div class="st-form-head"><b>' + esc(text) + '</b><button type="button" class="st-x" data-st-confirm-close aria-label="إغلاق">' + X_ICON + '</button></div><div data-st-confirm-extra></div><div class="st-actions"><button type="button" class="st-btn st-p" data-st-confirm-yes>' + esc(yes) + '</button><button type="button" class="st-btn" data-st-confirm-no>لا، تراجع</button></div></div>';
      var close = function () { box.innerHTML = ''; };
      box.querySelector('[data-st-confirm-close]').onclick = close; box.querySelector('[data-st-confirm-no]').onclick = close;
      box.querySelector('[data-st-confirm-yes]').onclick = function () { onYes(box); };
      box.scrollIntoView && box.scrollIntoView({ block: 'nearest' });
      return box;
    }
    // phone: each row becomes a small block; every cell carries its column name (CSS shows it under 700px)
    function labelCells(scope) {
      scope.querySelectorAll('.st-table').forEach(function (t) {
        var heads = [].map.call(t.querySelectorAll('thead th'), function (h) { return h.textContent.trim(); });
        if (!heads.length) return;
        t.querySelectorAll('tbody tr').forEach(function (tr) { [].forEach.call(tr.children, function (td, i) { if (td.colSpan === 1 && heads[i] && !td.hasAttribute('data-l')) td.setAttribute('data-l', heads[i]); }); });
      });
    }
    function render() {
      var q = (data.queue || []).length;
      body.innerHTML = '<div class="st-month" role="group" aria-label="شهر التارجت"><button type="button" class="st-btn st-mnav" data-st-month-prev aria-label="الشهر اللي فات">→ الشهر اللي فات</button><b data-st-month-label>' + esc(monthLabel(data.month)) + '</b><button type="button" class="st-btn st-mnav" data-st-month-next aria-label="الشهر الجاي">الشهر الجاي ←</button></div>' +
        '<p class="st-error" role="alert" data-st-err hidden></p><div class="st-tabs" role="tablist">' + [['targets', 'التارجت'], ['people', 'متابعة الموظفين'], ['queue', 'التنبيهات والخصومات'], ['incent', 'الحوافز المستحقة']].map(function (t) {
          var cnt = t[0] === 'queue' ? q : t[0] === 'incent' ? (data.incentives_due || []).filter(function (x) { return !x.status; }).length : 0;
          return '<button type="button" role="tab" data-st-tab="' + t[0] + '" aria-selected="' + (tab === t[0]) + '"' + (tab === t[0] ? ' class="st-on"' : '') + '>' + t[1] + (cnt ? ' <span class="st-chip st-late">' + num(cnt) + '</span>' : '') + '</button>';
        }).join('') + '</div><div class="st-pane" data-st-pane>' + (tab === 'targets' ? targetsTab() : tab === 'people' ? peopleTab() : tab === 'incent' ? incentTab() : queueTab()) + '</div>';
      labelCells(body);
      body.querySelectorAll('[data-st-tab]').forEach(function (b) { b.onclick = function () { tab = b.getAttribute('data-st-tab'); render(); }; });
      var shift = function (k) { var d = new Date(String(data.month).slice(0, 10) + 'T12:00:00'); d.setMonth(d.getMonth() + k); month = d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-01'; load(); };
      body.querySelector('[data-st-month-prev]').onclick = function () { shift(-1); };
      body.querySelector('[data-st-month-next]').onclick = function () { shift(1); };
      var bp = body.querySelector('[data-st-board-prov]');
      if (bp) rpc('staff_net_breakdown', { p_month: data.month }).then(function (b) { if (bp.isConnected && b && b.provisional) bp.innerHTML = '<p class="st-muted st-small" data-st-provisional>رقم الشهر ده «لحد النهارده» — الشهر لسه ما اتقفلش، والمصاريف اللي بتتسجل آخر الشهر (زي المرتبات) هتغيّره.</p>'; }).catch(function () {});
      body.querySelectorAll('[data-st-edit]').forEach(function (b) { b.onclick = function () { editor(b.getAttribute('data-st-edit')); }; });
      body.querySelectorAll('[data-st-approve]').forEach(function (b) {
        b.onclick = function () { var id = b.getAttribute('data-st-approve'); act(b.getAttribute('data-st-kind') === 'target' ? rpc('report_targets_admin', { p_action: 'approve', p_payload: { id: id } }) : rpc('staff_targets_admin', { p_action: 'incentive_approve', p_payload: { id: id } }), 'اتعتمد'); };
      });
      body.querySelectorAll('[data-st-reject-proposal]').forEach(function (b) {
        b.onclick = function () { var id = b.getAttribute('data-st-reject-proposal'); act(b.getAttribute('data-st-kind') === 'target' ? rpc('report_targets_admin', { p_action: 'reject', p_payload: { id: id } }) : rpc('staff_targets_admin', { p_action: 'incentive_reject', p_payload: { id: id } }), 'اترفض'); };
      });
      var sf = body.querySelector('[data-st-settings-form]');
      if (sf) sf.onsubmit = function (e) {
        e.preventDefault();
        var p = { reason: sf.reason.value, quiet_day_visits: sf.quiet_day_visits.value, deduction_cap_days: sf.deduction_cap_days.value, week_calendar_days: sf.week_calendar_days.value,
          start_day: sf.start_day.value, incentive_basis: sf.incentive_basis.value, peer_min_cases: sf.peer_min_cases.value, week_extra_steps: sf.week_extra_steps.value, enabled_depts: [].slice.call(sf.querySelectorAll('input[name=dept]:checked')).map(function (i) { return i.value; }) };
        delete p.quiet_day_visits;  // replaced by the colleagues comparison — not sent any more
        if (data.is_approver) { p.incentive_month_pct = [0, 1, 2].map(function (i) { return Number(sf['mpct' + i].value); }); p.incentive_year_pct = [0, 1, 2].map(function (i) { return Number(sf['ypct' + i].value); }); }
        act(rpc('staff_targets_admin', { p_action: 'settings', p_payload: p }), 'الإعدادات اتحفظت');
      };
      var s = body.querySelector('[data-st-search]');
      if (s) s.oninput = function () { query = s.value.trim(); body.querySelector('[data-st-people-body]').innerHTML = peopleRows(); labelCells(body); };
      body.querySelectorAll('[data-st-notify]').forEach(function (b) { b.onclick = function () { act(rpc('staff_commitment_decide', { p_event: b.getAttribute('data-st-notify'), p_action: 'notify', p_payload: {} }), 'اتسجّل'); }; });
      body.querySelectorAll('[data-st-pay]').forEach(function (b) { b.onclick = function () { act(rpc('staff_targets_admin', { p_action: 'incentive_pay', p_payload: { admin_id: b.getAttribute('data-st-pay'), kind: b.getAttribute('data-st-pay-kind'), month: data.month } }), 'الحافز اتسجّل في المرتب'); }; });
      body.querySelectorAll('[data-st-ok]').forEach(function (b) {
        b.onclick = function () {
          var id = b.getAttribute('data-st-ok');
          rpc('staff_commitment_decide', { p_event: id, p_action: 'approve', p_payload: {} }).then(function () { toast('الخصم اتعتمد ودخل المرتب'); return load(); }).catch(function (e) {
            var m = (e && e.message) || '';
            if (/^CAP:/.test(m)) confirmBox(msg(e), 'أيوه، اعتمد رغم السقف', function () { act(rpc('staff_commitment_decide', { p_event: id, p_action: 'approve', p_payload: { confirm_over_cap: true } }), 'الخصم اتعتمد (فوق السقف)'); });
            else showErr(msg(e));
          });
        };
      });
      body.querySelectorAll('[data-st-no]').forEach(function (b) {
        b.onclick = function () {
          var id = b.getAttribute('data-st-no'), box = confirmBox('ليه هترفض الخصم ده؟', 'ارفض الخصم', function (bx) {
            var r = bx.querySelector('[data-st-reason]').value.trim(); if (r.length < 3) { bx.querySelector('[data-st-reason]').focus(); return; }
            act(rpc('staff_commitment_decide', { p_event: id, p_action: 'reject', p_payload: { note: r } }), 'الخصم اترفض');
          });
          box.querySelector('[data-st-confirm-extra]').innerHTML = '<label class="st-form">السبب<input type="text" data-st-reason minlength="3" required></label>';
          box.querySelector('[data-st-reason]').focus();
        };
      });
    }
    function load() {
      return rpc('staff_targets_board', month ? { p_month: month } : {}).then(function (x) { if (!d.isConnected) return; data = x; month = x.month; render(); })
        .catch(function (e) { if (d.isConnected) body.innerHTML = '<p class="st-error" role="alert">' + esc(msg(e)) + '</p>'; });
    }
    load();
    return d;
  }

  function mountHome(root, admin) {
    var slot = root && root.querySelector('[data-staff-targets]');
    if (!slot || !admin) return;
    var staff = isStaff(admin), manager = isManager(admin);
    if (!staff && !manager) { slot.hidden = true; slot.innerHTML = ''; return; }
    slot.hidden = false;
    slot.innerHTML = '<section class="ph-card st-home"><div class="ph-card-head"><h2>التارجت والالتزام</h2></div><div class="st-home-btns">' +
      (staff ? '<button type="button" class="st-btn st-p" data-st-open-mine>التارجت بتاعي</button>' : '') +
      (manager ? '<button type="button" class="st-btn st-p" data-st-open-board>التارجت والالتزام — كل الأقسام</button>' : '') + '</div></section>';
    var m = slot.querySelector('[data-st-open-mine]'), b = slot.querySelector('[data-st-open-board]');
    if (m) m.onclick = openMine;
    if (b) b.onclick = openBoard;
  }

  window.SSMPDStaffTargets = { mountHome: mountHome, openMine: openMine, openBoard: openBoard, isStaff: isStaff, isManager: isManager };
})();
