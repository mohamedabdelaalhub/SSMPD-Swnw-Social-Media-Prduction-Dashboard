/* SSMPD — Media Buyer Control Center (قسم ٣٨ — Phase 1)
   لوحة تحكم/اعتماد بشري بس. مفيش أي اتصال بـMeta API هنا خالص، ومفيش أي
   تنفيذ فعلي على Meta — "اعتماد" في المرحلة دي بيغيّر حالة الاعتماد في
   Supabase بس. الوكيل الخارجي (Claude Media Buyer) هو اللي هيضيف خطط/
   actions لاحقًا (عن طريق مفتاح service_role — بيتخطى RLS)، واللوحة هنا
   بتعرضها وتسمح للمدير العام/السوبر أدمن يعتمدوا/يرفضوا بس.

   Owner 2026-12-06 «تمام للكل — طبق بالترتيب»: approved calm v2 layout (docs/ui-references/mockups/calm-mediabuyer-v2.html,
   field map calm-mediabuyer-v2-fields.md). Header card · 3 big numbers + «ملخص كامل» sheet (every summary row) · pill tabs ·
   plans list (search, status switch, groups, «عرض 10 كمان») → plan detail (bottom sheet on phones) · other tabs as calm rows.
   Same reads, same writes, same buttons and the same role rules as before — only the layout changed. */
(function () {
  "use strict";

  var ACTION_LABELS = {
    create_campaign: "إنشاء حملة", create_adset: "إنشاء مجموعة إعلانية", create_ad: "إنشاء إعلان",
    increase_budget: "🟢 زيادة ميزانية", decrease_budget: "🟡 تقليل ميزانية",
    pause_campaign: "🔴 إيقاف حملة", pause_adset: "🔴 إيقاف مجموعة إعلانية", pause_ad: "🔴 إيقاف إعلان",
    resume_campaign: "🟢 استئناف حملة", resume_adset: "🟢 استئناف مجموعة إعلانية", resume_ad: "🟢 استئناف إعلان"
  };
  var RECOMMENDATION_LABELS = {
    scale: "🟢 SCALE — توسيع", hold: "🟡 HOLD — استمرار بدون تغيير",
    retest: "🧪 RETEST — إعادة اختبار", pause: "🔴 PAUSE — إيقاف مقترح", create: "🆕 CREATE — إنشاء"
  };
  var STATUS_LABELS = {
    draft: "مسودة", pending_approval: "بانتظار الاعتماد", approved: "معتمدة", rejected: "مرفوضة",
    executing: "جاري التنفيذ", live: "شغّالة", paused: "متوقفة", completed: "مكتملة", failed: "فشلت",
    proposed: "مقترح", executed: "تم التنفيذ", cancelled: "ملغي"
  };
  // Display only (stored values unchanged): Meta delivery status and the agent's confidence / author in plain Arabic.
  var AD_STATUS_LABELS = { ACTIVE: "شغّال", PAUSED: "متوقف", ARCHIVED: "مؤرشف", DELETED: "ممسوح", CAMPAIGN_PAUSED: "الحملة متوقفة", ADSET_PAUSED: "المجموعة متوقفة", IN_PROCESS: "بيتراجع", WITH_ISSUES: "فيه مشكلة", DISAPPROVED: "مرفوض من Meta", PENDING_REVIEW: "بيتراجع" };
  var CONFIDENCE_LABELS = { high: "عالية", medium: "متوسطة", low: "منخفضة" };
  var AUTHOR_LABELS = { "claude-media-buyer": "وكيل الإعلانات" };
  // Same Arabic objective labels as the Meta Ads screen (owner 2026-12-06); unknown values show as stored.
  var OBJECTIVE_LABELS = {
    OUTCOME_ENGAGEMENT: "رسايل", MESSAGES: "رسايل ماسنجر", OUTCOME_LEADS: "ليدز (فورم)", LEAD_GENERATION: "ليدز (فورم)",
    OUTCOME_TRAFFIC: "زيارات", LINK_CLICKS: "زيارات", OUTCOME_AWARENESS: "وعي بالبراند", BRAND_AWARENESS: "وعي بالبراند", REACH: "وصول",
    VIDEO_VIEWS: "مشاهدات فيديو", POST_ENGAGEMENT: "تفاعل مع البوست", PAGE_LIKES: "لايكات الصفحة", OUTCOME_SALES: "مبيعات", CONVERSIONS: "مبيعات",
    OUTCOME_APP_PROMOTION: "تطبيق", APP_INSTALLS: "تطبيق"
  };
  function objLabel(v) { return v ? (OBJECTIVE_LABELS[String(v).toUpperCase()] || v) : "—"; }

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }
  function fmtMoney(n) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : '<bdi class="mbv-num">' + window.SSMPDMoney.format(n) + "</bdi> ج.م"; }
  function fmtNum(n) { return n == null || isNaN(n) ? "—" : '<bdi class="mbv-num">' + Number(n).toLocaleString("en-US", { maximumFractionDigits: 0 }) + "</bdi>"; }
  // «11:00 ص» — digits isolated left-to-right, ص/م after them (reads correctly inside Arabic text).
  function fmtTime(d) {
    var x = new Date(d); if (isNaN(x)) return "—";
    var h = x.getHours(), m = x.getMinutes(), h12 = h % 12 || 12;
    return '<bdi class="mbv-num">' + h12 + ":" + (m < 10 ? "0" : "") + m + "</bdi> " + (h < 12 ? "ص" : "م");
  }
  var MONTHS = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"];
  // «25 نوفمبر 2026» — English digits, each number isolated so the order reads right inside Arabic text.
  function fmtDate(d) { var x = new Date(d); return isNaN(x) ? "—" : '<bdi class="mbv-num">' + x.getDate() + "</bdi> " + MONTHS[x.getMonth()] + ' <bdi class="mbv-num">' + x.getFullYear() + "</bdi>"; }
  function fmtDateTime(d) { if (!d) return "—"; var x = new Date(d); if (isNaN(x)) return escapeHtml(d); return '<bdi dir="rtl">' + fmtDate(x) + " · " + fmtTime(x) + "</bdi>"; }
  function dayKey(d) { var x = new Date(d); return x.getFullYear() + "-" + x.getMonth() + "-" + x.getDate(); }
  function fmtWhen(d) {
    if (!d) return "—";
    var x = new Date(d);
    return dayKey(x) === dayKey(new Date()) ? fmtTime(x) : fmtDateTime(x);
  }
  function statusLabel(s) { return STATUS_LABELS[s] || s || "—"; }
  function stripEmoji(s) { return String(s || "").replace(/^[^؀-ۿA-Za-z]+/, ""); }
  // Search: ignores أ/إ/آ, ة/ه, ى/ي, tashkeel and Arabic digits (rule 12).
  function norm(s) {
    return String(s == null ? "" : s).toLowerCase().replace(/[ً-ْـ]/g, "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي")
      .replace(/[٠-٩]/g, function (d) { return String("٠١٢٣٤٥٦٧٨٩".indexOf(d)); });
  }

  var ICONS = {
    back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6 6 18"/>', clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    alert: '<path d="M12 3 2 20h20L12 3z"/><path d="M12 10v4M12 17h.01"/>', wallet: '<rect x="3" y="6" width="18" height="13" rx="3"/><path d="M3 10h18M16 14.5h2"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>', search: '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>',
    mega: '<path d="M3 11v2a1 1 0 0 0 1 1h3l6 4V6L7 10H4a1 1 0 0 0-1 1z"/><path d="M17 9a4 4 0 0 1 0 6"/>', check: '<path d="m5 12 5 5 9-10"/>',
    ban: '<circle cx="12" cy="12" r="9"/><path d="m6 6 12 12"/>', spark: '<path d="M12 3v4M12 17v4M3 12h4M17 12h4M6 6l2.5 2.5M15.5 15.5 18 18M6 18l2.5-2.5M15.5 8.5 18 6"/>',
    pen: '<path d="M4 20h4L19 9l-4-4L4 16v4z"/><path d="m13.5 6.5 4 4"/>', img: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="m21 16-5-5-9 9"/>',
    list: '<path d="M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01"/>', up: '<path d="M4 17l6-6 4 4 6-7"/><path d="M15 8h5v5"/>',
    pause: '<rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/>',
    link: '<path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1"/><path d="M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/>', chev: '<path d="m15 6-6 6 6 6"/>'
  };
  function ic(name) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICONS[name] + "</svg>"; }
  function halo(name, tone, sm) { return '<span class="calm-halo mbv-halo' + (sm ? " sm" : "") + (tone ? " " + tone : "") + '" aria-hidden="true">' + ic(name) + "</span>"; }
  function pill(text, tone) { return '<span class="calm-status ' + (tone || "") + '">' + text + "</span>"; }

  var plans = [], actions = [], contentItems = [], contentById = {}, workerRuns = [], escalations = [];

  // ---------- Phase 3D: صحة الـWorker المحلي ----------
  // GREEN: آخر اتصال ناجح خلال ٤ ساعات | YELLOW: >٤ و<=٧ ساعات | RED: >٧
  // ساعات أو آخر تشغيل فشل. "آخر اتصال ناجح" مش ادعاء إن launchd نفسه شغّال —
  // إحنا عارفين بس آخر مرة الـWorker بعت لنا heartbeat ناجح.
  function workerHealth() {
    var lastRun = workerRuns[0] || null;
    var lastSuccess = null;
    for (var i = 0; i < workerRuns.length; i++) {
      if (workerRuns[i].status === "success") { lastSuccess = workerRuns[i]; break; }
    }
    var hoursSince = lastSuccess ? (Date.now() - new Date(lastSuccess.started_at).getTime()) / 3600000 : Infinity;
    var color = "red", label = "متوقف/خطأ";
    if (hoursSince <= 4) { color = "green"; label = "يعمل"; }
    else if (hoursSince <= 7) { color = "yellow"; label = "متأخر"; }
    if (lastRun && lastRun.status === "failed") { color = "red"; label = "متوقف/خطأ"; }
    var nextEstimate = lastSuccess ? new Date(new Date(lastSuccess.started_at).getTime() + 3 * 3600000) : null;
    return { lastRun: lastRun, lastSuccess: lastSuccess, color: color, label: label, nextEstimate: nextEstimate, tone: color === "green" ? "green" : color === "yellow" ? "orange" : "red" };
  }

  function canApprove() {
    var me = window.SSMPDAuth.currentAdmin;
    return window.SSMPDRoles.canApproveMediaBuyer(me);
  }

  function contentLinkHtml(id) {
    if (!id || !contentById[id]) return "—";
    return '<button type="button" class="mbv-chip" data-goto-content="' + id + '">' + ic("img") + escapeHtml(contentById[id].title) + "</button>";
  }
  function wireGotoContentButtons(root) {
    if (!window.SSMPDGotoContent) return;
    root.querySelectorAll("[data-goto-content]").forEach(function (btn) {
      btn.onclick = function () { window.SSMPDGotoContent(btn.getAttribute("data-goto-content")); };
    });
  }

  // ---------- (A) الأرقام الكبيرة + «ملخص كامل» ----------
  function openEscCount() { return escalations.filter(function (e) { return e.status === "open"; }).length; }
  var OLD_ESC_DAYS = 14;
  function escOpen() { return escalations.filter(function (e) { return e.status === "open" || e.status === "reviewing"; }); }
  function escIsOld(e) { return Date.now() - new Date(e.created_at).getTime() > OLD_ESC_DAYS * 864e5; }
  function pendingPlansN() { return plans.filter(function (p) { return p.status === "pending_approval"; }).length; }
  var OLD_ACT_DAYS = 30;
  function actIsOld(a) { return Date.now() - new Date(a.created_at).getTime() > OLD_ACT_DAYS * 864e5; }
  function pendingRecsN() { return actions.filter(function (a) { return a.status === "proposed" && !actIsOld(a); }).length; }
  function oldRecsN() { return actions.filter(function (a) { return a.status === "proposed" && actIsOld(a); }).length; }
  // live 2026-12-13: 160 open escalations were only 4 system reasons → group by the reason (digits folded) and close a whole group with one note
  function escKey(e) { return String(e.reason || "").replace(/\d+(\.\d+)?/g, "#").replace(/\s+/g, " ").trim().slice(0, 90); }
  function escGroups(list) {
    var map = {}, order = [];
    list.forEach(function (e) { var k = escKey(e); if (!map[k]) { map[k] = { key: k, label: String(e.reason || "").slice(0, 160), items: [] }; order.push(k); } map[k].items.push(e); });
    return order.map(function (k) { var g = map[k]; g.items.sort(function (a, b) { return new Date(b.created_at) - new Date(a.created_at); }); g.old = g.items.filter(escIsOld).length; return g; })
      .sort(function (a, b) { return b.items.length - a.items.length; });
  }
  function summaryNumbers() {
    var pendingApprovals = plans.filter(function (p) { return p.status === "pending_approval"; }).length
      + actions.filter(function (a) { return a.status === "proposed" && !actIsOld(a); }).length;
    var totalSpendPlanned = plans.reduce(function (s, p) { return s + (Number(p.total_budget) || 0); }, 0);
    return { pending: pendingApprovals, esc: openEscCount(), budget: totalSpendPlanned };
  }
  function statsHtml() {
    var n = summaryNumbers();
    // owner 2026-12-13: the cards OPEN what they count (they used to be plain text). «حالات تحتاج مراجعة» = the recent ones; the old ones are counted aside.
    var oldN = escOpen().filter(escIsOld).length, newN = escOpen().length - oldN;
    return '<section class="mbv-card mbv-stats" aria-label="ملخص">' +
      '<button type="button" class="mbv-stat" data-mbx-go="pending">' + halo("clock", "orange") + "<div><b>" + fmtNum(n.pending) + "</b><span>بانتظار اعتمادك" + (oldRecsN() ? " (+" + fmtNum(oldRecsN()) + " توصية قديمة)" : "") + "</span></div></button>" +
      '<button type="button" class="mbv-stat" data-mbx-go="esc">' + halo("alert", "red") + "<div><b>" + fmtNum(newN) + "</b><span>حالات تحتاج مراجعة" + (oldN ? " (+" + fmtNum(oldN) + " قديمة)" : "") + "</span></div></button>" +
      '<button type="button" class="mbv-stat" data-mbx-go="budget">' + halo("wallet", "") + "<div><b>" + (window.SSMPDAdsMoneyHidden ? "—" : fmtNum(n.budget) + "<small>ج.م</small>") + "</b><span>ميزانية مخططة</span></div></button>" +
      '<button type="button" class="calm-btn soft mbv-sm mbv-all" data-mbx-summary>' + ic("list") + "ملخص كامل</button></section>";
  }
  // «المطلوب منك دلوقتي» (owner 2026-12-13): one line per thing that waits for a decision, each with the button that opens it
  function todoHtml() {
    var h = workerHealth(), rows = [], pp = pendingPlansN(), pr = pendingRecsN(), all = escOpen(), oldE = all.filter(escIsOld), newE = all.filter(function (e) { return !escIsOld(e); });
    if (pp) rows.push(["hot", halo("clock", "orange", true), fmtNum(pp) + " خطة مستنية اعتمادك", "الوكيل اقترح حملات — وافق أو ارفض. الاعتماد بيسجّل القرار هنا بس والتنفيذ على Meta يدوي.", "plans", "افتح الخطط"]);
    if (pr) rows.push(["hot", halo("mega", "orange", true), fmtNum(pr) + " توصية مستنية قرارك", "زوّد / ثبّت / جرّب تاني / وقّف — على إعلانات الوكيل راجعها.", "recs", "افتح التوصيات"]);
    if (oldRecsN()) rows.push(["", halo("mega", "grey", true), fmtNum(oldRecsN()) + " توصية قديمة (أقدم من " + OLD_ACT_DAYS + " يوم)", "الوكيل اقترحها من زمان ومفيش قرار" + (canApprove() ? " — «قفل التوصيات القديمة» بيقفلها كلها مرة واحدة من غير مسح." : "."), "recs", canApprove() ? "راجع واقفل" : "افتح"]);
    if (newE.length) rows.push(["hot", halo("alert", "red", true), fmtNum(newE.length) + " حالة جديدة تحتاج مراجعة", "حالات الوكيل طلب فيها رأيك (آخر " + OLD_ESC_DAYS + " يوم). اقرأ السبب واكتب ملاحظة وحلّها أو ارفضها.", "esc", "افتح الحالات"]);
    if (oldE.length) rows.push(["", halo("alert", "grey", true), fmtNum(oldE.length) + " حالة قديمة (أقدم من " + OLD_ESC_DAYS + " يوم)", "متراكمة من زمان" + (canApprove() ? " — «قفل الحالات القديمة» بيقفلها كلها مرة واحدة بقرارك من غير مسح." : "."), "esc", canApprove() ? "راجع واقفل" : "افتح"]);
    if (h.color !== "green") rows.push(["", halo("clock", "grey", true), "الوكيل " + (h.color === "red" ? "واقف أو آخر تشغيل فشل" : "متأخر"), "آخر اتصال ناجح " + (h.lastSuccess ? fmtWhen(h.lastSuccess.started_at) : "—") + " — الوكيل شغّال على جهاز المركز وبيتصل كل حوالي 3 ساعات.", "summary", "شوف التفاصيل"]);
    return '<section class="mbv-card mbv-todo" aria-label="المطلوب منك دلوقتي"><h3>المطلوب منك دلوقتي</h3>' + (rows.length ? rows.map(function (r) {
      return '<div class="mbv-todo-row ' + r[0] + '">' + r[1] + '<div class="mbv-todo-t"><b>' + r[2] + "</b><span>" + r[3] + '</span></div><button type="button" class="calm-btn ' + (r[0] ? "primary" : "outline") + ' mbv-sm" data-mbx-go="' + r[4] + '">' + r[5] + "</button></div>";
    }).join("") : '<p class="mbv-todo-ok">مفيش حاجة مستنية قرارك دلوقتي.</p>') + "</section>";
  }
  function goTo(what) {
    if (what === "pending") { if (pendingPlansN()) what = "plans"; else if (pendingRecsN()) what = "recs"; else what = "plans"; }
    if (what === "summary" || what === "budget") { ui.sheet = "summary"; return; }
    if (what === "plans") { ui.tab = "plans"; ui.filter = "pending_approval"; ui.open = ""; ui.closed = false; ui.shown = 10; ui.q = ""; return; }
    ui.tab = what;
  }
  function sumRow(label, value) { return '<div class="mbv-sum"><span>' + label + "</span><b>" + value + "</b></div>"; }
  // Every row of the old «وكيل الإعلانات — ملخص تنفيذي» (12) and «حالة وكيل الإعلانات» (10 + the failure line), grouped.
  function summarySheetHtml() {
    var activePlans = plans.filter(function (p) { return ["approved", "executing", "live"].indexOf(p.status) !== -1; }).length;
    var approvedWaiting = actions.filter(function (a) { return a.status === "approved"; }).length;
    var live = plans.filter(function (p) { return p.status === "live"; }).length;
    var recommendedPauses = actions.filter(function (a) { return /pause/.test(a.action_type) && a.status === "proposed"; }).length;
    var recommendedScales = actions.filter(function (a) { return /increase_budget|resume/.test(a.action_type) && a.status === "proposed"; }).length;
    var n = summaryNumbers(), h = workerHealth(), lr = h.lastRun, ls = h.lastSuccess;
    return '<div class="mbv-scrim" data-mbx-scrim="summary"><aside class="mbv-side" role="dialog" aria-modal="true" aria-label="ملخص كامل">' +
      '<div class="mbv-handle" aria-hidden="true"></div>' +
      '<div class="mbv-side-h">' + halo("list", "", true) + '<b>ملخص كامل</b><button type="button" class="calm-icon-btn" data-mbx-sheet-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-side-b">' +
      '<div class="mbv-sgrp">الخطط</div>' +
      sumRow("خطط نشطة", fmtNum(activePlans)) + sumRow("بانتظار الاعتماد", fmtNum(n.pending)) + sumRow("حملات شغّالة", fmtNum(live)) +
      sumRow("إجمالي الميزانيات المخططة", fmtMoney(n.budget)) +
      '<div class="mbv-sgrp">التوصيات</div>' +
      sumRow("معتمدة بانتظار التنفيذ", fmtNum(approvedWaiting)) + sumRow("موصى بإيقافها", fmtNum(recommendedPauses)) + sumRow("موصى بتوسيعها", fmtNum(recommendedScales)) +
      sumRow("توصيات جديدة (آخر تشغيل)", ls ? fmtNum(ls.recommendations_created) : "—") + sumRow("مكرّرة (اتخطّت)", ls ? fmtNum(ls.recommendations_skipped_duplicate) : "—") +
      sumRow("تصعيدات مفتوحة", fmtNum(n.esc)) +
      '<div class="mbv-sgrp">حالة الوكيل</div>' +
      sumRow("الحالة", pill(h.label, h.tone)) + sumRow("آخر تشغيل", lr ? fmtDateTime(lr.started_at) : "—") +
      sumRow("آخر اتصال ناجح", ls ? fmtDateTime(ls.started_at) : "—") + sumRow("التشغيل الجاي (تقديري)", h.nextEstimate ? fmtDateTime(h.nextEstimate) : "—") +
      sumRow("حملات اتفحصت", ls ? fmtNum(ls.campaigns_checked) : "—") + sumRow("مجموعات اتفحصت", ls ? fmtNum(ls.adsets_checked) : "—") +
      sumRow("إعلانات اتفحصت", ls ? fmtNum(ls.ads_checked) : "—") +
      sumRow("صفوف بيانات الأداء", ls ? fmtNum(ls.insight_rows) : "—") +
      (lr && lr.status === "failed" ? '<p class="mbv-fail">آخر تشغيل فشل: ' + escapeHtml(lr.error_code || "") + (lr.error_message ? (" — " + escapeHtml(lr.error_message)) : "") + "</p>" : "") +
      "</div></aside></div>";
  }

  function closeOldSheetHtml() {
    var n = escOpen().filter(escIsOld).length;
    return '<div class="mbv-scrim" data-mbx-scrim="closeold"><aside class="mbv-side" role="dialog" aria-modal="true" aria-label="قفل الحالات القديمة">' +
      '<div class="mbv-handle" aria-hidden="true"></div><div class="mbv-side-h">' + halo("alert", "grey", true) + "<b>قفل الحالات القديمة</b>" +
      '<button type="button" class="calm-icon-btn" data-mbx-sheet-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-side-b"><p>هيتقفل <b>' + fmtNum(n) + "</b> حالة أقدم من " + OLD_ESC_DAYS + " يوم (بتبقى «مرفوضة» بملاحظتك). <b>مفيش حاجة بتتمسح</b> — الحالات وأدلتها تفضل في سجل القرارات.</p>" +
      '<label class="mbv-sum"><span>ملاحظة القفل (مطلوبة)</span><input type="text" class="calm-input" data-mbx-closeold-note maxlength="400" value="اتقفلت جماعي بقرار المالك — أقدم من ' + OLD_ESC_DAYS + ' يوم"></label>' +
      '<p class="mbv-fail" data-mbx-closeold-msg role="status"></p>' +
      '<div class="mbv-acts"><button type="button" class="calm-btn outline" data-mbx-sheet-x>رجوع</button><button type="button" class="calm-btn primary" data-mbx-closeold-go' + (n ? "" : " disabled") + ">اقفل " + fmtNum(n) + " حالة</button></div></div></aside></div>";
  }

  function closeGroupSheetHtml() {
    var g = escGroups(escOpen()).filter(function (x) { return x.key === ui.grpKey; })[0];
    if (!g) return "";
    return '<div class="mbv-scrim" data-mbx-scrim="closegrp"><aside class="mbv-side" role="dialog" aria-modal="true" aria-label="اقفل المجموعة">' +
      '<div class="mbv-handle" aria-hidden="true"></div><div class="mbv-side-h">' + halo("alert", "grey", true) + "<b>اقفل المجموعة</b>" +
      '<button type="button" class="calm-icon-btn" data-mbx-sheet-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-side-b"><p>هيتقفل <b>' + fmtNum(g.items.length) + "</b> حالة سببها:</p><p><b>" + escapeHtml(g.label) + "</b></p><p>بتبقى «مرفوضة» بملاحظتك. <b>مفيش حاجة بتتمسح.</b></p>" +
      '<label class="mbv-sum"><span>ملاحظة القفل (مطلوبة)</span><input type="text" class="calm-input" data-mbx-closegrp-note maxlength="400" value="اتقفلت بقرار المالك — سبب نظام متكرر"></label>' +
      '<p class="mbv-fail" data-mbx-closegrp-msg role="status"></p>' +
      '<div class="mbv-acts"><button type="button" class="calm-btn outline" data-mbx-sheet-x>رجوع</button><button type="button" class="calm-btn primary" data-mbx-closegrp-go>اقفل ' + fmtNum(g.items.length) + " حالة</button></div></div></aside></div>";
  }
  function closeActsSheetHtml() {
    var n = oldRecsN();
    return '<div class="mbv-scrim" data-mbx-scrim="closeacts"><aside class="mbv-side" role="dialog" aria-modal="true" aria-label="قفل التوصيات القديمة">' +
      '<div class="mbv-handle" aria-hidden="true"></div><div class="mbv-side-h">' + halo("mega", "grey", true) + "<b>قفل التوصيات القديمة</b>" +
      '<button type="button" class="calm-icon-btn" data-mbx-sheet-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-side-b"><p>هيتقفل <b>' + fmtNum(n) + "</b> توصية أقدم من " + OLD_ACT_DAYS + " يوم لسه مستنية قرار (بتبقى «ملغي»). <b>مفيش حاجة بتتمسح.</b></p>" +
      '<label class="mbv-sum"><span>ملاحظة القفل (مطلوبة)</span><input type="text" class="calm-input" data-mbx-closeacts-note maxlength="400" value="اتقفلت بقرار المالك — أقدم من ' + OLD_ACT_DAYS + ' يوم"></label>' +
      '<p class="mbv-fail" data-mbx-closeacts-msg role="status"></p>' +
      '<div class="mbv-acts"><button type="button" class="calm-btn outline" data-mbx-sheet-x>رجوع</button><button type="button" class="calm-btn primary" data-mbx-closeacts-go' + (n ? "" : " disabled") + ">اقفل " + fmtNum(n) + " توصية</button></div></div></aside></div>";
  }

  // ---------- (B) اقتراحات الحملات ----------
  var ui = { grpOpen: {}, grpShown: {}, grpKey: "", liveOld: false, tab: "plans", filter: "", open: "", closed: false, q: "", shown: 10, liveQ: "", liveShown: 10, ad: -1, histShown: 20, sheet: "", note: false };
  var PLAN_FILTERS = [["all", "الكل"], ["pending_approval", "بانتظار الاعتماد"], ["approved", "معتمدة"], ["rejected", "مرفوضة"]];
  var APPROVED_LIKE = ["approved", "executing", "live", "paused", "completed"];
  function planMatches(p, f) {
    if (f === "all") return true;
    if (f === "approved") return APPROVED_LIKE.indexOf(p.status) !== -1;
    return p.status === f;
  }
  function calmTone(s) {
    if (s === "pending_approval" || s === "proposed") return "orange";
    if (APPROVED_LIKE.indexOf(s) !== -1 || s === "executed") return "green";
    if (s === "rejected" || s === "failed" || s === "cancelled") return "red";
    return "";
  }
  function planHalo(p, sm) {
    var t = calmTone(p.status);
    return t === "orange" ? halo("mega", "orange", sm) : t === "green" ? halo("check", "green", sm) : t === "red" ? halo("ban", "grey", sm) : halo("mega", "grey", sm);
  }
  function planBadge(p) { return pill(statusLabel(p.status), calmTone(p.status)); }
  function planSub(p) { return (p.brand ? escapeHtml(p.brand) + " · " : "") + (p.specialty ? escapeHtml(p.specialty) + " · " : "") + escapeHtml(objLabel(p.objective)); }
  function planActionsHtml(p) {
    var canAct = canApprove() && p.status === "pending_approval";
    var edit = '<button type="button" class="calm-btn quiet" data-edit-plan="' + p.id + '">' + ic("pen") + "تعديل</button>";
    return canAct
      ? edit + '<span class="mbv-grow"></span>' +
        '<button type="button" class="calm-btn danger" data-reject-plan="' + p.id + '">رفض</button>' +
        '<button type="button" class="calm-btn primary" data-approve-plan="' + p.id + '">اعتماد</button>'
      : (canApprove() ? edit : "");
  }
  function planRowHtml(p) {
    return '<button type="button" class="mbv-item' + (p.id === ui.open ? " on" : "") + '" data-open-plan="' + p.id + '" aria-pressed="' + (p.id === ui.open) + '">' +
      planHalo(p, true) + '<span class="mbv-item-b"><b>' + escapeHtml(p.title) + "</b><small>" + planSub(p) + "</small>" +
      '<span class="mbv-item-f"><span class="mbv-money">' + fmtMoney(p.daily_budget) + " يومياً</span>" + planBadge(p) + "</span></span></button>";
  }
  function planDetailHtml(p) {
    if (!p) return '<div class="mbv-empty">' + halo("mega", "grey") + "<b>اختار خطة من القايمة</b><p>تفاصيلها وأزرار القرار بتظهر هنا.</p></div>";
    var acts = planActionsHtml(p);
    var who = AUTHOR_LABELS[p.proposed_by] || p.proposed_by;
    return '<div class="mbv-handle" aria-hidden="true"></div><div class="mbv-d-scroll"><div class="mbv-d-h">' + planHalo(p) +
      '<div class="mbv-t"><h2>' + escapeHtml(p.title) + "</h2><small>" + planSub(p) + "</small></div>" + planBadge(p) +
      '<button type="button" class="calm-icon-btn" data-close-plan aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-d-b">' +
      '<dl class="mbv-tiles"><div><dt>الميزانية اليومية</dt><dd>' + fmtMoney(p.daily_budget) + "</dd></div>" +
      "<div><dt>الإجمالية</dt><dd>" + fmtMoney(p.total_budget) + (p.currency && p.currency !== "EGP" ? " <small>(" + escapeHtml(p.currency) + ")</small>" : "") + "</dd></div>" +
      '<div class="mbv-per-w"><dt>الفترة</dt><dd class="mbv-per"><bdi dir="ltr">' + escapeHtml(p.start_date || "—") + " → " + escapeHtml(p.end_date || "—") + "</bdi></dd></div></dl>" +
      '<div class="mbv-prose"><div><h3>المحتوى</h3><p>' + (p.content_item_id ? contentLinkHtml(p.content_item_id) : (p.creative_group_id ? escapeHtml(p.creative_group_id) : "—")) + "</p></div>" +
      (p.targeting_summary ? "<div><h3>الاستهداف</h3><p>" + escapeHtml(p.targeting_summary) + "</p></div>" : "") +
      (p.strategy_summary ? "<div><h3>الاستراتيجية</h3><p>" + escapeHtml(p.strategy_summary) + "</p></div>" : "") + "</div>" +
      (p.rationale ? '<div class="mbv-why">' + halo("spark", "", true) + "<div><h3>ليه Claude بيرشحها</h3><p>" + escapeHtml(p.rationale) + "</p></div></div>" : "") +
      '<div class="mbv-meta"><span>الثقة: ' + escapeHtml(CONFIDENCE_LABELS[p.agent_confidence] || p.agent_confidence || "—") + "</span><span>اقترحها: " + escapeHtml(who || "—") + "</span></div>" +
      (p.status === "rejected" && p.rejection_reason ? '<div class="mbv-reject-reason">سبب الرفض: ' + escapeHtml(p.rejection_reason) + "</div>" : "") +
      "</div></div>" + (acts ? '<div class="mbv-decide">' + acts + "</div>" : "");
  }
  function phoneView() { return !!(window.matchMedia && window.matchMedia("(max-width: 760px)").matches); }
  function planSearchHit(p) {
    if (!ui.q) return true;
    var q = norm(ui.q).trim();
    return norm([p.title, p.brand, p.specialty, p.objective, objLabel(p.objective)].join(" ")).indexOf(q) !== -1;
  }
  function planProposalsHtml() {
    if (!plans.length) return '<section class="mbv-card mbv-pane"><p class="mbv-none">لا توجد خطط مقترحة حالياً.</p></section>';
    if (!ui.filter) ui.filter = plans.some(function (p) { return p.status === "pending_approval"; }) ? "pending_approval" : "all";
    var list = plans.filter(function (p) { return planMatches(p, ui.filter) && planSearchHit(p); });
    // «الكل»: what waits for a decision first, then what was already decided.
    var pend = list.filter(function (p) { return p.status === "pending_approval"; }), rest = list.filter(function (p) { return p.status !== "pending_approval"; });
    var ordered = pend.concat(rest);
    if (ui.open && !plans.some(function (p) { return p.id === ui.open; })) ui.open = "";
    if (!ui.open && !ui.closed && !phoneView() && ordered.length) ui.open = ordered[0].id;
    var open = plans.filter(function (p) { return p.id === ui.open; })[0];
    var seg = '<div class="mbv-seg" role="tablist" aria-label="حالة الخطة">' + PLAN_FILTERS.map(function (f) {
      var n = f[0] === "pending_approval" ? plans.filter(function (p) { return p.status === "pending_approval"; }).length : 0;
      return '<button type="button" role="tab" class="' + (ui.filter === f[0] ? "on" : "") + '" aria-selected="' + (ui.filter === f[0]) + '" data-plan-filter="' + f[0] + '">' + f[1] + (n ? ' <span class="mbv-n">' + n + "</span>" : "") + "</button>";
    }).join("") + "</div>";
    var shown = ordered.slice(0, ui.shown), rows = "";
    var pendShown = shown.filter(function (p) { return p.status === "pending_approval"; }), restShown = shown.filter(function (p) { return p.status !== "pending_approval"; });
    if (pendShown.length) rows += '<div class="mbv-grp"><span>بانتظار الاعتماد</span>' + fmtNum(pend.length) + "</div>" + pendShown.map(planRowHtml).join("");
    if (restShown.length) rows += '<div class="mbv-grp"><span>' + (ui.filter === "all" || pendShown.length ? "اتقرر قبل كده" : statusLabelOfFilter()) + "</span>" + fmtNum(rest.length) + "</div>" + restShown.map(planRowHtml).join("");
    var more = ordered.length ? '<div class="mbv-more"><span>ظاهر ' + fmtNum(shown.length) + " من " + fmtNum(ordered.length) + "</span>" +
      (ordered.length > shown.length ? '<button type="button" class="calm-btn outline mbv-sm" data-mbx-more="plans">عرض 10 كمان</button>' : "") + "</div>" : "";
    var detailCls = "mbv-card mbv-detail mbx-detail";
    var detail = '<section class="' + detailCls + '" aria-label="تفاصيل الخطة">' + planDetailHtml(open) + "</section>";
    return '<div class="mbv-work"><section class="mbv-card mbv-list mbx-list" aria-label="اقتراحات الحملات"><div class="mbv-list-h">' +
      '<label class="mbv-search">' + ic("search") + '<input type="search" data-mbx-plan-search value="' + escapeHtml(ui.q) + '" placeholder="دوّر باسم الخطة أو التخصص…" aria-label="دوّر باسم الخطة أو التخصص"></label>' + seg + "</div>" +
      (ordered.length ? rows : '<p class="mbv-none">' + (ui.q ? "مفيش خطة بالاسم ده." : "مفيش خطط بالحالة دي.") + "</p>") + more + "</section>" +
      (phoneView() ? (open ? '<div class="mbv-sheet-detail" data-mbx-scrim="plan">' + detail + "</div>" : "") : detail) + "</div>";
  }
  function statusLabelOfFilter() { var f = PLAN_FILTERS.filter(function (x) { return x[0] === ui.filter; })[0]; return f ? f[1] : ""; }

  // ---------- (C) توصيات الوكيل (Agent Recommendations) — actions على حملات/مجموعات/إعلانات قائمة ----------
  function recHalo(a) {
    var k = a.recommendation_type || a.action_type || "";
    if (/scale|increase|resume/.test(k)) return halo("up", "green", true);
    if (/pause|decrease/.test(k)) return halo("pause", "red", true);
    if (/hold/.test(k)) return halo("pause", "grey", true);
    if (/retest/.test(k)) return halo("spark", "violet", true);
    return halo("mega", "", true);
  }
  function actionCardHtml(a) {
    var canAct = canApprove() && a.status === "proposed";
    var payload = a.proposed_payload || {};
    var budgetChange = (payload.new_budget != null) ? ("الميزانية الجديدة المقترحة: " + fmtMoney(payload.new_budget)) :
      (payload.budget_change_pct != null ? ("نسبة التغيير: " + escapeHtml(payload.budget_change_pct) + "%") : "");
    // العنوان: recommendation_type (SCALE/HOLD/RETEST/PAUSE/CREATE) لو موجود، وإلا اسم action_type التنفيذي القديم
    var title = a.recommendation_type
      ? (RECOMMENDATION_LABELS[a.recommendation_type] || a.recommendation_type)
      : (ACTION_LABELS[a.action_type] || a.action_type);
    // HOLD/RETEST توصيات استشارية بس (مفيش action_type تنفيذي معاها) — نوضح ده صراحة، الاعتماد هنا معناه "اتفقنا على التوصية" مش تنفيذ فعلي
    var isAdvisoryOnly = !a.action_type && a.recommendation_type;
    var bits = [];
    if (a.action_type && a.recommendation_type) bits.push(escapeHtml(stripEmoji(ACTION_LABELS[a.action_type] || a.action_type)));
    bits.push("الهدف: " + escapeHtml(a.target_type || "—") + (a.target_platform_id ? ' (<bdi dir="ltr">' + escapeHtml(a.target_platform_id) + "</bdi>)" : ""));
    if (budgetChange) bits.push(budgetChange);
    return '<div class="mbv-row mbv-rec">' + recHalo(a) + '<div class="mbv-b"><b>' + escapeHtml(stripEmoji(title)) + "</b>" +
      "<small>" + bits.join(" · ") + "</small>" +
      (a.reason ? "<small><b>السبب:</b> " + escapeHtml(a.reason) + "</small>" : "") +
      (isAdvisoryOnly ? "<small>توصية استشارية بس — مفيش تعديل فعلي على Meta مرتبط بيها.</small>" : "") + "</div>" +
      pill(statusLabel(a.status), calmTone(a.status)) +
      (canAct ? '<div class="mbv-acts"><button type="button" class="calm-btn danger mbv-sm" data-reject-action="' + a.id + '">رفض</button>' +
        '<button type="button" class="calm-btn primary mbv-sm" data-approve-action="' + a.id + '">اعتماد</button></div>' : "") + "</div>";
  }
  function agentRecommendationsHtml() {
    // actions على حملات/مجموعات/إعلانات قائمة فعلاً (target_type)، أو أي توصية استشارية (recommendation_type — بما فيها HOLD/RETEST من غير target_type)
    var recs = actions.filter(function (a) { return a.target_type || a.recommendation_type; });
    // owner 2026-12-13: what waits for a decision first (the old order was creation order, so a pending one could sit far down)
    recs = recs.filter(function (a) { return a.status === "proposed"; }).concat(recs.filter(function (a) { return a.status !== "proposed"; }));
    var head = '<div class="mbv-pane-h"><h2>توصيات الوكيل</h2><p>على حملات شغّالة: زوّد (Scale) · ثبّت (Hold) · جرّب تاني (Retest) · وقّف (Pause)</p></div>';
    if (!recs.length) return head + '<p class="mbv-none">لا توجد توصيات حالياً.</p>';
    var oldP = recs.filter(function (a) { return a.status === "proposed" && actIsOld(a); }), rest = recs.filter(function (a) { return !(a.status === "proposed" && actIsOld(a)); });
    var oldHtml = oldP.length ? '<details class="mbv-old"><summary>توصيات قديمة بدون قرار (' + fmtNum(oldP.length) + ") — أقدم من " + OLD_ACT_DAYS + " يوم</summary>" +
      (canApprove() ? '<div class="mbv-old-bar"><button type="button" class="calm-btn outline mbv-sm" data-mbx-closeacts>قفل التوصيات القديمة</button><small>بتقفلها كلها بقرارك (بتبقى «ملغي») ومفيش حاجة بتتمسح</small></div>' : "") +
      '<div class="mbv-rows">' + oldP.map(actionCardHtml).join("") + "</div></details>" : "";
    return head + (rest.length ? '<div class="mbv-rows">' + rest.map(actionCardHtml).join("") + "</div>" : "") + oldHtml;
  }

  // ---------- Phase 3D: حالات تحتاج مراجعة (تصعيدات) ----------
  var ESCALATION_STATUS_LABELS = { open: "مفتوحة", reviewing: "قيد المراجعة", resolved: "تم الحل", dismissed: "مرفوضة" };
  function escalationsSectionHtml() {
    var head = '<div class="mbv-pane-h"><h2>حالات تحتاج مراجعة</h2></div>';
    var open = escOpen();
    if (!open.length) return head + '<p class="mbv-none">لا يوجد حالات مفتوحة حاليًا.</p>';
    var can = canApprove(), old = open.filter(escIsOld), groups = escGroups(open);
    var bar = '<div class="mbv-old-bar"><span>' + fmtNum(open.length) + " حالة في " + fmtNum(groups.length) + " سبب" + (old.length ? " — " + fmtNum(old.length) + " منها أقدم من " + OLD_ESC_DAYS + " يوم" : "") + "</span>" +
      (can && old.length ? '<button type="button" class="calm-btn outline mbv-sm" data-mbx-closeold>قفل الحالات القديمة</button>' : "") + "</div>";
    return head + bar + groups.map(function (g, gi) {
      var isOpen = !!ui.grpOpen[g.key], shown = ui.grpShown[g.key] || 10;
      return '<section class="mbv-grp"><div class="mbv-grp-h"><div class="mbv-b"><b>' + escapeHtml(g.label) + "</b><small>" + fmtNum(g.items.length) + " حالة" + (g.old ? " · " + fmtNum(g.old) + " قديمة" : "") + " · آخر واحدة " + fmtDateTime(g.items[0].created_at) + "</small></div>" +
        '<div class="mbv-acts">' + (can ? '<button type="button" class="calm-btn outline mbv-sm" data-mbx-closegrp="' + gi + '">اقفل المجموعة (' + fmtNum(g.items.length) + ")</button>" : "") +
        '<button type="button" class="calm-btn soft mbv-sm" data-mbx-grp="' + gi + '" aria-expanded="' + isOpen + '">' + (isOpen ? "اخفي الحالات" : "اعرض الحالات") + "</button></div></div>" +
        (isOpen ? '<div class="mbv-rows">' + g.items.slice(0, shown).map(escRow).join("") + "</div>" +
          (g.items.length > shown ? '<div class="mbv-more"><span>ظاهر ' + fmtNum(shown) + " من " + fmtNum(g.items.length) + '</span><button type="button" class="calm-btn outline mbv-sm" data-mbx-grpmore="' + gi + '">عرض 10 كمان</button></div>' : "") : "") + "</section>";
    }).join("");
    function escRow(e) {
      var evidence = (e.metrics_snapshot ? "<div><b>المؤشرات:</b> <code>" + escapeHtml(JSON.stringify(e.metrics_snapshot)) + "</code></div>" : "") +
        (e.historical_evidence ? "<div><b>الدليل التاريخي:</b> <code>" + escapeHtml(JSON.stringify(e.historical_evidence)) + "</code></div>" : "");
      return '<div class="mbv-row mbv-esc">' + halo("alert", "red", true) + '<div class="mbv-b"><b><bdi>' + escapeHtml(objLabel(e.objective)) + '</bdi> — <bdi dir="ltr">Meta ID: ' + escapeHtml(e.target_platform_id || "—") + "</bdi></b>" +
        "<small>" + fmtDateTime(e.created_at) + " · <bdi dir=\"rtl\">KPI مرشّح: <bdi dir=\"ltr\">" + escapeHtml(e.kpi_candidate || "—") + "</bdi></bdi></small>" +
        "<small>السبب: " + escapeHtml(e.reason) + "</small>" +
        (evidence ? '<details class="mbv-ev"><summary>المؤشرات والدليل التاريخي</summary>' + evidence + "</details>" : "") + "</div>" +
        pill(ESCALATION_STATUS_LABELS[e.status] || e.status, e.status === "open" ? "red" : "orange") +
        (can ? '<div class="mbv-esc-a"><input type="text" class="calm-input mbv-notes esc-notes" data-esc-notes-for="' + e.id + '" placeholder="ملاحظات الحل (مطلوبة للحل/الرفض)" aria-label="ملاحظات الحل (مطلوبة للحل/الرفض)">' +
          (e.status === "open" ? '<button type="button" class="calm-btn quiet mbv-sm" data-esc-reviewing="' + e.id + '">تحت المراجعة</button>' : "") +
          '<button type="button" class="calm-btn danger mbv-sm" data-esc-dismiss="' + e.id + '">رفض</button>' +
          '<button type="button" class="calm-btn primary mbv-sm" data-esc-resolve="' + e.id + '">حل</button></div>' : "") + "</div>";
    }
  }

  function wireEscalationsActions(el) {
    var me = window.SSMPDAuth.currentAdmin;
    el.querySelectorAll("[data-esc-reviewing]").forEach(function (btn) {
      btn.onclick = function () {
        window.SSMPDDb.setMediaBuyerEscalationStatus(btn.getAttribute("data-esc-reviewing"), "reviewing", me.id, null).then(function () {
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر التحديث: " + (e.message || e), "error"); });
      };
    });
    el.querySelectorAll("[data-esc-resolve]").forEach(function (btn) {
      btn.onclick = function () {
        var id = btn.getAttribute("data-esc-resolve");
        var notesInput = el.querySelector('[data-esc-notes-for="' + id + '"]');
        var notes = notesInput ? notesInput.value.trim() : "";
        if (!notes) { window.SSMPDToast.show("لازم تكتب ملاحظات الحل الأول", "error"); return; }
        window.SSMPDDb.setMediaBuyerEscalationStatus(id, "resolved", me.id, notes).then(function () {
          window.SSMPDToast.show("تم حل الحالة");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الحفظ: " + (e.message || e), "error"); });
      };
    });
    el.querySelectorAll("[data-esc-dismiss]").forEach(function (btn) {
      btn.onclick = function () {
        var id = btn.getAttribute("data-esc-dismiss");
        var notesInput = el.querySelector('[data-esc-notes-for="' + id + '"]');
        var notes = notesInput ? notesInput.value.trim() : "";
        if (!notes) { window.SSMPDToast.show("لازم تكتب سبب الرفض الأول", "error"); return; }
        window.SSMPDDb.setMediaBuyerEscalationStatus(id, "dismissed", me.id, notes).then(function () {
          window.SSMPDToast.show("تم رفض الحالة");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الحفظ: " + (e.message || e), "error"); });
      };
    });
  }

  // ---------- (D) المراقبة الحية — من vw_meta_ad_performance (بيانات فعلية موجودة بالفعل) ----------
  // Big data: one row per ad (3 numbers), search, 10 at a time; a row opens all 15 columns.
  var LIVE_COLS = [["campaign_name", "الحملة", "t"], ["adset_name", "المجموعة الإعلانية", "t"], ["ad_name", "الإعلان", "t"], ["spend", "الإنفاق", "m"], ["reach", "الوصول", "n"],
    ["impressions", "الظهور", "n"], ["msg_conv", "محادثات", "n"], ["leads", "Leads", "n"], ["cost_per_msg_conv", "تكلفة المحادثة", "m"], ["cost_per_lead", "CPL", "m"],
    ["ctr", "CTR", "r"], ["cpc", "CPC", "m"], ["cpm", "CPM", "m"], ["status", "الحالة", "s"], ["last_spend", "آخر يوم صرف", "d"], ["content_id", "المحتوى المرتبط", "c"]];
  // owner 2026-12-13: «شغّال» = Meta says ACTIVE **and** the ad really spent in the last 3 days (ads_live_state). An ACTIVE ad with no recent spend says so.
  function freshOf(r) { return window.SSMPDAdsFresh ? window.SSMPDAdsFresh.liveOf(r) : { known: false, live: true }; }
  function adStatusPill(s, r) {
    var f = r ? freshOf(r) : { known: false, live: true };
    if (s === "ACTIVE" && f.known && !f.live) return '<span class="calm-status mbv-idle">شغّال في Meta بس ' + escapeHtml(window.SSMPDAdsFresh.idleLabel(f)) + "</span>";
    return pill(escapeHtml(AD_STATUS_LABELS[s] || s || "—"), s === "ACTIVE" ? "green" : "");
  }
  function liveCell(r, c) {
    var v = r[c[0]];
    if (c[2] === "m") return v == null ? "—" : fmtMoney(v);
    if (c[2] === "n") return fmtNum(v);
    if (c[2] === "r") return v == null ? "—" : '<bdi class="mbv-num">' + escapeHtml(v) + "</bdi>";
    if (c[2] === "s") return adStatusPill(v, r);
    if (c[2] === "d") { var f = freshOf(r); return !f.known ? "—" : f.lastDay ? '<bdi dir="ltr">' + escapeHtml(f.lastDay) + "</bdi>" : "ما صرفش"; }
    if (c[2] === "c") return v ? contentLinkHtml(v) : "—";
    return escapeHtml(v || "—");
  }
  function isLiveNow(r) { var f = freshOf(r); return r.status === "ACTIVE" && (!f.known || f.live); }
  function liveFiltered(adRows, wantLive) {
    var q = norm(ui.liveQ).trim();
    return adRows.map(function (r, i) { return { r: r, i: i }; }).filter(function (x) { return (wantLive === undefined || isLiveNow(x.r) === wantLive) && (!q || norm([x.r.campaign_name, x.r.adset_name, x.r.ad_name].join(" ")).indexOf(q) !== -1); });
  }
  function liveMonitoringHtml(adRows) {
    var head = '<div class="mbv-pane-h"><h2>المراقبة الحية</h2><label class="mbv-search mbv-live-s">' + ic("search") +
      '<input type="search" data-mbx-live-search value="' + escapeHtml(ui.liveQ) + '" placeholder="دوّر بالحملة أو الإعلان…" aria-label="دوّر بالحملة أو الإعلان"></label></div>';
    if (!adRows.length) return head + '<p class="mbv-none">لا توجد بيانات أداء حالياً.</p>';
    var nLive = liveFiltered(adRows, true).length, nOld = liveFiltered(adRows, false).length, showOld = (!!ui.liveOld || nLive === 0) && nOld > 0;
    var list = liveFiltered(adRows, !showOld), shown = list.slice(0, ui.liveShown);
    var seg = '<div class="mbv-seg two" role="tablist" aria-label="الإعلانات">' +
      '<button type="button" role="tab" class="' + (showOld ? "" : "on") + '" aria-selected="' + (!showOld) + '" data-mbx-liveold="0">شغّالة فعلاً (صرفت آخر ' + (window.SSMPDAdsFresh ? window.SSMPDAdsFresh.WINDOW_DAYS : 3) + ' أيام) <span class="mbv-n">' + nLive + "</span></button>" +
      '<button type="button" role="tab" class="' + (showOld ? "on" : "") + '" aria-selected="' + showOld + '" data-mbx-liveold="1">قديمة أو متوقفة <span class="mbv-n">' + nOld + "</span></button></div>" +
      '<p class="mbv-pane-note">أرقام الإنفاق والمحادثات هنا إجمالي من أول الإعلان لحد دلوقتي، مش اليوم بس. «شغّال» معناها إن Meta بتقول شغّال <b>وكمان</b> الإعلان صرف فعلاً في آخر أيام.</p>';
    var lcHtml = window.SSMPDAdsFresh ? window.SSMPDAdsFresh.liveCampaignsHtml(adRows) : "";
    return head + lcHtml + seg + (list.length ? '<div class="mbv-rows">' + shown.map(function (x) {
      var r = x.r;
      return '<button type="button" class="mbv-row mbv-ad" data-mbx-ad="' + x.i + '"><div class="mbv-b"><b>' + escapeHtml(r.ad_name || "—") + "</b><small>" + escapeHtml(r.campaign_name || "—") + " — " + escapeHtml(r.adset_name || "—") + " · " + adStatusPill(r.status, r) + "</small></div>" +
        '<div class="mbv-kv"><div><b>' + (r.spend == null ? "—" : fmtMoney(r.spend)) + "</b>الإنفاق (إجمالي)</div><div><b>" + fmtNum(r.msg_conv) + '</b>محادثات</div><div class="mbv-hide-s"><b>' + (r.cost_per_msg_conv == null ? "—" : fmtMoney(r.cost_per_msg_conv)) + "</b>تكلفة المحادثة</div></div>" +
        '<span class="mbv-chev">' + ic("chev") + "</span></button>";
    }).join("") + "</div>" : '<p class="mbv-none">مفيش إعلان بالاسم ده.</p>') +
      '<div class="mbv-more"><span>ظاهر ' + fmtNum(shown.length) + " من " + fmtNum(list.length) + " إعلان — دوس على أي سطر تشوف كل أرقامه (" + fmtNum(LIVE_COLS.length) + " عمود)</span>" +
      (list.length > shown.length ? '<button type="button" class="calm-btn outline mbv-sm" data-mbx-more="live">عرض 10 كمان</button>' : "") + "</div>";
  }
  function adSheetHtml(adRows) {
    var r = adRows[ui.ad]; if (!r) return "";
    return '<div class="mbv-scrim" data-mbx-scrim="ad"><aside class="mbv-side" role="dialog" aria-modal="true" aria-label="كل أرقام الإعلان">' +
      '<div class="mbv-handle" aria-hidden="true"></div><div class="mbv-side-h">' + halo("mega", "", true) + "<b>" + escapeHtml(r.ad_name || "الإعلان") + "</b>" +
      '<button type="button" class="calm-icon-btn" data-mbx-sheet-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button></div>" +
      '<div class="mbv-side-b">' + LIVE_COLS.map(function (c) { return sumRow(c[1], liveCell(r, c)); }).join("") + "</div></aside></div>";
  }

  // ---------- (E) سجل القرارات (Decision History) ----------
  function decisionHistoryHtml() {
    var events = [], actLabel = function (a) { return stripEmoji(ACTION_LABELS[a.action_type] || a.action_type); };
    plans.forEach(function (p) {
      events.push({ t: p.created_at, k: "spark", text: "Claude اقترح خطة «" + p.title + "»" });
      if (p.approved_at) events.push({ t: p.approved_at, k: "ok", text: "تم اعتماد خطة «" + p.title + "»" });
      if (p.rejected_at) events.push({ t: p.rejected_at, k: "no", text: "تم رفض خطة «" + p.title + "»" + (p.rejection_reason ? (" — " + p.rejection_reason) : "") });
    });
    actions.forEach(function (a) {
      events.push({ t: a.created_at, k: "spark", text: "Claude اقترح: " + actLabel(a) });
      if (a.approved_at) events.push({ t: a.approved_at, k: "ok", text: "تم اعتماد: " + actLabel(a) });
      if (a.executed_at) events.push({ t: a.executed_at, k: "ok", text: "تم التنفيذ فعليًا على Meta: " + actLabel(a) });
    });
    events.sort(function (x, y) { return new Date(y.t) - new Date(x.t); });
    var head = '<div class="mbv-pane-h"><h2>سجل القرارات</h2></div>';
    if (!events.length) return head + '<p class="mbv-none">لا يوجد سجل بعد.</p>';
    var all = events.slice(0, 60), shown = all.slice(0, ui.histShown), today = dayKey(new Date()), yest = dayKey(new Date(Date.now() - 86400000)), last = "", html = "";
    shown.forEach(function (e) {
      var k = dayKey(e.t);
      if (k !== last) { last = k; html += '<div class="mbv-tl-d">' + (k === today ? "النهارده" : k === yest ? "امبارح" : fmtDate(e.t)) + "</div>"; }
      html += '<div class="mbv-tl-i"><time>' + fmtTime(e.t) + "</time>" + (e.k === "ok" ? halo("check", "green", true) : e.k === "no" ? halo("ban", "grey", true) : halo("spark", "", true)) + "<span>" + escapeHtml(e.text) + "</span></div>";
    });
    return head + '<div class="mbv-tl">' + html + "</div>" +
      '<div class="mbv-more"><span>ظاهر ' + fmtNum(shown.length) + " من آخر " + fmtNum(all.length) + " حدث</span>" +
      (all.length > shown.length ? '<button type="button" class="calm-btn outline mbv-sm" data-mbx-more="history">عرض 20 كمان</button>' : "") + "</div>";
  }

  // ---------- تعديل خطة (نص/ميزانية/تواريخ) ----------
  function openEditPlanModal(p) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop calm mbx-modal";
    backdrop.innerHTML = '<div class="modal mbv-dlg" role="dialog" aria-modal="true" aria-label="تعديل خطة"><div class="mbv-handle" aria-hidden="true"></div>' +
      '<button type="button" class="calm-icon-btn mbv-dlg-x" id="mb-e-x" aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button>" +
      '<div class="mbv-dlg-top">' + halo("pen", "") + "<h3>تعديل خطة</h3><p>التعديل بيتحفظ والخطة بتفضل مستنية اعتمادك.</p></div>" +
      '<div class="mbv-dlg-b">' +
      '<div class="field mbv-fld full"><label for="mb-e-title">العنوان</label><input id="mb-e-title" class="calm-input" value="' + escapeHtml(p.title) + '"></div>' +
      '<div class="field mbv-fld"><label for="mb-e-daily">الميزانية اليومية</label><input id="mb-e-daily" class="calm-input" type="number" value="' + escapeHtml(p.daily_budget || "") + '"></div>' +
      '<div class="field mbv-fld"><label for="mb-e-total">الميزانية الإجمالية</label><input id="mb-e-total" class="calm-input" type="number" value="' + escapeHtml(p.total_budget || "") + '"></div>' +
      '<div class="field mbv-fld full"><label for="mb-e-targeting">ملخص الاستهداف</label><textarea id="mb-e-targeting" class="calm-input">' + escapeHtml(p.targeting_summary || "") + "</textarea></div>" +
      '<div class="field mbv-fld full"><label for="mb-e-strategy">ملخص الاستراتيجية</label><textarea id="mb-e-strategy" class="calm-input">' + escapeHtml(p.strategy_summary || "") + "</textarea></div>" +
      "</div>" +
      '<div class="mbv-dlg-f"><button type="button" class="calm-btn quiet" id="mb-e-cancel">إلغاء</button><button type="button" class="calm-btn primary" id="mb-e-save">حفظ</button></div>' +
      "</div>";
    document.body.appendChild(backdrop);
    var close = function () { backdrop.remove(); document.removeEventListener("keydown", onKey, true); };
    var onKey = function (e) { if (e.key === "Escape") { e.stopPropagation(); close(); } };
    document.addEventListener("keydown", onKey, true);
    backdrop.addEventListener("click", function (e) { if (e.target === backdrop) close(); });
    backdrop.querySelector("#mb-e-cancel").onclick = close;
    backdrop.querySelector("#mb-e-x").onclick = close;
    backdrop.querySelector("#mb-e-save").onclick = function () {
      var patch = {
        title: backdrop.querySelector("#mb-e-title").value.trim(),
        daily_budget: backdrop.querySelector("#mb-e-daily").value || null,
        total_budget: backdrop.querySelector("#mb-e-total").value || null,
        targeting_summary: backdrop.querySelector("#mb-e-targeting").value.trim() || null,
        strategy_summary: backdrop.querySelector("#mb-e-strategy").value.trim() || null
      };
      window.SSMPDDb.updateMediaBuyerPlan(p.id, patch).then(function () {
        window.SSMPDToast.show("تم حفظ التعديل");
        close();
        render(document.getElementById("view-container"));
      }).catch(function (e) { window.SSMPDToast.show("تعذّر الحفظ: " + (e.message || e), "error"); });
    };
    var first = backdrop.querySelector("#mb-e-title"); if (first) first.focus();
  }

  function wireActions(el) {
    var me = window.SSMPDAuth.currentAdmin;
    el.querySelectorAll("[data-approve-plan]").forEach(function (btn) {
      btn.onclick = function () {
        window.SSMPDDb.approveMediaBuyerPlan(btn.getAttribute("data-approve-plan"), me.id).then(function () {
          window.SSMPDToast.show("تم اعتماد الخطة (بدون أي تنفيذ فعلي على Meta)");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الاعتماد: " + (e.message || e), "error"); });
      };
    });
    el.querySelectorAll("[data-reject-plan]").forEach(function (btn) {
      btn.onclick = function () {
        var reason = window.prompt("سبب الرفض (اختياري):") || "";
        window.SSMPDDb.rejectMediaBuyerPlan(btn.getAttribute("data-reject-plan"), me.id, reason).then(function () {
          window.SSMPDToast.show("تم رفض الخطة");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الرفض: " + (e.message || e), "error"); });
      };
    });
    el.querySelectorAll("[data-edit-plan]").forEach(function (btn) {
      btn.onclick = function () {
        var p = plans.filter(function (x) { return x.id === btn.getAttribute("data-edit-plan"); })[0];
        if (p) openEditPlanModal(p);
      };
    });
    el.querySelectorAll("[data-approve-action]").forEach(function (btn) {
      btn.onclick = function () {
        window.SSMPDDb.approveMediaBuyerAction(btn.getAttribute("data-approve-action"), me.id).then(function () {
          window.SSMPDToast.show("تم اعتماد الإجراء — بانتظار التنفيذ من الـexecution backend المستقبلي");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الاعتماد: " + (e.message || e), "error"); });
      };
    });
    el.querySelectorAll("[data-reject-action]").forEach(function (btn) {
      btn.onclick = function () {
        window.SSMPDDb.rejectMediaBuyerAction(btn.getAttribute("data-reject-action")).then(function () {
          window.SSMPDToast.show("تم رفض الإجراء");
          render(document.getElementById("view-container"));
        }).catch(function (e) { window.SSMPDToast.show("تعذّر الرفض: " + (e.message || e), "error"); });
      };
    });
    wireGotoContentButtons(el);
  }

  // ---------- Phase 2B: ربط وكيل Meta الخارجي (Ed25519 zero-secret pairing) ----------
  function pairingSectionHtml() {
    if (!canApprove()) return "";
    return '<div class="mbv-pane-h"><h2>ربط وكيل Meta</h2></div><div class="mbv-pair">' + halo("link", "violet") +
      '<div class="mbv-b"><p>كود ربط لمرة واحدة صالح <bdi class="mbv-num">10</bdi> دقايق بس — الوكيل الخارجي بيستخدمه مرة واحدة عشان يسجّل مفتاحه العام (Ed25519). الكود بيظهر هنا مرة واحدة بس ومش متخزن كنص صريح في القاعدة (هاش بس).</p>' +
      '<div class="mbv-pair-a"><button type="button" class="calm-btn primary" data-create-pairing-code>إنشاء كود ربط</button></div>' +
      '<div id="pairing-code-result"></div></div></div>';
  }
  var lastPairing = null; // {pairing_code, expires_at} — للاستخدام في "نسخ حزمة الربط" بس، مش متخزن

  // الروابط الحقيقية الحية بس — من نفس مصدر إعداد Supabase المستخدم فعليًا في
  // db.js (window.SSMPD_CONFIG.supabase.url)، أبدًا مش مكتوبة/متخمّنة يدويًا
  function realEdgeUrl(fnName) {
    var base = (window.SSMPD_CONFIG && window.SSMPD_CONFIG.supabase && window.SSMPD_CONFIG.supabase.url) || "";
    return base.replace(/\/+$/, "") + "/functions/v1/" + fnName;
  }

  function copyToClipboard(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(text);
    }
    var ta = document.createElement("textarea");
    ta.value = text; ta.style.position = "fixed"; ta.style.opacity = "0";
    document.body.appendChild(ta); ta.select();
    try { document.execCommand("copy"); } finally { document.body.removeChild(ta); }
    return Promise.resolve();
  }

  function wirePairingSection(el) {
    var btn = el.querySelector("[data-create-pairing-code]");
    if (!btn) return;
    btn.onclick = function () {
      btn.disabled = true;
      window.SSMPDDb.createMediaBuyerPairingCode().then(function (res) {
        btn.disabled = false;
        lastPairing = res;
        var out = el.querySelector("#pairing-code-result");
        if (!out) return;
        out.innerHTML = '<div class="mbv-code"><div class="mbv-code-v" dir="ltr">' + escapeHtml(res.pairing_code) + "</div>" +
          '<p class="mbv-code-w">⚠️ الكود ده بيظهر مرة واحدة بس دلوقتي — انسخه فورًا. صالح <bdi class="mbv-num">' + escapeHtml(res.expires_in_minutes || 10) + "</bdi> دقايق ومرة استخدام واحدة بس.</p>" +
          '<button type="button" class="calm-btn outline mbv-sm" data-copy-pairing-package>نسخ حزمة الربط</button></div>';
        wireCopyPackageButton(el);
      }).catch(function (e) {
        btn.disabled = false;
        window.SSMPDToast.show("تعذّر إنشاء كود الربط: " + (e.message || e), "error");
      });
    };
    wireCopyPackageButton(el);
  }

  function wireCopyPackageButton(el) {
    var copyBtn = el.querySelector("[data-copy-pairing-package]");
    if (!copyBtn) return;
    copyBtn.onclick = function () {
      if (!lastPairing) return;
      // النص بيتضمن بس: كود الربط + انتهاؤه + رابطَي الدالتين الحقيقيَين
      // (مش سرّيين) — أبدًا أي service_role/anon key/MEDIA_BUYER_AGENT_TOKEN/
      // مفتاح خاص
      var pkg = "PAIRING_CODE=" + lastPairing.pairing_code + "\n" +
        "PAIRING_EXPIRES_AT=" + lastPairing.expires_at + "\n" +
        "PAIRING_ENDPOINT=" + realEdgeUrl("media-buyer-pair") + "\n" +
        "PROPOSAL_ENDPOINT=" + realEdgeUrl("media-buyer-propose");
      copyToClipboard(pkg).then(function () {
        window.SSMPDToast.show("تم نسخ حزمة الربط — الصقها في شات Meta Claude");
      }).catch(function () {
        window.SSMPDToast.show("تعذّر النسخ — انسخ الكود يدويًا", "error");
      });
    };
  }

  // ---------- الشِل ----------
  function tabsHtml() {
    var pendingPlans = plans.filter(function (p) { return p.status === "pending_approval"; }).length;
    var recs = actions.filter(function (a) { return a.target_type || a.recommendation_type; }).length;
    var openEsc = escalations.filter(function (e) { return e.status === "open" || e.status === "reviewing"; }).length;
    var tabs = [["plans", "اقتراحات الحملات", pendingPlans, "warm"], ["recs", "توصيات الوكيل", recs, ""],
      ["esc", "حالات تحتاج مراجعة", openEsc, "hot"], ["live", "المراقبة الحية", 0, ""], ["history", "سجل القرارات", 0, ""]];
    if (canApprove()) tabs.push(["pair", "ربط وكيل Meta", 0, ""]);
    if (!tabs.some(function (t) { return t[0] === ui.tab; })) ui.tab = "plans";
    return '<div class="mbv-card mbv-bar"><div class="mbv-tabs-wrap"><div class="mbv-tabs mbx-tabs" role="tablist" aria-label="أقسام وكيل الإعلانات">' + tabs.map(function (t) {
      return '<button type="button" role="tab" class="mbv-tab' + (ui.tab === t[0] ? " on" : "") + '" aria-selected="' + (ui.tab === t[0]) + '" data-mbx-tab="' + t[0] + '">' + t[1] +
        (t[2] ? ' <span class="mbv-cnt' + (t[3] ? " " + t[3] : "") + '">' + t[2] + "</span>" : "") + "</button>";
    }).join("") + "</div></div></div>";
  }
  function tabBodyHtml(adRows) {
    var t = ui.tab;
    if (t === "plans") return planProposalsHtml();
    var inner = t === "recs" ? agentRecommendationsHtml()
      : t === "esc" ? escalationsSectionHtml()
      : t === "live" ? liveMonitoringHtml(adRows)
      : t === "history" ? decisionHistoryHtml()
      : pairingSectionHtml();
    return '<section class="mbv-card mbv-pane mbx-main mbv-t-' + t + '">' + inner + "</section>";
  }
  var NOTE_FULL = "لما تدوس «اعتماد» القرار بيتسجّل في الداشبورد بس. مفيش أي اتصال بـMeta ولا تنفيذ تلقائي دلوقتي — التنفيذ الفعلي على الإعلانات بيحصل بعدين من نظام تنفيذ منفصل (المرحلة الجاية).";
  function headerHtml() {
    var h = workerHealth(), lr = h.lastRun;
    return '<header class="mbv-card mbv-head mbx-bar">' +
      '<button type="button" class="calm-icon-btn mbx-back" data-mbx-back aria-label="رجوع" title="رجوع">' + ic("back") + "</button>" +
      '<div class="mbv-head-t"><h2>وكيل الإعلانات</h2><div class="mbv-head-s mbx-status">' + pill(h.label, h.tone) +
      '<span class="mbv-opt">آخر تشغيل ' + fmtWhen(lr && lr.started_at) + '</span><i class="mbv-dot mbv-opt" aria-hidden="true"></i><span>التشغيل الجاي (تقديري) ' + fmtWhen(h.nextEstimate) + "</span></div></div>" +
      '<div class="mbv-note"><button type="button" class="mbv-note-pill" data-mbx-note aria-expanded="' + ui.note + '">' + ic("info") + "الاعتماد هنا بيسجّل القرار بس — التنفيذ على Meta لسه يدوي</button>" +
      (ui.note ? '<div class="mbv-pop" role="dialog" aria-label="توضيح"><button type="button" class="calm-icon-btn mbv-pop-x" data-mbx-note-x aria-label="إغلاق" title="إغلاق">' + ic("x") + "</button><b>يعني إيه «اعتماد» هنا؟</b>" + NOTE_FULL + "</div>" : "") +
      "</div></header>";
  }
  function renderAll(el, adRows) {
    lastAdRows = adRows;
    if (ui.tab !== "live") ui.ad = -1;
    var sheet = ui.sheet === "summary" ? summarySheetHtml() : ui.sheet === "closeold" ? closeOldSheetHtml() : ui.sheet === "closegrp" ? closeGroupSheetHtml() : ui.sheet === "closeacts" ? closeActsSheetHtml() : (ui.ad >= 0 ? adSheetHtml(adRows) : "");
    // «التقرير اليومي للإعلانات» (المالك 2026-12-09): نفس كارت وتقرير «إعلانات ميتا» (content-ads-daily-report.js)، تحت الهيدر على طول
    el.innerHTML = '<div class="mbx-shell calm mbv" dir="rtl">' + headerHtml() + '<div id="mb-fresh"></div><div id="mb-daily"></div>' + statsHtml() + todoHtml() + tabsHtml() + tabBodyHtml(adRows) + sheet + "</div>";
    if (window.SSMPDAdsDaily) window.SSMPDAdsDaily.mountCard(el.querySelector("#mb-daily"), "mediabuyer");
    if (window.SSMPDAdsFresh) window.SSMPDAdsFresh.mountBar(el.querySelector("#mb-fresh"), function () { if (shellEl && shellEl.isConnected) render(shellEl); });
    wireActions(el);
    wireEscalationsActions(el);
    wirePairingSection(el);
    wireShell(el);
  }
  var lastAdRows = [], keyBound = false, shellEl = null;
  function closeTop() {
    if (ui.sheet) { ui.sheet = ""; return true; }
    if (ui.ad >= 0) { ui.ad = -1; return true; }
    if (ui.note) { ui.note = false; return true; }
    if (ui.tab === "plans" && ui.open && phoneView()) { ui.open = ""; ui.closed = true; return true; }
    return false;
  }
  function wireShell(el) {
    shellEl = el;
    var again = function () { renderAll(el, lastAdRows); };
    el.querySelectorAll("[data-mbx-liveold]").forEach(function (b) { b.onclick = function () { ui.liveOld = b.getAttribute("data-mbx-liveold") === "1"; ui.liveShown = 10; again(); }; });
    el.querySelectorAll("[data-mbx-go]").forEach(function (b) { b.onclick = function () { goTo(b.getAttribute("data-mbx-go")); again(); try { var t = el.querySelector(".mbx-main,.mbv-pane"); if (t && t.scrollIntoView && ui.sheet === "") t.scrollIntoView({ block: "start", behavior: "smooth" }); } catch (e) { /* no scroll */ } }; });
    el.querySelectorAll("[data-mbx-grp]").forEach(function (b) { b.onclick = function () { var g = escGroups(escOpen())[Number(b.getAttribute("data-mbx-grp"))]; if (g) { ui.grpOpen[g.key] = !ui.grpOpen[g.key]; again(); } }; });
    el.querySelectorAll("[data-mbx-grpmore]").forEach(function (b) { b.onclick = function () { var g = escGroups(escOpen())[Number(b.getAttribute("data-mbx-grpmore"))]; if (g) { ui.grpShown[g.key] = (ui.grpShown[g.key] || 10) + 10; again(); } }; });
    el.querySelectorAll("[data-mbx-closegrp]").forEach(function (b) { b.onclick = function () { var g = escGroups(escOpen())[Number(b.getAttribute("data-mbx-closegrp"))]; if (g) { ui.grpKey = g.key; ui.sheet = "closegrp"; again(); } }; });
    el.querySelectorAll("[data-mbx-closeacts]").forEach(function (b) { b.onclick = function () { ui.sheet = "closeacts"; again(); }; });
    var closer = function (goSel, noteSel, msgSel, run, done) {
      el.querySelectorAll(goSel).forEach(function (b) {
        b.onclick = function () {
          var note = (el.querySelector(noteSel) || {}).value || "", msg = el.querySelector(msgSel);
          if (note.trim().length < 3) { if (msg) msg.textContent = "اكتب ملاحظة القفل الأول"; return; }
          b.disabled = true; if (msg) msg.textContent = "بيقفل…";
          run(note.trim()).then(function (r) { ui.sheet = ""; if (window.SSMPDToast) window.SSMPDToast.show(done(r)); render(el); })
            .catch(function (e) { b.disabled = false; if (msg) msg.textContent = "تعذّر القفل: " + ((e && e.message) || e); });
        };
      });
    };
    closer("[data-mbx-closegrp-go]", "[data-mbx-closegrp-note]", "[data-mbx-closegrp-msg]", function (note) {
      var g = escGroups(escOpen()).filter(function (x) { return x.key === ui.grpKey; })[0];
      return window.SSMPDDb.closeMediaBuyerEscalations(g ? g.items.map(function (e) { return e.id; }) : [], note);
    }, function (r) { return "اتقفلت " + Number((r && r.closed) || 0).toLocaleString("en-US") + " حالة (محفوظة في السجل)"; });
    closer("[data-mbx-closeacts-go]", "[data-mbx-closeacts-note]", "[data-mbx-closeacts-msg]", function (note) { return window.SSMPDDb.closeOldMediaBuyerActions(OLD_ACT_DAYS, note); },
      function (r) { return "اتقفلت " + Number((r && r.closed) || 0).toLocaleString("en-US") + " توصية قديمة (محفوظة في السجل)"; });
    el.querySelectorAll("[data-mbx-closeold]").forEach(function (b) { b.onclick = function () { ui.sheet = "closeold"; again(); }; });
    el.querySelectorAll("[data-mbx-closeold-go]").forEach(function (b) {
      b.onclick = function () {
        var note = (el.querySelector("[data-mbx-closeold-note]") || {}).value || "", msg = el.querySelector("[data-mbx-closeold-msg]");
        if (note.trim().length < 3) { if (msg) msg.textContent = "اكتب ملاحظة القفل الأول"; return; }
        b.disabled = true; if (msg) msg.textContent = "بيقفل…";
        window.SSMPDDb.closeOldMediaBuyerEscalations(OLD_ESC_DAYS, note.trim()).then(function (r) {
          ui.sheet = ""; if (window.SSMPDToast) window.SSMPDToast.show("اتقفلت " + Number((r && r.closed) || 0).toLocaleString("en-US") + " حالة قديمة (محفوظة في السجل)"); render(el);
        }).catch(function (e) { b.disabled = false; if (msg) msg.textContent = "تعذّر القفل: " + ((e && e.message) || e); });
      };
    });
    el.querySelectorAll("[data-mbx-tab]").forEach(function (b) { b.onclick = function () { ui.tab = b.getAttribute("data-mbx-tab"); again(); }; });
    var on = el.querySelector("[data-mbx-tab].on"); if (on && on.scrollIntoView && on.parentNode.scrollWidth > on.parentNode.clientWidth) { var n = on.parentNode, br = on.getBoundingClientRect(), nr = n.getBoundingClientRect(); if (br.left < nr.left) n.scrollLeft -= (nr.left - br.left + 24); else if (br.right > nr.right) n.scrollLeft += (br.right - nr.right + 24); }
    el.querySelectorAll("[data-plan-filter]").forEach(function (b) { b.onclick = function () { ui.filter = b.getAttribute("data-plan-filter"); ui.open = ""; ui.closed = false; ui.shown = 10; again(); }; });
    el.querySelectorAll("[data-open-plan]").forEach(function (b) { b.onclick = function () { ui.open = b.getAttribute("data-open-plan"); ui.closed = false; again(); }; });
    el.querySelectorAll("[data-close-plan]").forEach(function (b) { b.onclick = function () { ui.open = ""; ui.closed = true; again(); }; });
    el.querySelectorAll("[data-mbx-more]").forEach(function (b) {
      b.onclick = function () { var k = b.getAttribute("data-mbx-more"); if (k === "plans") ui.shown += 10; else if (k === "live") ui.liveShown += 10; else ui.histShown += 20; again(); };
    });
    var bindSearch = function (sel, key, reset) {
      var inp = el.querySelector(sel); if (!inp) return;
      inp.oninput = function () { ui[key] = inp.value; reset(); var pos = inp.selectionStart; again(); var n2 = el.querySelector(sel); if (n2) { n2.focus(); try { n2.setSelectionRange(pos, pos); } catch (e) { /* type=search */ } } };
    };
    bindSearch("[data-mbx-plan-search]", "q", function () { ui.shown = 10; ui.open = ""; ui.closed = false; });
    bindSearch("[data-mbx-live-search]", "liveQ", function () { ui.liveShown = 10; });
    el.querySelectorAll("[data-mbx-ad]").forEach(function (b) { b.onclick = function () { ui.ad = Number(b.getAttribute("data-mbx-ad")); again(); }; });
    el.querySelectorAll("[data-mbx-summary]").forEach(function (b) { b.onclick = function () { ui.sheet = "summary"; again(); }; });
    el.querySelectorAll("[data-mbx-sheet-x]").forEach(function (b) { b.onclick = function () { ui.sheet = ""; ui.ad = -1; again(); }; });
    el.querySelectorAll("[data-mbx-scrim]").forEach(function (s) {
      s.addEventListener("click", function (e) { if (e.target !== s) return; if (s.getAttribute("data-mbx-scrim") === "plan") { ui.open = ""; ui.closed = true; } else { ui.sheet = ""; ui.ad = -1; } again(); });
    });
    el.querySelectorAll("[data-mbx-note]").forEach(function (b) { b.onclick = function () { ui.note = !ui.note; again(); }; });
    el.querySelectorAll("[data-mbx-note-x]").forEach(function (b) { b.onclick = function () { ui.note = false; again(); }; });
    el.querySelectorAll("[data-mbx-back]").forEach(function (b) {
      b.onclick = function () {
        if (closeTop()) { again(); return; }
        if (ui.tab !== "plans") { ui.tab = "plans"; again(); return; }
        if (window.SSMPDBackNav && window.SSMPDBackNav.back) window.SSMPDBackNav.back();
      };
    });
    if (!keyBound) {
      keyBound = true;
      document.addEventListener("keydown", function (e) {
        if (e.key !== "Escape" || !shellEl || !shellEl.querySelector(".mbx-shell") || document.querySelector(".mbx-modal")) return;
        if (closeTop()) { e.preventDefault(); renderAll(shellEl, lastAdRows); }
      });
    }
  }

  function render(el) {
    el.innerHTML = '<div class="loading">بيحمّل وكيل الإعلانات…</div>';
    Promise.all([
      window.SSMPDDb.listMediaBuyerPlans(),
      window.SSMPDDb.listMediaBuyerActions(),
      window.SSMPDDb.listMetaAdPerformance().catch(function () { return []; }),
      window.SSMPDDb.listContentItems().catch(function () { return []; }),
      window.SSMPDDb.listMediaBuyerWorkerRuns().catch(function () { return []; }),
      window.SSMPDDb.listMediaBuyerEscalations().catch(function () { return []; }),
      window.SSMPDAdsFresh ? window.SSMPDAdsFresh.load() : Promise.resolve(null)
    ]).then(function (res) {
      plans = res[0] || []; actions = res[1] || [];
      contentItems = res[3] || [];
      contentById = {};
      contentItems.forEach(function (c) { contentById[c.id] = c; });
      workerRuns = res[4] || []; escalations = res[5] || [];
      if (window.SSMPDAdsFresh) window.SSMPDAdsFresh.calibrate(res[2] || []);
      renderAll(el, res[2] || []);
    }).catch(function (e) {
      el.innerHTML = '<div class="section"><p style="color:var(--c-negative);">تعذّر تحميل وكيل الإعلانات: ' + escapeHtml(e.message || e) + '</p></div>';
    });
  }

  window.SSMPDRenderMediaBuyer = { render: render };
})();
