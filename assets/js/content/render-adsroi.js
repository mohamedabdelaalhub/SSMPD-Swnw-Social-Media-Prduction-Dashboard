/* SSMPD — «العائد على الصرف» داخل شاشة إعلانات Meta.
   قراءة فقط: دالة ads_roi_by_campaign (الصرف ← الليدز ← الحجوزات ← الفواتير) + حالة الحدود بالصرف الفعلي.
   لو الدالة لسه مش متطبقة على السيرفر بتظهر رسالة واضحة ومبتكسرش باقي الشاشة. */
(function () {
  "use strict";

  // أهداف تكلفة الحجز: بتتقرا من report_campaign_targets() (جدول الأهداف المعتمدة بتاع شات التقارير). القيم دي احتياطي
  // لحد ما الدالة تتطبق على السيرفر (من الخطة الإعلانية المعتمدة 2026-11-13).
  var DEFAULT_TARGETS = { "PHY1": 120, "LZF1-F": 45, "DEN1": 105 };
  var CODE_RE = /(?:^|[\s|])([A-Z]{2,4}\d(?:-[A-Z])?)(?=$|[\s|])/;

  var state = { period: "7", brand: "", rows: [], limits: [], targets: DEFAULT_TARGETS, error: "", loading: true, el: null, moneyHidden: false, scope: null };

  // «فصل الأرقام المالية» (المالك 2026-12-06 «صلّح الفلوس في تاب العائد كمان»): موظف الصفحات والمصمم والمعتمد يشوفوا الأعداد
  // (ليدز، حجوزات، حضر) من غير الصرف والإيراد وتكلفة الحجز والعائد والحدود والأهداف — زي باقي شاشة إعلانات Meta
  // (window.SSMPDAdsMoneyHidden من ads_safe_rows، أو public.money_scope() لو التاب اتفتح قبل أي قراءة تانية).
  function moneyHidden() { return window.SSMPDAdsMoneyHidden === true || state.moneyHidden === true; }

  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function num(n) { return n == null || isNaN(n) ? 0 : Number(n); }
  function fmtN(n) { return num(n).toLocaleString("en-US", { maximumFractionDigits: 0 }); }
  function ltr(t) { return '<bdi dir="ltr">' + esc(t) + "</bdi>"; }

  function cairoToday() { return new Date().toLocaleDateString("en-CA", { timeZone: "Africa/Cairo" }); }
  function addDays(iso, d) { var t = new Date(iso + "T00:00:00Z"); t.setUTCDate(t.getUTCDate() + d); return t.toISOString().slice(0, 10); }
  function range(period) {
    var today = cairoToday();
    if (period === "7") return { from: addDays(today, -6), to: today };
    if (period === "28") return { from: addDays(today, -27), to: today };
    if (period === "month") return { from: today.slice(0, 8) + "01", to: today };
    return { from: null, to: null };
  }

  function codeOf(name) { var m = CODE_RE.exec(String(name || "")); return m ? m[1] : ""; }
  function targetOf(name) { var c = codeOf(name); return !moneyHidden() && c && state.targets[c] ? state.targets[c] : null; }

  function visibleRows() {
    return state.rows.filter(function (r) { return !state.brand || r.brand === state.brand; });
  }

  function totals(rows) {
    var t = { spend: 0, leads: 0, booked: 0, attended: 0, revenue: 0, msg: 0, form: 0 };
    rows.forEach(function (r) {
      t.spend += num(r.spend); t.leads += num(r.attributed_leads); t.booked += num(r.booked_leads);
      t.attended += num(r.attended_leads); t.revenue += num(r.revenue); t.msg += num(r.msg_started); t.form += num(r.form_leads);
    });
    t.cpb = t.booked > 0 ? t.spend / t.booked : null;
    t.cpa = t.attended > 0 ? t.spend / t.attended : null;
    t.roas = t.spend > 0 ? t.revenue / t.spend : null;
    return t;
  }

  // ───── ستايل سونو الهادي (المالك 2026-12-06 «موافق على الاتنين، كمّل»؛ docs/ui-references/mockups/calm-metaads-tabs-v2.html) ─────
  // نفس البيانات ونفس النداءات؛ العرض بس اتغيّر: كارت أرقام هادي، حدود الصرف وملخص الحالة جنب بعض، أعلى 5 حملات + «كل الحملات».
  function fmtMoney(n) { return moneyHidden() || n == null || isNaN(n) ? "—" : window.SSMPDMoney.format(n, { unit: "ج.م" }); }
  var PERIODS = [["7", "آخر 7 أيام"], ["28", "آخر 28 يوم"], ["month", "الشهر الحالي"], ["all", "من البداية"]];
  var BRANDS = [["", "الكل"], ["sono", "سونو"], ["dr_dina", "د. دينا"]];
  function roasTxt(v) { return moneyHidden() || v == null || isNaN(v) ? "—" : ltr(num(v).toFixed(1) + "×"); }
  function labelOf(list, v) { var x = list.filter(function (p) { return p[0] === v; })[0]; return x ? x[1] : ""; }
  function brandName(b) { return b === "sono" ? "سونو" : b === "dr_dina" ? "د. دينا" : (b || ""); }
  var ICON = {
    gauge: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 18a8 8 0 1116 0M12 18l4-6"/></svg>',
    flag: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M8 12l3 3 5-6"/></svg>',
    trophy: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 21h8M12 17v4M7 4h10v5a5 5 0 01-10 0V4zM7 6H4a3 3 0 003 4M17 6h3a3 3 0 01-3 4"/></svg>',
    list: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/></svg>',
    open: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 12H5M11 6l-6 6 6 6"/></svg>'
  };

  function seg(group, list, on, cls) {
    return '<div class="mxc-seg' + (cls ? " " + cls : "") + '" role="group" aria-label="' + (group === "period" ? "الفترة" : "الصفحة") + '">' + list.map(function (p) {
      return '<button type="button" class="' + (p[0] === on ? "on" : "") + '" aria-pressed="' + (p[0] === on) + '" data-roi-' + group + '="' + p[0] + '">' + esc(p[1]) + "</button>";
    }).join("") + "</div>";
  }

  function kpi(label, value, note, cls) {
    return '<div class="mxc-stat roi-kpi' + (cls ? " " + cls : "") + '"><dt>' + esc(label) + "</dt><dd>" + value + '</dd><span class="sub">' + note + "</span></div>";
  }

  var MONEY_ONLY = '<p class="roi-muted">بتظهر لمدير المركز والحسابات بس (فصل الأرقام المالية).</p>';
  function limitsHtml() {
    if (moneyHidden()) return MONEY_ONLY;
    var rows = state.limits.filter(function (l) { return !state.brand || l.brand === state.brand; });
    if (!rows.length) return '<p class="roi-muted">مفيش حدود صرف مفعّلة.</p>';
    return rows.map(function (l) {
      var pct = Math.max(0, num(l.pct)), spent = num(l.spent), cls, chip;
      if (spent === 0) { cls = "mut"; chip = "مفيش صرف"; }
      else if (pct >= 100) { cls = "bad"; chip = "وصل الحد"; }
      else if (pct >= 80) { cls = "warn"; chip = "قرّب يوصل"; }
      else { cls = "ok"; chip = "آمن"; }
      return '<div class="roi-meter"><div class="t"><span>' + esc(l.label) + '</span><span class="roi-chip ' + cls + '">' + chip + "</span></div>" +
        '<div class="sub">' + fmtN(spent) + " من " + fmtN(l.amount) + " ج.م</div>" +
        '<div class="roi-track"><div class="roi-fill ' + cls + '" style="width:' + Math.min(pct, 100) + '%"></div></div></div>';
    }).join("");
  }

  // حجوزات بكود إعلان من الاستقبال (owner 2026-12-13): عدّ منفصل جنب عدّ الليدز — بيتحسب حتى لو من غير ليد
  function codeBookingsHtml() {
    var c = state.codeBk;
    if (!c || !num(c.total)) return "";
    var camps = (c.campaigns || []).slice(0, 5).map(function (x) {
      return '<div class="roi-meter"><div class="t"><span>' + esc(x.campaign_name || x.campaign_id) + '</span><b>' + fmtN(x.bookings) + '</b></div><div class="sub">' + fmtN(x.with_lead) + " منها بليد · حضر " + fmtN(x.attended) + "</div></div>";
    }).join("");
    var unk = num(c.unknown) ? '<p class="roi-muted">«كود غير معروف»: ' + fmtN(c.unknown) + " حجز — الأكواد المكتوبة: " + (c.unknown_codes || []).slice(0, 6).map(function (u) { return '<bdi dir="ltr">' + esc(u.code_typed) + "</bdi> (" + fmtN(u.n) + ")"; }).join("، ") + "</p>" : "";
    return '<section class="mxc-card mxc-list roi-codebk"><div class="mxc-lc-h"><span class="mxc-halo">' + ICON.flag + '</span><div><h3>حجوزات بكود إعلان من الاستقبال</h3><p>' + fmtN(c.total) + " حجز في الفترة — " + fmtN(c.with_lead) + ' منها اتعمل لها ليد · العدّ ده جنب عدّ الليدز مش بدله</p></div></div>' + (camps || '<p class="roi-muted">مفيش حجز بكود معروف.</p>') + unk + "</section>";
  }

  function summaryHtml(rows) {
    if (moneyHidden()) return MONEY_ONLY;
    var items = rows.filter(function (r) { return targetOf(r.campaign_name) && r.cost_per_booking != null; });
    if (!items.length) return '<p class="roi-muted">لسه مفيش حجوزات منسوبة لحملات ليها هدف — الملخص هيظهر أول ما يبقى فيه حجز.</p>';
    return items.map(function (r) {
      var tg = targetOf(r.campaign_name), c = num(r.cost_per_booking), ok = c <= tg, diff = Math.abs(Math.round(tg - c));
      return '<div class="roi-meter"><div class="t"><b>' + ltr(codeOf(r.campaign_name)) + '</b><span class="roi-chip ' + (ok ? "ok" : "bad") + '">' + (ok ? "داخل الهدف" : "فوق الهدف") + "</span></div>" +
        '<div class="sub">تكلفة الحجز ' + fmtMoney(c) + " والهدف " + fmtMoney(tg) + " — " + (ok ? "وفّرت " : "زيادة ") + fmtN(diff) + " ج.م لكل حجز</div></div>";
    }).join("");
  }

  // سطر حملة واحد — نفس الأعمدة القديمة (الحملة + الكود، الصرف، ليدز، حجوزات + حضر، تكلفة الحجز مقابل الهدف، العائد).
  function campHead() {
    return '<div class="mxc-thead roi6"><span>الحملة</span><span class="n">الصرف</span><span class="n">ليدز</span><span class="n">حجوزات</span><span class="n">تكلفة الحجز مقابل الهدف</span><span class="n">العائد</span></div>';
  }
  function campRow(r, sel) {
    var name = r.campaign_name || ("حملة غير معروفة (" + r.campaign_id + ")"), code = codeOf(r.campaign_name), tg = targetOf(r.campaign_name);
    var cell = "<b>—</b>";
    if (r.cost_per_booking != null) {
      var c = num(r.cost_per_booking);
      if (tg) {
        var ok = c <= tg, w = Math.min(100, Math.round(100 * c / (tg * 2)));
        cell = '<span class="roi-tc"><span class="top"><b>' + fmtMoney(c) + '</b><span class="roi-chip ' + (ok ? "ok" : "bad") + '">الهدف ' + fmtN(tg) + "</span></span>" +
          '<span class="roi-scale"><i class="' + (ok ? "ok" : "bad") + '" style="width:' + w + '%"></i><u></u></span></span>';
      } else cell = "<b>" + fmtMoney(c) + "</b>";
    }
    return '<button type="button" class="mxc-trow roi6' + (sel ? " sel" : "") + '" data-ma-camp="' + esc(r.campaign_id) + '"><span class="t"><b>' + esc(name) + "</b><small>" +
      [code ? ltr(code) : "", esc(brandName(r.brand))].filter(Boolean).join(" · ") + "</small></span>" +
      '<span class="n s1"><span class="lbl">الصرف</span><b>' + fmtMoney(r.spend) + "</b></span>" +
      '<span class="n hide-m"><b>' + fmtN(r.attributed_leads) + "</b></span>" +
      '<span class="n hide-m"><b>' + fmtN(r.booked_leads) + '</b><small class="code">حضر ' + fmtN(r.attended_leads) + "</small></span>" +
      '<span class="n hide-m">' + cell + "</span>" +
      '<span class="n s2"><span class="lbl">العائد</span><b>' + roasTxt(r.roas) + "</b></span></button>";
  }
  // تفاصيل حملة (كل الأرقام + الهدف + الحالة) — نافذة في شاشة إعلانات Meta.
  function campDetail(r) {
    var tg = targetOf(r.campaign_name), c = r.cost_per_booking == null ? null : num(r.cost_per_booking), ok = tg && c != null ? c <= tg : null;
    var roas = roasTxt(r.roas);
    var money = function (v) { return v == null ? "—" : fmtMoney(v); };
    var facts = function (list) { return '<dl class="mxc-facts mx-facts">' + list.map(function (f) { return "<div><dt>" + f[0] + "</dt><dd>" + f[1] + "</dd></div>"; }).join("") + "</dl>"; };
    return '<dl class="mxc-mini"><div><dt>الصرف</dt><dd>' + fmtMoney(r.spend) + "</dd></div><div><dt>الحجوزات</dt><dd>" + fmtN(r.booked_leads) + "</dd></div><div><dt>العائد</dt><dd>" + roas + "</dd></div></dl>" +
      '<div class="mxc-grp"><h4>الأرقام</h4>' + facts([["الحملة", esc(r.campaign_name || ("حملة غير معروفة (" + r.campaign_id + ")"))], ["الكود", codeOf(r.campaign_name) ? ltr(codeOf(r.campaign_name)) : "—"],
        ["الصفحة", esc(brandName(r.brand) || "—")], ["الصرف", fmtMoney(r.spend)], ["ليدز", fmtN(r.attributed_leads)], ["ماسنجر", fmtN(r.msg_started)], ["فورم", fmtN(r.form_leads)],
        ["تكلفة الليد", money(r.cost_per_lead)], ["حجوزات", fmtN(r.booked_leads)], ["حضر", fmtN(r.attended_leads)], ["تكلفة الحضور", money(r.cost_per_attended)],
        ["الإيراد", fmtMoney(r.revenue)], ["العائد", roas]]) + "</div>" +
      '<div class="mxc-grp"><h4>تكلفة الحجز مقابل الهدف</h4>' + (moneyHidden() ? MONEY_ONLY : facts([["تكلفة الحجز", money(c)], ["الهدف", tg ? fmtMoney(tg) : "مفيش هدف للحملة دي"],
        ["الحالة", ok == null ? "—" : '<span class="roi-chip ' + (ok ? "ok" : "bad") + '">' + (ok ? "داخل الهدف" : "فوق الهدف") + "</span>"]])) + "</div>";
  }
  function byBooked(a, b) { return num(b.booked_leads) - num(a.booked_leads) || num(b.attributed_leads) - num(a.attributed_leads); }
  function byRoas(a, b) { var x = a.roas == null ? -1 : num(a.roas), y = b.roas == null ? -1 : num(b.roas); return y - x || num(b.spend) - num(a.spend); }

  function html() {
    var head = '<div class="roi-h"><div><h2>العائد على الصرف</h2><p>كل جنيه اتصرف على الإعلانات رجع كام ليد وكام حجز وكام إيراد</p></div>' +
      '<div class="roi-segs">' + seg("period", PERIODS, state.period) + seg("brand", BRANDS, state.brand, "b3") + "</div></div>";
    if (state.error) return '<section class="mxc-card roi-tab">' + head + '<p class="roi-muted">' + esc(state.error) + "</p></section>";
    var rows = visibleRows(), t = totals(rows), empty = !rows.length || (t.spend === 0 && t.leads === 0);
    var limits = '<section class="mxc-card mxc-list roi-limits"><div class="mxc-lc-h"><span class="mxc-halo">' + ICON.gauge + '</span><div><h3>حدود الصرف</h3><p>الصرف الفعلي مقابل كل حد</p></div></div>' + limitsHtml() + "</section>";
    if (empty) {
      return '<section class="mxc-card roi-tab">' + head + '<div class="roi-empty"><h4>' + (moneyHidden() ? "لسه مفيش ليدز من الإعلانات" : "لسه مفيش صرف على الإعلانات") + '</h4><p>أول ما تفعّل حملة وتبدأ تصرف، الأرقام هتظهر هنا لوحدها (المزامنة كل يوم الساعة 6 الصبح).</p></div></section>' + limits;
    }
    var out = '<section class="mxc-card roi-tab">' + head + '<dl class="roi-kpis">' +
      kpi("الصرف", fmtMoney(t.spend), "من " + fmtN(rows.length) + " حملة") +
      kpi("الليدز", fmtN(t.leads), fmtN(t.msg) + " ماسنجر · " + fmtN(t.form) + " فورم") +
      kpi("الحجوزات", fmtN(t.booked), (t.leads ? Math.round(100 * t.booked / t.leads) + "% من الليدز" : "—") + " · حضر " + fmtN(t.attended)) +
      kpi("تكلفة الحجز", t.cpb == null ? "—" : fmtMoney(Math.round(t.cpb * 100) / 100), t.cpa == null ? "تكلفة الحضور —" : "تكلفة الحضور " + fmtMoney(Math.round(t.cpa * 100) / 100), "hero") +
      kpi("العائد على الصرف", roasTxt(t.roas), "إيراد " + fmtMoney(t.revenue), "roas") + "</dl></section>";
    out += codeBookingsHtml();
    out += '<div class="mxc-two">' + limits +
      '<section class="mxc-card mxc-list roi-status"><div class="mxc-lc-h"><span class="mxc-halo green">' + ICON.flag + '</span><div><h3>ملخص الحالة</h3><p>تكلفة الحجز مقابل هدف كل حملة</p></div></div>' + summaryHtml(rows) + "</section></div>";
    var top = rows.slice().sort(moneyHidden() ? byBooked : byRoas).slice(0, 5);
    out += '<section class="mxc-card mxc-table-card roi-top"><div class="mxc-lc-h"><span class="mxc-halo">' + ICON.trophy + '</span><div><h3>' + (moneyHidden() ? "أعلى 5 حملات في الحجوزات" : "أعلى 5 حملات في العائد") + '</h3><p>' +
      (rows.length > 5 ? "الحملات الباقية في «كل الحملات»" : "كل الحملات في الفترة دي") + '</p></div></div><div class="roi-tbl">' + campHead() + top.map(function (r) { return campRow(r); }).join("") + "</div></section>";
    out += '<button type="button" class="mxc-card mxc-open-all" data-ma-roi-all><span class="mxc-halo">' + ICON.list + '</span><span class="grow"><b>كل الحملات (' + fmtN(rows.length) + ')</b><p>دوّر بالاسم أو الكود، رتّب، وافتح أي حملة تشوف أرقامها كلها</p></span><span class="mxc-btn soft">افتح ' + ICON.open + "</span></button>";
    return out;
  }

  function wire(el) {
    el.querySelectorAll("[data-roi-period]").forEach(function (b) { b.onclick = function () { state.period = b.getAttribute("data-roi-period"); load(el); }; });
    el.querySelectorAll("[data-roi-brand]").forEach(function (b) { b.onclick = function () { state.brand = b.getAttribute("data-roi-brand"); paint(el); }; });
  }
  // The Meta Ads screen shows the same totals in its top line (owner 2026-11-29): tell it after every paint/load.
  function notify() { var api = window.SSMPDAdsRoi; if (api && typeof api.onPaint === "function") { try { api.onPaint(); } catch (e) {} } }
  function paint(el) { el.innerHTML = html(); wire(el); notify(); }

  function load(el) {
    state.el = el; state.loading = true; notify();
    el.innerHTML = '<div class="loading">بيحمّل العائد على الصرف…</div>';
    var r = range(state.period), db = window.SSMPDDb;
    Promise.all([
      db.adsRoiByCampaign(r.from, r.to),
      db.adsActualLimitsStatus().catch(function () { return []; }),
      (db.adsRoiTargets ? db.adsRoiTargets() : Promise.resolve(null)).catch(function () { return null; }),
      (typeof window.SSMPDAdsMoneyHidden !== "boolean" && state.scope == null && db.moneyScope ? db.moneyScope() : Promise.resolve(null)).catch(function () { return null; }),
      (db.adsCodeBookings ? db.adsCodeBookings(r.from, r.to) : Promise.resolve(null)).catch(function () { return null; })
    ]).then(function (res) {
      state.codeBk = res[4] || null;
      if (res[3] != null) { state.scope = String(res[3]); state.moneyHidden = state.scope !== "all"; }
      state.rows = res[0] || []; state.limits = res[1] || []; state.error = ""; state.loading = false;
      var t = res[2];
      state.targets = Object.assign({}, DEFAULT_TARGETS);
      if (t && t.length) { state.targets = {}; t.forEach(function (x) { if (x && x.code && Number(x.target) > 0) state.targets[x.code] = Number(x.target); }); }
      paint(el);
    }).catch(function (e) {
      var m = String((e && e.message) || e || "");
      state.rows = []; state.limits = []; state.loading = false;
      state.error = /ads_roi_by_campaign|schema cache|does not exist|PGRST202|404/i.test(m)
        ? "حساب العائد على الصرف لسه مش مفعّل على السيرفر. هيشتغل بعد تطبيق التحديث بموافقة مدير المركز."
        : "تعذّر تحميل العائد على الصرف: " + m;
      paint(el);
    });
  }

  function mount(el) { if (el && window.SSMPDDb && window.SSMPDDb.adsRoiByCampaign) load(el); }

  // Read-only summary + period switch for the top line of the Meta Ads screen (same rows, same RPC, same filter).
  function summary() { var rows = visibleRows(); return { period: state.period, loading: state.loading, error: state.error, count: rows.length, totals: totals(rows) }; }
  function setPeriod(p) { state.period = p; if (state.el) load(state.el); }

  // للشاشة الكاملة «كل الحملات» ونافذة التفاصيل في شاشة إعلانات Meta (نفس الصفوف المحمّلة، مفيش نداء جديد).
  function rows() { return visibleRows().slice(); }
  function labels() { return { period: labelOf(PERIODS, state.period), brand: labelOf(BRANDS, state.brand) }; }

  window.SSMPDAdsRoi = { mount: mount, moneyHidden: moneyHidden, summary: summary, setPeriod: setPeriod, onPaint: null, rows: rows, labels: labels, campHead: campHead, campRow: campRow, campDetail: campDetail,
    codeOf: codeOf, _html: html, _state: state, _totals: totals, _codeOf: codeOf, _targetOf: targetOf };
})();
