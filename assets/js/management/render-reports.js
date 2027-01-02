/* SSMPD — تاب «التقارير» (الموجة الأولى والتانية): تقارير قراءة فقط من دوال القاعدة report_*.
   الصلاحية بتتقرر من السيرفر (report_catalog) — الواجهة بس بتعرض. المرضى بيظهروا برقم الملف بس.
   جزء «صلاحيات التقارير» (للمالك) بيتركّب في لوحة التحكم عن طريق mountAccess. */
(function () {
  "use strict";

  var AREAS = [["operations", "التشغيل"], ["cash", "الخزنة والإيرادات"], ["doctors", "الدكاترة"], ["insurance", "التأمين والتعاقدات"], ["statements", "القوائم المالية والضرائب"], ["stock", "المخزن والصيدلية"], ["people", "الموظفين"], ["marketing", "التسويق والتارجت"], ["profitability", "الربحية"]];
  var ACCESS_ROLES = ["general_manager", "financial_manager", "accountant", "reception", "customer_service", "page_manager", "nursing", "head_nursing", "sono_doctor"];
  var SHIFT_STATUS = { open: "مفتوحة", submitted: "اتقفلت — مستنية مراجعة", reviewed: "اتراجعت" };
  var REQ_STATUS = { pending: "مستني موافقة", approved: "اتوافق عليه", rejected: "اترفض" };
  var PKG_STATUS = { active: "شغالة", frozen: "متجمدة", closed: "مقفولة" };
  var KIND_LABELS = { discount: "خصم", refund: "مرتجع", credit_note: "إشعار دائن", service_void: "إلغاء خدمة", package_cancel: "إلغاء باقة",
    method_fix: "تصحيح طريقة دفع", receipt_amount_fix: "تصحيح مبلغ إيصال", receipt_amount_fix_ar: "تصحيح مبلغ إيصال", claim_contractual: "تسوية تعاقدية (تأمين)", claim_loss: "خسارة مطالبة", finance_refund: "مرتجع (الحسابات)", finance_void: "إلغاء فاتورة (الحسابات)" };
  var SOURCE_LABELS = { doctor_fee: "استحقاق خدمة", doctor_payout: "صرف", doctor_contractual: "تسوية", doctor_credit_note: "تسوية" };
  var CLAIM_KIND = { claim_correction: "اترجعت للتصحيح", claim_contractual: "تخفيض تعاقدي", claim_loss: "إعدام (خسارة)", claim_payment: "تحصيل", claim_submit: "تقديم" };
  var DAY_STATE = { booked: "محجوز", waiting: "وصل ومستني", in_visit: "جوه الكشف", done: "خلص", no_show: "ماجاش" };
  var ENTITY_KIND = { insurer: "تأمين / نقابة", discount: "جهة خصم", referral: "جهة تحويل" };
  var SECTION = { revenue: "الإيرادات", cost_of_services: "تكلفة الخدمات", gna: "مصروفات إدارية وعمومية", other_expense: "مصروفات أخرى",
    asset: "الأصول", liability: "الالتزامات", equity: "حقوق الملكية", operating: "تشغيلي", investing: "استثماري", financing: "تمويلي" };
  var SOURCE_NAMES = { whatsapp: "واتساب", messenger: "ماسنجر", instagram: "إنستجرام", facebook_form: "فورم فيسبوك", phone: "تليفون", clinic: "في العيادة",
    doctor_referral: "تحويل دكتور", unknown: "مش معروف", walk_in: "حضور مباشر" };
  var EMPTY = "لسه مفيش بيانات في الفترة دي";
  var state = null;

  function db() { return window.SSMPDDb.client; }
  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function q(c, s) { return c.querySelector(s); }
  function qa(c, s) { return Array.prototype.slice.call(c.querySelectorAll(s)); }
  function pad(n) { return (n < 10 ? "0" : "") + n; }
  function iso(d) { return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()); }
  function today() { return new Date(); }
  function yesterday() { var d = today(); d.setDate(d.getDate() - 1); return iso(d); }
  function monthStart() { var d = today(); return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-01"; }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function fmtNum(v) { return num(v).toLocaleString("en-US", { maximumFractionDigits: 2 }); }
  function money(v) { return window.SSMPDMoney.format(v, { unit: "ج.م" }); }
  function fmtDate(v) { return v ? String(v).slice(0, 10) : "—"; }
  function fmtDT(v) {
    if (!v) return "—";
    var d = new Date(v);
    if (isNaN(d.getTime())) return String(v);
    return iso(d) + " " + pad(d.getHours()) + ":" + pad(d.getMinutes());
  }
  function res(r) { if (r && r.error) throw r.error; return r ? r.data : null; }
  function rpc(name, args) { return Promise.resolve(db().rpc(name, args || {})).then(res); }
  function errMsg(e) { return (e && e.message) || "حصل خطأ، جرّب تاني"; }

  // ── تعريف التقارير ────────────────────────────────────────────────────────────────────────────
  var C = function (k, l, t, map) { return { k: k, l: l, t: t || "text", map: map }; };
  var DEFS = {
    cash_closing: {
      sub: "الورديات اللي اتقفلت على خزنة الاستقبال، وفرق العد عن المتوقع.",
      range: true,
      cols: [C("branch", "الفرع"), C("register", "الخزنة"), C("cashier", "الكاشير"), C("opened_at", "فتح", "dt"), C("closed_at", "قفل", "dt"), C("status", "الحالة", "status"),
        C("cash", "كاش", "money"), C("pos", "فيزا", "money"), C("instapay", "إنستاباي/محفظة", "money"), C("bank", "تحويل بنكي", "money"),
        C("expected", "المتوقع", "money"), C("counted", "المعدود", "money"), C("difference", "الفرق", "diff"), C("reviewer", "المراجع")],
      totalKeys: { cash: 1, pos: 1, instapay: 1, bank: 1, expected: 1, counted: 1, difference: 1 },
      load: function (f) { return rpc("report_cash_closing", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "المتوقع في الخزنة", v: money(t.expected), hero: true, sub: fmtNum(t.shifts) + " وردية" },
          { l: "كاش", v: money(t.cash) }, { l: "فيزا + إنستاباي + بنك", v: money(num(t.pos) + num(t.instapay) + num(t.bank)) },
          { l: "فرق العد", v: money(t.difference), neg: num(t.difference) < 0, sub: fmtNum(t.short_shifts) + " وردية فيها عجز" }];
      }
    },
    revenue_by_doctor: {
      sub: "الإيراد المكتمل لكل تخصص ودكتور، قبل وبعد الخصم.",
      range: true,
      cols: [C("specialty", "التخصص"), C("doctor", "الدكتور"), C("visits", "زيارات", "int"), C("services", "خدمات", "int"), C("gross", "الإجمالي", "money"),
        C("discount", "الخصم", "money"), C("net", "الصافي", "money"), C("insurance", "حصة التأمين", "money"), C("patient", "حصة المريض", "money")],
      totalKeys: { visits: 1, services: 1, gross: 1, discount: 1, net: 1, insurance: 1 },
      load: function (f) {
        var pf = {};
        if (f.specialty) pf.specialty = f.specialty;
        if (f.provider) pf.provider_id = f.provider;
        if (f.payer) pf.payer = f.payer;
        return rpc("report_revenue_by_doctor", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_filters: pf });
      },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي الإيراد", v: money(t.net), hero: true, sub: fmtNum(t.visits) + " زيارة" },
          { l: "الإجمالي قبل الخصم", v: money(t.gross) }, { l: "الخصومات", v: money(t.discount) }, { l: "حصة التأمين", v: money(t.insurance) }];
      }
    },
    unbilled_services: {
      sub: "خدمات اتنفذت ومفيهاش فاتورة ومش مغطاة بباقة — لازم تتراجع.",
      range: true,
      cols: [C("branch", "الفرع"), C("day", "اليوم", "date"), C("patient_file", "رقم الملف"), C("service", "الخدمة"), C("specialty", "التخصص"),
        C("doctor", "الدكتور"), C("value", "القيمة", "money"), C("age_days", "عمرها (يوم)", "int")],
      totalKeys: { value: 1 },
      totalOverride: function (d) { return { value: (d.totals || {}).value }; },
      load: function (f) { return rpc("report_unbilled_services", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, oldest = 0;
        (d.rows || []).forEach(function (r) { oldest = Math.max(oldest, num(r.age_days)); });
        return [{ l: "قيمة غير مفوترة", v: money(t.value), hero: true, sub: fmtNum(t.count) + " خدمة" },
          { l: "عدد الخدمات", v: fmtNum(t.count) }, { l: "أقدم خدمة", v: fmtNum(oldest), u: "يوم" }];
      }
    },
    doctor_dues: {
      sub: "استحقاقات الدكاترة (حساب 2120) والمصروف والتسويات. كل صف بيتجمع: رصيد أول الفترة + المستحق − التسويات − المصروف = رصيد آخر الفترة. «الرصيد النهارده» فيه كمان اللي حصل بعد الفترة.",
      range: true,
      sensitive: true,
      cols: [C("doctor", "الدكتور"), C("opening_balance", "رصيد أول الفترة", "money"), C("accrued", "المستحق", "money"), C("adjustments", "التسويات", "money"), C("paid", "المصروف", "money"),
        C("closing_balance", "رصيد آخر الفترة", "money"), C("balance", "الرصيد النهارده", "money")],
      totalKeys: { opening_balance: 1, accrued: 1, adjustments: 1, paid: 1, closing_balance: 1, balance: 1 },
      load: function (f) { return rpc("report_doctor_dues", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_provider: f.provider || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "رصيد آخر الفترة", v: money(t.closing_balance != null ? t.closing_balance : t.balance), hero: true, sub: "الرصيد النهارده " + money(t.balance) },
          { l: "المستحق في الفترة", v: money(t.accrued) }, { l: "التسويات", v: money(t.adjustments) }, { l: "المصروف", v: money(t.paid) }];
      }
    },
    cashier_variance: {
      sub: "فرق العد لكل كاشير: العجز والزيادة وعدد الورديات.",
      range: true,
      cols: [C("cashier", "الكاشير"), C("shifts", "ورديات", "int"), C("expected", "المتوقع", "money"), C("counted", "المعدود", "money"),
        C("short_total", "إجمالي العجز", "diff"), C("over_total", "إجمالي الزيادة", "money"), C("net_difference", "صافي الفرق", "diff"),
        C("short_count", "ورديات فيها عجز", "int"), C("worst_short", "أكبر عجز", "diff")],
      totalKeys: { shifts: 1, expected: 1, counted: 1, short_total: 1, over_total: 1, net_difference: 1, short_count: 1 },
      load: function (f) { return rpc("report_cashier_variance", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي الفرق", v: money(t.net_difference), hero: true, sub: fmtNum(t.shifts) + " وردية" },
          { l: "إجمالي العجز", v: money(t.short_total), neg: num(t.short_total) < 0, sub: fmtNum(t.short_count) + " وردية" },
          { l: "إجمالي الزيادة", v: money(t.over_total) }, { l: "المعدود", v: money(t.counted) }];
      }
    },
    adjustments_log: {
      sub: "كل خصم ومرتجع وإلغاء وتسوية: مين طلبه ومين وافق عليه.",
      range: true,
      cols: [C("day", "اليوم", "date"), C("branch", "الفرع"), C("kind", "النوع", "status", KIND_LABELS), C("amount", "القيمة", "money"), C("reason", "السبب"),
        C("requested_by", "طلبه"), C("reviewed_by", "راجعه"), C("status", "الحالة", "status", REQ_STATUS)],
      totalKeys: { amount: 1 },
      load: function (f) { return rpc("report_adjustments_log", { p_from: f.from, p_to: f.to, p_branch: f.branch || null, p_kind: null }); },
      tiles: function (d) {
        var t = d.totals || {}, k = (d.by_kind || [])[0];
        return [{ l: "إجمالي التعديلات", v: money(t.amount), hero: true, sub: fmtNum(t.count) + " عملية" },
          { l: "اللي اتوافق عليه", v: money(t.approved) }, { l: "مستني موافقة", v: fmtNum(t.pending), u: "طلب" },
          { l: "أكبر نوع", v: k ? (KIND_LABELS[k.kind] || k.kind) : "—", sub: k ? money(k.amount) : "" }];
      }
    },
    patient_balances: {
      sub: "فلوس محفوظة للمرضى (مقدمات وعرابين) وفلوس على المرضى لسه متحصلتش.",
      range: false, dayLabel: "لحد يوم", dayDefault: "today",
      cols: [C("branch", "الفرع"), C("patient_file", "رقم الملف"), C("credit_held", "مقدم محفوظ له", "money"), C("receivable", "مديونية عليه", "money"),
        C("last_movement", "آخر حركة", "date"), C("age_days", "من (يوم)", "int")],
      totalKeys: { credit_held: 1, receivable: 1 },
      load: function (f) { return rpc("report_patient_balances", { p_as_of: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "مقدمات محفوظة للمرضى", v: money(t.credit_held), hero: true, sub: fmtNum(t.patients) + " مريض" },
          { l: "مديونيات على المرضى", v: money(t.receivable) }];
      }
    },
    deferred_revenue: {
      sub: "الباقات الشغالة: الجلسات اللي لسه ماتنفذتش وقيمتها (إيراد مؤجل).",
      range: false, dayLabel: "لحد يوم", dayDefault: "today",
      cols: [C("branch", "الفرع"), C("patient_file", "رقم الملف"), C("package", "الباقة"), C("purchased", "اشتراها", "date"), C("expires_on", "تنتهي", "date"),
        C("status", "الحالة", "status", PKG_STATUS), C("contract_price", "قيمة العقد", "money"), C("funded", "المدفوع", "money"),
        C("sessions_total", "الجلسات", "int"), C("sessions_used", "اتنفذ", "int"), C("sessions_left", "باقي", "int"), C("remaining_value", "قيمة الباقي", "money"),
        C("days_to_expiry", "أيام للانتهاء", "int")],
      totalKeys: { contract_price: 1, funded: 1, sessions_left: 1, remaining_value: 1 },
      totalOverride: function (d) { var t = d.totals || {}; return { contract_price: t.contract, funded: t.funded, sessions_left: t.sessions_left, remaining_value: t.remaining_value }; },
      load: function (f) { return rpc("report_deferred_revenue", { p_as_of: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "قيمة الجلسات الباقية", v: money(t.remaining_value), hero: true, sub: fmtNum(t.packages) + " باقة" },
          { l: "جلسات باقية", v: fmtNum(t.sessions_left) }, { l: "المدفوع في الباقات", v: money(t.funded) },
          { l: "تنتهي خلال 30 يوم", v: fmtNum(t.expiring_30), u: "باقة" }];
      }
    },
    no_show_by_doctor: {
      sub: "المواعيد لكل دكتور: حضر، ماجاش، اتلغى — وأكتر أسباب الإلغاء.",
      range: true,
      cols: [C("doctor", "الدكتور"), C("specialty", "التخصص"), C("booked", "المواعيد", "int"), C("attended", "حضر", "int"), C("no_show", "ماجاش", "int"),
        C("cancelled", "اتلغى", "int"), C("no_show_rate", "نسبة الغياب", "pct"), C("cancel_rate", "نسبة الإلغاء", "pct")],
      totalKeys: { booked: 1, attended: 1, no_show: 1, cancelled: 1 },
      load: function (f) { return rpc("report_no_show_by_doctor", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, b = num(t.booked), r = (d.reasons || [])[0];
        return [{ l: "ماجوش", v: fmtNum(t.no_show), hero: true, sub: b ? (100 * num(t.no_show) / b).toFixed(1) + "% من المواعيد" : "" },
          { l: "اتلغوا", v: fmtNum(t.cancelled) }, { l: "حضروا", v: fmtNum(t.attended), sub: fmtNum(b) + " موعد" },
          { l: "أكتر سبب إلغاء", v: r ? r.reason : "—", sub: r ? fmtNum(r.count) + " مرة" : "" }];
      }
    },
    slot_occupancy: {
      sub: "ساعات الدكتور المتاحة قصاد الساعات المحجوزة.",
      range: true,
      cols: [C("doctor", "الدكتور"), C("specialty", "التخصص"), C("available_hours", "ساعات متاحة", "int"), C("booked_hours", "ساعات محجوزة", "int"),
        C("appointments", "مواعيد", "int"), C("occupancy", "الإشغال", "pct")],
      totalKeys: { available_hours: 1, booked_hours: 1, appointments: 1, occupancy: 1 },
      load: function (f) { return rpc("report_slot_occupancy", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "نسبة الإشغال", v: t.occupancy == null ? "—" : fmtNum(t.occupancy) + "%", hero: true },
          { l: "ساعات متاحة", v: fmtNum(t.available_hours) }, { l: "ساعات محجوزة", v: fmtNum(t.booked_hours) }, { l: "مواعيد", v: fmtNum(t.appointments) }];
      }
    },
    claims_monthly: {
      sub: "المطالبات على كل جهة في الفترة: المقدم والمحصّل والتخفيض والمتبقي.",
      range: true,
      cols: [C("entity", "الجهة"), C("entity_kind", "النوع", "status", ENTITY_KIND), C("claims", "مطالبات", "int"), C("amount", "قيمة المطالبات", "money"),
        C("paid", "اتحصّل", "money"), C("contractual", "تخفيض تعاقدي", "money"), C("outstanding", "المتبقي", "money"),
        C("ready", "جاهزة", "int"), C("submitted", "اتقدمت", "int"), C("correction", "للتصحيح", "int"), C("settled", "اتقفلت", "int")],
      totalKeys: { claims: 1, amount: 1, paid: 1, contractual: 1, outstanding: 1, ready: 1, submitted: 1, correction: 1, settled: 1 },
      load: function (f) { return rpc("report_claims_monthly", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "قيمة المطالبات", v: money(t.amount), hero: true, sub: fmtNum(t.claims) + " مطالبة" },
          { l: "اتحصّل", v: money(t.paid) }, { l: "المتبقي على الجهات", v: money(t.outstanding) },
          { l: "مستنية تتقدم", v: fmtNum(t.ready), u: "مطالبة", sub: fmtNum(t.correction) + " راجعة للتصحيح" }];
      }
    },
    ar_aging: {
      sub: "الفلوس اللي لسه على الجهات، متقسمة حسب عمر الفاتورة.",
      range: false, dayLabel: "لحد يوم", dayDefault: "today",
      cols: [C("entity", "الجهة"), C("entity_kind", "النوع", "status", ENTITY_KIND), C("claims", "مطالبات", "int"), C("b0_30", "0–30 يوم", "money"),
        C("b31_60", "31–60 يوم", "money"), C("b61_90", "61–90 يوم", "money"), C("b90_plus", "أكتر من 90 يوم", "money"), C("total", "الإجمالي", "money"),
        C("oldest_days", "أقدم (يوم)", "int")],
      totalKeys: { claims: 1, b0_30: 1, b31_60: 1, b61_90: 1, b90_plus: 1, total: 1 },
      load: function (f) { return rpc("report_ar_aging", { p_as_of: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "إجمالي المستحق على الجهات", v: money(t.total), hero: true, sub: fmtNum(t.claims) + " مطالبة" },
          { l: "أقل من 30 يوم", v: money(t.b0_30) }, { l: "من 31 لـ 90 يوم", v: money(num(t.b31_60) + num(t.b61_90)) },
          { l: "أكتر من 90 يوم", v: money(t.b90_plus), neg: num(t.b90_plus) > 0 }];
      }
    },
    claim_adjustments: {
      sub: "المطالبات اللي اترجعت للتصحيح، والتخفيضات التعاقدية، والإعدام، والتحصيل.",
      range: true,
      cols: [C("day", "اليوم", "date"), C("entity", "الجهة"), C("kind", "النوع", "status", CLAIM_KIND), C("amount", "القيمة", "money"),
        C("claim_amount", "قيمة المطالبة", "money"), C("reason", "السبب"), C("requested_by", "طلبه"), C("reviewed_by", "راجعه"), C("status", "الحالة", "status", REQ_STATUS)],
      totalKeys: { amount: 1 },
      totalOverride: function (d) { var a = 0; (d.rows || []).forEach(function (r) { a += num(r.amount); }); return { amount: a }; },
      load: function (f) { return rpc("report_claim_adjustments", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "اترجعت للتصحيح", v: fmtNum(t.returned), u: "مطالبة", hero: true },
          { l: "تخفيض تعاقدي معتمد", v: money(t.contractual) }, { l: "إعدام معتمد", v: money(t.loss), neg: num(t.loss) > 0 },
          { l: "اتحصّل", v: money(t.collected), sub: fmtNum(t.pending) + " طلب مستني" }];
      }
    },
    entity_profitability: {
      sub: "لكل جهة: المرضى والزيارات والإيراد، وبعد التخفيض وحصة الدكتور والمستلزمات — الهامش.",
      range: true,
      sensitive: true,
      cols: [C("entity", "الجهة"), C("entity_kind", "النوع", "status", ENTITY_KIND), C("patients", "مرضى", "int"), C("visits", "زيارات", "int"), C("services", "خدمات", "int"),
        C("revenue", "الإيراد", "money"), C("contractual", "تخفيض تعاقدي", "money"), C("doctor_fees", "حصة الدكاترة", "money"),
        C("supplies_cost", "مستلزمات", "money"), C("margin", "الهامش", "diff"), C("margin_pct", "نسبة الهامش", "pct"), C("collected", "اتحصّل", "money")],
      totalKeys: { patients: 1, visits: 1, services: 1, revenue: 1, contractual: 1, doctor_fees: 1, supplies_cost: 1, margin: 1, margin_pct: 1, collected: 1 },
      load: function (f) { return rpc("report_entity_profitability", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "هامش التعاقدات", v: money(t.margin), hero: true, sub: t.margin_pct == null ? "" : fmtNum(t.margin_pct) + "% من الإيراد" },
          { l: "إيراد التعاقدات", v: money(t.revenue), sub: fmtNum(t.patients) + " مريض" }, { l: "تخفيض تعاقدي", v: money(t.contractual) },
          { l: "حصة الدكاترة", v: money(t.doctor_fees) }];
      }
    },
    branch_pnl: {
      sub: "الإيرادات وتكلفة الخدمات والمصروفات وصافي الربح، قصاد الفترة اللي قبلها بنفس الطول.",
      range: true,
      cols: [C("section", "القسم", "status", SECTION), C("group", "المجموعة"), C("account", "الحساب"), C("name", "اسم الحساب"),
        C("current", "الفترة", "money"), C("previous", "الفترة السابقة", "money")],
      totalKeys: {},
      load: function (f) {
        // owner 2027-01-01: expenses approved in one month and carried by another (mig 20270101500000); without them the report is as it was
        return Promise.all([rpc("report_branch_pnl", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }),
          Promise.resolve().then(function () { return rpc("clinic_finance_charge_month", { p_action: "report", p: { from: f.from, to: f.to, branch: f.branch || null } }); }).catch(function () { return null; })])
          .then(function (r) { if (r[0]) r[0].carried = r[1]; return r[0]; });
      },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي الربح", v: money(t.net), hero: true, neg: num(t.net) < 0, sub: "الفترة السابقة: " + money(t.net_prev) },
          { l: "الإيرادات", v: money(t.revenue), sub: "السابقة: " + money(t.revenue_prev) },
          { l: "مجمل الربح", v: money(t.gross), sub: "بعد تكلفة الخدمات " + money(t.cost) },
          { l: "المصروفات الإدارية والأخرى", v: money(num(t.gna) + num(t.other)), sub: carriedText(d.carried) }];
      },
      extraFoot: function (d) { var t = d.totals || {}; return [["إجمالي الإيرادات", t.revenue, t.revenue_prev], ["تكلفة الخدمات", t.cost, t.cost_prev], ["مجمل الربح", t.gross, t.gross_prev],
        ["مصروفات إدارية وعمومية", t.gna, t.gna_prev], ["مصروفات أخرى", t.other, t.other_prev], ["صافي الربح", t.net, t.net_prev]]; }
    },
    balance_sheet: {
      sub: "الأصول والالتزامات وحقوق الملكية لحد يوم، على مستوى الشركة.",
      range: false, dayLabel: "لحد يوم", dayDefault: "today",
      cols: [C("section", "القسم", "status", SECTION), C("group", "المجموعة"), C("account", "الحساب"), C("name", "اسم الحساب"), C("balance", "الرصيد", "money")],
      totalKeys: {},
      load: function (f) { return rpc("report_balance_sheet", { p_as_of: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "إجمالي الأصول", v: money(t.assets), hero: true }, { l: "الالتزامات", v: money(t.liabilities) },
          { l: "حقوق الملكية + أرباح الفترة", v: money(num(t.equity) + num(t.earnings)), sub: "أرباح لسه ماتقفلتش: " + money(t.earnings) },
          { l: "فرق التوازن", v: money(t.difference), neg: num(t.difference) !== 0, sub: num(t.difference) === 0 ? "الميزانية متوازنة" : "راجع القيود" }];
      },
      extraFoot: function (d) { var t = d.totals || {}; return [["إجمالي الأصول", t.assets], ["إجمالي الالتزامات", t.liabilities], ["حقوق الملكية", t.equity],
        ["أرباح الفترة (لسه ماتقفلتش)", t.earnings], ["الالتزامات وحقوق الملكية", t.liabilities_equity]]; }
    },
    gna_expenses: {
      sub: "المصروفات الإدارية والعمومية والأخرى لكل حساب، ونسبة كل واحد، والتغيّر عن الفترة اللي قبلها.",
      range: true,
      cols: [C("group", "المجموعة"), C("account", "الحساب"), C("name", "اسم الحساب"), C("current", "الفترة", "money"), C("previous", "الفترة السابقة", "money"),
        C("change", "التغيّر", "diff"), C("share", "النسبة", "pct")],
      totalKeys: { current: 1, previous: 1, change: 1 },
      load: function (f) { return rpc("report_gna_expenses", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, top = (d.rows || [])[0];
        return [{ l: "إجمالي المصروفات", v: money(t.current), hero: true, sub: "السابقة: " + money(t.previous) },
          { l: "التغيّر", v: money(t.change), neg: num(t.change) > 0 }, { l: "أكبر بند", v: top ? top.name : "—", sub: top ? money(top.current) : "" }];
      }
    },
    cash_flow: {
      sub: "الفلوس اللي دخلت وخرجت من الخزن والبنوك، متقسمة تشغيلي واستثماري وتمويلي.",
      range: true,
      cols: [C("activity", "النشاط", "status", SECTION), C("account", "الحساب المقابل"), C("name", "اسم الحساب"), C("inflow", "داخل", "money"),
        C("outflow", "خارج", "money"), C("net", "الصافي", "diff")],
      totalKeys: { inflow: 1, outflow: 1, net: 1 },
      totalOverride: function (d) { var a = { inflow: 0, outflow: 0, net: 0 }; (d.rows || []).forEach(function (r) { a.inflow += num(r.inflow); a.outflow += num(r.outflow); a.net += num(r.net); }); return a; },
      load: function (f) { return rpc("report_cash_flow", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "رصيد الخزن والبنوك آخر الفترة", v: money(t.closing), hero: true, sub: "أول الفترة: " + money(t.opening) },
          { l: "تشغيلي", v: money(t.operating), neg: num(t.operating) < 0 }, { l: "استثماري", v: money(t.investing), neg: num(t.investing) < 0 },
          { l: "تمويلي", v: money(t.financing), neg: num(t.financing) < 0 }];
      }
    },
    fixed_assets: {
      sub: "تكلفة الأصول الثابتة ومجمع الإهلاك وصافي القيمة، والإضافات والإهلاك في الفترة.",
      range: true,
      cols: [C("account", "الحساب"), C("name", "اسم الحساب"), C("opening", "أول الفترة", "money"), C("additions", "إضافات", "money"),
        C("reductions", "تخفيضات/إهلاك", "money"), C("closing", "آخر الفترة", "money")],
      totalKeys: { closing: 1 },
      totalOverride: function (d) { return { closing: (d.totals || {}).net_book_value }; },
      load: function (f) { return rpc("report_fixed_assets", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي قيمة الأصول", v: money(t.net_book_value), hero: true }, { l: "التكلفة", v: money(t.cost) },
          { l: "مجمع الإهلاك", v: money(t.accumulated) }, { l: "إهلاك الفترة", v: money(t.depreciation), sub: "إضافات: " + money(t.additions) }];
      }
    },
    tax_position: {
      sub: "كل ضريبة: اللي اتحسب واللي اتدفع والمتبقي — من غير ربط بالفواتير الإلكترونية.",
      range: true,
      cols: [C("account", "الحساب"), C("name", "اسم الحساب"), C("tax_types", "أنواع الضريبة"), C("opening", "أول الفترة", "money"),
        C("accrued", "اتحسب", "money"), C("settled", "اتدفع/اتسوّى", "money"), C("closing", "المتبقي", "money")],
      totalKeys: {},
      load: function (f) { return rpc("report_tax_position", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "صافي المستحق للضرايب", v: money(t.net_due), hero: true }, { l: "ضرايب مستحقة علينا", v: money(t.payable) },
          { l: "ضرايب لينا (قابلة للاسترداد)", v: money(t.recoverable) }, { l: "اتدفع في الفترة", v: money(t.settled), sub: "اتحسب: " + money(t.accrued) }];
      }
    },
    supplies_consumption: {
      sub: "اللي خرج من كل مخزن: داخل في خدمة، اتباع للمريض، اتصرف، أو هالك — وتكلفة كل إجراء.",
      range: true,
      cols: [C("location", "المخزن"), C("item", "الصنف"), C("category", "التصنيف"), C("unit", "الوحدة"), C("included_qty", "داخل في خدمة", "int"),
        C("sold_qty", "اتباع للمريض", "int"), C("issued_qty", "اتصرف", "int"), C("loss_qty", "هالك/جرد", "int"), C("cost", "التكلفة", "money"), C("sales", "قيمة البيع", "money")],
      totalKeys: { cost: 1, sales: 1 },
      load: function (f) { return rpc("report_supplies_consumption", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, top = (d.by_service || [])[0];
        return [{ l: "تكلفة اللي خرج", v: money(t.cost), hero: true, sub: fmtNum(t.items) + " صنف" },
          { l: "داخل في الخدمات", v: money(t.included_cost) }, { l: "هالك وفروق جرد", v: money(t.loss_cost), neg: num(t.loss_cost) > 0 },
          { l: "أكتر إجراء تكلفة", v: top ? top.service : "—", sub: top ? money(top.cost) + " — " + fmtNum(top.orders) + " مرة" : "" }];
      },
      extraHtml: function (d) {
        var rows = d.by_service || []; if (!rows.length) return "";
        return '<div class="rc-card"><div class="rc-ch"><h3>تكلفة المستلزمات لكل إجراء<small>من الخدمات المنفذة</small></h3></div><div class="rc-tw"><table><thead><tr><th>الخدمة</th><th>التخصص</th><th class="rc-n">مرات التنفيذ</th><th class="rc-n">التكلفة</th><th class="rc-n">متوسط المرة</th></tr></thead><tbody>' +
          rows.map(function (r) { return "<tr><td>" + esc(r.service) + "</td><td>" + esc(r.specialty || "—") + '</td><td class="rc-n">' + fmtNum(r.orders) + '</td><td class="rc-n">' + fmtNum(r.cost) + '</td><td class="rc-n">' + fmtNum(num(r.orders) ? num(r.cost) / num(r.orders) : 0) + "</td></tr>"; }).join("") + "</tbody></table></div></div>";
      }
    },
    medicines_consumption: {
      sub: "الأدوية من الصيدلية: اللي داخل في الخدمة (على حساب المركز) واللي المريض دفع تمنه لوحده.",
      range: true,
      cols: [C("location", "المخزن"), C("item", "الدوا"), C("unit", "الوحدة"), C("included_qty", "داخل في الخدمة", "int"), C("included_cost", "تكلفته", "money"),
        C("sold_qty", "اتباع للمريض", "int"), C("sold_cost", "تكلفة المباع", "money"), C("sales", "قيمة البيع", "money"), C("margin", "الربح", "diff"), C("wasted_qty", "هالك", "int")],
      totalKeys: { included_cost: 1, sold_cost: 1, sales: 1, margin: 1 },
      load: function (f) { return rpc("report_medicines_consumption", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "أدوية داخل الخدمات (تكلفة)", v: money(t.included_cost), hero: true }, { l: "مبيعات أدوية للمرضى", v: money(t.sales) },
          { l: "تكلفة المباع", v: money(t.sold_cost) }, { l: "ربح البيع", v: money(t.margin), neg: num(t.margin) < 0 }];
      }
    },
    stock_shortage_expiry: {
      sub: "الأصناف اللي رصيدها تحت حد الطلب، والتشغيلات اللي صلاحيتها خلصت أو هتخلص خلال 60 يوم.",
      range: false, dayLabel: "لحد يوم", dayDefault: "today",
      cols: [C("item", "الصنف"), C("category", "التصنيف"), C("unit", "الوحدة"), C("on_hand", "الرصيد", "int"), C("minimum", "حد الطلب", "int"), C("gap", "العجز", "int")],
      totalKeys: {},
      load: function (f) { return rpc("report_stock_shortage_expiry", { p_as_of: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "أصناف تحت حد الطلب", v: fmtNum(t.short_items), hero: true }, { l: "تشغيلات صلاحيتها خلصت", v: fmtNum(t.expired_lots), neg: num(t.expired_lots) > 0 },
          { l: "هتخلص خلال 60 يوم", v: fmtNum(t.expiring_lots) }];
      },
      extraHtml: function (d) {
        var rows = d.expiry || [];
        var body = rows.length ? '<div class="rc-tw"><table><thead><tr><th>الصنف</th><th>التشغيلة</th><th>المخزن</th><th class="rc-n">الكمية</th><th>تنتهي</th><th class="rc-n">أيام متبقية</th></tr></thead><tbody>' +
          rows.map(function (r) { var dl = num(r.days_left); return "<tr><td>" + esc(r.item) + "</td><td>" + esc(r.lot || "—") + "</td><td>" + esc(r.location) + '</td><td class="rc-n">' + fmtNum(r.quantity) + '</td><td class="rc-ltr">' + esc(fmtDate(r.expiry_date)) + '</td><td class="rc-n' + (dl < 30 ? " rc-negc" : "") + '">' + (dl < 0 ? "خلصت" : fmtNum(dl)) + "</td></tr>"; }).join("") + "</tbody></table></div>"
          : '<div class="rc-empty">مفيش تشغيلات قربت تخلص</div>';
        return '<div class="rc-card"><div class="rc-ch"><h3>الصلاحية<small>خلصت أو هتخلص خلال 60 يوم</small></h3></div>' + body + "</div>";
      }
    },
    nursing_variance: {
      sub: "المفروض الخدمات تستهلك كام (حسب مكونات كل خدمة) قصاد اللي اتصرف فعلاً.",
      range: true,
      cols: [C("item", "الصنف"), C("unit", "الوحدة"), C("orders", "خدمات منفذة", "int"), C("expected", "المفروض", "int"), C("in_services", "اتسجل في الخدمات", "int"),
        C("outside", "اتصرف برّه الخدمات", "int"), C("variance", "الفرق", "diff"), C("variance_value", "قيمة الفرق", "diff")],
      totalKeys: { variance_value: 1 },
      load: function (f) { return rpc("report_nursing_variance", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "قيمة الفرق", v: money(t.variance_value), hero: true, sub: "موجب = اتصرف أكتر من المفروض" },
          { l: "أصناف اتصرف منها زيادة", v: fmtNum(t.over_items) }, { l: "أصناف اتصرف منها أقل", v: fmtNum(t.under_items) }];
      }
    },
    attendance_summary: {
      sub: "لكل موظف: أيام الشيفت والحضور والغياب والتأخير والانصراف بدري والأوفر تايم والخصومات.",
      range: true,
      cols: [C("full_name", "الموظف"), C("department", "القسم"), C("scheduled_days", "أيام شيفت", "int"), C("attended_days", "حضر", "int"), C("absent_days", "غياب", "int"),
        C("late_days", "أيام تأخير", "int"), C("late_minutes", "دقايق تأخير", "int"), C("early_minutes", "انصراف بدري (دقيقة)", "int"),
        C("overtime_minutes", "أوفر تايم معتمد (دقيقة)", "int"), C("deductions", "خصومات", "money")],
      totalKeys: { scheduled_days: 1, attended_days: 1, absent_days: 1, late_days: 1, late_minutes: 1, early_minutes: 1, overtime_minutes: 1, deductions: 1 },
      load: function (f) { return rpc("report_attendance_summary", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, s = num(t.scheduled_days);
        return [{ l: "نسبة الحضور", v: s ? (100 * num(t.attended_days) / s).toFixed(1) + "%" : "—", hero: true, sub: fmtNum(t.people) + " موظف" },
          { l: "أيام غياب", v: fmtNum(t.absent_days), neg: num(t.absent_days) > 0 }, { l: "دقايق تأخير", v: fmtNum(t.late_minutes), sub: fmtNum(t.late_days) + " يوم" },
          { l: "خصومات", v: money(t.deductions) }];
      }
    },
    staff_productivity: {
      sub: "لكل موظف استقبال وكول سنتر: الحجوزات والزيارات والتحصيل ومحاولات التواصل وتحويل الليدز.",
      range: true,
      cols: [C("employee", "الموظف"), C("bookings", "حجوزات", "int"), C("bookings_attended", "منها حضر", "int"), C("visits_opened", "زيارات فتحها", "int"),
        C("payments", "عمليات تحصيل", "int"), C("collected", "حصّل", "money"), C("lead_attempts", "محاولات تواصل", "int"), C("answered_calls", "اترد عليه", "int"),
        C("leads_assigned", "ليدز عنده", "int"), C("leads_booked", "اتحجزت", "int"), C("conversion", "التحويل", "pct")],
      totalKeys: { bookings: 1, visits_opened: 1, payments: 1, collected: 1, lead_attempts: 1, leads_assigned: 1, leads_booked: 1 },
      load: function (f) { return rpc("report_staff_productivity", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, a = num(t.leads_assigned);
        return [{ l: "حجوزات", v: fmtNum(t.bookings), hero: true }, { l: "محاولات تواصل", v: fmtNum(t.lead_attempts) },
          { l: "تحويل الليدز لحجز", v: a ? (100 * num(t.leads_booked) / a).toFixed(1) + "%" : "—", sub: fmtNum(t.leads_booked) + " من " + fmtNum(a) },
          { l: "التحصيل", v: money(t.collected) }];
      }
    },
    lead_response: {
      sub: "الليد بياخد قد إيه لحد أول رد، وكام واحد اتساب من غير رد، وكام اتحول لحجز.",
      range: true,
      cols: [C("employee", "المسؤول"), C("leads", "ليدز", "int"), C("contacted", "اتكلم معاهم", "int"), C("untouched", "من غير رد", "int"),
        C("avg_first_response", "متوسط أول رد (دقيقة)", "int"), C("median_first_response", "الوسيط (دقيقة)", "int"), C("within_15", "اترد خلال 15 دقيقة", "int"),
        C("booked", "اتحجزوا", "int"), C("conversion", "التحويل", "pct")],
      totalKeys: { leads: 1, contacted: 1, untouched: 1, within_15: 1, booked: 1 },
      load: function (f) { return rpc("report_lead_response", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, n = num(t.leads);
        return [{ l: "متوسط أول رد", v: t.avg_first_response == null ? "—" : fmtNum(t.avg_first_response), u: "دقيقة", hero: true, sub: fmtNum(n) + " ليد" },
          { l: "من غير رد لحد دلوقتي", v: fmtNum(t.untouched), neg: num(t.untouched) > 0 },
          { l: "اترد خلال 15 دقيقة", v: n ? (100 * num(t.within_15) / n).toFixed(1) + "%" : "—" },
          { l: "اتحولوا لحجز", v: n ? (100 * num(t.booked) / n).toFixed(1) + "%" : "—", sub: fmtNum(t.booked) + " حجز" }];
      }
    },
    patient_sources: {
      sub: "المرضى جايين منين: المواعيد والحضور والإيراد لكل مصدر.",
      range: true,
      cols: [C("source", "المصدر", "status", SOURCE_NAMES), C("appointments", "مواعيد", "int"), C("share", "النسبة", "pct"), C("patients", "مرضى", "int"),
        C("attended", "حضروا", "int"), C("attendance_rate", "نسبة الحضور", "pct"), C("no_show", "ماجوش", "int"), C("revenue", "الإيراد", "money")],
      totalKeys: { appointments: 1, patients: 1, attended: 1, revenue: 1 },
      load: function (f) { return rpc("report_patient_sources", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, top = (d.rows || [])[0];
        return [{ l: "أكبر مصدر", v: top ? (SOURCE_NAMES[top.source] || top.source) : "—", hero: true, sub: top ? fmtNum(top.appointments) + " موعد" : "" },
          { l: "المواعيد", v: fmtNum(t.appointments) }, { l: "الإيراد", v: money(t.revenue) },
          { l: "مصدر مش معروف", v: fmtNum(t.unknown), neg: num(t.unknown) > 0, sub: "سجّل المصدر وقت الحجز" }];
      }
    },
    ad_funnel: {
      sub: "لكل حملة: الصرف ← الليدز ← الحجوزات ← الحضور ← الإيراد، وتكلفة الحجز والعائد.",
      range: true,
      cols: [C("campaign", "الحملة"), C("spend", "الصرف", "money"), C("impressions", "ظهور", "int"), C("clicks", "ضغطات", "int"), C("messages", "رسايل", "int"),
        C("leads", "ليدز", "int"), C("bookings", "حجوزات", "int"), C("attended", "حضروا", "int"), C("revenue", "الإيراد", "money"),
        C("cost_per_lead", "تكلفة الليد", "money"), C("cost_per_booking", "تكلفة الحجز", "money"), C("roas", "العائد على الصرف", "int")],
      totalKeys: { spend: 1, impressions: 1, clicks: 1, messages: 1, leads: 1, bookings: 1, attended: 1, revenue: 1, cost_per_booking: 1, roas: 1 },
      load: function (f) { return rpc("report_ad_funnel", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "تكلفة الحجز", v: t.cost_per_booking == null ? "—" : money(t.cost_per_booking), hero: true, sub: fmtNum(t.bookings) + " حجز من " + fmtNum(t.leads) + " ليد" },
          { l: "الصرف", v: money(t.spend) }, { l: "الإيراد من الحملات", v: money(t.revenue) },
          { l: "العائد على الصرف", v: t.roas == null ? "—" : fmtNum(t.roas) + "×" }];
      },
      extraHtml: function (d) {
        var t = d.totals || {}, steps = [["الصرف", money(t.spend), null], ["ليدز", fmtNum(t.leads), num(t.leads)], ["حجوزات", fmtNum(t.bookings), num(t.bookings)], ["حضروا", fmtNum(t.attended), num(t.attended)]];
        var max = Math.max(num(t.leads), 1);
        return '<div class="rc-card"><div class="rc-ch"><h3>المسار<small>من الليد للحضور</small></h3></div><div class="rc-hb">' + steps.slice(1).map(function (s, i) {
          var prev = i ? steps[i][2] : null, conv = prev ? " (" + (100 * s[2] / prev).toFixed(1) + "%)" : "";
          return '<div class="rc-r"><span>' + esc(s[0]) + '</span><div class="rc-tr"><i style="width:' + Math.max(2, s[2] / max * 100).toFixed(1) + '%"></i></div><span>' + esc(s[1] + conv) + "</span></div>";
        }).join("") + "</div></div>";
      }
    },
    targets_vs_actual: {
      sub: "التارجت اللي حطه المالك للشهر قصاد الفعلي، ونسبة التحقيق.",
      range: false, dayLabel: "الشهر", dayDefault: "today",
      cols: [C("owner", "المسؤول"), C("label", "المؤشر"), C("target", "التارجت", "money"), C("actual", "الفعلي", "money"), C("achievement", "التحقيق", "pct")],
      totalKeys: {},
      load: function (f) { return rpc("report_targets_vs_actual", { p_month: f.day || null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "متوسط التحقيق", v: t.avg_achievement == null ? "—" : fmtNum(t.avg_achievement) + "%", hero: true, sub: d.month ? "شهر " + String(d.month).slice(0, 7) : "" },
          { l: "تارجت اتحقق", v: fmtNum(t.met) + " من " + fmtNum(t.targets) }];
      }
    },
    service_margin: {
      sub: "لكل خدمة: الإيراد وبعد التخفيض التعاقدي وحصة الدكتور ونسبة الإحالة والمستلزمات — الهامش. المصروفات العامة مش موزعة هنا.",
      range: true, sensitive: true,
      cols: [C("service", "الخدمة"), C("specialty", "التخصص"), C("orders", "مرات التنفيذ", "int"), C("revenue", "الإيراد", "money"), C("contractual", "تخفيض تعاقدي", "money"),
        C("doctor_fees", "حصة الدكتور", "money"), C("referral_fees", "نسبة الإحالة", "money"), C("supplies", "مستلزمات", "money"), C("margin", "الهامش", "diff"),
        C("margin_pct", "نسبة الهامش", "pct"), C("margin_per_order", "هامش المرة", "diff")],
      totalKeys: { orders: 1, revenue: 1, contractual: 1, doctor_fees: 1, referral_fees: 1, supplies: 1, margin: 1, margin_pct: 1 },
      load: function (f) { return rpc("report_service_margin", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "هامش الخدمات", v: money(t.margin), hero: true, sub: t.margin_pct == null ? "" : fmtNum(t.margin_pct) + "% من الإيراد" },
          { l: "الإيراد", v: money(t.revenue), sub: fmtNum(t.orders) + " خدمة" }, { l: "حصص الدكاترة والإحالة", v: money(num(t.doctor_fees) + num(t.referral_fees)) },
          { l: "خدمات هامشها سالب", v: fmtNum(t.negative_services), neg: num(t.negative_services) > 0 }];
      },
      notice: function (d) { var t = d.totals || {}; return num(t.orders) && !num(t.supplies) ? "تكلفة المستلزمات لسه مش بتتسجل على الخدمات، فالهامش هنا قبل المستلزمات." : ""; }
    },
    service_profit: {
      sub: "لكل خدمة: الإيراد، والمستلزمات اللي داخلة في سعرها اتكلفت كام فعلاً (من «استهلاك أمس»)، والمفروض حسب التسعير، والهامش قبل وبعد أتعاب الدكتور.",
      range: true, sensitive: true,
      cols: [C("service", "الخدمة"), C("specialty", "القسم"), C("orders", "عدد المرات", "int"), C("revenue", "الإيراد", "money"), C("supplies", "مستلزمات فعلي", "money"),
        C("per_visit", "للزيارة", "money"), C("bom_per_visit", "المفروض للزيارة", "money"), C("margin", "بعد المستلزمات", "diff"), C("margin_pct", "%", "pct"),
        C("doctor_fees", "أتعاب الدكتور", "money"), C("net_margin", "بعد أتعاب الدكتور", "diff"), C("net_margin_pct", "% بعد الأتعاب", "pct"),
        /* «🏠 مواصلات زيارة منزلية» (mig 20261215900000): the drawer transport linked to the visit, split over its executed services */
        C("transport", "مواصلات منزلية", "money"), C("net_after_transport", "بعد المواصلات", "diff"),
        C("status", "الحالة", "status", { below: "السعر أقل من المستلزمات", missing: "ناقص استهلاك", ok: "تمام", no_supplies: "مالهاش مستلزمات" })],
      totalKeys: { orders: 1, revenue: 1, supplies: 1, margin: 1, margin_pct: 1, doctor_fees: 1, net_margin: 1, net_margin_pct: 1, transport: 1, net_after_transport: 1 },
      load: function (f) { return rpc("report_service_profit", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "الهامش بعد المستلزمات", v: money(t.margin), hero: true, sub: (t.margin_pct == null ? "" : fmtNum(t.margin_pct) + "% — ") + "بعد أتعاب الدكتور " + money(t.net_margin) },
          { l: "الإيراد", v: money(t.revenue), sub: fmtNum(t.orders) + " خدمة — مستلزمات " + money(t.supplies) },
          { l: "خدمات سعرها أقل من مستلزماتها", v: fmtNum(t.below), neg: num(t.below) > 0 },
          { l: "زيارات من غير استهلاك متسجل", v: fmtNum(t.missing), neg: num(t.missing) > 0 }];
      },
      notice: function (d) {
        var n = [], f = state.f;
        if (f && f.from && d.costs_from && String(f.from) < String(d.costs_from)) n.push("تكلفة المستلزمات بتبدأ من " + String(d.costs_from).split("-").reverse().join("-") + " (بداية رصيد المخزن) — اللي قبلها هيبان من غير مستلزمات.");
        if (num((d.totals || {}).missing)) n.push("«ناقص استهلاك» = زيارة اتعملت ومافيش استهلاك متسجل عليها في «استهلاك أمس»، فالهامش بتاعها أعلى من الحقيقة لحد ما يتسجل.");
        return n.join(" ");
      },
      extraHtml: function (d) {
        var sold = d.sold || [], items = d.items || {}, names = { medicines: "أدوية", nursing: "مستلزمات تمريض بتتحاسب" }, h = "";
        if (sold.length) h += '<div class="rc-card"><div class="rc-ch"><h3>المستلزمات اللي بتتباع للمريض<small>الأدوية وباقي مستلزمات التمريض — بتتحاسب لوحدها</small></h3></div><div class="rc-tw"><table><thead><tr><th>الصنف</th><th class="rc-n">الكمية</th><th class="rc-n">اتباعت بـ</th><th class="rc-n">التكلفة</th><th class="rc-n">الربح</th><th class="rc-n">%</th></tr></thead><tbody>' +
          sold.map(function (r) { return "<tr><td>" + esc(names[r.kind] || r.kind) + '</td><td class="rc-n">' + fmtNum(r.qty) + '</td><td class="rc-n">' + fmtNum(r.sale) + '</td><td class="rc-n">' + fmtNum(r.cost) + '</td><td class="rc-n' + (num(r.profit) < 0 ? " rc-negc" : "") + '">' + fmtNum(r.profit) + '</td><td class="rc-n">' + (r.pct == null ? "—" : fmtNum(r.pct) + "%") + "</td></tr>"; }).join("") + "</tbody></table></div></div>";
        var keys = Object.keys(items);
        if (keys.length) h += '<div class="rc-card"><div class="rc-ch"><h3>المستلزمات اللي اتصرفت على كل خدمة<small>دوس على الخدمة يفتح أصنافها</small></h3></div>' +
          keys.map(function (k) { var rows = items[k] || []; return '<details class="rc-svc"><summary>' + esc(k) + " — " + fmtNum(rows.reduce(function (a, r) { return a + num(r.cost); }, 0)) + "</summary><table><tbody>" +
            rows.map(function (r) { return "<tr><td>" + esc(r.item) + '</td><td class="rc-n">' + fmtNum(r.qty) + " " + esc(r.unit || "") + '</td><td class="rc-n">' + fmtNum(r.cost) + "</td></tr>"; }).join("") + "</tbody></table></details>"; }).join("") + "</div>";
        return h;
      }
    },
    device_roi: {
      sub: "لكل جهاز: عدد مرات الاستخدام والساعات والعداد، والإيراد اللي جابه بعد التكاليف المباشرة.",
      range: true, sensitive: true,
      cols: [C("code", "الكود"), C("device", "الجهاز"), C("uses", "مرات الاستخدام", "int"), C("uses_per_day", "في اليوم", "int"), C("hours", "ساعات", "int"),
        C("meter", "العداد (طلقات/ساعات)", "int"), C("revenue", "الإيراد", "money"), C("direct_costs", "تكاليف مباشرة", "money"), C("contribution", "المساهمة", "diff")],
      totalKeys: { uses: 1, hours: 1, revenue: 1, direct_costs: 1, contribution: 1 },
      load: function (f) { return rpc("report_device_roi", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "مساهمة الأجهزة", v: money(t.contribution), hero: true, sub: fmtNum(t.devices) + " جهاز" }, { l: "مرات الاستخدام", v: fmtNum(t.uses) },
          { l: "إيراد الأجهزة", v: money(t.revenue) }, { l: "أجهزة ماشتغلتش", v: fmtNum(t.idle_devices), neg: num(t.idle_devices) > 0 }];
      },
      notice: function (d) {
        var t = d.totals || {}, n = [];
        if (!num(t.uses)) n.push("استخدام الأجهزة لسه مش بيتسجل من الاستقبال، فالأرقام صفر لحد ما يبدأ التسجيل.");
        if ((d.rows || []).some(function (r) { return !r.asset_linked; })) n.push("الأجهزة مش مربوطة بسجل الأصول، فالعائد على تكلفة الجهاز مش محسوب — المساهمة بس.");
        return n.join(" ");
      }
    },
    referral_efficiency: {
      sub: "كل دكتور حوّل كام مريض لأشعة أو معمل أو إجراء جوه المركز، اتنفذ منهم كام، والإيراد ونسبة الإحالة.",
      range: true, sensitive: true,
      cols: [C("doctor", "الدكتور المحوِّل"), C("specialties", "اتحولوا لـ"), C("referred", "تحويلات", "int"), C("patients", "مرضى", "int"), C("executed", "اتنفذ", "int"),
        C("cancelled", "اتلغى", "int"), C("conversion", "نسبة التنفيذ", "pct"), C("revenue", "الإيراد", "money"), C("referral_fees", "نسبة الإحالة", "money"), C("self_referrals", "لنفسه", "int")],
      totalKeys: { referred: 1, executed: 1, cancelled: 1, revenue: 1, referral_fees: 1, self_referrals: 1 },
      load: function (f) { return rpc("report_referral_efficiency", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {}, r = num(t.referred);
        return [{ l: "إيراد التحويلات", v: money(t.revenue), hero: true, sub: fmtNum(r) + " تحويل" },
          { l: "نسبة التنفيذ", v: r ? (100 * num(t.executed) / r).toFixed(1) + "%" : "—" }, { l: "نسب الإحالة", v: money(t.referral_fees) },
          { l: "تحويلات فيها مشكلة", v: fmtNum(d.open_issues), neg: num(d.open_issues) > 0 }];
      },
      notice: function (d) { return num(d.open_issues) ? "فيه " + fmtNum(d.open_issues) + " تحويل نسبة إحالته ماتسجلتش (الدكتور مش متسجل أو الفاتورة ناقصة) — راجعها مع الحسابات." : ""; }
    },
    waiting_time: {
      sub: "من وصول المريض لحد ما أول خدمة تخلص، لكل دكتور — ومين اتأخر عن ميعاده.",
      range: true,
      cols: [C("doctor", "الدكتور"), C("specialty", "التخصص"), C("visits", "زيارات", "int"), C("avg_wait", "متوسط الانتظار (دقيقة)", "int"), C("median_wait", "الوسيط (دقيقة)", "int"),
        C("over_30", "أكتر من 30 دقيقة", "int"), C("over_60", "أكتر من ساعة", "int"), C("avg_patient_late", "تأخير المريض (دقيقة)", "int"), C("not_finished", "مخلصتش", "int")],
      totalKeys: { visits: 1, over_30: 1, over_60: 1, not_finished: 1 },
      load: function (f) { return rpc("report_waiting_time", { p_from: f.from, p_to: f.to, p_branch: f.branch || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "متوسط الانتظار", v: t.avg_wait == null ? "—" : fmtNum(t.avg_wait), u: "دقيقة", hero: true, sub: fmtNum(t.visits) + " زيارة" },
          { l: "استنوا أكتر من 30 دقيقة", v: fmtNum(t.over_30), neg: num(t.over_30) > 0 }, { l: "أكتر من ساعة", v: fmtNum(t.over_60), neg: num(t.over_60) > 0 },
          { l: "زيارات مخلصتش", v: fmtNum(t.not_finished) }];
      },
      notice: function (d) { return "الانتظار محسوب من تسجيل الوصول (أو فتح الزيارة) لحد ما أول خدمة تتقفل. لو الخدمة مش بتتقفل في وقتها الأرقام هتطلع أكبر من الحقيقة."; }
    },
    doctor_day: {
      sub: "حالاتك المحجوزة اليوم ووضع كل حالة دلوقتي: مين وصل ومستني، ومين جوه، ومين خلص. من غير أي مبالغ.",
      range: false, dayLabel: "اليوم", dayDefault: "today", doctorDay: true,
      cols: [C("time", "الميعاد"), C("patient", "المريض"), C("state", "الحالة", "status", DAY_STATE), C("service", "الخدمة"), C("file_no", "رقم الملف"),
        C("arrived", "وصل الساعة"), C("wait_min", "مستني من (دقيقة)")],
      totalKeys: {},
      load: function (f) { return rpc("report_doctor_day", { p_day: f.day || null, p_doctor_key: f.dockey || null }); },
      tiles: function (d) {
        var t = d.totals || {};
        return [{ l: "حالات اليوم", v: fmtNum(t.patients), hero: true, sub: fmtNum(t.booked) + " لسه ماوصلوش" },
          { l: "وصلوا ومستنيين", v: fmtNum(t.waiting), neg: num(t.waiting) > 0 }, { l: "جوه الكشف", v: fmtNum(t.in_visit) },
          { l: "خلصوا", v: fmtNum(t.done) }, { l: "ماجوش", v: fmtNum(t.no_show) }];
      },
      notice: function (d) {
        if (d.mode === "doctor" && !d.linked) return "حسابك لسه مش متربط باسمك كدكتور في الاستقبال. كلّم الإدارة تربطه من «الموارد البشرية» (كود الدكتور)، وبعدها هتلاقي حالاتك هنا.";
        if (d.mode === "preview") return "إنت شايف الشاشة زي ما الدكتور بيشوفها. الدكتور نفسه بيشوف حالاته هو بس، لليوم بس.";
        return "";
      }
    },
    daily_flash: {
      sub: "ملخص يوم واحد: إيراد، تحصيل، مواعيد، ليدز، وتنبيهات.",
      range: false,
      cols: [C("l", "البند"), C("v", "القيمة")],
      load: function (f) { return rpc("report_daily_flash", { p_day: f.day && f.day !== yesterday() ? f.day : null, p_branch: f.branch || null }); },
      tiles: function (d) {
        var u = d.unbilled || {};
        return [{ l: "إيراد اليوم", v: money(d.revenue), hero: true, spark: (d.revenue_week || []).map(function (x) { return num(x.net); }), sub: d.day ? fmtDate(d.day) : "" },
          { l: "التحصيل", v: money(d.collections) }, { l: "الزيارات", v: fmtNum(d.visits), sub: fmtNum(d.appointments) + " موعد" },
          { l: "فرق الخزنة", v: money(d.cash_difference), neg: num(d.cash_difference) < 0 }];
      },
      flatten: function (d) {
        var u = d.unbilled || {};
        return [["إيراد اليوم", money(d.revenue)], ["التحصيل", money(d.collections)], ["الزيارات", fmtNum(d.visits)], ["المواعيد", fmtNum(d.appointments)],
          ["لم يحضر", fmtNum(d.no_show)], ["ملغي", fmtNum(d.cancelled)], ["ليدز جديدة", fmtNum(d.leads_new)], ["ليدز اتحجزت", fmtNum(d.leads_booked)],
          ["أصناف مخزن قليلة", fmtNum(d.low_stock)], ["خدمات غير مفوترة", fmtNum(u.count) + " — " + money(u.value)], ["فرق الخزنة", money(d.cash_difference)]];
      }
    }
  };

  // ── الجدول (نموذج واحد للعرض والتصدير) ──────────────────────────────────────────────────────────
  function cellText(col, row) {
    var v = row[col.k];
    switch (col.t) {
      case "money": return fmtNum(v);
      case "diff": return fmtNum(v);
      case "int": return fmtNum(v);
      case "dt": return fmtDT(v);
      case "date": return fmtDate(v);
      case "status": return (col.map || SHIFT_STATUS)[v] || (v == null ? "—" : String(v));
      case "pct": return v == null ? "—" : fmtNum(v) + "%";
      default: return v == null || v === "" ? "—" : String(v);
    }
  }
  /* owner 2026-11-28 «سعر التكلفة يظهر فقط للمحاسب والمدير المالي، المالك، السوبر ادمن» (20261128140000): the supplies / medicines /
     nursing-variance reports come WITHOUT cost for anyone else (can_see_cost:false) → those columns, tiles and the per-service cost table go. */
  var COST_KEYS = { cost: 1, included_cost: 1, sold_cost: 1, margin: 1, variance_value: 1, loss_cost: 1 };
  var COST_TILES = { "تكلفة اللي خرج": 1, "داخل في الخدمات": 1, "هالك وفروق جرد": 1, "أكتر إجراء تكلفة": 1, "أدوية داخل الخدمات (تكلفة)": 1, "تكلفة المباع": 1, "ربح البيع": 1, "قيمة الفرق": 1 };
  function noCost(d) { return !!(d && d.can_see_cost === false); }
  function buildTable(code, d) {
    var def = DEFS[code], cols = noCost(d) ? def.cols.filter(function (c) { return !COST_KEYS[c.k]; }) : def.cols, head = cols.map(function (c) { return c.l; }), rows, foot = null;
    if (code === "daily_flash") {
      rows = def.flatten(d);
      return { head: head, rows: rows, foot: null, cols: cols, raw: rows.length };
    }
    var data = d.rows || [];
    rows = data.map(function (r) { return cols.map(function (c) { return cellText(c, r); }); });
    var tot = def.totalOverride ? def.totalOverride(d) : (d.totals || {});
    var summary = def.extraFoot ? def.extraFoot(d).map(function (x) {
      var vals = x.slice(1), row = cols.map(function () { return ""; });
      row[0] = x[0]; vals.forEach(function (v, k) { row[cols.length - vals.length + k] = fmtNum(v); }); return row;
    }) : null;
    foot = cols.map(function (c, i) { return i === 0 ? "الإجمالي" : def.totalKeys[c.k] && tot[c.k] != null ? (fmtNum(tot[c.k]) + (c.t === "pct" ? "%" : "")) : ""; });
    if (summary || !Object.keys(def.totalKeys || {}).length) foot = null;
    return { head: head, rows: rows, foot: data.length ? foot : null, summary: data.length ? summary : null, cols: cols, raw: data.length, data: data, totals: tot };
  }
  function csvCell(v) { var s = String(v == null ? "" : v); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; }
  function buildCsv(t) {
    var lines = [t.head.map(csvCell).join(",")];
    t.rows.forEach(function (r) { lines.push(r.map(function (v) { return csvCell(String(v).replace(/,/g, "")); }).join(",")); });
    if (t.foot) lines.push(t.foot.map(function (v) { return csvCell(String(v).replace(/,/g, "")); }).join(","));
    (t.summary || []).forEach(function (r) { lines.push(r.map(function (v) { return csvCell(String(v).replace(/,/g, "")); }).join(",")); });
    return "﻿" + lines.join("\r\n");
  }
  function download(name, text) {
    var blob = new Blob([text], { type: "text/csv;charset=utf-8" }), a = document.createElement("a");
    a.href = URL.createObjectURL(blob); a.download = name; document.body.appendChild(a); a.click();
    setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
  }

  // ── HTML ──────────────────────────────────────────────────────────────────────────────────────
  function header(crumb, title, sub) {
    return '<div class="rc-ph"><div class="rc-crumb">' + esc(crumb) + '</div><h1>' + esc(title) + '</h1>' + (sub ? '<p>' + esc(sub) + '</p>' : '') + '</div>';
  }
  var ICON = { lock: '<svg class="rc-ic" viewBox="0 0 24 24"><rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/></svg>',
    chev: '<svg class="rc-ic" viewBox="0 0 24 24"><path d="M15 6l-6 6 6 6"/></svg>',
    bars: '<svg class="rc-ic" viewBox="0 0 24 24"><path d="M5 20V10M12 20V4M19 20v-7"/></svg>' };

  function homeHtml() {
    var cat = state.catalog, html = header("التقارير", "التقارير", "تقارير قراءة فقط — مبنية على اللي حصل فعلاً في الاستقبال والحسابات.");
    AREAS.forEach(function (a) {
      var list = (cat.reports || []).filter(function (r) { return r.area === a[0]; });
      if (!list.length) return;
      html += '<div class="rc-gh"><h2>' + a[1] + '</h2><span>' + list.length + '</span></div><div class="rc-grid">';
      list.forEach(function (r) {
        var d = DEFS[r.code] || {};
        var inner = '<div class="rc-card-ic">' + ICON.bars + '</div><div class="rc-card-t"><b>' + esc(r.title) + '</b><span>' + esc(d.sub || "") + '</span></div>' +
          (r.allowed ? ICON.chev : '<span class="rc-chips-col"><span class="rc-chip rc-lock">' + ICON.lock + 'مقفول عليك</span>' + (r.sensitive ? '<span class="rc-chip rc-warn">حساس</span>' : "") + "</span>");
        html += r.allowed ? '<button type="button" class="rc-card rc-open" data-code="' + esc(r.code) + '">' + inner + '</button>'
          : '<div class="rc-card rc-locked" aria-disabled="true">' + inner + '</div>';
      });
      html += '</div>';
    });
    if (!(cat.reports || []).length) html += '<div class="rc-empty">مفيش تقارير متاحة</div>';
    return html;
  }

  // A person locked to branches (report_catalog → branch_locked, the server's decision) has no «كل الفروع»: one branch = its name, several = only theirs.
  function branchField(cat, value, attr, allLabel) {
    var list = cat.branches || [], locked = cat.branch_locked === true;
    if (locked && list.length < 2) return '<div class="rc-f" data-branch-fixed><span>الفرع</span><b>' + esc(list.length ? list[0].name : "—") + "</b></div>";
    return '<label class="rc-f"><span>الفرع</span><select ' + attr + '="branch">' + (locked ? "" : '<option value="">' + esc(allLabel) + "</option>") +
      list.map(function (b) { return '<option value="' + esc(b.id) + '"' + (value === b.id ? " selected" : "") + ">" + esc(b.name) + "</option>"; }).join("") + "</select></label>";
  }
  function branchValue(cat, value) {
    if (cat.branch_locked !== true) return value || "";
    var list = cat.branches || [], has = function (id) { return list.some(function (b) { return b.id === id; }); };
    return has(value) ? value : has(cat.branch_id) ? cat.branch_id : (list[0] || {}).id || "";
  }
  function filterHtml(code) {
    var def = DEFS[code], f = state.f, h = '<div class="rc-card rc-filters">';
    if (def.doctorDay) {
      var dd = state.data || {};
      if (dd.mode !== "preview") return h + '<div class="rc-f"><span>اليوم</span><b>' + esc(f.day) + "</b></div></div>";
      h += '<label class="rc-f"><span>اليوم</span><input type="date" data-f="day" value="' + esc(f.day) + '"></label>';
      h += '<label class="rc-f"><span>الدكتور</span><select data-f="dockey"><option value="">اختار دكتور</option>' + (((dd.options || {}).doctors) || []).map(function (x) { return '<option value="' + esc(x.key) + '"' + (f.dockey === x.key ? " selected" : "") + ">" + esc(x.name) + "</option>"; }).join("") + "</select></label>";
      return h + "</div>";
    }
    if (def.range) {
      h += '<label class="rc-f"><span>من</span><input type="date" data-f="from" value="' + esc(f.from) + '"></label><label class="rc-f"><span>إلى</span><input type="date" data-f="to" value="' + esc(f.to) + '"></label>';
    } else {
      h += '<label class="rc-f"><span>' + esc(def.dayLabel || "اليوم") + '</span><input type="date" data-f="day" value="' + esc(f.day) + '"></label>';
    }
    h += branchField(state.catalog, f.branch, "data-f", "كل الفروع");
    var o = (state.data && state.data.options) || {};
    // owner 2026-12-17 «بيان الحالات» (20261217100000): a report from the sections plugin adds its own filters (department / doctor / employee …)
    if (def.extraFilters) h += def.extraFilters(f, o, esc);
    if (code === "revenue_by_doctor") {
      h += '<label class="rc-f"><span>التخصص</span><select data-f="specialty"><option value="">كل التخصصات</option>' + (o.specialties || []).map(function (s) { return '<option' + (f.specialty === s ? " selected" : "") + ">" + esc(s) + "</option>"; }).join("") + '</select></label>';
      h += '<label class="rc-f"><span>الدكتور</span><select data-f="provider"><option value="">كل الدكاترة</option>' + (o.doctors || []).map(function (x) { return '<option value="' + esc(x.id) + '"' + (f.provider === x.id ? " selected" : "") + ">" + esc(x.name) + "</option>"; }).join("") + '</select></label>';
      h += '<label class="rc-f"><span>الدفع</span><select data-f="payer"><option value="">الكل</option><option value="cash"' + (f.payer === "cash" ? " selected" : "") + '>كاش</option><option value="insurance"' + (f.payer === "insurance" ? " selected" : "") + '>تأمين</option></select></label>';
    }
    return h + "</div>";
  }

  function spark(vals) {
    if (!vals || vals.length < 2) return "";
    var w = 120, h = 28, max = Math.max.apply(null, vals), min = Math.min.apply(null, vals), span = max - min || 1;
    var pts = vals.map(function (v, i) { return [(i * (w - 8) / (vals.length - 1)) + 4, h - 4 - ((v - min) / span) * (h - 8)]; });
    var last = pts[pts.length - 1];
    return '<svg viewBox="0 0 ' + w + " " + h + '" preserveAspectRatio="none" aria-hidden="true"><polyline fill="none" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" points="' +
      pts.map(function (p) { return p[0].toFixed(1) + "," + p[1].toFixed(1); }).join(" ") + '"/><circle cx="' + last[0].toFixed(1) + '" cy="' + last[1].toFixed(1) + '" r="3.5"/></svg>';
  }
  function carriedText(c) {
    var M = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"];
    var say = function (list, before) { return (list || []).map(function (x) { return money(x.amount) + " " + before + " " + M[+String(x.month).slice(5, 7) - 1] + " " + String(x.month).slice(0, 4); }); };
    if (!c) return "";
    var a = say(c["in"], "اتوافق عليها في"), b = say(c.out, "محسوبة على");
    return (a.length ? "منها " + a.join("، و") + "." : "") + (a.length && b.length ? " " : "") + (b.length ? (a.length ? "و" : "") + "مش منها " + b.join("، و") + "." : "");
  }
  function tilesHtml(tiles) {
    return '<div class="rc-tiles">' + tiles.map(function (t) {
      return '<div class="rc-card rc-tile' + (t.hero ? " rc-hero" : "") + (t.neg ? " rc-neg" : "") + '"><div class="rc-l">' + esc(t.l) + '</div><div class="rc-v">' + esc(t.v) + (t.u ? "<small>" + esc(t.u) + "</small>" : "") + '</div>' +
        (t.sub ? '<div class="rc-sub">' + esc(t.sub) + "</div>" : "") + (t.spark ? '<div class="rc-sp">' + spark(t.spark) + "</div>" : "") + "</div>";
    }).join("") + "</div>";
  }
  function chartHtml(d) {
    var rows = (d.by_specialty || []).filter(function (r) { return num(r.net) > 0; });
    if (!rows.length) return "";
    var max = Math.max.apply(null, rows.map(function (r) { return num(r.net); }));
    return '<div class="rc-card"><div class="rc-ch"><h3>الصافي حسب التخصص<small>بالجنيه</small></h3></div><div class="rc-hb">' + rows.map(function (r) {
      return '<div class="rc-r"><span>' + esc(r.specialty || "—") + '</span><div class="rc-tr"><i style="width:' + Math.max(2, num(r.net) / max * 100).toFixed(1) + '%"></i></div><span>' + fmtNum(r.net) + "</span></div>";
    }).join("") + "</div></div>";
  }
  function noticesHtml(d) {
    var n = [];
    if (num(d.unposted) > 0) n.push("فيه " + fmtNum(d.unposted) + " قيد في الاستقبال لسه ماتنقلش لدفتر الحسابات (غير مُرحّل) — الأرقام ناقصاه، بلّغ الحسابات.");
    if (state.catalog.branch_locked !== true && d.unallocated && (num(d.unallocated.revenue) || num(d.unallocated.expense)))
      n.push("قيود عامة مش متوزعة على فرع ومش داخلة في الأرقام دي: إيرادات " + money(d.unallocated.revenue) + " ومصروفات " + money(d.unallocated.expense) + ". اختار «كل الفروع» علشان تشوفها.");
    if (num(d.stock_unposted) > 0) n.push("فيه " + fmtNum(d.stock_unposted) + " حركة مخزن في الاستقبال ماتنقلتش لدفتر المخزن — الأرصدة والاستهلاك ناقصينها، بلّغ أمين المخزن.");
    var dn = DEFS[state.code] && DEFS[state.code].notice ? DEFS[state.code].notice(d) : ""; if (dn) n.push(dn);
    if (d.scope === "company" && state.f.branch) n.push("التقرير ده على مستوى الشركة كلها، والفرع مش بيغيّر أرقامه.");
    return n.map(function (x) { return '<div class="rc-error rc-notice" role="note">' + esc(x) + "</div>"; }).join("");
  }
  function tableHtml(code, t) {
    var cols = t.cols, h = '<div class="rc-tw"><table><thead><tr>' + cols.map(function (c) { return '<th class="' + (c.t === "money" || c.t === "diff" || c.t === "int" ? "rc-n" : "") + '">' + esc(c.l) + "</th>"; }).join("") + "</tr></thead><tbody>";
    if (code === "daily_flash") {
      t.rows.forEach(function (r) { h += "<tr><td>" + esc(r[0]) + '</td><td class="rc-n">' + esc(r[1]) + "</td></tr>"; });
    } else {
      (t.data || []).forEach(function (r, i) {
        var click = code === "doctor_dues" && r.provider_id ? ' class="rc-click" data-prov="' + esc(r.provider_id) + '"' : "";
        h += "<tr" + click + ">" + cols.map(function (c, j) {
          var v = t.rows[i][j], cls = c.t === "money" || c.t === "diff" || c.t === "int" ? "rc-n" : "";
          if (c.t === "diff" && num(r[c.k]) < 0) cls += " rc-negc";
          if (c.t === "dt" || c.t === "date") cls += " rc-ltr";
          return '<td class="' + cls + '">' + esc(v) + "</td>";
        }).join("") + "</tr>";
      });
    }
    h += "</tbody>";
    if (t.summary) h += "<tfoot>" + t.summary.map(function (r) { return "<tr>" + r.map(function (v, j) { return '<td class="' + (j ? "rc-n" : "") + '">' + esc(v) + "</td>"; }).join("") + "</tr>"; }).join("") + "</tfoot>";
    if (t.foot) h += "<tfoot><tr>" + t.foot.map(function (v, j) { var c = cols[j]; return '<td class="' + (c.t === "money" || c.t === "diff" || c.t === "int" ? "rc-n" : "") + (c.t === "diff" && num(t.totals[c.k]) < 0 ? " rc-negc" : "") + '">' + esc(v) + "</td>"; }).join("") + "</tr></tfoot>";
    return h + "</table></div>";
  }
  function linesHtml(d) {
    var lines = d.lines || [];
    if (!lines.length) return "";
    return '<div class="rc-card"><div class="rc-ch"><h3>كشف حساب الدكتور<small>' + esc(state.provName || "") + '</small></h3><div class="rc-acts"><button type="button" class="rc-btn rc-sec" data-act="clear-prov">رجوع لكل الدكاترة</button></div></div><div class="rc-tw"><table><thead><tr><th>اليوم</th><th>النوع</th><th>البيان</th><th>الخدمة</th><th class="rc-n">صافي الإيراد</th><th class="rc-n">دائن</th><th class="rc-n">مدين</th></tr></thead><tbody>' +
      lines.map(function (l) { return "<tr><td>" + esc(fmtDate(l.day)) + "</td><td>" + esc(SOURCE_LABELS[l.source] || l.source || "—") + "</td><td>" + esc(l.description || "—") + "</td><td>" + esc(l.service || "—") + '</td><td class="rc-n">' + fmtNum(l.net_revenue) + '</td><td class="rc-n">' + fmtNum(l.credit) + '</td><td class="rc-n">' + fmtNum(l.debit) + "</td></tr>"; }).join("") + "</tbody></table></div></div>";
  }

  function bd(d) { return '<bdi dir="ltr">' + esc(fmtDate(d)) + "</bdi>"; }
  function periodText(code) { var f = state.f; return DEFS[code].range ? bd(f.from) + " ← " + bd(f.to) : bd(f.day); }
  function branchName(id) {
    var b = (state.catalog.branches || []).filter(function (x) { return x.id === (id === undefined ? state.f.branch : id); })[0];
    return b ? b.name : "كل الفروع";
  }
  function reportHtml(code) {
    var def = DEFS[code], meta = (state.catalog.reports || []).filter(function (r) { return r.code === code; })[0] || { title: code };
    var h = '<button type="button" class="rc-back" data-act="home">' + ICON.chev + (state.back ? "رجوع" : "كل التقارير") + '</button>' +
      header("التقارير", meta.title, def.sub) + (def.sensitive ? '<div class="rc-badge">للإدارة والمدير المالي فقط</div>' : "") + filterHtml(code);
    h += '<div id="rc-body">' + bodyHtml(code) + "</div>";
    return h;
  }
  function bodyHtml(code) {
    var def = DEFS[code], meta = (state.catalog.reports || []).filter(function (r) { return r.code === code; })[0] || { title: code };
    if (state.loading) return '<div class="rc-empty">بيحمّل…</div>';
    if (state.error) return '<div class="rc-error" role="alert">' + esc(state.error) + "</div>";
    var d = state.data;
    if (!d) return "";
    var t = state.table = buildTable(code, d), h = '<div class="rc-printable"><div class="rc-print-head"><b>' + esc(meta.title) + "</b><span>الفرع: " + esc(branchName()) + " — الفترة: " + periodText(code) + "</span></div>";
    h += noticesHtml(d);
    h += tilesHtml(noCost(d) ? def.tiles(d).filter(function (x) { return !COST_TILES[x.l]; }) : def.tiles(d));
    if (code === "revenue_by_doctor") h += chartHtml(d);
    if (code === "doctor_dues") h += linesHtml(d);
    var empty = code !== "daily_flash" && !t.raw;
    h += '<div class="rc-card"><div class="rc-ch"><h3>التفاصيل<small>' + esc(branchName()) + " — " + periodText(code) + '</small></h3><div class="rc-acts no-print"><button type="button" class="rc-btn rc-sec" data-act="csv">تصدير Excel</button><button type="button" class="rc-btn rc-sec" data-act="pdf">PDF</button></div></div>';
    h += empty ? '<div class="rc-empty">' + EMPTY + "</div>" : tableHtml(code, t);
    if (code === "doctor_dues" && !empty) h += '<p class="rc-hint no-print">دوس على اسم دكتور علشان تشوف كشف حسابه.</p>';
    h += "</div>";
    if (def.extraHtml && !(noCost(d) && code === "supplies_consumption")) h += def.extraHtml(d);
    return h + "</div>";
  }

  // ── تحميل وربط ─────────────────────────────────────────────────────────────────────────────────
  function paintBody(root, code) {
    var host = q(root, "#rc-body"); if (!host) return;
    host.innerHTML = bodyHtml(code);
    // owner 2026-11-23 (20261122390000): «عمليات تحصيل» counts receipts — say how many covered more than one visit
    if (code === "staff_productivity" && state.data && window.SSMPDMultiPay) { var tl = q(host, ".rc-tiles") || q(host, ".rc-card"); if (tl) window.SSMPDMultiPay.explain(tl, { from: state.f.from, to: state.f.to }); }
    // الفلاتر المعتمدة على بيانات التقرير (تخصصات/دكاترة) بتتحدّث بعد أول تحميل
    var o = (state.data && state.data.options) || {};
    if ((code === "revenue_by_doctor" || DEFS[code].doctorDay || DEFS[code].extraFilters) && state.data && !state.optsPainted) {
      state.optsPainted = true; var fcard = q(root, ".rc-filters"); if (fcard) { fcard.outerHTML = filterHtml(code); bindFilters(root, code); }
    }
    if (code === "doctor_dues" && o.doctors && state.f.provider) { var m = o.doctors.filter(function (x) { return x.id === state.f.provider; })[0]; state.provName = m ? m.name : state.provName; }
  }
  function bindFilters(root, code) {
    qa(root, "[data-f]").forEach(function (el) {
      el.onchange = function () { state.f[el.getAttribute("data-f")] = el.value; load(root, code); };
    });
  }
  function load(root, code) {
    var def = DEFS[code], seq = ++state.seq;
    state.loading = true; state.error = ""; paintBody(root, code);
    def.load(state.f).then(function (d) {
      if (seq !== state.seq) return;
      state.data = d || {}; state.loading = false; paintBody(root, code);
    }).catch(function (e) {
      if (seq !== state.seq) return;
      state.loading = false; state.error = errMsg(e); state.data = null; paintBody(root, code);
    });
  }
  // Whoever sees all branches: every report opens on «كل الفروع» (owner 2026-12-06, reports audit fix 5): on the first branch the ledger reports dropped
  // every entry not made at the reception (G&A, payroll, suppliers, treasury) and the stock reports dropped the central store.
  // preset / back (owner 2026-12-17 «بيان الحالات»): a report opened from a section starts on the section's filters and «رجوع» goes back to it.
  // «عيادتي النهارده» (owner 2026-12-21 «ابني الشكل الأول الكروت»): a doctor gets «حالاتي اليوم» as cards with actions
  // (assets/js/management/doctor-day.js, lazy); the owner / GM preview keeps the table. If the cards fail to load, the table opens.
  function isDoctorOnly() {
    var R = window.SSMPDRoles, a = window.SSMPDAuth && window.SSMPDAuth.currentAdmin;
    return !!(R && a && R.hasRole && R.hasRole(a, "sono_doctor") && !(R.hasAnyRole && R.hasAnyRole(a, ["super_admin", "general_manager"])));
  }
  function openDoctorDay(root, preset, back) {
    var go = function () {
      if (!window.SSMPDDoctorDay) throw new Error("doctor-day missing");
      window.SSMPDDoctorDay.render(root, { onBack: function () { showHome(root); } });
    };
    root.innerHTML = '<div class="rc-empty">جارٍ التحميل…</div>';
    var p = window.SSMPDDoctorDay ? Promise.resolve() : (window.SSMPDLazy ? window.SSMPDLazy.script(["assets/js/management/doctor-day.js?v=h-34b684b4233d"]) : Promise.reject(new Error("no lazy")));
    p.then(go).catch(function () { openReport(root, "doctor_day", preset, back, true); });
  }
  function openReport(root, code, preset, back, asTable) {
    if (code === "doctor_day" && !asTable && isDoctorOnly()) { openDoctorDay(root, preset, back); return; }
    state.code = code; state.data = null; state.error = ""; state.optsPainted = false; state.provName = ""; state.back = back || null;
    state.f = { from: monthStart(), to: iso(today()), day: DEFS[code].dayDefault === "today" ? iso(today()) : yesterday(), branch: "", specialty: "", provider: "", payer: "", dockey: "" };
    if (preset) Object.keys(preset).forEach(function (k) { if (preset[k] != null) state.f[k] = preset[k]; });
    state.f.branch = branchValue(state.catalog, state.f.branch);
    root.innerHTML = reportHtml(code); bindFilters(root, code); wire(root); load(root, code);
  }
  function showHome(root) {
    state.code = null; state.seq++; state.back = null;
    var sec = window.SSMPDReportSections;
    root.innerHTML = (sec ? sec.homeHtml(api, state) : "") + homeHtml() + (state.canTargets ? '<div class="rc-gh"><h2>التارجت</h2></div><div class="rc-grid"><button type="button" class="rc-card rc-open-targets"><div class="rc-card-ic">' + ICON.bars +
      '</div><div class="rc-card-t"><b>إدارة التارجت الشهري</b><span>اقترح التارجت أو وافق عليه (الموافقة للمالك بس).</span></div>' + ICON.chev + "</button></div>" : "");
    qa(root, ".rc-open").forEach(function (b) { b.onclick = function () { openReport(root, b.getAttribute("data-code")); }; });
    if (sec) sec.bindHome(api, state, root);
    var ot = q(root, ".rc-open-targets"); if (ot) ot.onclick = function () {
      state.code = null; root.innerHTML = '<button type="button" class="rc-btn rc-sec rc-tback">→ كل التقارير</button><div class="rc-card" style="margin-top:12px"></div>';
      q(root, ".rc-tback").onclick = function () { showHome(root); };
      mountTargets(q(root, ".rc-card"));
    };
  }
  function wire(root) {
    root.onclick = function (ev) {
      var t = ev.target.closest ? ev.target.closest("[data-act],[data-prov]") : null;
      if (!t || !state.code) return;
      var act = t.getAttribute("data-act");
      if (act === "home") { var back = state.back; state.back = null; return back ? back() : showHome(root); }
      if (act === "csv" && state.table) {
        return download(state.code + "-" + (state.f.from || state.f.day) + "-" + (state.f.to || state.f.day) + ".csv", buildCsv(state.table));
      }
      if (act === "pdf") return window.print();
      if (act === "clear-prov") { state.f.provider = ""; return load(root, state.code); }
      var pid = t.getAttribute("data-prov");
      if (pid) {
        var row = ((state.data && state.data.rows) || []).filter(function (r) { return r.provider_id === pid; })[0];
        state.provName = row ? row.doctor : ""; state.f.provider = pid; load(root, state.code);
      }
    };
  }

  function render(container) {
    state = { seq: 0, catalog: null };
    container.innerHTML = '<div class="rc-root" dir="rtl"><div class="rc-empty">بيحمّل…</div></div>';
    var root = q(container, ".rc-root");
    var plugin = window.SSMPDLazy ? window.SSMPDLazy.script("assets/js/management/business-intelligence-report-sections.js?v=h-3c5bdd94f5c5").catch(function () { return null; }) : Promise.resolve();
    Promise.all([rpc("report_catalog"), plugin]).then(function (x) { return x[0]; }).then(function (cat) {
      state.catalog = cat && cat.reports ? cat : { reports: [], branches: [] };
      return rpc("report_target_can_propose").catch(function () { return false; }).then(function (ok) { state.canTargets = ok === true; wire(root);
        // A doctor whose only report is «حالاتي اليوم» lands on it straight away (a doctor always lands on «عيادتي النهارده», owner 2026-12-21).
        var open = state.catalog.reports.filter(function (r) { return r.allowed; });
        if ((open.length === 1 && open[0].code === "doctor_day" && !state.canTargets) || (isDoctorOnly() && open.some(function (r) { return r.code === "doctor_day"; }))) openReport(root, "doctor_day"); else showHome(root); });
    }).catch(function (e) { root.innerHTML = '<div class="rc-error" role="alert">' + esc(errMsg(e)) + "</div>"; });
  }

  // ── صلاحيات التقارير (للمالك — داخل لوحة التحكم) ───────────────────────────────────────────────
  function roleLabel(r) { return window.SSMPDRoles && window.SSMPDRoles.label ? window.SSMPDRoles.label(r) : r; }
  function accessHtml(data) {
    var people = data.people || [];
    var h = '<div class="rc-root rc-access"><h3>صلاحيات التقارير</h3><p class="rc-hint">اختار مين يشوف كل تقرير: بالدور، أو بالاسم لأشخاص معينين. التغيير بيتسجّل في سجل مراجعة.</p><div class="rc-tw"><table><thead><tr><th>التقرير</th>' +
      ACCESS_ROLES.map(function (r) { return "<th class=\"rc-c\">" + esc(roleLabel(r)) + "</th>"; }).join("") + "<th>أشخاص بالاسم</th><th></th></tr></thead><tbody>";
    (data.reports || []).forEach(function (r) {
      h += '<tr data-code="' + esc(r.code) + '"><td><b>' + esc(r.title) + "</b>" + (r.sensitive ? '<div class="rc-note">التقرير ده فيه أرقام مستحقات — بيفتح للمدير العام والمدير المالي بس حتى لو اديته لحد تاني</div>' : "") + "</td>" +
        ACCESS_ROLES.map(function (ro) { return '<td class="rc-c"><input type="checkbox" data-role="' + ro + '"' + ((r.roles || []).indexOf(ro) !== -1 ? " checked" : "") + ' aria-label="' + esc(roleLabel(ro)) + '"></td>'; }).join("") +
        '<td><div class="rc-chips" data-chips>' + (r.admins || []).map(function (a) { return chip(a); }).join("") + '</div><select class="rc-pick" data-pick><option value="">+ إضافة شخص</option>' +
        people.map(function (p) { return '<option value="' + esc(p.id) + '">' + esc(p.name) + " — " + esc(roleLabel(p.role)) + "</option>"; }).join("") + '</select></td><td><button type="button" class="rc-btn" data-save>حفظ</button></td></tr>';
    });
    return h + "</tbody></table></div><div class=\"rc-msg\" data-msg></div></div>";
  }
  function chip(a) { return '<span class="rc-chip rc-person" data-id="' + esc(a.id) + '">' + esc(a.name) + ' <button type="button" class="rc-x" data-rm aria-label="شيل">×</button></span>'; }
  function mountAccess(host) {
    if (!host) return Promise.resolve();
    return rpc("report_access_admin", { p_action: "list" }).then(function (data) {
      if (!data || !data.reports) { host.innerHTML = ""; return; }
      host.innerHTML = accessHtml(data);
      var msg = q(host, "[data-msg]");
      host.onclick = function (ev) {
        var rm = ev.target.closest && ev.target.closest("[data-rm]");
        if (rm) { rm.parentNode.remove(); return; }
        var sv = ev.target.closest && ev.target.closest("[data-save]");
        if (!sv) return;
        var tr = sv.closest("tr"), code = tr.getAttribute("data-code");
        var roles = qa(tr, "[data-role]").filter(function (c) { return c.checked; }).map(function (c) { return c.getAttribute("data-role"); });
        var ids = qa(tr, ".rc-person").map(function (c) { return c.getAttribute("data-id"); });
        sv.disabled = true; msg.textContent = ""; msg.className = "rc-msg";
        rpc("report_access_admin", { p_action: "set", p_payload: { code: code, roles: roles, admin_ids: ids } }).then(function () {
          msg.textContent = "اتحفظت صلاحيات التقرير"; msg.className = "rc-msg rc-ok";
        }).catch(function (e) { msg.textContent = errMsg(e); msg.className = "rc-msg rc-bad"; }).then(function () { sv.disabled = false; });
      };
      host.onchange = function (ev) {
        var p = ev.target.closest && ev.target.closest("[data-pick]");
        if (!p || !p.value) return;
        var tr = p.closest("tr"), box = q(tr, "[data-chips]");
        if (!qa(box, ".rc-person").some(function (c) { return c.getAttribute("data-id") === p.value; })) {
          var name = p.options[p.selectedIndex].text.split(" — ")[0];
          box.insertAdjacentHTML("beforeend", chip({ id: p.value, name: name }));
        }
        p.value = "";
      };
    }).catch(function () { host.innerHTML = ""; });
  }


  // ── «التارجت الشهري» في لوحة التحكم (للمالك بس) ─────────────────────────────────────────────────────
  var ROLE_TARGETS = ["general_manager", "page_manager", "customer_service", "reception"];
  var T_STATUS = { pending: "مستني موافقة المالك", approved: "معتمد", rejected: "مرفوض" };
  function targetsHtml(data) {
    var metrics = data.metrics || [], people = data.people || [], branches = data.branches || [], appr = !!data.is_approver;
    var h = '<div class="rc-root rc-access"><h3>التارجت الشهري</h3><p class="rc-hint">' + (appr ? "إنت اللي بتوافق على التارجت. اللي بتحطه إنت بيتعتمد على طول، واللي بيقترحه غيرك بيستنى موافقتك." :
      "اقترح التارجت والمالك هيوافق عليه. التارجت مش بيتحسب في التقرير غير بعد الموافقة.") + " أي تغيير بيتسجّل.</p>" +
      '<div class="rc-filters rc-card"><label class="rc-f"><span>الشهر</span><input type="month" data-t="month" value="' + esc(String(data.month || "").slice(0, 7)) + '"></label></div>';
    var rows = data.targets || [];
    h += rows.length ? '<div class="rc-tw"><table><thead><tr><th>المؤشر</th><th>صاحبه</th><th class="rc-n">التارجت</th><th>الحالة</th><th>اقترحه</th><th>ملاحظة</th><th></th></tr></thead><tbody>' + rows.map(function (t) {
      var who = t.campaign_code ? "حملة " + t.campaign_code : t.admin ? t.admin : t.role ? "دور: " + roleLabel(t.role) : "الفرع";
      var acts = "";
      if (appr && t.status === "pending") acts += '<button type="button" class="rc-btn" data-appr="' + esc(t.id) + '">موافقة</button> <button type="button" class="rc-btn rc-sec" data-rej="' + esc(t.id) + '">رفض</button> ';
      if (appr || (t.mine && t.status === "pending")) acts += '<button type="button" class="rc-btn rc-sec" data-del="' + esc(t.id) + '">مسح</button>';
      return "<tr><td>" + esc((t.meta || {}).label || t.metric) + "</td><td>" + esc(who) + '</td><td class="rc-n">' + fmtNum(t.target) + '</td><td><span class="rc-chip' + (t.status === "pending" ? " rc-warn" : "") + '">' + esc(T_STATUS[t.status] || t.status) + "</span></td><td>" + esc(t.proposed_by || "—") + "</td><td>" + esc(t.note || "") + "</td><td>" + acts + "</td></tr>";
    }).join("") + "</tbody></table></div>" : '<div class="rc-empty">مفيش تارجت للشهر ده لسه</div>';
    h += '<div class="rc-card rc-filters" style="margin-top:12px"><label class="rc-f"><span>المؤشر</span><select data-t="metric">' + metrics.map(function (m) { return '<option value="' + esc(m.key) + '">' + esc((m.meta || {}).label || m.key) + "</option>"; }).join("") + "</select></label>" +
      '<label class="rc-f"><span>صاحبه</span><select data-t="who"><option value="branch:' + esc((branches[0] || {}).id || "") + '">الفرع</option>' +
      ROLE_TARGETS.map(function (r) { return '<option value="role:' + r + '">دور: ' + esc(roleLabel(r)) + "</option>"; }).join("") +
      people.map(function (p) { return '<option value="admin:' + esc(p.id) + '">' + esc(p.name) + "</option>"; }).join("") + "</select></label>" +
      '<label class="rc-f" data-camp hidden><span>كود الحملة</span><input type="text" maxlength="30" data-t="campaign" placeholder="PHY1"></label>' +
      '<label class="rc-f"><span>التارجت</span><input type="number" min="0" step="any" data-t="target"></label><label class="rc-f"><span>ملاحظة</span><input type="text" maxlength="300" data-t="note"></label>' +
      '<button type="button" class="rc-btn" data-t-save>' + (appr ? "حفظ التارجت" : "اقتراح التارجت") + '</button></div><div class="rc-msg" role="status"></div>';
    if (appr) {
      var eds = data.editors || [];
      h += '<div class="rc-card" style="margin-top:12px"><div class="rc-ch"><h3>مين يقدر يقترح التارجت<small>غير المدير العام والمدير المالي</small></h3></div><div class="rc-chips">' +
        eds.map(function (e) { return '<span class="rc-chip">' + esc(e.name) + ' <button type="button" class="rc-x" data-ed-rm="' + esc(e.id) + '" aria-label="شيل">×</button></span>'; }).join("") +
        '</div><select class="rc-pick" data-ed-add><option value="">+ إضافة شخص</option>' + people.filter(function (p) { return !eds.some(function (e) { return e.id === p.id; }); })
          .map(function (p) { return '<option value="' + esc(p.id) + '">' + esc(p.name) + "</option>"; }).join("") + "</select></div>";
    }
    return h + "</div>";
  }
  function mountTargets(host, month) {
    if (!host) return Promise.resolve();
    var payload = month ? { month: month + "-01" } : {};
    return rpc("report_targets_admin", { p_action: "list", p_payload: payload }).then(function (data) {
      host.innerHTML = targetsHtml(data);
      var cur = String(data.month || "").slice(0, 7), msg = q(host, ".rc-msg");
      var act = function (action, p) { return rpc("report_targets_admin", { p_action: action, p_payload: p }).then(function () { mountTargets(host, cur); }).catch(function (e) { msg.textContent = errMsg(e); }); };
      var m = q(host, '[data-t="month"]'); if (m) m.onchange = function () { mountTargets(host, m.value); };
      var met = q(host, '[data-t="metric"]'), camp = q(host, "[data-camp]");
      if (met && camp) met.onchange = function () { camp.hidden = met.value !== "campaign_cost_per_booking"; };
      qa(host, "[data-del]").forEach(function (b) { b.onclick = function () { act("delete", { id: b.getAttribute("data-del") }); }; });
      qa(host, "[data-appr]").forEach(function (b) { b.onclick = function () { act("approve", { id: b.getAttribute("data-appr") }); }; });
      qa(host, "[data-rej]").forEach(function (b) { b.onclick = function () { act("reject", { id: b.getAttribute("data-rej") }); }; });
      var ids = (data.editors || []).map(function (e) { return e.id; });
      qa(host, "[data-ed-rm]").forEach(function (b) { b.onclick = function () { act("editors_set", { admin_ids: ids.filter(function (x) { return x !== b.getAttribute("data-ed-rm"); }) }); }; });
      var add = q(host, "[data-ed-add]"); if (add) add.onchange = function () { if (add.value) act("editors_set", { admin_ids: ids.concat([add.value]) }); };
      var save = q(host, "[data-t-save]"); if (save) save.onclick = function () {
        var who = q(host, '[data-t="who"]').value.split(":"), p = { month: cur + "-01", metric: met.value,
          target: q(host, '[data-t="target"]').value, note: q(host, '[data-t="note"]').value };
        if (p.metric === "campaign_cost_per_booking") { p.campaign_code = q(host, '[data-t="campaign"]').value.trim(); if (!p.campaign_code) { msg.textContent = "اكتب كود الحملة"; return; } }
        else if (who[0] === "branch") p.branch_id = who[1]; else if (who[0] === "role") p.role = who[1]; else p.admin_id = who[1];
        if (p.target === "" || num(p.target) < 0) { msg.textContent = "اكتب رقم التارجت"; return; }
        save.disabled = true; act("set", p);
      };
    }).catch(function (e) { host.innerHTML = '<div class="rc-error" role="alert">' + esc(errMsg(e)) + "</div>"; });
  }
  // the internals the sections plugin (reports-sections.js) uses
  var api = { openReport: openReport, showHome: showHome, rpc: rpc, esc: esc, iso: iso, money: money, fmtNum: fmtNum, num: num, buildCsv: buildCsv,
    download: download, header: header, ICON: ICON, errMsg: errMsg, defs: DEFS, branchField: branchField, branchValue: branchValue, branchName: branchName };
  window.SSMPDRenderReports = { render: render, mountAccess: mountAccess, mountTargets: mountTargets, buildCsv: buildCsv, _defs: DEFS, _api: api };
})();
