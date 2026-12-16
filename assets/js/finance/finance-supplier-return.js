/* «مرتجع من فاتورة» + «إشعار مدين» — step (C). Owner 2026-12-16 «موافق على مرحلة (ج) المرتجع والإشعار المدين»
   (mockup docs/ui-references/mockups/supplier-cycle-screens-*.png §5, supplier-cycle-debit-note.png).
   Server: public.clinic_finance_supplier_return (20261216430000) — context / request / pending / review.
   - Invoice detail («فواتير الموردين» → a supplier invoice): «مرتجع من الفاتورة دي» — shown only when the server says this login may
     request it (finance + store permission). Quantity per received line (≤ received − already returned), the reason, «ابعت للاعتماد».
   - الحسابات ← الموردين: «مرتجعات مستنية الاعتماد» — each return with its lines; «اعتمد» / «ارفض» only for a reviewer who did not
     request it (maker ≠ checker). After approval: «طباعة إشعار مدين» (one DN for the whole return).
   Every window has ✕ (Esc and the backdrop also close). */
(function (w, d) {
  'use strict';
  var prior = w.SSMPDFinanceControls;
  if (!prior || prior.__supplierReturn) return;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0, { fixed: true }) : (Number(n) || 0).toFixed(2); }
  function ltr(v) { return '<span class="ltr" dir="ltr">' + esc(v == null || v === '' ? '—' : v) + '</span>'; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_supplier_return', { p_action: action, p: p || {} })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null;
    });
  }
  var W = null;
  function close() { if (W) W.remove(); W = null; d.removeEventListener('keydown', onKey); }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function win(title) {
    if (w.SSMPDSupplierInvoices && w.SSMPDSupplierInvoices._css) w.SSMPDSupplierInvoices._css();
    close();
    W = d.createElement('div'); W.className = 'sinv-back sret-back';
    W.innerHTML = '<div class="sinv" role="dialog" aria-modal="true"><header><h3>' + title + '</h3><button type="button" class="x" data-sret-close aria-label="قفل">✕</button></header><div data-sret-body><p class="empty">جاري التحميل…</p></div></div>';
    d.body.appendChild(W);
    var back = W;
    back.addEventListener('click', function (e) { if (e.target === back && W === back) close(); });
    back.querySelector('[data-sret-close]').onclick = close;
    d.addEventListener('keydown', onKey);
    return back.querySelector('[data-sret-body]');
  }
  function printDn(actionId) {
    var I = w.SSMPDSupplierInvoices;
    if (I && I._print) I._print('print_dn', { id: actionId }, I._html.dn);
  }

  /* the button inside the invoice detail: only when this login may request a return on it */
  function button(host, receiptId, after) {
    if (!host) return;
    rpc('context', { receipt_id: receiptId }).then(function (c) {
      if (!c || !c.can_request || !(c.lines || []).some(function (l) { return Number(l.left) > 0; })) return;
      var b = d.createElement('button'); b.type = 'button'; b.className = 'btn ghost'; b.setAttribute('data-sret-open', ''); b.textContent = 'مرتجع من الفاتورة دي';
      b.onclick = function () { open(receiptId, after); };
      host.insertBefore(b, host.firstChild);
    }).catch(function () { /* no button */ });
  }

  function open(receiptId, after) {
    var body = win('مرتجع من فاتورة');
    rpc('context', { receipt_id: receiptId }).then(function (c) {
      W.querySelector('h3').innerHTML = 'مرتجع من فاتورة ' + ltr(c.reference);
      if (!c.can_request) { body.innerHTML = '<p class="spay-err" role="alert">المرتجع محتاج صلاحية الحسابات وإدارة المخزن</p>'; return; }
      body.innerHTML = '<div class="sinv-scroll"><table><thead><tr><th>الصنف</th><th>المستلم</th><th>اترجع قبل كده</th><th>المرتجع</th><th>القيمة</th></tr></thead><tbody>' +
        (c.lines || []).map(function (l) {
          var left = Number(l.left);
          return '<tr data-line="' + esc(l.movement_id) + '" data-cost="' + esc(l.unit_cost) + '" data-left="' + esc(left) + '"><td class="r">' + esc(l.item) + '</td><td>' + ltr(l.received) + ' ' + esc(l.unit) +
            '</td><td>' + ltr(l.returned) + '</td><td>' + (left > 0 ? '<input data-q inputmode="decimal" value="0" style="width:80px;text-align:center" aria-label="الكمية المرتجعة">' : '—') +
            '</td><td data-v>0.00</td></tr>';
        }).join('') + '</tbody></table></div>' +
        '<label style="display:grid;gap:2px">سبب الإرجاع<input data-reason></label>' +
        '<div class="sinv-sum"><span>إجمالي المرتجع <b data-total>0.00</b></span></div><p class="spay-err" data-err role="alert"></p>' +
        '<div class="sinv-actions"><button type="button" class="btn ghost" data-cancel>إلغاء</button><button type="button" class="btn btn-primary" data-send>ابعت للاعتماد</button></div>' +
        '<div class="sinv-note">بعد الاعتماد (حد غير اللي طلب): الكميات تخرج من المخزن، والمبلغ يتخصم من الفاتورة ومن حساب المورد، ويطلع «إشعار مدين».</div>';
      function sum() {
        var t = 0;
        body.querySelectorAll('[data-line]').forEach(function (r) { var q = r.querySelector('[data-q]'), v = q ? Math.round((Number(q.value) || 0) * Number(r.getAttribute('data-cost')) * 100) / 100 : 0; r.querySelector('[data-v]').textContent = money(v); t += v; });
        body.querySelector('[data-total]').textContent = money(t);
      }
      body.querySelectorAll('[data-q]').forEach(function (q) { q.oninput = sum; });
      body.querySelector('[data-cancel]').onclick = function () { close(); if (after) after(); };
      body.querySelector('[data-send]').onclick = function () {
        var lines = [], bad = '', err = body.querySelector('[data-err]'), btn = this;
        body.querySelectorAll('[data-line]').forEach(function (r) {
          var q = r.querySelector('[data-q]'); if (!q) return; var n = Number(q.value) || 0; if (!n) return;
          if (n < 0 || n > Number(r.getAttribute('data-left'))) bad = 'الكمية المرتجعة أكبر من المتاح (' + r.getAttribute('data-left') + ')';
          lines.push({ movement_id: r.getAttribute('data-line'), quantity: n });
        });
        var reason = body.querySelector('[data-reason]').value.trim();
        if (!lines.length) bad = 'اكتب كمية مرتجعة لصنف واحد على الأقل';
        else if (!bad && reason.length < 3) bad = 'اكتب سبب الإرجاع';
        if (bad) { err.textContent = bad; return; }
        btn.disabled = true;
        rpc('request', { receipt_id: receiptId, reason: reason, lines: lines, token: uuid() }).then(function () {
          body.innerHTML = '<p class="empty" role="status">اتبعت للاعتماد — ' + lines.length + ' صنف.</p><div class="sinv-actions"><button type="button" class="btn btn-primary" data-done>تمام</button></div>';
          body.querySelector('[data-done]').onclick = function () { close(); if (after) after(); };
        }).catch(function (e) { btn.disabled = false; err.textContent = e.message; });
      };
    }).catch(function (e) { body.innerHTML = '<p class="spay-err" role="alert">' + esc(e.message) + '</p>'; });
  }

  function pending(done) {
    var body = win('مرتجعات الموردين المستنية الاعتماد');
    rpc('pending', {}).then(function (r) {
      var list = r.returns || [];
      body.innerHTML = (done ? '<div class="sinv-note" role="status">' + esc(done.text) + (done.action_id ? ' <button type="button" class="btn ghost sm" data-dn="' + esc(done.action_id) + '">طباعة إشعار مدين ' + ltr(done.no) + '</button>' : '') + '</div>' : '') +
        (list.length ? list.map(function (b) {
          var canAct = r.can_review && !b.mine;
          return '<div class="sinv-tile" style="display:grid;gap:6px"><div class="sinv-row"><b>' + esc(b.supplier) + ' — فاتورة ' + ltr(b.reference) + '</b><span style="flex:1"></span><b>' + money(b.amount) + '</b></div>' +
            '<small>' + (b.lines || []).map(function (l) { return esc(l.item) + ' × ' + ltr(l.quantity); }).join(' · ') + '</small><small>السبب: ' + esc(b.reason) + ' — ' + esc(b.by || '') + '</small>' +
            (canAct ? '<div class="sinv-actions"><button type="button" class="btn ghost" data-no="' + esc(b.id) + '">ارفض</button><button type="button" class="btn btn-primary" data-yes="' + esc(b.id) + '">اعتمد المرتجع</button></div>'
              : (b.mine ? '<small>طلبك — بيعتمده حد تاني</small>' : '')) + '</div>';
        }).join('') : '<p class="empty">مفيش مرتجعات مستنية الاعتماد</p>') + '<p class="spay-err" data-err role="alert"></p>';
      function decide(id, ok) {
        var note = w.prompt(ok ? 'ملاحظة الاعتماد (فحص الأصناف)' : 'سبب الرفض', '');
        if (note == null) return;
        rpc('review', { id: id, approve: ok, note: note }).then(function (x) {
          pending({ text: ok ? 'اتعتمد المرتجع وخرج من المخزن.' : 'اترفض المرتجع.', action_id: x.action_id, no: x.debit_note });
        }).catch(function (e) { body.querySelector('[data-err]').textContent = e.message; });
      }
      body.querySelectorAll('[data-yes]').forEach(function (b) { b.onclick = function () { decide(b.getAttribute('data-yes'), true); }; });
      body.querySelectorAll('[data-no]').forEach(function (b) { b.onclick = function () { decide(b.getAttribute('data-no'), false); }; });
      var dn = body.querySelector('[data-dn]'); if (dn) dn.onclick = function () { printDn(dn.getAttribute('data-dn')); };
    }).catch(function (e) { body.innerHTML = '<p class="spay-err" role="alert">' + esc(e.message) + '</p>'; });
  }

  function panel(tab, dd, h) {
    var html = prior.panel(tab, dd, h);
    if (tab !== 'suppliers') return html;
    return '<div class="fc-actions" data-sret-entry>' + h.btn('supplier-returns', '', 'مرتجعات مستنية الاعتماد') + '</div>' + html;
  }
  function act(action, id, dd, h) {
    if (action === 'supplier-returns') { pending(); return true; }
    return prior.act(action, id, dd, h);
  }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel, act: act, __supplierReturn: true });
  w.SSMPDSupplierReturn = { button: button, open: open, pending: pending, close: close };
})(window, document);
