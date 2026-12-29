/* «السداد قبل الفحص» (owner 2026-12-29; help 'pay-before-exam'): what the screens show when a service waits for its payment. Server: 20261229700000,
   public.clinic_reception_pay_first (check / emergency / emergencies / setting / setting_save). The server refuses by itself; nothing here decides.
   - check(ask): which services of a visit wait. No amount comes with the answer. A branch with the setting off is asked once in five minutes.
   - line(row, answer): one line per waiting service. «تحصيل» for whoever may collect; the others see «بانتظار السداد في الاستقبال»; «حالة طارئة» for a doctor,
     the head nurse or a manager.
   - visit(root, c, id) the visit window of reception · attach(host, ask) the doctor's patient sheet · ask(answer) the window when «تنفيذ» is refused.
   - setting() the control panel window (super admin) · list() the manager's list: done as an emergency and still not paid.
   Loaded by the screen that needs it (SSMPDLazy). → and ✕ and Esc close every window; nothing is saved without its button. */
(function (w, d) {
  'use strict';
  if (w.SSMPDPayFirst) return;
  var off = {}, WAIT = 'بانتظار السداد', WAIT_THERE = 'بانتظار السداد في الاستقبال';
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var BACK = svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), X = svg('<path d="M6 6l12 12M18 6L6 18"/>'), OKAY = svg('<path d="M5 12.5l4.5 4.5L19 7.5"/>');
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function say(e, t) { return /[\u0600-\u06ff]/.test(e && e.message || '') ? e.message : t; }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_pay_first', { p_action: action, p_payload: p || {} })).then(function (r) { if (r && r.error) throw r.error; return r ? r.data : null; });
  }
  function css() { return w.SSMPDLazy ? w.SSMPDLazy.css('assets/css/pay-first.css?v=1').catch(function () {}) : Promise.resolve(); }

  /* ask: {workspace_id?, order_ids | visit_id | appointment_id}. null = off, or no answer: the screen stays as it was and the server still refuses what it must */
  function check(ask) {
    var k = ask.workspace_id || ''; if (k && off[k] && Date.now() - off[k] < 300000) return Promise.resolve(null);
    return rpc('check', ask).then(function (r) { if (!r || !r.on) { if (k && r) off[k] = Date.now(); return null; } return r; }).catch(function () { return null; });
  }
  function waiting(r) { return ((r && r.rows) || []).filter(function (x) { return x.state === 'unpaid'; }); }

  function line(x, r, noName) {
    if (x.state === 'emergency') return '<div class="calm calm-one pf-line" data-pf-line="' + esc(x.order_id) + '"><span class="calm-word wait">حالة طارئة: تُنفَّذ الآن ويبقى المبلغ على الزيارة</span></div>';
    return '<div class="calm calm-one pf-line" data-pf-line="' + esc(x.order_id) + '"><span class="calm-word wait">' + (noName ? '' : esc(x.name) + ': ') + (r.can_collect ? WAIT : WAIT_THERE) + '</span>' +
      (r.can_collect ? '<button type="button" class="calm-go" data-pf-do="collect" data-o="' + esc(x.order_id) + '">تحصيل</button>' : '') +
      (r.can_emergency ? '<button type="button" class="calm-btn quiet" data-pf-do="emergency" data-o="' + esc(x.order_id) + '">حالة طارئة</button>' : '') + '</div>';
  }

  // ------------------------------------------------------------------ windows
  function dialog(id, title, onClose) {
    var root = d.createElement('div'), from = d.activeElement, dlg; root.className = 'calm calm-one pf-root';
    root.innerHTML = '<dialog class="calm-dlg" data-pf-dlg="' + id + '" aria-labelledby="pf-' + id + '-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-pf-x aria-label="رجوع" title="رجوع">' + BACK + '</button><h3 id="pf-' + id + '-t">' + esc(title) +
      '</h3><button type="button" class="calm-icon-btn" data-pf-x aria-label="قفل" title="قفل">' + X + '</button></div><div class="calm-dlg-b"></div><div class="calm-dlg-f" hidden></div></dialog>';
    d.body.appendChild(root); dlg = root.firstChild;
    var o = { root: root, dlg: dlg, body: dlg.querySelector('.calm-dlg-b'), foot: dlg.querySelector('.calm-dlg-f'), back: null, close: function () { if (dlg.open && dlg.close) dlg.close(); else end(); } }, ended = false;
    function end() { if (ended) return; ended = true; root.remove(); if (from && from.isConnected && from.focus) from.focus(); if (onClose) onClose(); }
    dlg.addEventListener('close', end);
    dlg.addEventListener('cancel', function (e) { if (o.back) { e.preventDefault(); o.back(); } });
    dlg.querySelectorAll('[data-pf-x]').forEach(function (b, i) { b.onclick = function () { if (!i && o.back) o.back(); else o.close(); }; });
    dlg.tabIndex = -1; if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); dlg.focus();
    return o;
  }
  function names(rows) { return '<ul class="pf-list">' + rows.map(function (x) { return '<li><span>' + esc(x.name) + '</span></li>'; }).join('') + '</ul>'; }

  /* «حالة طارئة»: the name of who decided. → Promise<true | false> */
  function emergency(rows, r, dlg) {
    return new Promise(function (resolve) {
      var own = !dlg, o = dlg || dialog('emergency', 'حالة طارئة', function () { resolve(false); }), busy = false;
      if (dlg) { o.dlg.querySelector('h3').textContent = 'حالة طارئة'; o.back = function () { o.back = null; resolve(false); }; }
      o.body.innerHTML = names(rows) + '<p>تُنفَّذ الخدمة الآن، ويبقى المبلغ على زيارة المريض ويظهر للإدارة حتى يُسدَّد.</p>' +
        '<label>صاحب القرار<input class="calm-input" name="decided_by" maxlength="120" value="' + esc(r.me || '') + '" aria-label="اسم صاحب القرار في الحالة الطارئة"></label>' +
        '<label>ملاحظة (اختياري)<input class="calm-input" name="note" maxlength="300" aria-label="ملاحظة على الحالة الطارئة"></label><p class="calm-word no pf-err" role="alert"></p>';
      o.foot.hidden = false; o.foot.innerHTML = '<button type="button" class="calm-btn primary" data-pf-save>تسجيل الحالة الطارئة</button><button type="button" class="calm-btn outline" data-pf-no>رجوع</button>';
      var who = o.body.querySelector('[name=decided_by]'), err = o.body.querySelector('.pf-err'), go = o.foot.querySelector('[data-pf-save]');
      o.foot.querySelector('[data-pf-no]').onclick = function () { if (o.back) o.back(); else o.close(); };
      go.onclick = function () {
        if (busy) return; if (who.value.trim().length < 3) { err.textContent = 'اكتب اسم صاحب القرار'; who.focus(); return; }
        busy = true; go.disabled = true; err.textContent = '';
        rpc('emergency', { order_ids: rows.map(function (x) { return x.order_id; }), decided_by: who.value.trim(), note: o.body.querySelector('[name=note]').value.trim() }).then(function () {
          resolve(true); toast('سُجّلت الحالة الطارئة'); o.back = null; if (own) o.close();
        }).catch(function (e) { busy = false; go.disabled = false; err.textContent = say(e, 'لم تُسجَّل الحالة. تحقق من الاتصال ثم أعد المحاولة.'); });
      };
      who.oninput = function () { err.textContent = ''; }; who.focus();
    });
  }

  /* «تنفيذ» was refused, or would be. → Promise<'emergency' | 'collect' | null> */
  function ask(r) {
    var rows = waiting(r); if (!rows.length) return Promise.resolve(null);
    return css().then(function () {
      return new Promise(function (resolve) {
        var o = dialog('wait', 'السداد قبل الفحص', function () { resolve(null); });
        function first() {
          o.dlg.querySelector('h3').textContent = 'السداد قبل الفحص';
          o.body.innerHTML = names(rows) + '<p><span class="calm-word wait">' + (r.can_collect ? WAIT : WAIT_THERE) + '</span></p><p>' + (rows.length > 1 ? 'تُنفَّذ هذه الخدمات' : 'تُنفَّذ الخدمة') + ' بعد تحصيل قيمتها.</p>';
          o.foot.hidden = false;
          o.foot.innerHTML = (r.can_collect ? '<button type="button" class="calm-btn primary" data-pf-do="collect">تحصيل</button>' : '') + (r.can_emergency ? '<button type="button" class="calm-btn outline" data-pf-do="emergency">حالة طارئة</button>' : '') +
            (r.can_collect && r.can_emergency ? '' : '<button type="button" class="calm-btn outline" data-pf-no>رجوع</button>');
          var no = o.foot.querySelector('[data-pf-no]'), c = o.foot.querySelector('[data-pf-do=collect]'), m = o.foot.querySelector('[data-pf-do=emergency]');
          if (no) no.onclick = o.close; if (c) c.onclick = function () { resolve('collect'); o.close(); };
          if (m) m.onclick = function () { emergency(rows, r, o).then(function (ok) { if (ok) { resolve('emergency'); o.close(); } else if (o.root.isConnected) first(); }); };
          (c || m || no).focus();
        }
        first();
      });
    });
  }

  /* the normal «تسجيل تحصيل» for the patient, with this visit and the price of the waiting services only: another service's debt is not asked for */
  function collect(c, visitId, rows) {
    var A = w.SSMPDArrivalCollect, ws = c && (c.workspace || (c.data && c.data.workspace && c.data.workspace.id)); if (!A || !A.openCredit || !ws) { toast('افتح الزيارة من الاستقبال ثم اضغط «تحصيل»', 'error'); return Promise.resolve(false); }
    var ids = rows.map(function (x) { return x.order_id; });
    return Promise.resolve(w.SSMPDDb.client.rpc('clinic_reception_arrival', { p_workspace: ws, p_action: 'due', p_payload: { visit_id: visitId } })).then(function (q) {
      if (q && q.error) throw q.error; var i = q.data || {}, sum = (i.lines || []).reduce(function (s, l) { return ids.indexOf(l.order_id) < 0 ? s : s + (+l.patient || 0); }, 0);
      d.querySelectorAll('.rx-modal').forEach(function (m) { m.remove(); });
      var info = {}; Object.keys(i).forEach(function (k) { info[k] = i[k]; }); info.to_collect = Math.min(Math.round(sum * 100) / 100, +i.to_collect || 0) || +i.to_collect; info.visit_id = visitId;
      return A.openCredit(c, info, 'تحصيل قبل الفحص — ' + (i.patient_name || ''));
    }).catch(function (e) { toast(say(e, 'تعذر فتح التحصيل. أعد المحاولة.'), 'error'); return false; });
  }

  /* one handler for the lines wherever they are drawn */
  function wire(host, r, visitId, c, again) {
    host.querySelectorAll('[data-pf-do]').forEach(function (b) {
      b.onclick = function (e) {
        e.stopPropagation(); var rows = waiting(r).filter(function (x) { return x.order_id === b.getAttribute('data-o'); }); if (!rows.length) return;
        if (b.getAttribute('data-pf-do') === 'collect') collect(c || (w.SSMPDReception && w.SSMPDReception.ctx && w.SSMPDReception.ctx()), visitId || rows[0].visit_id, rows);
        else emergency(rows, r).then(function (ok) { if (ok) again(); });
      };
    });
  }

  /* reception: the visit window. «تنفيذ» of a waiting service is hidden (not removed) and its line takes the place */
  function visit(root, c, id) {
    var ws = c.workspace || (c.data && c.data.workspace && c.data.workspace.id);
    if (!ws || (c.data && c.data.workspace && c.data.workspace.mode !== 'live')) return Promise.resolve(null);
    return check({ workspace_id: ws, visit_id: id }).then(function (r) {
      if (!r || !root.isConnected) return null;
      return css().then(function () {
        r.rows.forEach(function (x) {
          var b = root.querySelector('[data-rx-action="execute"][data-id="' + x.order_id + '"]'), row = b && b.closest('.rv-orow'), old = row && row.querySelector('[data-pf-line]'); if (old) old.remove();
          if (!row) return; b.hidden = x.state === 'unpaid'; if (x.state !== 'unpaid' && x.state !== 'emergency') return;
          row.classList.add('pf-has'); row.insertAdjacentHTML('beforeend', line(x, r, true));
        });
        wire(root, r, id, c, function () { visit(root, c, id); });
        return r;
      });
    });
  }

  /* the doctor's patient sheet (and any other host): a small card, only when something waits */
  function attach(host, q) {
    return check(q).then(function (r) {
      var rows = ((r && r.rows) || []).filter(function (x) { return x.state === 'unpaid' || x.state === 'emergency'; }); if (!host || !host.isConnected) return null;
      if (!rows.length) { host.innerHTML = ''; return null; }
      return css().then(function () {
        host.innerHTML = '<div class="calm calm-one pf-card"><section class="calm-card"><div class="calm-lh"><h3>السداد قبل الفحص</h3></div>' + rows.map(function (x) { return '<div class="calm-row"><h4>' + esc(x.name) + '</h4>' + line(x, r, true) + '</div>'; }).join('') + '</section></div>';
        wire(host, r, null, null, function () { attach(host, q); }); return r;
      });
    });
  }

  // ------------------------------------------------------------------ the setting
  var OPT = [['off', 'متوقف', 'السداد قبل الفحص أو بعده'], ['tests', 'المعمل والأشعة', 'باقي الخدمات كما هي'], ['all', 'كل الخدمات', '']];
  function word(k) { return (OPT.filter(function (x) { return x[0] === k; })[0] || ['', k])[1]; }
  function when(v) { var x = new Date(v); return isNaN(x) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }).format(x); }
  function setting() {
    return css().then(function () {
      var o = dialog('setting', 'السداد قبل الفحص'), now = null, set = {}, busy = false, note = '';
      function changed() { return now.branches.filter(function (b) { return set[b.id] !== b.scope; }); }
      function foot() {
        o.foot.hidden = !now; o.foot.innerHTML = '<p class="pf-err" role="status" style="flex:1 0 100%">' + note + '</p><button type="button" class="calm-btn primary" data-pf-save' + (busy || !changed().length ? ' disabled' : '') + '>حفظ</button>';
        o.foot.querySelector('[data-pf-save]').onclick = save;
      }
      function paint() {
        o.body.innerHTML = '<p>لا يُنفَّذ الفحص قبل سداد قيمته. اختر لكل فرع:</p><div>' + now.branches.map(function (b) {
          return '<fieldset class="pf-branch" data-pf-branch="' + esc(b.id) + '"><legend>' + esc(b.name) + '</legend>' + OPT.map(function (x) {
            return '<label class="pf-opt"><input type="radio" name="pf-' + esc(b.id) + '" value="' + x[0] + '"' + (set[b.id] === x[0] ? ' checked' : '') + '><span>' + x[1] + (x[2] ? ' <small>' + x[2] + '</small>' : '') + '</span></label>';
          }).join('') + (b.since ? '<p class="pf-mut">يعمل منذ ' + esc(when(b.since)) + '</p>' : '') + '</fieldset>';
        }).join('') + '</div><details><summary>شرح</summary><p>يُطبَّق على الزيارات التي تبدأ بعد الحفظ. الزيارات المفتوحة الآن تستمر كما هي.</p><p>المعمل والأشعة: ' + esc((now.departments || []).join('، ') || 'لا توجد أقسام مسجلة') +
          '</p><p>الحالة الطارئة تُنفَّذ فورًا باسم صاحب القرار، ويبقى المبلغ على الزيارة. حصة جهة التعاقد المعتمدة تُعد مدفوعة، ويُحصَّل نصيب المريض.</p></details>' +
          (now.log.length ? '<details><summary>آخر التغييرات</summary>' + now.log.map(function (l) { return '<p>' + esc(l.branch) + ': من «' + word(l.from) + '» إلى «' + word(l.to) + '»، ' + esc(l.by) + '، ' + esc(when(l.at)) + '</p>'; }).join('') + '</details>' : '');
        o.body.querySelectorAll('.pf-branch input').forEach(function (i) { i.onchange = function () { set[i.closest('.pf-branch').getAttribute('data-pf-branch')] = i.value; note = ''; foot(); }; }); foot();
      }
      function take(r) { now = r; set = {}; r.branches.forEach(function (b) { set[b.id] = b.scope; }); off = {}; }
      function save() {
        if (busy) return; busy = true; note = ''; var todo = changed().map(function (b) { return { branch_id: b.id, scope: set[b.id] }; }); foot();
        todo.reduce(function (p, x) { return p.then(function () { return rpc('setting_save', x); }); }, Promise.resolve(null)).then(function (r) { busy = false; take(r); note = '<span class="calm-word ok">تم الحفظ</span>'; if (o.root.isConnected) paint(); })
          .catch(function (e) { busy = false; note = '<span class="calm-word no">' + esc(say(e, 'لم يُحفظ. تحقق من الاتصال ثم أعد المحاولة.')) + '</span>'; if (o.root.isConnected) foot(); });
      }
      function load() {
        o.body.innerHTML = '<p class="pf-mut" role="status">جارٍ التحميل…</p>';
        return rpc('setting').then(function (r) { if (!r) throw new Error('هذا الإعداد متاح للسوبر أدمن فقط'); take(r); if (o.root.isConnected) paint(); }).catch(function (e) {
          o.body.innerHTML = '<p class="calm-word no" role="alert">' + esc(say(e, 'تعذر تحميل الإعداد.')) + '</p><button type="button" class="calm-btn outline" data-pf-again>إعادة المحاولة</button>'; o.body.querySelector('[data-pf-again]').onclick = load; });
      }
      return load().then(function () { return o; });
    });
  }

  // ------------------------------------------------------------------ the manager's list
  function list() {
    return css().then(function () {
      var o = dialog('list', 'حالات طارئة لم تُسدَّد');
      function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(n) : String(n); }
      function load() {
        o.body.innerHTML = '<p class="pf-mut" role="status">جارٍ التحميل…</p>';
        return rpc('emergencies').then(function (r) {
          if (!o.root.isConnected) return; var rows = r.rows || [], many = rows.some(function (x) { return x.branch !== rows[0].branch; });
          o.body.innerHTML = rows.length ? '<p>' + (rows.length === 1 ? 'خدمة واحدة' : rows.length === 2 ? 'خدمتان' : '<b>' + rows.length + '</b> ' + (rows.length > 10 ? 'خدمة' : 'خدمات')) + '، الإجمالي <b>' + money(r.total) + '</b> <span class="calm-u">ج.م</span></p><div>' + rows.map(function (x) {
            return '<div class="calm-row" data-pf-row="' + esc(x.order_id) + '"><h4>' + esc(x.patient) + ' <span class="calm-u"><bdi>' + esc(x.file_no) + '</bdi></span></h4><div class="calm-amt">' + money(x.due) + ' <span class="calm-u">ج.م</span></div><p>' + esc(x.service) + (many ? ' · ' + esc(x.branch) : '') + '<br>' +
              (x.day === r.today ? 'اليوم، ' : '') + esc(when(x.at)) + '<br>صاحب القرار: ' + esc(x.decided_by) + ' · سجّلها: ' + esc(x.recorded_by) + (x.note ? '<br>' + esc(x.note) : '') + '</p></div>'; }).join('') + '</div>'
            : '<div class="calm-empty"><span class="calm-cir">' + OKAY + '</span><b>لا توجد حالات بانتظار السداد</b>كل الحالات الطارئة المسجلة سُدِّدت.</div>';
        }).catch(function (e) { o.body.innerHTML = '<p class="calm-word no" role="alert">' + esc(say(e, 'تعذر تحميل القائمة.')) + '</p><button type="button" class="calm-btn outline" data-pf-again>إعادة المحاولة</button>'; o.body.querySelector('[data-pf-again]').onclick = load; });
      }
      return load().then(function () { return o; });
    });
  }

  w.SSMPDPayFirst = { check: check, waiting: waiting, line: line, ask: ask, emergency: emergency, collect: collect, wire: wire, visit: visit, attach: attach, setting: setting, list: list, css: css, reset: function () { off = {}; } };
})(window, document);
