/* «صرف حساب الطبيب» from reception (owner 2026-11-17). Server: public.clinic_reception_doctor_payout(action, payload, token).
 *  Today board doctor strip ([data-doctor-pay] slots from today-operations.js):
 *    orange «صرف الحساب»  : the doctor's day is done (no patient left, none owes money) and there is a payable amount
 *    (owner 2026-12-24: a request equal to the system's amount is paid at once; only a changed one waits)
 *    «معلّق»              : request waiting for an approver (financial manager / general manager / super admin / granted account)
 *    orange «سلّم الحساب» : approved — hand the cash and print the receipt
 *    green «تم الصرف»     : handed today, nothing else payable or held
 *    orange «صرف جزئي»    : handed today but part of the doctor's account is still payable or held
 *  «حساب الطبيب» window: total computed by the dashboard (reception never types it), «التفاصيل» per invoice, request, print the
 *  cash receipt for the doctor's signature, «سلّمت الفلوس»; uploading the signed receipt is optional and can be done later.
 *  Approvers get a floating «صرف أطباء» badge with every pending request (approve / change the amount with a reason / reject).
 *  Nothing here moves money by itself: the server checks roles, maker-checker, the payable amount and the shift cash. */
(function (w, d) {
  "use strict";
  var BUCKET = "doctor-payout-receipts", cache = {}, approver = { known: false, is: false, items: [], last: 0, busy: false };
  function db() { return w.SSMPDDb && w.SSMPDDb.client; }
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function money(v){return window.SSMPDMoney.format(v,{unit:'ج.م'});}
  /* «يوم الشغل» (owner 2026-12-07 «نفّذ شكل يوم الشغل», mockup docs/ui-references/mockups/doctor-account-work-day.html, Dr. Dina: the work
     passes midnight and people get confused): every case and payout shows the full date AND time («6 ديسمبر 2:49 ص») and under it the
     shift and its owner and its work day; cases are grouped by work day (mig 20261207740000: work_day / shift_owner / after_midnight). */
  var TZ = "Africa/Cairo", LOC = "ar-EG-u-nu-latn";
  function parts(v, opts) { var o = {}; try { new Intl.DateTimeFormat(LOC, Object.assign({ timeZone: TZ }, opts)).formatToParts(new Date(v)).forEach(function (x) { o[x.type] = x.value; }); } catch (_) {} return o; }
  function clock(v) { if (!v) return ""; var p = parts(v, { hour: "numeric", minute: "2-digit", hour12: true }); return p.hour ? p.hour + ":" + p.minute + (p.dayPeriod ? " " + p.dayPeriod : "") : ""; }
  function when(v) { if (!v) return ""; var p = parts(v, { day: "numeric", month: "long" }); return (p.day ? p.day + " " + p.month + " " : "") + clock(v); }
  function dayName(s, week) { if (!s) return ""; var p = parts(String(s).slice(0, 10) + "T12:00:00Z", week ? { weekday: "long", day: "numeric", month: "long" } : { day: "numeric", month: "long" }); return (p.weekday ? p.weekday + " " : "") + (p.day || "") + " " + (p.month || ""); }
  function cairoDay(v) { try { return new Intl.DateTimeFormat("en-CA", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit" }).format(v ? new Date(v) : new Date()); } catch (_) { return ""; } }
  function addDays(s, n) { var t = new Date(String(s).slice(0, 10) + "T12:00:00Z"); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); }
  function shiftLine(x) { return x && x.work_day ? '<span class="dp-sh">' + (x.shift_owner ? "وردية " + esc(x.shift_owner) + " — " : "") + "يوم الشغل " + esc(dayName(x.work_day)) + "</span>" + arrivedLine(x) : ""; }
  /* owner 2026-12-19 «مشّيها بيوم الوصول زي الدفاتر» (mig 20261219300000: arrived_day / done_day): a case the patient arrived for on one
     work day and that was executed on another shows both days */
  function arrivedLine(x) { var a = x && x.arrived_day ? String(x.arrived_day).slice(0, 10) : "", d = x && x.done_day ? String(x.done_day).slice(0, 10) : ""; return a && d && a !== d ? '<span class="dp-sh dp-arr" data-dp-arr>وصل يوم ' + esc(dayName(a)) + " / اتنفذت يوم " + esc(dayName(d)) + "</span>" : ""; }
  function midLine(x, at, paid) {
    if (!x || !x.after_midnight || !x.work_day) return "";
    return '<span class="dp-mid" data-dp-mid>' + (paid ? "اتصرف " : "الحالة دي اتعملت ") + esc(clock(at)) + " — " + (paid ? "محسوب" : "محسوبة") + " على يوم " + esc(dayName(x.work_day)) + (x.shift_owner ? " (وردية " + esc(x.shift_owner) + ")" : "") + "</span>";
  }
  function whenCell(x, at, paid) { return '<span class="dp-wh">' + esc(when(at)) + "</span>" + shiftLine(x) + midLine(x, at, paid); }
  function byDay(list) { var g = {}, order = []; (list || []).forEach(function (i) { var k = i.work_day || ""; if (!g[k]) { g[k] = []; order.push(k); } g[k].push(i); }); order.sort(function (a, b) { return a < b ? 1 : a > b ? -1 : 0; }); return order.map(function (k) { return { day: k, list: g[k] }; }); }
  function owners(list) { var o = []; (list || []).forEach(function (i) { if (i.shift_owner && o.indexOf(i.shift_owner) < 0) o.push(i.shift_owner); }); return o; }
  function groupHead(day, list, week) { var o = owners(list); return "يوم الشغل " + esc(dayName(day, week)) + (o.length ? ' <small>' + o.map(function (n) { return "وردية " + esc(n); }).join("، ") + "</small>" : ""); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random(); }
  function rpc(action, payload, token) {
    var c = db(); if (!c) return Promise.reject(Error("الاتصال غير متاح"));
    return Promise.resolve(c.rpc("clinic_reception_doctor_payout", { p_action: action, p_payload: payload || {}, p_token: token || null })).then(function (r) {
      if (r && r.error) throw Error(r.error.message || "تعذر التنفيذ"); return r ? r.data : null; });
  }
  /* owner bug 2026-12-05 «SSMPDToast is not a function»: the app's toast is an object (toast.js: SSMPDToast.show). Calling it as a
     function threw after a successful «اطلب صرف» / «تم الصرف», so the screen never refreshed and the employee pressed again. */
  function toast(msg, bad) { var T = w.SSMPDToast, k = bad ? "error" : "success"; try { if (T && typeof T.show === "function") { T.show(msg, k); return; } if (typeof T === "function") { T(msg, k); return; } } catch (_) {} var t = d.createElement("div"); t.className = "dp-toast" + (bad ? " is-bad" : ""); t.setAttribute("role", "status"); t.textContent = msg; d.body.appendChild(t); setTimeout(function () { t.remove(); }, 3500); }

  /* ---------- doctor strip slots ---------- */
  function slotButton(row, finished) {
    var s = row && row.state;
    if (!row || !row.linked) return "";
    if (s === "pending") return '<button type="button" class="dp-pill is-pending" data-dp-open>معلّق</button>';
    if (s === "approved") return '<button type="button" class="dp-pill is-due" data-dp-open>سلّم الحساب</button>';
    if (s === "paid") return '<button type="button" class="dp-pill is-paid" data-dp-open>✓ تم الصرف</button>';
    if (s === "partial") return '<button type="button" class="dp-pill is-due" data-dp-open>صرف جزئي</button>';
    if (s === "ready") return '<button type="button" class="dp-pill is-due" data-dp-open>صرف الحساب</button>';
    return "";
  }
  function board(ws, day, force) {
    var k = ws + "|" + day, c = cache[k];
    if (c && !force && Date.now() - c.at < 30000) return c.p;
    var p = (window.SSMPDMoneyHidden ? Promise.resolve({ doctors: [] }) : rpc("board", { workspace_id: ws, day: day })).then(function (r) { var by = {}; ((r && r.doctors) || []).forEach(function (x) { by[x.provider_id] = x; }); approver.known = true; approver.is = !!(r && r.approver); return by; });
    cache[k] = { at: Date.now(), p: p }; p.catch(function () { delete cache[k]; });
    return p;
  }
  function fill(section, force) {
    var ws = section.getAttribute("data-doctor-pay-workspace"), day = section.getAttribute("data-doctor-pay-day") || "";
    if (!ws || section.__dpBusy) return; section.__dpBusy = true;
    board(ws, day, force).then(function (by) {
      section.querySelectorAll("[data-doctor-pay]").forEach(function (slot) {
        var id = slot.getAttribute("data-doctor-pay"), row = by[id];
        slot.innerHTML = slotButton(row, slot.getAttribute("data-finished") === "1");
        var b = slot.querySelector("[data-dp-open]"); if (b) b.onclick = function (e) { e.preventDefault(); e.stopPropagation(); open(ws, id, day); };
      });
      section.__dpFilled = true;
    }).catch(function () {}).then(function () { section.__dpBusy = false; });
  }
  function scan(force) { d.querySelectorAll("[data-doctor-pay-workspace]").forEach(function (s) { if (force || !s.__dpFilled) fill(s, force); }); }
  function refreshAll() { cache = {}; scan(true); }

  /* ---------- «حساب الطبيب» window ---------- */
  function overlay(title) {
    var o = d.createElement("div"); o.className = "dp-backdrop"; o.setAttribute("data-dp-modal", "");
    o.innerHTML = '<div class="dp-modal" role="dialog" aria-modal="true" aria-labelledby="dp-title"><header><h2 id="dp-title"></h2><button type="button" class="dp-x" aria-label="إغلاق">×</button></header><div class="dp-body"><p role="status">جاري التحميل…</p></div></div>';
    o.querySelector("h2").textContent = title; d.body.appendChild(o);
    function close() { o.remove(); }
    o.querySelector(".dp-x").onclick = close; o.addEventListener("click", function (e) { if (e.target === o) close(); });
    o.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
    o.querySelector(".dp-x").focus();
    return { el: o, body: o.querySelector(".dp-body"), close: close };
  }
  function invoiceTable(list, cut) {
    var part = {}; (cut || []).forEach(function (c) { if (Number(c.in_today) > 0) part[c.invoice_id] = c; });
    if (!list || !list.length) return '<p class="dp-muted">مفيش حالات مستحقة دلوقتي.</p>';
    var work = list.some(function (i) { return i.work_day; });
    function row(i) {
      /* owner 2026-12-07 «ادوس على اسم الحالة يطلع لي تفاصيلها»: the case name + RX open «تفاصيل الحجز» (reception-case-details.js) */
      var rxNo = /^RX-(\d+)$/.exec(String(i.reference || "")), CD = w.SSMPDCaseDetails;
      var name = esc(i.description) + ' <small class="dp-muted"><bdi dir="ltr">' + esc(i.reference) + "</bdi></small>";
      if (CD && (i.invoice_id || rxNo)) name = CD.link('data-case-invoice="' + esc(i.invoice_id || "") + '" data-case-no="' + esc(rxNo ? rxNo[1] : "") + '" data-case-at="' + esc(i.created_at || "") + '"', name);
      return "<tr><td>" + name + "</td><td>" + whenCell(i, i.created_at) + "</td><td>" + money(i.amount) + "</td><td><strong>" + money(i.fee) + "</strong>" + (part[i.invoice_id] ? '<small class="dp-muted dp-cut"> من ' + money(part[i.invoice_id].fee) + " — الباقي " + money(part[i.invoice_id].left_out) + " مش داخل النهارده</small>" : "") + "</td></tr>";
    }
    return '<table class="dp-table"><thead><tr><th>الحالة</th><th>' + (work ? "التاريخ والوردية" : "التاريخ") + "</th><th>قيمة الفاتورة</th><th>أتعاب الطبيب</th></tr></thead><tbody>" +
      (work ? byDay(list).map(function (g) { return '<tr class="dp-wd-row" data-dp-wd-group="' + esc(g.day) + '"><td colspan="4">' + groupHead(g.day, g.list, true) + "</td></tr>" + g.list.map(row).join(""); }).join("") : list.map(row).join("")) + "</tbody></table>";
  }
  /* owner 2026-12-07 (Dr. Dina 1,540 vs 2,000) + the owner's rule «الناس مش حاوية… اللي شغال الصبح غير اللي شغال بالليل، فلازم كل حاجة
     تبقى واضحة لأي حد جديد»: every number opens its cases, every case says WHY in one full sentence, «محجوز» (waiting for the patient)
     and «مخصوم» (money already paid on a case cancelled later) are separate, in different colours. Read only (mig 20261207750000). */
  function dm(v) { return v ? new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", day: "numeric", month: "long" }).format(new Date(v)) : ""; }
  function caseHead(i) { return [i.service || i.description || "حالة", dm(i.created_at)].filter(Boolean).join(" ") + " (" + (i.reference || "") + ")"; }
  function heldSentence(i) {
    var po = Number(i.patient_open) || 0, io = Number(i.insurer_open) || 0, ins = i.insurer ? "شركة " + i.insurer : "شركة التأمين", who, then;
    if (i.source === "finance" || i.patient_open == null) { who = "الفاتورة لسه ما اتدفعتش بالكامل"; then = "أول ما الفاتورة تتدفع"; }
    else if (po > 0 && io > 0) { who = "المريض لسه ما دفعش " + money(po) + " و" + ins + " لسه ما دفعتش " + money(io); then = "أول ما المريض و" + ins + " يدفعوا"; }
    else if (io > 0) { who = ins + " لسه ما دفعتش " + money(io); then = "أول ما " + ins + " تدفع"; }
    else { who = "المريض لسه ما دفعش " + money(po); then = "أول ما المريض يدفع"; }
    return caseHead(i) + " — " + who + " — أتعاب الدكتور " + money(i.fee) + " هتتصرف " + then + ".";
  }
  function overSentence(i) {
    var part = Number(i.fee_now) > 0;
    return caseHead(i) + " — الدكتور أخد أتعابه " + money(i.paid) + (i.paid_at ? " يوم " + dm(i.paid_at) : "") + "، وبعدين " + (part ? "جزء من الحالة اتلغى" : "الحالة اتلغت") +
      (i.voided_at ? " يوم " + dm(i.voided_at) : "") + (i.reason ? " لأن " + i.reason : "") + " — فالـ" + money(i.overpaid) + " دي بتتخصم من مستحقاته الجديدة.";
  }
  function ntSentence(i, ovTotal) {
    var why = ovTotal > 0 ? "الـ" + money(ovTotal) + " المخصومة اتشالت من فلوس الدكتور" : "فلوس الدكتور اللي ينفع تتصرف النهارده خلصت";
    return caseHead(i) + " — مستحق " + money(i.fee) + (Number(i.in_today) > 0 ? "، داخل منه النهارده " + money(i.in_today) + " بس، والباقي " + money(i.left_out) + " مش هيتصرف النهارده" : "، بس مش هيتصرف النهارده") +
      " لأن " + why + " — هيتصرف في الصرف الجاي.";
  }
  var KINDS = {
    held: { title: "المحجوز — مستني المرضى يدفعوا", cls: "is-held", list: function (r) { return r.held_cases || []; }, say: heldSentence },
    over: { title: "المخصوم — فلوس اتصرفت قبل كده على حالة اتلغت", cls: "is-over", list: function (r) { return r.overpaid_cases || []; }, say: overSentence },
    nt: { title: "مش داخل النهارده — هيتصرف في الصرف الجاي", cls: "is-nt", list: function (r) { return r.not_today || []; }, say: function (i, r) { return ntSentence(i, Number(r.overpaid_total) || 0); } }
  };
  function caseList(kind, r) {
    var K = KINDS[kind], CD = w.SSMPDCaseDetails, list = K.list(r);
    return '<section class="dp-cases ' + K.cls + '" data-dp-list-box="' + kind + '"><header><h3>' + esc(K.title) + '</h3><button type="button" class="dp-x dp-held-x" data-dp-list-x aria-label="قفل الحالات">✕</button></header>' +
      (list.length ? "<ul>" + list.map(function (i) {
        var open = CD && i.invoice_id && i.source !== "finance" ? CD.link('data-case-invoice="' + esc(i.invoice_id) + '" data-case-at="' + esc(i.created_at || "") + '"', "تفاصيل الحالة") : "";
        return '<li><p>' + esc(K.say(i, r)) + "</p>" + (i["case"] ? '<small class="dp-muted">' + esc(i["case"]) + "</small> " : "") + open + "</li>";
      }).join("") + "</ul>" : '<p class="dp-muted">مفيش حالات.</p>') + "</section>";
  }
  /* owner 2026-12-14 (mig 20261214220000): the cases the doctor gave up his fee on — fee 0 + «اتنازل عن أتعابه», how, who, when.
     Shown only; no amount above changes. */
  function waivedHtml(r) {
    var list = r.waived_cases || [];
    if (!list.length) return "";
    return '<details class="dp-details dp-waived" data-dp-waived><summary>اتنازل عن أتعابه (' + list.length + " حالة) — أتعابه عليها صفر</summary><ul>" + list.map(function (i) {
      return '<li data-dp-waived-case="' + esc(i.order_id) + '"><p><b class="dp-waived-flag">' + esc(i.flag || "اتنازل عن أتعابه") + "</b> — " + esc([i.service, dm(i.created_at)].filter(Boolean).join(" ")) +
        (i.reference ? " (" + esc(i.reference) + ")" : "") + (i["case"] ? " — " + esc(i["case"]) : "") + " — أتعاب الدكتور " + money(i.doctor_fee) +
        (Number(i.waived) > 0 ? "، والمريض أخد " + money(i.waived) + " خصم" : "") + "</p><small class=\"dp-muted\">" + esc(i.how || "") + (i.by ? " — " + esc(i.by) : "") + (i.at ? " — " + esc(dm(i.at)) : "") +
        (i.executed ? "" : " — لسه ما اتنفذتش") + "</small></li>";
    }).join("") + "</ul></details>";
  }
  /* done by this doctor, its visit not finished yet (20270103810000): the fee appears after «إنهاء الزيارة», so it is not in today's amount */
  function notFinishedHtml(r) {
    var list = r.not_finished || [];
    if (!list.length) return "";
    return '<details class="dp-details" data-dp-not-finished open><summary>خدمات نُفّذت ولم تُنهَ زيارتها (' + list.length + ")</summary><p class=\"dp-muted\">أتعابها غير محسوبة في مبلغ اليوم. أنهِ الزيارة أولًا، ثم افتح هذه الشاشة مرة أخرى.</p><ul>" + list.map(function (i) {
      return "<li><p>" + esc(i.service || "خدمة") + " — ملف " + esc(i.file_no || "—") + " · زيارة " + esc(i.visit_no || "—") + "</p></li>";
    }).join("") + "</ul></details>";
  }
  function sumOf(list, k) { return (list || []).reduce(function (t, i) { return t + Number(i[k] || 0); }, 0); }
  function whyBox(r) {
    var held = Number(r.held) || 0, ov = Number(r.overpaid_total) || 0, nt = sumOf(r.not_today, "left_out"), L = r.limit;
    if (!held && !ov && !nt) return "";
    var btn = function (kind, label, amount, n) { return '<button type="button" class="dp-why-btn ' + KINDS[kind].cls + '" data-dp-list="' + kind + '" aria-expanded="false">' + esc(label) + " <b>" + money(amount) + "</b> — شوف الحالات (" + n + ")</button>"; };
    return '<section class="dp-why" data-dp-why><h3>ليه اللي هيتصرف النهارده ' + money(r.payable) + "؟</h3>" +
      (L ? "<p>كل أتعاب الدكتور اللي لسه ما اتصرفتش " + money(L.balance) + (ov ? " (بعد ما اتخصم منها " + money(ov) + ")" : "") + "، ناقص المحجوز " + money(L.held) + " (حالات المرضى لسه ما دفعوهاش)، يفضل <b>" + money(L.cap) + "</b> تتصرف النهارده.</p>" : "") +
      (held ? btn("held", "محجوز لحد ما المرضى يدفعوا", held, (r.held_cases || []).length) : "") +
      (ov ? btn("over", "مخصوم: فلوس اتصرفت قبل كده على حالة اتلغت", ov, (r.overpaid_cases || []).length) : "") +
      (nt ? btn("nt", "مستحق بس مش داخل النهارده", nt, (r.not_today || []).length) : "") + "</section>";
  }
  function stateLine(r) {
    return { ready: "جاهز للصرف", pending: "معلّق — مستني اعتماد المدير المالي أو المدير العام أو السوبر أدمن", approved: (r.approved && (r.payouts || []).some(function (p) { return p.id === r.approved.id && p.auto; }) ? "صُرف تلقائي" : "اتعتمد") + " — سلّم الفلوس للدكتور واطبع الإيصال",
      paid: "تم الصرف", partial: "صرف جزئي — فيه جزء من حسابه لسه", nothing: "مفيش مبلغ مستحق دلوقتي", unlinked: "الدكتور مش مربوط بعقد أتعاب في الحسابات" }[r.state] || "";
  }
  /* «راجع قبل ما تطلب الصرف» (owner 2026-11-27, mig 20261127140000, help 329): every case with its price, what was removed first and the
     doctor share; «شيل الحالة» leaves a case for the next payout, «المبلغ» can only go LOWER, and any change needs a reason. The request
     still waits for the approver, who sees the change (reception_review). */
  function pct(fee, base) { return base > 0 ? Math.round(fee / base * 100) + "%" : ""; }
  function reviewHtml(r, list, other) {
    list = list || r.invoices || []; other = other || [];
    function rvRow(i) {
      var base = Number(i.amount) || 0, cut = Number(i.discount) || 0;
      return '<div class="dp-rv-row" data-dp-case="' + esc(i.invoice_id) + '" data-fee="' + esc(i.fee) + '"><span class="dp-rv-name">' + esc(i.description) + (i.patient ? " — " + esc(i.patient) : "") +
        '<small><bdi dir="ltr">' + esc(i.reference) + "</bdi> · " + esc(when(i.created_at)) + "</small>" + shiftLine(i) + midLine(i, i.created_at) + "</span>" +
        '<span class="dp-rv-num">' + money(i.gross != null ? i.gross : base) + (cut > 0 ? '<small class="dp-neg">خصم <bdi dir="ltr">−' + money(cut) + "</bdi></small>" : "") + "</span>" +
        '<span class="dp-rv-num"><b>' + money(i.fee) + "</b><small>" + esc(pct(Number(i.fee), base)) + (base ? " من " + money(base) : "") + "</small></span>" +
        '<button type="button" class="btn btn-sm dp-rv-x" data-dp-drop>✕ شيل الحالة</button></div>';
    }
    var work = list.concat(other).some(function (i) { return i.work_day; });
    var rows = work ? byDay(list).map(function (g) { return '<p class="dp-rv-head">' + groupHead(g.day, g.list, true) + "</p>" + g.list.map(rvRow).join(""); }).join("") : list.map(rvRow).join("");
    if (!list.length) rows = '<p class="dp-muted" data-dp-none>مفيش حالات في يوم الشغل ده — اختار من «اصرف حالات يوم فات» تحت.</p>';
    return '<section class="dp-review" data-dp-review><h3 class="dp-h">راجع قبل ما تطلب الصرف</h3><div class="dp-rv-list">' + rows + "</div>" + pastHtml(other) +
      '<p class="dp-muted">الحالة اللي بتتشال مبتضيعش: بتفضل للدكتور وتظهر في الصرف الجاي.</p>' +
      '<div class="dp-facts"><span>المحسوب للحالات دي: <b data-dp-kept>' + money(r.payable) + "</b></span><span>محجوز لحد ما المرضى يدفعوا: <b>" + money(r.held) + "</b></span><span>اتصرف النهارده: <b>" + money(r.paid_today) + "</b></span></div>" +
      '<div class="dp-rv-ask"><label>المبلغ اللي هتطلبه<input type="number" min="0.01" step="0.01" inputmode="decimal" data-dp-amount value="' + esc(r.payable) + '"></label>' +
      '<label>السبب (إجباري لو شلت حالة أو قللت المبلغ)<input type="text" maxlength="300" data-dp-reason placeholder="مثلاً: الدكتور هيستلم الباقي بكرة"></label>' +
      '<p class="dp-muted">مينفعش أكتر من المحسوب. الطلب بيروح للي بيعتمد، وهو شايف التعديل والسبب.</p></div></section>';
  }
  /* «اصرف حالات يوم فات»: the cases of the other work days, one day at a time; tick a case to add it to this request. A case left
     unticked stays the doctor's and shows in the next payout (the request sends it in «remove», like «✕ شيل الحالة»). */
  function pastHtml(other) {
    if (!other.length) return "";
    var days = byDay(other);
    return '<details class="dp-past" data-dp-past open><summary>اصرف حالات يوم فات <small>(' + other.length + " حالة في " + days.length + " يوم)</small></summary>" +
      '<label class="dp-past-pick">اختار يوم الشغل<select data-dp-past-day name="past_work_case_day" aria-label="يوم شغل فات">' + days.map(function (g) {
        var o = owners(g.list); return '<option value="' + esc(g.day) + '">' + esc(dayName(g.day, true)) + (o.length ? " — وردية " + esc(o.join(" / ")) : "") + " (" + g.list.length + " حالة لسه ما اتصرفتش)</option>"; }).join("") + "</select></label>" +
      days.map(function (g, n) {
        return '<div class="dp-past-day" data-dp-past-group="' + esc(g.day) + '"' + (n ? " hidden" : "") + ">" + g.list.map(function (i) {
          return '<label class="dp-ck is-off" data-dp-case="' + esc(i.invoice_id) + '" data-fee="' + esc(i.fee) + '" data-dp-past-case><input type="checkbox" data-dp-tick aria-label="' + esc(i.reference) + '">' +
            '<span>' + esc(i.description) + (i.patient ? " — " + esc(i.patient) : "") + ' <small class="dp-muted"><bdi dir="ltr">' + esc(i.reference) + "</bdi></small>" + whenCell(i, i.created_at) + "</span><b class=\"dp-fee\">" + money(i.fee) + "</b></label>";
        }).join("") + "</div>";
      }).join("") +
      '<p class="dp-muted">الحالات اللي هتعلّم عليها بتنضاف للطلب ده، وبتفضل مكتوب عليها يوم شغلها الأصلي في الطلب والإيصال. اللي مش متعلّم عليها بتفضل للدكتور وتظهر في الصرف الجاي.</p></details>';
  }
  function pickerHtml(r, rng) {
    var t = r.work_today, y = addDays(t, -1), mode = rng.mode, nowDay = cairoDay();
    function b(m, label) { return '<button type="button" class="' + (mode === m ? "on" : "") + '" data-dp-wd-mode="' + m + '" aria-pressed="' + (mode === m) + '">' + label + "</button>"; }
    return '<section class="dp-wd" data-dp-wd aria-label="يوم الشغل"><b>يوم الشغل:</b><div class="dp-wd-seg" role="group">' +
      b("today", "النهارده — " + esc(dayName(t, true))) + b("yesterday", "امبارح — " + esc(dayName(y, true))) + b("range", "من … لـ …") + "</div>" +
      '<div class="dp-wd-range"><label>من<input type="date" data-dp-wd-from aria-label="من يوم شغل" value="' + esc(rng.from) + '" max="' + esc(t) + '"></label><label>لـ<input type="date" data-dp-wd-to aria-label="لحد يوم شغل" value="' + esc(rng.to) + '" max="' + esc(t) + '"></label></div>' +
      '<p class="dp-wd-cap">' + (nowDay && nowDay !== t ? "الساعة دلوقتي <b>" + esc(when(new Date())) + "</b> بس الوردية لسه مفتوحة، فـ«النهارده» لسه <b>يوم الشغل " + esc(dayName(t)) + "</b> لحد ما الوردية تتقفل."
        : "يوم الشغل = يوم الوردية اللي الحالة اتعملت فيها، حتى لو عدّت نص الليل.") + "</p></section>";
  }
  /* «عهدة درج الاستقبال» (owner 2026-12-06): when the shift's cash cannot pay, the approval pays from the float envelope */
    function paySource(p) { var s = p && p.pay_source; if (s === "float") return '<p class="dp-note" data-dp-source="float">كاش الوردية مش كفاية — الاعتماد هيصرف من <b>عهدة الدرج</b> (الاستقبال يدفع من ظرف العهدة).</p>';
      if (s === "none") return '<p class="dp-note dp-warn" data-dp-source="none">كاش الوردية والعهدة مش كفاية للمبلغ ده — عدّل المبلغ أو اطلب تعويض العهدة الأول.</p>'; return ""; }
    function reviewNote(p) {
    var v = p && p.reception_review; if (!v) return "";
    return '<p class="dp-note dp-rv-note" data-dp-rv-note>الاستقبال عدّل الطلب: المحسوب ' + money(v.computed_full) + (v.removed && v.removed.length ? " — شال " + v.removed.length + " حالة (" + v.removed.map(function (x) { return esc(x.description || x.reference); }).join("، ") + ")" : "") +
      " — طلب " + money(v.requested_gross) + " · السبب: " + esc(v.note) + "</p>";
  }
  function open(ws, providerId, day) {
    var m = overlay("حساب الطبيب"), wsel = { mode: "today", from: "", to: "" }, lastToday = "";
    function range(today) {
      if (wsel.mode === "yesterday") { var y = addDays(today, -1); return { mode: "yesterday", from: y, to: y }; }
      if (wsel.mode === "range") { var f = wsel.from || today, t = wsel.to || today; if (f > t) { var x = f; f = t; t = x; } return { mode: "range", from: f, to: t }; }
      return { mode: "today", from: today, to: today };
    }
    function load() {
      var pl = { workspace_id: ws, provider_id: providerId, day: day };
      if (lastToday) { var g = range(lastToday); pl.work_from = g.from; pl.work_to = g.to; }
      return rpc("detail", pl).then(function (r) { draw(r); }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(e.message) + "</p>"; });
    }
    function draw(r) {
      m.el.querySelector("h2").textContent = "حساب الطبيب — " + (r.name || "");
      var cur = r.pending ? (r.payouts || []).find(function (p) { return p.id === r.pending.id; }) : r.approved ? (r.payouts || []).find(function (p) { return p.id === r.approved.id; }) : null;
      var work = !!r.work_today; if (work) lastToday = String(r.work_today).slice(0, 10);
      var rng = work ? range(lastToday) : null, all = r.invoices || [];
      var inR = function (i) { return !work || !i.work_day || (i.work_day >= rng.from && i.work_day <= rng.to); };
      var cases = all.filter(inR), other = all.filter(function (i) { return !inR(i); }), review = !(r.state === "pending" && cur) && !(r.state === "approved" && cur) && Number(r.payable) > 0 && !r.pending;
      var html = (work ? pickerHtml(r, rng) : "") + '<section class="dp-total is-' + esc(r.state) + '"><span>المستحق للصرف دلوقتي</span><strong>' + ((r.invoices || []).length ? '<button type="button" class="dp-pay-btn" data-dp-payable title="الحالات اللي هتتصرف">' + money(r.payable) + "</button>" : money(r.payable)) + "</strong><small>" + esc(stateLine(r)) + "</small></section>" +
        notFinishedHtml(r) + whyBox(r) +
        '<div class="dp-facts"><span>محجوز لحد ما المرضى يدفعوا: ' + (Number(r.held) > 0 && Array.isArray(r.held_cases) ? '<button type="button" class="dp-held-btn" data-dp-held aria-expanded="false" title="الحالات المحجوزة"><b>' + money(r.held) + "</b> — شوف الحالات (" + r.held_cases.length + ")</button>" : "<b>" + money(r.held) + "</b>") + "</span><span>اتصرف النهارده: <b>" + money(r.paid_today) + "</b></span></div>" +
        '<details class="dp-details"' + (work ? " open" : "") + '><summary>التفاصيل (' + cases.length + " حالة)</summary>" + invoiceTable(cases, r.not_today) + "</details>" +
        (other.length && !review ? '<details class="dp-details" data-dp-other><summary>حالات أيام شغل تانية (' + other.length + " حالة)</summary>" + invoiceTable(other, r.not_today) + "</details>" : "") +
        waivedHtml(r);
      var actions = "";
      if (r.state === "pending" && cur) actions += '<p class="dp-note">طلب ' + money(cur.gross) + " من " + esc(cur.requested_by) + " — " + esc(when(cur.created_at)) + "</p>" + reviewNote(cur) + (approver.is ? '<button type="button" class="btn" data-dp-approvals>افتح الاعتماد</button>' : "");
      else if (r.state === "approved" && cur) actions += '<p class="dp-note">' + (cur.auto ? "صُرف تلقائي — مطابق للسيستم: " + money(cur.gross) : "اتعتمد " + money(cur.gross) + " من " + esc(cur.reviewed_by)) + (cur.adjust_note ? " — اتعدّل: " + esc(cur.adjust_note) : "") + '</p>' + reviewNote(cur) + '<button type="button" class="btn" data-dp-print="' + esc(cur.id) + '">اطبع إيصال الاستلام</button><button type="button" class="btn btn-primary dp-go" data-dp-hand="' + esc(cur.id) + '">سلّمت الفلوس للدكتور</button>';
      else if (Number(r.payable) > 0 && !r.pending) actions += reviewHtml(r, cases, other) + '<button type="button" class="btn btn-primary dp-go" data-dp-request>اطلب صرف ' + money(r.payable) + "</button>";
      html += '<div class="dp-actions">' + actions + "</div>";
      var done = (r.payouts || []).filter(function (p) { return p.status === "approved"; });
      if (done.length) html += '<h3 class="dp-h">الصرف اللي اتعمل</h3><ul class="dp-list">' + done.map(function (p) {
        return '<li><div class="dp-po"><span><b>' + money(p.gross) + "</b>" + (p.handed_at ? ' · <span class="dp-ok">اتسلّم</span>' : ' · <span class="dp-warn">لسه ما اتسلّمش</span>') + (p.paid_from === "float" ? ' · <span class="dp-warn" data-dp-float>من ظرف العهدة</span>' : "") + "</span>" + whenCell(p, p.reviewed_at || p.created_at, true) + "</div><div class=\"dp-row-actions\">" +
          '<button type="button" class="btn btn-sm" data-dp-print="' + esc(p.id) + '">طباعة الإيصال</button>' +
          (p.handed_at ? (p.receipt_path ? '<button type="button" class="btn btn-sm" data-dp-view="' + esc(p.receipt_path) + '">عرض الإيصال الممضي</button>' : (w.SSMPDUploadBox ? '<button type="button" class="btn btn-sm dp-upload" data-dp-upbox="' + esc(p.id) + '">رفع الإيصال الممضي (اختياري)</button>' : '<label class="btn btn-sm dp-upload">رفع الإيصال الممضي (اختياري)<input type="file" accept="image/*,application/pdf" data-dp-upload="' + esc(p.id) + '" hidden></label>')) : "") + "</div></li>";
      }).join("") + "</ul>";
      m.body.innerHTML = html;
      /* owner 2026-12-07 «ندوس على ال 500 يفتح لي المحجوزة»: every number opens its cases (one list at a time, ✕ closes it) */
      function openList(kind, from) {
        var cur = m.body.querySelector("[data-dp-list-box]"), was = cur && cur.getAttribute("data-dp-list-box");
        if (cur) cur.remove(); m.body.querySelectorAll("[data-dp-list],[data-dp-held]").forEach(function (b) { b.setAttribute("aria-expanded", "false"); });
        if (was === kind) return;
        var holder = d.createElement("div"); holder.innerHTML = caseList(kind, r); var box = holder.firstChild;
        (m.body.querySelector("[data-dp-why]") || from.closest(".dp-facts") || from).insertAdjacentElement("afterend", box); from.setAttribute("aria-expanded", "true");
        box.querySelector("[data-dp-list-x]").onclick = function () { box.remove(); from.setAttribute("aria-expanded", "false"); from.focus(); };
      }
      m.body.querySelectorAll("[data-dp-list]").forEach(function (b) { b.onclick = function () { openList(b.getAttribute("data-dp-list"), b); }; });
      var heldBtn = m.body.querySelector("[data-dp-held]");
      if (heldBtn) heldBtn.onclick = function () { openList("held", heldBtn); };
      var payBtn = m.body.querySelector("[data-dp-payable]");
      if (payBtn) payBtn.onclick = function () { var det = m.body.querySelector(".dp-details"); if (det) { det.open = true; det.scrollIntoView({ block: "nearest" }); var sm = det.querySelector("summary"); if (sm) sm.focus(); } };
      var by = function (sel, fn) { m.body.querySelectorAll(sel).forEach(function (b) { b.onclick = function () { fn(b); }; }); };
      var rv = m.body.querySelector("[data-dp-review]"), reqBtn = m.body.querySelector("[data-dp-request]"), reqKey = uuid();
      function kept() { var t = 0; if (rv) rv.querySelectorAll("[data-dp-case]").forEach(function (row) { if (!row.classList.contains("is-off")) t += Number(row.getAttribute("data-fee")) || 0; }); return Math.round(t * 100) / 100; }
      function sync() { if (!rv || !reqBtn) return; var k = kept(), a = rv.querySelector("[data-dp-amount]"), v = Number(a.value);
        rv.querySelector("[data-dp-kept]").textContent = money(k); if (!(v > 0) || v > k || a.__auto) { a.value = k; a.__auto = true; v = k; }
        reqBtn.textContent = "اطلب صرف " + money(v); reqBtn.disabled = !(k > 0); autoWhy(); }
      /* the cases of other work days left unticked go back to the doctor's next payout: the reason is filled for the employee (editable);
         a case removed by hand («✕ شيل الحالة») still needs the employee's own reason */
      function autoWhy() {
        var why = rv && rv.querySelector("[data-dp-reason]"); if (!why || !rng) return;
        var past = rv.querySelectorAll("[data-dp-past-case].is-off").length, own = rv.querySelectorAll(".dp-rv-row.is-off").length;
        var txt = "صرف يوم الشغل " + (rng.from === rng.to ? dayName(rng.from) : "من " + dayName(rng.from) + " لـ " + dayName(rng.to)) + " — حالات الأيام التانية للصرف الجاي";
        if (past && !own && (!why.value.trim() || why.__auto)) { why.value = txt; why.__auto = true; }
        else if (why.__auto && (!past || own)) { why.value = ""; why.__auto = false; }
      }
      if (rv) {
        rv.querySelectorAll("[data-dp-drop]").forEach(function (b) { b.onclick = function () { var row = b.closest("[data-dp-case]"), off = row.classList.toggle("is-off");
          b.textContent = off ? "↺ رجّعها" : "✕ شيل الحالة"; reqKey = uuid(); sync(); }; });
        var amt = rv.querySelector("[data-dp-amount]"); amt.__auto = true; amt.oninput = function () { amt.__auto = false; reqKey = uuid(); var v = Number(amt.value); if (v > 0 && v <= kept()) reqBtn.textContent = "اطلب صرف " + money(v); };
        amt.onchange = function () { var v = Number(amt.value), k = kept(); if (!(v > 0) || v > k) { toast("المبلغ لازم يكون أكبر من صفر ومش أكتر من " + money(k), true); amt.__auto = true; } sync(); };
        rv.querySelector("[data-dp-reason]").oninput = function () { this.__auto = false; reqKey = uuid(); };
        rv.querySelectorAll("[data-dp-tick]").forEach(function (cb) { cb.onchange = function () { cb.closest("[data-dp-case]").classList.toggle("is-off", !cb.checked); reqKey = uuid(); sync(); }; });
        var pick = rv.querySelector("[data-dp-past-day]");
        if (pick) pick.onchange = function () { rv.querySelectorAll("[data-dp-past-group]").forEach(function (g) { g.hidden = g.getAttribute("data-dp-past-group") !== pick.value; }); };
        if (rng) sync();
      }
      m.body.querySelectorAll("[data-dp-wd-mode]").forEach(function (b) { b.onclick = function () { wsel.mode = b.getAttribute("data-dp-wd-mode");
        if (wsel.mode === "range") { var f = m.body.querySelector("[data-dp-wd-from]"), t = m.body.querySelector("[data-dp-wd-to]"); wsel.from = f && f.value || lastToday; wsel.to = t && t.value || lastToday; }
        load(); }; });
      m.body.querySelectorAll("[data-dp-wd-from],[data-dp-wd-to]").forEach(function (inp) { inp.onchange = function () {
        var f = m.body.querySelector("[data-dp-wd-from]").value, t = m.body.querySelector("[data-dp-wd-to]").value; if (!f && !t) return;
        wsel = { mode: "range", from: f || t, to: t || f }; load(); }; });
      function payload() {
        var pl = { workspace_id: ws, provider_id: providerId, expected: Number(r.payable) }; if (rng) { pl.work_from = rng.from; pl.work_to = rng.to; } if (!rv) return pl;
        var rm = [], k = kept(), v = Number(rv.querySelector("[data-dp-amount]").value), why = rv.querySelector("[data-dp-reason]").value.trim();
        rv.querySelectorAll("[data-dp-case].is-off").forEach(function (row) { rm.push(row.getAttribute("data-dp-case")); });
        if (!(k > 0)) throw Error("شلت كل الحالات — رجّع حالة على الأقل");
        if (!(v > 0) || v > k) throw Error("المبلغ لازم يكون أكبر من صفر ومش أكتر من " + money(k));
        var lower = Math.round(v * 100) < Math.round(k * 100);
        if (rm.length || lower) { if (why.length < 3) throw Error("اكتب السبب — ليه شلت حالة أو قللت المبلغ"); pl.remove = rm; if (lower) pl.gross = Math.round(v * 100) / 100; pl.note = why; }
        pl.expected = Math.round((lower ? v : k) * 100) / 100;   /* what the button shows: the server refuses the request if its own amount differs */
        return pl;
      }
      by("[data-dp-request]", function (b) {
        var pl; try { pl = payload(); } catch (e) { toast(e.message, true); return; }
        b.disabled = true; rpc("request", pl, reqKey).then(function (x) { toast(requestedText(x)); refreshAll(); load(); }).catch(function (e) { b.disabled = false; toast(e.message, true); if (/المبلغ اتغيّر/.test(e.message)) load(); }); });
      by("[data-dp-hand]", function (b) {
        if (!w.confirm("اتأكد إن الدكتور استلم الفلوس ومضى على الإيصال؟")) return;
        b.disabled = true; rpc("handover", { id: b.getAttribute("data-dp-hand") }).then(function () { toast("تم الصرف"); refreshAll(); load(); }).catch(function (e) { b.disabled = false; toast(e.message, true); }); });
      by("[data-dp-print]", function (b) { var p = (r.payouts || []).find(function (x) { return x.id === b.getAttribute("data-dp-print"); }); if (p) printReceipt(p, r); });
      by("[data-dp-view]", function (b) { viewReceipt(b.getAttribute("data-dp-view")); });
      by("[data-dp-approvals]", function () { m.close(); approvals(); });
      m.body.querySelectorAll("[data-dp-upload]").forEach(function (inp) { inp.onchange = function () { upload(inp.getAttribute("data-dp-upload"), inp.files && inp.files[0]).then(load); }; });
      by("[data-dp-upbox]", function (b) { var p = (r.payouts || []).find(function (x) { return x.id === b.getAttribute("data-dp-upbox"); }); if (p) upBox(p, r, load); });
    }
    load();
  }
  /* owner 2026-11-28 (mockup upload-unify.html): «رفع الإيصال الممضي» opens a small window with the same photo box as «تسجيل تحصيل»
     (📷 صوّر / 🖼 اختار صورة / لصق); the photo is named إيصال-طبيب_<doctor>_<amount>_<dd-mm>_<HH-MM>. Still optional. */
  function upBox(p, r, after) {
    var UB = w.SSMPDUploadBox, m = overlay("رفع الإيصال الممضي");
    m.body.innerHTML = '<form class="dp-upform" data-dp-upform novalidate><p class="dp-note">' + esc(r.name || p.doctor_name || "") + " — " + money(p.gross) + " (اختياري)</p>" +
      UB.html({ kind: "doctor", accept: "image/*,application/pdf", label: "صورة إيصال الطبيب الممضي", take: "📷 صوّر الإيصال", attr: "data-dp-upfile", wrap: 'data-ub-need="صوّر الإيصال الأول"' }) +
      '<p class="dp-error" data-dp-uperr role="alert" hidden></p><div class="dp-actions"><button type="submit" class="btn btn-primary" data-dp-upgo>ارفع الإيصال</button><button type="button" class="btn" data-dp-upcancel>إلغاء</button></div></form>';
    var box = m.body.querySelector("[data-ub]"), form = m.body.querySelector("form"), go = form.querySelector("[data-dp-upgo]"), err = form.querySelector("[data-dp-uperr]");
    box.__ubMeta = function () { return { label: r.name || p.doctor_name || "", amount: p.gross, fileNo: "" }; }; UB.bind(box);
    form.querySelector("[data-dp-upcancel]").onclick = m.close;
    form.addEventListener("submit", function (e) {
      e.preventDefault(); var file = box.querySelector("[data-dp-upfile]").files[0];
      if (!file) { err.textContent = "صوّر الإيصال أو اختار صورته الأول"; err.hidden = false; return; }
      err.hidden = true; go.disabled = true; go.textContent = "جاري الرفع…";
      upload(p.id, file).then(function (ok) { if (ok) { m.close(); if (after) after(); } else { go.disabled = false; go.textContent = "ارفع الإيصال"; } });
    });
    return m;
  }
  function upload(id, file) {
    if (!file) return Promise.resolve(false);
    if (file.size > 10 * 1024 * 1024) { toast("الملف أكبر من 10 ميجا", true); return Promise.resolve(false); }
    var ext = (/\.([a-z0-9]{2,5})$/i.exec(file.name || "") || [, "jpg"])[1].toLowerCase(), path = id + "/" + ((w.SSMPDUploadBox && w.SSMPDUploadBox.key(file)) || "receipt-" + Date.now() + "." + ext), c = db();
    return Promise.resolve(c.storage.from(BUCKET).upload(path, file, { upsert: false, contentType: file.type || undefined })).then(function (r) {
      if (r && r.error) throw Error(r.error.message); return rpc("receipt", { id: id, path: path });
    }).then(function () { toast("اترفع الإيصال"); return true; }).catch(function (e) { toast("تعذر رفع الإيصال: " + e.message, true); return false; });
  }
  function viewReceipt(path) {
    var c = db(); Promise.resolve(c.storage.from(BUCKET).createSignedUrl(path, 120)).then(function (r) { if (r.error) throw Error(r.error.message); w.open(r.data.signedUrl, "_blank", "noopener"); }).catch(function (e) { toast(e.message, true); });
  }
  function printReceipt(p, r) {
    /* owner 2026-11-19: letterhead look (docs/ui-references/PRINT-DOCUMENTS.md, mockup doctor-payout-receipt.html) */
    var win = w.open("", "_blank"); if (!win) { toast("اسمح بفتح النوافذ علشان تطبع", true); return; }
    var P = w.SSMPDPrint, list = p.invoices || [];
    var rows = list.map(function (i, n) { return "<tr><td>" + (n + 1) + '</td><td class="ltr">' + esc(i.reference) + '</td><td class="n">' + esc(i.description) + "</td><td>" + esc(i.basis || i.kind || "") + "</td><td>" + P.money(i.fee) + "</td></tr>"; });
    var body = P.title("إيصال استلام مستحقات طبيب", "رقم الصرف", p.reference) +
      P.meta([["الطبيب", r.name || p.doctor_name], ["القسم", r.department || p.department], ["التاريخ", P.stamp(p.reviewed_at || p.created_at), 1], ["طلبه", p.requested_by || p.created_by_name], ["اعتمده", p.reviewed_by], ["الخزينة", p.register_name]]) +
      P.table(["م", "الفاتورة", "الحالة / الخدمة", "البند", "المستحق"], rows, '<tr class="tot"><td colspan="4">إجمالي المصروف</td><td>' + P.money(p.gross) + "</td></tr>") +
      '<div class="sum"><div class="box"><h4>الصرف</h4>' + P.kv("المبلغ المستلم نقدًا", P.money(p.gross) + " ج.م", "big") + P.kv("المبلغ بالحروف", esc(P.words(p.gross))) + "</div>" +
      '<div class="box"><h4>إقرار</h4><p>استلمت أنا ' + esc(r.name || p.doctor_name || "") + " المبلغ ده قيمة أتعابي عن الحالات الموضحة.</p></div></div>" +
      P.sig([["توقيع الطبيب (المستلم)", "الاسم والتوقيع"], ["توقيع موظف الاستقبال", p.requested_by || ""], ["ختم المركز", ""]]) +
      '<div class="note">الأسعار بالجنيه المصري. كل بند مربوط بفاتورة الزيارة.</div>';
    P.open(P.documentHtml("إيصال صرف " + (p.reference || ""), list.length > 12 ? P.flow(body) : P.page(body)), win);
  }

  /* owner 2026-12-24 (mig 20261224110000): the amount equals the system's → paid at once, the window opens on «سلّمت الفلوس للدكتور» */
  function requestedText(x) {
    if (x && x.auto && x.status === "approved") return "المبلغ مطابق للسيستم — سلّم " + money(x.gross) + " للدكتور" + (x.paid_from === "float" ? " من ظرف العهدة" : "");
    return (x && x.auto_reason === "edited" ? "اتغيّر عن حساب السيستم — " : x && x.auto_reason === "figures" ? "رقم الدكتور في الحسابات مختلف عن الاستقبال — " : "") + "اتطلب الصرف وهو معلّق لحد الاعتماد";
  }

  /* ---------- approvers ---------- */
  function approvals() {
    var m = overlay("طلبات صرف حسابات الأطباء");
    function load() { return rpc("pending_list", {}).then(function (r) { approver.items = (r && r.items) || []; badge(); draw(r || {}); }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(e.message) + "</p>"; }); }
    function draw(r) {
      var items = approver.items;
      if (!items.length) { m.body.innerHTML = '<p class="dp-muted">مفيش طلبات معلّقة.</p>'; return; }
      m.body.innerHTML = items.map(function (p) {
        return '<article class="dp-card" data-dp-item="' + esc(p.id) + '"><header><h3>' + esc(p.doctor_name) + '</h3><strong>' + money(p.gross) + "</strong></header>" +
          '<p class="dp-muted">طلبه ' + esc(p.requested_by) + " — " + esc(when(p.created_at)) + "</p>" + (p.work_day ? '<p class="dp-muted">' + shiftLine(p) + "</p>" : "") + reviewNote(p) + paySource(p) +
          '<details class="dp-details"><summary>التفاصيل (' + (p.invoices || []).length + " حالة)</summary>" + invoiceTable(p.invoices) + "</details>" +
          '<div class="dp-approve"><label>المبلغ<input type="number" min="0.01" step="0.01" value="' + esc(p.gross) + '" data-dp-gross></label><label>ملاحظة / سبب التعديل أو الرفض<input type="text" maxlength="200" data-dp-note></label></div>' +
          '<div class="dp-actions"><button type="button" class="btn btn-primary dp-ok-btn" data-dp-approve>اعتماد الصرف</button><button type="button" class="btn dp-reject" data-dp-reject>رفض</button></div></article>';
      }).join("");
      m.body.querySelectorAll("[data-dp-item]").forEach(function (card) {
        var id = card.getAttribute("data-dp-item"), g = card.querySelector("[data-dp-gross]"), n = card.querySelector("[data-dp-note]");
        card.querySelector("[data-dp-approve]").onclick = function () {
          var b = this; b.disabled = true; var pl = { id: id, note: n.value };
          var item = items.find(function (x) { return x.id === id; }); if (Number(g.value) !== Number(item.gross)) pl.gross = Number(g.value);
          rpc("approve", pl).then(function () { toast("اتعتمد الصرف"); refreshAll(); load(); }).catch(function (e) { b.disabled = false; toast(e.message, true); });
        };
        card.querySelector("[data-dp-reject]").onclick = function () {
          var b = this; b.disabled = true;
          rpc("reject", { id: id, note: n.value }).then(function () { toast("اترفض الطلب"); refreshAll(); load(); }).catch(function (e) { b.disabled = false; toast(e.message, true); });
        };
      });
    }
    load();
  }
  function badge() {
    var el = d.querySelector("[data-dp-badge]"), n = approver.items.length;
    if (!approver.is || !n) { if (el) el.remove(); return; }
    if (!el) { el = d.createElement("button"); el.type = "button"; el.className = "dp-badge"; el.setAttribute("data-dp-badge", ""); el.onclick = approvals; d.body.appendChild(el); }
    el.innerHTML = '<span aria-hidden="true">₤</span> صرف أطباء <b>' + n + "</b>"; el.setAttribute("aria-label", n + " طلب صرف حساب طبيب مستني الاعتماد");
    place(el);
  }
  function place(el) {
    var top = w.innerHeight, H = w.innerHeight;
    Array.prototype.forEach.call(d.body.querySelectorAll("body *"), function (n) {
      if (n === el || el.contains(n) || n.closest("[data-dp-modal],[data-shift-reminder]")) return;
      var cs = w.getComputedStyle(n); if (cs.position !== "fixed" || cs.display === "none") return;
      var r = n.getBoundingClientRect(); if (!r.width || r.left > 160 || r.bottom < H - 320 || r.height > 200) return;
      top = Math.min(top, r.top);
    });
    el.style.bottom = (top < H ? Math.round(H - top + 12) : 20) + "px";
  }
  function pollApprovals() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin;
    if (!a || !db() || approver.busy || (approver.known && !approver.is && approver.admin === a.id) || Date.now() - approver.last < 60000) return;
    approver.busy = true; approver.last = Date.now(); approver.admin = a.id;
    rpc("pending_list", {}).then(function (r) { approver.known = true; approver.is = !!(r && r.approver); approver.items = (r && r.items) || []; badge(); })
      .catch(function () {}).then(function () { approver.busy = false; });
  }

  w.SSMPDDoctorPayout = { open: open, approvals: approvals, refresh: refreshAll, _scan: scan, _poll: function () { approver.last = 0; pollApprovals(); } };
  if (w.MutationObserver) new w.MutationObserver(function () { scan(false); }).observe(d.documentElement, { childList: true, subtree: true });
  w.setInterval(function () { scan(true); pollApprovals(); }, 60000);
  w.setTimeout(pollApprovals, 4000);
})(window, document);
