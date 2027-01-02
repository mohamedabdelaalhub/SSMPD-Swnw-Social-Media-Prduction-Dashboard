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
   - Once the supplier is chosen the screen says what the server knows (context: balance, held, unlinked, requests — 20261224380000): the
     balance does not cover the open invoices (and the old payments no invoice knows), an invoice that an old payment of the same amount
     probably covers, an invoice already asked for (waiting / refused and why). «ابعت للاعتماد» is off, with the reason, when the server
     would refuse for the balance. Before that migration the keys are missing: the screen shows what it has.
   Every window has ✕ (Esc and the backdrop also close). */
(function (w, d) {
  'use strict';
  var prior = w.SSMPDFinanceControls;
  if (!prior || prior.__supplierPay) return;
  var METHOD = { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستاباي', cheque: 'شيك', outside: 'خارج الخزينة' };
  var data = {};
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0, { fixed: true }) : (Number(n) || 0).toFixed(2); }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s.length === 3 ? s[2] + '/' + s[1] + '/' + s[0] : esc(v); }
  // the Cairo day of a moment (day() is for plain dates)
  function dayOf(v) { var t = v ? new Date(v) : null; return t && !isNaN(t) ? t.toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }) : day(v); }
  function cents(n) { return Math.round((Number(n) || 0) * 100); }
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
      '.spay-back [hidden]{display:none!important}.spay-seg{display:flex;gap:6px;align-items:center;flex-wrap:wrap}.spay-seg button{border:1px solid #C9D4EA;background:#fff;color:#0F369D;border-radius:999px;padding:6px 14px;cursor:pointer;font:inherit}' +
      '.spay-seg button[aria-pressed=true]{background:#0F369D;color:#fff;border-color:#0F369D}.spay-hint{color:#8a4b00;display:block}.spay-tiles{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin:8px 0}' +
      '.spay-tiles>div{border:1px solid #D5DEEE;border-radius:12px;padding:8px 10px;display:grid;gap:2px;min-width:0}.spay-tiles small{color:#5b6b82}.spay-tiles b{font-size:17px;color:#16212E}.spay-tiles b.red{color:#D0402A}' +
      '.spay-ok{color:var(--c-positive);font-weight:700}.spay-due-amt{color:#D0402A;font-weight:700}.spay-wht{border:1px solid #D5DEEE;border-radius:12px;padding:10px;display:grid;gap:8px}.spay-chk{display:flex;gap:8px;align-items:center;font-weight:700}' +
      '.spay-chk input{width:20px;height:20px;accent-color:#0F369D}.spay-wht small[data-wht-cheque]{color:#8a4b00}' +
      '.spay-alert{margin:10px 0;border:1px solid #D0402A;border-inline-start-width:5px;background:#FDECEA;border-radius:12px;padding:10px;display:grid;gap:6px;color:#16212E;min-width:0}.spay-alert>b{color:#D0402A;font-size:16px}' +
      '.spay-alert ul{margin:0;padding:0;list-style:none;display:grid;gap:4px}.spay-alert li{overflow-wrap:anywhere}.spay-how{border:0;background:none;color:#0F369D;text-decoration:underline;font:inherit;cursor:pointer;min-height:44px;padding:0;justify-self:start}' +
      '.spay-flags{display:grid;gap:8px;margin:8px 0}.spay-flag{border:1px solid #D5DEEE;border-radius:12px;padding:10px;min-width:0}.spay-pick>span,.spay-flag{overflow-wrap:anywhere}' +
      '.spay-note{display:block;margin-top:4px;font-size:13px;color:#8a4b00}.spay-note.red{color:#D0402A}.spay-note .btn{display:block;margin-top:6px;min-height:44px}' +
      '@media(max-width:700px){.spay-tiles{grid-template-columns:1fr}.spay-pick{grid-template-columns:auto minmax(0,1fr)}.spay-pick .amt{grid-column:1/-1}.spay-g2{grid-template-columns:1fr}}';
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

  /* ---------- what the server already knows about this supplier ---------- */
  // null when the balance is not known. free = what a new request may take (balance − what waiting requests hold): the same sum the server refuses on
  function standing(c, me) {
    if (me.balance == null) return null;
    var held = c.held != null ? Number(c.held) || 0 : (c.invoices || []).reduce(function (t, i) { return t + (Number(i.reserved) || 0); }, 0);
    var open = c.open_total != null ? Number(c.open_total) || 0 : (c.invoices || []).reduce(function (t, i) { return t + (Number(i.open) || 0); }, 0);
    var bal = Number(me.balance) || 0;
    return { bal: bal, held: held, open: open, free: (cents(bal) - cents(held)) / 100 };
  }
  // an old payment of exactly what is left on an invoice. One invoice only → probably its payment; several → only «same amount»
  function guesses(c) {
    var out = {};
    (c.unlinked || []).forEach(function (u) {
      if (/^رصيد افتتاحي/.test(u.label || '')) return;
      var hits = (c.invoices || []).filter(function (i) { return cents(i.open) > 0 && cents(i.open) === cents(u.amount); });
      hits.forEach(function (i) { if (!out[i.id] || (hits.length === 1 && !out[i.id].one)) out[i.id] = { u: u, one: hits.length === 1 }; });
    });
    return out;
  }
  // an opening balance, a device or a maintenance invoice carries words, not only a number
  function refText(i) { return i.kind && i.kind !== 'invoice' ? esc(i.reference) : ltr(i.reference); }
  function linkBtn(c, u, invoice) {
    return c.can_create ? '<button type="button" class="btn ghost sm" data-link="' + esc(JSON.stringify({ kind: u.kind, id: u.id, amount: u.amount, label: u.label, invoice: invoice })) + '">اربط بالفواتير</button>' : '';
  }
  function reqNotes(c, id) {
    return (c.requests || []).filter(function (q) { return q.invoice_id === id; }).map(function (q) {
      return q.status === 'pending' ? '<span class="spay-note" data-req="pending">فيه طلب مستني الاعتماد: ' + money(q.amount) + '، من يوم ' + ltr(dayOf(q.at)) + '</span>'
        : '<span class="spay-note red" data-req="rejected">اتطلب سدادها يوم ' + ltr(dayOf(q.at)) + ' واترفض' + (q.reason ? ': ' + esc(q.reason) : '') + '</span>'; }).join('');
  }
  function lineNotes(c, i, g) {
    return (g ? '<span class="spay-note red" data-guess="' + (g.one ? 'one' : 'many') + '">' + (g.one ? 'غالبًا اتسددت يوم ' + ltr(dayOf(g.u.at)) + ' — الدفعة مش مربوطة بالفاتورة' : 'فيه دفعة بنفس المبلغ يوم ' + ltr(dayOf(g.u.at)) + ' مش مربوطة بفاتورة') +
      linkBtn(c, g.u, i.id) + '</span>' : '') + reqNotes(c, i.id);
  }
  // invoices wholly held by waiting requests: they are not in c.invoices, so nobody would know why
  function heldLines(c) {
    var seen = {};
    return (c.requests || []).filter(function (q) {
      if (q.status !== 'pending' || seen[q.invoice_id] || (c.invoices || []).some(function (i) { return i.id === q.invoice_id; })) return false;
      return (seen[q.invoice_id] = true);
    }).map(function (q) { return '<div class="spay-flag" data-held="' + esc(q.invoice_id) + '"><b>' + refText(q) + '</b>' + reqNotes(c, q.invoice_id) + '</div>'; }).join('');
  }
  function alertPart(c, st) {
    if (!st || cents(st.open) <= 0 || cents(st.open) <= cents(st.free)) return '';
    var un = (c.unlinked || []).slice().sort(function (a, b) { return String(b.at).localeCompare(String(a.at)); });
    var head = cents(st.bal) <= 0 ? 'المورد ده مالوش حاجة عندنا دلوقتي' : cents(st.free) <= 0 ? 'رصيد المورد كله محجوز لطلبات مستنية الاعتماد' : 'المتاح من رصيد المورد ' + money(st.free) + ' بس';
    return '<section class="spay-alert" data-paid-alert role="alert"><b>' + head + '</b><span>رصيده عندنا ' + money(st.bal) + (cents(st.held) > 0 ? ' (محجوز منه ' + money(st.held) + ')' : '') + '، والفواتير المفتوحة ' + money(st.open) + '</span>' +
      (un.length ? '<span>' + (un.length === 1 ? 'فيه دفعة قديمة مش مربوطة بفاتورة:' : 'فيه ' + un.length + ' دفعات قديمة مش مربوطة بفواتير:') + '</span><ul>' + un.slice(0, 3).map(function (u) {
        return '<li data-paid-old>' + ltr(dayOf(u.at)) + ' · <b>' + money(u.amount) + '</b> · ' + (u.method ? (METHOD[u.method] || esc(u.method)) + ' · ' : '') + esc(u.label) + '</li>'; }).join('') + '</ul>' +
        (un.length > 3 ? '<span>والباقي تحت في «سداد قديم غير مربوط».</span>' : '') : '') +
      (w.SSMPDDashboardHelp ? '<button type="button" class="spay-how" data-spay-how>إزاي؟</button>' : '') + '</section>';
  }

  // what a new request may take from each debt (mig 20270103302000): an old payment nobody linked is counted on the oldest first. Linking an old payment still reads the whole of it
  function payable(c) {
    if (!(c.invoices || []).some(function (i) { return i.can_pay != null; })) return c;
    return Object.assign({}, c, { invoices: c.invoices.map(function (i) { return i.can_pay == null ? i : Object.assign({}, i, { open: i.can_pay }); }).filter(function (i) { return Number(i.open) > 0; }) });
  }

  /* ---------- payment request by invoice ---------- */
  function openPay(pre) {
    pre = pre || {};
    var body = win('طلب سداد مورد'), sup = pre.supplier_id || '', keep = null;
    function load() {
      rpc('context', { supplier_id: sup || null }).then(function (c) { render(c); if (keep) { putBack(body, keep); keep = null; } }).catch(function (e) { fail(body, e); });
    }
    function render(c) {
      var all = c; c = payable(c);   // all = every invoice nobody closed: the red notices about an old payment read these
      var shifts = (data.active_shifts || []), me = (c.suppliers || []).filter(function (s) { return s.id === sup; })[0] || {};
      var st = sup ? standing(c, me) : null, g = guesses(all), heldRows = heldLines(all);
      var flags = (all.invoices || []).map(function (i) { var n = lineNotes(c, i, g[i.id]); return n ? '<div class="spay-flag" data-flag="' + esc(i.id) + '"><b>' + refText(i) + '</b> · الباقي عليها ' + money(i.open) + n + '</div>' : ''; }).join('') + heldRows;
      body.innerHTML = '<div class="spay-f"><label>المورد<select data-sup><option value="">اختار المورد</option>' + (c.suppliers || []).map(function (s) {
          return '<option value="' + esc(s.id) + '"' + (s.id === sup ? ' selected' : '') + '>' + esc(s.name) + ' — الباقي ' + money(s.balance) + '</option>'; }).join('') + '</select></label></div>' +
        (sup ? alertPart(all, st && all !== c ? Object.assign({}, st, { open: (all.invoices || []).reduce(function (t, i) { return t + (Number(i.open) || 0); }, 0) }) : st) + '<div class="spay-seg" role="group" aria-label="طريقة السداد"><b>طريقة السداد</b><button type="button" data-mode="amount" aria-pressed="true">مبلغ واحد على الحساب</button>' +
          '<button type="button" data-mode="pick" aria-pressed="false">أختار فواتير بنفسي</button></div>' +
        '<div data-part-amount>' + (flags ? '<div class="spay-flags" data-flags>' + flags + '</div>' : '') + '<div class="spay-f"><label>المبلغ المدفوع<input data-pay-amt inputmode="decimal" autocomplete="off" placeholder="0.00"></label></div>' +
          '<small class="spay-hint">الرقم ده لازم يطابق كشف حساب المورد. لو المبلغ أكبر من الباقي كله، الطلب مش هيتسجل.</small>' +
          ((c.unlinked || []).length ? '<p class="spay-err" data-unlinked-warn>فيه سداد قديم غير مربوط بالفواتير — اربطه الأول من «اربط بالفواتير» تحت، عشان الباقي هنا يطابق كشف الحساب.</p>' : '') +
          '<div class="spay-tiles"><div><small>الباقي للمورد قبل السداد</small><b data-t-before>' + money(c.open_total) + '</b></div><div><small>المدفوع</small><b data-t-paid>0.00</b></div>' +
          '<div><small>الباقي بعد السداد</small><b data-t-after>' + money(c.open_total) + '</b></div></div>' +
          '<div class="sinv-scroll" data-preview><p class="empty">اكتب المبلغ وهيتوزّع على الأقدم الأول (الرصيد الافتتاحي ثم الفواتير بالتاريخ).</p></div></div>' +
        '<div data-part-pick hidden><b>اختار الفواتير اللي هتسددها</b>' + ((c.invoices || []).length ? (c.invoices || []).map(function (i) {
          return '<label class="spay-pick" data-pick="' + esc(i.id) + '"><input type="checkbox" data-chk><span><b>' + refText(i) + '</b> · ' + ltr(day(i.invoice_date)) +
            '<br><small>الباقي عليها ' + money(i.open) + (Number(i.reserved) > 0 ? ' (منها ' + money(i.reserved) + ' في طلبات مستنية الاعتماد اتشالت)' : '') + '</small>' + lineNotes(c, i, g[i.id]) + '</span>' +
            '<input class="amt" data-amt inputmode="decimal" disabled aria-label="المبلغ من الفاتورة دي" data-max="' + esc(i.open) + '" value=""></label>'; }).join('')
          : '<p class="empty">مفيش فواتير عليها باقي للمورد ده</p>') + heldRows + '</div>' +
        '<div class="spay-f"><label>طريقة الدفع<select data-method><option value="bank">تحويل بنكي</option><option value="cash">نقدي</option><option value="instapay">إنستاباي</option><option value="cheque">شيك</option></select></label>' +
        '<label data-shift-row hidden>الوردية النقدية<select data-shift>' + shifts.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.register_name || x.name || x.id) + '</option>'; }).join('') + '</select></label>' +
        '<div class="spay-chq" data-chq hidden><b>بيانات الشيك <small style="color:#5b6b82;font-weight:400">(كلها إجبارية)</small></b><div class="spay-g2">' +
          '<label>رقم الشيك<input data-cno inputmode="numeric" autocomplete="off"></label><label>مسحوب على حساب<input data-cbank placeholder="مثال: البنك الأهلي — الحساب الجاري"></label>' +
          '<label>تاريخ الاستحقاق<input type="date" data-cdue value="' + cairoToday() + '"></label><label>اسم المستفيد<input data-cpayee></label></div>' +
          '<small style="color:#8a4b00">الشيك بيفضل «تحت الصرف» لحد ما يتعلّم «اتصرف من البنك» في ميعاده.</small></div>' +
        '<label data-ref-row>رقم العملية / المرجع<input data-ref autocomplete="off"></label><label>ملاحظة / السبب<input data-note></label></div>' +
        '<div class="spay-wht"><label class="spay-chk"><input type="checkbox" data-wht> اخصم ضريبة من المنبع (المورد له فاتورة ضريبية)</label>' +
          '<small data-wht-cheque hidden>الخصم من المنبع مع الشيك مش متاح لسه — اختار تحويل بنكي أو نقدي أو إنستاباي.</small>' +
          '<div data-wbox hidden><div class="spay-seg" role="group" aria-label="نوع التعامل"><b>نوع التعامل</b><button type="button" data-wkind="supplies" aria-pressed="true">توريدات <span dir="ltr">1%</span></button>' +
            '<button type="button" data-wkind="services" aria-pressed="false">خدمات <span dir="ltr">3%</span></button></div><div class="spay-g2">' +
            '<label>المبلغ اللي بيتحسب عليه الخصم (قيمة الفواتير من غير ضريبة القيمة المضافة)<input data-wbase inputmode="decimal" autocomplete="off"></label>' +
            '<label>رقم التسجيل الضريبي للمورد<input data-wtax inputmode="numeric" autocomplete="off" placeholder="000-000-000" dir="ltr" value="' + esc(me.tax_no || '') + '"></label></div>' +
            '<div class="spay-tiles"><div><small>المسدد للفواتير</small><b data-w-paid>0.00</b></div><div><small>الخصم من المنبع <span dir="ltr"><span data-w-rate>1</span>%</span></small><b data-w-amt>0.00</b></div>' +
            '<div><small>اللي هيخرج من الخزينة أو البنك</small><b data-w-net>0.00</b></div></div></div></div>' +
        '<div class="sinv-sum"><span>عدد الفواتير <b data-n>0</b></span><span>إجمالي الطلب <b data-total>0.00</b></span></div>' +
        '<p class="spay-err" data-err id="spay-err" role="alert"></p>' +
        '<div class="sinv-actions"><button type="button" class="btn ghost" data-spay-cancel>إلغاء</button><button type="button" class="btn btn-primary" data-send aria-describedby="spay-err">ابعت للاعتماد</button></div>' +
        '<div class="sinv-note">المدير المالي (حد غير اللي طلب) بيعتمد من «مراجعة». بعد الاعتماد يطلع «إذن صرف لمورد» بأرقام الفواتير، ولو فيه خصم من المنبع يطلع «إشعار الخصم» برقمه.</div>' +
        noticesPart(c.notices) + oldPart(c) : '');
      var sel = body.querySelector('[data-sup]');
      plusSupplier(sel, function (s) { keep = typed(body); sup = s.id; load(); });
      sel.onchange = function () { sup = sel.value; load(); };
      if (!sup) return;
      var method = body.querySelector('[data-method]'), mode = 'amount', alloc = null, kind = 'supplies', baseTouched = false, seq = 0, timer = null, busy = false, blocked = false;
      var amtIn = body.querySelector('[data-pay-amt]'), whtChk = body.querySelector('[data-wht]'), baseIn = body.querySelector('[data-wbase]');
      if (pre.method && METHOD[pre.method]) method.value = pre.method;
      if (pre.reference) body.querySelector('[data-ref]').value = pre.reference;
      if (pre.note) body.querySelector('[data-note]').value = pre.note;
      body.querySelector('[data-cpayee]').value = me.name || '';
      function picked() {
        var n = 0, t = 0;
        body.querySelectorAll('[data-pick]').forEach(function (p) { if (p.querySelector('[data-chk]').checked) { n++; t += Number(p.querySelector('[data-amt]').value) || 0; } });
        return { n: n, t: Math.round(t * 100) / 100 };
      }
      // why the server would refuse for the balance, whatever else is filled ('' = it would not)
      function refusal() {
        if (!st) return '';
        if (cents(st.open) <= 0) return 'مش هينفع يتبعت: ' + (heldRows ? 'الفواتير كلها في طلبات مستنية الاعتماد.' : 'مفيش فواتير مفتوحة للمورد ده.');
        if (cents(st.free) <= 0) return 'مش هينفع يتبعت: ' + (cents(st.bal) <= 0 ? 'المورد ده مالوش حاجة عندنا دلوقتي.' : 'رصيد المورد كله محجوز لطلبات مستنية الاعتماد.');
        var t = total();
        if (mode === 'amount' && cents(t) > cents(st.open)) return 'المبلغ (' + money(t) + ') أكبر من الباقي كله للمورد (' + money(st.open) + ') — الطلب مش هيتسجل.';
        return cents(t) > cents(st.free) ? 'مش هينفع يتبعت: المتاح من رصيد المورد ' + money(st.free) + ' بس.' : '';
      }
      function gate() {
        var why = refusal(), err = body.querySelector('[data-err]');
        if (why) err.textContent = why; else if (blocked) err.textContent = '';
        blocked = !!why; body.querySelector('[data-send]').disabled = busy || blocked;
      }
      function total() { return mode === 'amount' ? (Number(amtIn.value) || 0) : picked().t; }
      function whtCalc() {
        var paid = total(), rate = kind === 'services' ? 3 : 1, base = baseTouched ? Number(baseIn.value) || 0 : paid;
        var amt = Math.round(Math.round(base * 100) * rate / 100) / 100;
        return { paid: paid, rate: rate, base: base, amount: amt, net: Math.round((paid - amt) * 100) / 100 };
      }
      function preview() {
        var box = body.querySelector('[data-preview]'), a = alloc;
        if (!a || !(Number(a.amount) > 0)) { box.innerHTML = '<p class="empty">اكتب المبلغ وهيتوزّع على الأقدم الأول (الرصيد الافتتاحي ثم الفواتير بالتاريخ).</p>'; return; }
        box.innerHTML = '<table><thead><tr><th>الفاتورة</th><th>الباقي عليها</th><th>هيتسدد منها</th><th>الباقي بعد السداد</th></tr></thead><tbody>' + (a.lines || []).map(function (l) {
          var after = Number(l.after);
          return '<tr data-line="' + esc(l.id) + '"><td class="r">' + refText(l) + '<br><small>' + ltr(day(l.day)) + '</small></td><td>' + money(l.open) + '</td><td><b>' + money(l.take) +
            '</b></td><td>' + (after <= 0 ? '<span class="spay-ok">مسددة بالكامل</span>' : '<span class="spay-due-amt">' + money(after) + '</span>') + '</td></tr>'; }).join('') + '</tbody></table>' +
          (a.over ? '<p class="spay-err" role="alert">المبلغ (' + money(a.amount) + ') أكبر من الباقي كله للمورد (' + money(a.open_total) + ') — الطلب مش هيتسجل.</p>' : '');
      }
      function ask() {
        var v = Number(amtIn.value), mine = ++seq;
        if (!(v > 0)) { alloc = null; preview(); return; }
        rpc('allocate', { supplier_id: sup, amount: v }).then(function (a) { if (mine !== seq) return; alloc = a; preview(); sync(); }).catch(function (e) { if (mine === seq) body.querySelector('[data-preview]').innerHTML = '<p class="spay-err">' + esc(e.message) + '</p>'; });
      }
      function sync() {
        var m = method.value;
        body.querySelector('[data-shift-row]').hidden = m !== 'cash';
        body.querySelector('[data-chq]').hidden = m !== 'cheque';
        body.querySelectorAll('[data-mode]').forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-mode') === mode)); });
        body.querySelector('[data-part-amount]').hidden = mode !== 'amount';
        body.querySelector('[data-part-pick]').hidden = mode !== 'pick';
        body.querySelectorAll('[data-pick]').forEach(function (p) {
          var on = p.querySelector('[data-chk]').checked, a = p.querySelector('[data-amt]');
          p.classList.toggle('on', on); a.disabled = !on;
        });
        var pk = picked(), t = total(), before = Number(alloc ? alloc.open_total : c.open_total) || 0;
        body.querySelector('[data-t-paid]').textContent = money(t);
        var af = body.querySelector('[data-t-after]'); af.textContent = money(before - t); af.classList.toggle('red', before - t < 0);
        body.querySelector('[data-n]').textContent = mode === 'amount' ? (alloc && Number(alloc.amount) === t ? (alloc.lines || []).length : 0) : pk.n;
        body.querySelector('[data-total]').textContent = money(t);
        var chq = m === 'cheque';
        body.querySelector('[data-wht-cheque]').hidden = !chq; whtChk.disabled = chq; if (chq) whtChk.checked = false;
        body.querySelector('[data-wbox]').hidden = !whtChk.checked;
        body.querySelectorAll('[data-wkind]').forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-wkind') === kind)); });
        var w8 = whtCalc();
        if (!baseTouched) baseIn.value = t ? t.toFixed(2) : '';
        body.querySelector('[data-w-paid]').textContent = money(w8.paid); body.querySelector('[data-w-rate]').textContent = w8.rate;
        body.querySelector('[data-w-amt]').textContent = money(w8.amount); body.querySelector('[data-w-net]').textContent = money(w8.net);
        gate();
      }
      body.querySelectorAll('[data-mode]').forEach(function (b) { b.onclick = function () { mode = b.getAttribute('data-mode'); sync(); }; });
      body.querySelectorAll('[data-wkind]').forEach(function (b) { b.onclick = function () { kind = b.getAttribute('data-wkind'); sync(); }; });
      amtIn.oninput = function () { sync(); clearTimeout(timer); timer = setTimeout(ask, 250); };
      baseIn.oninput = function () { baseTouched = baseIn.value.trim() !== ''; sync(); };
      whtChk.onchange = sync;
      body.querySelectorAll('[data-pick]').forEach(function (p) {
        var chk = p.querySelector('[data-chk]'), a = p.querySelector('[data-amt]');
        chk.onchange = function () { if (chk.checked && !a.value) a.value = Number(a.getAttribute('data-max')).toFixed(2); sync(); };
        a.oninput = sync;
      });
      method.onchange = sync; sync();
      body.querySelector('[data-spay-cancel]').onclick = close;
      body.querySelector('[data-send]').onclick = function () {
        var err = body.querySelector('[data-err]'), inv = [], bad = '', m = method.value;
        var p = { supplier_id: sup, method: m, reference: body.querySelector('[data-ref]').value.trim(), note: body.querySelector('[data-note]').value.trim(), token: uuid() };
        if (mode === 'amount') {
          var a = Number(amtIn.value), open = Number(alloc ? alloc.open_total : c.open_total) || 0;
          if (!(a > 0) || Math.round(a * 100) !== a * 100) bad = 'اكتب المبلغ المدفوع (لحد قرشين)';
          else if (a > open + 1e-9) bad = 'المبلغ (' + money(a) + ') أكبر من الباقي كله للمورد (' + money(open) + ') — الطلب مش هيتسجل.';
          p.mode = 'amount'; p.amount = a;
        } else {
          body.querySelectorAll('[data-pick]').forEach(function (q) {
            if (!q.querySelector('[data-chk]').checked) return;
            var v = Number(q.querySelector('[data-amt]').value), max = Number(q.querySelector('[data-amt]').getAttribute('data-max'));
            if (!(v > 0) || Math.round(v * 100) !== v * 100) bad = 'راجع المبلغ من كل فاتورة';
            else if (v > max + 1e-9) bad = 'المبلغ أكبر من الباقي على الفاتورة (' + money(max) + ')';
            inv.push({ id: q.getAttribute('data-pick'), amount: v });
          });
          if (!inv.length) bad = 'اختار فاتورة واحدة على الأقل';
          p.invoices = inv;
        }
        if (!bad && p.note.length < 3) bad = 'اكتب ملاحظة / سبب (3 حروف على الأقل)';
        if (m === 'cash') p.shift_id = body.querySelector('[data-shift]').value || null;
        if (m === 'cheque') {
          p.cheque = { no: body.querySelector('[data-cno]').value.trim(), bank: body.querySelector('[data-cbank]').value.trim(), due_date: body.querySelector('[data-cdue]').value, payee: body.querySelector('[data-cpayee]').value.trim() };
          if (!bad && (p.cheque.no.length < 2 || p.cheque.bank.length < 2 || !p.cheque.due_date || p.cheque.payee.length < 2)) bad = 'اكتب رقم الشيك والحساب المسحوب عليه وتاريخ الاستحقاق واسم المستفيد';
        } else if (!bad && p.reference.length < 2) bad = 'اكتب رقم العملية / المرجع';
        if (whtChk.checked && !whtChk.disabled) {
          var wc = whtCalc(), tax = body.querySelector('[data-wtax]').value.replace(/[^0-9]/g, '');
          if (!bad && (!(wc.base > 0) || Math.round(wc.base * 100) !== wc.base * 100 || wc.base > wc.paid + 1e-9)) bad = 'المبلغ اللي بيتحسب عليه الخصم لازم يكون أكبر من صفر ومش أكبر من المدفوع';
          if (!bad && tax.length !== 9) bad = 'اكتب رقم التسجيل الضريبي للمورد (9 أرقام)';
          p.wht = { kind: kind, base: wc.base, tax_no: tax };
        }
        if (bad) { err.textContent = bad; return; }
        err.textContent = ''; busy = true; this.disabled = true;
        rpc('request', p).then(function (r) {
          var n = mode === 'amount' ? ((r.invoices || []).length || (alloc && alloc.lines || []).length) : inv.length;
          body.innerHTML = '<p class="empty" role="status">اتبعت للاعتماد — ' + money(r.amount) + ' على ' + n + (mode === 'amount' ? ' بند (الأقدم الأول)' : ' فاتورة') + '.</p>' +
            (Number(r.wht) > 0 ? '<div class="spay-tiles"><div><small>المسدد للفواتير</small><b>' + money(r.amount) + '</b></div><div><small>الخصم من المنبع</small><b>' + money(r.wht) + '</b></div>' +
              '<div><small>اللي هيخرج من الخزينة أو البنك</small><b>' + money(r.net) + '</b></div></div><p class="sinv-note">«اطبع إشعار الخصم» بيظهر هنا وفي كشف حساب المورد أول ما السداد يتعتمد (الرقم بيطلع وقت الاعتماد).</p>' : '') +
            '<div class="sinv-actions"><button type="button" class="btn btn-primary" data-spay-done>تمام</button></div>';
          body.querySelector('[data-spay-done]').onclick = close;
          if (w.SSMPDFinanceCash && w.SSMPDFinanceCash.refresh) try { w.SSMPDFinanceCash.refresh(); } catch (x) { /* ignore */ }
        }).catch(function (e) { busy = false; gate(); err.textContent = e.message; });
      };
      var how = body.querySelector('[data-spay-how]');
      if (how) how.onclick = function () { w.SSMPDDashboardHelp.open('supplier-pay-by-invoice'); };
      bindNotices(body);
      body.querySelectorAll('[data-link]').forEach(function (b) { b.onclick = function () { openLink(sup, JSON.parse(b.getAttribute('data-link')), c); }; });
    }
    load();
  }
  /* ---------- withholding notices (printed by the lazily loaded finance-wht-notice.js) ---------- */
  function noticesPart(list) {
    if (!(list || []).length) return '';
    return '<b>إشعارات الخصم من المنبع</b>' + list.map(function (n) {
      return '<div class="spay-old"><span style="flex:1;min-width:0">' + ltr(n.notice_no) + ' · ' + ltr(day(n.issued_at)) + ' · ' + esc(n.rate) + '%</span><b>' + money(n.amount) + '</b>' +
        '<button type="button" class="btn ghost sm" data-notice="' + esc(n.id) + '">اطبع إشعار الخصم</button></div>';
    }).join('');
  }
  function lazyNotice() {
    if (w.SSMPDWhtNotice) return Promise.resolve();
    if (w.SSMPDLazy) return w.SSMPDLazy.script(['assets/js/finance/finance-wht-notice.js?v=h-4b5330327469']);
    return new Promise(function (ok, no) { var t = d.createElement('script'); t.src = 'assets/js/finance/finance-wht-notice.js'; t.onload = ok; t.onerror = function () { no(new Error('تعذر تحميل الإشعار — حدّث الصفحة')); }; d.head.appendChild(t); });
  }
  function printNotice(id) {
    var win;
    try { win = w.SSMPDPrint.blank(); } catch (e) { alert(e.message); return Promise.resolve(false); }
    return lazyNotice().then(function () { return w.SSMPDWhtNotice.print(rpc, id, win); }).catch(function (e) {
      try { win.document.body.innerHTML = '<p dir="rtl" style="font-family:Tahoma;padding:24px">' + esc(e.message) + '</p>'; } catch (x) { /* closed */ }
      return false;
    });
  }
  function bindNotices(el) { el.querySelectorAll('[data-notice]').forEach(function (b) { b.onclick = function () { printNotice(b.getAttribute('data-notice')); }; }); }
  // the supplier statement (finance-supplier-invoices.js) shows the issued notices for re-printing
  function notices(el, supplierId) {
    if (!el || !supplierId) return Promise.resolve();
    return rpc('notices', { supplier_id: supplierId }).then(function (r) { el.innerHTML = noticesPart(r && r.notices); bindNotices(el); }).catch(function () { el.innerHTML = ''; });
  }
  function oldPart(c) {
    if (!(c.unlinked || []).length) return '';
    return '<b>سداد قديم غير مربوط</b>' + c.unlinked.map(function (u) {
      return '<div class="spay-old"><span style="flex:1;min-width:0">' + ltr(dayOf(u.at)) + ' · ' + esc(u.label) + '</span><b>' + money(u.amount) + '</b>' +
        linkBtn(c, u) + '</div>';
    }).join('');
  }
  function openLink(sup, u, c) {
    var body = win('ربط سداد قديم بالفواتير');
    body.innerHTML = '<p>' + esc(u.label) + ' — <b>' + money(u.amount) + '</b>. الربط مرة واحدة بس، ومفيش فلوس بتتحرك.</p>' +
      (c.invoices || []).map(function (i) {
        return '<label class="spay-pick" data-pick="' + esc(i.id) + '"><input type="checkbox" data-chk><span><b>' + refText(i) + '</b> · ' + ltr(day(i.invoice_date)) + '<br><small>الباقي عليها ' + money(i.open) +
          '</small></span><input class="amt" data-amt inputmode="decimal" disabled data-max="' + esc(i.open) + '" aria-label="المبلغ من الفاتورة دي"></label>'; }).join('') +
      '<p class="spay-err" data-err role="alert"></p><div class="sinv-actions"><button type="button" class="btn ghost" data-back>رجوع</button><button type="button" class="btn btn-primary" data-save>اربط</button></div>';
    var left = Number(u.amount);
    body.querySelectorAll('[data-pick]').forEach(function (p) {
      var chk = p.querySelector('[data-chk]'), a = p.querySelector('[data-amt]');
      chk.onchange = function () { a.disabled = !chk.checked; p.classList.toggle('on', chk.checked);
        if (chk.checked && !a.value) { var used = 0; body.querySelectorAll('[data-pick]').forEach(function (q) { if (q !== p && q.querySelector('[data-chk]').checked) used += Number(q.querySelector('[data-amt]').value) || 0; });
          a.value = Math.max(0, Math.min(Number(a.getAttribute('data-max')), left - used)).toFixed(2); } };
      if (u.invoice && p.getAttribute('data-pick') === u.invoice) { chk.checked = true; chk.onchange(); } // opened from that invoice's line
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
  /* ---------- «+ مورد جديد» (staff request 30, 2026-12-24) ---------- */
  // Drawn only for who may already add suppliers (the server's inventory_can_manage, read through 'rights'); the window and the save are the store's own (render-inventory.js)
  var mayAdd = null;
  function plusSupplier(sel, onSaved) {
    var I = w.SSMPDRenderInventory;
    if (!I || !I.newSupplier) return;
    var me = ((w.SSMPDAuth || {}).currentAdmin || {}).id || '';
    if (!mayAdd || mayAdd.me !== me) mayAdd = { me: me, ask: Promise.resolve(w.SSMPDDb.client.rpc('clinic_finance_supplier_page', { p_action: 'rights', p: {} })).then(function (r) { if (r && r.error) throw r.error; return r && r.data && r.data.can_add === true ? r.data.suppliers || [] : null; }).catch(function () { mayAdd = null; return null; }) };
    mayAdd.ask.then(function (all) {
      if (!all || !sel.isConnected) return;
      var b = d.createElement('button'); b.type = 'button'; b.className = 'btn ghost'; b.setAttribute('data-new-supplier', ''); b.style.justifySelf = 'start'; b.textContent = '+ مورد جديد';
      b.onclick = function () { I.newSupplier({ direct: true, suppliers: all, z: 9100, onSaved: function (s, added) { if (added) all.push(s); onSaved(s); } }); };
      sel.closest('.spay-f').appendChild(b);
    });
  }
  // what was typed stays when the supplier changes this way; the invoices, the payee and the tax number belong to the supplier and do not
  var KEEP = ['[data-method]', '[data-shift]', '[data-cno]', '[data-cbank]', '[data-cdue]', '[data-ref]', '[data-note]', '[data-pay-amt]'];
  function typed(body) { return KEEP.map(function (k) { var e = body.querySelector(k); return e ? e.value : ''; }); }
  function putBack(body, vals) {
    KEEP.forEach(function (k, i) { var e = body.querySelector(k); if (!e || !vals[i]) return; e.value = vals[i]; e.dispatchEvent(new w.Event(e.tagName === 'SELECT' ? 'change' : 'input')); });
  }
  w.SSMPDSupplierPay = { openPay: openPay, openCheques: openCheques, close: close, notices: notices, printNotice: printNotice };
  // «اربطها» on the supplier's page: straight to the link window of one old payment
  w.SSMPDSupplierPay.link = function (supplierId, kind, id) {
    var body = win('ربط سداد قديم بالفواتير');
    return rpc('context', { supplier_id: supplierId }).then(function (c) {
      var u = (c.unlinked || []).filter(function (x) { return x.kind === kind && x.id === id; })[0];
      if (!u) throw new Error('السداد ده اتربط بفواتير قبل كده');
      openLink(supplierId, { kind: u.kind, id: u.id, amount: u.amount, label: u.label }, c);
    }).catch(function (e) { fail(body, e); });
  };
})(window, document);
