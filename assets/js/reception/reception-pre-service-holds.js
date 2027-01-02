/* «فلوس قبل الخدمة» — pre-service CASH holds (owner design correction 2026-12-14 «مش لازم ندخل قيد في التحصيل ما قبل الخدمة»;
   server public.clinic_reception_holds, mig 20261214180000). Cash a patient hands BEFORE the service stays with the person who took it
   — no receipt, no entry, not in the drawer — until «إنهاء الزيارة»; then that person turns it into ONE normal receipt («حصّل») on her
   own shift. Before that, «رجّع الفلوس» just closes it (no entries, no approval). Non-cash (visa / InstaPay / wallet) stays «💵 دفع مقدّم».
   1) «💵 كاش قبل الخدمة» on an open visit (reception-look.js → reception-services.js act 'pre_hold'): the visit's holds (money table) +
      «استلمت الكاش» + per row «رجّع الفلوس» / «سلّم لزميل» / «حوّل لإيصال».
   2) After «إنهاء الزيارة» (wraps SSMPDOwed.afterClose): the closer's own holds of that visit become the receipt; holds of someone else
      → a toast says who must convert them.
   3) Mini card «كاش قبل الخدمة معايا» (my holds + incoming handovers: «استلمت» / «مش معايا») and, for finance / GM / super admin /
      reception «manage», «أعمار كاش قبل الخدمة» (0–29 / 30–59 / 60–89 / 90+, per holder).
   4) Every shift close / count window gets the line «فلوس قبل الخدمة في إيدك: X» (the server refuses the close while it is not 0).
   Swnw Calm; every window has ✕ (rule 10); digits 0-9 (rule 8); the colleague list is searchable (rule 12). */
(function (w, d) {
  'use strict';
  if (w.SSMPDPreServiceHolds) return;
  var BUCKETS = [['all', 'الكل'], ['0', '0–29 يوم'], ['30', '30–59 يوم'], ['60', '60–89 يوم'], ['90', '90+ يوم']];
  var STATUS = { pending: ['orange', 'مع'], converted: ['green', 'اتحوّل لإيصال'], returned: ['', 'رجع للمريض'] };
  var state = { access: null, accessWs: null, ctx: null, aging: null, bucket: 'all', q: '' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v) : (Math.round((+v || 0) * 100) / 100).toFixed(2); }
  function r2(n) { return Math.round((Number(n) || 0) * 100) / 100; }
  function day(v) { if (!v) return '—'; try { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', year: 'numeric' }); } catch (e) { return '—'; } }
  function when(v) { if (!v) return '—'; try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'numeric', hour: 'numeric', minute: '2-digit' }); } catch (e) { return '—'; } }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function toast(m, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? 'error' : 'success'); }
  function norm(v) { var S = w.SSMPDSelectSearch; if (S && S.norm) return S.norm(v); return String(v || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').trim(); }
  function msg(e) { return (e && (e.message || e.msg)) || 'حصل خطأ'; }
  function me() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a && a.id; }
  function rpc(ws, action, payload, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_holds', { p_workspace: ws, p_action: action, p_payload: payload || {}, p_token: token || null }))
      .then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function wsOf(c) { return c && c.data && c.data.workspace ? (c.data.workspace.id || c.workspace) : c && c.workspace; }
  function live(c) { return !!(c && c.data && c.data.workspace && c.data.workspace.mode === 'live'); }
  function canCollect() { var O = w.SSMPDOwed; return !!(O && O._t && O._t.canCollect && O._t.canCollect()); }
  function canOffer(c, v) { return live(c) && canCollect() && !!v && v.status === 'open'; }
  function reload(c) { if (c && typeof c.load === 'function') Promise.resolve(c.load()).catch(function () {}); state.access = null; if (state.ctx) decorate(state.ctx); }

  function shell(title, key) {
    var old = d.querySelector('[data-ph="' + key + '"]'); if (old) old.remove();
    var o = d.createElement('div'); o.className = 'dp-backdrop pr-backdrop'; o.setAttribute('data-ph', key);
    o.innerHTML = '<div class="dp-modal pr-modal calm" role="dialog" aria-modal="true" aria-labelledby="ph-title-' + key + '"><header><h2 id="ph-title-' + key + '"></h2>' +
      '<button type="button" class="dp-x" data-ph-close aria-label="إغلاق">✕</button></header><div class="dp-body pr-body"><p role="status">جاري التحميل…</p></div></div>';
    o.querySelector('h2').textContent = title; d.body.appendChild(o);
    function close() { o.remove(); d.removeEventListener('keydown', onKey); }
    function onKey(e) { if (e.key === 'Escape') close(); }
    o.querySelector('[data-ph-close]').onclick = close;
    o.addEventListener('click', function (e) { if (e.target === o) close(); });
    d.addEventListener('keydown', onKey);
    return { el: o, body: o.querySelector('.pr-body'), close: close };
  }
  var ICON = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="2.5"/></svg>';

  /* one table of holds with the actions the server allows this person */
  function rowsTable(rows, opt) {
    var mine = me();
    return '<div class="pr-table-wrap"><table class="pr-table" data-ph-table><thead><tr>' + (opt.patient ? '<th scope="col">المريض</th>' : '') +
      '<th scope="col" class="num">المبلغ</th><th scope="col">اتاخد</th><th scope="col">مع مين</th><th scope="col">الحالة</th><th scope="col"></th></tr></thead><tbody>' +
      (rows.length ? rows.map(function (h) {
        var st = STATUS[h.status] || ['', h.status], acts = '';
        if (h.status === 'pending' && h.holder_id === mine) {
          if (h.visit_status === 'completed') acts += '<button type="button" class="calm-btn primary pr-sm" data-ph-convert="' + esc(h.visit_id) + '">حوّل لإيصال</button>';
          acts += '<button type="button" class="calm-btn outline pr-sm" data-ph-return="' + esc(h.id) + '">رجّع الفلوس</button>';
          if (!h.handover_to) acts += '<button type="button" class="calm-btn quiet pr-sm" data-ph-hand="' + esc(h.id) + '">سلّم لزميل</button>';
          else acts += '<button type="button" class="calm-btn quiet pr-sm" data-ph-cancel="' + esc(h.id) + '">ألغي التسليم</button>';
        }
        if (h.status === 'pending' && h.handover_to === mine) acts += '<button type="button" class="calm-btn primary pr-sm" data-ph-accept="' + esc(h.id) + '">استلمت</button><button type="button" class="calm-btn outline pr-sm" data-ph-reject="' + esc(h.id) + '">مش معايا</button>';
        var who = h.status === 'pending' ? esc(h.holder_name) + (h.handover_to ? ' ← ' + esc(h.handover_to_name) + ' (مستني يأكد)' : '') : esc(h.status === 'converted' ? 'إيصال ' + (h.receipt_no || '') : (h.reason || ''));
        return '<tr>' + (opt.patient ? '<td>' + esc(h.patient_name) + (h.file_no ? ' <bdi dir="ltr" class="pr-file">' + esc(h.file_no) + '</bdi>' : '') + '</td>' : '') +
          '<td class="num"><b>' + money(h.amount) + '</b></td><td>' + esc(when(h.created_at)) + '</td><td>' + who + '</td>' +
          '<td><span class="calm-status ' + st[0] + '">' + st[1] + '</span></td><td class="pr-acts">' + acts + '</td></tr>';
      }).join('') : '<tr><td colspan="' + (opt.patient ? 6 : 5) + '" class="pr-empty">' + esc(opt.empty || 'مفيش فلوس قبل الخدمة هنا.') + '</td></tr>') + '</tbody></table></div>';
  }
  function wireRows(box, c, done) {
    var ws = wsOf(c), go = function (p) { return p.then(function () { done(); reload(c); }).catch(function (e) { toast(msg(e), true); }); };
    box.querySelectorAll('[data-ph-convert]').forEach(function (b) { b.onclick = function () { b.disabled = true; convert(c, b.getAttribute('data-ph-convert')).then(function () { done(); }); }; });
    box.querySelectorAll('[data-ph-accept]').forEach(function (b) { b.onclick = function () { go(rpc(ws, 'handover_accept', { ids: [b.getAttribute('data-ph-accept')] }).then(function () { toast('استلمت الفلوس — بقت معاك'); })); }; });
    box.querySelectorAll('[data-ph-reject]').forEach(function (b) { b.onclick = function () { go(rpc(ws, 'handover_reject', { ids: [b.getAttribute('data-ph-reject')] })); }; });
    box.querySelectorAll('[data-ph-cancel]').forEach(function (b) { b.onclick = function () { go(rpc(ws, 'handover_cancel', { ids: [b.getAttribute('data-ph-cancel')] })); }; });
    box.querySelectorAll('[data-ph-return]').forEach(function (b) { b.onclick = function () { inline(b, 'return', c, done); }; });
    box.querySelectorAll('[data-ph-hand]').forEach(function (b) { b.onclick = function () { inline(b, 'hand', c, done); }; });
  }
  /* a small form under the row: the return reason, or the colleague + note of a handover */
  function inline(btn, kind, c, done) {
    var tr = btn.closest('tr'), id = btn.getAttribute(kind === 'return' ? 'data-ph-return' : 'data-ph-hand'), ws = wsOf(c);
    var old = tr.parentNode.querySelector('[data-ph-inline]'); if (old) old.remove();
    var row = d.createElement('tr'); row.setAttribute('data-ph-inline', ''); var cols = tr.children.length;
    var people = ((c.data && c.data.shifts) || []).filter(function (s) { return s.status === 'open' && s.cashier_id !== me(); })
      .map(function (s) { return [s.cashier_id, c.lookup ? c.lookup('actors', s.cashier_id) : s.cashier_id]; });
    row.innerHTML = '<td colspan="' + cols + '"><form class="pr-inline" data-ph-form novalidate>' + (kind === 'return'
      ? '<label class="pr-f">ليه الفلوس رجعت؟<input class="calm-input" name="reason" required minlength="3" maxlength="300" placeholder="مثلاً: المريض مشي من غير خدمة"></label>'
      : '<label class="pr-f">سلّمها لمين؟ (ورديته مفتوحة)<select class="calm-input" name="to" required data-searchable><option value="">اختار الزميل</option>' + people.map(function (p) { return '<option value="' + esc(p[0]) + '">' + esc(p[1]) + '</option>'; }).join('') + '</select></label>' +
        '<label class="pr-f">ملاحظة التسليم<input class="calm-input" name="note" required minlength="3" maxlength="300" placeholder="مثلاً: مروّحة — الفلوس مع زميلتي"></label>') +
      '<p class="pr-err" data-ph-err role="alert"></p><div class="pr-foot"><button type="button" class="calm-btn outline pr-sm" data-ph-x>رجوع</button><button type="submit" class="calm-btn primary pr-sm">' + (kind === 'return' ? 'رجّعت الفلوس للمريض' : 'سلّم') + '</button></div></form></td>';
    tr.after(row); var f = row.querySelector('form'), err = row.querySelector('[data-ph-err]');
    if (w.SSMPDSelectSearch && w.SSMPDSelectSearch.scan) try { w.SSMPDSelectSearch.scan(row); } catch (e) {}
    row.querySelector('[data-ph-x]').onclick = function () { row.remove(); };
    f.onsubmit = function (e) {
      e.preventDefault(); if (f._busy) return; err.textContent = ''; var ok = f.querySelector('[type=submit]'); f._busy = ok.disabled = true;
      var p = kind === 'return' ? rpc(ws, 'return', { id: id, reason: f.elements.reason.value }) : rpc(ws, 'handover', { ids: [id], to_admin_id: f.elements.to.value, note: f.elements.note.value });
      p.then(function () { toast(kind === 'return' ? 'اتسجّل إن الفلوس رجعت — من غير أي قيد' : 'اتبعت التسليم — مستني زميلك يأكد إنه استلم'); done(); reload(c); }).catch(function (e2) { f._busy = ok.disabled = false; err.textContent = msg(e2); });
    };
  }

  /* 1. the visit window */
  /* simple shifts: the shift opens by itself with the first cash taken (20270103800000) */
  function opensItself() { var D = w.SSMPDReceptionDrawer; return !!(D && D.simpleEnabled && D.simpleEnabled()); }
  function open(visitId, c) {
    var v = ((c && c.data && c.data.visits) || []).filter(function (x) { return x.id === visitId; })[0] || { id: visitId };
    var m = shell('تحصيل قبل إجراء الخدمة', 'visit'), ws = wsOf(c), token = uuid();
    function draw() {
      rpc(ws, 'list', { visit_id: visitId }).then(function (x) {
        var rows = x.rows || [], pend = rows.filter(function (h) { return h.status === 'pending'; }).reduce(function (a, h) { return a + (+h.amount || 0); }, 0);
        var name = c && c.lookup ? c.lookup('patients', v.patient_id) : '';
        var h = '<div class="pr-head"><span class="calm-halo green" aria-hidden="true">' + ICON + '</span><div><b>' + esc(name || 'المريض') + '</b>' +
          '<small>الكاش اللي المريض بيدفعه قبل الخدمة بيفضل معاك — مش بيدخل الدرج ومفيش إيصال ولا قيد — لحد «إنهاء الزيارة»، وبعدها بيتحوّل لإيصال عادي على ورديتك. لو المريض مشي من غير خدمة: «رجّع الفلوس» وخلاص.</small></div></div>' +
          '<div class="pr-sum"><div><small>معاك دلوقتي للزيارة دي</small><b>' + money(pend) + '</b></div><div><small>معاك في الوردية كلها</small><b>' + money(x.mine) + '</b></div><div><small>ورديتك</small><b>' + (x.shift_id ? 'مفتوحة' : opensItself() ? 'هتتفتح لوحدها' : 'مقفولة') + '</b></div></div>' +
          rowsTable(rows, { empty: 'لسه مفيش كاش قبل الخدمة للزيارة دي.' });
        if (v.status !== 'completed' && x.can_take && (x.shift_id || opensItself())) h += '<form class="pr-form" data-ph-take novalidate><label class="pr-f">المبلغ اللي استلمته كاش<input class="calm-input" name="amount" type="number" inputmode="decimal" min="0.01" step="0.01" required></label>' +
          '<label class="pr-f">ملاحظة (اختياري)<input class="calm-input" name="note" maxlength="300" placeholder="مثلاً: دفع وهو مستني الكشف"></label>' +
          '<p class="pr-note">كاش بس. الفيزا وإنستا باي والمحفظة الفلوس بتبقى في البنك فعلاً — سجّلها «💵 دفع مقدّم» زي ما هي.</p><p class="pr-err" data-ph-err role="alert"></p>' +
          '<div class="pr-foot"><button type="button" class="calm-btn outline" data-ph-back>رجوع</button><button type="submit" class="calm-btn primary">استلمت الكاش</button></div></form>';
        else h += '<p class="pr-note">' + (!x.shift_id && !opensItself() ? 'افتح ورديتك الأول علشان تستلم كاش قبل الخدمة.' : !x.can_take ? 'استلام الفلوس للي بيحصّل بس.' : 'الزيارة خلصت — اللي معاك يتحوّل لإيصال.') + '</p><div class="pr-foot"><button type="button" class="calm-btn outline" data-ph-back>رجوع</button></div>';
        m.body.innerHTML = h; wireRows(m.body, c, draw);
        m.body.querySelector('[data-ph-back]').onclick = m.close;
        var f = m.body.querySelector('[data-ph-take]'); if (!f) return;
        f.onsubmit = function (e) {
          e.preventDefault(); var err = f.querySelector('[data-ph-err]'), a = r2(f.elements.amount.value), ok = f.querySelector('[type=submit]'); if (f._busy) return; err.textContent = '';
          if (!(a > 0)) { err.textContent = 'اكتب المبلغ'; return; }
          /* locked from the first press until the window is drawn again: a second press before that took the same cash twice (N-F04) */
          f._busy = ok.disabled = true;
          rpc(ws, 'take', { patient_id: v.patient_id, visit_id: visitId, amount: a, note: f.elements.note.value || undefined }, token)
            .then(function () { token = uuid(); toast('اتسجّل — ' + money(a) + ' ج.م معاك لحد «إنهاء الزيارة»'); draw(); reload(c); })
            .catch(function (e2) { f._busy = ok.disabled = false; err.textContent = msg(e2); });
        };
      }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(msg(e)) + '</p>'; });
    }
    draw(); return m;
  }

  /* 2. after «إنهاء الزيارة» */
  function convert(c, visitId) {
    return rpc(wsOf(c), 'convert', { visit_id: visitId }).then(function (x) {
      if (x && +x.converted > 0) toast('الكاش اللي قبل الخدمة اتحوّل لإيصال ' + money(x.converted) + ' ج.م على ورديتك' + (+x.rest > 0 ? ' — وفاضل معاك ' + money(x.rest) + ' ج.م ترجّعه للمريض' : ''));
      else if (x && x.reason === 'no_shift') toast('معاك ' + money(x.held) + ' ج.م كاش قبل الخدمة — افتح ورديتك وحوّلها لإيصال', true);
      (x && x.waiting || []).forEach(function (wt) { toast('فيه ' + money(wt.amount) + ' ج.م كاش قبل الخدمة مع ' + wt.holder_name + ' — هي اللي تحوّلها لإيصال', true); });
      reload(c); return x;
    }).catch(function (e) { toast(msg(e), true); return null; });
  }
  function hookClose() {
    var O = w.SSMPDOwed; if (!O || typeof O.afterClose !== 'function' || O.__phWrapped) return !!(O && O.__phWrapped);
    var orig = O.afterClose; O.__phWrapped = true;
    O.afterClose = function (o) {
      o = o || {}; var c = o.c, vid = o.visit_id;
      if (!vid && o.appointment_id && c && c.data) { var v = (c.data.visits || []).filter(function (x) { return x.appointment_id === o.appointment_id; })[0]; vid = v && v.id; }
      if (!c || !vid || !live(c)) return orig.apply(this, arguments);
      var self = this, args = arguments;
      return convert(c, vid).then(function () { return orig.apply(self, args); });
    };
    return true;
  }
  if (!hookClose()) { var tries = 0, iv = setInterval(function () { if (hookClose() || ++tries > 100) clearInterval(iv); }, 100); }

  /* 3. my holds + aging */
  function mine(c) {
    var m = shell('تحصيل قبل إجراء الخدمة معايا', 'mine');
    function draw() {
      rpc(wsOf(c), 'list', { mine: true }).then(function (x) {
        m.body.innerHTML = '<p class="pr-note">فلوس استلمتها كاش قبل الخدمة ولسه مبقتش إيصال. لازم كل مبلغ يرجع للمريض أو يتحوّل لإيصال أو يتسلّم لزميل ورديته مفتوحة قبل ما تقفل ورديتك.</p>' +
          '<div class="pr-sum"><div><small>معاك</small><b data-ph-mine>' + money(x.mine) + '</b></div><div><small>عدد المبالغ</small><b>' + (x.rows || []).filter(function (h) { return h.holder_id === me(); }).length + '</b></div><div><small>مستني تستلمه</small><b>' + (x.rows || []).filter(function (h) { return h.handover_to === me(); }).length + '</b></div></div>' +
          rowsTable(x.rows || [], { patient: true, empty: 'مفيش فلوس قبل الخدمة معاك.' });
        wireRows(m.body, c, draw);
      }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(msg(e)) + '</p>'; });
    }
    draw(); return m;
  }
  function agingRows() {
    var t = norm(state.q).split(' ').filter(Boolean), rows = (state.aging && state.aging.rows) || [];
    return rows.filter(function (r) {
      if (state.bucket !== 'all' && r.bucket !== state.bucket) return false;
      if (!t.length) return true; var k = norm([r.patient_name, r.file_no, r.holder_name].join(' '));
      return t.every(function (x) { return k.indexOf(x) > -1; });
    });
  }
  function agingTable() {
    var rows = agingRows(), sum = rows.reduce(function (a, r) { return a + (+r.amount || 0); }, 0);
    return '<table class="pr-table" data-ph-aging-table><caption class="pr-cap">تحصيل قبل إجراء الخدمة — لسه مع الموظفين</caption><thead><tr><th scope="col">المريض</th><th scope="col">مع مين</th><th scope="col" class="num">المبلغ</th><th scope="col">اتاخد</th><th scope="col" class="num">من كام يوم</th></tr></thead><tbody>' +
      (rows.length ? rows.map(function (r) {
        var tone = r.bucket === '90' ? 'red' : r.bucket === '60' ? 'orange' : r.bucket === '30' ? 'blue' : 'green';
        return '<tr><td>' + esc(r.patient_name) + (r.file_no ? ' <bdi dir="ltr" class="pr-file">' + esc(r.file_no) + '</bdi>' : '') + '</td><td>' + esc(r.holder_name) + '</td><td class="num"><b>' + money(r.amount) + '</b></td><td>' + esc(day(r.created_at)) + '</td>' +
          '<td class="num"><span class="calm-status ' + tone + '">' + (+r.age_days || 0) + '</span></td></tr>';
      }).join('') : '<tr><td colspan="5" class="pr-empty">' + (state.q ? 'مفيش نتيجة للبحث ده.' : 'مفيش كاش قبل الخدمة مع حد.') + '</td></tr>') +
      '</tbody><tfoot><tr><th scope="row" colspan="2">الإجمالي (' + rows.length + ')</th><td class="num"><b data-ph-aging-total>' + money(sum) + '</b></td><td colspan="2"></td></tr></tfoot></table>';
  }
  function agingBody() {
    var a = state.aging || {}, b = a.buckets || {};
    return '<p class="pr-note">كاش المرضى اللي اتاخد قبل الخدمة ولسه مع الموظفين (مش في الدرج ولا في الحسابات). المفروض يرجع أو يتحوّل لإيصال في نفس اليوم.</p>' +
      '<div class="pr-buckets" role="tablist" aria-label="عمر المبلغ">' + BUCKETS.map(function (x) {
        var n = x[0] === 'all' ? { count: (a.rows || []).length, amount: a.total } : (b[x[0]] || { count: 0, amount: 0 });
        return '<button type="button" role="tab" class="pr-bucket' + (state.bucket === x[0] ? ' on' : '') + '" aria-selected="' + (state.bucket === x[0]) + '" data-ph-bucket="' + x[0] + '"><small>' + x[1] + '</small><b>' + money(n.amount) + '</b><span>' + (+n.count || 0) + ' مبلغ</span></button>';
      }).join('') + '</div>' +
      '<div class="pr-table-wrap"><table class="pr-table" data-ph-holders><caption class="pr-cap">لكل موظف</caption><thead><tr><th scope="col">مع مين</th><th scope="col" class="num">العدد</th><th scope="col" class="num">المبلغ</th><th scope="col" class="num">أقدم (يوم)</th></tr></thead><tbody>' +
      ((a.holders || []).length ? a.holders.map(function (h) { return '<tr><td>' + esc(h.holder_name) + '</td><td class="num">' + (+h.count || 0) + '</td><td class="num"><b>' + money(h.amount) + '</b></td><td class="num">' + (+h.oldest_days || 0) + '</td></tr>'; }).join('') : '<tr><td colspan="4" class="pr-empty">مفيش.</td></tr>') + '</tbody></table></div>' +
      '<label class="calm-search pr-search"><input type="search" data-ph-q value="' + esc(state.q) + '" placeholder="دوّر باسم المريض أو رقم الملف أو الموظف" aria-label="بحث في كاش قبل الخدمة"></label>' +
      '<div class="pr-table-wrap" data-ph-aging-wrap>' + agingTable() + '</div>';
  }
  function aging(c) {
    var m = shell('أعمار تحصيل قبل إجراء الخدمة', 'aging');
    rpc(wsOf(c), 'aging', {}).then(function (x) {
      state.aging = x; m.body.innerHTML = agingBody(); hookQ();
      m.body.addEventListener('click', function (e) { var t = e.target.closest && e.target.closest('[data-ph-bucket]'); if (!t) return; state.bucket = t.getAttribute('data-ph-bucket'); m.body.innerHTML = agingBody(); hookQ(); });
      function hookQ() { var q = m.body.querySelector('[data-ph-q]'); q.oninput = function () { state.q = q.value; m.body.querySelector('[data-ph-aging-wrap]').innerHTML = agingTable(); }; }
    }).catch(function (e) { m.body.innerHTML = '<p class="dp-error" role="alert">' + esc(msg(e)) + '</p>'; });
    return m;
  }
  function access(c) {
    var ws = wsOf(c); if (state.accessWs === ws && state.access) return state.access;
    state.accessWs = ws; state.access = rpc(ws, 'access', {}).catch(function () { state.access = null; return null; }); return state.access;
  }
  function decorate(c, section) {
    if (!live(c)) return; state.ctx = c; if (!c.host) return; if (section && section !== 'operations' && section !== 'appointments') return;
    var M = w.SSMPDMiniCards; if (!M || !M.slot) return;
    access(c).then(function (a) {
      if (!a || !c.host.isConnected) return;
      var R = w.SSMPDRoles, who = w.SSMPDAuth && w.SSMPDAuth.currentAdmin, nurse = !!(R && R.isNursingOnly && who && R.isNursingOnly(who));
      // #67: nursing alone does not see the card — unless money is on their name or waiting for them (never hidden)
      if (nurse ? (+a.mine_count > 0 || +a.incoming > 0) : (a.take || +a.incoming > 0)) {
        var el = M.slot(c.host, 'pre-holds', 3); el.setAttribute('aria-label', 'تحصيل قبل إجراء الخدمة معايا — افتح التفاصيل');
        el.innerHTML = '<h4>تحصيل قبل إجراء الخدمة معايا</h4><span class="go">افتح ‹</span><span class="nums"><span class="n' + (+a.mine > 0 ? ' wait' : '') + '"><b>' + money(a.mine) + '</b> ج.م</span><span class="n"><b>' + (+a.mine_count || 0) + '</b> مبلغ</span>' + (+a.incoming > 0 ? '<span class="n late"><b>' + a.incoming + '</b> مستني تستلم</span>' : '') + '</span>';
        el.onclick = function () { mine(c); };
      }
      if (a.aging) { var ag = M.slot(c.host, 'pre-holds-aging', 4); ag.setAttribute('aria-label', 'أعمار تحصيل قبل إجراء الخدمة — افتح التفاصيل');
        ag.innerHTML = '<h4>أعمار تحصيل قبل إجراء الخدمة</h4><span class="go">افتح ‹</span><span class="nums"><span class="n">0–29 · 30–59 · 60–89 · 90+</span></span>'; ag.onclick = function () { aging(c); }; }
    });
  }

  /* 4. every shift close / count window shows the cash held before the service */
  var CLOSE = /(إغلاق|قفل|اقفل|إنهاء|انهاء|تسليم|عدّ|عد |جرد).*(الوردية|الدرج|النقدية|الكاش)|(الوردية|الدرج).*(إغلاق|قفل|إنهاء|تسليم|عدّ)/;
  function closeLine(root) {
    if (!root || root.querySelector('[data-ph-close-line]') || !state.ctx || root.closest('[data-ss-send]')) return;   // «سلّمت الفلوس» has its own line: that cash stays on the name (20261223233000)
    var t = root.querySelector('h2,h3,#rx-title'); if (!t || !CLOSE.test(t.textContent || '')) return;
    access(state.ctx).then(function (a) {
      if (!a || !(+a.mine > 0) || !root.isConnected || root.querySelector('[data-ph-close-line]')) return;
      var p = d.createElement('p'); p.className = 'pr-note ph-close-line'; p.setAttribute('data-ph-close-line', ''); p.setAttribute('data-wide', '');
      p.innerHTML = 'فلوس قبل الخدمة في إيدك: <b>' + money(a.mine) + ' ج.م</b> (' + (+a.mine_count || 0) + ' مبلغ) — مش في الدرج. لو العدّ زايد بالمبلغ ده بالظبط فده السبب. رجّعها أو حوّلها لإيصال أو سلّمها لزميل قبل القفل. <button type="button" class="calm-btn soft pr-sm" data-ph-open-mine>افتحها</button>';
      var f = root.querySelector('form') || root.querySelector('.dp-body,.rx-body') || root; f.insertBefore(p, f.firstChild);
      p.querySelector('[data-ph-open-mine]').onclick = function () { mine(state.ctx); };
    });
  }
  if (typeof MutationObserver === 'function') new MutationObserver(function (list) {
    list.forEach(function (m) { m.addedNodes.forEach(function (n) { if (n.nodeType !== 1) return; var r = n.matches && n.matches('.rx-modal,[role=dialog],.dp-backdrop') ? n : n.querySelector && n.querySelector('.rx-modal,[role=dialog]'); if (r) closeLine(r); }); });
  }).observe(d.documentElement, { childList: true, subtree: true });

  w.SSMPDPreServiceHolds = { open: open, mine: mine, aging: aging, convert: convert, decorate: decorate, canOffer: canOffer, hookClose: hookClose, closeLine: closeLine,
    _t: { agingRows: agingRows, state: state } };
})(window, document);
