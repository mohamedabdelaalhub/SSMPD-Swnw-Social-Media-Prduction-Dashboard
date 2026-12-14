/* «قيود بتاريخ مختلف» — the owner's read-only list of ledger rows that did NOT land on the work day they asked for
   (20261214240000_business_date.sql → public.clinic_finance_business_date 'list': super_admin / financial_manager only; anyone else is
   refused by the server and sees nothing). A button at the bottom of «الحسابات» ← «القيود وميزان المراجعة» opens a window with the table:
   when, the entry, the work day wanted, the day used, why («حالة بعد التسوية — يوم X», a locked day, older than 7 days, future), doctor,
   branch, amount. ✕ / «قفل» / Esc close (rule 10). It also shows the current «لما اليوم يكون مقفول» setting — no button changes it here. */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(v) : Number(v || 0).toLocaleString('ar-EG-u-nu-latn'); }
  function stamp(v) { var t = new Date(v); return isNaN(t) ? '' : t.toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }); }
  function rpc(name, args) { var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(Error('تعذر الاتصال')); return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (!r || r.error) throw (r && r.error) || Error('تعذر التحميل'); return r.data; }); }
  function list() { return rpc('clinic_finance_business_date', { p_action: 'list', p_payload: {} }); }
  var LEDGER = { reception: 'الاستقبال', finance: 'الحسابات' };
  var MODE = { post_today: 'بيتسجّل على النهارده مع ملاحظة هنا', refuse: 'بيترفض التسجيل' };

  function open(data) {
    var old = d.querySelector('[data-bd-modal]'); if (old) old.remove();
    var rows = data.rows || [], st = data.settings || {};
    var m = d.createElement('div'); m.className = 'modal-backdrop fc-modal'; m.setAttribute('data-bd-modal', '');
    m.innerHTML = '<section class="modal" role="dialog" aria-modal="true" dir="rtl" style="max-width:960px"><div class="modal-head"><h3>قيود بتاريخ مختلف</h3><button type="button" class="modal-close" aria-label="إغلاق" data-bd-x>×</button></div>' +
      '<p class="fc-hint">الإيراد وأتعاب الدكتور بيتسجّلوا على يوم شغل الزيارة (يوم وصول المريض). القيود دي اتسجّلت على يوم تاني — والسبب جنب كل واحد. من ' + esc(data.from) + ' لـ ' + esc(data.to) + '.</p>' +
      '<p class="fc-hint" data-bd-mode>لما يوم الشغل يكون مقفول أو أقدم من ' + esc(st.max_back_days) + ' أيام: <b>' + esc(MODE[st.locked_day_mode] || st.locked_day_mode) + '</b>.</p>' +
      (rows.length ? '<div class="table-wrap" style="overflow-x:auto"><table class="fc-table" data-bd-table><thead><tr><th>الوقت</th><th>القيد</th><th>يوم الشغل</th><th>اتسجّل على</th><th>السبب</th><th>الدكتور</th><th>الفرع</th><th>المبلغ</th></tr></thead><tbody>' +
        rows.map(function (r) {
          return '<tr data-bd-row="' + esc(r.id) + '"><td dir="ltr">' + esc(stamp(r.at)) + '</td><td>' + esc(r.description || r.source) + '<br><small>' + esc(LEDGER[r.ledger] || r.ledger) + '</small></td>' +
            '<td dir="ltr">' + esc(r.wanted_day) + '</td><td dir="ltr">' + esc(r.used_day) + '</td><td>' + esc(r.label) + '</td><td>' + esc(r.doctor || '—') + '</td><td>' + esc(r.branch || '—') + '</td>' +
            '<td dir="ltr">' + money(r.amount) + '</td></tr>';
        }).join('') + '</tbody></table></div>' : '<p class="fc-empty">مفيش قيود اتسجّلت على يوم غير يوم شغلها في الفترة دي.</p>') +
      '<div class="fc-actions"><button class="btn ghost" type="button" data-bd-close>قفل</button></div></section>';
    d.body.appendChild(m);
    function close() { m.remove(); }
    m.querySelector('[data-bd-x]').onclick = close; m.querySelector('[data-bd-close]').onclick = close;
    m.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.preventDefault(); close(); } });
    m.addEventListener('click', function (e) { if (e.target === m) close(); });
    var x = m.querySelector('[data-bd-x]'); if (x.focus) x.focus();
    return m;
  }

  function fill(slot) {
    list().then(function (data) {
      if (!slot.isConnected) return;
      var n = (data && data.rows || []).length;
      slot.hidden = false;
      slot.innerHTML = '<h3>قيود بتاريخ مختلف</h3><p class="fc-hint">قيود اتسجّلت على يوم غير يوم شغل الزيارة (يوم مقفول، أقدم من أسبوع، أو حالة بعد تسوية الدكتور).</p>' +
        '<div class="fc-actions"><button type="button" class="btn ghost sm" data-bd-open>قيود بتاريخ مختلف (' + n + ')</button></div>';
      slot.querySelector('[data-bd-open]').onclick = function () {
        list().then(open, function (e) { if (w.SSMPDToast) w.SSMPDToast.show((e && e.message) || 'تعذر التحميل'); });
      };
    }).catch(function () { if (slot.isConnected) { slot.hidden = true; slot.innerHTML = ''; } });
  }

  var prior = w.SSMPDFinanceControls;
  if (prior && !prior.__bd) w.SSMPDFinanceControls = Object.assign({}, prior, { __bd: true, panel: function (tab, data, h) {
    var html = prior.panel(tab, data, h); if (tab !== 'ledger' || !data) return html;
    return html + '<section class="fc-bd" data-bd-slot hidden></section>';
  } });
  if (w.MutationObserver) new w.MutationObserver(function () { d.querySelectorAll('[data-bd-slot]:not([data-bd-done])').forEach(function (s) { s.setAttribute('data-bd-done', ''); fill(s); }); }).observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDBusinessDate = { open: open, list: list };
})(window, document);
