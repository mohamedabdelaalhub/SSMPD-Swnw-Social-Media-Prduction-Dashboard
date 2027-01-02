/* «الحساب الجاري بين الفروع» — a screen for the EXISTING public.clinic_finance_interbranch (20261204230000_branches_foundation.sql;
   owner 2026-12-10 «shift-guide gaps»: the refused cross-branch transfer «التحويل بين خزن فرعين مختلفين يتم من «الحساب الجاري بين
   الفروع»» pointed to a screen that did not exist). No server change. A box at the bottom of «الحسابات» ← «الخزائن والورديات»:
     * list (server 'list', needs finance 'view'): the moves of my branches — from → to, amount, accounts, reason, state, review note;
     * «طلب حركة بين الفروع» (server 'request': finance 'create' AND both branches mine) — shown only to a person who can create in the
       finance snapshot, sees at least two branches (branches_context) and has accounts in the snapshot's chart to pick;
     * «راجع» on a pending move (server 'approve' / 'reject': finance 'review', not the requester, both branches mine) — shown only then.
   The accounts offered skip 1111 / 1119 / 1180 and every treasury's own account: cash never moves through 1180 (check constraint +
   cash guards); anything else the server refuses comes back as its Arabic message in the window. ✕ / «إلغاء» / Esc close (rule 10). */
(function (w, d) {
  'use strict';
  var last = null, CASH = ['1111', '1119', '1180'];
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v){return window.SSMPDMoney.format(v);}
  function stamp(v) { var t = new Date(v); return isNaN(t) ? '' : t.toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function rpc(name, args) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(Error('تعذر الاتصال')); return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (!r || r.error) throw (r && r.error) || Error('تعذر التحميل'); return r.data; }); }
  function errText(e) { var m = e && (e.message || e.details) || ''; return /[؀-ۿ]/.test(m) ? m : 'حصلت مشكلة ومقدرناش نكمل — جرّب تاني'; }
  function ib(action, payload, token) { return rpc('clinic_finance_interbranch', { p_action: action, p_payload: payload || {}, p_token: token || null }); }
  function accounts(data) {
    var own = (data.registers || []).map(function (r) { return r.account_code; }).filter(Boolean);
    return (data.finance_accounts || []).filter(function (a) { return a && a.code && a.active !== false && !a.archived && a.is_postable !== false && CASH.indexOf(a.code) < 0 && own.indexOf(a.code) < 0; });
  }
  var ST = { pending: ['مستني موافقة', 'warn'], approved: ['✓ اتسجّلت', 'ok'], rejected: ['✗ اترفضت', 'bad'] };

  function modal(title, body, save) {
    var old = d.querySelector('[data-ib-modal]'); if (old) old.remove();
    var m = d.createElement('div'); m.className = 'modal-backdrop fc-modal'; m.setAttribute('data-ib-modal', '');
    m.innerHTML = '<section class="modal" role="dialog" aria-modal="true" dir="rtl"><div class="modal-head"><h3>' + esc(title) + '</h3><button type="button" class="modal-close" aria-label="إغلاق" data-ib-x>×</button></div>' +
      '<form class="fc-form" data-ib-form>' + body + '<p role="status" data-ib-status></p><div class="fc-actions"><button class="btn btn-primary" type="submit">حفظ</button><button class="btn ghost" type="button" data-ib-cancel>إلغاء</button></div></form></section>';
    d.body.appendChild(m);
    var f = m.querySelector('form'), busy = false;
    function close() { if (!busy) m.remove(); }
    m.querySelector('[data-ib-x]').onclick = close; m.querySelector('[data-ib-cancel]').onclick = close;
    m.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.preventDefault(); close(); } });
    f.onsubmit = function (e) {
      e.preventDefault(); if (busy) return; var st = f.querySelector('[data-ib-status]'), v = {};
      Array.prototype.forEach.call(f.elements, function (x) { if (x.name) v[x.name] = x.value; });
      var bad = save.check && save.check(v); if (bad) { st.textContent = bad; return; }
      busy = true; st.textContent = 'جاري الحفظ…'; f.querySelector('[type=submit]').disabled = true;
      save(v).then(function () { busy = false; m.remove(); if (w.SSMPDToast) w.SSMPDToast.show('اتحفظ'); refresh(); },
        function (x) { busy = false; f.querySelector('[type=submit]').disabled = false; st.textContent = errText(x); });
    };
    var first = f.querySelector('select,input'); if (first && first.focus) first.focus();
    return m;
  }
  function sel(name, label, opts) { return '<label class="fc-field">' + esc(label) + '<select name="' + name + '" required><option value="">اختر</option>' + opts.map(function (o) { return '<option value="' + esc(o[0]) + '">' + esc(o[1]) + '</option>'; }).join('') + '</select></label>'; }
  function inp(name, label, extra) { return '<label class="fc-field">' + esc(label) + '<input name="' + name + '" ' + (extra || 'required') + '></label>'; }

  function openRequest(ctx, data) {
    var br = (ctx.branches || []).map(function (b) { return [b.id, b.name_ar]; }), ac = accounts(data).map(function (a) { return [a.code, a.code + ' — ' + a.name]; });
    var save = function (v) { return ib('request', { from_branch: v.from_branch, to_branch: v.to_branch, amount: Number(v.amount), from_account: v.from_account, to_account: v.to_account, reason: v.reason, evidence: v.evidence }, token); }, token = uuid();
    save.check = function (v) { return v.from_branch === v.to_branch ? 'اختار فرعين مختلفين' : null; };
    modal('طلب حركة بين الفروع', '<p class="fc-hint">فرع بيقدّم قيمة لفرع تاني (خدمة، مصروف دفعه عنه…). القيد بيتسجّل في الفرعين على «الحساب الجاري بين الفروع» (1180) ومجموعه على الشركة صفر. الكاش مابيعديش من هنا. شخص تاني بيوافق.</p>' +
      sel('from_branch', 'الفرع اللي بيقدّم', br) + sel('from_account', 'حساب الفرع اللي بيقدّم (الدائن)', ac) +
      sel('to_branch', 'الفرع اللي بيستفيد', br) + sel('to_account', 'حساب الفرع اللي بيستفيد (المدين)', ac) +
      inp('amount', 'المبلغ بالجنيه', 'type="number" required min="0.01" step="0.01"') + inp('reason', 'السبب', 'required minlength="3" maxlength="1000"') + inp('evidence', 'المستند أو المرجع', 'required minlength="2" maxlength="300"'), save);
  }
  function openReview(m, names) {
    var save = function (v) { return ib(v.decision === 'approve' ? 'approve' : 'reject', { id: m.id, note: v.note }, token); }, token = uuid();
    save.check = function (v) { return v.decision === 'reject' && String(v.note || '').trim().length < 3 ? 'اكتب سبب الرفض' : null; };
    modal('مراجعة حركة بين الفروع', '<p>' + esc(names[m.from_branch] || '') + ' ← ' + esc(names[m.to_branch] || '') + ' — <b dir="ltr">' + money(m.amount) + '</b> جنيه</p><p class="fc-hint">' + esc(m.from_account) + ' ← ' + esc(m.to_account) + ' · ' + esc(m.reason) + ' · ' + esc(m.evidence) + '</p>' +
      sel('decision', 'القرار', [['approve', 'موافقة — سجّل القيد في الفرعين'], ['reject', 'رفض']]) + inp('note', 'ملاحظة (إجبارية مع الرفض)', 'maxlength="1000"'), save);
  }

  function fill(slot) {
    var data = last; if (!slot || !data) return;
    Promise.all([rpc('branches_context'), ib('list')]).then(function (r) {
      if (!slot.isConnected) return;
      var ctx = r[0] || {}, list = (r[1] && r[1].moves) || [], mine = (ctx.branches || []).map(function (b) { return b.id; }), names = {};
      (ctx.branches || []).forEach(function (b) { names[b.id] = b.name_ar; });
      var canRequest = !!data.can_create && mine.length > 1 && accounts(data).length > 0;
      if (!canRequest && !list.length) { slot.hidden = true; slot.innerHTML = ''; return; }
      slot.hidden = false;
      /* below everything the treasury section already shows (main count, my shift, the accordion), right before the page's own limit line */
      var host = slot.parentNode, lim = host && host.querySelector(':scope > .fc-limit'); if (lim) host.insertBefore(slot, lim); else if (host) host.appendChild(slot);
      slot.innerHTML = '<h3>الحساب الجاري بين الفروع</h3><p class="fc-hint">التسليم بين خزن فرعين مختلفين مش مسموح. لما فرع يقدّم قيمة لفرع تاني بتتسجّل هنا بطلب وموافقة شخص تاني على الفرعين.</p>' +
        (canRequest ? '<div class="fc-actions"><button type="button" class="btn ghost sm" data-ib-new>طلب حركة بين الفروع</button></div>' : '') +
        (list.length ? '<div class="fc-ho-list" data-ib-list>' + list.map(function (m) {
          var st = ST[m.status] || [m.status, ''], can = !!data.can_review && m.status === 'pending' && m.requested_by !== data.me && mine.indexOf(m.from_branch) >= 0 && mine.indexOf(m.to_branch) >= 0;
          return '<div class="fc-ho" data-ib-move="' + esc(m.id) + '"><span class="fc-ho-d">' + esc(stamp(m.requested_at)) + '</span><div class="fc-ho-w"><b>' + esc(names[m.from_branch] || 'فرع') + ' ← ' + esc(names[m.to_branch] || 'فرع') + '</b><small>' + esc(m.reason) + ' · ' + esc(m.from_account) + ' ← ' + esc(m.to_account) + '</small>' + (m.review_note ? '<small>«' + esc(m.review_note) + '»</small>' : '') + '</div><span class="fc-ho-m">' + money(m.amount) + ' ج.م</span><span></span><span class="fc-ho-s"><span class="fc-ho-st is-' + st[1] + '">' + esc(st[0]) + '</span>' + (can ? '<button type="button" class="btn ghost sm" data-ib-review="' + esc(m.id) + '">راجع</button>' : '') + '</span></div>';
        }).join('') + '</div>' : '<p class="fc-empty">مفيش حركات بين الفروع لسه.</p>');
      var nb = slot.querySelector('[data-ib-new]'); if (nb) nb.onclick = function () { openRequest(ctx, data); };
      Array.prototype.forEach.call(slot.querySelectorAll('[data-ib-review]'), function (b) { b.onclick = function () { var m = list.filter(function (x) { return x.id === b.getAttribute('data-ib-review'); })[0]; if (m) openReview(m, names); }; });
    }).catch(function (e) {
      if (!slot.isConnected) return;
      if (e && e.code === '42501') { slot.hidden = true; slot.innerHTML = ''; return; }   // not for this person: nothing to show
      slot.hidden = false; slot.innerHTML = '<h3>الحساب الجاري بين الفروع</h3><p class="fc-empty" role="status">تعذر تحميل القسم ده. <button type="button" class="btn ghost sm" data-ib-retry>جرّب تاني</button></p>';
      slot.querySelector('[data-ib-retry]').onclick = function () { fill(slot); };
    });
  }
  function refresh() { Array.prototype.forEach.call(d.querySelectorAll('[data-ib-slot]'), fill); }

  var prior = w.SSMPDFinanceControls;
  if (prior && !prior.__ib) w.SSMPDFinanceControls = Object.assign({}, prior, { __ib: true, panel: function (tab, data, h) {
    var html = prior.panel(tab, data, h); if (tab !== 'shifts' || !data) return html; last = data;
    return html + '<section class="fc-ib" data-ib-slot hidden></section>';
  } });
  if (w.MutationObserver) new w.MutationObserver(function () { d.querySelectorAll('[data-ib-slot]:not([data-ib-done])').forEach(function (s) { s.setAttribute('data-ib-done', ''); fill(s); }); }).observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDInterbranch = { refresh: refresh, accounts: accounts };
})(window, document);
