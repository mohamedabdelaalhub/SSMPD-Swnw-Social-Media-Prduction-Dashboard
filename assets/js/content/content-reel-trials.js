/* SSMPD — «تجارب الريلز» (المالك 2026-12-12: «عايزين … نخلي كلود ينزل ريلز ترايل تجريبي على المنصات … نخلي الفيديوهات بتاعتنا يشوفها
   ناس جديدة»، وبعدها «انا عايز الموضوع اوتوماتيك مش مانيوال»، والعينة اتوافق عليها «ابنيها زي العينة»).
   كارت فوق في تاب «النشر» (mount) + شاشة التجارب (open). الناشر هو اللي بيختار التجربة لوحده (claim_reel_trial في السيرفر):
   في أيام التجربة، أول ريل بيتنشر على إنستجرام لكل صفحة بيطلع «ريل تجريبي» يظهر لغير المتابعين الأول.
   القراءة: reel_trials_overview. الكتابة الوحيدة: زرار «التجارب شغّالة» (set_reel_trials_enabled) للمدير العام ومدير النظام بس —
   السيرفر بيرجّع can_manage، والزرار مابيظهرش لأي دور تاني (القاعدة 9). مفيش أي اتصال بـ Meta من هنا. */
(function () {
  "use strict";

  var PAGES = { sono: ["سونو", "s"], dr_dina: ["د. دينا", "d"] };
  var state = { root: null, data: null, loading: false, error: "", confirmOn: false, saving: false, cards: [] };
  var IC = {
    x: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    reel: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="4"/><path d="M10 9.5v5l4.5-2.5z"/></svg>'
  };

  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function fmtN(n) { return n == null || n === "" || isNaN(Number(n)) ? "—" : Math.round(Number(n)).toLocaleString("en-US"); }
  var dayFmt = new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", weekday: "long" });
  function weekday(d) { return dayFmt.format(d); }
  function dayLabel(iso) { // "2026-12-19" → «السبت 19/12»
    if (!iso) return "—";
    var d = new Date(String(iso).slice(0, 10) + "T12:00:00+02:00"), p = String(iso).slice(0, 10).split("-");
    return weekday(d) + " " + Number(p[2]) + "/" + Number(p[1]);
  }
  function timeLabel(ts) { // «9 م» / «1:30 م» (Cairo)
    if (!ts) return "";
    var parts = new Intl.DateTimeFormat("en-US", { timeZone: "Africa/Cairo", hour: "numeric", minute: "2-digit", hour12: true }).formatToParts(new Date(ts));
    var h = "", m = "", pm = false;
    parts.forEach(function (x) { if (x.type === "hour") h = x.value; if (x.type === "minute") m = x.value; if (x.type === "dayPeriod") pm = /p/i.test(x.value); });
    return h + (m && m !== "00" ? ":" + m : "") + " " + (pm ? "م" : "ص");
  }
  function cairoDay(ts) { return new Date(ts).toLocaleDateString("en-CA", { timeZone: "Africa/Cairo" }); }
  function page(b) { var p = PAGES[b] || [b || "—", "s"]; return '<span class="rt-pg ' + p[1] + '">' + esc(p[0]) + "</span>"; }

  // ---------- the card on «النشر» ----------
  function cardLine() {
    var d = state.data;
    if (state.error) return esc(state.error);
    if (!d) return "بيحمّل…";
    if (!d.enabled) return "متوقفة — مفيش ريل هيتنشر كتجربة لحد ما تتشغّل.";
    if (d.today > d.end) return "خلصت يوم " + esc(dayLabel(d.end)) + ".";
    var nx = (d.upcoming || [])[0];
    return "شغّالة" + (nx ? " — التجربة الجاية " + esc(dayLabel(nx.day)) : "") + (d.tiles && d.tiles.measured ? " · " + fmtN(d.tiles.measured) + " اتقاست" : "") + ".";
  }
  function paintCards() {
    state.cards = state.cards.filter(function (el) { return el && el.isConnected; });
    state.cards.forEach(function (el) {
      el.innerHTML = '<div class="calm-card rt-card"><span class="calm-halo">' + IC.reel + '</span><div class="rt-card-t"><h3>تجارب الريلز</h3><p>' + cardLine() + "</p></div>" +
        '<button type="button" class="calm-btn primary" data-rt-open>افتح التجارب</button></div>';
      var b = el.querySelector("[data-rt-open]"); if (b) b.onclick = open;
    });
  }
  function mount(container) {
    if (!container || container.querySelector("#reel-trials-card")) return;
    var el = document.createElement("div");
    el.id = "reel-trials-card"; el.className = "calm rt-slot"; el.setAttribute("dir", "rtl");
    container.insertBefore(el, container.firstChild);
    state.cards.push(el);
    paintCards();
    if (!state.data && !state.loading) load();
  }

  // ---------- data ----------
  function rpc(name, args) {
    var c = window.SSMPDDb && window.SSMPDDb.client;
    if (!c) return Promise.reject(new Error("no client"));
    return c.rpc(name, args || {}).then(function (r) { if (r.error) throw r.error; return r.data; });
  }
  function errText(e) {
    var m = String((e && e.message) || e || "");
    return /reel_trials|schema cache|does not exist|PGRST202|404/i.test(m)
      ? "تجارب الريلز لسه مش مفعّلة على السيرفر. هتشتغل بعد تطبيق التحديث بموافقة مدير المركز."
      : /42501|صلاحية|لموظف الصفحات|للمدير العام/.test(m) ? "تجارب الريلز مش متاحة لحسابك." : "تعذّر تحميل التجارب: " + m;
  }
  function load() {
    state.loading = true; state.error = "";
    paint();
    return rpc("reel_trials_overview").then(function (d) {
      state.data = d || null; state.loading = false; paintCards(); paint();
    }).catch(function (e) {
      state.loading = false; state.data = null; state.error = errText(e); paintCards(); paint();
    });
  }
  function setEnabled(on) {
    state.saving = true; state.confirmOn = false; paint();
    return rpc("set_reel_trials_enabled", { p_enabled: !!on }).then(function (d) {
      state.saving = false; state.data = d || state.data; paintCards(); paint();
      if (window.SSMPDToast && window.SSMPDToast.show) window.SSMPDToast.show(on ? "التجارب اتشغّلت" : "التجارب اتوقفت");
    }).catch(function (e) {
      state.saving = false; state.error = /42501|للمدير العام/.test(String(e && e.message)) ? "تشغيل وإيقاف التجارب للمدير العام ومدير النظام بس." : "تعذّر الحفظ: " + String((e && e.message) || e);
      paint();
    });
  }

  // ---------- the screen ----------
  function switchHtml(d) {
    var label = d.enabled ? "التجارب شغّالة" : "التجارب متوقفة";
    if (!d.can_manage) return '<div class="rt-switch ro"><span class="rt-tog' + (d.enabled ? " on" : "") + '" aria-hidden="true"></span>' + label + "</div>";
    if (state.confirmOn) {
      return '<div class="rt-switch rt-confirm"><p>من يوم ' + esc(dayLabel(d.start)) + " لحد " + esc(dayLabel(d.end)) + "، أول ريل بيتنشر على إنستجرام لكل صفحة يوم السبت والاتنين والأربع هيطلع كتجربة لغير المتابعين. فيسبوك بيتنشر عادي.</p>" +
        '<div class="rt-confirm-b"><button type="button" class="calm-btn primary" data-rt-on-yes>أيوه، شغّلها</button><button type="button" class="calm-btn outline" data-rt-on-no>لأ</button></div></div>';
    }
    return '<button type="button" class="rt-switch" role="switch" aria-checked="' + (d.enabled ? "true" : "false") + '" data-rt-toggle' + (state.saving ? " disabled" : "") + ">" +
      '<span class="rt-tog' + (d.enabled ? " on" : "") + '" aria-hidden="true"></span>' + label + "</button>";
  }
  function tilesHtml(d) {
    var t = d.tiles || {}, list = d.results || [], since = cairoDay(Date.now() - 7 * 864e5);
    var week = list.filter(function (r) { return r.status !== "claimed" && r.trial_day > since; });
    var sono = week.filter(function (r) { return r.brand === "sono"; }).length;
    var running = list.filter(function (r) { return r.status === "live"; }).length;
    var firstDay = list.length ? list[list.length - 1].trial_day : d.start;
    return '<div class="rt-tiles">' +
      '<div class="calm-card rt-tile"><div class="k">تجارب الأسبوع ده</div><div class="v">' + fmtN(t.this_week || 0) + '</div><div class="n">' + fmtN(sono) + " سونو · " + fmtN(week.length - sono) + " د. دينا</div></div>" +
      '<div class="calm-card rt-tile"><div class="k">جت أعلى من الريل العادي</div><div class="v g">' + (t.measured ? fmtN(t.beat_normal) + " من " + fmtN(t.measured) : "—") + '</div><div class="n">' + (running ? fmtN(running) + " لسه بيتقاسوا" : "بعد 72 ساعة من النشر") + "</div></div>" +
      '<div class="calm-card rt-tile"><div class="k">متوسط مشاهدات التجربة</div><div class="v b">' + fmtN(t.avg_trial_views) + '</div><div class="n">الريل العادي على إنستجرام ' + fmtN(t.avg_normal_views) + "</div></div>" +
      '<div class="calm-card rt-tile"><div class="k">متابعين جداد من التجارب</div><div class="v">' + fmtN(t.follows) + '</div><div class="n">' + (t.follows == null && t.measured ? "إنستجرام مابيدّيش الرقم ده للريلز" : "من أول " + esc(dayLabel(firstDay))) + "</div></div></div>";
  }
  function slotLine(p) {
    var name = (PAGES[p.brand] || [p.brand])[0];
    if (p.state === "none") return "<div>" + esc(name) + ': <span class="m">لسه مفيش ريل متجدول لإنستجرام اليوم ده</span></div>';
    var tag = p.state === "live" || p.state === "measured" ? " · اتنشرت كتجربة" : p.state === "unsupported" ? " · اتنشرت عادي" : p.state === "claimed" ? " · بتتنشر دلوقتي" : "";
    return "<div>" + esc(name) + ": «" + esc(p.title || "—") + "» · " + esc(timeLabel(p.scheduled_at)) + esc(tag) + "</div>";
  }
  function upcomingHtml(d) {
    var up = d.upcoming || [];
    var body = up.length ? '<div class="rt-next">' + up.map(function (s) {
      return '<div class="rt-slot-day"><b>' + esc(dayLabel(s.day)) + "</b>" + (s.pages || []).map(slotLine).join("") + '<div class="m">بيتختار تلقائي: أول ريل متجدول لإنستجرام في اليوم بعد الاعتماد النهائي</div></div>';
    }).join("") + "</div>" : '<p class="rt-empty">مفيش أيام تجارب جاية — التجربة كانت من ' + esc(dayLabel(d.start)) + " لحد " + esc(dayLabel(d.end)) + ".</p>";
    return '<section class="calm-card rt-sec"><h2>التجارب الجاية</h2>' + (d.enabled ? "" : '<p class="rt-off">التجارب متوقفة دلوقتي، فالأيام دي مش هيتنشر فيها حاجة كتجربة لحد ما تتشغّل.</p>') + body + "</section>";
  }
  function compareHtml(r) {
    if (!r.baseline_views || r.views == null) return '<span class="rt-cmp">—</span>';
    var x = r.views / r.baseline_views;
    var txt = x >= 2 ? (Math.round(x * 10) / 10).toLocaleString("en-US") + " أضعاف" : (x >= 1 ? "+" : "−") + Math.abs(Math.round((x - 1) * 100)) + "٪";
    return '<span class="rt-cmp ' + (x >= 1 ? "up" : "dn") + '">' + txt + "</span>";
  }
  function resultHtml(r) {
    if (r.status === "live") return '<span class="rt-st run">بيتقاس — فاضل ' + fmtN(r.hours_left) + " ساعة</span>";
    if (r.status === "claimed") return '<span class="rt-st run">بيتنشر دلوقتي</span>';
    if (r.status === "unsupported") return '<span class="rt-st lose" title="' + esc(r.trial_error || "") + '">إنستجرام مقبلهاش كتجربة — اتنشرت عادي</span>';
    if (!r.baseline_views) return '<span class="rt-st lose">اتقاست — مفيش ريلز عادية للمقارنة</span>';
    return r.views > r.baseline_views ? '<span class="rt-st win">أعلى من الريل العادي</span>' : '<span class="rt-st lose">أقل من الريل العادي</span>';
  }
  function resultsHtml(d) {
    var list = d.results || [];
    if (!list.length) return '<section class="calm-card rt-sec"><h2>النتايج</h2><p class="rt-empty">لسه مفيش تجارب اتنشرت.</p></section>';
    var max = Math.max.apply(null, list.map(function (r) { return Number(r.views) || 0; }).concat([1]));
    var rows = list.map(function (r) {
      var w = Math.round(100 * (Number(r.views) || 0) / max), low = r.baseline_views && r.views != null && r.views < r.baseline_views;
      var title = r.permalink ? '<a href="' + esc(r.permalink) + '" target="_blank" rel="noopener">' + esc(r.title || "—") + "</a>" : esc(r.title || "—");
      return "<tr><td data-l=\"الريل\"><b>" + title + "</b></td><td data-l=\"الصفحة\">" + page(r.brand) + "</td>" +
        '<td data-l="اتنشر">' + esc(dayLabel(r.trial_day)) + (r.published_at ? " · " + esc(timeLabel(r.published_at)) : "") + "</td>" +
        '<td data-l="المشاهدات">' + fmtN(r.views) + '<div class="rt-bar"><i class="' + (low ? "l" : "") + '" style="width:' + w + '%"></i></div></td>' +
        '<td data-l="مقارنة">' + compareHtml(r) + "</td>" +
        '<td data-l="مشاركات · حفظ">' + fmtN(r.shares) + " · " + fmtN(r.saves) + "</td>" +
        '<td data-l="النتيجة">' + resultHtml(r) + "</td></tr>";
    }).join("");
    return '<section class="calm-card rt-sec"><h2>النتايج</h2><div class="rt-table-wrap"><table class="rt-table"><thead><tr><th>الريل</th><th>الصفحة</th><th>اتنشر</th><th>مشاهدات (أول 72 ساعة)</th><th>مقارنة بالعادي</th><th>مشاركات · حفظ</th><th>النتيجة</th></tr></thead><tbody>' +
      rows + '</tbody></table></div><p class="rt-foot">العادي = الوسيط لمشاهدات ريلز نفس الصفحة العادية على إنستجرام في آخر أسبوعين قبل التجربة. لو التجربة أدّت كويس، إنستجرام بيعرضها للمتابعين لوحده، بس مابيقولّناش ده، فالحكم هنا بالمقارنة بالعادي.</p></section>';
  }
  function bodyHtml() {
    if (state.error && !state.data) return '<p class="rt-err">' + esc(state.error) + "</p>";
    var d = state.data;
    if (!d) return '<p class="rt-empty">بيحمّل التجارب…</p>';
    return '<div class="rt-head"><div><h1>تجارب الريلز</h1><p class="rt-sub">كل سبت واتنين وأربع (' + esc(dayLabel(d.start)) + " لحد " + esc(dayLabel(d.end)) +
      ")، أول ريل بيتنشر على إنستجرام لكل صفحة بيطلع كريل تجريبي يظهر لناس مش متابعين. لو نجح في أول 72 ساعة، إنستجرام بيعرضه للمتابعين لوحده. فيسبوك بيتنشر عليه عادي، ومفيش أي إنتاج زيادة.</p></div>" +
      switchHtml(d) + "</div>" + (state.error ? '<p class="rt-err">' + esc(state.error) + "</p>" : "") +
      tilesHtml(d) + upcomingHtml(d) + resultsHtml(d) +
      '<div class="rt-lesson"><b>الدرس لحد دلوقتي: </b>' + (d.lesson ? esc(d.lesson) : "لسه مفيش تجربة كملت 72 ساعة.") + " الدرس ده بيتكتب تلقائي وبيدخل في التقرير الأسبوعي.</div>";
  }
  function sheetHtml() {
    return '<div class="rt-scrim" data-rt-scrim></div><div class="rt-sheet" role="dialog" aria-modal="true" aria-label="تجارب الريلز">' +
      '<div class="rt-bar-top"><span class="calm-halo">' + IC.reel + '</span><b>تجارب الريلز</b><button type="button" class="calm-icon-btn" data-rt-close aria-label="إغلاق" title="إغلاق">' + IC.x + "</button></div>" +
      '<div class="rt-body">' + bodyHtml() + "</div></div>";
  }
  function paint() {
    if (!state.root) return;
    state.root.innerHTML = sheetHtml();
    var r = state.root;
    var x = r.querySelector("[data-rt-close]"); if (x) x.onclick = close;
    var sc = r.querySelector("[data-rt-scrim]"); if (sc) sc.onclick = close;
    var t = r.querySelector("[data-rt-toggle]");
    if (t) t.onclick = function () { state.error = ""; if (state.data && state.data.enabled) setEnabled(false); else { state.confirmOn = true; paint(); } };
    var y = r.querySelector("[data-rt-on-yes]"); if (y) y.onclick = function () { setEnabled(true); };
    var n = r.querySelector("[data-rt-on-no]"); if (n) n.onclick = function () { state.confirmOn = false; paint(); };
  }
  function onKey(e) {
    if (e.key !== "Escape" || !state.root) return;
    if (state.confirmOn) { state.confirmOn = false; paint(); return; }
    close();
  }
  function open() {
    state.confirmOn = false;
    if (!state.root) {
      state.root = document.createElement("div");
      state.root.className = "calm rt-root";
      state.root.setAttribute("dir", "rtl");
      document.body.appendChild(state.root);
      document.addEventListener("keydown", onKey);
    }
    paint();
    load();
    var x = state.root.querySelector("[data-rt-close]"); if (x && x.focus) x.focus();
  }
  function close() {
    if (!state.root) return;
    document.removeEventListener("keydown", onKey);
    state.root.remove(); state.root = null; state.confirmOn = false;
  }

  window.SSMPDReelTrials = { mount: mount, open: open, close: close, reload: load, _state: state,
    _reset: function () { close(); state.data = null; state.error = ""; state.loading = false; state.saving = false; state.cards = []; } };
})();
