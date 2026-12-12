/* «تعديل الزيارة» (owner 2026-12-12 «نفّذ», sample «التعديل من مكانه»; mig 20261212300000).
   On a FINISHED visit the reception changes only the doctor who did a service (e.g. the X-ray saved on the wrong doctor), in place,
   writes the reason, sees one confirmation («هيتبعت طلب واحد فيه: …») and ONE approval request reaches the financial reviewer with
   «قبل / بعد». Nothing changes before the approval. The service, its price and the payments stay as they are; no doctor fee is shown
   here (the reception does not see doctor fees). Before this, the only way was «الزيارة اتسجلت غلط» = one cancel request per service.
   Entry: the «تعديل الزيارة» button on a finished «تشغيل اليوم» card → SSMPDVisitEdit.open(ctx, appointment, {onSent}). */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function rpc(name, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر إرسال الطلب'); return r ? r.data : null; });
  }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random(); }
  function arr(v) { return Array.isArray(v) ? v : []; }
  function nameOf(data, id) { var p = arr(data.providers).filter(function (x) { return x.id === id; })[0]; return p ? p.name : ''; }
  function svcName(o) { return (o.snapshot && o.snapshot.name) || o.name || 'خدمة'; }
  /* the services that can be edited: executed, not by a nurse («المنفّذ» has its own button) */
  function rows(data, visitId) {
    return arr(data.orders).filter(function (o) { return o.visit_id === visitId && o.status === 'completed' && !o.performed_by; });
  }
  function doctors(data, o) {
    var s = arr(data.services).filter(function (x) { return x.id === o.service_id; })[0];
    var A = w.SSMPDVisitAddDoctors, list = A && A.eligible ? A.eligible(data, s) : arr(data.providers).filter(function (p) { return p.active !== false; });
    if (o.provider_id && !list.some(function (p) { return p.id === o.provider_id; })) list = [{ id: o.provider_id, name: nameOf(data, o.provider_id) || 'الدكتور الحالي' }].concat(list);
    return list;
  }
  /* what the reception changed: [{order_id, provider_id, service, from, to}] */
  function changes(data, form, list) {
    return list.map(function (o) {
      var sel = form.querySelector('[data-ve-doc="' + o.id + '"]'), v = sel ? sel.value : o.provider_id;
      return v && v !== o.provider_id ? { order_id: o.id, provider_id: v, service: svcName(o), from: nameOf(data, o.provider_id) || '—', to: nameOf(data, v) } : null;
    }).filter(Boolean);
  }
  function close() { var m = d.querySelector('[data-ve]'); if (m) m.remove(); }

  function open(ctx, appt, opts) {
    opts = opts || {}; var data = (ctx && ctx.data) || {}, a = appt || {};
    close();
    var list = a.visit_id ? rows(data, a.visit_id) : [];
    var root = d.createElement('div'); root.className = 'modal-backdrop ve-modal'; root.setAttribute('data-ve', '');
    root.innerHTML = '<section class="modal" role="dialog" aria-modal="true" aria-labelledby="ve-title"><header class="modal-head"><h3 id="ve-title">تعديل الزيارة' + (a.patient_name ? ' — ' + esc(a.patient_name) : '') + '</h3>' +
      '<button type="button" class="modal-close" data-ve-close aria-label="إغلاق">✕</button></header><div class="ve-body" data-ve-body></div></section>';
    d.body.appendChild(root);
    var body = root.querySelector('[data-ve-body]'), busy = false;
    function done() { if (busy) return; close(); d.removeEventListener('keydown', onKey); }
    function onKey(e) { if (e.key === 'Escape') done(); }
    root.querySelector('[data-ve-close]').onclick = done;
    root.addEventListener('click', function (e) { if (e.target === root) done(); });
    d.addEventListener('keydown', onKey);

    function edit(keep) {
      if (!list.length) {
        body.innerHTML = '<p class="ve-note">مفيش خدمة متنفذة في الزيارة دي على الشاشة. افتح «تشغيل اليوم» بتاريخ الزيارة وجرّب تاني.</p><footer><button type="button" class="btn" data-ve-back>رجوع</button></footer>';
        body.querySelector('[data-ve-back]').onclick = done; return;
      }
      body.innerHTML = '<form class="ve-form" data-ve-form novalidate>' +
        '<p class="ve-note">غيّر الدكتور اللي عمل الخدمة من مكانه. الخدمة وسعرها والتحصيل زي ما هم.</p>' +
        list.map(function (o) {
          var cur = keep && keep[o.id] || o.provider_id;
          return '<label class="ve-row"><span>' + esc(svcName(o)) + '</span><select data-ve-doc="' + esc(o.id) + '" aria-label="دكتور «' + esc(svcName(o)) + '»">' +
            doctors(data, o).map(function (p) { return '<option value="' + esc(p.id) + '"' + (p.id === cur ? ' selected' : '') + '>' + esc(p.name) + (p.id === o.provider_id ? ' (المسجّل دلوقتي)' : '') + '</option>'; }).join('') +
            '</select></label>';
        }).join('') +
        '<label class="ve-row">سبب التعديل (مطلوب)<input name="reason" data-ve-reason required minlength="5" placeholder="مثلاً: اللي عمل الأشعة د. هبة مش د. كريم" value="' + esc(keep && keep.reason || '') + '"></label>' +
        '<p role="status" class="ve-status" data-ve-status></p>' +
        '<footer><button type="submit" class="btn btn-primary" data-ve-save>احفظ التعديل</button><button type="button" class="btn" data-ve-cancel>إلغاء</button></footer></form>';
      var form = body.querySelector('[data-ve-form]'), st = body.querySelector('[data-ve-status]');
      body.querySelector('[data-ve-cancel]').onclick = done;
      form.onsubmit = function (e) {
        e.preventDefault();
        var ch = changes(data, form, list), why = String(form.querySelector('[data-ve-reason]').value || '').trim();
        if (!ch.length) { st.textContent = 'ما غيّرتش أي دكتور.'; return; }
        if (why.length < 5) { st.textContent = 'اكتب سبب التعديل (5 حروف على الأقل).'; form.querySelector('[data-ve-reason]').focus(); return; }
        var kept = { reason: why }; list.forEach(function (o) { var s = form.querySelector('[data-ve-doc="' + o.id + '"]'); if (s) kept[o.id] = s.value; });
        confirm(ch, why, kept);
      };
      var first = form.querySelector('select'); if (first) first.focus();
    }

    function confirm(ch, why, kept) {
      body.innerHTML = '<p class="ve-note" data-ve-confirm>الزيارة دي خلصت، فالتعديل هيروح للمدير المالي يوافق عليه الأول. هيتبعت طلب واحد فيه:</p>' +
        '<ul class="ve-list">' + ch.map(function (c) { return '<li>«' + esc(c.service) + '»: ' + esc(c.from) + ' ← ' + esc(c.to) + '</li>'; }).join('') + '<li>السبب: ' + esc(why) + '</li></ul>' +
        '<p class="ve-note">مفيش حاجة بتتغيّر قبل الموافقة.</p><p role="status" class="ve-status" data-ve-status></p>' +
        '<footer><button type="button" class="btn btn-primary" data-ve-send>تمام، ابعته</button><button type="button" class="btn" data-ve-back>رجوع</button></footer>';
      var st = body.querySelector('[data-ve-status]'), send = body.querySelector('[data-ve-send]'), tok = uuid();
      body.querySelector('[data-ve-back]').onclick = function () { if (!busy) edit(kept); };
      send.onclick = function () {
        if (busy) return; busy = true; send.disabled = true; st.textContent = 'بيتبعت…';
        rpc('clinic_reception_visit_edit_request', { p_workspace: ctx.workspace, p_appointment: a.id, p_changes: ch.map(function (c) { return { order_id: c.order_id, provider_id: c.provider_id }; }), p_reason: why, p_token: tok })
          .then(function (r) {
            busy = false; done();
            toast(r && r.replayed ? 'الطلب متبعت قبل كده ومستني الموافقة' : 'اتبعت طلب واحد للموافقة — مفيش حاجة اتغيّرت لسه');
            if (opts.onSent) return opts.onSent(r);
          }, function (e) { busy = false; send.disabled = false; st.textContent = (e && e.message) || 'تعذر إرسال الطلب'; });
      };
      send.focus();
    }
    edit(null);
    return root;
  }
  w.SSMPDVisitEdit = { open: open, close: close, _t: { rows: rows, changes: changes } };
})(window, document);
