/* SSMPD — «آخر تحديث» + «تحديث الآن» + «شغّال فعلاً» لتابي «إعلانات Meta» و«وكيل الإعلانات» (المالك 2026-12-13).
   مكوّن واحد بيستخدمه الشاشتين. القراءة من دالة ads_live_state (قراءة فقط، من غير فلوس)، و«تحديث الآن» بيشغّل نفس سحب Meta
   اللي بيعمله الجدول الزمني (دالة meta-ads-sync، op=sync_now — قراءة من Meta بس، مرة كل دقيقتين على الأكتر). */
(function () {
  "use strict";
  var S = { data: null, byId: {}, byCamp: {}, trusted: true, loading: false, syncing: false, error: "", msg: "", subs: [] };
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
      S.data = d || null; S.byId = {}; S.byCamp = {}; S.error = ""; S.trusted = true;
      ((d && d.ads) || []).forEach(function (a) { S.byId[String(a.ad_id)] = a; });
      ((d && d.campaigns) || []).forEach(function (c) { S.byCamp[String(c.campaign_id)] = c; });
    }).catch(function (e) {
      var m = String((e && e.message) || e || "");
      S.data = null; S.byId = {}; S.byCamp = {};
      S.error = /ads_live_state|schema cache|does not exist|PGRST202|404/i.test(m) ? "" : "تعذّر قراءة آخر تحديث: " + m;   // not applied yet → the screens behave as before
    }).then(function () { S.loading = false; notify(); return S.data; });
  }
  // The ad ids of the ads table may not be the ad ids of the daily-spend table (checked live 2026-12-13: none of 22 ACTIVE ads matched). So: look the ad up by its own id, then by
  // its campaign; and if NOT ONE row of the screen matches either way (calibrate), nothing is classified — the screens behave as before instead of calling every ad «old».
  function calibrate(rows) {
    if (!S.data) { S.trusted = true; return; }
    var any = false;
    (rows || []).forEach(function (r) { if (S.byId[String(r.platform_ad_id)] || S.byCamp[String(r.platform_campaign_id)]) any = true; });
    S.trusted = any || !(rows || []).length;
  }
  // {known, live, lastDay, idleDays, via} for a row of vw_meta_ad_performance. Unknown (no data / not applied / nothing matches) → the old behaviour.
  function liveOf(row) {
    if (!S.data || !S.trusted || !row) return { known: false, live: true };
    var a = S.byId[String(row.platform_ad_id)], via = "ad";
    if (!a) { a = S.byCamp[String(row.platform_campaign_id)]; via = "campaign"; }
    if (!a) return { known: true, live: false, lastDay: null, idleDays: null, via: "none" };
    return { known: true, live: !!a.live, lastDay: a.last_spend_day, idleDays: daysSince(a.last_spend_day), via: via };
  }
  function idleLabel(st) { return st.lastDay ? (st.via === "campaign" ? "الحملة ما صرفتش من " : "مفيش صرف من ") + st.idleDays + " يوم" : "ما صرفش خالص"; }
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
  function n0(v) { return Number(v || 0).toLocaleString("en-US", { maximumFractionDigits: 0 }); }
  // «الحملات اللي بتصرف دلوقتي» (owner 2026-12-13): straight from the hourly spend table (ads_live_state.live_campaigns) — it is the only place that knows the current campaigns
  // (checked live: meta_ads / meta_campaigns were loaded once from another project and nothing refreshes them). Money only for the roles the server lets (data.money).
  function liveCampaignsHtml(adRows) {
    var d = S.data; if (!d || !Array.isArray(d.live_campaigns)) return "";
    var lc = d.live_campaigns, known = {}, money = !!d.money;
    (adRows || []).forEach(function (r) { if (r && r.platform_campaign_id) known[String(r.platform_campaign_id)] = 1; });
    var missing = lc.filter(function (c) { return !known[String(c.campaign_id)]; }).length, su = d.structure_updated_at;
    return '<section class="adf-live" data-adf-live aria-label="الحملات اللي بتصرف دلوقتي"><h3>الحملات اللي بتصرف دلوقتي</h3><p class="adf-live-s">من سحب Meta اللي بيتحدّث كل ساعة — آخر ' + d.window_days + ' أيام</p>' +
      (lc.length ? '<div class="adf-live-rows">' + lc.map(function (c) {
        return '<div class="adf-live-r"><div class="adf-live-n"><b>' + esc(c.campaign_name || ("حملة " + c.campaign_id)) + "</b><small>" + (c.brand === "sono" ? "سونو · " : c.brand === "dr_dina" ? "د. دينا · " : "") + n0(c.ads) + ' إعلان بيصرف · آخر صرف <bdi dir="ltr">' + esc(c.last_spend_day) + "</bdi></small></div>" +
          '<div class="adf-live-k">' + (money ? "<span><b>" + n0(c.spend_today) + "</b>صرف النهارده (ج.م)</span><span><b>" + n0(c.spend_window) + "</b>صرف " + d.window_days + " أيام (ج.م)</span>" : "") +
          "<span><b>" + n0(c.msg_window) + "</b>محادثات</span><span><b>" + n0(c.leads_window) + "</b>فورم ليدز</span></div></div>";
      }).join("") + "</div>" : '<p class="adf-live-s">مفيش حملة صرفت آخر ' + d.window_days + " أيام.</p>") +
      (missing ? '<p class="adf-warn" role="status">هيكل الإعلانات (تفاصيل كل إعلان) ما اتسحبش للحملات الجديدة دي — آخر تحديث للهيكل: <b><bdi dir="ltr">' + esc(su ? when(su) : "—") + "</bdi></b>. الأرقام اللي فوق من سحب الصرف، وتفاصيل الإعلانات القديمة تحت.</p>" : "") + "</section>";
  }
  function barHtml() {
    var d = S.data, last = d && (d.last_sync_ok || d.last_data_synced_at), stale = false, note = "";
    if (!d) return '<div class="adf-bar" data-adf-bar>' + CLOCK + '<span>' + esc(S.error || (S.loading ? "بيحمّل آخر تحديث…" : "آخر تحديث مش متاح")) + "</span>" + btn() + "</div>";
    if (!last) { stale = true; note = " — لسه مفيش سحب ناجح من Meta"; }
    else {
      var h = (Date.now() - new Date(last).getTime()) / 36e5;
      if (h > 3) { stale = true; note = " — الأرقام قديمة (المفروض تتحدّث كل ساعة)، دوس «تحديث الآن»"; }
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
  window.SSMPDAdsFresh = { load: load, liveCampaignsHtml: liveCampaignsHtml, calibrate: calibrate, liveOf: liveOf, idleLabel: idleLabel, refresh: refresh, barHtml: barHtml, mountBar: mountBar, state: S, WINDOW_DAYS: WINDOW_DAYS };
})();
