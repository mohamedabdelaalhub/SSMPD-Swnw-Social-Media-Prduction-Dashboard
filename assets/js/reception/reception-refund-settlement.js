/* «تسوية استرداد اتدفع خلاص» + «الأتعاب على مين؟» + the doctor's debts on «حساب الطبيب» (owner 2026-12-07 «نفّذ الاسترداد» on the mockup
   docs/ui-references/mockups/refund-settlement.html, PR #1264; server public.clinic_reception_refund_settlement + public.clinic_reception_doctor_debts,
   mig 20261207850000). The money already left OUTSIDE the system («ياخد فلوسه ويمشي وبعدين احنا نسوي الحدوته»); this records it after the fact:
   the case (type-to-search by RX / patient / phone / file), the amount, when (date + time), who paid, from where (درج وردية فلان / من جيب فلان =
   عهدة تترجعله / إنستا باي / تحويل بنكي), a REQUIRED reason, and «الأتعاب على مين؟» with the numbers live from the server. «امتى اتدفع الاسترداد؟»
   (same shift / another shift the same day / another day) is detected by the server, never chosen. It goes to approval like «إشعار دائن»
   (the financial manager; never the person who filed it) and nothing is booked before that; everything is booked on the approval day.
   Entry points: «إجراءات سريعة» (a row added to the reception sheet), «بلاغات الغلطات» (a button for the accounts) and SSMPDRefundSettlement.open().
   Tabs: «تسوية جديدة» · «التسويات» (FM: اعتمد / ارفض through the existing clinic_reception_command 'request_review') · «عهد للموظفين» (accounts:
   «رجّعها» + a printed receipt via swnw-print.js). «حساب الطبيب» (reception-doctor-payout.js) gets ONE debts card from clinic_reception_doctor_debts:
   every debt whatever made it (refund, void / credit note after the payout like RX-189, correction …), a full Arabic sentence per case, and
   its deduction log; every number opens the case behind it. Every window has ✕ (rule 10). */
(function (w, d) {
  'use strict';
  if (w.SSMPDRefundSettlement) return;
  var ALLOWED = ['reception', 'accountant', 'financial_manager', 'general_manager', 'super_admin'];
  var REASONS = [['service', 'شكوى من الخدمة'], ['price', 'السعر'], ['wait', 'الانتظار'], ['other', 'غيره']];
  var CHANNELS = [['shift', 'درج وردية', 'الفلوس طلعت من درج الوردية — بيتخصم من نقدية الوردية لما يتعتمد.'],
    ['pocket', 'من جيب', 'دفع من فلوسه، فالمركز مديون له بالمبلغ لحد ما يترجعله (عهدة).'],
    ['instapay', 'إنستا باي', 'من حساب المركز — اكتب رقم العملية.'], ['bank', 'تحويل بنكي', 'من حساب المركز في البنك — اكتب رقم التحويل.']];
  var TIMING = { same_shift: ['أ', 'نفس الوردية', 'ولسه مفتوحة'], other_shift: ['ب', 'وردية تانية', 'في نفس اليوم'], other_day: ['ج', 'يوم تاني', 'بعد يوم الخدمة'] };
  var TIMING_TEXT = {
    same_shift: 'الفلوس بتطلع من نفس الدرج قبل القفل، والمتوقّع في الدرج بيقل بالمبلغ — العدّ بيتظبط لوحده.',
    other_shift: 'الدفع الأصلي بيفضل على ورديته، والاسترداد بيتسجل على الوردية اللي دفعت. الوردية الأصلية المقفولة ما بتتعدلش أبداً.',
    other_day: 'زي الوردية التانية، وكمان الإيراد بيتعكس بتاريخ يوم الاسترداد مش يوم الخدمة.' };
  var STATUS = { pending: ['مستني اعتماد المدير المالي', 'warn'], approved: ['اتعتمد واتسجل', 'ok'], rejected: ['اترفض', 'bad'] };
  var state = { last: null };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(String(v == null ? '' : v).replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).replace(/,/g, '')); return isFinite(n) ? n : NaN; }
  function money(v) { return Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 2 }) + ' ج'; }
  function day(v) { try { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long' }); } catch (e) { return ''; } }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'x' + Date.now() + Math.random().toString(16).slice(2); }
  function toast(m, bad) { var T = w.SSMPDToast; if (T && typeof T.show === 'function') T.show(m, bad ? 'error' : 'success'); }
  function roles() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) return []; return w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; }
  function allowed() { var r = roles(); return ALLOWED.some(function (x) { return r.indexOf(x) !== -1; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function call(name, args) {
    var c = client(); if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('الاتصال غير متاح'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر التنفيذ'); return r ? r.data : null; });
  }
  function rpc(ws, action, payload, token) { return call('clinic_reception_refund_settlement', { p_workspace: ws || null, p_action: action, p_payload: payload || {}, p_token: token || null }); }
  function wsNow() {
    var T = w.SSMPDTodayOps, c = T && T.context && T.context(); if (c && c.workspace) return typeof c.workspace === 'object' ? c.workspace.id : c.workspace;
    var s = d.querySelector('[data-doctor-pay-workspace]'); return s ? s.getAttribute('data-doctor-pay-workspace') : null;
  }
  function caseLink(invoiceId, ref, inner) {
    var CD = w.SSMPDCaseDetails, m = /^RX-(\d+)$/.exec(String(ref || ''));
    if (CD && invoiceId) return CD.link('data-case-invoice="' + esc(invoiceId) + '" data-case-no="' + esc(m ? m[1] : '') + '"', inner);
    return '<span>' + inner + '</span>';
  }
  /* Cairo wall clock (date + time inputs) → ISO instant */
  function cairoISO(dv, tv) {
    var p = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dv || ''), t = /^(\d{1,2}):(\d{2})/.exec(tv || ''); if (!p || !t) return null;
    var guess = Date.UTC(+p[1], +p[2] - 1, +p[3], +t[1], +t[2]);
    function offset(ms) { var f = new Intl.DateTimeFormat('en-US', { timeZone: 'Africa/Cairo', hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).formatToParts(new Date(ms)), g = {};
      f.forEach(function (x) { g[x.type] = x.value; }); return Date.UTC(+g.year, +g.month - 1, +g.day, +g.hour % 24, +g.minute) - ms; }
    var ms = guess - offset(guess); ms = guess - offset(ms); return new Date(ms).toISOString();
  }
  function cairoParts(date) {
    var f = new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).formatToParts(date), g = {};
    f.forEach(function (x) { g[x.type] = x.value; }); return { date: g.year + '-' + g.month + '-' + g.day, time: g.hour + ':' + g.minute };
  }

  /* ---------------- the window ---------------- */
  function shell(title) {
    var o = d.createElement('div'); o.className = 'dp-backdrop rs-backdrop'; o.setAttribute('data-rs', '');
    o.innerHTML = '<div class="dp-modal rs-modal calm" role="dialog" aria-modal="true" aria-labelledby="rs-title"><header><h2 id="rs-title"></h2>' +
      '<button type="button" class="dp-x" data-rs-close aria-label="إغلاق">✕</button></header><div class="dp-body rs-body"><p role="status">جاري التحميل…</p></div></div>';
    o.querySelector('h2').textContent = title; d.body.appendChild(o);
    function close() { o.remove(); d.removeEventListener('keydown', onKey); }
    function onKey(e) { if (e.key === 'Escape') close(); }
    o.querySelector('[data-rs-close]').onclick = close;
    o.addEventListener('click', function (e) { if (e.target === o) close(); });
    d.addEventListener('keydown', onKey);
    return { el: o, body: o.querySelector('.rs-body'), close: close, title: function (t) { o.querySelector('h2').textContent = t; } };
  }
  function tabsHtml(opts, tab) {
    var t = [['new', 'تسوية جديدة'], ['list', 'التسويات']]; if (opts && opts.finance) t.push(['custody', 'عهد للموظفين']);
    return '<div class="rs-tabs-top" role="tablist">' + t.map(function (x) { return '<button type="button" role="tab" class="rs-ttab' + (x[0] === tab ? ' on' : '') + '" aria-selected="' + (x[0] === tab) + '" data-rs-tab="' + x[0] + '">' + esc(x[1]) + '</button>'; }).join('') + '</div>';
  }
  function open(ws, opt) {
    opt = opt || {}; ws = ws || wsNow();
    var old = d.querySelector('[data-rs]'); if (old) old.remove();
    var m = shell('تسوية استرداد اتدفع خلاص');
    var S = { ws: ws, m: m, opts: null, tab: opt.tab || 'new' };
    rpc(ws, 'options', {}).then(function (o) { S.opts = o; S.ws = o.workspace_id || ws; go(S, S.tab); })
      .catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(e.message) + '</p>'; });
    state.last = S; return S;
  }
  function go(S, tab) {
    S.tab = tab;
    S.m.title(tab === 'new' ? 'تسوية استرداد اتدفع خلاص' : tab === 'list' ? 'تسويات الاسترداد' : 'عهد للموظفين — فلوس دفعوها من جيبهم');
    if (tab === 'list') return listView(S); if (tab === 'custody') return custodyView(S); return formView(S);
  }
  function wireTabs(S) { S.m.body.querySelectorAll('[data-rs-tab]').forEach(function (b) { b.onclick = function () { go(S, b.getAttribute('data-rs-tab')); }; }); }

  /* ---------------- 1+2. the form ---------------- */
  function formView(S) {
    var o = S.opts, now = cairoParts(new Date()), F = { invoice: null, quote: null, channel: null, reason: null, policy: null, token: uuid(), busy: false };
    var staff = (o.staff || []).map(function (a) { return '<option value="' + esc(a.id) + '"' + (a.id === o.me ? ' selected' : '') + '>' + esc(a.name) + '</option>'; }).join('');
    S.m.body.innerHTML = tabsHtml(o, 'new') +
      '<div class="rs-banner"><span class="calm-halo orange" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg></span>' +
      '<span>الفلوس رجعت للمريض <b>قبل كده بره السيستم</b>. هنا بتسجّل اللي حصل عشان الحسابات تتسوّى. مفيش فلوس هتطلع من الدرج دلوقتي.</span></div>' +
      '<div class="rs-f"><span class="rs-l">الفاتورة / الحالة <span class="rs-req">*</span></span>' +
      '<input type="search" class="rs-in" data-rs-q placeholder="اكتب رقم الـRX أو اسم المريض أو تليفونه أو رقم الملف" aria-label="دوّر على الحالة" autocomplete="off">' +
      '<div class="rs-results" data-rs-results role="listbox" aria-label="الحالات"></div></div>' +
      '<div data-rs-case-card></div>' +
      '<div class="rs-2"><label class="rs-f"><span class="rs-l">المبلغ اللي رجع <span class="rs-req">*</span></span><input class="rs-in" type="text" inputmode="decimal" data-rs-amount><small data-rs-amount-hint></small></label>' +
      '<label class="rs-f"><span class="rs-l">اتدفع يوم <span class="rs-req">*</span></span><input class="rs-in" type="date" data-rs-date value="' + esc(now.date) + '" max="' + esc(now.date) + '"></label>' +
      '<label class="rs-f"><span class="rs-l">الساعة <span class="rs-req">*</span></span><input class="rs-in" type="time" data-rs-time value="' + esc(now.time) + '"></label></div>' +
      '<label class="rs-f"><span class="rs-l">مين اللي دفع؟ <span class="rs-req">*</span></span><select class="rs-in" data-rs-paid-by data-searchable aria-label="الموظف اللي دفع">' + staff + '</select></label>' +
      '<div class="rs-f"><span class="rs-l">اتدفع منين؟ <span class="rs-req">*</span></span><div class="rs-src" role="radiogroup" aria-label="اتدفع منين" data-rs-channels></div></div>' +
      '<label class="rs-f" data-rs-shift-wrap hidden><span class="rs-l">أنهي درج؟ <span class="rs-req">*</span></span><select class="rs-in" data-rs-shift aria-label="درج الوردية"></select><small>الدروج المفتوحة دلوقتي بس — الوردية المقفولة ما بتتعدلش.</small></label>' +
      '<label class="rs-f" data-rs-ref-wrap hidden><span class="rs-l">رقم العملية / التحويل <span class="rs-req">*</span></span><input class="rs-in" type="text" data-rs-ref maxlength="80"></label>' +
      '<div class="rs-custody" data-rs-custody hidden></div>' +
      '<section class="rs-when" data-rs-when aria-label="امتى اتدفع الاسترداد"></section>' +
      '<div class="rs-f"><span class="rs-l">السبب <span class="rs-req">*</span></span><div class="rs-chips" role="radiogroup" aria-label="سبب الاسترداد">' +
      REASONS.map(function (r) { return '<button type="button" class="rs-chip" data-rs-reason="' + r[0] + '" aria-pressed="false">' + esc(r[1]) + '</button>'; }).join('') + '</div>' +
      '<textarea class="rs-in" data-rs-reason-text rows="3" maxlength="500" aria-label="اكتب اللي حصل" placeholder="اكتب اللي حصل — مثلاً: المريض اشتكى إن الكشف كان سريع وطلب فلوسه"></textarea>' +
      '<small>إجباري — بيتكتب زي ما هو على الحالة، وعلى حساب الطبيب لو المديونية عليه.</small></div>' +
      '<div class="rs-f"><span class="rs-l">الأتعاب على مين؟ <span class="rs-req">*</span></span><div class="rs-who" role="radiogroup" aria-label="الأتعاب على مين" data-rs-who></div></div>' +
      '<section class="rs-sum" data-rs-sum aria-label="اللي هيحصل لما يتعتمد"></section>' +
      '<div class="rs-approve"><span class="calm-halo" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6z"/><path d="M9 12l2 2 4-4"/></svg></span>' +
      '<span>بيروح للاعتماد <b>زي «إشعار دائن لخدمة» بالظبط</b>: المدير المالي يعتمد، <b>ومينفعش اللي سجّل الطلب هو اللي يعتمده</b>. ولحد الاعتماد مفيش أي رقم بيتغيّر، وبعد الاعتماد كله بيتسجل <b>بتاريخ يوم الاعتماد</b>.</span></div>' +
      '<p class="dp-error" data-rs-err role="alert" hidden></p>' +
      '<div class="rs-foot"><button type="button" class="calm-btn outline" data-rs-back>رجوع</button><button type="button" class="calm-btn primary" data-rs-send disabled>ابعت للاعتماد</button></div>';
    wireTabs(S);
    var B = S.m.body, q = B.querySelector('[data-rs-q]'), res = B.querySelector('[data-rs-results]'), amt = B.querySelector('[data-rs-amount]');
    var err = B.querySelector('[data-rs-err]'), send = B.querySelector('[data-rs-send]'), timer = null, qtimer = null, seq = 0;
    function cases(text) {
      var my = ++seq; res.innerHTML = '<p class="dp-muted">جاري البحث…</p>';
      rpc(S.ws, 'cases', { q: text || '' }).then(function (r) {
        if (my !== seq) return; var list = (r && r.cases) || [];
        res.innerHTML = list.length ? list.map(function (c) {
          return '<button type="button" role="option" class="rs-case' + (F.invoice === c.invoice_id ? ' on' : '') + '" data-rs-case="' + esc(c.invoice_id) + '" aria-selected="' + (F.invoice === c.invoice_id) + '"><b><bdi dir="ltr">' + esc(c.reference) + '</bdi> — ' + esc(c.patient) + '</b><small>' + esc(c.service || '') + (c.doctor ? ' · ' + esc(c.doctor) : '') + ' · ' + money(c.amount) + ' · ' + esc(day(c.created_at)) + '</small></button>';
        }).join('') : '<p class="dp-muted">مفيش حالات مدفوعة بالاسم ده. جرّب رقم الـRX أو التليفون.</p>';
        res.querySelectorAll('[data-rs-case]').forEach(function (b) { b.onclick = function () { F.invoice = b.getAttribute('data-rs-case'); amt.value = ''; cases(q.value.trim()); requote(true); }; });
      }).catch(function (e) { if (my === seq) res.innerHTML = '<p class="dp-error">' + esc(e.message) + '</p>'; });
    }
    q.oninput = function () { clearTimeout(qtimer); qtimer = setTimeout(function () { cases(q.value.trim()); }, 300); };
    cases('');
    // channels
    var payBy = B.querySelector('[data-rs-paid-by]'), shiftSel = B.querySelector('[data-rs-shift]');
    function whoName() { var o2 = payBy.options[payBy.selectedIndex]; return o2 ? o2.textContent : ''; }
    function drawChannels() {
      var n = whoName();
      B.querySelector('[data-rs-channels]').innerHTML = CHANNELS.map(function (c) {
        var label = c[0] === 'shift' ? 'درج وردية ' + n : c[0] === 'pocket' ? 'من جيب ' + n + ' — عهدة تترجعله' : c[1];
        return '<label class="rs-opt' + (F.channel === c[0] ? ' on' : '') + '"><input type="radio" name="rs-ch" value="' + c[0] + '" data-rs-channel' + (F.channel === c[0] ? ' checked' : '') + '>' + esc(label) + '<small>' + esc(c[2]) + '</small></label>';
      }).join('');
      B.querySelectorAll('[data-rs-channel]').forEach(function (r) { r.onchange = function () { F.channel = r.value; drawChannels(); channelParts(); requote(); }; });
    }
    function channelParts() {
      var mine = (o.shifts || []).filter(function (s) { return s.cashier_id === payBy.value; });
      B.querySelector('[data-rs-shift-wrap]').hidden = F.channel !== 'shift';
      shiftSel.innerHTML = mine.length ? mine.map(function (s) { return '<option value="' + esc(s.id) + '">' + esc(s.register + ' — ' + s.owner + ' — من ' + when(s.opened_at)) + '</option>'; }).join('') : '<option value="">مفيش درج مفتوح باسم ' + esc(whoName()) + ' دلوقتي</option>';
      B.querySelector('[data-rs-ref-wrap]').hidden = F.channel !== 'instapay' && F.channel !== 'bank';
      var cu = B.querySelector('[data-rs-custody]'); cu.hidden = F.channel !== 'pocket';
      if (F.channel === 'pocket') cu.innerHTML = '<b>هيتسجل لـ' + esc(whoName()) + ': ' + money(num(amt.value) || 0) + ' عهدة ليه على المركز</b><span>بتبان في «عهد للموظفين» وتترجعله من الخزينة بإيصال، ولحد ما تترجع بتفضل ظاهرة.</span>';
    }
    payBy.onchange = function () { drawChannels(); channelParts(); requote(); };
    shiftSel.onchange = function () { requote(); };
    drawChannels(); channelParts();
    B.querySelectorAll('[data-rs-reason]').forEach(function (b) { b.onclick = function () { F.reason = b.getAttribute('data-rs-reason');
      B.querySelectorAll('[data-rs-reason]').forEach(function (x) { var on = x === b; x.classList.toggle('on', on); x.setAttribute('aria-pressed', on ? 'true' : 'false'); }); ready(); }; });
    B.querySelector('[data-rs-reason-text]').oninput = ready;
    B.querySelector('[data-rs-ref]').oninput = ready;
    amt.oninput = function () { channelParts(); requote(); };
    B.querySelector('[data-rs-date]').onchange = requote; B.querySelector('[data-rs-time]').onchange = requote;
    B.querySelector('[data-rs-back]').onclick = S.m.close;
    function payload() {
      return { invoice_id: F.invoice, amount: num(amt.value) > 0 ? num(amt.value) : undefined, paid_at: cairoISO(B.querySelector('[data-rs-date]').value, B.querySelector('[data-rs-time]').value),
        paid_by: payBy.value, channel: F.channel, shift_id: F.channel === 'shift' ? shiftSel.value || null : null, reference: B.querySelector('[data-rs-ref]').value.trim(),
        reason_kind: F.reason, reason: B.querySelector('[data-rs-reason-text]').value.trim(), fee_policy: F.policy || 'doctor' };
    }
    function requote(fresh) {
      if (!F.invoice) return; clearTimeout(timer);
      timer = setTimeout(function () {
        var p = payload(); if (fresh) delete p.amount;
        rpc(S.ws, 'quote', p).then(function (x) { F.quote = x; if (fresh || !(num(amt.value) > 0)) amt.value = String(Number(x.amount)); paintQuote(); }).catch(function (e) { err.hidden = false; err.textContent = e.message; });
      }, fresh ? 0 : 250);
    }
    function paintQuote() {
      var x = F.quote; if (!x) return; err.hidden = true;
      B.querySelector('[data-rs-amount-hint]').textContent = 'مينفعش أكتر من ' + money(x.refundable) + '.';
      B.querySelector('[data-rs-case-card]').innerHTML = '<div class="rs-case-card" data-rs-picked><b>' + caseLink(x.invoice_id, x.reference, '<bdi dir="ltr">' + esc(x.reference) + '</bdi> — ' + esc(x.service) + ' — ' + money(x.invoice_amount)) + '</b>' +
        '<div class="kv"><span>المريض: <b>' + esc(x.patient) + '</b></span><span>الطبيب: <b>' + esc(x.doctor || '—') + '</b></span></div>' +
        '<div class="kv"><span>اتدفعت: ' + caseLink(x.invoice_id, x.reference, '<b>' + money(x.paid) + '</b>') + (x.origin && x.origin.at ? ' · ' + esc(when(x.origin.at)) : '') + (x.origin && x.origin.owner ? ' · حصّلتها وردية ' + esc(x.origin.owner) : '') + '</span>' +
        '<span>أتعاب الطبيب: ' + caseLink(x.invoice_id, x.reference, '<b>' + money(x.fee) + '</b>') + ' (اتصرف منها ' + caseLink(x.invoice_id, x.reference, '<b>' + money(x.paid_out) + '</b>') + ')</span></div></div>';
      var t = x.timing, tw = TIMING[t] || TIMING.other_shift;
      B.querySelector('[data-rs-when]').innerHTML = '<div class="rs-when-h"><b>امتى اتدفع الاسترداد؟</b><small>بيتعرف لوحده من «اتدفع يوم/الساعة» و«اتدفع منين» — مش محتاج تختار.</small></div>' +
        '<div class="rs-tabs" role="tablist">' + ['same_shift', 'other_shift', 'other_day'].map(function (k) { var v = TIMING[k]; return '<span class="rs-tab' + (k === t ? ' on' : '') + '" role="tab" aria-selected="' + (k === t) + '" data-rs-timing="' + k + '"><b>' + v[0] + '</b><span>' + esc(v[1]) + '<small>' + esc(v[2]) + '</small></span></span>'; }).join('') + '</div>' +
        '<div class="rs-route"><span>حصّلها: <b>' + esc(x.origin && x.origin.owner ? 'وردية ' + x.origin.owner : (x.origin && x.origin.method ? 'من غير درج' : '—')) + ' — ' + esc(day(x.origin && x.origin.at)) + '</b> ' + (x.origin && x.origin.owner ? '<span class="calm-status' + (x.origin.open ? ' blue' : '') + '">' + (x.origin.open ? 'مفتوحة' : 'اتقفلت') + '</span>' : '') + '</span>' +
        '<span class="arr" aria-hidden="true">←</span><span>رجّعها: <b>' + esc(x.paying && x.paying.owner ? 'وردية ' + x.paying.owner : whoName()) + ' — ' + esc(day(x.paid_at)) + '</b>' + (x.paying && x.paying.owner ? ' <span class="calm-status' + (x.paying.open ? ' blue' : '') + '">' + (x.paying.open ? 'مفتوحة' : 'اتقفلت') + '</span>' : '') + '</span></div>' +
        '<p class="rs-case-text" data-rs-timing-text><b>' + esc(tw[0] + ' · ' + tw[1] + ' ' + tw[2] + ':') + '</b> ' + esc(TIMING_TEXT[t] || '') + '</p>' +
        '<div class="rs-rule"><b>الإيراد بيتعكس في يوم الاسترداد — يوم الخدمة والشهر اللي اتقفل ما بيتغيّروش.</b><ul>' +
        '<li>تقرير يوم ' + esc(day(x.service_day)) + ' (يوم الخدمة) بيفضل زي ما هو.</li><li>تقرير يوم الاعتماد بيبان فيه سطر «مردودات / استرداد» بيقلل صافي اليوم.</li>' +
        '<li>لو الشهر اتغيّر: إيراد الشهر اللي فات بيفضل، والشهر الجديد بيبان فيه المردود.</li><li>مديونية الطبيب كمان بتتسجل بتاريخ يوم الاعتماد.</li></ul></div>';
      var c = x.fee_if_center || {}, dd = x.fee_if_doctor || {};
      function lk(v) { return caseLink(x.invoice_id, x.reference, '<b>' + money(v) + '</b>'); }
      B.querySelector('[data-rs-who]').innerHTML =
        '<label class="rs-pol' + (F.policy === 'center' ? ' on' : '') + '"><span><input type="radio" name="rs-pol" value="center" data-rs-policy' + (F.policy === 'center' ? ' checked' : '') + '>المركز يتحمّل بالكامل</span>' +
        '<p>الأتعاب ما بتتلغيش، والطبيب بياخد حقه كامل. الخسارة كلها على المركز.</p><div class="rs-math"><div><span>بيرجع للمريض</span>' + lk(x.amount) + '</div><div><span>أتعاب الطبيب</span><span>تفضل ' + lk(c.kept) + '</span></div>' +
        '<div><span>لسه ليه تتصرف</span>' + lk(c.still_due) + '</div><div class="tot loss"><span>خسارة المركز</span>' + lk(c.loss) + '</div></div></label>' +
        '<label class="rs-pol' + (F.policy === 'doctor' ? ' on' : '') + '"><span><input type="radio" name="rs-pol" value="doctor" data-rs-policy' + (F.policy === 'doctor' ? ' checked' : '') + '>تتحصّل من الطبيب</span>' +
        '<p>نصيب الطبيب بيتلغي بنسبة الاسترداد، واللي كان اتصرف له بيتسجل <b>مديونية</b> على حسابه بالحالة والسبب.</p><div class="rs-math"><div><span>بيرجع للمريض</span>' + lk(x.amount) + '</div>' +
        '<div><span>الأتعاب اللي بتتلغي</span>' + lk(dd.reversed) + '</div><div><span>منهم لسه ما اتصرفش ← بيتشال</span>' + lk(dd.cancelled) + '</div>' +
        '<div class="tot"><span>مديونية على الطبيب</span>' + lk(dd.debt) + '</div><div class="loss"><span>خسارة المركز</span>' + lk(dd.loss) + '</div></div></label>';
      B.querySelectorAll('[data-rs-policy]').forEach(function (r) { r.onchange = function () { F.policy = r.value; requote(); }; });
      var who = whoName(), ch = F.channel, pol = F.policy, chText = ch === 'shift' ? 'من درج وردية ' + who + ' (الدرج بيقل بالمبلغ)' : ch === 'pocket' ? 'من جيب ' + who + ' — فبيتسجل لـ' + who + ' ' + money(x.amount) + ' عهدة تترجعله من الخزينة' : ch === 'instapay' ? 'من إنستا باي المركز' : ch === 'bank' ? 'بتحويل بنكي من حساب المركز' : '(اختار اتدفع منين)';
      B.querySelector('[data-rs-sum]').innerHTML = '<h3>اللي هيحصل لما المدير المالي يعتمد</h3><ol>' +
        '<li>' + caseLink(x.invoice_id, x.reference, '<b><bdi dir="ltr">' + esc(x.reference) + '</bdi></b>') + ' بيتسجل عليها «إشعار دائن» بـ' + lk(x.amount) + ' بسبب «' + esc((REASONS.filter(function (r) { return r[0] === F.reason; })[0] || [0, 'السبب'])[1]) + '» — بتاريخ يوم الاعتماد.</li>' +
        '<li>المبلغ بيتسجل إنه رجع للمريض يوم ' + esc(when(x.paid_at)) + ' ' + esc(chText) + '.</li>' +
        (pol === 'center' ? '<li>أتعاب ' + esc(x.doctor || 'الطبيب') + ' بتفضل زي ما هي (' + lk(c.kept) + ')، والمركز بيتحمّل ' + lk(c.loss) + '.</li>'
          : pol === 'doctor' ? '<li>' + esc(x.doctor || 'الطبيب') + ': ' + lk(dd.cancelled) + ' لسه ما اتصرفتش بتتشال من مستحقاته، و' + lk(dd.debt) + ' اتصرفت بتبقى <b>مديونية</b> عليه مكتوب عليها «استرداد ' + esc(x.reference) + '» والسبب.</li>' +
            (Number(dd.debt) > 0 ? '<li>المديونية بتتخصم لوحدها من أول أتعاب جاية ليه (كشوفات أو جلسات) لحد ما تخلص، وكل خصم بيتسجل سطر لوحده في «حساب الطبيب».</li>' : '') : '<li>(اختار الأتعاب على مين)</li>') +
        (x.needs_owner ? '<li><b>الحالة أقدم من 30 يوم — الاعتماد للمالك بس.</b></li>' : '') + '</ol>';
      ready();
    }
    function ready() {
      var p = payload(), ok = !!(F.quote && p.invoice_id && p.amount > 0 && p.amount <= Number(F.quote.refundable) && p.paid_at && p.paid_by && p.channel && p.reason_kind && p.reason.length >= 5 && F.policy &&
        (p.channel !== 'shift' || p.shift_id) && (['instapay', 'bank'].indexOf(p.channel) === -1 || p.reference.length >= 2));
      send.disabled = !ok || F.busy;
    }
    send.onclick = function () {
      if (send.disabled) return; F.busy = true; send.disabled = true; err.hidden = true;
      rpc(S.ws, 'file', payload(), F.token).then(function (r) { F.busy = false; done(S, r); toast('اتبعتت للاعتماد ✓'); })
        .catch(function (e) { F.busy = false; err.hidden = false; err.textContent = e.message; ready(); toast(e.message, true); });
    };
  }
  function done(S, r) {
    S.m.body.innerHTML = tabsHtml(S.opts, 'new') + '<div class="rs-done" data-rs-done><span class="calm-halo green" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"><path d="M5 12l5 5 9-10"/></svg></span>' +
      '<b>التسوية اتبعتت للاعتماد</b><p>' + sentence(r) + '</p><p class="dp-muted">لحد ما المدير المالي يعتمد مفيش أي رقم بيتغيّر.</p>' +
      '<div class="rs-foot"><button type="button" class="calm-btn outline" data-rs-new>تسوية جديدة</button><button type="button" class="calm-btn" data-rs-to-list>شوف التسويات</button><button type="button" class="calm-btn primary" data-rs-finish>تمام</button></div></div>';
    wireTabs(S);
    S.m.body.querySelector('[data-rs-new]').onclick = function () { go(S, 'new'); };
    S.m.body.querySelector('[data-rs-to-list]').onclick = function () { go(S, 'list'); };
    S.m.body.querySelector('[data-rs-finish]').onclick = S.m.close;
  }
  /* one full sentence per settlement, readable by a new employee */
  function sentence(r) {
    var ch = r.channel === 'shift' ? 'من درج وردية ' + r.paid_by_name : r.channel === 'pocket' ? 'من جيب ' + r.paid_by_name + ' (عهدة تترجعله)' : r.channel === 'instapay' ? 'بإنستا باي' : 'بتحويل بنكي';
    return 'المريض ' + esc(r.patient || '') + ' (' + caseLink(r.invoice_id, r.reference, '<bdi dir="ltr">' + esc(r.reference) + '</bdi>') + ' — ' + esc(r.service || '') + ') رجعتله ' +
      caseLink(r.invoice_id, r.reference, '<b>' + money(r.amount) + '</b>') + ' يوم ' + esc(when(r.paid_at)) + ' ' + esc(ch) + '، بسبب «' + esc(r.reason_label) + '»: ' + esc(r.reason) + '. ' +
      (r.fee_policy === 'center' ? 'المركز اتحمّل الخسارة والطبيب أخد حقه كامل.' : 'نصيب ' + esc(r.doctor || 'الطبيب') + ' بيتلغي، واللي كان اتصرف له بيبقى مديونية عليه' + (Number(r.debt_amount) > 0 ? ' (' + caseLink(r.invoice_id, r.reference, '<b>' + money(r.debt_amount) + '</b>') + ')' : '') + '.');
  }

  /* ---------------- list (FM decides here) ---------------- */
  function listView(S) {
    S.m.body.innerHTML = tabsHtml(S.opts, 'list') + '<p role="status">جاري التحميل…</p>'; wireTabs(S);
    rpc(S.ws, 'list', {}).then(function (x) {
      var rows = (x && x.rows) || [], me = x && x.me;
      S.m.body.innerHTML = tabsHtml(S.opts, 'list') + (rows.length ? '<div class="rs-list">' + rows.map(function (r) {
        var st = STATUS[r.status] || [r.status, 'info'], mine = r.created_by === me, decide = x.can_decide && r.status === 'pending' && !mine;
        return '<article class="rs-row" data-rs-row="' + esc(r.id) + '"><div class="rs-row-h"><span class="rs-st is-' + st[1] + '">' + esc(st[0]) + '</span>' +
          '<span class="rs-row-meta">' + esc(TIMING[r.timing] ? TIMING[r.timing][1] + ' ' + TIMING[r.timing][2] : '') + ' · سجّلها ' + esc(r.created_by_name) + ' · ' + esc(when(r.created_at)) + '</span></div>' +
          '<p class="rs-case-text">' + sentence(r) + '</p>' +
          (r.status !== 'pending' && r.decided_by_name ? '<p class="dp-muted">' + (r.status === 'approved' ? 'اعتمدها ' : 'رفضها ') + esc(r.decided_by_name) + ' · ' + esc(when(r.decided_at)) + '</p>' : '') +
          (r.status === 'pending' && mine ? '<p class="dp-muted">مستنية المدير المالي — إنت اللي سجّلتها فمينفعش تعتمدها.</p>' : '') +
          (r.needs_owner && r.status === 'pending' ? '<p class="dp-muted"><b>أقدم من 30 يوم — الاعتماد للمالك بس.</b></p>' : '') +
          (decide ? '<div class="rs-decide"><input type="text" class="rs-in" data-rs-note placeholder="سبب القرار (إجباري)" aria-label="سبب القرار"><button type="button" class="calm-btn primary" data-rs-approve>اعتمد</button><button type="button" class="calm-btn danger" data-rs-reject>ارفض</button></div>' : '') +
          '</article>';
      }).join('') + '</div>' : '<p class="dp-muted">لسه مفيش تسويات.</p>');
      wireTabs(S);
      S.m.body.querySelectorAll('[data-rs-row]').forEach(function (row) {
        var r = rows.filter(function (y) { return y.id === row.getAttribute('data-rs-row'); })[0];
        row.querySelectorAll('[data-rs-approve],[data-rs-reject]').forEach(function (b) { b.onclick = function () {
          var note = row.querySelector('[data-rs-note]').value.trim(); if (note.length < 3) { toast('اكتب سبب القرار', true); row.querySelector('[data-rs-note]').focus(); return; }
          b.disabled = true;
          call('clinic_reception_command', { p_workspace: S.ws, p_action: 'request_review', p_payload: { id: r.request_id, approve: b.hasAttribute('data-rs-approve'), note: note }, p_token: uuid() })
            .then(function () { toast(b.hasAttribute('data-rs-approve') ? 'اتعتمدت واتسجلت ✓' : 'اترفضت'); listView(S); })
            .catch(function (e) { b.disabled = false; toast(e.message, true); });
        }; });
      });
    }).catch(function (e) { S.m.body.innerHTML = tabsHtml(S.opts, 'list') + '<p class="dp-error" role="alert">' + esc(e.message) + '</p>'; wireTabs(S); });
  }

  /* ---------------- custody (accounts): pay the person back + print ---------------- */
  function custodyView(S) {
    S.m.body.innerHTML = tabsHtml(S.opts, 'custody') + '<p role="status">جاري التحميل…</p>'; wireTabs(S);
    rpc(S.ws, 'custody', {}).then(function (x) {
      var rows = (x && x.rows) || [], tr = (x && x.treasuries) || [];
      S.m.body.innerHTML = tabsHtml(S.opts, 'custody') + '<p class="dp-muted">فلوس دفعها موظف من جيبه لمريض، والمركز لازم يرجّعهاله. اللي اترجع بيختفي من هنا.</p>' + (rows.length ? '<div class="rs-list">' + rows.map(function (r) {
        var self = r.paid_by === x.me;
        return '<article class="rs-row" data-rs-cu="' + esc(r.id) + '"><div class="rs-row-h"><b>' + esc(r.paid_by_name) + '</b><span class="rs-num" data-rs-cu-amount>' + caseLink(r.invoice_id, r.reference, money(r.amount)) + '</span></div>' +
          '<p class="rs-case-text">' + esc(r.paid_by_name) + ' دفع ' + caseLink(r.invoice_id, r.reference, '<b>' + money(r.amount) + '</b>') + ' من جيبه للمريض ' + esc(r.patient) + ' (' + caseLink(r.invoice_id, r.reference, '<bdi dir="ltr">' + esc(r.reference) + '</bdi>') + ') يوم ' + esc(when(r.paid_at)) + '، والمدير المالي اعتمدها — فالمركز مديون له بالمبلغ ده.</p>' +
          (self ? '<p class="dp-muted">دي عهدتك إنت — حد تاني من الحسابات يرجّعهالك.</p>' :
            '<div class="rs-repay"><select class="rs-in" data-rs-m aria-label="هترجّعها إزاي"><option value="cash">كاش من الخزينة الرئيسية</option><option value="bank">تحويل بنكي</option><option value="instapay">إنستا باي</option></select>' +
            '<select class="rs-in" data-rs-tr aria-label="الخزينة">' + (tr.length ? tr.map(function (t) { return '<option value="' + esc(t.id) + '">' + esc(t.register + ' — ' + t.owner) + '</option>'; }).join('') : '<option value="">مفيش خزينة رئيسية مفتوحة</option>') + '</select>' +
            '<input type="text" class="rs-in" data-rs-r placeholder="رقم العملية / التحويل" aria-label="رقم العملية" hidden><button type="button" class="calm-btn primary" data-rs-repay>رجّعها لـ' + esc(r.paid_by_name) + '</button></div>') + '</article>';
      }).join('') + '</div>' : '<p class="dp-muted">مفيش عهد مستحقة للموظفين دلوقتي.</p>');
      wireTabs(S);
      S.m.body.querySelectorAll('[data-rs-cu]').forEach(function (row) {
        var r = rows.filter(function (y) { return y.id === row.getAttribute('data-rs-cu'); })[0], m = row.querySelector('[data-rs-m]'); if (!m) return;
        m.onchange = function () { row.querySelector('[data-rs-tr]').hidden = m.value !== 'cash'; row.querySelector('[data-rs-r]').hidden = m.value === 'cash'; };
        row.querySelector('[data-rs-repay]').onclick = function (ev) {
          var b = ev.currentTarget; b.disabled = true;
          rpc(S.ws, 'repay', { id: r.id, method: m.value, treasury_shift_id: row.querySelector('[data-rs-tr]').value || null, reference: row.querySelector('[data-rs-r]').value.trim() })
            .then(function (y) { toast('اترجعت لـ' + y.paid_by_name + ' ✓'); row.innerHTML = '<p class="rs-case-text">اترجعت ' + caseLink(y.invoice_id, y.reference, '<b>' + money(y.amount) + '</b>') + ' لـ' + esc(y.paid_by_name) + ' · إيصال <bdi dir="ltr">' + esc(y.repay_no) + '</bdi></p>' +
              '<div class="rs-foot"><button type="button" class="calm-btn primary" data-rs-print>اطبع الإيصال للتوقيع</button></div>'; row.querySelector('[data-rs-print]').onclick = function () { printReceipt(y); }; })
            .catch(function (e) { b.disabled = false; toast(e.message, true); });
        };
      });
    }).catch(function (e) { S.m.body.innerHTML = tabsHtml(S.opts, 'custody') + '<p class="dp-error" role="alert">' + esc(e.message) + '</p>'; wireTabs(S); });
  }
  function printReceipt(y) {
    var P = w.SSMPDPrint; if (!P) { toast('الطباعة مش متاحة', true); return; }
    var body = P.title('إيصال صرف — رجوع عهدة', 'رقم الإيصال', y.repay_no) +
      P.meta([['المستلم', y.paid_by_name], ['التاريخ', P.stamp(y.repaid_at), 1], ['عن حالة', y.reference, 1], ['المريض', y.patient]]) +
      '<div class="sum"><div class="box"><h4>بيانات الصرف</h4>' + P.kv('المبلغ', P.money(y.amount) + ' ج.م', 'big') + P.kv('المبلغ بالحروف', P.esc(P.words(y.amount))) +
      P.kv('طريقة الصرف', P.esc(P.METHOD[y.repay_method] || y.repay_method)) + (y.repay_reference ? P.kv('رقم العملية', '<span class="ltr">' + P.esc(y.repay_reference) + '</span>') : '') + '</div>' +
      '<div class="box"><h4>السبب</h4><p>رجوع مبلغ دفعه الموظف من جيبه لمريض (استرداد ' + P.esc(y.reference) + ' — ' + P.esc(y.reason_label) + ') بعد اعتماد المدير المالي.</p></div></div>' +
      P.sig([['المستلم', y.paid_by_name], ['صرف بمعرفة', y.repaid_by_name], ['ختم المركز', '']]);
    try { P.open(P.documentHtml('إيصال رجوع عهدة ' + y.repay_no, P.page(body))); } catch (e) { toast(e.message, true); }
  }

  /* ---------------- «حساب الطبيب»: the debts card ---------------- */
  var lastDoctor = null;
  d.addEventListener('click', function (e) {
    var b = e.target && e.target.closest && e.target.closest('[data-doctor-pay] [data-dp-open]'); if (!b) return;
    var slot = b.closest('[data-doctor-pay]'), sec = b.closest('[data-doctor-pay-workspace]');
    lastDoctor = { ws: sec && sec.getAttribute('data-doctor-pay-workspace'), provider: slot.getAttribute('data-doctor-pay') };
  }, true);
  function wrapPayout() {
    var P = w.SSMPDDoctorPayout; if (!P || P.__rsWrapped || typeof P.open !== 'function') return;
    var orig = P.open; P.open = function (ws, provider) { lastDoctor = { ws: ws, provider: provider }; return orig.apply(this, arguments); }; P.__rsWrapped = true;
  }
  var DEBT_KIND = { refund: 'مديونية: استرداد', void_after_payout: 'إلغاء بعد الصرف', credit_after_payout: 'إشعار دائن بعد الصرف', correction: 'تصحيح بعد الصرف', other: 'مبلغ على الطبيب' };
  function debtTitle(x) {
    var head = DEBT_KIND[x.kind] || DEBT_KIND.other, ref = x.reference ? ' <bdi dir="ltr">' + esc(x.reference) + '</bdi>' : '';
    if (x.kind === 'refund') return head + ref + ' — ' + esc(x.reason_label || 'السبب') + ': ' + esc(x.reason || '');
    if (x.kind === 'other') return head + ' — ' + esc(x.description || x.reason || '');
    return head + ' —' + ref + ' — السبب: ' + esc(x.reason || '—');
  }
  function debtSentence(x, doc) {
    var c = 'الحالة ' + (x.reference ? '<bdi dir="ltr">' + esc(x.reference) + '</bdi>' : '') + (x.service || x.case ? ' (' + esc([x.service, x.case].filter(Boolean).join(' — ')) + ')' : ''), amt = '<b>' + money(x.amount) + '</b>';
    var tail = ' فاتسجّل على ' + esc(doc || 'الطبيب') + ' ' + amt + ' بيتخصموا لوحدهم من أتعابه الجاية لحد ما يخلصوا.';
    if (x.kind === 'refund') { var s = x.settlement || {}; return c + ': المريض رجعتله فلوسه' + (s.paid_at ? ' يوم ' + esc(day(s.paid_at)) : '') + ' بسبب «' + esc(x.reason_label || '') + '» (' + esc(x.reason || '') + ')، والطبيب كان أخد أتعابها قبل كده،' + tail; }
    if (x.kind === 'void_after_payout') return c + ': الخدمة اتلغت بعد ما الطبيب أخد أتعابها (السبب: ' + esc(x.reason || '—') + ')،' + tail;
    if (x.kind === 'credit_after_payout') return c + ': اتعمل عليها تخفيض (إشعار دائن) بعد ما الطبيب أخد أتعابها (السبب: ' + esc(x.reason || '—') + ')،' + tail;
    if (x.kind === 'correction') return c + ': اتصلّحت بعد ما الطبيب أخد أتعابها (السبب: ' + esc(x.reason || '—') + ')،' + tail;
    return 'مبلغ على ' + esc(doc || 'الطبيب') + ' ' + amt + ': ' + esc(x.description || x.reason || '') + '. بيتخصم لوحده من أتعابه الجاية.';
  }
  /* one line per debt across screens: when «حساب الطبيب» already lists «المخصوم — فلوس اتصرفت قبل كده على حالة اتلغت» (PR #1266,
     [data-dp-why], from clinic_finance.desk_overpaid_cases = a void / credit note after the payout with NO 1194 row), those cases are not
     repeated here; the refund / correction / 1194 debts stay. The total is the sum of the lines shown. */
  function visibleDebts(r, hasWhy) {
    var all = (r && r.debts) || [];
    if (!hasWhy) return { name: r && r.name, debts: all, remaining: r && r.remaining, hidden: 0 };
    var shown = all.filter(function (x) { return !((x.kind === 'void_after_payout' || x.kind === 'credit_after_payout') && !/^doctor_receivable/.test(String(x.source || ''))); });
    return { name: r && r.name, debts: shown, remaining: Math.round(shown.reduce(function (t, x) { return t + (Number(x.remaining) || 0); }, 0) * 100) / 100, hidden: all.length - shown.length };
  }
  function debtsHtml(r) {
    var list = (r && r.debts) || []; if (!list.length) return '';
    var rem = Number(r.remaining) || 0;
    return '<section class="rs-dbt calm" data-rs-debts aria-label="مديونية على الطبيب"><div class="rs-dbt-sum"><span>' + (rem > 0 ? 'عليه مديونية' : 'المديونيات اتقفلت') + '</span>' +
      '<button type="button" class="rs-num" data-rs-debt-total aria-expanded="true" title="شوف الحالات">' + money(rem) + '</button>' +
      '<small>' + (rem > 0 ? 'بتتخصم لوحدها من أتعابه الجاية — «المستحق للصرف» فوق محسوب بعد الخصم.' : 'كل اللي كان عليه اتخصم من أتعابه.') +
      (r.hidden ? ' الحالات اللي اتلغت بعد الصرف (' + r.hidden + ') ظاهرة فوق في «المخصوم».' : '') + '</small></div>' +
      '<div class="rs-dbt-list" data-rs-debt-list>' + list.map(function (x) {
        var amt = Number(x.amount) || 0, left = Number(x.remaining) || 0, pct = amt > 0 ? Math.round((amt - left) / amt * 100) : 100;
        return '<article class="rs-dbt-line' + (left <= 0 ? ' closed' : '') + '" data-rs-debt="' + esc(x.id) + '"><div class="rs-dbt-head"><b>' + debtTitle(x) + (left <= 0 ? ' <span class="calm-status green">اتقفلت</span>' : '') + '</b>' +
          caseLink(x.invoice_id, x.reference, '<strong>' + money(left) + '</strong>') + '</div>' +
          '<p class="rs-case-text">' + debtSentence(x, r.name) + '</p>' +
          '<small class="dp-muted">اتسجلت ' + esc(when(x.at)) + ' · فاضل ' + money(left) + ' من ' + caseLink(x.invoice_id, x.reference, money(amt)) + '</small>' +
          '<div class="rs-dbt-bar" role="img" aria-label="اتخصم ' + esc(amt - left) + ' من ' + esc(amt) + '"><i style="width:' + pct + '%"></i></div>' +
          '<ul class="rs-dbt-log"><li><span class="dot start"></span><span>المديونية اتسجلت' + (x.reference ? ' — <bdi dir="ltr">' + esc(x.reference) + '</bdi>' : '') + '<small>' + esc(when(x.at)) + '</small></span>' + caseLink(x.invoice_id, x.reference, '<b>' + money(amt) + '</b>') + '</li>' +
          (x.deductions || []).map(function (y) {
            var t = y.kind === 'earlier_dues' ? 'اتخصم ' + money(y.amount) + ' من أتعاب كانت ليه ولسه ما اتصرفتش · فاضل ' + money(y.left)
              : 'اتخصم ' + money(y.amount) + ' من <bdi dir="ltr">' + esc(y.reference || '') + '</bdi>' + (y.service ? ' (' + esc(y.service) + ')' : '') + ' · فاضل ' + money(y.left);
            return '<li><span class="dot' + (Number(y.left) <= 0 ? ' done' : '') + '"></span><span>' + t + '<small>' + esc(when(y.at)) + '</small></span>' +
              (y.invoice_id ? caseLink(y.invoice_id, y.reference, '<b class="rs-cut">− ' + money(y.amount) + '</b>') : '<b class="rs-cut">− ' + money(y.amount) + '</b>') + '</li>';
          }).join('') + '</ul></article>';
      }).join('') + '</div></section>';
  }
  var debtCache = {};
  function fillDebts(modal) {
    var body = modal.querySelector('.dp-body'), facts = body && body.querySelector('.dp-facts'); if (!facts || body.querySelector('[data-rs-debts],[data-rs-debts-wait]') || !lastDoctor || !lastDoctor.provider) return;
    var key = lastDoctor.ws + '|' + lastDoctor.provider, mark = d.createElement('span'); mark.hidden = true; mark.setAttribute('data-rs-debts-wait', ''); facts.after(mark);
    var c = debtCache[key]; if (!c || Date.now() - c.at > 15000) { c = debtCache[key] = { at: Date.now(), p: call('clinic_reception_doctor_debts', { p_workspace: lastDoctor.ws, p_provider: lastDoctor.provider }) }; c.p.catch(function () { delete debtCache[key]; }); }
    c.p.then(function (r) {
      if (!mark.isConnected) return; var h = debtsHtml(visibleDebts(r, !!modal.querySelector('[data-dp-why]'))); if (!h) { mark.remove(); return; }
      var t = d.createElement('div'); t.innerHTML = h; var sec = t.firstChild; mark.replaceWith(sec);
      var btn = sec.querySelector('[data-rs-debt-total]'), lst = sec.querySelector('[data-rs-debt-list]');
      btn.onclick = function () { var shown = !lst.hidden; lst.hidden = shown; btn.setAttribute('aria-expanded', shown ? 'false' : 'true'); if (!shown && lst.scrollIntoView) lst.scrollIntoView({ block: 'nearest' }); };
    }).catch(function () { mark.remove(); });
  }

  /* ---------------- entry points ---------------- */
  function sheetRow(list) {
    if (!allowed() || list.querySelector('[data-rs-entry]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.setAttribute('data-rd-go', 'refund_settle'); b.setAttribute('data-rs-entry', '');
    b.innerHTML = '<span>فلوس رجعت لمريض خلاص — سجّلها<small>استرداد اتدفع بره السيستم: من الدرج أو من جيبك أو إنستا باي</small></span><em>←</em>';
    b.onclick = function () { var sh = list.closest('[data-rd-want]'); if (sh) sh.remove(); open(wsNow()); };
    list.appendChild(b);
  }
  function corrHead(head) {
    if (!allowed() || head.querySelector('[data-rs-open-list]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'btn'; b.setAttribute('data-rs-open-list', ''); b.textContent = 'تسويات الاسترداد والعهد';
    b.onclick = function () { open(null, { tab: 'list' }); }; head.appendChild(b);
  }
  function scan() {
    wrapPayout();
    d.querySelectorAll('[data-rd-want] .rd-sheet-list').forEach(sheetRow);
    d.querySelectorAll('[data-cr-ready] .cr-head').forEach(corrHead);
    d.querySelectorAll('[data-dp-modal]').forEach(fillDebts);
  }
  var queued = false;
  function later() { if (queued) return; queued = true; (w.requestAnimationFrame || setTimeout)(function () { queued = false; scan(); }); }
  function start() { scan(); if (w.MutationObserver) new w.MutationObserver(later).observe(d.body, { childList: true, subtree: true }); }
  if (d.body) start(); else d.addEventListener('DOMContentLoaded', start);
  w.SSMPDRefundSettlement = { open: open, openList: function (ws) { return open(ws, { tab: 'list' }); }, openCustody: function (ws) { return open(ws, { tab: 'custody' }); },
    debtsHtml: debtsHtml, visibleDebts: visibleDebts, sentence: sentence, cairoISO: cairoISO, _scan: scan };
})(window, document);
