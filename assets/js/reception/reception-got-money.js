/* «💰 استلمت فلوس» + «خدمات مفتوحة عندك» (owner 2026-12-17 «موافق على الشكل والقرارات، ابدأ التنفيذ»; mockup
   docs/ui-references/mockups/shift-collect-owner.html, PR #1542). Loaded with its screen (SSMPDLazy, owner rule 2026-12-16).
   No new server path: the money goes through the EXISTING collect on the presser's OWN open shift —
     · the visit has executed services still due  → the visit's normal «حصّل» (SSMPDOwed collectVisit, one receipt);
     · services not executed yet                  → «دفع مقدّم» (patient credit 2150, used by itself at «تنفيذ» — never twice);
     · nothing due                                 → «مدفوعة ✓», nothing opens.
   Cash is booked at once on the presser's shift (decision 1). «💵 دفع مقدّم» / «💵 كاش قبل الخدمة» stay (decision 2).
   beforeHandover(next): «خدمات مفتوحة عندك» — visits this person opened since her shift started (or today) that still owe money;
   per row «الفلوس معايا» (= open) / «ماتدفعتش لسه». SOFT warning now (decision 3): «كمّل التسليم» always works; when the
   snapshot flag open_services_block is true, «كمّل التسليم» waits until every row has an answer. Every window has ✕ (rule 10). */
(function (w, d) {
  'use strict';
  var CSS = '.rv-gm{margin:8px 0}.rv-gm-btn{width:100%;min-height:48px;font-size:15px;font-weight:700;background:var(--c-positive,#00B0BD)!important;border-color:var(--c-positive,#00B0BD)!important;color:#fff!important}' +
    '.rv-gm-paid{margin:8px 0;background:#E3F7F9;color:#00646C;border-radius:12px;padding:8px 12px;font-weight:700}.gm-note{background:#E3F7F9;color:#00646C;border-radius:12px;padding:8px 12px;margin:0 0 8px}' +
    '.gm-overlay{position:fixed;inset:0;background:rgba(22,33,46,.45);z-index:9999;display:grid;place-items:center;padding:16px}' +
    '.gm-sheet{background:#fff;border-radius:18px;max-width:440px;width:100%;max-height:88vh;overflow:auto;padding:16px;display:grid;gap:10px;box-sizing:border-box}' +
    '.gm-head{display:flex;justify-content:space-between;align-items:center;gap:8px}.gm-head h3{margin:0;font-size:16px;color:var(--c-primary,#0F369D)}' +
    '.gm-x{width:40px;height:40px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;font-size:16px}.gm-warn{background:#FFF1E9;color:#8F3410;border-radius:12px;padding:10px 12px;margin:0;line-height:1.8}' +
    '.gm-row{border:1px solid #E3E9F5;border-radius:12px;padding:10px;display:grid;gap:8px}.gm-row.gm-done{background:#F6FBFC}.gm-t{display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap}' +
    '.gm-btns{display:flex;gap:8px;flex-wrap:wrap}.gm-btns .btn{flex:1;min-height:44px}.gm-ans{font-weight:700;color:#00838D}.gm-ans.gm-no{color:#8F3410}.gm-left,.gm-soft{margin:0;color:#5b6577;font-size:12.5px}';
  (function () { if (d.getElementById('gm-css')) return; var st = d.createElement('style'); st.id = 'gm-css'; st.textContent = CSS; d.head.appendChild(st); })();
  function n(x) { return Number(x) || 0; }
  function r2(x) { return Math.round(n(x) * 100) / 100; }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(x) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(x, { unit: 'ج.م' }) : String(r2(x)) + ' ج.م'; }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'info'); }
  function me() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a && a.id; }
  function data(c) { return (c && c.data) || {}; }

  /* what the visit still owes and how */
  function owes(c, visitId) {
    var D = data(c), v = (D.visits || []).filter(function (x) { return x.id === visitId; })[0];
    if (!v) return null;
    var due = (D.invoices || []).filter(function (i) { return i.visit_id === visitId && (i.due != null ? n(i.due) > 0 : !!i.unpaid); });
    var pending = (D.orders || []).filter(function (o) { return o.visit_id === visitId && o.status === 'ordered'; });
    var est = r2(pending.reduce(function (a, o) { return a + n(o.price) * (n(o.quantity) || 1) * (1 - n(o.discount) / 100); }, 0));
    var pt = (D.patients || []).filter(function (p) { return p.id === v.patient_id; })[0] || {};
    var credit = Math.max(0, n(pt.credit));
    var dueAmt = r2(due.reduce(function (a, i) { return a + (i.due != null ? n(i.due) : 0); }, 0));
    var advanceNeeded = r2(Math.max(0, est - credit));
    return { visit: v, due: due, dueAmt: dueAmt, pending: pending, est: est, credit: credit, advance: advanceNeeded, total: r2(dueAmt + advanceNeeded) };
  }

  /* the latest payment of this patient today (who took it, how, when) — for «مدفوعة ✓ — استلمتها …» */
  function lastPayment(c, patientId) {
    var D = data(c), ps = (D.payments || []).filter(function (p) { return p.patient_id === patientId; })
      .sort(function (a, b) { return String(b.created_at).localeCompare(String(a.created_at)); });
    return ps[0] || null;
  }
  var METHOD = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', wallet: 'محفظة', bank: 'تحويل بنكي' };
  function paidLabel(c, v) {
    var o = owes(c, v && v.id); if (!o) return '';
    if (o.total > 0 || (!o.pending.length && !(data(c).invoices || []).some(function (i) { return i.visit_id === v.id; }))) return '';
    var p = lastPayment(c, v.patient_id), who = p && c.lookup ? c.lookup('people', p.created_by) : '';
    return 'مدفوعة ✓' + (p ? ' — استلمها ' + (who && who !== p.created_by ? who : 'زميل') + ' (' + (METHOD[p.method] || p.method || '') + ')' : '');
  }

  function shiftNote() {
    var root = d.querySelector('.rx-modal'), f = root && root.querySelector('form');
    if (!f || f.querySelector('[data-gm-note]')) return;
    var p = d.createElement('p'); p.setAttribute('data-gm-note', ''); p.setAttribute('data-wide', ''); p.className = 'gm-note';
    p.innerHTML = 'الفلوس دي هتتحسب على <b>ورديتك إنت</b> — حتى لو حد تاني قفل الخدمة بعدين.';
    f.insertBefore(p, f.firstChild);
  }

  function open(visitId, c) {
    var o = owes(c, visitId);
    if (!o) { toast('افتح الزيارة تاني وجرّب', 'error'); return false; }
    if (o.total <= 0) { toast('مدفوعة ✓ — مفيش فلوس مطلوبة على الزيارة دي', 'success'); return true; }
    var O = w.SSMPDOwed;
    if (o.due.length && O && O._t && O._t.collectVisit) {
      if (!O._t.collectVisit(c, o.due.map(function (i) { return i.id; }))) return false;
      shiftNote(); return true;
    }
    if (o.advance > 0 && O && O.prepay) {
      if (!O.prepay(visitId, c)) return false;
      var f = d.querySelector('.rx-modal form'), a = f && f.elements.amount;
      if (a) { a.value = String(o.advance); a.dispatchEvent(new Event('input', { bubbles: true })); }
      var h = d.querySelector('.rx-modal #rx-title'); if (h) h.textContent = 'استلمت فلوس';
      shiftNote(); return true;
    }
    toast('افتح الزيارة من «الزيارات» ودوس «حصّل»', 'error'); return false;
  }

  /* «خدمات مفتوحة عندك» */
  function myRows(c) {
    var D = data(c), mine = me();
    var sh = (D.shifts || []).filter(function (s) { return s.status === 'open' && s.cashier_id === mine; })[0];
    var since = sh && sh.opened_at ? String(sh.opened_at) : new Date(Date.now() - 12 * 3600e3).toISOString();
    return (D.visits || []).filter(function (v) { return v.opened_by === mine && String(v.opened_at || v.created_at || '') >= since; })
      .map(function (v) { var o = owes(c, v.id); return o && o.total > 0 ? o : null; }).filter(Boolean);
  }
  function close(box) { if (box && box.parentNode) box.parentNode.removeChild(box); }
  function beforeHandover(next, c) {
    c = c || (w.SSMPDReception && w.SSMPDReception.ctx ? w.SSMPDReception.ctx() : null);
    var rows = c ? myRows(c) : [];
    if (!rows.length) { next(); return; }
    var hard = !!data(c).open_services_block, answered = {};
    var box = d.createElement('div'); box.className = 'gm-overlay'; box.setAttribute('data-gm-open', '');
    box.innerHTML = '<div class="gm-sheet" role="dialog" aria-modal="true" aria-labelledby="gm-t"><div class="gm-head"><h3 id="gm-t">خدمات مفتوحة عندك</h3>' +
      '<button type="button" class="gm-x" data-gm-close aria-label="قفل">✕</button></div>' +
      '<p class="gm-warn">فيه ' + rows.length + ' خدمة اتفتحت في ورديتك ولسه عليها فلوس. قول في كل واحدة: الفلوس معاك ولا لأ؟</p>' +
      rows.map(function (o) {
        var pt = (data(c).patients || []).filter(function (p) { return p.id === o.visit.patient_id; })[0] || {};
        var what = o.pending.map(function (x) { return (x.snapshot && x.snapshot.name) || 'خدمة'; }).concat(o.due.map(function (i) { return i.description || 'فاتورة'; })).join(' + ');
        return '<div class="gm-row" data-gm-row="' + esc(o.visit.id) + '"><div class="gm-t"><b>ملف ' + esc(pt.file_no || '') + ' — ' + esc(what) + '</b><span>' + money(o.total) + '</span></div>' +
          '<div class="gm-btns"><button type="button" class="btn btn-primary" data-gm-have="' + esc(o.visit.id) + '">الفلوس معايا</button>' +
          '<button type="button" class="btn" data-gm-not="' + esc(o.visit.id) + '">ماتدفعتش لسه</button></div><span class="gm-ans" hidden></span></div>';
      }).join('') +
      '<p class="gm-left" data-gm-left></p><div class="gm-btns"><button type="button" class="btn btn-primary" data-gm-go>كمّل التسليم</button></div>' +
      '<p class="gm-soft">' + (hard ? 'لازم كل سطر ياخد رد قبل التسليم.' : 'دلوقتي تنبيه بس — تقدر تكمّل.') + '</p></div>';
    d.body.appendChild(box);
    function left() { return rows.filter(function (o) { return !answered[o.visit.id]; }).length; }
    function paint() {
      var l = left(), el = box.querySelector('[data-gm-left]'), go = box.querySelector('[data-gm-go]');
      el.textContent = l ? 'لسه ' + l + ' محتاج رد.' : 'كله اتجاوب ✓';
      go.disabled = hard && l > 0;
    }
    function mark(id, text, cls) {
      answered[id] = true; var row = box.querySelector('[data-gm-row="' + id + '"]');
      if (row) { row.classList.add('gm-done'); var a = row.querySelector('.gm-ans'); a.hidden = false; a.textContent = text; a.className = 'gm-ans ' + cls;
        Array.prototype.forEach.call(row.querySelectorAll('.gm-btns button'), function (b) { b.hidden = true; }); }
      paint();
    }
    box.addEventListener('click', function (e) {
      var t = e.target.closest('button'); if (!t) return;
      if (t.hasAttribute('data-gm-close')) { close(box); return; }
      if (t.hasAttribute('data-gm-go')) { if (t.disabled) return; close(box); next(); return; }
      var have = t.getAttribute('data-gm-have'), not = t.getAttribute('data-gm-not');
      if (have) { close(box); open(have, c); return; }
      if (not) mark(not, '✓ ماتدفعتش لسه — هتفضل على المريض', 'gm-no');
    });
    d.addEventListener('keydown', function esc_(e) { if (e.key === 'Escape') { close(box); d.removeEventListener('keydown', esc_); } });
    paint();
  }

  w.SSMPDGotMoney = { open: open, owes: owes, paidLabel: paidLabel, beforeHandover: beforeHandover, _t: { myRows: myRows } };
})(window, document);
