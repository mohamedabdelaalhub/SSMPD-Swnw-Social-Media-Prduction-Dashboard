/* HR — «رجع بدري من الإجازة»: cut an approved leave short (owner 2026-12-06, mockup docs/ui-references/mockups/hr-leave-early-return.html
   «موافق، وحد تاني يعتمد، لكن اعمل استثناء للسوبر أدمن يقدر يعتمد لوحده»). «ستايل سونو الهادي» (assets/css/swnw-calm.css, class «calm»).
   Server: public.hr_leave_return(p_action, p_payload) — list / request / review / cancel (20261206400000). HR only; the request waits for
   another HR user, a super admin's request is applied at once. Nothing here writes except through that RPC. */
(function (w, d) {
  'use strict';
  var MONTHS = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  var TYPES = { annual: 'سنوية', casual: 'عارضة', sick: 'مرضية', birth: 'ولادة طفل', excused: 'استثناء' };
  var data = null, loading = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function fdate(s) { var t = String(s || '').slice(0, 10).split('-'); return t.length === 3 ? +t[2] + ' ' + MONTHS[+t[1] - 1] + ' ' + t[0] : '—'; }
  function addDays(s, n) { var t = new Date(String(s).slice(0, 10) + 'T12:00:00Z'); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); }
  function span(a, b) { return Math.round((Date.parse(b + 'T12:00:00Z') - Date.parse(a + 'T12:00:00Z')) / 864e5) + 1; }
  function num(v) { var n = Number(v); return Number.isInteger(n) ? String(n) : n.toFixed(1); }
  function days(n) { n = Number(n); return n === 1 ? 'يوم واحد' : n === 2 ? 'يومين' : num(n) + (n > 2 && n < 11 ? ' أيام' : ' يوم'); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k); }
  function call(action, payload) {
    return w.SSMPDDb.client.rpc('hr_leave_return', { p_action: action, p_payload: payload || {} }).then(function (r) {
      if (r.error) throw Error(r.error.message || 'تعذر التنفيذ'); return r.data;
    });
  }
  function fold(s) { return String(s || '').replace(/[ً-ٟ]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).toLowerCase(); }
  function load() {
    var who = me();
    loading = call('list', {}).then(function (r) { data = r || { can_manage: false, leaves: [] }; data.me = who; loading = null; return data; })
      .catch(function () { data = { can_manage: false, leaves: [], me: who }; loading = null; return data; });
    return loading;
  }
  function me() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a && a.id; }
  function mine() { return data && data.me === me(); }
  function ready() { if (!me()) return Promise.resolve({ can_manage: false, leaves: [] }); return mine() ? Promise.resolve(data) : (loading || load()); }
  function byId(id) { return (data && data.leaves || []).find(function (x) { return x.id === id; }); }
  function reviewCount() { return (data && data.leaves || []).filter(function (x) { return x.can_review; }).length; }

  /* ---------- shell: calm overlay with ✕ (rule 10) ---------- */
  function overlay(cls, label, inner) {
    var origin = d.activeElement, box = d.createElement('div');
    box.className = 'calm lr-overlay ' + cls; box.setAttribute('data-lr-overlay', cls);
    box.innerHTML = '<section class="lr-window calm-card" role="dialog" aria-modal="true" aria-label="' + esc(label) + '">' + inner + '</section>';
    d.body.append(box);
    function close() { box.remove(); if (origin && origin.isConnected) origin.focus(); }
    box.addEventListener('click', function (e) { if (e.target === box || e.target.closest('[data-lr-close]')) close(); });
    box.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.preventDefault(); close(); } });
    var first = box.querySelector('input,textarea,button'); if (first) first.focus();
    return { box: box, close: close };
  }
  var X = '<button type="button" class="calm-icon-btn lr-x" aria-label="قفل" data-lr-close>✕</button>';
  var ICON_BACK = '<span class="calm-halo"><svg viewBox="0 0 24 24"><path d="M9 14 4 9l5-5"/><path d="M4 9h11a5 5 0 0 1 0 10h-3"/></svg></span>';
  var ICON_OK = '<span class="calm-halo green"><svg viewBox="0 0 24 24" style="stroke-width:2.4"><path d="m5 12 5 5L20 7"/></svg></span>';

  /* ---------- «إلغاء الإجازة»: he came to work, the leave did not happen (20270104410000, only when the server says cancel_on). Same request and same second approval as «رجع بدري», from its first day ---------- */
  function wholeBack(x) { return !!x && x.return_date === x.from_date; }
  function voidForm(leave) {
    if (!leave) return;
    var sup = !!(data && data.is_super), o = overlay('lr-void', 'إلغاء الإجازة',
      '<div class="lr-body lr-center">' + X + ICON_BACK + '<h4>إلغاء الإجازة</h4><p>' + esc(leave.name) + ' · إجازة ' + esc(TYPES[leave.leave_type] || '') +
        ' من ' + esc(fdate(leave.from_date)) + ' لـ ' + esc(fdate(leave.to_date)) + ' · ' + esc(days(leave.units)) + '</p></div>' +
      '<form class="lr-fields" novalidate><label>السبب<textarea class="calm-input" name="reason" required minlength="3" maxlength="500" rows="2"></textarea></label>' +
        '<div class="calm-sunk lr-sum">الإجازة كلها هتتلغي، و<b>' + esc(days(leave.units)) + '</b> يرجع للرصيد.<br>أيامها هتبقى شغل عادي: البصمة حضور، ومن غير بصمة غياب.</div><p class="lr-err" role="alert"></p>' +
        '<div class="lr-foot"><span class="lr-hint">' + (sup ? 'إنت سوبر أدمن: الإلغاء بيتسجل ويتعتمد على طول' : 'مفيش تغيير غير لما حد تاني من الموارد البشرية يعتمد') + '</span><span class="lr-grow"></span>' +
          '<button type="button" class="calm-btn outline" data-lr-close>رجوع</button><button type="submit" class="calm-btn primary" data-lr-send>' + (sup ? 'الغي الإجازة' : 'ابعت للمراجعة') + '</button></div></form>');
    var f = o.box.querySelector('form'), err = o.box.querySelector('.lr-err');
    f.onsubmit = function (e) {
      e.preventDefault(); var reason = f.elements.reason.value.trim(); err.textContent = '';
      if (reason.length < 3) { err.textContent = 'اكتب سبب الإلغاء'; return; }
      var btn = f.querySelector('[data-lr-send]'); btn.disabled = true;
      call('request', { id: leave.id, return_date: leave.from_date, reason: reason }).then(function (r) {
        var ok = r && r.status === 'approved'; o.close(); after(ok ? done(leave, r) : null, ok ? 'الإجازة اتلغت' : 'اتبعت للمراجعة — مستني حد تاني من الموارد البشرية يعتمد');
      }).catch(function (x) { btn.disabled = false; err.textContent = (x && x.message) || 'تعذر الحفظ'; });
    };
    return o;
  }

  /* ---------- «رجع بدري» form ---------- */
  function form(leave) {
    if (!leave) return;
    var sup = !!(data && data.is_super), minRet = addDays(leave.from_date, 1), maxRet = leave.to_date;
    var def = String(data && data.today || '') > minRet && String(data && data.today || '') <= maxRet ? data.today : minRet;
    var o = overlay('lr-form', 'رجع بدري من الإجازة',
      '<div class="lr-body lr-center">' + X + ICON_BACK + '<h4>رجع بدري من الإجازة</h4><p>' + esc(leave.name) + ' · إجازة ' + esc(TYPES[leave.leave_type] || '') +
        ' من ' + esc(fdate(leave.from_date)) + ' لـ ' + esc(fdate(leave.to_date)) + ' · ' + esc(days(span(leave.from_date, leave.to_date))) + '</p></div>' +
      '<form class="lr-fields" novalidate>' +
        '<label>رجع الشغل يوم<input class="calm-input" type="date" name="return_date" required min="' + minRet + '" max="' + maxRet + '" value="' + def + '"></label>' +
        '<label data-lr-back hidden>الأيام اللي ترجع للرصيد<input class="calm-input" type="number" name="units_back" min="0" step="0.5" inputmode="decimal"></label>' +
        '<label>السبب<textarea class="calm-input" name="reason" required minlength="3" maxlength="500" rows="2"></textarea></label>' +
        '<div class="calm-sunk lr-sum" data-lr-sum></div><p class="lr-warn" data-lr-warn hidden></p><p class="lr-err" role="alert"></p>' +
        '<div class="lr-foot"><span class="lr-hint">' + (sup ? 'إنت سوبر أدمن: الرجوع بيتسجل ويتعتمد على طول' : 'مفيش تغيير غير لما حد تاني من الموارد البشرية يعتمد') + '</span><span class="lr-grow"></span>' +
          '<button type="button" class="calm-btn outline" data-lr-close>إلغاء</button><button type="submit" class="calm-btn primary" data-lr-send>' + (sup ? 'اعتمد الرجوع' : 'ابعت للمراجعة') + '</button></div>' +
      '</form>');
    var f = o.box.querySelector('form'), sum = o.box.querySelector('[data-lr-sum]'), err = o.box.querySelector('.lr-err'), touched = false;
    function maxBack(ret) { return Math.min(Number(leave.units), Math.max(0, span(ret, leave.to_date))); }
    function minBack(ret) { return Math.max(0, Number(leave.units) - (span(leave.from_date, ret) - 1)); }
    // owner 2026-12-06 «عايز الايام ترجع اوتوماتيك انا مش هقعد اعد اللي باقي»: the days come from the dates; «تعديل» only for an exception
    var odd = Number(leave.units) < span(leave.from_date, leave.to_date);
    function upd() {
      var ret = f.elements.return_date.value, ok = ret && ret >= minRet && ret <= maxRet;
      if (!ok) { sum.innerHTML = 'اختار يوم بين ' + esc(fdate(minRet)) + ' و' + esc(fdate(maxRet)) + '.'; return; }
      var mx = maxBack(ret), mn = minBack(ret), rest = span(ret, leave.to_date), kept = span(leave.from_date, ret) - 1;
      f.elements.units_back.max = mx; f.elements.units_back.min = mn;
      if (!touched) f.elements.units_back.value = mx;
      var back = Number(f.elements.units_back.value || 0);
      sum.innerHTML = 'الإجازة هتبقى <b>من ' + esc(fdate(leave.from_date)) + ' لـ ' + esc(fdate(addDays(ret, -1))) + ' · ' + esc(days(kept)) + '</b><br>' +
        'اتشال منها <b>' + esc(days(rest)) + '</b> (من ' + esc(fdate(ret)) + ' لـ ' + esc(fdate(leave.to_date)) + ')<br>' +
        'يرجع للرصيد <b data-lr-back-val>' + esc(days(back)) + '</b>' + (touched ? '' : ' <button type="button" class="calm-btn quiet lr-edit" data-lr-edit>تعديل</button>') + '<br>' +
        'من ' + esc(fdate(ret)) + ' شغل عادي: البصمة حضور، ومن غير بصمة غياب.';
      var ed = sum.querySelector('[data-lr-edit]'); if (ed) ed.onclick = function () { touched = true; f.querySelector('[data-lr-back]').hidden = false; f.elements.units_back.focus(); upd(); };
      var w = o.box.querySelector('[data-lr-warn]');
      w.hidden = !odd;
      if (odd) w.textContent = 'تنبيه: الإجازة دي متسجلة بـ' + days(leave.units) + ' بس في الرصيد مع إنها ' + days(span(leave.from_date, leave.to_date)) +
        ' على التقويم، فاللي يرجع للرصيد مايزيدش عن ' + days(Math.min(Number(leave.units), rest)) + '. لو عدد أيامها متسجل غلط، اتصحح الأول.';
    }
    f.elements.return_date.oninput = function () { touched = false; f.querySelector('[data-lr-back]').hidden = true; upd(); };
    f.elements.units_back.oninput = function () { touched = true; upd(); };
    upd();
    f.onsubmit = function (e) {
      e.preventDefault(); err.textContent = '';
      var v = { return_date: f.elements.return_date.value, units_back: Number(f.elements.units_back.value), reason: f.elements.reason.value.trim() };
      if (!v.return_date || v.return_date < minRet || v.return_date > maxRet) { err.textContent = 'يوم الرجوع لازم يكون بين ' + fdate(minRet) + ' و' + fdate(maxRet); return; }
      if (!touched) v.units_back = maxBack(v.return_date);
      if (!(v.units_back >= minBack(v.return_date) && v.units_back <= maxBack(v.return_date))) { err.textContent = 'الأيام اللي ترجع للرصيد من ' + num(minBack(v.return_date)) + ' لـ ' + num(maxBack(v.return_date)); return; }
      if (v.reason.length < 3) { err.textContent = 'اكتب سبب الرجوع'; return; }
      var btn = f.querySelector('[data-lr-send]'); btn.disabled = true;
      var payload = { id: leave.id, return_date: v.return_date, reason: v.reason }; if (touched) payload.units_back = v.units_back;
      call('request', payload).then(function (r) {
        o.close(); after(r && r.status === 'approved' ? done(leave, r) : null,
          r && r.status === 'approved' ? 'الإجازة اتقصّرت' : 'اتبعت للمراجعة — مستني حد تاني من الموارد البشرية يعتمد');
      }).catch(function (x) { btn.disabled = false; err.textContent = (x && x.message) || 'تعذر الحفظ'; });
    };
    return o;
  }
  /* result window after the cut */
  function done(leave, r) {
    return function () {
      var head = r.cancelled ? 'الإجازة اتلغت' : 'الإجازة اتقصّرت';
      var o = overlay('lr-done', head, '<div class="lr-body lr-center">' + X + ICON_OK + '<h4>' + head + '</h4><p>' + esc(leave.name) +
        (r.cancelled ? ' إجازته اتلغت كلها، و' : ' إجازته بقت لحد ' + esc(fdate(r.to_date)) + '، و') + esc(days(r.units_back)) + ' رجعوا لرصيده. التواريخ القديمة متسجلة في السجل.' +
        (Number(r.refund) > 0 ? '<br>مرتب الشهر كان اتبعت للحسابات، فاترجع ' + esc(Number(r.refund).toLocaleString('en-US')) + ' ج.م كإضافة مستنية مراجعة.' : '') + '</p></div>' +
        '<div class="lr-foot"><span class="lr-grow"></span><button type="button" class="calm-btn primary" data-lr-close>تمام</button></div>');
      return o;
    };
  }
  /* review: approve (note optional) or reject (note required) */
  function review(leave, decision) {
    var rej = decision === 'rejected', whole = wholeBack(leave);
    var o = overlay('lr-review', whole ? (rej ? 'رفض الإلغاء' : 'اعتماد الإلغاء') : rej ? 'رفض الرجوع' : 'اعتماد الرجوع',
      '<div class="lr-body lr-center">' + X + (rej ? '<span class="calm-halo red"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="m9 9 6 6M15 9l-6 6"/></svg></span>' : ICON_OK) +
        '<h4>' + (whole ? (rej ? 'رفض إلغاء الإجازة' : 'اعتماد إلغاء الإجازة') : rej ? 'رفض الرجوع بدري' : 'اعتماد الرجوع بدري') + '</h4><p>' + esc(leave.name) + (whole ? ' — إلغاء الإجازة كلها' : ' رجع ' + esc(fdate(leave.return_date))) + ' · يرجع للرصيد ' + esc(days(leave.return_units_back)) + '</p></div>' +
      '<form class="lr-fields" novalidate><label>' + (rej ? 'سبب الرفض' : 'ملاحظة (اختياري)') + '<textarea class="calm-input" name="note" rows="2" maxlength="500"></textarea></label>' +
        '<p class="lr-err" role="alert"></p><div class="lr-foot"><span class="lr-grow"></span><button type="button" class="calm-btn outline" data-lr-close>إلغاء</button>' +
        '<button type="submit" class="calm-btn ' + (rej ? 'danger' : 'primary') + '" data-lr-confirm>' + (rej ? 'ارفض' : 'اعتمد') + '</button></div></form>');
    var f = o.box.querySelector('form'), err = o.box.querySelector('.lr-err');
    f.onsubmit = function (e) {
      e.preventDefault(); var note = f.elements.note.value.trim();
      if (rej && note.length < 3) { err.textContent = 'اكتب سبب الرفض'; return; }
      var btn = f.querySelector('[data-lr-confirm]'); btn.disabled = true;
      call('review', { id: leave.id, decision: decision, note: note }).then(function (r) {
        o.close(); after(rej ? null : done(leave, r), rej ? (whole ? 'اترفض طلب الإلغاء' : 'اترفض طلب الرجوع') : r && r.cancelled ? 'الإجازة اتلغت' : 'الإجازة اتقصّرت');
      }).catch(function (x) { btn.disabled = false; err.textContent = (x && x.message) || 'تعذر الحفظ'; });
    };
    return o;
  }
  function cancel(leave) {
    return call('cancel', { id: leave.id }).then(function () { after(null, 'اتلغى طلب الرجوع'); }).catch(function (x) { toast((x && x.message) || 'تعذر التنفيذ'); });
  }
  function after(next, msg) {
    toast(msg, 'success');
    load().then(function () { refreshPanel(); refreshEntries(); d.querySelectorAll('[data-lr-done]').forEach(function (n) { n.removeAttribute('data-lr-done'); }); fillSlots(); if (next) next(); });
  }

  /* ---------- the panel: to review / mine pending / approved leaves (search, rule 12) ---------- */
  function card(x) {
    var pend = x.return_status === 'pending', acts = [];
    if (pend && x.can_review) acts.push('<button type="button" class="calm-btn primary" data-lr-act="approve" data-id="' + esc(x.id) + '">اعتمد</button>',
      '<button type="button" class="calm-btn danger" data-lr-act="reject" data-id="' + esc(x.id) + '">ارفض</button>');
    if (pend && x.can_cancel) acts.push('<button type="button" class="calm-btn outline" data-lr-act="cancel" data-id="' + esc(x.id) + '">إلغاء الطلب</button>');
    if (!pend && x.to_date >= (data.today || '') && x.to_date > x.from_date) acts.push('<button type="button" class="calm-btn outline" data-lr-act="open" data-id="' + esc(x.id) + '">رجع بدري</button>');
    if (!pend && data.cancel_on) acts.push('<button type="button" class="calm-btn outline" data-lr-act="void" data-id="' + esc(x.id) + '">إلغاء الإجازة</button>');
    var st = pend ? '<span class="calm-status orange">مستني مراجعة</span>' : x.return_status === 'approved' ? '<span class="calm-status blue">اتقصّرت</span>' : '<span class="calm-status green">معتمدة</span>';
    return '<article class="lr-row" data-lr-row="' + esc(x.id) + '" data-lr-q="' + esc(fold(x.name + ' ' + x.code + ' ' + (x.department || ''))) + '">' +
      '<span class="calm-halo ' + (pend ? 'orange' : 'grey') + '"><svg viewBox="0 0 24 24"><rect x="4" y="5" width="16" height="15" rx="2"/><path d="M8 3v4M16 3v4M4 10h16"/></svg></span>' +
      '<div class="lr-t"><b>' + esc(x.name) + ' · إجازة ' + esc(TYPES[x.leave_type] || '') + '</b> ' + st +
      '<span>من ' + esc(fdate(x.from_date)) + ' لـ ' + esc(fdate(x.to_date)) + ' · ' + esc(days(x.units)) + (x.original_to_date ? ' (كانت لحد ' + esc(fdate(x.original_to_date)) + ')' : '') + '</span>' +
      (pend ? '<span>' + (wholeBack(x) ? 'إلغاء الإجازة كلها' : 'رجع ' + esc(fdate(x.return_date))) + ' · يرجع للرصيد ' + esc(days(x.return_units_back)) + ' · سجّله ' + esc(x.return_by_name || '') + ' · «' + esc(x.return_reason || '') + '»</span>' : '') +
      (x.return_status === 'rejected' && x.return_review_note ? '<span>آخر طلب رجوع اترفض: ' + esc(x.return_review_note) + '</span>' : '') +
      (acts.length ? '<div class="lr-acts">' + acts.join('') + '</div>' : '') + '</div></article>';
  }
  var panelBox = null;
  function panel() {
    var o = overlay('lr-panel', 'رجع بدري من الإجازة', '<header class="lr-head"><b>رجع بدري من الإجازة</b>' + X + '</header>' +
      '<div class="calm-search lr-search"><span aria-hidden="true">⌕</span><input type="search" data-lr-search placeholder="دوّر بالاسم أو الكود أو القسم" aria-label="بحث بالاسم أو الكود أو القسم"></div>' +
      '<div class="lr-list" data-lr-list aria-busy="true"><p class="lr-hint">بيحمّل…</p></div>');
    panelBox = o.box;
    o.box.addEventListener('click', function (e) {
      var b = e.target.closest('[data-lr-act]'); if (!b) return; var x = byId(b.dataset.id); if (!x) return;
      if (b.dataset.lrAct === 'open') form(x); else if (b.dataset.lrAct === 'void') voidForm(x); else if (b.dataset.lrAct === 'approve') review(x, 'approved');
      else if (b.dataset.lrAct === 'reject') review(x, 'rejected'); else if (b.dataset.lrAct === 'cancel') cancel(x);
    });
    o.box.querySelector('[data-lr-search]').oninput = filter;
    load().then(refreshPanel);
    return o;
  }
  function filter() {
    if (!panelBox) return; var q = fold(panelBox.querySelector('[data-lr-search]').value.trim());
    panelBox.querySelectorAll('[data-lr-row]').forEach(function (n) { n.hidden = !!q && n.dataset.lrQ.indexOf(q) < 0; });
  }
  function refreshPanel() {
    if (!panelBox || !panelBox.isConnected) { panelBox = null; return; }
    var list = panelBox.querySelector('[data-lr-list]'), L = (data && data.leaves) || [];
    if (!data || !data.can_manage) { list.innerHTML = '<p class="lr-err" role="alert">قطع الإجازة للموارد البشرية</p>'; list.removeAttribute('aria-busy'); return; }
    var rev = L.filter(function (x) { return x.can_review; }), mine = L.filter(function (x) { return x.return_status === 'pending' && !x.can_review; }),
      rest = L.filter(function (x) { return x.return_status !== 'pending'; });
    var sec = function (t, rows) { return rows.length ? '<h3>' + esc(t) + ' <small>(' + rows.length + ')</small></h3>' + rows.map(card).join('') : ''; };
    list.innerHTML = (sec('محتاجة مراجعتك', rev) + sec('طلبات رجوع مستنية', mine) + sec('الإجازات المعتمدة', rest)) || '<p class="lr-hint">مفيش إجازات معتمدة شغالة دلوقتي.</p>';
    list.removeAttribute('aria-busy'); filter();
  }

  /* ---------- entry in «الإجازات والطلبات» (HR only) + the button on an approved leave row ---------- */
  function refreshEntries() {
    d.querySelectorAll('[data-lr-entry]').forEach(function (n) {
      n.hidden = !(data && data.can_manage); var c = reviewCount(), badge = n.querySelector('[data-lr-count]');
      badge.textContent = c ? String(c) : ''; badge.hidden = !c;
    });
  }
  function mount(host) {
    if (!host || host.querySelector('[data-lr-entry]')) return;
    var c = d.createElement('div'); c.className = 'wp-actions lr-entry'; c.dataset.lrEntry = ''; c.hidden = true;
    c.innerHTML = '<button type="button" class="btn ghost" data-lr-panel>رجع بدري من الإجازة <span class="lr-badge" data-lr-count hidden></span></button>';
    host.append(c);
    ready().then(function () { refreshEntries(); fillSlots(); });
  }
  function slotHtml(x) {
    if (x.return_status === 'pending') return '<small>' + (wholeBack(x) ? 'إلغاء الإجازة' : 'رجع بدري ' + esc(fdate(x.return_date))) + ' — مستني مراجعة</small> <button type="button" class="btn ghost" data-lr-panel>مراجعة الرجوع</button>';
    return (x.to_date > x.from_date && x.to_date >= (data.today || '') ? '<button type="button" class="btn ghost" data-lr-open="' + esc(x.id) + '">رجع بدري</button> ' : '') +
      (data.cancel_on ? '<button type="button" class="btn ghost" data-lr-void="' + esc(x.id) + '">إلغاء الإجازة</button>' : '');
  }
  function fillSlots(root) {
    var slots = (root || d).querySelectorAll('[data-lr-slot]:not([data-lr-done])'); if (!slots.length) return;
    if (!me()) { slots.forEach(function (n) { n.setAttribute('data-lr-done', ''); }); return; }
    if (!mine()) { ready().then(function () { if (mine()) fillSlots(root); }); return; }
    slots.forEach(function (n) { n.setAttribute('data-lr-done', ''); var x = data.can_manage && byId(n.getAttribute('data-lr-slot')); n.innerHTML = x ? ' ' + slotHtml(x) : ''; });
  }
  // the leave rows render synchronously; the HR data arrives later, so a row gets an empty slot that is filled once it is known
  function extra(x) {
    if (!x || x.kind !== 'leave' || x.status !== 'approved') return '';
    return '<span class="lr-slot" data-lr-slot="' + esc(x.id) + '"></span>';
  }
  d.addEventListener('click', function (e) {
    var b = e.target.closest('[data-lr-open],[data-lr-void],[data-lr-panel]'); if (!b || b.closest('[data-lr-overlay]')) return;
    e.preventDefault();
    if (b.hasAttribute('data-lr-panel')) { panel(); return; }
    var whole = b.hasAttribute('data-lr-void'), id = b.getAttribute(whole ? 'data-lr-void' : 'data-lr-open');
    load().then(function () { var x = byId(id); if (x) (whole ? voidForm : form)(x); else toast('الإجازة دي مش متاحة لقطعها'); });
  });
  // hook into the leave rows of «الإجازات والطلبات» and the employee file (SSMPDLeaveRules.extra is what both render)
  function hook() {
    var R = w.SSMPDLeaveRules; if (!R || R.__lr) return; var orig = R.extra;
    R.extra = function (x, btn) { return (orig ? orig(x, btn) : '') + extra(x); }; R.__lr = true;
  }
  hook();
  if (w.MutationObserver) new MutationObserver(function (ms) { if (ms.some(function (m) { return m.addedNodes.length; }) && d.querySelector('[data-lr-slot]:not([data-lr-done])')) fillSlots(); })
    .observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDLeaveReturn = { mount: mount, panel: panel, form: function (id) { return ready().then(function () { return form(byId(id)); }); }, extra: extra, reload: load, hook: hook, fill: fillSlots };
})(window, document);
