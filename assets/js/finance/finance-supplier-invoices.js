/* «فواتير الموردين» step A (owner 2026-12-16 «نفّذ شاشات الفواتير والطباعة», mockups docs/ui-references/mockups/supplier-cycle-*).
   Read-only. Adds the button «فواتير الموردين وكشف الحساب» to الحسابات ← الموردين (wraps SSMPDFinanceControls like the other
   finance layers) and opens one window with three views, each with ✕ (and → رجوع on the inner ones):
     - list: totals, supplier filter, search by invoice number / supplier, chips (الكل / عليها باقي / فيها مرتجع); table ≥ 700px, cards below.
     - invoice: facts, received lines, returns made on it, prints «إذن الإضافة» / «طلب الشراء» / «إشعار مدين» (approved returns).
     - statement: the supplier's statement by invoice for a period, the remaining amount on each invoice, «إذن صرف لمورد» per payment.
   Prints use SSMPDPrint (swnw-print.js) — the approved letterhead look, Modern Standard Arabic.
   Server: public.clinic_finance_supplier_invoices (20261216410000) — finance view access only (accountant / financial manager / GM / owner). */
(function (w, d) {
  'use strict';
  var prior = w.SSMPDFinanceControls;
  if (!prior || prior.__supplierInvoices) return;
  var METHOD = { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستاباي', cheque: 'شيك', outside: 'خارج الخزينة' };
  var ST = { pending: 'قيد المراجعة', approved: 'معتمد', rejected: 'مرفوض', completed: 'مكتمل', partial: 'استلام جزئي', cancelled: 'ملغي' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  /* a piece can cost less than a piastre (a ml, a swab): its price keeps up to 4 decimals, so quantity × price is the total written next to it */
  function piece(n, fmt) { n = Number(n) || 0; return Math.abs(n * 100 - Math.round(n * 100)) < 1e-6 || !w.SSMPDMoney ? fmt(n) : w.SSMPDMoney.format(n, { max: 4 }); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0, { fixed: true }) : (Number(n) || 0).toFixed(2); }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s.length === 3 ? s[2] + '/' + s[1] + '/' + s[0] : esc(v); }
  function ltr(v) { return '<span class="ltr" dir="ltr">' + esc(v == null || v === '' ? '—' : v) + '</span>'; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_supplier_invoices', { p_action: action, p: p || {} })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null;
    });
  }
  function css() {
    if (d.getElementById('sinv-css')) return;
    var s = d.createElement('style'); s.id = 'sinv-css';
    s.textContent = '.sinv-back{position:fixed;inset:0;background:rgba(22,33,46,.45);z-index:9000;display:grid;place-items:center;padding:12px}' +
      '.sinv{background:#fff;border-radius:16px;width:100%;max-width:1040px;max-height:calc(100vh - 24px);overflow:auto;padding:14px;display:grid;gap:12px;box-shadow:0 14px 40px rgba(22,33,46,.25);min-width:0}' +
      '.sinv header{display:flex;align-items:center;gap:8px;position:sticky;top:-14px;background:#fff;padding:6px 0;z-index:1}.sinv header h3{margin:0;font-size:18px;min-width:0;overflow-wrap:anywhere}' +
      '.sinv .x,.sinv .bk{flex:none;border:1px solid var(--line,#D5DEEE);background:#fff;border-radius:10px;min-width:44px;height:44px;font-size:18px;cursor:pointer}.sinv .x{margin-inline-start:auto}' +
      '.sinv-tiles{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px}.sinv-tile{border:1px solid #D5DEEE;border-radius:12px;padding:10px;min-width:0}.sinv-tile b{display:block;font-size:12.5px;color:#5b6b82}.sinv-tile span{font-size:20px;font-weight:700;color:#0F369D}.sinv-tile span.red{color:#D0402A}' +
      '.sinv-row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}.sinv-row>*{min-width:0}.sinv input,.sinv select{font:inherit;font-size:16px;padding:9px;border:1px solid #D5DEEE;border-radius:10px;background:#fff;min-height:44px}' +
      '.sinv-chips{display:flex;gap:6px;flex-wrap:wrap}.sinv-chip{border:0;border-radius:999px;padding:6px 12px;background:#F1F4F8;font:inherit;font-size:13px;min-height:36px;cursor:pointer}.sinv-chip.on{background:#0F369D;color:#fff}' +
      '.sinv table{width:100%;border-collapse:collapse;font-size:14px}.sinv th{background:#0F369D;color:#fff;font-weight:600;padding:7px;text-align:center}.sinv td{border-bottom:1px solid #D5DEEE;padding:7px;text-align:center}.sinv td.r{text-align:right}' +
      '.sinv tr[data-open]{cursor:pointer}.sinv tr[data-open]:hover td{background:#F7F9FE}.sinv .ltr{direction:ltr;unicode-bidi:isolate;display:inline-block}' +
      '.sinv-cards{display:none;gap:8px}.sinv-card{border:1px solid #D5DEEE;border-inline-start:5px solid #D0402A;border-radius:12px;padding:10px;display:grid;gap:2px;text-align:right;background:#fff;font:inherit;cursor:pointer;width:100%}.sinv-card.ok{border-inline-start-color:#00B0BD}.sinv-card small{color:#5b6b82}' +
      '.sinv-badge{display:inline-block;border-radius:999px;padding:1px 10px;font-size:12px;background:#FDECEA;color:#D0402A}.sinv-badge.ok{background:#E0F6F8;color:#007A83}.sinv-badge.p{background:#FFF3E0;color:#8a4b00}' +
      '.sinv dl{margin:0;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px 14px;background:#F1F4F8;border-radius:12px;padding:10px}.sinv dt{color:#5b6b82;font-size:12.5px}.sinv dd{margin:0;font-weight:600;overflow-wrap:anywhere}' +
      '.sinv-sum{display:flex;gap:14px;flex-wrap:wrap;justify-content:flex-end}.sinv-sum b{color:#0F369D}.sinv-sum .red{color:#D0402A}.sinv-note{font-size:12.5px;color:#8a4b00;background:#FFF3E0;border-radius:8px;padding:6px 10px}' +
      '.sinv-actions{display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end}.sinv-scroll{overflow-x:auto}.sinv .empty{color:#5b6b82;text-align:center;padding:16px}' +
      '@media(max-width:700px){.sinv-tiles{grid-template-columns:repeat(2,minmax(0,1fr))}.sinv .wide{display:none}.sinv-cards{display:grid}.sinv dl{grid-template-columns:repeat(2,minmax(0,1fr))}.sinv table{font-size:12.5px}.sinv th,.sinv td{padding:5px 3px}.sinv-back{padding:0}.sinv{border-radius:0;max-height:100vh;height:100vh;align-content:start}.sinv .st-doc{display:none}}';
    d.head.appendChild(s);
  }

  var S = null; // { back, box, list, filter, chip, q, supplier, view }
  function close() { if (S && S.back) S.back.remove(); d.removeEventListener('keydown', onKey); S = null; }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function shell(title, backTo) {
    S.box.innerHTML = '<header>' + (backTo ? '<button type="button" class="bk" data-sinv-back aria-label="رجوع">→</button>' : '') +
      '<h3>' + title + '</h3><button type="button" class="x" data-sinv-close aria-label="قفل">✕</button></header><div data-sinv-body><p class="empty">جاري التحميل…</p></div>';
    S.box.querySelector('[data-sinv-close]').onclick = close;
    if (backTo) S.box.querySelector('[data-sinv-back]').onclick = backTo;
    return S.box.querySelector('[data-sinv-body]');
  }
  function fail(body, e) { body.innerHTML = '<p class="empty" role="alert">' + esc(e && e.message || 'حصل خطأ') + '</p>'; }

  // o.invoice: straight to one invoice (from the supplier's page), ✕ and → close the window
  function open(o) {
    css(); close();
    S = { chip: 'all', q: '', supplier: '' };
    S.back = d.createElement('div'); S.back.className = 'sinv-back';
    S.box = d.createElement('div'); S.box.className = 'sinv'; S.box.setAttribute('role', 'dialog'); S.box.setAttribute('aria-modal', 'true');
    S.back.appendChild(S.box); d.body.appendChild(S.back);
    var back = S.back; back.addEventListener('click', function (e) { if (e.target === back && S && S.back === back) close(); });
    d.addEventListener('keydown', onKey);
    if (o && o.invoice) showInvoice(o.invoice, close); else showList();
  }

  /* ---------- list ---------- */
  function showList() {
    var body = shell('فواتير الموردين');
    rpc('list', {}).then(function (r) { S.list = r || { invoices: [], suppliers: [] }; renderList(body); }).catch(function (e) { fail(body, e); });
  }
  function filtered() {
    var q = norm(S.q);
    return (S.list.invoices || []).filter(function (i) {
      if (S.supplier && i.supplier_id !== S.supplier) return false;
      if (S.chip === 'due' && !(Number(i.remaining) > 0)) return false;
      if (S.chip === 'ret' && !(Number(i.returns) > 0 || Number(i.pending_returns) > 0)) return false;
      return !q || norm([i.reference, i.supplier, i.no, i.pr_no].join(' ')).indexOf(q) >= 0;
    });
  }
  function renderList(body) {
    var L = S.list, sups = L.suppliers || [];
    var due = sups.filter(function (s) { return !S.supplier || s.id === S.supplier; }).reduce(function (a, s) { return a + (Number(s.balance) || 0); }, 0);
    body.innerHTML = '<div class="sinv-tiles" data-sinv-tiles></div>' +
      '<div class="sinv-row"><select data-sinv-supplier aria-label="المورد" style="flex:1 1 200px"><option value="">كل الموردين</option>' +
      sups.map(function (s) { return '<option value="' + esc(s.id) + '"' + (s.id === S.supplier ? ' selected' : '') + '>' + esc(s.name) + ' — ' + money(s.balance) + '</option>'; }).join('') +
      '</select><button type="button" class="btn ghost" data-sinv-statement' + (S.supplier ? '' : ' disabled title="اختار المورد الأول"') + '>كشف حساب المورد</button></div>' +
      '<input type="search" data-sinv-q placeholder="ابحث برقم فاتورة المورد أو اسم المورد أو رقم الإذن…" value="' + esc(S.q) + '" aria-label="بحث">' +
      '<div class="sinv-chips">' + [['all', 'الكل'], ['due', 'عليها باقي'], ['ret', 'فيها مرتجع']].map(function (c) {
        return '<button type="button" class="sinv-chip' + (S.chip === c[0] ? ' on' : '') + '" data-sinv-chip="' + c[0] + '">' + c[1] + '</button>'; }).join('') + '</div>' +
      '<div data-sinv-rows></div>' +
      '<div class="sinv-note">الفاتورة بتتعمل لوحدها من «استلام أمر شراء» (إذن الإضافة). السداد القديم مش مربوط بفواتير لسه، فبيظهر في الكشف «سداد قديم غير مربوط» — الباقي الرسمي للمورد هو رصيده.</div>';
    function rows() {
      var list = filtered(), tot = list.reduce(function (a, i) { a.t += Number(i.total) || 0; a.r += Number(i.returns) || 0; return a; }, { t: 0, r: 0 });
      body.querySelector('[data-sinv-tiles]').innerHTML = [['عدد الفواتير', list.length, ''], ['إجمالي الفواتير', money(tot.t), ''], ['المرتجعات', money(tot.r), ''],
        [S.supplier ? 'الباقي للمورد' : 'الباقي للموردين', money(due), due > 0 ? 'red' : '']].map(function (t) {
        return '<div class="sinv-tile"><b>' + t[0] + '</b><span class="' + t[2] + '">' + t[1] + '</span></div>'; }).join('');
      var host = body.querySelector('[data-sinv-rows]');
      if (!list.length) { host.innerHTML = '<p class="empty">مفيش فواتير بالبحث ده</p>'; return; }
      host.innerHTML = '<div class="sinv-scroll wide"><table><thead><tr><th>رقم فاتورة المورد</th><th>المورد</th><th>التاريخ</th><th>إذن الإضافة</th><th>القيمة</th><th>مرتجع</th><th>الباقي عليها</th></tr></thead><tbody>' +
        list.map(function (i) {
          return '<tr data-open="' + esc(i.id) + '" tabindex="0"><td>' + ltr(i.reference) + '</td><td class="r">' + esc(i.supplier) + '</td><td>' + ltr(day(i.invoice_date)) + '</td><td>' + ltr(i.no) +
            '</td><td>' + money(i.total) + '</td><td>' + money(i.returns) + (Number(i.pending_returns) > 0 ? ' <span class="sinv-badge p">+' + money(i.pending_returns) + ' قيد المراجعة</span>' : '') +
            '</td><td>' + money(i.remaining) + '</td></tr>';
        }).join('') + '</tbody></table></div>' +
        '<div class="sinv-cards">' + list.map(function (i) {
          return '<button type="button" class="sinv-card' + (Number(i.remaining) > 0 ? '' : ' ok') + '" data-open="' + esc(i.id) + '"><span class="sinv-row"><b>' + ltr(i.reference) + '</b><span style="flex:1"></span><b>' + money(i.remaining) +
            '</b></span><small>' + esc(i.supplier) + ' · ' + ltr(day(i.invoice_date)) + ' · ' + ltr(i.no) + '</small><small>القيمة ' + money(i.total) + ' · مرتجع ' + money(i.returns) + '</small></button>';
        }).join('') + '</div>';
      host.querySelectorAll('[data-open]').forEach(function (el) {
        el.onclick = function () { showInvoice(el.getAttribute('data-open')); };
        el.onkeydown = function (e) { if (e.key === 'Enter') showInvoice(el.getAttribute('data-open')); };
      });
    }
    body.querySelector('[data-sinv-q]').oninput = function (e) { S.q = e.target.value; rows(); };
    body.querySelector('[data-sinv-supplier]').onchange = function (e) { S.supplier = e.target.value; renderList(body); };
    body.querySelector('[data-sinv-statement]').onclick = function () { if (S.supplier) showStatement(S.supplier); };
    body.querySelectorAll('[data-sinv-chip]').forEach(function (b) { b.onclick = function () { S.chip = b.getAttribute('data-sinv-chip'); renderList(body); }; });
    rows();
  }

  /* ---------- invoice ---------- */
  function showInvoice(id, backTo) {
    var body = shell('فاتورة مورد', backTo || showList);
    rpc('detail', { id: id }).then(function (v) {
      S.box.querySelector('h3').innerHTML = 'فاتورة ' + ltr(v.reference);
      body.innerHTML = '<dl>' + [['المورد', esc(v.supplier)], ['تاريخ الفاتورة', ltr(day(v.invoice_date))], ['إذن الإضافة', ltr(v.no)], ['طلب الشراء', ltr(v.pr_no)],
        ['استلمها', esc(v.received_by || '—')], ['المخزن', esc(v.location || '—')]].map(function (p) { return '<div><dt>' + p[0] + '</dt><dd>' + p[1] + '</dd></div>'; }).join('') +
        (v.has_doc ? '<div><dt>صورة الفاتورة</dt><dd><a href="' + esc(v.document_url) + '" target="_blank" rel="noopener">عرض</a></dd></div>' : '') + '</dl>' +
        '<div class="sinv-scroll"><table><thead><tr><th>الصنف</th><th>الكمية</th><th>السعر</th><th>الإجمالي</th><th>اترجع</th></tr></thead><tbody>' +
        (v.lines || []).map(function (l) {
          return '<tr><td class="r">' + esc(l.item) + (l.lot ? ' <small>(تشغيلة ' + ltr(l.lot) + ')</small>' : '') + '</td><td>' + ltr(l.quantity) + ' ' + esc(l.unit) + '</td><td>' + piece(l.unit_cost, money) +
            '</td><td>' + money(l.total) + '</td><td>' + (Number(l.returned) ? ltr(l.returned) : '—') + '</td></tr>';
        }).join('') + '</tbody></table></div>' +
        '<b>المرتجعات على الفاتورة دي</b>' + ((v.returns || []).length ? '<div class="sinv-scroll"><table><thead><tr><th>التاريخ</th><th>الصنف</th><th>الكمية</th><th>القيمة</th><th>الحالة</th><th>المستند</th></tr></thead><tbody>' +
          v.returns.map(function (r) {
            return '<tr><td>' + ltr(day(r.at)) + '</td><td class="r">' + esc(r.item) + '</td><td>' + ltr(r.quantity) + '</td><td>' + money(r.amount) + '</td><td>' + esc(ST[r.status] || r.status) +
              '</td><td>' + (r.no ? '<button type="button" class="btn ghost sm" data-print-dn="' + esc(r.id) + '">طباعة إشعار مدين ' + ltr(r.no) + '</button>' : '—') + '</td></tr>';
          }).join('') + '</tbody></table></div>' : '<p class="empty">مفيش مرتجعات</p>') +
        '<div class="sinv-sum"><span>القيمة <b>' + money(v.total) + '</b></span><span>مرتجع <b>' + money(v.returns) + '</b></span><span>الباقي عليها قبل السداد <b class="red">' + money(v.remaining) + '</b></span></div>' +
        '<div class="sinv-actions"><button type="button" class="btn ghost" data-sinv-st>كشف حساب المورد</button><button type="button" class="btn ghost" data-print-pr>طباعة طلب الشراء</button><button type="button" class="btn btn-primary" data-print-grn>طباعة إذن الإضافة</button></div>';
      body.querySelector('[data-print-grn]').onclick = function () { printDoc('print_grn', { id: v.id }, grnHtml); };
      body.querySelector('[data-print-pr]').onclick = function () { printDoc('print_pr', { order_id: v.order_id }, prHtml); };
      body.querySelector('[data-sinv-st]').onclick = function () { showStatement(v.supplier_id, function () { showInvoice(id, backTo); }); };
      body.querySelectorAll('[data-print-dn]').forEach(function (b) { b.onclick = function () { printDoc('print_dn', { id: b.getAttribute('data-print-dn') }, dnHtml); }; });
      if (w.SSMPDSupplierReturn && w.SSMPDSupplierReturn.button) w.SSMPDSupplierReturn.button(body.querySelector('.sinv-actions'), v.id, function () { showInvoice(id, backTo); });
      assetLib().then(function () { w.SSMPDAssetChoice.lineSection(body.querySelector('.sinv-actions'), v, function () { showInvoice(id, backTo); }); }).catch(function () { /* no section */ });
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- statement ---------- */
  function showStatement(supplierId, backTo, from, to) {
    var body = shell('كشف حساب المورد', backTo || showList);
    rpc('statement', { supplier_id: supplierId, from: from || '', to: to || '' }).then(function (s) {
      S.box.querySelector('h3').textContent = 'كشف حساب: ' + (s.supplier || '');
      body.innerHTML = '<div class="sinv-row"><label>من <input type="date" data-from value="' + esc(from || '') + '"></label><label>إلى <input type="date" data-to value="' + esc(to || '') + '"></label>' +
        '<button type="button" class="btn btn-primary" data-apply>عرض</button></div>' +
        '<div class="sinv-scroll"><table><thead><tr><th>التاريخ</th><th>البيان</th><th class="st-doc">المستند</th><th>عليه</th><th>له</th><th>الرصيد</th></tr></thead><tbody>' +
        '<tr><td>' + ltr(day(s.from)) + '</td><td class="r">رصيد أول المدة</td><td class="st-doc"></td><td></td><td></td><td>' + money(s.opening) + '</td></tr>' +
        (s.rows || []).map(function (r) {
          var doc = r.doc ? ltr(r.doc) : '';
          if (r.kind === 'payment' && r.doc) doc = '<button type="button" class="btn ghost sm" data-print-sp="' + esc(r.ref) + '">' + ltr(r.doc) + ' طباعة</button>';
          if (r.kind === 'invoice') doc = '<button type="button" class="btn ghost sm" data-open-inv="' + esc(r.ref) + '">' + ltr(r.doc) + '</button>';
          return '<tr><td>' + ltr(day(r.day)) + '</td><td class="r">' + esc(r.label) + '</td><td class="st-doc">' + doc + '</td><td>' + (Number(r.debit) ? money(r.debit) : '') + '</td><td>' +
            (Number(r.credit) ? money(r.credit) : '') + '</td><td>' + money(r.balance) + '</td></tr>';
        }).join('') + '</tbody></table></div>' +
        '<div class="sinv-sum"><span>الرصيد في آخر الفترة <b class="red">' + money(s.closing) + '</b></span><span>رصيد المورد الرسمي النهارده <b>' + money(s.balance) + '</b></span></div>' +
        '<b>الفواتير (قبل ربط السداد)</b><div class="sinv-chips">' + (s.invoices || []).map(function (i) {
          return '<button type="button" class="sinv-chip" data-open-inv="' + esc(i.id) + '">' + ltr(i.reference) + ': ' + money(i.remaining) + '</button>'; }).join('') + '</div>' +
        (Number(s.unlinked_paid) > 0 ? '<div class="sinv-note">سداد قديم غير مربوط بفواتير: ' + money(s.unlinked_paid) + ' — هيتربط بالفواتير لما «طلب سداد مورد» الجديد يتعمل.</div>' : '') +
        '<div data-wht-notices></div>';
      body.querySelector('[data-apply]').onclick = function () { showStatement(supplierId, backTo, body.querySelector('[data-from]').value, body.querySelector('[data-to]').value); };
      body.querySelectorAll('[data-open-inv]').forEach(function (b) { b.onclick = function () { showInvoice(b.getAttribute('data-open-inv')); }; });
      body.querySelectorAll('[data-print-sp]').forEach(function (b) { b.onclick = function () { printDoc('print_voucher', { id: b.getAttribute('data-print-sp') }, voucherHtml); }; });
      if (w.SSMPDSupplierPay && w.SSMPDSupplierPay.notices) w.SSMPDSupplierPay.notices(body.querySelector('[data-wht-notices]'), supplierId);
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- prints (SSMPDPrint, فصحى) ---------- */
  function printDoc(action, p, build) {
    var P = w.SSMPDPrint, win;
    try { win = P.blank(); } catch (e) { alert(e.message); return; }
    rpc(action, p).then(function (data) { P.open(build(P, data), win); }).catch(function (e) {
      try { win.document.body.innerHTML = '<p dir="rtl" style="font-family:Tahoma;padding:24px">' + esc(e.message) + '</p>'; } catch (x) { /* window closed */ }
    });
  }
  function stamp() { return w.SSMPDPrint.stamp(new Date().toISOString()); }
  function note(P, t) { return '<div class="note">' + t + ' طُبع من لوحة التحكم بتاريخ <span class="ltr">' + P.esc(stamp()) + '</span>.</div>'; }
  function tdRow(cells) { return '<tr>' + cells.map(function (c, i) { return '<td' + (i === 1 ? ' style="text-align:right"' : '') + '>' + c + '</td>'; }).join('') + '</tr>'; }
  function totRow(label, span, v, after) { return '<tr><td colspan="' + span + '" style="text-align:left"><b>' + label + '</b></td><td><b>' + v + '</b></td>' + (after ? '<td></td>' : '') + '</tr>'; }
  function prHtml(P, v) {
    var t = 0, rows = (v.lines || []).map(function (l, i) { t += Number(l.total) || 0;
      return tdRow([i + 1, P.esc(l.item), P.esc(l.unit), '<span class="ltr">' + P.esc(l.quantity) + '</span>', P.money(l.package_cost), P.money(l.total)]); });
    return P.documentHtml('طلب شراء ' + v.no, P.page(P.title('طلب شراء', 'رقم الطلب', v.no) +
      P.meta([['المورد المقترح', v.supplier || '—'], ['تاريخ الطلب', P.day(v.requested_at), 1], ['الحالة', ST[v.status] || v.status], ['مقدّم الطلب', v.requester || '—'],
        ['المعتمِد', v.reviewer || '—'], ['تاريخ الاعتماد', v.reviewed_at ? P.day(v.reviewed_at) : '—', 1]]) +
      P.table(['م', 'الصنف', 'الوحدة', 'الكمية', 'سعر العبوة', 'الإجمالي التقديري'], rows, totRow('الإجمالي التقديري', 5, P.money(t))) +
      (v.note ? '<div class="box" style="margin-top:12px"><h4>سبب الطلب</h4><p>' + P.esc(v.note) + '</p></div>' : '') +
      P.sig([['مقدّم الطلب', v.requester || 'الاسم والتوقيع'], ['المعتمِد', v.reviewer || 'الاسم والتوقيع'], ['ختم المركز', '']]) +
      note(P, 'طلب الشراء لا يُعد أمر توريد إلا بعد اعتماده، ولا يُسجَّل أي مبلغ على المورد قبل الاستلام.')));
  }
  function grnHtml(P, v) {
    var rows = (v.lines || []).map(function (l, i) {
      return tdRow([i + 1, P.esc(l.item) + (l.lot ? ' — تشغيلة <span class="ltr">' + P.esc(l.lot) + '</span>' : ''), P.esc(l.unit), l.requested == null ? '—' : '<span class="ltr">' + P.esc(l.requested) + '</span>',
        '<span class="ltr">' + P.esc(l.quantity) + '</span>', piece(l.unit_cost, P.money), P.money(l.total)]); });
    return P.documentHtml('إذن إضافة ' + v.no, P.page(P.title('إذن إضافة إلى المخزن', 'رقم الإذن', v.no) +
      P.meta([['المورد', v.supplier], ['رقم فاتورة المورد', v.reference, 1], ['تاريخ فاتورة المورد', P.day(v.invoice_date), 1], ['طلب الشراء', v.pr_no || '—', 1],
        ['تاريخ الاستلام', P.stamp(v.received_at), 1], ['المخزن', v.location || '—']]) +
      P.table(['م', 'الصنف', 'الوحدة', 'الكمية المطلوبة', 'الكمية المستلمة', 'سعر الوحدة', 'الإجمالي'], rows, totRow('إجمالي فاتورة المورد', 6, P.money(v.total))) +
      '<div class="sum" style="margin-top:12px"><div class="box"><h4>القيد على حساب المورد</h4>' + P.kv('المبلغ المُضاف إلى مستحقات المورد', P.money(v.total) + ' ج.م', 'big') +
      P.kv('المبلغ بالحروف', P.esc(P.words(v.total))) + P.kv('صورة فاتورة المورد', v.has_doc ? '<span class="tag">مرفقة في النظام</span>' : 'غير مرفقة') + '</div>' +
      '<div class="box"><h4>المرتجعات على هذه الفاتورة</h4>' + (Number(v.returns) > 0 ? P.kv('قيمة المرتجع المعتمد', P.money(v.returns)) + P.kv('الباقي على الفاتورة', P.money(v.remaining)) : '<p>لا توجد مرتجعات معتمدة.</p>') + '</div></div>' +
      P.sig([['أمين المخزن (المستلم)', v.received_by || 'الاسم والتوقيع'], ['مندوب المورد', 'الاسم والتوقيع'], ['ختم المركز', '']]) +
      note(P, 'يُسجَّل المبلغ على حساب المورد تلقائيًا عند الاستلام، والأصناف في عهدة أمين المخزن من تاريخ هذا الإذن.')));
  }
  function voucherHtml(P, v) {
    var inv = v.invoices || [], ch = v.cheque || null;
    var invBlock = inv.length ? P.table(['م', 'رقم فاتورة المورد', 'تاريخ الفاتورة', 'قيمة الفاتورة', 'المسدَّد سابقًا', 'هذه الدفعة', 'المتبقي'], inv.map(function (i, k) {
        var rest = Number(i.remaining);
        return '<tr><td>' + (k + 1) + '</td><td><span class="ltr">' + P.esc(i.reference) + '</span></td><td><span class="ltr">' + P.day(i.invoice_date) + '</span></td><td>' + P.money(Number(i.total) - Number(i.returns || 0)) +
          '</td><td>' + P.money(i.before) + '</td><td>' + P.money(i.this) + '</td><td>' + P.money(rest) + (rest <= 0 ? ' <span class="tag">مسدّدة بالكامل</span>' : '') + '</td></tr>'; }),
        '<tr><td colspan="5" style="text-align:left"><b>إجمالي هذه الدفعة</b></td><td><b>' + P.money(v.amount) + '</b></td><td></td></tr>')
      : ((v.openings || []).length ? '' : '<div class="box"><h4>الفواتير المسدَّدة</h4><p>هذه الدفعة سُجّلت قبل ربط السداد بأرقام الفواتير، فهي غير مربوطة بفاتورة محددة.</p></div>');
    if ((v.openings || []).length) invBlock += P.table(['م', 'البند', 'قيمة الرصيد', 'هذه الدفعة'], v.openings.map(function (o, k) {
        return '<tr><td>' + (k + 1) + '</td><td style="text-align:right">' + P.esc(o.reference) + '</td><td>' + P.money(o.total) + '</td><td>' + P.money(o.this) + '</td></tr>'; }));
    var meta = [['المورد', v.supplier], ['تاريخ الصرف', P.day(v.at), 1], ['طريقة الدفع', METHOD[v.method] || v.method || '—']];
    if (ch) meta = meta.concat([['رقم الشيك', ch.no, 1], ['مسحوب على', ch.bank], ['تاريخ الاستحقاق', P.day(ch.due_date), 1], ['اسم المستفيد', ch.payee]]);
    else meta.push(['رقم العملية / المرجع', v.reference, 1]);
    meta = meta.concat([['مقدّم الطلب', v.created_by || '—'], ['المعتمِد', v.reviewed_by || '—']]);
    return P.documentHtml('إذن صرف ' + v.no, P.page(P.title('إذن صرف لمورد', 'رقم الإذن', v.no) + P.meta(meta) + invBlock +
      '<div class="sum" style="margin-top:12px"><div class="box"><h4>بيانات الدفعة</h4>' + P.kv('المبلغ المصروف', P.money(v.amount) + ' ج.م', 'big') + P.kv('المبلغ بالحروف', P.esc(P.words(v.amount))) +
      (ch ? P.kv('الشيك', '<span class="ltr">' + P.esc(ch.no) + '</span> — يستحق <span class="ltr">' + P.day(ch.due_date) + '</span>') +
        P.kv('حالة الشيك', { open: 'تحت الصرف', cleared: 'صُرف من البنك', bounced: 'ارتد ولم يُصرف' }[ch.status] || P.esc(ch.status)) : '') +
      (v.note ? P.kv('البيان', P.esc(v.note)) : '') + '</div><div class="box"><h4>حساب المورد بعد الدفعة</h4>' +
      P.kv('المستحق قبل الدفعة', P.money(Number(v.balance_after) + Number(v.amount))) + P.kv('هذه الدفعة', P.money(v.amount)) +
      '<div class="kv due' + (Number(v.balance_after) <= 0 ? ' ok' : '') + '"><span>المتبقي للمورد</span><span>' + P.money(v.balance_after) + '</span></div></div></div>' +
      P.sig([['المحاسب', v.created_by || 'الاسم والتوقيع'], [ch ? 'المستلم من المورد (استلمت الشيك)' : 'المستلم من المورد', 'الاسم والتوقيع'], ['ختم المركز', '']]) +
      note(P, 'إذن صرف معتمد من شخص غير مقدّم الطلب.' + (ch ? ' يُخصم الشيك من الحساب البنكي في تاريخ صرفه الفعلي.' : ''))));
  }
  function dnHtml(P, v) {
    var inv = v.invoice || {}, lines = v.lines && v.lines.length ? v.lines : [{ item: v.item, unit: v.unit, received: v.received, quantity: v.quantity, unit_cost: v.unit_cost, amount: v.amount }];
    return P.documentHtml('إشعار مدين ' + v.no, P.page(P.title('إشعار مدين — مرتجع إلى مورد', 'رقم الإشعار', v.no) +
      P.meta([['المورد', v.supplier], ['على فاتورة المورد', inv.reference || '—', 1], ['تاريخ الفاتورة', P.day(inv.invoice_date), 1], ['إذن الإضافة', inv.no || '—', 1],
        ['تاريخ الإرجاع', P.day(v.at), 1], ['سبب الإرجاع', v.reason || '—']]) +
      P.table(['م', 'الصنف', 'الوحدة', 'الكمية المستلمة', 'الكمية المرتجعة', 'سعر الوحدة', 'القيمة'], lines.map(function (l, k) {
        return tdRow([k + 1, P.esc(l.item), P.esc(l.unit), '<span class="ltr">' + P.esc(l.received) + '</span>', '<span class="ltr">' + P.esc(l.quantity) + '</span>', piece(l.unit_cost, P.money), P.money(l.amount)]); }),
        totRow('إجمالي المرتجع', 6, P.money(v.amount))) +
      '<div class="sum" style="margin-top:12px"><div class="box"><h4>أثر الإشعار</h4>' + P.kv('يُخصم من حساب المورد', P.money(v.amount) + ' ج.م', 'big') + P.kv('المبلغ بالحروف', P.esc(P.words(v.amount))) + '</div>' +
      '<div class="box"><h4>الفاتورة بعد المرتجعات</h4>' + P.kv('قيمة الفاتورة', P.money(inv.total)) + P.kv('إجمالي المرتجع عليها', P.money(inv.returns)) +
      '<div class="kv due"><span>الباقي على الفاتورة</span><span>' + P.money(inv.remaining) + '</span></div></div></div>' +
      P.sig([['أمين المخزن', 'الاسم والتوقيع'], ['مندوب المورد (المستلم)', 'الاسم والتوقيع'], ['ختم المركز', '']]) +
      note(P, 'يُخصم المرتجع من الفاتورة المحددة أعلاه ومن رصيد المورد، ويخرج من المخزن بنفس الكميات.')));
  }

  /* ---------- hook into الحسابات ← الموردين ---------- */
  /* «مصروف أو أصل ثابت» + «معدلات الإهلاك» (20261217010000): its file loads with its screen (SSMPDLazy, owner rule 2026-12-16) */
  function assetLib() { return w.SSMPDLazy ? w.SSMPDLazy.script(['assets/js/finance/finance-asset-choice.js?v=h-ed939ada4bc8']) : Promise.reject(new Error('تعذر تحميل الشاشة')); }
  function panel(tab, data, h) {
    var html = prior.panel(tab, data, h);
    if (tab === 'assets') return '<div class="fc-actions" data-asch-entry>' + h.btn('asset-choice', '', 'مصروف أو أصل ثابت') + h.btn('asset-types', '', 'معدلات الإهلاك') +
      h.btn('asset-pending', '', 'تصنيفات مستنية الاعتماد') + '</div>' + html;
    if (tab !== 'suppliers') return html;
    return '<div class="fc-actions" data-sinv-entry>' + h.btn('supplier-invoices', '', 'فواتير الموردين وكشف الحساب') + '</div>' + html;
  }
  function act(action, id, data, h) {
    if (action === 'supplier-invoices') { open(); return true; }
    if (action === 'asset-choice' || action === 'asset-types' || action === 'asset-pending') {
      assetLib().then(function () { var A = w.SSMPDAssetChoice; A.setData(data); if (action === 'asset-choice') A.open(); else if (action === 'asset-types') A.types(); else A.pending(); })
        .catch(function (e) { alert(e.message); });
      return true;
    }
    return prior.act(action, id, data, h);
  }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel, act: act, __supplierInvoices: true });
  w.SSMPDSupplierInvoices = { open: open, close: close, _css: css, _print: printDoc, _html: { pr: prHtml, grn: grnHtml, voucher: voucherHtml, dn: dnHtml } };
})(window, document);
