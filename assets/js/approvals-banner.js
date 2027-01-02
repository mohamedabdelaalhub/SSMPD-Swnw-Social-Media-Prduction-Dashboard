/* «طلبات مستنية موافقتك» (المالك 2026-12-02 «موافق على شريط الموافقات بالصوت» — docs/ui-references/mockups/approvals-banner.html;
 * بلاغ المدير المالي: «ماكانش شايف الطلبات دي، عايزها تبقى ظاهرة في وشه دايماً»).
 * For the roles that can approve (the same eligible() + server «visible» flag as «طلبات مستنية موافقة» in تشغيل اليوم):
 *   - a sticky orange bar under the tabs on EVERY screen: «⚠ N طلبات مستنية موافقتك · أقدمها من …» + «افتح الطلبات»;
 *   - an orange count on the bell 🔔 (its own small button — the bell keeps opening the notifications);
 *   - a window (✕ / Esc / outside) with the same request cards and the same «اعتماد» / «رفض» / «تفاصيل» (today-review-inbox.js dialog);
 *   - a new request (the count goes UP) plays the quiet «notify» sound + a toast — the owner's exception to «no sound on refresh».
 * Data: today-review-inbox.js already reads clinic_review_inbox every minute and on returning to the tab; nothing new on the server.
 * Requests stay until a decision is taken (the server keeps them). */
(function (w, d) {
  'use strict';
  var R = function () { return w.SSMPDReviewInbox; }, last = null, told = 0, el = null, badge = null, modal = null, open = {};
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function pending() { var r = R(); if (!r || !r.requests || !r.eligible || !r.eligible()) return []; return r.requests(); }
  function waiting(list) { var r = R(); return list.filter(function (x) { return r && r.actionable ? r.actionable(x) : !x.mine; }); }  /* only what THIS user can decide */
  function ago(iso) { var t = iso ? Date.parse(iso) : NaN; if (isNaN(t)) return ''; var m = Math.max(0, Math.round((Date.now() - t) / 60000));
    if (m < 60) return m <= 1 ? 'من دقيقة' : 'من ' + m + ' دقيقة'; var h = Math.round(m / 60); if (h < 24) return h === 1 ? 'من ساعة' : h === 2 ? 'من ساعتين' : 'من ' + h + ' ساعات'; var dd = Math.round(h / 24); return dd === 1 ? 'من يوم' : 'من ' + dd + ' أيام'; }
  /* the ONE number of requests waiting for this user's decision: the bar, the home cards and «شغلي النهارده» all read it from here */
  function count() { return waiting(pending()).length; }
  /* phones: the bar folds to one row while it is stuck under the header (approvals-banner.css) */
  w.addEventListener('scroll', function () { if (el) el.classList.toggle('is-stuck', w.scrollY > 0 && el.getBoundingClientRect().top <= parseFloat(el.style.getPropertyValue('--apb-top') || 74) + 1); }, { passive: true });
  function oldest(list) { var t = list.map(function (x) { return x.at || x.created_at; }).filter(Boolean).sort()[0]; return t ? ago(t) : ''; }
  function label(n) { return n === 1 ? 'طلب مستني موافقتك' : n === 2 ? 'طلبين مستنيين موافقتك' : n + ' طلبات مستنية موافقتك'; }
  /* ---------- the bar ---------- */
  function bar(list) {
    var tabs = d.getElementById('tabs-bar'), n = waiting(list).length;
    if (!n || !tabs) { if (el) { el.remove(); el = null; } return; }
    if (!el || !el.isConnected) { el = d.createElement('div'); el.className = 'apb-bar'; el.setAttribute('data-apb-bar', ''); el.setAttribute('role', 'status'); el.setAttribute('dir', 'rtl'); tabs.after(el); }
    var top = d.querySelector('.topbar'), h = top ? top.offsetHeight + 'px' : ''; if (h && el.style.getPropertyValue('--apb-top') !== h) el.style.setProperty('--apb-top', h);
    var txt = '<span class="apb-ico" aria-hidden="true">⚠</span><b class="apb-n">' + n + '</b><span class="apb-t">' + (n === 1 ? 'طلب مستني موافقتك' : n === 2 ? 'طلبين مستنيين موافقتك' : 'طلبات مستنية موافقتك') + '</span>' +
      (oldest(waiting(list)) ? '<small class="apb-old">· أقدمها ' + esc(oldest(waiting(list))) + '</small>' : '') + '<button type="button" class="apb-open" data-apb-open>افتح الطلبات</button>';
    if (el.__h !== txt) { el.__h = txt; el.innerHTML = txt; el.querySelector('[data-apb-open]').onclick = openWindow; }
  }
  /* ---------- the bell count ---------- */
  function bell(list) {
    var b = d.getElementById('notif-bell-btn'), n = waiting(list).length, host = b && b.parentNode;
    if (!n || !host) { if (badge) { badge.remove(); badge = null; } return; }
    if (!badge || !badge.isConnected) { badge = d.createElement('button'); badge.type = 'button'; badge.className = 'apb-bell'; badge.setAttribute('data-apb-bell', ''); badge.onclick = function (e) { e.stopPropagation(); openWindow(); }; host.appendChild(badge); }
    if (badge.textContent !== String(n)) { badge.textContent = String(n); badge.title = label(n); badge.setAttribute('aria-label', label(n) + ' — افتح الطلبات'); }
  }
  /* ---------- the window ---------- */
  function cards(list) {
    var r = R(); if (!list.length) return '<p class="apb-empty">مفيش طلبات مستنية دلوقتي ✓</p>';
    return list.map(function (it) { var h = r.itemHtml(it); return '<div class="apb-item" data-apb-item>' + h + '</div>'; }).join('');
  }
  function paintWindow() {
    if (!modal) return; var list = pending(), body = modal.querySelector('[data-apb-list]'), h = cards(list);
    modal.querySelector('[data-apb-title]').textContent = 'طلبات مستنية موافقتك (' + waiting(list).length + ')';
    if (body.__h === h) return; body.__h = h; body.innerHTML = h;
    /* every button of a row works here too (owner 2026-12-23 «قرّر مش شغال»): the inbox wires them all («قرّر», receipts, «افتح وراجع», transfers…),
       then this window takes over «تفاصيل» / «اعتماد» / «رفض» so they redraw it */
    if (R().wireExtra) R().wireExtra(body);
    body.querySelectorAll('[data-tri-details]').forEach(function (b) { var k = b.getAttribute('data-tri-details'); b.onclick = function () { var st = R()._state; st.open[k] = !st.open[k]; body.__h = null; paintWindow(); }; });
    body.querySelectorAll('[data-tri-do]').forEach(function (b) { b.onclick = function () { var it = R().find(b.getAttribute('data-tri-key')); if (it) R().dialog(it, b.getAttribute('data-tri-do') === 'approve'); }; });
    body.querySelectorAll('[data-tri-xfer="recv"]').forEach(function (b) { var f = b.onclick; b.onclick = function () { closeWindow(); if (f) f.call(b); }; });   // «استلم» opens its card, so this window closes first
  }
  function onKey(e) { if (e.key === 'Escape' && modal && !d.querySelector('.tri-modal')) closeWindow(); }
  function closeWindow() { if (!modal) return; modal.remove(); modal = null; d.removeEventListener('keydown', onKey); }
  function openWindow() {
    if (modal) return; modal = d.createElement('div'); modal.className = 'apb-modal'; modal.setAttribute('data-apb-modal', ''); modal.setAttribute('role', 'dialog'); modal.setAttribute('aria-modal', 'true'); modal.setAttribute('dir', 'rtl');
    modal.innerHTML = '<div class="apb-box tri"><div class="apb-head"><h3 data-apb-title>طلبات مستنية موافقتك</h3><button type="button" class="apb-x" data-apb-close aria-label="قفل">✕</button></div><div data-apb-list></div>' +
      '<p class="apb-note">«رفض» بيطلب سبب. اللي عمل الطلب ما يقدرش يعتمده. بعد القرار الطلب بيختفي والعدد بيقل.</p></div>';
    modal.addEventListener('click', function (e) { if (e.target === modal) closeWindow(); });
    modal.querySelector('[data-apb-close]').onclick = closeWindow; d.body.appendChild(modal); d.addEventListener('keydown', onKey);
    paintWindow(); var r = R(); if (r && r.load) Promise.resolve(r.load(true)).then(paintWindow, function () {});
    modal.querySelector('[data-apb-close]').focus();
  }
  /* ---------- tick: cheap (reads the inbox state already loaded); sound only when the count goes UP ---------- */
  function tick() {
    supplyPrices(); purchase();
    var list = pending(), n = waiting(list).length;
    bar(list); bell(list); paintWindow();
    if (n !== told) { told = n; d.dispatchEvent(new w.CustomEvent('ssmpd:approvals-count', { detail: n })); }
    if (last !== null && n > last) {
      try { if (w.SSMPDMotion && w.SSMPDMotion.sound && w.SSMPDMotion.sound.notify) w.SSMPDMotion.sound.notify(); } catch (_) {}
      if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(n - last === 1 ? 'طلب جديد مستني موافقتك' : (n - last) + ' طلبات جديدة مستنية موافقتك', 'info');
    }
    if (R() && R()._state && R()._state.data) last = n;
  }
  /* «أصناف بانتظار التسعير» and «تسجيل سعر الشراء» (20261228180000): loaded only for who uses them */
  var supplies = null;
  function supplyPrices() {
    if (w.SSMPDSupplyPrices) return w.SSMPDSupplyPrices.tick();
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a || !w.SSMPDLazy || supplies) return;
    var roles = w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role];
    if (!d.querySelector('[data-inv-direct-invoice]') && !roles.some(function (r) { return /^(super_admin|general_manager|financial_manager)$/.test(r); })) return;
    supplies = w.SSMPDLazy.css('assets/css/inventory-supplies-price.css?v=h-d6dddf281910')
      .then(function () { return w.SSMPDLazy.script('assets/js/inventory/inventory-supplies-price.js?v=h-356b19358895'); })
      .catch(function () { supplies = null; });
  }
  /* «دورة الشراء» (20270103200000): one question to the server for the roles that can have a step in it; its files load only when it is on for this person in this branch */
  var buying = { who: null, at: 0, on: null };
  function purchase(id) {
    var P = w.SSMPDPurchaseCycle, a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, ask = id !== undefined;
    if (P) { if (ask) P.open(id); else P.tick(); return; }
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!a || !c || !w.SSMPDLazy || buying.on) return;
    if (!ask && buying.who === a.id && Date.now() - buying.at < 600000) return;
    var roles = w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role];
    if (!roles.some(function (r) { return /^(super_admin|general_manager|financial_manager|head_nursing)$/.test(r); })) return;
    buying.who = a.id; buying.at = Date.now();
    Promise.resolve(c.rpc('purchase_cycle', { p_action: 'status', p: {} })).then(function (r) {
      if (!r || r.error || !r.data || !r.data.on) { if (ask && r && r.data && r.data.pick_branch && w.SSMPDToast) w.SSMPDToast.show('اختر الفرع أولًا من أعلى الشاشة', 'info'); return; }
      buying.on = w.SSMPDLazy.css('assets/css/inventory-purchase-cycle.css?v=h-4202c01b2c29').then(function () { return w.SSMPDLazy.script('assets/js/inventory/inventory-purchase-cycle.js?v=h-297222e19bcd'); })
        .then(function () { if (ask) w.SSMPDPurchaseCycle.open(id); }).catch(function () { buying.on = null; });
    }).catch(function () {});
  }
  var timer = null;
  function start() { if (timer) return; tick(); timer = setInterval(tick, 1500); }
  w.SSMPDApprovalsBanner = { purchase: purchase, tick: tick, open: openWindow, close: closeWindow, stop: function () { if (timer) clearInterval(timer); timer = null; } };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  w.SSMPDApprovalsBanner.count = count; told = 0;   // a count told before this line is told again at the next tick
})(window, document);
