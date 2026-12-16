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
  var dt = { tab: "cases", q: { cases: "", book: "" }, dir: { cases: "desc", book: "desc" } }; // detailed lists: active tab, search, date sort
  var BSTATUS = { booked: "محجوز", arrived: "حضر (وصل)", completed: "حضر", no_show: "لم يحضر", cancelled: "إلغاء" };
  var BCLS = { booked: "sc-st-wait", arrived: "sc-st-ok", completed: "sc-st-ok", no_show: "sc-st-no", cancelled: "sc-st-no" };
  var CAIRO = typeof Intl !== "undefined" ? new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hour12: false }) : null;
  function cairo(v, withTime) {
    if (!v) return "—";
    var d = new Date(v); if (isNaN(d.getTime())) return String(v).slice(0, 10);
    if (!CAIRO) return String(v).slice(0, withTime ? 16 : 10).replace("T", " ");
    var o = {}; CAIRO.formatToParts(d).forEach(function (x) { o[x.type] = x.value; });
    return o.year + "-" + o.month + "-" + o.day + (withTime ? " " + (o.hour === "24" ? "00" : o.hour) + ":" + o.minute : "");
  }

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

  // ── the two detailed lists (owner 2026-12-16): «تفاصيل الحالات» (service lines) and «الحجوزات» (one row per booking) ──
  function sortedGroups(rows, dir) {
    var order = [], by = {};
    rows.forEach(function (r) { if (!by[r.appointment_id]) { by[r.appointment_id] = []; order.push(r.appointment_id); } by[r.appointment_id].push(r); });
    order.sort(function (a, b) { var x = Date.parse(by[a][0].booked_at) || 0, y = Date.parse(by[b][0].booked_at) || 0; return dir === "asc" ? x - y : y - x; });
    return order.map(function (id) { return by[id]; });
  }
  function dText(r, kind) {
    return norm([r.name, r.file, r.doctor, r.service, r.specialty, srcName(r.source), KIND[r.kind], kind === "book" ? (BSTATUS[r.status] || r.status) : "", r.booked_by].join(" "));
  }
  function dRows(d, kind) {
    var det = d.detail || {}, q = norm(dt.q[kind]), list = (kind === "cases" ? det.cases : det.bookings) || [];
    list = list.filter(function (r) { return !q || dText(r, kind).indexOf(q) >= 0; });
    if (kind === "book") list = list.slice().sort(function (a, b) { var x = Date.parse(a.starts_at) || 0, y = Date.parse(b.starts_at) || 0; return dt.dir.book === "asc" ? x - y : y - x; });
    return list;
  }
  function casesTable(d) {
    var det = d.detail, mn = !!det.money, groups = sortedGroups(dRows(d, "cases"), dt.dir.cases), nm = !!det.names;
    if (!groups.length) return '<div class="rc-empty">مفيش نتايج.</div>';
    var G = { price: 0, disc: 0, tot: 0, share: 0 }, h = '<div class="rc-tw sc-desktop"><table><thead><tr><th><button type="button" class="sc-sort" data-sc="sort-cases" aria-label="ترتيب بتاريخ الحجز">تاريخ الحجز <span aria-hidden="true">' + (dt.dir.cases === "asc" ? "▲" : "▼") + "</span></button></th>" +
      (nm ? "<th>ملف المريض</th><th>المريض</th>" : "") + "<th>الطبيب</th><th>الخدمة</th><th class=\"rc-n\">الكمية</th>" + (mn ? '<th class="rc-n">السعر</th><th class="rc-n">الخصم</th><th class="rc-n">الإجمالي</th><th class="rc-n">التحمّل</th>' : "") + "<th>المصدر</th><th>النوع</th></tr></thead><tbody>";
    var cards = "", span = 3 + (nm ? 2 : 0);
    groups.forEach(function (g) {
      var sp = 0, sd = 0, st = 0, ss = 0;
      g.forEach(function (r) {
        var gross = num(r.price) * num(r.quantity); sp += gross; sd += num(r.discount); st += num(r.total); ss += num(r.share);
        h += "<tr><td><bdi dir=\"ltr\">" + esc(cairo(r.booked_at)) + "</bdi></td>" + (nm ? "<td>" + esc(r.file || "—") + "</td><td>" + esc(r.name || "—") + "</td>" : "") + "<td>" + esc(r.doctor) + "</td><td>" + esc(r.service) + '</td><td class="rc-n">' + fmt(r.quantity) + "</td>" +
          (mn ? '<td class="rc-n">' + fmt(r.price) + '</td><td class="rc-n">' + fmt(r.discount) + '</td><td class="rc-n">' + fmt(r.total) + '</td><td class="rc-n">' + fmt(r.share) + "</td>" : "") + "<td>" + esc(srcName(r.source)) + "</td><td>" + esc(KIND[r.kind] || r.kind) + "</td></tr>";
        cards += '<div class="sc-cardm"><h4><span>' + esc(nm ? (r.name || "—") : r.service) + '</span><bdi dir="ltr">' + esc(cairo(r.booked_at)) + "</bdi></h4>" +
          (nm ? '<div class="sc-row"><span>الملف</span><b>' + esc(r.file || "—") + "</b></div>" : "") + '<div class="sc-row"><span>الخدمة</span><b>' + esc(r.service) + '</b></div><div class="sc-row"><span>الطبيب</span><b>' + esc(r.doctor) + '</b></div><div class="sc-row"><span>الكمية</span><b>' + fmt(r.quantity) + "</b></div>" +
          (mn ? '<div class="sc-row"><span>السعر</span><b>' + fmt(r.price) + '</b></div><div class="sc-row"><span>الخصم</span><b>' + fmt(r.discount) + '</b></div><div class="sc-row"><span>الإجمالي</span><b>' + fmt(r.total) + '</b></div><div class="sc-row"><span>التحمّل</span><b>' + fmt(r.share) + "</b></div>" : "") +
          '<div class="sc-row"><span>المصدر / النوع</span><b>' + esc(srcName(r.source)) + " · " + esc(KIND[r.kind] || r.kind) + "</b></div></div>";
      });
      G.price += sp; G.disc += sd; G.tot += st; G.share += ss;
      if (g.length > 1 || mn) h += '<tr class="sc-sub"><td colspan="' + span + '">إجمالي الحالة</td><td></td>' + (mn ? '<td class="rc-n">' + fmt(sp) + '</td><td class="rc-n">' + fmt(sd) + '</td><td class="rc-n">' + fmt(st) + '</td><td class="rc-n">' + fmt(ss) + "</td>" : "") + "<td></td><td></td></tr>";
    });
    if (mn) h += '<tr class="sc-grand"><td colspan="' + span + '">الإجمالي العام</td><td></td><td class="rc-n">' + fmt(G.price) + '</td><td class="rc-n">' + fmt(G.disc) + '</td><td class="rc-n">' + fmt(G.tot) + '</td><td class="rc-n">' + fmt(G.share) + "</td><td></td><td></td></tr>";
    h += "</tbody></table></div>";
    return h + '<div class="sc-cards">' + cards + (mn ? '<div class="sc-cardm sc-grand-m"><h4><span>الإجمالي العام</span><b>' + fmt(G.tot) + "</b></h4></div>" : "") + "</div>";
  }
  function bookTable(d) {
    var det = d.detail, nm = !!det.names, rows = dRows(d, "book");
    if (!rows.length) return '<div class="rc-empty">مفيش نتايج.</div>';
    var st = function (r) { return '<span class="sc-st ' + (BCLS[r.status] || "") + '">' + esc(BSTATUS[r.status] || r.status) + "</span>" + (r.rescheduled ? ' <span class="sc-st sc-st-ch">اتغيّر ميعاده' + (num(r.reschedule_count) > 1 ? " " + fmt(r.reschedule_count) + " مرة" : "") + "</span>" : ""); };
    var h = '<div class="rc-tw sc-desktop"><table><thead><tr><th>تاريخ الحجز</th><th><button type="button" class="sc-sort" data-sc="sort-book" aria-label="ترتيب بتاريخ الميعاد">الميعاد <span aria-hidden="true">' + (dt.dir.book === "asc" ? "▲" : "▼") + "</span></button></th>" + (nm ? "<th>المريض</th><th>ملف المريض</th>" : "") + "<th>التخصص</th><th>الدكتور</th><th>الخدمة المحجوزة</th><th>حالة الحجز</th><th>المصدر</th><th>المستخدم</th></tr></thead><tbody>", cards = "";
    rows.forEach(function (r) {
      h += "<tr><td><bdi dir=\"ltr\">" + esc(cairo(r.booked_at)) + '</bdi></td><td><bdi dir="ltr">' + esc(cairo(r.starts_at, true)) + "</bdi></td>" + (nm ? "<td>" + esc(r.name || "—") + "</td><td>" + esc(r.file || "—") + "</td>" : "") + "<td>" + esc(r.specialty) + "</td><td>" + esc(r.doctor) + "</td><td>" + esc(r.service) + "</td><td>" + st(r) + "</td><td>" + esc(srcName(r.source)) + "</td><td>" + esc(r.booked_by || "—") + "</td></tr>";
      cards += '<div class="sc-cardm"><h4><span>' + esc(nm ? (r.name || "—") : r.service) + "</span><span>" + st(r) + '</span></h4><div class="sc-row"><span>الميعاد</span><b><bdi dir="ltr">' + esc(cairo(r.starts_at, true)) + "</bdi></b></div>" +
        '<div class="sc-row"><span>الخدمة</span><b>' + esc(r.service) + '</b></div><div class="sc-row"><span>الدكتور / التخصص</span><b>' + esc(r.doctor) + " · " + esc(r.specialty) + '</b></div><div class="sc-row"><span>المصدر</span><b>' + esc(srcName(r.source)) + '</b></div><div class="sc-row"><span>حجزه</span><b>' + esc(r.booked_by || "—") + '</b></div><div class="sc-row"><span>تاريخ الحجز' + (nm ? " / الملف" : "") + '</span><b><bdi dir="ltr">' + esc(cairo(r.booked_at)) + "</bdi>" + (nm ? " · " + esc(r.file || "—") : "") + "</b></div></div>";
    });
    return h + '</tbody></table></div><div class="sc-cards">' + cards + "</div>";
  }
  function detailBody(d) { return dt.tab === "book" ? bookTable(d) : casesTable(d); }
  function detailCard(d) {
    var det = d.detail; if (!det) return "";
    var kind = dt.tab, total = num(kind === "book" ? det.bookings_total : det.cases_total), shown = ((kind === "book" ? det.bookings : det.cases) || []).length;
    var more = total > shown ? " — معروض " + fmt(shown) + " من " + fmt(total) : "";
    return '<div class="rc-card sc-sec sc-detail" data-sc-detail><div class="rc-ch"><h3>' + (kind === "book" ? "الحجوزات" : "تفاصيل الحالات") + "<small>" + (kind === "book" ? "سطر لكل حجز، حضر أو لا — ترتيب بتاريخ الميعاد" : "سطر لكل خدمة — ترتيب بتاريخ الحجز") + more + '</small></h3><div class="rc-acts no-print"><button type="button" class="rc-btn rc-sec" data-sc="detail-csv">تصدير Excel</button><button type="button" class="rc-btn rc-sec" data-sc="detail-pdf">PDF</button></div></div>' +
      '<div class="sc-tabs no-print" role="tablist"><button type="button" role="tab" class="sc-tab' + (kind === "cases" ? " on" : "") + '" aria-selected="' + (kind === "cases") + '" data-sc="tab-cases">تفاصيل الحالات</button><button type="button" role="tab" class="sc-tab' + (kind === "book" ? " on" : "") + '" aria-selected="' + (kind === "book") + '" data-sc="tab-book">الحجوزات</button></div>' +
      '<input type="search" class="sc-search no-print" data-sc="detail-q" placeholder="' + (kind === "book" ? "ابحث بالاسم أو الملف أو الدكتور أو الخدمة" : "ابحث بالاسم أو الملف أو الطبيب أو الخدمة") + '" aria-label="بحث في القايمة" value="' + esc(dt.q[kind]) + '"><div data-sc-body="detail">' + detailBody(d) + "</div></div>";
  }
  function detailCsv(d) {
    var det = d.detail, mn = !!det.money, nm = !!det.names, kind = dt.tab, lines;
    if (kind === "book") {
      lines = [["تاريخ الحجز", "الميعاد"].concat(nm ? ["المريض", "ملف المريض"] : [], ["التخصص", "الدكتور", "الخدمة المحجوزة", "حالة الحجز", "اتغيّر ميعاده", "المصدر", "المستخدم"])];
      dRows(d, "book").forEach(function (r) { lines.push([cairo(r.booked_at), cairo(r.starts_at, true)].concat(nm ? [r.name || "", r.file || ""] : [], [r.specialty, r.doctor, r.service, BSTATUS[r.status] || r.status, r.rescheduled ? (num(r.reschedule_count) > 1 ? fmt(r.reschedule_count) + " مرة" : "نعم") : "", srcName(r.source), r.booked_by || ""])); });
    } else {
      lines = [["تاريخ الحجز"].concat(nm ? ["ملف المريض", "المريض"] : [], ["الطبيب", "الخدمة", "الكمية"], mn ? ["السعر", "الخصم", "الإجمالي", "التحمّل"] : [], ["المصدر", "النوع"])];
      sortedGroups(dRows(d, "cases"), dt.dir.cases).forEach(function (g) { g.forEach(function (r) { lines.push([cairo(r.booked_at)].concat(nm ? [r.file || "", r.name || ""] : [], [r.doctor, r.service, num(r.quantity)], mn ? [num(r.price), num(r.discount), num(r.total), num(r.share)] : [], [srcName(r.source), KIND[r.kind] || r.kind])); }); });
    }
    return "﻿" + lines.map(function (l) { return l.map(csvCell).join(","); }).join("\r\n");
  }
  function repaintDetail() {
    var host = document.querySelector("[data-sc-detail]"); if (!host || !last || !last.detail) return;
    var q = host.querySelector('[data-sc="detail-q"]'), keep = q && document.activeElement === q;
    host.outerHTML = detailCard(last);
    if (keep) { var nq = document.querySelector('[data-sc="detail-q"]'); if (nq) { nq.focus(); try { nq.setSelectionRange(nq.value.length, nq.value.length); } catch (e) { /* not a text control in this browser */ } } }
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
      var args = { p_from: f.from, p_to: f.to, p_branch: f.branch || null };
      var call = function (n) { return Promise.resolve(window.SSMPDDb.client.rpc(n, args)).then(function (r) { if (r && r.error) throw r.error; return r && r.data; }); };
      // the two detailed lists come from their own RPC; if it is not there yet the summary still opens (the lists just don't show)
      return Promise.all([call("report_social_cases"), call("report_social_cases_detail").catch(function () { return null; })]).then(function (res) {
        var d = res[0] || {}; d.rows = d.by_source || []; d.totals = {}; d.detail = res[1] && typeof res[1] === "object" ? res[1] : null;
        last = d; caseQ = ""; leadQ = ""; dt.q = { cases: "", book: "" }; return d;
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
      return messagesAndFunnel(d) + detailCard(d) + moneyCard(d) + campaignCard(d) + followCard(d) + unbookedCard(d) + casesCard(d) +
        '<p class="rc-hint">صرف الإعلانات هنا صرف ميتا بس. التقرير ده مش بيحل محل «بيان الحالة» القديم.</p>';
    }
  };

  document.addEventListener("input", function (ev) {
    var t = ev.target; if (!t || !t.getAttribute || !last) return;
    var k = t.getAttribute("data-sc"), host;
    if (k === "detail-q") { dt.q[dt.tab] = t.value; host = document.querySelector('[data-sc-body="detail"]'); if (host) host.innerHTML = detailBody(last); return; }
    if (k === "case-q") { caseQ = t.value; host = document.querySelector('[data-sc-body="case"]'); if (host) host.innerHTML = casesBody(last); }
    if (k === "lead-q") { leadQ = t.value; host = document.querySelector('[data-sc-body="lead"]'); if (host) host.innerHTML = unbookedBody(last); }
  });
  document.addEventListener("click", function (ev) {
    var tgt = ev.target && ev.target.closest ? ev.target.closest("[data-sc]") : null, act = tgt && tgt.getAttribute("data-sc");
    if (last && last.detail && act) {
      if (act === "tab-cases" || act === "tab-book") { dt.tab = act === "tab-book" ? "book" : "cases"; return repaintDetail(); }
      if (act === "sort-cases") { dt.dir.cases = dt.dir.cases === "asc" ? "desc" : "asc"; return repaintDetail(); }
      if (act === "sort-book") { dt.dir.book = dt.dir.book === "asc" ? "desc" : "asc"; return repaintDetail(); }
      if (act === "detail-csv") return download("social-" + dt.tab + "-" + String(last.from || "") + "-" + String(last.to || "") + ".csv", detailCsv(last));
      if (act === "detail-pdf") {
        var card = document.querySelector("[data-sc-detail]"); if (!card) return;
        card.classList.add("sc-pt"); document.body.classList.add("sc-printing");
        var done = function () { card.classList.remove("sc-pt"); document.body.classList.remove("sc-printing"); window.removeEventListener("afterprint", done); };
        window.addEventListener("afterprint", done); window.print(); setTimeout(done, 1500); return;
      }
    }
    var b = ev.target && ev.target.closest ? ev.target.closest('[data-sc="cases-csv"]') : null;
    if (b && last) download("social-cases-" + String(last.from || "") + "-" + String(last.to || "") + ".csv", casesCsv(last));
  });
  R._socialCases = { casesCsv: function () { return casesCsv(last); }, caseRows: function () { return caseRows(last); }, detailCsv: function () { return detailCsv(last); } };
})();
