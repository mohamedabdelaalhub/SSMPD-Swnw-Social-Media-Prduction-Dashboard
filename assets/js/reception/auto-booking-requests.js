/* «طلبات الحجز الآلية» (owner 2026-11-17): one card at the top of الاستقبال والخدمات with 3 buttons,
 * واتساب / الموقع / بوابة المرضى. Each shows «محتاج إجراء» and today's total, and opens that channel's list.
 * Sources (read-only here; nothing is booked or sent from this card):
 *   واتساب  : clinic_reception_fallback list (source whatsapp, when Masa was down) + public.customer_bookings (channel whatsapp, mirror of Masa bookings)
 *   الموقع  : clinic_reception_fallback list (source website) + public.customer_bookings of the website form (2026-11-22):
 *             channel 'website', or channel 'other' with a wa_id starting «web:» (the ingest has no 'website' channel, the agent sends 'other')
 *   البوابة : patient-portal-booking edge op staff_list (the existing confirm/cancel screen is reused inside the panel)
 *   ماسنجر / إنستجرام (owner 2026-12-07): public.clinic_reception_social_links — the agent's bookings made inside the conversation
 *             (clear → booked by itself and on «تشغيل اليوم»; unclear → waits for reception), the conversation and Meta's 24-hour window.
 * Actions on fallback bookings stay in المواعيد ← الحجوزات الاحتياطية (button below jumps there). */
(function (w, d) {
  "use strict";
  var CH = [["whatsapp", "واتساب"], ["website", "الموقع"], ["portal", "بوابة المرضى"], ["social", "ماسنجر / إنستجرام"]];
  var SOC = { confirmed: "✓ اتأكد لوحده — على «تشغيل اليوم»", waiting_reception: "محتاج الاستقبال", received: "لسه بيوصل للاستقبال", cancelled: "ملغي" };
  var FB = { pending: "مستني يتسجل على ماسا", replayed: "اتسجل على ماسا", conflict: "⚠ ماسا رفض الميعاد", cancel_pending: "اتلغى — مستني ماسا", cancelled: "ملغي" };
  var CB = { confirmed: "متأكد على ماسا", rescheduled: "اتغيّر ميعاده", cancelled: "ملغي", arrived: "وصل", completed: "خلص", no_show: "محضرش" };
  var PAY = { insurance: "تأمين", membership: "عضوية", entity: "جهة متعاقدة", direct: "دفع مباشر" };
  var state = { ws: null, open: "", data: null, busy: false, payFilter: "all" };
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function today() { try { return new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date()); } catch (e) { return new Date().toISOString().slice(0, 10); } }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function fallback(ws) {
    var c = client(); if (!c || !ws) return Promise.resolve([]);
    return Promise.resolve(c.rpc("clinic_reception_fallback", { p_workspace: ws, p_action: "list", p_payload: {} }))
      .then(function (r) { return r && !r.error && r.data && r.data.bookings || []; }, function () { return []; });
  }
  function social(ws) {
    var c = client(); if (!c || !ws) return Promise.resolve([]);
    try {
      return Promise.resolve(c.rpc("clinic_reception_social_links", { p_workspace: ws, p_action: "list", p_payload: {} }))
        .then(function (r) { return r && !r.error && r.data && r.data.links || []; }, function () { return []; });
    } catch (e) { return Promise.resolve([]); }
  }
  // Which card a customer_bookings mirror row belongs to. The website form's rows come as channel 'other' + wa_id 'web:…'.
  function mirrorChannel(b) {
    var ch = b && b.channel || "whatsapp";
    if (ch === "website" || (ch === "other" && /^web:/.test(String(b.wa_id || "")))) return "website";
    return ch;
  }
  function mirrorOf(data, key) { return (data.mirror || []).filter(function (b) { return mirrorChannel(b) === key && b.status !== "cancelled"; }); }
  var MIRROR_COLS = "id,channel,wa_id,customer_name,phone,doctor_name,specialty_name,appointment_date,appointment_time,status,booking_reference", MIRROR_PAY = ",payment_mode,payer_entity_id,approval_no,approval_at", MIRROR_REQ = ",requested_discount";
  function mirrorQuery(c, cols) {
    return Promise.resolve(c.from("customer_bookings").select(cols).gte("appointment_date", today()).order("appointment_date", { ascending: true }).order("appointment_time", { ascending: true }).limit(200));
  }
  function mirror() {
    var c = client(); if (!c || typeof c.from !== "function") return Promise.resolve([]);
    // If the select with the payment columns is refused (schema cache not reloaded yet, older database), fall back to the plain columns so the bookings never disappear.
    // Same for «طالب فيزيتا شامل» (requested_discount, 20261204200000): full -> without it -> plain.
    var tiers = [MIRROR_COLS + MIRROR_PAY + MIRROR_REQ, MIRROR_COLS + MIRROR_PAY, MIRROR_COLS];
    function attempt(i) {
      var next = function () { return i + 1 < tiers.length ? attempt(i + 1) : []; };
      try {
        return mirrorQuery(c, tiers[i]).then(function (r) { return r && !r.error && Array.isArray(r.data) ? r.data : next(); }, next);
      } catch (e) { return Promise.resolve(next()); }
    }
    return attempt(0);
  }
  // Names of the contracting entities the patients chose on the site (read-only; if the table is not readable the badge just says the kind).
  function entities(rows) {
    var ids = (rows || []).map(function (b) { return b.payer_entity_id; }).filter(Boolean), c = client();
    if (!ids.length || !c || typeof c.from !== "function") return Promise.resolve({});
    try {
      return Promise.resolve(c.from("contracting_entities").select("id,name").in("id", ids.filter(function (x, i) { return ids.indexOf(x) === i; })))
        .then(function (r) { var m = {}; ((r && !r.error && r.data) || []).forEach(function (e) { m[e.id] = e.name; }); return m; }, function () { return {}; });
    } catch (e) { return Promise.resolve({}); }
  }
  function hm(iso) { try { return new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Cairo", hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(iso)); } catch (e) { return ""; } }
  function awaiting(b) { return b.payment_mode === "insurance" && !b.approval_no; }
  function payBadge(b) {
    if (!b.payment_mode) return "";
    if (b.payment_mode === "insurance") return '<span class="ab-pay ' + (b.approval_no ? "ok" : "wait") + '">' + (b.approval_no ? "تأمين · الموافقة وصلت" : "تأمين · مستنية موافقة") + '</span>';
    return '<span class="ab-pay">' + esc(PAY[b.payment_mode] || "") + '</span>';
  }
  // owner 2026-12-04: the patient asked on the website for «فيزيتا شامل» — reception asks for the Vezeeta SMS; nothing is applied by itself.
  function vzBadge(b) { return b && b.requested_discount === "vezeeta" ? ' <span class="ab-pay ab-vz" data-ab-vz>طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا</span>' : ""; }
  function payLine(b, entName) {
    if (!b.payment_mode || b.payment_mode === "direct") return "";
    var ent = entName || (state.data && state.data.entities || {})[b.payer_entity_id] || "";
    return '<br><small>' + esc(ent) + (b.approval_no ? ' · موافقة <b dir="ltr">' + esc(b.approval_no) + '</b>' + (b.approval_at ? " (وصلت " + esc(hm(b.approval_at)) + ")" : "") + ' <button type="button" class="btn ghost sm" data-ab-copy="' + esc(b.approval_no) + '">نسخ</button>' :
      b.payment_mode === "insurance" ? " · لسه ما بعتتش رقم الموافقة" : (b.payment_mode === "direct" ? "" : " · السعر بيتحدد عند الحضور")) + '</small>';
  }
  function portal() {
    var c = client(); if (!c || !c.functions || typeof c.functions.invoke !== "function") return Promise.resolve(null);
    return Promise.resolve(c.functions.invoke("patient-portal-booking", { body: { op: "staff_list" } }))
      .then(function (r) { return r && !r.error && r.data && !r.data.error ? (r.data.requests || []) : null; }, function () { return null; });
  }
  function counts(data) {
    var t = today(), live = function (b) { return b.status !== "cancelled"; };
    var fb = function (src) { return data.fallback.filter(function (b) { return b.source === src && live(b); }); };
    var wf = fb("whatsapp"), sf = fb("website"), wm = mirrorOf(data, "whatsapp"), sm = mirrorOf(data, "website");
    var need = function (list) { return list.filter(function (b) { return b.status === "conflict" || (!b.reception_confirmed && b.status !== "cancel_pending"); }).length; };
    var p = data.portal || [], so = (data.social || []).filter(function (l) { return l.status !== "cancelled"; });
    var cairo = function (iso) { try { return new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date(iso)); } catch (e) { return ""; } };
    return {
      social: { need: so.filter(function (l) { return l.status === "waiting_reception" && !l.followed_up_at; }).length, today: so.filter(function (l) { return l.starts_at && cairo(l.starts_at) === t; }).length, total: so.length },
      whatsapp: { need: need(wf), today: wf.filter(function (b) { return b.appointment_date === t; }).length + wm.filter(function (b) { return b.appointment_date === t; }).length, total: wf.length + wm.length },
      website: { need: need(sf), today: sf.filter(function (b) { return b.appointment_date === t; }).length + sm.filter(function (b) { return b.appointment_date === t; }).length, total: sf.length + sm.length },
      portal: { need: p.filter(function (r) { return r.status === "pending" || r.status === "slot_unavailable"; }).length, today: p.filter(function (r) { return r.requested_date === t && r.status !== "cancelled_by_patient" && r.status !== "cancelled_by_staff"; }).length, total: p.length, off: data.portal === null }
    };
  }
  /* owner 2026-12-10 «من أي داهية أقدر أشوف تفاصيله»: «تفاصيل» on every row (today-booking-details.js rowLink) */
  function det(x) { var D = w.SSMPDTodayBookingDetails; return D && D.rowLink ? ' ' + D.rowLink(x) : ''; }
  function fbRow(b) {
    return '<article class="ab-row' + (b.status === "conflict" ? " warn" : "") + '"><div><strong>' + esc(b.customer_name) + '</strong> <span dir="ltr">' + esc(b.phone) + '</span><br>' +
      esc(b.doctor_name) + ' — ' + esc(b.appointment_date) + ' ' + esc(b.appointment_time) + ' — ' + esc(b.needed_service || "") + ' ' + payBadge(b) + vzBadge(b) + payLine(b, b.payer_entity_name) +
      '<br><small>' + esc(FB[b.status] || b.status) + (b.reception_confirmed ? " · اتأكد مع المريض" : " · محتاج تأكيد مع المريض") + '</small>' +
      det({ workspace: state.ws, patient: b.customer_name, phone: b.phone, doctor: b.doctor_name, department: b.department, service: b.needed_service, date: b.appointment_date, time: b.appointment_time, status_label: FB[b.status] || b.status, source: 'fallback', source_label: 'حجز احتياطي من ' + (b.source === 'website' ? 'الموقع' : 'واتساب') + ' (وقت ما ماسا كان واقف)', approval_no: b.approval_no }) + '</div></article>';
  }
  function cbRow(b) {
    return '<article class="ab-row" data-ab-cb="' + esc(b.id) + '"><div><strong>' + esc(b.customer_name || "—") + '</strong> <span dir="ltr">' + esc(b.phone || "") + '</span><br>' +
      esc(b.doctor_name || "") + (b.specialty_name ? " (" + esc(b.specialty_name) + ")" : "") + ' — ' + esc(b.appointment_date || "") + ' ' + esc(b.appointment_time || "") +
      ' ' + payBadge(b) + vzBadge(b) + '<br><small>' + esc(CB[b.status] || b.status) + (b.booking_reference ? " · رقم " + esc(b.booking_reference) : "") + '</small>' + payLine(b) +
      det({ customer_booking_id: b.id, workspace: state.ws, patient: b.customer_name, phone: b.phone, doctor: b.doctor_name, department: b.specialty_name, date: b.appointment_date, time: b.appointment_time, status_label: CB[b.status] || b.status, source: String(b.wa_id || '').indexOf('web:') === 0 ? 'website' : (b.channel || 'whatsapp'), source_label: (String(b.wa_id || '').indexOf('web:') === 0 ? 'الموقع' : b.channel === 'messenger' ? 'ماسنجر' : b.channel === 'instagram' ? 'إنستجرام' : 'واتساب') + ' (ماسا)', reference: b.booking_reference, approval_no: b.approval_no }) + '</div></article>';
  }
  // ماسنجر / إنستجرام: one row per conversation booking — status, the time, the number told to the customer, Meta's 24-hour window
  // Meta's 24-hour window: hours while ≥ 1 hour is left, then minutes (never «خلصت» while there is still time)
  function windowLeft(iso) {
    if (!iso) return "";
    var ms = Date.parse(iso) - Date.now();
    if (!(ms > 0)) return "مهلة ميتا خلصت — اتصل بالتليفون";
    return "باقي " + (ms >= 3600000 ? Math.floor(ms / 3600000) + " ساعة" : Math.max(1, Math.floor(ms / 60000)) + " دقيقة") + " على مهلة ميتا (24 ساعة) للرد في المحادثة";
  }
  function socRow(l) {
    var last = (l.transcript || []).filter(function (m) { return m.from === "customer"; }).pop();
    var when = l.starts_at ? new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", weekday: "long", day: "numeric", month: "numeric", hour: "numeric", minute: "2-digit" }).format(new Date(l.starts_at)) : "";
    return '<article class="ab-row ab-soc ' + esc(l.status) + '" data-ab-soc="' + esc(l.booking_request_id) + '"><div>' +
      '<span class="ab-pay ab-ch">' + (l.channel === "instagram" ? "إنستجرام" : "ماسنجر") + '</span> ' + (l.brand === "dr_dina" ? '<span class="ab-pay ab-ch">صفحة د. دينا</span> ' : "") + '<span class="ab-pay ab-st-' + esc(l.status) + '">' + esc(SOC[l.status] || l.status) + '</span><br>' +
      '<strong>' + esc(l.customer_name || "—") + '</strong> <span dir="ltr">' + esc(l.phone || "") + '</span>' + (l.for_whom && l.for_whom !== "self" ? ' <small>(الحجز ' + (l.for_whom === "child" ? "لطفل" : "لحد تاني") + ')</small>' : "") + '<br>' +
      esc(l.doctor || "") + (when ? ' — ' + esc(when) : "") + (l.booking_no ? ' · <span class="ab-no">رقم الحجز <b dir="ltr">' + esc(l.booking_no) + '</b></span>' : "") +
      (l.status === "waiting_reception" && l.reason ? '<br><small class="ab-why">' + esc(l.reason) + ' — كمّله من «الحجوزات التلقائية المحتاجة إجراء»</small>' : "") +
      (last ? '<br><small class="ab-last">آخر رسالة: «' + esc(String(last.text || "").slice(0, 120)) + '»</small>' : "") +
      '<br><small>' + windowLeft(l.window_ends_at) +
      (l.followed_up_at ? " · ✓ اتابعه " + esc(l.followed_up_by_name || "") : "") + '</small>' +
      '<div class="ab-acts">' + det({ workspace: state.ws, patient: l.customer_name, phone: l.phone, doctor: l.doctor, date: when, status_label: SOC[l.status] || l.status, source: l.channel === 'instagram' ? 'instagram' : 'messenger', source_label: (l.channel === 'instagram' ? 'إنستجرام' : 'ماسنجر') + (l.brand === 'dr_dina' ? ' — صفحة د. دينا' : ''), reference: l.booking_no, notes: [l.for_whom && l.for_whom !== 'self' ? (l.for_whom === 'child' ? 'الحجز لطفل' : 'الحجز لحد تاني') : '', l.reason || ''] }).replace(/^ /, '') + ' <button type="button" class="btn ghost sm" data-ab-conv="' + esc(l.booking_request_id) + '">عرض المحادثة</button>' +
      (l.followed_up_at ? "" : '<button type="button" class="btn sm" data-ab-follow="' + esc(l.booking_request_id) + '">تمت المتابعة ✓</button>') + '</div></div></article>';
  }
  function conversation(l) {
    var old = d.querySelector("[data-ab-convbox]"); if (old) old.remove();
    var box = d.createElement("div"); box.className = "ab-conv-back"; box.setAttribute("data-ab-convbox", "");
    box.innerHTML = '<section class="ab-conv" role="dialog" aria-modal="true" aria-label="المحادثة مع العميل"><header><b>' + (l.channel === "instagram" ? "إنستجرام" : "ماسنجر") + ' — ' + esc(l.customer_name || "") + '</b>' +
      '<button type="button" class="ab-conv-x" data-ab-conv-close aria-label="قفل المحادثة">✕</button></header><div class="ab-conv-log">' +
      ((l.transcript || []).map(function (m) { return '<p class="' + (m.from === "customer" ? "cu" : "ag") + '"><span>' + esc(m.text) + '</span>' + (m.at ? '<small>' + esc(hm(m.at)) + '</small>' : "") + '</p>'; }).join("") || '<p class="ab-empty">مفيش رسايل محفوظة.</p>') +
      '</div><p class="ab-conv-note">للاطلاع بس — الرد على العميل من صندوق رسايل الصفحة.</p></section>';
    d.body.appendChild(box);
    var close = function () { box.remove(); };
    box.querySelector("[data-ab-conv-close]").onclick = close;
    box.onclick = function (e) { if (e.target === box) close(); };
    box.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
    box.querySelector("[data-ab-conv-close]").focus();
  }
  function panel(box, key) {
    var host = box.querySelector("[data-ab-panel]"); if (!host) return;
    if (!key) { host.innerHTML = ""; host.hidden = true; return; }
    host.hidden = false;
    if (key === "portal") {
      if (w.SSMPDPortalBookingRequests && w.SSMPDPortalBookingRequests.render) { host.innerHTML = '<div data-ab-portal></div>'; w.SSMPDPortalBookingRequests.render(host.querySelector("[data-ab-portal]")); }
      else host.innerHTML = '<p class="ab-empty">شاشة طلبات البوابة مش متاحة.</p>';
      return;
    }
    if (key === "social") {
      var links = (state.data && state.data.social) || [];
      host.innerHTML = links.length ? '<h5>حجوزات اتعملت جوه محادثة ماسنجر / إنستجرام</h5>' + links.map(socRow).join("") : '<p class="ab-empty">مفيش حجوزات جاية من ماسنجر أو إنستجرام دلوقتي.</p>';
      host.querySelectorAll("[data-ab-conv]").forEach(function (b) { b.onclick = function () { var id = b.getAttribute("data-ab-conv"); conversation(links.filter(function (l) { return l.booking_request_id === id; })[0] || {}); }; });
      host.querySelectorAll("[data-ab-follow]").forEach(function (b) {
        b.onclick = function () {
          b.disabled = true;
          Promise.resolve(client().rpc("clinic_reception_social_links", { p_workspace: state.ws, p_action: "followed", p_payload: { booking_request_id: b.getAttribute("data-ab-follow") } }))
            .then(function (r) { if (r && r.error) throw new Error(r.error.message); return refresh(box); })
            .catch(function (e) { b.disabled = false; b.textContent = (e && e.message) || "تعذر"; });
        };
      });
      return;
    }
    var data = state.data || { fallback: [], mirror: [] };
    var fb = data.fallback.filter(function (b) { return b.source === key && b.status !== "cancelled"; });
    var cb = key === "whatsapp" || key === "website" ? mirrorOf(data, key) : [];
    var html = "";
    if (fb.length) html += '<h5>حجوزات احتياطية (اتعملت من الداشبورد لما ماسا كان واقف)</h5>' + fb.map(fbRow).join("") +
      '<button type="button" class="btn" data-ab-goto="appointments">التعامل معاها: المواعيد ← الحجوزات الاحتياطية</button>';
    if (cb.length) {
      var anyPay = key === "website" && cb.some(function (b) { return b.payment_mode; }), f = anyPay ? state.payFilter : "all";
      var shown = cb.filter(function (b) { return f === "all" || (f === "wait" && awaiting(b)) || (f === "got" && b.payment_mode === "insurance" && b.approval_no) || (f === "direct" && (!b.payment_mode || b.payment_mode === "direct")); });
      html += '<h5>حجوزات اتسجلت على ماسا (للمتابعة)</h5>' + (anyPay ? '<div class="ab-chips">' + [["all", "الكل"], ["wait", "مستنية موافقة"], ["got", "الموافقة وصلت"], ["direct", "دفع مباشر"]].map(function (c) {
        return '<button type="button" class="ab-chip' + (f === c[0] ? " on" : "") + '" data-ab-pay="' + c[0] + '" aria-pressed="' + (f === c[0]) + '">' + c[1] + '</button>'; }).join("") + '</div>' : "") +
        (shown.length ? shown.map(cbRow).join("") : '<p class="ab-empty">مفيش حجوزات بالفلتر ده.</p>');
    }
    host.innerHTML = html || '<p class="ab-empty">مفيش حجوزات جاية من ' + esc(key === "whatsapp" ? "الواتساب" : "الموقع") + ' دلوقتي.</p>';
    host.querySelectorAll("[data-ab-pay]").forEach(function (b) { b.onclick = function () { state.payFilter = b.getAttribute("data-ab-pay"); panel(box, key); }; });
    host.querySelectorAll("[data-ab-copy]").forEach(function (b) { b.onclick = function () { try { w.navigator.clipboard.writeText(b.getAttribute("data-ab-copy")); b.textContent = "اتنسخ"; } catch (e) { /* clipboard not available */ } }; });
    // «زراير الحجوزات» (2026-12-02): actions + «اتعامل معاه» under each mirror row — booking-actions.js
    if (cb.length && w.SSMPDBookingActions) w.SSMPDBookingActions.decorate(host, cb, state.ws, function () { return refresh(box); });
    var go = host.querySelector("[data-ab-goto]");
    if (go) go.onclick = function () { var b = d.querySelector('[data-rx-section="appointments"]'); if (b) b.click(); };
  }
  function paint(box) {
    var c = state.data ? counts(state.data) : null;
    box.innerHTML = '<section class="ab-card" aria-labelledby="ab-title"><header><h3 id="ab-title">طلبات الحجز الآلية</h3><button type="button" class="btn ghost sm" data-ab-refresh>تحديث</button></header>' +
      '<div class="ab-buttons" role="tablist">' + CH.map(function (ch) {
        var k = ch[0], x = c && c[k], need = x ? x.need : 0;
        return '<button type="button" role="tab" class="ab-btn ab-' + k + (x && x.total > 0 ? " is-live" : "") + (state.open === k ? " on" : "") + '" data-ab-open="' + k + '" aria-selected="' + (state.open === k) + '">' +
          '<span class="ab-name">' + ch[1] + '</span><strong class="ab-total">' + (x ? x.total : "…") + '</strong>' +
          '<span class="ab-sub">' + (x ? (need ? '<b class="ab-need">' + need + ' محتاج إجراء</b>' : 'مفيش حاجة مستنية') + ' · النهارده ' + x.today : "بيحمّل…") + '</span></button>';
      }).join("") + '</div><div data-ab-panel hidden></div></section>';
    box.querySelector("[data-ab-refresh]").onclick = function () { refresh(box); };
    box.querySelectorAll("[data-ab-open]").forEach(function (b) {
      b.onclick = function () { var k = b.getAttribute("data-ab-open"); state.open = state.open === k ? "" : k; paint(box); };
    });
    panel(box, state.open);
  }
  function refresh(box) {
    paint(box);
    return Promise.all([fallback(state.ws), mirror(), portal(), social(state.ws)]).then(function (r) {
      return entities(r[1]).then(function (ents) {
        state.data = { fallback: r[0] || [], mirror: r[1] || [], portal: r[2], entities: ents, social: r[3] || [] };
        if (box.isConnected) paint(box);
      });
    });
  }
  function mayView() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, R = w.SSMPDRoles;
    return !!(a && R && R.hasAnyRole && R.hasAnyRole(a, ["reception", "customer_service", "general_manager", "super_admin"]));
  }
  // Called by reception-workspace.js after every draw, with its context.
  function decorate(ctx) {
    if (!ctx || !ctx.data || !ctx.data.workspace || ctx.data.workspace.mode !== "live" || !mayView()) return;
    var shell = d.querySelector(".rx-shell") || (ctx.host && ctx.host.parentNode); if (!shell) return;
    var box = d.getElementById("auto-booking-requests-rx"), created = !box, fresh = state.ws !== ctx.workspace || !state.data;
    if (!box) {
      box = d.createElement("div"); box.id = "auto-booking-requests-rx";
      var head = shell.querySelector(".rx-header");
      if (head && head.parentNode === shell) head.insertAdjacentElement("afterend", box); else shell.insertBefore(box, shell.firstChild);
    }
    var old = d.getElementById("portal-booking-requests-rx"); if (old) old.remove();
    state.ws = ctx.workspace;
    if (fresh) refresh(box); else if (created) paint(box);
  }
  w.SSMPDAutoBookings = { decorate: decorate, counts: counts, refresh: refresh, state: state, mirrorChannel: mirrorChannel };
})(window, document);
