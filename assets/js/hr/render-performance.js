/* SSMPD — تاب "أداء البوستات": أرقام فيسبوك/انستجرام لكل بوست اتنشر من الداشبورد + أفضل أوقات وأنواع.
   «ستايل سونو الهادي» — التصور v2 المعتمد (المالك 2026-12-06: «موافق، الأسهم تفضل والأبرز اديني الخيارين كفلتر بالوصول وأعلى
   نسبة تفاعل»؛ docs/ui-references/mockups/calm-performance-v2.html + calm-performance-v2-fields.md). الشاشة الأولى بتجاوب على
   الأسئلة (4 أرقام بأسهم + 3 إجابات + أبرز 3 وأضعف 3)، و«كل البوستات» شاشة لوحدها فيها بحث وترتيب وصفحات، وأي بوست بيفتح نافذة
   فيها كل أرقامه. نفس القراءة بالظبط (post_insights) — مفيش RPC ولا كتابة جديدة، ومفيش حاجة اتشالت. */
(function () {
  "use strict";

  var state = { brand: "", mode: "all", count: 50, from: "", to: "" };
  var ui = { view: "main", hl: "reach", sort: "new", desc: true, q: "", type: "", pg: 1, mshow: 10 };
  var requests = new WeakMap();
  var dateFormat = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" });
  var BRANDS = { sono: "سونو", dr_dina: "د. دينا" };
  var FORMATS = { image_post: "بوست صورة", carousel: "كاروسيل", video: "فيديو / ريل", link_post: "رابط" };
  var FICON = { image_post: "img", carousel: "car", video: "vid", link_post: "link" };
  var DAYS = ["الأحد", "الاتنين", "التلات", "الأربع", "الخميس", "الجمعة", "السبت"];
  var MIN_RELIABLE = 30; // أقل عدد بوستات لنتيجة نعتمد عليها
  var PAGE = 10;
  // The 10 columns of the old «كل البوستات» table — every one stays sortable («ترتيب بعمود تاني») and shown (row or detail sheet).
  var HEADS = ["البوست", "الصفحة", "النوع", "اتنشر", "وصول فيسبوك", "تفاعل فيسبوك", "وصول انستجرام", "حفظ", "مشاركة", "نسبة التفاعل"];

  var I = {
    back: '<path d="M5 12h14M13 6l6 6-6 6"/>', fwd: '<path d="M19 12H5M11 6l-6 6 6 6"/>',
    cal: '<rect x="3" y="4.5" width="18" height="16" rx="3"/><path d="M3 9.5h18M8 3v3M16 3v3"/>',
    up: '<path d="M4 16l6-6 4 4 6-7"/><path d="M15 7h5v5"/>', down: '<path d="M4 8l6 6 4-4 6 7"/><path d="M15 17h5v-5"/>',
    layers: '<path d="M12 3l9 5-9 5-9-5 9-5z"/><path d="M3 13l9 5 9-5"/>', clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    day: '<rect x="3" y="4.5" width="18" height="16" rx="3"/><path d="M3 9.5h18M8 14h2M14 14h2"/>',
    list: '<path d="M9 6h11M9 12h11M9 18h11"/><circle cx="4.5" cy="6" r="1"/><circle cx="4.5" cy="12" r="1"/><circle cx="4.5" cy="18" r="1"/>',
    search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>',
    img: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="M21 16l-5-5-9 9"/>',
    vid: '<rect x="3" y="5" width="14" height="14" rx="3"/><path d="M17 10l4-2v8l-4-2"/>', car: '<rect x="6" y="4" width="12" height="16" rx="2"/><path d="M3 7v10M21 7v10"/>',
    link: '<path d="M10 14a4 4 0 0 0 6 0l3-3a4 4 0 0 0-6-6l-1 1"/><path d="M14 10a4 4 0 0 0-6 0l-3 3a4 4 0 0 0 6 6l1-1"/>',
    fb: '<path d="M14 8h3V4h-3a4 4 0 0 0-4 4v3H7v4h3v6h4v-6h3l1-4h-4V8z"/>', ig: '<rect x="3" y="3" width="18" height="18" rx="5"/><circle cx="12" cy="12" r="4"/><path d="M17.5 6.5h.01"/>',
    sort: '<path d="M7 4v16M4 17l3 3 3-3M17 20V4M14 7l3-3 3 3"/>', swap: '<path d="M7 4v16M4 7l3-3 3 3M17 20V4M14 17l3 3 3-3"/>'
  };
  function ic(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + (I[k] || "") + "</svg>"; }
  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function n(v) { return v == null ? "—" : Number(v).toLocaleString("en-US"); }
  function pct(v) { return v == null || !isFinite(v) ? "—" : (v * 100).toFixed(1) + "%"; }
  function num(v) { return Number(v) || 0; }
  function nm(s) { return '<span class="pfc-num">' + s + "</span>"; }
  function shortN(v) { v = Math.round(v); return v >= 1000 ? (v / 1000).toFixed(1) + "k" : String(v); }
  function db() { return window.SSMPDDb.client; }
  // Arabic-tolerant search (rule 12 spirit): أ/إ/آ = ا، ة = ه، ى = ي، no tashkeel, Arabic digits = English digits.
  function norm(s) {
    return String(s == null ? "" : s).replace(/[ً-ْـ]/g, "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي")
      .replace(/[٠-٩]/g, function (d) { return String("٠١٢٣٤٥٦٧٨٩".indexOf(d)); }).toLowerCase().trim();
  }
  function dateKey(value) {
    var date = new Date(value);
    if (!value || !isFinite(date.getTime())) return "";
    var parts = dateFormat.formatToParts(date), get = function (type) { return parts.find(function (p) { return p.type === type; }).value; };
    return get("year") + "-" + get("month") + "-" + get("day");
  }
  function shiftDay(key, days) { var d = new Date(key + "T12:00:00Z"); d.setUTCDate(d.getUTCDate() + days); return d.toISOString().slice(0, 10); }
  function dates() { var today = dateKey(new Date()); return { from: shiftDay(today, -29), to: today }; }
  function when(r, long) {
    if (!r.published_at) return "—";
    return new Date(r.published_at).toLocaleString("ar-EG-u-nu-latn", long ? { timeZone: "Africa/Cairo", weekday: "long", day: "numeric", month: "long", hour: "numeric", minute: "2-digit" } : { timeZone: "Africa/Cairo", day: "numeric", month: "short" });
  }
  // The old table's «اتنشر» text (weekday, day, month, time) — kept for the detail sheet.
  function whenFull(r) { return r.published_at ? new Date(r.published_at).toLocaleString("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : "—"; }

  // وقت القاهرة (يوم + ساعة) من غير مكتبات
  function cairo(d) {
    var parts = new Intl.DateTimeFormat("en-US", { timeZone: "Africa/Cairo", weekday: "short", hour: "numeric", hour12: false }).formatToParts(new Date(d));
    var wd = parts.find(function (p) { return p.type === "weekday"; }).value;
    var hr = Number(parts.find(function (p) { return p.type === "hour"; }).value) % 24;
    return { day: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].indexOf(wd), hour: hr };
  }
  // Time-of-day bands: the name and the hours (English digits, rule 8) kept apart so the bidi order never flips.
  var SLOTS = [["بعد نص الليل", "12–6"], ["الصبح", "6–12"], ["الضهر", "12–5"], ["بالليل بدري", "5–9"], ["آخر الليل", "9–12"]];
  function slotOf(h) { return h < 6 ? 0 : h < 12 ? 1 : h < 17 ? 2 : h < 21 ? 3 : 4; }

  function metrics(r) {
    var reach = num(r.fb_reach) + num(r.ig_reach);
    var eng = num(r.fb_reactions) + num(r.fb_comments) + num(r.fb_shares) + num(r.fb_clicks) +
      num(r.ig_likes) + num(r.ig_comments) + num(r.ig_saves) + num(r.ig_shares);
    return { reach: reach, eng: eng, rate: reach ? eng / reach : null, saves: num(r.ig_saves), shares: num(r.fb_shares) + num(r.ig_shares), fbEng: num(r.fb_reactions) + num(r.fb_comments) + num(r.fb_shares) };
  }

  function render(container) {
    container.innerHTML = '<div class="loading">بيحمّل…</div>';
    var ticket = {}, loading = container.firstChild;
    requests.set(container, ticket);
    function active() { return requests.get(container) === ticket && loading.parentNode === container; }
    // Read all available snapshots, including those beyond the API's first page.
    // The content relation uses the same existing RLS as the previous separate read.
    async function load() {
      var all = [], offset = 0, size = 500, total = null;
      do {
        var q = db().from("post_insights").select("job_id,brand,content_id,published_at,fb_reach,fb_clicks,fb_reactions,fb_comments,fb_shares,ig_reach,ig_likes,ig_comments,ig_saves,ig_shares,item:content_items(title,content_format)", offset === 0 ? { count: "exact" } : {});
        var result = await q.order("published_at", { ascending: false, nullsFirst: false }).order("job_id", { ascending: false }).range(offset, offset + size - 1);
        if (!active()) return null;
        if (result.error) throw result.error;
        if (offset === 0 && typeof result.count === "number") total = result.count;
        var part = result.data || [];
        if (!part.length) {
          if (total !== null && offset < total) throw Error("البيانات اتغيرت أثناء التحميل. افتح التاب مرة أخرى.");
          break;
        }
        all = all.concat(part); offset += part.length;
        if (total === null && part.length < size) break;
      } while (total === null || offset < total);
      return all;
    }
    return load().then(function (all) {
      if (!active() || !all) return;
      ui.view = "main"; ui.pg = 1; ui.mshow = 10;
      draw(container, all.map(function (row) { row.item = row.item || {}; row.m = metrics(row); row.date = dateKey(row.published_at); return row; }));
    }).catch(function (e) {
      if (!active()) return;
      container.innerHTML = '<div class="err-msg">' + (/post_insights|permission|does not exist/i.test(e.message || "") ? "تاب الأداء لسه محتاج تفعيل في قاعدة البيانات." : "خطأ: " + esc(e.message)) + "</div>";
    });
  }

  function groupAvg(rows, keyFn) {
    var g = {};
    rows.forEach(function (r) {
      var k = keyFn(r); if (k == null) return;
      g[k] = g[k] || { n: 0, reach: 0, eng: 0 };
      g[k].n++; g[k].reach += r.m.reach; g[k].eng += r.m.eng;
    });
    return Object.keys(g).map(function (k) {
      var x = g[k]; return { key: k, n: x.n, reach: x.reach / x.n, eng: x.eng / x.n, rate: x.reach ? x.eng / x.reach : null };
    }).sort(function (a, b) { return b.reach - a.reach; });
  }
  function stats(rows) {
    var t = rows.reduce(function (a, r) { a.reach += r.m.reach; a.eng += r.m.eng; return a; }, { reach: 0, eng: 0 });
    return { n: rows.length, reach: rows.length ? t.reach / rows.length : null, eng: rows.length ? t.eng / rows.length : null, rate: t.reach ? t.eng / t.reach : null };
  }
  // Trend arrows (owner 2026-12-06 «الأسهم تفضل»): the same rows, compared with the window right before. Hidden without 3+ posts on each side.
  function trendWindows(base, rows) {
    if (state.mode === "count") return { cur: rows, prev: base.slice(rows.length, rows.length * 2), label: "عن الـ" + rows.length + " بوست اللي قبلهم", noCount: true };
    if (state.mode === "dates") {
      var len = Math.round((new Date(state.to + "T12:00:00Z") - new Date(state.from + "T12:00:00Z")) / 864e5) + 1, pf = shiftDay(state.from, -len), pt = shiftDay(state.from, -1);
      return { cur: rows, prev: base.filter(function (r) { return r.date && r.date >= pf && r.date <= pt; }), label: "عن الفترة اللي قبلها" };
    }
    var today = dateKey(new Date()), cf = shiftDay(today, -29), pf2 = shiftDay(today, -59), pt2 = shiftDay(today, -30);
    return { cur: base.filter(function (r) { return r.date && r.date >= cf && r.date <= today; }), prev: base.filter(function (r) { return r.date && r.date >= pf2 && r.date <= pt2; }), label: "آخر 30 يوم عن الـ30 اللي قبلهم" };
  }
  function trend(c, p, label) {
    if (c == null || p == null || !p) return "";
    var v = Math.round((c - p) / p * 100), cls = v > 0 ? "" : v < 0 ? " down" : " flat";
    return '<span class="pfc-trend' + cls + '" data-pf-trend title="' + esc(label) + '">' + ic(v < 0 ? "down" : "up") + "<b>" + nm((v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v) + "%") + "</b><span>" + esc(label) + "</span></span>";
  }

  function filtered(all) {
    var base = all.filter(function (r) { return !state.brand || r.brand === state.brand; }), rows = base;
    if (state.mode === "count") rows = rows.slice(0, state.count);
    if (state.mode === "dates") rows = rows.filter(function (r) { return r.date && r.date >= state.from && r.date <= state.to; });
    return { base: base, rows: rows };
  }

  function draw(container, all) {
    var f = filtered(all), rows = f.rows, base = f.base;
    var root = document.createElement("div");
    root.className = "pf-shell calm";
    root.setAttribute("dir", "rtl");
    root.dataset.pfView = ui.view;
    root.innerHTML = ui.view === "all" ? allView(rows) : mainView(rows, base, all);
    container.innerHTML = "";
    container.appendChild(root);
    wire(container, root, all, rows, base);
    if (window.SSMPDBackNav && window.SSMPDBackNav.setLocal) {
      window.SSMPDBackNav.setLocal(ui.view === "all" ? { canBack: function () { return root.isConnected && ui.view === "all"; }, back: function () { goMain(); } } : null);
    }
    function goMain() { ui.view = "main"; draw(container, all); var b = container.querySelector("[data-pf-all]"); if (b) b.focus({ preventScroll: true }); }
  }

  // ---------- main view ----------
  function mainView(rows, base, all) {
    var reliable = rows.length >= MIN_RELIABLE;
    var html = header(rows, base, reliable);
    html += kpis(rows, base);
    html += questions(rows);
    html += highlights(rows);
    html += '<div class="pfc-memory" data-pf-memory></div>';
    return html;
  }
  function seg(label, attr, items, on) {
    return '<div class="pfc-seg" role="group" aria-label="' + label + '">' + items.map(function (it) {
      return '<button type="button" ' + attr + '="' + it[0] + '" aria-pressed="' + (it[0] === on) + '" class="' + (it[0] === on ? "on" : "") + '">' + it[1] + "</button>";
    }).join("") + "</div>";
  }
  function header(rows, base, reliable) {
    var defaults = dates(), chip = "";
    var scopeFull = state.mode === "count" ? "آخر " + n(state.count) + " بوست من الصفحة المختارة" : state.mode === "dates" ? "من " + state.from + " إلى " + state.to + " شامل اليومين بتوقيت القاهرة" : "كل البوستات المتاحة للصفحة المختارة";
    if (state.brand || state.mode !== "all") {
      var parts = [];
      if (state.brand) parts.push(BRANDS[state.brand]);
      if (state.mode === "count") parts.push("آخر " + n(state.count) + " بوست");
      if (state.mode === "dates") parts.push("من " + state.from + " إلى " + state.to);
      chip = '<span class="pfc-chip" data-pf-chip title="' + esc(scopeFull) + '"><span>' + esc(parts.join(" · ")) + '</span><button type="button" class="pfc-chip-x" data-pf-reset aria-label="إلغاء الفلترة" title="إلغاء الفلترة">' + ic("x") + "</button></span>";
    }
    var h = '<section class="pfc-card pfc-head"><div class="pfc-hd">' +
      '<button type="button" class="calm-icon-btn pfc-back" data-pf-page-back aria-label="رجوع" title="رجوع">' + ic("back") + "</button>" +
      '<div class="pfc-title"><h2>أداء البوستات</h2><p>إحصائيات البوستات المنشورة من الداشبورد حسب بيانات الأداء المتاحة.</p></div>' +
      '<div class="pfc-hd-end"><span class="pf-weekly-slot" data-pf-weekly-slot></span></div></div>' +
      '<div class="pfc-sub">' +
      seg("الصفحة", "data-pf-brand", [["", "كل الصفحات"], ["sono", "سونو"], ["dr_dina", "د. دينا"]], state.brand) +
      seg("نطاق العرض", "data-pf-mode", [["all", "كل البوستات"], ["count", "آخر عدد"], ["dates", "فترة"]], state.mode) +
      chip +
      (!reliable ? '<span class="pfc-few pf-note" title="النتايج دي أولية — مبنية على ' + rows.length + " بوست بس. بعد " + MIN_RELIABLE + ' بوست على الأقل هتبقى المقارنات دي يُعتمد عليها في تحديد المواعيد والأنواع.">' + ic("info") + "<span>نتايج <b>أولية</b> — " + nm(rows.length) + " بوست بس، المقارنة تتعتمد من " + nm(MIN_RELIABLE) + "</span></span>" : "") +
      '<span class="pfc-scope pf-scope" role="status" title="' + esc(scopeFull) + '">المعروض ' + nm(n(rows.length)) + " بوست" + (state.mode === "count" && rows.length < state.count ? "، المتاح " + nm(n(base.length)) + " فقط" : "") + "</span>" +
      "</div>" +
      // «آخر عدد» / «فترة»: the same fields, validation and «عرض النتائج», in a small panel under the switches (✕ closes it).
      '<form class="pfc-pop" data-pf-pop hidden novalidate aria-label="فلترة أداء البوستات">' +
      '<div class="pfc-pop-h"><b data-pf-pop-title>آخر عدد بوستات</b><button type="button" class="calm-icon-btn sm" data-pf-pop-x aria-label="اقفل" title="اقفل">' + ic("x") + "</button></div>" +
      '<div class="pfc-pop-b"><label for="pf-count" data-pf-count>عدد البوستات<input class="calm-input" id="pf-count" name="count" type="number" min="1" step="1" inputmode="numeric" value="' + state.count + '"></label>' +
      '<label for="pf-from" data-pf-date>من تاريخ<input class="calm-input" id="pf-from" name="from" type="date" value="' + esc(state.from || defaults.from) + '"></label>' +
      '<label for="pf-to" data-pf-date>إلى تاريخ<input class="calm-input" id="pf-to" name="to" type="date" value="' + esc(state.to || defaults.to) + '"></label>' +
      '<button class="calm-btn primary" type="submit" data-pf-apply>عرض النتائج</button></div>' +
      '<p class="pfc-pop-hint" data-pf-date>الفترة شامل اليومين بتوقيت القاهرة.</p></form>' +
      "</section>";
    return h;
  }
  function kpis(rows, base) {
    var s = stats(rows), w = trendWindows(base, rows), c = stats(w.cur), p = stats(w.prev), ok = c.n >= 3 && p.n >= 3;
    function t(key) { return ok ? trend(c[key], p[key], w.label) : ""; }
    return '<section class="pfc-card pfc-kpis pf-kpis" aria-label="الأرقام الأساسية">' +
      kpi("عدد البوستات", n(rows.length), ok && !w.noCount ? trend(c.n, p.n, w.label) : "") +
      kpi("متوسط الوصول للبوست", n(rows.length ? Math.round(s.reach) : null), t("reach")) +
      kpi("متوسط التفاعل للبوست", n(rows.length ? Math.round(s.eng) : null), t("eng")) +
      kpi("نسبة التفاعل", pct(s.rate), t("rate")) +
      (ok ? '<p class="pfc-kpi-note">الأسهم: ' + esc(w.label) + "</p>" : "") + "</section>";
  }
  function kpi(label, value, tr) { return '<div class="pfc-kpi"><span class="label">' + label + '</span><span class="value">' + nm(value) + "</span>" + tr + "</div>"; }

  function qGroups(rows) {
    return {
      fmt: groupAvg(rows, function (r) { return r.item.content_format || null; }),
      slot: groupAvg(rows, function (r) { return r.published_at ? slotOf(cairo(r.published_at).hour) : null; }),
      day: groupAvg(rows, function (r) { return r.published_at ? cairo(r.published_at).day : null; })
    };
  }
  var QT = { fmt: "أنهي نوع محتوى بيوصل أكتر؟", slot: "أنهي وقت في اليوم أحسن؟ (توقيت القاهرة)", day: "أنهي يوم في الأسبوع أحسن؟" };
  var QI = { fmt: "layers", slot: "clock", day: "day" };
  function qLabel(key, k) { return key === "fmt" ? esc(FORMATS[k] || k) : key === "slot" ? esc(SLOTS[k][0]) + " " + nm(SLOTS[k][1]) : esc(DAYS[k]); }
  function qLabelText(key, k) { return key === "fmt" ? (FORMATS[k] || k) : key === "slot" ? SLOTS[k][0] + " (" + SLOTS[k][1] + ")" : DAYS[k]; }
  function questions(rows) {
    var g = qGroups(rows);
    return '<div class="pfc-g3">' + ["fmt", "slot", "day"].map(function (key) { return qCard(key, g[key]); }).join("") + "</div>";
  }
  function qCard(key, groups) {
    var top = '<div class="pfc-q-top"><span class="calm-halo">' + ic(QI[key]) + '</span><h3 class="pfc-q-t">' + QT[key] + "</h3></div>";
    if (!groups.length) return '<section class="pfc-card pfc-q pf-q" data-pf-q="' + key + '">' + top + '<p class="pfc-muted">لسه مفيش بيانات كفاية.</p></section>';
    var g0 = groups[0], ans, sub, chart;
    if (key === "fmt") {
      ans = "<b>" + esc(FORMATS[g0.key] || g0.key) + "</b> بيوصل أكتر"; sub = "متوسط " + nm(shortN(g0.reach)) + " وصول للبوست";
      var max = g0.reach || 1;
      chart = '<div class="pfc-bars" aria-hidden="true">' + groups.map(function (g, i) { return '<div class="pfc-bar' + (i === 0 && groups.length > 1 ? " best" : "") + '"><span>' + esc(FORMATS[g.key] || g.key) + '</span><i style="width:' + Math.max(3, Math.round(g.reach / max * 100)) + '%"></i></div>'; }).join("") + "</div>";
    } else {
      var order = key === "slot" ? [0, 1, 2, 3, 4] : [6, 0, 1, 2, 3, 4, 5], by = {};
      groups.forEach(function (g) { by[g.key] = g; });
      var keys = order.filter(function (k) { return by[k]; }), mx = Math.max.apply(null, keys.map(function (k) { return by[k].reach; })) || 1, best = groups.length > 1 ? String(g0.key) : null;
      ans = key === "slot" ? "<b>" + esc(SLOTS[g0.key][0]) + "</b> أحسن وقت" : "<b>" + esc(DAYS[g0.key]) + "</b> أحسن يوم";
      sub = key === "slot" ? "من " + nm(SLOTS[g0.key][1]) + " بتوقيت القاهرة · " + nm(shortN(g0.reach)) + " وصول" : "متوسط " + nm(shortN(g0.reach)) + " وصول للبوست";
      // Left→right box (docs/ui-references/CHARTS.md): time runs from early to late, Saturday to Friday.
      chart = '<div class="pfc-cols" aria-hidden="true"><div class="pfc-cols-b">' + keys.map(function (k) { return '<i class="' + (String(k) === best ? "best" : "") + '" style="height:' + Math.max(4, Math.round(by[k].reach / mx * 100)) + '%" title="' + esc(qLabelText(key, k)) + ": " + n(Math.round(by[k].reach)) + '"></i>'; }).join("") + "</div>" +
        '<div class="pfc-cols-l">' + keys.map(function (k) { return '<span class="' + (String(k) === best ? "best" : "") + '">' + esc(key === "slot" ? SLOTS[k][1] : DAYS[k]) + "</span>"; }).join("") + "</div></div>";
    }
    var sr = '<div class="pfc-sr"><table><caption>' + esc(QT[key]) + '</caption><thead><tr><th></th><th>متوسط الوصول</th><th>نسبة التفاعل</th><th>بوستات</th></tr></thead><tbody>' +
      groups.map(function (g) { return "<tr><td>" + esc(qLabelText(key, g.key)) + "</td><td>" + n(Math.round(g.reach)) + "</td><td>" + pct(g.rate) + "</td><td>" + g.n + "</td></tr>"; }).join("") + "</tbody></table></div>";
    return '<section class="pfc-card pfc-q pf-q" data-pf-q="' + key + '">' + top + '<div><p class="pfc-ans">' + ans + '</p><p class="pfc-ans-sub">' + sub + "</p></div>" + chart + sr +
      '<button type="button" class="pfc-link" data-pf-qopen="' + key + '">كل الأرقام' + ic("fwd") + "</button></section>";
  }

  function thumb(r) { return '<span class="pfc-thumb' + (r.brand === "dr_dina" ? " dina" : "") + '">' + ic(FICON[r.item.content_format] || "img") + "</span>"; }
  function pagePill(r) { return '<span class="pfc-pg' + (r.brand === "dr_dina" ? " dina" : "") + '">' + esc(BRANDS[r.brand] || r.brand || "—") + "</span>"; }
  function meta(r) { return '<span class="pfc-meta">' + pagePill(r) + "<span>" + esc(FORMATS[r.item.content_format] || "—") + "</span><bdi>" + esc(when(r)) + "</bdi></span>"; }
  function postRow(r) {
    return '<button type="button" class="pfc-post" data-pf-post="' + esc(r.job_id) + '">' + thumb(r) +
      '<span class="pfc-grow"><span class="pfc-tt">' + esc(r.item.title || "—") + "</span>" + meta(r) + "</span>" +
      '<span class="pfc-nums"><span><b>' + nm(shortN(r.m.reach)) + "</b><small>وصول</small></span><span><b>" + nm(pct(r.m.rate)) + "</b><small>تفاعل</small></span></span></button>";
  }
  function highlights(rows) {
    var byRate = ui.hl === "rate", key = byRate ? function (r) { return r.m.rate; } : function (r) { return r.m.reach; };
    var ranked = rows.filter(function (r) { return key(r) != null; }).sort(function (a, b) { return key(b) - key(a) || String(b.published_at || "").localeCompare(String(a.published_at || "")); });
    var top = ranked.slice(0, 3), bottom = ranked.length >= 4 ? ranked.slice(Math.max(3, ranked.length - 3)).reverse() : [];
    var toggle = seg("الأبرز والأضعف حسب", "data-pf-hl", [["reach", "بالوصول"], ["rate", "بنسبة التفاعل"]], ui.hl);
    var empty = '<p class="pfc-muted">لا توجد بوستات ضمن الاختيار الحالي.</p>';
    return '<div class="pfc-g2">' +
      '<section class="pfc-card" data-pf-top><div class="pfc-sec-h"><span class="calm-halo green">' + ic("up") + '</span><div class="pfc-grow"><h3>أبرز البوستات</h3><p>' + (byRate ? "الأعلى نسبة تفاعل في المعروض" : "الأعلى وصول في المعروض") + "</p></div>" + toggle + "</div>" +
      (top.length ? top.map(postRow).join("") : empty) + "</section>" +
      '<section class="pfc-card" data-pf-bottom><div class="pfc-sec-h"><span class="calm-halo orange">' + ic("down") + '</span><div class="pfc-grow"><h3>الأضعف</h3><p>' + (byRate ? "الأقل نسبة تفاعل — نتعلّم منهم" : "الأقل وصول — نتعلّم منهم") + "</p></div></div>" +
      (bottom.length ? bottom.map(postRow).join("") : rows.length ? '<p class="pfc-muted">محتاجين 4 بوستات أو أكتر علشان نقارن.</p>' : empty) + "</section></div>" +
      '<section class="pfc-card pfc-allrow"><span class="calm-halo grey">' + ic("list") + '</span><div class="pfc-grow"><h3>كل البوستات <span class="pfc-muted">(' + nm(n(rows.length)) + ")</span></h3><p>دوّر بالاسم، رتّب، وافتح أي بوست تشوف كل أرقامه</p></div>" +
      '<button type="button" class="calm-btn outline" data-pf-all>عرض الكل' + ic("fwd") + "</button></section>";
  }

  // ---------- «كل البوستات» view ----------
  function colVal(r, i) {
    switch (i) {
      case 0: return r.item.title || ""; case 1: return BRANDS[r.brand] || r.brand || ""; case 2: return FORMATS[r.item.content_format] || "";
      case 3: return r.published_at ? new Date(r.published_at).getTime() : 0; case 4: return num(r.fb_reach); case 5: return r.m.fbEng;
      case 6: return num(r.ig_reach); case 7: return num(r.ig_saves); case 8: return r.m.shares; default: return Number(r.m.rate) || 0;
    }
  }
  function sortKeyCol() { return ui.sort === "new" ? 3 : ui.sort === "rate" ? 9 : ui.sort === "reach" ? -1 : Number(ui.sort.slice(1)); }
  function listRows(rows) {
    var q = norm(ui.q), list = rows.filter(function (r) { return (!ui.type || r.item.content_format === ui.type) && (!q || norm(r.item.title).indexOf(q) > -1); });
    var col = sortKeyCol(), dir = ui.desc ? -1 : 1;
    // First press = largest/newest first, the reverse button flips it (same as the old column headers, owner 2026-11-13).
    return list.slice().sort(function (a, b) {
      var x = col < 0 ? a.m.reach : colVal(a, col), y = col < 0 ? b.m.reach : colVal(b, col);
      var cmp = col >= 0 && col <= 2 ? String(x).localeCompare(String(y), "ar") : x - y;
      return dir * cmp;
    });
  }
  function isPhone() { return !!(window.matchMedia && window.matchMedia("(max-width:720px)").matches); }
  function allView(rows) {
    var sk = ui.sort, colSel = '<label class="pfc-chip plain sel"><span class="pfc-sr-l">ترتيب بعمود تاني</span>' + ic("sort") +
      '<select data-pf-col aria-label="ترتيب بعمود تاني" data-ss-off><option value="">ترتيب بعمود تاني</option>' + HEADS.map(function (h, i) { return '<option value="' + i + '"' + (sk === "c" + i ? " selected" : "") + ">" + h + "</option>"; }).join("") + "</select></label>";
    return '<section class="pfc-card pfc-head"><div class="pfc-hd">' +
      '<button type="button" class="calm-icon-btn pfc-back" data-pf-all-back aria-label="رجوع لأداء البوستات" title="رجوع">' + ic("back") + "</button>" +
      '<div class="pfc-title"><h2>كل البوستات</h2><p>' + nm(n(rows.length)) + " بوست · " + esc(state.brand ? BRANDS[state.brand] : "كل الصفحات") + " · " + esc(state.mode === "count" ? "آخر " + state.count + " بوست" : state.mode === "dates" ? "من " + state.from + " إلى " + state.to : "كل الفترة") + "</p></div></div></section>" +
      '<section class="pfc-card pfc-tools"><div class="pfc-r"><label class="calm-search pfc-search">' + ic("search") + '<input type="search" data-pf-search placeholder="دوّر باسم البوست…" aria-label="دوّر باسم البوست" value="' + esc(ui.q) + '"></label>' +
      seg("الترتيب", "data-pf-sort", [["new", "الأحدث"], ["reach", "الأعلى وصول"], ["rate", "الأعلى تفاعل"]], sk) + "</div>" +
      '<div class="pfc-r">' +
      '<label class="pfc-chip plain sel"><span>الصفحة:</span><select data-pf-fbrand aria-label="الصفحة" data-ss-off><option value="">الكل</option><option value="sono"' + (state.brand === "sono" ? " selected" : "") + '>سونو</option><option value="dr_dina"' + (state.brand === "dr_dina" ? " selected" : "") + ">د. دينا</option></select></label>" +
      '<label class="pfc-chip plain sel"><span>النوع:</span><select data-pf-ftype aria-label="النوع" data-ss-off><option value="">الكل</option>' + Object.keys(FORMATS).map(function (k) { return '<option value="' + k + '"' + (ui.type === k ? " selected" : "") + ">" + FORMATS[k] + "</option>"; }).join("") + "</select></label>" +
      colSel +
      '<button type="button" class="pfc-chip plain" data-pf-dir aria-label="اعكس الترتيب" title="اعكس الترتيب">' + ic("swap") + (ui.desc ? "من الأعلى" : "من الأقل") + "</button>" +
      "</div></section>" +
      '<section class="pfc-card pfc-listcard" data-pf-list>' + listHtml(rows) + "</section>";
  }
  function listHtml(rows) {
    var list = listRows(rows), phone = isPhone(), pages = Math.max(1, Math.ceil(list.length / PAGE));
    if (ui.pg > pages) ui.pg = pages;
    var shown = phone ? list.slice(0, ui.mshow) : list.slice((ui.pg - 1) * PAGE, ui.pg * PAGE);
    var h = '<div class="pfc-list-h" aria-hidden="true"><span>البوست</span><span>الوصول</span><span>التفاعل</span><span>نسبة التفاعل</span><span></span></div>';
    if (!list.length) return h + '<p class="pfc-muted pfc-empty">' + (rows.length ? "مفيش بوست بالاسم ده." : "لا توجد بوستات ضمن الاختيار الحالي.") + "</p>";
    h += '<div class="pfc-rows">' + shown.map(function (r) {
      return '<button type="button" class="pfc-lrow" data-pf-post="' + esc(r.job_id) + '"><span class="pfc-who">' + thumb(r) + '<span class="pfc-grow"><span class="pfc-tt">' + esc(r.item.title || "—") + "</span>" + meta(r) +
        '<span class="pfc-mnums"><span>وصول <b>' + nm(n(r.m.reach)) + "</b></span><span>تفاعل <b>" + nm(n(r.m.eng)) + "</b></span><span>نسبة <b>" + nm(pct(r.m.rate)) + "</b></span></span></span></span>" +
        '<span class="pfc-c">' + nm(n(r.m.reach)) + '</span><span class="pfc-c">' + nm(n(r.m.eng)) + '</span><span class="pfc-c rate">' + nm(pct(r.m.rate)) + '</span><span class="pfc-chev">' + ic("fwd") + "</span></button>";
    }).join("") + "</div>";
    if (phone) {
      h += '<div class="pfc-more">' + (shown.length < list.length ? '<button type="button" class="calm-btn outline" data-pf-more>عرض 10 كمان</button>' : "") + '<span class="pfc-muted">معروض ' + nm(shown.length) + " من " + nm(n(list.length)) + "</span></div>";
    } else {
      var nums = pageNums(ui.pg, pages).map(function (k) { return k === "…" ? '<span class="pfc-dots">…</span>' : '<button type="button" data-pf-pg="' + k + '" class="' + (k === ui.pg ? "on" : "") + '"' + (k === ui.pg ? ' aria-current="page"' : "") + ' aria-label="صفحة ' + k + '">' + nm(k) + "</button>"; }).join("");
      h += '<div class="pfc-pager"><span class="pfc-info">صفحة ' + nm(ui.pg) + " من " + nm(pages) + " · " + nm(n(list.length)) + " بوست</span>" +
        '<button type="button" data-pf-pg="' + (ui.pg - 1) + '" aria-label="الصفحة السابقة"' + (ui.pg <= 1 ? " disabled" : "") + ">" + ic("back") + "</button>" + nums +
        '<button type="button" data-pf-pg="' + (ui.pg + 1) + '" aria-label="الصفحة التالية"' + (ui.pg >= pages ? " disabled" : "") + ">" + ic("fwd") + "</button></div>";
    }
    return h;
  }
  function pageNums(cur, pages) {
    if (pages <= 7) return Array.from({ length: pages }, function (_, i) { return i + 1; });
    var out = [1], a = Math.max(2, cur - 1), b = Math.min(pages - 1, cur + 1);
    if (cur <= 3) { a = 2; b = 4; } if (cur >= pages - 2) { a = pages - 3; b = pages - 1; }
    if (a > 2) out.push("…"); for (var i = a; i <= b; i++) out.push(i); if (b < pages - 1) out.push("…"); out.push(pages);
    return out;
  }

  // ---------- sheets ----------
  function sheet(label, head, body) {
    return '<div class="pfc-scrim" data-pf-scrim><div class="pfc-sheet" role="dialog" aria-modal="true" aria-label="' + esc(label) + '"><div class="pfc-handle" aria-hidden="true"></div>' +
      '<div class="pfc-sheet-h">' + head + '<button type="button" class="calm-icon-btn" data-close data-pf-close aria-label="اقفل" title="اقفل">' + ic("x") + "</button></div>" +
      '<div class="pfc-sheet-b">' + body + "</div></div></div>";
  }
  function detailSheet(r) {
    var head = thumb(r) + '<div class="pfc-grow"><h3>' + esc(r.item.title || "—") + "</h3>" + meta(r) + "</div>";
    var body = '<div class="pfc-big3"><div><small>الوصول</small><b>' + nm(n(r.m.reach)) + "</b></div><div><small>التفاعل</small><b>" + nm(n(r.m.eng)) + "</b></div><div><small>نسبة التفاعل</small><b>" + nm(pct(r.m.rate)) + "</b></div></div>" +
      '<div class="pfc-g2 tight"><div class="pfc-kv"><h4>' + ic("fb") + "فيسبوك</h4><dl><dt>وصول فيسبوك</dt><dd>" + nm(n(r.fb_reach)) + "</dd><dt>تفاعل فيسبوك</dt><dd>" + nm(n(r.m.fbEng)) + "</dd></dl></div>" +
      '<div class="pfc-kv"><h4>' + ic("ig") + "انستجرام</h4><dl><dt>وصول انستجرام</dt><dd>" + nm(n(r.ig_reach)) + "</dd><dt>حفظ</dt><dd>" + nm(n(r.ig_saves)) + "</dd></dl></div></div>" +
      '<div class="pfc-kv"><dl><dt>مشاركة (فيسبوك + انستجرام)</dt><dd>' + nm(n(r.m.shares)) + "</dd><dt>الصفحة</dt><dd>" + esc(BRANDS[r.brand] || r.brand || "—") + "</dd><dt>النوع</dt><dd>" + esc(FORMATS[r.item.content_format] || "—") + "</dd><dt>اتنشر</dt><dd><bdi>" + esc(whenFull(r)) + "</bdi></dd></dl></div>";
    return sheet("تفاصيل البوست", head, body);
  }
  function qSheet(key, groups) {
    var head = '<span class="calm-halo">' + ic(QI[key]) + '</span><div class="pfc-grow"><h3>' + QT[key] + '</h3><p class="pfc-muted">مرتّبة من الأعلى وصول</p></div>';
    var body = '<table class="pfc-qt"><thead><tr><th></th><th>متوسط الوصول</th><th>نسبة التفاعل</th><th>بوستات</th></tr></thead><tbody>' +
      groups.map(function (g, i) { return '<tr class="' + (i === 0 && groups.length > 1 ? "best" : "") + '"><td>' + qLabel(key, g.key) + "</td><td>" + nm(n(Math.round(g.reach))) + "</td><td>" + nm(pct(g.rate)) + "</td><td>" + nm(g.n) + "</td></tr>"; }).join("") + "</tbody></table>";
    return sheet(QT[key], head, body);
  }

  // ---------- events ----------
  function wire(container, root, all, rows, base) {
    var opener = null;
    function redraw() { draw(container, all); }
    function openSheet(html, from) {
      closeSheet(true); opener = from || null;
      root.insertAdjacentHTML("beforeend", html);
      var x = root.querySelector("[data-pf-close]"); if (x) x.focus({ preventScroll: true });
    }
    function closeSheet(quiet) {
      var s = root.querySelector("[data-pf-scrim]"); if (!s) return false;
      s.remove(); if (!quiet && opener && opener.isConnected) opener.focus({ preventScroll: true }); opener = null; return true;
    }
    var back = root.querySelector("[data-pf-page-back]");
    if (back) back.onclick = function () { if (window.SSMPDBackNav && window.SSMPDBackNav.back) window.SSMPDBackNav.back(); };
    root.addEventListener("keydown", function (e) {
      if (e.key !== "Escape") return;
      if (closeSheet()) { e.stopPropagation(); return; }
      var pop = root.querySelector("[data-pf-pop]"); if (pop && !pop.hidden) { e.stopPropagation(); closePop(); }
    });
    root.addEventListener("click", function (e) {
      var t = e.target;
      if (t.matches && t.matches("[data-pf-scrim]")) { closeSheet(); return; }
      if (t.closest("[data-pf-close]")) { closeSheet(); return; }
      var p = t.closest("[data-pf-post]");
      if (p) { var r = rows.find(function (x) { return String(x.job_id) === p.getAttribute("data-pf-post"); }); if (r) openSheet(detailSheet(r), p); return; }
      var q = t.closest("[data-pf-qopen]");
      if (q) { var key = q.getAttribute("data-pf-qopen"); openSheet(qSheet(key, qGroups(rows)[key]), q); return; }
      var hl = t.closest("[data-pf-hl]");
      if (hl) { ui.hl = hl.getAttribute("data-pf-hl"); redraw(); var nb = container.querySelector('[data-pf-hl="' + ui.hl + '"]'); if (nb) nb.focus({ preventScroll: true }); return; }
      if (t.closest("[data-pf-all]")) { ui.view = "all"; ui.pg = 1; ui.mshow = 10; redraw(); var ab = container.querySelector("[data-pf-all-back]"); if (ab) ab.focus({ preventScroll: true }); if (container.scrollIntoView) container.scrollIntoView({ block: "start" }); return; }
      if (t.closest("[data-pf-all-back]")) { ui.view = "main"; redraw(); var ob = container.querySelector("[data-pf-all]"); if (ob) ob.focus({ preventScroll: true }); return; }
      var br = t.closest("[data-pf-brand]");
      if (br) { state.brand = br.getAttribute("data-pf-brand"); redraw(); focusAttr('[data-pf-brand="' + state.brand + '"]'); return; }
      var md = t.closest("[data-pf-mode]");
      if (md) { var m = md.getAttribute("data-pf-mode"); if (m === "all") { state.mode = "all"; redraw(); focusAttr('[data-pf-mode="all"]'); } else openPop(m); return; }
      if (t.closest("[data-pf-pop-x]")) { closePop(); return; }
      if (t.closest("[data-pf-reset]")) { state = { brand: "", mode: "all", count: 50, from: "", to: "" }; redraw(); focusAttr('[data-pf-mode="all"]'); return; }
      var so = t.closest("[data-pf-sort]");
      if (so) { ui.sort = so.getAttribute("data-pf-sort"); ui.desc = true; ui.pg = 1; ui.mshow = 10; redraw(); focusAttr('[data-pf-sort="' + ui.sort + '"]'); return; }
      if (t.closest("[data-pf-dir]")) { ui.desc = !ui.desc; ui.pg = 1; ui.mshow = 10; redraw(); focusAttr("[data-pf-dir]"); return; }
      var pg = t.closest("[data-pf-pg]");
      if (pg && !pg.disabled) { ui.pg = Number(pg.getAttribute("data-pf-pg")); refreshList(); var on = root.querySelector('[data-pf-pg][aria-current="page"]'); if (on) on.focus({ preventScroll: true }); return; }
      if (t.closest("[data-pf-more]")) { ui.mshow += PAGE; refreshList(); var mb = root.querySelector("[data-pf-more]"); if (mb) mb.focus({ preventScroll: true }); return; }
    });
    function focusAttr(sel) { var b = container.querySelector(sel); if (b) b.focus({ preventScroll: true }); }
    function refreshList() { var box = root.querySelector("[data-pf-list]"); if (box) box.innerHTML = listHtml(rows); }

    // All-posts tools.
    var search = root.querySelector("[data-pf-search]");
    if (search) search.addEventListener("input", function () { ui.q = search.value; ui.pg = 1; ui.mshow = 10; refreshList(); });
    var fb = root.querySelector("[data-pf-fbrand]");
    if (fb) fb.onchange = function () { state.brand = fb.value; ui.pg = 1; redraw(); focusAttr("[data-pf-fbrand]"); };
    var ft = root.querySelector("[data-pf-ftype]");
    if (ft) ft.onchange = function () { ui.type = ft.value; ui.pg = 1; ui.mshow = 10; redraw(); focusAttr("[data-pf-ftype]"); };
    var col = root.querySelector("[data-pf-col]");
    if (col) col.onchange = function () { if (col.value === "") return; ui.sort = "c" + col.value; ui.desc = true; ui.pg = 1; ui.mshow = 10; redraw(); focusAttr("[data-pf-col]"); };
    if (ui.view === "all" && window.matchMedia) {
      var mq = window.matchMedia("(max-width:720px)"), was = mq.matches, onMq = function () { if (!root.isConnected) { if (mq.removeEventListener) mq.removeEventListener("change", onMq); return; } if (mq.matches !== was) { was = mq.matches; refreshList(); } };
      if (mq.addEventListener) mq.addEventListener("change", onMq);
    }

    // «آخر عدد» / «فترة» panel: same fields, same validation messages, same «عرض النتائج».
    var form = root.querySelector("[data-pf-pop]"), pending = state.mode;
    function sync() {
      if (!form) return;
      var fields = form.elements, count = pending === "count", period = pending === "dates";
      form.querySelector("[data-pf-count]").hidden = !count;
      form.querySelectorAll("[data-pf-date]").forEach(function (el) { el.hidden = !period; });
      form.querySelector("[data-pf-pop-title]").textContent = count ? "آخر عدد بوستات" : "فترة من تاريخ لتاريخ";
      fields.count.disabled = !count; fields.count.required = count;
      fields.from.disabled = fields.to.disabled = !period; fields.from.required = fields.to.required = period;
      fields.to.setCustomValidity(period && fields.from.value && fields.to.value && fields.from.value > fields.to.value ? "تاريخ النهاية لازم يكون بعد تاريخ البداية أو نفس اليوم." : "");
      fields.count.setCustomValidity(count && (!Number.isSafeInteger(Number(fields.count.value)) || Number(fields.count.value) < 1) ? "اكتب عدد بوستات أكبر من صفر بدون كسور." : "");
      root.querySelectorAll("[data-pf-mode]").forEach(function (b) { var on = b.getAttribute("data-pf-mode") === pending; b.classList.toggle("on", on); b.setAttribute("aria-pressed", String(on)); });
    }
    function openPop(m) {
      pending = m; form.hidden = false; sync();
      var first = form.querySelector(m === "count" ? "#pf-count" : "#pf-from"); if (first) first.focus({ preventScroll: true });
    }
    function closePop() { if (!form) return; form.hidden = true; pending = state.mode; sync(); focusAttr('[data-pf-mode="' + state.mode + '"]'); }
    if (form) {
      var fields = form.elements;
      fields.from.oninput = fields.to.oninput = fields.count.oninput = sync;
      form.onsubmit = function (event) {
        event.preventDefault(); sync(); if (!form.reportValidity()) return;
        state.mode = pending;
        if (state.mode === "count") state.count = Number(fields.count.value);
        state.from = fields.from.value; state.to = fields.to.value;
        redraw(); focusAttr('[data-pf-mode="' + state.mode + '"]');
      };
      sync();
    }

    if (ui.view === "main" && window.SSMPDOpsPanels) window.SSMPDOpsPanels.learningPanel(root.querySelector("[data-pf-memory]") || root, { barSlot: root.querySelector("[data-pf-weekly-slot]"), calm: true });
  }

  window.SSMPDRenderPerformance = { render: render };
})();
