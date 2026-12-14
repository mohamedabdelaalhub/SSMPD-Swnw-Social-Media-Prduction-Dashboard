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
  function fmtMoney(n, d) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : window.SSMPDMoney.format(n, { max: d == null ? undefined : d, unit: "ج.م" }); }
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
  // owner 2026-12-13: «شغال» only when Meta says ACTIVE **and** the ad really spent in the last days (ads_live_state, content-ads-fresh.js)
  function statusChip(st, row) {
    var F = window.SSMPDAdsFresh, f = F && row ? F.liveOf(row) : { known: false, live: true };
    if (/^ACTIVE$/i.test(st || "") && f.known && !f.live) return '<span class="mxc-pill st idle">شغّال في Meta بس ' + escapeHtml(F.idleLabel(f)) + "</span>";
    return '<span class="mxc-pill st' + (/^ACTIVE$/i.test(st || "") ? " on" : "") + '">' + escapeHtml(stLabel(st)) + "</span>";
  }
  function isLiveAd(r) { var F = window.SSMPDAdsFresh; return !F || F.liveOf(r).live; }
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
    video: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="6" width="13" height="12" rx="2"/><path d="M16 10l5-3v10l-5-3"/></svg>',
    image: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="2"/><path d="M21 16l-5-5-9 9"/></svg>',
    stack: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="6" y="3" width="13" height="13" rx="2"/><path d="M3 8v11a2 2 0 002 2h11"/></svg>',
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
  // «كل التصاميم» و«كل الحملات» (تصور التابين المعتمد 2026-12-06): view = "cr-all" / "roi-all"، والنافذة sheet = "cr" / "camp".
  var openCr = -1, crQ = "", crSort = "spend", crPage = 1, crShown = PAGE;
  var openCamp = "", campAllQ = "", campSort = "spend", campPage = 1, campShown = PAGE;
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
    var noLead = idx.filter(function (i) { var r = adRows[i]; return isLiveAd(r) && !(Number(r.leads) > 0) && Number(r.spend || 0) > ATTENTION_SPEND; })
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
      '<section class="mxc-card mxc-list" aria-label="محتاج انتباه" id="ma-worst"><div class="mxc-lc-h"><span class="mxc-halo orange">' + SVG.warn + '</span><div><h3>محتاج انتباه</h3><p>أعلى تكلفة ليد، أو صرف أكتر من ' + fmtNum(ATTENTION_SPEND) + " ج.م ومجابش ليدز</p></div></div>" +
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
        '<span class="stc">' + statusChip(r.status, r) + "</span></button>";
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
        ["التخصص", escapeHtml(r.specialty || "—")], ["الهدف", escapeHtml(objLabel(r.objective))], ["الحالة", statusChip(r.status, r)]]) +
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
  // ───── «أداء الكرييتف» (المالك 2026-12-06 «موافق على الاتنين، كمّل»؛ docs/ui-references/mockups/calm-metaads-tabs-v2.html) ─────
  // بدل جدول الـ12 عمود: «أفضل 3 تصاميم» + «محتاج انتباه» + «كل التصاميم» (بحث، ترتيب، 10 في الصفحة)، وكل تصميم بيفتح الـ12 خانة كلها.
  function cprOf(r) { return r.weighted_cost_per_result == null || isNaN(r.weighted_cost_per_result) ? null : Number(r.weighted_cost_per_result); }
  function crRanks() {
    var idx = creativeRows.map(function (_, i) { return i; });
    var withRes = idx.filter(function (i) { return cprOf(creativeRows[i]) != null; });
    var best = withRes.slice().sort(function (a, b) { return cprOf(creativeRows[a]) - cprOf(creativeRows[b]) || a - b; }).slice(0, 3);
    // نفس قاعدة الإعلانات (المالك 2026-12-06): صرف أكتر من 500 ج.م من غير نتايج الأول، وبعدها أعلى تكلفة نتيجة.
    var zero = idx.filter(function (i) { var r = creativeRows[i]; return !(Number(r.results) > 0) && Number(r.spend || 0) > ATTENTION_SPEND; })
      .sort(function (a, b) { return Number(creativeRows[b].spend || 0) - Number(creativeRows[a].spend || 0) || a - b; });
    var worst = withRes.filter(function (i) { return best.indexOf(i) < 0 && zero.indexOf(i) < 0; })
      .sort(function (a, b) { return cprOf(creativeRows[b]) - cprOf(creativeRows[a]) || a - b; });
    return { best: best, attention: zero.concat(worst).slice(0, 3) };
  }
  function crIcon(t) { t = String(t || ""); return /فيديو|ريل|reel|video/i.test(t) ? SVG.video : /صور|image|photo/i.test(t) ? SVG.image : SVG.stack; }
  function crSub(r) { return [r.hook_type, r.content_angle, r.creative_type].filter(function (v) { return v; }).map(escapeHtml).join(" · "); }
  function crCost(r) {
    var c = cprOf(r);
    if (c != null) return { html: "<b>" + fmtMoney(c) + "</b><small>تكلفة النتيجة</small>", text: fmtMoney(c) };
    if (!(Number(r.results) > 0)) return { html: '<b class="warn">مفيش نتايج</b><small>صرف ' + fmtMoney(r.spend) + "</small>", text: "—" };
    return { html: "<b>—</b><small>تكلفة النتيجة</small>", text: "—" };
  }
  function crRow(i, k) {
    var r = creativeRows[i];
    return '<button type="button" class="mxc-row" data-ma-cr-open="' + i + '"><span class="mxc-rank">' + k + '</span><span class="mxc-halo violet sm">' + crIcon(r.creative_type) + "</span>" +
      '<span class="t"><b><bdi dir="ltr">' + escapeHtml(r.creative_group_id || "—") + "</bdi></b><small>" + crSub(r) + "</small></span>" +
      (r.specialty ? '<span class="mxc-pill sp">' + escapeHtml(r.specialty) + "</span>" : "") + '<span class="v">' + crCost(r).html + "</span></button>";
  }
  function creativeMainHtml() {
    if (!creativeRows.length) return '<section class="mxc-card mxc-pad"><p class="mxc-none">لا توجد بيانات.</p></section>';
    var l = crRanks(), none = '<p class="mxc-none">مفيش تصاميم هنا دلوقتي.</p>';
    return '<div class="mxc-two">' +
      '<section class="mxc-card mxc-list" aria-label="أفضل 3 تصاميم" id="ma-cr-best"><div class="mxc-lc-h"><span class="mxc-halo green">' + SVG.trophy + '</span><div><h3>أفضل 3 تصاميم</h3><p>أقل تكلفة لكل نتيجة</p></div></div>' +
      (l.best.length ? l.best.map(function (i, k) { return crRow(i, k + 1); }).join("") : none) + "</section>" +
      '<section class="mxc-card mxc-list" aria-label="محتاج انتباه" id="ma-cr-worst"><div class="mxc-lc-h"><span class="mxc-halo orange">' + SVG.warn + '</span><div><h3>محتاج انتباه</h3><p>صرف أكتر من ' + fmtNum(ATTENTION_SPEND) + " ج.م من غير نتايج، أو أعلى تكلفة نتيجة</p></div></div>" +
      (l.attention.length ? l.attention.map(function (i, k) { return crRow(i, k + 1); }).join("") : none) + "</section></div>" +
      '<button type="button" class="mxc-card mxc-open-all" data-ma-cr-all><span class="mxc-halo">' + SVG.list + '</span><span class="grow"><b>كل التصاميم (' + fmtNum(creativeRows.length) + ")</b><p>دوّر بالاسم أو الـHook، رتّب، وافتح أي تصميم تشوف كل أرقامه</p></span>" +
      '<span class="mxc-btn soft">افتح ' + SVG.open + "</span></button>";
  }
  // صفحات القوايم الكاملة (التصاميم والحملات): 10 في الصفحة، وعلى الموبايل «عرض 10 كمان».
  function pagerHtml(total, page, shownCount, phone, key) {
    var pages = Math.max(1, Math.ceil(total / PAGE));
    var from = phone ? 1 : (page - 1) * PAGE + 1, to = phone ? shownCount : Math.min(total, page * PAGE);
    var h = '<div class="mxc-pager"><span class="info">عرض ' + fmtNum(from) + "–" + fmtNum(to) + " من " + fmtNum(total) + "</span>";
    if (phone) {
      if (shownCount < total) h += '<button type="button" class="mxc-btn soft mxc-more-m" data-ma-' + key + 'more>عرض ' + fmtNum(Math.min(PAGE, total - shownCount)) + " كمان</button>";
    } else if (pages > 1) {
      var nums = [];
      for (var p = 1; p <= pages; p++) if (p === 1 || p === pages || Math.abs(p - page) <= 1) nums.push(p); else if (nums[nums.length - 1] !== "…") nums.push("…");
      h += '<div class="mxc-pages"><button type="button" data-ma-' + key + 'page="' + (page - 1) + '" aria-label="الصفحة السابقة" title="الصفحة السابقة"' + (page === 1 ? " disabled" : "") + ">" + SVG.right + "</button>" +
        nums.map(function (n) { return n === "…" ? "<span>…</span>" : '<button type="button" data-ma-' + key + 'page="' + n + '"' + (n === page ? ' class="on" aria-current="page"' : "") + ">" + n + "</button>"; }).join("") +
        '<button type="button" data-ma-' + key + 'page="' + (page + 1) + '" aria-label="الصفحة التالية" title="الصفحة التالية"' + (page === pages ? " disabled" : "") + ">" + SVG.left + "</button></div>";
    }
    return h + "</div>";
  }
  function sortSeg(attr, list, on) {
    return '<div class="mxc-seg" role="group" aria-label="الترتيب">' + list.map(function (s) { return '<button type="button" data-ma-' + attr + '="' + s[0] + '" aria-pressed="' + (on === s[0]) + '" class="' + (on === s[0] ? "on" : "") + '">' + s[1] + "</button>"; }).join("") + "</div>";
  }
  function crSorted() {
    var nq = norm(crQ);
    var idx = creativeRows.map(function (_, i) { return i; }).filter(function (i) {
      var r = creativeRows[i]; return !nq || [r.creative_group_id, r.hook_type, r.content_angle, r.creative_type, r.specialty].some(function (v) { return norm(v).indexOf(nq) >= 0; });
    });
    var cmp = {
      spend: function (a, b) { return Number(creativeRows[b].spend || 0) - Number(creativeRows[a].spend || 0); },
      cpr: function (a, b) { var x = cprOf(creativeRows[a]), y = cprOf(creativeRows[b]); if (x == null && y == null) return 0; if (x == null) return 1; if (y == null) return -1; return x - y; },
      runs: function (a, b) { return Number(creativeRows[b].runs || 0) - Number(creativeRows[a].runs || 0); }
    }[crSort];
    return idx.sort(function (a, b) { return cmp(a, b) || a - b; });
  }
  function crRowsHtml() {
    var idx = crSorted(), total = idx.length, phone = isPhone();
    var pages = Math.max(1, Math.ceil(total / PAGE)); if (crPage > pages) crPage = pages;
    if (!total) return '<p class="mxc-none">' + (crQ ? "مفيش تصميم بالاسم ده." : "لا توجد بيانات.") + "</p>";
    var shown = phone ? idx.slice(0, crShown) : idx.slice((crPage - 1) * PAGE, crPage * PAGE);
    var rows = shown.map(function (i) {
      var r = creativeRows[i];
      return '<button type="button" class="mxc-trow cr5' + (sheet === "cr" && i === openCr ? " sel" : "") + '" data-ma-cr-open="' + i + '" data-ma-cr="' + i + '">' +
        '<span class="t"><b><bdi dir="ltr">' + escapeHtml(r.creative_group_id || "—") + "</bdi></b><small>" + crSub(r) + "</small></span>" +
        '<span class="spc">' + (r.specialty ? '<span class="mxc-pill sp">' + escapeHtml(r.specialty) + "</span>" : "—") + "</span>" +
        '<span class="n s1"><span class="lbl">الإنفاق</span><b>' + fmtMoney(r.spend) + "</b></span>" +
        '<span class="n hide-m"><b>' + fmtNum(r.results) + "</b></span>" +
        '<span class="n s2"><span class="lbl">تكلفة النتيجة</span><b>' + crCost(r).text + "</b></span></button>";
    }).join("");
    return '<div class="mxc-thead cr5"><span>التصميم</span><span>التخصص</span><span class="n">الإنفاق</span><span class="n">النتائج</span><span class="n">تكلفة النتيجة</span></div>' + rows +
      pagerHtml(total, crPage, shown.length, phone, "cr");
  }
  function crAllViewHtml() {
    return '<section class="mxc-card mxc-tools-card"><div class="mxc-tools-top"><label class="mxc-search">' + SVG.search +
      '<input id="ma-cr-q" type="search" autocomplete="off" placeholder="دوّر بـ Creative Group أو الـHook أو الزاوية…" aria-label="دوّر في التصاميم" value="' + escapeHtml(crQ) + '"></label>' +
      sortSeg("crsort", [["spend", "الأعلى صرف"], ["cpr", "أقل تكلفة نتيجة"], ["runs", "الأكتر تشغيل"]], crSort) + "</div></section>" +
      '<section class="mxc-card mxc-table-card" id="ma-cr-table">' + crRowsHtml() + "</section>";
  }
  // تفاصيل التصميم: الـ12 خانة بتاعة الجدول القديم في 3 مجموعات.
  function crPanelHtml(r) {
    var link = contentByGroupId[r.creative_group_id], c = cprOf(r);
    var grp = function (title, facts) { return '<div class="mxc-grp"><h4>' + title + '</h4><dl class="mxc-facts mx-facts">' + facts.map(function (f) { return "<div><dt>" + f[0] + "</dt><dd>" + f[1] + "</dd></div>"; }).join("") + "</dl></div>"; };
    var cost = c == null ? "—" : fmtMoney(c);
    return '<span class="mxc-handle" aria-hidden="true"></span>' +
      '<div class="mxc-sh-h"><span class="mxc-halo violet">' + crIcon(r.creative_type) + '</span><div class="grow"><h3><bdi dir="ltr">' + escapeHtml(r.creative_group_id || "—") + "</bdi></h3><p>" +
      [r.specialty, r.creative_type].filter(function (v) { return v; }).map(escapeHtml).join(" · ") + "</p></div>" +
      '<button type="button" class="mxc-icon-btn" data-ma-panel-close aria-label="إغلاق" title="إغلاق">' + SVG.x + "</button></div>" +
      '<div class="mxc-sh-b"><p class="mxc-sh-title">تفاصيل التصميم</p>' +
      '<dl class="mxc-mini"><div><dt>الإنفاق</dt><dd>' + fmtMoney(r.spend) + "</dd></div><div><dt>النتائج</dt><dd>" + fmtNum(r.results) + "</dd></div><div><dt>تكلفة النتيجة</dt><dd>" + cost + "</dd></div></dl>" +
      grp("التصميم", [["Creative Group", '<bdi dir="ltr">' + escapeHtml(r.creative_group_id || "—") + "</bdi>"], ["التخصص", escapeHtml(r.specialty || "—")], ["Hook", escapeHtml(r.hook_type || "—")],
        ["الزاوية", escapeHtml(r.content_angle || "—")], ["النوع", escapeHtml(r.creative_type || "—")]]) +
      grp("الأداء", [["مرّات التشغيل", fmtNum(r.runs)], ["الإنفاق", fmtMoney(r.spend)], ["النتائج", fmtNum(r.results)], ["محادثات", fmtNum(r.msg_conv)], ["Leads", fmtNum(r.leads)], ["تكلفة النتيجة", cost]]) +
      '<div class="mxc-grp"><h4>المحتوى المرتبط</h4><dl class="mxc-facts mx-facts link"><div><dt>المحتوى المرتبط</dt><dd>' +
      (link ? '<button type="button" class="mxc-link-content" data-goto-content="' + escapeHtml(link.id) + '">' + SVG.link + "<span><b>" + escapeHtml(Object.keys(link.titles).join("، ")) + "</b>افتح المادة في إنتاج المحتوى</span></button>" : "مفيش مادة مرتبطة بالتصميم ده") +
      "</dd></div></dl></div></div>";
  }

  // ───── «كل الحملات» (من تاب «العائد على الصرف»): نفس صفوف ads_roi_by_campaign المحمّلة — مفيش نداء جديد ─────
  function roiApi() { return window.SSMPDAdsRoi || null; }
  function roiHidden() { var a = roiApi(); return window.SSMPDAdsMoneyHidden === true || !!(a && a.moneyHidden && a.moneyHidden()); }
  function campAll() { var api = roiApi(); return api && api.rows ? api.rows() : []; }
  function findCamp(id) { return campAll().filter(function (r) { return String(r.campaign_id) === String(id); })[0] || null; }
  function campSorted() {
    var api = roiApi(), nq = norm(campAllQ);
    var list = campAll().filter(function (r) { return !nq || norm(r.campaign_name).indexOf(nq) >= 0 || norm(api && api.codeOf ? api.codeOf(r.campaign_name) : "").indexOf(nq) >= 0; });
    var nv = function (v) { return v == null || isNaN(v) ? null : Number(v); };
    var cmp = {
      spend: function (a, b) { return Number(b.spend || 0) - Number(a.spend || 0); },
      cpb: function (a, b) { var x = nv(a.cost_per_booking), y = nv(b.cost_per_booking); if (x == null && y == null) return 0; if (x == null) return 1; if (y == null) return -1; return x - y; },
      roas: function (a, b) { var x = nv(a.roas), y = nv(b.roas); if (x == null && y == null) return 0; if (x == null) return 1; if (y == null) return -1; return y - x; },
      booked: function (a, b) { return Number(b.booked_leads || 0) - Number(a.booked_leads || 0) || Number(b.attributed_leads || 0) - Number(a.attributed_leads || 0); },
      leads: function (a, b) { return Number(b.attributed_leads || 0) - Number(a.attributed_leads || 0); }
    }[roiHidden() && !/^(booked|leads)$/.test(campSort) ? "booked" : campSort];
    return list.sort(function (a, b) { return cmp(a, b) || String(a.campaign_id).localeCompare(String(b.campaign_id)); });
  }
  function campRowsHtml() {
    var api = roiApi(), list = campSorted(), total = list.length, phone = isPhone();
    var pages = Math.max(1, Math.ceil(total / PAGE)); if (campPage > pages) campPage = pages;
    if (!api || !api.campRow) return '<p class="mxc-none">العائد على الصرف لسه بيحمّل…</p>';
    if (!total) return '<p class="mxc-none">' + (campAllQ ? "مفيش حملة بالاسم ده." : "لسه مفيش حملات في الفترة دي.") + "</p>";
    var shown = phone ? list.slice(0, campShown) : list.slice((campPage - 1) * PAGE, campPage * PAGE);
    return api.campHead() + shown.map(function (r) { return api.campRow(r, sheet === "camp" && String(r.campaign_id) === String(openCamp)); }).join("") +
      pagerHtml(total, campPage, shown.length, phone, "camp");
  }
  function campAllViewHtml() {
    return '<section class="mxc-card mxc-tools-card"><div class="mxc-tools-top"><label class="mxc-search">' + SVG.search +
      '<input id="ma-camp-q" type="search" autocomplete="off" placeholder="دوّر باسم الحملة أو الكود…" aria-label="دوّر في الحملات" value="' + escapeHtml(campAllQ) + '"></label>' +
      // من غير صلاحية الفلوس: الترتيب بالأعداد بس (الصرف والتكلفة والعائد مش بيوصلوا أصلاً)
      (roiHidden() ? sortSeg("campsort", [["booked", "الأكتر حجوزات"], ["leads", "الأكتر ليدز"]], /^(booked|leads)$/.test(campSort) ? campSort : "booked")
        : sortSeg("campsort", [["spend", "الأعلى صرف"], ["cpb", "أقل تكلفة حجز"], ["roas", "الأعلى عائد"]], campSort)) + "</div></section>" +
      '<section class="mxc-card mxc-table-card" id="ma-camp-table"><div class="roi-tbl">' + campRowsHtml() + "</div></section>";
  }
  function campPanelHtml(r) {
    var api = roiApi(), code = api && api.codeOf ? api.codeOf(r.campaign_name) : "";
    var brand = r.brand === "sono" ? "سونو" : r.brand === "dr_dina" ? "د. دينا" : (r.brand || "");
    return '<span class="mxc-handle" aria-hidden="true"></span>' +
      '<div class="mxc-sh-h"><span class="mxc-halo">' + SVG.ad + '</span><div class="grow"><h3>' + escapeHtml(r.campaign_name || ("حملة غير معروفة (" + r.campaign_id + ")")) + "</h3><p>" +
      [code ? '<bdi dir="ltr">' + escapeHtml(code) + "</bdi>" : "", escapeHtml(brand)].filter(function (v) { return v; }).join(" · ") + "</p></div>" +
      '<button type="button" class="mxc-icon-btn" data-ma-panel-close aria-label="إغلاق" title="إغلاق">' + SVG.x + "</button></div>" +
      '<div class="mxc-sh-b"><p class="mxc-sh-title">تفاصيل الحملة</p>' + api.campDetail(r) + "</div>";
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
    // فلوس: لحد رقمين عشريين + «ج.م» زي تاب العائد — و«—» لموظف الصفحات/المصمم/المعتمد (فصل الأرقام المالية، المالك 2026-12-06)
    var hid = roiHidden(), cur = hid ? "" : "<small>ج.م</small>";
    var m = function (v) { return hid ? "—" : Number(v || 0).toLocaleString("en-US", { maximumFractionDigits: 2 }); };
    var head = '<div class="mxc-roi-h"><div><h2>العائد على الصرف</h2>' + (s && !s.loading && !s.error && s.count ? "<p>من " + n(s.count) + " حملة</p>" : "") + "</div>" +
      '<div class="mxc-seg" role="tablist" aria-label="الفترة">' + periods.map(function (p) {
        var on = s && s.period === p[0];
        return '<button type="button" role="tab" aria-selected="' + !!on + '" class="' + (on ? "on" : "") + '" data-ma-period="' + p[0] + '">' + p[1] + "</button>";
      }).join("") + "</div></div>";
    if (!s || s.loading) return head + '<p class="mxc-note">بيحمّل العائد على الصرف…</p>';
    if (s.error) return head + '<p class="mxc-note">' + escapeHtml(s.error) + "</p>";
    var t = s.totals;
    if (!s.count || (t.spend === 0 && t.leads === 0)) return head + '<p class="mxc-note">' + (hid ? "لسه مفيش ليدز من الإعلانات — أول ما حملة تجيب ليدز، الأرقام هتظهر هنا." : "لسه مفيش صرف على الإعلانات — أول ما تبدأ حملة تصرف، الأرقام هتظهر هنا.") + "</p>";
    var st = function (label, value, sub) { return '<div class="mxc-stat"><dt>' + label + "</dt><dd>" + value + '</dd><span class="sub">' + sub + "</span></div>"; };
    return head + '<dl class="mxc-roi-grid mx-flow">' +
      st("الصرف", m(t.spend) + cur, "من " + n(s.count) + " حملة") +
      st("الليدز", n(t.leads), n(t.msg) + " ماسنجر · " + n(t.form) + " فورم") +
      st("الحجوزات", n(t.booked), (t.leads ? Math.round(100 * t.booked / t.leads) + "% من الليدز" : "—") + " · حضر " + n(t.attended)) +
      st("الإيراد", m(t.revenue) + cur, hid || t.cpb == null ? "تكلفة الحجز —" : "تكلفة الحجز " + m(t.cpb) + " ج.م") +
      '<div class="mxc-roas"><dt>العائد على الصرف</dt><dd>' + (hid || t.roas == null ? "—" : '<bdi dir="ltr">' + t.roas.toFixed(1) + "×</bdi>") + "</dd>" +
      '<span class="sub">' + (hid || t.roas == null ? "&nbsp;" : "كل 1 ج.م رجّع " + '<bdi dir="ltr">' + t.roas.toFixed(1) + "</bdi> ج.م") + "</span></div></dl>";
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
    shell.classList.toggle("is-all", view !== "main");
    var lb = roiApi() && roiApi().labels ? roiApi().labels() : { period: "", brand: "" };
    var heads = {
      all: ["كل الإعلانات", fmtNum(idx.length) + " إعلان مطابق للفلترة · من " + fmtNum(adRows.length)],
      "cr-all": ["كل التصاميم", fmtNum(creativeRows.length) + " تصميم · كل الحملات"],
      "roi-all": ["كل الحملات", [fmtNum(campAll().length) + " حملة", lb.period, lb.brand].filter(function (v) { return v; }).join(" · ")]
    }, hd = heads[view] || ["إعلانات Meta Ads", "كل جنيه اتصرف على الإعلانات رجع كام ليد وكام حجز وكام إيراد"];
    $("ma-head-title").textContent = hd[0];
    $("ma-head-sub").textContent = hd[1];
    $("ma-tools").innerHTML = toolsHtml(true);
    var cnt = rootEl.querySelector('[data-ma-tab="ads"] .mxc-n'); if (cnt) cnt.textContent = fmtNum(idx.length);
    $("ma-kpis").innerHTML = kpiSectionHtml(computeKpis(rows));
    $("ma-ranks").innerHTML = ranksHtml(idx);
    $("ma-all-view").innerHTML = view === "all" ? allViewHtml() : view === "cr-all" ? crAllViewHtml() : view === "roi-all" ? campAllViewHtml() : "";
    var panel = $("ma-ad-panel"), fs = $("ma-filter-sheet"), scrim = $("ma-scrim");
    var r = sheet === "detail" && openAd >= 0 ? adRows[openAd] : null;
    var cr = sheet === "cr" && openCr >= 0 ? creativeRows[openCr] : null;
    var cp = sheet === "camp" && openCamp !== "" ? findCamp(openCamp) : null;
    if ((sheet === "cr" && !cr) || (sheet === "camp" && !cp)) sheet = "";
    panel.hidden = !(r || cr || cp); panel.innerHTML = r ? adPanelHtml(r) : cr ? crPanelHtml(cr) : cp ? campPanelHtml(cp) : "";
    panel.setAttribute("aria-label", cr ? "تفاصيل التصميم" : cp ? "تفاصيل الحملة" : "تفاصيل الإعلان");
    fs.hidden = sheet !== "filter"; fs.innerHTML = sheet === "filter" ? filterSheetHtml() : "";
    scrim.hidden = !(r || cr || cp || sheet === "filter");
    wire();
  }
  function setFilter(k, v) { filters[k] = v; openAd = -1; allPage = 1; mShown = PAGE; paint(); }
  function resetFilters() { filters = Object.assign({}, EMPTY); campQ = ""; openAd = -1; allPage = 1; mShown = PAGE; paint(); }
  function openSheet(name) { sheet = name; paint(); var f = rootEl.querySelector(name === "filter" ? "#ma-filter-sheet [data-ma-sheet-close]" : "#ma-ad-panel [data-ma-panel-close]"); if (f) f.focus({ preventScroll: true }); }
  function firstVisible(sel) { var all = rootEl.querySelectorAll(sel); for (var i = 0; i < all.length; i++) if (all[i].offsetParent !== null || all[i].getClientRects().length) return all[i]; return null; }
  function closeSheet() {
    var was = sheet, ad = openAd, crI = openCr, cp = openCamp; sheet = ""; campQ = "";
    if (was === "detail") openAd = -1; if (was === "cr") openCr = -1; if (was === "camp") openCamp = "";
    paint();
    var esc = window.CSS && CSS.escape ? CSS.escape : function (v) { return String(v).replace(/"/g, '\\"'); };
    var back = was === "detail" ? firstVisible('[data-ma-open="' + ad + '"]') : was === "cr" ? firstVisible('[data-ma-cr-open="' + crI + '"]')
      : was === "camp" ? firstVisible('[data-ma-camp="' + esc(cp) + '"]') : firstVisible("[data-ma-filter-open]");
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
    // «أداء الكرييتف»: كارت/صف → التفاصيل، «كل التصاميم»، الترتيب، الصفحات، البحث.
    el.querySelectorAll("[data-ma-cr-open]").forEach(function (b) { b.onclick = function () { openCr = Number(b.getAttribute("data-ma-cr-open")); openSheet("cr"); }; });
    el.querySelectorAll("[data-ma-cr-all]").forEach(function (b) { b.onclick = function () { view = "cr-all"; crPage = 1; crShown = PAGE; paint(); window.scrollTo && window.scrollTo(0, 0); var q = $("ma-cr-q"); if (q) q.focus({ preventScroll: true }); }; });
    el.querySelectorAll("[data-ma-crsort]").forEach(function (b) { b.onclick = function () { crSort = b.getAttribute("data-ma-crsort"); crPage = 1; crShown = PAGE; paint(); }; });
    el.querySelectorAll("[data-ma-crpage]").forEach(function (b) { b.onclick = function () { crPage = Number(b.getAttribute("data-ma-crpage")); paint(); }; });
    el.querySelectorAll("[data-ma-crmore]").forEach(function (b) { b.onclick = function () { crShown += PAGE; paint(); }; });
    var crq = $("ma-cr-q");
    if (crq) crq.oninput = function () { crQ = crq.value; crPage = 1; crShown = PAGE; $("ma-cr-table").innerHTML = crRowsHtml(); wire(); };
    // «العائد على الصرف»: صف حملة → التفاصيل، «كل الحملات»، الترتيب، الصفحات، البحث.
    el.querySelectorAll("[data-ma-camp]").forEach(function (b) { b.onclick = function () { openCamp = b.getAttribute("data-ma-camp"); openSheet("camp"); }; });
    el.querySelectorAll("[data-ma-roi-all]").forEach(function (b) { b.onclick = function () { view = "roi-all"; campPage = 1; campShown = PAGE; paint(); window.scrollTo && window.scrollTo(0, 0); var q = $("ma-camp-q"); if (q) q.focus({ preventScroll: true }); }; });
    el.querySelectorAll("[data-ma-campsort]").forEach(function (b) { b.onclick = function () { campSort = b.getAttribute("data-ma-campsort"); campPage = 1; campShown = PAGE; paint(); }; });
    el.querySelectorAll("[data-ma-camppage]").forEach(function (b) { b.onclick = function () { campPage = Number(b.getAttribute("data-ma-camppage")); paint(); }; });
    el.querySelectorAll("[data-ma-campmore]").forEach(function (b) { b.onclick = function () { campShown += PAGE; paint(); }; });
    var cpq = $("ma-camp-q");
    if (cpq) cpq.oninput = function () { campAllQ = cpq.value; campPage = 1; campShown = PAGE; $("ma-camp-table").innerHTML = '<div class="roi-tbl">' + campRowsHtml() + "</div>"; wire(); };
    wireGotoContentButtons($("ma-ad-panel"));
  }

  function showTab(el, key) {
    tab = key;
    el.querySelectorAll("[data-ma-tab]").forEach(function (b) { var on = b.getAttribute("data-ma-tab") === key; b.classList.toggle("on", on); b.setAttribute("aria-selected", on); });
    el.querySelectorAll("[data-ma-pane]").forEach(function (p) { p.hidden = p.getAttribute("data-ma-pane") !== key; });
    var tools = $("ma-tools"); if (tools) tools.hidden = key !== "ads";
    // تاب «العائد على الصرف» فيه نفس الأرقام في كارته (التصور المعتمد 2026-12-06)، فالسطر اللي فوق بيستخبى عليه بس.
    var strip = $("ma-roi-strip"); if (strip) strip.hidden = key === "roi";
    var on = el.querySelector('[data-ma-tab="' + key + '"]'); if (on && on.scrollIntoView) on.scrollIntoView({ block: "nearest", inline: "nearest" });
  }
  function pageBack(el) {
    // خطوة جوه الشاشة الأول (المالك 2026-11-26): نافذة مفتوحة ← «كل الإعلانات» ← تاب تاني ← الشاشة اللي قبلها في الداشبورد.
    if (sheet) { closeSheet(); return; }
    if (view !== "main") { view = "main"; paint(); return; }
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
      // «التقرير اليومي للإعلانات» (المالك 2026-12-09): كارت فوق بيفتح نفس التقرير اللي في «وكيل الإعلانات» (content-ads-daily-report.js)
      '<div class="mxc-main-only" id="ma-fresh"></div>' +
      '<div class="mxc-main-only" id="ma-daily"></div>' +
      '<section class="mxc-card mxc-roi mxc-main-only" id="ma-roi-strip" aria-label="العائد على الصرف"' + (tab === "roi" ? " hidden" : "") + '></section>' +
      '<section class="mxc-card mxc-nav mxc-main-only" aria-label="الأقسام"><div class="mxc-tabs-wrap"><div class="mxc-tabs" role="tablist" aria-label="أقسام الإعلانات">' + tabsList(filtered.length).map(function (t) {
        return '<button type="button" role="tab" class="mxc-tab' + (tab === t[0] ? " on" : "") + '" aria-selected="' + (tab === t[0]) + '" data-ma-tab="' + t[0] + '">' + t[1] + (t[2] != null ? ' <span class="mxc-n">' + fmtNum(t[2]) + "</span>" : "") + "</button>";
      }).join("") + '</div><span class="mxc-fade" aria-hidden="true">' + SVG.left + "</span></div>" +
      '<div class="mxc-tools" id="ma-tools"' + (tab === "ads" ? "" : " hidden") + "></div></section>" +
      '<div class="mxc-main-only mxc-panes">' +
      pane("ads", (window.SSMPDAdsFresh ? window.SSMPDAdsFresh.liveCampaignsHtml(adRows) : "") + '<section class="mxc-card mxc-kpis" id="ma-kpis" aria-label="الأرقام"></section><div id="ma-ranks" class="mxc-stack"></div>') +
      pane("specialty", sec("الأداء حسب التخصص", specialtyHtml())) +
      pane("creative", sec("أداء الكرييتف (حسب Creative Group)", creativeMainHtml())) +
      pane("leads", sec("إسناد الليدز لإعلانات Meta", '<div class="mxc-stack" id="ma-leads">' + leadAttributionHtml() + "</div>")) +
      pane("roi", '<div class="mxc-stack mxc-roi-pane" id="ma-roi"></div>') +
      pane("content", sec("الربط بالمحتوى", '<section class="mxc-card mxc-pad"><div class="mxc-lc-h"><span class="mxc-halo">' + SVG.link + '</span><p class="mxc-note">' +
        "الربط بيتم يدويًا من مودال المادة نفسها (تابات إنتاج المحتوى/إدارة المحتوى/التصميم — قسم «أداء إعلانات Meta»). " +
        "لما مادة تبقى مرتبطة، اسمها بيظهر في «المحتوى المرتبط» في تفاصيل كل تصميم (تاب «أداء الكرييتف») وفي تفاصيل كل إعلان — دوس عليه للفتح.</p></div></section>")) +
      (isSuper() ? pane("token", sec("ربط قراءة Meta", tokenBoxHtml())) : "") +
      "</div>" +
      '<div id="ma-all-view" class="mxc-all-only mxc-stack"></div>' +
      '<div class="mxc-scrim" id="ma-scrim" hidden></div>' +
      '<aside class="mxc-sheet side" id="ma-ad-panel" aria-label="تفاصيل الإعلان" hidden></aside>' +
      '<div class="mxc-sheet dialog" id="ma-filter-sheet" role="dialog" aria-label="فلترة الإعلانات" hidden></div>' +
      "</div>";
    // بعد كل رسم للعائد: السطر اللي فوق + أزرار التاب («كل الحملات» وصفوف الحملات) + الشاشة الكاملة لو مفتوحة.
    if (window.SSMPDAdsDaily) window.SSMPDAdsDaily.mountCard(document.getElementById("ma-daily"), "metaads");
    if (window.SSMPDAdsFresh) window.SSMPDAdsFresh.mountBar(document.getElementById("ma-fresh"), function () { if (rootEl && rootEl.isConnected) render(rootEl); });
    if (window.SSMPDAdsRoi) { window.SSMPDAdsRoi.onPaint = function () { paintStrip(); if (rootEl && view === "roi-all") paint(); else if (rootEl) wire(); }; window.SSMPDAdsRoi.mount(document.getElementById("ma-roi")); }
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
      window.SSMPDDb.listContentMetaPerformance(),
      window.SSMPDAdsFresh ? window.SSMPDAdsFresh.load() : Promise.resolve(null)
    ]).then(function (res) {
      if (window.SSMPDAdsFresh) window.SSMPDAdsFresh.calibrate(res[0] || []);
      adRows = res[0] || []; specialtyRows = res[1] || []; creativeRows = res[2] || []; leadRows = res[3] || [];
      contentLinkRows = res[4] || []; buildContentLinkMaps();
      renderAll(el);
    }).catch(function (e) {
      el.innerHTML = '<div class="section"><p style="color:var(--c-negative);">تعذّر تحميل بيانات Meta Ads: ' + escapeHtml(e.message || e) + "</p></div>";
    });
  }

  window.SSMPDRenderMetaAds = { render: render, _objLabel: objLabel, _rank: function () { return rankLists(filteredIdx()); } };
})();
