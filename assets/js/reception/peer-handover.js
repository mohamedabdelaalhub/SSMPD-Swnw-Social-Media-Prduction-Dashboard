/* «تسليم تحصيل لزميل» (owner 2026-11-18). Server: public.clinic_finance_peer_handover(action, payload, token).
 *   openSend()  : the sender picks a colleague with an open shift and hands part of the collected cash, or ends the shift and hands all of it
 *                 (denomination count). Nothing moves until the colleague confirms.
 *   incoming    : polled every minute; the receiver sees «فلان عايز يسلّمك …», counts and presses «استلمت» (exact amount) or «رفض» (reason).
 * Entry points: the shift safe (reception-shift-reminder.js) and SSMPDPeerHandover.openSend().
 * Main treasury (20261122010000, owner «طبقه» 2026-11-21): when a main-treasury shift is open, 'options' returns `main` and the modal offers
 *   «الخزينة الرئيسية — <الاسم>» first. That choice does NOT use the peer path: it calls the existing clinic_finance_treasury_command
 *   ('end_shift' with the count, or 'transfer_request' for a part). The main custodian approves from «الخزائن والورديات». */
(function (w, d) {
  "use strict";
  var ZERO_NOTE = "لا يوجد تحصيل اليوم", POLL_MS = 60000, DEN = ["200", "100", "50", "20", "10", "5", "1", "0.5", "0.25"], state = { busy: false, last: 0, seen: {}, nudged: {} };
  function rpc(action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(Error("الاتصال مش جاهز"));
    return Promise.resolve(c.rpc("clinic_finance_peer_handover", { p_action: action, p_payload: payload || {}, p_token: token || null })).then(function (r) {
      if (r && r.error) throw Error(r.error.message || "تعذر التنفيذ"); return r ? r.data : null;
    });
  }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random(); }
  function esc(v) { return String(v == null ? "" : v).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function money(v){return window.SSMPDMoney.format(v,{unit:'ج.م',locale:'ar-EG-u-nu-latn'});}
  /* blind count: the server withholds `available` (null/undefined) — say so in words instead of «0 ج.م» (staff request #4) */
  function availLine(v, lead) { return v == null ? 'المبلغ المتاح للتسليم غير معروض بنظام العدّ الأعمى — عُدّ النقدية التي معك واكتب ما عددته.' : lead + ' <b>' + money(v) + '</b>.'; }
  function maxAttr(v) { return v == null ? '' : ' max="' + esc(v) + '"'; }
  function toast(m) { if (w.SSMPDToast) w.SSMPDToast.show(m); }
  function close(box) { if (box && box.parentNode) box.parentNode.removeChild(box); }
  function shell(title, body, attr) {
    var box = d.createElement("div"); box.className = "shift-reminder-backdrop peer-handover"; box.setAttribute(attr, "");
    // ✕ on every peer-handover window (owner rule 10, 2026-12-02 drawer audit: it closed only through «إلغاء» / «تمام»)
    box.innerHTML = '<div class="shift-reminder is-open" role="dialog" aria-modal="true" style="position:relative"><button type="button" class="modal-close peer-x" aria-label="إغلاق" data-peer-x style="position:absolute;top:10px;inset-inline-end:12px">✕</button><h2></h2>' + body + '<p class="peer-status" role="status"></p></div>';
    box.querySelector("h2").textContent = title; d.body.appendChild(box);
    box.querySelector("[data-peer-x]").onclick = function () { close(box); };
    box.addEventListener("keydown", function (e) { if (e.key === "Escape") close(box); });
    return box;
  }
  function status(box, m) { box.querySelector(".peer-status").textContent = m || ""; }

  function stopped(e) { if (!(e && e.cancelled)) toast((e && e.message) || "تعذر فتح التسليم"); }

  function openSend(opts) {
    opts = opts || {};
    if (d.querySelector("[data-peer-send]")) return Promise.resolve();
    /* «خدمات مفتوحة عندك» before the handover (owner 2026-12-17, mockup #1542) — soft warning; loads with its screen */
    if (!opts._gm && w.SSMPDLazy && w.SSMPDReception && w.SSMPDReception.ctx) {
      var again = function () { var o2 = {}; for (var k in opts) o2[k] = opts[k]; o2._gm = true; return openSend(o2); };
      return w.SSMPDLazy.script(['assets/js/reception/reception-got-money.js?v=h-f2ae4abd96df']).then(function () {
        return new Promise(function (ok) { w.SSMPDGotMoney.beforeHandover(function () { ok(again()); }); });
      }, again);
    }
    /* «الظرف قبل العدّ» (2026-12-25): an end-of-shift window opens after the platforms' envelope is set aside, so every figure in it is without the envelope */
    if (opts.mode === "end" && !opts._env && w.SSMPDPlatformShare) return w.SSMPDPlatformShare.before().then(function (env) { var o3 = {}; for (var k in opts) o3[k] = opts[k]; o3._env = env; return openSend(o3); }, stopped);
    /* which «مريم»? (owner bug 2026-12-18): the intermediate treasury is named + first; if its holder has no open shift the screen says so
       (public.clinic_finance_intermediate_holder, 20261218110000 — read-only; an older server just skips the line) */
    var holderP = Promise.resolve(w.SSMPDDb && w.SSMPDDb.client ? w.SSMPDDb.client.rpc("clinic_finance_intermediate_holder", {}) : null)
      .then(function (x) { return x && !x.error ? x.data : null; }, function () { return null; });
    return Promise.all([rpc("options"), rpc("inbox"), holderP]).then(function (r) {
      var o = r[0] || {}, mine = (r[1] && r[1].outgoing) || [], holder = r[2] || null;
      if (!o.shift) { var b0 = shell("تسليم تحصيل لزميل", '<p>لازم تكون فاتح وردية تحصيل علشان تسلّم منها.</p><div class="shift-reminder-actions"><button type="button" class="btn" data-peer-close>تمام</button></div>', "data-peer-send"); b0.querySelector("[data-peer-close]").onclick = function () { close(b0); }; return; }
      var cols = opts.only === "main" ? [] : (o.colleagues || []).filter(function (c) { return opts.only !== "inter" || c.intermediate; }).sort(function (a, b) { return (b.intermediate ? 1 : 0) - (a.intermediate ? 1 : 0); }), main = opts.only === "peer" || opts.only === "inter" ? null : (o.main || null);
      var interOpen = cols.some(function (c) { return c.intermediate; });
      var interOff = opts.only !== "main" && holder && holder.register && !holder.open && !interOpen
        ? '<p class="peer-inter-off" data-peer-inter-off>«' + esc(holder.register) + '» (الخزنة الوسيطة' + (holder.holder ? ' — ' + esc(holder.holder) : '') + ') مش في القايمة: ' + esc(holder.holder || 'أمينتها') + ' لازم تفتح ورديتها الأول. ما تسلّمش لحد تاني بنفس الاسم.</p>' : '';
      var body = '<p>من وردية «' + esc(o.shift.register) + '» — <span data-peer-avail>' + availLine(o.shift.available, 'الكاش المتاح للتسليم:') + '</span> الفلوس مش هتتنقل غير لما زميلك يعدّها ويدوس «استلمت».</p>' +
        (mine.length ? '<div class="peer-pending">' + mine.map(function (h) { return '<p>تسليم معلّق لـ ' + esc(h.to_name) + ': <b>' + money(h.amount) + '</b> <button type="button" class="btn" data-peer-cancel="' + esc(h.id) + '">إلغاء التسليم</button></p>'; }).join("") + '</div>' : '') +
        (main || opts.only === "peer" || opts.only === "inter" ? '' : '<p class="peer-main-off">وردية الخزينة الرئيسية مش مفتوحة دلوقتي، فمش هتظهر في القايمة. لو عايز تسلّم للرئيسية خلّي المسؤول يفتح ورديتها الأول.</p>') +
        interOff + (cols.length || main ? '<form data-peer-form class="peer-form" autocomplete="off"><label>سلّم لـ<select name="to" required><option value="">اختار زميلك أو الخزينة الرئيسية</option>' +
          (function (opt) { return cols.filter(function (c) { return c.intermediate; }).map(opt).join("") + (main ? '<option value="main">' + esc(main.register || 'الخزينة الرئيسية') + ' — ' + esc(main.name) + '</option>' : '') + cols.filter(function (c) { return !c.intermediate; }).map(opt).join(""); })(function (c) { return '<option value="' + esc(c.shift_id) + '"' + (c.intermediate ? ' data-peer-inter' : '') + '>' + (c.intermediate ? '★ ' + esc(c.register) + ' (الخزنة الوسيطة) — ' + esc(c.name) : esc(c.name) + ' — ' + esc(c.register)) + '</option>'; }) + '</select></label>' +
          '<p class="peer-main-hint" data-peer-main-hint hidden>التسليم للخزينة الرئيسية بيروح لـ ' + esc(main ? main.name : '') + '، وهو اللي يعدّ ويضغط «استلمت النقد فعليًا — اعتماد» من «الخزائن والورديات». الفلوس بتفضل في عهدتك لحد ما يعتمد.</p>' +
          '<label class="peer-mode"><input type="radio" name="mode" value="part" checked> جزء من التحصيل (وأكمّل ورديتي)</label>' +
          '<label class="peer-mode"><input type="radio" name="mode" value="end"> إنهاء ورديتي وتسليم كل الكاش</label>' +
          '<label data-peer-amount>المبلغ<input name="amount" type="number" min="0.01" step="0.01"' + maxAttr(o.shift.available) + '></label>' +
          '<div data-peer-counts hidden><div data-pcu-host hidden></div>' + (o.shift.expected != null ? '<p class="fc-expect" data-peer-expected style="margin:0 0 8px;padding:8px 12px;border-radius:10px;background:#FFF3E0;color:#16212E">المفروض في الدرج: <b>' + money(o.shift.expected) + '</b></p>' : '') + '<p>عدّ الكاش اللي معاك فئة فئة:</p><div class="fc-counts">' + DEN.map(function (n) { return '<label>فئة ' + n + '<input name="c' + n + '" type="number" min="0" step="1" value="0"></label>'; }).join("") + '</div><p data-peer-total></p><p data-peer-gap role="status" hidden></p><p class="fc-note" data-peer-zero hidden>الدرج فاضي؟ ينفع تقفل بصفر للخزينة الرئيسية أو للخزينة الوسيطة بس — اكتب السبب في الملاحظة، والفرق بيروح للمراجعة من غير خصم.</p></div>' +
          (w.SSMPDInstapay ? '<p class="peer-instapay">حوّلت جزء من الكاش بانستاباي لحساب الشركة؟ <button type="button" class="btn" data-peer-instapay>+ توريد بانستاباي</button></p>' : '') +
          '<label><span data-peer-note-label>ملاحظة (اختياري)</span><input name="note" maxlength="500"></label>' +
          '<div class="shift-reminder-actions"><button type="submit" class="btn btn-primary">سلّم</button><button type="button" class="btn" data-peer-close>إلغاء</button></div></form>'
          : '<p>مفيش زميل فاتح وردية دلوقتي. زميلك لازم يفتح ورديته الأول.</p><div class="shift-reminder-actions"><button type="button" class="btn" data-peer-close>تمام</button></div>');
      var box = shell(opts.only === "main" ? "تسليم للخزينة الرئيسية" : opts.only === "inter" ? "تسليم للخزينة الوسيطة" : opts.only === "peer" ? "تسليم التحصيل لزميل" : "تسليم تحصيل لزميل", body, "data-peer-send");
      Array.prototype.forEach.call(box.querySelectorAll("[data-peer-close]"), function (b) { b.onclick = function () { close(box); }; });
      Array.prototype.forEach.call(box.querySelectorAll("[data-peer-cancel]"), function (b) {
        b.onclick = function () { b.disabled = true; rpc("cancel", { id: b.getAttribute("data-peer-cancel") }, uuid()).then(function () { close(box); toast("اتلغى التسليم"); openSend(); }, function (e) { b.disabled = false; status(box, e.message); }); };
      });
      /* «توريد بانستاباي» (20261205470000): record the transfer first (the drawer cash drops), then come back and hand over the rest */
      Array.prototype.forEach.call(box.querySelectorAll("[data-peer-instapay]"), function (b) { b.onclick = function () { close(box); w.SSMPDInstapay.cashier({ onDone: function () { openSend(opts); }, onClose: function () { openSend(opts); } }); }; });
      var f = box.querySelector("[data-peer-form]"); if (!f) return;
      /* owner 2026-12-23 «خلّي المبلغ المتوقع يظهر للكاشير وقت التسليم» (20270103800000): what should be left in the drawer, and the difference while counting.
         An older server sends no `expected`: nothing extra is shown */
      function paintGap() {
        var g = f.querySelector('[data-peer-gap]'), t = total(), x = o.shift.expected == null ? null : Number(o.shift.expected), k = x === null ? 0 : Math.round((t - x) * 100) / 100;
        g.hidden = x === null || !(t > 0); g.innerHTML = k === 0 ? 'مظبوط ✓' : (k < 0 ? 'ناقص ' : 'زيادة ') + '<b>' + money(Math.abs(k)) + '</b>'; g.style.color = k === 0 ? '#1b7a43' : '#a33a00';
      }
      /* 20261213920000 (owner 2026-12-13): an empty drawer may end with 0 to the main treasury OR to an intermediate register (Mariam) */
      function zeroOk() { var v = f.elements.to.value, op = f.elements.to.selectedOptions && f.elements.to.selectedOptions[0]; return v === "main" || !!(op && op.hasAttribute("data-peer-inter")); }
      function total() { return DEN.reduce(function (n, k) { return n + Number(k) * (Math.max(0, Math.floor(+f.elements["c" + k].value || 0))); }, 0); }
      function sync() {
        var end = f.elements.mode.value === "end"; f.querySelector("[data-peer-counts]").hidden = !end; f.querySelector("[data-peer-amount]").hidden = end;
        if (end && w.SSMPDPlatformShare && !env) { f.querySelector("[data-peer-counts]").hidden = true; return aside(); }
        f.elements.amount.required = !end; f.querySelector("[data-peer-total]").textContent = "الإجمالي: " + money(total()); paintGap();
        f.querySelector("[data-peer-main-hint]").hidden = f.elements.to.value !== "main";
        var zero = end && zeroOk() && !(total() > 0); f.querySelector("[data-peer-zero]").hidden = !zero;
        var toInter = !!(f.elements.to.selectedOptions && f.elements.to.selectedOptions[0] && f.elements.to.selectedOptions[0].hasAttribute("data-peer-inter")), nf = f.elements.note;
        /* zero to the intermediate: the 5-character reason the server needs is filled in (once; the cashier may change it) */
        if (zero && toInter && !nf.value.trim() && !nf.__zeroFilled) { nf.value = ZERO_NOTE; nf.__zeroFilled = true; }
        else if (!zero && nf.__zeroFilled) { if (nf.value === ZERO_NOTE) nf.value = ""; nf.__zeroFilled = false; }
        f.querySelector("[data-peer-note-label]").textContent = zero && toInter ? "السبب (إجباري لو الدرج فاضي — مكتوب تلقائيًا، ويمكنك تعديله)" : zero ? "السبب (إجباري لو الدرج فاضي)" : "ملاحظة (اختياري)";
      }
      /* «الظرف قبل العدّ»: the first time «إنهاء ورديتي» is picked, the envelope comes before the count. Going back returns to «جزء من التحصيل» */
      var env = opts._env || null, asking = false;
      function paintEnv(x) { env = x; f.querySelector("[data-pcu-host]").innerHTML = w.SSMPDPlatformShare.line(x.total); f.querySelector("[data-pcu-host]").hidden = !(Number(x.total) > 0); }
      function fresh() { return rpc("options").then(function (n) { if (!n || !n.shift) return; o.shift.available = n.shift.available; if (n.shift.expected != null) { o.shift.expected = n.shift.expected; var ex = f.querySelector('[data-peer-expected] b'); if (ex) ex.textContent = money(n.shift.expected); paintGap(); } box.querySelector("[data-peer-avail]").innerHTML = availLine(o.shift.available, 'الكاش المتاح للتسليم:'); if (o.shift.available != null) f.elements.amount.max = o.shift.available; }, function () {}); }
      function aside() {
        if (asking) return; asking = true;
        w.SSMPDPlatformShare.before(o.shift.id).then(function (x) { asking = false; paintEnv(x); sync(); if (x.handed) return fresh(); },
          function (e) { asking = false; f.querySelector('input[name=mode][value=part]').checked = true; sync(); stopped(e); });
      }
      if (env) paintEnv(env);
      if (opts.mode === "end") { var em = f.querySelector('input[name=mode][value=end]'); if (em) em.checked = true; }   // «سلّم» from «أقفل الوردية» (reception-shift-handovers.js)
      if ((opts.to === "main" || opts.only === "main") && main) f.elements.to.value = "main";   // opened from a «سلّم الكاش» nudge / «تسليم للخزينة الرئيسية»
      else if (opts.only === "peer" && cols.length === 1) f.elements.to.value = cols[0].shift_id;
      else if (opts.only === "inter" && cols.length) f.elements.to.value = cols[0].shift_id;   // «سلّم للخزينة الوسيطة» (owner 2026-12-19): every drawer, zero included
      f.addEventListener("change", sync); f.addEventListener("input", sync); sync();
      var token = uuid(), peerOk = false;
      f.addEventListener("change", function (e) { if (e.target === f.elements.to) { peerOk = false; var c0 = box.querySelector("[data-peer-confirm]"); if (c0) c0.remove(); } });
      f.onsubmit = function (e) {
        e.preventDefault(); if (state.busy) return; var end = f.elements.mode.value === "end", p = { from_shift: o.shift.id, to_shift: f.elements.to.value, note: f.elements.note.value };
        if (end) { var counts = {}; DEN.forEach(function (k) { counts[k] = Math.max(0, Math.floor(+f.elements["c" + k].value || 0)); }); p.end_shift = true; p.counts = counts; if (!(total() > 0)) {
            /* owner «اعمل تعديل التسليم بصفر» 2026-11-25: an EMPTY drawer can end its shift to the main treasury with 0 + a written reason
               (server end_shift already handles 0: shift → submitted, the difference goes to «فروق الخزينة», no transfer). Never to a colleague. */
            if (!zeroOk()) { status(box, "اكتب الكاش اللي معاك — ولو الدرج فاضي اختار «الخزينة الرئيسية» أو الخزينة الوسيطة واكتب السبب"); return; }
            if ((p.note || "").trim().length < 5) { status(box, "الدرج فاضي؟ اكتب السبب في الملاحظة (مثلاً: الفلوس اتسلمت قبل كده) وبعدين دوس سلّم"); f.elements.note.focus(); return; }
          } }
        else p.amount = Number(f.elements.amount.value);
        /* end of shift to a plain reception colleague (not the main, not the intermediate) — ask once (owner bug 2026-12-18: two «مريم») */
        var op = f.elements.to.selectedOptions && f.elements.to.selectedOptions[0];
        if (end && f.elements.to.value !== "main" && op && !op.hasAttribute("data-peer-inter") && !peerOk) {
          var cf = box.querySelector("[data-peer-confirm]");
          if (!cf) { cf = d.createElement("div"); cf.className = "peer-confirm"; cf.setAttribute("data-peer-confirm", ""); f.querySelector(".shift-reminder-actions").before(cf); }
          cf.innerHTML = '<p><b>متأكد؟ دي مش الخزنة الوسيطة.</b> «' + esc(op.textContent) + '» زميل استقبال — كل كاش ورديتك هيروح له هو.</p>' +
            '<div class="shift-reminder-actions"><button type="button" class="btn btn-primary" data-peer-confirm-yes>أيوه سلّم له</button><button type="button" class="btn" data-peer-confirm-no>لأ، رجوع</button></div>';
          cf.querySelector("[data-peer-confirm-no]").onclick = function () { cf.remove(); f.elements.to.focus(); };
          cf.querySelector("[data-peer-confirm-yes]").onclick = function () { cf.remove(); peerOk = true; f.onsubmit({ preventDefault: function () {} }); };
          return;
        }
        peerOk = false;
        /* a share that became due while counting: aside too, then count again (the server would take it inside the closing and leave a false surplus) */
        if (end && w.SSMPDPlatformShare && !p.__pcu) { state.busy = true; status(box, "ثواني…");
          w.SSMPDPlatformShare.again(o.shift.id).then(function () { p.__pcu = true; state.busy = false; status(box, ""); rest(); },
            function (e2) { state.busy = false; status(box, e2.message); if (e2.env) { paintEnv(e2.env); fresh(); } }); return; }
        rest();
        function rest() {
        /* 20261125110000 «جرد الوردية»: review the count + blind «عدّ تاني» before ending the shift */
        if (end && w.SSMPDCountCheck && !p.__cc) { state.busy = true; w.SSMPDCountCheck.gate(o.shift.id, p.counts, p.note).then(function (n) { p.note = n; p.__cc = true; state.busy = false; proceed(); }, function (e2) { state.busy = false; status(box, e2.message); }); return; }
        proceed();
        }
        function proceed() { delete p.__cc; delete p.__pcu;
        state.busy = true; status(box, "جاري التسليم…");
        if (f.elements.to.value === "main") {
          var cmd = end ? ["end_shift", { shift_id: o.shift.id, counts: p.counts, note: p.note }]
            : ["transfer_request", { from_shift: o.shift.id, to_register: main.register_id, amount: p.amount, reference: "HO-" + new Date().toISOString().slice(0, 16).replace(/[-:T]/g, ""), reason: (p.note || "").trim().length >= 3 ? p.note.trim() : "تسليم تحصيل للخزينة الرئيسية" }];
          Promise.resolve(w.SSMPDDb.financeTreasuryCommand(cmd[0], cmd[1], token)).then(function (r) {
            close(box); toast(end && !(total() > 0) ? "ورديتك اتقفلت بصفر — الفرق راح للمراجعة في «فروق الخزينة»، ومحدش بيتخصم منه تلقائي" : "اتبعت للخزينة الرئيسية — مستني " + main.name + " يعدّ ويأكد الاستلام" + (end ? " (" + money(total()) + ")" : " (" + money(p.amount) + ")"));
            if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh();
            if (!end) askClose(o.shift.id, main.name, p.amount);
          }, function (err) { status(box, (err && err.message) || "تعذر التسليم"); }).then(function () { state.busy = false; });
          return;
        }
        rpc("request", p, token).then(function (h) { close(box); toast(Number(h.amount) === 0 ? "اتبعت لـ " + h.to_name + " إن ورديتك انتهت بصفر — مستني يأكد الاستلام، ومفيش فلوس بتتنقل" : "اتبعت لـ " + h.to_name + " — مستني يأكد الاستلام (" + money(h.amount) + ")"); if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh(); if (!end && Number(h.amount) > 0) askClose(o.shift.id, h.to_name, h.amount); },
          function (err) { status(box, err.message); }).then(function () { state.busy = false; });
        }
      };
    }).catch(function (e) { toast(e.message || "تعذر فتح التسليم"); });
  }

  /* «أقفل الوردية / كمّل الوردية» right after a handover that did not end the shift (owner «موافق» 2026-12-18, mockup
     handed-shift-status.html @4c8f5eba) — reception-shift-handovers.js loads with this step */
  function askClose(shiftId, toName, amount) {
    function go() { w.SSMPDShiftHandovers.afterSend({ shiftId: shiftId, toName: toName, amount: amount,
      reopen: function (end) { openSend(end ? { mode: "end" } : {}); }, onClosed: function () { if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh(); } }); }
    if (w.SSMPDShiftHandovers) { go(); return; }
    if (w.SSMPDLazy) w.SSMPDLazy.script(["assets/js/reception/reception-shift-handovers.js?v=h-efb90032ac95"]).then(function () { if (w.SSMPDShiftHandovers) go(); }, function () {});
  }

  /* BLIND RECEIPT (owner decision, Finance 5 #1564; feature-detected by inbox caps.blind_receipt): the receiver no longer gets the
     amount — «فلان عايز يسلّمك — اعدّ اللي وصلك» + what she counted (note optional), the answer says only «اتسجّل», no «رفض» (P6).
     An older server (amount present, no caps) keeps the dialog below unchanged. With #1564 a reviewer may accept counted ≠ amount (the
     server keeps sent_amount and records the difference) — the toast names what was counted. */
  function incomingBlind(h) {
    if (d.querySelector("[data-peer-in]")) return;
    var box = shell("استلام تحصيل من زميل", '<p data-peer-in-blind><b>' + esc(h.from_name) + '</b> عايز يسلّمك' + (h.end_of_shift ? ' (نهاية ورديته)' : '') + ' — اعدّ اللي وصلك واكتب المبلغ.</p>' +
      '<form class="peer-form"><label>المبلغ اللي عدّيته<input name="counted" type="number" min="0" step="0.01" inputmode="decimal" required autocomplete="off"></label><label>ملاحظة (اختياري)<input name="note" maxlength="500"></label>' +
      '<div class="shift-reminder-actions"><button type="submit" class="btn btn-primary">استلمت</button><button type="button" class="btn" data-peer-later>بعدين</button></div></form>', "data-peer-in");
    var f = box.querySelector("form");
    box.querySelector("[data-peer-later]").onclick = function () { state.seen[h.id] = Date.now(); close(box); };
    f.onsubmit = function (e) {
      e.preventDefault(); var c = Number(f.elements.counted.value), btn = f.querySelector("[type=submit]");
      if (!(c >= 0) || f.elements.counted.value === "") { status(box, "اكتب المبلغ اللي عدّيته"); f.elements.counted.focus(); return; }
      var p = { id: h.id, counted: c }, n = (f.elements.note.value || "").trim(); if (n) p.note = n;
      btn.disabled = true;
      rpc("accept", p, uuid()).then(function () { close(box); toast("اتسجّل"); if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh(); },
        function (err) { btn.disabled = false; status(box, err.message); });
    };
  }
  function incoming(h, caps) {
    if (caps && caps.blind_receipt && h.amount == null) { incomingBlind(h); return; }
    if (d.querySelector("[data-peer-in]")) return;
    var box = shell("استلام تحصيل من زميل", '<p><b>' + esc(h.from_name) + '</b> عايز يسلّمك <b>' + money(h.amount) + '</b>' + (h.end_of_shift ? ' (نهاية ورديته)' : '') + '.' + (Number(h.amount) === 0 ? ' <b data-peer-in-zero>الدرج فاضي — مفيش فلوس بتتنقل؛ لو ده صح اكتب 0 ودوس «استلمت».</b>' : '') + (h.note ? ' ملاحظته: ' + esc(h.note) : '') + ' عدّ الفلوس واكتب المبلغ اللي استلمته.</p>' +
      '<form class="peer-form"><label>المبلغ اللي عدّيته<input name="counted" type="number" min="0" step="0.01" required></label><label>ملاحظة / سبب الرفض<input name="note" maxlength="500"></label>' +
      '<div class="shift-reminder-actions"><button type="submit" class="btn btn-primary">استلمت</button><button type="button" class="btn" data-peer-reject>رفض</button><button type="button" class="btn" data-peer-later>بعدين</button></div></form>', "data-peer-in");
    var f = box.querySelector("form");
    box.querySelector("[data-peer-later]").onclick = function () { state.seen[h.id] = Date.now(); close(box); };
    box.querySelector("[data-peer-reject]").onclick = function () {
      if ((f.elements.note.value || "").trim().length < 3) { status(box, "اكتب سبب الرفض في الملاحظة"); f.elements.note.focus(); return; }
      rpc("reject", { id: h.id, note: f.elements.note.value }, uuid()).then(function () { close(box); toast("اترفض التسليم والفلوس فضلت على زميلك"); }, function (e) { status(box, e.message); });
    };
    var asked = null;   // the number he already confirmed when it differs from what was sent
    f.onsubmit = function (e) {
      e.preventDefault(); var c = Number(f.elements.counted.value);
      if (h.amount != null && c !== Number(h.amount) && asked !== c) {
        asked = c; status(box, "زميلك بعت " + money(h.amount) + " وإنت كاتب " + money(c) + ". راجع الرقم، ولو صح دوس «استلمت» تاني."); f.elements.counted.focus(); return; }
      rpc("accept", { id: h.id, counted: c, note: f.elements.note.value }, uuid()).then(function () { close(box); toast("استلمت " + money(Number(f.elements.counted.value)) + " وانضافوا على ورديتك"); if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh(); },
        function (err) { status(box, err.message); });
    };
  }

  /* «سلّمت الفلوس» (owner 2026-12-23): money waiting for ME → simple-shifts.js (lazy). Asked every minute while something waits, else every
     two; a server without the function is asked again after ten. */
  var hiNext = 0;
  function handIns(force) {
    if (!force && Date.now() < hiNext) return;
    hiNext = Date.now() + 2 * POLL_MS;
    new Promise(function (ok) { ok(w.SSMPDDb.client.rpc("clinic_finance_hand_in", { p_action: "inbox", p: {}, p_token: null })); }).then(function (r) {
      if (!r || r.error) { hiNext = Date.now() + 10 * POLL_MS; return; }
      var list = r.data && r.data.incoming; if (!Array.isArray(list)) return;
      if (list.length) hiNext = Date.now() + POLL_MS - 1000;
      if (w.SSMPDSimpleShifts) { w.SSMPDSimpleShifts.feed(list); return; }
      if (!list.length || !w.SSMPDLazy) return;
      w.SSMPDLazy.css("assets/css/simple-shifts.css?v=h-da84e7695ed2").catch(function () {});
      return w.SSMPDLazy.script(["assets/js/reception/reception-simple-shifts.js?v=h-d5064334068d"]).then(function () { w.SSMPDSimpleShifts.feed(list); });
    }).catch(function () {});
  }

  function poll(force) {
    if (!(w.SSMPDAuth && w.SSMPDAuth.currentAdmin) || !(w.SSMPDDb && w.SSMPDDb.client)) return;
    if (!force && (Date.now() - state.last < POLL_MS || d.hidden)) return;
    state.last = Date.now(); handIns(force);
    rpc("inbox", {}, null).then(function (r) {
      var list = (r && r.incoming) || [], next = list.find(function (h) { return !state.seen[h.id] || Date.now() - state.seen[h.id] > 5 * 60000; });
      /* handovers TO the intermediate treasury → «تسليمات بانتظارك» (finance-handover-inbox.js, lazy; build plan P2): bell count + its own popup */
      if (w.SSMPDHandoverInbox && !list.length) w.SSMPDHandoverInbox.feed(r);
      if (list.length && w.SSMPDLazy) {
        w.SSMPDLazy.css("assets/css/handover-inbox.css?v=h-76ea0e94e269");
        return w.SSMPDLazy.script(["assets/js/finance/finance-handover-inbox.js?v=h-1bb1b0fe1a4a"]).then(function () {
          var HI = w.SSMPDHandoverInbox; return HI.prep().then(function () {
            HI.feed(r);
            if (!next) nudges(); else if (HI.mine(next)) HI.popup(next, r, function () { state.seen[next.id] = Date.now(); }); else incoming(next, r && r.caps);
          });
        }, function () { if (next) incoming(next, r && r.caps); else nudges(); });
      }
      if (next) incoming(next, r && r.caps); else nudges();
    }).catch(function () {});
  }
  /* «سلّم الكاش» (20261122050000): the finance reviewer asked me to hand over; «سلّم دلوقتي» opens the handover with the main treasury chosen */
  function nudges() {
    if (d.querySelector("[data-peer-send],[data-peer-in],[data-peer-nudge]")) return;
    Promise.resolve(w.SSMPDDb.client.rpc("clinic_finance_my_handover_nudges", {})).then(function (r) {
      var list = (r && !r.error && r.data) || [], n = list.find(function (x) { return !state.nudged[x.id] || Date.now() - state.nudged[x.id] > 10 * 60000; });
      if (!n || d.querySelector("[data-peer-send],[data-peer-in],[data-peer-nudge]")) return;
      var box = shell("مطلوب منك تسلّم الكاش", '<p><b>' + esc(n.from_name) + '</b> طالب منك تسلّم كاش وردية «' + esc(n.register) + '» للخزينة الرئيسية.' + (n.note ? ' ملاحظته: ' + esc(n.note) : '') + '</p>' +
        '<div class="shift-reminder-actions"><button type="button" class="btn btn-primary" data-nudge-go>سلّم دلوقتي</button><button type="button" class="btn" data-nudge-later>بعدين</button></div>', "data-peer-nudge");
      box.querySelector("[data-nudge-later]").onclick = function () { state.nudged[n.id] = Date.now(); close(box); };
      box.querySelector("[data-nudge-go]").onclick = function () {
        close(box); state.nudged[n.id] = Date.now();
        Promise.resolve(w.SSMPDDb.client.rpc("clinic_finance_handover_nudge_seen", { p_id: n.id })).catch(function () {});
        openSend({ to: "main" });
      };
    }).catch(function () {});
  }

  /* «تسليم» (owner 2026-11-24): one button on the shift safe → «تسليم للخزينة الرئيسية» or «تسليم التحصيل لزميل».
     Each option is enabled only when its target has an open shift (else disabled with the reason); both reuse openSend. */
  /* closed-state line for the intermediate drawer. `holder.last_ended_at` (timestamptz of its latest ended shift) is optional — the server does not return it yet
     (Finance 6): without it the line covers both cases; with it, an ended-today shift says when. */
  function cairoDay(t) { try { return new Date(t).toLocaleDateString("en-CA", { timeZone: "Africa/Cairo" }); } catch (e) { return ""; } }
  function interOffLine(h, mainOk) {
    var who = h && h.holder ? esc(h.holder) : "المسؤولة", ended = h && h.last_ended_at, line, tail = mainOk ? " — سلّم للخزينة الرئيسية." : ".";
    if (ended && cairoDay(ended) === cairoDay(Date.now())) {
      var hm = ""; try { hm = new Date(ended).toLocaleTimeString("en-GB", { timeZone: "Africa/Cairo", hour: "2-digit", minute: "2-digit", hour12: false }); } catch (e) { hm = ""; }
      line = "الخزينة الوسيطة أُنهيت ورديتها اليوم — " + hm + " (بتوقيت القاهرة)";
    } else if (ended === null || ended === false) line = "الخزينة الوسيطة لم تُفتح بعد";
    else line = "الخزينة الوسيطة غير متاحة الآن — " + who + " لم تفتح ورديتها أو أنهتها";
    return line + tail;
  }
  /* openChoice({end:true, shiftId, fallback}) = «اقفل ورديتي وسلّم» (owner 2026-12-19 «صلّح زرار القفل»): the same chooser with «إنهاء ورديتي وتسليم كل الكاش» pre-selected.
     Only for a reception collection drawer that is not the intermediate drawer itself; anything else (intermediate holder, main treasury, no collection shift, an error)
     runs `fallback` = today's end-of-shift modal, unchanged. */
  function openChoice(opts) {
    opts = opts || {};
    var back = function () { return typeof opts.fallback === "function" ? opts.fallback() : undefined; };
    if (d.querySelector("[data-peer-choice]") || d.querySelector("[data-peer-send]")) return Promise.resolve();
    /* ending the shift: the platforms' envelope first, so «المتاح للتسليم» here is without it («الظرف قبل العدّ», 2026-12-25) */
    if (opts.end && !opts._env && w.SSMPDPlatformShare) return w.SSMPDPlatformShare.before(opts.shiftId, opts.row).then(function (env) { var o2 = {}; for (var k in opts) o2[k] = opts[k]; o2._env = env; return openChoice(o2); }, stopped);
    var holderP = Promise.resolve(w.SSMPDDb && w.SSMPDDb.client ? w.SSMPDDb.client.rpc("clinic_finance_intermediate_holder", {}) : null)
      .then(function (x) { return x && !x.error ? x.data : null; }, function () { return null; });
    return Promise.all([rpc("options"), rpc("inbox"), holderP]).then(function (res) {
      var o = res[0] || {}, out = (res[1] && res[1].outgoing) || [], pend = o.main_pending || null, holder = res[2] || null;
      if (opts.end && (!o.shift || (opts.shiftId && o.shift.id && o.shift.id !== opts.shiftId) || o.shift.intermediate)) return back();
      if (!o.shift) { var b0 = shell("تسليم", '<p>لازم تكون فاتح وردية تحصيل علشان تسلّم منها.</p><div class="shift-reminder-actions"><button type="button" class="btn" data-peer-close>تمام</button></div>', "data-peer-choice"); b0.querySelector("[data-peer-close]").onclick = function () { close(b0); }; return; }
      var main = o.main || null, cols = o.colleagues || [], peerOk = cols.length && !pend;
      /* «سلّم للخزينة الوسيطة» (owner 2026-12-19): every reception drawer, zero included, goes to the intermediate drawer — the first button.
         The intermediate holder herself keeps today's layout (main first). */
      var inter = cols.filter(function (c) { return c.intermediate; })[0] || null,
        isHolder = !!(o.shift.intermediate || (holder && holder.register && holder.register === o.shift.register)),
        showInter = !isHolder && !!(inter || (holder && holder.register)), interOk = !!inter && !pend;
      if (opts.end && isHolder) return back();
      var em = opts.end ? "end" : undefined;
      var interHtml = !showInter ? '' : '<button type="button" class="btn btn-primary" data-peer-choice-inter' + (interOk ? '' : ' disabled') + '>سلّم للخزينة الوسيطة' + (inter ? ' — ' + esc(inter.name) : '') + '</button>' +
        '<small data-peer-choice-inter-why>' + (pend ? 'فيه تسليم للخزينة الرئيسية معلّق على ورديتك (' + money(pend.amount) + ') — استنى المسؤول يستلمه الأول.' : inter ? esc(inter.register || 'الخزينة الوسيطة') + ' — تُسلَّم إليها كل الأدراج حتى لو الرصيد صفر.' : interOffLine(holder, !!main)) + '</small>';
      var box = shell(opts.end ? "إنهاء الوردية وتسليم الكاش" : "تسليم", '<p>' + availLine(o.shift.available, 'الكاش المتاح للتسليم من وردية «' + esc(o.shift.register) + '»:') + ' تسلّم لمين؟</p>' +
        '<div class="peer-choice">' + interHtml +
        '<button type="button" class="btn' + (interOk ? '' : ' btn-primary') + '" data-peer-choice-main' + (main ? '' : ' disabled') + '>تسليم للخزينة الرئيسية</button>' +
        '<small>' + (main ? esc(main.register || 'الخزينة الرئيسية') + ' — ' + esc(main.name) + ' بيعدّ ويأكد الاستلام.' : 'وردية الخزينة الرئيسية مش مفتوحة دلوقتي — خلّي المسؤول يفتحها الأول.') + '</small>' +
        '<button type="button" class="btn" data-peer-choice-peer' + (peerOk ? '' : ' disabled') + '>تسليم التحصيل لزميل</button>' +
        '<small data-peer-choice-peer-why>' + (pend ? 'فيه تسليم للخزينة الرئيسية معلّق على ورديتك (' + money(pend.amount) + ') — استنى المسؤول يستلمه الأول.' : cols.length ? cols.map(function (c) { return esc(c.name); }).join("، ") + ' فاتح وردية دلوقتي.' : 'مفيش زميل فاتح وردية تحصيل دلوقتي.') + '</small>' +
        (out.length ? '<small data-peer-choice-out>عندك تسليم معلّق لزميل: ' + out.map(function (h) { return esc(h.to_name) + ' ' + money(h.amount); }).join("، ") + '.</small>' : '') +
        '</div><div class="shift-reminder-actions"><button type="button" class="btn" data-peer-close>إلغاء</button></div>', "data-peer-choice");
      box.querySelector("[data-peer-close]").onclick = function () { close(box); };
      box.querySelector("[data-peer-choice-main]").onclick = function () { close(box); openSend({ only: "main", mode: em, _env: opts._env }); };
      var ib = box.querySelector("[data-peer-choice-inter]"); if (ib) ib.onclick = function () { close(box); openSend({ only: "inter", mode: em, _env: opts._env }); };
      box.querySelector("[data-peer-choice-peer]").onclick = function () { close(box); openSend({ only: "peer", mode: em, _env: opts._env }); };
      (box.querySelector(".peer-choice button:not([disabled])") || box.querySelector("[data-peer-close]")).focus();
    }).catch(function (e) { if (opts.end && opts.fallback) return back(); toast(e.message || "تعذر فتح التسليم"); });
  }
  /* «عِد الجرد وسلّم تاني» on an ENDED shift (staff request 2026-12-21): the server refuses reopen_end while a peer handover from that shift is still pending
     (e.g. the colleague left and his account was deactivated), and «إلغاء التسليم» used to exist only inside the «سلّم» chooser of the current shift.
     cancelFirst(shiftId, next): when this cashier has a pending peer handover from that shift, a window lists it with «إلغاء التسليم لـ <name>: <amount>» →
     «متأكد — إلغاء التسليم» → rpc 'cancel' (sender only, server-checked) → next(); no pending / any failure to read → next() at once. ✕ and «رجوع» keep it. */
  function cancelFirst(shiftId, next) {
    var go = function () { return typeof next === "function" ? next() : undefined; };
    if (d.querySelector("[data-peer-cancel-first]")) return Promise.resolve();
    return rpc("inbox").then(function (r) {
      var out = ((r && r.outgoing) || []).filter(function (h) { var f = h.from_shift_id || h.from_shift; return !f || f === shiftId; });
      if (!out.length) return go();
      var box = shell("تسليم معلّق على ورديتك", '<p>عندك تسليم من هذه الوردية لسه ما اتستلمش، ولازم يتلغي الأول علشان تعيد الجرد وتسلّم تاني:</p>' +
        out.map(function (h) { return '<div class="peer-cf-row" data-peer-cf-row="' + esc(h.id) + '"><button type="button" class="btn btn-primary" data-peer-cf-cancel>إلغاء التسليم لـ ' + esc(h.to_name || "") + ': ' + money(h.amount) + '</button>' +
          '<span data-peer-cf-sure hidden><small>الإلغاء ما بيحرّكش فلوس.</small> <button type="button" class="btn btn-primary" data-peer-cf-yes>متأكد — إلغاء التسليم</button></span></div>'; }).join("") +
        '<div class="shift-reminder-actions"><button type="button" class="btn" data-peer-close>رجوع</button></div>', "data-peer-cancel-first");
      box.querySelector("[data-peer-close]").onclick = function () { close(box); };
      Array.prototype.forEach.call(box.querySelectorAll("[data-peer-cf-row]"), function (row) {
        var first = row.querySelector("[data-peer-cf-cancel]"), sure = row.querySelector("[data-peer-cf-sure]"), yes = row.querySelector("[data-peer-cf-yes]");
        first.onclick = function () { first.hidden = true; sure.hidden = false; yes.focus(); };
        yes.onclick = function () { yes.disabled = true; status(box, "");
          rpc("cancel", { id: row.getAttribute("data-peer-cf-row") }, uuid()).then(function () { close(box); toast("اتلغى التسليم"); go(); }, function (e) { yes.disabled = false; status(box, e.message || "تعذر إلغاء التسليم"); }); };
      });
    }, go);
  }
  w.SSMPDPeerHandover = { openSend: openSend, openChoice: openChoice, cancelFirst: cancelFirst, poll: function () { poll(true); } };
  w.setInterval(function () { poll(false); }, 15000);
  w.setTimeout(function () { poll(true); }, 4000);
})(window, document);
