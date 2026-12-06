/* SSMPD — شاشة إعلانات Meta Ads (قسم ٣٥: جداول meta_* + Views، ad_campaigns القديم فضل زي ما هو) */
(function () {
  "use strict";

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function fmtNum(n) { return n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 0 }); }
  function fmtMoney(n) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 2 }) + " ج.م"; }
  function fmtPct(n) { return n == null || isNaN(n) ? "—" : (Number(n) * 100).toLocaleString("en-US", { maximumFractionDigits: 2 }) + "%"; }
  function fmtDate(d) { if (!d) return "—"; try { return new Date(d).toLocaleDateString("en-US", { day: "2-digit", month: "2-digit", year: "numeric" }); } catch (e) { return d; } }
  function div(a, b) { return b ? a / b : null; }

  function kpiCard(label, value) {
    return '<div class="kpi-card"><div class="label">' + label + '</div><div class="value small">' + value + '</div></div>';
  }
  function uniqSorted(arr) {
    var s = {}; arr.forEach(function (v) { if (v) s[v] = true; });
    return Object.keys(s).sort();
  }

  // بيانات محمّلة مرة واحدة وبتتفلتر في المتصفح (الداتا كلها ~110 إعلان، فمفيش داعي لأي fetch إضافي عند تغيير فلتر)
  var adRows = [], specialtyRows = [], creativeRows = [], leadRows = [], contentLinkRows = [];
  var contentByAdId = {}, contentByGroupId = {};
  var filters = { account: "", campaign: "", specialty: "", objective: "", status: "", fromDate: "" };
  var tab = "ads", openAd = -1; // open section tab + open ad row (index in the filtered list); -1 = panel closed

  // ربط عكسي (قسم ٣٦): لكل إعلان/مجموعة كرييتف مرتبطة بمحتوى، بنبني خريطة id → أسماء المواد
  function buildContentLinkMaps() {
    contentByAdId = {}; contentByGroupId = {};
    contentLinkRows.forEach(function (r) {
      if (r.meta_ad_id) {
        contentByAdId[r.meta_ad_id] = contentByAdId[r.meta_ad_id] || { id: r.content_id, titles: {} };
        contentByAdId[r.meta_ad_id].titles[r.content_title] = true;
      }
      if (r.creative_group_id) {
        contentByGroupId[r.creative_group_id] = contentByGroupId[r.creative_group_id] || { id: r.content_id, titles: {} };
        contentByGroupId[r.creative_group_id].titles[r.content_title] = true;
      }
    });
  }
  function contentLinkCellHtml(entry) {
    if (!entry) return "—";
    var titles = Object.keys(entry.titles).join("، ");
    return '<button class="btn ghost sm" data-goto-content="' + entry.id + '" style="font-size:10px;padding:2px 6px;">' + escapeHtml(titles) + '</button>';
  }
  function wireGotoContentButtons(root) {
    if (!window.SSMPDGotoContent) return;
    root.querySelectorAll("[data-goto-content]").forEach(function (btn) {
      btn.onclick = function () { window.SSMPDGotoContent(btn.getAttribute("data-goto-content")); };
    });
  }

  function applyFilters(rows) {
    return rows.filter(function (r) {
      if (filters.account && r.account_name !== filters.account) return false;
      if (filters.campaign && r.campaign_name !== filters.campaign) return false;
      if (filters.specialty && r.specialty !== filters.specialty) return false;
      if (filters.objective && r.objective !== filters.objective) return false;
      if (filters.status && r.status !== filters.status) return false;
      if (filters.fromDate && (!r.start_date || r.start_date < filters.fromDate)) return false;
      return true;
    });
  }

  function computeKpis(rows) {
    var sum = function (k) { return rows.reduce(function (s, r) { return s + (Number(r[k]) || 0); }, 0); };
    var spend = sum("spend"), reach = sum("reach"), impressions = sum("impressions"), clicks = sum("clicks"),
      msgConv = sum("msg_conv"), leads = sum("leads");
    var adsCount = uniqSorted(rows.map(function (r) { return r.ad_id; })).length;
    var campaignCount = uniqSorted(rows.map(function (r) { return r.campaign_id; })).length;
    return {
      spend: spend, adsCount: adsCount, campaignCount: campaignCount, reach: reach, impressions: impressions,
      clicks: clicks, msgConv: msgConv, leads: leads,
      costPerMsg: div(spend, msgConv), costPerLead: div(spend, leads)
    };
  }

  function filterBarHtml() {
    var accounts = uniqSorted(adRows.map(function (r) { return r.account_name; }));
    var campaigns = uniqSorted(adRows.map(function (r) { return r.campaign_name; }));
    var specialties = uniqSorted(adRows.map(function (r) { return r.specialty; }));
    var objectives = uniqSorted(adRows.map(function (r) { return r.objective; }));
    var statuses = uniqSorted(adRows.map(function (r) { return r.status; }));
    function opts(list, current) {
      return "<option value=\"\"> <!--ssmpd-i18n:%D8%A7%D9%84%D9%83%D9%84-->الكل</option>" + list.map(function (v) {
        return '<option value="' + escapeHtml(v) + '" ' + (current === v ? "selected" : "") + '>' + escapeHtml(v) + '</option>';
      }).join("");
    }
    return '<div class="mx-fbar" id="ma-filters">' +
      '<div class="field"><label style="font-size:11px;">الحساب</label><select id="ma-f-account">' + opts(accounts, filters.account) + '</select></div>' +
      "<div class=\"field\"><label style=\"font-size:11px;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D9%85%D9%84%D8%A9-->الحملة</label><select id=\"ma-f-campaign\">" + opts(campaigns, filters.campaign) + '</select></div>' +
      "<div class=\"field\"><label style=\"font-size:11px;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</label><select id=\"ma-f-specialty\">" + opts(specialties, filters.specialty) + '</select></div>' +
      '<div class="field"><label style="font-size:11px;">الهدف (Objective)</label><select id="ma-f-objective">' + opts(objectives, filters.objective) + '</select></div>' +
      "<div class=\"field\"><label style=\"font-size:11px;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</label><select id=\"ma-f-status\">" + opts(statuses, filters.status) + '</select></div>' +
      '<div class="field"><label style="font-size:11px;">من تاريخ البدء</label><input type="date" id="ma-f-date" value="' + escapeHtml(filters.fromDate) + '"></div>' +
      '<button class="btn ghost sm" id="ma-f-reset">تصفير الفلاتر</button>' +
      '</div>';
  }

  // Owner 2026-11-29 (mockup social-metaads-expert.html): the same 10 numbers, grouped in 4 (الصرف / الوصول / النتائج / الحجم) on one line.
  function kpiSectionHtml(k) {
    var group = function (title, cards) { return '<div class="mx-lg-group"><h4>' + title + '</h4><div class="mx-lg-items">' + cards + "</div></div>"; };
    return '<div class="kpi-grid mx-ledger">' +
      group("الصرف", kpiCard("إجمالي الإنفاق", fmtMoney(k.spend)) +
        kpiCard("تكلفة المحادثة", k.costPerMsg == null ? "—" : fmtMoney(k.costPerMsg)) +
        kpiCard("تكلفة الـ Lead", k.costPerLead == null ? "—" : fmtMoney(k.costPerLead))) +
      group("الوصول", kpiCard("الوصول (Reach)", fmtNum(k.reach)) +
        kpiCard("الظهور (Impressions)", fmtNum(k.impressions)) +
        kpiCard("النقرات", fmtNum(k.clicks))) +
      group("النتائج", kpiCard("محادثات ماسنجر", fmtNum(k.msgConv)) +
        kpiCard("بيانات تواصل (Leads)", fmtNum(k.leads))) +
      group("الحجم", kpiCard("عدد الحملات", fmtNum(k.campaignCount)) +
        kpiCard("عدد الإعلانات", fmtNum(k.adsCount))) +
      '</div>';
  }

  function specialtyTableHtml() {
    if (!specialtyRows.length) return '<p style="color:var(--c-muted);font-size:13px;">لا توجد بيانات.</p>';
    var html = '<div style="max-height:360px;overflow:auto;"><table class="simple"><thead><tr>' +
      "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</th><th>الهدف</th><th>إعلانات</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th> <!--ssmpd-i18n:%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A7%D8%AA-->محادثات</th><th>Leads</th>" +
      "<th> <!--ssmpd-i18n:%D8%AA%D9%83%D9%84%D9%81%D8%A9%20%D8%A7%D9%84%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A9-->تكلفة المحادثة</th><th>CPL</th><th>CTR</th><th>CPC</th><th>CPM</th></tr></thead><tbody>";
    specialtyRows.forEach(function (r) {
      html += '<tr><td>' + escapeHtml(r.specialty) + '</td><td>' + escapeHtml(r.objective) + '</td>' +
        '<td>' + fmtNum(r.ads) + '</td><td>' + fmtMoney(r.spend) + '</td><td>' + fmtNum(r.msg_conv) + '</td><td>' + fmtNum(r.leads) + '</td>' +
        '<td>' + (r.weighted_cost_per_msg_conv == null ? "—" : fmtMoney(r.weighted_cost_per_msg_conv)) + '</td>' +
        '<td>' + (r.weighted_cost_per_lead == null ? "—" : fmtMoney(r.weighted_cost_per_lead)) + '</td>' +
        '<td>' + (r.ctr_pct == null ? "—" : r.ctr_pct + "%") + '</td>' +
        '<td>' + (r.cpc == null ? "—" : fmtMoney(r.cpc)) + '</td>' +
        '<td>' + (r.cpm == null ? "—" : fmtMoney(r.cpm)) + '</td></tr>';
    });
    html += '</tbody></table></div>';
    return html;
  }

  function creativeTableHtml() {
    if (!creativeRows.length) return '<p style="color:var(--c-muted);font-size:13px;">لا توجد بيانات.</p>';
    var html = '<div style="max-height:360px;overflow:auto;"><table class="simple"><thead><tr>' +
      "<th>Creative Group</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</th><th>Hook</th><th>الزاوية</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</th><th>مرّات التشغيل</th>" +
      "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th>النتائج</th><th> <!--ssmpd-i18n:%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A7%D8%AA-->محادثات</th><th>Leads</th><th>تكلفة النتيجة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AD%D8%AA%D9%88%D9%89%20%D8%A7%D9%84%D9%85%D8%B1%D8%AA%D8%A8%D8%B7-->المحتوى المرتبط</th></tr></thead><tbody>";
    creativeRows.forEach(function (r) {
      html += '<tr><td style="font-size:11px;">' + escapeHtml(r.creative_group_id) + '</td><td>' + escapeHtml(r.specialty) + '</td>' +
        '<td>' + escapeHtml(r.hook_type) + '</td><td>' + escapeHtml(r.content_angle) + '</td><td>' + escapeHtml(r.creative_type) + '</td>' +
        '<td>' + fmtNum(r.runs) + '</td><td>' + fmtMoney(r.spend) + '</td><td>' + fmtNum(r.results) + '</td>' +
        '<td>' + fmtNum(r.msg_conv) + '</td><td>' + fmtNum(r.leads) + '</td>' +
        '<td>' + (r.weighted_cost_per_result == null ? "—" : fmtMoney(r.weighted_cost_per_result)) + '</td>' +
        '<td>' + contentLinkCellHtml(contentByGroupId[r.creative_group_id]) + '</td></tr>';
    });
    html += '</tbody></table></div>';
    return html;
  }

  // Owner 2026-11-29 (mockup): the table keeps 9 columns; a row opens «تفاصيل الإعلان» with every field (all 19 columns of the old table).
  function statusChip(st) { return '<span class="mx-st' + (/^ACTIVE$/i.test(st || "") ? " on" : "") + '">' + escapeHtml(st || "—") + "</span>"; }
  function adsTableHtml(rows) {
    if (!rows.length) return '<p style="color:var(--c-muted);font-size:13px;">لا توجد إعلانات مطابقة للفلاتر.</p>';
    var html = '<div class="mx-tw"><table class="simple mx-dt"><thead><tr>' +
      "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86-->الإعلان</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</th>" +
      '<th class="n"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th class="n"> <!--ssmpd-i18n:%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A7%D8%AA-->محادثات</th><th class="n"> <!--ssmpd-i18n:%D8%AA%D9%83%D9%84%D9%81%D8%A9%20%D8%A7%D9%84%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A9-->تكلفة المحادثة</th>' +
      '<th class="n">Leads</th><th class="n">CPL</th><th class="n">CTR</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th></tr></thead><tbody>';
    rows.forEach(function (r, i) {
      html += '<tr class="mx-row' + (i === openAd ? " on" : "") + '" data-ma-ad="' + i + '" tabindex="0" role="button" aria-label="' + escapeHtml(r.ad_name || "إعلان") + '">' +
        '<td class="t"><b>' + escapeHtml(r.ad_name) + '</b><small>' + escapeHtml(r.campaign_name) + '</small></td>' +
        '<td class="sp">' + escapeHtml(r.specialty) + '</td>' +
        '<td class="n sp-m">' + fmtMoney(r.spend) + '</td><td class="n">' + fmtNum(r.msg_conv) + '</td>' +
        '<td class="n">' + (r.cost_per_msg_conv == null ? "—" : fmtMoney(r.cost_per_msg_conv)) + '</td>' +
        '<td class="n">' + fmtNum(r.leads) + '</td><td class="n cpl">' + (r.cost_per_lead == null ? "—" : fmtMoney(r.cost_per_lead)) + '</td>' +
        '<td class="n">' + fmtPct(r.ctr) + '</td><td class="st">' + statusChip(r.status) + '</td></tr>';
    });
    html += '</tbody></table></div>';
    return html;
  }
  function adPanelHtml(r) {
    var money = function (v) { return v == null ? "—" : fmtMoney(v); };
    var facts = [["الحملة", escapeHtml(r.campaign_name)], ["المجموعة الإعلانية", escapeHtml(r.adset_name)], ["الإعلان", escapeHtml(r.ad_name)], ["الكرييتف", escapeHtml(r.creative_title)],
      ["التخصص", escapeHtml(r.specialty)], ["الهدف", escapeHtml(r.objective)], ["الإنفاق", fmtMoney(r.spend)], ["الوصول", fmtNum(r.reach)], ["الظهور", fmtNum(r.impressions)],
      ["النقرات", fmtNum(r.clicks)], ["CTR", fmtPct(r.ctr)], ["CPC", money(r.cpc)], ["CPM", money(r.cpm)], ["محادثات", fmtNum(r.msg_conv)], ["تكلفة المحادثة", money(r.cost_per_msg_conv)],
      ["Leads", fmtNum(r.leads)], ["CPL", money(r.cost_per_lead)], ["الحالة", statusChip(r.status)], ["المحتوى المرتبط", contentLinkCellHtml(contentByAdId[r.ad_id])]];
    return '<div class="mx-side-h"><h3>تفاصيل الإعلان</h3><button type="button" class="mx-ibtn" data-ma-panel-close aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      '<div class="mx-side-b"><div class="mx-who"><b>' + escapeHtml(r.ad_name) + '</b><small>' + escapeHtml(r.campaign_name) + "</small></div>" +
      '<dl class="mx-mini"><div><dt>الإنفاق</dt><dd>' + fmtMoney(r.spend) + '</dd></div><div><dt>محادثات</dt><dd>' + fmtNum(r.msg_conv) + '</dd></div><div><dt>Leads</dt><dd>' + fmtNum(r.leads) + "</dd></div></dl>" +
      '<dl class="mx-facts">' + facts.map(function (f) { return "<div><dt>" + f[0] + "</dt><dd>" + f[1] + "</dd></div>"; }).join("") + "</dl></div>";
  }

  function leadAttributionHtml() {
    var total = leadRows.length;
    var isAd = function (l) { return l.matched_meta_ad_id || l.has_ad; };
    var attributed = leadRows.filter(isAd).length;
    var recent = leadRows.filter(isAd).slice(0, 30);
    var html = '<div class="kpi-grid">' +
      kpiCard("إجمالي الليدز", fmtNum(total)) +
      kpiCard("ليدز مرتبطة بإعلان Meta", fmtNum(attributed)) +
      kpiCard("ليدز من غير إسناد", fmtNum(total - attributed)) +
      '</div>';
    html += '<p style="font-size:12px;color:var(--c-muted);margin:8px 0;">الإسناد بيعتمد على عمود meta_ad_id على الليد (ما بيتحطش تلقائي على الليدز القديمة) — الليدز من غير إسناد فضلت زي ما هي وظاهرة عادي في تاب «إدارة الليدز والتواصل».</p>';
    if (recent.length) {
      html += "<div style=\"max-height:300px;overflow:auto;\"><table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th>تاريخ الاستلام</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86-->الإعلان</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D9%85%D9%84%D8%A9-->الحملة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</th></tr></thead><tbody>";
      recent.forEach(function (l) {
        html += '<tr><td>' + escapeHtml(l.customer_name) + '</td><td>' + fmtDate(l.received_at) + '</td>' +
          '<td style="font-size:11px;">' + escapeHtml(l.matched_ad_name || (l.meta_ad_id ? ('إعلان ' + l.meta_ad_id) : '—')) + '</td>' +
          '<td style="font-size:11px;">' + escapeHtml(l.matched_campaign_name) + '</td>' +
          '<td>' + escapeHtml(l.matched_specialty) + '</td></tr>';
      });
      html += '</tbody></table></div>';
    }
    return html;
  }

  function renderFilteredParts() {
    var filtered = applyFilters(adRows);
    var kpiBox = document.getElementById("ma-kpis");
    var tableBox = document.getElementById("ma-ads-table");
    if (kpiBox) kpiBox.innerHTML = kpiSectionHtml(computeKpis(filtered));
    if (openAd >= filtered.length) openAd = -1;
    if (tableBox) { tableBox.innerHTML = adsTableHtml(filtered); wireGotoContentButtons(tableBox); }
    var cnt = document.querySelector('[data-ma-tab="ads"] .mx-count'); if (cnt) cnt.textContent = fmtNum(filtered.length);
    paintPanel(filtered);
  }
  function paintPanel(filtered) {
    var panel = document.getElementById("ma-ad-panel"), split = document.querySelector(".mx-split");
    if (!panel) return;
    filtered = filtered || applyFilters(adRows);
    var r = openAd >= 0 ? filtered[openAd] : null;
    panel.hidden = !r; if (split) split.classList.toggle("with-panel", !!r);
    panel.innerHTML = r ? adPanelHtml(r) : "";
    if (r) { wireGotoContentButtons(panel); var x = panel.querySelector("[data-ma-panel-close]"); if (x) x.onclick = function () { closePanel(); }; }
    document.querySelectorAll("#ma-ads-table [data-ma-ad]").forEach(function (tr) {
      tr.classList.toggle("on", Number(tr.getAttribute("data-ma-ad")) === openAd);
      tr.onclick = function (e) { if (e.target.closest("[data-goto-content]")) return; openAd = Number(tr.getAttribute("data-ma-ad")); paintPanel(); };
      tr.onkeydown = function (e) { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); tr.click(); } };
    });
  }
  function closePanel() {
    var was = openAd; openAd = -1; paintPanel();
    var row = document.querySelector('#ma-ads-table [data-ma-ad="' + was + '"]'); if (row) row.focus({ preventScroll: true });
  }

  function wireFilters() {
    var ids = ["account", "campaign", "specialty", "objective", "status"];
    ids.forEach(function (k) {
      var el = document.getElementById("ma-f-" + k);
      if (el) el.onchange = function () { filters[k] = el.value; openAd = -1; renderFilteredParts(); };
    });
    var dateEl = document.getElementById("ma-f-date");
    if (dateEl) dateEl.onchange = function () { filters.fromDate = dateEl.value; openAd = -1; renderFilteredParts(); };
    var resetBtn = document.getElementById("ma-f-reset");
    if (resetBtn) resetBtn.onclick = function () {
      filters = { account: "", campaign: "", specialty: "", objective: "", status: "", fromDate: "" }; openAd = -1;
      render(document.getElementById("view-container"));
    };
  }

  // توكن قراءة Meta (System User + ads_read): خانة كتابة فقط للسوبر أدمن. السيرفر بيحفظه ومبيرجعش أبداً.
  function isSuper() { var a = window.SSMPDAuth && window.SSMPDAuth.currentAdmin; return !!(a && a.role === "super_admin"); }
  function tokenBoxHtml() {
    if (!isSuper()) return "";
    return '<div class="section"><h3>ربط قراءة Meta (للسوبر أدمن بس)</h3>' +
      '<p style="font-size:12px;color:var(--c-muted);">الصق توكن System User بصلاحية قراءة الأداء (ads_read) فقط. بيتحفظ على السيرفر ومش بيظهر تاني لأي حد.</p>' +
      '<input id="ma-token" type="password" autocomplete="off" spellcheck="false" style="width:100%;max-width:420px;" placeholder="الصق التوكن هنا"> ' +
      '<button class="btn sm" id="ma-token-save">حفظ</button> <span id="ma-token-msg" style="font-size:12px;"></span></div>';
  }
  function wireTokenBox() {
    var btn = document.getElementById("ma-token-save");
    if (!btn) return;
    btn.onclick = function () {
      var input = document.getElementById("ma-token"), msg = document.getElementById("ma-token-msg");
      var v = (input.value || "").trim();
      if (v.length < 30) { msg.textContent = "التوكن قصير — اتأكد إنك نسخته كامل"; return; }
      btn.disabled = true; msg.textContent = "بيتحفظ…";
      window.SSMPDDb.saveMetaAdsToken(v).then(function () {
        input.value = ""; msg.textContent = "اتحفظ ✅ (مش هيظهر تاني)";
      }).catch(function (e) { msg.textContent = "فشل الحفظ: " + (e.message || "خطأ"); })
        .then(function () { btn.disabled = false; });
    };
  }

  // Owner 2026-11-29 «طبّق» (mockup docs/ui-references/mockups/social-metaads-expert.html): one quiet top bar with the back arrow at the far left,
  // the return-on-spend line always on top with the period choice, the 7 sections as tabs (same titles; «ربط قراءة Meta» for the super admin only),
  // and «تفاصيل الإعلانات» = filters + the 10 numbers in 4 groups + a 9-column table whose rows open «تفاصيل الإعلان».
  var SVG_BACK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg>';
  function tabsList(filteredCount) {
    var t = [["ads", "تفاصيل الإعلانات", filteredCount], ["specialty", "الأداء حسب التخصص"], ["creative", "أداء الكرييتف (حسب Creative Group)"], ["leads", "إسناد الليدز لإعلانات Meta"],
      ["roi", "العائد على الصرف"], ["content", "الربط بالمحتوى"]];
    if (isSuper()) t.push(["token", 'ربط قراءة Meta <span class="mx-su">للسوبر أدمن بس</span>']);
    return t;
  }
  function stripHtml() {
    var api = window.SSMPDAdsRoi, s = api && api.summary ? api.summary() : null;
    var periods = [["7", "آخر 7 أيام"], ["28", "آخر 28 يوم"], ["month", "الشهر الحالي"], ["all", "من البداية"]];
    var head = '<div class="mx-roi-h"><h3>العائد على الصرف</h3><div class="mx-seg" role="tablist">' + periods.map(function (p) {
      var on = s && s.period === p[0];
      return '<button type="button" role="tab" aria-selected="' + !!on + '" class="' + (on ? "on" : "") + '" data-ma-period="' + p[0] + '">' + p[1] + "</button>";
    }).join("") + "</div></div>";
    if (!s || s.loading) return head + '<p class="mx-roi-note">بيحمّل العائد على الصرف…</p>';
    if (s.error) return head + '<p class="mx-roi-note">' + escapeHtml(s.error) + "</p>";
    var t = s.totals, n = function (v) { return Number(v || 0).toLocaleString("en-US", { maximumFractionDigits: 0 }); };
    if (!s.count || (t.spend === 0 && t.leads === 0)) return head + '<p class="mx-roi-note">لسه مفيش صرف على الإعلانات — أول ما تبدأ حملة تصرف، الأرقام هتظهر هنا.</p>';
    var st = function (label, value, sub) { return '<div class="mx-st-cell"><dt>' + label + "</dt><dd>" + value + '</dd><span class="sub">' + sub + "</span></div>"; };
    var arrow = '<i class="mx-arrow" aria-hidden="true">←</i>';
    return head + '<dl class="mx-flow">' +
      st("الصرف", n(t.spend) + "<small>ج</small>", "من " + n(s.count) + " حملة") + arrow +
      st("الليدز", n(t.leads), n(t.msg) + " ماسنجر · " + n(t.form) + " فورم") + arrow +
      st("الحجوزات", n(t.booked), (t.leads ? Math.round(100 * t.booked / t.leads) + "% من الليدز" : "—") + " · حضر " + n(t.attended)) + arrow +
      st("إيراد", n(t.revenue) + "<small>ج</small>", t.cpb == null ? "تكلفة الحجز —" : "تكلفة الحجز " + n(t.cpb) + " ج") +
      '<div class="mx-st-cell mx-roas"><dt>العائد على الصرف</dt><dd>' + (t.roas == null ? "—" : '<bdi dir="ltr">' + t.roas.toFixed(1) + "</bdi><small>×</small>") + '</dd><span class="sub">&nbsp;</span></div></dl>';
  }
  function paintStrip() {
    var box = document.getElementById("ma-roi-strip"); if (!box) return;
    box.innerHTML = stripHtml();
    box.querySelectorAll("[data-ma-period]").forEach(function (b) {
      b.onclick = function () { if (window.SSMPDAdsRoi && window.SSMPDAdsRoi.setPeriod) window.SSMPDAdsRoi.setPeriod(b.getAttribute("data-ma-period")); };
    });
  }
  function showTab(el, key) {
    tab = key;
    el.querySelectorAll("[data-ma-tab]").forEach(function (b) { var on = b.getAttribute("data-ma-tab") === key; b.classList.toggle("on", on); b.setAttribute("aria-selected", on); });
    el.querySelectorAll("[data-ma-pane]").forEach(function (p) { p.hidden = p.getAttribute("data-ma-pane") !== key; });
  }
  function pageBack(el) {
    // One step inside the screen first (owner 2026-11-26): open ad panel → other tab → the dashboard's previous screen.
    if (openAd >= 0) { closePanel(); return; }
    if (tab !== "ads") { showTab(el, "ads"); return; }
    if (window.SSMPDBackNav && window.SSMPDBackNav.back) window.SSMPDBackNav.back();
  }

  function renderAll(el) {
    var filtered = applyFilters(adRows);
    if (tab === "token" && !isSuper()) tab = "ads";
    var pane = function (key, inner) { return '<div class="mx-pane" data-ma-pane="' + key + '"' + (tab === key ? "" : " hidden") + ">" + inner + "</div>"; };
    var html = '<div class="mx-shell calm" dir="rtl">' +
      "<div class=\"mx-bar\"><div class=\"mx-bar-title\"><h2> <!--ssmpd-i18n:%D8%A5%D8%B9%D9%84%D8%A7%D9%86%D8%A7%D8%AA%20Meta%20Ads-->إعلانات Meta Ads</h2><p>كل جنيه اتصرف على الإعلانات رجع كام ليد وكام حجز وكام إيراد</p></div>" +
      '<button type="button" class="mx-ibtn mx-back" data-ma-page-back aria-label="رجوع" title="رجوع">' + SVG_BACK + "</button></div>" +
      '<section class="mx-roi" id="ma-roi-strip" aria-label="العائد على الصرف"></section>' +
      '<div class="mx-tabs" role="tablist" aria-label="أقسام الإعلانات">' + tabsList(filtered.length).map(function (t) {
        return '<button type="button" role="tab" class="mx-tab' + (tab === t[0] ? " on" : "") + '" aria-selected="' + (tab === t[0]) + '" data-ma-tab="' + t[0] + '">' + t[1] + (t[2] != null ? ' <span class="mx-count">' + fmtNum(t[2]) + "</span>" : "") + "</button>";
      }).join("") + "</div>" +
      pane("ads", filterBarHtml() + '<div id="ma-kpis">' + kpiSectionHtml(computeKpis(filtered)) + "</div>" +
        '<div class="mx-split"><section class="mx-main"><div class="mx-sh"><h3>تفاصيل الإعلانات</h3><p>دوس على أي إعلان علشان تشوف كل أرقامه</p></div><div id="ma-ads-table">' + adsTableHtml(filtered) + "</div></section>" +
        '<aside class="mx-side" id="ma-ad-panel" aria-label="تفاصيل الإعلان" hidden></aside></div>') +
      pane("specialty", '<div class="section"><h3>الأداء حسب التخصص</h3>' + specialtyTableHtml() + "</div>") +
      pane("creative", '<div class="section"><h3>أداء الكرييتف (حسب Creative Group)</h3>' + creativeTableHtml() + "</div>") +
      pane("leads", '<div class="section"><h3>إسناد الليدز لإعلانات Meta</h3>' + leadAttributionHtml() + "</div>") +
      pane("roi", '<div class="section" id="ma-roi"></div>') +
      pane("content", '<div class="section"><h3>الربط بالمحتوى</h3>' +
        '<p style="font-size:12px;color:var(--c-muted);">الربط بيتم يدويًا من مودال المادة نفسها (تابات إنتاج المحتوى/إدارة المحتوى/التصميم — قسم «أداء إعلانات Meta»). ' +
        'لما مادة تبقى مرتبطة، اسمها بيظهر في عمود «المحتوى المرتبط» بجداول الكرييتف والإعلانات فوق — دوس عليه للفتح.</p></div>') +
      (isSuper() ? pane("token", tokenBoxHtml()) : "") +
      "</div>";
    el.innerHTML = html;
    if (window.SSMPDAdsRoi) { window.SSMPDAdsRoi.onPaint = paintStrip; window.SSMPDAdsRoi.mount(document.getElementById("ma-roi")); }
    paintStrip();
    el.querySelectorAll("[data-ma-tab]").forEach(function (b) { b.onclick = function () { showTab(el, b.getAttribute("data-ma-tab")); }; });
    var back = el.querySelector("[data-ma-page-back]"); if (back) back.onclick = function () { pageBack(el); };
    wireFilters();
    wireTokenBox();
    wireGotoContentButtons(el);
    paintPanel(filtered);
  }

  function render(el) {
    el.innerHTML = '<div class="loading">بيحمّل بيانات Meta Ads…</div>';
    Promise.all([
      window.SSMPDDb.listMetaAdPerformance(),
      window.SSMPDDb.listMetaSpecialtyPerformance(),
      window.SSMPDDb.listMetaCreativePerformance(),
      window.SSMPDDb.listMetaLeadAttribution(),
      window.SSMPDDb.listContentMetaPerformance()
    ]).then(function (res) {
      adRows = res[0] || []; specialtyRows = res[1] || []; creativeRows = res[2] || []; leadRows = res[3] || [];
      contentLinkRows = res[4] || []; buildContentLinkMaps();
      renderAll(el);
    }).catch(function (e) {
      el.innerHTML = '<div class="section"><p style="color:var(--c-negative);">تعذّر تحميل بيانات Meta Ads: ' + escapeHtml(e.message || e) + '</p></div>';
    });
  }

  window.SSMPDRenderMetaAds = { render: render };
})();

