/* «مصروف أو أصل ثابت» + «معدلات الإهلاك» (owner 2026-12-17 «موافق على شكل الأصول، نفّذ», mockup docs/ui-references/mockups/
   asset-or-expense-*.png). Loaded with its screen (SSMPDLazy, owner rule 2026-12-16) from finance-supplier-invoices.js:
   - الحسابات ← الأصول: «مصروف أو أصل ثابت» (a device / furniture bought on credit from a supplier, from the cash box or the bank),
     «معدلات الإهلاك» (rate per asset type, editable by finance), «تصنيفات مستنية الاعتماد» (approve / reject, maker ≠ checker).
   - فواتير الموردين → an invoice: «مصروف أو أصل ثابت؟» next to each received line (from the store).
   Asset: the type pre-fills its life / rate; «تعديل المعدل» changes it for this asset with a required reason; the approver sees the
   type's rate struck through next to the edited one. Server: public.clinic_finance_asset_choice (20261217010000).
   Every window has ✕ (Esc and the backdrop also close). */
(function (w, d) {
  'use strict';
  var data = {};
  var FUND = { store: 'من المخزن', supplier: 'آجل على المورد', cash: 'الخزينة', bank: 'البنك', gift: 'هدية من شركة' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0, { fixed: true }) : (Number(n) || 0).toFixed(2); }
  function ltr(v) { return '<span class="ltr" dir="ltr">' + esc(v == null || v === '' ? '—' : v) + '</span>'; }
  function day(v) { if (!v) return '—'; var s = String(v).slice(0, 10).split('-'); return s.length === 3 ? s[2] + '/' + s[1] + '/' + s[0] : esc(v); }
  function pct(y) { return y > 0 ? (Math.round(10000 / y) / 100) + '%' : '—'; }
  function years(y) { return Number(y) + (Number(y) === 1 ? ' سنة' : ' سنين'); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function today() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_asset_choice', { p_action: action, p: p || {} })).then(function (r) {
      if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null;
    });
  }
  function css() {
    if (w.SSMPDSupplierInvoices && w.SSMPDSupplierInvoices._css) w.SSMPDSupplierInvoices._css();
    if (d.getElementById('asch-css')) return;
    var s = d.createElement('style'); s.id = 'asch-css';
    s.textContent = '.asch-seg{display:inline-flex;border:1px solid #D5DEEE;border-radius:12px;overflow:hidden;width:max-content}.asch-seg button{border:0;background:#fff;padding:10px 18px;font:inherit;font-weight:600;min-height:44px;cursor:pointer}.asch-seg button.on{background:#0F369D;color:#fff}' +
      '.asch-g2{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.asch-g2 label,.asch-f label{display:grid;gap:3px;font-size:13px;color:#5b6b82;min-width:0}.asch-g2 input,.asch-g2 select,.asch-f input,.asch-f select{width:100%;color:#16212E}' +
      '.asch-rate{border:1px solid #0F369D;border-radius:12px;padding:10px;display:grid;gap:8px;background:#F7F9FE}.asch-big{font-size:22px;font-weight:700;color:#0F369D}.asch-strike{text-decoration:line-through;color:#5b6b82}.asch-chg{color:#8a4b00;font-weight:700}' +
      '.asch-post{direction:ltr;text-align:left;background:#F1F4F8;border-radius:10px;padding:8px 10px;font-size:13px;overflow-wrap:anywhere}.asch-err{color:#D0402A;font-size:13px}.asch-item{border:1px solid #D5DEEE;border-radius:12px;padding:10px;display:grid;gap:8px}' +
      '.asch-back [hidden]{display:none!important}' + /* the grid / label display rules above must not show a hidden row (bug 2026-12-19) */
      '@media(max-width:600px){.asch-g2{grid-template-columns:1fr}}';
    d.head.appendChild(s);
  }
  var W = null;
  function close() { if (W) W.remove(); W = null; d.removeEventListener('keydown', onKey); }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function win(title) {
    css(); close();
    W = d.createElement('div'); W.className = 'sinv-back asch-back';
    W.innerHTML = '<div class="sinv" role="dialog" aria-modal="true"><header><h3>' + title + '</h3><button type="button" class="x" data-asch-close aria-label="قفل">✕</button></header><div data-asch-body><p class="empty">جاري التحميل…</p></div></div>';
    d.body.appendChild(W);
    var back = W;
    back.addEventListener('click', function (e) { if (e.target === back && W === back) close(); });
    back.querySelector('[data-asch-close]').onclick = close;
    d.addEventListener('keydown', onKey);
    return back.querySelector('[data-asch-body]');
  }
  function fail(el, e) { el.innerHTML = '<p class="asch-err" role="alert">' + esc(e && e.message || 'حصل خطأ') + '</p>'; }

  /* ---------- the choice form ---------- */
  function open(pre) {
    pre = pre || {};
    var body = win(pre.movement_id ? 'مصروف أو أصل ثابت؟' : 'مصروف أو أصل ثابت');
    rpc('context', { movement_id: pre.movement_id || null }).then(function (c) {
      if (!c.can_create) { body.innerHTML = '<p class="asch-err" role="alert">التسجيل للمحاسب أو المدير المالي</p>'; return; }
      var line = c.line, choice = 'asset', shifts = data.active_shifts || [];
      if (line) W.querySelector('h3').textContent = line.item + ' — فاتورة ' + (line.invoice || '');
      body.innerHTML = '<div class="asch-seg" role="group" aria-label="التصنيف"><button type="button" data-ch="expense">مصروف</button><button type="button" data-ch="asset" class="on">أصل ثابت</button></div>' +
        '<div class="asch-f"><label>اتدفع منين<select data-fund>' + (line ? '<option value="store">من المخزن — فاتورة ' + esc(line.invoice || '') + '</option>'
          : '<option value="supplier">آجل على المورد</option><option value="cash">من الخزينة</option><option value="bank">من البنك</option><option value="gift">هدية من شركة (بدون مقابل)</option>') + '</select></label></div>' +
        '<div class="asch-g2">' +
          '<label data-row="supplier">المورد<select data-sup>' + (c.suppliers || []).map(function (s) { return '<option value="' + esc(s.id) + '">' + esc(s.name) + '</option>'; }).join('') + '</select></label>' +
          '<label data-row="supplier">رقم فاتورة المورد<input data-sref autocomplete="off"></label>' +
          '<label data-row="gift">الشركة المُهدية<select data-donor>' + (c.suppliers || []).map(function (s) { return '<option value="' + esc(s.id) + '">' + esc(s.name) + '</option>'; }).join('') + '<option value="">شركة غير موجودة في القائمة — اكتب اسمها</option></select></label>' +
          '<label data-row="gift" data-donor-row>اسم الشركة المُهدية<input data-donor-name autocomplete="off"></label>' +
          '<label data-row="cash">الوردية النقدية<select data-shift>' + shifts.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.register_name || x.name || x.id) + '</option>'; }).join('') + '</select></label>' +
          '<label>اسم الجهاز أو الأصل<input data-name value="' + esc(line ? line.item : '') + '"></label>' +
          (line ? '<label>الكمية (المتاح ' + esc(line.free) + ')<input data-qty inputmode="decimal" value="' + esc(Math.min(1, Number(line.free)) || '') + '"></label>'
            : '<label><span data-cost-lbl>تمن الشراء</span><input data-cost inputmode="decimal"></label>') +
          (line ? '' : '<label data-row="gift">خطاب الإهداء (اختياري)<input data-gref placeholder="رقم الخطاب أو مرجعه" autocomplete="off"></label>') +
        '</div>' +
        (line ? '' : '<p class="sinv-note" data-row="gift" data-gift-hint>لم يُدفع شيء، لكن القيمة التقديرية لازمة لحساب الإهلاك الشهري وتسجيل الأصل في دفاتر المركز.</p>') +
        '<div data-part="asset" class="asch-g2"><label>نوع الأصل<select data-type><option value="">اختار نوع الأصل</option>' + (c.types || []).map(function (t) {
            return '<option value="' + esc(t.id) + '" data-years="' + esc(t.life_years) + '">' + esc(t.name) + ' — ' + years(t.life_years) + ' / ' + pct(Number(t.life_years)) + '</option>'; }).join('') + '</select></label>' +
          '<label>بدأ يشتغل من<input type="date" data-start value="' + today() + '"></label><label>قيمته في الآخر (لو هيتباع)<input data-residual inputmode="decimal" value="0"></label></div>' +
        '<div data-part="asset" class="asch-rate"><div class="sinv-row"><b>معدل الإهلاك</b><span style="flex:1"></span><span data-default>اختار نوع الأصل</span></div>' +
          '<label class="sinv-row" style="gap:8px"><input type="checkbox" data-edit style="width:22px;height:22px"> <b>تعديل المعدل</b></label>' +
          '<div class="asch-g2" data-editrow hidden><label>العمر بالسنين<input data-life inputmode="decimal"></label><label>سبب التعديل (إجباري)<input data-reason></label></div>' +
          '<div class="sinv-row"><span>الإهلاك الشهري</span><span style="flex:1"></span><span class="asch-big" data-monthly>—</span></div></div>' +
        '<div data-part="expense" class="asch-f" hidden><label>حساب مصروف الجهاز<select data-acct>' + (c.expense_accounts || []).map(function (a) { return '<option value="' + esc(a.code) + '">' + esc(a.code) + ' — ' + esc(a.name) + '</option>'; }).join('') + '</select></label></div>' +
        '<div class="asch-post" data-post></div><p class="asch-err" data-err role="alert"></p>' +
        '<div class="sinv-actions"><button type="button" class="btn ghost" data-cancel>إلغاء</button><button type="button" class="btn btn-primary" data-send>ابعت للاعتماد</button></div>' +
        '<div class="sinv-note">المدير المالي (حد غير اللي طلب) بيعتمد من «تصنيفات مستنية الاعتماد».</div>';
      var $ = function (s) { return body.querySelector(s); };
      function cost() { return line ? Math.round((Number($('[data-qty]').value) || 0) * Number(line.unit_cost) * 100) / 100 : Number($('[data-cost]').value) || 0; }
      function sync() {
        var f = $('[data-fund]').value;
        body.querySelectorAll('[data-row="supplier"]').forEach(function (e) { e.hidden = f !== 'supplier'; });
        body.querySelectorAll('[data-row="cash"]').forEach(function (e) { e.hidden = f !== 'cash'; });
        body.querySelectorAll('[data-row="gift"]').forEach(function (e) { e.hidden = f !== 'gift'; });
        if (f === 'gift') { choice = 'asset'; $('[data-donor-row]').hidden = !!$('[data-donor]').value; }
        $('[data-ch="expense"]').disabled = f === 'gift';
        if ($('[data-cost-lbl]')) $('[data-cost-lbl]').textContent = f === 'gift' ? 'القيمة التقديرية (سعر السوق)' : 'تمن الشراء';
        body.querySelectorAll('[data-ch]').forEach(function (b) { b.classList.toggle('on', b.getAttribute('data-ch') === choice); });
        body.querySelectorAll('[data-part="asset"]').forEach(function (e) { e.hidden = choice !== 'asset'; });
        $('[data-part="expense"]').hidden = choice !== 'expense';
        var opt = $('[data-type]').selectedOptions[0], dy = opt && opt.getAttribute('data-years') ? Number(opt.getAttribute('data-years')) : 0, ed = $('[data-edit]').checked;
        $('[data-editrow]').hidden = !ed;
        var y = ed ? Number($('[data-life]').value) || 0 : dy;
        $('[data-default]').innerHTML = dy ? (ed ? '<span class="asch-strike">' + years(dy) + ' / ' + pct(dy) + ' (معدل النوع)</span> → <span class="asch-chg">' + (y ? years(y) + ' / ' + pct(y) : '—') + '</span>' : years(dy) + ' / ' + pct(dy)) : 'اختار نوع الأصل';
        var res = Number($('[data-residual]').value) || 0, m = Math.round(y * 12);
        $('[data-monthly]').textContent = m > 0 && cost() > 0 ? money((cost() - res) / m) : '—';
        var cr = { store: '1131 المخزون', supplier: '2111 مستحقات الموردين', cash: '1111 الخزينة', bank: '1112 البنك', gift: 'أصول مهداة (حقوق ملكية)' }[f];
        $('[data-post]').innerHTML = 'Dr ' + (choice === 'asset' ? '1211 تكلفة الأصول الثابتة' : esc($('[data-acct]').value)) + ' ' + money(cost()) + '<br>Cr ' + cr + ' ' + money(cost());
      }
      body.querySelectorAll('[data-ch]').forEach(function (b) { b.onclick = function () { choice = b.getAttribute('data-ch'); sync(); }; });
      body.querySelectorAll('input,select').forEach(function (e) { e.addEventListener('input', sync); e.addEventListener('change', sync); });
      $('[data-edit]').addEventListener('change', function () { var opt = $('[data-type]').selectedOptions[0]; if (this.checked && !$('[data-life]').value && opt) $('[data-life]').value = opt.getAttribute('data-years') || ''; sync(); });
      sync();
      $('[data-cancel]').onclick = close;
      $('[data-send]').onclick = function () {
        var f = $('[data-fund]').value, err = $('[data-err]'), btn = this, opt = $('[data-type]').selectedOptions[0];
        var p = { choice: choice, funding: f, name: $('[data-name]').value.trim(), token: uuid() }, bad = '';
        if (line) { p.movement_id = line.movement_id; p.quantity = Number($('[data-qty]').value); if (!(p.quantity > 0) || p.quantity > Number(line.free)) bad = 'راجع الكمية (المتاح ' + line.free + ')'; }
        else { p.cost = Number($('[data-cost]').value); if (!(p.cost > 0)) bad = 'اكتب التمن'; }
        if (f === 'supplier') { p.supplier_id = $('[data-sup]').value; p.supplier_ref = $('[data-sref]').value.trim(); if (!bad && p.supplier_ref.length < 2) bad = 'اكتب رقم فاتورة المورد'; }
        if (f === 'cash') { p.shift_id = $('[data-shift]').value; if (!bad && !p.shift_id) bad = 'اختار الوردية النقدية'; }
        if (f === 'gift') {
          p.choice = 'asset'; p.gift_ref = $('[data-gref]').value.trim();
          if ($('[data-donor]').value) p.supplier_id = $('[data-donor]').value;
          else { p.donor_name = $('[data-donor-name]').value.trim(); if (!bad && p.donor_name.length < 2) bad = 'اختار الشركة المُهدية أو اكتب اسمها'; }
        }
        if (!bad && p.name.length < 2) bad = 'اكتب اسم الجهاز أو الأصل';
        if (choice === 'asset') {
          p.asset_type_id = $('[data-type]').value; p.start_date = $('[data-start]').value; p.residual = Number($('[data-residual]').value) || 0;
          if (!bad && !p.asset_type_id) bad = 'اختار نوع الأصل';
          if (!bad && $('[data-edit]').checked) {
            p.life_years = Number($('[data-life]').value); p.edit_reason = $('[data-reason]').value.trim();
            if (!(p.life_years > 0)) bad = 'اكتب العمر بالسنين';
            else if (opt && p.life_years !== Number(opt.getAttribute('data-years')) && p.edit_reason.length < 3) bad = 'اكتب سبب تعديل المعدل';
          }
        } else p.expense_account = $('[data-acct]').value;
        if (bad) { err.textContent = bad; return; }
        err.textContent = ''; btn.disabled = true;
        rpc('request', p).then(function (r) {
          body.innerHTML = '<p class="empty" role="status">اتبعت للاعتماد — ' + (r.choice === 'asset' ? 'أصل ثابت' : 'مصروف') + ' ' + money(r.cost) + '.</p><div class="sinv-actions"><button type="button" class="btn btn-primary" data-done>تمام</button></div>';
          body.querySelector('[data-done]').onclick = function () { close(); if (pre.after) pre.after(); };
        }).catch(function (e) { btn.disabled = false; err.textContent = e.message; });
      };
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- approvals ---------- */
  function pending(msg) {
    var body = win('تصنيفات مستنية الاعتماد');
    rpc('pending', {}).then(function (r) {
      var items = r.items || [];
      body.innerHTML = (msg ? '<div class="sinv-note" role="status">' + esc(msg) + '</div>' : '') + (items.length ? items.map(function (x) {
        var asset = x.choice === 'asset', act = x.status === 'pending' && r.can_review && !x.mine;
        return '<div class="asch-item"><div class="sinv-row"><b>' + esc(x.name) + '</b><span style="flex:1"></span><b>' + money(x.cost) + '</b></div><dl>' +
          '<div><dt>التصنيف</dt><dd>' + (asset ? 'أصل ثابت' : 'مصروف') + '</dd></div><div><dt>اتدفع منين</dt><dd>' + esc(FUND[x.funding]) +
            (x.funding === 'gift' ? ' — ' + esc(x.donor || '') + (x.gift_ref ? ' (' + ltr(x.gift_ref) + ')' : '') : x.supplier ? ' — ' + esc(x.supplier) + ' (' + ltr(x.supplier_ref) + ')' : '') + (x.invoice ? ' — فاتورة ' + ltr(x.invoice) : '') + '</dd></div>' +
          (asset ? '<div><dt>نوع الأصل</dt><dd>' + esc(x.type) + '</dd></div><div><dt>معدل النوع</dt><dd' + (x.edited ? ' class="asch-strike"' : '') + '>' + years(x.default_years) + ' / ' + esc(x.default_rate) + '%</dd></div>' +
            (x.edited ? '<div><dt>المعدل المطلوب</dt><dd class="asch-chg">' + years(x.life_years) + ' / ' + esc(x.rate) + '% ⚠ معدّل</dd></div><div><dt>سبب التعديل</dt><dd>' + esc(x.edit_reason) + '</dd></div>' : '') +
            '<div><dt>الإهلاك الشهري</dt><dd>' + money(x.monthly) + ' × ' + esc(x.months) + '</dd></div><div><dt>بدأ يشتغل من</dt><dd>' + ltr(day(x.start_date)) + '</dd></div>'
            : '<div><dt>حساب المصروف</dt><dd>' + ltr(x.expense_account) + ' ' + esc(x.expense_name || '') + '</dd></div>') +
          '<div><dt>طلبه</dt><dd>' + esc(x.by || '') + '</dd></div><div><dt>الحالة</dt><dd>' + ({ pending: 'مستني الاعتماد', approved: 'اتعتمد', rejected: 'اترفض', cancelled: 'أُلغي بطلب صاحبه' }[x.status]) +
            (x.asset_ref ? ' — ' + ltr(x.asset_ref) : '') + '</dd></div></dl>' +
          '<div class="asch-post">Dr ' + esc(x.debit) + ' ' + money(x.cost) + ' / Cr ' + esc(x.credit) + ' ' + money(x.cost) + '</div>' +
          (act ? '<div class="sinv-actions"><button type="button" class="btn ghost" data-no="' + esc(x.id) + '">ارفض</button><button type="button" class="btn btn-primary" data-yes="' + esc(x.id) + '">اعتمد</button></div>'
            : (x.status === 'pending' && x.mine ? '<div class="sinv-actions"><small>طلبك — بيعتمده حد تاني</small><button type="button" class="btn ghost" data-cancel="' + esc(x.id) + '">إلغاء طلبي</button></div>' : '')) + '</div>';
      }).join('') : '<p class="empty">مفيش تصنيفات</p>') + '<p class="asch-err" data-err role="alert"></p>';
      function decide(id, ok) {
        var note = w.prompt(ok ? 'ملاحظة الاعتماد' : 'سبب الرفض', ''); if (note == null) return;
        rpc('review', { id: id, approve: ok, note: note }).then(function (x) { pending(ok ? 'اتعتمد' + (x.asset_ref ? ' واتسجل في الأصول ' + x.asset_ref : '') + '.' : 'اترفض.'); })
          .catch(function (e) { body.querySelector('[data-err]').textContent = e.message; });
      }
      body.querySelectorAll('[data-yes]').forEach(function (b) { b.onclick = function () { decide(b.getAttribute('data-yes'), true); }; });
      body.querySelectorAll('[data-no]').forEach(function (b) { b.onclick = function () { decide(b.getAttribute('data-no'), false); }; });
      /* «إلغاء طلبي» (owner 2026-12-19 «ابني تنبيه الأصول», mig 20261219350000): the maker cancels his own pending request */
      body.querySelectorAll('[data-cancel]').forEach(function (b) { b.onclick = function () {
        var note = w.prompt('سبب الإلغاء (اختياري)', ''); if (note == null) return;
        rpc('cancel', { id: b.getAttribute('data-cancel'), note: note }).then(function () { pending('تم إلغاء الطلب.'); })
          .catch(function (e) { body.querySelector('[data-err]').textContent = e.message; });
      }; });
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- rates table ---------- */
  function types() {
    var body = win('معدلات الإهلاك حسب نوع الأصل');
    rpc('context', { all: true }).then(function (c) {
      var list = c.types || [];
      body.innerHTML = (c.can_create ? '<div class="sinv-actions"><button type="button" class="btn btn-primary" data-add>إضافة نوع</button></div>' : '') +
        '<input type="search" data-q placeholder="ابحث بنوع الأصل…" aria-label="بحث">' +
        '<div class="sinv-scroll"><table><thead><tr><th>نوع الأصل</th><th>العمر (سنين)</th><th>المعدل السنوي</th><th></th></tr></thead><tbody>' +
        list.map(function (t) {
          return '<tr data-row="' + esc(t.name) + '"><td class="r">' + esc(t.name) + (t.active ? '' : ' <small>(موقوف)</small>') + '</td><td>' + ltr(Number(t.life_years)) + '</td><td>' + ltr(t.rate + '%') + '</td><td>' +
            (c.can_create ? '<button type="button" class="btn ghost sm" data-ed="' + esc(t.id) + '" data-n="' + esc(t.name) + '" data-y="' + esc(t.life_years) + '">تعديل</button>' : '') + '</td></tr>';
        }).join('') + '</tbody></table></div><p class="asch-err" data-err role="alert"></p>' +
        '<div class="sinv-note">قسط ثابت: المعدل = 100% ÷ عدد السنين. تعديل نوع هنا بيأثر على الأصول الجديدة بس.</div>';
      body.querySelector('[data-q]').oninput = function () { var q = this.value.trim(); body.querySelectorAll('[data-row]').forEach(function (r) { r.hidden = q && r.getAttribute('data-row').indexOf(q) < 0; }); };
      function save(p) { rpc('type_save', p).then(types).catch(function (e) { body.querySelector('[data-err]').textContent = e.message; }); }
      body.querySelectorAll('[data-ed]').forEach(function (b) {
        b.onclick = function () { var y = w.prompt('العمر بالسنين لـ «' + b.getAttribute('data-n') + '»', b.getAttribute('data-y')); if (y == null) return; save({ id: b.getAttribute('data-ed'), name: b.getAttribute('data-n'), life_years: Number(y) }); };
      });
      var add = body.querySelector('[data-add]');
      if (add) add.onclick = function () { var n = w.prompt('اسم نوع الأصل', ''); if (!n) return; var y = w.prompt('العمر بالسنين', ''); if (y == null) return; save({ name: n, life_years: Number(y) }); };
    }).catch(function (e) { fail(body, e); });
  }

  /* ---------- inside a supplier invoice ---------- */
  function lineSection(host, v, after) {
    if (!host || !v || !(v.lines || []).length) return;
    rpc('context', { movement_ids: v.lines.map(function (l) { return l.movement_id; }) }).then(function (c) {
      if (!c.can_create) return;
      var done = {};
      (c.lines_done || []).forEach(function (x) { if (x.status === 'pending' || x.status === 'approved') done[x.movement_id] = (done[x.movement_id] || []).concat(x.choice === 'asset' ? 'أصل ثابت' : 'مصروف'); });
      var box = d.createElement('div'); box.className = 'asch-item'; box.setAttribute('data-asch-lines', '');
      box.innerHTML = '<b>مصروف أو أصل ثابت؟ (للأجهزة والأثاث)</b>' + v.lines.map(function (l) {
        return '<div class="sinv-row"><span style="flex:1;min-width:0">' + esc(l.item) + ' × ' + ltr(l.quantity) + '</span>' + (done[l.movement_id] ? '<small>' + esc(done[l.movement_id].join('، ')) + '</small>' : '') +
          '<button type="button" class="btn ghost sm" data-asch-line="' + esc(l.movement_id) + '">مصروف أو أصل ثابت؟</button></div>';
      }).join('');
      host.parentNode.insertBefore(box, host);
      box.querySelectorAll('[data-asch-line]').forEach(function (b) { b.onclick = function () { open({ movement_id: b.getAttribute('data-asch-line'), after: after }); }; });
    }).catch(function () { /* no section */ });
  }

  w.SSMPDAssetChoice = { open: open, pending: pending, types: types, lineSection: lineSection, close: close, setData: function (dd) { if (dd) data = dd; } };
})(window, document);
