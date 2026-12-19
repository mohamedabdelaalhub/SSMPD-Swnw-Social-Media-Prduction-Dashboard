/* «زيارات مفتوحة بها خدمات لم تُنفَّذ» + «مفتوحة منذ أمس» (owner 2026-12-18 via main 10, part b; mockup
   docs/ui-references/mockups/execute-before-collect.html). Real case: live visit 639 stayed open ~20 h with a service never executed —
   no screen showed it, because the reception snapshot only carries visits opened in the shown day range.
   Server: public.clinic_reception_open_waiting_visits(workspace) (20261218460000, read-only, workspace «view»).
   1) beforeEnd(next): «درجي» → «اقفل ورديتي وسلّم» first lists the open visits that still have a waiting service (file no., visit no.,
      services, opened time, who opened). A WARNING only: «متابعة إغلاق الوردية» always goes on to the usual end-of-shift screen;
      «رجوع» / ✕ / Esc stay. Nothing in the list → straight on. Any read error → straight on (never blocks).
   2) banner(host): a red line «⚠ زيارات مفتوحة منذ أمس (N)» in «درجي» when a visit from an earlier work day is still open with a waiting
      service → the same list (without «متابعة»).
   Per row «نفّذ» / «إنهاء» open THAT visit on its own day in «خدمات العيادات الخارجية» (SSMPDReception.openAppointment), where the
   usual «تنفيذ» and «إنهاء الزيارة» buttons (and #1167's «✓ نفّذ وحصّل») already work — no new write path. Loaded with its screen
   (SSMPDLazy). Every window has ✕ (rule 10). */
(function (w, d) {
  'use strict';
  var CACHE_MS = 60000, cache = null;
  var CSS = '.ov-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100001;padding:16px}' +
    '.ov{background:#fff;border-radius:16px;max-width:460px;width:100%;max-height:88vh;overflow:auto;box-shadow:0 20px 50px rgba(15,54,157,.25)}' +
    '.ov-head{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:14px 16px;border-bottom:1px solid #E3E9F4}' +
    '.ov-head b{color:var(--c-primary,#0F369D);font-size:16px}.ov-x{width:40px;height:40px;border-radius:10px;border:1px solid #E3E9F4;background:#fff;font-size:16px;flex-shrink:0}' +
    '.ov-body{padding:14px 16px;display:grid;gap:10px}.ov-warn{background:#FFF3EC;border:1px solid #F8C9AF;color:#8A3410;border-radius:12px;padding:10px 12px;font-weight:700;margin:0}' +
    '.ov-row{border:1px solid #E3E9F4;border-radius:12px;padding:10px 12px;display:grid;gap:6px}.ov-l1{display:flex;justify-content:space-between;align-items:center;gap:8px;font-weight:700}' +
    '.ov-l2{font-size:12px;color:#6B7686;line-height:1.7}.ov-badge{font-size:11px;font-weight:700;padding:3px 9px;border-radius:999px;white-space:nowrap}' +
    '.ov-badge.old{background:var(--c-negative,#D0402A);color:#fff}.ov-badge.today{background:#FFF3EC;color:#A2400F}' +
    '.ov-btns{display:flex;gap:8px}.ov-btns .btn{flex:1;min-height:40px}.ov-note{font-size:12px;color:#5B6777;background:#F5F7FC;border-radius:10px;padding:8px 10px;margin:0}' +
    '.ov-more{width:100%;min-height:40px}.ov-foot{display:grid;gap:8px;padding:0 16px 16px}.ov-banner{display:flex;align-items:center;justify-content:space-between;gap:8px;width:100%;margin:8px 0 0;' +
    'background:#FDECEA;border:1px solid var(--c-negative,#D0402A);color:#8E2A1B;border-radius:12px;padding:8px 12px;font:inherit;font-weight:700;text-align:right;cursor:pointer}';
  function css() { if (d.getElementById('ov-css')) return; var s = d.createElement('style'); s.id = 'ov-css'; s.textContent = CSS; d.head.appendChild(s); }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function age(r) { var n = Number(r && r.age_days); return isFinite(n) ? n : (r && r.before_today ? 1 : 0); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function time(iso) {
    try { return new Date(iso).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', hour: '2-digit', minute: '2-digit' }); }
    catch (e) { return String(iso || '').slice(0, 16).replace('T', ' '); }
  }
  function workspace() {
    var R = w.SSMPDReception, own = R && R.workspace ? R.workspace() : null;
    if (own) return Promise.resolve(own);
    var D = w.SSMPDDb;
    if (!D || !D.receptionWorkspaces) return Promise.resolve(null);
    return Promise.resolve(D.receptionWorkspaces()).then(function (l) { var x = (l || []).filter(function (s) { return s.mode === 'live'; })[0]; return x ? x.id : null; }, function () { return null; });
  }
  /* → Promise<rows | null (unknown)> ; never rejects */
  function list(force) {
    if (!force && cache && Date.now() - cache.at < CACHE_MS) return Promise.resolve(cache.rows);
    var c = client(); if (!c) return Promise.resolve(null);
    return workspace().then(function (ws) {
      if (!ws) return null;
      return Promise.resolve(c.rpc('clinic_reception_open_waiting_visits', { p_workspace: ws })).then(function (r) {
        if (!r || r.error || !Array.isArray(r.data)) return null;
        cache = { at: Date.now(), rows: r.data }; return r.data;
      });
    }).catch(function () { return null; });
  }
  function goVisit(row) {
    var R = w.SSMPDReception;
    if (!R || !R.openAppointment || !row.appointment_id) { if (w.SSMPDToast) w.SSMPDToast.show('افتح «خدمات العيادات الخارجية» يوم ' + (row.work_day || ''), 'warning'); return; }
    Promise.resolve(R.openAppointment(row.appointment_id, String(row.work_day || '').slice(0, 10))).catch(function (e) { if (w.SSMPDToast) w.SSMPDToast.show(e.message || 'تعذّر فتح الزيارة', 'error'); });
  }
  /* the list window; opts.onContinue → «متابعة إغلاق الوردية» */
  function open(rows, opts) {
    opts = opts || {}; css();
    var old = d.querySelector('[data-ov]'); if (old) old.remove();
    /* the last 2 work days first; older ones folded under «عرض الأقدم (N)» (old trial leftovers must not bury today's) */
    var recent = rows.filter(function (r) { return !(age(r) > 1); }), older = rows.filter(function (r) { return age(r) > 1; });
    var back = d.createElement('div'); back.className = 'ov-back'; back.setAttribute('data-ov', opts.onContinue ? 'end' : 'list');
    back.innerHTML = '<div class="ov" role="dialog" aria-modal="true" aria-labelledby="ov-t">' +
      '<div class="ov-head"><b id="ov-t">' + (opts.onContinue ? 'إغلاق الوردية' : 'زيارات مفتوحة') + '</b><button type="button" class="ov-x" data-ov-x aria-label="إغلاق">✕</button></div>' +
      '<div class="ov-body"><p class="ov-warn" data-ov-count>زيارات مفتوحة بها خدمات لم تُنفَّذ (' + recent.length + ')</p>' +
      recent.map(function (r) { return rowHtml(r, rows.indexOf(r)); }).join('') +
      (older.length ? '<button type="button" class="btn ov-more" data-ov-more aria-expanded="false">عرض الأقدم (' + older.length + ')</button>' +
        '<div data-ov-older hidden>' + older.map(function (r) { return rowHtml(r, rows.indexOf(r)); }).join('') + '</div>' : '') +
      '<p class="ov-note">«نفّذ» و«إنهاء» يفتحان الزيارة في يومها بأزرارها المعتادة. «إنهاء» يطلب سبب إلغاء الخدمة غير المنفّذة كما هو معمول به حالياً.' +
      (opts.onContinue ? ' القائمة للتنبيه فقط، ويمكن إغلاق الوردية بشكل طبيعي.' : '') + '</p></div>' +
      '<div class="ov-foot">' + (opts.onContinue ? '<button type="button" class="btn btn-primary" data-ov-continue>متابعة إغلاق الوردية</button>' : '') +
      '<button type="button" class="btn" data-ov-back>رجوع</button></div></div>';
    function rowHtml(r, i) {
        var names = (r.services || []).map(function (s) { return s.name || 'خدمة'; }).join('، ');
        return '<div class="ov-row" data-ov-row="' + esc(r.visit_id) + '"><div class="ov-l1"><span>' + esc(names) + '</span>' +
          (r.before_today ? '<span class="ov-badge old" data-ov-old>' + (age(r) > 1 ? 'مفتوحة منذ ' + age(r) + ' أيام' : 'مفتوحة منذ أمس') + '</span>' : '<span class="ov-badge today">اليوم</span>') + '</div>' +
          '<div class="ov-l2">ملف ' + esc(r.file_no || '—') + ' · زيارة ' + esc(r.visit_no) + ' · فُتحت ' + esc(time(r.opened_at)) +
          (r.opened_by ? ' · بواسطة ' + esc(r.opened_by) : '') + '</div>' +
          '<div class="ov-btns"><button type="button" class="btn btn-primary" data-ov-go="exec" data-i="' + i + '" title="يفتح الزيارة في يومها لتنفيذ الخدمة">نفّذ</button>' +
          '<button type="button" class="btn" data-ov-go="finish" data-i="' + i + '" title="يفتح الزيارة في يومها لإنهائها">إنهاء</button></div></div>';
    }
    d.body.appendChild(back);
    function close() { d.removeEventListener('keydown', key, true); back.remove(); }
    function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); close(); } }
    d.addEventListener('keydown', key, true);
    back.querySelector('[data-ov-x]').onclick = close;
    back.querySelector('[data-ov-back]').onclick = close;
    back.addEventListener('click', function (e) { if (e.target === back) close(); });
    var more = back.querySelector('[data-ov-more]');
    if (more) more.onclick = function () { var box = back.querySelector('[data-ov-older]'), shown = box.hidden; box.hidden = !shown; more.setAttribute('aria-expanded', String(shown)); more.textContent = (shown ? 'إخفاء الأقدم (' : 'عرض الأقدم (') + older.length + ')'; };
    var cont = back.querySelector('[data-ov-continue]'); if (cont) cont.onclick = function () { close(); opts.onContinue(); };
    Array.prototype.forEach.call(back.querySelectorAll('[data-ov-go]'), function (b) { b.onclick = function () { close(); goVisit(rows[+b.getAttribute('data-i')]); }; });
    var f = back.querySelector(cont ? '[data-ov-continue]' : '[data-ov-back]'); if (f && f.focus) f.focus();
    return back;
  }
  /* «اقفل ورديتي وسلّم»: warning first, then next() */
  function beforeEnd(next) {
    return list(true).then(function (rows) { if (!rows || !rows.some(function (r) { return !(age(r) > 1); })) return next(); open(rows, { onContinue: next }); });
  }
  /* red line in «درجي» while a visit from an earlier work day is still open with a waiting service */
  function banner(host) {
    if (!host) return Promise.resolve(null);
    return list(false).then(function (rows) {
      if (!host.isConnected) return null;
      var old = host.querySelector('[data-ov-banner]'); if (old) old.remove();
      var oldRows = (rows || []).filter(function (r) { return r.before_today && age(r) === 1; });
      if (!oldRows.length) return null;
      css();
      var b = d.createElement('button'); b.type = 'button'; b.className = 'ov-banner'; b.setAttribute('data-ov-banner', '');
      b.innerHTML = '<span>⚠ زيارات مفتوحة منذ أمس (' + oldRows.length + ')</span><span aria-hidden="true">←</span>';
      b.onclick = function () { open(rows); };
      (host.querySelector('[data-rd-home],[data-rd-bar]') || host).appendChild(b);
      return b;
    });
  }
  w.SSMPDOpenVisits = { list: list, open: open, beforeEnd: beforeEnd, banner: banner, reset: function () { cache = null; } };
})(window, document);
