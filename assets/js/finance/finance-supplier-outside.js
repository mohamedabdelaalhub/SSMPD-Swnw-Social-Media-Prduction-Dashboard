/* «سداد من خارج الخزينة» (financial manager 2026-12-28 on the picture: «الشكل مناسب، و3311 و3312»; owner 2027-01-01): a partner paid a supplier with money that never entered our safe.
   Two windows opened from the supplier's page (finance-supplier-page.js), loaded when first pressed: who paid, how much, when and the photo; and the approval by somebody else.
   Server: clinic_finance_supplier_outside (20270103303000): context / detail read only, request files it; the decision is the one of every supplier payment (clinic_finance_supplier_command).
   open(supplier, { onDone }) · review(payment id, { onDone }) */
(function (w, d) {
  'use strict';
  var BUCKET = 'payment-proofs', EXT = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf' };
  var KIND = { partner: 'شريك', employee: 'موظف من ماله الخاص', platform: 'رصيد منصة حجز' }, LIST = { partner: 'partners', employee: 'employees', platform: 'platforms' }, WHO = { partner: 'الشريك', employee: 'الموظف', platform: 'المنصة' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(t) { return '<span class="n">' + esc(t) + '</span>'; }
  function m(v) { return '<span class="sp-m">' + n(w.SSMPDMoney.format(Number(v) || 0)) + ' <span class="calm-u">ج.م</span></span>'; }
  function day(v) { return v ? String(v).slice(0, 10).split('-').reverse().join('/') : '—'; }
  function today() { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
  function note(e) { var t = (e && e.message) || ''; return /[\u0600-\u06FF]/.test(t) ? t : 'حدثت مشكلة. حاول مرة أخرى.'; }
  function toast(t) { if (w.SSMPDToast) w.SSMPDToast.show(t, 'success'); }
  function rpc(fn, a) { return Promise.resolve(w.SSMPDDb.client.rpc(fn, a)).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; }); }
  function call(action, p) { return rpc('clinic_finance_supplier_outside', { p_action: action, p: p || {} }); }
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  function win(title) {
    var h = d.createElement('div'); h.className = 'calm calm-one sp sp-win sp-out'; h.dir = 'rtl';
    h.innerHTML = '<dialog class="calm-dlg" aria-label="' + title + '"><form novalidate><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-x aria-label="رجوع">' + svg('<path d="M5 12h14M13 6l6 6-6 6"/>') + '</button><h3>' + title +
      '</h3><button type="button" class="calm-icon-btn" data-x aria-label="إغلاق">' + svg('<path d="M6 6l12 12M18 6L6 18"/>') + '</button></div><div class="calm-dlg-b"><p class="sp-mut" role="status">جارٍ التحميل…</p></div><div class="calm-dlg-f" hidden></div></form></dialog>';
    d.body.appendChild(h); var g = h.firstChild, W = { el: h, form: g.firstChild, body: h.querySelector('.calm-dlg-b'), foot: h.querySelector('.calm-dlg-f'), busy: false };
    W.shut = function () { h.remove(); };
    g.addEventListener('close', W.shut); g.addEventListener('cancel', function (e) { if (W.busy) e.preventDefault(); });
    h.querySelectorAll('[data-x]').forEach(function (b) { b.onclick = function () { if (!W.busy) W.shut(); }; });
    if (g.showModal) g.showModal(); else g.setAttribute('open', '');
    return W;
  }
  function oops(W, e, again) {
    W.body.innerHTML = '<p class="sp-err" role="alert">' + esc(note(e)) + '</p><button type="button" class="calm-go" data-again>حاول مرة أخرى</button>'; W.body.querySelector('[data-again]').onclick = again;
  }
  function big(label, v) { return '<div><small class="sp-mut">' + label + '</small><div class="sp-big">' + m(v) + '</div></div>'; }
  // a debt: an invoice by its number, anything else by its words
  function debt(x) { return x.kind === 'invoice' ? 'فاتورة ' + n(x.label || x.reference || 'دون رقم') : esc(x.label || x.reference); }
  function twinList(list) {
    return '<div class="sp-twin" data-twins><b class="calm-word wait">يوجد تسجيل مشابه. راجعه حتى لا يُحسب المبلغ مرتين:</b>' + list.map(function (x) { return '<small>' + esc(x.what) + ' · ' + n(day(x.day)) + (x.ref ? ' · <bdi>' + esc(x.ref) + '</bdi>' : '') + '</small>'; }).join('') + '</div>';
  }

  /* ---------- who records it ---------- */
  function open(sup, o) {
    o = o || {}; var W = win('سداد من خارج الخزينة'), token = w.crypto.randomUUID(), file = null, path = '', seq = 0, timer = null, A = null, twins = '';
    function load() {
      Promise.all([call('context', {}), rpc('clinic_finance_supplier_pay', { p_action: 'context', p: { supplier_id: sup } })]).then(function (r) { if (W.el.isConnected) draw(r[0], r[1]); }).catch(function (e) { oops(W, e, load); });
    }
    function draw(c, s) {
      if (!c.can_create) { W.body.innerHTML = '<p class="sp-err" role="alert">التسجيل غير متاح لحسابك.</p>'; return; }
      var me = (s.suppliers || []).filter(function (x) { return x.id === sup; })[0] || {}, kinds = c.payers || ['partner'], kind = kinds[0];
      W.body.innerHTML = big(esc(me.name) + ' · المستحق له', s.open_total) +
        (kinds.length > 1 ? '<div><small class="sp-mut">من دفع؟</small><div class="sp-seg" role="group" aria-label="من دفع؟">' + kinds.map(function (k) { return '<button type="button" class="calm-btn outline" data-kind="' + k + '" aria-pressed="' + (k === kind) + '">' + KIND[k] + '</button>'; }).join('') + '</div></div>' : '') +
        '<label><span data-who-l></span><select class="calm-input" data-who></select></label>' +
        '<div class="sp-two"><label>المبلغ<input class="calm-input" data-amt inputmode="decimal" autocomplete="off"></label><label>تاريخ الدفع<input class="calm-input" type="date" data-day max="' + today() + '"></label></div>' +
        '<div data-lines></div>' +
        '<div><small class="sp-mut">صورة الفاتورة أو إيصال الدفع (مطلوبة)</small><input type="file" data-file accept="' + Object.keys(EXT).join(',') + '" hidden><button type="button" class="calm-btn outline sp-wide" data-pick-file>أرفق الصورة</button></div>' +
        '<div data-twin-box></div><p class="sp-mut" data-say></p><p class="sp-err" data-err role="alert"></p>';
      W.foot.hidden = false; W.foot.innerHTML = '<button type="submit" class="calm-btn primary">إرسال للموافقة</button><button type="button" class="calm-btn quiet" data-no>إلغاء</button>';
      var q = function (x) { return W.el.querySelector(x); }, err = q('[data-err]'), amt = q('[data-amt]'), who = q('[data-who]'), dayIn = q('[data-day]');
      function people() {
        var list = c[LIST[kind]] || []; q('[data-who-l]').textContent = WHO[kind];
        who.innerHTML = '<option value="">اختر</option>' + list.map(function (x) { return '<option value="' + esc(x.id) + '">' + esc(x.name) + '</option>'; }).join('');
      }
      function value() { var v = Number(String(amt.value).replace(/,/g, '')); return v > 0 && Math.round(v * 100) === +(v * 100).toFixed(6) ? v : 0; }
      function say() { var v = value(); q('[data-say]').innerHTML = 'لا تتغير الخزينة ولا الأدراج. ' + (v ? 'بعد موافقة شخص آخر يُضاف ' + m(v) + ' إلى ' + (kind === 'partner' ? 'الحساب الجاري للشريك' : 'المستحق لمن دفع') + '.' : 'يُرحَّل المبلغ بعد موافقة شخص آخر.'); }
      // anything typed again is a new question: what was confirmed before no longer counts
      function changed() { twins = ''; q('[data-twin-box]').innerHTML = ''; err.textContent = ''; say(); }
      function lines() {
        var v = value(), mine = ++seq, box = q('[data-lines]'); if (!v) { A = null; box.innerHTML = ''; return; }
        rpc('clinic_finance_supplier_pay', { p_action: 'allocate', p: { supplier_id: sup, amount: v } }).then(function (a) {
          if (mine !== seq || !box.isConnected) return; A = a;
          box.innerHTML = a.over ? '<p class="sp-err" role="alert">المبلغ أكبر من المستحق للمورد (' + m(a.open_total) + ').</p>' : '<small class="sp-mut">يسدد</small>' + (a.lines || []).map(function (l) {
            return '<div class="sp-r"><div><b>' + debt(l) + '</b><small>' + n(day(l.day)) + (Number(l.after) > 0 ? ' · يتبقى منها ' + m(l.after) : '') + '</small></div><div class="sp-e">' + m(l.take) + '</div></div>'; }).join('');
        }).catch(function (e) { if (mine === seq && box.isConnected) box.innerHTML = '<p class="sp-err">' + esc(note(e)) + '</p>'; });
      }
      W.el.querySelectorAll('[data-kind]').forEach(function (b) { b.onclick = function () { kind = b.getAttribute('data-kind'); W.el.querySelectorAll('[data-kind]').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); }); people(); changed(); }; });
      amt.oninput = function () { changed(); clearTimeout(timer); timer = setTimeout(lines, 250); }; who.onchange = dayIn.onchange = changed;
      q('[data-pick-file]').onclick = function () { q('[data-file]').click(); };
      q('[data-file]').onchange = function () {
        var f = this.files[0]; if (!f) return; err.textContent = '';
        if (!EXT[f.type] || f.size > 10 * 1024 * 1024) { err.textContent = 'صورة أو ملف PDF فقط، وبحد أقصى 10 ميجابايت'; return; }
        file = f; path = ''; q('[data-pick-file]').textContent = 'تم إرفاق الصورة · تغيير';
      };
      q('[data-no]').onclick = function () { if (!W.busy) W.shut(); };
      people(); say();
      W.form.onsubmit = function (ev) {
        ev.preventDefault(); if (W.busy) return;
        var v = value(), sure = q('[data-sure]'), bad = !who.value ? 'اختر من دفع المبلغ' : !v ? 'اكتب المبلغ' : A && A.over ? 'المبلغ أكبر من المستحق للمورد' : !dayIn.value ? 'اكتب تاريخ الدفع' : dayIn.value > today() ? 'تاريخ الدفع لا يكون بعد اليوم' : !file ? 'أرفق صورة الفاتورة أو إيصال الدفع' : twins && !(sure && sure.checked) ? 'راجع التسجيل المشابه ثم أكّد أن هذا سداد آخر' : '';
        if (bad) { err.textContent = bad; return; }
        var b = q('[type=submit]'), id = w.SSMPDAuth && w.SSMPDAuth.currentAdmin && w.SSMPDAuth.currentAdmin.id; err.textContent = ''; W.busy = b.disabled = true;
        // the photo goes up once; a refusal after it does not upload it again
        (path ? Promise.resolve() : (function () { var p = 'suppliers/' + sup + '/' + id + '/' + w.crypto.randomUUID() + '.' + EXT[file.type]; return Promise.resolve(w.SSMPDDb.client.storage.from(BUCKET).upload(p, file, { upsert: false, contentType: file.type })).then(function (r) { if (r && r.error) throw r.error; path = p; }); })())
          .then(function () { return call('request', { supplier_id: sup, payer: kind, payer_id: who.value, amount: v, paid_on: dayIn.value, proof: path, token: token, sure: !!twins }); })
          .then(function (r) {
            W.busy = b.disabled = false;
            if (r && r.twins && !r.id) { twins = 'seen'; q('[data-twin-box]').innerHTML = twinList(r.twins) + '<label class="sp-sure"><input type="checkbox" data-sure><span>راجعتها، وهذا سداد آخر</span></label>'; q('[data-sure]').focus(); return; }
            W.shut(); toast('أُرسل السداد للموافقة'); if (o.onDone) o.onDone(r);
          }).catch(function (e) { W.busy = b.disabled = false; err.textContent = note(e); });
      };
    }
    load(); return W;
  }

  /* ---------- whoever approves (another person) ---------- */
  function photo(path) {
    var v = w.open('', '_blank');
    return Promise.resolve(w.SSMPDDb.client.storage.from(BUCKET).createSignedUrl(path, 120)).then(function (r) { if (r.error) throw r.error; if (v) { v.opener = null; v.location.href = r.data.signedUrl; } else w.location.assign(r.data.signedUrl); }).catch(function (e) { if (v) v.close(); throw e; });
  }
  function review(id, o) {
    o = o || {}; var W = win('سداد مورد من خارج الخزينة'), token = w.crypto.randomUUID();
    function kv(a, b) { return '<div class="sp-r"><div>' + a + '</div><div class="sp-e">' + b + '</div></div>'; }
    function load() { call('detail', { id: id }).then(function (x) { if (W.el.isConnected) draw(x); }).catch(function (e) { oops(W, e, load); }); }
    function draw(x) {
      W.body.innerHTML = big(esc(x.supplier), x.amount) + '<div>' + kv('دفعه', '<b>' + esc(x.payer_name) + '</b>') + kv('تاريخ الدفع', n(day(x.paid_on))) + kv('سجّله', esc(x.by)) +
        (x.debts || []).map(function (l) { return kv('يسدد ' + debt(l), m(l.amount)); }).join('') + kv('الخزينة', 'لا تتغير') + '</div>' +
        (x.twins && x.twins.length ? twinList(x.twins) : '') + '<button type="button" class="calm-go" data-photo>افتح صورة الفاتورة أو الإيصال</button>' +
        (x.can_review ? '<label data-why-row hidden>سبب الرفض<input class="calm-input" data-why maxlength="200"></label>' : '<p class="sp-mut">' + (x.status !== 'pending' ? (x.status === 'approved' ? 'تمت الموافقة عليه.' : 'سبق رفضه.') : x.mine ? 'أنت من سجّله، ويوافق عليه شخص آخر.' : 'الموافقة ليست متاحة لحسابك.') + '</p>') + '<p class="sp-err" data-err role="alert"></p>';
      var q = function (s) { return W.el.querySelector(s); }, err = q('[data-err]');
      q('[data-photo]').onclick = function () { photo(x.proof).catch(function (e) { err.textContent = note(e); }); };
      if (!x.can_review) { W.foot.hidden = true; return; }
      W.foot.hidden = false; W.foot.innerHTML = '<button type="submit" class="calm-btn primary">موافقة</button><button type="button" class="calm-btn quiet" data-no>رفض</button>';
      function decide(ok, why) {
        if (W.busy) return; W.busy = true; W.foot.querySelectorAll('button').forEach(function (b) { b.disabled = true; }); err.textContent = '';
        rpc('clinic_finance_supplier_command', { p_action: 'review', p_payload: { id: id, approve: ok, note: why }, p_token: token }).then(function () { W.busy = false; W.shut(); toast(ok ? 'تمت الموافقة، وأُضيف المبلغ إلى حساب من دفع' : 'رُفض السداد'); if (o.onDone) o.onDone(); })
          .catch(function (e) { W.busy = false; W.foot.querySelectorAll('button').forEach(function (b) { b.disabled = false; }); err.textContent = note(e); });
      }
      W.form.onsubmit = function (e) { e.preventDefault(); if (!q('[data-why-row]').hidden) { q('[data-no]').click(); return; } decide(true, 'تمت مراجعة الصورة'); };
      q('[data-no]').onclick = function () {
        var r = q('[data-why-row]'), i = q('[data-why]'); if (r.hidden) { r.hidden = false; i.focus(); return; }
        if (i.value.trim().length < 3) { err.textContent = 'اكتب سبب الرفض'; return; } decide(false, i.value.trim());
      };
    }
    load(); return W;
  }
  w.SSMPDSupplierOutside = { open: open, review: review };
})(window, document);
