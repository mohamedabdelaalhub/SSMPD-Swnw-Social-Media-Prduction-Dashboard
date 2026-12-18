/* «طلب سداد مورد» بالفواتير + «شيكات تحت الصرف» — step (B). Owner 2026-12-16 «موافق على مرحلة (ب) بالشيكات تحت الصرف»
   (mockups docs/ui-references/mockups/supplier-cycle-screens-*.png §4, supplier-cycle-payment-voucher.png).
   Server: public.clinic_finance_supplier_pay (20261216420000) — context / request / link_old / cheques / cheque_clear / cheque_bounce;
   the request is approved from the usual review (maker ≠ checker) through clinic_finance_supplier_command('review').
   - «طلب سداد مورد» (the existing suppliers button, and the new «طلب سداد مورد بالفواتير»): pick the supplier, tick the invoice(s),
     the amount from each (partial allowed, capped at what is left), the method; «شيك» asks for number / drawn-on account / due date /
     payee. Under it: «سداد قديم غير مربوط» with «اربط بالفواتير» (once).
   - «شيكات تحت الصرف»: open cheques by due date (due today/overdue highlighted) with «اتصرف من البنك» (from the due date) and «ارتد»
     (financial manager only — the button is not shown to others).
   - A supplier_payment request sent from any older form without invoices opens this window instead (the server refuses it now).
   Every window has ✕ (Esc and the backdrop also close). */
(function (w, d) {
  'use strict';
  var prior = w.SSMPDFinanceControls;
  if (!prior || prior.__supplierPay) return;
  var METHOD = { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستاباي', cheque: 'شيك' };
  var data = {};
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0, { fixed: true }) : (Number(n) || 0).toFixed(2); }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s.length === 3 ? s[2] + '/' + s[1] + '/' + s[0] : esc(v); }
  function ltr(v) { return '<span class="ltr" dir="ltr">' + esc(v == null || v === '' ? '—' : v) + '</span>'; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function cairoToday() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_supplier_pay', { p_action: action, p: p || {} })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null;
    });
  }
  function css() {
    if (w.SSMPDSupplierInvoices && w.SSMPDSupplierInvoices._css) w.SSMPDSupplierInvoices._css();
    if (d.getElementById('spay-css')) return;
    var s = d.createElement('style'); s.id = 'spay-css';
    s.textContent = '.spay-pick{border:1px solid #D5DEEE;border-radius:12px;padding:10px;display:grid;grid-template-columns:auto minmax(0,1fr) 150px;gap:10px;align-items:center}' +
      '.spay-pick.on{border-color:#0F369D;box-shadow:0 0 0 2px rgba(15,54,157,.12)}.spay-pick input[type=checkbox]{width:22px;height:22px;accent-color:#0F369D}.spay-pick small{color:#5b6b82}' +
      '.spay-chq{border:1px dashed #0F369D;border-radius:12px;padding:10px;display:grid;gap:8px;background:#F7F9FE}.spay-g2{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}' +
      '.spay-g2 label,.spay-f label{display:grid;gap:2px;font-size:13px;color:#5b6b82;min-width:0}.spay-g2 input,.spay-g2 select,.spay-f input,.spay-f select{width:100%;color:#16212E}' +
      '.spay-err{color:#D0402A;font-size:13px}.spay-f{display:grid;gap:8px}.spay-due td{background:#FFF3E0}.spay-old{border:1px solid #D5DEEE;border-radius:12px;padding:10px;display:flex;gap:8px;align-items:center;flex-wrap:wrap}' +
      '@media(max-width:700px){.spay-pick{grid-template-columns:auto minmax(0,1fr)}.spay-pick .amt{grid-column:1/-1}.spay-g2{grid-template-columns:1fr}}';
    d.head.appendChild(s);
  }
  var W = null;
  function close() { if (W) W.remove(); W = null; d.removeEventListener('keydown', onKey); }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function win(title) {
    css(); close();
    W = d.createElement('div'); W.className = 'sinv-back spay-back';
    W.innerHTML = '<div class="sinv" role="dialog" aria-modal="true"><header><h3>' + title + '</h3><button type="button" class="x" data-spay-close aria-label="قفل">✕</button></header><div data-spay-body><p class="empty">جاري التحميل…</p></div></div>';
    d.body.appendChild(W);
    var back = W;
    back.addEventListener('click', function (e) { if (e.target === back && W === back) close(); });
    back.querySelector('[data-spay-close]').onclick = close;
    d.addEventListener('keydown', onKey);
    return back.querySelector('[data-spay-body]');
  }
  function fail(el, e) { el.innerHTML = '<p class="spay-err" role="alert">' + esc(e && e.message || 'حصل خطأ') + '</p>'; }

  /* ---------- payment request by invoice ---------- */
  function openPay(pre) {
    pre = pre || {};
    var body = win('طلب سداد مورد'), sup = pre.supplier_id || '';
    function load() {
      rpc('context', { supplier_id: sup || null }).then(function (c) { render(c); }).catch(function (e) { fail(body, e); });
    }
    function render(c) {
      var shifts = (data.active_shifts || []);
      body.innerHTML = '<div class="spay-f"><label>المورد<select data-sup><option value="">اختار المورد</option>' + (c.suppliers || []).map(function (s) {
          return '<option value="' + esc(s.id) + '"' + (s.id === sup ? ' selected' : '') + '>' + esc(s.name) + ' — الباقي ' + money(s.balance) + '</option>'; }).join('') + '</select></label></div>' +
        (sup ? '<b>اختار الفواتير اللي هتسددها</b>' + ((c.invoices || []).length ? (c.invoices || []).map(function (i) {
          return '<label class="spay-pick" data-pick="' + esc(i.id) + '"><input type="checkbox" data-chk><span><b>' + ltr(i.reference) + '</b> · ' + ltr(day(i.invoice_date)) +
            '<br><small>الباقي عليها ' + money(i.open) + (Number(i.reserved) > 0 ? ' (منها ' + money(i.reserved) + ' في طلبات مستنية الاعتماد اتشالت)' : '') + '</small></span>' +
            '<input class="amt" data-amt inputmode="decimal" disabled aria-label="المبلغ من الفاتورة دي" data-max="' + esc(i.open) + '" value=""></label>'; }).join('')
          : '<p class="empty">مفيش فواتير عليها باقي للمورد ده</p>') +
        '<div class="spay-f"><label>طريقة الدفع<select data-method><option value="bank">تحويل بنكي</option><option value="cash">نقدي</option><option value="instapay">إنستاباي</option><option value="cheque">شيك</option></select></label>' +
        '<label data-shift-row hidden>الوردية النقدية<select data-shift>' + shifts.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.register_name || x.name || x.id) + '</option>'; }).join('') + '</select></label>' +
        '<div class="spay-chq" data-chq hidden><b>بيانات الشيك <small style="color:#5b6b82;font-weight:400">(كلها إجبارية)</small></b><div class="spay-g2">' +
          '<label>رقم الشيك<input data-cno inputmode="numeric" autocomplete="off"></label><label>مسحوب على حساب<input data-cbank placeholder="مثال: البنك الأهلي — الحساب الجاري"></label>' +
          '<label>تاريخ الاستحقاق<input type="date" data-cdue value="' + cairoToday() + '"></label><label>اسم المستفيد<input data-cpayee></label></div>' +
          '<small style="color:#8a4b00">الشيك بيفضل «تحت الصرف» لحد ما يتعلّم «اتصرف من البنك» في ميعاده.</small></div>' +
        '<label data-ref-row>رقم العملية / المرجع<input data-ref autocomplete="off"></label><label>ملاحظة / السبب<input data-note></label></div>' +
        '<div class="sinv-sum"><span>عدد الفواتير <b data-n>0</b></span><span>إجمالي الطلب <b data-total>0.00</b></span></div>' +
        '<p class="spay-err" data-err role="alert"></p>' +
        '<div class="sinv-actions"><button type="button" class="btn ghost" data-spay-cancel>إلغاء</button><button type="button" class="btn btn-primary" data-send>ابعت للاعتماد</button></div>' +
        '<div class="sinv-note">المدير المالي (حد غير اللي طلب) بيعتمد من «مراجعة». بعد الاعتماد يطلع «إذن صرف لمورد» بأرقام الفواتير.</div>' +
        oldPart(c) : '');
      var sel = body.querySelector('[data-sup]');
      sel.onchange = function () { sup = sel.value; load(); };
      if (!sup) return;
      var method = body.querySelector('[data-method]');
      if (pre.method && METHOD[pre.method]) method.value = pre.method;
      if (pre.reference) body.querySelector('[data-ref]').value = pre.reference;
      if (pre.note) body.querySelector('[data-note]').value = pre.note;
      body.querySelector('[data-cpayee]').value = ((c.suppliers || []).filter(function (s) { return s.id === sup; })[0] || {}).name || '';
      function sync() {
        var m = method.value;
        body.querySelector('[data-shift-row]').hidden = m !== 'cash';
        body.querySelector('[data-chq]').hidden = m !== 'cheque';
        var n = 0, t = 0;
        body.querySelectorAll('[data-pick]').forEach(function (p) {
          var on = p.querySelector('[data-chk]').checked, a = p.querySelector('[data-amt]');
          p.classList.toggle('on', on); a.disabled = !on;
          if (on) { n++; t += Number(a.value) || 0; }
        });
        body.querySelector('[data-n]').textContent = n; body.querySelector('[data-total]').textContent = money(t);
      }
      body.querySelectorAll('[data-pick]').forEach(function (p) {
        var chk = p.querySelector('[data-chk]'), a = p.querySelector('[data-amt]');
        chk.onchange = function () { if (chk.checked && !a.value) a.value = Number(a.getAttribute('data-max')).toFixed(2); sync(); };
        a.oninput = sync;
      });
      method.onchange = sync; sync();
      body.querySelector('[data-spay-cancel]').onclick = close;
      body.querySelector('[data-send]').onclick = function () {
        var err = body.querySelector('[data-err]'), inv = [], bad = '', m = method.value;
        body.querySelectorAll('[data-pick]').forEach(function (p) {
          if (!p.querySelector('[data-chk]').checked) return;
          var a = Number(p.querySelector('[data-amt]').value), max = Number(p.querySelector('[data-amt]').getAttribute('data-max'));
          if (!(a > 0) || Math.round(a * 100) !== a * 100) bad = 'راجع المبلغ من كل فاتورة';
          else if (a > max + 1e-9) bad = 'المبلغ أكبر من الباقي على الفاتورة (' + money(max) + ')';
          inv.push({ id: p.getAttribute('data-pick'), amount: a });
        });
        if (!inv.length) bad = 'اختار فاتورة واحدة على الأقل';
        var p = { supplier_id: sup, method: m, reference: body.querySelector('[data-ref]').value.trim(), note: body.querySelector('[data-note]').value.trim(), invoices: inv, token: uuid() };
        if (!bad && p.note.length < 3) bad = 'اكتب ملاحظة / سبب (3 حروف على الأقل)';
        if (m === 'cash') p.shift_id = body.querySelector('[data-shift]').value || null;
        if (m === 'cheque') {
          p.cheque = { no: body.querySelector('[data-cno]').value.trim(), bank: body.querySelector('[data-cbank]').value.trim(), due_date: body.querySelector('[data-cdue]').value, payee: body.querySelector('[data-cpayee]').value.trim() };
          if (!bad && (p.cheque.no.length < 2 || p.cheque.bank.length < 2 || !p.cheque.due_date || p.cheque.payee.length < 2)) bad = 'اكتب رقم الشيك والحساب المسحوب عليه وتاريخ الاستحقاق واسم المستفيد';
        } else if (!bad && p.reference.length < 2) bad = 'اكتب رقم العملية / المرجع';
        if (bad) { err.textContent = bad; return; }
        err.textContent = ''; this.disabled = true; var btn = this;
        rpc('request', p).then(function (r) {
          body.innerHTML = '<p class="empty" role="status">اتبعت للاعتماد — ' + money(r.amount) + ' على ' + inv.length + ' فاتورة.</p><div class="sinv-actions"><button type="button" class="btn btn-primary" data-spay-done>تمام</button></div>';
          body.querySelector('[data-spay-done]').onclick = close;
          if (w.SSMPDFinanceCash && w.SSMPDFinanceCash.refresh) try { w.SSMPDFinanceCash.refresh(); } catch (x) { /* ignore */ }
        }).catch(function (e) { btn.disabled = false; err.textContent = e.message; });
      };
      body.querySelectorAll('[data-link]').forEach(function (b) { b.onclick = function () { openLink(sup, JSON.parse(b.getAttribute('data-link')), c); }; });
    }
    load();
  }
  function oldPart(c) {
    if (!(c.unlinked || []).length) return '';
    return '<b>سداد قديم غير مربوط</b>' + c.unlinked.map(function (u) {
      return '<div class="spay-old"><span style="flex:1;min-width:0">' + ltr(day(u.at)) + ' · ' + esc(u.label) + '</span><b>' + money(u.amount) + '</b>' +
        (c.can_create ? '<button type="button" class="btn ghost sm" data-link="' + esc(JSON.stringify({ kind: u.kind, id: u.id, amount: u.amount, label: u.label })) + '">اربط بالفواتير</button>' : '') + '</div>';
    }).join('');
  }
  function openLink(sup, u, c) {
    var body = win('ربط سداد قديم بالفواتير');
    body.innerHTML = '<p>' + esc(u.label) + ' — <b>' + money(u.amount) + '</b>. الربط مرة واحدة بس، ومفيش فلوس بتتحرك.</p>' +
      (c.invoices || []).map(function (i) {
        return '<label class="spay-pick" data-pick="' + esc(i.id) + '"><input type="checkbox" data-chk><span><b>' + ltr(i.reference) + '</b> · ' + ltr(day(i.invoice_date)) + '<br><small>الباقي عليها ' + money(i.open) +
          '</small></span><input class="amt" data-amt inputmode="decimal" disabled data-max="' + esc(i.open) + '" aria-label="المبلغ من الفاتورة دي"></label>'; }).join('') +
      '<p class="spay-err" data-err role="alert"></p><div class="sinv-actions"><button type="button" class="btn ghost" data-back>رجوع</button><button type="button" class="btn btn-primary" data-save>اربط</button></div>';
    var left = Number(u.amount);
    body.querySelectorAll('[data-pick]').forEach(function (p) {
      var chk = p.querySelector('[data-chk]'), a = p.querySelector('[data-amt]');
      chk.onchange = function () { a.disabled = !chk.checked; p.classList.toggle('on', chk.checked);
        if (chk.checked && !a.value) { var used = 0; body.querySelectorAll('[data-pick]').forEach(function (q) { if (q !== p && q.querySelector('[data-chk]').checked) used += Number(q.querySelector('[data-amt]').value) || 0; });
          a.value = Math.max(0, Math.min(Number(a.getAttribute('data-max')), left - used)).toFixed(2); } };
    });
    body.querySelector('[data-back]').onclick = function () { openPay({ supplier_id: sup }); };
    body.querySelector('[data-save]').onclick = function () {
      var inv = [], t = 0, err = body.querySelector('[data-err]');
      body.querySelectorAll('[data-pick]').forEach(function (p) { if (p.querySelector('[data-chk]').checked) { var a = Number(p.querySelector('[data-amt]').value); t += a; inv.push({ id: p.getAttribute('data-pick'), amount: a }); } });
      if (!inv.length) { err.textContent = 'اختار فاتورة واحدة على الأقل'; return; }
      if (t > left + 1e-9) { err.textContent = 'المربوط أكبر من مبلغ السداد'; return; }
      rpc('link_old', { supplier_id: sup, kind: u.kind, id: u.id, invoices: inv }).then(function () { openPay({ supplier_id: sup }); }).catch(function (e) { err.textContent = e.message; });
    };
  }

  /* ---------- cheques under clearance ---------- */
  function openCheques() {
    var body = win('شيكات تحت الصرف');
    rpc('cheques', {}).then(function (r) {
      var list = r.cheques || [];
      if (!list.length) { body.innerHTML = '<p class="empty">مفيش شيكات</p>'; return; }
      var st = { open: 'تحت الصرف', cleared: 'اتصرف', bounced: 'ارتد' };
      body.innerHTML = '<div class="sinv-scroll"><table><thead><tr><th>الاستحقاق</th><th>رقم الشيك</th><th>المورد</th><th>المبلغ</th><th>الحالة</th><th>إجراء</th></tr></thead><tbody>' +
        list.map(function (c) {
          var live = c.status === 'open' && c.request_status === 'approved', dueNow = live && c.due;
          return '<tr' + (dueNow ? ' class="spay-due"' : '') + '><td>' + ltr(day(c.due_date)) + (dueNow ? ' <span class="sinv-badge p">مستحق</span>' : '') + '</td><td>' + ltr(c.no) +
            '<br><small>' + esc(c.bank) + '</small></td><td class="r">' + esc(c.supplier) + '</td><td>' + money(c.amount) + '</td><td>' +
            (c.status === 'open' && c.request_status === 'pending' ? 'مستني اعتماد السداد' : esc(st[c.status] || c.status)) + '</td><td>' +
            (dueNow && r.can_create ? '<button type="button" class="btn ghost sm" data-clear="' + esc(c.id) + '">اتصرف من البنك</button> ' : '') +
            (dueNow && r.can_review ? '<button type="button" class="btn ghost sm" data-bounce="' + esc(c.id) + '">ارتد</button>' : '') +
            (live && !c.due ? '<small>ميعاده ما جاش</small>' : '') + '</td></tr>';
        }).join('') + '</tbody></table></div><p class="spay-err" data-err role="alert"></p>';
      function act(kind, id) {
        var note = w.prompt(kind === 'cheque_clear' ? 'ملاحظة الصرف (مثال: ظهر في كشف البنك يوم …)' : 'سبب الارتداد', '');
        if (note == null) return;
        rpc(kind, { id: id, note: note }).then(openCheques).catch(function (e) { body.querySelector('[data-err]').textContent = e.message; });
      }
      body.querySelectorAll('[data-clear]').forEach(function (b) { b.onclick = function () { act('cheque_clear', b.getAttribute('data-clear')); }; });
      body.querySelectorAll('[data-bounce]').forEach(function (b) { b.onclick = function () { act('cheque_bounce', b.getAttribute('data-bounce')); }; });
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- hooks ---------- */
  function panel(tab, dd, h) {
    var html = prior.panel(tab, dd, h);
    if (tab !== 'suppliers') return html;
    data = dd || {};
    return '<div class="fc-actions" data-spay-entry>' + (dd && dd.can_create ? h.btn('supplier-pay', '', 'طلب سداد مورد بالفواتير') : '') + h.btn('supplier-cheques', '', 'شيكات تحت الصرف') + '</div>' + html;
  }
  function act(action, id, dd, h) {
    if (dd) data = dd;
    if (action === 'supplier-pay' || (action === 'open-disbursement' && id === 'supplier_payment')) { openPay(); return true; }
    if (action === 'supplier-cheques') { openCheques(); return true; }
    return prior.act(action, id, dd, h);
  }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel, act: act, __supplierPay: true });
  // an older form that still sends a supplier payment without invoices → this window, prefilled
  var db = w.SSMPDDb;
  if (db && db.financeSupplierCommand && !db.__supplierPay) {
    var orig = db.financeSupplierCommand;
    db.financeSupplierCommand = function (action, payload, token) {
      if (action === 'request' && payload && payload.kind === 'supplier_payment' && !payload.invoices) {
        openPay({ supplier_id: payload.supplier_id, method: payload.method, reference: payload.reference, note: payload.note });
        return Promise.reject(new Error('كمّل الطلب من نافذة «طلب سداد مورد» — لازم تختار الفواتير'));
      }
      return orig.apply(this, arguments);
    };
    db.__supplierPay = true;
  }
  w.SSMPDSupplierPay = { openPay: openPay, openCheques: openCheques, close: close };
})(window, document);
