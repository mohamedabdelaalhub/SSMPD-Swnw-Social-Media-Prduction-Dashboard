/* «بلاغات الغلطات» — accounting tab 'corrections' (owner 2026-12-06 «١أ ٢ب ٣ 30 يوم وخصم من الجاي»; mockup
   docs/ui-references/mockups/accounting-corrections.html screens 2–4 + the log; server public.clinic_finance_corrections, mig 20261206700000).
   Layer on SSMPDFinanceControls (like finance-intermediate.js): the tab returns a container and fills it.
   - المحاسب (مريم) / المدير المالي: the reports from the reception (جديدة / مستنية اعتماد / الفلوس هترجع / خلصت / السجل + بحث بالكتابة).
     «افتح وعدّل» → the correction through an EXISTING path (إلغاء الخدمة · تخفيض السعر · مبلغ الإيصال · طريقة الدفع · المصدر), a
     mandatory reason, the money impact before / after from the server, and — when the patient gets money back — «رصيد للمريض» or
     «يترجع له». Nothing posts before the approval. «مفيش غلطة» closes a report with a note.
   - Approval (financial manager; GM / super admin when he made the edit; the OWNER only when the visit is older than 30 days): the
     impact + note → «اعتماد» / «رفض». The buttons show only when the server allows this person (can_decide).
   Every window has ✕ and «رجوع» (rule 10); the page has «← رجوع». */
(function (w, d) {
  'use strict';
  var prior = w.SSMPDFinanceControls; if (!prior || w.SSMPDFinanceCorrections) return;
  var KIND = { service: 'خدمة غلط', medicine: 'دوا غلط', price: 'سعر غلط', source: 'مصدر غلط', other: 'تاني' };
  var GROUPS = [['new', 'جديدة'], ['pending', 'مستنية اعتماد'], ['refund', 'الفلوس هترجع'], ['done', 'خلصت'], ['log', 'السجل']];
  var FIX = [['service_void', 'إلغاء الخدمة', 'الخدمة اتسجلت غلط — بتتلغي، واللي اتدفع يبقى للمريض، وأتعاب الدكتور بترجع'],
    ['credit_note', 'تخفيض السعر', 'نفس الخدمة بسعر أقل — الفرق يبقى للمريض'],
    ['receipt_amount_fix', 'مبلغ الإيصال', 'الإيصال اتكتب بمبلغ غير اللي المريض دفعه'],
    ['method_fix', 'طريقة الدفع', 'مثلاً اتسجل كاش والمريض دفع فيزا'],
    ['source_fix', 'مصدر الحجز', 'أتعاب الدكتور بتتحسب تاني على المصدر الصح'],
    /* owner 2026-12-15 «أضيف خدمة اتاخدت واتنست تضاف على المريض» (mig 20261215540000): the approval posts nothing; the reception re-opens
       the visit from «ضيف الخدمة اللي اتنست» and executes the service the normal way */
    ['late_add', 'خدمة اتاخدت ونُسيت', 'المريض عمل خدمة ومتسجلتش — بعد الاعتماد الاستقبال يضيفها وينفّذها'],
    /* owner 2026-12-15 «وأقدر أعدل عدد الجلسات» (mig 20261215550000): fewer → the existing «تخفيض السعر»; more → «خدمة اتاخدت ونُسيت» of the
       difference. The request filed is one of those two (its name shows in the list) */
    ['qty_change', 'تعديل عدد الجلسات', 'عدد أقل: الفرق يرجع للمريض — عدد أكتر: الاستقبال يضيف الجلسات الزيادة بعد الاعتماد'],
    /* owner 2026-12-15 «أقدر أعدل الخدمة كمان» (mig 20261215560000): files the #1441 «تبديل خدمة بعد التنفيذ» request itself */
    ['service_swap', 'تبديل الخدمة', 'اتسجلت خدمة والمريض عمل غيرها — القديمة بتتلغي ورصيدها للمريض، والاستقبال ينفّذ الصح بعد الاعتماد']];
  var SUGGEST = { service: 'service_void', medicine: 'service_void', price: 'credit_note', source: 'source_fix' };
  var FIXNAME = {}; FIX.forEach(function (f) { FIXNAME[f[0]] = f[1]; });
  var METHOD = [['cash', 'كاش'], ['pos', 'فيزا'], ['instapay', 'إنستا باي'], ['wallet', 'محفظة'], ['bank', 'تحويل بنكي']];
  var METHODNAME = {}; METHOD.forEach(function (x) { METHODNAME[x[0]] = x[1]; });
  var SOURCES = [['vezeeta', 'فيزيتا'], ['akshef', 'اكشف'], ['clinidu', 'كلينيدو'], ['kafaret', 'كفارة وسلامتك'], ['facebook', 'فيسبوك'], ['instagram', 'إنستجرام'],
    ['whatsapp', 'واتساب'], ['phone', 'حجز تليفون'], ['walk_in', 'حضور مباشر'], ['referral', 'ترشيح'], ['doctor_referral', 'تحويل من دكتور'], ['website', 'حجز من الموقع'], ['club', 'نادي'], ['syndicate', 'نقابة']];
  var ST = { open: ['جديدة', 'warn'], sent: ['مستني اعتماد', 'warn'], done: ['اتصلّح', 'ok'], refund_due: ['الفلوس هترجع للمريض', 'warn'], no_fix: ['مفيش غلطة', 'info'] };
  var state = { group: 'new', q: '', data: null, timer: null };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function money(n){return window.SSMPDMoney.format(num(n));}
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); else if (k === 'error') w.alert(m); }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, function (c) { return (c ^ Math.random() * 16 >> c / 4).toString(16); }); }
  function rpc(action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_corrections', { p_action: action, p_payload: payload || {}, p_token: token || null }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر'); return r ? r.data : null; });
  }
  function st(s) { var b = ST[s] || [s, 'info']; return '<span class="cr-st is-' + b[1] + '">' + esc(b[0]) + '</span>'; }
  function visitLine(r) { return [r.visit_no ? 'زيارة ' + r.visit_no : '', r.doctor, r.service, r.amount != null ? money(r.amount) + ' ج.م' : ''].filter(Boolean).map(esc).join(' · '); }
  function signed(v) { v = num(v); return (v > 0 ? '+' : '') + money(v); }

  /* the impact table (screen 4) */
  function impactHtml(imp) {
    if (!imp || !imp.lines) return '';
    return '<div class="cr-imp" data-cr-impact>' + imp.lines.map(function (l) {
      var val;
      if (l.key === 'paid') val = num(l.later) > 0 ? '<b class="neg">' + money(l.later) + ' يتخصم من صرفه الجاي</b>' : '<b>لسه ما اتصرفش ✓</b>';
      else if (l.note) val = '<b>' + esc(l.note) + '</b>';
      else if (l.before != null && l.after != null) val = '<b dir="ltr">' + esc(l.key === 'method' ? (METHODNAME[l.before] || l.before) : (typeof l.before === 'string' && isNaN(l.before) ? l.before : money(l.before))) + ' → ' +
        esc(l.key === 'method' ? (METHODNAME[l.after] || l.after) : (typeof l.after === 'string' && isNaN(l.after) ? l.after : money(l.after))) + '</b>';
      else val = num(l.change) === 0 ? '<b>مفيش تغيير</b>' : '<b dir="ltr" class="' + (num(l.change) > 0 ? 'pos' : 'neg') + '">' + signed(l.change) + '</b>';
      return '<div><span>' + esc(l.label) + '</span>' + val + '</div>';
    }).join('') + '</div>';
  }

  /* ---------------- the list ---------------- */
  function rowHtml(r) {
    var acts = '';
    if (r.can_prepare) acts += '<button type="button" class="btn" data-cr-edit="' + esc(r.id) + '">افتح وعدّل</button>';
    if (r.can_decide) acts += '<button type="button" class="btn" data-cr-decide="' + esc(r.id) + '">راجع واعتمد</button>';
    if (r.can_close) acts += '<button type="button" class="btn ghost" data-cr-close="' + esc(r.id) + '">' + (r.status === 'refund_due' ? 'اترجعت للمريض' : 'مفيش غلطة') + '</button>';
    var who = r.status === 'sent' ? '<small class="cr-who">عدّله ' + esc(r.handled_by || '') + ' · ' + esc(FIXNAME[r.correction_kind] || '') +
      (r.needs_owner ? ' · <b class="cr-owner">أقدم من 30 يوم — الاعتماد للمالك</b>' : '') + (r.status === 'sent' && !r.can_decide && r.handled_by_me ? ' · مستني حد تاني يعتمد' : '') + '</small>' : '';
    return '<article class="cr-row calm-card" data-cr-row="' + esc(r.id) + '"><div class="cr-rh"><span class="cr-kind">' + esc(KIND[r.kind] || r.kind) + '</span>' + st(r.status) +
      '<small>من ' + esc(r.reported_by || '') + ' · ' + esc(when(r.reported_at)) + '</small></div>' +
      '<b class="cr-vl">' + esc(r.patient || '') + (r.file_no ? ' · ملف ' + esc(r.file_no) : '') + '</b><small class="cr-vl2">' + visitLine(r) + '</small>' +
      '<p class="cr-desc">' + esc(r.description) + '</p>' + who + (r.status === 'sent' ? impactHtml(r.impact) : '') +
      (r.closed_note || r.decision_note ? '<small class="cr-note">' + esc(r.closed_note || r.decision_note) + '</small>' : '') +
      (acts ? '<div class="cr-acts">' + acts + '</div>' : '') + '</article>';
  }
  function logHtml(rows) {
    if (!rows.length) return '<p class="fc-empty">لسه مفيش بلاغات.</p>';
    return '<div class="cr-tw"><table class="cr-tbl" data-cr-log><thead><tr><th>امتى</th><th>الزيارة</th><th>النوع</th><th>التعديل</th><th>كان</th><th>بقى</th><th>بلّغ</th><th>عدّل</th><th>اعتمد / قفل</th><th>الحالة</th></tr></thead><tbody>' +
      rows.map(function (r) {
        var l = r.impact && r.impact.lines && r.impact.lines[0], was = '', now = '';
        if (l && l.before != null) { was = l.key === 'method' ? (METHODNAME[l.before] || l.before) : (isNaN(l.before) ? l.before : money(l.before)); now = l.key === 'method' ? (METHODNAME[l.after] || l.after) : (isNaN(l.after) ? l.after : money(l.after)); }
        return '<tr><td>' + esc(when(r.reported_at)) + '</td><td>' + esc(r.visit_no || '') + '</td><td>' + esc(KIND[r.kind] || r.kind) + '</td><td>' + esc(FIXNAME[r.correction_kind] || '—') + '</td><td>' + esc(was) + '</td><td>' + esc(now) +
          '</td><td>' + esc(r.reported_by || '') + '</td><td>' + esc(r.handled_by || '') + '</td><td>' + esc(r.decided_by || r.closed_by || '') + '</td><td>' + st(r.status) + '</td></tr>';
      }).join('') + '</tbody></table></div>';
  }
  function html(x) {
    var c = (x && x.counts) || {}, g = state.group;
    var h = '<div class="cr calm" data-cr-ready><div class="cr-head"><div><h3>بلاغات الغلطات</h3><small>الاستقبال بيبلّغ، الحسابات بتعدّل، والمدير المالي بيعتمد وهو شايف الأثر. مفيش حاجة بتتحسب قبل الاعتماد.</small></div>' +
      '<button type="button" class="btn ghost" data-cr-back aria-label="رجوع">← رجوع</button></div>' +
      '<div class="cr-tabs" role="tablist">' + GROUPS.map(function (t) {
        var n = t[0] === 'log' ? '' : ' (' + (c[t[0]] || 0) + ')';
        return '<button type="button" role="tab" class="cr-tab' + (g === t[0] ? ' on' : '') + '" aria-selected="' + (g === t[0]) + '" data-cr-group="' + t[0] + '">' + esc(t[1] + n) + '</button>';
      }).join('') + '</div>' +
      '<input type="search" class="cr-q" data-cr-q value="' + esc(state.q) + '" placeholder="دوّر باسم المريض أو رقم الملف أو التليفون أو الدكتور أو رقم الزيارة" aria-label="دوّر في البلاغات">';
    var rows = (x && x.rows) || [];
    if (g === 'log') h += logHtml(rows);
    else h += rows.length ? '<div class="cr-list">' + rows.map(rowHtml).join('') + '</div>' : '<p class="fc-empty">مفيش بلاغات هنا.</p>';
    return h + '</div>';
  }
  function load(box) {
    var g = state.group, p = g === 'log' ? rpc('log', {}) : rpc('list', { group: g, q: state.q });
    return p.then(function (x) {
      if (g === 'log' && state.q) { var q = state.q.toLowerCase(); x.rows = (x.rows || []).filter(function (r) { return [r.patient, r.file_no, r.phone, r.doctor, r.visit_no, r.description].some(function (v) { return String(v || '').toLowerCase().indexOf(q) >= 0; }); }); }
      if (g === 'log' && state.data) x.counts = state.data.counts;
      if (g !== 'log') state.data = x;
      box.innerHTML = html(x); wire(box, x); return x;
    }, function (e) { box.innerHTML = '<div class="cr calm"><div class="cr-head"><h3>بلاغات الغلطات</h3><button type="button" class="btn ghost" data-cr-back aria-label="رجوع">← رجوع</button></div><p class="fc-empty">' + esc(e.message || 'تعذر التحميل') + '</p></div>';
      var b = box.querySelector('[data-cr-back]'); if (b) b.onclick = function () { w.history.back(); }; });
  }
  function find(x, id) { return ((x && x.rows) || []).filter(function (r) { return r.id === id; })[0]; }
  function wire(box, x) {
    box.querySelector('[data-cr-back]').onclick = function () { w.history.back(); };
    box.querySelectorAll('[data-cr-group]').forEach(function (b) { b.onclick = function () { state.group = b.getAttribute('data-cr-group'); load(box); }; });
    var q = box.querySelector('[data-cr-q]');
    q.oninput = function () { state.q = String(q.value || '').trim(); clearTimeout(state.timer); state.timer = setTimeout(function () { load(box).then(function () { var n = box.querySelector('[data-cr-q]'); if (n) { n.focus(); try { n.setSelectionRange(n.value.length, n.value.length); } catch (_) {} } }); }, 300); };
    box.querySelectorAll('[data-cr-edit]').forEach(function (b) { b.onclick = function () { edit(box, find(x, b.getAttribute('data-cr-edit'))); }; });
    box.querySelectorAll('[data-cr-decide]').forEach(function (b) { b.onclick = function () { decide(box, find(x, b.getAttribute('data-cr-decide'))); }; });
    box.querySelectorAll('[data-cr-close]').forEach(function (b) { b.onclick = function () { closeReport(box, find(x, b.getAttribute('data-cr-close'))); }; });
  }

  /* ---------------- windows ---------------- */
  function win(title, sub) {
    var old = d.querySelector('[data-cr-win]'); if (old) old.remove();
    var m = d.createElement('div'); m.className = 'cr-modal calm'; m.setAttribute('data-cr-win', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', title);
    m.innerHTML = '<div class="cr-box"><div class="cr-mh"><div><b>' + esc(title) + '</b><small>' + esc(sub || '') + '</small></div><button type="button" class="cr-x" data-cr-x aria-label="قفل">✕</button></div><div data-cr-body></div></div>';
    d.body.appendChild(m);
    function close() { m.remove(); d.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape') close(); }
    m.querySelector('[data-cr-x]').onclick = close; m.addEventListener('click', function (e) { if (e.target === m) close(); }); d.addEventListener('keydown', key);
    return { el: m, body: m.querySelector('[data-cr-body]'), close: close };
  }
  function foot(main) { return '<p class="cr-err" data-cr-err hidden></p><div class="cr-foot">' + main + '<button type="button" class="btn ghost" data-cr-cancel>رجوع</button></div>'; }
  function fail(W, e) { var er = W.body.querySelector('[data-cr-err]'); er.hidden = false; er.textContent = (e && e.message) || 'حصل خطأ'; }

  /* screen 3: the correction */
  function edit(box, r, done) {
    if (!r) return;
    var W = win('تعديل: ' + (KIND[r.kind] || r.kind), (r.patient || '') + ' · ' + visitLine(r));
    W.body.innerHTML = '<p class="cr-note">بيجيب فلوس الزيارة…</p>';
    rpc('context', { id: r.id }).then(function (c) { paintEdit(box, W, r, c, done); }, function (e) { W.body.innerHTML = foot(''); fail(W, e); W.body.querySelector('[data-cr-cancel]').onclick = W.close; });
  }
  function paintEdit(box, W, r, c, done) {
    var inv = c.invoices || [], rc = c.receipts || [], fix = SUGGEST[r.kind] || null, imp = null, seq = 0;
    W.body.innerHTML = '<p class="cr-desc"><b>البلاغ:</b> ' + esc(r.description) + '</p>' +
      (num(c.age_days) > 30 ? '<p class="cr-warn" data-cr-old>الزيارة دي من ' + esc(c.age_days) + ' يوم (أكتر من 30) — التعديل هيروح للمالك يعتمده.</p>' : '') +
      '<div class="cr-l">نوع التعديل</div><div class="cr-fixes">' + FIX.map(function (f) {
        return '<label class="cr-fix"><input type="radio" name="cr-fix" value="' + f[0] + '"' + (fix === f[0] ? ' checked' : '') + '><span><b>' + esc(f[1]) + '</b><small>' + esc(f[2]) + '</small></span></label>';
      }).join('') + '</div>' +
      '<div data-cr-fields></div>' +
      '<label class="cr-l" for="cr-why">سبب التعديل <em>(إجباري)</em></label><textarea id="cr-why" class="cr-in" data-cr-why rows="2" maxlength="500" placeholder="مثلاً: المريض جاي استشارة بعد كشف 1/12 — مش كشف جديد"></textarea>' +
      '<div data-cr-imp-host></div>' +
      '<fieldset class="cr-settle" data-cr-settle hidden><legend>المريض ليه فلوس زيادة — تعمل فيها إيه؟</legend>' +
      '<label><input type="radio" name="cr-settle" value="credit"> تفضل رصيد للمريض (يستخدمها في زيارة جاية)</label>' +
      '<label><input type="radio" name="cr-settle" value="refund"> تترجع له (الاستقبال يرجّعها من «رجّعت فلوس لمريض» بعد الاعتماد)</label></fieldset>' +
      '<p class="cr-hint">مفيش حاجة هتتحسب دلوقتي. التعديل هيبقى «مستني اعتماد» عند المدير المالي' + (num(c.age_days) > 30 ? ' — والمالك علشان الزيارة أقدم من 30 يوم' : '') + '.</p>' +
      foot('<button type="button" class="btn" data-cr-send disabled>ابعت للاعتماد</button>');
    var fields = W.body.querySelector('[data-cr-fields]'), send = W.body.querySelector('[data-cr-send]'), why = W.body.querySelector('[data-cr-why]'),
      host = W.body.querySelector('[data-cr-imp-host]'), settle = W.body.querySelector('[data-cr-settle]');
    W.body.querySelector('[data-cr-cancel]').onclick = W.close;
    function opt(list, label) { return list.map(function (x) { return '<option value="' + esc(x[0]) + '">' + esc(x[1]) + '</option>'; }).join(''); }
    function paintFields() {
      var k = fix, h = '';
      if (k === 'service_void' || k === 'credit_note') {
        var ok = inv.filter(function (i) { return !i.pending && i.executed !== false; });
        h += '<label class="cr-l">الخدمة' + '<select class="cr-in" data-cr-subject>' + (ok.length ? opt(ok.map(function (i) { return [i.id, i.description + ' — ' + money(i.amount) + ' ج.م (مدفوع ' + money(i.paid) + ')']; })) : '<option value="">مفيش خدمة متاحة على الزيارة</option>') + '</select></label>';
        if (k === 'credit_note') h += '<label class="cr-l">قيمة التخفيض (ج)<input type="number" class="cr-in" data-cr-amount min="0.01" step="0.01" inputmode="decimal" placeholder="مثلاً 300 لو السعر الصح 300 بدل 600"></label>';
      } else if (k === 'receipt_amount_fix' || k === 'method_fix') {
        var okr = rc.filter(function (x) { return !x.pending && !x.package; });
        h += '<label class="cr-l">الإيصال<select class="cr-in" data-cr-subject>' + (okr.length ? opt(okr.map(function (x) { return [x.id, (x.receipt_no || 'إيصال') + ' — ' + money(x.amount) + ' ج.م ' + (METHODNAME[x.method] || x.method)]; })) : '<option value="">مفيش إيصال متاح على الزيارة</option>') + '</select></label>';
        if (k === 'receipt_amount_fix') h += '<label class="cr-l">المبلغ اللي المريض دفعه فعلاً (ج)<input type="number" class="cr-in" data-cr-amount-to min="0.01" step="0.01" inputmode="decimal"></label>';
        else h += '<label class="cr-l">طريقة الدفع الصح<select class="cr-in" data-cr-method>' + opt(METHOD) + '</select></label><label class="cr-l">رقم العملية (فيزا / تحويل)<input type="text" class="cr-in" data-cr-ref maxlength="60"></label>';
      } else if (k === 'source_fix') {
        h += '<p class="cr-note">المصدر دلوقتي: <b>' + esc(c.source_label || c.source || '') + '</b></p>' + (c.source_pending ? '<p class="cr-warn">فيه تصحيح مصدر مستني الاعتماد على الزيارة دي.</p>' : '') +
          /* owner 2026-12-10 (mig 20261210900000): «تحويل من دكتور» stays in the list even when it is the current source — the fix may only set
             «الدكتور صاحب الحالة» (a center doctor whose own case it is → her contract's own-patient rate) */
          '<label class="cr-l">المصدر الصح<select class="cr-in" data-cr-source>' + opt(SOURCES.filter(function (s) { return s[0] !== c.source || s[0] === 'doctor_referral'; })) + '</select></label>' +
          '<label class="cr-l" data-cr-case-box hidden>الدكتور صاحب الحالة <em>(إجباري)</em><select class="cr-in" data-cr-case data-searchable aria-label="الدكتور صاحب الحالة"><option value="">اختار الدكتور</option>' +
          opt((c.case_doctors || []).map(function (x) { return [x.id, x.name + (x.department ? ' — ' + x.department : '')]; })) + '</select></label>';
      } else if (k === 'service_swap') {
        var sl = inv.filter(function (i) { return !i.pending && i.executed !== false; }), scat = c.late_add_catalog || {};
        h += '<label class="cr-l">الخدمة اللي اتسجلت غلط<select class="cr-in" data-cr-subject aria-label="الخدمة اللي اتسجلت غلط">' + (sl.length ? opt(sl.map(function (i) { return [i.id, i.description + ' — ' + money(i.amount) + ' ج.م']; })) : '<option value="">مفيش خدمة متاحة على الزيارة</option>') + '</select></label>' +
          '<label class="cr-l">الخدمة الصح<select class="cr-in" data-cr-swap-to data-searchable aria-label="الخدمة الصح"><option value="">اختار الخدمة الصح</option>' +
          opt((scat.services || []).map(function (x) { return [x.id, x.name + ' — ' + money(x.price) + ' ج.م']; })) + '</select></label>' +
          '<label class="cr-l">الطبيب (اختياري — لو اتغيّر)<select class="cr-in" data-cr-swap-doc data-searchable aria-label="طبيب الخدمة الصح"><option value="">زي ما هو</option>' +
          opt((scat.providers || []).map(function (x) { return [x.id, x.name + (x.department ? ' — ' + x.department : '')]; })) + '</select></label>';
      } else if (k === 'qty_change') {
        var ql = (c.qty_lines || []).filter(function (x) { return !x.pending; });
        h += '<label class="cr-l">الخدمة<select class="cr-in" data-cr-subject aria-label="الخدمة اللي عددها غلط">' + (ql.length ? opt(ql.map(function (x) {
            return [x.id, x.description + ' — ' + num(x.quantity) + ' جلسة' + (x.doctor ? ' — ' + x.doctor : '')]; })) : '<option value="">مفيش خدمة متاحة على الزيارة</option>') + '</select></label>' +
          '<label class="cr-l">العدد الصح<input type="number" class="cr-in" data-cr-qty-to min="1" max="50" step="1" inputmode="numeric" placeholder="مثلاً 2 لو اتسجل 3 والمريض عمل 2"></label>';
      } else if (k === 'late_add') {
        var cat = c.late_add_catalog || {}, on = c.late_add_on_visit || [];
        h += (c.late_add_visit_open ? '<p class="cr-warn" data-cr-la-open>الزيارة لسه مفتوحة — الاستقبال يضيف الخدمة من كارت المريض عادي.</p>' : '') +
          '<label class="cr-l">الخدمة اللي اتعملت<select class="cr-in" data-cr-subject data-searchable aria-label="الخدمة اللي اتعملت"><option value="">اختار الخدمة</option>' +
          opt((cat.services || []).map(function (x) { return [x.id, x.name + ' — ' + money(x.price) + ' ج.م' + (on.indexOf(x.id) >= 0 ? ' (متسجّلة على الزيارة)' : '')]; })) + '</select></label>' +
          '<label class="cr-l">العدد<input type="number" class="cr-in" data-cr-qty min="1" max="20" step="1" value="1" inputmode="numeric"></label>' +
          '<label class="cr-l">الطبيب اللي عملها <em>(إجباري)</em><select class="cr-in" data-cr-provider data-searchable aria-label="الطبيب اللي عملها"><option value="">اختار الطبيب</option>' +
          opt((cat.providers || []).map(function (x) { return [x.id, x.name + (x.department ? ' — ' + x.department : '')]; })) + '</select></label>' +
          '<label class="cr-l" data-cr-again-box hidden><span><input type="checkbox" data-cr-again> الخدمة دي متسجّلة على الزيارة — اتعملت مرة تانية فعلاً</span></label>';
      } else h += '<p class="cr-note">اختار نوع التعديل اللي يصلّح البلاغ ده، أو «مفيش غلطة» من القايمة.</p>';
      fields.innerHTML = h;
      var srcSel = fields.querySelector('[data-cr-source]'), caseBox = fields.querySelector('[data-cr-case-box]');
      if (srcSel && caseBox) { var syncCase = function () { caseBox.hidden = srcSel.value !== 'doctor_referral'; }; srcSel.addEventListener('change', syncCase); syncCase();
        var cs = caseBox.querySelector('[data-cr-case]'); if (c.case_provider_id && cs) cs.value = c.case_provider_id; }
      var laS = fields.querySelector('[data-cr-subject]'), againBox = fields.querySelector('[data-cr-again-box]');
      if (fix === 'late_add' && laS && againBox) { var syncAgain = function () { againBox.hidden = (c.late_add_on_visit || []).indexOf(laS.value) < 0; if (againBox.hidden) againBox.querySelector('[data-cr-again]').checked = false; }; laS.addEventListener('change', syncAgain); syncAgain(); }
      fields.querySelectorAll('select,input').forEach(function (el) { el.oninput = el.onchange = refresh; });
      if (w.SSMPDSelectSearch && w.SSMPDSelectSearch.scan) try { w.SSMPDSelectSearch.scan(fields); } catch (_) {}
      refresh();
    }
    function payload() {
      var p = { id: r.id, correction: fix, reason: String(why.value || '').trim() }, s = fields.querySelector('[data-cr-subject]');
      if (s) p.subject_id = s.value;
      /* «مصدر الحجز» has no subject picker: the server's 'impact' looks the booking up by subject_id ('prepare' uses the report's own
         booking), so without it the impact said «الزيارة مش موجودة» and «ابعت للاعتماد» never enabled (owner 2026-12-09, visit 464). */
      if (fix === 'source_fix') p.subject_id = r.appointment_id || '';
      var a = fields.querySelector('[data-cr-amount]'); if (a) p.amount = String(a.value || '').trim();
      var t = fields.querySelector('[data-cr-amount-to]'); if (t) p.amount_to = String(t.value || '').trim();
      var mth = fields.querySelector('[data-cr-method]'); if (mth) p.method = mth.value;
      var ref = fields.querySelector('[data-cr-ref]'); if (ref) p.reference = String(ref.value || '').trim();
      var so = fields.querySelector('[data-cr-source]'); if (so) p.source = so.value;
      var cd = fields.querySelector('[data-cr-case]'); if (so && so.value === 'doctor_referral' && cd && cd.value) p.case_provider_id = cd.value;
      var qt = fields.querySelector('[data-cr-qty-to]'); if (qt) p.qty_to = String(qt.value || '').trim();
      var st2 = fields.querySelector('[data-cr-swap-to]'); if (st2) p.service_id = st2.value;
      var sd = fields.querySelector('[data-cr-swap-doc]'); if (sd && sd.value) p.provider_id = sd.value;
      var qy = fields.querySelector('[data-cr-qty]'); if (qy) p.qty = String(qy.value || '1').trim();
      var pv = fields.querySelector('[data-cr-provider]'); if (pv) p.provider_id = pv.value;
      var ag = fields.querySelector('[data-cr-again-box]:not([hidden]) [data-cr-again]'); if (ag && ag.checked) p.again = 'true';
      var se = W.body.querySelector('[name=cr-settle]:checked'); if (se && !settle.hidden) p.settle = se.value;
      return p;
    }
    function ready() {
      var p = payload();
      if (!fix || p.reason.length < 5 || !imp) return false;
      if (num(imp.credit) > 0 && !p.settle) return false;
      if (fix === 'late_add') { if (!p.provider_id) return false; var ab = fields.querySelector('[data-cr-again-box]'); if (ab && !ab.hidden && p.again !== 'true') return false; }
      return true;
    }
    function refresh() {
      var p = payload(), my = ++seq; imp = null; send.disabled = true; settle.hidden = true;
      if (!fix || (fix !== 'source_fix' && !p.subject_id) || (fix === 'qty_change' && !p.qty_to) || (fix === 'service_swap' && !p.service_id)) { host.innerHTML = ''; return; }
      rpc('impact', p).then(function (x) {
        if (my !== seq) return; imp = x;
        host.innerHTML = '<div class="cr-l">الأثر لو اتعتمد</div>' + impactHtml(x);
        settle.hidden = !(num(x.credit) > 0); send.disabled = !ready();
      }, function (e) { if (my !== seq) return; host.innerHTML = '<p class="cr-warn" data-cr-imp-err>' + esc(e.message || 'كمّل البيانات') + '</p>'; send.disabled = true; });
    }
    W.body.querySelectorAll('[name=cr-fix]').forEach(function (el) { el.onchange = function () { fix = el.value; paintFields(); }; });
    W.body.querySelectorAll('[name=cr-settle]').forEach(function (el) { el.onchange = function () { send.disabled = !ready(); }; });
    why.oninput = function () { send.disabled = !ready(); };
    send.onclick = function () {
      if (!ready()) return; send.disabled = true;
      rpc('prepare', payload(), uuid()).then(function (x) {
        toast(x && x.needs_owner ? 'اتبعت — مستني اعتماد المالك' : x && x.ops_pending ? 'اتبعت — مستني «اعتماد التشغيل» وبعدين المدير المالي' : 'اتبعت للاعتماد ✓'); W.close();
        if (box) { state.group = 'pending'; load(box); }
        if (typeof done === 'function') done(x);
      }, function (e) { fail(W, e); send.disabled = false; });
    };
    paintFields();
  }

  /* screen 4: the approval with the impact */
  function decide(box, r) {
    if (!r) return;
    var W = win('اعتماد تعديل', (r.patient || '') + ' · ' + visitLine(r));
    W.body.innerHTML = '<p class="cr-who">' + esc(FIXNAME[r.correction_kind] || '') + ' · عدّله ' + esc(r.handled_by || '') + ' · بلّغ ' + esc(r.reported_by || '') + '</p>' +
      '<p class="cr-desc"><b>البلاغ:</b> ' + esc(r.description) + '</p><p class="cr-desc"><b>سبب التعديل:</b> ' + esc(r.reason || '') + '</p>' +
      impactHtml(r.impact) + (r.settle ? '<p class="cr-note">الفلوس الزيادة: <b>' + (r.settle === 'refund' ? 'تترجع للمريض' : 'تفضل رصيد للمريض') + '</b></p>' : '') +
      (r.correction_kind === 'late_add' || r.correction_kind === 'service_swap' ? '' : '<p class="cr-hint">بعد الاعتماد بس: القيود بتتعمل من المسار الموجود («' + esc(FIXNAME[r.correction_kind] || '') + '»)، ولو الدكتور اتصرفله الفرق يتخصم من صرفه الجاي.</p>') +
      '<label class="cr-l" for="cr-dn">ملاحظتك <em>(إجباري)</em></label><textarea id="cr-dn" class="cr-in" data-cr-dnote rows="2" maxlength="300"></textarea>' +
      (r.correction_kind === 'service_swap' ? '<p class="cr-note" data-cr-sw-note>بعد الاعتماد الخدمة القديمة بتتلغي بـ«إلغاء الخدمة» واللي اتدفع بيبقى رصيد للمريض — والاستقبال ينفّذ الخدمة الصح من «تبديل خدمة بعد التنفيذ»، ورصيده بيتخصم لوحده. لو الطلب مستني «اعتماد التشغيل» لازم يتعتمد هناك الأول.</p>' : '') +
      (r.correction_kind === 'late_add' ? '<p class="cr-note" data-cr-la-note>بعد الاعتماد مفيش قيد بيتعمل — الاستقبال يفتح الزيارة من «ضيف الخدمة اللي اتنست» وينفّذ الخدمة، وساعتها بس بتتحسب.</p>' : '') +
      foot('<button type="button" class="btn" data-cr-approve disabled>اعتماد</button><button type="button" class="btn danger" data-cr-reject disabled>رفض</button>');
    var note = W.body.querySelector('[data-cr-dnote]'), ap = W.body.querySelector('[data-cr-approve]'), rj = W.body.querySelector('[data-cr-reject]');
    W.body.querySelector('[data-cr-cancel]').onclick = W.close;
    note.oninput = function () { var ok = String(note.value || '').trim().length >= 3; ap.disabled = rj.disabled = !ok; };
    function go(yes) {
      ap.disabled = rj.disabled = true;
      rpc('decide', { id: r.id, approve: yes, note: String(note.value || '').trim() }, uuid()).then(function () {
        toast(yes ? 'اتعتمد ✓' : 'اترفض — رجع للحسابات'); W.close(); load(box);
      }, function (e) { fail(W, e); note.oninput(); });
    }
    ap.onclick = function () { go(true); }; rj.onclick = function () { go(false); };
  }

  /* «مفيش غلطة» / «اترجعت للمريض» */
  function closeReport(box, r) {
    if (!r) return;
    var refund = r.status === 'refund_due', W = win(refund ? 'الفلوس اترجعت للمريض؟' : 'مفيش غلطة؟', (r.patient || '') + ' · ' + visitLine(r));
    W.body.innerHTML = '<p class="cr-desc"><b>البلاغ:</b> ' + esc(r.description) + '</p>' +
      '<label class="cr-l" for="cr-cn">' + (refund ? 'اكتب اترجعت إزاي (رقم إيصال الاسترداد)' : 'اكتب ليه مفيش غلطة') + ' <em>(إجباري)</em></label><textarea id="cr-cn" class="cr-in" data-cr-cnote rows="2" maxlength="500"></textarea>' +
      (refund ? '<label class="cr-check" data-cr-keepl hidden><input type="checkbox" data-cr-keep> المريض سايب الفلوس رصيد عندنا، مش هياخدها</label>' : '') +
      foot('<button type="button" class="btn" data-cr-done disabled>' + (refund ? 'اترجعت — اقفل البلاغ' : 'اقفل البلاغ') + '</button>');
    var note = W.body.querySelector('[data-cr-cnote]'), b = W.body.querySelector('[data-cr-done]');
    W.body.querySelector('[data-cr-cancel]').onclick = W.close;
    note.oninput = function () { b.disabled = String(note.value || '').trim().length < 3; };
    b.onclick = function () { b.disabled = true; var keep = W.body.querySelector('[data-cr-keep]'), p = { id: r.id, note: String(note.value || '').trim() }; if (keep && keep.checked) p.keep_credit = true; rpc('close', p).then(function () { toast('اتقفل ✓'); W.close(); load(box); }, function (e) {
      fail(W, e); b.disabled = false; if (keep && /ما اترجعتش/.test(e && e.message || '')) W.body.querySelector('[data-cr-keepl]').hidden = false; }); };
  }

  function fill() { d.querySelectorAll('[data-corrections]:not([data-ready])').forEach(function (b) { b.setAttribute('data-ready', ''); load(b); }); }
  function panel(tab, dd, h) { if (tab !== 'corrections') return prior.panel(tab, dd, h); setTimeout(fill, 0); return '<div data-corrections><p class="fc-empty">جاري التحميل…</p></div>'; }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel });
  /* opened from outside the accounts screen (the orange approvals bar, mig 20261209300000): the same «تعديل» window, no list to reload */
  function openReport(r, done) { edit(null, r, done); }
  w.SSMPDFinanceCorrections = { load: load, html: html, impactHtml: impactHtml, openReport: openReport, _state: state };
})(window, document);
