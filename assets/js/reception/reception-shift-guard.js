/* «وردية الخزينة — قفل بعد ساعة» (owner 2026-11-23 «طبقه» + «كل حاجة»; mockup docs/ui-references/mockups/reception-shift-guard.*).
 * Server (20261123020000) is the source of truth: a reception / customer-service account whose HR shift started more than an hour ago
 * with no open cash shift (or with a shift left open from an earlier day) cannot book, register arrival, collect or request services.
 * This layer mirrors it:
 *   - a lock card on top of «الاستقبال والخدمات» and «تشغيل اليوم» with «افتح وردية» (or «سلّم الوردية» for a stale shift);
 *   - the same desk actions are stopped before they reach the server (and a server refusal refreshes the card);
 *   - managers (super admin / general manager / financial manager) see «ورديات محتاجة متابعة» on «تشغيل اليوم».
 *   - «اطلب تسليم الوردية» (owner 2026-12-12, mig 20261212700000): on a stale / after-end row the manager sends the employee a handover
 *     ask (15 minutes before «فكّره تاني»); the employee gets it in the 🔔 bell and as the orange card «مطلوب منك تسلّم ورديتك» with
 *     «سلّم الوردية» (the existing «تسليم» window). The card stays until the shift is closed; it never stops the employee's work.
 * Nothing is opened, closed or handed over without the employee's own click. */
(function (w, d) {
  "use strict";
  if (w.__SSMPDShiftGuard) return; w.__SSMPDShiftGuard = true;
  var DESK = ["book", "walk_in", "overbook", "agent_booking_register", "booking_discount", "order_discount", "set_payer", "order_payer", "arrive", "collect", "collect_multi", "collect_split",
    "credit_apply", "package_sell", "installment_bill", "order_add", "execute"];
  var JOURNEY = ["arrive", "request_service"];
  var LOCK_RE = /افتح وردية الخزينة الأول|ورديتك من يوم قبل كده لسه مفتوحة/;
  var st = { me: "", data: null, watch: null, busy: false, last: 0, seen: {}, lastAsk: "" };
  var ASK_GAP = 15 * 60000;
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function roles(a) { return !a ? [] : (w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]); }
  function has(a, r) { return roles(a).indexOf(r) >= 0; }
  function desk(a) { return a && has(a, "reception") && !has(a, "super_admin") && !has(a, "general_manager"); }
  function manager(a) { return a && (has(a, "super_admin") || has(a, "general_manager") || has(a, "financial_manager")); }
  function esc(v) { return String(v == null ? "" : v).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function time(v) { return v ? new Date(v).toLocaleTimeString("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", hour: "2-digit", minute: "2-digit" }) : ""; }
  function day(v) { return v ? new Date(v).toLocaleDateString("en-GB", { timeZone: "Africa/Cairo", day: "2-digit", month: "2-digit" }) : ""; }
  function money(v){return window.SSMPDMoney.format(v);}
  function locked() { return !!(st.data && st.data.locked); }
  function css() {
    if (d.getElementById("rsg-style")) return;
    var s = d.createElement("style"); s.id = "rsg-style";
    s.textContent = ".rsg-lock{border-radius:14px;padding:14px;background:#FFF1EC;border:1px solid #F3C7BF;display:grid;gap:8px;margin:0 0 12px}" +
      ".rsg-lock h4{margin:0;color:#B4471A;font-size:16px}.rsg-lock p{margin:0;font-size:13px;line-height:1.8;color:#5A2A12}" +
      ".rsg-row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}.rsg-row .btn{min-height:40px}" +
      ".rsg-dim{opacity:.55;border:1px dashed #E7B9AE;border-radius:12px;padding:8px 10px;font-size:13px;color:#5b6577}" +
      ".rsg-sub{font-size:12px!important;color:#5b6577!important}" +
      ".rsg-watch{border:1px solid #D5DEEE;border-radius:14px;background:#fff;padding:12px 14px;display:grid;gap:8px;margin:0 0 12px}" +
      ".rsg-watch h3{margin:0;font-size:15px;color:#0F369D}.rsg-al{border:1px solid #E3E8F2;border-radius:12px;padding:10px 12px;display:grid;gap:4px}" +
      ".rsg-al.r{border-color:#F3C7BF;background:#FFFBFA}.rsg-al b{font-size:14px}.rsg-al span{font-size:12px;color:#5b6577;line-height:1.7}" +
      ".rsg-chip{display:inline-block;padding:2px 10px;border-radius:99px;font-size:11px;font-weight:700;background:#FBE9E6;color:#D0402A;margin-inline-start:6px}" +
      ".rsg-chip.a{background:#FFF6E5;color:#8A5A00}" +
      ".rsg-al .rsg-ask-btn{min-height:44px;justify-self:start;margin-top:4px;background:#0F369D;border-color:#0F369D;color:#fff}.rsg-al .rsg-ask-btn[disabled]{background:#E3E8F2;border-color:#E3E8F2;color:#5b6577}" +
      ".rsg-asked{border-radius:10px;background:#E8F8F9;border:1px solid #B5E6EA;color:#0B5E66;font-size:12px;padding:6px 10px;line-height:1.7}" +
      ".rsg-ask{border-radius:14px;padding:14px;background:#FEF1EA;border:2px solid #F15A22;display:grid;gap:8px;margin:0 0 12px}" +
      ".rsg-ask h4{margin:0;color:#B4471A;font-size:16px}.rsg-ask p{margin:0;font-size:13px;line-height:1.8;color:#5A2A12}.rsg-ask .btn{min-height:44px}" +
      ".rsg-mb{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100002;padding:16px}" +
      ".rsg-m{background:#fff;border-radius:16px;max-width:440px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden}" +
      ".rsg-mh{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700;color:#fff;background:#F15A22}" +
      ".rsg-mx{background:rgba(255,255,255,.2);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}" +
      ".rsg-mbody{padding:16px;display:grid;gap:10px;font-size:14px;line-height:1.8;color:#16212E}.rsg-mbody .rsg-row .btn{flex:1;min-height:44px}";
    d.head.appendChild(s);
  }
  function lockHtml(g) {
    if (g.reason === "stale") {
      var y = new Date(Date.now() - 864e5), yesterday = day(y.toISOString()) === day(g.opened_at);
      return '<section class="rsg-lock" data-rsg-lock="stale" role="alert"><h4>' + (yesterday ? "ورديتك من امبارح لسه مفتوحة" : "ورديتك من يوم قبل كده لسه مفتوحة") + "</h4>" +
        "<p>وردية «" + esc(g.register || "الخزينة") + "» اتفتحت يوم " + esc(day(g.opened_at)) + " الساعة " + esc(time(g.opened_at)) + " وفيها " + money(g.expected) +
        " كاش. اقفلها وسلّم فلوسها للخزينة الرئيسية أو لزميل، وبعدها على طول تقدر تفتح وردية النهارده.</p><div class=\"rsg-row\">" +
        (w.SSMPDPeerHandover ? '<button type="button" class="btn btn-primary" data-rsg-handover>اقفل الوردية القديمة (سلّم الفلوس)</button>' : "") +
        '<button type="button" class="btn" data-rsg-shifts>روح للورديات</button></div>' +
        '<div class="rsg-dim">حجز موعد · تسجيل وصول · تحصيل · طلب خدمة</div></section>';
    }
    return '<section class="rsg-lock" data-rsg-lock="need_open" role="alert"><h4>افتح وردية الخزينة الأول</h4>' +
      "<p>" + (g.exp_start ? "ورديتك بدأت الساعة " + esc(time(g.exp_start)) + " وعدّى" : "عدّى") +
      " أكتر من ساعة من غير وردية خزينة مفتوحة. الحجز والتحصيل وتسجيل الوصول وطلب الخدمات واقفين لحد ما تفتح ورديتك. المدير بيشوف ده.</p>" +
      '<div class="rsg-row"><button type="button" class="btn btn-primary" data-rsg-open>افتح وردية</button></div>' +
      '<div class="rsg-dim">حجز موعد · تسجيل وصول · تحصيل · طلب خدمة</div>' +
      '<p class="rsg-sub">اللي مفتوح: المواعيد والمرضى للقراية، ورسايل المرضى. أول ما الوردية تتفتح كل حاجة بترجع على طول.</p></section>';
  }
  function watchHtml(list) {
    if (!list || !list.length) return "";
    return '<section class="rsg-watch" data-rsg-watch><h3>ورديات محتاجة متابعة</h3>' + list.map(function (x) {
      if (x.kind === "missing") return '<div class="rsg-al r"><b>' + esc(x.name) + '<span class="rsg-chip">مفتحتش وردية</span></b><span>ورديتها في الموارد البشرية بدأت ' +
        esc(time(x.exp_start)) + (x.first_in ? " — بصمت " + esc(time(x.first_in)) : "") + " — مفيش وردية خزينة لحد دلوقتي. شغلها في الاستقبال واقف.</span></div>";
      if (x.kind === "stale") return '<div class="rsg-al r"><b>' + esc(x.name) + '<span class="rsg-chip">وردية مفتوحة من يوم قبل كده</span></b><span>اتفتحت ' +
        esc(day(x.opened_at)) + " الساعة " + esc(time(x.opened_at)) + " — المتوقع في الدرج: " + money(x.expected) + " — اطلب منه يسلّم.</span>" + askRow(x) + "</div>";
      return '<div class="rsg-al"><b>' + esc(x.name) + '<span class="rsg-chip a">وردية مفتوحة بعد نهاية الشيفت</span></b><span>الشيفت خلص ' + esc(time(x.exp_end)) +
        " والدرج لسه مفتوح — المتوقع " + money(x.expected) + " — اطلب منه يسلّم.</span>" + askRow(x) + "</div>";
    }).join("") + "</section>";
  }
  /* «اطلب تسليم الوردية» on a stale / after-end row: what was sent + the button (again after 15 minutes) */
  function askRow(x) {
    if (!x || !x.admin_id) return "";
    var k = x.ask, wait = k && k.asked_at && Date.now() - new Date(k.asked_at).getTime() < ASK_GAP;
    return (k && k.asked_at ? '<div class="rsg-asked" data-rsg-asked>طلب التسليم اتبعت ' + esc(time(k.asked_at)) +
        (k.seen_at ? " · اتشاف " + esc(time(k.seen_at)) + " · لسه ما اتسلّمش" : " · لسه ما اتشافش") + "</div>" : "") +
      '<button type="button" class="btn btn-primary rsg-ask-btn" data-rsg-ask-btn="' + esc(x.admin_id) + '" data-rsg-ask-name="' + esc(x.name) + '"' + (wait ? " disabled" : "") + ">" +
      (k && k.asked_at ? (wait ? "فكّره تاني (بعد 15 دقيقة)" : "فكّره تاني") : "اطلب تسليم الوردية") + "</button>";
  }
  /* the employee's card: someone asked for the handover of the still-open shift */
  function askHtml(k) {
    return '<section class="rsg-ask" data-rsg-ask-card="' + esc(k.id) + '" role="status"><h4>مطلوب منك تسلّم ورديتك</h4>' +
      "<p><b>" + esc(k.by || "المدير") + "</b> طلب تسليم وردية «" + esc(k.register || "الخزينة") + "» الساعة " + esc(time(k.asked_at)) +
      ". المتوقع في الدرج <b>" + money(k.expected) + " ج.م</b>. اقفل الوردية وسلّم فلوسها للخزينة الرئيسية أو لزميل.</p>" +
      '<div class="rsg-row"><button type="button" class="btn btn-primary" data-rsg-ask-go>سلّم الوردية</button></div>' +
      '<p class="rsg-sub">الكارت بيفضل ظاهر لحد ما الوردية تتقفل. الطلب نفسه مش بيوقف شغلك.</p></section>';
  }
  function hosts() {
    var out = [];
    Array.prototype.forEach.call(d.querySelectorAll(".rx-shell"), function (s) { out.push([s, s.querySelector(".rx-header")]); });
    Array.prototype.forEach.call(d.querySelectorAll("[data-journey-root]"), function (r) { if (r.dataset.journeyMode !== "trial") out.push([r, r.querySelector(".journey-top")]); });
    return out;
  }
  function place(attr, html) {
    hosts().forEach(function (h) {
      var host = h[0], old = host.querySelector(":scope > [" + attr + "]");
      if (!html) { if (old) old.remove(); return; }
      if (old && old.__rsg === html) return;
      var t = d.createElement("div"); t.innerHTML = html; var el = t.firstChild; el.__rsg = html;
      if (old) old.replaceWith(el); else if (h[1] && h[1].parentNode === host) host.insertBefore(el, h[1].nextSibling); else host.insertBefore(el, host.firstChild);
    });
  }
  function paint() {
    css();
    place("data-rsg-lock", locked() ? lockHtml(st.data) : "");
    var a = admin(), k = desk(a) && st.data && st.data.ask && st.data.ask.id ? st.data.ask : null;
    place("data-rsg-ask-card", k ? askHtml(k) : "");
    if (k && !k.seen_at && !st.seen[k.id] && hosts().length) { st.seen[k.id] = 1; markSeen(k.id); }
    place("data-rsg-watch", manager(a) && st.watch ? watchHtml(st.watch) : "");
  }
  /* Live desks open their cash shift from «خزينة الاستقبال والحجوزات» → «فتح وردية استقبال» (clinic_booking_shift 'open', verified on live
     for a reception user 2026-11-23). The reception command 'shift_open' is refused in live mode, so it is never used here. */
  function toast(m, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? "error" : "success"); }
  function goCash(then) {
    var nav = d.querySelector('[data-goto="booking_cash"]');
    if (!nav) { toast("افتح «خزينة الاستقبال والحجوزات» ← «فتح وردية استقبال»", true); return; }
    nav.click(); if (!then) return;
    var n = 0; (function next() { var b = d.querySelector('[data-fin-action="' + then + '"]'); if (b) { b.click(); return; } if (++n < 60) setTimeout(next, 150); else toast("افتح «فتح وردية استقبال» من «خزينة الاستقبال والحجوزات»", true); })();
  }
  function bell() { if (w.SSMPDPersonalHome && w.SSMPDPersonalHome.refreshNotifications) { try { w.SSMPDPersonalHome.refreshNotifications(true); } catch (e) {} } }
  function rpcData(name, args) {
    var c = client(); if (!c) return Promise.reject(new Error("تعذر الاتصال"));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw r.error; return r && r.data; });
  }
  /* the card was shown on the employee's screen: «اتشاف» for the manager + read in the bell */
  function markSeen(id) { return rpcData("clinic_reception_handover_ask_open", { p_id: id }).then(function () { bell(); }).catch(function () { st.seen[id] = 0; }); }
  function handover() {
    if (w.SSMPDPeerHandover && w.SSMPDPeerHandover.openChoice) return w.SSMPDPeerHandover.openChoice();
    if (w.SSMPDPeerHandover) return w.SSMPDPeerHandover.openSend();
    goShifts();
  }
  function askFor(btn) {
    var id = btn.getAttribute("data-rsg-ask-btn"), name = btn.getAttribute("data-rsg-ask-name") || "الموظف";
    if (btn.disabled) return; btn.disabled = true;
    rpcData("clinic_reception_handover_ask", { p_admin: id }).then(function (r) {
      toast("اتبعت لـ" + name + " طلب تسليم الوردية");
      var me = admin();
      (st.watch || []).forEach(function (x) { if (x.admin_id === id) x.ask = { id: r && r.id, asked_at: (r && r.asked_at) || new Date().toISOString(), seen_at: null, by: me && me.name }; });
      paint();
    }).catch(function (e) { btn.disabled = false; toast((e && e.message) || "تعذر إرسال الطلب", true); load(true); });
  }
  /* the bell notice «طلب تسليم الوردية من …» (app.js openHomeTarget 'ho_ask') */
  function modal(n) {
    css();
    var back = d.createElement("div"); back.className = "rsg-mb"; back.setAttribute("data-rsg-ask-modal", n.id || "");
    back.innerHTML = '<div class="rsg-m" role="dialog" aria-modal="true" aria-labelledby="rsg-mt"><div class="rsg-mh"><span id="rsg-mt">' +
      (n.open ? "مطلوب منك تسلّم ورديتك" : "طلب تسليم الوردية") + '</span><button type="button" class="rsg-mx" data-rsg-mx aria-label="قفل">✕</button></div><div class="rsg-mbody">' +
      (n.open ? "<p><b>" + esc(n.by || "المدير") + "</b> طلب تسليم وردية «" + esc(n.register || "الخزينة") + "» الساعة " + esc(time(n.asked_at)) +
        ". المتوقع في الدرج <b>" + money(n.expected) + " ج.م</b>. اقفل الوردية وسلّم فلوسها للخزينة الرئيسية أو لزميل.</p>" +
        '<div class="rsg-row"><button type="button" class="btn btn-primary" data-rsg-mgo>سلّم الوردية</button><button type="button" class="btn" data-rsg-mok>بعدين</button></div>'
        : "<p>الوردية دي اتقفلت خلاص، ومفيش حاجة مطلوبة منك.</p>" + '<div class="rsg-row"><button type="button" class="btn" data-rsg-mok>تمام</button></div>') +
      "</div></div>";
    d.body.appendChild(back);
    function close() { d.removeEventListener("keydown", key, true); back.remove(); }
    function key(e) { if (e.key === "Escape") { e.stopPropagation(); close(); } }
    d.addEventListener("keydown", key, true);
    back.querySelector("[data-rsg-mx]").onclick = close;
    back.querySelector("[data-rsg-mok]").onclick = close;
    var go = back.querySelector("[data-rsg-mgo]"); if (go) go.onclick = function () { close(); handover(); };
    back.addEventListener("click", function (e) { if (e.target === back) close(); });
    (go || back.querySelector("[data-rsg-mok]")).focus();
    return back;
  }
  function openAsk(id) {
    if (!/^[0-9a-f-]{36}$/i.test(String(id || ""))) return Promise.resolve(null);
    return rpcData("clinic_reception_handover_ask_open", { p_id: id }).then(function (n) { st.seen[id] = 1; bell(); return n ? modal(n) : null; })
      .catch(function (e) { toast((e && e.message) || "تعذر فتح الطلب", true); return null; });
  }
  function openShift() { goCash("booking-open"); }
  function goShifts() { goCash(null); }
  d.addEventListener("click", function (e) {
    var t = e.target.closest && e.target.closest("[data-rsg-open],[data-rsg-shifts],[data-rsg-handover],[data-rsg-ask-btn],[data-rsg-ask-go]"); if (!t) return;
    e.preventDefault();
    if (t.hasAttribute("data-rsg-ask-btn")) askFor(t);
    else if (t.hasAttribute("data-rsg-ask-go")) handover();
    else if (t.hasAttribute("data-rsg-open")) openShift();
    else if (t.hasAttribute("data-rsg-handover") && w.SSMPDPeerHandover) w.SSMPDPeerHandover.openSend();
    else goShifts();
  });
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function load(force) {
    var a = admin(), c = client(); if (!a || !c || st.busy) return Promise.resolve();
    if (!force && st.me === a.id && Date.now() - st.last < 60000) { paint(); return Promise.resolve(); }
    if (st.me !== a.id) { st.data = null; st.watch = null; }
    st.busy = true; st.last = Date.now(); st.me = a.id;
    var jobs = [];
    if (desk(a)) jobs.push(Promise.resolve(c.__rsgRpc ? c.__rsgRpc("clinic_reception_shift_guard") : c.rpc("clinic_reception_shift_guard")).then(function (r) {
      st.data = r && !r.error ? r.data : null;
      var k = st.data && st.data.ask && st.data.ask.id; if (k && k !== st.lastAsk) bell(); st.lastAsk = k || "";
    }));
    else st.data = null;
    if (manager(a)) jobs.push(Promise.resolve(c.rpc("clinic_reception_shift_watch")).then(function (r) { st.watch = r && !r.error && r.data && r.data.visible ? r.data.items : null; }));
    else st.watch = null;
    return Promise.all(jobs).catch(function () {}).then(function () { st.busy = false; paint(); });
  }
  function refusal() {
    var g = st.data || {}; var msg = g.reason === "stale" ? "ورديتك من يوم قبل كده لسه مفتوحة — سلّمها الأول وافتح وردية النهارده"
      : "افتح وردية الخزينة الأول — الحجز والتحصيل وتسجيل الوصول وطلب الخدمات واقفين لحد ما تفتح ورديتك";
    if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(msg, "error");
    return { data: null, error: { message: msg, hint: "shift_guard:" + (g.reason || "need_open") } };
  }
  /* simple shifts (owner 2026-12-23): the collect windows send shift_id "auto" ONLY while the switch is ON and the user has no open shift.
     The shift is opened (or found) first, then the same payment goes with its real id. Opening fails → the payment is not sent. If the
     payment is refused after that, the shift stays open and empty, and the retry uses it. */
  var AUTO = "auto", PAY = ["collect", "collect_multi", "collect_split"], ensuring = null;
  /* may a collect window offer "auto"? Live workspace, switch ON, and this wrapper is in place */
  function autoShift(ws) { var D = w.SSMPDReceptionDrawer, c = client(); return !!(ws && ws.mode === "live" && D && D.simpleEnabled && D.simpleEnabled() && c && c.__rsgWrapped); }
  function isAuto(x) { return !!x && x.shift_id === AUTO; }
  function drawerMoney(x) { return x.method === "cash" || x.method === "pos"; }   /* the server ties only these two to a shift */
  function wantsShift(p) { return isAuto(p) || !!(p && Array.isArray(p.parts) && p.parts.some(isAuto)); }
  function fillShift(p, id) {
    var one = function (x) { if (!isAuto(x)) return x; var y = Object.assign({}, x); if (drawerMoney(x)) y.shift_id = id; else delete y.shift_id; return y; };
    p = one(p); return Array.isArray(p.parts) ? Object.assign({}, p, { parts: p.parts.map(one) }) : p;
  }
  function ensureShift(orig) {
    if (ensuring) return ensuring;
    var done = function (v) { ensuring = null; return v; };
    return ensuring = new Promise(function (ok) { ok(orig("clinic_finance_shift_ensure", { p_token: w.crypto.randomUUID() })); }).then(done, function (e) { done(); throw e; });
  }
  function payWithShift(orig, name, args) {
    var p = args.p_payload, send = function (id) { return orig(name, Object.assign({}, args, { p_payload: fillShift(p, id) })); };
    if (![p].concat(p.parts || []).some(function (x) { return isAuto(x) && drawerMoney(x); })) return send(null);   /* wallet / bank / InstaPay: no drawer needed */
    return ensureShift(orig).then(function (r) {
      if (!r || r.error) return { data: null, error: (r && r.error) || { message: "ورديتك ما اتفتحتش، والدفعة ما اتسجلتش. جرّب تاني." } };
      var id = r.data && r.data.shift_id; if (!id) return { data: null, error: { message: "افتح ورديتك الأول، وبعدين سجّل الدفعة." } };
      if (r.data.opened) { load(true); var D = w.SSMPDReceptionDrawer; if (D && D.shiftOpened) D.shiftOpened(); }
      return send(id);
    });
  }
  /* mirror the server list: stop the desk actions before they are sent, and refresh the card when the server refuses one */
  function wrap() {
    var c = client(); if (!c || c.__rsgWrapped) return !!c;
    var orig = c.rpc.bind(c); c.__rsgWrapped = true; c.__rsgRpc = orig;
    c.rpc = function (name, args) {
      var act = args && args.p_action, guarded = (name === "clinic_reception_command" && DESK.indexOf(act) >= 0) || (name === "clinic_reception_journey_command" && JOURNEY.indexOf(act) >= 0);
      if (guarded && locked()) { paint(); return Promise.resolve(refusal()); }
      if (name === "clinic_reception_command" && PAY.indexOf(act) >= 0 && wantsShift(args.p_payload)) return payWithShift(orig, name, args);
      var res = orig(name, args);
      if (guarded) return Promise.resolve(res).then(function (r) { if (r && r.error && LOCK_RE.test(r.error.message || "")) load(true); return r; });
      if ((name === "clinic_reception_command" && /^shift_(open|close)$/.test(act || "")) || name === "clinic_booking_shift" || name === "clinic_finance_peer_handover" || name === "clinic_finance_treasury_command")
        return Promise.resolve(res).then(function (r) { load(true); return r; });
      return res;
    };
    return true;
  }
  var obs = null;
  function start() {
    if (!wrap()) { w.setTimeout(start, 400); return; }
    load(true);
    if (!obs && w.MutationObserver) { obs = new MutationObserver(function () { if (st.data || st.watch) paint(); }); obs.observe(d.body, { childList: true, subtree: true }); }
    w.setInterval(function () { load(false); }, 15000);
  }
  w.SSMPDShiftGuard = { refresh: function () { return load(true); }, state: function () { return st.data; }, openAsk: openAsk, autoShift: autoShift, _paint: paint };
  if (d.body) w.setTimeout(start, 0); else d.addEventListener("DOMContentLoaded", start, { once: true });
})(window, document);
