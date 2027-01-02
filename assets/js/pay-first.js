/* «السداد قبل الفحص» (owner 2026-12-29; help 'pay-before-exam'): what the screens show when a service waits for its payment. Server: 20270103500000,
   public.clinic_reception_pay_first (check / emergency / emergencies / setting / setting_save). The server refuses by itself; nothing here decides.
   - check(ask): which services of a visit wait. No amount comes with the answer. A branch with the setting off is asked once in five minutes.
   - line(row, answer): one line per waiting service. «تحصيل» for whoever may collect; the others see «بانتظار السداد في الاستقبال». «حالة طارئة»
     is recorded by the reception employee only (medical director 2026-12-29): nursing and the doctor see the state and have no button.
   - visit(root, c, id) the visit window of reception · attach(host, ask) the doctor's patient sheet · ask(answer) the window when «تنفيذ» is refused.
   - setting() the control panel window (super admin) · list() the manager's list: done as an emergency and still not paid.
   One branch on a screen, never two (medical director 2026-12-29): the branch picked at the top of the page, its name in the title line, its colour. With «كل الفروع» the
   setting and the list only ask for a branch. here() = what is sent; the server compares it with its own record of the branch the person works in.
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
  function css() { return w.SSMPDLazy ? w.SSMPDLazy.css('assets/css/pay-first.css?v=h-0ed7be354380').catch(function () {}) : Promise.resolve(); }

  /* the branch the person is working in: → Promise<id | null>; null = «كل الفروع» */
  function here() {
    var B = w.SSMPDBranches; if (!B || !B.load) return Promise.resolve(null);
    return Promise.resolve(B.load()).then(function (c) { c = (B.context && B.context()) || c || {}; var l = c.branches || []; return c.active_branch_id || (l.length === 1 ? l[0].id : null); });
  }
  function at(name) { return name ? ' <span class="pf-at" data-pf-at>' + esc(name) + '</span>' : ''; }

  function mark(el, r) {   // the title of the screen this sits in says the branch, while something on it waits or was an emergency
    var c = el.closest && el.closest('.calm'), h = c && c.querySelector('.calm-top h2'); if (!h) return; var old = h.querySelector('[data-pf-at]'); if (old) old.remove();
    if ((r.rows || []).some(function (x) { return x.state === 'unpaid' || x.state === 'emergency'; })) h.insertAdjacentHTML('beforeend', at(r.branch));
  }

  /* ask: {workspace_id?, order_ids | visit_id | appointment_id}. null = off, or no answer: the screen stays as it was and the server still refuses what it must */
  function check(ask) {
    var k = ask.workspace_id || ''; if (k && off[k] && Date.now() - off[k] < 300000) return Promise.resolve(null);
    return rpc('check', ask).then(function (r) { if (!r || !r.on) { if (k && r) off[k] = Date.now(); return null; } return r; }).catch(function () { return null; });
  }
  function waiting(r) { return ((r && r.rows) || []).filter(function (x) { return x.state === 'unpaid'; }); }

  function line(x, r, noName) {
    if (x.state === 'emergency') return '<div class="calm calm-one pf-line" data-pf-line="' + esc(x.order_id) + '"><span class="calm-word wait">حالة طارئة: تُنفَّذ الآن' + (r.can_collect ? '، ويبقى المبلغ على الزيارة' : '') + '</span></div>';
    return '<div class="calm calm-one pf-line" data-pf-line="' + esc(x.order_id) + '"><span class="calm-word wait">' + (noName ? '' : esc(x.name) + ': ') + (r.can_collect ? WAIT : WAIT_THERE) + '</span>' +
      (r.can_collect ? '<button type="button" class="calm-go" data-pf-do="collect" data-o="' + esc(x.order_id) + '">تحصيل</button>' : '') +
      (r.can_emergency ? '<button type="button" class="calm-btn quiet" data-pf-do="emergency" data-o="' + esc(x.order_id) + '">حالة طارئة</button>' : '') + '</div>';
  }

  // ------------------------------------------------------------------ windows
  function dialog(id, title, onClose) {
    var root = d.createElement('div'), from = d.activeElement, dlg; root.className = 'calm calm-one pf-root'; root.setAttribute('data-pf-open', id);
    root.innerHTML = '<dialog class="calm-dlg" data-pf-dlg="' + id + '" aria-labelledby="pf-' + id + '-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-pf-x aria-label="رجوع" title="رجوع">' + BACK + '</button><h3 id="pf-' + id + '-t">' + esc(title) +
      '</h3><button type="button" class="calm-icon-btn" data-pf-x aria-label="قفل" title="قفل">' + X + '</button></div><div class="calm-dlg-b"></div><div class="calm-dlg-f" hidden></div></dialog>';
    d.body.appendChild(root); dlg = root.firstChild;
    var o = { root: root, dlg: dlg, body: dlg.querySelector('.calm-dlg-b'), foot: dlg.querySelector('.calm-dlg-f'), back: null, title: function (t, name) { dlg.querySelector('h3').innerHTML = esc(t) + at(name); }, close: function () { if (dlg.open && dlg.close) dlg.close(); else end(); } }, ended = false;
    function end() { if (ended) return; ended = true; root.remove(); if (from && from.isConnected && from.focus) from.focus(); if (onClose) onClose(); }
    dlg.addEventListener('close', end);
    dlg.addEventListener('cancel', function (e) { if (o.back) { e.preventDefault(); o.back(); } });
    dlg.querySelectorAll('[data-pf-x]').forEach(function (b, i) { b.onclick = function () { if (!i && o.back) o.back(); else o.close(); }; });
    dlg.tabIndex = -1; if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); dlg.focus();
    return o;
  }
  function names(rows) { return '<ul class="pf-list">' + rows.map(function (x) { return '<li><span>' + esc(x.name) + '</span></li>'; }).join('') + '</ul>'; }

  /* «حالة طارئة», at reception: the service and the name of the doctor who decided. → Promise<true | false> */
  function emergency(rows, r, dlg) {
    return new Promise(function (resolve) {
      var own = !dlg, o = dlg || dialog('emergency', 'حالة طارئة', function () { resolve(false); }), busy = false;
      if (dlg) { o.back = function () { o.back = null; resolve(false); }; }
      o.title('حالة طارئة', r.branch);
      o.body.innerHTML = names(rows) + '<p>تُنفَّذ الخدمة الآن، ويبقى المبلغ على زيارة المريض ويظهر للإدارة حتى يُسدَّد.</p>' +
        '<label>الطبيب صاحب القرار<input class="calm-input" name="decided_by" maxlength="120" required aria-label="اسم الطبيب صاحب القرار في الحالة الطارئة"></label>' +
        '<label>ملاحظة (اختياري)<input class="calm-input" name="note" maxlength="300" aria-label="ملاحظة على الحالة الطارئة"></label><p class="calm-word no pf-err" role="alert"></p>';
      o.foot.hidden = false; o.foot.innerHTML = '<button type="button" class="calm-btn primary" data-pf-save>تسجيل الحالة الطارئة</button><button type="button" class="calm-btn outline" data-pf-no>رجوع</button>';
      var who = o.body.querySelector('[name=decided_by]'), err = o.body.querySelector('.pf-err'), go = o.foot.querySelector('[data-pf-save]');
      o.foot.querySelector('[data-pf-no]').onclick = function () { if (o.back) o.back(); else o.close(); };
      go.onclick = function () {
        if (busy) return; if (who.value.trim().length < 3) { err.textContent = 'اكتب اسم الطبيب صاحب القرار'; who.focus(); return; }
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
          o.title('السداد قبل الفحص', r.branch);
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
        var top = r.rows.some(function (x) { return x.state === 'unpaid' || x.state === 'emergency'; }) && (root.querySelector('h2,h3') || (root.closest && root.closest('.rx-modal') || root).querySelector('h2,h3')); if (top && !top.querySelector('[data-pf-at]')) top.insertAdjacentHTML('beforeend', at(r.branch));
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
        host.innerHTML = '<div class="calm calm-one pf-card"><section class="calm-card"><div class="calm-lh"><h3>السداد قبل الفحص' + at(r.branch) + '</h3></div>' + rows.map(function (x) { return '<div class="calm-row"><h4>' + esc(x.name) + '</h4>' + line(x, r, true) + '</div>'; }).join('') + '</section></div>';
        wire(host, r, null, null, function () { attach(host, q); }); return r;
      });
    });
  }

  // ------------------------------------------------------------------ the setting
  var OPT = [['off', 'متوقف', 'السداد قبل الفحص أو بعده'], ['tests', 'المعمل والأشعة', 'باقي الخدمات كما هي'], ['all', 'كل الخدمات', '']];
  function word(k) { return (OPT.filter(function (x) { return x[0] === k; })[0] || ['', k])[1]; }
  function when(v) { var x = new Date(v); return isNaN(x) ? '' : new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }).format(x); }
  /* the options of the branch: points each branch decides for itself. The server starts them careful (20270103500000, pay_first_more) */
  function options(now, more) {
    var all = now.all_departments || [], list = all.concat((more.after || []).filter(function (x) { return all.indexOf(x) < 0; }));
    return '<details data-pf-more><summary>خيارات إضافية</summary><fieldset class="pf-more"><legend>تُحصَّل بعد الكشف</legend><p>أقسام تُنفَّذ خدماتها أثناء الكشف، ولا تنتظر السداد.</p><div class="pf-deps">' + (list.map(function (x) {
      return '<label class="pf-opt"><input type="checkbox" data-pf-after value="' + esc(x) + '"' + (more.after.indexOf(x) < 0 ? '' : ' checked') + ' aria-label="قسم تُحصَّل خدماته بعد الكشف: ' + esc(x) + '"><span>' + esc(x) + '</span></label>'; }).join('') || '<p>لا توجد أقسام مسجلة</p>') + '</div></fieldset>' +
      '<label class="pf-opt"><input type="checkbox" data-pf-debt' + (more.debt ? ' checked' : '') + ' aria-label="طلب على حساب الموظف يُعد سدادًا قبل الموافقة عليه"><span>طلب «على حساب الموظف» يُعد سدادًا قبل الموافقة عليه</span></label>' +
      '<label>من يسجّل الحالة الطارئة ليلًا<select class="calm-input" data-pf-night aria-label="من يسجّل الحالة الطارئة ليلًا"><option value="desk">الاستقبال فقط</option><option value="head_nursing"' + (more.night === 'head_nursing' ? ' selected' : '') + '>الاستقبال أو رئيس التمريض</option></select></label>' +
      '<div class="pf-hours"' + (more.night === 'head_nursing' ? '' : ' hidden') + '><label>بداية ساعات الليل<input class="calm-input" type="time" data-pf-from value="' + esc(more.from) + '" aria-label="بداية ساعات الليل للحالة الطارئة"></label><label>نهاية ساعات الليل<input class="calm-input" type="time" data-pf-to value="' + esc(more.to) + '" aria-label="نهاية ساعات الليل للحالة الطارئة"></label></div></details>';
  }
  /* «كل الفروع»: nothing of any branch, nothing to save; the button opens the branch list at the top of the page */
  function pick(o, title, text) {
    o.title(title); o.foot.hidden = true; o.body.innerHTML = '<div class="calm-empty" data-pf-pick><b>اختر الفرع أولًا</b>' + esc(text) + '</div><button type="button" class="calm-btn primary" data-pf-choose>اختيار الفرع</button>';
    o.body.querySelector('[data-pf-choose]').onclick = function () { o.close(); var t = d.querySelector('[data-br-top]'); if (t) setTimeout(function () { t.click(); }, 0); };
  }
  function setting() {
    return css().then(function () {
      var T = 'السداد قبل الفحص', o = dialog('setting', T), now = null, mine = null, set = '', more = null, busy = false, note = '';
      function was() { var x = now.more || {}; return { after: (x.after || []).slice().sort(), debt: !!x.debt, night: x.night || 'desk', from: x.from || '00:00', to: x.to || '08:00' }; }
      function moved() { return JSON.stringify(more) !== JSON.stringify(was()); }
      function same() { return set === now.branch.scope && !moved(); }
      function foot() {
        o.foot.hidden = !now; o.foot.innerHTML = '<p class="pf-err" role="status" style="flex:1 0 100%">' + note + '</p><button type="button" class="calm-btn primary" data-pf-save' + (busy || same() ? ' disabled' : '') + '>حفظ</button>';
        o.foot.querySelector('[data-pf-save]').onclick = save;
      }
      function paint() {
        var b = now.branch; o.title(T, b.name);
        o.body.innerHTML = '<p>لا يُنفَّذ الفحص قبل سداد قيمته.</p><fieldset class="pf-branch" data-pf-branch="' + esc(b.id) + '"><legend>يُطبَّق على</legend>' + OPT.map(function (x) {
          return '<label class="pf-opt"><input type="radio" name="pf-scope" value="' + x[0] + '"' + (set === x[0] ? ' checked' : '') + '><span>' + x[1] + (x[2] ? ' <small>' + x[2] + '</small>' : '') + '</span></label>';
        }).join('') + (b.since ? '<p class="pf-mut">يعمل منذ ' + esc(when(b.since)) + '</p>' : '') + '</fieldset>' + options(now, more) + '<details><summary>شرح</summary><p>يُطبَّق على الزيارات التي تبدأ بعد الحفظ. الزيارات المفتوحة الآن تستمر كما هي.</p><p>المعمل والأشعة: ' + esc((now.departments || []).join('، ') || 'لا توجد أقسام مسجلة') +
          '</p><p>الحالة الطارئة تُسجَّل باسم الطبيب صاحب القرار، فتُنفَّذ فورًا ويبقى المبلغ على الزيارة. حصة جهة التعاقد المعتمدة تُعد مدفوعة، ويُحصَّل نصيب المريض.</p></details>' +
          (now.log.length ? '<details data-pf-log><summary>آخر التغييرات</summary>' + now.log.map(function (l) { return '<p>' + (l.from === l.to ? 'تعديل الخيارات الإضافية، ' : 'من «' + word(l.from) + '» إلى «' + word(l.to) + '»، ' + (l.more ? 'مع تعديل الخيارات الإضافية، ' : '')) + esc(l.by) + '، ' + esc(when(l.at)) + '</p>'; }).join('') + '</details>' : '');
        o.body.querySelectorAll('.pf-branch input').forEach(function (i) { i.onchange = function () { set = i.value; note = ''; foot(); }; });
        var q = function (x) { return o.body.querySelector(x); };
        o.body.querySelectorAll('[data-pf-more] :is(input,select)').forEach(function (i) { i.onchange = function () {
          more = { after: [].map.call(o.body.querySelectorAll('[data-pf-after]:checked'), function (x) { return x.value; }).sort(), debt: q('[data-pf-debt]').checked, night: q('[data-pf-night]').value, from: q('[data-pf-from]').value || more.from, to: q('[data-pf-to]').value || more.to };
          q('.pf-hours').hidden = more.night !== 'head_nursing'; note = ''; foot(); }; });
        foot();
      }
      function take(r) { now = r; set = r.branch.scope; more = was(); off = {}; }
      function save() {
        if (busy || same()) return; var send = { branch_id: mine, scope: set }; if (moved()) send.more = more; busy = true; note = ''; foot();
        rpc('setting_save', send).then(function (r) { busy = false; take(r); note = '<span class="calm-word ok">تم الحفظ</span>'; if (o.root.isConnected) paint(); })
          .catch(function (e) { busy = false; note = '<span class="calm-word no">' + esc(say(e, 'لم يُحفظ. تحقق من الاتصال ثم أعد المحاولة.')) + '</span>'; if (o.root.isConnected) foot(); });
      }
      function load() {
        now = null; o.foot.hidden = true; o.body.innerHTML = '<p class="pf-mut" role="status">جارٍ التحميل…</p>';
        return here().then(function (id) { mine = id; return rpc('setting', id ? { branch_id: id } : {}); }).then(function (r) { if (!r) throw new Error('هذا الإعداد متاح للسوبر أدمن فقط'); if (!o.root.isConnected) return;
          if (r.pick) return pick(o, T, 'لكل فرع إعداده الخاص.'); take(r); paint(); }).catch(function (e) {
          o.body.innerHTML = '<p class="calm-word no" role="alert">' + esc(say(e, 'تعذر تحميل الإعداد.')) + '</p><button type="button" class="calm-btn outline" data-pf-again>إعادة المحاولة</button>'; o.body.querySelector('[data-pf-again]').onclick = load; });
      }
      return load().then(function () { return o; });
    });
  }

  // ------------------------------------------------------------------ the manager's list
  function list() {
    return css().then(function () {
      var T = 'حالات طارئة لم تُسدَّد', o = dialog('list', T);
      function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(n) : String(n); }
      function load() {
        o.body.innerHTML = '<p class="pf-mut" role="status">جارٍ التحميل…</p>';
        return here().then(function (id) { return rpc('emergencies', id ? { branch_id: id } : {}); }).then(function (r) {
          if (!o.root.isConnected) return; if (r.pick) return pick(o, T, 'لكل فرع قائمته الخاصة.'); var rows = r.rows || []; o.title(T, r.branch && r.branch.name);
          o.body.innerHTML = rows.length ? '<p>' + (rows.length === 1 ? 'خدمة واحدة' : rows.length === 2 ? 'خدمتان' : '<b>' + rows.length + '</b> ' + (rows.length > 10 ? 'خدمة' : 'خدمات')) + '، الإجمالي <b>' + money(r.total) + '</b> <span class="calm-u">ج.م</span></p><div>' + rows.map(function (x) {
            return '<div class="calm-row" data-pf-row="' + esc(x.order_id) + '"><h4>' + esc(x.patient) + ' <span class="calm-u"><bdi>' + esc(x.file_no) + '</bdi></span></h4><div class="calm-amt">' + money(x.due) + ' <span class="calm-u">ج.م</span></div><p>' + esc(x.service) + '<br>' +
              (x.day === r.today ? 'اليوم، ' : '') + esc(when(x.at)) + '<br>الطبيب صاحب القرار: ' + esc(x.decided_by) + ' · سجّلها: ' + esc(x.recorded_by) + (x.note ? '<br>' + esc(x.note) : '') + '</p></div>'; }).join('') + '</div>'
            : '<div class="calm-empty"><span class="calm-cir">' + OKAY + '</span><b>لا توجد حالات بانتظار السداد</b>كل الحالات الطارئة المسجلة سُدِّدت.</div>';
        }).catch(function (e) { o.body.innerHTML = '<p class="calm-word no" role="alert">' + esc(say(e, 'تعذر تحميل القائمة.')) + '</p><button type="button" class="calm-btn outline" data-pf-again>إعادة المحاولة</button>'; o.body.querySelector('[data-pf-again]').onclick = load; });
      }
      return load().then(function () { return o; });
    });
  }

  // another branch picked: nothing of the previous one stays
  w.addEventListener('ssmpd:branch-change', function () { off = {}; d.querySelectorAll('[data-pf-open] [data-pf-dlg]').forEach(function (x) { if (x.open) x.close(); }); });
  w.SSMPDPayFirst = { check: check, waiting: waiting, line: line, mark: mark, ask: ask, emergency: emergency, collect: collect, wire: wire, visit: visit, attach: attach, setting: setting, list: list, here: here, css: css, reset: function () { off = {}; } };
})(window, document);
