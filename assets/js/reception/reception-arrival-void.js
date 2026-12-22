/* «مشي من غير كشف — رجّع فلوسه» — three-press visit phase 3, screens only (owner 2026-12-18 «موافق»,
   mockup docs/ui-references/mockups/three-press-visit.html p1 / p5 / p6 / p6b; server 20261218473000_arrival_void.sql, design
   docs/finance-designs/2026-12-18-arrival-void.md §7). Loaded lazily by arrival-collect.js when the today board has a «حضر ودفع» card.
   * the card button shows ONLY when public.clinic_reception_arrival_void_check(ws, visit) answers ok (rule 9) — asked once per visit and
     kept 20 s; any refusal / error → no button;
   * the window (c.modal: ✕ / «رجوع» / Esc): the cash receipts + the amount from the check, «لم تُسجَّل أي خدمة على الزيارة ✓», the reason
     (mandatory; «سبب آخر» needs text) → public.clinic_reception_arrival_void(ws, visit, reason_code, reason_text, token);
     needs_approval → the same window says why (3rd return in the shift / > 1,000 ج.م) and the button is «أرسل طلب الموافقة»;
   * done → «تم رد X ج.م — اتجهزت رسالة للمريض» (the WhatsApp is only QUEUED in the outbox; never «اتبعتت»), the board refreshes. */
(function (w, d) {
  'use strict';
  if (w.SSMPDArrivalVoid) return;
  var REASONS = [['doctor_late', 'تأخر الطبيب'], ['could_not_wait', 'المريض لم ينتظر'], ['changed_mind', 'غيّر رأيه'], ['other', 'سبب آخر']];
  var TTL = 20000, cache = {}, ctx = {}, done = {};
  var CSS = '.av-open{background:#fff;color:#B23020;border:1px solid #F3B9A4;font-weight:700}' +
    '.av-sum{display:grid;grid-template-columns:1fr auto;gap:0;font-size:13.5px;margin:0 0 10px}.av-sum>span{padding:7px 0;border-bottom:1px dashed #E3E9F4}' +
    '.av-sum .num{font-variant-numeric:tabular-nums;white-space:nowrap}.av-sum .ok{grid-column:1/-1;color:var(--c-positive,#00B0BD);font-weight:700}' +
    '.av-sum .tot{font-weight:700;color:#16212E;border-bottom:0}.av-warn{background:#FFF1EA;color:#B23020;border:1px solid #F7C8B4;border-radius:10px;padding:9px 11px;font-weight:700;font-size:13px;margin:0 0 8px}' +
    '.av-reason{border:1px solid #D5DEEE;border-radius:12px;padding:10px;display:grid;gap:8px;margin:0 0 8px}.av-reason legend{font-weight:700;font-size:13px;padding:0 4px}' +
    '.av-chips{display:flex;flex-wrap:wrap;gap:6px}.av-chips label{border:1.5px solid #CBD5E1;border-radius:999px;padding:6px 12px;font-size:13px;cursor:pointer}' +
    '.av-chips label:has(input:checked){border-color:#0F369D;background:#EAF0FF;color:#0F369D;font-weight:700}.av-chips input{margin:0 0 0 4px}' +
    '.rx-modal.av-win .av-chips label{display:inline-flex;flex-direction:row;align-items:center;gap:6px;width:auto;margin:0;line-height:1.4}.rx-modal.av-win .av-chips input{width:auto;min-height:0;height:auto;margin:0;padding:0;flex:none}' +
    '.av-note{font-size:12.5px;color:#5b6577;line-height:1.7;margin:0}.av-win footer{display:flex;flex-direction:column;gap:8px;align-items:stretch}.av-win footer .btn{width:100%;justify-content:center}';
  function css() { if (d.getElementById('av-css')) return; var s = d.createElement('style'); s.id = 'av-css'; s.textContent = CSS; (d.head || d.documentElement).appendChild(s); }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(n) { var M = w.SSMPDMoney; return M && M.format ? M.format(n, { unit: 'ج.م' }) : (Number(n) || 0).toFixed(2) + ' ج.م'; }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function wsOf(c) { return (c && (c.workspace || (c.data && c.data.workspace && c.data.workspace.id))) || null; }
  function rpc(name, args) {
    var cl = w.SSMPDDb && w.SSMPDDb.client; if (!cl) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(cl.rpc(name, args)).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'تعذر الحفظ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  function reasonLabel(code, text) { if (code === 'other') return text || 'سبب آخر'; var r = REASONS.filter(function (x) { return x[0] === code; })[0]; return r ? r[1] : ''; }

  /* the server's own answer, once per visit (rule 9: no answer / not ok → no button) */
  function check(c, visitId, force) {
    var ws = wsOf(c), k = ws + ':' + visitId, hit = cache[k];
    if (!ws || !visitId) return Promise.resolve(null);
    if (hit && !force && Date.now() - hit.at < TTL) return hit.p;
    var p = rpc('clinic_reception_arrival_void_check', { p_workspace: ws, p_visit: visitId }).catch(function () { return null; });
    cache[k] = { at: Date.now(), p: p }; return p;
  }
  function forget(c, visitId) { delete cache[wsOf(c) + ':' + visitId]; }

  /* the card: one more button next to the main ones (nothing else on the card changes) */
  function offer(card, row, c) {
    var vid = row && row.visit_id, acts = card && card.querySelector('.journey-card-actions'); if (!vid || !acts || !c || c.sandbox) return Promise.resolve(false);
    ctx[vid] = c; css();
    return check(c, vid).then(function (ck) {
      var cur = acts.querySelector('[data-av-open]');
      if (!ck || ck.ok !== true) { if (cur) cur.remove(); return false; }
      if (cur) return true;
      var b = d.createElement('button'); b.type = 'button'; b.className = 'btn av-open'; b.setAttribute('data-av-open', vid); b.textContent = 'مشي من غير كشف — رجّع فلوسه';
      var more = acts.querySelector(':scope > details.journey-more'); acts.insertBefore(b, more || acts.querySelector('[data-ac-card]') || null);
      return true;
    });
  }

  function receipts(c, ck) {
    var pays = (c && c.data && c.data.payments) || [], ids = ck.payment_ids || [];
    var rows = ids.map(function (id) { return pays.filter(function (p) { return p.id === id; })[0]; }).filter(Boolean);
    if (!rows.length) return '<span>المبلغ المحصَّل نقداً</span><span class="num">' + money(ck.amount) + '</span>';
    return rows.map(function (p) { return '<span>إيصال ' + (p.receipt_no ? '<bdi>' + esc(p.receipt_no) + '</bdi> · ' : '') + 'نقدي</span><span class="num">' + money(p.amount) + '</span>'; }).join('');
  }
  function fileNo(c, ck) {
    var pats = (c && c.data && c.data.patients) || [], p = pats.filter(function (x) { return x.id === ck.patient_id; })[0];
    return (p && (p.file_no || p.code)) || '';
  }
  function approvalWhy(ck) {
    var n = Number(ck.count_in_shift) || 0;
    if (n >= 2) return 'هذا هو الرد ' + (n === 2 ? 'الثالث' : 'رقم ' + (n + 1)) + ' في ورديتك — يحتاج موافقة قبل صرف المبلغ';
    return 'مجموع الردود في ورديتك سيتجاوز ' + money(1000) + ' — يحتاج موافقة قبل صرف المبلغ';
  }
  function body(c, ck) {
    var chips = '<fieldset class="av-reason" data-av-reason data-wide><legend>السبب (إجباري)</legend><div class="av-chips" role="group" aria-label="السبب">' +
      REASONS.map(function (r) { return '<label><input type="radio" name="reason_code" value="' + r[0] + '">' + r[1] + '</label>'; }).join('') + '</div>' +
      '<label>السبب (عند اختيار «سبب آخر»)<input name="reason_text" maxlength="300" placeholder="مثال: اضطر للسفر"></label></fieldset>';
    if (ck.needs_approval) {
      return '<div class="av-warn" data-av-warn data-wide>' + esc(approvalWhy(ck)) + '</div>' +
        '<div class="av-sum" data-av-sum data-wide><span>ردودك في هذه الوردية</span><span class="num">' + (Number(ck.count_in_shift) || 0) + ' · ' + money(ck.total_in_shift) + '</span>' +
        '<span class="ok">لم تُسجَّل أي خدمة على الزيارة ✓</span><span class="tot">المطلوب ردّه</span><span class="tot num" data-av-amount>' + money(ck.amount) + '</span></div>' + chips +
        '<p class="av-note" data-wide>يُرسل الطلب للمراجعة، ولا يُصرف المبلغ من الدرج قبل الموافقة.</p>';
    }
    return '<div class="av-sum" data-av-sum data-wide>' + receipts(c, ck) + '<span class="ok">لم تُسجَّل أي خدمة على الزيارة ✓</span>' +
      '<span class="tot">المبلغ المردود</span><span class="tot num" data-av-amount>' + money(ck.amount) + '</span></div>' + chips +
      '<p class="av-note" data-wide>يُسجَّل رد المبلغ من درج ورديتك (يبقى الإيصال كما هو)، وتُغلق الزيارة، وتُجهَّز رسالة واتساب للمريض «تم رد مبلغ ' + esc(money(ck.amount)) + '».</p>';
  }

  /* the window; ck = a fresh ok check */
  function openWindow(c, visitId, ck) {
    if (!c || typeof c.modal !== 'function') return null; css();
    var ws = wsOf(c), file = fileNo(c, ck);
    var root = c.modal('رد المبلغ' + (file ? ' — ملف ' + file : ''), body(c, ck), function (v, key) {
      var code = v.reason_code, text = String(v.reason_text || '').trim();
      if (!code) throw new Error('اختر سبب رد المبلغ');
      if (code === 'other' && text.length < 3) throw new Error('اكتب السبب');
      return rpc('clinic_reception_arrival_void', { p_workspace: ws, p_visit: visitId, p_reason_code: code, p_reason_text: text || null, p_token: key });
    }, function (r) {
      forget(c, visitId);
      if (r && r.status === 'done') done[visitId] = { amount: r.amount, at: Date.now() };   /* the server's own «done» → «رُدّت الفلوس» on the card at once */
      if (r && r.status === 'needs_approval') toast('اتبعت طلب الموافقة');
      else toast('تم رد ' + money(r && r.amount != null ? r.amount : ck.amount) + (r && r.message_queued === false ? '' : ' — اتجهزت رسالة للمريض'));
      if (w.SSMPDArrivalCollect && w.SSMPDArrivalCollect.state) w.SSMPDArrivalCollect.state.boardAt = 0;
      if (w.SWNTodayOperations && w.SWNTodayOperations.refresh) w.SWNTodayOperations.refresh();
      /* the reception screen re-reads its data (visits / payments / drawer) like after any money decision */
      try { d.dispatchEvent(new w.CustomEvent('swnw:approval-decided', { detail: { from: 'arrival_void', source: 'arrival_void' } })); } catch (_) {}
    }, { ok: ck.needs_approval ? 'أرسل طلب الموافقة' : '✓ رد ' + money(ck.amount) + ' نقداً', cancel: 'رجوع' });
    if (!root) return null;
    root.classList.add('av-win'); root.setAttribute('data-av-window', ck.needs_approval ? 'approval' : 'return');
    var first = root.querySelector('[name="reason_code"]'); if (first) try { first.focus(); } catch (_) {}
    return root;
  }
  /* press: ask the server again (the state may have changed since the card was painted), then open */
  function press(c, visitId) {
    return check(c, visitId, true).then(function (ck) {
      if (!ck) { toast('تعذر التحقق من الزيارة', 'error'); return null; }
      if (ck.ok !== true) { toast(ck.message || 'لا يمكن رد المبلغ', 'error'); if (w.SWNTodayOperations && w.SWNTodayOperations.refresh) w.SWNTodayOperations.refresh(); return null; }
      return openWindow(c, visitId, ck);
    });
  }
  d.addEventListener('click', function (e) {
    var b = e.target && e.target.closest && e.target.closest('[data-av-open]'); if (!b) return;
    e.preventDefault(); e.stopPropagation();
    var vid = b.getAttribute('data-av-open'), c = ctx[vid]; if (c) press(c, vid);
  }, true);

  w.SSMPDArrivalVoid = { offer: offer, press: press, open: openWindow, check: check, doneFor: function (visitId) { return done[visitId] || null; }, reasonLabel: reasonLabel, REASONS: REASONS, _cache: cache };
})(window, document);
