/* «زراير الحجوزات» (المالك 2026-12-02 «موافق على زراير الحجوزات» — docs/ui-references/mockups/booking-actions.html).
 * Every website / WhatsApp booking row in «طلبات الحجز الآلية» (auto-booking-requests.js) gets:
 *   «📂 افتح الموعد» (the reception card on its day — SSMPDReception.openAppointment; no appointment yet → «افتح في المواعيد» on its day)
 *   «📞 اتصال» (tel:), «واتساب» (wa.me), «✓ أكدت مع المريض» / «مردّش» / «تعديل الميعاد» / «إلغاء» = the SAME decisions as
 *   «تشغيل اليوم ← حجوزات آلية» (public.clinic_reception_auto_booking), «تسجيل حضور» (its day: opens the card and presses its
 *   «تسجيل حضور»), «📝 رقم الموافقة» (insurance / entity bookings: public.clinic_reception_booking_actions 'approval').
 *   Under each row: the last action, who and when («اتعامل معاه»), from clinic_reception_booking_actions 'state'.
 * Masa itself cannot be changed from the dashboard, so cancel / reschedule say «… على ماسا كمان». Every window has ✕.
 * Also opens alerts' items: SSMPDBookingActions.openAlert(ws, alertId) → the appointment a Masa comparison alert is about. */
(function (w, d) {
  "use strict";
  var REASONS = [["patient_excused", "المريض اعتذر"], ["no_answer", "مردّش أكتر من مرة"], ["doctor_absent", "الدكتور مش موجود"], ["duplicate", "حجز مكرر"], ["other", "أخرى"]];
  var DONE = { confirm: "أكد مع المريض", no_answer: "اتصل — مردّش", cancel: "لغى الحجز", reschedule: "سجّل ميعاد جديد", no_show: "سجّل «لم يحضر»", edit: "عدّل البيانات", approval: "سجّل رقم الموافقة", not_test: "شال «تجريبي»", test_void: "شال الحجز التجريبي" };
  var PAYERS = { insurance: 1, membership: 1, entity: 1 };
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) { var c = client(); if (!c || typeof c.rpc !== "function") return Promise.reject(new Error("تعذر الاتصال")); return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || "حصلت مشكلة"); return r && r.data; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || "success"); }
  function today() { try { return new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date()); } catch (e) { return new Date().toISOString().slice(0, 10); } }
  function when(iso) { try { var f = new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Cairo", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(iso)); return f.replace(",", ""); } catch (e) { return ""; } }
  function digits(p) { return String(p || "").replace(/[^0-9]/g, ""); }
  function wa(p) { var x = digits(p); if (/^01\d{9}$/.test(x)) x = "2" + x; return "https://wa.me/" + x; }
  function live(b) { return ["cancelled", "arrived", "completed", "no_show"].indexOf(b.status) < 0; }
  /* ---------- small window with ✕ ---------- */
  var cur = null;
  function close() { if (!cur) return; cur.remove(); cur = null; d.removeEventListener("keydown", onKey); }
  function onKey(e) { if (e.key === "Escape") close(); }
  function modal(title, body, okText, onOk, danger) {
    close(); var el = d.createElement("div"); el.className = "ba-backdrop"; el.setAttribute("data-ba-modal", "");
    el.innerHTML = '<form class="ba-modal" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><div class="ba-mh"><h3>' + esc(title) + '</h3><button type="button" class="ba-x" data-ba-close aria-label="قفل">✕</button></div>' + body +
      '<p class="ba-err" role="alert" hidden></p><div class="ba-acts"><button type="submit" class="btn' + (danger ? " btn-danger-soft" : " btn-primary") + '">' + esc(okText) + '</button><button type="button" class="btn ghost" data-ba-close>رجوع</button></div></form>';
    el.addEventListener("click", function (e) { if (e.target === el) close(); });
    el.querySelectorAll("[data-ba-close]").forEach(function (b) { b.onclick = close; });
    var f = el.querySelector("form"), er = el.querySelector(".ba-err");
    f.onsubmit = function (e) { e.preventDefault(); var v = {}; Array.prototype.forEach.call(f.elements, function (x) { if (x.name && ((x.type !== "radio" && x.type !== "checkbox") || x.checked)) v[x.name] = x.value; });
      var sb = f.querySelector('[type="submit"]'); sb.disabled = true; er.hidden = true;
      Promise.resolve().then(function () { return onOk(v); }).then(function () { close(); }, function (x) { er.textContent = x && x.message || "حصلت مشكلة"; er.hidden = false; sb.disabled = false; }); };
    d.body.appendChild(el); cur = el; d.addEventListener("keydown", onKey); var first = el.querySelector("input,select"); (first || el.querySelector("[data-ba-close]")).focus(); return el;
  }
  /* ---------- opening a booking ---------- */
  function openAppointment(id, day) {
    var R = w.SSMPDReception; if (!R || !R.openAppointment) { toast("شاشة الحجز والاستقبال مش متاحة", "error"); return Promise.resolve(false); }
    return Promise.resolve(R.openAppointment(id, day)).catch(function (e) { toast(e && e.message || "تعذر فتح الموعد", "error"); return false; });
  }
  function openDay(day) {
    var R = w.SSMPDReception; if (!R || !R.openDay) { toast("شاشة الحجز والاستقبال مش متاحة", "error"); return Promise.resolve(false); }
    return Promise.resolve(R.openDay(day)).catch(function (e) { toast(e && e.message || "تعذر فتح المواعيد", "error"); return false; });
  }
  /* «تسجيل حضور»: open the card, then press its own «تسجيل حضور» (the arrival window with the service, as always) */
  function arrive(id, day) {
    return openAppointment(id, day).then(function (ok) { if (ok === false) return; var n = 0;
      (function look() { var b = d.querySelector('[data-tl-card="' + id + '"] [data-rx-action="arrive"]'); if (b) { b.click(); return; } if (++n < 40) setTimeout(look, 100); else toast("افتح الكارت ودوس «تسجيل حضور»", "error"); })(); });
  }
  /* ---------- the action bar under each row ---------- */
  function bar(b, s, ws) {
    var t = today(), ap = s && s.appointment_id, day = (s && s.appointment_day) || b.appointment_date, phone = digits(b.phone), canPay = PAYERS[b.payment_mode] && live(b);
    var last = s && s.last ? '<p class="ba-who" data-ba-who>✓ اتعامل معاه — ' + esc(DONE[s.last.action] || s.last.action) + (s.last.by ? " · " + esc(s.last.by) : "") + (s.last.at ? ' · <span dir="ltr">' + esc(when(s.last.at)) + "</span>" : "") + "</p>" : '<p class="ba-who is-need" data-ba-who>محتاج تعامل</p>';
    var btn = function (k, txt, cls, extra) { return '<button type="button" class="btn sm' + (cls ? " " + cls : "") + '" data-ba="' + k + '" data-id="' + esc(b.id) + '"' + (extra || "") + ">" + txt + "</button>"; };
    return last + '<div class="ba-bar" data-ba-bar="' + esc(b.id) + '">' +
      (ap ? btn("open", "📂 افتح الموعد", "btn-primary") : btn("day", "📂 افتح في المواعيد", "btn-primary", ' title="لسه ماتسجلش موعد في الاستقبال — بيفتح المواعيد على يومه"')) +
      (phone ? '<a class="btn sm" data-ba="call" href="tel:' + esc(phone) + '">📞 اتصال</a><a class="btn sm ba-wa" data-ba="wa" href="' + esc(wa(phone)) + '" target="_blank" rel="noopener">واتساب</a>' : "") +
      (live(b) ? btn("confirm", "✓ أكدت مع المريض", "ba-o") + btn("no_answer", "مردّش") : "") +
      (canPay ? btn("approval", b.approval_no ? "📝 تعديل رقم الموافقة" : "📝 رقم الموافقة", "ba-o") : "") +
      (ap && day === t && live(b) ? btn("arrive", "تسجيل حضور", "ba-o") : "") +
      (live(b) ? btn("reschedule", "تعديل الميعاد") + btn("cancel", "إلغاء", "ba-r") : "") + "</div>";
  }
  /* owner 2026-12-04 «موافق على فيزيتا والتعديل»: the patient asked on the website for «فيزيتا شامل». «✓ أكدت مع المريض» opens a window with
     «فيزيتا شامل 40%» already ticked + «الصق رسالة فيزيتا (SMS)». Ticked: the discount is saved FIRST on the reception appointment through the
     existing clinic_reception_command 'booking_discount' (set_booking_discount; the server checks the SMS), then the booking is confirmed.
     Unticked (no SMS yet / patient changed their mind): only the confirm. No appointment yet: the box is off and says where to add it later. */
  function confirmVezeeta(b, s, ws, head, call, done) {
    var ap = s && s.appointment_id, uuid = function () { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2); };
    var el = modal("✓ أكدت مع المريض — طالب فيزيتا شامل", head +
      '<p class="ba-vz-ask">المريض طلب «فيزيتا شامل» (خصم 40%) من الموقع — اطلب منه رسالة فيزيتا (SMS) والصقها هنا.</p>' +
      '<label class="ba-chk"><input type="checkbox" name="vz_on" value="1" data-ba-vz-on' + (ap ? " checked" : " disabled") + '> سجّل خصم «فيزيتا شامل» 40% على الحجز</label>' +
      '<label class="ba-f" data-ba-vz-box' + (ap ? "" : " hidden") + '>الصق رسالة فيزيتا (SMS)<textarea name="discount_proof_text" rows="3" dir="ltr" maxlength="1000" data-ba-vz-proof placeholder="Dear Doctor … You received a new Shamel booking …"></textarea></label>' +
      (ap ? '<p class="ba-hint">لو الرسالة لسه موصلتش أو المريض مش عايز الخصم، شيل العلامة وأكد — وتقدر تضيفه بعدين من «خصم على الحجز» على كارت الموعد.</p>'
          : '<p class="ba-masa" data-ba-vz-noap>الحجز لسه ماتسجلش موعد في الاستقبال — بعد ما يتسجل، افتح الموعد ← «خصم على الحجز» ← «فيزيتا شامل».</p>'),
      "تأكيد", function (v) {
        var on = !!(ap && v.vz_on), sms = String(v.discount_proof_text || "").trim();
        if (on && sms.length < 20) throw new Error("الصق رسالة فيزيتا (SMS) — أو شيل علامة «فيزيتا شامل» وأكد من غير خصم");
        var first = on ? rpc("clinic_reception_command", { p_workspace: ws, p_action: "booking_discount", p_payload: { id: ap, discount_kind: "vezeeta", discount_percent: "40", discount_proof_text: sms }, p_token: uuid() }) : Promise.resolve(null);
        return first.then(function () { return call("confirm", { id: b.id }); }).then(function () {
          toast(on ? "اتسجل: أكدت مع المريض + خصم فيزيتا شامل 40% على الحجز ✓" : "اتسجل: أكدت مع المريض"); return done(); });
      });
    var cb = el && el.querySelector("[data-ba-vz-on]"), box = el && el.querySelector("[data-ba-vz-box]");
    if (cb && box) cb.onchange = function () { box.hidden = !cb.checked; };
    return el;
  }
  function act(k, b, s, ws, done) {
    var name = b.customer_name || "", call = function (a, p) { return rpc("clinic_reception_auto_booking", { p_workspace: ws, p_action: a, p_payload: p }); };
    var head = '<p class="ba-hint">' + esc(name) + " · " + esc(b.doctor_name || "") + ' · <span dir="ltr">' + esc(b.appointment_date || "") + " " + esc(String(b.appointment_time || "").slice(0, 5)) + "</span></p>";
    if (k === "open") return openAppointment(s.appointment_id, s.appointment_day);
    if (k === "day") return openDay(b.appointment_date);
    if (k === "arrive") return arrive(s.appointment_id, s.appointment_day);
    if (k === "confirm" && b.requested_discount === "vezeeta") return confirmVezeeta(b, s, ws, head, call, done);
    if (k === "confirm") return call("confirm", { id: b.id }).then(function () { toast("اتسجل: أكدت مع المريض"); return done(); }, function (e) { toast(e.message, "error"); });
    if (k === "no_answer") return call("no_answer", { id: b.id }).then(function () { toast("اتسجلت محاولة اتصال (مردّش)"); return done(); }, function (e) { toast(e.message, "error"); });
    if (k === "approval") return modal("📝 رقم موافقة التأمين — " + name, head + '<label class="ba-f">رقم الموافقة<input name="approval_no" required maxlength="60" dir="ltr" autocomplete="off" value="' + esc(b.approval_no || "") + '" placeholder="مثلاً AP-12345"></label><p class="ba-hint">بيتحفظ على الحجز ويبان «الموافقة وصلت»، ومين سجّله وامتى.</p>', "حفظ",
      function (v) { return rpc("clinic_reception_booking_actions", { p_workspace: ws, p_action: "approval", p_payload: { id: b.id, approval_no: v.approval_no } }).then(function () { toast("اتحفظ رقم الموافقة"); return done(); }); });
    if (k === "reschedule") return modal("تعديل الميعاد — " + name, head + '<label class="ba-f">اليوم<input type="date" name="date" required min="' + today() + '" value="' + esc(b.appointment_date || "") + '"></label><label class="ba-f">الساعة<input type="time" name="time" required value="' + esc(String(b.appointment_time || "").slice(0, 5)) + '"></label><label class="ba-f">ملاحظة (اختياري)<input name="note" maxlength="200"></label><p class="ba-masa">الميعاد الجديد بيتسجل في الداشبورد — غيّره على ماسا كمان.</p>', "حفظ الميعاد",
      function (v) { return call("reschedule", { id: b.id, date: v.date, time: v.time, note: v.note }).then(function () { toast("اتسجل الميعاد الجديد"); return done(); }); });
    if (k === "cancel") return modal("إلغاء الحجز — " + name, head + '<fieldset class="ba-reasons"><legend>السبب</legend>' + REASONS.map(function (r, i) { return '<label><input type="radio" name="reason_kind" value="' + r[0] + '"' + (i ? "" : " required") + "> " + r[1] + "</label>"; }).join("") + '</fieldset><label class="ba-f">ملاحظة (اختياري)<input name="note" maxlength="200"></label><p class="ba-masa">⚠ الإلغاء بيتسجل في الداشبورد — الغيه على ماسا كمان.</p>', "إلغاء الحجز",
      function (v) { return call("cancel", { id: b.id, reason_kind: v.reason_kind, note: v.note }).then(function () { toast("اتلغى في الداشبورد — الغيه على ماسا كمان"); return done(); }); }, true);
  }
  /* called by auto-booking-requests.js after it paints a channel's rows (articles carry data-ab-cb="<customer booking id>") */
  function decorate(host, rows, ws, reload) {
    if (!host || !ws || !(rows || []).length) return Promise.resolve();
    var by = {}; rows.forEach(function (b) { by[b.id] = b; });
    return rpc("clinic_reception_booking_actions", { p_workspace: ws, p_action: "state", p_payload: { ids: rows.map(function (b) { return b.id; }).slice(0, 200) } })
      .then(function (r) { var st = {}; ((r && r.rows) || []).forEach(function (x) { st[x.id] = x; }); return st; }, function () { return {}; })
      .then(function (st) {
        host.querySelectorAll("[data-ab-cb]").forEach(function (art) { var id = art.getAttribute("data-ab-cb"), b = by[id]; if (!b || art.querySelector("[data-ba-bar]")) return;
          var s = st[id] || null, box = d.createElement("div"); box.className = "ba-box"; box.innerHTML = bar(b, s, ws); art.appendChild(box);
          if (s && s.last) art.classList.add("ba-done");
          box.querySelectorAll("button[data-ba]").forEach(function (x) { x.onclick = function () { act(x.getAttribute("data-ba"), b, s, ws, reload || function () {}); }; });
          var main = art.querySelector("div"); if (main) { main.classList.add("ba-open"); main.setAttribute("role", "button"); main.tabIndex = 0; main.title = s && s.appointment_id ? "افتح الموعد" : "افتح المواعيد على يومه";
            var go = function (e) { if (e.target.closest("button,a")) return; act(s && s.appointment_id ? "open" : "day", b, s, ws, reload); };
            main.addEventListener("click", go); main.addEventListener("keydown", function (e) { if (e.key === "Enter") go(e); }); } });
      });
  }
  /* a Masa comparison alert → its appointment (or null) */
  function openAlert(ws, alertId) {
    return rpc("clinic_reception_booking_actions", { p_workspace: ws, p_action: "alert_target", p_payload: { alert_id: alertId } }).then(function (r) {
      if (r && r.appointment_id) return openAppointment(r.appointment_id, r.appointment_day).then(function (ok) { return ok !== false; }); return false; }, function () { return false; });
  }
  w.SSMPDBookingActions = { decorate: decorate, openAlert: openAlert, openAppointment: openAppointment, close: close };
})(window, document);
