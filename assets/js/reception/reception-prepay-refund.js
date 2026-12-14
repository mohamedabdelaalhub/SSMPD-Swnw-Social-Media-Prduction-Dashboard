/* «رجّع المقدّم» + «أعمار رصيد المرضى» (owner GO 2026-12-14 «نفذ الباقي بالترتيب»; server public.clinic_reception_prepay, mig 20261214160000).
   1) «↩ رجّع المقدّم» on an open visit / a patient with credit (reception-look.js → reception-services.js act 'prepay_refund'):
      BEFORE the service is executed / the visit ends, the patient takes his CASH advance back freely — no approval chain — from the
      refunding cashier's OWN open drawer, up to the cash in that drawer (also a receive-only drawer). The server files + approves an
      ordinary refund in one step (same ledger rows as an approved refund) and keeps an audit row. AFTER the service: the window explains
      the request path (طلب مالي ← استرداد ← المدير المالي) and opens that form; a non-cash advance goes the same way.
   2) «أعمار رصيد المرضى» mini card (reception workspace, live; finance / GM / super admin / reception «manage» — the server says who):
      patients with unapplied credit by age 0–29 / 30–59 / 60–89 / 90+ days of the oldest unapplied receipt, last visit; a money table
      with search. Read only.
   Swnw Calm; every window has ✕ (rule 10); digits 0-9 (rule 8). */
(function (w, d) {
  'use strict';
  if (w.SSMPDPrepayRefund) return;
  var BUCKETS = [['all', 'الكل'], ['0', '0–29 يوم'], ['30', '30–59 يوم'], ['60', '60–89 يوم'], ['90', '90+ يوم']];
  var METHOD = { cash: 'نقدي', pos: 'فيزا', bank: 'تحويل بنكي', instapay: 'إنستا باي', wallet: 'محفظة' };
  var state = { access: null, accessWs: null, aging: null, bucket: 'all', q: '' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v) : (Math.round((+v || 0) * 100) / 100).toFixed(2); }
  function r2(n) { return Math.round((Number(n) || 0) * 100) / 100; }
  function day(v) { if (!v) return '—'; try { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', year: 'numeric' }); } catch (e) { return '—'; } }
  function when(v) { if (!v) return '—'; try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', hour: 'numeric', minute: '2-digit' }); } catch (e) { return '—'; } }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function toast(m, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? 'error' : 'success'); }
  function norm(v) { var S = w.SSMPDSelectSearch; if (S && S.norm) return S.norm(v); return String(v || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').trim(); }
  function rpc(ws, action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_prepay', { p_workspace: ws, p_action: action, p_payload: payload || {}, p_token: token || null }))
      .then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function msg(e) { return (e && (e.message || e.msg)) || 'حصل خطأ'; }
  function wsOf(c) { return c && c.data && c.data.workspace ? (c.data.workspace.id || c.workspace) : c && c.workspace; }
  function live(c) { return !!(c && c.data && c.data.workspace && c.data.workspace.mode === 'live'); }
  /* same gate as «💵 دفع مقدّم» (reception-owed.js canCollect) */
  function canCollect() { var O = w.SSMPDOwed; return !!(O && O._t && O._t.canCollect && O._t.canCollect()); }
  function canOffer(c, p) { return live(c) && canCollect() && p && +p.credit > 0; }

  /* window shell: the real «حساب الطبيب» shell (.dp-backdrop / .dp-modal / .dp-x) in Swnw Calm */
  function shell(title, key) {
    var old = d.querySelector('[data-pr="' + key + '"]'); if (old) old.remove();
    var o = d.createElement('div'); o.className = 'dp-backdrop pr-backdrop'; o.setAttribute('data-pr', key);
    o.innerHTML = '<div class="dp-modal pr-modal calm" role="dialog" aria-modal="true" aria-labelledby="pr-title-' + key + '"><header><h2 id="pr-title-' + key + '"></h2>' +
      '<button type="button" class="dp-x" data-pr-close aria-label="إغلاق">✕</button></header><div class="dp-body pr-body"><p role="status">جاري التحميل…</p></div></div>';
    o.querySelector('h2').textContent = title; d.body.appendChild(o);
    function close() { o.remove(); d.removeEventListener('keydown', onKey); }
    function onKey(e) { if (e.key === 'Escape') close(); }
    o.querySelector('[data-pr-close]').onclick = close;
    o.addEventListener('click', function (e) { if (e.target === o) close(); });
    d.addEventListener('keydown', onKey);
    return { el: o, body: o.querySelector('.pr-body'), close: close };
  }
  var ICON_BACK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 14l-4-4 4-4"/><path d="M5 10h9a5 5 0 010 10h-2"/></svg>';
  var ICON_INFO = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 8h.01M11 12h1v4h1"/></svg>';

  /* ---------------- 1. «رجّع المقدّم» ---------------- */
  function receiptState(r) {
    if (r.method !== 'cash') return ['orange', 'مش كاش — بطلب'];
    if (!r.before_service) return ['orange', 'بعد الخدمة — بطلب'];
    return ['green', 'قبل الخدمة'];
  }
  function open(patientId, c, opt) {
    opt = opt || {}; var ws = wsOf(c);
    var m = shell('رجّع المقدّم', 'refund'), S = { ws: ws, c: c, m: m, token: uuid(), pid: patientId, data: null, pick: null };
    rpc(ws, 'list', { patient_id: patientId }).then(function (x) { S.data = x; draw(S); })
      .catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(msg(e)) + '</p>'; });
    return S;
  }
  function draw(S) {
    var x = S.data, rows = x.receipts || [], quick = rows.filter(function (r) { return r.quick; }), sh = x.my_shift;
    if (!S.pick || !quick.some(function (r) { return r.payment_id === S.pick; })) S.pick = quick.length ? quick[0].payment_id : null;
    var pick = rows.filter(function (r) { return r.payment_id === S.pick; })[0];
    var max = pick ? r2(Math.min(+pick.left, +x.credit_free, sh ? +sh.cash : 0)) : 0;
    var h = '<div class="pr-head"><span class="calm-halo green" aria-hidden="true">' + ICON_BACK + '</span><div><b>' + esc(x.patient_name) + '</b>' +
      (x.file_no ? ' <bdi dir="ltr" class="pr-file">' + esc(x.file_no) + '</bdi>' : '') + '<small>قبل ما الخدمة تتنفذ أو الزيارة تخلص، المريض ياخد مقدّمه الكاش من غير موافقات — الفلوس بتطلع من درجك وبتتسجل استرداد عادي.</small></div></div>';
    h += '<div class="pr-sum" role="group" aria-label="الأرقام"><div><small>له رصيد</small><b data-pr-credit>' + money(x.credit) + '</b></div>' +
      '<div><small>ينفع يرجع دلوقتي</small><b>' + money(x.credit_free) + '</b></div>' +
      '<div><small>درجك فيه</small><b data-pr-cash>' + (sh ? money(sh.cash) : '—') + '</b></div></div>';
    h += '<div class="pr-table-wrap"><table class="pr-table" data-pr-receipts><caption class="pr-cap">إيصالات المقدّم</caption><thead><tr><th scope="col"></th><th scope="col">الإيصال</th><th scope="col">اتدفع</th><th scope="col">الطريقة</th><th scope="col" class="num">المبلغ</th><th scope="col" class="num">الباقي منه</th><th scope="col">الحالة</th></tr></thead><tbody>' +
      (rows.length ? rows.map(function (r) {
        var st = receiptState(r), on = r.payment_id === S.pick;
        return '<tr' + (on ? ' class="on"' : '') + '><td>' + (r.quick ? '<input type="radio" name="pr-pick" value="' + esc(r.payment_id) + '"' + (on ? ' checked' : '') + ' aria-label="اختار الإيصال ' + esc(r.receipt_no || '') + '" data-pr-pick>' : '') + '</td>' +
          '<td><bdi dir="ltr">' + esc(r.receipt_no || '—') + '</bdi></td><td>' + esc(when(r.created_at)) + '</td><td>' + esc(METHOD[r.method] || r.method) + '</td>' +
          '<td class="num">' + money(r.credit_amount) + '</td><td class="num"><b>' + money(r.left) + '</b>' + (+r.pending_refund > 0 ? '<small class="pr-pend">' + money(r.pending_refund) + ' مستني اعتماد</small>' : '') + '</td>' +
          '<td><span class="calm-status ' + st[0] + '">' + st[1] + '</span></td></tr>';
      }).join('') : '<tr><td colspan="7" class="pr-empty">مفيش مقدّم باقي للمريض ده.</td></tr>') + '</tbody></table></div>';
    if (pick && x.can_refund && sh) {
      h += '<form class="pr-form" data-pr-form novalidate><label class="pr-f">المبلغ اللي هيرجع<input class="calm-input" name="amount" type="number" inputmode="decimal" min="0.01" step="0.01" max="' + max + '" value="' + max + '" required aria-describedby="pr-max"><small id="pr-max">أقصى مبلغ ' + money(max) + ' ج.م (الأقل من الباقي في الإيصال ورصيد المريض وكاش درجك)</small></label>' +
        '<label class="pr-f">ملاحظة (اختياري)<input class="calm-input" name="note" maxlength="300" placeholder="مثلاً: المريض مش هيكمل النهارده"></label>' +
        '<p class="pr-note">من درج <b>' + esc(sh.register) + '</b>' + (sh.direction === 'receive' ? ' (درج استلام — مسموح هنا بس لأن الفلوس راجعة لصاحبها قبل الخدمة)' : '') + '. بيتسجل في الوردية ويقلّل المفروض في الدرج بنفس المبلغ، ويتسجل في سجل العمليات باسمك.</p>' +
        (rows.some(function (r) { return !r.quick; }) ? '<p class="pr-note" data-pr-after>الإيصالات اللي مكتوب عليها «بطلب»: الخدمة اتنفذت بعدها أو مش كاش — رجوعها بطلب استرداد ويراجعه المدير المالي.</p>' : '') +
        '<p class="pr-err" data-pr-err role="alert"></p>' +
        '<div class="pr-foot"><button type="button" class="calm-btn outline" data-pr-cancel>رجوع</button><button type="submit" class="calm-btn primary" data-pr-go>رجّع ' + money(max) + ' ج.م من درجي</button></div></form>';
    } else {
      var why = !rows.length ? '' : !x.can_refund ? 'رجوع المقدّم للي بيحصّل بس (الاستقبال / الحسابات).' : !sh && quick.length ? 'افتح ورديتك الأول — الفلوس بترجع من درجك.' : '';
      var after = rows.some(function (r) { return !r.quick; });
      h += '<div class="pr-explain" data-pr-explain><span class="calm-halo orange" aria-hidden="true">' + ICON_INFO + '</span><div>' +
        (why ? '<p>' + esc(why) + '</p>' : '') +
        (after ? '<p><b>بعد ما الخدمة اتنفذت أو الزيارة خلصت</b> (أو المقدّم مش كاش): الاسترداد بيبقى <b>طلب</b> ويراجعه المدير المالي (شخص تاني غير اللي طلب)، وبيرجع بنفس وسيلة الدفع. افتح «طلب مالي» واختار «استرداد».</p>' : '') +
        '</div></div><div class="pr-foot"><button type="button" class="calm-btn outline" data-pr-cancel>رجوع</button>' +
        (after && x.can_refund ? '<button type="button" class="calm-btn soft" data-pr-request>افتح طلب استرداد</button>' : '') + '</div>';
    }
    S.m.body.innerHTML = h; wire(S, max);
  }
  function wire(S, max) {
    var b = S.m.body;
    b.querySelectorAll('[data-pr-pick]').forEach(function (r) { r.onchange = function () { S.pick = r.value; draw(S); }; });
    b.querySelectorAll('[data-pr-cancel]').forEach(function (x) { x.onclick = S.m.close; });
    var rq = b.querySelector('[data-pr-request]'); if (rq) rq.onclick = function () { S.m.close(); requestForm(S.c, (S.data.receipts || []).filter(function (r) { return !r.quick; })[0]); };
    var f = b.querySelector('[data-pr-form]'); if (!f) return;
    var go = f.querySelector('[data-pr-go]'), amt = f.elements.amount, err = f.querySelector('[data-pr-err]');
    amt.oninput = function () { var v = r2(amt.value); go.textContent = 'رجّع ' + money(v > 0 ? v : 0) + ' ج.م من درجي'; err.textContent = ''; };
    f.onsubmit = function (e) {
      e.preventDefault(); var v = r2(amt.value);
      if (!(v > 0)) { err.textContent = 'اكتب المبلغ اللي هيرجع'; return; }
      if (v > max) { err.textContent = 'أقصى مبلغ ' + money(max) + ' ج.م'; return; }
      go.disabled = true;
      rpc(S.ws, 'refund_quick', { payment_id: S.pick, amount: v, note: f.elements.note.value || undefined }, S.token).then(function (r) {
        S.token = uuid(); toast('رجع ' + money(r && r.amount) + ' ج.م للمريض من درجك');
        done(S, r);
        if (S.c && typeof S.c.load === 'function') Promise.resolve(S.c.load()).catch(function () {});
      }).catch(function (e2) { go.disabled = false; err.textContent = msg(e2); });
    };
  }
  function done(S, r) {
    S.m.body.innerHTML = '<div class="pr-done" data-pr-done><span class="calm-halo green" aria-hidden="true"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg></span>' +
      '<div><b>رجع ' + money(r && r.amount) + ' ج.م للمريض</b><small>اتسجل استرداد من درجك (مرجع <bdi dir="ltr">' + esc(r && r.reference) + '</bdi>). درجك فيه دلوقتي ' + money(r && r.cash_left) + ' ج.م، ورصيد المريض ' + money(r && r.credit_free) + ' ج.م.</small></div></div>' +
      '<div class="pr-foot"><button type="button" class="calm-btn primary" data-pr-ok>تمام</button></div>';
    S.m.body.querySelector('[data-pr-ok]').onclick = S.m.close;
  }
  /* after the service: the ordinary «طلب مالي» → «استرداد» form (reception-controls.js), the receipt preselected */
  function requestForm(c, receipt) {
    var M = w.SSMPDReceptionModules; if (!c || !M || !M.act || !M.act('request', '', c)) { toast('افتح «طلب مالي» من «إجراءات سريعة» واختار «استرداد»', true); return false; }
    var f = d.querySelector('.rx-modal form'); if (!f) return true;
    var k = f.elements.kind; if (k) { k.value = 'refund'; if (typeof k.onchange === 'function') k.onchange(); k.dispatchEvent(new Event('change', { bubbles: true })); }
    if (receipt && f.elements.subject_id) { f.elements.subject_id.value = receipt.payment_id; f.elements.subject_id.dispatchEvent(new Event('change', { bubbles: true })); }
    if (receipt && f.elements.amount) f.elements.amount.value = String(receipt.left);
    return true;
  }

  /* ---------------- 2. «أعمار رصيد المرضى» ---------------- */
  function access(c) {
    var ws = wsOf(c); if (state.accessWs === ws && state.access) return state.access;
    state.accessWs = ws; state.access = rpc(ws, 'access', {}).catch(function () { state.access = null; return null; }); return state.access;
  }
  function agingRows() {
    var t = norm(state.q).split(' ').filter(Boolean), rows = (state.aging && state.aging.rows) || [];
    return rows.filter(function (r) {
      if (state.bucket !== 'all' && r.bucket !== state.bucket) return false;
      if (!t.length) return true; var k = norm([r.patient_name, r.file_no, r.phone].join(' '));
      return t.every(function (x) { return k.indexOf(x) > -1; });
    });
  }
  function agingTable() {
    var rows = agingRows(), sum = rows.reduce(function (a, r) { return a + (+r.amount || 0); }, 0);
    return '<table class="pr-table" data-pr-aging-table><caption class="pr-cap">رصيد مدفوع مقدّم لسه ما اتخصمش</caption><thead><tr><th scope="col">المريض</th><th scope="col">الملف</th><th scope="col" class="num">الرصيد</th><th scope="col">أقدم دفعة</th><th scope="col" class="num">من كام يوم</th><th scope="col">آخر زيارة</th></tr></thead><tbody>' +
      (rows.length ? rows.map(function (r) {
        var tone = r.bucket === '90' ? 'red' : r.bucket === '60' ? 'orange' : r.bucket === '30' ? 'blue' : 'green';
        return '<tr><td>' + esc(r.patient_name) + '</td><td><bdi dir="ltr">' + esc(r.file_no || '—') + '</bdi></td><td class="num"><b>' + money(r.amount) + '</b></td><td>' + esc(day(r.oldest_at)) + '</td>' +
          '<td class="num"><span class="calm-status ' + tone + '">' + (+r.age_days || 0) + '</span></td><td>' + esc(day(r.last_visit_at)) + '</td></tr>';
      }).join('') : '<tr><td colspan="6" class="pr-empty">' + (state.q ? 'مفيش نتيجة للبحث ده.' : 'مفيش رصيد مقدّم في الفترة دي.') + '</td></tr>') +
      '</tbody><tfoot><tr><th scope="row" colspan="2">الإجمالي (' + rows.length + ')</th><td class="num"><b data-pr-aging-total>' + money(sum) + '</b></td><td colspan="3"></td></tr></tfoot></table>';
  }
  function agingBody() {
    var a = state.aging || {}, b = a.buckets || {};
    return '<p class="pr-note">رصيد المريض = فلوس دفعها مقدّم ولسه ما اتخصمتش في خدمة. مش إيراد، ومش بيرجع لوحده ومش بيسقط. العمر من أقدم دفعة لسه ما اتخصمتش.</p>' +
      '<div class="pr-buckets" role="tablist" aria-label="عمر الرصيد">' + BUCKETS.map(function (x) {
        var n = x[0] === 'all' ? { count: (a.rows || []).length, amount: a.total } : (b[x[0]] || { count: 0, amount: 0 });
        return '<button type="button" role="tab" class="pr-bucket' + (state.bucket === x[0] ? ' on' : '') + '" aria-selected="' + (state.bucket === x[0]) + '" data-pr-bucket="' + x[0] + '"><small>' + x[1] + '</small><b>' + money(n.amount) + '</b><span>' + (+n.count || 0) + ' مريض</span></button>';
      }).join('') + '</div>' +
      '<label class="calm-search pr-search"><input type="search" data-pr-q value="' + esc(state.q) + '" placeholder="دوّر باسم المريض أو رقم الملف أو التليفون" aria-label="بحث في أعمار رصيد المرضى"></label>' +
      '<div class="pr-table-wrap" data-pr-aging-wrap>' + agingTable() + '</div>';
  }
  function aging(c) {
    var ws = wsOf(c), m = shell('أعمار رصيد المرضى', 'aging');
    rpc(ws, 'aging', {}).then(function (x) {
      state.aging = x; m.body.innerHTML = agingBody();
      m.body.addEventListener('click', function (e) { var t = e.target.closest && e.target.closest('[data-pr-bucket]'); if (!t) return; state.bucket = t.getAttribute('data-pr-bucket'); m.body.innerHTML = agingBody(); hookQ(); });
      function hookQ() { var q = m.body.querySelector('[data-pr-q]'); q.oninput = function () { state.q = q.value; m.body.querySelector('[data-pr-aging-wrap]').innerHTML = agingTable(); }; }
      hookQ();
    }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(msg(e)) + '</p>'; });
    return m;
  }
  function decorate(c, section) {
    if (!live(c) || !c.host) return; if (section && section !== 'operations' && section !== 'appointments') return;
    var M = w.SSMPDMiniCards; if (!M || !M.slot) return;
    access(c).then(function (a) {
      if (!a || !a.aging || !c.host.isConnected) return;
      var el = M.slot(c.host, 'credit-aging', 3); el.setAttribute('aria-label', 'أعمار رصيد المرضى — افتح التفاصيل');
      el.innerHTML = '<h4>رصيد المرضى المقدّم</h4><span class="go">افتح ‹</span><span class="nums"><span class="n">0–29 · 30–59 · 60–89 · 90+</span></span>';
      el.onclick = function () { aging(c); };
    });
  }

  w.SSMPDPrepayRefund = { open: open, aging: aging, decorate: decorate, canOffer: canOffer, requestForm: requestForm,
    _t: { agingRows: agingRows, receiptState: receiptState, state: state } };
})(window, document);
