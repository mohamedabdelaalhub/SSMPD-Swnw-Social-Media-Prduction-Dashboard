/* «خدمة شاملة / غير شاملة الأدوية والمستلزمات» (owner 2026-12-06 «ابدأ» on docs/ui-references/mockups/service-supplies-included.html).
   Server: public.clinic_reception_supplies_mode (20261206650000).
   * Execute window (reception-services.js «تنفيذ»): SSMPDSuppliesMode.attach(root, context, order) shows the service's mode:
     «غير شاملة» (default — supplies billed at the stock sale price) / «شاملة» (from the accounts) / the per-visit request state,
     and «اطلب «شاملة» حسب لايحة المريض» → reason (the price list) → «ابعت للمدير المالي». Until approved the service is billed
     «غير شاملة». Only while the service is not executed.
   * Accounts: «الأدوية والمستلزمات في الخدمات» next to «+ إضافة خدمة» (الحسابات ← الخدمات والتسعير): every service with
     «شاملة / غير شاملة», search by typing, the accounts switch it (others read only). ✕ / Esc close.
   * The decision on a request: «للمراجعة النهاردة» (today-review-inbox.js, source 'supplies_mode'). */
(function (w, d) {
  'use strict';
  if (w.SSMPDSuppliesMode) return;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, ''); }
  function rpc(ws, action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_supplies_mode', { p_workspace: ws || null, p_action: action, p_payload: payload || {} }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r && r.data; });
  }
  function toast(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m); }
  function css() {
    if (d.getElementById('sm-css')) return;
    var s = d.createElement('style'); s.id = 'sm-css';
    s.textContent = '.sm-box{border:1px solid #E3E8F2;border-radius:12px;padding:10px 12px;margin:0 0 10px;display:grid;gap:8px;background:#fff}' +
      '.sm-row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.sm-chip{border-radius:999px;padding:2px 10px;font-size:12.5px;font-weight:700}' +
      '.sm-inc{background:#EFFBFC;color:#007E88}.sm-bill{background:#FFF4EE;color:#C2410C}.sm-wait{background:#F1F2F4;color:#5B6676}' +
      '.sm-note{margin:0;font-size:12.5px;color:#5B6676}.sm-err{margin:0;color:#D0402A;font-size:13px}.sm-form{display:grid;gap:6px}' +
      '.sm-form textarea{border:1px solid #D5DEEE;border-radius:10px;padding:8px;font:inherit}.sm-acts{display:flex;gap:8px;flex-wrap:wrap}' +
      '.sm-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:1200;padding:16px}' +
      '.sm-modal{background:#fff;border-radius:16px;max-width:720px;width:100%;max-height:88vh;overflow:auto;box-shadow:0 20px 60px rgba(22,33,46,.25)}' +
      '.sm-head{display:flex;align-items:center;gap:8px;padding:12px 16px;border-bottom:1px solid #E3E8F2}.sm-head h3{margin:0;flex:1;font-size:16px;color:#0F369D}' +
      '.sm-x{width:34px;height:34px;border-radius:50%;border:1px solid #E3E8F2;background:#fff;cursor:pointer}.sm-body{padding:12px 16px;display:grid;gap:10px}' +
      '.sm-q{border:1px solid #D5DEEE;border-radius:10px;padding:8px 10px;font:inherit}.sm-list{display:grid;gap:6px}' +
      '.sm-item{display:flex;gap:8px;align-items:center;border:1px solid #EEF1F6;border-radius:10px;padding:8px 10px}.sm-item b{flex:1;min-width:0}' +
      '.sm-item small{color:#5B6676}.sm-kpis{display:flex;gap:8px;flex-wrap:wrap}.sm-kpi{background:#F7F9FC;border-radius:10px;padding:6px 10px;font-size:13px}';
    d.head.appendChild(s);
  }

  /* ---------- the execute window ---------- */
  function stateHtml(st) {
    if (!st) return '<p class="sm-note">جاري التحميل…</p>';
    var rq = st.request, chip, note = '', btn = '';
    /* «من نص قايمة الأسعار» (د. دينا 2026-12-07, mig 20261206670000): the text of the visit's price list decides first */
    if (st.text_included) { chip = '<span class="sm-chip sm-inc" data-sm-mode="text">شاملة الأدوية والمستلزمات (من نص قايمة الأسعار)</span>'; note = (st.price_text ? 'الخدمة في القايمة: «' + esc(st.price_text) + '». ' : '') + 'الأصناف بتتصرف بالتكلفة والمريض بيدفع الخدمة بس.'; }
    else if (st.service_included) { chip = '<span class="sm-chip sm-inc" data-sm-mode="service">شاملة الأدوية والمستلزمات</span>'; note = 'الخدمة دي معلّمة «شاملة» من الحسابات: الأصناف بتتصرف بالتكلفة والمريض بيدفع الخدمة بس.'; }
    else if (rq && rq.status === 'approved') { chip = '<span class="sm-chip sm-inc" data-sm-mode="approved">شاملة — موافقة المدير المالي ✓</span>'; note = 'الزيارة دي بس: الأصناف بتتصرف بالتكلفة والمريض بيدفع الخدمة بس.'; }
    else if (rq && rq.status === 'pending') { chip = '<span class="sm-chip sm-wait" data-sm-mode="pending">مستني موافقة المدير المالي على «شاملة»</span>'; note = 'لحد ما يوافق، الخدمة بتتحاسب «غير شاملة» — الأصناف بسعر البيع.'; }
    else {
      chip = '<span class="sm-chip sm-bill" data-sm-mode="not_included">غير شاملة — الأدوية والمستلزمات بسعر البيع</span>';
      note = 'كل صنف ليه سعر بيع في المخزن بيتحاسب على المريض.' + (rq && rq.status === 'rejected' ? ' طلب «شاملة» اترفض' + (rq.note ? ': ' + esc(rq.note) : '') + '.' : '');
      if (st.can_request) btn = '<button type="button" class="btn" data-sm-ask>اطلب «شاملة» حسب لايحة المريض</button>';
    }
    return '<div class="sm-row">' + chip + btn + '</div><p class="sm-note">' + note + '</p>';
  }
  function attach(root, c, o) {
    if (!root || root.__sm || !o || !o.id) return; var form = root.querySelector('form'); if (!form) return;
    if (!(c && c.data && c.data.workspace && c.data.workspace.mode === 'live')) return;
    root.__sm = true; css();
    var box = d.createElement('div'); box.className = 'sm-box'; box.setAttribute('data-sm-box', ''); box.setAttribute('aria-live', 'polite');
    var first = form.firstElementChild; if (first && first.tagName === 'P') first.after(box); else form.insertBefore(box, form.firstChild);
    var st = null, ws = c.workspace;
    function paint(err) {
      box.innerHTML = stateHtml(st) + (err ? '<p class="sm-err" role="alert">' + esc(err) + '</p>' : '');
      var ask = box.querySelector('[data-sm-ask]'); if (ask) ask.onclick = askForm;
    }
    function load() { return rpc(ws, 'order', { order_id: o.id }).then(function (v) { st = v; paint(); }, function (e) { st = { can_request: false }; paint(e && e.message); }); }
    function askForm() {
      box.innerHTML = stateHtml(st) + '<div class="sm-form" data-sm-form><label><span>اللايحة اللي المريض بيتعامل بيها / السبب <b>*</b></span>' +
        '<textarea name="sm_reason" rows="2" maxlength="300" aria-label="اللايحة أو السبب لطلب شاملة" placeholder="مثلاً: لايحة عقد شركة … — الخدمة شاملة الأدوية والمستلزمات"></textarea></label>' +
        '<p class="sm-err" data-sm-err role="alert" hidden></p><div class="sm-acts"><button type="button" class="btn btn-primary" data-sm-send>ابعت للمدير المالي</button>' +
        '<button type="button" class="btn" data-sm-cancel>رجوع</button></div></div>';
      var f = box.querySelector('[data-sm-form]'), err = f.querySelector('[data-sm-err]');
      f.querySelector('[data-sm-cancel]').onclick = function () { paint(); };
      f.querySelector('[data-sm-send]').onclick = function () {
        var why = String(f.querySelector('textarea').value || '').trim();
        if (why.length < 3) { err.textContent = 'اكتب اللايحة أو السبب (٣ حروف على الأقل)'; err.hidden = false; return; }
        var b = this; b.disabled = true;
        rpc(ws, 'request', { order_id: o.id, reason: why }).then(function () { toast('اتبعت طلب «شاملة» للمدير المالي'); return load(); },
          function (e) { err.textContent = e && e.message || 'حصل خطأ'; err.hidden = false; b.disabled = false; });
      };
      try { f.querySelector('textarea').focus(); } catch (e) {}
    }
    paint(); return load();
  }

  /* ---------- the accounts window ---------- */
  var acc = { el: null, rows: [], q: '', canSet: false, counts: {} };
  function accBody() {
    var q = norm(acc.q), rows = acc.rows.filter(function (r) { return !q || norm(r.name + ' ' + (r.department || '')).indexOf(q) !== -1; });
    return '<div class="sm-kpis"><span class="sm-kpi">شاملة: <b>' + (acc.counts.included || 0) + '</b></span><span class="sm-kpi">غير شاملة: <b>' + (acc.counts.not_included || 0) + '</b></span></div>' +
      (rows.length ? '<div class="sm-list">' + rows.map(function (r) {
        return '<div class="sm-item" data-sm-svc="' + esc(r.id) + '"><b>' + esc(r.name) + '<br><small>' + esc(r.department || '') + (r.supplies ? ' · ' + r.supplies + ' صنف في مكوناتها' : '') + '</small></b>' +
          '<span class="sm-chip ' + (r.included || r.by_text ? 'sm-inc' : 'sm-bill') + '" data-sm-state="' + (r.by_text ? 'text' : r.included ? 'manual' : 'not') + '">' + (r.by_text ? 'شاملة (من نص قايمة سونو)' : r.included ? 'شاملة' : 'غير شاملة') + '</span>' +
          (acc.canSet && !r.by_text ? '<button type="button" class="btn" data-sm-toggle="' + esc(r.id) + '" data-sm-to="' + (!r.included) + '">' + (r.included ? 'خليها غير شاملة' : 'علّمها شاملة') + '</button>' : '') + '</div>';
      }).join('') + '</div>' : '<p class="sm-note">مفيش خدمات بالاسم ده.</p>') +
      '<p class="sm-note">الخدمة اللي اسمها في قايمة الأسعار فيه «شامل/شاملة المستلزمات أو الأدوية» بتبقى شاملة لوحدها (قايمة سونو هنا؛ وقايمة الشركة أو التأمين للزيارة اللي متسعّرة بيها). غير كده الافتراضي «غير شاملة»: كل صنف ليه سعر بيع بيتحاسب على المريض. «شاملة»: الأصناف بالتكلفة والمريض بيدفع الخدمة بس، إلا الصنف المستثنى. ' +
      (acc.canSet ? '' : 'التعليم للحسابات بس.') + '</p>';
  }
  function accDraw() {
    if (!acc.el) return; acc.el.querySelector('[data-sm-body-list]').innerHTML = accBody();
    acc.el.querySelectorAll('[data-sm-toggle]').forEach(function (b) {
      b.onclick = function () { b.disabled = true; rpc(null, 'set', { service_id: b.getAttribute('data-sm-toggle'), included: b.getAttribute('data-sm-to') === 'true' }).then(function () { return accLoad(); }, function (e) { toast(e && e.message || 'حصل خطأ'); b.disabled = false; }); };
    });
  }
  function accLoad() { return rpc(null, 'services', {}).then(function (v) { acc.rows = (v && v.rows) || []; acc.canSet = !!(v && v.can_set); acc.counts = (v && v.counts) || {}; accDraw(); }, function (e) { if (acc.el) acc.el.querySelector('[data-sm-body-list]').innerHTML = '<p class="sm-err" role="alert">' + esc(e && e.message || 'تعذر التحميل') + '</p>'; }); }
  function accKey(e) { if (e.key === 'Escape') accClose(); }
  function accClose() { if (!acc.el) return; acc.el.remove(); acc.el = null; d.removeEventListener('keydown', accKey); }
  function openAccounts() {
    accClose(); css(); acc.q = '';
    var el = d.createElement('div'); el.className = 'sm-back'; el.setAttribute('data-sm-accounts', '');
    el.innerHTML = '<div class="sm-modal" role="dialog" aria-modal="true" aria-labelledby="sm-acc-title"><div class="sm-head"><h3 id="sm-acc-title">الأدوية والمستلزمات في الخدمات — شاملة / غير شاملة</h3>' +
      '<button type="button" class="sm-x" data-sm-close aria-label="قفل">✕</button></div><div class="sm-body"><input type="search" class="sm-q" data-sm-q aria-label="دوّر على خدمة في شاملة / غير شاملة" placeholder="اكتب اسم الخدمة أو القسم">' +
      '<div data-sm-body-list><p class="sm-note">جاري التحميل…</p></div></div></div>';
    el.addEventListener('click', function (e) { if (e.target === el) accClose(); });
    el.querySelector('[data-sm-close]').onclick = accClose;
    el.querySelector('[data-sm-q]').oninput = function () { acc.q = this.value; accDraw(); };
    d.body.appendChild(el); acc.el = el; d.addEventListener('keydown', accKey);
    return accLoad();
  }
  function decorate() {
    var add = d.getElementById('acc-add-service');
    if (!add || !add.parentNode || add.parentNode.querySelector('[data-sm-open]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'btn'; b.setAttribute('data-sm-open', ''); b.textContent = 'الأدوية والمستلزمات (شاملة / غير شاملة)';
    b.onclick = openAccounts; add.after(b);
  }
  var obs = null;
  function start() { decorate(); if (obs || !w.MutationObserver) return; obs = new MutationObserver(decorate); obs.observe(d.documentElement, { childList: true, subtree: true }); }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  w.SSMPDSuppliesMode = { attach: attach, openAccounts: openAccounts, close: accClose, decorate: decorate };
})(window, document);
