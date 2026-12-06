/* «رسايل فيزيتا» (owner 2026-12-06 «اعمل البرنامج اللي اتكلمنا عنه»). Every Vezeeta SMS that reaches the center's phone is posted by
 * «SMS to URL Forwarder» to vezeeta-sms-ingest and kept AS IT CAME (public.vezeeta_sms, mig 20261206100000). Reception sees it here:
 *   - a card right under the reception header: «حجز فيزيتا جديد — راجعه» (orange, with the count) when there is a new SMS,
 *     else a quiet line «رسايل فيزيتا — مفيش جديد» with «عرض الكل»;
 *   - «راجع» / «عرض الكل» → a list window (✕, type-to-search, chips الكل / جديد / اتسجّلت / مش حجز);
 *   - a row → the SMS in full with «احجز في الداشبورد» (opens «حجز / تسجيل»), «اتسجّلت خلاص», «مش حجز», «رجّعها جديدة»,
 *     ← back to the list, ✕ closes.
 * No automatic booking yet (the parser comes with the real samples). Reads vezeeta_sms_list, marks with vezeeta_sms_mark
 * (reception / customer service / GM / super admin; checked in the database). Refreshes every 60 s while the page is open. */
(function (w, d) {
  "use strict";
  var ST = { new: "جديد", done: "اتسجّلت", ignored: "مش حجز" };
  /* «فيزيتا + اكشف + كلينيدو» (mig 20261206450000): the same phone app, one rule per platform (…?src=) */
  var SRC = { vezeeta: "فيزيتا", akshef: "اكشف", clinidu: "كلينيدو" };
  function srcOf(r) { return SRC[r && r.source] || SRC.vezeeta; }
  function kindOf(r) { return (r && (r.kind || (r.parsed && r.parsed.kind))) || ""; }
  function isChange(r) { var k = kindOf(r); return k === "change" || k === "cancel"; }
  function newTitle() {
    var by = {}, ch = 0, cn = 0; rows().filter(function (r) { return r.status === "new"; }).forEach(function (r) { if (kindOf(r) === "change") { ch++; return; } if (kindOf(r) === "cancel") { cn++; return; } var k = srcOf(r); by[k] = (by[k] || 0) + 1; });
    var ks = Object.keys(by);
    /* «تغيير ميعاد» / «إلغاء» (mig 20261206500000 §6): done by themselves when sure; what is left here needs reception — counted apart */
    var chT = [ch ? "تغيير ميعاد" + (ch > 1 ? " " + ch : "") : "", cn ? "إلغاء" + (cn > 1 ? " " + cn : "") : ""].filter(Boolean).join(" · ");
    if (!ks.length) return chT + " — راجعه";
    var bk = ks.length === 1 ? "حجز جديد من " + ks[0] : "حجز جديد (" + ks.map(function (k) { return k + " " + by[k]; }).join(" · ") + ")";
    return bk + (chT ? " · " + chT : "") + " — راجعه";
  }
  var state = { ws: null, rows: null, error: "", open: false, status: "all", q: "", detail: null, ctx: null, timer: null };
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function when(iso) { try { return new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", day: "numeric", month: "long", hour: "numeric", minute: "2-digit" }).format(new Date(iso)); } catch (e) { return String(iso || ""); } }
  function norm(s) { return String(s || "").toLowerCase().replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").replace(/[ً-ْ]/g, "").replace(/[٠-٩]/g, function (c) { return String(c.charCodeAt(0) - 0x660); }); }
  function css() {
    if (d.getElementById("vz-sms-css")) return;
    var s = d.createElement("style"); s.id = "vz-sms-css";
    s.textContent = ".vz-card{margin:0 0 14px;padding:12px 14px;border-radius:18px;background:#fff;border:1px solid #E3E8F2;display:flex;align-items:center;gap:12px;flex-wrap:wrap}" +
      ".vz-card.is-new{border-color:#F8D3C2;background:#FFF8F4}.vz-card b{font-size:15px}.vz-card .vz-n{min-width:28px;height:28px;padding:0 7px;border-radius:999px;background:#F15A22;color:#fff;font-weight:700;display:inline-flex;align-items:center;justify-content:center}" +
      ".vz-card .vz-sp{flex:1}.vz-card small{color:#5B6676}" +
      ".vz-back{position:fixed;inset:0;z-index:1000;background:rgba(22,33,46,.45);display:grid;place-items:center;padding:16px}" +
      ".vz-pop{background:#fff;border-radius:20px;width:min(560px,100%);max-height:86vh;overflow:auto;box-shadow:0 20px 50px rgba(22,33,46,.25)}" +
      ".vz-pop>header{display:flex;align-items:center;gap:8px;padding:14px 16px;border-bottom:1px solid #ECEEF1;position:sticky;top:0;background:#fff}.vz-pop h3{margin:0;font-size:17px;flex:1}" +
      ".vz-x,.vz-bk{border:0;background:#F1F2F4;border-radius:10px;width:34px;height:34px;font-size:16px;cursor:pointer}" +
      ".vz-body{padding:12px 16px;display:grid;gap:10px}.vz-q{border:1px solid #D5DEEE;border-radius:10px;padding:8px 10px;font:inherit}" +
      ".vz-chips{display:flex;gap:6px;flex-wrap:wrap}.vz-chip{border:1px solid #D5DEEE;background:#fff;border-radius:999px;padding:3px 12px;font:inherit;font-size:13px;cursor:pointer}.vz-chip.on{background:#16212E;color:#fff;border-color:#16212E}" +
      ".vz-item{display:grid;gap:2px;text-align:start;border:1px solid #ECEEF1;border-radius:12px;padding:10px 12px;background:#fff;font:inherit;color:inherit;cursor:pointer}.vz-item.new{border-color:#F8D3C2}" +
      ".vz-item small{color:#5B6676}.vz-src{font-size:11.5px;font-weight:700;color:#F15A22;background:#FFF4EE;border-radius:999px;padding:1px 9px;white-space:nowrap}.vz-top{display:flex;gap:8px;align-items:center}.vz-ms{justify-self:start;font-size:12px;font-weight:700;border-radius:999px;padding:1px 9px;background:#F1F2F4;color:#5B6676}.vz-ms-matched{background:#E6F7F8;color:#00808A}.vz-ms-unmatched,.vz-ms-ambiguous{background:#FFF4EE;color:#C2410C}.vz-parsed{margin:0;display:flex;flex-wrap:wrap;gap:6px;align-items:center}.vz-top b{flex:1}" +
      ".vz-badge{border-radius:999px;padding:1px 9px;font-size:12px;white-space:nowrap}.vz-new{background:#F15A22;color:#fff}.vz-done{background:#E6F7F8;color:#00808A}.vz-ignored{background:#F1F2F4;color:#5B6676}" +
      ".vz-sms{white-space:pre-wrap;border-radius:12px;background:#F7F8F9;padding:12px;line-height:1.9;font-size:14.5px}" +
      ".vz-acts{display:flex;gap:8px;flex-wrap:wrap}.vz-acts .btn{flex:1;min-width:140px}.vz-err{margin:0;padding:6px 10px;border-radius:8px;background:#FDEDEA;color:#D0402A;font-size:13px}.vz-empty{color:#5B6676;margin:0}";
    d.head.appendChild(s);
  }
  function load() {
    var c = client(); if (!c || !state.ws) return Promise.resolve();
    /* «مطابقة رسايل الحجز مع ماسا» (mig 20261206500000): re-read / re-match / age the waiting ones first; any error → just list */
    return Promise.resolve(c.rpc("booking_sms_sweep", { p_workspace: state.ws })).catch(function () {}).then(function () {
      return c.rpc("vezeeta_sms_list", { p_workspace: state.ws, p_status: null, p_limit: 300 });
    }).then(function (r) {
      if (r && r.error) { state.error = "مش قادر أجيب رسايل الحجز دلوقتي."; state.rows = state.rows || []; } else { state.error = ""; state.rows = (r && r.data) || []; }
    }, function () { state.error = "مش قادر أجيب رسايل الحجز دلوقتي."; state.rows = state.rows || []; });
  }
  function mark(id, status) {
    var c = client(); if (!c) return Promise.resolve(false);
    return Promise.resolve(c.rpc("vezeeta_sms_mark", { p_workspace: state.ws, p_id: id, p_status: status, p_note: null })).then(function (r) {
      if (r && r.error) return false;
      (state.rows || []).forEach(function (x) { if (x.id === id) x.status = status; }); return true;
    }, function () { return false; });
  }
  function rows() { return state.rows || []; }
  function count(st) { return rows().filter(function (r) { return st === "all" || r.status === st; }).length; }
  var MS = { matched: "موجود في ماسا ✓", pending: "بيدوّر في ماسا…", unmatched: "مش لاقيه في ماسا — راجعه", ambiguous: "أكتر من حجز ممكن — اختار", unread: "مش مقروءة" };
  function msChip(r) {
    if (!r || !r.match_state || !MS[r.match_state]) return "";
    var t = isChange(r) && r.match_note ? r.match_note : MS[r.match_state], cls = isChange(r) && r.status === "new" && r.match_state === "matched" ? "unmatched" : r.match_state;
    return '<span class="vz-ms vz-ms-' + esc(cls) + '" data-vz-ms="' + esc(r.match_state) + '">' + esc(t) + "</span>";
  }
  function dayTxt(day) { return day ? new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "UTC", weekday: "long", day: "numeric", month: "long" }).format(new Date(day + "T12:00:00Z")) : ""; }
  function docTxt(p) { return p && p.doctor ? "د. " + String(p.doctor).replace(/^(د\.\s*|د\s+|دكتور[ةه]?\s+)/, "") : ""; }
  function hm12(t) { if (!t) return ""; var a = t.split(":"), h = +a[0]; return (h % 12 || 12) + ":" + a[1] + (h < 12 ? " ص" : " م"); }
  function summary(r) {
    var p = r && r.parsed; if (!p) return "";
    if (p.kind === "change") return [p.patient_name, docTxt(p), "من " + dayTxt(p.old_day) + " ← إلى " + dayTxt(p.new_day)].filter(Boolean).join(" · ");
    if (p.kind === "cancel") return [p.patient_name, docTxt(p), "إلغاء " + dayTxt(p.day)].filter(Boolean).join(" · ");
    if (p.kind !== "booking") return "";
    return [p.patient_name, docTxt(p), [dayTxt(p.day), hm12(p.time_from) + (p.time_to ? " – " + hm12(p.time_to) : "")].filter(Boolean).join(" ")].filter(Boolean).join(" · ");
  }
  function first(r) { var sm = summary(r); if (sm) return sm; var t = String(r.body || "").replace(/\s+/g, " "); return t.length > 90 ? t.slice(0, 90) + "…" : t; }
  function pop(title, body, back) {
    return '<div class="vz-back" data-vz-backdrop><div class="vz-pop" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><header>' +
      (back ? '<button type="button" class="vz-bk" data-vz-back aria-label="رجوع">→</button>' : "") + "<h3>" + esc(title) + '</h3><button type="button" class="vz-x" data-vz-close aria-label="إغلاق">✕</button></header><div class="vz-body">' +
      (state.error ? '<p class="vz-err">' + esc(state.error) + "</p>" : "") + body + "</div></div></div>";
  }
  function listHtml() {
    var q = norm(state.q.trim());
    var shown = rows().filter(function (r) { return (state.status === "all" || r.status === state.status) && (!q || norm(r.body + " " + r.sender + " " + srcOf(r)).indexOf(q) !== -1); });
    var chips = [["all", "الكل"], ["new", "جديد"], ["done", "اتسجّلت"], ["ignored", "مش حجز"]].map(function (c) {
      return '<button type="button" class="vz-chip' + (state.status === c[0] ? " on" : "") + '" data-vz-status="' + c[0] + '">' + c[1] + " " + count(c[0]) + "</button>";
    }).join("");
    var items = shown.map(function (r) {
      return '<button type="button" class="vz-item ' + esc(r.status) + '" data-vz-id="' + esc(r.id) + '"><span class="vz-top"><span class="vz-src">' + esc(srcOf(r)) + '</span><b>' + esc(when(r.received_at)) + '</b><span class="vz-badge vz-' + esc(r.status) + '">' + esc(ST[r.status] || r.status) + "</span></span><small>" + esc(first(r)) + "</small>" + msChip(r) + "</button>";
    }).join("") || '<p class="vz-empty">مفيش رسايل بالشكل ده.</p>';
    return pop("رسايل الحجز", '<input type="search" class="vz-q" data-vz-q placeholder="ابحث في الرسايل (اسم، دكتور، ميعاد…)" aria-label="بحث في رسايل الحجز" value="' + esc(state.q) + '"><div class="vz-chips">' + chips + "</div>" + items, false);
  }
  function detailHtml() {
    var r = rows().filter(function (x) { return x.id === state.detail; })[0]; if (!r) return "";
    var acts = r.status === "new" && isChange(r)
      ? '<button type="button" class="btn" data-vz-set="done">' + (kindOf(r) === "cancel" ? "لغيت الحجز خلاص" : "حدّثت الحجز خلاص") + '</button><button type="button" class="btn" data-vz-set="ignored">مش محتاجة</button>'
      : r.status === "new"
      ? (state.ctx && typeof state.ctx.book === "function" ? '<button type="button" class="btn btn-primary" data-vz-book>احجز في الداشبورد</button>' : "") +
        '<button type="button" class="btn" data-vz-set="done">اتسجّلت خلاص</button><button type="button" class="btn" data-vz-set="ignored">مش حجز</button>'
      : '<button type="button" class="btn" data-vz-set="new">رجّعها جديدة</button>';
    if (r.appointment_id && w.SSMPDReception && typeof w.SSMPDReception.openAppointment === "function") acts = '<button type="button" class="btn btn-primary" data-vz-appt>افتح الحجز في ماسا</button>' + acts;
    var sm = summary(r), info = (msChip(r) || sm) ? '<p class="vz-parsed" data-vz-parsed>' + msChip(r) + (sm ? " <b>" + esc(sm) + "</b>" : "") + (r.parsed && r.parsed.phone ? ' <span dir="ltr">' + esc(r.parsed.phone) + "</span>" : "") + "</p>" : "";
    return pop("رسالة " + srcOf(r), '<p><span class="vz-badge vz-' + esc(r.status) + '">' + esc(ST[r.status] || r.status) + "</span> <small>وصلت " + esc(when(r.received_at)) + " · من " + esc(r.sender) +
      (r.reviewed_by_name ? " · راجعها " + esc(r.reviewed_by_name) : "") + '</small></p>' + info + '<div class="vz-sms" data-vz-sms>' + esc(r.body) + '</div><div class="vz-acts">' + acts + "</div>", true);
  }
  function paint(box) {
    css();
    var n = state.rows ? count("new") : 0;
    box.innerHTML = '<section class="vz-card' + (n ? " is-new" : "") + '" aria-label="رسايل الحجز">' +
      (n ? '<span class="vz-n">' + n + "</span><b>" + esc(newTitle()) + "</b><span class=\"vz-sp\"></span><button type=\"button\" class=\"btn btn-primary\" data-vz-open>راجع</button>"
         : "<b>رسايل الحجز (فيزيتا · اكشف · كلينيدو)</b><small>" + (state.rows ? "مفيش جديد" : "بيحمّل…") + '</small><span class="vz-sp"></span><button type="button" class="btn" data-vz-open>عرض الكل</button>') +
      "</section>" + (state.detail ? detailHtml() : state.open ? listHtml() : "");
    wire(box);
  }
  function shut(box) { state.open = false; state.detail = null; state.q = ""; state.status = "all"; paint(box); }
  function back(box) { if (state.detail) { state.detail = null; paint(box); } else shut(box); }
  function wire(box) {
    var q = function (s) { return box.querySelector(s); }, all = function (s) { return box.querySelectorAll(s); };
    q("[data-vz-open]").onclick = function () { state.open = true; state.detail = null; state.status = count("new") ? "new" : "all"; paint(box); refresh(box); };
    var x = q("[data-vz-close]"); if (x) x.onclick = function () { shut(box); };
    var bk = q("[data-vz-back]"); if (bk) bk.onclick = function () { back(box); };
    var bd = q("[data-vz-backdrop]"); if (bd) bd.onclick = function (e) { if (e.target === bd) shut(box); };
    all("[data-vz-status]").forEach(function (b) { b.onclick = function () { state.status = b.getAttribute("data-vz-status"); paint(box); }; });
    var s = q("[data-vz-q]"); if (s) s.oninput = function () { state.q = s.value; var pos = s.selectionStart; paint(box); var n = q("[data-vz-q]"); if (n) { n.focus(); try { n.setSelectionRange(pos, pos); } catch (e) { /* old browsers */ } } };
    all("[data-vz-id]").forEach(function (b) { b.onclick = function () { state.detail = b.getAttribute("data-vz-id"); paint(box); }; });
    all("[data-vz-set]").forEach(function (b) { b.onclick = function () { b.disabled = true; mark(state.detail, b.getAttribute("data-vz-set")).then(function (ok) { state.error = ok ? "" : "ما قدرتش أغيّر الحالة. جرّب تاني."; paint(box); }); }; });
    var ap = q("[data-vz-appt]"); if (ap) ap.onclick = function () { var r = rows().filter(function (x) { return x.id === state.detail; })[0]; shut(box); if (r) Promise.resolve(w.SSMPDReception.openAppointment(r.appointment_id, r.parsed && (kindOf(r) === "change" && r.status === "done" ? r.parsed.new_day : r.parsed.day))).catch(function () {}); };
    var bo = q("[data-vz-book]"); if (bo) bo.onclick = function () { var ctx = state.ctx; shut(box); try { ctx.book(); } catch (e) { /* booking window unavailable */ } };
  }
  function refresh(box) { return load().then(function () { if (box.isConnected) paint(box); }); }
  function mayView() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, R = w.SSMPDRoles; return !!(a && R && R.hasAnyRole && R.hasAnyRole(a, ["reception", "customer_service", "general_manager", "super_admin"])); }
  d.addEventListener("keydown", function (e) { if (e.key !== "Escape") return; var box = d.getElementById("vezeeta-sms-rx"); if (!box || !(state.open || state.detail)) return; back(box); });
  /* called by reception-workspace.js after every draw (same hook as «طلبات الموقع») */
  function decorate(ctx) {
    if (!ctx || !ctx.data || !ctx.data.workspace || ctx.data.workspace.mode !== "live" || !mayView()) return;
    var shell = d.querySelector(".rx-shell") || (ctx.host && ctx.host.parentNode); if (!shell) return;
    var box = d.getElementById("vezeeta-sms-rx"), created = !box, fresh = state.ws !== ctx.workspace || !state.rows;
    if (!box) {
      box = d.createElement("div"); box.id = "vezeeta-sms-rx";
      var after = shell.querySelector(".rx-header");
      if (after && after.parentNode === shell) after.insertAdjacentElement("afterend", box); else shell.insertBefore(box, shell.firstChild);
    }
    state.ws = ctx.workspace; state.ctx = ctx;
    if (fresh) { paint(box); refresh(box); } else if (created) paint(box);
    if (!state.timer) state.timer = w.setInterval(function () { var b = d.getElementById("vezeeta-sms-rx"); if (b && d.visibilityState !== "hidden" && !state.open && !state.detail) refresh(b); }, 60000);
  }
  w.SSMPDVezeetaSms = { decorate: decorate, state: state, refresh: refresh };
})(window, document);
