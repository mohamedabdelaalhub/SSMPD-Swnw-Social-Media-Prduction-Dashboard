/* «الغلطة دي على مين» (owner 2026-12-14, سيا الأحمر والعصفورة بيعدّوا أخطاء كل موظف): a small line under each report in «تصحيح الأخطاء»
   (finance-corrections.js rows .cr-row[data-cr-row]) — the accounts pick who made the mistake, with a searchable list and ✕.
   Server: public.sia_mistake_owner('get' | 'people' | 'set') — accountant / financial manager / GM / super admin only; every change is a
   line in the report's history. Anyone else: the server refuses 'get' and nothing shows (rule 9). The row file itself is not touched. */
(function (w) {
  'use strict';
  var d = w.document, ROLES = ['accountant', 'financial_manager', 'general_manager', 'super_admin'];
  var S = { off: false, seen: {}, owner: {}, people: null, pick: null, t: 0 };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function allowed() { var a = admin(); if (!a) return false; var r = a.roles || [a.role]; return ROLES.some(function (x) { return r.indexOf(x) >= 0; }); }
  function rpc(a, p) { var c = w.SSMPDDb && w.SSMPDDb.client; return c && c.rpc ? c.rpc('sia_mistake_owner', { p_action: a, p: p || {} }).then(function (r) { if (r.error) throw new Error(r.error.message || 'خطأ'); return r.data; }) : Promise.reject(new Error('مفيش اتصال')); }
  function fold(v) { return String(v || '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').toLowerCase(); }
  function line(id) {
    var o = S.owner[id];
    return 'الغلطة على: <b>' + esc(o && o.name ? o.name : 'مش محدد') + '</b> <button type="button" class="btn ghost sia-mo-btn" data-sia-mo-set="' + esc(id) + '">' + (o && o.name ? 'غيّر' : 'حدّد') + '</button>';
  }
  function paintRow(row) {
    var id = row.getAttribute('data-cr-row'), box = row.querySelector('[data-sia-mo]');
    if (!(id in S.owner)) return;
    if (!box) { box = d.createElement('div'); box.className = 'sia-mo'; box.setAttribute('data-sia-mo', ''); var acts = row.querySelector('.cr-acts'); if (acts) row.insertBefore(box, acts); else row.appendChild(box); }
    box.innerHTML = line(id);
  }
  function scan() {
    S.t = 0; if (S.off || !allowed()) return;
    var rows = d.querySelectorAll('.cr-row[data-cr-row]'), need = [];
    rows.forEach(function (r) { var id = r.getAttribute('data-cr-row'); if (id in S.owner) { if (!r.querySelector('[data-sia-mo]')) paintRow(r); } else if (!S.seen[id]) { S.seen[id] = 1; need.push(id); } });
    if (!need.length) return;
    rpc('get', { ids: need }).then(function (list) {
      need.forEach(function (id) { S.owner[id] = null; });
      (list || []).forEach(function (x) { S.owner[x.id] = x.made_by ? { id: x.made_by, name: x.name } : null; });
      d.querySelectorAll('.cr-row[data-cr-row]').forEach(paintRow);
    }).catch(function () { S.off = true; });
  }
  function closePick() { if (S.pick) { S.pick.remove(); S.pick = null; } }
  function openPick(id) {
    closePick();
    var p = d.createElement('div'); p.className = 'sia-mo-pop'; p.setAttribute('role', 'dialog'); p.setAttribute('aria-label', 'الغلطة دي على مين');
    p.innerHTML = '<div class="sia-mo-card"><div class="sia-mo-head"><button type="button" class="sia-mo-x" data-sia-mo-back aria-label="رجوع">→</button><b>الغلطة دي على مين؟</b><button type="button" class="sia-mo-x" data-sia-mo-close aria-label="قفل">✕</button></div>' +
      '<input type="search" class="sia-mo-q" data-sia-mo-q placeholder="دوّر بالاسم" aria-label="دوّر بالاسم"><div class="sia-mo-list" data-sia-mo-list><p>بجيب الأسماء…</p></div>' +
      '<small class="sia-mo-note">بيتحسب على الموظف في الجني الأحمر والعصفورة، وبيتكتب في سجل البلاغ.</small></div>';
    d.body.appendChild(p); S.pick = p;
    var list = p.querySelector('[data-sia-mo-list]'), q = p.querySelector('[data-sia-mo-q]');
    function draw() {
      var f = fold(q.value.trim()), cur = S.owner[id], ppl = (S.people || []).filter(function (x) { return !f || fold(x.name).indexOf(f) >= 0; });
      list.innerHTML = '<button type="button" class="sia-mo-it" data-sia-mo-who="">مش محدد</button>' + ppl.map(function (x) {
        return '<button type="button" class="sia-mo-it' + (cur && cur.id === x.id ? ' sia-mo-cur' : '') + '" data-sia-mo-who="' + esc(x.id) + '">' + esc(x.name) + '</button>'; }).join('') + (ppl.length ? '' : '<p>مفيش اسم كده.</p>');
    }
    (S.people ? Promise.resolve(S.people) : rpc('people').then(function (r) { S.people = r || []; return S.people; })).then(draw).catch(function (e) { list.innerHTML = '<p>' + esc(e.message) + '</p>'; });
    q.addEventListener('input', draw);
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); closePick(); } });
    p.addEventListener('click', function (e) {
      if (e.target === p || e.target.closest('[data-sia-mo-close],[data-sia-mo-back]')) return closePick();
      var b = e.target.closest('[data-sia-mo-who]'); if (!b) return;
      var who = b.getAttribute('data-sia-mo-who') || null; b.disabled = true;
      rpc('set', { id: id, admin_id: who }).then(function (r) {
        S.owner[id] = who ? { id: who, name: r && r.name } : null; closePick();
        d.querySelectorAll('.cr-row[data-cr-row="' + (w.CSS && w.CSS.escape ? w.CSS.escape(id) : id) + '"]').forEach(paintRow);
        if (w.SSMPDToast) w.SSMPDToast.show(who ? 'اتسجّلت على ' + (r && r.name || '') : 'اتشالت', 'success');
      }).catch(function (e2) { b.disabled = false; if (w.SSMPDToast) w.SSMPDToast.show(e2.message, 'error'); });
    });
    setTimeout(function () { q.focus(); }, 0);
  }
  d.addEventListener('click', function (e) { var b = e.target.closest && e.target.closest('[data-sia-mo-set]'); if (b) { e.preventDefault(); openPick(b.getAttribute('data-sia-mo-set')); } });
  function start() {
    new w.MutationObserver(function () { if (!S.t && !S.off) S.t = setTimeout(scan, 120); }).observe(d.body, { childList: true, subtree: true });
    scan();
  }
  w.SSMPDSiaMistakeOwner = { scan: scan, _state: S };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window);
