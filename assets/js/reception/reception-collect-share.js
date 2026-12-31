/* «على المريض» / «على الجهة» on the collect screen (owner 2026-12-24 «ابني التلاتة», picture 2; server 20261224220000_collect_shares).
   For a visit that an entity pays part of (letter, coupon, contract). A visit without an entity keeps its screen exactly as it is.
     open(c, visitId | info)  the patient owes something → lines, the two shares, the amount and the method; it is the SAME «تسجيل تحصيل» form
                              underneath (same command, shift, proof and review), only laid out like the picture. Everything else of the form is
                              under «تفاصيل أكتر».
                              the patient owes nothing → no amount, no method, no shift: one line that says so, and «نفّذ» (the same «تنفيذ»).
     addForm(root, c, visitId) «ضيف خدمة» on a letter visit: «الخدمة دي ليها جواب موافقة؟» — «لأ» = the usual order_add (cash price, on the
                              patient); «أيوه» = the letter's number, amounts and photo, saved with the service in one step.
   Every amount of a service that is on the visit comes from the server (clinic_reception_arrival 'due'). Loaded when it is needed (SSMPDLazy). */
(function (w, d) {
  'use strict';
  if (w.SSMPDCollectShare) return;
  var CSS = '.rx-modal.cs-sheet .modal{width:min(480px,100%);border-radius:20px;padding:20px;box-sizing:border-box;background:#fff!important;-webkit-backdrop-filter:none!important;backdrop-filter:none!important}.rx-modal.cs-sheet .modal .modal-head{padding:0 0 12px!important;margin:0!important;border:0!important;box-shadow:none!important;border-radius:0!important;background:#fff!important;display:flex;justify-content:space-between;align-items:center}' +
    '.rx-modal.cs-sheet .modal .modal-head h3{margin:0;font-size:20px;color:var(--c-dark)!important}.rx-modal.cs-sheet .modal .modal-head .modal-close{width:44px;height:44px;border:0!important;border-radius:12px;background:#F6F7F9!important;color:#4A5261!important;font-size:18px}' +
    '.cs-sheet form.rx-form{display:grid;grid-template-columns:minmax(0,1fr);gap:12px;padding:0;margin:0}.cs-sheet form.rx-form>*{grid-column:1/-1;margin:0;min-width:0}.cs-sheet [hidden]{display:none!important}' +
    '.cs-top{display:grid;gap:10px}.cs-who,.cs-note{margin:0;color:#5B6472;font-size:13px;line-height:1.7}' +
    '.cs-o{display:flex;justify-content:space-between;align-items:center;gap:8px;border:1px solid var(--c-border);border-radius:12px;padding:12px 14px;background:#fff}.cs-o b{font-size:15px;color:var(--c-dark)}.cs-o span b{display:block}.cs-o small{display:block;color:#5B6472;font-size:12.5px;line-height:1.7}.cs-o>b{white-space:nowrap}' +
    '.cs-two{display:grid;grid-template-columns:1fr 1fr;gap:8px}.cs-two div{border:1px solid var(--c-border);border-radius:12px;padding:10px 14px;background:#fff}.cs-two .p{border:2px solid var(--c-primary);background:#F3F6FD}.cs-two small{display:block;color:#5B6472;font-size:13px}.cs-two b{font-size:20px;color:var(--c-dark)}' +
    '.cs-ok{border-radius:12px;padding:16px;background:var(--c-positive-tint,#E0F5F7);color:var(--c-dark);font-weight:700;font-size:15px;line-height:1.8;text-align:center;margin:0}' +
    '.cs-l{font-weight:700;font-size:13.5px;margin:0 0 6px;color:var(--c-dark)}.cs-seg{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}.cs-seg.q{grid-template-columns:1fr 1fr}' +
    '.cs-seg button{min-height:46px;border:1px solid var(--c-border);border-radius:12px;background:#fff;font:inherit;font-weight:700;font-size:14px;color:var(--c-dark);cursor:pointer}.cs-seg button[aria-pressed=true]{background:var(--c-primary);border-color:var(--c-primary);color:#fff}' +
    '.cs-sheet form.rx-form label{font-weight:700;font-size:13.5px;display:grid;gap:6px}.cs-sheet form.rx-form label input:not([type=file]):not([type=checkbox]):not([type=radio]),.cs-sheet form.rx-form label select{min-height:46px;border-radius:12px;font-size:16px;width:100%;box-sizing:border-box}' +
    '.rx-modal.cs-sheet form.rx-form>footer{display:grid;padding:0!important;margin:0;border:0!important;background:none!important;box-shadow:none!important;position:static!important}.cs-sheet footer [type=submit]{width:100%;min-height:52px;border-radius:12px;font-size:16px;font-weight:700;justify-content:center}.cs-sheet footer [data-rx-cancel]{order:1;width:100%;min-height:44px;border-radius:12px;justify-content:center}' +
    '.cs-more summary{color:var(--c-primary);font-size:13px;cursor:pointer;min-height:44px;display:flex;align-items:center;text-decoration:underline;text-underline-offset:4px}.cs-more>div{display:grid;gap:10px}' +
    '.cs-sheet form.rx-form [data-cs-up].ok{color:var(--c-positive)!important}.cs-diff{margin:0;font-size:13px;line-height:1.7;color:#8A4B00;font-weight:700}.cs-diff.is-block{color:#D0402A}.cs-letter{border:0;padding:0;margin:0;display:grid;gap:12px;min-width:0}.cs-pair{display:grid;grid-template-columns:1fr 1fr;gap:8px}@media (max-width:380px){.cs-pair{grid-template-columns:1fr}}';
  function css() { if (d.getElementById('cs-css')) return; var s = d.createElement('style'); s.id = 'cs-css'; s.textContent = CSS; (d.head || d.documentElement).appendChild(s); }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { return w.SSMPDMoney.format(n, { unit: 'ج.م' }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function r2(n) { return Math.round((Number(n) || 0) * 100) / 100; }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function wsOf(c) { return c.workspace || (c.data && c.data.workspace && c.data.workspace.id); }
  function due(c, visitId) { return rpc('clinic_reception_arrival', { p_workspace: wsOf(c), p_action: 'due', p_payload: { visit_id: visitId } }); }
  function noModal() { var t0 = Date.now(); return new Promise(function (ok) { (function tick() { if (!d.querySelector('.rx-modal') || Date.now() - t0 > 4000) return ok(); setTimeout(tick, 40); })(); }); }

  /* the server knows the entity's part of this visit */
  function shared(info) { return !!(info && !info.money_hidden && info.payer_total != null && +info.payer_total > 0); }
  function boxes(patient, payer) {
    return '<div class="cs-two" data-cs-shares><div class="p"><small>على المريض</small><b data-cs-patient>' + money(patient) + '</b></div><div><small>على الجهة</small><b data-cs-payer>' + money(payer) + '</b></div></div>';
  }
  var MODE = { letter: 'بجواب موافقة', coupon: 'بكوبون', contract: 'تعاقد' };
  function lines(info) {
    var L = info.lines || [], mixed = L.some(function (l) { return l.payer_mode; }) && L.some(function (l) { return !l.payer_mode && !l.package; });
    return L.map(function (l) {
      var how = l.package ? 'من الباكدج' : l.payer_mode ? (MODE[l.payer_mode] || MODE.contract) + (mixed && !(+l.patient > 0) ? ' · على الجهة' : '') : 'من غير جواب · على المريض';
      return '<div class="cs-o" data-cs-line><span><b>' + esc(l.name || 'خدمة') + '</b><small>' + how + '</small></span><b>' + (l.package ? 'مدفوعة' : money(r2(+l.patient + +l.payer - (+l.external_extra || 0)))) + '</b></div>' +
        (+l.external_extra > 0 ? '<div class="cs-o" data-cs-extra><span><b>خدمة خارجية (مبلغ إضافي)</b><small>على المريض</small></span><b>' + money(l.external_extra) + '</b></div>' : '');
    }).join('');
  }
  function top(info) {
    var got = r2(+info.paid + +info.credit);
    return '<div class="cs-top" data-cs-top data-wide><p class="cs-who">' + esc(info.patient_name || 'المريض') + (info.file_no ? ' · <bdi>' + esc(info.file_no) + '</bdi>' : '') + '</p>' + lines(info) +
      boxes(info.patient_total, info.payer_total) + (got > 0 ? '<p class="cs-note" data-cs-paid>مدفوع قبل كده أو رصيد للمريض: ' + money(got) + '</p>' : '') + '</div>';
  }

  /* the open «تسجيل تحصيل» form laid out like the picture; every field of it stays (under «تفاصيل أكتر»), nothing is sent differently */
  function dress(root, info) {
    var f = root && root.querySelector('form'), E = f && f.elements; if (!f || !E.amount || !E.method) return root;
    css(); root.classList.add('cs-sheet'); root.setAttribute('data-cs', 'collect');
    var h = root.querySelector('#rx-title'), foot = f.querySelector('footer'), ok = f.querySelector('footer [type=submit]'), status = f.querySelector('[data-rx-status]');
    if (h) h.textContent = 'تحصيل';
    var keep = [E.amount.closest('label'), foot, status], more = d.createElement('details'), inner = d.createElement('div');
    more.className = 'cs-more'; more.setAttribute('data-cs-more', ''); more.innerHTML = '<summary>تفاصيل أكتر</summary>'; more.appendChild(inner);
    var ref = E.reference && E.reference.closest('label'), shift = E.shift_id && E.shift_id.closest('label'), method = E.method.closest('label'), proof = E.proof_file && E.proof_file.closest('[data-pay-proof]');
    [].slice.call(f.children).forEach(function (n) {
      if (keep.indexOf(n) >= 0 || n === proof || n === ref || n === shift || n.hasAttribute('data-rx-no-shift')) return;
      if (n.tagName === 'INPUT' && n.type === 'hidden') return;
      inner.appendChild(n);
    });
    var t = d.createElement('div'); t.innerHTML = top(info); f.insertBefore(t.firstChild, f.firstChild);
    var lab = keep[0], txt = lab && [].filter.call(lab.childNodes, function (n) { return n.nodeType === 3 && String(n.nodeValue).trim(); })[0]; if (txt) txt.nodeValue = 'المبلغ';
    var seg = d.createElement('div'); seg.innerHTML = '<p class="cs-l">طريقة الدفع</p><div class="cs-seg" role="group" aria-label="طريقة الدفع">' +
      [['cash', 'كاش'], ['pos', 'فيزا'], ['instapay', 'إنستا باي']].map(function (m) { return '<button type="button" data-cs-method="' + m[0] + '">' + m[1] + '</button>'; }).join('') + '</div>';
    lab.parentNode.insertBefore(seg, lab.nextSibling); f.insertBefore(more, status);
    if (foot) f.insertBefore(foot, more);
    function set(n, v) { var el = E[n]; el.value = String(v); el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); }
    function sync() {
      var m = E.method.value;
      seg.querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-cs-method') === m)); });
      if (ref) ref.hidden = m === 'cash';
      if (shift && !E.shift_id.disabled) shift.hidden = !!E.shift_id.value;      // the drawer picks itself; asked only when it can't
      if (ok) ok.textContent = 'حصّل ' + money(+E.amount.value || 0);
    }
    seg.addEventListener('click', function (e) { var b = e.target.closest('[data-cs-method]'); if (b) set('method', b.getAttribute('data-cs-method')); });
    f.addEventListener('input', sync); f.addEventListener('change', sync);
    f.addEventListener('invalid', function (e) { if (more.contains(e.target)) more.open = true; var l = e.target.closest('label'); if (l) l.hidden = false; }, true);
    if (E.shift_id && w.MutationObserver) new w.MutationObserver(sync).observe(E.shift_id, { childList: true });
    if (!E.method.value) set('method', 'cash');
    set('amount', +info.to_collect); sync(); root._csMore = inner;
    return root;
  }

  /* nothing to take: no amount, no method, no shift */
  function nothing(c, info) {
    css();
    var wait = (info.lines || []).filter(function (l) { return l.status === 'ordered'; }), all = !(+info.patient_total > 0);
    return rpc('clinic_reception_execute_all_info', { p_workspace: wsOf(c) }).then(function (x) { return !!(x && x.can_execute); }, function () { return false; }).then(function (can) {
      var run = can && wait.length > 0;
      var root = c.modal('تحصيل', top(info) + '<p class="cs-ok" data-cs-none data-wide>' + (all ? 'مفيش حاجة تتحصّل من المريض.<br>الـ ' + money(info.payer_total) + ' كلها على الجهة.' : 'المريض دفع اللي عليه.<br>الباقي ' + money(info.payer_total) + ' على الجهة.') + '</p>',
        function () { return Promise.resolve(run); }, function (go) { if (go) return noModal().then(function () { execute(c, info, wait); }); }, { ok: run ? 'نفّذ' : 'تمام' });
      if (!root) return null;
      root.classList.add('cs-sheet'); root.setAttribute('data-cs', 'none');
      var p = d.createElement('p'); p.className = 'cs-note'; p.textContent = run || !wait.length ? 'من غير مبلغ ومن غير وردية.' : 'من غير مبلغ ومن غير وردية. التنفيذ من عند الدكتور أو التمريض.';
      root.querySelector('form').appendChild(p);
      return root;
    });
  }
  function execute(c, info, wait) {
    var M = w.SSMPDReceptionModules, known = wait.length === 1 && ((c.data && c.data.orders) || []).some(function (o) { return o.id === wait[0].order_id; });
    if (!M || !M.act) return false;
    return known ? M.act('execute', wait[0].order_id, c) : M.act('execute_all', info.visit_id, c);
  }

  /* → 'collect' | 'none' (a sheet is open) | '' (not an entity's visit: the caller opens its usual screen) */
  function open(c, x) {
    return (x && typeof x === 'object' ? Promise.resolve(x) : due(c, x)).then(function (info) {
      if (!shared(info)) return '';
      if (!(+info.to_collect > 0)) return nothing(c, info).then(function (r) { return r ? 'none' : ''; });
      var AC = w.SSMPDArrivalCollect, how = AC && AC._t && AC._t.collectForm ? AC._t.collectForm(c, info) : 'none';
      if (how === 'none') return 'collect';                                        // it said why itself
      dress(d.querySelector('.rx-modal'), info); return 'collect';
    });
  }

  /* ---------- «ضيف خدمة» on a letter visit ---------- */
  function visitOf(c, id) { return ((c.data && c.data.visits) || []).filter(function (v) { return v.id === id; })[0]; }
  function apptOf(c, id) { var v = visitOf(c, id); return v && ((c.data && c.data.appointments) || []).filter(function (a) { return a.id === v.appointment_id; })[0]; }
  function asks(c, visitId) { var a = apptOf(c, visitId); return !!(a && a.payer_kind === 'contract' && (a.payer_mode === 'letter' || a.payer_mode === 'coupon')); }
  /* the photo of the letter goes where the booking wizard keeps it (same bucket and path as reception-payer-kind.js) */
  function upload(ws, file) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || !c.storage) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.auth.getUser()).then(function (r) {
      var u = r && r.data && r.data.user; if (!u) throw new Error('سجّل دخولك تاني');
      var ext = (String(file.name || '').split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '').slice(0, 5) || 'jpg',
        rnd = w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2),
        path = u.id + '/' + ws + '/' + ((w.SSMPDUploadBox && w.SSMPDUploadBox.key(file)) || rnd + '.' + ext);
      return Promise.resolve(c.storage.from('booking-discount-cards').upload(path, file, { upsert: false, contentType: file.type || undefined })).then(function (x) { if (x && x.error) throw x.error; return path; });
    });
  }
  function addForm(root, c, visitId) {
    var f = root && root.querySelector('form'), E = f && f.elements; if (!f || !asks(c, visitId) || f.querySelector('[data-cs-ask]')) return null;
    css(); root.classList.add('cs-sheet'); root.setAttribute('data-cs', 'add');
    var ap = apptOf(c, visitId), h = root.querySelector('#rx-title'), ok = f.querySelector('footer [type=submit]'), foot = f.querySelector('footer'), yes = false, U = w.SSMPDUploadBox;
    if (h) h.textContent = 'ضيف خدمة'; if (ok) ok.textContent = 'ضيف الخدمة';
    var box = d.createElement('div'); box.className = 'cs-top'; box.setAttribute('data-wide', '');
    box.innerHTML = '<div data-cs-ask><p class="cs-l">الخدمة دي ليها جواب موافقة؟</p><div class="cs-seg q" role="group" aria-label="الخدمة دي ليها جواب موافقة؟"><button type="button" data-cs-letter="yes" aria-pressed="false">أيوه، ليها جواب</button><button type="button" data-cs-letter="no" aria-pressed="true">لأ، على المريض</button></div></div>' +
      '<fieldset class="cs-letter" data-cs-fields hidden disabled><label>الجهة<select name="payer_entity_id" required data-searchable><option value="">جاري التحميل…</option></select></label>' +
      '<div class="cs-pair"><label>رقم الجواب<input name="payer_doc_no" required minlength="2" maxlength="60" dir="ltr" autocomplete="off"></label><label>ساري لحد<input name="payer_valid_until" type="date" required></label></div>' +
      '<div class="cs-pair"><label>إجمالي الجواب<input name="payer_total" type="number" min="0.01" step="0.01" inputmode="decimal" required dir="ltr"></label><label>على الجهة<input name="payer_claim" type="number" min="0.01" step="0.01" inputmode="decimal" required dir="ltr"></label></div><p class="cs-diff" data-cs-diff aria-live="polite" hidden></p>' +
      '<div data-cs-photo><p class="cs-l">صورة الجواب</p>' + (U ? U.html({ accept: 'image/*,application/pdf', attr: 'data-cs-file', kind: 'payer', compact: true, live: false, take: '📷 صوّر', wrap: 'data-ub-label="جواب" data-ub-max="8388608"' }) : '<input type="file" accept="image/*,application/pdf" data-cs-file>') +
      '<input type="hidden" name="payer_proof_path"><small class="cs-note" data-cs-up role="status"></small></div></fieldset><div data-cs-boxes></div>';
    f.insertBefore(box, f.querySelector('[data-rx-status]'));
    var hint = d.createElement('p'); hint.className = 'cs-note'; hint.setAttribute('data-cs-hint', ''); if (foot) foot.parentNode.insertBefore(hint, foot.nextSibling);
    var set = box.querySelector('[data-cs-fields]'), file = box.querySelector('[data-cs-file]'), up = box.querySelector('[data-cs-up]'), sel = set.querySelector('select'), diff = set.querySelector('[data-cs-diff]'), loaded = '', seq = 0, opts = null;
    set.querySelector('[name=payer_valid_until]').min = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date());
    function price() { var s = ((c.data && c.data.services) || []).filter(function (x) { return x.id === E.service_id.value; })[0]; return s ? r2(+s.price * (+E.quantity.value || 1)) : 0; }
    /* same rule and words as the booking form (reception-entity-payer.js): the letter's total against the contract's own price — the server decides warn / block */
    function rule() {
      var o = yes && opts && opts.key === (E.service_id.value || '-') && E.service_id.value ? opts : null, x = o && o.rows.filter(function (e) { return e.id === sel.value; })[0], t = r2(E.payer_total.value), p = x ? r2(x.contract_price) : 0;
      var out = !!(x && x.contract_excluded), say = out ? 'الخدمة دي مش متعاقد عليها مع الجهة' : '', stop = out;
      if (!out && x && (o.check === 'warn' || o.check === 'block') && p > 0 && t > 0 && p !== t) {
        stop = o.check === 'block';
        say = 'سعر العقد ' + money(p) + ' · إجمالي الجواب ' + money(t) + ' · الفرق ' + money(r2(Math.abs(t - p))) + (stop ? ' — لو ده المكتوب في الجواب، صوّره وبلّغ مديرك' : '');
      }
      diff.hidden = !say; diff.textContent = say; diff.classList.toggle('is-block', stop);
      sel.setCustomValidity(out ? say : ''); E.payer_total.setCustomValidity(stop && !out ? say : '');
    }
    function entities() {
      var key = E.service_id.value || '-'; if (!yes || key === loaded) return; loaded = key; var my = ++seq;
      rpc('clinic_reception_entity_options', { p_workspace: wsOf(c), p_service: E.service_id.value || null, p_day: null }).then(function (r) {
        if (my !== seq) return; var L = ((r && r.entities) || []).filter(function (e) { return e.kind === 'contracted' && e.contract_id; }), was = sel.value || ap.payer_entity_id || '';
        sel.innerHTML = '<option value="">' + (L.length ? 'اختار الجهة' : 'مفيش عقود متفعّلة — كلّم الحسابات') + '</option>' + L.map(function (e) { return '<option value="' + esc(e.id) + '">' + esc(e.name) + '</option>'; }).join('');
        if (L.some(function (e) { return e.id === was; })) sel.value = was;
        opts = { key: key, check: r && r.letter_check, rows: L }; rule();
      }).catch(function (e) { if (my === seq) { loaded = ''; sel.innerHTML = '<option value="">' + esc((e && e.message) || 'تعذر تحميل الجهات') + '</option>'; } });
    }
    function paint() {
      box.querySelectorAll('[data-cs-letter]').forEach(function (b) { b.setAttribute('aria-pressed', String((b.getAttribute('data-cs-letter') === 'yes') === yes)); });
      set.hidden = set.disabled = !yes; E.quantity.readOnly = yes; if (yes) E.quantity.value = '1';
      var t = +E.payer_total.value || 0, cl = +E.payer_claim.value || 0;
      E.payer_claim.setCustomValidity(yes && cl > t && t > 0 ? 'اللي على الجهة أكبر من إجمالي الجواب' : '');
      box.querySelector('[data-cs-boxes]').innerHTML = yes ? boxes(Math.max(0, r2(t - cl)), Math.min(cl, t)) : boxes(price(), 0);
      hint.textContent = yes ? 'الجواب لخدمة واحدة، ورقمه بيتستخدم مرة واحدة.' : 'لو «أيوه»: اكتب رقم الجواب وارفع صورته.';
      rule(); entities();
    }
    box.addEventListener('click', function (e) { var b = e.target.closest('[data-cs-letter]'); if (!b) return; yes = b.getAttribute('data-cs-letter') === 'yes'; paint(); });
    f.addEventListener('input', paint); f.addEventListener('change', paint);
    file.addEventListener('change', function (e) {
      e.stopPropagation(); var x = file.files && file.files[0], p = E.payer_proof_path; p.value = ''; up.textContent = ''; up.classList.remove('ok'); if (!x) return;
      if (x.size > 8 * 1024 * 1024) { up.textContent = 'الصورة أكبر من 8 ميجا — صوّرها تاني'; return; }
      up.textContent = 'جاري رفع الصورة…'; upload(wsOf(c), x).then(function (path) { p.value = path; up.textContent = 'اترفعت ✓'; up.classList.add('ok'); var st = f.querySelector('[data-rx-status]'); if (st) st.textContent = ''; }, function (err) { up.textContent = 'الرفع ما نجحش: ' + ((err && err.message) || 'حاول تاني'); });
    });
    root._csLetter = function () { return yes; };
    paint(); return box;
  }
  /* the save of «ضيف خدمة»: null → the usual order_add; otherwise the service and its letter together */
  function saveLetter(root, c, visitId, v, key) {
    if (!root || !root._csLetter || !root._csLetter()) return null;
    if (!v.payer_proof_path) return Promise.reject(new Error('ارفع صورة الجواب'));
    var order = { visit_id: visitId }, letter = {};
    Object.keys(v).forEach(function (k) { if (/^payer_/.test(k)) letter[k] = v[k]; else if (typeof v[k] === 'string') order[k] = v[k]; });
    function send(o, t) { return rpc('clinic_reception_order_add_letter', { p_workspace: wsOf(c), p_order: o, p_letter: letter, p_token: t }); }
    return send(order, key).catch(function (e) {
      var D = w.SSMPDDupService; if (!e || e.hint !== 'duplicate_service' || !D || !D.ask) throw e;
      return D.ask(e.message, false).then(function (yes) { if (!yes) throw new Error(D.BACK || 'الخدمة ما اتضافتش'); return send(Object.assign({}, order, { confirm_duplicate: true }), w.crypto.randomUUID()); });
    }).then(function (r) { toast('الخدمة اتضافت بالجواب ✓ — على المريض ' + money(r && r.patient_share)); return r; });
  }

  w.SSMPDCollectShare = { open: open, shared: shared, boxes: boxes, asks: asks, addForm: addForm, saveLetter: saveLetter, _t: { dress: dress, nothing: nothing, top: top } };
})(window, document);
