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
    '.gm-btns{display:flex;gap:8px;flex-wrap:wrap}.gm-pick{text-align:right;font:inherit;background:#fff;cursor:pointer;width:100%}.gm-in{min-height:44px;border:1px solid #D5DEEE;border-radius:10px;padding:6px 12px;font:inherit;font-size:16px;width:100%;box-sizing:border-box}.gm-f{display:grid;gap:4px;font-weight:600}.gm-ok{background:#E3F7F9;color:#00646C;border-radius:12px;padding:8px 12px;margin:0}.gm-inbox{background:#fff;border:2px solid #F15A22;border-radius:16px;padding:12px;display:grid;gap:8px;margin:0 0 12px}.gm-inbox h4{margin:0;color:#B4431A}.gm-chip{font-size:11.5px;border-radius:999px;padding:2px 10px;background:#EEF2FC;color:#0F369D}.gm-alt{margin-top:6px;width:100%;min-height:42px}'+
    '.gm-btns .btn{flex:1;min-height:44px}.gm-ans{font-weight:700;color:#00838D}.gm-ans.gm-no{color:#8F3410}.gm-left,.gm-soft{margin:0;color:#5b6577;font-size:12.5px}';
  (function () { if (d.getElementById('gm-css')) return; var st = d.createElement('style'); st.id = 'gm-css'; st.textContent = CSS; d.head.appendChild(st); })();
  function n(x) { return Number(x) || 0; }
  function r2(x) { return Math.round(n(x) * 100) / 100; }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(x) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(x, { unit: 'ج.م' }) : String(r2(x)) + ' ج.م'; }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'info'); }
  function me() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a && a.id; }
  function data(c) { return (c && c.data) || {}; }

  /* what the patient pays now comes from ONE server function (visit_pays_now, 20261224350000): no price formula in this file.
     xq.map = visit → its answer; asked once per snapshot for the visits that wait for something, then the visit card is painted again. */
  var xq = { map: {}, data: null, job: null, got: null };
  function waits(c) {
    var D = data(c), ids = {};
    (D.orders || []).forEach(function (o) { if (o.status === 'ordered') ids[o.visit_id] = 1; });
    (D.invoices || []).forEach(function (i) { if (i.visit_id && (i.due != null ? n(i.due) > 0 : !!i.unpaid)) ids[i.visit_id] = 1; });
    return ids;
  }
  function shares(c) {
    var D = data(c); if (xq.data === D && xq.job) return xq.job;
    var ids = Object.keys(waits(c)).slice(-200); xq.data = D;
    return (xq.job = !ids.length || w.SSMPDMoneyHidden ? Promise.resolve(false) : rpcArrival(c, 'shares', { visit_ids: ids }).then(function (r) {
      ((r && r.visits) || []).forEach(function (x) { xq.map[x.visit_id] = x; });
      xq.got = D;
      repaint(c); return true;
    }, function () { return false; }));
  }
  function rpcArrival(c, a, p) {
    var k = w.SSMPDDb && w.SSMPDDb.client; if (!k || typeof k.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(k.rpc('clinic_reception_arrival', { p_workspace: c.workspace, p_action: a, p_payload: p })).then(function (r) { if (r && r.error) throw r.error; return r && r.data; });
  }
  function repaint(c) {
    var L = w.SSMPDReceptionLook; if (!L || !L.gmBlock) return;
    if (L.owePaint) L.owePaint(c);   /* the visits list: what each waiting visit still owes */
    d.querySelectorAll('[data-gm-host]').forEach(function (h) {
      var v = (data(c).visits || []).filter(function (x) { return x.id === h.getAttribute('data-gm-host'); })[0], html = v && L.gmBlock(c, v, v.status === 'open', h.getAttribute('data-gm-due'));
      if (!v || html === h.outerHTML) return;
      var t = d.createElement('div'); t.innerHTML = html || ''; var el = t.firstElementChild, box = h.closest('.rx-modal'); if (!el) { h.remove(); return; }
      h.replaceWith(el);   /* new buttons: the same press as the card (reception-look.js bindActions) or the open window (info) */
      el.querySelectorAll('[data-rx-action]').forEach(function (b) { b.onclick = function () { if (box) box.remove(); c.act(b.dataset.rxAction, b.dataset.id); }; });
    });
  }
  /* an entity pays part of this visit */
  function entityVisit(c, visitId) {
    var D = data(c), v = (D.visits || []).filter(function (x) { return x.id === visitId; })[0], a = v && (D.appointments || []).filter(function (x) { return x.id === v.appointment_id; })[0];
    return !!(a && a.payer_kind === 'contract') || n((xq.map[visitId] || {}).payer) > 0;
  }
  /* waiting services that are all on the entity (the patient pays nothing) → what the entity pays, otherwise 0 */
  function onEntity(c, visitId) { var o = owes(c, visitId); return o && o.known && o.pending.length && o.est <= 0 && !(o.dueAmt > 0) && !o.due.length ? o.payer : 0; }

  /* what the visit still owes and how */
  function owes(c, visitId) {
    shares(c);
    var D = data(c), v = (D.visits || []).filter(function (x) { return x.id === visitId; })[0];
    if (!v) return null;
    var due = (D.invoices || []).filter(function (i) { return i.visit_id === visitId && (i.due != null ? n(i.due) > 0 : !!i.unpaid); });
    var pending = (D.orders || []).filter(function (o) { return o.visit_id === visitId && o.status === 'ordered'; });
    var x = xq.map[visitId], known = !!x || !(waits(c)[visitId]); x = x || {};   /* not answered yet: known = false and no amount is shown */
    return { visit: v, due: due, dueAmt: n(x.invoices), pending: pending, known: known, payer: n(x.payer), est: n(x.waiting), advance: n(x.advance), total: n(x.to_collect) };
  }

  /* the latest payment of this patient today (who took it, how, when) — for «مدفوعة ✓ — استلمتها …» */
  function lastPayment(c, patientId) {
    var D = data(c), ps = (D.payments || []).filter(function (p) { return p.patient_id === patientId; })
      .sort(function (a, b) { return String(b.created_at).localeCompare(String(a.created_at)); });
    return ps[0] || null;
  }
  var METHOD = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', wallet: 'محفظة', bank: 'تحويل بنكي' };
  function paidLabel(c, v) {
    var o = owes(c, v && v.id); if (!o || !o.known) return '';
    if (o.total > 0 || onEntity(c, v.id) > 0 || (!o.pending.length && !(data(c).invoices || []).some(function (i) { return i.visit_id === v.id; }))) return '';
    var p = lastPayment(c, v.patient_id), who = p && c.lookup ? c.lookup('people', p.created_by) : '';
    return 'مدفوعة ✓' + (p ? ' — استلمها ' + (who && who !== p.created_by ? who : 'زميل') + ' (' + (METHOD[p.method] || p.method || '') + ')' : '');
  }

  function shiftNote() {
    var root = d.querySelector('.rx-modal'), f = root && root.querySelector('form');
    if (!f || f.querySelector('[data-gm-note]')) return;
    var p = d.createElement('p'); p.setAttribute('data-gm-note', ''); p.setAttribute('data-wide', ''); p.className = 'gm-note';
    p.innerHTML = 'الفلوس دي هتتحسب على <b>ورديتك إنت</b> — حتى لو حد تاني قفل الخدمة بعدين.';
    var more = root._csMore || f; more.insertBefore(p, more.firstChild);   /* the collect sheet keeps it under «تفاصيل أكتر» */
  }

  /* the amount is asked fresh from the server at the press. An entity's visit → the sheet with «على المريض» / «على الجهة»; else the usual window */
  function ask(c, visitId) {
    return rpcArrival(c, 'due', { visit_id: visitId }).then(function (r) { if (!r || !r.visit_id) throw new Error('الزيارة مش موجودة'); return r; });
  }
  function noAmount(e) { toast('المبلغ ما اتحمّلش — جرّب تاني' + (e && e.message ? ' (' + e.message + ')' : ''), 'error'); return false; }
  function open(visitId, c) {
    if (!owes(c, visitId)) { toast('افتح الزيارة تاني وجرّب', 'error'); return false; }
    ask(c, visitId).then(function (info) {
      if (!(n(info.payer_total) > 0)) return openUsual(info, c);
      var S = w.SSMPDCollectShare ? Promise.resolve() : w.SSMPDLazy.script(['assets/js/reception/reception-collect-share.js?v=h-8ba6693a19d3']);
      return S.then(function () { return w.SSMPDCollectShare.open(c, info); }).then(function (r) { if (r === 'collect') shiftNote(); if (!r) openUsual(info, c); });
    }).catch(noAmount);
    return true;
  }
  function openUsual(info, c) {
    var O = w.SSMPDOwed, ids = info.invoice_ids || [];
    if (!(n(info.to_collect) > 0)) {
      if (ids.length) { toast('للمريض رصيد يغطي المطلوب — دوس «استخدام الرصيد»', 'info'); return; }
      toast('مدفوعة ✓ — مفيش فلوس مطلوبة على الزيارة دي', 'success'); return;
    }
    if (ids.length && O && O._t && O._t.collectVisit) { if (O._t.collectVisit(c, ids)) shiftNote(); return; }
    if (O && O.prepay && O.prepay(info.visit_id, c, info)) {
      var h = d.querySelector('.rx-modal #rx-title'); if (h) h.textContent = 'استلمت فلوس';
      shiftNote(); return;
    }
    toast('افتح الزيارة من «الزيارات» ودوس «حصّل»', 'error');
  }

  /* «خدمات مفتوحة عندك» */
  function myVisits(c) {
    var D = data(c), mine = me();
    var sh = (D.shifts || []).filter(function (s) { return s.status === 'open' && s.cashier_id === mine; })[0];
    var since = sh && sh.opened_at ? String(sh.opened_at) : new Date(Date.now() - 12 * 3600e3).toISOString();
    return (D.visits || []).filter(function (v) { return v.opened_by === mine && String(v.opened_at || v.created_at || '') >= since; });
  }
  function myRows(c) {
    return myVisits(c).map(function (v) { var o = owes(c, v.id); return o && (o.total > 0 || !o.known) ? o : null; }).filter(Boolean);
  }
  function close(box) { if (box && box.parentNode) box.parentNode.removeChild(box); }
  function beforeHandover(next, c) {
    c = c || (w.SSMPDReception && w.SSMPDReception.ctx ? w.SSMPDReception.ctx() : null);
    var ids = c ? waits(c) : {};
    if (!c || !myVisits(c).some(function (v) { return ids[v.id]; })) { handoverList(next, c); return; }
    if (shares(c) && xq.got === data(c)) { handoverList(next, c); return; }   /* the amounts are of this very snapshot */
    shares(c).then(function () { handoverList(next, c); });
  }
  function handoverList(next, c) {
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
        return '<div class="gm-row" data-gm-row="' + esc(o.visit.id) + '"><div class="gm-t"><b>ملف ' + esc(pt.file_no || '') + ' — ' + esc(what) + '</b><span>' + (o.known ? money(o.total) : 'المبلغ ما اتحمّلش') + '</span></div>' +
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


  /* ── «الفلوس اتسلمت في وردية حد تاني» (screens 5–7, mig 20261217600000; legs: Finance 5) ── */
  function rpc(c, action, payload) {
    var db = w.SSMPDDb && w.SSMPDDb.client;
    if (!db || !db.rpc) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(db.rpc('clinic_reception_cross_shift', { p_workspace: c.workspace || (data(c).workspace || {}).id, p_action: action, p_payload: payload || {},
      p_token: w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()) + Math.random() }))
      .then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  var xs = { list: null, at: 0 };
  function sheet(title, inner, attr) {
    var box = d.createElement('div'); box.className = 'gm-overlay'; box.setAttribute(attr || 'data-gm-x', '');
    box.innerHTML = '<div class="gm-sheet" role="dialog" aria-modal="true"><div class="gm-head"><h3>' + esc(title) + '</h3><button type="button" class="gm-x" data-gm-close aria-label="قفل">✕</button></div>' + inner + '</div>';
    d.body.appendChild(box);
    box.addEventListener('click', function (e) { var t = e.target.closest('[data-gm-close]'); if (t) close(box); });
    return box;
  }
  function hhmm(t) { try { return new Date(t).toLocaleString('ar-EG-u-nu-latn', { weekday: 'short', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function other(visitId, c) {
    if (!owes(c, visitId)) { toast('افتح الزيارة تاني وجرّب', 'error'); return false; }
    ask(c, visitId).then(function (info) { otherShift(visitId, c, n(info.to_collect)); }).catch(noAmount);
    return true;
  }
  function otherShift(visitId, c, total) {
    if (!(total > 0)) { toast('مفيش فلوس مطلوبة على الزيارة دي', 'info'); return false; }
    var box = sheet('الفلوس اتسلمت في وردية حد تاني', '<input class="in gm-in" type="search" data-gm-q placeholder="دوّر بالاسم…" aria-label="دوّر على الوردية"><div data-gm-shifts><p class="gm-soft">بيحمّل الورديات…</p></div><p class="gm-soft">ورديات آخر 48 ساعة — الأحدث فوق.</p>', 'data-gm-other');
    var all = [];
    function paint() {
      var qv = (box.querySelector('[data-gm-q]').value || '').trim(), host = box.querySelector('[data-gm-shifts]');
      var rows = all.filter(function (s) { return !qv || String(s.cashier || '').indexOf(qv) > -1; });
      host.innerHTML = rows.length ? rows.map(function (s) {
        return '<button type="button" class="gm-row gm-pick" data-gm-shift="' + esc(s.id) + '"><span class="gm-t"><b>' + esc(s.cashier || '') + '</b><span class="gm-chip">' + (s.status === 'open' ? 'مفتوحة' : 'اتسلّمت') + '</span></span>' +
          '<span class="gm-soft">من ' + esc(hhmm(s.opened_at)) + (s.closed_at ? ' → ' + esc(hhmm(s.closed_at)) : ' — لسه شغالة') + '</span></button>';
      }).join('') : '<p class="gm-soft">مفيش ورديات تانية في آخر 48 ساعة.</p>';
    }
    box.querySelector('[data-gm-q]').addEventListener('input', paint);
    rpc(c, 'shifts').then(function (list) { all = list || []; paint(); }).catch(function (e) { box.querySelector('[data-gm-shifts]').innerHTML = '<p class="gm-warn">' + esc(e.message || 'حصل خطأ') + '</p>'; });
    box.addEventListener('click', function (e) {
      var b = e.target.closest('[data-gm-shift]'); if (!b) return;
      var s = all.filter(function (x) { return x.id === b.getAttribute('data-gm-shift'); })[0]; if (!s) return;
      var sh = box.querySelector('.gm-sheet');
      sh.innerHTML = '<div class="gm-head"><h3>' + esc(s.cashier) + '</h3><button type="button" class="gm-x" data-gm-close aria-label="قفل">✕</button></div>' +
        '<label class="gm-f">المبلغ<input class="in gm-in" type="number" min="1" step="0.01" data-gm-amt value="' + esc(total) + '"></label>' +
        '<p class="gm-ok">كاش — هتتحسب على <b>وردية ' + esc(s.cashier) + '</b>، مش على ورديتك. ورديتك مش هتتغيّر.</p>' +
        '<p class="gm-soft">لو الدفع كان فيزا أو إنستا باي أو محفظة: سجّله على ورديتك بـ«💰 استلمت فلوس» مع رقم العملية.</p>' +
        '<p class="gm-soft">' + (s.status === 'open' ? 'ورديتها مفتوحة: بيوصلها تنبيه، ولما تدوس «أيوه استلمتها» الفلوس بتتسجل على ورديتها.' : 'ورديتها اتسلّمت: بيوصلها تنبيه تأكّد، ولو محدش ردّ خلال يوم بيروح للحسابات.') + '</p>' +
        '<div class="gm-btns"><button type="button" class="btn btn-primary" data-gm-send>سجّل</button><button type="button" class="btn" data-gm-close>إلغاء</button></div><p class="gm-warn" data-gm-err hidden></p>';
      sh.querySelector('[data-gm-send]').onclick = function () {
        var bt = this, amt = Number(sh.querySelector('[data-gm-amt]').value); bt.disabled = true;
        rpc(c, 'request', { visit_id: visitId, shift_id: s.id, amount: amt, method: 'cash' }).then(function () {
          close(box); xs.at = 0; toast('اتبعت ✓ — مستني تأكيد ' + s.cashier, 'success'); if (c.refresh) c.refresh();
        }).catch(function (er) { bt.disabled = false; var el = sh.querySelector('[data-gm-err]'); el.hidden = false; el.textContent = er.message || 'حصل خطأ'; });
      };
    });
    return true;
  }
  function badgeFor(c, v) {
    var m = xs.list && xs.list.visits && xs.list.visits[v.id]; if (!m) return '';
    if (m.status === 'pending' || m.status === 'confirmed_closed') return 'مستنية تأكيد وردية ' + (m.cashier || '');
    return 'مدفوعة ✓ — في وردية ' + (m.cashier || '');
  }
  function inbox(c, host) {
    var L = xs.list || {}, mine = L.for_me || [], queue = L.queue || [];
    var old = host.querySelector('[data-gm-inbox]'); if (old) old.remove();
    if (!mine.length && !queue.length) return;
    var div = d.createElement('section'); div.className = 'gm-inbox'; div.setAttribute('data-gm-inbox', '');
    div.innerHTML = (mine.length ? '<h4>تحصيل على ورديتك — محتاج تأكيدك</h4>' + mine.map(function (x) {
      return '<div class="gm-row" data-gm-req="' + esc(x.id) + '"><div class="gm-t"><b>ملف ' + esc(x.file_no || '') + '</b><span>' + money(x.amount) + ' كاش</span></div>' +
        '<span class="gm-soft">' + esc(hhmm(x.created_at)) + ' — سجّلها ' + esc(x.presser || '') + '</span>' +
        '<div class="gm-btns"><button type="button" class="btn btn-primary" data-gm-yes="' + esc(x.id) + '">أيوه استلمتها</button><button type="button" class="btn" data-gm-no="' + esc(x.id) + '">لأ</button></div></div>';
    }).join('') : '') + (queue.length ? '<h4>تحصيل على وردية تانية — قرار الحسابات</h4>' + queue.map(function (x) {
      return '<div class="gm-row" data-gm-q-row="' + esc(x.id) + '"><div class="gm-t"><b>' + esc(x.cashier || '') + '</b><span>' + money(x.amount) + '</span></div>' +
        '<span class="gm-soft">' + (x.status === 'confirmed_closed' ? 'اتأكدت على وردية اتسلّمت — محتاجة تسوية' : 'محدش ردّ من أكتر من يوم') + ' — سجّلها ' + esc(x.presser || '') + '</span>' +
        '<div class="gm-btns">' + (x.status === 'confirmed_closed' ? '<button type="button" class="btn btn-primary" data-gm-ok="' + esc(x.id) + '">سوّيها</button>' : '<span class="gm-soft">لسه محدش أكّد — كلّم صاحبة الوردية، أو ارفض</span>') + '<button type="button" class="btn" data-gm-ref="' + esc(x.id) + '">ارفض</button></div></div>';
    }).join('') : '');
    host.insertBefore(div, host.firstChild);
    function act(action, payload, okMsg) { return rpc(c, action, payload).then(function () { toast(okMsg, 'success'); xs.at = 0; if (c.refresh) c.refresh(); else load(c, host); }).catch(function (e) { toast(e.message || 'حصل خطأ', 'error'); }); }
    function reason(title, cb) {
      var b = sheet(title, '<label class="gm-f">السبب<input class="in gm-in" data-gm-why></label><div class="gm-btns"><button type="button" class="btn btn-primary" data-gm-why-ok>تمام</button><button type="button" class="btn" data-gm-close>إلغاء</button></div>', 'data-gm-reason');
      b.querySelector('[data-gm-why-ok]').onclick = function () { var v = b.querySelector('[data-gm-why]').value.trim(); if (v.length < 3) { b.querySelector('[data-gm-why]').focus(); return; } close(b); cb(v); };
    }
    div.addEventListener('click', function (e) {
      var t = e.target.closest('button'); if (!t) return;
      if (t.hasAttribute('data-gm-yes')) { t.disabled = true; act('confirm', { id: t.getAttribute('data-gm-yes') }, 'اتسجلت على ورديتك ✓'); }
      else if (t.hasAttribute('data-gm-no')) reason('ليه لأ؟', function (why) { act('deny', { id: t.getAttribute('data-gm-no'), reason: why }, 'اترفض — رجعت للي سجّلها'); });
      else if (t.hasAttribute('data-gm-ok')) act('decide', { id: t.getAttribute('data-gm-ok'), approve: true }, 'اتسوّت ✓');
      else if (t.hasAttribute('data-gm-ref')) reason('سبب الرفض', function (why) { act('decide', { id: t.getAttribute('data-gm-ref'), approve: false, note: why }, 'اترفضت'); });
    });
  }
  function load(c, host) {
    return rpc(c, 'list').then(function (l) { xs.list = l || {}; xs.at = Date.now(); if (host) inbox(c, host); return xs.list; }).catch(function () { return null; });
  }
  function decorate(c, section) {
    var host = d.querySelector('#root .rx-shell, #root') || d.body;
    if (!xs.at || Date.now() - xs.at > 60000) load(c, host); else inbox(c, host);
  }

  w.SSMPDGotMoney = { open: open, owes: owes, shares: shares, entityVisit: entityVisit, onEntity: onEntity, paidLabel: paidLabel, beforeHandover: beforeHandover, other: other, decorate: decorate, badgeFor: badgeFor, _t: { myRows: myRows, xs: xs, load: load, inbox: inbox } };
})(window, document);
