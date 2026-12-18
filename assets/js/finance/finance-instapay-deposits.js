/* «توريد كاش الوردية بانستاباي» (owner 2026-12-05, mockup docs/ui-references/mockups/shift-instapay-deposit.html @6dc8c330,
   «موافق على التصور، ابدأ التنفيذ»). Server: public.clinic_finance_instapay (20261205470000).
   - cashier(): from «سلّم الوردية» — record one or more InstaPay transfers of the shift cash: account (company, or an owner's account as a
     fallback with a mandatory reason), the account's QR (drawn from its InstaPay payment link) with ⬇ PNG / مشاركة, amount, reference,
     transfer screenshot (mandatory). Lists this shift's transfers with their status.
   - accounts tab «حسابات التحويل» (super admin): add / edit / stop; QR preview from the payment link.
   - report tab «تقرير التوريدات» (super admin / financial manager): period, search, totals, owner balances, Excel + PDF (letterhead).
   Confirmation («اتأكد» / «ما وصلش») lives in «للمراجعة النهاردة» (today-review-inbox.js). Every window has ✕ (rule 10). */
(function (w, d) {
  'use strict';
  var ST = { pending: ['مستني تأكيد', 'wait'], confirmed: ['اتأكد', 'ok'], not_received: ['ما وصلش', 'bad'] };
  var REASONS = ['حساب الشركة مش بيستقبل', 'تخطّى الحد اليومي'];
  var QR_SRC = 'https://cdnjs.cloudflare.com/ajax/libs/qrcodejs/1.0.0/qrcode.min.js';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v){return window.SSMPDMoney.format(v);}
  function when(v) { if (!v) return ''; var x = new Date(v); return isNaN(x) ? '' : x.toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(a, p, token) {
    var c = client(); if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    var args = { p_action: a, p: p || {} }; if (token) args.p_token = token;
    return Promise.resolve(c.rpc('clinic_finance_instapay', args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null; });
  }
  function toast(m, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? 'error' : 'success'); }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function admin() { return (w.SSMPDAuth && w.SSMPDAuth.currentAdmin) || null; }
  function has(roles) { var a = admin(); return !!(a && w.SSMPDRoles && w.SSMPDRoles.hasAnyRole(a, roles)); }
  function badge(s) { var b = ST[s] || [s, 'wait']; return '<em class="ipd-st ' + b[1] + '">' + esc(b[0]) + '</em>'; }

  /* ---------------------------------------------------------------- QR (the repo's existing qrcodejs from cdnjs) */
  var qrLoading = null;
  function loadQR() {
    if (w.QRCode) return Promise.resolve(w.QRCode);
    if (!qrLoading) qrLoading = new Promise(function (ok, no) { var s = d.createElement('script'); s.src = QR_SRC; s.async = true; s.onload = function () { w.QRCode ? ok(w.QRCode) : no(new Error('تعذر تحميل الـQR')); }; s.onerror = function () { qrLoading = null; no(new Error('تعذر تحميل الـQR')); }; d.head.appendChild(s); });
    return qrLoading;
  }
  function drawQR(el, text) {
    if (!el) return Promise.resolve();
    el.innerHTML = '';
    if (!text) { el.innerHTML = '<span class="ipd-noqr">مفيش لينك دفع</span>'; return Promise.resolve(); }
    return loadQR().then(function (Q) { el.innerHTML = ''; new Q(el, { text: text, width: 168, height: 168, correctLevel: Q.CorrectLevel.M }); el.setAttribute('data-ipd-qr-ok', '1'); },
      function () { el.innerHTML = '<span class="ipd-noqr">الـQR مش متاح دلوقتي — استخدم «افتح انستاباي»</span>'; });
  }
  function qrPng(el) { var c = el && el.querySelector('canvas'), i = el && el.querySelector('img'); try { if (c) return c.toDataURL('image/png'); } catch (e) { } return i && i.src && /^data:/.test(i.src) ? i.src : ''; }
  function fileName(name) { return ('QR-' + String(name || 'instapay').replace(/[\\/:*?"<>|\s]+/g, '-')).slice(0, 60) + '.png'; }
  function downloadQR(el, name) {
    var url = qrPng(el); if (!url) { toast('الـQR لسه مش جاهز', true); return false; }
    var a = d.createElement('a'); a.href = url; a.download = fileName(name); d.body.appendChild(a); a.click(); a.remove(); return true;
  }
  function shareQR(el, name, link) {
    var url = qrPng(el), nav = w.navigator || {};
    if (url && nav.canShare && w.File && w.fetch) {
      return w.fetch(url).then(function (r) { return r.blob(); }).then(function (b) {
        var f = new w.File([b], fileName(name), { type: 'image/png' });
        if (nav.canShare({ files: [f] })) return nav.share({ files: [f], title: name, text: link || '' });
        return nav.share ? nav.share({ title: name, url: link || undefined }) : copy(link);
      }).catch(function () { return copy(link); });
    }
    if (nav.share) return Promise.resolve(nav.share({ title: name, url: link || undefined })).catch(function () { return copy(link); });
    return copy(link);
  }
  function copy(text) {
    if (!text) { toast('مفيش لينك للنسخ', true); return Promise.resolve(); }
    var c = w.navigator && w.navigator.clipboard;
    return Promise.resolve(c && c.writeText ? c.writeText(text) : null).then(function () { toast('اتنسخ'); }, function () { toast('انسخ يدوي: ' + text); });
  }

  /* ---------------------------------------------------------------- modal (✕ always) */
  function modal(title, html, cls) {
    var root = d.createElement('div'); root.className = 'modal-backdrop ipd-modal' + (cls ? ' ' + cls : '');
    root.innerHTML = '<section class="modal" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><header class="modal-head"><h3>' + esc(title) +
      '</h3><button type="button" class="modal-close" data-ipd-x aria-label="قفل">×</button></header><div class="ipd-body">' + html + '</div></section>';
    d.body.appendChild(root);
    var close = function () { root.remove(); d.removeEventListener('keydown', onKey); };
    function onKey(e) { if (e.key === 'Escape') close(); }
    d.addEventListener('keydown', onKey);
    root.querySelector('[data-ipd-x]').onclick = close;
    root.addEventListener('click', function (e) { if (e.target === root) close(); });
    return { root: root, body: root.querySelector('.ipd-body'), close: close };
  }
  function status(box, msg) { var s = box.querySelector('[data-ipd-status]'); if (s) { s.textContent = msg || ''; s.hidden = !msg; } }

  /* ---------------------------------------------------------------- the cashier */
  function cashier(opts) {
    opts = opts || {};
    if (d.querySelector('.ipd-cashier')) return Promise.resolve(null);
    return rpc('options').then(function (o) {
      o = o || {};
      if (!o.shift_id) { var m0 = modal('توريد بانستاباي', '<p>لازم تكون فاتح وردية تحصيل علشان تورّد منها.</p><div class="ipd-acts"><button type="button" class="btn" data-ipd-close>تمام</button></div>', 'ipd-cashier'); m0.body.querySelector('[data-ipd-close]').onclick = m0.close; return m0; }
      if (o.ended) { var m1 = modal('توريد بانستاباي', '<p>ورديتك اتقفلت وبتستنى الاستلام — التوريد بيتسجّل قبل «سلّم الوردية».</p><div class="ipd-acts"><button type="button" class="btn" data-ipd-close>تمام</button></div>', 'ipd-cashier'); m1.body.querySelector('[data-ipd-close]').onclick = m1.close; return m1; }
      var accts = o.accounts || [], company = accts.filter(function (a) { return a.kind === 'company'; }), owners = accts.filter(function (a) { return a.kind === 'owner'; });
      var mine = o.mine || [], sent = mine.filter(function (x) { return x.status !== 'not_received'; }).reduce(function (t, x) { return t + (+x.amount || 0); }, 0);
      var list = mine.length ? '<div class="ipd-list">' + mine.map(function (x) {
        return '<div class="ipd-row"><span>' + esc(x.account_kind === 'owner' ? 'مالك: ' + (x.owner || x.account) : x.account) + '<small>رقم العملية ' + esc(x.reference) + ' · ' + esc(when(x.at)) + '</small></span><b dir="ltr">' + money(x.amount) + '</b>' + badge(x.status) + '</div>';
      }).join('') + '</div>' : '';
      var chips = company.map(function (a) { return '<label class="ipd-chip"><input type="radio" name="account" value="' + esc(a.id) + '" required> ' + esc(a.name) + (a.last4 ? ' <bdi dir="ltr">' + esc(a.last4) + '</bdi>' : '') + '</label>'; }).join('') +
        (owners.length ? '<label class="ipd-chip own"><input type="radio" name="account" value="__owner"> حساب مالك (بديل)</label>' : '');
      var html = '<p class="ipd-head">وردية «' + esc(o.register || '') + '» — الكاش اللي في الدرج دلوقتي <b dir="ltr">' + money(o.cash) + '</b>' + (sent ? ' · اتحوّل بانستاباي <b dir="ltr">' + money(sent) + '</b>' : '') + '</p>' + list +
        (accts.length ? '<form class="ipd-form" data-ipd-form autocomplete="off" novalidate>' +
          '<fieldset class="ipd-field" data-ipd-method><legend>طريقة التوريد</legend><div class="ipd-chips"><label class="ipd-chip"><input type="radio" name="method" value="instapay" checked> انستاباي</label><label class="ipd-chip"><input type="radio" name="method" value="bank_cash"> إيداع نقدي في البنك</label></div></fieldset>' +
          '<fieldset class="ipd-field"><legend>الحساب اللي هتحوّل عليه</legend><div class="ipd-chips">' + chips + '</div></fieldset>' +
          '<div class="ipd-owner" data-ipd-owner hidden><label>المالك<select name="owner">' + owners.map(function (a) { return '<option value="' + esc(a.id) + '">' + esc(a.owner || a.name) + ' — ' + esc(a.name) + (a.last4 ? ' ' + esc(a.last4) : '') + '</option>'; }).join('') + '</select></label>' +
          '<div class="ipd-chips">' + REASONS.map(function (r) { return '<label class="ipd-chip"><input type="radio" name="why" value="' + esc(r) + '"> ' + esc(r) + '</label>'; }).join('') + '<label class="ipd-chip"><input type="radio" name="why" value="other"> سبب تاني</label></div>' +
          '<label data-ipd-other hidden>سبب التحويل لحساب المالك<input name="other" maxlength="200"></label><p class="ipd-warn">المبلغ ده مش إيراد بنك: بيتسجّل «جاري الشريك» على المالك ده لحد ما يرجّعه للشركة، ويوصله تنبيه دلوقتي.</p></div>' +
          '<div class="ipd-acct" data-ipd-acct hidden><div class="ipd-qr" data-ipd-qr></div><div class="ipd-meta"><b data-ipd-name></b><small data-ipd-sub></small><small>امسح الـQR بكاميرا الموبايل ← يفتح انستاباي على صفحة الدفع للحساب ده</small>' +
          '<span class="ipd-acts"><a class="btn sm ghost" data-ipd-open target="_blank" rel="noopener noreferrer">افتح انستاباي</a><button type="button" class="btn sm ghost" data-ipd-dl>⬇ حمّل الصورة</button><button type="button" class="btn sm ghost" data-ipd-share>مشاركة</button></span></div></div>' +
          '<p class="ipd-warn" data-ipd-limit hidden></p>' +
          '<label>المبلغ<input name="amount" type="number" min="0.01" step="0.01" max="' + esc(o.cash) + '" required inputmode="decimal"></label>' +
          '<label><span data-ipd-reflabel>رقم العملية</span><input name="reference" required maxlength="40" inputmode="numeric"></label>' +
          '<label><span data-ipd-prooflabel>صورة التحويل (إجباري)</span><input name="proof" type="file" accept="image/*,application/pdf" required></label>' +
          '<p class="ipd-status" data-ipd-status hidden></p><div class="ipd-acts"><button type="submit" class="btn btn-primary">سجّل التحويل</button><button type="button" class="btn" data-ipd-close>رجوع</button></div></form>'
          : '<p class="ipd-warn">مفيش حسابات تحويل متسجّلة لسه — المالك يضيفها من الحسابات ← الإعدادات ← «حسابات التحويل».</p><div class="ipd-acts"><button type="button" class="btn" data-ipd-close>رجوع</button></div>');
      var m = modal('توريد بانستاباي', html, 'ipd-cashier'), f = m.body.querySelector('[data-ipd-form]');
      Array.prototype.forEach.call(m.body.querySelectorAll('[data-ipd-close]'), function (b) { b.onclick = function () { m.close(); if (opts.onClose) opts.onClose(); }; });
      if (!f) return m;
      var byId = {}; accts.forEach(function (a) { byId[a.id] = a; });
      function chosen() { var v = (f.elements.account && f.elements.account.value) || ''; if (v === '__owner') return byId[f.elements.owner.value] || null; return byId[v] || null; }
      var shown = null;
      function sync() {
        var own = f.elements.account.value === '__owner', a = chosen();
        f.querySelector('[data-ipd-owner]').hidden = !own;
        f.querySelector('[data-ipd-other]').hidden = !(own && f.elements.why.value === 'other');
        var bank = f.elements.method && f.elements.method.value === 'bank_cash';   // 20261206620000: cash deposited at the bank counter
        f.querySelector('[data-ipd-reflabel]').textContent = bank ? 'رقم إيصال الإيداع' : 'رقم العملية';
        f.querySelector('[data-ipd-prooflabel]').textContent = bank ? 'صورة إيصال الإيداع (إجباري)' : 'صورة التحويل (إجباري)';
        var box = f.querySelector('[data-ipd-acct]'); box.hidden = !a || bank;
        if (a && shown !== a.id) {
          shown = a.id; box.querySelector('[data-ipd-name]').textContent = (a.kind === 'owner' ? 'مالك: ' + (a.owner || '') + ' — ' : '') + a.name;
          box.querySelector('[data-ipd-sub]').textContent = [a.provider, a.last4 ? 'آخر 4 ' + a.last4 : '', a.daily_limit ? 'الحد اليومي ' + money(a.daily_limit) : ''].filter(Boolean).join(' · ');
          var op = box.querySelector('[data-ipd-open]'); op.hidden = !a.pay_link; if (a.pay_link) op.href = a.pay_link;
          drawQR(box.querySelector('[data-ipd-qr]'), a.pay_link);
        }
        var lim = f.querySelector('[data-ipd-limit]'), amt = +f.elements.amount.value || 0;
        if (a && a.daily_limit && (+a.today || 0) + amt > +a.daily_limit) { lim.hidden = false; lim.textContent = 'التحويلات النهارده على الحساب ده هتعدّي الحد اليومي (' + money(a.daily_limit) + ') — حوّل الباقي على حساب تاني.'; }
        else lim.hidden = true;
      }
      f.addEventListener('change', sync); f.addEventListener('input', sync);
      f.querySelector('[data-ipd-dl]').onclick = function () { var a = chosen(); if (a) downloadQR(f.querySelector('[data-ipd-qr]'), a.name); };
      f.querySelector('[data-ipd-share]').onclick = function () { var a = chosen(); if (a) shareQR(f.querySelector('[data-ipd-qr]'), a.name, a.pay_link); };
      var token = uuid(), busy = false;
      f.onsubmit = function (e) {
        e.preventDefault(); if (busy) return;
        var a = chosen(), amt = +f.elements.amount.value, ref = (f.elements.reference.value || '').trim(), file = f.elements.proof.files && f.elements.proof.files[0];
        var why = f.elements.account.value === '__owner' ? (f.elements.why.value === 'other' ? (f.elements.other.value || '').trim() : f.elements.why.value) : '';
        if (!a) return status(m.body, 'اختار الحساب اللي حوّلت عليه');
        if (a.kind === 'owner' && (why || '').length < 3) return status(m.body, 'اكتب ليه حوّلت لحساب مالك');
        if (!(amt > 0)) return status(m.body, 'اكتب المبلغ');
        if (amt > (+o.cash || 0)) return status(m.body, 'المبلغ أكبر من الكاش اللي في الدرج (' + money(o.cash) + ')');
        if (f.elements.method && f.elements.method.value === 'bank_cash' && a.kind !== 'company') return status(m.body, 'الإيداع النقدي في البنك لحساب الشركة البنكي بس');
        if (ref.replace(/\D/g, '').length < 4 && ref.length < 4) return status(m.body, f.elements.method && f.elements.method.value === 'bank_cash' ? 'اكتب رقم إيصال الإيداع' : 'اكتب رقم العملية من رسالة انستاباي');
        if (!file) return status(m.body, 'صورة التحويل إجباري');
        if (file.size > 10 * 1024 * 1024) return status(m.body, 'الصورة أكبر من ١٠ ميجا');
        busy = true; status(m.body, 'جاري رفع الصورة…');
        var me = o.me || (admin() && admin().id), ext = (/\.([a-z0-9]{2,5})$/i.exec(file.name || '') || [0, file.type === 'application/pdf' ? 'pdf' : 'jpg'])[1].toLowerCase();
        var path = o.workspace_id + '/' + me + '/instapay-' + token + '.' + ext;
        Promise.resolve(client().storage.from('payment-proofs').upload(path, file, { upsert: true, contentType: file.type || undefined })).then(function (r) {
          if (r && r.error) throw new Error('تعذر رفع الصورة — جرّب تاني');
          status(m.body, 'جاري التسجيل…');
          return rpc('create', { shift_id: o.shift_id, account_id: a.id, amount: amt, reference: ref, proof_path: path, reason: why, method: (f.elements.method && f.elements.method.value) || 'instapay' }, token);
        }).then(function (row) {
          toast('اتسجّل التحويل ' + money(row.amount) + ' — مستني تأكيد الحسابات');
          m.close(); if (w.SSMPDShiftReminder && w.SSMPDShiftReminder.refresh) w.SSMPDShiftReminder.refresh();
          if (opts.onDone) opts.onDone(row); else cashier(opts);
        }, function (err) { status(m.body, err.message); }).then(function () { busy = false; });
      };
      sync();
      return m;
    }).catch(function (e) { toast(e.message || 'تعذر فتح التوريد', true); return null; });
  }

  /* ---------------------------------------------------------------- «حسابات التحويل» (super admin) */
  function accountsPanel(host) {
    host.innerHTML = '<p class="rse-note">جاري التحميل…</p>';
    return rpc('accounts').then(function (r) {
      var rows = (r.accounts || []).map(function (a) {
        return '<tr><td>' + (a.kind === 'owner' ? 'مالك' : 'شركة') + '</td><td>' + esc(a.name) + (a.owner ? '<small> — ' + esc(a.owner) + '</small>' : '') + '</td><td>' + esc(a.provider) + '</td><td dir="ltr">' + esc([a.ipa, a.number].filter(Boolean).join(' · ')) +
          '</td><td dir="ltr" class="ipd-link">' + esc(a.pay_link ? a.pay_link.replace(/^https:\/\//, '').slice(0, 26) + (a.pay_link.length > 34 ? '…' : '') : '—') + '</td><td dir="ltr">' + (a.daily_limit ? money(a.daily_limit) : '—') +
          '</td><td>' + (a.active ? '<em class="ipd-st ok">مفعّل</em>' : '<em class="ipd-st bad">موقوف</em>') + '</td><td><button type="button" class="btn sm ghost" data-ipd-edit="' + esc(a.id) + '">تعديل</button></td></tr>';
      }).join('');
      host.innerHTML = '<div class="ipd-panel"><div class="ipd-top"><div><h3>حسابات التحويل</h3><p class="rse-note">الحسابات اللي الموظفين بيوردوا عليها بانستاباي. الموظف بيشوف الاسم وآخر 4 أرقام والـQR بس. كل تعديل بيتسجّل.</p></div><button type="button" class="btn btn-primary" data-ipd-new>+ حساب جديد</button></div>' +
        (rows ? '<div class="ipd-scroll"><table class="ipd-table"><thead><tr><th>النوع</th><th>الاسم</th><th>البنك / المحفظة</th><th>عنوان الدفع / الرقم</th><th>لينك الدفع</th><th>الحد اليومي</th><th>الحالة</th><th></th></tr></thead><tbody>' + rows + '</tbody></table></div>' : '<p class="rse-note">مفيش حسابات لسه — دوس «+ حساب جديد».</p>') +
        '<p class="rse-note">الـQR بيتعمل أوتوماتيك من «لينك الدفع» اللي بتنسخه مرة واحدة من تطبيق انستاباي (مشاركة لينك الدفع). لازم يبدأ بـ https://</p></div>';
      host.querySelector('[data-ipd-new]').onclick = function () { accountForm(null, r, function () { accountsPanel(host); }); };
      Array.prototype.forEach.call(host.querySelectorAll('[data-ipd-edit]'), function (b) { b.onclick = function () { var a = (r.accounts || []).find(function (x) { return x.id === b.getAttribute('data-ipd-edit'); }); accountForm(a, r, function () { accountsPanel(host); }); }; });
    }).catch(function (e) { host.innerHTML = '<p class="rse-note">' + esc(e.message) + '</p>'; });
  }
  function accountForm(a, r, after) {
    a = a || { kind: 'company', ledger_code: '1112', active: true };
    var html = '<form class="ipd-form" data-ipd-acc novalidate>' +
      '<fieldset class="ipd-field"><legend>النوع</legend><div class="ipd-chips"><label class="ipd-chip"><input type="radio" name="kind" value="company"' + (a.kind === 'company' ? ' checked' : '') + (a.id ? ' disabled' : '') + '> شركة</label><label class="ipd-chip"><input type="radio" name="kind" value="owner"' + (a.kind === 'owner' ? ' checked' : '') + (a.id ? ' disabled' : '') + '> مالك</label></div></fieldset>' +
      '<label>الاسم<input name="name" required maxlength="80" value="' + esc(a.name || '') + '"></label>' +
      '<label data-ipd-k="company">يتقيّد على<select name="ledger_code"><option value="1112"' + (a.ledger_code === '1112' ? ' selected' : '') + '>البنك (1112)</option><option value="1115"' + (a.ledger_code === '1115' ? ' selected' : '') + '>المحافظ والتحويلات (1115)</option></select></label>' +
      '<label data-ipd-k="owner">المالك (حساب الشريك)<select name="partner_id"><option value="">اختار</option>' + (r.partners || []).map(function (p) { return '<option value="' + esc(p.id) + '"' + (a.partner_id === p.id ? ' selected' : '') + '>' + esc(p.name) + ' (' + esc(p.account) + ')</option>'; }).join('') + '</select></label>' +
      '<label data-ipd-k="owner">التنبيه والتأكيد يروحوا لـ<select name="notify_admin"><option value="">السوبر أدمن</option>' + (r.admins || []).map(function (p) { return '<option value="' + esc(p.id) + '"' + (a.notify_admin === p.id ? ' selected' : '') + '>' + esc(p.name) + '</option>'; }).join('') + '</select></label>' +
      '<label>البنك أو المحفظة<input name="provider" maxlength="80" value="' + esc(a.provider || '') + '"></label>' +
      '<label>عنوان الدفع IPA (اختياري)<input name="ipa" dir="ltr" maxlength="80" value="' + esc(a.ipa || '') + '"></label>' +
      '<label>رقم الموبايل / الحساب (اختياري)<input name="number" dir="ltr" maxlength="40" value="' + esc(a.number || '') + '"></label>' +
      '<label>لينك الدفع من انستاباي<input name="pay_link" dir="ltr" maxlength="300" placeholder="https://ipn.eg/S/…" value="' + esc(a.pay_link || '') + '"></label>' +
      '<div class="ipd-acct"><div class="ipd-qr" data-ipd-qr></div><div class="ipd-meta"><b>الـQR من اللينك</b><small>اتأكد إنه بيفتح انستاباي بكاميرا موبايلك قبل الحفظ</small><span class="ipd-acts"><button type="button" class="btn sm ghost" data-ipd-dl>⬇ حمّل الصورة</button><button type="button" class="btn sm ghost" data-ipd-share>مشاركة</button></span></div></div>' +
      '<label>الحد اليومي (اختياري)<input name="daily_limit" type="number" min="1" step="1" dir="ltr" value="' + esc(a.daily_limit || '') + '"></label>' +
      '<label class="ipd-check"><input type="checkbox" name="active"' + (a.active !== false ? ' checked' : '') + '> مفعّل</label>' +
      '<p class="ipd-status" data-ipd-status hidden></p><div class="ipd-acts"><button type="submit" class="btn btn-primary">احفظ</button><button type="button" class="btn" data-ipd-close>رجوع</button></div></form>';
    var m = modal(a.id ? 'تعديل حساب تحويل' : 'حساب جديد', html), f = m.body.querySelector('form');
    m.body.querySelector('[data-ipd-close]').onclick = m.close;
    var last = null;
    function kind() { var c = f.querySelector('input[name=kind]:checked'); return c ? c.value : a.kind; }
    function sync() {
      Array.prototype.forEach.call(f.querySelectorAll('[data-ipd-k]'), function (el) { el.hidden = el.getAttribute('data-ipd-k') !== kind(); });
      var link = (f.elements.pay_link.value || '').trim(); if (link !== last) { last = link; drawQR(f.querySelector('[data-ipd-qr]'), /^https:\/\/\S{6,}$/.test(link) ? link : ''); }
    }
    f.addEventListener('input', sync); f.addEventListener('change', sync); sync();
    f.querySelector('[data-ipd-dl]').onclick = function () { downloadQR(f.querySelector('[data-ipd-qr]'), f.elements.name.value); };
    f.querySelector('[data-ipd-share]').onclick = function () { shareQR(f.querySelector('[data-ipd-qr]'), f.elements.name.value, f.elements.pay_link.value.trim()); };
    f.onsubmit = function (e) {
      e.preventDefault();
      var p = { id: a.id || null, kind: kind(), name: f.elements.name.value.trim(), provider: f.elements.provider.value.trim(), ipa: f.elements.ipa.value.trim(), number: f.elements.number.value.trim(),
        pay_link: f.elements.pay_link.value.trim(), daily_limit: f.elements.daily_limit.value, active: f.elements.active.checked };
      if (p.kind === 'owner') { p.partner_id = f.elements.partner_id.value; p.notify_admin = f.elements.notify_admin.value; } else p.ledger_code = f.elements.ledger_code.value;
      if (p.name.length < 2) return status(m.body, 'اكتب اسم الحساب');
      if (p.kind === 'owner' && !p.partner_id) return status(m.body, 'اختار المالك');
      if (p.pay_link && !/^https:\/\/\S{6,}$/.test(p.pay_link)) return status(m.body, 'لينك الدفع لازم يبدأ بـ https://');
      if (!p.pay_link && !p.ipa && !p.number) return status(m.body, 'اكتب لينك الدفع أو عنوان الدفع أو الرقم');
      rpc('account_save', p).then(function () { toast('اتحفظ'); m.close(); after(); }, function (err) { status(m.body, err.message); });
    };
  }

  /* ---------------------------------------------------------------- «تقرير التوريدات» (super admin / financial manager) */
  var rep = { from: '', to: '', q: '', data: null };
  function reportRows(D) {
    var q = (rep.q || '').trim().toLowerCase();
    return (D.rows || []).filter(function (x) { if (!q) return true; return [x.by, x.reference, x.account, x.owner, x.register, String(x.amount)].join(' ').toLowerCase().indexOf(q) >= 0; });
  }
  function reportTable(rows) {
    return { head: ['التاريخ والوقت', 'الموظف', 'الوردية', 'المبلغ', 'الحساب', 'رقم العملية', 'الحالة', 'أكّد'],
      rows: rows.map(function (x) { return [when(x.at), x.by || '', x.register || '', +x.amount || 0, x.account_kind === 'owner' ? 'مالك: ' + (x.owner || x.account) + (x.reason ? ' — ' + x.reason : '') : x.account, x.reference, (ST[x.status] || [x.status])[0], x.reviewed_by || '']; }) };
  }
  function reportPanel(host) {
    var today = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' });
    if (!rep.to) { rep.to = today; var t = new Date(today + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() - 6); rep.from = t.toISOString().slice(0, 10); }
    host.innerHTML = '<p class="rse-note">جاري التحميل…</p>';
    return rpc('report', { from: rep.from, to: rep.to }).then(function (D) { rep.data = D; paintReport(host); }).catch(function (e) { host.innerHTML = '<p class="rse-note">' + esc(e.message) + '</p>'; });
  }
  function paintReport(host) {
    var D = rep.data || {}, rows = reportRows(D), sum = function (fn) { return rows.filter(fn).reduce(function (t, x) { return t + (+x.amount || 0); }, 0); };
    var byEmp = {}, byAcc = {}; rows.forEach(function (x) { byEmp[x.by] = (byEmp[x.by] || 0) + (+x.amount || 0); var k = x.account_kind === 'owner' ? 'مالك: ' + (x.owner || x.account) : x.account; byAcc[k] = (byAcc[k] || 0) + (+x.amount || 0); });
    var kv = function (o) { return Object.keys(o).map(function (k) { return '<div class="ipd-row"><span>' + esc(k) + '</span><b dir="ltr">' + money(o[k]) + '</b></div>'; }).join('') || '<p class="rse-note">—</p>'; };
    var T = reportTable(rows);
    host.innerHTML = '<div class="ipd-panel"><div class="ipd-top"><div><h3>تقرير التوريدات</h3><p class="rse-note">كل تحويلات انستاباي من الورديات في الفترة.</p></div></div>' +
      '<form class="ipd-bar" data-ipd-period><label>التوريدات من يوم<input type="date" name="from" value="' + esc(rep.from) + '"></label><label>لحد يوم<input type="date" name="to" value="' + esc(rep.to) + '"></label><button type="submit" class="btn">عرض</button>' +
      '<input type="search" data-ipd-q placeholder="دوّر: موظف / رقم عملية / مبلغ / حساب" aria-label="بحث" value="' + esc(rep.q) + '"><button type="button" class="btn sm ghost" data-ipd-xls>Excel</button><button type="button" class="btn sm ghost" data-ipd-pdf>PDF</button></form>' +
      '<div class="ipd-kpis"><div class="ipd-kpi"><small>لحسابات الشركة</small><b dir="ltr">' + money(sum(function (x) { return x.account_kind === 'company' && x.status !== 'not_received'; })) + '</b></div>' +
      '<div class="ipd-kpi"><small>لحسابات الملاك</small><b dir="ltr">' + money(sum(function (x) { return x.account_kind === 'owner' && x.status !== 'not_received'; })) + '</b></div>' +
      '<div class="ipd-kpi"><small>مستني تأكيد</small><b dir="ltr">' + money(sum(function (x) { return x.status === 'pending'; })) + '</b></div>' +
      '<div class="ipd-kpi"><small>ما وصلش</small><b dir="ltr">' + money(sum(function (x) { return x.status === 'not_received'; })) + '</b></div></div>' +
      '<div class="ipd-scroll"><table class="ipd-table" data-ipd-table><thead><tr>' + T.head.map(function (h) { return '<th>' + esc(h) + '</th>'; }).join('') + '<th>صورة</th></tr></thead><tbody>' +
      (rows.length ? rows.map(function (x, i) { var r = T.rows[i]; return '<tr><td>' + esc(r[0]) + '</td><td>' + esc(r[1]) + '</td><td>' + esc(r[2]) + '</td><td dir="ltr">' + money(r[3]) + '</td><td>' + esc(r[4]) + '</td><td dir="ltr">' + esc(r[5]) + '</td><td>' + badge(x.status) + '</td><td>' + esc(r[7]) + '</td><td><button type="button" class="btn sm ghost" data-ipd-proof="' + esc(x.proof_path) + '">صورة</button></td></tr>'; }).join('')
        : '<tr><td colspan="9">مفيش توريدات في الفترة دي</td></tr>') + '</tbody></table></div>' +
      '<div class="ipd-grid"><div><h4>لكل موظف</h4>' + kv(byEmp) + '</div><div><h4>لكل حساب</h4>' + kv(byAcc) + '</div><div><h4>رصيد عند المالك (اتحوّل له ولسه مارجعش)</h4>' +
      ((D.owners || []).map(function (o) { var held = Math.max(0, -(+o.balance || 0)); return '<div class="ipd-row"><span>' + esc(o.name) + '<small>اتحوّل له بانستاباي ' + money(o.transferred) + '</small></span><b dir="ltr">' + money(held) + '</b></div>'; }).join('') || '<p class="rse-note">—</p>') +
      '<p class="rse-note">الرجوع للشركة بيتسجّل من «حساب الشريك» ← «توريد من الشريك».</p></div></div></div>';
    host.querySelector('[data-ipd-period]').onsubmit = function (e) { e.preventDefault(); rep.from = this.elements.from.value; rep.to = this.elements.to.value; reportPanel(host); };
    var q = host.querySelector('[data-ipd-q]'); q.oninput = function () { rep.q = q.value; var pos = q.selectionStart; paintReport(host); var n = host.querySelector('[data-ipd-q]'); n.focus(); try { n.setSelectionRange(pos, pos); } catch (er) { } };
    host.querySelector('[data-ipd-xls]').onclick = function () { excel(T); };
    host.querySelector('[data-ipd-pdf]').onclick = function () { try { pdf(T); } catch (er) { toast(er.message, true); } };
    Array.prototype.forEach.call(host.querySelectorAll('[data-ipd-proof]'), function (b) { b.onclick = function () { if (w.SSMPDPaymentProof && w.SSMPDPaymentProof.open) w.SSMPDPaymentProof.open(b.getAttribute('data-ipd-proof')); }; });
  }
  function excel(T) {
    /* item 17: Excel library on demand — wait for it once; if it can't load, the CSV below is used as before */if(!(w.XLSX&&w.XLSX.utils)&&w.SSMPDXlsx&&!excel.__wait){excel.__wait=1;var __go=function(){excel(T);excel.__wait=0;};w.SSMPDXlsx.ready().then(__go,__go);return 'xlsx';}
    var name = 'تقرير التوريدات ' + rep.from + ' — ' + rep.to;
    if (w.XLSX && w.XLSX.utils) { var ws = w.XLSX.utils.aoa_to_sheet([T.head].concat(T.rows)), wb = w.XLSX.utils.book_new(); wb.Workbook = { Views: [{ RTL: true }] }; w.XLSX.utils.book_append_sheet(wb, ws, 'التوريدات'); w.XLSX.writeFile(wb, name + '.xlsx'); return 'xlsx'; }
    var csv = '﻿' + [T.head].concat(T.rows).map(function (r) { return r.map(function (v) { return '"' + String(v).replace(/"/g, '""') + '"'; }).join(','); }).join('\r\n');
    var a = d.createElement('a'); a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8' })); a.download = name + '.csv'; d.body.appendChild(a); a.click(); a.remove(); return 'csv';
  }
  function pdf(T) {
    var P = w.SSMPDPrint; if (!P) throw new Error('ملف الطباعة غير محمّل'); var e = P.esc, title = 'تقرير التوريدات';
    var body = '<table class="mv"><thead><tr>' + T.head.map(function (h) { return '<th>' + e(h) + '</th>'; }).join('') + '</tr></thead><tbody>' + T.rows.map(function (r) { return '<tr>' + r.map(function (v) { return '<td>' + (typeof v === 'number' ? '<bdi class="ltr">' + e(P.money(v)) + '</bdi>' : e(v)) + '</td>'; }).join('') + '</tr>'; }).join('') + '</tbody></table>';
    var css = '<style>.ipp table.mv{width:100%;border-collapse:collapse;font-size:9.5px}.ipp th,.ipp td{border:1px solid #c7d0e6;padding:3px 4px;text-align:center}.ipp th{background:#0F369D;color:#fff}.ipp .meta{margin:6px 0 10px;font-size:11px}</style>';
    var win = P.blank(); P.open(P.documentHtml(title, P.flow(css + '<div class="ipp">' + P.title(title) + '<div class="meta">من <bdi class="ltr">' + e(rep.from) + '</bdi> إلى <bdi class="ltr">' + e(rep.to) + '</bdi> · عدد السطور: <bdi class="ltr">' + T.rows.length + '</bdi></div>' + body + '</div>')), win); return win;
  }

  /* ---------------------------------------------------------------- accounting tabs (SSMPDFinanceControls layer, like partner-accounts.js) */
  var prior = w.SSMPDFinanceControls;
  if (prior && prior.panel) {
    w.SSMPDFinanceControls = Object.assign({}, prior, { panel: function (tab, dd, h) {
      if (tab === 'instapay-accounts') { setTimeout(function () { var el = d.querySelector('[data-ipd-accounts]'); if (el) accountsPanel(el); }, 0); return '<div class="rse ipd" data-ipd-accounts><p class="rse-note">جاري التحميل…</p></div>'; }
      if (tab === 'instapay-report') { setTimeout(function () { var el = d.querySelector('[data-ipd-report]'); if (el) reportPanel(el); }, 0); return '<div class="rse ipd" data-ipd-report><p class="rse-note">جاري التحميل…</p></div>'; }
      return prior.panel(tab, dd, h);
    } });
  }

  w.SSMPDInstapay = { cashier: cashier, accountsPanel: accountsPanel, reportPanel: reportPanel, drawQR: drawQR, canAccounts: function () { return has(['super_admin']); },
    canReport: function () { return has(['super_admin', 'financial_manager']); }, _reportTable: reportTable, _rep: rep };
})(window, document);
