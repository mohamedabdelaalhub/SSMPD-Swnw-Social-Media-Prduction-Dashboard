/* SSMPD — «التقرير اليومي للإعلانات» (المالك 2026-12-09: «وعايز تقرير الإعلانات اليومي وأداء الإعلانات اليومي، يبقى موجود في الداشبورد
   سواء في إعلانات ميتا أو وكيل الإعلانات»؛ التصوّر docs/ui-references/mockups/ads-daily-report.html اتوافق عليه «موافق، ابدأ»).
   مكوّن واحد بيستخدمه الشاشتين: كارت فوق (mountCard) + نافذة التقرير (open). قراءة بس: دالة ads_daily_report على السيرفر،
   والسيرفر هو اللي بيشيل الفلوس لموظف الصفحات والمعتمد (money_hidden). مفيش أي كتابة ولا اتصال بـ Meta من هنا. */
(function () {
  "use strict";

  var DEFAULT_TARGETS = { "PHY1": 120, "LZF1-F": 45, "DEN1": 105 };
  var PAGE = 10;
  var BRANDS = [["all", "الكل"], ["sono", "سونو"], ["dr_dina", "د. دينا"]];
  var SCREENS = { metaads: "إعلانات ميتا", mediabuyer: "وكيل الإعلانات" };
  var STATUS = {
    ACTIVE: ["شغال", "green"], PAUSED: ["متوقف", ""], CAMPAIGN_PAUSED: ["الحملة متوقفة", ""], ADSET_PAUSED: ["المجموعة متوقفة", ""],
    ARCHIVED: ["مؤرشف", ""], DELETED: ["ممسوح", ""], IN_PROCESS: ["في المراجعة", "blue"], PENDING_REVIEW: ["في المراجعة", "blue"],
    WITH_ISSUES: ["فيه مشكلة", "red"], DISAPPROVED: ["مرفوض من Meta", "red"]
  };
  // كل رقم بيشرح نفسه: هو إيه + جاي منين (قرار المالك 6 في الطلب).
  var INFO = {
    spend: ["الصرف", "إجمالي اللي اتصرف على إعلانات الصفحة في اليوم ده.", "من Meta (جدول الصرف اليومي) — بيتحدّث مع كل سحب."],
    msg_started: ["محادثات واتساب/ماسنجر", "عدد الناس اللي بدأوا محادثة من الإعلان.", "من Meta: «محادثات بدأت» (خلال 7 أيام من الضغط)."],
    booked: ["حجوزات", "ليدز جت من الإعلانات في اليوم ده وجابت حجز فعلاً عن طريق خدمة العملاء (الحجز اللي جه من غير تواصل خدمة العملاء مش بيتحسب).", "من إدارة الليدز والاستقبال، بنفس قاعدة «العائد على الصرف»."],
    attended: ["حضور", "ليدز جت من الإعلانات في اليوم ده والمريض حضر فعلاً، بنفس قاعدة الحجوزات.", "من إدارة الليدز والاستقبال."],
    leads: ["ليدز اتسجلت", "ليدز اتسجلت في الداشبورد في اليوم ده ومعروف هي جاية من أنهي إعلان أو حملة.", "من إدارة الليدز (إسناد الإعلان)."],
    cost_per_booking: ["تكلفة الحجز", "الصرف ÷ عدد الحجوزات في نفس اليوم.", "محسوبة من الرقمين اللي فوق."],
    impressions: ["الظهور", "عدد مرات ظهور الإعلانات.", "من Meta."],
    clicks: ["الضغطات", "عدد الضغطات على الإعلانات.", "من Meta."],
    form_leads: ["فورمات (ليدز)", "عدد الفورمات اللي اتملت من إعلانات الفورم.", "من Meta."],
    cost_per_msg: ["تكلفة المحادثة", "الصرف ÷ المحادثات.", "محسوبة."],
    cost_per_lead: ["تكلفة الليد", "الصرف ÷ الليدز اللي اتسجلت.", "محسوبة."],
    cost_per_attended: ["تكلفة الحضور", "الصرف ÷ الحضور.", "محسوبة."]
  };
  var MONEY_KEYS = { spend: 1, cost_per_booking: 1, cost_per_msg: 1, cost_per_lead: 1, cost_per_attended: 1 };
  var LOWER_IS_BETTER = { spend: 1, cost_per_booking: 1, cost_per_msg: 1, cost_per_lead: 1, cost_per_attended: 1 };

  var state = { screen: "metaads", day: null, brand: "all", data: null, loading: false, error: "", view: "main", info: "", q: "", sort: "spend", shown: PAGE, openAd: "", root: null, cards: [] };

  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function num(n) { var v = Number(n); return isFinite(v) ? v : 0; }
  function ltr(t) { return '<bdi dir="ltr">' + esc(t) + "</bdi>"; }
  function fmtN(n, dec) { return ltr(num(n).toLocaleString("en-US", { maximumFractionDigits: dec == null ? 0 : dec })); }
  function fmtEgp(n) { var v = num(n); return ltr(v.toLocaleString("en-US", { minimumFractionDigits: v % 1 ? 2 : 0, maximumFractionDigits: 2 })) + " ج.م"; }
  function cairoToday() { return new Date().toLocaleDateString("en-CA", { timeZone: "Africa/Cairo" }); }
  function addDays(iso, d) { var t = new Date(iso + "T00:00:00Z"); t.setUTCDate(t.getUTCDate() + d); return t.toISOString().slice(0, 10); }
  function dayLabel(iso) {
    if (!iso) return "";
    var t = new Date(iso + "T12:00:00Z");
    var wd = t.toLocaleDateString("ar-EG-u-nu-latn", { weekday: "long", timeZone: "UTC" });
    var dm = ltr(t.getUTCDate() + "/" + (t.getUTCMonth() + 1));
    return (iso === cairoToday() ? "النهارده " : iso === addDays(cairoToday(), -1) ? "امبارح " : "") + wd + " " + dm;
  }
  function timeLabel(ts) {
    if (!ts) return "";
    var d = new Date(ts);
    return ltr(d.toLocaleDateString("en-GB", { timeZone: "Africa/Cairo", day: "numeric", month: "numeric" }) + " " +
      d.toLocaleTimeString("en-US", { timeZone: "Africa/Cairo", hour: "numeric", minute: "2-digit" }));
  }
  function moneyHidden() { return !state.data || state.data.money_hidden !== false; }
  function targets() {
    var t = window.SSMPDAdsRoi && window.SSMPDAdsRoi._state && window.SSMPDAdsRoi._state.targets;
    return t && typeof t === "object" && Object.keys(t).length ? t : DEFAULT_TARGETS;
  }
  function brandRow(b) { return ((state.data && state.data.brands) || []).filter(function (x) { return x.brand === (b || state.brand); })[0] || null; }
  function brandOk(x) { return state.brand === "all" || (x && x.brand === state.brand); }
  function ads() { return ((state.data && state.data.ads) || []).filter(brandOk); }
  function alerts() { return ((state.data && state.data.alerts) || []).filter(brandOk); }

  var IC = {
    chart: '<svg viewBox="0 0 24 24"><path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/></svg>',
    x: '<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    back: '<svg viewBox="0 0 24 24"><path d="M9 6l6 6-6 6"/></svg>',
    clock: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>',
    coin: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M9 9.5c0-1 1.3-1.8 3-1.8s3 .8 3 1.8-1.3 1.6-3 1.9-3 .9-3 1.9 1.3 1.8 3 1.8 3-.8 3-1.8M12 6v12"/></svg>',
    ban: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M6 6l12 12"/></svg>',
    warn: '<svg viewBox="0 0 24 24"><path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17v.5"/></svg>',
    search: '<svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/></svg>'
  };
  function halo(ic, tone) { return '<span class="calm-halo adr-halo' + (tone ? " " + tone : "") + '" aria-hidden="true">' + IC[ic] + "</span>"; }

  function arrow(now, ref, key) {
    if (ref == null || num(ref) === 0) return '<span class="adr-flat">—</span>';
    var p = Math.round((num(now) - num(ref)) / num(ref) * 100);
    if (p === 0) return '<span class="adr-flat">' + ltr("0%") + "</span>";
    var good = (p > 0) !== !!LOWER_IS_BETTER[key];
    return '<span class="' + (good ? "adr-up" : "adr-down") + '">' + (p > 0 ? "▲ " : "▼ ") + ltr(Math.abs(p) + "%") + "</span>";
  }
  function valueOf(key, v, big) {
    if (MONEY_KEYS[key]) return v == null ? "—" : big ? fmtEgp(v).replace(" ج.م", "<small> ج.م</small>") : fmtEgp(v);
    return fmtN(v, 1);
  }

  // ---------- the card on each screen ----------
  function cardHtml() {
    var b = brandRow("all"), d = b && b.day, n = alerts().length, mh = moneyHidden();
    var body;
    if (state.error) body = '<p class="adr-card-err">' + esc(state.error) + "</p>";
    else if (!state.data) body = '<p class="adr-card-sub">بيحمّل…</p>';
    else body = '<p class="adr-card-sub">' + dayLabel(state.data.day) + " · سونو + د. دينا</p>" +
      '<div class="adr-mini">' +
      (!mh && d ? '<div><b>' + fmtEgp(d.spend) + "</b><span>الصرف " + arrow(d.spend, b.prev && b.prev.spend, "spend") + "</span></div>" : "") +
      (d ? '<div><b>' + fmtN(d.msg_started) + "</b><span>محادثة " + arrow(d.msg_started, b.prev && b.prev.msg_started, "msg_started") + "</span></div>" +
        '<div><b>' + fmtN(d.booked) + "</b><span>حجوزات " + arrow(d.booked, b.prev && b.prev.booked, "booked") + "</span></div>" : "") +
      '<div><b>' + fmtN(n) + "</b><span>تنبيهات</span></div></div>";
    return '<div class="calm-card adr-card">' + halo("chart") + '<div class="adr-card-t"><h3>التقرير اليومي للإعلانات</h3>' + body + "</div>" +
      '<div class="adr-card-go"><button type="button" class="calm-btn primary" data-adr-open>افتح التقرير</button></div></div>';
  }
  function paintCards() {
    state.cards = state.cards.filter(function (c) { return c.el && c.el.isConnected; });
    state.cards.forEach(function (c) {
      c.el.innerHTML = cardHtml();
      var b = c.el.querySelector("[data-adr-open]");
      if (b) b.onclick = function () { open(c.screen); };
    });
  }
  function mountCard(el, screen) {
    if (!el) return;
    el.classList.add("adr-slot");
    state.cards = state.cards.filter(function (c) { return c.el !== el && c.el.isConnected; });
    state.cards.push({ el: el, screen: screen || "metaads" });
    paintCards();
    if (!state.data && !state.loading) load();
  }

  // ---------- data ----------
  function load() {
    var db = window.SSMPDDb;
    if (!db || !db.adsDailyReport) return Promise.resolve();
    state.loading = true; state.error = "";
    if (!state.day) state.day = addDays(cairoToday(), -1);
    paintSheet();
    return db.adsDailyReport(state.day, targets()).then(function (d) {
      state.data = d || null; state.loading = false;
      paintCards(); paintSheet();
    }).catch(function (e) {
      var m = String((e && e.message) || e || "");
      state.loading = false; state.data = null;
      state.error = /ads_daily_report|schema cache|does not exist|PGRST202|404/i.test(m)
        ? "التقرير اليومي لسه مش مفعّل على السيرفر. هيشتغل بعد تطبيق التحديث بموافقة مدير المركز."
        : /42501|صلاحية|لموظف الصفحات/.test(m) ? "التقرير ده مش متاح لحسابك." : "تعذّر تحميل التقرير: " + m;
      paintCards(); paintSheet();
    });
  }

  // ---------- the sheet ----------
  function freshHtml() {
    var d = state.data; if (!d) return "";
    var last = d.last_sync_at, stale = false, note = "";
    if (!last) { stale = true; note = "لسه مفيش سحب ناجح من Meta"; }
    else {
      var ageH = (Date.now() - new Date(last).getTime()) / 36e5;
      if (d.day === d.today && ageH > 2) { stale = true; note = " — أرقام النهارده لحد وقت التحديث ده بس"; }
      var dayEnd = new Date(addDays(d.day, 1) + "T00:00:00+02:00").getTime();
      if (d.day !== d.today && new Date(last).getTime() < dayEnd) { stale = true; note = " — اليوم ده لسه ماتسحبش كامل"; }
    }
    return '<span class="adr-fresh' + (stale ? " stale" : "") + '">' + IC.clock + "آخر تحديث من Meta: " + (last ? timeLabel(last) : "—") + esc(note) + "</span>";
  }
  function ctrlsHtml() {
    var today = cairoToday(), y = addDays(today, -1);
    return '<div class="adr-ctrls">' +
      '<div class="adr-seg" role="group" aria-label="اليوم"><button type="button" data-adr-day="' + today + '" class="' + (state.day === today ? "on" : "") + '">النهارده لحد دلوقتي</button>' +
      '<button type="button" data-adr-day="' + y + '" class="' + (state.day === y ? "on" : "") + '">امبارح</button></div>' +
      '<label class="adr-date"><span>اليوم</span><input type="date" class="calm-input" data-adr-date value="' + esc(state.day) + '" max="' + today + '" aria-label="اختار اليوم"></label>' +
      '<div class="adr-seg" role="group" aria-label="الصفحة">' + BRANDS.map(function (b) {
        return '<button type="button" data-adr-brand="' + b[0] + '" class="' + (state.brand === b[0] ? "on" : "") + '">' + b[1] + "</button>";
      }).join("") + "</div>" + freshHtml() + "</div>";
  }
  // where = «k» (the big numbers) or «n» (كل الأرقام): the same number can sit in both, only the tapped one opens
  function infoBtn(key, where) { return '<button type="button" class="adr-info" data-adr-info="' + where + ":" + key + '" aria-label="الرقم ده إيه" title="الرقم ده إيه">؟</button>'; }
  function infoPop(key, where) {
    if (state.info !== where + ":" + key || !INFO[key]) return "";
    var i = INFO[key];
    return '<div class="adr-pop" role="dialog" aria-label="' + esc(i[0]) + '"><button type="button" class="adr-pop-x" data-adr-info-x aria-label="إغلاق" title="إغلاق">' + IC.x + "</button><b>" + esc(i[0]) + "</b>" + esc(i[1]) +
      '<span class="adr-src">جاي منين: ' + esc(i[2]) + "</span></div>";
  }
  function kpiKeys() { return moneyHidden() ? ["msg_started", "booked", "attended", "leads"] : ["spend", "msg_started", "booked", "cost_per_booking"]; }
  function kpisHtml(b) {
    return '<div class="adr-kpis">' + kpiKeys().map(function (k) {
      var v = b.day[k], cmp = '<div class="adr-cmp"><span><i>اليوم قبله</i>' + arrow(v, b.prev[k], k) + "</span><span><i>متوسط أسبوع</i>" + arrow(v, b.avg7[k], k) + "</span></div>";
      return '<div class="calm-card adr-kpi" data-adr-kpi="' + k + '"><div class="adr-lbl">' + esc(k === "msg_started" ? "المحادثات" : INFO[k][0]) + " " + infoBtn(k, "k") + "</div>" +
        '<div class="adr-val">' + valueOf(k, v, true) + "</div>" + cmp + infoPop(k, "k") + "</div>";
    }).join("") + "</div>";
  }
  function statusPill(s) {
    var st = STATUS[String(s || "").toUpperCase()];
    return st ? '<span class="calm-status ' + st[1] + '">' + st[0] + "</span>" : '<span class="calm-status">حالة غير معروفة</span>';
  }
  function adRowHtml(a) {
    var mh = moneyHidden(), kind = a.result_kind === "form" ? "فورم" : "محادثة", open = state.openAd === a.ad_id;
    var flag = a.stopped ? '<span class="adr-flag">● صرف امبارح ووقف النهارده</span>' : a.started ? '<span class="adr-flag new">● بدأ يصرف في اليوم ده</span>' : "";
    return '<div class="adr-ad' + (open ? " open" : "") + '"><button type="button" class="adr-ad-b" data-adr-ad="' + esc(a.ad_id) + '" aria-expanded="' + open + '">' +
      '<span class="adr-ad-t"><b>' + esc(a.ad_name || "—") + '</b><span class="adr-meta">' + statusPill(a.status) + "<span>" + esc(a.campaign_name || "—") + "</span>" + flag + "</span></span>" +
      '<span class="adr-nums">' + (mh ? "" : "<span><b>" + fmtEgp(a.spend) + "</b><i>الصرف</i></span>") +
      "<span><b>" + fmtN(a.results) + "</b><i>" + kind + "</i></span>" +
      (mh ? "" : "<span><b>" + (a.cost_per_result == null ? "—" : fmtEgp(a.cost_per_result)) + "</b><i>تكلفة النتيجة</i></span>") + "</span></button>" +
      (open ? '<dl class="adr-ad-d">' +
        "<div><dt>الظهور</dt><dd>" + fmtN(a.impressions) + "</dd></div><div><dt>محادثات</dt><dd>" + fmtN(a.msg_started) + "</dd></div>" +
        "<div><dt>فورمات</dt><dd>" + fmtN(a.form_leads) + "</dd></div>" +
        (mh ? "" : "<div><dt>صرف اليوم اللي قبله</dt><dd>" + fmtEgp(a.prev_spend) + "</dd></div>") +
        "<div><dt>الصفحة</dt><dd>" + esc(a.brand === "dr_dina" ? "د. دينا" : a.brand === "sono" ? "سونو" : "غير معروفة") + "</dd></div></dl>" : "") + "</div>";
  }
  function adsCount(list) {
    // «شغال» = حالته ACTIVE وظهر في اليوم ده (الظهور مش فلوس، فبيتحسب صح حتى لو الصرف مخفي)
    var on = list.filter(function (a) { return String(a.status || "").toUpperCase() === "ACTIVE" && (num(a.impressions) > 0 || num(a.spend) > 0); }).length;
    var off = list.filter(function (a) { return a.stopped || /PAUSED|ARCHIVED|DELETED|DISAPPROVED/.test(String(a.status || "").toUpperCase()); }).length;
    return fmtN(on) + " شغالين · " + fmtN(off) + " متوقفين";
  }
  function alertHtml(a) {
    var mh = moneyHidden(), name = a.ad_name || a.campaign_name || a.code || "—";
    if (a.kind === "no_results") return '<div class="adr-alert">' + halo("coin", "orange") + "<div><b>إعلان صرف ومجابش نتايج</b><p>«" + esc(name) + "» صرف" + (mh ? "" : " " + fmtEgp(a.spend)) + " في اليوم ده ومفيش ولا محادثة ولا فورم.</p></div></div>";
    if (a.kind === "rejected") return '<div class="adr-alert">' + halo("ban", "red") + "<div><b>إعلان اترفض أو فيه مشكلة من Meta</b><p>«" + esc(name) + "» حالته «" + esc((STATUS[a.status] || [a.status])[0]) + "». لازم يتعدّل ويتبعت تاني.</p></div></div>";
    if (a.kind === "over_target") return '<div class="adr-alert">' + halo("warn", "orange") + "<div><b>تكلفة الحجز فوق الهدف</b><p>حملة " + esc(a.code) + " (آخر 7 أيام): " +
      (mh ? "تكلفة الحجز فوق الهدف" : (a.cost_per_booking == null ? "صرفت أكتر من الهدف (" + fmtEgp(a.target_cost) + ") ومفيش ولا حجز" : "تكلفة الحجز " + fmtEgp(a.cost_per_booking) + " والهدف " + fmtEgp(a.target_cost))) + ".</p></div></div>";
    return "";
  }
  function allNumsHtml(b) {
    var keys = ["impressions", "clicks", "msg_started", "form_leads", "leads", "booked", "attended"].concat(moneyHidden() ? [] : ["spend", "cost_per_msg", "cost_per_lead", "cost_per_booking", "cost_per_attended"]);
    return '<section class="calm-card adr-sec"><div class="adr-sec-h"><h4>كل الأرقام</h4><span class="adr-count">' + (moneyHidden() ? "الفلوس مخفية حسب الصلاحية" : "") + "</span></div>" +
      '<div class="adr-allnums">' + keys.map(function (k) { return "<div><span>" + esc(INFO[k][0]) + " " + infoBtn(k, "n") + "</span><b>" + valueOf(k, b.day[k]) + "</b>" + infoPop(k, "n") + "</div>"; }).join("") + "</div></section>";
  }
  function mainHtml() {
    var b = brandRow();
    if (!b) return '<p class="adr-empty">مفيش بيانات لليوم ده.</p>';
    var list = ads(), al = alerts();
    return kpisHtml(b) +
      '<div class="adr-row2"><section class="calm-card adr-sec"><div class="adr-sec-h"><h4>أداء كل إعلان</h4><span class="adr-count">' + adsCount(list) + "</span></div>" +
      (list.length ? list.slice(0, 3).map(adRowHtml).join("") : '<p class="adr-empty">مفيش إعلانات صرفت في اليوم ده أو اللي قبله.</p>') +
      (list.length > 3 ? '<div class="adr-more"><button type="button" class="calm-btn soft" data-adr-all>عرض الكل (' + list.length + ")</button></div>" : "") + "</section>" +
      '<section class="calm-card adr-sec"><div class="adr-sec-h"><h4>تنبيهات</h4><span class="adr-count">' + fmtN(al.length) + "</span></div>" +
      (al.length ? al.map(alertHtml).join("") : '<p class="adr-empty">مفيش تنبيهات — كله تمام.</p>') + "</section></div>" +
      allNumsHtml(b);
  }
  function filteredAds() {
    var q = state.q.trim().toLowerCase();
    var list = ads().filter(function (a) { return !q || (String(a.ad_name || "") + " " + String(a.campaign_name || "")).toLowerCase().indexOf(q) !== -1; });
    var by = state.sort;
    return list.slice().sort(function (x, y) {
      if (by === "results") return num(y.results) - num(x.results);
      if (by === "cpr") return (x.cost_per_result == null ? 1e9 : num(x.cost_per_result)) - (y.cost_per_result == null ? 1e9 : num(y.cost_per_result));
      return num(y.spend) - num(x.spend) || num(y.results) - num(x.results);
    });
  }
  function allRowsHtml() {
    var list = filteredAds(), shown = list.slice(0, state.shown);
    return (shown.length ? shown.map(adRowHtml).join("") : '<p class="adr-empty">مفيش إعلان بالاسم ده.</p>') +
      '<div class="adr-pager">' + fmtN(shown.length) + " من " + fmtN(list.length) + "</div>" +
      (list.length > shown.length ? '<div class="adr-more"><button type="button" class="calm-btn outline" data-adr-more>عرض 10 كمان</button></div>' : "");
  }
  function allHtml() {
    var sorts = moneyHidden() ? [["spend", "الأكتر نشاط"], ["results", "الأكتر نتايج"]] : [["spend", "الأعلى صرف"], ["results", "الأكتر نتايج"], ["cpr", "الأقل تكلفة"]];
    return '<div class="adr-ctrls"><label class="calm-search adr-search">' + IC.search + '<input type="search" data-adr-q value="' + esc(state.q) + '" placeholder="دوّر باسم الإعلان أو الحملة" aria-label="دوّر باسم الإعلان أو الحملة"></label>' +
      '<div class="adr-seg" role="group" aria-label="الترتيب">' + sorts.map(function (s) { return '<button type="button" data-adr-sort="' + s[0] + '" class="' + (state.sort === s[0] ? "on" : "") + '">' + s[1] + "</button>"; }).join("") + "</div></div>" +
      '<section class="calm-card adr-sec" id="adr-all-rows">' + allRowsHtml() + "</section>";
  }
  function sheetHtml() {
    var all = state.view === "all";
    // سهم الرجوع في أقصى اليمين (المالك 2026-11-30 «الرجوع يمين») و✕ في الناحية التانية
    var head = '<div class="adr-head"><span class="adr-grab" aria-hidden="true"></span>' +
      (all ? '<button type="button" class="calm-icon-btn" data-adr-back aria-label="رجوع" title="رجوع">' + IC.back + "</button>" : halo("chart")) +
      '<div class="adr-head-t"><h3>' + (all ? "أداء كل إعلان — " + dayLabel(state.day) : "التقرير اليومي للإعلانات") + "</h3><small>" + esc(SCREENS[state.screen] || "") + "</small></div>" +
      '<button type="button" class="calm-icon-btn" data-adr-close aria-label="إغلاق" title="إغلاق">' + IC.x + "</button></div>";
    var body = state.error ? '<p class="adr-err">' + esc(state.error) + "</p>"
      : (!state.data ? '<p class="adr-empty">بيحمّل التقرير…</p>' : (all ? allHtml() : ctrlsHtml() + (state.loading ? '<p class="adr-empty">بيحمّل…</p>' : mainHtml())));
    return '<div class="adr-scrim" data-adr-scrim></div><div class="adr-sheet" role="dialog" aria-modal="true" aria-label="التقرير اليومي للإعلانات">' + head + '<div class="adr-body">' + body + "</div></div>";
  }
  function paintSheet() {
    if (!state.root) return;
    state.root.innerHTML = sheetHtml();
    wire(state.root);
  }
  function wire(r) {
    var q = function (s) { return r.querySelectorAll(s); };
    var x = r.querySelector("[data-adr-close]"); if (x) x.onclick = close;
    var sc = r.querySelector("[data-adr-scrim]"); if (sc) sc.onclick = close;
    var bk = r.querySelector("[data-adr-back]"); if (bk) bk.onclick = function () { state.view = "main"; state.openAd = ""; paintSheet(); };
    q("[data-adr-day]").forEach(function (b) { b.onclick = function () { setDay(b.getAttribute("data-adr-day")); }; });
    var di = r.querySelector("[data-adr-date]"); if (di) di.onchange = function () { if (di.value) setDay(di.value); };
    q("[data-adr-brand]").forEach(function (b) { b.onclick = function () { state.brand = b.getAttribute("data-adr-brand"); state.info = ""; paintSheet(); }; });
    q("[data-adr-info]").forEach(function (b) { b.onclick = function () { var k = b.getAttribute("data-adr-info"); state.info = state.info === k ? "" : k; paintSheet(); }; });
    q("[data-adr-info-x]").forEach(function (b) { b.onclick = function () { state.info = ""; paintSheet(); }; });
    q("[data-adr-ad]").forEach(function (b) { b.onclick = function () { var id = b.getAttribute("data-adr-ad"); state.openAd = state.openAd === id ? "" : id; paintSheet(); }; });
    var all = r.querySelector("[data-adr-all]"); if (all) all.onclick = function () { state.view = "all"; state.q = ""; state.shown = PAGE; state.openAd = ""; paintSheet(); };
    q("[data-adr-sort]").forEach(function (b) { b.onclick = function () { state.sort = b.getAttribute("data-adr-sort"); state.shown = PAGE; paintSheet(); }; });
    var mo = r.querySelector("[data-adr-more]"); if (mo) mo.onclick = function () { state.shown += PAGE; paintSheet(); };
    var qi = r.querySelector("[data-adr-q]");
    if (qi) qi.oninput = function () {
      state.q = qi.value; state.shown = PAGE;
      var box = r.querySelector("#adr-all-rows"); if (box) { box.innerHTML = allRowsHtml(); wireRows(box); }
    };
  }
  function wireRows(box) {
    box.querySelectorAll("[data-adr-ad]").forEach(function (b) { b.onclick = function () { var id = b.getAttribute("data-adr-ad"); state.openAd = state.openAd === id ? "" : id; paintSheet(); }; });
    var mo = box.querySelector("[data-adr-more]"); if (mo) mo.onclick = function () { state.shown += PAGE; paintSheet(); };
  }
  function setDay(d) {
    var today = cairoToday();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(d) || d > today) return;
    state.day = d; state.info = ""; state.openAd = ""; load();
  }
  function onKey(e) {
    if (e.key !== "Escape" || !state.root) return;
    if (state.info) { state.info = ""; paintSheet(); return; }
    if (state.view === "all") { state.view = "main"; paintSheet(); return; }
    close();
  }
  function open(screen) {
    state.screen = screen || state.screen; state.view = "main"; state.info = ""; state.openAd = "";
    if (!state.root) {
      state.root = document.createElement("div");
      state.root.className = "calm adr-root";
      state.root.setAttribute("dir", "rtl");
      document.body.appendChild(state.root);
      document.addEventListener("keydown", onKey);
    }
    paintSheet();
    if (!state.data && !state.loading) load();
    var x = state.root.querySelector("[data-adr-close]"); if (x && x.focus) x.focus();
  }
  function close() {
    if (!state.root) return;
    document.removeEventListener("keydown", onKey);
    state.root.remove(); state.root = null; state.view = "main"; state.info = "";
  }

  window.SSMPDAdsDaily = { mountCard: mountCard, open: open, close: close, reload: load, _state: state, _reset: function () { close(); state.data = null; state.day = null; state.error = ""; state.loading = false; state.brand = "all"; state.cards = []; } };
})();
