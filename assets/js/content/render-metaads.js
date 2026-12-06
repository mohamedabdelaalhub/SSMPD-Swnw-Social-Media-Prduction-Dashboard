/* SSMPD — شاشة إعلانات Meta Ads (قسم ٣٥: جداول meta_* + Views، ad_campaigns القديم فضل زي ما هو)
   «ستايل سونو الهادي» تصور v2 المعتمد (المالك 2026-12-06 «تمام للكل — طبق بالترتيب»، المرجع docs/ui-references/mockups/calm-metaads-v2.html):
   كروت منفصلة، الفلاتر في زرار «فلترة» واحد بنافذة، 4 أرقام + «كل الأرقام (10)»، «أفضل 3» و«محتاج انتباه»
   (أعلى تكلفة ليد + أي إعلان صرف أكتر من 500 ج ومجابش ولا ليد)، و«كل الإعلانات» شاشة لوحدها (بحث، ترتيب، 10 في الصفحة).
   نفس القراءات بالظبط — مفيش RPC جديد ولا كتابة جديدة. */
(function () {
  "use strict";

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }
  function fmtNum(n) { return n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 0 }); }
  function fmtMoney(n, d) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: d == null ? 2 : d }) + " ج.م"; }
  function fmtPct(n) { return n == null || isNaN(n) ? "—" : (Number(n) * 100).toLocaleString("en-US", { maximumFractionDigits: 2 }) + "%"; }
  function fmtDate(d) { if (!d) return "—"; try { return new Date(d).toLocaleDateString("en-US", { day: "2-digit", month: "2-digit", year: "numeric" }); } catch (e) { return d; } }
  function arDate(iso) { try { return new Date(iso + "T00:00:00").toLocaleDateString("ar-EG-u-nu-latn", { day: "numeric", month: "long", year: "numeric" }); } catch (e) { return iso; } }
  function div(a, b) { return b ? a / b : null; }
  function uniqSorted(arr) {
    var s = {}; arr.forEach(function (v) { if (v) s[v] = true; });
    return Object.keys(s).sort();
  }
  // بحث عربي: بيتجاهل أ/إ/آ وة/ه وى/ي والتشكيل والأرقام العربي (قاعدة 12)
  function norm(s) {
    return String(s == null ? "" : s).toLowerCase().replace(/[ً-ْـ]/g, "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي")
      .replace(/[٠-٩]/g, function (d) { return String("٠١٢٣٤٥٦٧٨٩".indexOf(d)); }).trim();
  }

  // أسماء عربي للعرض بس — القيمة المخزّنة مابتتغيرش (المالك 2026-12-06). أي قيمة مش معروفة بتظهر زي ما هي.
  var OBJECTIVES = {
    OUTCOME_ENGAGEMENT: "رسايل", MESSAGES: "رسايل ماسنجر", OUTCOME_LEADS: "ليدز (فورم)", LEAD_GENERATION: "ليدز (فورم)",
    OUTCOME_TRAFFIC: "زيارات", LINK_CLICKS: "زيارات", OUTCOME_AWARENESS: "وعي بالبراند", BRAND_AWARENESS: "وعي بالبراند", REACH: "وصول",
    VIDEO_VIEWS: "مشاهدات فيديو", POST_ENGAGEMENT: "تفاعل مع البوست", PAGE_LIKES: "لايكات الصفحة", OUTCOME_SALES: "مبيعات", CONVERSIONS: "مبيعات",
    OUTCOME_APP_PROMOTION: "تطبيق", APP_INSTALLS: "تطبيق"
  };
  function objLabel(v) { return v ? (OBJECTIVES[String(v).toUpperCase()] || v) : "—"; }
  var STATUSES = { ACTIVE: "شغال", PAUSED: "متوقف", ARCHIVED: "مؤرشف", DELETED: "ممسوح", CAMPAIGN_PAUSED: "الحملة متوقفة", ADSET_PAUSED: "المجموعة متوقفة", IN_PROCESS: "بيتراجع", WITH_ISSUES: "فيه مشكلة" };
  function stLabel(v) { return v ? (STATUSES[String(v).toUpperCase()] || v) : "—"; }
  function statusChip(st) { return '<span class="mxc-pill st' + (/^ACTIVE$/i.test(st || "") ? " on" : "") + '">' + escapeHtml(stLabel(st)) + "</span>"; }
  var ATTENTION_SPEND = 500; // إعلان صرف أكتر من كده ومجابش ولا ليد = «محتاج انتباه» (المالك 2026-12-06)
  var PAGE = 10;

  var SVG = {
    back: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>',
    x: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    filter: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 6h16M7 12h10M10 18h4"/></svg>',
    search: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg>',
    trophy: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 21h8M12 17v4M7 4h10v5a5 5 0 01-10 0V4zM7 6H4a3 3 0 003 4M17 6h3a3 3 0 01-3 4"/></svg>',
    warn: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 9v4M12 17h.01M10.3 3.9L2 18a2 2 0 001.7 3h16.6a2 2 0 001.7-3L13.7 3.9a2 2 0 00-3.4 0z"/></svg>',
    list: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/></svg>',
    open: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 12H5M11 6l-6 6 6 6"/></svg>',
    down: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>',
    left: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 6l-6 6 6 6"/></svg>',
    right: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg>',
    ad: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 11l18-8-8 18-2-8-8-2z"/></svg>',
    link: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M10 14a5 5 0 007 0l3-3a5 5 0 00-7-7l-1 1M14 10a5 5 0 00-7 0l-3 3a5 5 0 007 7l1-1"/></svg>',
    cal: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M3 10h18M8 3v4M16 3v4"/></svg>',
    key: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="8" cy="15" r="4"/><path d="M11 12l9-9M17 6l3 3"/></svg>',
    people: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0113 0M16 4.5a3.5 3.5 0 010 7M18 14a6 6 0 013.5 6"/></svg>'
  };

  // بيانات محمّلة مرة واحدة وبتتفلتر في المتصفح (مفيش أي fetch إضافي عند تغيير فلتر)
  var adRows = [], specialtyRows = [], creativeRows = [], leadRows = [], contentLinkRows = [];
  var contentByAdId = {}, contentByGroupId = {};
  var EMPTY = { account: "", campaign: "", specialty: "", objective: "", status: "", fromDate: "" };
  var filters = Object.assign({}, EMPTY);
  var tab = "ads", openAd = -1; // openAd = index in adRows; -1 = «تفاصيل الإعلان» closed
  var view = "main", sheet = "", kpisOpen = false, leadsAll = false;
  var allQ = "", allSort = "spend", allPage = 1, mShown = PAGE, campQ = "";
  var rootEl = null;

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
    return '<button type="button" class="mxc-mini-btn" data-goto-content="' + escapeHtml(entry.id) + '">' + escapeHtml(Object.keys(entry.titles).join("، ")) + "</button>";
  }
  function wireGotoContentButtons(root) {
    if (!window.SSMPDGotoContent || !root) return;
    root.querySelectorAll("[data-goto-content]").forEach(function (btn) {
      btn.onclick = function (e) { e.stopPropagation(); window.SSMPDGotoContent(btn.getAttribute("data-goto-content")); };
    });
  }

  function passes(r, skip) {
    if (skip !== "account" && filters.account && r.account_name !== filters.account) return false;
    if (skip !== "campaign" && filters.campaign && r.campaign_name !== filters.campaign) return false;
    if (skip !== "specialty" && filters.specialty && r.specialty !== filters.specialty) return false;
    if (skip !== "objective" && filters.objective && r.objective !== filters.objective) return false;
    if (skip !== "status" && filters.status && r.status !== filters.status) return false;
    if (skip !== "fromDate" && filters.fromDate && (!r.start_date || r.start_date < filters.fromDate)) return false;
    return true;
  }
  function applyFilters(rows) { return rows.filter(function (r) { return passes(r); }); }
  function filteredIdx() { var out = []; adRows.forEach(function (r, i) { if (passes(r)) out.push(i); }); return out; }
  function activeCount() { return Object.keys(EMPTY).filter(function (k) { return !!filters[k]; }).length; }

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
  function cplOf(r) {
    if (r.cost_per_lead != null && !isNaN(r.cost_per_lead) && Number(r.leads) > 0) return Number(r.cost_per_lead);
    return Number(r.leads) > 0 ? Number(r.spend || 0) / Number(r.leads) : null;
  }

  // ───── the 10 numbers: 4 always + «كل الأرقام (10)» ─────
  function stat(label, value, sub) {
    return '<div class="mxc-stat kpi-card"><dt class="label">' + label + '</dt><dd class="value">' + value + "</dd>" + (sub ? '<span class="sub">' + sub + "</span>" : "") + "</div>";
  }
  function kpiSectionHtml(k) {
    return '<dl class="mxc-kpi-row">' +
      stat("إجمالي الإنفاق", fmtMoney(k.spend), "على " + fmtNum(k.adsCount) + " إعلان") +
      stat("تكلفة المحادثة", k.costPerMsg == null ? "—" : fmtMoney(k.costPerMsg), fmtNum(k.msgConv) + " محادثة ماسنجر") +
      stat("تكلفة الليد", k.costPerLead == null ? "—" : fmtMoney(k.costPerLead), fmtNum(k.leads) + " ليد") +
      stat("النقرات", fmtNum(k.clicks), "من " + fmtNum(k.impressions) + " ظهور") + "</dl>" +
      '<div class="mxc-more-body" id="ma-kpis-more"' + (kpisOpen ? "" : " hidden") + '><dl class="mxc-kpi-row six">' +
      stat("الوصول (Reach)", fmtNum(k.reach)) + stat("الظهور (Impressions)", fmtNum(k.impressions)) +
      stat("محادثات ماسنجر", fmtNum(k.msgConv)) + stat("بيانات تواصل (ليدز)", fmtNum(k.leads)) +
      stat("عدد الحملات", fmtNum(k.campaignCount)) + stat("عدد الإعلانات", fmtNum(k.adsCount)) + "</dl></div>" +
      '<div class="mxc-more"><button type="button" data-ma-kpis-more aria-expanded="' + kpisOpen + '">' + (kpisOpen ? "أقل" : "كل الأرقام (10)") + " " + SVG.down + "</button></div>";
  }

  // ───── أفضل 3 / محتاج انتباه ─────
  function rankLists(idx) {
    var withLead = idx.filter(function (i) { return cplOf(adRows[i]) != null; });
    var best = withLead.slice().sort(function (a, b) { return cplOf(adRows[a]) - cplOf(adRows[b]); }).slice(0, 3);
    var noLead = idx.filter(function (i) { var r = adRows[i]; return !(Number(r.leads) > 0) && Number(r.spend || 0) > ATTENTION_SPEND; })
      .sort(function (a, b) { return Number(adRows[b].spend || 0) - Number(adRows[a].spend || 0); });
    var worst = withLead.filter(function (i) { return best.indexOf(i) < 0; }).sort(function (a, b) { return cplOf(adRows[b]) - cplOf(adRows[a]); });
    return { best: best, attention: noLead.concat(worst).slice(0, 3) };
  }
  function rankRow(i, k) {
    var r = adRows[i], c = cplOf(r);
    var v = c == null ? '<b class="warn">مفيش ليدز</b><small>صرف ' + fmtMoney(r.spend) + "</small>" : "<b>" + fmtMoney(c) + "</b><small>تكلفة الليد</small>";
    return '<button type="button" class="mxc-row" data-ma-open="' + i + '"><span class="mxc-rank">' + k + '</span><span class="t"><b>' + escapeHtml(r.ad_name || "إعلان") + "</b><small>" + escapeHtml(r.campaign_name) + "</small></span>" +
      (r.specialty ? '<span class="mxc-pill sp">' + escapeHtml(r.specialty) + "</span>" : "") + '<span class="v">' + v + "</span></button>";
  }
  function ranksHtml(idx) {
    if (!idx.length) return '<section class="mxc-card mxc-empty"><p>لا توجد إعلانات مطابقة للفلاتر.</p></section>';
    var l = rankLists(idx), none = '<p class="mxc-none">مفيش إعلانات هنا دلوقتي.</p>';
    return '<div class="mxc-two">' +
      '<section class="mxc-card mxc-list" aria-label="أفضل 3" id="ma-best"><div class="mxc-lc-h"><span class="mxc-halo green">' + SVG.trophy + '</span><div><h3>أفضل 3</h3><p>أقل تكلفة لكل ليد</p></div></div>' +
      (l.best.length ? l.best.map(function (i, k) { return rankRow(i, k + 1); }).join("") : none) + "</section>" +
      '<section class="mxc-card mxc-list" aria-label="محتاج انتباه" id="ma-worst"><div class="mxc-lc-h"><span class="mxc-halo orange">' + SVG.warn + '</span><div><h3>محتاج انتباه</h3><p>أعلى تكلفة ليد، أو صرف أكتر من ' + fmtNum(ATTENTION_SPEND) + " ج ومجابش ليدز</p></div></div>" +
      (l.attention.length ? l.attention.map(function (i, k) { return rankRow(i, k + 1); }).join("") : none) + "</section></div>" +
      '<button type="button" class="mxc-card mxc-open-all" data-ma-all><span class="mxc-halo">' + SVG.list + '</span><span class="grow"><b>كل الإعلانات (' + fmtNum(idx.length) + ')</b><p>دوّر بالاسم، رتّب، وافتح أي إعلان تشوف كل أرقامه</p></span><span class="mxc-btn soft">افتح ' + SVG.open + "</span></button>";
  }

  // ───── الفلترة: زرار + شارات + نافذة ─────
  function chipLabel(k) {
    var v = filters[k];
    if (k === "account") return "الحساب: " + v;
    if (k === "campaign") return "الحملة: " + v;
    if (k === "specialty") return "التخصص: " + v;
    if (k === "objective") return "الهدف: " + objLabel(v);
    if (k === "status") return "الحالة: " + stLabel(v);
    return "من " + arDate(v);
  }
  function toolsHtml(withMeta) {
    var n = activeCount(), idx = filteredIdx();
    var camps = uniqSorted(idx.map(function (i) { return adRows[i].campaign_id; })).length;
    return '<button type="button" class="mxc-chip main" data-ma-filter-open>' + SVG.filter + "فلترة" + (n ? ' <span class="n">' + n + "</span>" : "") + "</button>" +
      Object.keys(EMPTY).filter(function (k) { return filters[k]; }).map(function (k) {
        return '<span class="mxc-chip act">' + escapeHtml(chipLabel(k)) + '<button type="button" data-ma-chip-x="' + k + '" aria-label="شيل الفلتر" title="شيل الفلتر">' + SVG.x + "</button></span>";
      }).join("") +
      (n ? '<button type="button" class="mxc-quiet" data-ma-reset>تصفير الفلاتر</button>' : "") +
      (withMeta ? '<span class="mxc-meta">' + fmtNum(idx.length) + " إعلان من " + fmtNum(adRows.length) + " · في " + fmtNum(camps) + " حملات</span>" : "");
  }
  function opt(key, value, label, count) {
    var on = (filters[key] || "") === value;
    return '<button type="button" class="mxc-opt' + (on ? " on" : "") + '" aria-pressed="' + on + '" data-ma-fopt="' + key + '" data-v="' + escapeHtml(value) + '">' + escapeHtml(label) + (count != null ? " <small>" + fmtNum(count) + "</small>" : "") + "</button>";
  }
  function filterSheetHtml() {
    var accounts = uniqSorted(adRows.map(function (r) { return r.account_name; }));
    var campaigns = uniqSorted(adRows.map(function (r) { return r.campaign_name; }));
    var specialties = uniqSorted(adRows.map(function (r) { return r.specialty; }));
    var objectives = uniqSorted(adRows.map(function (r) { return r.objective; }));
    var statuses = uniqSorted(adRows.map(function (r) { return r.status; }));
    var campCount = {}; adRows.forEach(function (r) { if (r.campaign_name) campCount[r.campaign_name] = (campCount[r.campaign_name] || 0) + 1; });
    var nq = norm(campQ), n = filteredIdx().length;
    var campList = '<button type="button" class="mxc-pick-row' + (!filters.campaign ? " on" : "") + '" data-ma-fopt="campaign" data-v=""><i></i>الكل<small>' + fmtNum(adRows.length) + "</small></button>" +
      campaigns.map(function (c) {
        return '<button type="button" class="mxc-pick-row' + (filters.campaign === c ? " on" : "") + '" data-ma-fopt="campaign" data-v="' + escapeHtml(c) + '" data-q="' + escapeHtml(norm(c)) + '"' + (nq && norm(c).indexOf(nq) < 0 ? " hidden" : "") + "><i></i>" + escapeHtml(c) + "<small>" + fmtNum(campCount[c]) + "</small></button>";
      }).join("");
    var dateLabel = filters.fromDate ? "من " + arDate(filters.fromDate) : "أي تاريخ";
    return '<span class="mxc-handle" aria-hidden="true"></span>' +
      '<div class="mxc-sh-h"><span class="mxc-halo">' + SVG.filter + '</span><div class="grow"><h3>فلترة الإعلانات</h3><p>اختار اللي محتاجه بس — الباقي يفضل «الكل»</p></div>' +
      '<button type="button" class="mxc-icon-btn" data-ma-sheet-close aria-label="إغلاق" title="إغلاق">' + SVG.x + "</button></div>" +
      '<div class="mxc-sh-b">' +
      '<div class="mxc-fld"><h4>الحساب</h4><div class="mxc-chips" id="ma-f-account">' + opt("account", "", "الكل") + accounts.map(function (a) { return opt("account", a, a); }).join("") + "</div></div>" +
      '<div class="mxc-fld"><h4>الحملة <span class="hint">· ' + fmtNum(campaigns.length) + ' حملة</span></h4><div class="mxc-pick" id="ma-f-campaign">' +
      '<label class="mxc-search">' + SVG.search + '<input id="ma-f-camp-q" type="search" autocomplete="off" placeholder="اكتب اسم الحملة…" aria-label="دوّر على حملة" value="' + escapeHtml(campQ) + '"></label>' +
      '<div class="mxc-pick-list">' + campList + '<p class="mxc-none" data-ma-camp-none' + (nq && !campaigns.some(function (c) { return norm(c).indexOf(nq) >= 0; }) ? "" : " hidden") + ">مفيش حملة بالاسم ده.</p></div></div></div>" +
      '<div class="mxc-fld"><h4>التخصص</h4><div class="mxc-chips" id="ma-f-specialty">' + opt("specialty", "", "الكل") + specialties.map(function (s) { return opt("specialty", s, s); }).join("") + "</div></div>" +
      '<div class="mxc-fld"><h4>الهدف</h4><div class="mxc-chips" id="ma-f-objective">' + opt("objective", "", "الكل") + objectives.map(function (o) { return opt("objective", o, objLabel(o)); }).join("") + "</div></div>" +
      '<div class="mxc-fld"><h4>الحالة</h4><div class="mxc-chips" id="ma-f-status">' + opt("status", "", "الكل") + statuses.map(function (s) { return opt("status", s, stLabel(s)); }).join("") + "</div></div>" +
      '<div class="mxc-fld"><h4>من تاريخ البدء</h4><div class="mxc-date-wrap"><label class="mxc-date-chip' + (filters.fromDate ? " on" : "") + '">' + SVG.cal + '<span>' + escapeHtml(dateLabel) + '</span><input type="date" id="ma-f-date" aria-label="من تاريخ البدء" value="' + escapeHtml(filters.fromDate) + '"></label>' +
      (filters.fromDate ? '<button type="button" class="mxc-quiet" data-ma-chip-x="fromDate">أي تاريخ</button>' : "") + "</div></div>" +
      "</div>" +
      '<div class="mxc-sh-f"><button type="button" class="mxc-btn quiet" id="ma-f-reset">تصفير الفلاتر</button><span class="grow"></span><button type="button" class="mxc-btn primary" id="ma-f-apply">اعرض ' + fmtNum(n) + " إعلان</button></div>";
  }

  // ───── «كل الإعلانات» ─────
  function sortedAll() {
    var nq = norm(allQ);
    var idx = filteredIdx().filter(function (i) { var r = adRows[i]; return !nq || norm(r.ad_name).indexOf(nq) >= 0 || norm(r.campaign_name).indexOf(nq) >= 0; });
    var cmp = {
      spend: function (a, b) { return Number(adRows[b].spend || 0) - Number(adRows[a].spend || 0); },
      cpl: function (a, b) { var x = cplOf(adRows[a]), y = cplOf(adRows[b]); if (x == null && y == null) return 0; if (x == null) return 1; if (y == null) return -1; return x - y; },
      "new": function (a, b) { return String(adRows[b].start_date || "").localeCompare(String(adRows[a].start_date || "")); }
    }[allSort];
    return idx.sort(function (a, b) { return cmp(a, b) || a - b; });
  }
  function isPhone() { return !!(window.matchMedia && window.matchMedia("(max-width:720px)").matches); }
  function allRowsHtml() {
    var idx = sortedAll(), total = idx.length, phone = isPhone();
    var pages = Math.max(1, Math.ceil(total / PAGE)); if (allPage > pages) allPage = pages;
    var shown = phone ? idx.slice(0, mShown) : idx.slice((allPage - 1) * PAGE, allPage * PAGE);
    if (!total) return '<p class="mxc-none">' + (allQ ? "مفيش إعلان بالاسم ده." : "لا توجد إعلانات مطابقة للفلاتر.") + "</p>";
    var rows = shown.map(function (i) {
      var r = adRows[i], c = cplOf(r);
      return '<button type="button" class="mxc-trow' + (i === openAd ? " sel" : "") + '" data-ma-open="' + i + '" data-ma-ad="' + i + '"><span class="t"><b>' + escapeHtml(r.ad_name || "إعلان") + "</b><small>" + escapeHtml(r.campaign_name) + "</small></span>" +
        '<span class="spc">' + (r.specialty ? '<span class="mxc-pill sp">' + escapeHtml(r.specialty) + "</span>" : "—") + "</span>" +
        '<span class="n s1"><span class="lbl">الصرف</span><b>' + fmtMoney(r.spend) + "</b></span>" +
        '<span class="n s2"><span class="lbl">تكلفة الليد</span><b>' + (c == null ? "—" : fmtMoney(c)) + "</b></span>" +
        '<span class="stc">' + statusChip(r.status) + "</span></button>";
    }).join("");
    var from = phone ? 1 : (allPage - 1) * PAGE + 1, to = phone ? shown.length : Math.min(total, allPage * PAGE);
    var pager = '<div class="mxc-pager"><span class="info">عرض ' + fmtNum(from) + "–" + fmtNum(to) + " من " + fmtNum(total) + "</span>";
    if (phone) {
      if (shown.length < total) pager += '<button type="button" class="mxc-btn soft mxc-more-m" data-ma-more>عرض ' + fmtNum(Math.min(PAGE, total - shown.length)) + " كمان</button>";
    } else if (pages > 1) {
      var nums = [];
      for (var p = 1; p <= pages; p++) if (p === 1 || p === pages || Math.abs(p - allPage) <= 1) nums.push(p); else if (nums[nums.length - 1] !== "…") nums.push("…");
      pager += '<div class="mxc-pages"><button type="button" data-ma-page="' + (allPage - 1) + '" aria-label="الصفحة السابقة" title="الصفحة السابقة"' + (allPage === 1 ? " disabled" : "") + ">" + SVG.right + "</button>" +
        nums.map(function (p) { return p === "…" ? "<span>…</span>" : '<button type="button" data-ma-page="' + p + '"' + (p === allPage ? ' class="on" aria-current="page"' : "") + ">" + p + "</button>"; }).join("") +
        '<button type="button" data-ma-page="' + (allPage + 1) + '" aria-label="الصفحة التالية" title="الصفحة التالية"' + (allPage === pages ? " disabled" : "") + ">" + SVG.left + "</button></div>";
    }
    return '<div class="mxc-thead"><span>الإعلان</span><span>التخصص</span><span class="n">الصرف</span><span class="n">تكلفة الليد</span><span>الحالة</span></div>' + rows + pager + "</div>";
  }
  function allViewHtml() {
    var sorts = [["spend", "الأعلى صرف"], ["cpl", "أقل تكلفة ليد"], ["new", "الأحدث"]];
    return '<section class="mxc-card mxc-tools-card"><div class="mxc-tools-top"><label class="mxc-search">' + SVG.search +
      '<input id="ma-all-q" type="search" autocomplete="off" placeholder="دوّر باسم الإعلان أو الحملة…" aria-label="دوّر باسم الإعلان أو الحملة" value="' + escapeHtml(allQ) + '"></label>' +
      '<div class="mxc-seg" role="group" aria-label="الترتيب">' + sorts.map(function (s) { return '<button type="button" data-ma-sort="' + s[0] + '" aria-pressed="' + (allSort === s[0]) + '" class="' + (allSort === s[0] ? "on" : "") + '">' + s[1] + "</button>"; }).join("") + "</div></div>" +
      '<div class="mxc-tools" id="ma-all-tools">' + toolsHtml(false) + "</div></section>" +
      '<section class="mxc-card mxc-table-card" id="ma-ads-table">' + allRowsHtml() + "</section>";
  }

  // ───── تفاصيل الإعلان (الـ19 خانة) ─────
  function adPanelHtml(r) {
    var money = function (v, d) { return v == null ? "—" : fmtMoney(v, d); };
    var link = contentByAdId[r.ad_id];
    var grp = function (title, facts) { return '<div class="mxc-grp"><h4>' + title + '</h4><dl class="mxc-facts mx-facts">' + facts.map(function (f) { return "<div><dt>" + f[0] + "</dt><dd>" + f[1] + "</dd></div>"; }).join("") + "</dl></div>"; };
    return '<span class="mxc-handle" aria-hidden="true"></span>' +
      '<div class="mxc-sh-h"><span class="mxc-halo">' + SVG.ad + '</span><div class="grow"><h3>' + escapeHtml(r.ad_name || "إعلان") + "</h3><p>" + escapeHtml(r.campaign_name) + "</p></div>" +
      '<button type="button" class="mxc-icon-btn" data-ma-panel-close aria-label="إغلاق" title="إغلاق">' + SVG.x + "</button></div>" +
      '<div class="mxc-sh-b"><p class="mxc-sh-title">تفاصيل الإعلان</p>' +
      '<dl class="mxc-mini"><div><dt>الإنفاق</dt><dd>' + fmtMoney(r.spend) + "</dd></div><div><dt>محادثات</dt><dd>" + fmtNum(r.msg_conv) + "</dd></div><div><dt>ليدز</dt><dd>" + fmtNum(r.leads) + "</dd></div></dl>" +
      grp("الإعلان", [["الحملة", escapeHtml(r.campaign_name || "—")], ["المجموعة الإعلانية", escapeHtml(r.adset_name || "—")], ["الإعلان", escapeHtml(r.ad_name || "—")], ["الكرييتف", escapeHtml(r.creative_title || "—")],
        ["التخصص", escapeHtml(r.specialty || "—")], ["الهدف", escapeHtml(objLabel(r.objective))], ["الحالة", statusChip(r.status)]]) +
      grp("الصرف والتكلفة", [["الإنفاق", fmtMoney(r.spend)], ["تكلفة المحادثة", money(r.cost_per_msg_conv)], ["تكلفة الليد (CPL)", money(r.cost_per_lead)], ["تكلفة النقرة (CPC)", money(r.cpc, 2)], ["تكلفة الألف ظهور (CPM)", money(r.cpm, 2)]]) +
      grp("الوصول والنتائج", [["الوصول", fmtNum(r.reach)], ["الظهور", fmtNum(r.impressions)], ["النقرات", fmtNum(r.clicks)], ["نسبة النقر (CTR)", fmtPct(r.ctr)], ["محادثات", fmtNum(r.msg_conv)], ["ليدز (Leads)", fmtNum(r.leads)]]) +
      '<div class="mxc-grp"><h4>المحتوى المرتبط</h4><dl class="mxc-facts mx-facts link"><div><dt>المحتوى المرتبط</dt><dd>' +
      (link ? '<button type="button" class="mxc-link-content" data-goto-content="' + escapeHtml(link.id) + '">' + SVG.link + "<span><b>" + escapeHtml(Object.keys(link.titles).join("، ")) + "</b>افتح المادة</span></button>" : "مفيش مادة مرتبطة") +
      "</dd></div></dl></div></div>";
  }

  // ───── باقي الأقسام (نفس البيانات، كروت هادية) ─────
  function specialtyHtml() {
    if (!specialtyRows.length) return '<p class="mxc-none">لا توجد بيانات.</p>';
    return '<div class="mxc-sp-grid">' + specialtyRows.map(function (r) {
      return '<article class="mxc-card mxc-sp"><div class="mxc-lc-h"><div><h3>' + escapeHtml(r.specialty || "—") + "</h3><p>" + escapeHtml(objLabel(r.objective)) + " · " + fmtNum(r.ads) + " إعلان</p></div></div>" +
        '<dl class="mxc-kpi-row three">' + stat("الإنفاق", fmtMoney(r.spend)) + stat("تكلفة المحادثة", r.weighted_cost_per_msg_conv == null ? "—" : fmtMoney(r.weighted_cost_per_msg_conv)) +
        stat("تكلفة الليد (CPL)", r.weighted_cost_per_lead == null ? "—" : fmtMoney(r.weighted_cost_per_lead)) + "</dl>" +
        '<details class="mxc-details"><summary>كل الأرقام</summary><dl class="mxc-facts">' +
        [["الهدف", escapeHtml(objLabel(r.objective))], ["إعلانات", fmtNum(r.ads)], ["محادثات", fmtNum(r.msg_conv)], ["ليدز (Leads)", fmtNum(r.leads)],
          ["نسبة النقر (CTR)", r.ctr_pct == null ? "—" : r.ctr_pct + "%"], ["تكلفة النقرة (CPC)", r.cpc == null ? "—" : fmtMoney(r.cpc, 2)], ["تكلفة الألف ظهور (CPM)", r.cpm == null ? "—" : fmtMoney(r.cpm, 2)]]
          .map(function (f) { return "<div><dt>" + f[0] + "</dt><dd>" + f[1] + "</dd></div>"; }).join("") + "</dl></details></article>";
    }).join("") + "</div>";
  }
  function creativeTableHtml() {
    if (!creativeRows.length) return '<p class="mxc-none">لا توجد بيانات.</p>';
    var html = '<div class="mxc-tw"><table class="mxc-table"><thead><tr>' +
      "<th>Creative Group</th><th>التخصص</th><th>Hook</th><th>الزاوية</th><th>النوع</th><th>مرّات التشغيل</th>" +
      "<th>الإنفاق</th><th>النتائج</th><th>محادثات</th><th>Leads</th><th>تكلفة النتيجة</th><th>المحتوى المرتبط</th></tr></thead><tbody>";
    creativeRows.forEach(function (r) {
      html += '<tr><td class="id">' + escapeHtml(r.creative_group_id) + "</td><td>" + escapeHtml(r.specialty) + "</td>" +
        "<td>" + escapeHtml(r.hook_type) + "</td><td>" + escapeHtml(r.content_angle) + "</td><td>" + escapeHtml(r.creative_type) + "</td>" +
        "<td>" + fmtNum(r.runs) + "</td><td>" + fmtMoney(r.spend) + "</td><td>" + fmtNum(r.results) + "</td>" +
        "<td>" + fmtNum(r.msg_conv) + "</td><td>" + fmtNum(r.leads) + "</td>" +
        "<td>" + (r.weighted_cost_per_result == null ? "—" : fmtMoney(r.weighted_cost_per_result)) + "</td>" +
        "<td>" + contentLinkCellHtml(contentByGroupId[r.creative_group_id]) + "</td></tr>";
    });
    return html + "</tbody></table></div>";
  }
  function leadAttributionHtml() {
    var total = leadRows.length;
    var isAd = function (l) { return l.matched_meta_ad_id || l.has_ad; };
    var attributed = leadRows.filter(isAd).length;
    var recent = leadRows.filter(isAd).slice(0, 30), shown = leadsAll ? recent : recent.slice(0, 5);
    var html = '<section class="mxc-card mxc-pad"><dl class="mxc-kpi-row three">' +
      stat("إجمالي الليدز", fmtNum(total)) + stat("ليدز مرتبطة بإعلان Meta", fmtNum(attributed)) + stat("ليدز من غير إسناد", fmtNum(total - attributed)) + "</dl>" +
      '<p class="mxc-note">الليد بيترّبط بإعلان لما يكون جاي من إعلان معروف (الربط مابيتحطش أوتوماتيك على الليدز القديمة) — الليدز من غير إسناد فضلت زي ما هي وظاهرة عادي في تاب «إدارة الليدز والتواصل».</p></section>';
    if (recent.length) {
      html += '<section class="mxc-card mxc-pad"><h3 class="mxc-h">آخر الليدز المرتبطة بإعلان</h3><div class="mxc-tw"><table class="mxc-table"><thead><tr><th>العميل</th><th>تاريخ الاستلام</th><th>الإعلان</th><th>الحملة</th><th>التخصص</th></tr></thead><tbody>';
      shown.forEach(function (l) {
        html += "<tr><td>" + escapeHtml(l.customer_name) + "</td><td>" + fmtDate(l.received_at) + "</td>" +
          "<td>" + escapeHtml(l.matched_ad_name || (l.meta_ad_id ? ("إعلان " + l.meta_ad_id) : "—")) + "</td>" +
          "<td>" + escapeHtml(l.matched_campaign_name) + "</td><td>" + escapeHtml(l.matched_specialty) + "</td></tr>";
      });
      html += "</tbody></table></div>" + (recent.length > 5 ? '<div class="mxc-more"><button type="button" data-ma-leads-all aria-expanded="' + leadsAll + '">' + (leadsAll ? "أقل" : "عرض الكل (" + fmtNum(recent.length) + ")") + "</button></div>" : "") + "</section>";
    }
    return html;
  }

  // توكن قراءة Meta (System User + ads_read): خانة كتابة فقط للسوبر أدمن. السيرفر بيحفظه ومبيرجعش أبداً.
  function isSuper() { var a = window.SSMPDAuth && window.SSMPDAuth.currentAdmin; return !!(a && a.role === "super_admin"); }
  function tokenBoxHtml() {
    if (!isSuper()) return "";
    return '<section class="mxc-card mxc-pad"><div class="mxc-lc-h"><span class="mxc-halo">' + SVG.key + '</span><div><h3>ربط قراءة Meta (للسوبر أدمن بس)</h3>' +
      "<p>الصق توكن System User بصلاحية قراءة الأداء (ads_read) فقط. بيتحفظ على السيرفر ومش بيظهر تاني لأي حد.</p></div></div>" +
      '<div class="mxc-token"><input id="ma-token" class="mxc-input" type="password" autocomplete="off" spellcheck="false" placeholder="الصق التوكن هنا" aria-label="توكن قراءة Meta">' +
      '<button type="button" class="mxc-btn primary" id="ma-token-save">حفظ</button></div><p id="ma-token-msg" class="mxc-note" role="status"></p></section>';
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

  // ───── العائد على الصرف (كارت فوق) ─────
  function tabsList(filteredCount) {
    var t = [["ads", "تفاصيل الإعلانات", filteredCount], ["specialty", "الأداء حسب التخصص"], ["creative", "أداء الكرييتف"], ["leads", "إسناد الليدز"],
      ["roi", "العائد على الصرف"], ["content", "الربط بالمحتوى"]];
    if (isSuper()) t.push(["token", 'ربط قراءة Meta <span class="su">للسوبر أدمن</span>']);
    return t;
  }
  function stripHtml() {
    var api = window.SSMPDAdsRoi, s = api && api.summary ? api.summary() : null;
    var periods = [["7", "آخر 7 أيام"], ["28", "آخر 28 يوم"], ["month", "الشهر الحالي"], ["all", "من البداية"]];
    var n = function (v) { return Number(v || 0).toLocaleString("en-US", { maximumFractionDigits: 0 }); };
    var head = '<div class="mxc-roi-h"><div><h2>العائد على الصرف</h2>' + (s && !s.loading && !s.error && s.count ? "<p>من " + n(s.count) + " حملة</p>" : "") + "</div>" +
      '<div class="mxc-seg" role="tablist" aria-label="الفترة">' + periods.map(function (p) {
        var on = s && s.period === p[0];
        return '<button type="button" role="tab" aria-selected="' + !!on + '" class="' + (on ? "on" : "") + '" data-ma-period="' + p[0] + '">' + p[1] + "</button>";
      }).join("") + "</div></div>";
    if (!s || s.loading) return head + '<p class="mxc-note">بيحمّل العائد على الصرف…</p>';
    if (s.error) return head + '<p class="mxc-note">' + escapeHtml(s.error) + "</p>";
    var t = s.totals;
    if (!s.count || (t.spend === 0 && t.leads === 0)) return head + '<p class="mxc-note">لسه مفيش صرف على الإعلانات — أول ما تبدأ حملة تصرف، الأرقام هتظهر هنا.</p>';
    var st = function (label, value, sub) { return '<div class="mxc-stat"><dt>' + label + "</dt><dd>" + value + '</dd><span class="sub">' + sub + "</span></div>"; };
    return head + '<dl class="mxc-roi-grid mx-flow">' +
      st("الصرف", n(t.spend) + "<small>ج</small>", "من " + n(s.count) + " حملة") +
      st("الليدز", n(t.leads), n(t.msg) + " ماسنجر · " + n(t.form) + " فورم") +
      st("الحجوزات", n(t.booked), (t.leads ? Math.round(100 * t.booked / t.leads) + "% من الليدز" : "—") + " · حضر " + n(t.attended)) +
      st("الإيراد", n(t.revenue) + "<small>ج</small>", t.cpb == null ? "تكلفة الحجز —" : "تكلفة الحجز " + n(t.cpb) + " ج") +
      '<div class="mxc-roas"><dt>العائد على الصرف</dt><dd>' + (t.roas == null ? "—" : '<bdi dir="ltr">' + t.roas.toFixed(1) + "×</bdi>") + "</dd>" +
      '<span class="sub">' + (t.roas == null ? "&nbsp;" : "كل 1 ج رجّع " + '<bdi dir="ltr">' + t.roas.toFixed(1) + "</bdi> ج") + "</span></div></dl>";
  }
  function paintStrip() {
    var box = document.getElementById("ma-roi-strip"); if (!box) return;
    box.innerHTML = stripHtml();
    box.querySelectorAll("[data-ma-period]").forEach(function (b) {
      b.onclick = function () { if (window.SSMPDAdsRoi && window.SSMPDAdsRoi.setPeriod) window.SSMPDAdsRoi.setPeriod(b.getAttribute("data-ma-period")); };
    });
  }

  // ───── رسم الأجزاء المتغيّرة ─────
  function $(id) { return document.getElementById(id); }
  function paint() {
    if (!rootEl) return;
    var idx = filteredIdx(), rows = idx.map(function (i) { return adRows[i]; });
    if (openAd >= 0 && idx.indexOf(openAd) < 0) { openAd = -1; if (sheet === "detail") sheet = ""; }
    var shell = rootEl.querySelector(".mxc"); if (!shell) return;
    shell.classList.toggle("is-all", view === "all");
    $("ma-head-title").textContent = view === "all" ? "كل الإعلانات" : "إعلانات Meta Ads";
    $("ma-head-sub").textContent = view === "all" ? fmtNum(idx.length) + " إعلان مطابق للفلترة · من " + fmtNum(adRows.length) : "كل جنيه اتصرف على الإعلانات رجع كام ليد وكام حجز وكام إيراد";
    $("ma-tools").innerHTML = toolsHtml(true);
    var cnt = rootEl.querySelector('[data-ma-tab="ads"] .mxc-n'); if (cnt) cnt.textContent = fmtNum(idx.length);
    $("ma-kpis").innerHTML = kpiSectionHtml(computeKpis(rows));
    $("ma-ranks").innerHTML = ranksHtml(idx);
    $("ma-all-view").innerHTML = view === "all" ? allViewHtml() : "";
    var panel = $("ma-ad-panel"), fs = $("ma-filter-sheet"), scrim = $("ma-scrim");
    var r = sheet === "detail" && openAd >= 0 ? adRows[openAd] : null;
    panel.hidden = !r; panel.innerHTML = r ? adPanelHtml(r) : "";
    fs.hidden = sheet !== "filter"; fs.innerHTML = sheet === "filter" ? filterSheetHtml() : "";
    scrim.hidden = !(r || sheet === "filter");
    wire();
  }
  function setFilter(k, v) { filters[k] = v; openAd = -1; allPage = 1; mShown = PAGE; paint(); }
  function resetFilters() { filters = Object.assign({}, EMPTY); campQ = ""; openAd = -1; allPage = 1; mShown = PAGE; paint(); }
  function openSheet(name) { sheet = name; paint(); var f = rootEl.querySelector(name === "filter" ? "#ma-filter-sheet [data-ma-sheet-close]" : "#ma-ad-panel [data-ma-panel-close]"); if (f) f.focus({ preventScroll: true }); }
  function closeSheet() {
    var was = sheet, ad = openAd; sheet = ""; campQ = ""; if (was === "detail") openAd = -1; paint();
    var back = was === "detail" ? rootEl.querySelector('[data-ma-open="' + ad + '"]') : rootEl.querySelector("[data-ma-filter-open]");
    if (back) back.focus({ preventScroll: true });
  }
  function wire() {
    var el = rootEl;
    el.querySelectorAll("[data-ma-filter-open]").forEach(function (b) { b.onclick = function () { openSheet("filter"); }; });
    el.querySelectorAll("[data-ma-chip-x]").forEach(function (b) { b.onclick = function () { setFilter(b.getAttribute("data-ma-chip-x"), ""); }; });
    el.querySelectorAll("[data-ma-reset], #ma-f-reset").forEach(function (b) { b.onclick = resetFilters; });
    el.querySelectorAll("[data-ma-fopt]").forEach(function (b) { b.onclick = function () { setFilter(b.getAttribute("data-ma-fopt"), b.getAttribute("data-v")); }; });
    el.querySelectorAll("[data-ma-open]").forEach(function (b) { b.onclick = function () { openAd = Number(b.getAttribute("data-ma-open")); openSheet("detail"); }; });
    el.querySelectorAll("[data-ma-all]").forEach(function (b) { b.onclick = function () { view = "all"; allPage = 1; mShown = PAGE; paint(); window.scrollTo && window.scrollTo(0, 0); var q = $("ma-all-q"); if (q) q.focus({ preventScroll: true }); }; });
    el.querySelectorAll("[data-ma-sort]").forEach(function (b) { b.onclick = function () { allSort = b.getAttribute("data-ma-sort"); allPage = 1; mShown = PAGE; paint(); }; });
    el.querySelectorAll("[data-ma-page]").forEach(function (b) { b.onclick = function () { allPage = Number(b.getAttribute("data-ma-page")); paint(); }; });
    el.querySelectorAll("[data-ma-more]").forEach(function (b) { b.onclick = function () { mShown += PAGE; paint(); }; });
    el.querySelectorAll("[data-ma-panel-close], [data-ma-sheet-close], #ma-f-apply").forEach(function (b) { b.onclick = closeSheet; });
    var more = el.querySelector("[data-ma-kpis-more]"); if (more) more.onclick = function () { kpisOpen = !kpisOpen; paint(); };
    var q = $("ma-all-q");
    if (q) q.oninput = function () { allQ = q.value; allPage = 1; mShown = PAGE; var box = $("ma-ads-table"); box.innerHTML = allRowsHtml(); wire(); };
    var cq = $("ma-f-camp-q");
    if (cq) cq.oninput = function () {
      campQ = cq.value; var nq = norm(campQ), any = false;
      el.querySelectorAll("#ma-f-campaign [data-q]").forEach(function (b) { var hit = !nq || b.getAttribute("data-q").indexOf(nq) >= 0; b.hidden = !hit; any = any || hit; });
      var none = el.querySelector("[data-ma-camp-none]"); if (none) none.hidden = any || !nq;
    };
    var d = $("ma-f-date"); if (d) d.onchange = function () { setFilter("fromDate", d.value); };
    wireGotoContentButtons($("ma-ad-panel"));
  }

  function showTab(el, key) {
    tab = key;
    el.querySelectorAll("[data-ma-tab]").forEach(function (b) { var on = b.getAttribute("data-ma-tab") === key; b.classList.toggle("on", on); b.setAttribute("aria-selected", on); });
    el.querySelectorAll("[data-ma-pane]").forEach(function (p) { p.hidden = p.getAttribute("data-ma-pane") !== key; });
    var tools = $("ma-tools"); if (tools) tools.hidden = key !== "ads";
    var on = el.querySelector('[data-ma-tab="' + key + '"]'); if (on && on.scrollIntoView) on.scrollIntoView({ block: "nearest", inline: "nearest" });
  }
  function pageBack(el) {
    // خطوة جوه الشاشة الأول (المالك 2026-11-26): نافذة مفتوحة ← «كل الإعلانات» ← تاب تاني ← الشاشة اللي قبلها في الداشبورد.
    if (sheet) { closeSheet(); return; }
    if (view === "all") { view = "main"; paint(); return; }
    if (tab !== "ads") { showTab(el, "ads"); return; }
    if (window.SSMPDBackNav && window.SSMPDBackNav.back) window.SSMPDBackNav.back();
  }
  function onKey(e) {
    if (e.key !== "Escape" || !rootEl || !document.body.contains(rootEl.querySelector(".mxc"))) return;
    if (sheet) { e.preventDefault(); closeSheet(); }
  }

  function renderAll(el) {
    rootEl = el; view = "main"; sheet = ""; openAd = -1;
    if (tab === "token" && !isSuper()) tab = "ads";
    var filtered = applyFilters(adRows);
    var pane = function (key, inner) { return '<div class="mxc-pane" data-ma-pane="' + key + '"' + (tab === key ? "" : " hidden") + ">" + inner + "</div>"; };
    var sec = function (title, inner) { return '<h3 class="mxc-pane-h">' + title + "</h3>" + inner; };
    el.innerHTML = '<div class="mx-shell calm mxc" dir="rtl">' +
      '<header class="mxc-card mxc-head"><button type="button" class="mxc-icon-btn" data-ma-page-back aria-label="رجوع" title="رجوع">' + SVG.back + "</button>" +
      '<div class="grow"><h2 id="ma-head-title">إعلانات Meta Ads</h2><p id="ma-head-sub"></p></div></header>' +
      '<section class="mxc-card mxc-roi mxc-main-only" id="ma-roi-strip" aria-label="العائد على الصرف"></section>' +
      '<section class="mxc-card mxc-nav mxc-main-only" aria-label="الأقسام"><div class="mxc-tabs-wrap"><div class="mxc-tabs" role="tablist" aria-label="أقسام الإعلانات">' + tabsList(filtered.length).map(function (t) {
        return '<button type="button" role="tab" class="mxc-tab' + (tab === t[0] ? " on" : "") + '" aria-selected="' + (tab === t[0]) + '" data-ma-tab="' + t[0] + '">' + t[1] + (t[2] != null ? ' <span class="mxc-n">' + fmtNum(t[2]) + "</span>" : "") + "</button>";
      }).join("") + '</div><span class="mxc-fade" aria-hidden="true">' + SVG.left + "</span></div>" +
      '<div class="mxc-tools" id="ma-tools"' + (tab === "ads" ? "" : " hidden") + "></div></section>" +
      '<div class="mxc-main-only mxc-panes">' +
      pane("ads", '<section class="mxc-card mxc-kpis" id="ma-kpis" aria-label="الأرقام"></section><div id="ma-ranks" class="mxc-stack"></div>') +
      pane("specialty", sec("الأداء حسب التخصص", specialtyHtml())) +
      pane("creative", sec("أداء الكرييتف (حسب Creative Group)", '<section class="mxc-card mxc-pad">' + creativeTableHtml() + "</section>")) +
      pane("leads", sec("إسناد الليدز لإعلانات Meta", '<div class="mxc-stack" id="ma-leads">' + leadAttributionHtml() + "</div>")) +
      pane("roi", sec("العائد على الصرف", '<section class="mxc-card mxc-pad"><div class="section" id="ma-roi"></div></section>')) +
      pane("content", sec("الربط بالمحتوى", '<section class="mxc-card mxc-pad"><div class="mxc-lc-h"><span class="mxc-halo">' + SVG.link + '</span><p class="mxc-note">' +
        "الربط بيتم يدويًا من مودال المادة نفسها (تابات إنتاج المحتوى/إدارة المحتوى/التصميم — قسم «أداء إعلانات Meta»). " +
        "لما مادة تبقى مرتبطة، اسمها بيظهر في «المحتوى المرتبط» في جدول الكرييتف وفي تفاصيل كل إعلان — دوس عليه للفتح.</p></div></section>")) +
      (isSuper() ? pane("token", sec("ربط قراءة Meta", tokenBoxHtml())) : "") +
      "</div>" +
      '<div id="ma-all-view" class="mxc-all-only mxc-stack"></div>' +
      '<div class="mxc-scrim" id="ma-scrim" hidden></div>' +
      '<aside class="mxc-sheet side" id="ma-ad-panel" aria-label="تفاصيل الإعلان" hidden></aside>' +
      '<div class="mxc-sheet dialog" id="ma-filter-sheet" role="dialog" aria-label="فلترة الإعلانات" hidden></div>' +
      "</div>";
    if (window.SSMPDAdsRoi) { window.SSMPDAdsRoi.onPaint = paintStrip; window.SSMPDAdsRoi.mount(document.getElementById("ma-roi")); }
    paintStrip();
    el.querySelectorAll("[data-ma-tab]").forEach(function (b) { b.onclick = function () { showTab(el, b.getAttribute("data-ma-tab")); }; });
    var back = el.querySelector("[data-ma-page-back]"); if (back) back.onclick = function () { pageBack(el); };
    $("ma-scrim").onclick = closeSheet;
    var lb = el.querySelector("#ma-leads");
    if (lb) lb.addEventListener("click", function (e) { if (e.target.closest("[data-ma-leads-all]")) { leadsAll = !leadsAll; lb.innerHTML = leadAttributionHtml(); } });
    if (!window.__ssmpdMetaAdsEsc) { window.__ssmpdMetaAdsEsc = true; document.addEventListener("keydown", onKey); }
    wireTokenBox();
    wireGotoContentButtons(el.querySelector('[data-ma-pane="creative"]'));
    paint();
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
      el.innerHTML = '<div class="section"><p style="color:var(--c-negative);">تعذّر تحميل بيانات Meta Ads: ' + escapeHtml(e.message || e) + "</p></div>";
    });
  }

  window.SSMPDRenderMetaAds = { render: render, _objLabel: objLabel, _rank: function () { return rankLists(filteredIdx()); } };
})();
