/* «بيان الحالات» و«توزيع الإيرادات» — قسمان داخل تاب «التقارير» (المالك 2026-12-17: «موافق على الشكل، ابدأ التنفيذ»، التصوّر #1539).
   - شريط تصفية واحد لكل قسم: يوم أو فترة من التقويم (مع اختيارات جاهزة)، والفرع، والقسم، والطبيب، والموظف، والتجميع.
   - التقارير الموجودة تظهر هنا أيضًا وتبقى في مكانها الأصلي؛ التقارير الجديدة: بيان الحالات التفصيلي، حالات وإيرادات كل موظف،
     المقارنة الشهرية / السنوية (الدوال report_case_* في 20261217100000). المرضى برقم الملف فقط. صياغة التقارير بالفصحى.
   - يُحمَّل مع شاشة التقارير فقط (قاعدة المالك 2026-12-16، SSMPDLazy). */
(function () {
  "use strict";
  var R = window.SSMPDRenderReports;
  if (!R || !R._api || window.SSMPDReportSections) return;
  var A = R._api, DEFS = R._defs, esc = A.esc, fmtNum = A.fmtNum, num = A.num;
  if (window.SSMPDLazy) window.SSMPDLazy.css("assets/css/reports-sections.css?v=h-6d0e6a90af53").catch(function () {});

  var PAY = { cash: "نقدًا", pos: "بطاقة", instapay: "إنستاباي", bank: "تحويل بنكي", wallet: "محفظة" };
  var PAYER = { cash: "نقدي", insurance: "تأمين", contract: "تعاقد", package: "باقة" };
  var SOURCES = { whatsapp: "واتساب", messenger: "ماسنجر", instagram: "إنستجرام", facebook_form: "نموذج فيسبوك", phone: "الهاتف", clinic: "من العيادة",
    doctor_referral: "تحويل من طبيب", unknown: "غير معروف", walk_in: "حضور مباشر" };
  var MONTHS = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"];
  var SINCE = "2020-01-01";
  var NEW = { case_statement: 1, cases_by_employee: 1, cases_compare: 1, cases_by_department: 1, cases_by_doctor: 1, top_services: 1, peak_hours: 1,
    avg_case_value: 1, discounts_by_employee: 1, lost_followups: 1 };
  var WEEK = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];
  var COLORS = ["#0F369D", "#00B0BD", "#F15A22", "#16212E", "#8FA6DE", "#B9C1CF", "#5B6577", "#D6E0F6"];

  function C(k, l, t, map) { return { k: k, l: l, t: t || "text", map: map }; }
  function d0(s) { var p = String(s).split("-"); return new Date(+p[0], +p[1] - 1, +p[2]); }
  function addDays(s, n) { var d = d0(s); d.setDate(d.getDate() + n); return A.iso(d); }
  function today() { return A.iso(new Date()); }
  function days(a, b) { return Math.round((d0(b) - d0(a)) / 864e5); }
  function dateAr(s) { var d = d0(s); return d.getDate() + " " + MONTHS[d.getMonth()] + " " + d.getFullYear(); }
  function pf(f) { var x = {}; if (f.specialty) x.specialty = f.specialty; if (f.provider) x.provider_id = f.provider; if (f.employee) x.employee_id = f.employee; return x; }
  function opt(v, label, cur) { return '<option value="' + esc(v) + '"' + (cur === v ? " selected" : "") + ">" + esc(label) + "</option>"; }

  // ── shared filter fields for the new reports (inside the report screen) ─────────────────────────────────
  function caseFilters(extra) {
    return function (f, o) {
      var h = '<label class="rc-f"><span>القسم</span><select data-f="specialty" data-searchable><option value="">جميع الأقسام</option>' +
        (o.specialties || []).map(function (s) { return opt(s, s, f.specialty); }).join("") + "</select></label>";
      h += '<label class="rc-f"><span>الطبيب</span><select data-f="provider" data-searchable><option value="">جميع الأطباء</option>' +
        (o.doctors || []).map(function (x) { return opt(x.id, x.name, f.provider); }).join("") + "</select></label>";
      h += '<label class="rc-f"><span>الموظف</span><select data-f="employee" data-searchable><option value="">جميع الموظفين</option>' +
        (o.employees || []).map(function (x) { return opt(x.id, x.name, f.employee); }).join("") + "</select></label>";
      return h + (extra ? extra(f) : "");
    };
  }
  function seg(key, f, list) {
    return '<label class="rc-f"><span>' + list[0] + '</span><select data-f="' + key + '" data-ss-off>' + list.slice(1).map(function (p) { return opt(p[0], p[1], f[key] || list[1][0]); }).join("") + "</select></label>";
  }

  // ── the three NEW reports ─────────────────────────────────────────────────────────────────────────────
  DEFS.case_statement = {
    sub: "كل خدمة مكتملة في سطر: رقم الملف، والخدمة، والقسم، والطبيب، والموظف، والمبالغ، وطريقة الدفع.",
    range: true, extraFilters: caseFilters(),
    cols: [C("at", "التاريخ والوقت", "dt"), C("patient_file", "رقم الملف"), C("service", "الخدمة"), C("specialty", "القسم"), C("doctor", "الطبيب"),
      C("employee", "الموظف"), C("gross", "الإجمالي", "money"), C("discount", "الخصم", "money"), C("net", "الصافي", "money"),
      C("pay_label", "طريقة الدفع"), C("payer_kind", "جهة الدفع", "status", PAYER)],
    totalKeys: { gross: 1, discount: 1, net: 1 },
    load: function (f) {
      return A.rpc("report_case_statement", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: pf(f) }).then(function (d) {
        (d && d.rows || []).forEach(function (r) { r.pay_label = r.pay_method ? String(r.pay_method).split(",").map(function (m) { return PAY[m] || m; }).join(" + ") : (r.payer_kind === "package" ? "من الباقة" : "—"); });
        return d;
      });
    },
    tiles: function (d) {
      var t = d.totals || {};
      return [{ l: "عدد الحالات", v: fmtNum(t.cases), hero: true, sub: fmtNum(t.services) + " خدمة" }, { l: "صافي الإيراد", v: A.money(t.net) },
        { l: "الإجمالي قبل الخصم", v: A.money(t.gross) }, { l: "الخصومات", v: A.money(t.discount) }];
    },
    notice: function (d) { var t = d.totals || {}; return num(d.shown) < num(t.services) ? "يعرض الجدول أحدث " + fmtNum(d.shown) + " سطر من " + fmtNum(t.services) + "، والإجماليات تشمل الفترة كلها. ضيّق الفترة أو استخدم التصفية لعرض الباقي." : ""; }
  };
  DEFS.cases_by_employee = {
    sub: "عدد الحالات والإجمالي والخصم والصافي لكل موظف أضاف الخدمة، إجمالًا أو يوميًا أو شهريًا.",
    range: true,
    extraFilters: caseFilters(function (f) { return seg("group", f, ["التجميع", ["total", "إجمالي"], ["month", "شهري"], ["day", "يومي"]]); }),
    cols: [C("employee", "الموظف"), C("period", "الفترة"), C("cases", "الحالات", "int"), C("services", "الخدمات", "int"), C("gross", "الإجمالي", "money"),
      C("discount", "الخصم", "money"), C("net", "الصافي", "money"), C("discount_pct", "نسبة الخصم", "pct")],
    totalKeys: { cases: 1, services: 1, gross: 1, discount: 1, net: 1, discount_pct: 1 },
    load: function (f) { var x = pf(f); x.group = f.group || "total"; return A.rpc("report_cases_by_employee", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: x }); },
    tiles: function (d) {
      var t = d.totals || {};
      return [{ l: "صافي الإيراد", v: A.money(t.net), hero: true, sub: fmtNum(t.cases) + " حالة" }, { l: "الإجمالي قبل الخصم", v: A.money(t.gross) },
        { l: "الخصومات", v: A.money(t.discount), sub: t.discount_pct == null ? "" : fmtNum(t.discount_pct) + "% من الإجمالي" }, { l: "عدد الموظفين", v: fmtNum(new Set((d.rows || []).map(function (r) { return r.employee_id; })).size) }];
    }
  };
  DEFS.cases_compare = {
    sub: "الحالات وصافي الإيراد لكل قسم أو طبيب، مقارنةً بالأيام نفسها من الشهر الماضي أو العام الماضي.",
    range: true,
    extraFilters: caseFilters(function (f) {
      return seg("mode", f, ["المقارنة", ["month", "مقارنة شهرية"], ["year", "مقارنة سنوية"]]) + seg("dim", f, ["حسب", ["specialty", "القسم"], ["doctor", "الطبيب"]]);
    }),
    cols: [C("name", "القسم / الطبيب"), C("cases_cur", "الحالات", "int"), C("cases_prev", "حالات الفترة السابقة", "int"), C("cases_pct", "تغير الحالات", "pct"),
      C("net_cur", "الصافي", "money"), C("net_prev", "صافي الفترة السابقة", "money"), C("net_pct", "تغير الصافي", "pct")],
    totalKeys: { cases_cur: 1, cases_prev: 1, cases_pct: 1, net_cur: 1, net_prev: 1, net_pct: 1 },
    load: function (f) { var x = pf(f); x.mode = f.mode || "month"; x.dim = f.dim || "specialty"; return A.rpc("report_cases_compare", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: x }); },
    tiles: function (d) {
      var t = d.totals || {}, arrow = function (p) { return p == null ? "لا توجد بيانات سابقة للمقارنة" : (p > 0 ? "▲ +" : p < 0 ? "▼ " : "") + fmtNum(p) + "% عن الفترة السابقة"; };
      return [{ l: "صافي الإيراد", v: A.money(t.net_cur), hero: true, sub: arrow(t.net_pct) }, { l: "صافي الفترة السابقة", v: A.money(t.net_prev) },
        { l: "الحالات", v: fmtNum(t.cases_cur), sub: arrow(t.cases_pct) }, { l: "حالات الفترة السابقة", v: fmtNum(t.cases_prev) }];
    },
    notice: function (d) { var p = d.previous || {}; return p.from ? "الفترة السابقة للمقارنة: من " + dateAr(p.from) + " إلى " + dateAr(p.to) + " (عدد الأيام نفسه)." : ""; }
  };

  // ── phase 2 (20261217110000) ──────────────────────────────────────────────────────────────────────────
  var GROUP = function (f) { return seg("group", f, ["التجميع", ["total", "إجمالي"], ["month", "شهري"], ["day", "يومي"]]); };
  function withGroup(f) { var x = pf(f); x.group = f.group || "total"; return x; }
  function breakdown(rpcName, dim) {
    return {
      sub: dim === "doctor" ? "الزيارات والإيراد لكل طبيب، مع متوسط قيمة الحالة وعدد المرضى الجدد والمتابعة." : "الزيارات والإيراد لكل قسم، مع متوسط قيمة الحالة وعدد المرضى الجدد والمتابعة.",
      range: true, extraFilters: caseFilters(GROUP),
      cols: [C("name", dim === "doctor" ? "الطبيب" : "القسم")].concat(dim === "doctor" ? [C("specialty", "القسم")] : []).concat([C("period", "الفترة"), C("visits", "الزيارات", "int"),
        C("services", "الخدمات", "int"), C("gross", "الإجمالي", "money"), C("discount", "الخصم", "money"), C("net", "الصافي", "money"), C("avg_case", "متوسط الحالة", "money"),
        C("new_patients", "مرضى جدد", "int"), C("returning_patients", "مرضى متابعة", "int")]),
      totalKeys: { visits: 1, services: 1, gross: 1, discount: 1, net: 1, avg_case: 1, new_patients: 1, returning_patients: 1 },
      load: function (f) { return A.rpc(rpcName, { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: withGroup(f) }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي الإيراد", v: A.money(t.net), hero: true, sub: fmtNum(t.visits) + " زيارة" }, { l: "متوسط قيمة الحالة", v: A.money(t.avg_case) },
          { l: "مرضى جدد", v: fmtNum(t.new_patients) }, { l: "مرضى متابعة", v: fmtNum(t.returning_patients) }];
      },
      notice: function () { return "المريض الجديد: أول زيارة مكتملة له كانت داخل الفترة المختارة."; }
    };
  }
  DEFS.cases_by_department = breakdown("report_cases_by_department", "specialty");
  DEFS.cases_by_doctor = breakdown("report_cases_by_doctor", "doctor");
  DEFS.top_services = {
    sub: "الخدمات المكتملة مرتبة حسب العدد أو حسب الإيراد، مع نسبة كل خدمة من الصافي.",
    range: true, extraFilters: caseFilters(function (f) { return seg("order", f, ["الترتيب", ["count", "حسب العدد"], ["revenue", "حسب الإيراد"]]); }),
    cols: [C("rank", "الترتيب", "int"), C("service", "الخدمة"), C("specialty", "القسم"), C("services", "العدد", "int"), C("cases", "الحالات", "int"), C("gross", "الإجمالي", "money"),
      C("discount", "الخصم", "money"), C("net", "الصافي", "money"), C("share", "من الصافي", "pct")],
    totalKeys: { services: 1, cases: 1, gross: 1, discount: 1, net: 1 },
    load: function (f) { var x = pf(f); x.order = f.order || "count"; return A.rpc("report_top_services", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: x }); },
    tiles: function (d) {
      var t = d.totals || {}, top = (d.rows || [])[0];
      return [{ l: "الخدمة الأولى", v: top ? top.service : "—", hero: true, sub: top ? fmtNum(top.services) + " مرة · " + A.money(top.net) : "" }, { l: "عدد الخدمات المنفذة", v: fmtNum(t.services) },
        { l: "خدمات مختلفة", v: fmtNum(t.distinct_services) }, { l: "صافي الإيراد", v: A.money(t.net) }];
    }
  };
  DEFS.peak_hours = {
    sub: "عدد الحالات في كل ساعة من كل يوم في الأسبوع (وقت فتح الزيارة)، ومتوسط الحالات في الساعة.",
    range: true, extraFilters: caseFilters(),
    cols: [C("day_name", "اليوم"), C("hour_label", "الساعة"), C("cases", "الحالات", "int"), C("avg", "متوسط الحالات في الساعة")],
    totalKeys: { cases: 1 },
    load: function (f) {
      return A.rpc("report_peak_hours", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: pf(f) }).then(function (d) {
        d.rows = (d.cells || []).slice().sort(function (a, b) { return num(b.cases) - num(a.cases) || a.dow - b.dow || a.hour - b.hour; })
          .map(function (c) { return { day_name: WEEK[c.dow], hour_label: hourLabel(c.hour), cases: c.cases, avg: fmtNum(c.avg) }; });
        return d;
      });
    },
    tiles: function (d) {
      var pk = d.peak, t = d.totals || {};
      return [{ l: "ذروة الأسبوع", v: pk ? WEEK[pk.dow] + " " + hourLabel(pk.hour) : "—", hero: true, sub: pk ? "بمتوسط " + fmtNum(pk.avg) + " حالة في الساعة" : "" },
        { l: "عدد الحالات", v: fmtNum(t.cases) }, { l: "أيام الفترة", v: fmtNum(t.days) }];
    },
    extraHtml: function (d) { return heatHtml(d.cells || []); }
  };
  function hourLabel(h) { h = +h; var s = h < 12 ? "ص" : "م", x = h % 12 === 0 ? 12 : h % 12; return x + ":00 " + s; }
  function heatHtml(cells) {
    if (!cells.length) return "";
    var hours = cells.map(function (c) { return c.hour; }), lo = Math.min.apply(null, hours), hi = Math.max.apply(null, hours), mx = Math.max.apply(null, cells.map(function (c) { return num(c.avg); })) || 1;
    var order = [6, 0, 1, 2, 3, 4, 5], shades = ["#F6F8FC", "#E3EAF8", "#C6D4F1", "#9DB3E6", "#6F8FD8", "#3E62BB", "#0F369D"];
    var h = '<div class="rc-card"><div class="rc-ch"><h3>خريطة الأسبوع<small>الأغمق = حالات أكثر</small></h3></div><div class="rs-heat" style="grid-template-columns:64px repeat(' + (hi - lo + 1) + ',minmax(14px,1fr))"><span></span>';
    for (var x = lo; x <= hi; x++) h += '<span class="rs-hh">' + (x % 12 === 0 ? 12 : x % 12) + "</span>";
    order.forEach(function (dw) {
      h += '<span class="rs-hd">' + WEEK[dw] + "</span>";
      for (var y = lo; y <= hi; y++) {
        var c = cells.filter(function (z) { return z.dow === dw && z.hour === y; })[0], v = c ? num(c.avg) : 0, k = v ? Math.min(6, 1 + Math.floor(v / mx * 5.999)) : 0;
        h += '<i style="background:' + shades[k] + '" title="' + esc(WEEK[dw] + " " + hourLabel(y) + ": " + (c ? c.cases : 0)) + '"></i>';
      }
    });
    return h + '</div><p class="rs-hint">الأرقام أعلى الخريطة هي الساعات (من ' + esc(hourLabel(lo)) + " إلى " + esc(hourLabel(hi)) + ").</p></div>";
  }
  DEFS.avg_case_value = {
    sub: "صافي الإيراد مقسومًا على عدد الحالات، لكل قسم أو طبيب، مقارنةً بالأيام نفسها من الشهر الماضي.",
    range: true, extraFilters: caseFilters(function (f) { return seg("dim", f, ["حسب", ["specialty", "القسم"], ["doctor", "الطبيب"]]); }),
    cols: [C("name", "القسم / الطبيب"), C("cases", "الحالات", "int"), C("net", "الصافي", "money"), C("avg", "متوسط الحالة", "money"), C("prev_avg", "متوسط الشهر الماضي", "money"), C("pct", "التغير", "pct")],
    totalKeys: { cases: 1, net: 1, avg: 1, prev_avg: 1, pct: 1 },
    load: function (f) { var x = pf(f); x.dim = f.dim || "specialty"; return A.rpc("report_avg_case_value", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: x }); },
    tiles: function (d) {
      var t = d.totals || {};
      return [{ l: "متوسط قيمة الحالة (صافي)", v: A.money(t.avg), hero: true, sub: t.pct == null ? "" : (t.pct > 0 ? "▲ +" : t.pct < 0 ? "▼ " : "") + fmtNum(t.pct) + "% عن الشهر الماضي" },
        { l: "متوسط الشهر الماضي", v: A.money(t.prev_avg) }, { l: "عدد الحالات", v: fmtNum(t.cases) }, { l: "صافي الإيراد", v: A.money(t.net) }];
    },
    notice: function (d) { var p = d.previous || {}; return p.from ? "المقارنة مع الفترة من " + dateAr(p.from) + " إلى " + dateAr(p.to) + "." : ""; }
  };
  DEFS.discounts_by_employee = {
    sub: "الحالات التي عليها خصم، وقيمة الخصم ونسبته من الإجمالي لكل موظف.",
    range: true, extraFilters: caseFilters(),
    cols: [C("employee", "الموظف"), C("cases", "الحالات", "int"), C("cases_discounted", "حالات بخصم", "int"), C("discount", "قيمة الخصم", "money"), C("gross", "الإجمالي", "money"), C("pct", "نسبة الخصم", "pct")],
    totalKeys: { cases: 1, cases_discounted: 1, discount: 1, gross: 1, pct: 1 },
    load: function (f) { return A.rpc("report_discounts_by_employee", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: pf(f) }); },
    tiles: function (d) {
      var t = d.totals || {};
      return [{ l: "إجمالي الخصومات", v: A.money(t.discount), hero: true, sub: t.pct == null ? "" : fmtNum(t.pct) + "% من الإجمالي" }, { l: "حالات بخصم", v: fmtNum(t.cases_discounted) },
        { l: "عدد الحالات", v: fmtNum(t.cases) }, { l: "الإجمالي قبل الخصم", v: A.money(t.gross) }];
    },
    notice: function (d) {
      var lim = num(d.threshold) || 8, over = (d.rows || []).filter(function (r) { return num(r.pct) > lim; }).map(function (r) { return r.employee + " (" + fmtNum(r.pct) + "%)"; });
      return over.length ? "تنبيه فقط: نسبة الخصم تتجاوز " + lim + "% لدى: " + over.join("، ") + "." : "";
    }
  };
  DEFS.lost_followups = {
    sub: "تذكيرات «متابعة مطلوبة» المستحقة في الفترة التي لم يُحجز لها ولم يحضر المريض بعدها. يظهر رقم الملف فقط.",
    range: true, extraFilters: function (f, o) { return caseFilters()(f, o).replace(/<label class="rc-f"><span>الموظف[\s\S]*$/, ""); },
    cols: [C("patient_file", "رقم الملف"), C("doctor", "الطبيب"), C("specialty", "القسم"), C("due_date", "موعد المتابعة", "date"), C("last_visit", "آخر زيارة", "date"),
      C("attempts", "محاولات الاتصال", "int"), C("days_late", "أيام التأخير", "int")],
    totalKeys: {},
    load: function (f) { var x = pf(f); delete x.employee_id; return A.rpc("report_lost_followups", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: x }); },
    tiles: function (d) {
      var t = d.totals || {};
      return [{ l: "متابعات فائتة", v: fmtNum(t.missed), hero: true }, { l: "من إجمالي المتابعات المستحقة", v: t.pct == null ? "—" : fmtNum(t.pct) + "%", sub: fmtNum(t.due) + " متابعة مستحقة" }];
    },
    notice: function (d) { return d.until ? "تُحسب المتابعات المستحقة حتى " + dateAr(d.until) + " (أمس)." : ""; }
  };

  // ── the sections ─────────────────────────────────────────────────────────────────────────────────────
  // item: [code (permission), title, sub, isNew, open]
  var CASES = [
    ["أ) التفاصيل", [["case_statement", "بيان الحالات التفصيلي", "كل حالة في سطر", true]]],
    ["ب) حسب الشخص أو الجهة", [["cases_by_employee", "حالات وإيرادات كل موظف", "الحالات والإجمالي والخصم والصافي", true],
      ["cases_by_department", "حالات كل قسم", "مع تقسيم شهري ومتوسط الحالة والمرضى الجدد", false], ["cases_by_doctor", "حالات كل طبيب", "مع متوسط الحالة والمرضى الجدد والمتابعة", false],
      ["entity_profitability", "الحالات حسب جهة الدفع", "التأمين والتعاقدات", false], ["patient_sources", "الحالات حسب مصدر المريض", "المواعيد والحضور والإيراد لكل مصدر", false]]],
    ["ج) المقارنة والاتجاه", [["cases_compare", "مقارنة شهرية / سنوية", "مقابل الأيام نفسها من الفترة السابقة", true], ["top_services", "الخدمات الأكثر طلبًا", "حسب العدد أو الإيراد", true],
      ["peak_hours", "ساعات الذروة", "الحالات في كل ساعة من أيام الأسبوع", true], ["avg_case_value", "متوسط قيمة الحالة", "مقابل الشهر الماضي", true]]],
    ["د) الحالات غير المكتملة", [["discounts_by_employee", "الخصومات حسب الموظف", "قيمة الخصم ونسبته", true], ["no_show_by_doctor", "الغياب والإلغاء", "لكل طبيب", false],
      ["unbilled_services", "خدمات منفذة غير مفوترة", "خدمات اكتملت دون فاتورة", false], ["lost_followups", "عملاء لم يعودوا للمتابعة", "متابعات مستحقة لم يُحجز لها", true]]]
  ];
  var DIST = [
    ["sum", "revenue_by_doctor", "ملخص توزيع الإيرادات", "summary", ["specialty", "provider"], true],
    ["dept", "revenue_by_doctor", "توزيع الإيرادات حسب القسم", "bars", ["specialty", "provider"]],
    ["doctor", "revenue_by_doctor", "توزيع الإيرادات حسب الطبيب", "bars", ["specialty", "provider"]],
    ["emp", "cases_by_employee", "توزيع الإيرادات حسب الموظف", "bars", ["specialty", "provider", "employee"], true],
    ["service", "service_profit", "توزيع الإيرادات حسب الخدمة", "bars", []],
    ["payer", "revenue_by_doctor", "توزيع الإيرادات حسب جهة الدفع", "donut", ["specialty", "provider"]],
    ["pay", "cash_closing", "توزيع الإيرادات حسب طريقة الدفع", "donut", []],
    ["source", "patient_sources", "توزيع الإيرادات حسب مصدر المريض", "donut", []],
    ["branch", "revenue_by_doctor", "توزيع الإيرادات حسب الفرع", "donut", ["specialty", "provider"]]
  ];
  var FILTER_NAMES = { specialty: "القسم", provider: "الطبيب", employee: "الموظف" };
  var S = { f: null, opts: null, kind: null, cal: null };

  function allowed(st, code) { var r = (st.catalog.reports || []).filter(function (x) { return x.code === code; })[0]; return !!(r && r.allowed); }
  function presetRange(p) {
    var t = today(), d = new Date(), y = d.getFullYear(), m = d.getMonth();
    if (p === "today") return [t, t];
    if (p === "yesterday") { var yd = addDays(t, -1); return [yd, yd]; }
    if (p === "week") { var back = (d.getDay() + 1) % 7; return [addDays(t, -back), t]; }
    if (p === "last_month") return [A.iso(new Date(y, m - 1, 1)), A.iso(new Date(y, m, 0))];
    if (p === "all") return [SINCE, t];
    return [A.iso(new Date(y, m, 1)), t];
  }
  var PRESETS = [["today", "اليوم"], ["yesterday", "أمس"], ["week", "هذا الأسبوع"], ["month", "هذا الشهر"], ["last_month", "الشهر الماضي"], ["all", "منذ البداية"]];
  function ensureF() {
    if (S.f) return;
    var r = presetRange("month");
    S.f = { preset: "month", from: r[0], to: r[1], branch: "", specialty: "", provider: "", employee: "", group: "total" };
  }
  function rangeLabel() {
    var f = S.f, p = PRESETS.filter(function (x) { return x[0] === f.preset; })[0];
    var span = f.from === f.to ? dateAr(f.from) : (f.preset === "all" ? "حتى " + dateAr(f.to) : "من " + dateAr(f.from) + " إلى " + dateAr(f.to));
    return '<b>' + esc(p ? p[1] : (f.from === f.to ? "يوم واحد" : "فترة محددة")) + '</b><small>' + esc(span) + "</small>";
  }

  function homeHtml(api, st) {
    var c = CASES.reduce(function (n, g) { return n + g[1].length; }, 0);
    return '<div class="rc-gh"><h2>بيان الحالات وتوزيع الإيرادات</h2><span>قسمان جديدان</span></div><div class="rc-grid rs-home">' +
      '<button type="button" class="rc-card rs-open-sec" data-sec="cases"><div class="rc-card-ic">' + A.ICON.bars + '</div><div class="rc-card-t"><b>بيان الحالات</b><span>' + c +
      ' تقارير عن الحالات في مكان واحد، بتصفية واحدة</span></div><span class="rs-tag rs-new">جديد</span>' + A.ICON.chev + "</button>" +
      '<button type="button" class="rc-card rs-open-sec" data-sec="dist"><div class="rc-card-ic">' + A.ICON.bars + '</div><div class="rc-card-t"><b>توزيع الإيرادات</b><span>' + DIST.length +
      ' تصنيفات للإيراد: القسم والطبيب والخدمة وجهة الدفع وغيرها</span></div><span class="rs-tag rs-new">جديد</span>' + A.ICON.chev + "</button></div>";
  }
  function bindHome(api, st, root) {
    Array.prototype.forEach.call(root.querySelectorAll(".rs-open-sec"), function (b) { b.onclick = function () { showSection(st, root, b.getAttribute("data-sec")); }; });
  }

  function barHtml(kind) {
    var f = S.f, o = S.opts || {}, h = '<div class="rc-card rs-bar">';
    h += '<button type="button" class="rs-date" data-rs="cal" aria-haspopup="dialog"><span class="rs-cal-ic" aria-hidden="true">📅</span><span class="rs-date-t">' + rangeLabel() + "</span></button>";
    h += '<div class="rs-fields"><label class="rc-f"><span>الفرع</span><select data-sf="branch"><option value="">جميع الفروع</option>' +
      (S.st.catalog.branches || []).map(function (b) { return opt(b.id, b.name, f.branch); }).join("") + "</select></label>";
    h += '<label class="rc-f"><span>القسم</span><select data-sf="specialty" data-searchable><option value="">جميع الأقسام</option>' + (o.specialties || []).map(function (s) { return opt(s, s, f.specialty); }).join("") + "</select></label>";
    h += '<label class="rc-f"><span>الطبيب</span><select data-sf="provider" data-searchable><option value="">جميع الأطباء</option>' + (o.doctors || []).map(function (x) { return opt(x.id, x.name, f.provider); }).join("") + "</select></label>";
    h += '<label class="rc-f"><span>الموظف</span><select data-sf="employee" data-searchable><option value="">جميع الموظفين</option>' + (o.employees || []).map(function (x) { return opt(x.id, x.name, f.employee); }).join("") + "</select></label></div>";
    if (kind === "cases") h += '<div class="rs-seg" role="group" aria-label="التجميع">' + [["day", "يومي"], ["month", "شهري"], ["total", "إجمالي"]].map(function (g) {
      return '<button type="button" data-grp="' + g[0] + '" class="' + (f.group === g[0] ? "on" : "") + '" aria-pressed="' + (f.group === g[0]) + '">' + g[1] + "</button>"; }).join("") + "</div>";
    if (S.optsErr) h += '<p class="rs-hint">' + esc(S.optsErr) + "</p>";
    return h + "</div>";
  }
  function itemHtml(it, i) {
    var ok = allowed(S.st, it[0]), tag = '<span class="rs-tag ' + (it[3] ? "rs-new" : "rs-old") + '">' + (it[3] ? "جديد" : "موجود") + "</span>";
    var inner = '<span class="rs-n">' + (i + 1) + '</span><span class="rc-card-t"><b>' + esc(it[1]) + "</b><span>" + esc(it[2]) + "</span></span>" + tag;
    return ok ? '<button type="button" class="rs-item" data-i="' + i + '" data-title="' + esc(it[1]) + '">' + inner + A.ICON.chev + "</button>"
      : '<div class="rs-item rs-locked" aria-disabled="true" data-title="' + esc(it[1]) + '">' + inner + '<span class="rc-chip">' + A.ICON.lock + "غير متاح لك</span></div>";
  }
  function sectionHtml(kind) {
    var h = '<div class="rs-top"><button type="button" class="rc-back" data-rs="home">' + A.ICON.chev + 'جميع التقارير</button>' +
      '<button type="button" class="rs-x" data-rs="home" aria-label="إغلاق">✕</button></div>';
    h += A.header("التقارير", kind === "cases" ? "بيان الحالات" : "توزيع الإيرادات",
      kind === "cases" ? "التصفية أعلاه تُطبَّق على جميع التقارير في هذا القسم." : "الإجمالي والخصم والصافي ونسبة كل بند، مع الاتجاه الشهري.");
    h += barHtml(kind);
    h += '<label class="rs-search"><span aria-hidden="true">🔍</span><input type="search" data-rs-q placeholder="ابحث عن تقرير…" aria-label="ابحث عن تقرير"></label>';
    var n = 0;
    if (kind === "cases") CASES.forEach(function (g) {
      h += '<div class="rs-grp"><h2>' + esc(g[0]) + '</h2><div class="rs-list">' + g[1].map(function (it) { return itemHtml(it, n++); }).join("") + "</div></div>";
    });
    else h += '<div class="rs-grp"><h2>التصنيفات</h2><div class="rs-list">' + DIST.map(function (x) { return itemHtml([x[1], x[2].replace("توزيع الإيرادات ", ""), x[0] === "sum" ? "الإجمالي والخصم والصافي مع أهم التقسيمات" : "", !!x[5]], n++); }).join("") + "</div></div>";
    h += '<p class="rs-empty" hidden>لا يوجد تقرير بهذا الاسم.</p>';
    return h;
  }
  function showSection(st, root, kind) {
    S.st = st; S.root = root; S.kind = kind; st.code = null; st.back = null; ensureF();
    root.innerHTML = sectionHtml(kind); bindSection();
    if (!S.opts) A.rpc("report_case_filters", { p_branch: S.f.branch || null }).then(function (o) { S.opts = o || {}; S.optsErr = ""; repaintBar(); })
      .catch(function () { S.opts = {}; S.optsErr = "تعذّر تحميل قوائم الأقسام والأطباء والموظفين."; repaintBar(); });
  }
  function repaintBar() { var b = S.root.querySelector(".rs-bar"); if (!b || S.st.code) return; b.outerHTML = barHtml(S.kind); bindBar(); }
  function bindBar() {
    var root = S.root;
    Array.prototype.forEach.call(root.querySelectorAll("[data-sf]"), function (el) {
      el.onchange = function () {
        var k = el.getAttribute("data-sf"); S.f[k] = el.value;
        if (k === "branch") { S.opts = null; A.rpc("report_case_filters", { p_branch: S.f.branch || null }).then(function (o) { S.opts = o || {}; repaintBar(); }).catch(function () {}); }
      };
    });
    Array.prototype.forEach.call(root.querySelectorAll("[data-grp]"), function (b) { b.onclick = function () { S.f.group = b.getAttribute("data-grp"); repaintBar(); }; });
    var cal = root.querySelector('[data-rs="cal"]'); if (cal) cal.onclick = openCal;
  }
  function bindSection() {
    var root = S.root;
    bindBar();
    Array.prototype.forEach.call(root.querySelectorAll('[data-rs="home"]'), function (b) { b.onclick = function () { A.showHome(root); }; });
    var qi = root.querySelector("[data-rs-q]");
    qi.oninput = function () {
      var t = norm(qi.value), any = false;
      Array.prototype.forEach.call(root.querySelectorAll(".rs-item"), function (el) { var hit = !t || norm(el.getAttribute("data-title")).indexOf(t) !== -1; el.hidden = !hit; any = any || hit; });
      Array.prototype.forEach.call(root.querySelectorAll(".rs-grp"), function (g) { g.hidden = !g.querySelector(".rs-item:not([hidden])"); });
      root.querySelector(".rs-empty").hidden = any;
    };
    Array.prototype.forEach.call(root.querySelectorAll("button.rs-item"), function (b) {
      b.onclick = function () {
        var i = +b.getAttribute("data-i");
        if (S.kind === "dist") return showDist(DIST[i]);
        var flat = []; CASES.forEach(function (g) { flat = flat.concat(g[1]); });
        openFromSection(flat[i][0]);
      };
    });
  }
  function norm(s) { return String(s || "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").replace(/[\u064B-\u0652]/g, "").toLowerCase().trim(); }
  function openFromSection(code) {
    var f = S.f, from = f.from;
    if (!NEW[code] && days(from, f.to) > 366) from = addDays(f.to, -366); // the existing reports cover up to a year
    var kind = S.kind;
    A.openReport(S.root, code, { from: from, to: f.to, day: f.to, branch: f.branch, specialty: f.specialty, provider: f.provider, employee: f.employee, group: f.group },
      function () { showSection(S.st, S.root, kind); });
  }

  // ── the calendar sheet ───────────────────────────────────────────────────────────────────────────────
  function openCal() {
    var f = S.f, d = d0(f.to);
    S.cal = { y: d.getFullYear(), m: d.getMonth(), a: f.from, b: f.to, mode: f.from === f.to ? "day" : "range", pick: 0, preset: f.preset };
    var host = document.createElement("div"); host.className = "rs-ov"; host.setAttribute("role", "dialog"); host.setAttribute("aria-modal", "true"); host.setAttribute("aria-label", "الفترة");
    S.root.appendChild(host); paintCal();
    host.onclick = function (ev) { if (ev.target === host) closeCal(); };
    S.keyEsc = function (ev) { if (ev.key === "Escape") closeCal(); }; document.addEventListener("keydown", S.keyEsc);
  }
  function closeCal() { var h = S.root.querySelector(".rs-ov"); if (h) h.remove(); if (S.keyEsc) document.removeEventListener("keydown", S.keyEsc); }
  function paintCal() {
    var c = S.cal, host = S.root.querySelector(".rs-ov"); if (!host) return;
    var first = new Date(c.y, c.m, 1), lead = (first.getDay() + 1) % 7, n = new Date(c.y, c.m + 1, 0).getDate(), t = today(), b = c.b || c.a;
    var g = ["س", "ح", "ن", "ث", "ر", "خ", "ج"].map(function (x) { return '<span class="rs-dh">' + x + "</span>"; }).join("");
    for (var i = 0; i < lead; i++) g += "<span></span>";
    for (var dd = 1; dd <= n; dd++) {
      var s = A.iso(new Date(c.y, c.m, dd)), cls = s === c.a || s === b ? "on" : (s > c.a && s < b ? "in" : "");
      g += '<button type="button" class="rs-d ' + cls + (s === t ? " today" : "") + '" data-day="' + s + '"' + (s > t ? " disabled" : "") + ">" + dd + "</button>";
    }
    var len = days(c.a, b) + 1;
    host.innerHTML = '<div class="rs-sheet"><div class="rs-handle"></div><div class="rs-sh-top"><h3>الفترة</h3><button type="button" class="rs-x" data-cal="x" aria-label="إغلاق">✕</button></div>' +
      '<div class="rs-presets">' + PRESETS.map(function (p) { return '<button type="button" class="rs-chip' + (c.preset === p[0] ? " on" : "") + '" data-pre="' + p[0] + '">' + p[1] + "</button>"; }).join("") + "</div>" +
      '<div class="rs-seg"><button type="button" data-mode="day" class="' + (c.mode === "day" ? "on" : "") + '">يوم واحد</button><button type="button" data-mode="range" class="' + (c.mode === "range" ? "on" : "") + '">فترة</button></div>' +
      '<div class="rs-mon"><button type="button" class="rs-x" data-nav="-1" aria-label="الشهر السابق">›</button><b>' + MONTHS[c.m] + " " + c.y + '</b><button type="button" class="rs-x" data-nav="1" aria-label="الشهر التالي">‹</button></div>' +
      '<div class="rs-cal">' + g + "</div>" +
      '<div class="rs-two"><div><span>من</span><b>' + esc(dateAr(c.a)) + '</b></div><div><span>إلى</span><b>' + esc(dateAr(b)) + "</b></div></div>" +
      '<p class="rs-hint">' + (c.mode === "day" ? "اختر يومًا واحدًا." : c.pick ? "اختر يوم النهاية." : "اختر يوم البداية ثم يوم النهاية.") + "</p>" +
      '<div class="rs-btns"><button type="button" class="rc-btn" data-cal="ok">تطبيق (' + len + (len === 1 ? " يوم" : len <= 10 ? " أيام" : " يومًا") + ')</button><button type="button" class="rc-btn rc-sec" data-cal="x">إلغاء</button></div></div>';
    host.querySelectorAll("[data-day]").forEach(function (el) {
      el.onclick = function () {
        var s = el.getAttribute("data-day"); c.preset = "";
        if (c.mode === "day") { c.a = c.b = s; } else if (!c.pick) { c.a = s; c.b = s; c.pick = 1; } else { if (s < c.a) { c.b = c.a; c.a = s; } else c.b = s; c.pick = 0; }
        paintCal();
      };
    });
    host.querySelectorAll("[data-pre]").forEach(function (el) {
      el.onclick = function () { var r = presetRange(el.getAttribute("data-pre")); c.preset = el.getAttribute("data-pre"); c.a = r[0]; c.b = r[1]; c.pick = 0; c.mode = r[0] === r[1] ? "day" : "range"; var d = d0(r[1]); c.y = d.getFullYear(); c.m = d.getMonth(); paintCal(); };
    });
    host.querySelectorAll("[data-mode]").forEach(function (el) { el.onclick = function () { c.mode = el.getAttribute("data-mode"); c.pick = 0; if (c.mode === "day") c.b = c.a; paintCal(); }; });
    host.querySelectorAll("[data-nav]").forEach(function (el) { el.onclick = function () { var d = new Date(c.y, c.m + +el.getAttribute("data-nav"), 1); c.y = d.getFullYear(); c.m = d.getMonth(); paintCal(); }; });
    host.querySelectorAll('[data-cal="x"]').forEach(function (el) { el.onclick = closeCal; });
    host.querySelector('[data-cal="ok"]').onclick = function () { S.f.from = c.a; S.f.to = c.b || c.a; S.f.preset = c.preset; closeCal(); repaintBar(); };
  }

  // ── a distribution screen ────────────────────────────────────────────────────────────────────────────
  function sumRows(rows, key) {
    var m = {};
    rows.forEach(function (r) { var k = r[key] || "—"; var x = m[k] || (m[k] = { name: k, gross: 0, discount: 0, net: 0 }); x.gross += num(r.gross); x.discount += num(r.discount); x.net += num(r.net); });
    return Object.keys(m).map(function (k) { return m[k]; });
  }
  function revArgs(f, from, to, branch) {
    var x = {}; if (f.specialty) x.specialty = f.specialty; if (f.provider) x.provider_id = f.provider;
    return { p_from: from, p_to: to, p_branch: branch === undefined ? (f.branch || null) : branch, p_filters: x };
  }
  function loader(key, f, from, to) {
    var br = f.branch || null;
    if (key === "emp") return A.rpc("report_cases_by_employee", { p_from: from, p_to: to, p_branch: br, p_filters: pf(f) }).then(function (d) {
      return { rows: (d.rows || []).map(function (r) { return { name: r.employee, gross: num(r.gross), discount: num(r.discount), net: num(r.net) }; }) };
    });
    if (key === "sum") return loader("dept", f, from, to);
    if (key === "dept" || key === "doctor") return A.rpc("report_revenue_by_doctor", revArgs(f, from, to)).then(function (d) { return { rows: sumRows(d.rows || [], key === "dept" ? "specialty" : "doctor") }; });
    if (key === "payer") return A.rpc("report_revenue_by_doctor", revArgs(f, from, to)).then(function (d) {
      var t = d.totals || {}; return { netOnly: true, rows: [{ name: "نقدي (يدفعه المريض)", net: num(t.net) - num(t.insurance) }, { name: "تأمين وتعاقدات (تدفعه الجهات)", net: num(t.insurance) }],
        note: "حصة الجهات هي ما تتحمله شركات التأمين والتعاقدات من الصافي." };
    });
    if (key === "branch") {
      var list = (S.st.catalog.branches || []).filter(function (b) { return !f.branch || b.id === f.branch; });
      return Promise.all(list.map(function (b) { return A.rpc("report_revenue_by_doctor", revArgs(f, from, to, b.id)).then(function (d) { var t = d.totals || {}; return { name: b.name, gross: num(t.gross), discount: num(t.discount), net: num(t.net) }; }); }))
        .then(function (rows) { return { rows: rows }; });
    }
    if (key === "service") return A.rpc("report_service_profit", { p_from: from, p_to: to, p_branch: br }).then(function (d) {
      return { netOnly: true, rows: (d.rows || []).map(function (r) { return { name: r.service, net: num(r.revenue) }; }) };
    });
    if (key === "pay") return A.rpc("report_cash_closing", { p_from: from, p_to: to, p_branch: br }).then(function (d) {
      var t = d.totals || {}; return { netOnly: true, rows: [["cash", t.cash], ["pos", t.pos], ["instapay", t.instapay], ["bank", t.bank]].map(function (x) { return { name: PAY[x[0]], net: num(x[1]) }; }),
        note: "المبالغ هنا هي التحصيلات المسجلة في ورديات الخزينة خلال الفترة، والخصم لا يُوزَّع على طرق الدفع." };
    });
    if (key === "source") return A.rpc("report_patient_sources", { p_from: from, p_to: to, p_branch: br }).then(function (d) {
      return { netOnly: true, rows: (d.rows || []).map(function (r) { return { name: SOURCES[r.source] || r.source || "غير معروف", net: num(r.revenue) }; }) };
    });
    return Promise.resolve({ rows: [] });
  }
  function monthsBack(to) {
    var d = d0(to), out = [];
    for (var i = 3; i >= 0; i--) {
      var s = new Date(d.getFullYear(), d.getMonth() - i, 1), e = new Date(d.getFullYear(), d.getMonth() - i + 1, 0);
      var ee = A.iso(e) > to ? to : A.iso(e);
      out.push({ label: MONTHS[s.getMonth()] + (ee < A.iso(e) ? "*" : ""), from: A.iso(s), to: ee });
    }
    return out;
  }
  function showDist(x) {
    var key = x[0], f = S.f, root = S.root, from = f.from;
    if (days(from, f.to) > 366) from = addDays(f.to, -366);
    S.st.code = null; S.st.seq++;
    var skipped = ["specialty", "provider", "employee"].filter(function (k) { return f[k] && x[4].indexOf(k) === -1; }).map(function (k) { return FILTER_NAMES[k]; });
    root.innerHTML = '<div class="rs-top"><button type="button" class="rc-back" data-rs="sec">' + A.ICON.chev + 'توزيع الإيرادات</button><button type="button" class="rs-x" data-rs="home" aria-label="إغلاق">✕</button></div>' +
      A.header("توزيع الإيرادات", x[2], "من " + dateAr(from) + " إلى " + dateAr(f.to)) +
      (from !== f.from ? '<div class="rc-error rc-notice" role="note">يغطي هذا التوزيع عامًا واحدًا بحد أقصى، لذلك يبدأ من ' + esc(dateAr(from)) + ".</div>" : "") +
      (skipped.length ? '<div class="rc-error rc-notice" role="note">لا يدعم هذا التوزيع التصفية حسب: ' + esc(skipped.join("، ")) + "، لذلك تظهر الأرقام دونها.</div>" : "") +
      '<div id="rs-dist"><div class="rc-empty">جارٍ التحميل…</div></div>';
    root.querySelector('[data-rs="sec"]').onclick = function () { showSection(S.st, root, "dist"); };
    root.querySelector('[data-rs="home"]').onclick = function () { A.showHome(root); };
    var seq = S.st.seq, ms = monthsBack(f.to);
    var extra = key !== "sum" ? Promise.resolve({}) : Promise.all([loader("payer", f, from, f.to).catch(function () { return null; }),
      allowed(S.st, "cash_closing") ? loader("pay", f, from, f.to).catch(function () { return null; }) : Promise.resolve(null)]).then(function (z) { return { payer: z[0], pay: z[1] }; });
    Promise.all([loader(key, f, from, f.to), Promise.all(ms.map(function (m) { return loader(key, f, m.from, m.to).then(function (r) { return r.rows.reduce(function (a, z) { return a + num(z.net); }, 0); }).catch(function () { return null; }); }))])
      .then(function (res) { return extra.then(function (ex) { res[0].extra = ex; return res; }); })
      .then(function (res) { if (seq !== S.st.seq) return; paintDist(x, res[0], ms, res[1], from); })
      .catch(function (e) { if (seq !== S.st.seq) return; var h = root.querySelector("#rs-dist"); if (h) h.innerHTML = '<div class="rc-error" role="alert">' + esc(A.errMsg(e)) + "</div>"; });
  }
  function donutHtml(rows) {
    rows = rows.filter(function (r) { return num(r.net) > 0; });
    var tot = rows.reduce(function (a, r) { return a + num(r.net); }, 0), a = 0;
    if (!tot) return '<div class="rc-empty">لا توجد بيانات.</div>';
    var st = rows.map(function (r, i) { var p = num(r.net) / tot * 100, s = COLORS[i % COLORS.length] + " " + a.toFixed(2) + "% " + (a + p).toFixed(2) + "%"; a += p; return s; });
    return '<div class="rs-donut-wrap"><div class="rs-donut" style="background:conic-gradient(' + st.join(",") + ')"><span>الصافي<br><b>' + fmtNum(Math.round(tot)) + '</b></span></div><div class="rs-lg">' +
      rows.map(function (r, i) { return '<div><i style="background:' + COLORS[i % COLORS.length] + '"></i><span>' + esc(r.name) + "</span><b>" + (num(r.net) / tot * 100).toFixed(1) + "%</b></div>"; }).join("") + "</div></div>";
  }
  function summaryBlocks(ex) {
    var h = '<div class="rs-two-cards">';
    h += '<div class="rc-card"><div class="rc-ch"><h3>حسب جهة الدفع</h3></div>' + (ex.payer ? donutHtml(ex.payer.rows) : '<div class="rc-empty">غير متاح.</div>') + "</div>";
    h += '<div class="rc-card"><div class="rc-ch"><h3>حسب طريقة الدفع<small>التحصيلات</small></h3></div>' + (ex.pay ? donutHtml(ex.pay.rows) : '<div class="rc-empty">غير متاح لك.</div>') + "</div>";
    return h + "</div>";
  }
  function paintDist(x, data, ms, trend, from) {
    var host = S.root.querySelector("#rs-dist"); if (!host) return;
    var rows = (data.rows || []).filter(function (r) { return num(r.net) || num(r.gross); }).sort(function (a, b) { return num(b.net) - num(a.net); });
    var tot = rows.reduce(function (a, r) { return a + num(r.net); }, 0), g = rows.reduce(function (a, r) { return a + num(r.gross); }, 0), dc = rows.reduce(function (a, r) { return a + num(r.discount); }, 0);
    if (!rows.length || !tot) { host.innerHTML = '<div class="rc-empty">لا توجد بيانات في هذه الفترة.</div>'; return; }
    var pct = function (v) { return tot ? (num(v) / tot * 100) : 0; }, h = '<div class="rc-printable"><div class="rc-print-head"><b>' + esc(x[2]) + "</b><span>من " + esc(dateAr(from)) + " إلى " + esc(dateAr(S.f.to)) + "</span></div>";
    h += '<div class="rc-tiles">' + (data.netOnly ? "" : '<div class="rc-card rc-tile"><div class="rc-l">الإجمالي</div><div class="rc-v">' + esc(A.money(g)) + '</div></div><div class="rc-card rc-tile rc-neg"><div class="rc-l">الخصومات</div><div class="rc-v">' + esc(A.money(dc)) + "</div></div>") +
      '<div class="rc-card rc-tile rc-hero"><div class="rc-l">الصافي</div><div class="rc-v">' + esc(A.money(tot)) + '</div><div class="rc-sub">' + rows.length + " بند</div></div></div>";
    if (x[0] === "sum") h += summaryBlocks(data.extra || {});
    h += '<div class="rc-card"><div class="rc-ch"><h3>' + (x[0] === "sum" ? "الصافي حسب القسم" : "النسبة من الصافي") + "</h3></div>";
    if (x[3] === "donut") {
      var a = 0, st = rows.map(function (r, i) { var p = pct(r.net), s = COLORS[i % COLORS.length] + " " + a.toFixed(2) + "% " + (a + p).toFixed(2) + "%"; a += p; return s; });
      h += '<div class="rs-donut-wrap"><div class="rs-donut" style="background:conic-gradient(' + st.join(",") + ')"><span>الصافي<br><b>' + fmtNum(Math.round(tot)) + '</b></span></div><div class="rs-lg">' +
        rows.map(function (r, i) { return '<div><i style="background:' + COLORS[i % COLORS.length] + '"></i><span>' + esc(r.name) + "</span><b>" + pct(r.net).toFixed(1) + "%</b></div>"; }).join("") + "</div></div>";
    } else {
      var mx = Math.max.apply(null, rows.map(function (r) { return num(r.net); }));
      h += '<div class="rc-hb">' + rows.slice(0, 12).map(function (r, i) { return '<div class="rc-r"><span>' + esc(r.name) + '</span><div class="rc-tr"><i style="width:' + Math.max(2, num(r.net) / mx * 100).toFixed(1) + "%;background:" + COLORS[i % COLORS.length] + '"></i></div><span>' + pct(r.net).toFixed(1) + "%</span></div>"; }).join("") + "</div>";
    }
    h += "</div>";
    var head = [x[0] === "sum" ? "القسم" : x[2].replace("توزيع الإيرادات حسب ", "")].concat(data.netOnly ? [] : ["الإجمالي", "الخصم"]).concat(["الصافي", "النسبة"]);
    var body = rows.map(function (r) { return [r.name].concat(data.netOnly ? [] : [fmtNum(r.gross), fmtNum(r.discount)]).concat([fmtNum(r.net), pct(r.net).toFixed(1) + "%"]); });
    var foot = ["الإجمالي"].concat(data.netOnly ? [] : [fmtNum(g), fmtNum(dc)]).concat([fmtNum(tot), "100%"]);
    S.table = { head: head, rows: body, foot: foot };
    h += '<div class="rc-card"><div class="rc-ch"><h3>التفاصيل</h3><div class="rc-acts no-print"><button type="button" class="rc-btn rc-sec" data-act="xls">تصدير Excel</button><button type="button" class="rc-btn rc-sec" data-act="pdf">PDF</button></div></div>' +
      '<div class="rc-tw"><table><thead><tr>' + head.map(function (c, j) { return '<th class="' + (j ? "rc-n" : "") + '">' + esc(c) + "</th>"; }).join("") + "</tr></thead><tbody>" +
      body.map(function (r) { return "<tr>" + r.map(function (v, j) { return '<td class="' + (j ? "rc-n" : "") + '">' + esc(v) + "</td>"; }).join("") + "</tr>"; }).join("") +
      "</tbody><tfoot><tr>" + foot.map(function (v, j) { return '<td class="' + (j ? "rc-n" : "") + '">' + esc(v) + "</td>"; }).join("") + "</tr></tfoot></table></div>" +
      (data.note ? '<p class="rs-hint">' + esc(data.note) + "</p>" : "") + "</div>";
    var tmax = Math.max.apply(null, trend.map(function (v) { return num(v); }).concat([1]));
    h += '<div class="rc-card"><div class="rc-ch"><h3>الاتجاه الشهري<small>صافي الإيراد</small></h3></div><div class="rs-trend">' + ms.map(function (m, i) {
      var v = trend[i]; return '<div class="' + (i === ms.length - 1 ? "cur" : "") + '"><span>' + (v == null ? "—" : fmtNum(Math.round(v))) + '</span><i style="height:' + (v == null ? 2 : Math.max(2, num(v) / tmax * 80)).toFixed(0) + 'px"></i><span>' + esc(m.label) + "</span></div>";
    }).join("") + '</div><p class="rs-hint">* شهر غير مكتمل (حتى نهاية الفترة المختارة).</p></div>';
    host.innerHTML = h + "</div>";
    host.querySelector('[data-act="xls"]').onclick = function () { A.download(x[0] + "-" + from + "-" + S.f.to + ".csv", A.buildCsv(S.table)); };
    host.querySelector('[data-act="pdf"]').onclick = function () { window.print(); };
  }

  window.SSMPDReportSections = { homeHtml: homeHtml, bindHome: bindHome, _state: S, _cases: CASES, _dist: DIST, _presetRange: presetRange };
})();
