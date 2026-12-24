/* «غلط في الفلوس؟» inside «إجراءات سريعة» ← «في غلط في زيارة أو حساب مريض» (owner approved the mockup
   docs/ui-references/mockups/fix-visit-money-options.html @ afcfcba7, 2026-11-29). Three plain choices, one screen each, ONE button
   at the end («ابعت للحسابات»). Every choice files ONE request through the existing clinic_reception_command('request'); nothing
   changes before the accounts approve it (maker ≠ checker on the server, migration 20261129210000):
     1) «المبلغ اللي اتحصّل اتكتب غلط»  → kind 'receipt_amount_fix' (receipt + the amount really paid)
     2) «الخدمة اتسجلت غلط / بسعر غلط» → same service, wrong price: 'credit_note' (+ refund_now when the cashier already handed
                                          the difference back from the drawer); another service: 'service_void' (paid → credit)
     3) «رجّعت فلوس لمريض»              → kind 'refund' (only up to the patient's credit — the server refuses more)
   Owner 2026-12-24: my own receipt in my open shift — «طريقة الدفع غلط» and a HIGHER amount are corrected at once (self-fix.js, 20261224140000).
   The section is added by fix-visit.js (panel) into [data-fv-money]; it shows only when the visit has a receipt and the user may
   collect in the workspace (public.clinic_reception_receipt_fix_context refuses otherwise). Each window has ✕ and «→ رجوع». */
(function (w, d) {
  'use strict';
  var LOCALE = 'ar-EG-u-nu-latn', METHOD = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', wallet: 'محفظة', bank: 'تحويل بنكي' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function money(n){return window.SSMPDMoney.format(num(n),{unit:'ج.م'});}
  function hhmm(v) { var t = new Date(v); return isNaN(t) ? '' : new Intl.DateTimeFormat(LOCALE, { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }).format(t); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'x' + Date.now() + Math.random(); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null; });
  }
  /* owner 2026-12-06 (1أ, mig 20261206700000): «تصحيح مبلغ إيصال» is filed by the accounts — a reception-only login reports it with «في غلطة» */
  function recOnly() { return !!(w.SSMPDErrorReport && w.SSMPDErrorReport.receptionOnly()); }
  /* owner 2026-12-24 (mig 20261224140000): my own receipt, my shift still open → I correct it myself, no approval. ctx.self = {receipt id: true};
     null when the server does not have it yet or this is not a live desk — then everything below works as before. */
  function mine(ws) { return rpc('clinic_reception_self_fix', { p_workspace: ws, p_action: 'mine', p_payload: {}, p_token: null }).then(function (x) { return x && Array.isArray(x.receipts) ? x : null; }, function () { return null; }); }
  function selfUi() { return w.SSMPDSelfFix ? Promise.resolve(w.SSMPDSelfFix) : w.SSMPDLazy.script(['assets/js/finance/finance-self-fix.js?v=h-714f748893cc']).then(function () { return w.SSMPDSelfFix; }); }
  function withSelf(appointmentId, ws) {
    return rpc('clinic_reception_receipt_fix_context', { p_workspace: ws, p_appointment: appointmentId }).then(function (ctx) {
      if (!ctx || !(ctx.receipts || []).length) return ctx;
      return mine(ws).then(function (x) { if (x) { ctx.self = {}; x.receipts.forEach(function (r) { ctx.self[r.id] = true; }); } return ctx; });
    });
  }
  function hasSelf(ctx) { return !!(ctx.self && (ctx.receipts || []).some(function (r) { return ctx.self[r.id]; })); }
  function methodWrong(ctx, ws, done) { return selfUi().then(function (u) { return u.method(ctx, ws, done); }, function () { toast('تعذر فتح الشاشة، جرّب تاني', 'error'); }); }
  function request(ws, payload) { return rpc('clinic_reception_command', { p_workspace: ws, p_action: 'request', p_payload: payload, p_token: uuid() }); }
  function css() {
    if (d.getElementById('fvm-css')) return;
    var s = d.createElement('style'); s.id = 'fvm-css';
    s.textContent = '.fvm{display:grid;gap:8px;border-top:1px solid #E3E9F4;padding-top:8px;margin-top:4px}.fvm-t{font-size:13px;font-weight:700;color:#0F369D;margin:0}' +
      '.fvm-opt{display:flex;justify-content:space-between;gap:8px;align-items:center;border:2px solid #0F369D;border-radius:12px;padding:10px 12px;background:#F3F6FD;text-align:start;font:inherit;cursor:pointer;width:100%}' +
      '.fvm-opt b{display:block;font-size:14px;color:#16212E}.fvm-opt small{display:block;color:#5b6b82;font-size:12px;line-height:1.7}.fvm-opt em{font-style:normal;color:#0F369D;font-weight:700}' +
      '.fvm-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100001;padding:12px}' +
      '.fvm-box{background:#fff;border-radius:16px;max-width:480px;width:100%;max-height:92vh;overflow:auto;box-shadow:0 20px 50px rgba(15,54,157,.25)}' +
      '.fvm-h{display:flex;justify-content:space-between;align-items:center;gap:8px;background:#0F369D;color:#fff;padding:10px 14px;font-weight:700;position:sticky;top:0}' +
      '.fvm-x{background:rgba(255,255,255,.18);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font:inherit;cursor:pointer}' +
      '.fvm-b{padding:14px;display:grid;gap:10px}.fvm-bk{justify-self:start}.fvm-l{font-size:12.5px;font-weight:700;display:grid;gap:4px}' +
      '.fvm-in{border:1px solid #B9C6DE;border-radius:10px;padding:9px 10px;font:inherit;font-size:14px;width:100%;box-sizing:border-box}.fvm-big{font-size:20px;font-weight:700;color:#0F369D}' +
      '.fvm-rc{display:flex;justify-content:space-between;align-items:center;gap:8px;border:1px solid #D5DEEE;border-radius:10px;padding:8px 10px;font-size:13px;cursor:pointer}' +
      '.fvm-rc.on{border:2px solid #F15A22;background:#FFF6F0}.fvm-rc.off{opacity:.55;cursor:not-allowed}.fvm-rc small{display:block;color:#5b6b82;font-size:11.5px}' +
      '.fvm-calc{background:#F1F4F8;border-radius:10px;padding:8px 10px;font-size:13px;line-height:1.9}.fvm-calc b{color:#0F369D}' +
      '.fvm-ask{border:2px dashed #F15A22;border-radius:10px;padding:8px 10px;font-size:12.5px;display:grid;gap:6px}.fvm-ask label{display:flex;gap:6px;align-items:flex-start;font-weight:400}' +
      '.fvm-note{font-size:12px;color:#5b6b82;background:#F1F4F8;border-radius:8px;padding:6px 10px;line-height:1.8;margin:0}' +
      '.fvm-err{color:#D0402A;font-size:12.5px;margin:0}.fvm-ok{background:#E6F3EC;color:#1f5a40;border-radius:10px;padding:10px;font-size:13px;line-height:1.8;margin:0}' +
      '.fvm-wait{background:#FFF3E0;color:#8a4b00;border-radius:10px;padding:10px;font-size:13px;line-height:1.8;margin:0}';
    d.head.appendChild(s);
  }

  /* ---------- one window (✕ + «→ رجوع») ---------- */
  function win(title) {
    css(); var old = d.querySelector('[data-fvm-win]'); if (old) old.remove();
    var m = d.createElement('div'); m.className = 'fvm-back'; m.setAttribute('data-fvm-win', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', title); m.setAttribute('dir', 'rtl');
    m.innerHTML = '<div class="fvm-box"><div class="fvm-h"><span>' + esc(title) + '</span><button type="button" class="fvm-x" data-fvm-x aria-label="قفل">✕</button></div><div class="fvm-b" data-fvm-b></div></div>';
    d.body.appendChild(m);
    function close() { d.removeEventListener('keydown', key, true); m.remove(); }
    function key(e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } }
    d.addEventListener('keydown', key, true);
    m.querySelector('[data-fvm-x]').onclick = close; m.addEventListener('click', function (e) { if (e.target === m) close(); });
    return { el: m, body: m.querySelector('[data-fvm-b]'), close: close };
  }
  function backBtn() { return '<button type="button" class="btn fvm-bk" data-fvm-back>→ رجوع</button>'; }
  function wireBack(W) { var b = W.body.querySelector('[data-fvm-back]'); if (b) b.onclick = W.close; }
  function sent(W, html) { W.body.innerHTML = html + '<button type="button" class="btn btn-primary" data-fvm-done>تمام</button>'; W.body.querySelector('[data-fvm-done]').onclick = W.close; }
  function receiptRow(r, on, why) {
    return '<div class="fvm-rc' + (on ? ' on' : '') + (why ? ' off' : '') + '" data-fvm-rc="' + esc(r.id) + '" role="radio" aria-checked="' + (on ? 'true' : 'false') + '" tabindex="0"><span>' + esc(r.receipt_no || 'إيصال') + ' · ' + esc(METHOD[r.method] || r.method) +
      '<small>' + esc(hhmm(r.created_at)) + (why ? ' · ' + esc(why) : '') + '</small></span><b>' + esc(money(r.amount)) + '</b></div>';
  }
  function blockOf(r, forRefund) {
    if (r.package) return 'إيصال باكج — بيتصحح من الحسابات';
    if (r.pending) return 'عليه طلب مستني المراجعة';
    if (!forRefund && !r.shift_open) return 'ورديته اتقفلت — اشرح الفرق في مراجعة الوردية';
    if (!forRefund && num(r.refunded) > 0) return 'عليه استرداد';
    return '';
  }
  function pickReceipts(W, list, forRefund, onPick) {
    var first = null;
    var html = list.map(function (r) { var why = blockOf(r, forRefund); if (!why && !first) first = r; return receiptRow(r, !why && first === r, why); }).join('');
    W.body.querySelector('[data-fvm-list]').innerHTML = html || '<p class="fvm-note">مفيش إيصالات على الزيارة دي.</p>';
    W.body.querySelectorAll('[data-fvm-rc]').forEach(function (el) {
      el.onclick = function () { var r = list.filter(function (x) { return x.id === el.getAttribute('data-fvm-rc'); })[0]; if (!r || blockOf(r, forRefund)) return;
        W.body.querySelectorAll('[data-fvm-rc]').forEach(function (x) { x.classList.remove('on'); x.setAttribute('aria-checked', 'false'); }); el.classList.add('on'); el.setAttribute('aria-checked', 'true'); onPick(r); };
    });
    if (first) onPick(first);
    return first;
  }

  /* ---------- 1) «المبلغ اللي اتحصّل اتكتب غلط» ---------- */
  function amountWrong(ctx, ws, done) {
    var W = win('المبلغ اتكتب غلط'), cur = null;
    W.body.innerHTML = backBtn() + '<div class="fvm-l">1. أنهي إيصال؟</div><div data-fvm-list></div>' +
      '<label class="fvm-l">2. المريض دفع كام فعلاً؟<input class="fvm-in fvm-big" data-fvm-amt inputmode="decimal" autocomplete="off" placeholder="0"></label>' +
      '<div class="fvm-calc" data-fvm-calc hidden></div>' +
      '<div class="fvm-ask" data-fvm-rest hidden><b data-fvm-rest-t></b>' +
      '<label><input type="radio" name="fvm-rest" value="due" checked> المريض لسه هيدفعهم (يفضلوا مطلوبين عليه)</label>' +
      '<label><input type="radio" name="fvm-rest" value="price"> <span data-fvm-price-t>لأ، ده السعر الصح ← «الخدمة بسعر غلط»</span></label></div>' +
      '<label class="fvm-l"><span data-fvm-note-t>ملاحظة (اختياري)</span><input class="fvm-in" data-fvm-note maxlength="200" placeholder="مثلاً: كتبت 600 بالغلط"></label>' +
      '<p class="fvm-err" data-fvm-err hidden></p><button type="button" class="btn btn-primary" data-fvm-send disabled>ابعت للحسابات</button>' +
      '<p class="fvm-note" data-fvm-foot>طلب واحد بس للحسابات، ومفيش حاجة بتتغير قبل الموافقة.</p>';
    wireBack(W);
    var amt = W.body.querySelector('[data-fvm-amt]'), calc = W.body.querySelector('[data-fvm-calc]'), rest = W.body.querySelector('[data-fvm-rest]'), send = W.body.querySelector('[data-fvm-send]'), err = W.body.querySelector('[data-fvm-err]'), way = 'request', tok = {};
    /* 'now' = my receipt and the patient paid MORE → corrected at once; 'report' = a reception-only login (it cannot file the request) */
    function setWay(v) {
      way = cur && ctx.self && ctx.self[cur.id] && num(v) > num(cur.amount) ? 'now' : recOnly() ? 'report' : 'request';
      send.textContent = way === 'now' ? 'صلّح دلوقتي' : 'ابعت للحسابات';
      W.body.querySelector('[data-fvm-note-t]').textContent = way === 'now' ? 'السبب' : 'ملاحظة (اختياري)';
      W.body.querySelector('[data-fvm-foot]').textContent = way === 'now' ? 'بيتصلّح فورًا، والمدير المالي يراجعه بعدين.' : way === 'report' ? 'بيتبعت للحسابات، ومفيش حاجة بتتغير قبل ما يوافقوا.' : 'طلب واحد بس للحسابات، ومفيش حاجة بتتغير قبل الموافقة.';
    }
    function paint() {
      setWay(amt.value);
      var v = String(amt.value || '').trim(), ok = cur && /^[0-9]+(\.[0-9]{1,2})?$/.test(v) && num(v) > 0 && num(v) !== num(cur.amount);
      send.disabled = !ok; calc.hidden = !ok; rest.hidden = true; if (!ok) return;
      var diff = num(cur.amount) - num(v);
      if (diff > 0 && way === 'report') calc.innerHTML = 'المريض دفع <b>' + esc(money(v)) + '</b> والإيصال مكتوب ' + esc(money(cur.amount)) + '. تقليل المبلغ محتاج موافقة.';
      else if (diff > 0) {
        calc.innerHTML = 'الإيصال هيبقى <b>' + esc(money(v)) + '</b> بدل ' + esc(money(cur.amount)) + ' · الدرج هيقل <b>' + esc(money(diff)) + '</b>';
        rest.hidden = false; W.body.querySelector('[data-fvm-rest-t]').textContent = 'والـ ' + money(diff) + ' الباقيين على الزيارة؟';
        W.body.querySelector('[data-fvm-price-t]').textContent = 'لأ، السعر الصح ' + money(v) + ' ← نروح لـ «الخدمة بسعر غلط»';
      } else calc.innerHTML = 'الإيصال هيبقى <b>' + esc(money(v)) + '</b> بدل ' + esc(money(cur.amount)) + (way === 'now' ? ' · الزيادة <b>' + esc(money(-diff)) + '</b> تتحسب من الباقي على الزيارة، ولو مفيش باقي تبقى رصيد للمريض' : ' · الدرج هيزيد <b>' + esc(money(-diff)) + '</b> ويبقوا رصيد للمريض');
    }
    pickReceipts(W, ctx.receipts, false, function (r) { cur = r; paint(); });
    amt.oninput = paint;
    send.onclick = function () {
      var choice = (W.body.querySelector('[name=fvm-rest]:checked') || {}).value;
      if (!rest.hidden && choice === 'price') { W.close(); priceWrong(ctx, ws, done, { price: num(amt.value) }); return; }
      var note = String(W.body.querySelector('[data-fvm-note]').value || '').trim();
      if (way === 'now' && note.length < 5) { err.hidden = false; err.textContent = 'اكتب السبب (5 حروف على الأقل)'; return; }
      send.disabled = true; err.hidden = true;
      if (way === 'now') {
        var pl = { id: cur.id, amount: String(amt.value).trim(), reason: note }, sig = JSON.stringify(pl);
        if (tok.sig !== sig) tok = { sig: sig, id: uuid() };
        rpc('clinic_reception_self_fix', { p_workspace: ws, p_action: 'amount', p_payload: pl, p_token: tok.id }).then(function (r) {
          toast('اتصلّح ✓'); r = r || {};
          sent(W, '<p class="fvm-ok" data-fvm-now>✓ الإيصال بقى ' + esc(money(pl.amount)) + '.' + (num(r.settled) > 0 ? ' ' + esc(money(r.settled)) + ' اتحسبوا من الباقي على الزيارة.' : '') + (num(r.credit) > 0 ? ' ' + esc(money(r.credit)) + ' رصيد للمريض.' : '') + '</p><p class="fvm-note">المدير المالي هيراجعها بعدين. مش محتاج تعمل حاجة تانية.</p>');
          if (done) done();
        }, function (e) { send.disabled = false; err.hidden = false; err.textContent = e.message || 'حصل خطأ'; });
        return;
      }
      if (way === 'report') {
        W.close();
        w.SSMPDErrorReport.open(ctx.appointment_id, 'إيصال ' + (cur.receipt_no || ''), { kind: 'other', text: 'مبلغ الإيصال ' + (cur.receipt_no || '') + ' اتكتب غلط: المريض دفع ' + money(amt.value) + ' مش ' + money(cur.amount) + (note ? '. ' + note : '') });
        return;
      }
      request(ws, { kind: 'receipt_amount_fix', subject_id: cur.id, amount: '0', amount_to: String(amt.value).trim(), remaining: 'due',
        reason: 'تصحيح مبلغ إيصال: المريض دفع ' + money(amt.value) + ' مش ' + money(cur.amount) + (note ? ' — ' + note : ''), evidence: cur.receipt_no || 'إيصال' })
        .then(function () {
          toast('اتبعت للحسابات ✓');
          sent(W, '<p class="fvm-wait">⏳ اتبعت للحسابات — مستني الموافقة.<br>الإيصال لسه ' + esc(money(cur.amount)) + ' لحد ما يوافقوا. مش محتاج تعمل حاجة تانية.</p>' +
            '<p class="fvm-note">بعد الموافقة: الإيصال يبقى ' + esc(money(amt.value)) + ' بنفس رقمه، والدرج يتظبط لوحده، وفي التقارير يظهر «تصحيح مبلغ إيصال».</p>');
          if (done) done();
        }, function (e) { send.disabled = false; err.hidden = false; err.textContent = e.message || 'حصل خطأ'; });
    };
    setTimeout(function () { try { amt.focus(); } catch (_) {} }, 0);
    return W;
  }

  /* ---------- 2) «الخدمة اتسجلت غلط / بسعر غلط» ---------- */
  function priceWrong(ctx, ws, done, preset) {
    var W = win('الخدمة أو السعر غلط'), inv = (ctx.invoices || []).filter(function (i) { return num(i.paid) > 0; });
    var canCash = !!(ctx.my_shift_id && ctx.my_shift_can_pay);
    W.body.innerHTML = backBtn() +
      '<label class="fvm-l">الخدمة المسجّلة<select class="fvm-in" data-fvm-inv>' + inv.map(function (i) { return '<option value="' + esc(i.id) + '">' + esc(i.description) + ' — ' + esc(money(i.amount)) + ' (مدفوع ' + esc(money(i.paid)) + ')</option>'; }).join('') + '</select></label>' +
      '<label class="fvm-l">1. إيه الصح؟<select class="fvm-in" data-fvm-what><option value="price">نفس الخدمة، بس السعر غلط</option><option value="other">خدمة تانية خالص</option></select></label>' +
      '<div data-fvm-pricebox><label class="fvm-l">2. السعر الصح<input class="fvm-in fvm-big" data-fvm-price inputmode="decimal" autocomplete="off" placeholder="0"></label>' +
      '<label class="fvm-l">السبب<select class="fvm-in" data-fvm-why><option value="تعاقد">تعاقد (نقابة / شركة / نادي)</option><option value="خصم">خصم</option><option value="other">سبب تاني (اكتبه)</option></select></label>' +
      '<input class="fvm-in" data-fvm-why2 maxlength="200" placeholder="اكتب السبب" hidden>' +
      '<div class="fvm-calc" data-fvm-calc hidden></div>' +
      '<div class="fvm-ask" data-fvm-back-ask hidden><label><input type="radio" name="fvm-diff" value="cash"' + (canCash ? '' : ' disabled') + '> رجّعتهم له كاش من الدرج' + (canCash ? '' : ' <small>(محتاج ورديتك مفتوحة ودرج بيصرف)</small>') + '</label>' +
      '<label><input type="radio" name="fvm-diff" value="credit" checked> يفضلوا رصيد ليه للزيارة الجاية</label></div></div>' +
      '<div data-fvm-otherbox hidden><p class="fvm-note">الطلب بيلغي الخدمة الغلط، واللي اتدفع فيها بيبقى رصيد للمريض. بعد الموافقة ضيف الخدمة الصح على الزيارة، وحصّلها بـ«استخدام رصيد سابق للمريض».</p>' +
      '<label class="fvm-l">السبب<input class="fvm-in" data-fvm-why3 maxlength="200" placeholder="مثلاً: اتسجل كشف بدل متابعة"></label></div>' +
      '<p class="fvm-err" data-fvm-err hidden></p><button type="button" class="btn btn-primary" data-fvm-send>ابعت للحسابات</button>' +
      '<p class="fvm-note">نفس الفلوس بتتحسب على السعر الصح، من غير إيصال جديد. ولو السعر الصح أغلى، المريض عليه الفرق: حصّله من «حصّل».</p>';
    wireBack(W);
    if (!inv.length) { W.body.innerHTML = backBtn() + '<p class="fvm-note">مفيش خدمة مدفوعة على الزيارة دي. لو الخدمة لسه ما اتدفعتش، صلّحها من «تغيير الخدمة».</p>'; wireBack(W); return W; }
    var q = function (s) { return W.body.querySelector(s); }, err = q('[data-fvm-err]'), send = q('[data-fvm-send]');
    function curInv() { var id = q('[data-fvm-inv]').value; return inv.filter(function (i) { return i.id === id; })[0]; }
    function paint() {
      var other = q('[data-fvm-what]').value === 'other'; q('[data-fvm-pricebox]').hidden = other; q('[data-fvm-otherbox]').hidden = !other;
      q('[data-fvm-why2]').hidden = q('[data-fvm-why]').value !== 'other';
      var i = curInv(), v = String(q('[data-fvm-price]').value || '').trim(), calc = q('[data-fvm-calc]'), ask = q('[data-fvm-back-ask]');
      calc.hidden = true; ask.hidden = true; send.disabled = false;
      if (other) return;
      if (!/^[0-9]+(\.[0-9]{1,2})?$/.test(v)) { send.disabled = true; return; }
      var diff = num(i.amount) - num(v), back = Math.max(0, num(i.paid) - num(v));
      calc.hidden = false;
      if (diff <= 0) { send.disabled = true; calc.innerHTML = diff === 0 ? 'ده نفس السعر المسجّل.' : 'السعر الصح أغلى بـ <b>' + esc(money(-diff)) + '</b> — المريض عليه الفرق: حصّله من «حصّل».'; return; }
      calc.innerHTML = 'الخدمة الصح بـ <b>' + esc(money(v)) + '</b> · المريض دفع <b>' + esc(money(i.paid)) + '</b>' + (back > 0 ? '<br>الفرق <b>' + esc(money(back)) + '</b> للمريض:' : '<br>الباقي عليه يقل بـ ' + esc(money(diff)) + '.');
      ask.hidden = back <= 0;
    }
    ['[data-fvm-inv]', '[data-fvm-what]', '[data-fvm-why]'].forEach(function (s) { q(s).onchange = paint; }); q('[data-fvm-price]').oninput = paint;
    if (preset && preset.price) q('[data-fvm-price]').value = String(preset.price);
    paint();
    send.onclick = function () {
      var i = curInv(), other = q('[data-fvm-what]').value === 'other'; err.hidden = true;
      var p;
      if (other) {
        var why3 = String(q('[data-fvm-why3]').value || '').trim(); if (why3.length < 3) { err.hidden = false; err.textContent = 'اكتب السبب (3 حروف على الأقل)'; return; }
        p = { kind: 'service_void', subject_id: i.id, amount: '0', reason: 'الخدمة اتسجلت غلط: ' + why3, evidence: i.description || 'خدمة' };
      } else {
        var v = num(q('[data-fvm-price]').value), diff = Math.round((num(i.amount) - v) * 100) / 100, back = Math.max(0, Math.round((num(i.paid) - v) * 100) / 100);
        var why = q('[data-fvm-why]').value === 'other' ? String(q('[data-fvm-why2]').value || '').trim() : q('[data-fvm-why]').value;
        if (why.length < 3) { err.hidden = false; err.textContent = 'اكتب السبب (3 حروف على الأقل)'; return; }
        p = { kind: 'credit_note', subject_id: i.id, amount: String(diff), reason: 'السعر الصح ' + money(v) + ' بدل ' + money(i.amount) + ' — ' + why, evidence: why };
        var cash = (W.body.querySelector('[name=fvm-diff]:checked') || {}).value === 'cash';
        if (cash && back > 0) p.refund_now = { amount: String(back), shift_id: ctx.my_shift_id, reference: 'كاش من الدرج' };
      }
      send.disabled = true;
      request(ws, p).then(function () {
        toast('اتبعت للحسابات ✓');
        sent(W, '<p class="fvm-wait">⏳ اتبعت للحسابات — مستني الموافقة.</p><p class="fvm-note">' + (other ? 'بعد الموافقة: الخدمة الغلط تتلغي واللي اتدفع فيها يبقى رصيد للمريض. ضيف الخدمة الصح وحصّلها من رصيده.' :
          p.refund_now ? 'بعد الموافقة: السعر يتظبط، والفلوس اللي رجّعتها تتسجل استرداد من درجك.' : 'بعد الموافقة: السعر يتظبط، والفرق يبقى رصيد للمريض للزيارة الجاية.') + '</p>');
        if (done) done();
      }, function (e) { send.disabled = false; err.hidden = false; err.textContent = e.message || 'حصل خطأ'; });
    };
    return W;
  }

  /* ---------- 3) «رجّعت فلوس لمريض» ---------- */
  function refund(ctx, ws, done) {
    var W = win('رجّعت فلوس لمريض'), cur = null, credit = num(ctx.credit), canPay = !!(ctx.my_shift_id && ctx.my_shift_can_pay);
    if (credit <= 0) {
      W.body.innerHTML = backBtn() + '<p class="fvm-note">المريض مالوش رصيد دلوقتي، فمفيش استرداد. لو رجّعت فلوس خدمة اتسجلت غلط أو بسعر غلط، استخدم «الخدمة اتسجلت غلط / بسعر غلط» واختار «رجّعتهم له كاش من الدرج».</p>' +
        '<button type="button" class="btn btn-primary" data-fvm-go2>الخدمة اتسجلت غلط / بسعر غلط</button>';
      wireBack(W); W.body.querySelector('[data-fvm-go2]').onclick = function () { W.close(); priceWrong(ctx, ws, done); }; return W;
    }
    W.body.innerHTML = backBtn() + '<p class="fvm-calc">رصيد المريض: <b>' + esc(money(credit)) + '</b></p><div class="fvm-l">1. من أنهي إيصال؟</div><div data-fvm-list></div>' +
      '<label class="fvm-l">2. رجّعت كام؟<input class="fvm-in fvm-big" data-fvm-amt inputmode="decimal" autocomplete="off" placeholder="0"></label>' +
      '<label class="fvm-l">3. ليه؟<select class="fvm-in" data-fvm-why><option value="الخدمة ما اتعملتش">الخدمة ما اتعملتش</option><option value="المريض لغى">المريض لغى</option><option value="other">سبب تاني (اكتبه)</option></select></label>' +
      '<input class="fvm-in" data-fvm-why2 maxlength="200" placeholder="اكتب السبب" hidden>' +
      '<label class="fvm-l" data-fvm-refbox hidden>رقم العملية (للفيزا / التحويل)<input class="fvm-in" data-fvm-ref maxlength="80"></label>' +
      '<div class="fvm-calc" data-fvm-calc hidden></div><p class="fvm-err" data-fvm-err hidden></p>' +
      '<button type="button" class="btn btn-primary" data-fvm-send disabled>ابعت للحسابات</button>' +
      '<p class="fvm-note">ده للفلوس اللي طلعت فعلاً بس. لازم ورديتك تكون مفتوحة. لو الغلط في الرقم المكتوب استخدم «المبلغ اللي اتحصّل اتكتب غلط».</p>';
    wireBack(W);
    var q = function (s) { return W.body.querySelector(s); }, send = q('[data-fvm-send]'), err = q('[data-fvm-err]');
    function paint() {
      q('[data-fvm-why2]').hidden = q('[data-fvm-why]').value !== 'other'; q('[data-fvm-refbox]').hidden = !cur || cur.method === 'cash';
      var v = String(q('[data-fvm-amt]').value || '').trim(), ok = cur && /^[0-9]+(\.[0-9]{1,2})?$/.test(v) && num(v) > 0 && num(v) <= Math.min(credit, num(cur.amount) - num(cur.refunded));
      send.disabled = !ok || (cur && cur.method === 'cash' && !canPay); q('[data-fvm-calc]').hidden = !ok;
      if (cur && cur.method === 'cash' && !canPay) { err.hidden = false; err.textContent = 'افتح ورديتك الأول (ودرجك لازم يكون بيصرف).'; } else err.hidden = true;
      if (ok) q('[data-fvm-calc]').innerHTML = (cur.method === 'cash' ? 'هيطلع من الدرج بتاعك <b>' + esc(money(v)) + '</b>' : 'هيترجع بنفس طريقة الدفع (' + esc(METHOD[cur.method] || cur.method) + ')') + ' · الإيصال يفضل ' + esc(money(cur.amount)) + ' وجنبه «مسترد ' + esc(money(v)) + '»';
    }
    pickReceipts(W, ctx.receipts, true, function (r) { cur = r; paint(); });
    q('[data-fvm-amt]').oninput = paint; q('[data-fvm-why]').onchange = paint;
    send.onclick = function () {
      var why = q('[data-fvm-why]').value === 'other' ? String(q('[data-fvm-why2]').value || '').trim() : q('[data-fvm-why]').value;
      if (why.length < 3) { err.hidden = false; err.textContent = 'اكتب السبب (3 حروف على الأقل)'; return; }
      var ref = cur.method === 'cash' ? 'كاش من الدرج' : String(q('[data-fvm-ref]').value || '').trim();
      if (ref.length < 2) { err.hidden = false; err.textContent = 'اكتب رقم العملية'; return; }
      send.disabled = true;
      request(ws, { kind: 'refund', subject_id: cur.id, amount: String(q('[data-fvm-amt]').value).trim(), shift_id: ctx.my_shift_id, reference: ref, reason: 'رجّعت فلوس لمريض: ' + why, evidence: cur.receipt_no || 'إيصال' })
        .then(function () { toast('اتبعت للحسابات ✓'); sent(W, '<p class="fvm-wait">⏳ اتبعت للحسابات — مستني الموافقة.</p><p class="fvm-note">بعد الموافقة الاسترداد يتسجل من درجك.</p>'); if (done) done(); },
          function (e) { send.disabled = false; err.hidden = false; err.textContent = e.message || 'حصل خطأ'; });
    };
    return W;
  }

  /* ---------- the section inside the visit panel ---------- */
  function mount(host, appointmentId, ws) {
    if (!host || !appointmentId || !ws) return Promise.resolve(null);
    css(); host.hidden = true;
    return withSelf(appointmentId, ws).then(function (ctx) {
      if (!host.isConnected || !ctx || !(ctx.receipts || []).length) return null;
      host.hidden = false;
      host.innerHTML = '<div class="fvm" data-fvm><p class="fvm-t">غلط في الفلوس؟ اختار اللي حصل:</p>' +
        (hasSelf(ctx) ? '<button type="button" class="fvm-opt" data-fvm-opt="method"><span><b>طريقة الدفع غلط</b><small>سجّلت كاش والمريض حوّل، أو العكس</small></span><em>←</em></button>' : '') +
        (recOnly() && !hasSelf(ctx) ? '' : '<button type="button" class="fvm-opt" data-fvm-opt="amount"><span><b>المبلغ اللي اتحصّل اتكتب غلط</b><small>' + (hasSelf(ctx) ? 'المريض دفع أكتر من المكتوب: يتصلّح فورًا' : 'كتبت في الإيصال رقم غير اللي المريض دفعه فعلاً') + '</small></span><em>←</em></button>') +
        '<button type="button" class="fvm-opt" data-fvm-opt="price"><span><b>الخدمة اتسجلت غلط / بسعر غلط</b><small>الخدمة نفسها أو سعرها مش الصح، والمريض دفع خلاص</small></span><em>←</em></button>' +
        '<button type="button" class="fvm-opt" data-fvm-opt="refund"><span><b>رجّعت فلوس لمريض</b><small>المريض أخد فلوس منك من الدرج</small></span><em>←</em></button>' +
        (hasSelf(ctx) ? '<p class="fvm-note" data-fvm-lower>لو المبلغ هيقل، بيتبعت للحسابات توافق عليه.</p>' : '') + '</div>';
      var again = function () { mount(host, appointmentId, ws); };
      var amountBtn = host.querySelector('[data-fvm-opt="amount"]'); if (amountBtn) amountBtn.onclick = function () { amountWrong(ctx, ws, again); };
      var methodBtn = host.querySelector('[data-fvm-opt="method"]'); if (methodBtn) methodBtn.onclick = function () { methodWrong(ctx, ws, again); };
      host.querySelector('[data-fvm-opt="price"]').onclick = function () { priceWrong(ctx, ws, again); };
      host.querySelector('[data-fvm-opt="refund"]').onclick = function () { refund(ctx, ws, again); };
      return ctx;
    }, function () { host.hidden = true; return null; });
  }
  /* «زراير المريض» → «تصليح خدمة أو سعر» opens the same three windows from its own «إيه اللي غلط؟» list (one context fetch). */
  function context(appointmentId, ws) { return withSelf(appointmentId, ws); }
  function choose(kind, ctx, ws, done) { return kind === 'method' ? methodWrong(ctx, ws, done) : kind === 'amount' && (!recOnly() || hasSelf(ctx)) ? amountWrong(ctx, ws, done) : kind === 'price' ? priceWrong(ctx, ws, done) : kind === 'refund' ? refund(ctx, ws, done) : null; }
  w.SSMPDFixVisitMoney = { mount: mount, context: context, choose: choose, hasSelf: hasSelf, mine: mine, selfUi: selfUi, _t: { amountWrong: amountWrong, priceWrong: priceWrong, refund: refund } };
})(window, document);
