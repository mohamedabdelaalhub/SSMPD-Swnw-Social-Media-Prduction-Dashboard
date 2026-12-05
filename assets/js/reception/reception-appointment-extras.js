/* SSMPD — «التحاليل في نفس الحجز» on the «تشغيل اليوم» cards (owner 2026-12-05; mig 20261205450000).
   A booking with extra lines (clinic_reception_appointment_extra_lines) shows ONE card with all of them:
     before «وصل»: «+ Urine Analysis، Stool Analysis — على نفس الحجز، هتتضاف عند الوصول»
     after  «وصل»: «+ … — على نفس الزيارة» (and a line that was refused: «ما اتضافتش: السبب»).
   decorateBoard(root, c) is called by today-operations-v2.js enhance(); the list is read at most every 20 s. Read-only. */
(function (w, d) {
  'use strict';
  var st = { at: 0, ws: null, rows: [], busy: false };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function css() {
    if (d.getElementById('apx-css')) return;
    var s = d.createElement('style'); s.id = 'apx-css';
    s.textContent = '.apx-chip{display:inline-flex;flex-wrap:wrap;gap:4px;align-items:center;font-size:12px;border-radius:999px;padding:3px 10px;margin:4px 0;background:#EAF0FF;color:#0F369D;border:1px solid #C9D6F2}' +
      '.apx-chip.done{background:#E5F7F8;color:#00757E;border-color:#B6E9EC}.apx-err{display:block;font-size:12px;color:#B42318;margin-top:2px}';
    d.head.appendChild(s);
  }
  function load(ws) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || !c.rpc || st.busy) return Promise.resolve(st.rows);
    st.busy = true;
    return Promise.resolve(c.rpc('clinic_reception_appointment_extra_lines', { p_workspace: ws, p_action: 'list', p_payload: {} })).then(function (r) {
      st.busy = false; st.at = Date.now(); st.ws = ws; st.rows = (r && !r.error && r.data && r.data.rows) || []; return st.rows;
    }, function () { st.busy = false; st.at = Date.now(); return st.rows; });
  }
  function paint(root) {
    css();
    var by = {};
    st.rows.forEach(function (x) { (by[x.appointment_id] = by[x.appointment_id] || []).push(x); });
    root.querySelectorAll('.journey-card[data-appointment]').forEach(function (card) {
      var list = by[card.dataset.appointment] || [], old = card.querySelector('[data-apx]');
      var sig = list.map(function (x) { return x.id + (x.added ? '+' : '-') + (x.error ? 'e' : ''); }).join(',');
      if (old && old.getAttribute('data-sig') === sig) return; if (old) old.remove(); if (!list.length) return;
      var added = list.every(function (x) { return x.added; }), bad = list.filter(function (x) { return !x.added && x.error; });
      var box = d.createElement('div'); box.setAttribute('data-apx', ''); box.setAttribute('data-sig', sig);
      box.innerHTML = '<span class="apx-chip' + (added ? ' done' : '') + '">+ ' + list.map(function (x) { return esc(x.name) + (+x.quantity > 1 ? ' ×' + (+x.quantity) : ''); }).join('، ') +
        ' — ' + (added ? 'على نفس الزيارة' : 'على نفس الحجز، هتتضاف عند الوصول') + '</span>' +
        bad.map(function (x) { return '<small class="apx-err">ما اتضافتش «' + esc(x.name) + '»: ' + esc(x.error) + ' — ضيفها من «تفاصيل الزيارة»</small>'; }).join('');
      var anchor = card.querySelector('.journey-card-actions');
      if (anchor && anchor.parentNode) anchor.parentNode.insertBefore(box, anchor); else card.appendChild(box);
    });
  }
  function decorateBoard(root, c) {
    var ws = c && c.workspace; if (!root || !ws) return;
    if (st.ws === ws && Date.now() - st.at < 20000) { paint(root); return; }
    load(ws).then(function () { if (root.isConnected) paint(root); });
  }
  w.SSMPDApptExtras = { decorateBoard: decorateBoard, _state: st, _reset: function () { st.at = 0; st.rows = []; st.ws = null; } };
})(window, document);
