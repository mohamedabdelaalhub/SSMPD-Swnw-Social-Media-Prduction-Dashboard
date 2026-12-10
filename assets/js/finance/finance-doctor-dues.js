/* Doctor dues BY INVOICE: lists EVERY case the doctor treated (payable now / requested / paid / waiting for the patient share / waiting for the insurer / service without a contract),
   the accountant ticks the invoices to pay now (select-all of the payable ones, running total) and the payout request carries exactly those invoices.
   Reads db.financeDoctorDues() and sends db.financePayoutInvoices() (migration 20261109100000, not applied until the owner approves). The server re-validates everything:
   only fully paid invoices, none already in a pending/approved payout, gross = sum of their fees, the existing payable-now cap, tax rules and financial-manager review. */
(function () {
  'use strict';
  var prior = window.SSMPDFinanceControls;
  if (!prior) return;
  var ST = { payable: ['مستحق للصرف الآن', 'paid'], requested: ['طلب صرف معلّق', 'insurance'], paid_out: ['تم صرفه', 'paid'], waiting_patient: ['بانتظار حصة المريض', 'credit'], waiting_insurer: ['بانتظار التأمين', 'insurance'], waiting_both: ['بانتظار المريض والتأمين', 'insurance'] };
  var NC = { none: 'مفيش عقد ساري يغطي الخدمة', starts_later: 'العقد بيبدأ بعد تاريخ التنفيذ', expired: 'العقد انتهى قبل تاريخ التنفيذ', pending: 'العقد لسه قيد الاعتماد' };

  function cents(x) { return Math.round(Number(x || 0) * 100); }
  function part(grossCents, pct) { return Math.floor((grossCents * Math.round(Number(pct || 0) * 100) + 5000) / 10000); }   // half-up, same as the server's round()

  function note(inv, m) {
    var left = Math.max(0, cents(inv.net) - cents(inv.collected)) / 100;
    switch (inv.dues_status) {
      case 'waiting_patient': return Number(inv.patient_open) > 0 ? 'متبقي على المريض ' + m(inv.patient_open) : (Number(inv.collected) > 0 ? 'مدفوعة جزئيًا — متبقي ' + m(left) : 'آجل — لم يُسدَّد شيء');
      case 'waiting_insurer': return 'متبقي على التأمين' + (inv.insurer ? ' (' + inv.insurer + ')' : '') + ' ' + m(inv.insurer_open != null ? inv.insurer_open : left);
      case 'waiting_both': return 'المريض ' + m(inv.patient_open) + ' + التأمين' + (inv.insurer ? ' (' + inv.insurer + ')' : '') + ' ' + m(inv.insurer_open);
      case 'requested': return 'داخلة في طلب صرف ينتظر المراجعة';
      case 'paid_out': return 'اتصرفت أتعابها';
      default: return 'اتسددت بالكامل';
    }
  }

  function open(id, d, h) {
    var db = window.SSMPDDb, e = h.esc, m = h.money, f = h.field, s = h.select;
    var to = d.today || new Date().toISOString().slice(0, 10), from = new Date(Date.parse(to) - 365 * 864e5).toISOString().slice(0, 10), st = null;
    var who = ((d.doctor_contracts || []).filter(function (x) { return x.doctor_key === id; })[0] || {}).doctor_name || id;
    if (!db || typeof db.financeDoctorDues !== 'function' || typeof db.financePayoutInvoices !== 'function') {
      h.modal('صرف مستحقات بالفواتير — ' + who, '<p>الميزة غير متاحة في هذا الإصدار.</p>', function () { return Promise.resolve(); }); return true;
    }
    h.modal('صرف مستحقات بالفواتير — ' + who, '<div data-dues-body><p class="fc-note">جاري تحميل فواتير الدكتور…</p></div>', function (v, k) {
      if (!st) throw new Error('البيانات لسه بتتحمل');
      var ids = [].map.call(document.querySelectorAll('.fc-modal [data-dues-row]:checked'), function (x) { return x.value; });
      if (!ids.length) throw new Error('اختر فاتورة واحدة على الأقل');
      if (String(v.reference == null ? '' : v.reference).trim().length < 2) throw new Error('مرجع السداد لازم يكون حرفين على الأقل (مثلاً رقم الإيصال أو التحويل)');
      var total = ids.reduce(function (sum, i) { return sum + cents(st.fee[i]); }, 0) / 100;
      // «صرف جزء» (owner 2026-12-04): an amount lower than the ticked invoices goes to the partial RPC; the full amount keeps the old path exactly
      if (st.pay) { var bad = st.pay.error(); if (bad) throw new Error(bad); var amt = st.pay.amount();
        if (Math.abs(amt - total) > 0.004) return db.financePayoutPartial(id, ids, amt, Number(v.tax_pct), Number(v.withholding_pct), v.method, v.method === 'cash' ? (v.shift_id || null) : null, v.reference, from, to, k); }
      if (total > Number(st.dues.available_now) + 0.004) throw new Error('المحدد (' + m(total) + ') أكبر من المتاح للصرف حسب رصيد الدكتور (' + m(st.dues.available_now) + ')');
      return db.financePayoutInvoices(id, ids, Number(v.tax_pct), Number(v.withholding_pct), v.method, v.method === 'cash' ? (v.shift_id || null) : null, v.reference, from, to, k);
    });
    // Owner 2026-11-25 («طبقه», mockup docs/ui-references/mockups/doctor-dues-popup-fit.html): this window is wide enough for the whole invoice table, and on phones each invoice is a card.
    var shell = document.querySelector('.fc-modal'); if (shell) shell.classList.add('fc-dues-modal');
    var form = document.querySelector('.fc-modal form'), box = form && form.querySelector('[data-dues-body]');
    // «حساب كل فرع لوحده» (migration 20261210140000): the dues follow the top-bar branch (db.js sends p_branch); picking another branch while
    // this window is open closes it and opens it again for the new branch (nothing ticked is sent).
    var reopen = function () {
      window.removeEventListener('ssmpd:branch-change', reopen);
      if (!shell || !shell.isConnected) return;
      var x = shell.querySelector('.modal-close'); if (x) x.click();
      if (!document.querySelector('.fc-modal')) open(id, d, h);
    };
    window.addEventListener('ssmpd:branch-change', reopen);
    Promise.resolve(db.financeDoctorDues(id, from, to)).then(function (r) {
      if (!box || !box.isConnected) return;
      var invs = r.invoices || [], fee = {}, dues = r.dues || {};
      invs.forEach(function (i) { fee[i.invoice_id] = i.fee; });
      st = { fee: fee, dues: dues };
      var payable = invs.filter(function (i) { return i.selectable; });
      var html = (typeof window.SSMPDDoctorBranchLabel === 'function' ? window.SSMPDDoctorBranchLabel(h, id) : '') + '<div class="fc-st-cards"><div class="fc-st-card ok"><span>مستحق للصرف الآن (' + payable.length + ' فاتورة)</span><strong>' + m(dues.payable_total) + '</strong></div>' +
        '<div class="fc-st-card wait"><span>بانتظار التحصيل</span><strong>' + m(dues.waiting_total) + '</strong></div>' +
        '<div class="fc-st-card"><span>المتاح للصرف حسب الرصيد</span><strong>' + m(dues.available_now) + '</strong></div></div>';
      html += '<p class="fc-note">كل حالات الدكتور موجودة تحت. اختر الفواتير اللي هتصرف أتعابها دلوقتي (المستحقة بس تتحدد). اللي مش مختارة تفضل مستحقة للصرف بعدين، واللي اتصرفت أو داخلة في طلب معلّق مش بتظهر للاختيار تاني.</p>';
      if (payable.length) html += '<label class="fc-check"><input type="checkbox" data-dues-all>تحديد كل المستحق للصرف الآن (' + payable.length + ')</label>';
      html += '<div data-dues-list>' + h.table(['اختيار', 'التاريخ', 'الفاتورة', 'الخدمات', 'الأتعاب', 'الحالة', 'التفاصيل'], invs.map(function (i) {
        var info = ST[i.dues_status] || [i.dues_status, 'credit'], lines = (i.lines || []).map(function (l) { return e(l.service_name || l.service_code); }).join('، ') || '—';
        return [i.selectable ? '<input type="checkbox" data-dues-row value="' + e(i.invoice_id) + '" aria-label="اختيار ' + e(i.reference) + '">' : '—', e(i.date), e(i.reference) + (i.patient_ref ? '<br><small>' + e(i.patient_ref) + '</small>' : ''), lines, m(i.fee),
          '<span class="fc-st-badge ' + e(info[1]) + '">' + e(info[0]) + '</span>', e(note(i, m))];
      }).concat((r.uncovered || []).map(function (u) {
        return ['—', e(u.date), '—', e((u.service_name || u.service_code) + ' (' + u.service_code + ')'), '—', '<span class="fc-st-badge credit">بدون عقد ساري</span>', e(NC[u.reason] || u.reason) + ' — ' + m(u.amount)];
      }))) + '</div>';
      if (!invs.length) html += '<p class="fc-note">مفيش فواتير ليها أتعاب للدكتور في آخر سنة.</p>';
      html += '<div class="fc-st-cards"><div class="fc-st-card ok"><span>إجمالي المحدد</span><strong data-dues-total>0.00</strong></div></div>' +
        f('tax_pct', 'نسبة الضريبة %', 'number', '0', 'required min="0" max="100" step="0.01"') + f('withholding_pct', 'نسبة الاستقطاع %', 'number', '0', 'required min="0" max="100" step="0.01"') +
        '<p class="fc-note" data-dues-sum></p>' + s('method', 'طريقة الصرف', [['bank', 'تحويل بنكي'], ['cash', 'نقدي'], ['instapay', 'إنستا باي']]) +
        s('shift_id', 'الوردية النقدية', (d.active_shifts || []).map(function (x) { return [x.id, x.register_name]; })) + f('reference', 'مرجع السداد أو التحويل', 'text', '', 'required minlength="2" maxlength="120" placeholder="مثلاً رقم الإيصال أو التحويل"') + '<p class="fc-note" data-ref-hint>المرجع حرفين على الأقل — في النقدي بيتملى لوحده «نقدي-التاريخ» وتقدر تغيّره.</p>';
      var partial = typeof db.financePayoutPartial === 'function' && payable.length > 0;
      if (partial) html += '<section class="dd-pay" data-pay aria-label="المبلغ اللي هيتصرف دلوقتي"><h4>المبلغ اللي هيتصرف دلوقتي</h4><div class="dd-pay-grid">' +
        '<div class="dd-pay-amt"><label>المبلغ (ج.م)<input type="number" name="pay_amount" data-pay-amount min="0.01" step="0.01" inputmode="decimal" dir="ltr"></label>' +
        '<span class="dd-pay-chips"><button type="button" class="dd-chip" data-pay-all>كل المحدد <b data-pay-all-v>0.00</b></button><button type="button" class="dd-chip" data-pay-cash hidden>كل النقدية الموجودة <b data-pay-cash-v>0.00</b></button></span></div>' +
        '<div class="dd-pay-side"><div><span>إجمالي الفواتير المحددة</span><b data-pay-sel>0.00</b></div><div data-pay-cash-row hidden><span data-pay-cash-label>النقدية الموجودة في الخزنة</span><b data-pay-cash-amt>—</b></div>' +
        '<div><span>أقصى مبلغ ينفع يتصرف</span><b data-pay-max>0.00</b></div><div class="dd-pay-left"><span>الباقي للدكتور بعد الصرف (يفضل مستحق)</span><b data-pay-left>0.00</b></div></div></div>' +
        '<p class="fc-note">المبلغ بيبدأ بإجمالي المحدد، وتقدر تكتب أقل. مينفعش يزيد عن المحدد ولا عن المتاح حسب الرصيد، ولو نقدي مينفعش الصافي يزيد عن النقدية الموجودة في الخزنة. الباقي بيفضل في «كشف الحساب» مستحق للصرف بعدين، والطلب بيروح للمدير المالي يعتمده زي النهارده.</p>' +
        '<p class="dd-pay-err" role="alert" data-pay-err hidden></p></section>';
      box.innerHTML = html;
      // label every cell so the phone layout can stack each invoice as a card (visual only)
      var COLS = ['pick', 'date', 'ref', 'svc', 'num', 'st', 'det'];
      [].forEach.call(box.querySelectorAll('[data-dues-list] tbody tr'), function (tr) { [].forEach.call(tr.children, function (td, i) { if (COLS[i]) td.classList.add('dd-' + COLS[i]); }); });
      var fm = box.closest('form'), all = box.querySelector('[data-dues-all]');
      function rows() { return [].slice.call(box.querySelectorAll('[data-dues-row]')); }
      function recalc() {
        var total = rows().filter(function (x) { return x.checked; }).reduce(function (sum, x) { return sum + cents(fee[x.value]); }, 0);
        box.querySelector('[data-dues-total]').textContent = m(total / 100);
        var tp = fm.elements.tax_pct.value, wp = fm.elements.withholding_pct.value, t = part(total, tp), w = part(total, wp);
        box.querySelector('[data-dues-sum]').textContent = 'الإجمالي ' + m(total / 100) + ' — ضريبة ' + m(t / 100) + ' — استقطاع ' + m(w / 100) + ' — الصافي للدكتور ' + m((total - t - w) / 100) + (total / 100 > Number(dues.available_now) + 0.004 ? ' — أكبر من المتاح للصرف (' + m(dues.available_now) + ')' : '');
        if (all) all.checked = rows().length > 0 && rows().every(function (x) { return x.checked; });
        if (st.pay) st.pay.paint(total);
      }
      /* «صرف جزء من مستحقات الطبيب» (mockup docs/ui-references/mockups/doctor-partial-payout.html, owner «نفّذ الصرف الجزئي للدكاترة»):
         the amount starts at the ticked total (and follows it until typed); allowed ≤ ticked, ≤ available by balance and, cash, its NET ≤ the
         cash of the chosen shift (db.financePayoutCash). The rest stays due. The server re-checks everything (clinic_finance_doctor_payout_partial). */
      if (partial) st.pay = (function () {
        var sec = box.querySelector('[data-pay]'), inp = sec.querySelector('[data-pay-amount]'), touched = false, cash = null, cashErr = '', seq = 0, sel = 0;
        var submit = fm.querySelector('.fc-actions [type=submit]'), q = function (k) { return sec.querySelector('[data-pay-' + k + ']'); };
        function isCash() { return fm.elements.method.value === 'cash'; }
        function net(g) { return g - part(g, fm.elements.tax_pct.value) - part(g, fm.elements.withholding_pct.value); }
        function cashMax() { if (!cash) return 0; var av = cents(cash.available), pct = Number(fm.elements.tax_pct.value || 0) + Number(fm.elements.withholding_pct.value || 0);
          if (pct >= 100) return sel; var g = Math.floor(av * 100 / (100 - pct)) + 2; while (g > 0 && net(g) > av) g--; return g; }
        function max() { var x = Math.min(sel, cents(dues.available_now)); return isCash() ? Math.min(x, cashMax()) : x; }
        function amount() { var v = String(inp.value == null ? '' : inp.value).trim(); return v === '' ? 0 : Math.round(Number(v) * 100); }
        function error() { var a = amount(); if (!sel) return ''; if (!(a > 0) || isNaN(a)) return 'اكتب المبلغ اللي هيتصرف دلوقتي';
          if (a > sel) return 'المبلغ أكبر من مجموع الفواتير المحددة (' + m(sel / 100) + ')';
          if (a > cents(dues.available_now)) return 'المبلغ أكبر من المتاح للصرف حسب رصيد الدكتور (' + m(dues.available_now) + ')';
          if (isCash()) { if (cashErr) return cashErr; if (!cash) return fm.elements.shift_id.value ? 'جاري تحميل النقدية الموجودة في الخزنة…' : 'اختر الوردية النقدية';
            if (net(a) > cents(cash.available)) return 'المبلغ أكبر من النقدية الموجودة في ' + cash.register_name + ' (' + m(cash.available) + ')'; }
          return ''; }
        function paint(totalCents) { if (totalCents != null) sel = totalCents; if (!touched) inp.value = (sel / 100).toFixed(2);
          var a = amount(), err = error(), mx = max();
          q('all-v').textContent = m(sel / 100); q('sel').textContent = m(sel / 100); q('max').textContent = m(mx / 100); q('left').textContent = m(Math.max(0, sel - (a > 0 ? a : 0)) / 100);
          var cr = q('cash-row'), cb = q('cash'); cr.hidden = !isCash(); cb.hidden = !(isCash() && cash);
          if (isCash()) { q('cash-label').textContent = 'النقدية الموجودة في ' + (cash ? cash.register_name : 'الخزنة'); q('cash-amt').textContent = cash ? m(cash.available) : (cashErr ? '—' : '…'); if (cash) q('cash-v').textContent = m(Math.min(sel, cashMax()) / 100); }
          var e2 = q('err'); e2.textContent = err; e2.hidden = !err; inp.classList.toggle('bad', !!err); inp.setAttribute('aria-invalid', err ? 'true' : 'false');
          if (submit) { submit.textContent = sel && a > 0 ? 'اطلب صرف ' + m(a / 100) : 'حفظ'; submit.disabled = !!(sel && err); }
          var sum = box.querySelector('[data-dues-sum]'); if (sum && sel && a > 0 && a !== sel) { var t2 = part(a, fm.elements.tax_pct.value), w2 = part(a, fm.elements.withholding_pct.value);
            sum.textContent = 'المصروف دلوقتي ' + m(a / 100) + ' — ضريبة ' + m(t2 / 100) + ' — استقطاع ' + m(w2 / 100) + ' — الصافي للدكتور ' + m((a - t2 - w2) / 100) + ' — الباقي مستحق ' + m((sel - a) / 100); } }
        function loadCash() { cash = null; cashErr = ''; var sh = fm.elements.shift_id.value, my = ++seq; paint();
          if (!isCash() || !sh || typeof db.financePayoutCash !== 'function') return;
          Promise.resolve(db.financePayoutCash(sh)).then(function (r) { if (my !== seq) return; cash = r || null; paint(); }, function (e2) { if (my !== seq) return; cashErr = 'تعذر قراءة النقدية الموجودة في الخزنة' + (e2 && e2.message ? ' — ' + e2.message : ''); paint(); }); }
        inp.addEventListener('input', function () { touched = true; paint(); });
        q('all').addEventListener('click', function () { touched = false; paint(); });
        q('cash').addEventListener('click', function () { touched = true; inp.value = (Math.min(sel, max()) / 100).toFixed(2); paint(); });
        fm.elements.shift_id.addEventListener('change', loadCash);
        return { paint: paint, amount: function () { return amount() / 100; }, error: error, loadCash: loadCash };
      })();
      if (all) all.onchange = function () { rows().forEach(function (x) { x.checked = all.checked; }); recalc(); };
      box.addEventListener('change', function (ev) { if (ev.target && ev.target.hasAttribute && ev.target.hasAttribute('data-dues-row')) recalc(); });
      fm.elements.tax_pct.addEventListener('input', recalc); fm.elements.withholding_pct.addEventListener('input', recalc);
      function sync() { var cash = fm.elements.method.value === 'cash'; fm.elements.shift_id.disabled = !cash; fm.elements.shift_id.required = cash; fm.elements.shift_id.closest('label').hidden = !cash; if (window.SSMPDPayoutRef) window.SSMPDPayoutRef.cash(fm); if (st.pay) st.pay.loadCash(); }
      fm.elements.method.onchange = sync; sync(); recalc();
    }).catch(function () {
      if (box && box.isConnected) box.innerHTML = '<p>تعذر تحميل فواتير الدكتور. الميزة تحتاج تطبيق تحديث قاعدة البيانات أولًا.</p>';
    });
    return true;
  }

  /* «إيصال صرف أتعاب طبيب» on the official paper (CLAUDE.md rule 7, docs/ui-references/PRINT-DOCUMENTS.md; mockup doctor-partial-payout.html):
     every approved payout; a partial one also shows the selected total and what stays due. Data: db.financePayoutReceipt (read-only). */
  var METHOD = { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستا باي' };
  function receiptHtml(r) {
    var P = window.SSMPDPrint, e = P.esc, mo = P.money, lines = r.lines || [], pt = r.partial || null, net = Number(r.net != null ? r.net : Number(r.gross) - Number(r.withheld || 0));
    var rows = lines.map(function (l, n) { return '<tr><td>' + (n + 1) + '</td><td class="ltr">' + e(l.reference) + '</td><td class="n">' + e(l.service || '—') + '</td><td>' + mo(l.fee != null ? l.fee : l.paid) + '</td><td>' + mo(l.paid) + '</td></tr>'; });
    var left = pt && Number(pt.remaining) > 0 ? Number(pt.remaining) : 0;
    var body = P.title('إيصال صرف أتعاب طبيب', 'رقم الصرف', r.reference) +
      P.meta([['الطبيب', r.doctor_name], ['القسم', r.department || '—'], ['التاريخ', P.stamp(r.reviewed_at || r.created_at), 1], ['طلبه', r.created_by_name || '—'], ['اعتمده', r.reviewed_by_name || '—'], [r.method === 'cash' ? 'الخزينة' : 'طريقة الصرف', r.method === 'cash' ? (r.register_name || 'نقدي') : (METHOD[r.method] || r.method)]]) +
      P.table(['م', 'الفاتورة', 'الخدمة', 'الأتعاب', 'المصروف'], rows, '<tr class="tot"><td colspan="3">' + (pt ? 'إجمالي الفواتير المحددة ' + mo(pt.selected_total) : 'الإجمالي') + '</td><td></td><td>' + mo(r.gross) + '</td></tr>') +
      '<div class="sum"><div class="box"><h4>الصرف</h4>' + P.kv('المبلغ المصروف (' + (METHOD[r.method] || r.method) + ')', mo(net) + ' ج.م', 'big') + P.kv('المبلغ بالحروف', e(P.words(net))) +
      (Number(r.withheld) > 0 ? P.kv('الإجمالي قبل الاستقطاع', mo(r.gross) + ' ج.م') + P.kv('الضريبة والاستقطاع', mo(r.withheld) + ' ج.م') : '') +
      (pt ? P.kv('الباقي للدكتور (مستحق)', '<span style="color:#D0402A;font-weight:700">' + mo(left) + ' ج.م</span>') : '') + '</div>' +
      '<div class="box"><h4>إقرار</h4><p>استلمت أنا ' + e(r.doctor_name || '') + ' مبلغ ' + mo(net) + ' ج.م ' + (left > 0 ? 'جزء من أتعابي عن الحالات الموضحة، والباقي ' + mo(left) + ' ج.م يفضل مستحق لي في كشف الحساب.' : 'قيمة أتعابي عن الحالات الموضحة.') + '</p></div></div>' +
      P.sig([['توقيع الطبيب (المستلم)', 'الاسم والتوقيع'], ['توقيع المحاسب', r.created_by_name || ''], ['ختم المركز', '']]) +
      '<div class="note">الأسعار بالجنيه المصري.' + (pt ? ' صرف جزئي — الباقي في كشف حساب الطبيب.' : '') + '</div>';
    return P.documentHtml('إيصال صرف ' + (r.reference || ''), lines.length > 12 ? P.flow(body) : P.page(body));
  }
  function say(msg) { if (window.SSMPDToast && window.SSMPDToast.show) window.SSMPDToast.show(msg); else window.alert(msg); }
  function printReceipt(id) {
    var P = window.SSMPDPrint, db = window.SSMPDDb, win;
    if (!P || !db || typeof db.financePayoutReceipt !== 'function') { say('الإيصال غير متاح في هذا الإصدار'); return true; }
    try { win = P.blank(); } catch (e) { say(e.message); return true; }
    Promise.resolve(db.financePayoutReceipt(id)).then(function (r) { P.open(receiptHtml(r || {}), win); })
      .catch(function (e) { try { win.close(); } catch (_) {} say('تعذر تجهيز الإيصال' + (e && e.message ? ' — ' + e.message : '')); });
    return true;
  }

  function act(action, id, d, h) {
    if (action === 'doctor-payout-receipt') return printReceipt(id);
    if (action === 'doctor-dues') return open(id, d, h);
    return prior.act(action, id, d, h);
  }
  window.SSMPDDoctorDues = { part: part, receiptHtml: receiptHtml };
  window.SSMPDFinanceControls = { panel: prior.panel, act: act, due: prior.due };
})();
