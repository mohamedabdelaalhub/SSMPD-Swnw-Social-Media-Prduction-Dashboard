/* SSMPD — Media Buyer Control Center (قسم ٣٨ — Phase 1)
   لوحة تحكم/اعتماد بشري بس. مفيش أي اتصال بـMeta API هنا خالص، ومفيش أي
   تنفيذ فعلي على Meta — "اعتماد" في المرحلة دي بيغيّر حالة الاعتماد في
   Supabase بس. الوكيل الخارجي (Claude Media Buyer) هو اللي هيضيف خطط/
   actions لاحقًا (عن طريق مفتاح service_role — بيتخطى RLS)، واللوحة هنا
   بتعرضها وتسمح للمدير العام/السوبر أدمن يعتمدوا/يرفضوا بس. */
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

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function fmtMoney(n) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 2 }) + " ج.م"; }
  function fmtNum(n) { return n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 0 }); }
  function fmtDateTime(d) {
    if (!d) return "—";
    // Isolated left-to-right so «11/29/2026, 01:04 PM» doesn't flip inside Arabic text (owner 2026-11-29 redesign).
    try { return '<bdi dir="ltr">' + new Date(d).toLocaleString("en-US", { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }) + "</bdi>"; }
    catch (e) { return escapeHtml(d); }
  }
  function statusLabel(s) { return STATUS_LABELS[s] || s || "—"; }
  function kpiCard(label, value) {
    return '<div class="kpi-card"><div class="label">' + label + '</div><div class="value small">' + value + '</div></div>';
  }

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
    var color = "red", label = "🔴 متوقف/خطأ";
    if (lastRun && lastRun.status === "failed" && lastRun.id === (workerRuns[0] && workerRuns[0].id)) {
      color = "red"; label = "🔴 متوقف/خطأ";
    }
    if (hoursSince <= 4) { color = "green"; label = "🟢 يعمل"; }
    else if (hoursSince <= 7) { color = "yellow"; label = "🟡 متأخر"; }
    else { color = "red"; label = "🔴 متوقف/خطأ"; }
    if (lastRun && lastRun.status === "failed") { color = "red"; label = "🔴 متوقف/خطأ"; }
    var nextEstimate = lastSuccess ? new Date(new Date(lastSuccess.started_at).getTime() + 3 * 3600000) : null;
    return { lastRun: lastRun, lastSuccess: lastSuccess, color: color, label: label, nextEstimate: nextEstimate };
  }

  function workerHealthSectionHtml() {
    var h = workerHealth();
    var colorVar = h.color === "green" ? "var(--c-positive)" : h.color === "yellow" ? "#c98a00" : "var(--c-negative,#D0402A)";
    var lr = h.lastRun, ls = h.lastSuccess;
    return '<div class="section"><h3>حالة وكيل الإعلانات</h3>' +
      '<div style="font-size:16px;font-weight:bold;color:' + colorVar + ';margin-bottom:8px;">' + h.label + '</div>' +
      '<div class="kpi-grid">' +
      kpiCard("آخر تشغيل", lr ? fmtDateTime(lr.started_at) : "—") +
      kpiCard("آخر اتصال ناجح", ls ? fmtDateTime(ls.started_at) : "—") +
      kpiCard("وقت التشغيل القادم (تقديري)", h.nextEstimate ? fmtDateTime(h.nextEstimate) : "—") +
      kpiCard("Campaigns", ls ? fmtNum(ls.campaigns_checked) : "—") +
      kpiCard("Adsets", ls ? fmtNum(ls.adsets_checked) : "—") +
      kpiCard("Ads", ls ? fmtNum(ls.ads_checked) : "—") +
      kpiCard("Insight rows", ls ? fmtNum(ls.insight_rows) : "—") +
      kpiCard("توصيات جديدة", ls ? fmtNum(ls.recommendations_created) : "—") +
      kpiCard("مكرّرة (اتخطّت)", ls ? fmtNum(ls.recommendations_skipped_duplicate) : "—") +
      kpiCard("تصعيدات", fmtNum(escalations.filter(function (e) { return e.status === "open"; }).length)) +
      '</div>' +
      (lr && lr.status === "failed" ? '<div style="margin-top:8px;font-size:12px;color:var(--c-negative);">آخر تشغيل فشل: ' + escapeHtml(lr.error_code || "") + (lr.error_message ? (" — " + escapeHtml(lr.error_message)) : "") + '</div>' : "") +
      '</div>';
  }

  // ---------- Phase 3D: حالات تحتاج مراجعة (تصعيدات) ----------
  var ESCALATION_STATUS_LABELS = { open: "مفتوحة", reviewing: "قيد المراجعة", resolved: "تم الحل", dismissed: "مرفوضة" };
  function escalationsSectionHtml() {
    var open = escalations.filter(function (e) { return e.status === "open" || e.status === "reviewing"; });
    if (!open.length) return "<div class=\"section\"><h3> <!--ssmpd-i18n:%D8%AD%D8%A7%D9%84%D8%A7%D8%AA%20%D8%AA%D8%AD%D8%AA%D8%A7%D8%AC%20%D9%85%D8%B1%D8%A7%D8%AC%D8%B9%D8%A9-->حالات تحتاج مراجعة</h3><p style=\"color:var(--c-muted);font-size:13px;\">لا يوجد حالات مفتوحة حاليًا.</p></div>";
    var can = canApprove();
    var html = "<div class=\"section\"><h3> <!--ssmpd-i18n:%D8%AD%D8%A7%D9%84%D8%A7%D8%AA%20%D8%AA%D8%AD%D8%AA%D8%A7%D8%AC%20%D9%85%D8%B1%D8%A7%D8%AC%D8%B9%D8%A9-->حالات تحتاج مراجعة</h3>";
    open.forEach(function (e) {
      html += '<div style="border:1px solid var(--c-border);border-radius:8px;padding:10px;margin-bottom:10px;">' +
        '<div style="display:flex;justify-content:space-between;flex-wrap:wrap;gap:6px;">' +
        '<div><strong>' + escapeHtml(e.objective || "—") + '</strong> — Meta ID: ' + escapeHtml(e.target_platform_id || "—") + '</div>' +
        '<div style="font-size:12px;color:var(--c-muted);">' + fmtDateTime(e.created_at) + ' — ' + (ESCALATION_STATUS_LABELS[e.status] || e.status) + '</div>' +
        '</div>' +
        '<div style="font-size:13px;margin-top:6px;">KPI مرشّح: ' + escapeHtml(e.kpi_candidate || "—") + '</div>' +
        '<div style="font-size:13px;margin-top:4px;">السبب: ' + escapeHtml(e.reason) + '</div>' +
        (e.metrics_snapshot ? '<div style="font-size:12px;color:var(--c-muted);margin-top:4px;">المؤشرات: ' + escapeHtml(JSON.stringify(e.metrics_snapshot)) + '</div>' : "") +
        (e.historical_evidence ? '<div style="font-size:12px;color:var(--c-muted);margin-top:4px;">الدليل التاريخي: ' + escapeHtml(JSON.stringify(e.historical_evidence)) + '</div>' : "") +
        (can ? (
          '<div style="margin-top:8px;display:flex;gap:6px;flex-wrap:wrap;align-items:center;">' +
          (e.status === "open" ? '<button class="btn ghost sm" data-esc-reviewing="' + e.id + '">تحت المراجعة</button>' : "") +
          '<input type="text" class="esc-notes" data-esc-notes-for="' + e.id + '" placeholder="ملاحظات الحل (مطلوبة للحل/الرفض)" style="flex:1;min-width:180px;">' +
          '<button class="btn sm" data-esc-resolve="' + e.id + '">حل</button>' +
          '<button class="btn ghost sm" data-esc-dismiss="' + e.id + "\"> <!--ssmpd-i18n:%D8%B1%D9%81%D8%B6-->رفض</button>" +
          '</div>'
        ) : "") +
        '</div>';
    });
    html += '</div>';
    return html;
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

  function canApprove() {
    var me = window.SSMPDAuth.currentAdmin;
    return window.SSMPDRoles.canApproveMediaBuyer(me);
  }

  function contentLinkHtml(id) {
    if (!id || !contentById[id]) return "—";
    return '<button class="btn ghost sm" data-goto-content="' + id + '" style="font-size:10px;padding:2px 6px;">' + escapeHtml(contentById[id].title) + '</button>';
  }
  function wireGotoContentButtons(root) {
    if (!window.SSMPDGotoContent) return;
    root.querySelectorAll("[data-goto-content]").forEach(function (btn) {
      btn.onclick = function () { window.SSMPDGotoContent(btn.getAttribute("data-goto-content")); };
    });
  }

  // ---------- (A) ملخص تنفيذي ----------
  function execSummaryHtml() {
    var activePlans = plans.filter(function (p) { return ["approved", "executing", "live"].indexOf(p.status) !== -1; }).length;
    var pendingApprovals = plans.filter(function (p) { return p.status === "pending_approval"; }).length
      + actions.filter(function (a) { return a.status === "proposed"; }).length;
    var approvedWaiting = actions.filter(function (a) { return a.status === "approved"; }).length;
    var live = plans.filter(function (p) { return p.status === "live"; }).length;
    var recommendedPauses = actions.filter(function (a) { return /pause/.test(a.action_type) && a.status === "proposed"; }).length;
    var recommendedScales = actions.filter(function (a) { return /increase_budget|resume/.test(a.action_type) && a.status === "proposed"; }).length;
    var totalSpendPlanned = plans.reduce(function (s, p) { return s + (Number(p.total_budget) || 0); }, 0);
    var h = workerHealth();
    return '<div class="kpi-grid">' +
      kpiCard("خطط نشطة", fmtNum(activePlans)) +
      kpiCard("بانتظار الاعتماد", fmtNum(pendingApprovals)) +
      kpiCard("actions معتمدة بانتظار التنفيذ", fmtNum(approvedWaiting)) +
      kpiCard("حملات شغّالة", fmtNum(live)) +
      kpiCard("موصى بإيقافها", fmtNum(recommendedPauses)) +
      kpiCard("موصى بتوسيعها", fmtNum(recommendedScales)) +
      kpiCard("إجمالي الميزانيات المخططة", fmtMoney(totalSpendPlanned)) +
      kpiCard("آخر اتصال ناجح للـWorker", h.lastSuccess ? fmtDateTime(h.lastSuccess.started_at) : "—") +
      kpiCard("Ads اتفحصت (آخر تشغيل)", h.lastSuccess ? fmtNum(h.lastSuccess.ads_checked) : "—") +
      kpiCard("توصيات جديدة (آخر تشغيل)", h.lastSuccess ? fmtNum(h.lastSuccess.recommendations_created) : "—") +
      kpiCard("تصعيدات مفتوحة", fmtNum(escalations.filter(function (e) { return e.status === "open"; }).length)) +
      kpiCard("حالة الـWorker", h.label) +
      '</div>';
  }

  // ---------- (B) اقتراحات الحملات ----------
  // Owner 2026-11-29 («انشرها», mockup docs/ui-references/mockups/social-mediabuyer-expert.html): plans as a short list
  // (filter by status) → the chosen plan's details with the decision bar (اعتماد / رفض / تعديل, ✕). Same fields, same
  // buttons, same roles as the old cards.
  var ui = { tab: "plans", filter: "", open: "", closed: false };
  var PLAN_FILTERS = [["pending_approval", "بانتظار الاعتماد"], ["approved", "معتمدة"], ["rejected", "مرفوضة"], ["all", "الكل"]];
  var APPROVED_LIKE = ["approved", "executing", "live", "paused", "completed"];
  function planMatches(p, f) {
    if (f === "all") return true;
    if (f === "approved") return APPROVED_LIKE.indexOf(p.status) !== -1;
    return p.status === f;
  }
  function badgeClass(s) {
    if (s === "pending_approval" || s === "proposed") return "b-new";
    if (APPROVED_LIKE.indexOf(s) !== -1 || s === "executed") return "b-ok";
    if (s === "rejected" || s === "failed" || s === "cancelled") return "b-bad";
    return "b-mute";
  }
  function calmTone(s) { var b = badgeClass(s); return b === "b-new" ? "orange" : b === "b-ok" ? "green" : b === "b-bad" ? "red" : ""; }
  function planBadge(p) { return '<span class="mbx-badge calm-status ' + calmTone(p.status) + " " + badgeClass(p.status) + '">' + statusLabel(p.status) + "</span>"; }
  function planSub(p) { return (p.brand ? escapeHtml(p.brand) + " · " : "") + (p.specialty ? escapeHtml(p.specialty) + " · " : "") + escapeHtml(p.objective); }
  function planActionsHtml(p) {
    var canAct = canApprove() && p.status === "pending_approval";
    return canAct
      ? '<button class="btn ghost sm mbx-quiet" data-edit-plan="' + p.id + '"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button><span class="mbx-grow"></span>' +
        '<button class="btn ghost sm mbx-danger" data-reject-plan="' + p.id + '"> <!--ssmpd-i18n:%D8%B1%D9%81%D8%B6-->رفض</button> ' +
        '<button class="btn sm mbx-primary" data-approve-plan="' + p.id + '"> <!--ssmpd-i18n:%D8%A7%D8%B9%D8%AA%D9%85%D8%A7%D8%AF-->اعتماد</button>'
      : (canApprove() ? '<button class="btn ghost sm mbx-quiet" data-edit-plan="' + p.id + '"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>' : "");
  }
  function planRowHtml(p) {
    return '<button type="button" class="mbx-row' + (p.id === ui.open ? " on" : "") + '" data-open-plan="' + p.id + '" aria-pressed="' + (p.id === ui.open) + '">' +
      '<span class="mbx-row-top"><b>' + escapeHtml(p.title) + "</b>" + planBadge(p) + "</span>" +
      "<small>" + planSub(p) + "</small>" +
      '<span class="mbx-money">' + fmtMoney(p.daily_budget) + " يوميًا · " + fmtMoney(p.total_budget) + " إجمالي</span></button>";
  }
  function planDetailHtml(p) {
    if (!p) return '<div class="mbx-empty"><b>اختار خطة من القايمة</b><p>تفاصيلها وأزرار القرار بتظهر هنا.</p></div>';
    var acts = planActionsHtml(p);
    return '<div class="mbx-dh"><span class="mbx-dh-t"><b>' + escapeHtml(p.title) + "</b><small>" + planSub(p) + "</small></span>" + planBadge(p) +
      '<button type="button" class="mbx-ibtn" data-close-plan aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      '<div class="mbx-db">' +
      '<dl class="mbx-mini"><div><dt>الميزانية اليومية</dt><dd>' + fmtMoney(p.daily_budget) + "</dd></div>" +
      "<div><dt>الإجمالية</dt><dd>" + fmtMoney(p.total_budget) + " <small>(" + escapeHtml(p.currency || "EGP") + ")</small></dd></div>" +
      '<div><dt>الفترة</dt><dd class="mbx-period"><bdi dir="ltr">' + (p.start_date || "—") + " → " + (p.end_date || "—") + "</bdi></dd></div></dl>" +
      '<div class="mbx-prose"><h3>المحتوى/الكرييتف</h3><p>' + (p.content_item_id ? contentLinkHtml(p.content_item_id) : (p.creative_group_id ? escapeHtml(p.creative_group_id) : "—")) + "</p></div>" +
      (p.targeting_summary ? '<div class="mbx-prose"><h3>الاستهداف</h3><p>' + escapeHtml(p.targeting_summary) + "</p></div>" : "") +
      (p.strategy_summary ? '<div class="mbx-prose"><h3>الاستراتيجية</h3><p>' + escapeHtml(p.strategy_summary) + "</p></div>" : "") +
      (p.rationale ? '<div class="mbx-prose mbx-why"><h3>ليه Claude بيرشحها</h3><p>' + escapeHtml(p.rationale) + "</p></div>" : "") +
      '<div class="mbx-meta"><span>الثقة: ' + escapeHtml(p.agent_confidence || "—") + "</span><span>مقترحة من: " + escapeHtml(p.proposed_by) + "</span></div>" +
      (p.status === "rejected" && p.rejection_reason ? '<div class="mbx-reject-reason">سبب الرفض: ' + escapeHtml(p.rejection_reason) + "</div>" : "") +
      "</div>" + (acts ? '<div class="mbx-decide">' + acts + "</div>" : "");
  }
  function phoneView() { return !!(window.matchMedia && window.matchMedia("(max-width: 760px)").matches); }
  function planProposalsHtml() {
    if (!plans.length) return '<section class="mbx-pane mbx-main"><p class="mbx-none">لا توجد خطط مقترحة حالياً.</p></section>';
    if (!ui.filter) ui.filter = plans.some(function (p) { return p.status === "pending_approval"; }) ? "pending_approval" : "all";
    var list = plans.filter(function (p) { return planMatches(p, ui.filter); });
    if (ui.open && !plans.some(function (p) { return p.id === ui.open; })) ui.open = "";
    if (!ui.open && !ui.closed && !phoneView() && list.length) ui.open = list[0].id;
    var open = plans.filter(function (p) { return p.id === ui.open; })[0];
    var seg = '<div class="mbx-seg" role="tablist">' + PLAN_FILTERS.map(function (f) {
      var n = f[0] === "pending_approval" ? plans.filter(function (p) { return p.status === "pending_approval"; }).length : 0;
      return '<button type="button" role="tab" class="' + (ui.filter === f[0] ? "on" : "") + '" aria-selected="' + (ui.filter === f[0]) + '" data-plan-filter="' + f[0] + '">' + f[1] + (n ? ' <span class="mbx-n">' + n + "</span>" : "") + "</button>";
    }).join("") + "</div>";
    return '<section class="mbx-pane mbx-list" aria-label="اقتراحات الحملات"><div class="mbx-lh">' + seg + "</div>" +
      (list.length ? list.map(planRowHtml).join("") : '<p class="mbx-none">مفيش خطط بالحالة دي.</p>') + "</section>" +
      '<section class="mbx-pane mbx-detail" aria-label="تفاصيل الخطة">' + planDetailHtml(open) + "</section>";
  }

  // ---------- (C) توصيات الوكيل (Agent Recommendations) — actions على حملات/مجموعات/إعلانات قائمة ----------
  function actionCardHtml(a) {
    var canAct = canApprove() && a.status === "proposed";
    var payload = a.proposed_payload || {};
    var budgetChange = (payload.new_budget != null) ? ("الميزانية الجديدة المقترحة: " + fmtMoney(payload.new_budget)) :
      (payload.budget_change_pct != null ? ("نسبة التغيير: " + payload.budget_change_pct + "%") : "");
    // العنوان: recommendation_type (SCALE/HOLD/RETEST/PAUSE/CREATE) لو موجود، وإلا اسم action_type التنفيذي القديم
    var titleHtml = a.recommendation_type
      ? (RECOMMENDATION_LABELS[a.recommendation_type] || escapeHtml(a.recommendation_type))
      : (ACTION_LABELS[a.action_type] || escapeHtml(a.action_type));
    // HOLD/RETEST توصيات استشارية بس (مفيش action_type تنفيذي معاها) — نوضح ده صراحة، الاعتماد هنا معناه "اتفقنا على التوصية" مش تنفيذ فعلي
    var isAdvisoryOnly = !a.action_type && a.recommendation_type;
    return '<div class="section" style="margin-bottom:10px;">' +
      '<div style="display:flex;justify-content:space-between;flex-wrap:wrap;gap:8px;">' +
      '<div><strong>' + titleHtml + '</strong>' + (a.action_type ? ' <span style="font-size:11px;color:var(--c-muted);">(' + (ACTION_LABELS[a.action_type] || escapeHtml(a.action_type)) + ')</span>' : '') +
      ' — <span style="font-size:11px;color:var(--c-muted);">' + statusLabel(a.status) + '</span></div>' +
      (canAct ? '<div><button class="btn sm" data-approve-action="' + a.id + "\"> <!--ssmpd-i18n:%D8%A7%D8%B9%D8%AA%D9%85%D8%A7%D8%AF-->اعتماد</button> " +
        '<button class="btn ghost sm" data-reject-action="' + a.id + "\"> <!--ssmpd-i18n:%D8%B1%D9%81%D8%B6-->رفض</button></div>" : '') +
      '</div>' +
      (isAdvisoryOnly ? '<div style="font-size:11px;color:var(--c-muted);margin-top:4px;">توصية استشارية بس — مفيش تعديل فعلي على Meta مرتبط بيها.</div>' : '') +
      '<div style="font-size:12px;color:var(--c-muted);margin-top:4px;">الهدف: ' + escapeHtml(a.target_type || "—") +
      (a.target_platform_id ? " (" + escapeHtml(a.target_platform_id) + ")" : "") + '</div>' +
      (budgetChange ? '<div style="margin-top:6px;font-size:13px;">' + escapeHtml(budgetChange) + '</div>' : "") +
      (a.reason ? '<div style="margin-top:6px;font-size:13px;"><b>السبب:</b> ' + escapeHtml(a.reason) + '</div>' : "") +
      '</div>';
  }
  function agentRecommendationsHtml() {
    // actions على حملات/مجموعات/إعلانات قائمة فعلاً (target_type)، أو أي توصية استشارية (recommendation_type — بما فيها HOLD/RETEST من غير target_type)
    var recs = actions.filter(function (a) { return a.target_type || a.recommendation_type; });
    if (!recs.length) return '<p style="color:var(--c-muted);font-size:13px;">لا توجد توصيات حالياً.</p>';
    return recs.map(actionCardHtml).join("");
  }

  // ---------- (D) المراقبة الحية — من vw_meta_ad_performance (بيانات فعلية موجودة بالفعل) ----------
  function liveMonitoringHtml(adRows) {
    if (!adRows.length) return '<p style="color:var(--c-muted);font-size:13px;">لا توجد بيانات أداء حالياً.</p>';
    var html = '<div style="max-height:340px;overflow:auto;"><table class="simple"><thead><tr>' +
      "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D9%85%D9%84%D8%A9-->الحملة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AC%D9%85%D9%88%D8%B9%D8%A9%20%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86%D9%8A%D8%A9-->المجموعة الإعلانية</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86-->الإعلان</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%88%D8%B5%D9%88%D9%84-->الوصول</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B8%D9%87%D9%88%D8%B1-->الظهور</th>" +
      "<th> <!--ssmpd-i18n:%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A7%D8%AA-->محادثات</th><th>Leads</th><th> <!--ssmpd-i18n:%D8%AA%D9%83%D9%84%D9%81%D8%A9%20%D8%A7%D9%84%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A9-->تكلفة المحادثة</th><th>CPL</th><th>CTR</th><th>CPC</th><th>CPM</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th>" +
      "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AD%D8%AA%D9%88%D9%89%20%D8%A7%D9%84%D9%85%D8%B1%D8%AA%D8%A8%D8%B7-->المحتوى المرتبط</th></tr></thead><tbody>";
    adRows.forEach(function (r) {
      html += '<tr><td>' + escapeHtml(r.campaign_name) + '</td><td>' + escapeHtml(r.adset_name) + '</td><td style="font-size:11px;">' + escapeHtml(r.ad_name) + '</td>' +
        '<td>' + fmtMoney(r.spend) + '</td><td>' + fmtNum(r.reach) + '</td><td>' + fmtNum(r.impressions) + '</td>' +
        '<td>' + fmtNum(r.msg_conv) + '</td><td>' + fmtNum(r.leads) + '</td>' +
        '<td>' + (r.cost_per_msg_conv == null ? "—" : fmtMoney(r.cost_per_msg_conv)) + '</td>' +
        '<td>' + (r.cost_per_lead == null ? "—" : fmtMoney(r.cost_per_lead)) + '</td>' +
        '<td>' + (r.ctr == null ? "—" : r.ctr) + '</td><td>' + (r.cpc == null ? "—" : fmtMoney(r.cpc)) + '</td><td>' + (r.cpm == null ? "—" : fmtMoney(r.cpm)) + '</td>' +
        '<td>' + escapeHtml(r.status) + '</td><td>' + (r.content_id ? contentLinkHtml(r.content_id) : "—") + '</td></tr>';
    });
    html += '</tbody></table></div>';
    return html;
  }

  // ---------- (E) سجل القرارات (Decision History) ----------
  function decisionHistoryHtml() {
    var events = [];
    plans.forEach(function (p) {
      events.push({ t: p.created_at, text: "Claude اقترح خطة «" + p.title + "»" });
      if (p.approved_at) events.push({ t: p.approved_at, text: "تم اعتماد خطة «" + p.title + "»" });
      if (p.rejected_at) events.push({ t: p.rejected_at, text: "تم رفض خطة «" + p.title + "»" + (p.rejection_reason ? (" — " + p.rejection_reason) : "") });
    });
    actions.forEach(function (a) {
      events.push({ t: a.created_at, text: "Claude اقترح: " + (ACTION_LABELS[a.action_type] || a.action_type) });
      if (a.approved_at) events.push({ t: a.approved_at, text: "تم اعتماد: " + (ACTION_LABELS[a.action_type] || a.action_type) });
      if (a.executed_at) events.push({ t: a.executed_at, text: "تم التنفيذ فعليًا على Meta: " + (ACTION_LABELS[a.action_type] || a.action_type) });
    });
    events.sort(function (x, y) { return new Date(y.t) - new Date(x.t); });
    if (!events.length) return '<p style="color:var(--c-muted);font-size:13px;">لا يوجد سجل بعد.</p>';
    return '<div style="max-height:300px;overflow:auto;">' + events.slice(0, 60).map(function (e) {
      return '<div style="padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
        '<span style="color:var(--c-muted);">' + fmtDateTime(e.t) + '</span> — ' + escapeHtml(e.text) + '</div>';
    }).join("") + '</div>';
  }

  // ---------- تعديل خطة (نص/ميزانية/تواريخ) ----------
  function openEditPlanModal(p) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop calm mbx-modal";
    backdrop.innerHTML = '<div class="modal"><button type="button" class="modal-close" id="mb-e-x" aria-label="إغلاق" title="إغلاق">✕</button>' +
      '<span class="calm-halo" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M4 20h4L18.5 9.5a2.1 2.1 0 0 0-4-4L4 16v4z"/><path d="M13.5 6.5l4 4"/></svg></span><h3>تعديل خطة</h3>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%86%D9%88%D8%A7%D9%86-->العنوان</label><input id=\"mb-e-title\" value=\"" + escapeHtml(p.title) + '"></div>' +
      '<div class="field"><label>الميزانية اليومية</label><input id="mb-e-daily" type="number" value="' + (p.daily_budget || "") + '"></div>' +
      '<div class="field"><label>الميزانية الإجمالية</label><input id="mb-e-total" type="number" value="' + (p.total_budget || "") + '"></div>' +
      '<div class="field"><label>ملخص الاستهداف</label><textarea id="mb-e-targeting">' + escapeHtml(p.targeting_summary || "") + '</textarea></div>' +
      '<div class="field"><label>ملخص الاستراتيجية</label><textarea id="mb-e-strategy">' + escapeHtml(p.strategy_summary || "") + '</textarea></div>' +
      "<div class=\"mbx-mfoot\"><button class=\"btn\" id=\"mb-e-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button> <button class=\"btn ghost\" id=\"mb-e-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div>" +
      '</div>';
    document.body.appendChild(backdrop);
    backdrop.querySelector("#mb-e-cancel").onclick = function () { backdrop.remove(); };
    backdrop.querySelector("#mb-e-x").onclick = function () { backdrop.remove(); };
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
        backdrop.remove();
        render(document.getElementById("view-container"));
      }).catch(function (e) { window.SSMPDToast.show("تعذّر الحفظ: " + (e.message || e), "error"); });
    };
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
    return '<div class="section"><h3>ربط وكيل Meta</h3>' +
      '<p style="font-size:12px;color:var(--c-muted);">كود ربط لمرة واحدة صالح ١٠ دقايق بس — الوكيل الخارجي بيستخدمه مرة واحدة عشان يسجّل مفتاحه العام (Ed25519). الكود بيظهر هنا مرة واحدة بس ومش متخزن كنص صريح في القاعدة (هاش بس).</p>' +
      '<button class="btn primary sm" data-create-pairing-code>إنشاء كود ربط</button>' +
      '<div id="pairing-code-result" style="margin-top:10px;"></div>' +
      '</div>';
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
        out.innerHTML = '<div style="background:var(--c-bg-soft,#f3f3f3);border:1px solid var(--c-border,#ddd);border-radius:6px;padding:10px;">' +
          '<div style="font-family:monospace;font-size:14px;font-weight:bold;user-select:all;">' + escapeHtml(res.pairing_code) + '</div>' +
          '<div style="font-size:11px;color:var(--c-negative);margin-top:6px;">⚠️ الكود ده بيظهر مرة واحدة بس دلوقتي — انسخه فورًا. صالح ' + (res.expires_in_minutes || 10) + ' دقايق ومرة استخدام واحدة بس.</div>' +
          '<button class="btn ghost sm" data-copy-pairing-package style="margin-top:8px;">نسخ حزمة الربط</button>' +
          '</div>';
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

  // Owner 2026-11-29 («انشرها», mockup social-mediabuyer-expert.html): one work surface — top bar (title, agent status,
  // back arrow far left), the six sections as tabs with counts, the phase-1 note, then the section's own pane(s) and a
  // summary column («ملخص تنفيذي» + «حالة وكيل الإعلانات»). Every section, field, button and permission is the same as before.
  function fmtWhen(d) {
    if (!d) return "—";
    var x = new Date(d), now = new Date();
    if (x.toDateString() === now.toDateString()) { try { return '<bdi dir="ltr">' + x.toLocaleTimeString("en-US", { hour: "2-digit", minute: "2-digit" }) + "</bdi>"; } catch (e) { return fmtDateTime(d); } }
    return fmtDateTime(d);
  }
  function tabsHtml() {
    var pendingPlans = plans.filter(function (p) { return p.status === "pending_approval"; }).length;
    var recs = actions.filter(function (a) { return a.target_type || a.recommendation_type; }).length;
    var openEsc = escalations.filter(function (e) { return e.status === "open" || e.status === "reviewing"; }).length;
    var tabs = [["plans", "اقتراحات الحملات", pendingPlans, "warm"], ["recs", "توصيات الوكيل (Scale / Hold / Retest / Pause)", recs, ""],
      ["esc", "حالات تحتاج مراجعة", openEsc, "hot"], ["live", "المراقبة الحية", 0, ""], ["history", "سجل القرارات", 0, ""]];
    if (canApprove()) tabs.push(["pair", "ربط وكيل Meta", 0, ""]);
    if (!tabs.some(function (t) { return t[0] === ui.tab; })) ui.tab = "plans";
    return '<div class="mbx-tabs" role="tablist" aria-label="أقسام وكيل الإعلانات">' + tabs.map(function (t) {
      return '<button type="button" role="tab" class="mbx-tab' + (ui.tab === t[0] ? " on" : "") + '" aria-selected="' + (ui.tab === t[0]) + '" data-mbx-tab="' + t[0] + '">' + t[1] +
        (t[2] ? ' <span class="mbx-count' + (t[3] ? " " + t[3] : "") + '">' + t[2] + "</span>" : "") + "</button>";
    }).join("") + "</div>";
  }
  function railHtml() {
    return '<aside class="mbx-pane mbx-rail" aria-label="ملخص">' +
      '<div class="section mbx-blk"><h3>وكيل الإعلانات — ملخص تنفيذي</h3>' + execSummaryHtml() + "</div>" +
      workerHealthSectionHtml().replace('<div class="section">', '<div class="section mbx-blk">') + "</aside>";
  }
  function tabBodyHtml(adRows) {
    var t = ui.tab;
    if (t === "plans") return planProposalsHtml();
    var inner = t === "recs" ? '<div class="section"><h3>توصيات الوكيل (Scale / Hold / Retest / Pause)</h3>' + agentRecommendationsHtml() + "</div>"
      : t === "esc" ? escalationsSectionHtml()
      : t === "live" ? '<div class="section"><h3>المراقبة الحية</h3>' + liveMonitoringHtml(adRows) + "</div>"
      : t === "history" ? '<div class="section"><h3>سجل القرارات</h3>' + decisionHistoryHtml() + "</div>"
      : pairingSectionHtml();
    return '<section class="mbx-pane mbx-main">' + inner + "</section>";
  }
  function renderAll(el, adRows) {
    lastAdRows = adRows;
    var h = workerHealth(), lr = h.lastRun;
    var status = '<span class="mbx-status mbx-h-' + h.color + '"><b class="calm-status ' + (h.color === "green" ? "green" : h.color === "yellow" ? "orange" : "red") + '">' + h.label + '</b><i aria-hidden="true">|</i>آخر تشغيل ' + fmtWhen(lr && lr.started_at) +
      '<i aria-hidden="true">|</i>وقت التشغيل القادم (تقديري) ' + fmtWhen(h.nextEstimate) + "</span>";
    var html = '<div class="mbx-shell calm" dir="rtl">' +
      '<div class="mbx-bar"><h2>وكيل الإعلانات</h2>' + status +
      '<button type="button" class="mbx-ibtn mbx-back" data-mbx-back aria-label="رجوع" title="رجوع"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg></button></div>' +
      tabsHtml() +
      '<p class="mbx-note">مرحلة ١: مفيش أي اتصال بـMeta API ولا تنفيذ فعلي هنا — "اعتماد" بيغيّر حالة الاعتماد في Supabase بس، وينتظر تنفيذ لاحق من backend تنفيذي منفصل (مش جزء من الباتش دي).</p>' +
      '<div class="mbx-panes mbx-t-' + ui.tab + (ui.tab === "plans" && ui.open ? " open" : "") + '">' + tabBodyHtml(adRows) + railHtml() + "</div></div>";
    el.innerHTML = html;
    wireActions(el);
    wireEscalationsActions(el);
    wirePairingSection(el);
    wireShell(el);
  }
  var lastAdRows = [];
  function wireShell(el) {
    var again = function () { renderAll(el, lastAdRows); };
    el.querySelectorAll("[data-mbx-tab]").forEach(function (b) { b.onclick = function () { ui.tab = b.getAttribute("data-mbx-tab"); again(); }; });
    el.querySelectorAll("[data-plan-filter]").forEach(function (b) { b.onclick = function () { ui.filter = b.getAttribute("data-plan-filter"); ui.open = ""; ui.closed = false; again(); }; });
    el.querySelectorAll("[data-open-plan]").forEach(function (b) { b.onclick = function () { ui.open = b.getAttribute("data-open-plan"); ui.closed = false; again(); }; });
    el.querySelectorAll("[data-close-plan]").forEach(function (b) { b.onclick = function () { ui.open = ""; ui.closed = true; again(); }; });
    el.querySelectorAll("[data-mbx-back]").forEach(function (b) {
      b.onclick = function () {
        if (ui.tab === "plans" && ui.open && phoneView()) { ui.open = ""; ui.closed = true; again(); return; }
        if (ui.tab !== "plans") { ui.tab = "plans"; again(); return; }
        if (window.SSMPDBackNav && window.SSMPDBackNav.back) window.SSMPDBackNav.back();
      };
    });
  }

  function render(el) {
    el.innerHTML = '<div class="loading">بيحمّل وكيل الإعلانات…</div>';
    Promise.all([
      window.SSMPDDb.listMediaBuyerPlans(),
      window.SSMPDDb.listMediaBuyerActions(),
      window.SSMPDDb.listMetaAdPerformance().catch(function () { return []; }),
      window.SSMPDDb.listContentItems().catch(function () { return []; }),
      window.SSMPDDb.listMediaBuyerWorkerRuns().catch(function () { return []; }),
      window.SSMPDDb.listMediaBuyerEscalations().catch(function () { return []; })
    ]).then(function (res) {
      plans = res[0] || []; actions = res[1] || [];
      contentItems = res[3] || [];
      contentById = {};
      contentItems.forEach(function (c) { contentById[c.id] = c; });
      workerRuns = res[4] || []; escalations = res[5] || [];
      renderAll(el, res[2] || []);
    }).catch(function (e) {
      el.innerHTML = '<div class="section"><p style="color:var(--c-negative);">تعذّر تحميل وكيل الإعلانات: ' + escapeHtml(e.message || e) + '</p></div>';
    });
  }

  window.SSMPDRenderMediaBuyer = { render: render };
})();

