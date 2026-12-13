/* SSMPD — «آخر تحديث» + «تحديث الآن» + «شغّال فعلاً» لتابي «إعلانات Meta» و«وكيل الإعلانات» (المالك 2026-12-13).
   مكوّن واحد بيستخدمه الشاشتين. القراءة من دالة ads_live_state (قراءة فقط، من غير فلوس)، و«تحديث الآن» بيشغّل نفس سحب Meta
   اللي بيعمله الجدول الزمني (دالة meta-ads-sync، op=sync_now — قراءة من Meta بس، مرة كل دقيقتين على الأكتر). */
(function () {
  "use strict";
  var S = { data: null, byId: {}, loading: false, syncing: false, error: "", msg: "", subs: [] };
  var WINDOW_DAYS = 3;
  function esc(v) { return String(v == null ? "" : v).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  var CLOCK = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>';
  var REFRESH = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 12a8 8 0 10-2.3 5.6M20 5v5h-5"/></svg>';
  function when(iso) {
    if (!iso) return "—";
    var d = new Date(iso); if (isNaN(d)) return "—";
    return new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", day: "2-digit", month: "2-digit", hour: "numeric", minute: "2-digit" }).format(d);
  }
  function ago(iso) {
    if (!iso) return "";
    var m = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
    if (m < 2) return "دلوقتي";
    if (m < 60) return "من " + m + " دقيقة";
    var h = Math.round(m / 60);
    if (h < 48) return "من " + h + " ساعة";
    return "من " + Math.round(h / 24) + " يوم";
  }
  function daysSince(day) {
    if (!day) return null;
    var t = new Date(day + "T00:00:00+02:00").getTime();
    return Math.max(0, Math.floor((Date.now() - t) / 864e5));
  }
  function notify() { S.subs.slice().forEach(function (f) { try { f(); } catch (e) { /* a screen that is gone */ } }); }
  function load() {
    var db = window.SSMPDDb;
    if (!db || !db.adsLiveState) return Promise.resolve(null);
    S.loading = true; notify();
    return db.adsLiveState(WINDOW_DAYS).then(function (d) {
      S.data = d || null; S.byId = {}; S.error = "";
      ((d && d.ads) || []).forEach(function (a) { S.byId[String(a.ad_id)] = a; });
    }).catch(function (e) {
      var m = String((e && e.message) || e || "");
      S.data = null; S.byId = {};
      S.error = /ads_live_state|schema cache|does not exist|PGRST202|404/i.test(m) ? "" : "تعذّر قراءة آخر تحديث: " + m;   // not applied yet → the screens behave as before
    }).then(function () { S.loading = false; notify(); return S.data; });
  }
  // {known, live, lastDay, idleDays} for a Meta ad id (the screens' platform_ad_id). Unknown (no data / not applied) → the old behaviour.
  function liveOf(adId) {
    if (!S.data || adId == null || adId === "") return { known: false, live: true };
    var a = S.byId[String(adId)];
    if (!a) return { known: true, live: false, lastDay: null, idleDays: null };
    return { known: true, live: !!a.live, lastDay: a.last_spend_day, idleDays: daysSince(a.last_spend_day) };
  }
  function idleLabel(st) { return st.lastDay ? "مفيش صرف من " + st.idleDays + " يوم" : "ما صرفش خالص"; }
  function refresh() {
    var db = window.SSMPDDb;
    if (!db || !db.metaAdsSyncNow || S.syncing) return Promise.resolve();
    S.syncing = true; S.msg = ""; notify();
    return db.metaAdsSyncNow().then(function (r) {
      S.msg = r && r.skipped ? "اتحدّث من أقل من دقيقتين — الأرقام جديدة" : "اتسحب " + Number((r && r.rows) || 0).toLocaleString("en-US") + " صف من Meta";
    }).catch(function (e) {
      var m = String((e && e.message) || e || "");
      S.msg = /FORBIDDEN|403/.test(m) ? "مش متاح لحسابك" : /NO_TOKEN|409/.test(m) ? "ربط قراءة Meta لسه مش متظبط" : "تعذّر التحديث من Meta — جرّب تاني بعد شوية";
    }).then(function () { S.syncing = false; return load(); });
  }
  function barHtml() {
    var d = S.data, last = d && (d.last_sync_ok || d.last_data_synced_at), stale = false, note = "";
    if (!d) return '<div class="adf-bar" data-adf-bar>' + CLOCK + '<span>' + esc(S.error || (S.loading ? "بيحمّل آخر تحديث…" : "آخر تحديث مش متاح")) + "</span>" + btn() + "</div>";
    if (!last) { stale = true; note = " — لسه مفيش سحب ناجح من Meta"; }
    else {
      var h = (Date.now() - new Date(last).getTime()) / 36e5;
      if (h > 12) { stale = true; note = " — الأرقام قديمة، دوس «تحديث الآن»"; }
    }
    var run = d.last_sync_run;
    if (run && run.status === "failed") { stale = true; note += " — آخر محاولة سحب فشلت"; }
    return '<div class="adf-bar' + (stale ? " stale" : "") + '" data-adf-bar>' + CLOCK + "<span>آخر سحب من Meta: <b><bdi dir=\"ltr\">" + esc(when(last)) + "</bdi></b> (" + esc(ago(last)) + ")" + esc(note) + "</span>" +
      (d.last_data_day ? '<span class="adf-sub">آخر يوم فيه بيانات: <bdi dir="ltr">' + esc(d.last_data_day) + "</bdi></span>" : "") +
      (S.msg ? '<span class="adf-msg" role="status">' + esc(S.msg) + "</span>" : "") + btn() + "</div>";
  }
  function btn() {
    return '<button type="button" class="calm-btn soft adf-btn" data-adf-refresh' + (S.syncing ? " disabled" : "") + ">" + REFRESH + (S.syncing ? "بيسحب من Meta…" : "تحديث الآن") + "</button>";
  }
  // paints the bar into host, keeps it in step with the state; onDone(): the screen re-reads its own data after a refresh
  function mountBar(host, onDone) {
    if (!host) return;
    function paint() {
      if (!host.isConnected) { var i = S.subs.indexOf(paint); if (i >= 0) S.subs.splice(i, 1); return; }
      host.innerHTML = barHtml();
      var b = host.querySelector("[data-adf-refresh]");
      if (b) b.onclick = function () { refresh().then(function () { if (onDone) onDone(); }); };
    }
    S.subs.push(paint); paint();
    if (!S.data && !S.loading) load();
  }
  window.SSMPDAdsFresh = { load: load, liveOf: liveOf, idleLabel: idleLabel, refresh: refresh, barHtml: barHtml, mountBar: mountBar, state: S, WINDOW_DAYS: WINDOW_DAYS };
})();
