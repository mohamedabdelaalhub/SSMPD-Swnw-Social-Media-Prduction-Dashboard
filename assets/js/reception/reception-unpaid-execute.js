/* «تنفيذ من غير تحصيل — اكتب السبب» (soft block; owner GO 2026-12-14 «نفذ الباقي بالترتيب»; server public.clinic_reception_holds
   'execute_check' / 'unpaid_reason', mig 20261214180000). Before «تنفيذ» / «تنفيذ الكل» (and the «تنفيذ» step of «إنهاء الزيارة» — it
   runs the same execute / execute_many) for a SELF-PAY patient whose services are not covered by money already collected (his free
   credit + the cash he handed before the service), a small window asks for a short reason (5+ characters) and «كمّل التنفيذ». The server NEVER blocks an execution: the
   reason is stored after the execution as an audit row per service. No window for: a contract / insurance payer, a package
   entitlement, the doctor's own case, a trial workspace, or when the check itself fails (never stops the work).
   Wraps SSMPDDb.receptionCommand (like nurse-performer.js). ✕ / «رجوع» = nothing executed.
   «السداد قبل الفحص» (owner 2026-12-29, 20270103500000): where the branch has it on, a service that must be paid first gets its own window (pay-first.js: «تحصيل» /
   «حالة طارئة») instead of the reason; a refusal of the server opens the same window. Off, or a server without it: exactly as before. */
(function (w, d) {
  'use strict';
  if (w.SSMPDUnpaidExecute) return;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v) : (Math.round((+v || 0) * 100) / 100).toFixed(2); }
  function rpc(ws, action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_holds', { p_workspace: ws, p_action: action, p_payload: payload || {}, p_token: null }))
      .then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function orderIds(a, p) {
    if (!p) return [];
    if (a === 'execute') return p.id ? [p.id] : [];
    return (Array.isArray(p.orders) ? p.orders : []).map(function (o) { return o && (o.id || o.order_id); }).filter(Boolean);
  }
  var EX = { payer: 'على جهة', package: 'من باكج', own_case: 'حالة الدكتور نفسه' };
  /* the window → Promise<reason | null> */
  function ask(check) {
    return new Promise(function (resolve) {
      var o = d.createElement('div'); o.className = 'dp-backdrop pr-backdrop ue-backdrop'; o.setAttribute('data-ue', '');
      var rows = (check.orders || []).map(function (x) {
        return '<tr><td>' + esc(x.name || 'خدمة') + '</td><td class="num">' + money(x.share) + '</td><td>' + (x.exempt ? '<span class="calm-status green">' + esc(EX[x.exempt] || x.exempt) + '</span>' : '<span class="calm-status orange">على المريض</span>') + '</td></tr>';
      }).join('');
      var none = !(+check.credit_free > 0);
      o.innerHTML = '<div class="dp-modal pr-modal ue-modal calm" role="dialog" aria-modal="true" aria-labelledby="ue-t"><header><h2 id="ue-t">تنفيذ من غير تحصيل</h2>' +
        '<button type="button" class="dp-x" data-ue-x aria-label="إغلاق">✕</button></header><div class="dp-body pr-body"><form data-ue-form novalidate>' +
        '<div class="pr-head"><span class="calm-halo orange" aria-hidden="true"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v6M12 16.5h.01"/></svg></span><div><b>' +
        (none ? 'مفيش أي فلوس متحصّلة من المريض للخدمة دي' : 'المتحصّل من المريض مش مكفّي الخدمة') + '</b><small>ينفع تكمّل التنفيذ عادي — بس اكتب السبب، وبيتسجل باسمك.</small></div></div>' +
        '<div class="pr-sum" role="group" aria-label="الأرقام"><div><small>على المريض</small><b>' + money(check.due) + '</b></div><div><small>متحصّل (رصيد + كاش قبل الخدمة)</small><b>' + money(check.credit_free) + '</b></div><div><small>مش متحصّل</small><b class="ue-gap">' + money(check.uncovered) + '</b></div></div>' +
        '<div class="pr-table-wrap"><table class="pr-table"><thead><tr><th scope="col">الخدمة</th><th scope="col" class="num">نصيب المريض</th><th scope="col">مين يدفع</th></tr></thead><tbody>' + rows + '</tbody></table></div>' +
        '<label class="pr-f">ليه هتنفّذ من غير تحصيل؟<input class="calm-input" name="reason" required minlength="5" maxlength="300" placeholder="مثلاً: هيدفع بعد الكشف مع والده" data-ue-reason></label>' +
        '<p class="pr-err" data-ue-err role="alert"></p>' +
        '<div class="pr-foot"><button type="button" class="calm-btn outline" data-ue-back>رجوع — حصّل الأول</button><button type="submit" class="calm-btn primary" data-ue-go>كمّل التنفيذ</button></div></form></div></div>';
      d.body.appendChild(o);
      var f = o.querySelector('form'), inp = f.elements.reason, err = o.querySelector('[data-ue-err]');
      function end(v) { o.remove(); d.removeEventListener('keydown', key); resolve(v); }
      function key(e) { if (e.key === 'Escape') end(null); }
      d.addEventListener('keydown', key);
      o.querySelector('[data-ue-x]').onclick = function () { end(null); };
      o.querySelector('[data-ue-back]').onclick = function () { end(null); };
      o.addEventListener('click', function (e) { if (e.target === o) end(null); });
      f.onsubmit = function (e) { e.preventDefault(); var v = String(inp.value || '').trim(); if (v.length < 5) { err.textContent = 'اكتب السبب (5 حروف على الأقل)'; inp.focus(); return; } end(v); };
      setTimeout(function () { try { inp.focus(); } catch (e) {} }, 0);
    });
  }
  function cancelled() { var e = new Error('ما اتنفذتش — اكتب سبب التنفيذ من غير تحصيل أو حصّل الأول'); e.hint = 'unpaid_cancelled'; return e; }
  function payFirst(ws, ids) {   // the services that must be paid first → their window; null = none (off, or no answer)
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function' || !w.SSMPDLazy) return Promise.resolve(null);
    return Promise.resolve(c.rpc('clinic_reception_pay_first', { p_action: 'check', p_payload: { workspace_id: ws, order_ids: ids } })).then(function (r) {
      var a = r && !r.error && r.data; if (!a || !a.on || !(a.rows || []).some(function (x) { return x.state === 'unpaid'; })) return null;
      return w.SSMPDLazy.script(['assets/js/pay-first.js?v=h-f1419344ef25']).then(function () { return w.SSMPDPayFirst.ask(a).then(function (go) { return { go: go, rows: w.SSMPDPayFirst.waiting(a) }; }); });
    }).catch(function () { return null; });
  }
  function stopped(p) {   // «تحصيل» opens once the window of «تنفيذ» is out of the way; nothing was performed
    if (p.go === 'collect') setTimeout(function () { w.SSMPDPayFirst.collect(w.SSMPDReception && w.SSMPDReception.ctx && w.SSMPDReception.ctx(), p.rows[0].visit_id, p.rows); }, 0);
    var e = new Error('لم تُنفَّذ الخدمة: بانتظار السداد.'); e.hint = 'unpaid_cancelled'; return e;
  }
  function wrapDb() {
    var D = w.SSMPDDb; if (!D || typeof D.receptionCommand !== 'function') return false; if (D.__ueWrapped) return true;
    var orig = D.receptionCommand; D.__ueWrapped = true;
    D.receptionCommand = function (ws, a, p, t) {
      var self = this, args = arguments;
      if ((a !== 'execute' && a !== 'execute_many') || !p || p.unpaid_checked) return orig.apply(self, args);
      var ids = orderIds(a, p); if (!ids.length) return orig.apply(self, args);
      function run() {   // the server may still refuse (money taken for something else): the same window, then the same call
        return Promise.resolve(orig.apply(self, args)).catch(function (e) {
          if (!/بانتظار السداد/.test(e && e.message || '')) throw e;
          return payFirst(ws, ids).then(function (p) { if (!p) throw e; if (p.go !== 'emergency') throw stopped(p); return orig.apply(self, args); });
        });
      }
      return rpc(ws, 'execute_check', { order_ids: ids }).catch(function () { return null; }).then(function (chk) {
        if (!chk || !chk.needs_reason) return run();
        return payFirst(ws, ids).then(function (p) { if (!p) return ask(chk); if (p.go !== 'emergency') throw stopped(p); return true; }).then(function (reason) {
          if (reason === true) return run();   // «حالة طارئة» is recorded with the name of who decided: no second reason
          if (!reason) throw cancelled();
          return Promise.resolve(orig.apply(self, args)).then(function (res) {
            return rpc(ws, 'unpaid_reason', { order_ids: ids, reason: reason, uncovered: chk.uncovered, context: a }).catch(function () { return null; }).then(function () { return res; });
          });
        });
      });
    };
    return true;
  }
  if (!wrapDb()) { var tries = 0, iv = setInterval(function () { if (wrapDb() || ++tries > 100) clearInterval(iv); }, 100); }
  w.SSMPDUnpaidExecute = { wrapDb: wrapDb, ask: ask, _t: { orderIds: orderIds } };
})(window, document);
