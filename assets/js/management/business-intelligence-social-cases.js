/* «تقرير حالات السوشيال ميديا» (owner 2026-12-15): a report of the reports center (render-reports.js) — registers its definition in SSMPDRenderReports._defs.
   Read-only (public.report_social_cases). Sections: messages vs leads, the funnel to payment, money lines, campaigns, follow-up per employee,
   leads that did not book (search), every case (search + Excel). The framework gives the period/branch filters, the tiles, Excel (source split) and print/PDF. */
(function () {
  "use strict";
  var R = window.SSMPDRenderReports;
  if (!R || !R._defs) return;
  var SRC = { whatsapp: "واتساب", messenger: "ماسنجر", instagram: "إنستجرام", facebook: "فيسبوك", facebook_form: "فورم فيسبوك", ad: "إعلان (كود)", unknown: "مش معروف" };
  var KIND = { lead: "جاب ليد", direct: "حجز مباشر", unknown_old: "مصدر غير معروف" };
  var STATUS = { booked: "محجوز", arrived: "وصل", completed: "اتم", no_show: "ماجاش", cancelled: "ملغي" };
  var LSTATUS = { new: "جديد", in_progress: "قيد المتابعة", interested_undecided: "مهتم ومتردد", rejected: "رفض", no_response: "مفيش رد", invalid_number: "رقم غلط", booked: "تم الحجز", booked_on_system: "محجوز على السيستم", service_done: "الخدمة اتعملت" };
  var last = null, caseQ = "", leadQ = "";

  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function fmt(v) { return v == null ? "—" : num(v).toLocaleString("en-US", { maximumFractionDigits: 2 }); }
  function money(v) { return v == null ? "—" : window.SSMPDMoney.format(v, { unit: "ج.م" }); }
  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function pct(a, b) { return b > 0 ? (100 * a / b).toFixed(1) + "%" : "—"; }
  function day(v) { return v ? String(v).slice(0, 10) : "—"; }
  function srcName(s) { return SRC[s] || s || "—"; }
  function norm(s) { return String(s == null ? "" : s).toLowerCase().replace(/[أإآ]/g, "ا").replace(/ى/g, "ي").replace(/ة/g, "ه").replace(/[ً-ْ]/g, ""); }
  function help(txt) { return '<span class="sc-q" tabindex="0" role="note" title="' + esc(txt) + '" aria-label="' + esc(txt) + '">؟</span>'; }
  function C(k, l, t, map) { return { k: k, l: l, t: t, map: map }; }

  function card(title, sub, body, extra) {
    return '<div class="rc-card sc-sec"><div class="rc-ch"><h3>' + esc(title) + (sub ? "<small>" + esc(sub) + "</small>" : "") + "</h3>" + (extra || "") + "</div>" + body + "</div>";
  }
  function line(l, v, note, strong) {
    return '<div class="sc-line' + (strong ? " sc-strong" : "") + '"><span>' + esc(l) + (note ? " " + help(note) : "") + '</span><b dir="ltr">' + v + "</b></div>";
  }
  function bar(label, val, max, extra) {
    return '<div class="rc-r"><span>' + esc(label) + '</span><div class="rc-tr"><i style="width:' + Math.max(2, num(val) / Math.max(max, 1) * 100).toFixed(1) + '%"></i></div><span>' + esc(fmt(val)) + (extra ? " " + esc(extra) : "") + "</span></div>";
  }

  function messagesAndFunnel(d) {
    var m = d.messages || {}, f = d.funnel || {}, mx = Math.max(num(f.leads), num(m.meta_conversations), 1), h = "";
    h += '<div class="sc-two"><div>' + line("محادثات ميتا (من الإعلانات)", m.meta_included ? fmt(m.meta_conversations) : "—", "عدد المحادثات اللي ميتا بتقول إنها بدأت من إعلاناتك في الفترة (من مزامنة ميتا كل ساعة).") +
      line("ليدز اتسجلت عندنا", fmt(m.recorded_leads), "الليدز اللي خدمة العملاء سجلتها في الفترة دي (واتساب/ماسنجر/إنستجرام/فيسبوك أو من إعلان).") +
      line("الفرق", m.gap == null ? "—" : fmt(m.gap), "محادثات ميتا ناقص الليدز المسجلة = رسايل ماتسجلتش كليد (أو لسه ماوصلتش).", true) +
      (m.meta_included ? "" : '<p class="rc-hint">محادثات وصرف ميتا بتظهر مع «كل الفروع» أو الفرع الأساسي بس.</p>') + "</div><div class=\"rc-hb\">";
    h += bar("ليدز", f.leads, mx) + bar("اتكلمنا معاهم", f.leads_contacted, mx, "(" + pct(num(f.leads_contacted), num(f.leads)) + ")") +
      bar("الليدز اللي جابت حجز", f.leads_booked, mx, "(" + pct(num(f.leads_booked), num(f.leads)) + ")") +
      bar("الليدز اللي حضرت", f.leads_attended, mx, "(" + pct(num(f.leads_attended), num(f.leads_booked)) + ")") + "</div></div>";
    h += '<div class="sc-two"><div>' + line("حجوزات سوشيال (الكل)", fmt(f.bookings), "الحجوزات اللي اتعملت في الفترة من ليد أو بمصدر سوشيال مباشر. بتتحسب بتاريخ الحجز.", true) +
      line("— من ليدز (خدمة العملاء كلمتهم قبل الحجز)", fmt(f.lead_bookings), "قاعدة 2026-12-04: الحجز بيتحسب ليد بس لو خدمة العملاء تواصلت قبله.") +
      line("— حجز مباشر من الاستقبال بمصدر سوشيال، من غير ليد", fmt(f.direct_bookings), "المريض جه واتحجز عند الاستقبال ومصدره سوشيال/إعلان ومفيش ليد مربوط. بنعرضها لوحدها عشان ماتتخلطش بالليدز.") +
      line("حضروا", fmt(f.attended) + " (" + pct(num(f.attended), num(f.bookings)) + ")") + line("دفعوا فعلاً", fmt(f.paid_cases) + " (" + pct(num(f.paid_cases), num(f.attended)) + ")", "حالات اتحصّل منها فلوس على فاتورة.") + "</div>";
    h += '<div><div class="rc-error rc-notice" role="note"><b>مصدر غير معروف</b> ' + help("حجوزات قبل 2026-12-02 مكانش بيتسجل لها مصدر. مش داخلة في أرقام السوشيال لحد ما تتصلّح من «ربط بإعلان».") +
      "<br>" + fmt(f.unknown_old_bookings) + " حجز (حضر منهم " + fmt(f.unknown_old_attended) + ")" + (f.unknown_old_collected != null ? " — اتحصّل " + money(f.unknown_old_collected) : "") + "</div></div></div>";
    return card("الرسايل والمسار", "من الرسالة لحد الدفع — محسوب بتاريخ الحجز", h);
  }
  function moneyCard(d) {
    var m = d.money_lines;
    if (!m) return card("الفلوس", "", '<div class="rc-empty">الأرقام المالية مش متاحة لصلاحيتك.</div>');
    var h = line("اتفوتر", money(m.billed), "إجمالي فواتير الحالات دي.") + line("خصومات", money(m.discount), "الخصم على الخدمات المنفذة.") +
      line("مدفوع فعلاً", money(m.collected), "اللي اتحصّل على فواتير الحالات بعد خصم الإشعارات الدائنة والإلغاء.", true) +
      line("المتبقي على الفواتير", money(m.remaining)) +
      line("فلوس مدفوعة قبل الفاتورة", money(m.pre_invoice_cash), "فلوس المرضى دول دفعوها ولسه ماتسجلتش على فاتورة. مش داخلة في «مدفوع فعلاً».") +
      line("حقوق الدكاترة", money(m.doctor), "نصيب الدكتور من اللي اتحصّل.") + line("عمولات الترشيح والمنصات", money(num(m.referral) + num(m.platform))) +
      line("مستلزمات", money(m.supplies), "تكلفة المستلزمات اللي خرجت للحالات.") +
      line("صافي المركز", money(m.net_center), "مدفوع فعلاً − حقوق الدكاترة − العمولات − المستلزمات.", true) +
      line("صرف الإعلانات (ميتا بس)", money(m.ad_spend), "صرف ميتا بس. مش شامل أي تسويق تاني.") +
      line("صافي بعد التسويق", money(m.net_after_marketing), "صافي المركز − صرف ميتا.", true) +
      line("تكلفة الحالة المدفوعة", money(m.cost_per_paid_case), "صرف ميتا ÷ عدد الحالات اللي دفعت.");
    return card("الفلوس", "بتاريخ الحجز — كل اللي اتحصّل على الحالات لحد دلوقتي", h);
  }
  function campaignCard(d) {
    var rows = d.by_campaign || [];
    var h = '<div class="rc-tw"><table><thead><tr><th>الحملة</th><th class="rc-n">حجوزات</th><th class="rc-n">حضروا</th><th class="rc-n">دفعوا</th><th class="rc-n">اتحصّل</th><th class="rc-n">الصرف</th></tr></thead><tbody>' +
      rows.map(function (r) { return "<tr><td>" + esc(r.campaign) + '</td><td class="rc-n">' + fmt(r.bookings) + '</td><td class="rc-n">' + fmt(r.attended) + '</td><td class="rc-n">' + fmt(r.paid_cases) +
        '</td><td class="rc-n">' + (r.collected == null ? "—" : fmt(r.collected)) + '</td><td class="rc-n">' + (r.spend == null ? "—" : fmt(r.spend)) + "</td></tr>"; }).join("") + "</tbody></table></div>";
    return card("لكل حملة", "الحجوزات المربوطة بحملة", rows.length ? h : '<div class="rc-empty">مفيش حجوزات مربوطة بحملة في الفترة.</div>');
  }
  function followCard(d) {
    var rows = d.followup || [];
    var h = '<div class="rc-tw"><table><thead><tr><th>المسؤول</th><th class="rc-n">ليدز</th><th class="rc-n">اتكلم معاهم</th><th class="rc-n">من غير رد</th><th class="rc-n">محاولات</th><th class="rc-n">جابوا حجز</th><th class="rc-n">التحويل</th></tr></thead><tbody>' +
      rows.map(function (r) { return "<tr><td>" + esc(r.employee) + '</td><td class="rc-n">' + fmt(r.leads) + '</td><td class="rc-n">' + fmt(r.contacted) + '</td><td class="rc-n">' + fmt(r.untouched) + '</td><td class="rc-n">' + fmt(r.attempts) +
        '</td><td class="rc-n">' + fmt(r.booked) + '</td><td class="rc-n">' + pct(num(r.booked), num(r.leads)) + "</td></tr>"; }).join("") + "</tbody></table></div>";
    return card("المتابعة لكل موظف", "ليدز الفترة", rows.length ? h : '<div class="rc-empty">مفيش ليدز في الفترة.</div>');
  }
  function unbookedRows(d) {
    var q = norm(leadQ);
    return (d.unbooked || []).filter(function (r) { return !q || norm([r.name, r.employee, srcName(r.source), LSTATUS[r.status] || r.status].join(" ")).indexOf(q) >= 0; });
  }
  function unbookedBody(d) {
    var rows = unbookedRows(d);
    return rows.length ? '<div class="rc-tw"><table><thead><tr><th>التاريخ</th><th>الاسم</th><th>المصدر</th><th>الحالة</th><th>المسؤول</th><th class="rc-n">محاولات</th></tr></thead><tbody>' +
      rows.map(function (r) { return "<tr><td><bdi dir=\"ltr\">" + esc(day(r.received_at)) + "</bdi></td><td>" + esc(r.name || "—") + "</td><td>" + esc(srcName(r.source)) + "</td><td>" + esc(LSTATUS[r.status] || r.status) +
        "</td><td>" + esc(r.employee) + '</td><td class="rc-n">' + (r.untouched ? "من غير رد" : fmt(r.attempts)) + "</td></tr>"; }).join("") + "</tbody></table></div>" : '<div class="rc-empty">مفيش نتايج.</div>';
  }
  function unbookedCard(d) {
    var more = num(d.unbooked_total) > (d.unbooked || []).length ? " — معروض آخر " + (d.unbooked || []).length + " من " + fmt(d.unbooked_total) : "";
    return card("ليدز ماحجزتش", fmt(d.unbooked_total) + " ليد" + more,
      '<input type="search" class="sc-search no-print" data-sc="lead-q" placeholder="ابحث بالاسم أو المصدر أو المسؤول" aria-label="بحث في الليدز اللي ماحجزتش" value="' + esc(leadQ) + '"><div data-sc-body="lead">' + unbookedBody(d) + "</div>");
  }
  function caseRows(d) {
    var q = norm(caseQ);
    return (d.cases || []).filter(function (r) { return !q || norm([r.name, srcName(r.source), r.campaign, KIND[r.kind], STATUS[r.status] || r.status].join(" ")).indexOf(q) >= 0; });
  }
  function casesBody(d) {
    var rows = caseRows(d), mn = !!d.money;
    return rows.length ? '<div class="rc-tw"><table><thead><tr><th>تاريخ الحجز</th><th>الاسم</th><th>النوع</th><th>المصدر</th><th>الحملة</th><th>الحالة</th>' + (mn ? '<th class="rc-n">اتفوتر</th><th class="rc-n">اتحصّل</th>' : "") + "</tr></thead><tbody>" +
      rows.map(function (r) { return "<tr><td><bdi dir=\"ltr\">" + esc(day(r.booked_at)) + "</bdi></td><td>" + esc(r.name || "—") + "</td><td>" + esc(KIND[r.kind] || r.kind) + "</td><td>" + esc(srcName(r.source)) + "</td><td>" + esc(r.campaign || "—") +
        "</td><td>" + esc(STATUS[r.status] || r.status) + "</td>" + (mn ? '<td class="rc-n">' + fmt(r.billed) + '</td><td class="rc-n">' + fmt(r.collected) + "</td>" : "") + "</tr>"; }).join("") + "</tbody></table></div>" : '<div class="rc-empty">مفيش نتايج.</div>';
  }
  function casesCard(d) {
    var more = num(d.cases_total) > (d.cases || []).length ? " — معروض آخر " + (d.cases || []).length + " من " + fmt(d.cases_total) : "";
    return card("كل الحالات", fmt(d.cases_total) + " حالة" + more,
      '<input type="search" class="sc-search no-print" data-sc="case-q" placeholder="ابحث بالاسم أو المصدر أو الحملة" aria-label="بحث في الحالات" value="' + esc(caseQ) + '"><div data-sc-body="case">' + casesBody(d) + "</div>",
      '<div class="rc-acts no-print"><button type="button" class="rc-btn rc-sec" data-sc="cases-csv">تصدير الحالات Excel</button></div>');
  }

  function csvCell(v) { var s = String(v == null ? "" : v); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; }
  function casesCsv(d) {
    var mn = !!d.money, head = ["تاريخ الحجز", "الاسم", "النوع", "المصدر", "الحملة", "الحالة"].concat(mn ? ["اتفوتر", "اتحصّل"] : []);
    var lines = [head.map(csvCell).join(",")];
    caseRows(d).forEach(function (r) { lines.push([day(r.booked_at), r.name || "", KIND[r.kind] || r.kind, srcName(r.source), r.campaign || "", STATUS[r.status] || r.status].concat(mn ? [num(r.billed), num(r.collected)] : []).map(csvCell).join(",")); });
    return "﻿" + lines.join("\r\n");
  }
  function download(name, text) {
    var blob = new Blob([text], { type: "text/csv;charset=utf-8" }), a = document.createElement("a");
    a.href = URL.createObjectURL(blob); a.download = name; document.body.appendChild(a); a.click();
    setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
  }

  R._defs.social_cases = {
    sub: "الرسالة ← الحجز ← الحضور ← الدفع للحالات اللي جت من السوشيال ميديا، والفلوس جنبها. محسوب بتاريخ الحجز.",
    range: true, sensitive: true,
    cols: [C("source", "المصدر", "status", SRC), C("kind", "النوع", "status", KIND), C("bookings", "حجوزات", "int"), C("attended", "حضروا", "int"), C("paid_cases", "دفعوا", "int"), C("collected", "اتحصّل", "money")],
    totalKeys: {},
    load: function (f) {
      return Promise.resolve(window.SSMPDDb.client.rpc("report_social_cases", { p_from: f.from, p_to: f.to, p_branch: f.branch || null })).then(function (r) {
        if (r && r.error) throw r.error; var d = (r && r.data) || {}; d.rows = d.by_source || []; d.totals = {}; last = d; caseQ = ""; leadQ = ""; return d;
      });
    },
    tiles: function (d) {
      var f = d.funnel || {}, m = d.money_lines;
      return [{ l: "حجوزات سوشيال", v: fmt(f.bookings), hero: true, sub: fmt(f.lead_bookings) + " من ليدز + " + fmt(f.direct_bookings) + " مباشر" },
        { l: "حضروا", v: fmt(f.attended), sub: pct(num(f.attended), num(f.bookings)) }, { l: "دفعوا فعلاً", v: fmt(f.paid_cases), sub: pct(num(f.paid_cases), num(f.attended)) },
        { l: "صافي بعد التسويق", v: m ? money(m.net_after_marketing) : "—", sub: m && m.cost_per_paid_case != null ? "تكلفة الحالة المدفوعة " + money(m.cost_per_paid_case) : "" }];
    },
    extraHtml: function (d) {
      last = d;
      return messagesAndFunnel(d) + moneyCard(d) + campaignCard(d) + followCard(d) + unbookedCard(d) + casesCard(d) +
        '<p class="rc-hint">صرف الإعلانات هنا صرف ميتا بس. التقرير ده مش بيحل محل «بيان الحالة» القديم.</p>';
    }
  };

  document.addEventListener("input", function (ev) {
    var t = ev.target; if (!t || !t.getAttribute || !last) return;
    var k = t.getAttribute("data-sc"), host;
    if (k === "case-q") { caseQ = t.value; host = document.querySelector('[data-sc-body="case"]'); if (host) host.innerHTML = casesBody(last); }
    if (k === "lead-q") { leadQ = t.value; host = document.querySelector('[data-sc-body="lead"]'); if (host) host.innerHTML = unbookedBody(last); }
  });
  document.addEventListener("click", function (ev) {
    var b = ev.target && ev.target.closest ? ev.target.closest('[data-sc="cases-csv"]') : null;
    if (b && last) download("social-cases-" + String(last.from || "") + "-" + String(last.to || "") + ".csv", casesCsv(last));
  });
  R._socialCases = { casesCsv: function () { return casesCsv(last); }, caseRows: function () { return caseRows(last); } };
})();
