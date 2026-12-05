/* SSMPD — «تحذير الزيارة الفاضية» (owner 2026-12-05 «اعمل تحذير الزيارة الفاضية»). A WARNING, never a block:
   1) «إنهاء الزيارة» / «خلص» when the visit has no service left (every order cancelled, or none at all) → a window:
        «مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك عايز تقفلها؟»
        «رجوع» (focused, the default) / ✕ / Esc / a click outside → nothing is sent;  «أيوه اقفلها» → the close goes on as before.
      Hooked inside SSMPDVisitSupplies.finishGuard, the one gate every finish button already passes (today board v1 + v2 and
      «تفاصيل الزيارة» → «إنهاء الزيارة»). The visit's orders come from the live read clinic_reception_visit_supplies('list')
      (cancelled orders are not in it). An order still waiting is not «empty»: the server either executes the simple primary
      service by itself or refuses the close until it is executed / cancelled. Any read error → no window (never blocks).
   2) «إلغاء الطلب» on a package session (order.entitlement_id) → before the reason form:
        «دي جلسة من باكيدج المريض — لو اتلغت مش هتتخصم من الباكيدج ومفيش نسبة للدكتور. متأكد؟»
        «رجوع» (default) / ✕ / Esc → no form;  «أيوه الغيها» → the usual «إلغاء خدمة لم تنفذ» form.
   No server change. SSMPDEmptyVisit.ask / isEmpty / finishOk / cancelOk are exposed for the tests. */
(function (w) {
  'use strict';
  var d = w.document;
  var TEXT = {
    empty: { title: '⚠ زيارة من غير ولا خدمة', msg: 'مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك عايز تقفلها؟', yes: 'أيوه اقفلها' },
    pkg: { title: '⚠ جلسة من الباكيدج', msg: 'دي جلسة من باكيدج المريض — لو اتلغت مش هتتخصم من الباكيدج ومفيش نسبة للدكتور. متأكد؟', yes: 'أيوه الغيها' }
  };
  function css() {
    if (d.getElementById('empty-visit-css')) return;
    var s = d.createElement('style'); s.id = 'empty-visit-css';
    s.textContent = '.emv-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100001;padding:16px}' +
      '.emv{background:#fff;border-radius:16px;max-width:460px;width:100%;box-shadow:0 20px 50px rgba(15,54,157,.25);overflow:hidden;font-family:inherit}' +
      '.emv-head{background:#0F369D;color:#fff;display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 16px;font-weight:700}' +
      '.emv-x{background:rgba(255,255,255,.18);border:0;color:#fff;border-radius:8px;width:32px;height:32px;font-size:16px;cursor:pointer}' +
      '.emv-body{padding:16px;display:grid;gap:14px}' +
      '.emv-msg{margin:0;border:2px solid #F15A22;background:#FFF4EE;border-radius:12px;padding:12px;line-height:1.9;font-size:14px;color:#16212E;font-weight:700}' +
      '.emv-btns{display:flex;gap:8px;flex-wrap:wrap}.emv-btns .btn{flex:1;min-width:140px}';
    d.head.appendChild(s);
  }
  /* kind: 'empty' | 'pkg' → Promise<boolean> (true only on «أيوه …») */
  function ask(kind) {
    var t = TEXT[kind] || TEXT.empty; css();
    return new Promise(function (done) {
      var back = d.createElement('div'); back.className = 'emv-back'; back.setAttribute('data-empty-visit', kind);
      back.innerHTML = '<div class="emv" role="alertdialog" aria-modal="true" aria-labelledby="emv-title" aria-describedby="emv-msg">' +
        '<div class="emv-head"><span id="emv-title">' + t.title + '</span><button type="button" class="emv-x" data-emv-x aria-label="قفل">✕</button></div>' +
        '<div class="emv-body"><p class="emv-msg" id="emv-msg" data-emv-msg>' + t.msg + '</p>' +
        '<div class="emv-btns"><button type="button" class="btn btn-primary" data-emv-back>رجوع</button>' +
        '<button type="button" class="btn btn-danger" data-emv-yes>' + t.yes + '</button></div></div></div>';
      d.body.appendChild(back);
      function finish(v) { d.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish(false); } }
      d.addEventListener('keydown', key, true);
      back.querySelector('[data-emv-yes]').onclick = function () { finish(true); };
      back.querySelector('[data-emv-back]').onclick = function () { finish(false); };
      back.querySelector('[data-emv-x]').onclick = function () { finish(false); };
      back.addEventListener('click', function (e) { if (e.target === back) finish(false); });
      var def = back.querySelector('[data-emv-back]'); if (def && def.focus) def.focus();
    });
  }
  /* true when nothing is left on the visit (all cancelled / none); false on any doubt */
  function isEmpty(workspace, visitId) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c || !workspace || !visitId) return Promise.resolve(false);
    return Promise.resolve(c.rpc('clinic_reception_visit_supplies', { p_workspace: workspace, p_action: 'list', p_payload: { visit_id: visitId } }))
      .then(function (r) {
        if (!r || r.error || !r.data || !Array.isArray(r.data.orders)) return false;
        if (r.data.visit && r.data.visit.status && r.data.visit.status !== 'open') return false;
        return r.data.orders.filter(function (o) { return o && o.status !== 'cancelled'; }).length === 0;
      }, function () { return false; });
  }
  /* finishGuard hook: chk = clinic_reception_finish_check result → Promise<boolean> (false = stop) */
  function finishOk(workspace, chk) {
    if (!chk || !chk.visit_id) return Promise.resolve(true);
    return isEmpty(workspace, chk.visit_id).then(function (empty) { return empty ? ask('empty') : true; });
  }
  /* «إلغاء الطلب»: order → Promise<boolean> */
  function cancelOk(order) { return order && order.entitlement_id ? ask('pkg') : Promise.resolve(true); }
  w.SSMPDEmptyVisit = { ask: ask, isEmpty: isEmpty, finishOk: finishOk, cancelOk: cancelOk, TEXT: TEXT };
})(window);
