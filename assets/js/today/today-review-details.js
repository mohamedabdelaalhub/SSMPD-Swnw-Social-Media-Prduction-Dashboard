/* «اللي محتاج تراجعه» inside the approval window (owner 2026-12-08: «وليه هنا مفيش اوبشن الفتح للمراجعة لانه كدة هيوافق من غير ما يروح
   يراجع … طب ما يبقى في التفاصيل بتاعت الكشف والحجز والتفاصيل اللي محتاجها عشان يراجع»).
   The «اعتماد / رفض — …» window of the reviewer inbox (today-review-inbox.js dialog(), also opened from «طلبات مستنية موافقتك»,
   approvals-banner.js) shows, BEFORE «سبب القرار», what the approver needs to review in place:
     * صرف من الديسك (desk doctor payout): every case on its own card — file, visit, date + time, service, service price, the doctor's
       share, the patient's payment (paid / held) and who collected it; the cases' total vs the request (red on a difference); the
       doctor's balance before / after, «محجوز» and «مخصوم» (every number opens a full sentence or its cases — «الأرقام بتشرح نفسها»);
       the shift's cash now vs the amount (a clear sentence BEFORE clicking when it is not enough); «افتح حساب الطبيب» as a side panel
       with ✕ (the approval window stays open).
     * مستحقات دكتور (accounting): the payout's cases from the receipt read, total vs the request.
     * سلفة / مرتبات / تعيين … (business), حركات الموردين, طلبات الحسابات: the request's own data + the employee's salary, open advances and
       due pay / the supplier's balance before and after / the shift cash when it is paid in cash.
     * reception requests (إلغاء خدمة، استرداد، تصحيح مبلغ إيصال، خصم، تصحيح مصدر، شاملة …): the case — file, visit, services and prices,
       the invoice (paid / left), every payment and who collected it, and the request's own details (installments, the employee …).
   READ-ONLY. Only reads the approvers already use today: clinic_reception_doctor_payout ('pending_list' / 'detail'),
   clinic_finance_doctor_payout_receipt, clinic_finance_snapshot, clinic_reception_snapshot, and the open shifts the inbox already read
   (clinic_review_inbox). No new server function, no new permission; a read the person may not do just shows a short line instead. */
(function (w, d) {
  'use strict';
  if (w.SSMPDReviewDetails) return;
  var LOC = 'ar-EG-u-nu-latn', TZ = 'Africa/Cairo', cache = {};

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n2(v) { return Math.round(Number(v || 0) * 100) / 100; }
  function money(v){return window.SSMPDMoney.format(v,{unit:'ج.م'});}
  function when(v) {
    if (!v) return ''; var t = new Date(v); if (isNaN(t)) return '';
    var nb = function (x) { return String(x).replace(/\s+/g, '\u00a0'); };   // «7 ديسمبر» and «4:52 م» never split
    return nb(t.toLocaleDateString(LOC, { day: 'numeric', month: 'long', timeZone: TZ })) + ' ' + nb(t.toLocaleTimeString(LOC, { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: TZ }));
  }
  function dayName(s) { if (!s) return ''; var t = new Date(String(s).slice(0, 10) + 'T12:00:00Z'); return isNaN(t) ? '' : t.toLocaleDateString(LOC, { day: 'numeric', month: 'long', timeZone: 'UTC' }); }
  function cairoDay(v) { try { return new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(v ? new Date(v) : new Date()); } catch (_) { return ''; } }
  function addDays(s, k) { var t = new Date(String(s).slice(0, 10) + 'T12:00:00Z'); t.setUTCDate(t.getUTCDate() + k); return t.toISOString().slice(0, 10); }
  function obj(v) { return v && typeof v === 'object' && !Array.isArray(v) ? v : null; }
  function arr(v) { return Array.isArray(v) ? v : []; }
  function by(list, id) { return id == null ? null : arr(list).filter(function (x) { return x && x.id === id; })[0] || null; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر التحميل'); return r ? r.data : null; });
  }
  function cached(k, fn) { var c = cache[k]; if (c && Date.now() - c.at < 20000) return c.p; var p = fn(); cache[k] = { at: Date.now(), p: p }; p.catch(function () { delete cache[k]; }); return p; }
  function soft(p) { return Promise.resolve(p).then(function (v) { return { ok: true, v: v }; }, function (e) { return { ok: false, e: (e && e.message) || 'تعذر التحميل' }; }); }

  /* ---------- small pieces ---------- */
  /* a number the reviewer can press: it opens a full Arabic sentence that says what it is (owner 2026-12-07 «الأرقام بتشرح نفسها») */
  function num(v, say, cls) { return '<button type="button" class="rvd-num' + (cls ? ' ' + cls : '') + '" data-rvd-say="' + esc(say) + '" aria-expanded="false">' + esc(money(v)) + '</button>'; }
  function kv(label, value, attrs) { return '<div class="rvd-kv"' + (attrs ? ' ' + attrs : '') + '><span>' + esc(label) + '</span><b>' + value + '</b></div>'; }
  function box(title, inner, attrs) { return '<section class="rvd-box"' + (attrs ? ' ' + attrs : '') + '><h5>' + esc(title) + '</h5>' + inner + '</section>'; }
  function line(text, tone, attrs) { return '<p class="rvd-line' + (tone ? ' is-' + tone : '') + '"' + (attrs ? ' ' + attrs : '') + '>' + text + '</p>'; }
  function muted(text) { return '<p class="rvd-muted">' + esc(text) + '</p>'; }
  function cashBlock(o) {
    /* o: { cash (number|null), amount, who, source ('shift'|'float'|'none'|null), noShift (bool) } */
    var amt = n2(o.amount), out = '', name = o.who ? 'وردية ' + o.who : 'الوردية';
    if (o.noShift) return line('⚠ مش لاقي ' + esc(name) + ' مفتوحة دلوقتي — لو الوردية اللي هيتصرف منها اتقفلت، الاعتماد هيترفض. ارفض الطلب وخلّي الموظف يطلبه تاني من ورديته الجديدة.', 'bad', 'data-rvd-cash="closed"');
    if (o.cash != null) {
      var c = n2(o.cash);
      out += kv('كاش ' + name + ' دلوقتي', num(c, 'الكاش اللي في ' + name + ' دلوقتي ' + money(c) + ' حسب الحسابات (المحصّل ناقص اللي اتصرف منها).'), 'data-rvd-cash-now');
      out += kv('المبلغ المطلوب', num(amt, 'الطلب ده عايز يصرف ' + money(amt) + ' من الكاش.'));
      if (c >= amt && o.source !== 'none' && o.source !== 'float') out += line('✓ الكاش كفاية: بعد الصرف هيفضل في ' + esc(name) + ' ' + esc(money(c - amt)) + '.', 'ok', 'data-rvd-cash="ok"');
    }
    if (o.source === 'float') out += line('⚠ كاش ' + esc(name) + ' مش كفاية للمبلغ ده' + (o.cash != null ? ' (ناقص ' + esc(money(amt - n2(o.cash))) + ')' : '') + ' — لو اعتمدت، المبلغ هيتصرف من «عهدة الدرج» (ظرف العهدة) مش من كاش الوردية.', 'warn', 'data-rvd-cash="float"');
    else if (o.source === 'none') out += line('⛔ كاش ' + esc(name) + ' وعهدة الدرج مش كفاية للمبلغ ده' + (o.cash != null ? ' (الناقص ' + esc(money(amt - n2(o.cash))) + ')' : '') + ' — الاعتماد هيترفض. ارفض الطلب أو خلّي الاستقبال يطلب أقل أو يعوّض العهدة الأول.', 'bad', 'data-rvd-cash="none"');
    else if (o.cash != null && n2(o.cash) < amt) out += line('⛔ كاش ' + esc(name) + ' (' + esc(money(o.cash)) + ') أقل من المبلغ (' + esc(money(amt)) + ') بـ ' + esc(money(amt - n2(o.cash))) + ' — الاعتماد هيترفض لحد ما يبقى فيها كاش كفاية.', 'bad', 'data-rvd-cash="short"');
    return out;
  }
  function openShiftOf(data, pred) { var l = arr(data && data.open_shifts).filter(pred); return l.length === 1 ? l[0] : null; }
  /* the open shift of a main treasury is not in open_shifts: it comes in main_shifts (mig 20261224150000) with what can be spent. Before that
     migration the inbox still carries the main treasury's own open shift and its book balance. A shift in none of them is really closed. */
  function mainShiftOf(data, id) {
    if (Array.isArray(data && data.main_shifts)) return by(data.main_shifts, id);
    var t = obj(data && data.treasury), s = t && obj(t.shift);
    return s && s.id === id ? { id: id, register: t.register, cashier: s.custodian, book: t.balance } : null;
  }
  function mainBlock(s, amount, incoming) {
    var name = s.register || 'الخزينة الرئيسية', amt = n2(amount), av = s.available == null ? null : n2(s.available), book = s.book == null ? null : n2(s.book);
    var out = kv(name, 'مفتوحة' + (s.cashier ? ' · مع ' + esc(s.cashier) : ''), 'data-rvd-main="open"');
    if (av != null) out += kv('المتاح للصرف دلوقتي', num(av, 'اللي ينفع يتصرف من «' + name + '» دلوقتي ' + money(av) + '.'), 'data-rvd-cash-now');
    if (book != null && (av == null || av < book)) out += kv('الرصيد الدفتري', num(book, 'رصيد «' + name + '» حسب الحسابات ' + money(book) + '.'), 'data-rvd-cash-book');
    if (av != null && book != null && av < book) out += line('المتاح أقل من الرصيد الدفتري: مش محسوب فيه الفلوس اللي اتبعتت ولسه ما اتستلمتش، ولا اللي طلع ناقص في آخر جرد' + (s.counted_at ? ' (' + esc(when(s.counted_at)) + ')' : '') + ' ولسه ما اتسوّاش.', '', 'data-rvd-cash-count');   /* one cash figure, 20261224300000 */
    if (av == null) out += muted('المتاح للصرف مش ظاهر هنا.');
    if (incoming) return out;
    out += kv('المبلغ المطلوب', num(amt, 'الطلب ده عايز يصرف ' + money(amt) + ' من الكاش.'));
    if (av != null) out += av >= amt ? line('✓ الكاش كفاية: بعد الصرف هيفضل ' + esc(money(av - amt)) + ' متاح.', 'ok', 'data-rvd-cash="ok"')
      : line('⛔ المتاح (' + esc(money(av)) + ') أقل من المطلوب (' + esc(money(amt)) + ')، ناقص ' + esc(money(amt - av)) + '. الاعتماد هيترفض لحد ما يبقى فيها كاش كفاية.', 'bad', 'data-rvd-cash="short"');
    return out;
  }
  /* incoming: the money comes INTO the drawer (رد مورد), so there is nothing to compare */
  function cashByShiftId(data, it, shiftId, amount, who, incoming) {
    if (!shiftId) return '';
    var m = mainShiftOf(data, shiftId);
    if (m) return box('الكاش', mainBlock(m, amount, incoming), 'data-rvd-cash-box');
    var s = openShiftOf(data, function (x) { return x.id === shiftId; });
    if (!s) return box('الكاش', cashBlock({ amount: amount, who: who, noShift: true }), 'data-rvd-cash-box');
    return box('الكاش', cashBlock({ cash: s.expected, amount: amount, who: s.cashier || who }), 'data-rvd-cash-box');
  }

  /* ---------- labels for a request's own details ---------- */
  var LABEL = { employee_name: 'الموظف', employee: 'الموظف', subject_name: 'الموظف', method: 'طريقة الصرف', reference: 'المرجع', note: 'ملاحظة', reason: 'السبب',
    invoice_no: 'رقم الفاتورة', invoice_date: 'تاريخ الفاتورة', invoice_reference: 'الفاتورة', months: 'عدد الشهور', installments: 'الأقساط', installment: 'القسط الشهري',
    installment_amount: 'القسط الشهري', recovery: 'يتخصم من المرتب', start: 'يبدأ من', start_month: 'أول شهر خصم', first_month: 'أول شهر خصم', month: 'الشهر', period: 'الفترة',
    salary: 'المرتب', gross: 'الإجمالي', net: 'الصافي', deductions: 'الاستقطاعات', allowances: 'البدلات', new_amount: 'المبلغ الصح', old_amount: 'المبلغ القديم',
    paid_amount: 'اللي اتدفع فعلاً', from_method: 'من طريقة', to_method: 'لطريقة', percent: 'النسبة', direction: 'الاتجاه', account: 'الحساب', account_name: 'الحساب',
    service: 'الخدمة', patient: 'المريض', quantity: 'الكمية', cost: 'التكلفة', residual: 'القيمة المتبقية', title: 'المسمى', position: 'الوظيفة', start_date: 'بداية العقد',
    debt_amount: 'على حساب الموظف', employee_debt: 'على حساب الموظف', charge_employee: 'على حساب الموظف', on_employee: 'على حساب الموظف', refund_now: 'اترجع كاش للمريض دلوقتي',
    visit_void: 'الزيارة كلها اتسجلت غلط', supplier: 'المورد', lines: 'البنود', items: 'البنود' };
  var MONEYK = /^(amount|salary|gross|net|deductions|allowances|new_amount|old_amount|paid_amount|installment|installment_amount|recovery|cost|residual|debt_amount|employee_debt)$|_amount$/;
  var METHOD = { cash: 'كاش', bank: 'تحويل بنكي', instapay: 'إنستا باي', wallet: 'محفظة', card: 'فيزا', vodafone_cash: 'فودافون كاش', outside: 'من خارج الخزينة' };
  var UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  function valText(k, v) {
    if (v == null || v === '') return null;
    if (typeof v === 'boolean') return v ? 'أيوه' : 'لأ';
    if (typeof v === 'number' || (/^-?\d+(\.\d+)?$/.test(String(v)) && MONEYK.test(k))) return MONEYK.test(k) ? money(v) : String(v);
    if (typeof v === 'string') { if (UUID.test(v) || /\/|\.(jpg|jpeg|png|pdf)$/i.test(v) && /evidence|path|proof|file/.test(k)) return null; return METHOD[v] || v; }
    if (Array.isArray(v)) {
      var parts = v.map(function (x) {
        if (x == null) return null; if (typeof x !== 'object') return String(x);
        var nm = x.name || x.item_name || x.description || x.month || x.due || x.at || '', am = x.amount != null ? money(x.amount) : x.total != null ? money(x.total) : '';
        return [nm, am].filter(Boolean).join(' — ') || null;
      }).filter(Boolean);
      return parts.length ? parts.join('، ') : null;
    }
    return null;
  }
  function payloadKv(p, skip) {
    p = obj(p); if (!p) return '';
    var out = '';
    Object.keys(p).forEach(function (k) {
      if (skip && skip.indexOf(k) >= 0) return; if (!LABEL[k]) return;
      var t = valText(k, p[k]); if (t == null) return;
      out += kv(LABEL[k], esc(t));
    });
    return out;
  }

  /* ---------- the reception case (file, visit, services, invoice, payments, who collected) ---------- */
  /* owner bug 2026-12-18 («تفاصيل الحالة»: canceling statement due to statement timeout): one 15-day snapshot of the live workspace was too
     heavy. Now the case's own day first, then 3 days, then 14 — the wider read only when the case isn't found (a failed wide read keeps
     the narrower result). */
  function rxSnapshot(ws, at, days) {
    var day = cairoDay(at) || cairoDay(), back = days == null ? 14 : days;
    return cached('rx|' + ws + '|' + day + '|' + back, function () { return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: addDays(day, -back), p_to: day }); });
  }
  function rxFind(ws, at, found) {
    var steps = [0, 3, 14];
    function step(i, last) {
      return rxSnapshot(ws, at, steps[i]).then(function (s) { s = obj(s) || {}; return found(s) || i === steps.length - 1 ? s : step(i + 1, s); },
        function (e) { if (last) return last; throw e; });
    }
    return step(0, null);
  }
  function peopleOf(s) { var m = {}; arr(s.people).concat(arr(s.actors)).forEach(function (p) { if (p && p.id) m[p.id] = p.name; }); return m; }
  function collectors(s, invIds) {
    var ppl = peopleOf(s), ids = {}; invIds.forEach(function (i) { ids[i] = 1; });
    var al = arr(s.allocations).filter(function (a) { return ids[a.invoice_id]; });
    return al.map(function (a) {
      var p = by(s.payments, a.payment_id) || {};
      return { amount: a.amount != null ? a.amount : p.amount, method: p.method, receipt: p.receipt_no, who: ppl[p.created_by] || p.created_by_name || p.by || '', at: p.created_at };
    });
  }
  function patientLabel(pt) { if (!pt) return ''; return (pt.file_no ? 'ملف ' + pt.file_no : '') + (pt.name ? (pt.file_no ? ' · ' : '') + pt.name : ''); }
  function caseHtml(s, visit, req) {
    var pt = by(s.patients, visit.patient_id), invs = arr(s.invoices).filter(function (i) { return i.visit_id === visit.id; });
    var orders = arr(s.orders).filter(function (o) { return o.visit_id === visit.id; });
    var total = invs.reduce(function (t, i) { return t + Number(i.amount || 0); }, 0), left = invs.reduce(function (t, i) { return t + Number(i.due || 0); }, 0);
    var pays = collectors(s, invs.map(function (i) { return i.id; })), paid = pays.length ? pays.reduce(function (t, p) { return t + Number(p.amount || 0); }, 0) : Math.max(0, total - left);
    var rx = invs.map(function (i) { return i.invoice_no != null ? 'RX-' + i.invoice_no : ''; }).filter(Boolean).join('، ');
    var head = kv('المريض', esc(patientLabel(pt) || '—')) + kv('الزيارة', esc((visit.visit_no != null ? 'زيارة ' + visit.visit_no : '') + (visit.opened_at ? ' · ' + when(visit.opened_at) : '')));
    var svc = orders.length ? '<ul class="rvd-list" data-rvd-services>' + orders.map(function (o) {
      var nm = (o.snapshot && o.snapshot.name) || o.name || 'خدمة', price = Number(o.price || 0) * Number(o.quantity || 1), disc = Number(o.discount || 0);
      var dr = by(s.providers, o.provider_id); /* owner 2026-12-12: the doctor of every service shows too */
      return '<li><span>' + esc(nm) + (dr && dr.name ? ' <small data-rvd-doctor-name>· ' + esc(dr.name) + '</small>' : '') + (o.status && o.status !== 'completed' && o.status !== 'done' ? ' <small>(' + esc(o.status === 'cancelled' || o.status === 'void' ? 'اتلغت' : 'لسه') + ')</small>' : '') + '</span>' +
        num(price, 'سعر «' + nm + '» في الزيارة دي ' + money(price) + (disc ? ' قبل خصم ' + disc + '%' : '') + '.') + '</li>';
    }).join('') + '</ul>' : '';
    var inv = kv('الفاتورة' + (rx ? ' ' + rx : ''), num(total, 'إجمالي فواتير الزيارة دي ' + money(total) + (rx ? ' (' + rx + ')' : '') + '.')) +
      kv('اتدفع', num(paid, 'المريض دفع ' + money(paid) + ' من فواتير الزيارة دي.')) +
      kv('الباقي على المريض', num(left, left > 0 ? 'المريض لسه عليه ' + money(left) + ' ما دفعهاش.' : 'المريض مش عليه حاجة — الزيارة مدفوعة بالكامل.', left > 0 ? 'is-warn' : ''));
    var pay = pays.length ? '<ul class="rvd-list" data-rvd-payments>' + pays.map(function (p) {
      return '<li><span>' + esc([METHOD[p.method] || p.method || '', p.receipt ? 'إيصال ' + p.receipt : '', p.who ? 'حصّلها ' + p.who : '', p.at ? when(p.at) : ''].filter(Boolean).join(' · ')) + '</span>' +
        num(p.amount, 'اتحصّل ' + money(p.amount) + (p.who ? ' — حصّلها ' + p.who : '') + (p.at ? ' يوم ' + when(p.at) : '') + (p.receipt ? ' بإيصال ' + p.receipt : '') + '.') + '</li>';
    }).join('') + '</ul>' : '';
    return box('الحالة', head, 'data-rvd-case-box') + (svc ? box('الخدمات وأسعارها', svc) : '') + box('الفاتورة والدفع', inv + pay) +
      (req ? (function () { var x = payloadKv(req.payload, ['visit_id']); return x ? box('تفاصيل الطلب', x, 'data-rvd-req') : ''; })() : '');
  }
  function rxRequest(it) {
    if (!it.workspace_id) return Promise.resolve(fallback(it));
    var hasVisit = function (s) { var req = it.source === 'rx_request' ? by(s.requests, it.id) : null, p = obj(req && req.payload) || {}, inv = req ? by(s.invoices, req.subject_id) : null;
      return !!(by(s.visits, p.visit_id) || (inv && by(s.visits, inv.visit_id)) || (it.visit_no != null && arr(s.visits).some(function (v) { return String(v.visit_no) === String(it.visit_no); }))); };
    return rxFind(it.workspace_id, it.at, hasVisit).then(function (s) {
      s = obj(s) || {};
      var req = it.source === 'rx_request' ? by(s.requests, it.id) : null, p = obj(req && req.payload) || {};
      var inv = req ? by(s.invoices, req.subject_id) : null;
      var visit = by(s.visits, p.visit_id) || (inv && by(s.visits, inv.visit_id)) ||
        (it.visit_no != null ? arr(s.visits).filter(function (v) { return String(v.visit_no) === String(it.visit_no); })[0] : null);
      if (!visit) return fallback(it) + muted('ما لقيتش الزيارة في آخر 14 يوم — افتح «التعاقدات والتصحيحات» لو محتاج تفاصيل أكتر.');
      return caseHtml(s, visit, req && req.kind === 'visit_edit' ? null : req);
    }, function (e) { return fallback(it) + muted('تفاصيل الحالة مش ظاهرة هنا (' + e.message + ').'); });
  }
  /* «تعديل زيارة» (owner 2026-12-12, mig 20261212300000): «قبل / بعد» per service with the doctor fee move (reviewer only) */
  function visitEditHtml(r) {
    var lines = arr(r && r.lines);
    if (!lines.length) return muted('مفيش تغيير في الطلب ده.');
    var before = '<ul class="rvd-list" data-rvd-ve-before>' + lines.map(function (l) {
      return '<li><span>' + esc(l.service || 'خدمة') + ' <small>· ' + esc(l.from_name || '—') + '</small></span>' + num(l.moved, 'أتعاب د. ' + (l.from_name || '') + ' على «' + (l.service || '') + '» في الزيارة دي ' + money(l.moved) + '.') + '</li>';
    }).join('') + '</ul>';
    var after = '<ul class="rvd-list" data-rvd-ve-after>' + lines.map(function (l) {
      return '<li><span>' + esc(l.service || 'خدمة') + ' <small>· ' + esc(l.to_name || '—') + '</small></span>' + num(l.new_fee, 'أتعاب د. ' + (l.to_name || '') + ' على «' + (l.service || '') + '» من عقده ' + money(l.new_fee) + '.') + '</li>';
    }).join('') + '</ul>';
    var paid = lines.filter(function (l) { return Number(l.paid || 0) > 0; }).map(function (l) {
      return line(esc(money(l.paid)) + ' من أتعاب «' + esc(l.service || '') + '» اتصرفت فعلاً لـ د. ' + esc(l.from_name || '') + ' — هتتسجل عليه.', 'warn');
    }).join('');
    var bad = lines.filter(function (l) { return l.error; }).map(function (l) { return line('«' + esc(l.service || '') + '»: ' + esc(l.error), 'warn'); }).join('');
    return box('قبل', before, 'data-rvd-ve') + box('بعد', after) + paid + bad +
      line('الخدمة وسعرها والفاتورة وتحصيل المريض زي ما هم. الخدمات التانية في الزيارة ما بتتلمسش.') + (r.reason ? kv('السبب', esc(r.reason)) : '');
  }
  function visitEdit(it) {
    var pv = soft(rpc('clinic_reception_visit_edit_preview', { p_workspace: it.workspace_id, p_request: it.id }));
    return Promise.all([pv, soft(rxRequest(it))]).then(function (r) {
      var top = r[0].ok ? visitEditHtml(r[0].v) : muted('«قبل / بعد» مش ظاهر هنا (' + r[0].e + ').');
      return top + (r[1].ok ? r[1].v : '');
    });
  }
  function fallback(it) {
    var out = '';
    if (it.patient) out += kv('المريض', esc(it.patient));
    if (it.patients && it.patients.length) out += kv('المرضى', esc(it.patients.join(' + ')));
    if (it.visit_no != null) out += kv('الزيارة', esc('زيارة ' + it.visit_no));
    if (it.service) out += kv('الخدمة', esc(it.service));
    if (it.method) out += kv('الطريقة', esc(METHOD[it.method] || it.method));
    if (it.account) out += kv('الحساب', esc(it.account));
    if (it.reference) out += kv('المرجع', esc(it.reference));
    if (it.percent != null) out += kv('الخصم', esc(it.percent + '%'));
    return out ? box('بيانات الطلب', out, 'data-rvd-basic') : '';
  }

  /* ---------- صرف من الديسك (desk doctor payout) ---------- */
  function heldSay(i) {
    var po = Number(i.patient_open) || 0, io = Number(i.insurer_open) || 0, ins = i.insurer ? 'شركة ' + i.insurer : 'شركة التأمين', who;
    if (i.source === 'finance' || i.patient_open == null) who = 'الفاتورة لسه ما اتدفعتش بالكامل';
    else if (po > 0 && io > 0) who = 'المريض لسه ما دفعش ' + money(po) + ' و' + ins + ' لسه ما دفعتش ' + money(io);
    else if (io > 0) who = ins + ' لسه ما دفعتش ' + money(io);
    else who = 'المريض لسه ما دفعش ' + money(po);
    return (i.service || i.description || 'حالة') + ' (' + (i.reference || '') + ') — ' + who + ' — أتعاب الدكتور ' + money(i.fee) + ' محجوزة لحد ما الفلوس تتدفع، ومش داخلة في الطلب ده.';
  }
  function overSay(i) {
    return (i.service || i.description || 'حالة') + ' (' + (i.reference || '') + ') — الدكتور أخد أتعابه ' + money(i.paid) + (i.paid_at ? ' يوم ' + dayName(i.paid_at) : '') +
      '، وبعدين الحالة اتلغت' + (i.voided_at ? ' يوم ' + dayName(i.voided_at) : '') + (i.reason ? ' لأن ' + i.reason : '') + ' — فالـ' + money(i.overpaid) + ' دي بتتخصم من مستحقاته الجديدة.';
  }
  function listBtn(kind, label, amount, list, say, cls) {
    var items = arr(list).map(say);
    return '<div class="rvd-kv"><span>' + esc(label) + '</span><b><button type="button" class="rvd-num ' + cls + '" data-rvd-list="' + kind + '" aria-expanded="false" data-rvd-items="' + esc(JSON.stringify(items)) + '" data-rvd-empty="' + esc('مفيش حالات ' + label + ' دلوقتي.') + '">' + esc(money(amount)) + (items.length ? ' — شوف الحالات (' + items.length + ')' : '') + '</button></b></div>';
  }
  function deskCaseCard(c, s, n) {
    var inv = s ? by(s.invoices, c.invoice_id) : null, pt = inv ? by(s.patients, inv.patient_id) : null, visit = inv ? by(s.visits, inv.visit_id) : null;
    var order = inv ? by(s.orders, inv.order_id) : null;
    var svc = (order && order.snapshot && order.snapshot.name) || c.service || c.description || 'حالة';
    var price = order ? Number(order.price || 0) * Number(order.quantity || 1) : (c.gross != null ? Number(c.gross) : Number(c.amount || 0));
    var disc = order ? Number(order.discount || 0) : 0, billed = Number(c.amount != null ? c.amount : (inv && inv.amount) || price);
    var due = inv && inv.due != null ? Number(inv.due) : null, pays = inv ? collectors(s, [inv.id]) : [];
    var fee = Number(c.fee || 0), pct = billed > 0 ? Math.round(fee / billed * 100) : null;
    var file = pt ? patientLabel(pt) : (c.patient ? c.patient : '');
    var CD = w.SSMPDCaseDetails, rxNo = /^RX-(\d+)$/.exec(String(c.reference || ''));
    var link = CD && CD.open && (c.invoice_id || rxNo) && !/^INV|^FIN/.test(String(c.reference || '')) ? '<button type="button" class="btn rvd-sm" data-rvd-case-open data-case-invoice="' + esc(c.invoice_id || '') + '" data-case-no="' + esc(rxNo ? rxNo[1] : '') + '" data-case-at="' + esc(c.created_at || '') + '">تفاصيل الحجز</button>' : '';
    var payState = due == null ? '<span class="rvd-tag">' + esc(s ? 'مش ظاهر' : 'مدفوعة (اتحسبت للصرف بعد الدفع)') + '</span>'
      : due > 0 ? '<button type="button" class="rvd-num is-bad" data-rvd-say="' + esc('المريض لسه عليه ' + money(due) + ' في الفاتورة دي — يعني الحالة محجوزة ومكانش المفروض أتعابها تتصرف قبل ما تتدفع.') + '" aria-expanded="false">محجوزة — باقي ' + esc(money(due)) + '</button>'
      : '<span class="rvd-tag is-ok">مدفوعة بالكامل ✓</span>';
    var who = pays.map(function (p) { return [p.who, p.receipt ? 'إيصال ' + p.receipt : '', p.at ? when(p.at) : ''].filter(Boolean).join(' · '); }).filter(Boolean).join('، ');
    return '<article class="rvd-case" data-rvd-line data-fee="' + esc(fee) + '">' +
      '<header><b><bdi dir="ltr">' + esc(c.reference || ('#' + n)) + '</bdi></b><span>' + esc(file || 'ملف مش ظاهر') + '</span>' + link + '</header>' +
      '<div class="rvd-grid">' +
        kv('الزيارة', esc(visit && visit.visit_no != null ? 'زيارة ' + visit.visit_no : '—')) +
        kv('التاريخ والوقت', esc(when(c.created_at)) + (c.work_day ? '<small>يوم الشغل ' + esc(dayName(c.work_day)) + (c.shift_owner ? ' · وردية ' + esc(c.shift_owner) : '') + '</small>' : '') +
          (c.arrived_day && c.done_day && String(c.arrived_day).slice(0, 10) !== String(c.done_day).slice(0, 10) ? '<small data-rvd-arr>وصل يوم ' + esc(dayName(c.arrived_day)) + ' / اتنفذت يوم ' + esc(dayName(c.done_day)) + '</small>' : '')) +
        kv('الخدمة', esc(svc)) +
        kv('سعر الخدمة', num(price, 'سعر «' + svc + '» ' + money(price) + (disc ? ' وعليه خصم ' + disc + '%' : '') + '، والفاتورة ' + (c.reference || '') + ' اتعملت بـ ' + money(billed) + '.')) +
        kv('نصيب الدكتور', num(fee, 'نصيب الدكتور من الحالة دي ' + money(fee) + (pct != null ? ' (' + pct + '% من ' + money(billed) + ')' : '') + ' — ده اللي هيتصرف له عنها في الطلب ده.', 'is-main')) +
        kv('دفع المريض', payState) +
        kv('حصّلها', esc(who || (s ? '—' : 'مش ظاهر')), 'data-rvd-wide') +
      '</div></article>';
  }
  function desk(it, ctx) {
    var listP = rpc('clinic_reception_doctor_payout', { p_action: 'pending_list', p_payload: {}, p_token: null });
    return soft(listP).then(function (lr) {
      var item = lr.ok && obj(lr.v) ? arr(lr.v.items).filter(function (x) { return x && x.id === it.id; })[0] : null;
      if (!item) return { html: fallback(it) + muted(lr.ok ? 'الطلب ده مش في قايمة طلبات صرف الأطباء المعلّقة دلوقتي — يمكن اتقرر.' : 'تفاصيل الطلب مش ظاهرة (' + lr.e + ').') };
      var cases = arr(item.invoices), ws = item.workspace_id, days = cases.map(function (c) { return cairoDay(c.created_at); }).filter(Boolean).sort();
      var snapP = ws && days.length ? (function () {
        var from = days[0], to = days[days.length - 1];
        if ((new Date(to) - new Date(from)) / 864e5 > 31) from = addDays(to, -31);
        return cached('rxr|' + ws + '|' + from + '|' + to, function () { return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: from, p_to: to }); });
      })() : Promise.reject(new Error('مفيش حالات'));
      var detP = ws && item.provider_id ? rpc('clinic_reception_doctor_payout', { p_action: 'detail', p_payload: { workspace_id: ws, provider_id: item.provider_id }, p_token: null }) : Promise.reject(new Error('الطبيب مش معروف'));
      return Promise.all([soft(snapP), soft(detP)]).then(function (r) {
        var s = r[0].ok ? obj(r[0].v) : null, det = r[1].ok ? obj(r[1].v) : null, amount = n2(it.amount != null ? it.amount : item.net);
        var sum = n2(cases.reduce(function (t, c) { return t + Number(c.fee || 0); }, 0)), diff = n2(amount - sum), rv = obj(item.reception_review);
        var html = '';
        // the cash first: a problem is said BEFORE «اعتماد» is pressed
        var shiftOwner = item.shift_owner || item.requested_by || it.by;
        var mt = arr(ctx.data && ctx.data.open_shifts).filter(function (x) { return x && x.cashier && (x.cashier === item.requested_by || x.cashier === shiftOwner); }), open = mt.length === 1 ? mt[0] : null;
        var known = Array.isArray(ctx.data && ctx.data.open_shifts);   // the inbox read the open shifts (finance reviewers)
        html += box('كاش الوردية والمبلغ', cashBlock({ cash: open ? open.expected : null, amount: amount, who: (open && open.cashier) || shiftOwner, source: item.pay_source || null,
          noShift: !mt.length && known }), 'data-rvd-cash-box');
        // every case on its own card
        html += box('الحالات اللي في المبلغ (' + cases.length + ')', cases.length ? '<div class="rvd-cases">' + cases.map(function (c, n) { return deskCaseCard(c, s, n + 1); }).join('') + '</div>' : muted('مفيش حالات في الطلب.'), 'data-rvd-cases') +
          (s ? '' : muted('بيانات الملف والتحصيل لكل حالة مش ظاهرة هنا' + (r[0].e ? ' (' + r[0].e + ')' : '') + ' — دوس «تفاصيل الحجز» أو «افتح حساب الطبيب».'));
        // total vs the request
        var tot = kv('مجموع نصيب الدكتور في الحالات', num(sum, 'لو جمعت نصيب الدكتور من الـ' + cases.length + ' حالة اللي فوق يطلع ' + money(sum) + '.')) +
          kv('مبلغ الطلب', num(amount, (item.requested_by || it.by || 'الموظف') + ' طالب يصرف ' + money(amount) + ' للدكتور.'));
        if (!diff) tot += line('✓ المجموع = مبلغ الطلب بالظبط.', 'ok', 'data-rvd-match="1"');
        else tot += line('⛔ فيه فرق ' + esc(money(Math.abs(diff))) + ': ' + (diff > 0 ? 'مبلغ الطلب أكبر من مجموع الحالات' : 'مبلغ الطلب أقل من مجموع الحالات') +
          (rv && rv.note ? ' — الاستقبال كتب السبب: «' + esc(rv.note) + '»' : ' — راجع قبل ما تعتمد.'), 'bad', 'data-rvd-match="0"');
        if (rv && rv.removed && rv.removed.length) tot += line('الاستقبال شال ' + rv.removed.length + ' حالة من الحساب قبل الطلب (' + esc(rv.removed.map(function (x) { return x.reference || x.description; }).join('، ')) + ') — بتفضل للدكتور في الصرف الجاي.', 'warn');
        html += box('المجموع', tot, 'data-rvd-total');
        // the doctor's balance (the same «حساب الطبيب» read)
        if (det) {
          var L = obj(det.limit) || {}, bal = L.balance != null ? n2(L.balance) : null, held = n2(det.held), ov = n2(det.overpaid_total), dn = item.doctor_name || it.doctor || 'الدكتور';
          var b = '';
          if (bal != null) {
            b += kv('رصيد الدكتور قبل الصرف ده', num(bal, 'كل أتعاب ' + dn + ' اللي لسه ما اتصرفتلوش لحد دلوقتي ' + money(bal) + (ov ? ' (بعد ما اتخصم منها ' + money(ov) + ' على حالات اتلغت بعد ما اتصرفت)' : '') + '.'), 'data-rvd-before') +
              kv('بعد ما تعتمد', num(bal - amount, 'لو اعتمدت ' + money(amount) + '، رصيد ' + dn + ' هيبقى ' + money(bal - amount) + '.', bal - amount < 0 ? 'is-bad' : ''), 'data-rvd-after');
          }
          b += listBtn('held', 'محجوز (مستني المرضى يدفعوا)', held, det.held_cases, heldSay, 'is-held') + listBtn('over', 'مخصوم (اتصرف على حالة اتلغت)', ov, det.overpaid_cases, overSay, 'is-over');
          html += box('حساب ' + dn, b, 'data-rvd-balance');
        } else html += box('حساب الدكتور', muted('رصيد الدكتور مش ظاهر هنا (' + (r[1].e || 'مش متاح') + ') — دوس «افتح حساب الطبيب».'), 'data-rvd-balance');
        var DP = w.SSMPDDoctorPayout;
        if (DP && DP.open && ws && item.provider_id) html += '<div class="rvd-links"><button type="button" class="btn rvd-link" data-rvd-doctor data-ws="' + esc(ws) + '" data-provider="' + esc(item.provider_id) + '">افتح حساب الطبيب ↗</button><small>بيفتح جنب الشباك ده من غير ما يقفله</small></div>';
        return { html: html };
      });
    });
  }

  /* ---------- «تفاصيل» on a desk payout card (owner 2026-12-11: «عايز هنا لما ادوس تفاصيل يظهر لي تفاصيل الحالات اللي هيتعمل لها صرف،
     عشان اقدر احسب هل فعلا نسبة الدكتور دي سليمة ولا فيها حاجة غلط»). Under the card's «تفاصيل» line (the inbox and «طلبات مستنية
     موافقتك»): every case of the payout — date + time, service (+ reference), the case amount, the doctor's % (= his share ÷ the amount)
     and his share — then the total vs the request. When the case's doctor agreement is in the reception read, its % is compared: a case
     whose % is off by 1 point or more is marked with the usual reasons in one sentence. READ-ONLY: the same reads as desk() above
     (clinic_reception_doctor_payout 'pending_list' + clinic_reception_snapshot); nothing new on the server. ---------- */
  var slots = {};
  function pctOf(fee, base) { return base > 0 ? Math.round(fee / base * 1000) / 10 : null; }
  function pctTxt(p) { return p == null ? '—' : String(p) + '%'; }
  function caseRow(c, s) {
    var inv = s ? by(s.invoices, c.invoice_id) : null, order = inv ? by(s.orders, inv.order_id) : null;
    var ag = order && order.agreement_id ? by(s.agreements, order.agreement_id) : null;
    var svc = (order && order.snapshot && order.snapshot.name) || c.service || c.description || 'حالة';
    var billed = n2(c.amount != null ? c.amount : inv && inv.amount), fee = n2(c.fee), p = pctOf(fee, billed);
    var disc = order ? Number(order.discount || 0) : 0, rate = ag && ag.rate != null && ag.rate !== '' ? Number(ag.rate) : null;
    var off = rate != null && p != null && Math.abs(p - rate) >= 1, note = '';
    if (off) note = '<p class="rvc-note" data-rvc-off>⚠ نسبة الدكتور في عقده ' + esc(pctTxt(rate)) + '، بس نصيبه هنا ' + esc(pctTxt(p)) + ' من مبلغ الحالة. ' +
      (p > rate ? 'ده بيحصل لو الحالة حالة الدكتور نفسه (ليها نسبة أعلى في العقد).' : 'ده بيحصل لو اتخصم قبل النسبة عمولة منصة أو تحويل أو تكلفة مستلزمات.') +
      ' لو مش كده، راجع الحالة قبل ما تعتمد.</p>';
    return '<div class="rvc-row' + (off ? ' is-flag' : '') + '" data-rvc-row data-fee="' + esc(fee) + '">' +
      '<span class="rvc-c rvc-date">' + esc(when(c.created_at) || '—') + '</span>' +
      '<span class="rvc-c rvc-svc"><b>' + esc(svc) + '</b>' + (c.reference ? '<small><bdi dir="ltr">' + esc(c.reference) + '</bdi></small>' : '') + '</span>' +
      '<span class="rvc-c rvc-amt" data-l="المبلغ">' + esc(money(billed)) + (disc ? '<small>بعد خصم ' + esc(disc) + '%</small>' : '') + '</span>' +
      '<span class="rvc-c rvc-pct" data-l="النسبة"><b data-rvc-pct>' + esc(pctTxt(p)) + '</b>' + (rate != null && !off ? '<small>زي العقد</small>' : '') + '</span>' +
      '<span class="rvc-c rvc-fee" data-l="نصيب الدكتور"><b>' + esc(money(fee)) + '</b></span>' + note + '</div>';
  }
  function payoutCases(it) {
    return soft(cached('dpl', function () { return rpc('clinic_reception_doctor_payout', { p_action: 'pending_list', p_payload: {}, p_token: null }); })).then(function (lr) {
      var item = lr.ok && obj(lr.v) ? arr(lr.v.items).filter(function (x) { return x && x.id === it.id; })[0] : null;
      if (!item) return muted(lr.ok ? 'الطلب ده مش في قايمة طلبات صرف الأطباء المعلّقة دلوقتي — يمكن اتقرر.' : 'الحالات مش ظاهرة هنا (' + lr.e + ').');
      var cases = arr(item.invoices), ws = item.workspace_id, days = cases.map(function (c) { return cairoDay(c.created_at); }).filter(Boolean).sort();
      var snapP = ws && days.length ? (function () {
        var from = days[0], to = days[days.length - 1];
        if ((new Date(to) - new Date(from)) / 864e5 > 31) from = addDays(to, -31);
        return cached('rxr|' + ws + '|' + from + '|' + to, function () { return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: from, p_to: to }); });
      })() : Promise.reject(new Error('مفيش حالات'));
      return soft(snapP).then(function (r) {
        var s = r.ok ? obj(r.v) : null, amount = n2(it.amount != null ? it.amount : item.net);
        var sum = n2(cases.reduce(function (t, c) { return t + Number(c.fee || 0); }, 0)), diff = n2(amount - sum);
        var out = '<section class="rvc" data-rvd-payout-cases><h5>الحالات اللي في المبلغ (' + cases.length + ')</h5>';
        if (!cases.length) return out + muted('مفيش حالات في الطلب.') + '</section>';
        out += '<div class="rvc-head" aria-hidden="true"><span>التاريخ</span><span>الحالة</span><span>المبلغ</span><span>النسبة</span><span>نصيب الدكتور</span></div>' +
          cases.map(function (c) { return caseRow(c, s); }).join('') +
          '<div class="rvc-total" data-rvc-total><span>مجموع نصيب الدكتور</span><b>' + esc(money(sum)) + '</b></div>';
        out += !diff ? line('✓ المجموع = مبلغ الطلب (' + esc(money(amount)) + ') بالظبط.', 'ok', 'data-rvd-match="1"')
          : line('⛔ فيه فرق ' + esc(money(Math.abs(diff))) + ': مبلغ الطلب ' + esc(money(amount)) + (diff > 0 ? ' أكبر من' : ' أقل من') + ' مجموع الحالات — راجع قبل ما تعتمد.', 'bad', 'data-rvd-match="0"');
        out += muted('النسبة = نصيب الدكتور ÷ مبلغ الحالة.' + (s ? '' : ' (اسم الخدمة والخصم مش ظاهرين هنا' + (r.e ? ': ' + r.e : '') + ').') + ' ملف المريض والتحصيل بيظهروا لما تدوس «اعتماد» أو «رفض».');
        return out + '</section>';
      });
    });
  }
  /* the slot the inbox puts under an open «تفاصيل» (sync string: the last result, refreshed in the background once a minute) */
  function casesSlot(it) {
    if (!it || it.source !== 'desk_payout' || !it.id) return '';
    var k = String(it.id), sl = slots[k];
    if (!sl || (sl.html != null && Date.now() - sl.at > 60000)) {
      var keep = sl && sl.html; sl = slots[k] = { at: Date.now(), html: keep != null ? keep : null };
      Promise.resolve().then(function () { return payoutCases(it); }).then(null, function (e) { return muted('الحالات مش ظاهرة هنا (' + ((e && e.message) || 'خطأ') + ').'); }).then(function (h) {
        if (slots[k] !== sl) return; sl.html = h; sl.at = Date.now();
        d.querySelectorAll('[data-rvc-for]').forEach(function (el) { if (el.getAttribute('data-rvc-for') === k && el.innerHTML !== h) el.innerHTML = h; });
      });
    }
    return '<div class="rvc-slot" data-rvc-for="' + esc(k) + '">' + (sl.html != null ? sl.html : '<p class="rvd-muted" data-rvc-loading>جاري تحميل الحالات…</p>') + '</div>';
  }

  /* ---------- مستحقات دكتور (accounting payout) ---------- */
  function finPayout(it, ctx) {
    return rpc('clinic_finance_doctor_payout_receipt', { p_id: it.id }).then(function (r) {
      r = obj(r) || {};
      var lines = arr(r.lines), sum = n2(lines.reduce(function (t, l) { return t + Number(l.paid || 0); }, 0)), amount = n2(it.amount != null ? it.amount : r.net), diff = n2(amount - sum);
      var cards = lines.map(function (l) {
        return '<article class="rvd-case" data-rvd-line data-fee="' + esc(l.paid) + '"><header><b><bdi dir="ltr">' + esc(l.reference || '') + '</bdi></b><span>' + esc(l.service || '') + '</span></header><div class="rvd-grid">' +
          (l.fee != null ? kv('أتعاب الحالة كلها', num(l.fee, 'أتعاب الدكتور عن «' + (l.service || '') + '» كلها ' + money(l.fee) + '.')) : '') +
          kv('اللي هيتصرف', num(l.paid, 'الطلب ده بيصرف للدكتور ' + money(l.paid) + ' عن الحالة دي.', 'is-main')) + '</div></article>';
      }).join('');
      var tot = kv('مجموع الحالات', num(sum, 'مجموع اللي هيتصرف عن الـ' + lines.length + ' حالة ' + money(sum) + '.')) + kv('مبلغ الطلب', num(amount, 'الطلب ' + money(amount) + (Number(r.withheld) ? ' بعد استقطاع ' + money(r.withheld) + ' من ' + money(r.gross) : '') + '.'));
      var dGross = n2(Number(r.gross || 0) - sum);
      tot += !diff || !dGross ? line('✓ المجموع = مبلغ الطلب' + (diff && !dGross ? ' (قبل الاستقطاع)' : '') + '.', 'ok', 'data-rvd-match="1"') : line('⛔ فيه فرق ' + esc(money(Math.abs(diff))) + ' بين مجموع الحالات ومبلغ الطلب — راجع قبل ما تعتمد.', 'bad', 'data-rvd-match="0"');
      var head = kv('الدكتور', esc(r.doctor_name || it.doctor || '')) + (r.register_name ? kv('هيتصرف من', esc(r.register_name + (r.method ? ' · ' + (METHOD[r.method] || r.method) : ''))) : '') + (r.created_by_name ? kv('طلبه', esc(r.created_by_name + (r.created_at ? ' · ' + when(r.created_at) : ''))) : '');
      return { html: box('الطلب', head) + box('الحالات (' + lines.length + ')', cards ? '<div class="rvd-cases">' + cards + '</div>' : muted('مفيش حالات.'), 'data-rvd-cases') + box('المجموع', tot, 'data-rvd-total') };
    }, function (e) { return { html: fallback(it) + muted('تفاصيل الصرف مش ظاهرة هنا (' + e.message + ').') }; });
  }

  /* ---------- the accounting snapshot (business / supplier / finance requests) ---------- */
  function finSnap(at) { var day = cairoDay(at) || cairoDay(); return cached('fin|' + day, function () { return rpc('clinic_finance_snapshot', { p_from: day, p_to: day, p_offset: 0 }); }); }
  var BIZ_SAY = { advance: 'سلفة', payroll: 'مرتبات', salary_payment: 'صرف مرتب', employment: 'تعيين' };
  function business(it, ctx) {
    return finSnap(it.at).then(function (s) {
      s = obj(s) || {};
      var br = by(s.business_requests, it.id);
      if (!br) return { html: fallback(it) + muted('تفاصيل الطلب مش في كشف الحسابات دلوقتي.') };
      var p = obj(br.payload) || {}, subj = br.subject, amount = n2(br.amount);
      var contract = arr(s.employment_contracts).filter(function (c) { return c.subject === subj; })[0];
      var bal = arr(s.employee_balances).filter(function (b) { return b.subject === subj; })[0];
      var name = p.employee_name || (bal && bal.name) || (contract && contract.payload && contract.payload.employee_name) || subj;
      var out = kv('الموظف', esc(name) + (subj && subj !== name ? ' <small><bdi dir="ltr">' + esc(subj) + '</bdi></small>' : ''));
      if (contract && contract.amount != null) out += kv('المرتب في العقد', num(contract.amount, 'المرتب المتسجل في عقد ' + name + ' ' + money(contract.amount) + '.'));
      if (bal) {
        out += kv('السلف المفتوحة دلوقتي', num(bal.advance, Number(bal.advance) > 0 ? name + ' عليه سلف لسه ما اتخصمتش ' + money(bal.advance) + '.' : name + ' مش عليه سلف مفتوحة دلوقتي.', Number(bal.advance) > 0 ? 'is-warn' : ''), 'data-rvd-advance');
        if (br.kind === 'advance') out += kv('بعد السلفة دي', num(Number(bal.advance || 0) + amount, 'لو اعتمدت السلفة دي، السلف المفتوحة على ' + name + ' هتبقى ' + money(Number(bal.advance || 0) + amount) + '.'));
        out += kv('مرتب مستحق لسه ما اتصرفش', num(bal.due, 'صافي المرتبات المستحقة لـ' + name + ' ولسه ما اتصرفتش ' + money(bal.due) + '.'));
      } else if (br.kind === 'advance') out += kv('السلف المفتوحة دلوقتي', num(0, name + ' مش عليه سلف مفتوحة دلوقتي.'), 'data-rvd-advance');
      var own = payloadKv(p, ['employee_name']);
      var cash = p.method === 'cash' && p.shift_id ? cashByShiftId(ctx.data, it, p.shift_id, amount, '') : '';
      return { html: box(BIZ_SAY[br.kind] ? 'الموظف — ' + BIZ_SAY[br.kind] : 'الطلب', out, 'data-rvd-employee') + (own ? box('تفاصيل الطلب', own, 'data-rvd-req') : '') + cash };
    }, function (e) { return { html: fallback(it) + muted('تفاصيل الطلب مش ظاهرة هنا (' + e.message + ').') }; });
  }
  var SUP_SAY = { supplier_payment: 'سداد', supplier_refund: 'استرداد من المورد', supplier_return: 'مرتجع للمورد', patient_return: 'مرتجع من مريض', supplier_opening: 'رصيد افتتاحي' };
  /* owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد): its direction and date, and the balance after approval */
  var OPEN_DIR = { payable: 'علينا للمورد', receivable: 'لينا عند المورد' };
  /* paid from outside the safe (mig 20270103303000): who paid, the day, who recorded it, the photo, and anything that looks like the same money */
  function outsideBox(a) {
    if (a.method !== 'outside') return Promise.resolve('');
    return rpc('clinic_finance_supplier_outside', { p_action: 'detail', p: { id: a.id } }).then(function (x) {
      var dd = function (v) { return '<bdi dir="ltr">' + esc(String(v || '').slice(0, 10).split('-').reverse().join('/')) + '</bdi>'; };
      return box('سداد من خارج الخزينة', kv('دفعه', esc(x.payer_name)) + kv('تاريخ الدفع', dd(x.paid_on)) + kv('سجّله', esc(x.by)) + arr(x.debts).map(function (l) { return kv('يسدد ' + esc((l.kind === 'invoice' ? 'فاتورة ' : '') + l.label), num(l.amount, '')); }).join('') + kv('الخزينة', 'لا تتغير') +
        arr(x.twins).map(function (t) { return line('يوجد تسجيل مشابه: ' + esc(t.what) + ' · ' + dd(t.day) + (t.ref ? ' · ' + esc(t.ref) : '') + '. راجعه حتى لا يُحسب المبلغ مرتين.', 'bad'); }).join('') +
        '<button type="button" class="btn btn-ghost btn-sm" data-rvd-proof="' + esc(x.proof) + '">افتح صورة الفاتورة أو الإيصال</button>', 'data-rvd-outside');
    }, function (e) { return box('سداد من خارج الخزينة', muted(e.message)); });
  }
  document.addEventListener('click', function (e) {
    var b = e.target && e.target.closest && e.target.closest('[data-rvd-proof]'); if (!b) return;
    var v = window.open('', '_blank');
    Promise.resolve(window.SSMPDDb.client.storage.from('payment-proofs').createSignedUrl(b.getAttribute('data-rvd-proof'), 120)).then(function (r) { if (r.error) throw r.error; if (v) { v.opener = null; v.location.href = r.data.signedUrl; } else window.location.assign(r.data.signedUrl); }).catch(function () { if (v) v.close(); b.textContent = 'تعذر فتح الصورة. حاول مرة أخرى'; });
  });
  function supplier(it, ctx) {
    return finSnap(it.at).then(function (s) {
      s = obj(s) || {};
      var a = by(s.supplier_actions, it.id);
      if (!a) return { html: fallback(it) + muted('تفاصيل الحركة مش في كشف الحسابات دلوقتي.') };
      var sup = by(s.suppliers, a.supplier_id), amount = n2(a.amount), name = (sup && sup.name) || it.supplier || 'المورد';
      var out = kv('المورد', esc(name)) + kv('النوع', esc(SUP_SAY[a.kind] || a.kind)) + (a.reference ? kv('المرجع / رقم الفاتورة', esc(a.reference)) : '') + (a.method ? kv('الطريقة', esc(METHOD[a.method] || a.method)) : '') +
        (a.quantity != null ? kv('الكمية', esc(String(a.quantity))) : '') + (a.created_at ? kv('التاريخ', esc(when(a.created_at))) : '');
      var op = a.kind === 'supplier_opening' ? (obj(a.payload) || {}) : null;
      if (op) out += kv('الرصيد ده', esc(OPEN_DIR[op.direction] || '—')) + (op.as_of ? kv('لحد تاريخ', esc(op.as_of)) : '') + (op.note ? kv('ملاحظة', esc(op.note)) : '');
      var own = payloadKv(a.payload, ['reference', 'method', 'note']);
      if (sup && sup.balance != null) {
        var bal = n2(sup.balance), after = a.kind === 'supplier_payment' ? bal - amount : a.kind === 'supplier_refund' ? bal + amount : op ? (op.direction === 'receivable' ? bal - amount : bal + amount) : null;
        out += kv('رصيد المورد دلوقتي', num(bal, bal >= 0 ? 'المركز عليه لـ«' + name + '» ' + money(bal) + ' حسب الحسابات.' : '«' + name + '» عليه للمركز ' + money(-bal) + ' حسب الحسابات.'), 'data-rvd-supplier-balance');
        if (after != null) out += kv('بعد ما تعتمد', num(after, 'بعد الحركة دي رصيد «' + name + '» هيبقى ' + money(after) + '.', after < 0 ? 'is-warn' : ''));
      }
      var cash = a.method === 'cash' && a.shift_id ? cashByShiftId(ctx.data, it, a.shift_id, amount, '', a.kind === 'supplier_refund') : '';
      /* what stops the approval is said first, with its numbers; the server checks again anyway */
      var owed = sup && sup.balance != null ? n2(sup.balance) : null, first = '', block = '';
      if (a.kind === 'supplier_payment' && owed != null && owed < amount) {
        block = 'رصيد المورد مش مكفّي: ناقص ' + money(amount - owed) + '.';
        first = box('رصيد المورد مش مكفّي', line('⛔ رصيد «' + esc(name) + '» عندنا ' + esc(money(owed)) + '، والمطلوب ' + esc(money(amount)) + '، ناقص ' + esc(money(amount - owed)) + '.', 'bad') +
          muted('يمكن الفاتورة اتسددت قبل كده، أو فيه فاتورة لسه ما اتسجلتش. راجع كشف حساب المورد.'), 'data-rvd-supplier-short');
      }
      return outsideBox(a).then(function (o) { return { block: block, html: first + o + box('المورد', out, 'data-rvd-supplier') + (own ? box('تفاصيل الفاتورة', own, 'data-rvd-req') : '') + cash }; });
    }, function (e) { return { html: fallback(it) + muted('تفاصيل الحركة مش ظاهرة هنا (' + e.message + ').') }; });
  }
  function finRequest(it, ctx) {
    return finSnap(it.at).then(function (s) {
      s = obj(s) || {};
      var q = by(s.requests, it.id);
      if (!q) return { html: fallback(it) + muted('تفاصيل الطلب مش في كشف الحسابات دلوقتي.') };
      var p = obj(q.payload) || {}, inv = p.invoice_id ? by(s.invoices, p.invoice_id) : null, out = '';
      if (inv) out += kv('الفاتورة', esc((inv.reference || '') + (inv.created_at ? ' · ' + when(inv.created_at) : ''))) + kv('قيمة الفاتورة', num(inv.amount, 'الفاتورة ' + (inv.reference || '') + ' قيمتها ' + money(inv.amount) + '.'));
      out += payloadKv(p) + (q.creator_name ? kv('طلبه', esc(q.creator_name + (q.created_at ? ' · ' + when(q.created_at) : ''))) : '');
      var sh = p.shift_id || q.shift_id, cash = sh ? cashByShiftId(ctx.data, it, sh, it.amount, '', q.kind === 'fund' || q.kind === 'opening') : '';
      return { html: (out ? box('تفاصيل الطلب', out, 'data-rvd-req') : fallback(it)) + cash };
    }, function (e) { return { html: fallback(it) + muted('تفاصيل الطلب مش ظاهرة هنا (' + e.message + ').') }; });
  }
  function shiftLike(it) {
    if (it.group === 'shift') {
      var diff = n2(it.difference);
      return box('الوردية', kv('المعدود', num(it.counted, 'الكاش اللي اتعدّ في الدرج وقت قفل وردية ' + (it.cashier || '') + ' ' + money(it.counted) + '.')) +
        kv('المتوقع', num(it.expected, 'حسب الحسابات المفروض يكون في الدرج ' + money(it.expected) + '.')) +
        kv(diff < 0 ? 'عجز' : diff > 0 ? 'زيادة' : 'الفرق', num(Math.abs(diff), diff ? 'الفرق بين المعدود والمتوقع ' + money(Math.abs(diff)) + (diff < 0 ? ' عجز (الدرج ناقص).' : ' زيادة (الدرج زيادة).') : 'المعدود = المتوقع بالظبط.', diff ? 'is-bad' : '')), 'data-rvd-shift');
    }
    return box('التسليم', kv('المبلغ', num(it.amount, (it.by || 'الموظف') + ' بيسلّم ' + money(it.amount) + ' للخزينة الرئيسية.')) + (it.reference ? kv('المرجع', esc(it.reference)) : ''), 'data-rvd-handover');
  }

  function build(it, ctx) {
    if (it.group === 'shift' || it.group === 'handover') return Promise.resolve({ html: shiftLike(it) });
    switch (it.source) {
      case 'desk_payout': return desk(it, ctx);
      case 'doctor_payout': return finPayout(it, ctx);
      case 'business': return business(it, ctx);
      case 'supplier': return supplier(it, ctx);
      case 'fin_request': return finRequest(it, ctx);
      case 'rx_request': if (it.kind === 'visit_edit') return visitEdit(it).then(function (h) { return { html: h }; }); return rxRequest(it).then(function (h) { return { html: h }; });
      case 'rx_discount': case 'source_fix': case 'supplies_mode': return rxRequest(it).then(function (h) { return { html: h }; });
      default: return Promise.resolve({ html: fallback(it) || muted('مفيش تفاصيل زيادة للطلب ده غير اللي فوق.') });
    }
  }

  /* ---------- the side panel «افتح حساب الطبيب» (the approval window stays open) ---------- */
  function sideDoctor(btn, modal) {
    var DP = w.SSMPDDoctorPayout; if (!DP || !DP.open) return;
    var before = d.querySelectorAll('[data-dp-modal]').length;
    DP.open(btn.getAttribute('data-ws'), btn.getAttribute('data-provider'), '');
    var all = d.querySelectorAll('[data-dp-modal]'); if (all.length <= before) return;
    var o = all[all.length - 1]; o.classList.add('rvd-side'); o.setAttribute('data-rvd-side', '');
    if (modal) modal.classList.add('rvd-split');
    btn.setAttribute('aria-expanded', 'true');
    var mo = new w.MutationObserver(function () {
      if (o.isConnected) return; mo.disconnect(); if (modal) modal.classList.remove('rvd-split'); btn.setAttribute('aria-expanded', 'false'); try { btn.focus(); } catch (_) {}
    });
    mo.observe(d.body, { childList: true });
    if (modal) { var mo2 = new w.MutationObserver(function () { if (!modal.isConnected) { mo2.disconnect(); if (o.isConnected) o.remove(); } }); mo2.observe(d.body, { childList: true }); }
  }

  /* ---------- wiring ---------- */
  function wire(el, modal) {
    el.querySelectorAll('[data-rvd-say]').forEach(function (b) {
      b.onclick = function () {
        var row = b.closest('.rvd-kv') || b.parentNode, nx = row.nextElementSibling;
        if (nx && nx.hasAttribute('data-rvd-said') && nx.__from === b) { nx.remove(); b.setAttribute('aria-expanded', 'false'); return; }
        if (nx && nx.hasAttribute('data-rvd-said')) nx.remove();
        var p = d.createElement('p'); p.className = 'rvd-say'; p.setAttribute('data-rvd-said', ''); p.textContent = b.getAttribute('data-rvd-say'); p.__from = b;
        row.parentNode.insertBefore(p, row.nextSibling); b.setAttribute('aria-expanded', 'true');
      };
    });
    el.querySelectorAll('[data-rvd-list]').forEach(function (b) {
      b.onclick = function () {
        var row = b.closest('.rvd-kv'), kind = b.getAttribute('data-rvd-list'), nx = row.nextElementSibling;
        if (nx && nx.getAttribute('data-rvd-list-box') === kind) { nx.remove(); b.setAttribute('aria-expanded', 'false'); return; }
        var items = []; try { items = JSON.parse(b.getAttribute('data-rvd-items') || '[]'); } catch (_) {}
        var s = d.createElement('section'); s.className = 'rvd-cases-say is-' + kind; s.setAttribute('data-rvd-list-box', kind);
        s.innerHTML = '<header><b>' + esc(row.querySelector('span').textContent) + '</b><button type="button" class="rvd-x" data-rvd-list-x aria-label="قفل الحالات">✕</button></header>' +
          (items.length ? '<ul>' + items.map(function (t) { return '<li>' + esc(t) + '</li>'; }).join('') + '</ul>' : '<p>' + esc(b.getAttribute('data-rvd-empty')) + '</p>');
        row.parentNode.insertBefore(s, row.nextSibling); b.setAttribute('aria-expanded', 'true');
        s.querySelector('[data-rvd-list-x]').onclick = function () { s.remove(); b.setAttribute('aria-expanded', 'false'); b.focus(); };
      };
    });
    el.querySelectorAll('[data-rvd-case-open]').forEach(function (b) {
      b.onclick = function (ev) {
        ev.preventDefault(); ev.stopPropagation(); var CD = w.SSMPDCaseDetails; if (!CD || !CD.open || b.disabled) return; b.disabled = true;
        Promise.resolve(CD.open({ invoice: b.getAttribute('data-case-invoice') || null, no: b.getAttribute('data-case-no') || null, at: b.getAttribute('data-case-at') || null }))
          .then(function () { var all = d.querySelectorAll('.rx-sp-backdrop'), top = all[all.length - 1]; if (top) top.classList.add('rvd-top'); })
          .catch(function (e) { var T = w.SSMPDToast; if (T && T.show) T.show((e && e.message) || 'تعذر فتح التفاصيل', 'error'); }).then(function () { b.disabled = false; });
      };
    });
    var dl = el.querySelector('[data-rvd-doctor]'); if (dl) dl.onclick = function () { sideDoctor(dl, modal); };
  }
  function mount(el, it, ctx) {
    if (!el || !it) return Promise.resolve(null);
    ctx = ctx || {}; var modal = el.closest ? el.closest('.tri-modal') : null;
    el.innerHTML = '<h4>راجع هنا قبل ما تقرر</h4><p class="rvd-muted" data-rvd-loading>جاري تحميل التفاصيل…</p>';
    el.setAttribute('aria-busy', 'true');
    return Promise.resolve().then(function () { return build(it, ctx); }).then(function (r) { return r; }, function (e) { return { html: fallback(it) + muted('التفاصيل مش ظاهرة (' + ((e && e.message) || 'خطأ') + ').') }; })
      .then(function (r) {
        el.removeAttribute('aria-busy');
        el.innerHTML = '<h4>راجع هنا قبل ما تقرر</h4>' + ((r && r.html) || muted('مفيش تفاصيل زيادة للطلب ده غير اللي فوق.'));
        wire(el, modal); if (r && r.block && ctx.onBlock) ctx.onBlock(r.block); return el;
      });
  }
  /* owner 2026-12-12 «زرار تفاصيل ما بيفتحش حاجة»: «تفاصيل» under a request now shows the SAME full details as the «اعتماد / رفض» window
     (services, doctor, amounts, the case and what approving does) — not one generic line. A desk payout keeps its cases slot above.
     Read-only, the same reads as mount(); the last result is kept and refreshed in the background once a minute. */
  var full = {};
  function fullSlot(it, ctx) {
    if (!it) return '';
    if (it.source === 'desk_payout') return casesSlot(it);
    if (it.group === 'shift' || it.group === 'handover') return '';
    var k = String(it.source || '') + ':' + String(it.id || it.key || ''), sl = full[k];
    if (!sl || (sl.html != null && Date.now() - sl.at > 60000)) {
      var keep = sl && sl.html; sl = full[k] = { at: Date.now(), html: keep != null ? keep : null };
      Promise.resolve().then(function () { return build(it, ctx || {}); }).then(function (r) { return (r && r.html) || muted('مفيش تفاصيل زيادة للطلب ده غير اللي فوق.'); }, function (e) { return fallback(it) + muted('التفاصيل مش ظاهرة (' + ((e && e.message) || 'خطأ') + ').'); }).then(function (h) {
        if (full[k] !== sl) return; sl.html = h; sl.at = Date.now();
        d.querySelectorAll('[data-rvf-for]').forEach(function (el) { if (el.getAttribute('data-rvf-for') === k && el.innerHTML !== h) { el.innerHTML = h; el.removeAttribute('aria-busy'); wire(el, el.closest ? el.closest('.tri-modal') : null); } });
      });
    }
    return '<div class="rvd rvf-slot" data-rvf-for="' + esc(k) + '"' + (sl.html != null ? '' : ' aria-busy="true"') + '>' + (sl.html != null ? sl.html : '<p class="rvd-muted" data-rvf-loading>جاري تحميل التفاصيل…</p>') + '</div>';
  }
  w.SSMPDReviewDetails = { mount: mount, casesSlot: casesSlot, fullSlot: fullSlot, _t: { money: money, cashBlock: cashBlock, payloadKv: payloadKv, clear: function () { cache = {}; slots = {}; full = {}; } } };
})(window, document);
