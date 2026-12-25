/* The treatment plan in the doctor's sheet of «عيادتي اليوم» (owner 2026-12-24 «موافق على الخمسة»; mockups of 2026-12-24, in the calm look of docs/SWNW-CALM-STYLE.md: the owner's one look of 2026-12-25; server 20261224440000):
   repeated visits and a surgery inside «مواعيد المتابعة», the automatic consultation after two weeks, the physiotherapy plan with its reminder, laser / cosmetic every 21 days,
   what the doctor asked for («في المركز» / «خارج المركز») and the patient's adherence to the plan (its own box: the prescription's doses keep their own percentage).
   Every date is a proposal until reception confirms it with the patient. A plan is saved by its own button, or leaves with «حفظ الملاحظات» / «إنهاء الكشف» once it was touched.
   Lazy: loaded by doctor-day.js when the server sent `care`. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDoctorCare) return;
  var open = {}, DAYS = [[6, 'السبت'], [0, 'الأحد'], [1, 'الاثنين'], [2, 'الثلاثاء'], [3, 'الأربعاء'], [4, 'الخميس']], NEED = '<span class="calm-word wait">تحتاج إلى تأكيد</span>';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast) w.SSMPDToast.show(m, k || 'success'); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function plus(day, n) { return new Date(Date.parse(day + 'T12:00:00Z') + n * 864e5).toISOString().slice(0, 10); }
  function months(day, n) { return w.SSMPDDoctorFollowUps ? w.SSMPDDoctorFollowUps._after(day, 'm', n) : plus(day, 30 * n); }
  function dow(day) { return new Date(day + 'T12:00:00Z').getUTCDay(); }
  function txt(v, o) { return new Date(v + 'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', Object.assign({ timeZone: 'UTC', day: 'numeric', month: 'long' }, o || {})); }
  function full(v) { return txt(v, { weekday: 'long', year: 'numeric' }); }
  function year(v) { return txt(v, { year: 'numeric' }); }
  function num(n, one, two, few, many) { return n === 1 ? one : n === 2 ? two : n >= 3 && n <= 10 ? n + ' ' + few : n + ' ' + many; }
  function sessions(n) { return num(n, 'جلسة واحدة', 'جلستان', 'جلسات', 'جلسة'); }
  function visits(n) { return num(n, 'زيارة واحدة', 'زيارتان', 'زيارات', 'زيارة'); }
  function every(n) { return n === 7 ? 'كل أسبوع' : n === 14 ? 'كل أسبوعين' : 'كل ' + num(n, 'يوم', 'يومين', 'أيام', 'يومًا'); }
  function css() {
    if (d.getElementById('ddc-style')) return; var s = d.createElement('style'); s.id = 'ddc-style';
    s.textContent = '.ddc-chips{display:flex;flex-wrap:wrap;gap:8px}.ddc-lbl{display:block;font-size:13px;color:var(--calm-mut);margin:12px 0 4px}.ddc-sub{border-top:1px solid var(--calm-line);padding:8px 0 12px;margin-top:12px}.ddc-hd{display:flex;justify-content:space-between;align-items:center;gap:8px;min-height:44px}.ddc-hd>b{font-size:16px}.ddc .ddc-hd h3{margin:0}.ddc-sum{margin-top:12px}.ddc-sum b{display:block;font-size:16px}.ddc-sum[data-ddc-plan]{border-top:1px solid var(--calm-line);padding-top:8px}' +
      '.ddc-num{display:flex;gap:8px;align-items:center;margin-top:8px}.calm-one .ddc-num .calm-input{width:96px}.ddc-auto{border-top:1px solid var(--calm-line);padding-top:12px;margin-top:12px}.ddc-rq{border-top:1px solid var(--calm-line);padding:12px 0}.ddc-rq:first-of-type{border:0}.ddc-n{display:flex;justify-content:space-between;align-items:center;gap:8px;font-weight:700}.ddc-n>span:first-child{min-width:0;overflow-wrap:anywhere}.ddc-n>span:last-child{display:flex;align-items:center;gap:8px;flex:none}.ddc-rq .ddc-chips{margin-top:8px}.ddc-chips .calm-btn[disabled]{box-shadow:none}' +
      '.ddc .calm-acts{flex-wrap:wrap}.ddc-words{display:flex;flex-wrap:wrap;gap:0 16px;margin-top:4px}.ddc-l{display:grid;grid-template-columns:24px 1fr auto;gap:8px;align-items:center;border-top:1px solid var(--calm-line);padding:8px 0;min-height:48px}.ddc-l:first-child{border:0}.ddc-l i{font-style:normal;font-weight:700}.ddc-l small,.ddc-kv small{display:block;font-size:12px;color:var(--calm-mut)}' +
      '.ddc .calm-hero{padding-bottom:12px}.ddc .calm-hero>p{padding-bottom:8px}.ddc-kv{display:flex;justify-content:space-between;gap:12px;align-items:center;padding:8px 0;border-top:1px solid var(--calm-line)}.ddc-kv.q{color:var(--calm-mut);font-size:13px}.ddc-how summary{cursor:pointer;min-height:44px;display:inline-flex;align-items:center;color:var(--calm-mut);font-size:13px;text-decoration:underline;text-underline-offset:4px;list-style:none}.ddc-how>div{font-size:13px;line-height:1.8}.ddc-act{display:grid;gap:4px;margin-top:12px}.ddc .ddc-act .calm-btn.primary{min-height:48px}';
    d.head.appendChild(s);
  }
  function how(t) { return '<details class="ddc-how"><summary>كيف؟</summary><div>' + t + '</div></details>'; }
  function chip(k, v, label, on, multi) { return '<button type="button" class="calm-btn outline" data-ddc-' + k + '="' + esc(v) + '" aria-pressed="' + !!on + '">' + label + '</button>'; }
  function chips(k, list, val) { return '<div class="ddc-chips">' + list.map(function (x) { return chip(k, x[0], x[1], Array.isArray(val) ? val.indexOf(x[0]) !== -1 : val === x[0]); }).join('') + '</div>'; }
  function lbl(t) { return '<span class="ddc-lbl">' + t + '</span>'; }
  function number(k, v, max, unit) { return '<label class="ddc-num"><input class="calm-input" type="number" inputmode="numeric" min="1" max="' + max + '" data-ddc-num="' + k + '" value="' + esc(v || '') + '"> ' + unit + '</label>'; }

  // ---------------------------------------------------------------- drafts: what the screen sends as a plan
  function next(day, days) { var x = plus(day, 1); for (var i = 0; i < 7 && days.indexOf(dow(x)) === -1; i++) x = plus(x, 1); return x; }
  function draft(st, kind, o) {
    var t = st.c.today, x = { token: uuid(), kind: kind };
    if (kind === 'series') Object.assign(x, { every: 14, months: 6 });
    if (kind === 'surgery') Object.assign(x, { title: '', date: '', off: ['w1'], extra: [] });
    if (kind === 'physio') Object.assign(x, { days: st.c.defaults.physio_days.slice(), months: 3, start: next(t, st.c.defaults.physio_days) });
    if (kind === 'laser') Object.assign(x, { every: st.c.defaults.laser_every, total: 6 });
    if (kind === 'service') Object.assign(x, { title: '', total: 1 });
    return Object.assign(x, o || {});
  }
  function seriesDays(st, x) { var l = [], e = +x.every, day, stop = months(st.c.today, +x.months || 0); if (!(e >= 1)) return l; for (day = plus(st.c.today, e); day <= stop && l.length < 400; day = plus(day, e)) l.push(day); return l; }
  function physioDays(x) { if (!x.start) return []; var l = [], stop = months(x.start, +x.months || 0), day; for (day = x.start; day < stop && l.length < 400; day = plus(day, 1)) if (x.days.indexOf(dow(day)) !== -1) l.push(day); return l; }
  function afterDays(x) { if (!x.date) return []; var F = w.SSMPDDoctorFollowUps, l = x.off.map(function (o) { return F._after(x.date, o.charAt(0), +o.slice(1)); }).concat(x.extra); return l.filter(function (v, i) { return l.indexOf(v) === i; }).sort(); }
  function wrong(st, x) {   // the same rules as the server, said before anything is sent
    if (x.kind === 'series') { var n = seriesDays(st, x).length; return !(x.every >= 1 && x.every <= 120) || !(x.months >= 1 && x.months <= 24) ? 'حدّد تكرار الزيارات ومدتها' : !n ? 'المدة أقصر من أول زيارة' : n > 60 ? 'أقصى عدد للزيارات المتكررة 60' : ''; }
    if (x.kind === 'surgery') return !x.title.trim() ? 'اكتب اسم الإجراء' : !x.date || x.date <= st.c.today ? 'اختر تاريخ الإجراء بعد اليوم' : afterDays(x).some(function (v) { return v <= x.date; }) ? 'المتابعة تكون بعد تاريخ الإجراء' : '';
    if (x.kind === 'physio') return !x.days.length || (x.per && x.days.length !== x.per) ? 'اختر أيام الجلسات: ' + (x.per || 3) : !(x.months >= 1 && x.months <= 24) ? 'حدّد مدة الخطة' : !x.start || x.start <= st.c.today ? 'اختر تاريخ بداية بعد اليوم' : physioDays(x).length > 200 ? 'أقصى عدد لجلسات الخطة 200' : '';
    if (x.kind === 'laser') return !(x.every >= 7 && x.every <= 120) || !(x.total >= 1 && x.total <= 24) ? 'حدّد عدد الجلسات (حتى 24) والمدة بينها (من 7 أيام)' : '';
    return !x.title.trim() ? 'اكتب الخدمة المطلوبة' : !(x.total >= 1 && x.total <= 60) ? 'عدد الجلسات من 1 إلى 60' : '';
  }
  function wire(x) {
    var o = { token: x.token, kind: x.kind };
    if (x.kind === 'series') Object.assign(o, { every: +x.every, months: +x.months });
    if (x.kind === 'surgery') Object.assign(o, { title: x.title.trim(), date: x.date, after: afterDays(x) });
    if (x.kind === 'physio') Object.assign(o, { days: x.days, months: +x.months, start: x.start }, x.repeat_of ? { repeat_of: x.repeat_of } : {});
    if (x.kind === 'laser') Object.assign(o, { every: +x.every, total: +x.total });
    if (x.kind === 'service') Object.assign(o, { title: x.title.trim(), total: +x.total });
    return o;
  }

  // ---------------------------------------------------------------- inside «مواعيد المتابعة»
  function seriesHtml(st, x, i) {
    var l = seriesDays(st, x), bad = wrong(st, x);
    return '<div class="ddc-sub" data-ddc-draft="' + i + '"><div class="ddc-hd"><b>زيارات متكررة</b><button type="button" class="calm-btn quiet" data-ddc-drop>حذف</button></div>' + lbl('زيارة كل') + chips('every', [[7, 'أسبوع'], [14, 'أسبوعين'], ['x', 'مدة أخرى']], x.everyX ? 'x' : x.every) + (x.everyX ? number('every', x.every, 120, 'يومًا') : '') +
      lbl('لمدة') + chips('months', [[3, '3 أشهر'], [6, '6 أشهر'], ['x', 'مدة أخرى']], x.monthsX ? 'x' : x.months) + (x.monthsX ? number('months', x.months, 24, 'شهرًا') : '') + '<div class="ddc-sum" data-ddc-sum>' + (bad ? esc(bad) : '<b>' + visits(l.length) + '</b>من ' + txt(l[0]) + ' إلى ' + year(l[l.length - 1])) + '</div></div>';
  }
  function surgeryHtml(st, x, i) {
    var l = afterDays(x);
    return '<div class="ddc-sub" data-ddc-draft="' + i + '"><div class="ddc-hd"><b>إجراء جراحي</b><button type="button" class="calm-btn quiet" data-ddc-drop>حذف</button></div><label>' + lbl('اسم الإجراء') + '<input class="calm-input" maxlength="120" data-ddc-title value="' + esc(x.title) + '"></label><label>' + lbl('التاريخ') + '<input class="calm-input" type="date" min="' + plus(st.c.today, 1) + '" data-ddc-date value="' + esc(x.date) + '"></label>' +
      lbl('المتابعة بعد الإجراء') + chips('off', [['w1', 'أسبوع'], ['w2', 'أسبوعين'], ['m1', 'شهر'], ['x', 'تاريخ آخر']], x.off.concat(x.pick ? ['x'] : [])) + (x.pick ? '<div class="ddf-pick"><input type="date" class="calm-input" data-ddc-extra aria-label="تاريخ المتابعة" min="' + plus(x.date || st.c.today, 1) + '"><button type="button" class="calm-btn outline" data-ddc-extra-add>إضافة</button></div>' : '') +
      '<div class="ddc-sum" data-ddc-sum>' + (x.date ? '<b>' + (l.length ? num(l.length, 'متابعة واحدة', 'متابعتان', 'متابعات', 'متابعة') + ' بعد الإجراء' : 'من غير متابعة') + '</b>' + l.map(function (v) { return year(v); }).join('، ') : 'اختر تاريخ الإجراء') + '</div></div>';
  }
  function savedHtml(p) {
    var s = p.kind === 'surgery' ? p.items.filter(function (x) { return x.kind === 'surgery'; })[0] : null, after = p.items.filter(function (x) { return x.kind === 'after_surgery'; });
    var t = s ? '<b>إجراء جراحي: ' + esc(p.title) + '</b>' + full(s.date) + (after.length ? '<br>المتابعة: ' + after.map(function (x) { return txt(x.date); }).join('، ') : '') : '<b>زيارات متكررة ' + every(p.every) + '</b>' + visits(p.total) + ' من ' + txt(p.from) + ' إلى ' + year(p.to);
    var wait = p.items.some(function (x) { return x.state === 'proposed'; });
    return '<div class="ddc-sum" data-ddc-plan="' + esc(p.id) + '"><div class="ddc-hd"><span>' + t + '</span><button type="button" class="calm-btn quiet" data-ddc-close="' + esc(p.id) + '">حذف</button></div>' + (p.status === 'declined' ? '<span class="calm-word no">المريض لا يريد الإكمال</span>' : wait ? NEED : '<span class="calm-word ok">حُجزت</span>') + '</div>';
  }
  function shown(st, kinds) { return st.c.plans.filter(function (p) { return kinds.indexOf(p.kind) !== -1 && st.close.every(function (x) { return x.plan !== p.id || x.how === 'end'; }); }); }
  function inBox(h, id, F) {
    var st = open[id]; if (!st || !st.sh.isConnected) return;
    var row = h.querySelector('.ddf-chips'), reason = h.querySelector('[data-ddf-reason]'), saved = shown(st, ['series', 'surgery']), box = d.createElement('div');
    [['series', 'زيارات متكررة'], ['surgery', 'إجراء جراحي']].forEach(function (k) { var b = d.createElement('button'), on = st.drafts.some(function (x) { return x.kind === k[0]; }); b.type = 'button'; b.className = 'calm-btn outline'; b.setAttribute('data-ddc-new', k[0]); b.setAttribute('aria-pressed', String(on)); b.textContent = k[1];
      b.onclick = function () { var i = st.drafts.findIndex(function (x) { return x.kind === k[0]; }); if (i !== -1) st.drafts.splice(i, 1); else { st.drafts.push(draft(st, k[0])); st.off = false; } st.touched = true; redraw(st); }; row.appendChild(b); });
    box.setAttribute('data-ddc-box', '');
    var a = st.c.auto, none = !F.has && !saved.length && !st.drafts.some(function (x) { return x.kind === 'series' || x.kind === 'surgery'; });
    box.innerHTML = saved.map(savedHtml).join('') + st.drafts.map(function (x, i) { return x.kind === 'series' ? seriesHtml(st, x, i) : x.kind === 'surgery' ? surgeryHtml(st, x, i) : ''; }).join('') +
      (!a || !none || (a.busy && !a.item) ? '' : st.off ? '<div class="ddc-auto" data-ddc-off><div class="ddc-n"><span>لا حاجة إلى متابعة</span><button type="button" class="calm-btn quiet" data-ddc-on>تراجع</button></div></div>' :
        '<div class="ddc-auto" data-ddc-auto><div class="ddc-n"><span>استشارة بعد أسبوعين</span>' + (a.item && a.item.status === 'booked' ? '<span class="calm-word ok">حُجزت</span>' : NEED) + '</div><p>' + full(a.item ? a.item.date : a.date) + '</p>' + (a.item && a.item.status !== 'open' ? '' : '<div class="ddc-words"><button type="button" class="calm-go" data-ddc-change>تغيير الموعد</button><button type="button" class="calm-btn quiet" data-ddc-none>لا حاجة إلى متابعة</button></div>') + '</div><div class="dd-note">' + (a.item ? 'اقتُرح هذا الموعد تلقائيًا.' : 'لم تكتب موعدًا، فيُقترح هذا الموعد تلقائيًا عند إنهاء الكشف.') + '</div>') + (saved.length || st.drafts.length ? how('المواعيد مقترحة حتى يؤكدها الاستقبال مع المريض، ولا تحجز وقتًا في جدولك قبل ذلك. إذا وافق يوم إجازتك، ينتقل الموعد إلى يوم عملك التالي.') : '');
    h.querySelector('.ddf').insertBefore(box, reason);
    bind(st, box); var q = function (s) { return box.querySelector(s); };
    if (q('[data-ddc-change]')) q('[data-ddc-change]').onclick = F.pick;
    if (q('[data-ddc-none]')) q('[data-ddc-none]').onclick = function () { st.off = st.touched = true; redraw(st); };
    if (q('[data-ddc-on]')) q('[data-ddc-on]').onclick = function () { st.off = false; st.touched = true; redraw(st); };
  }

  // the inputs of every draft card, wherever it is drawn
  function bind(st, box) {
    box.querySelectorAll('[data-ddc-close]').forEach(function (b) { b.onclick = function () { st.close.push({ plan: b.getAttribute('data-ddc-close'), how: 'remove' }); st.touched = true; redraw(st); }; });
    box.querySelectorAll('[data-ddc-draft]').forEach(function (c) {
      var x = st.drafts[+c.getAttribute('data-ddc-draft')], on = function (s, ev, f) { c.querySelectorAll(s).forEach(function (e) { e[ev] = function () { f(e); }; }); };
      function set(f) { f(); x.touched = st.touched = true; redraw(st); }
      function val(e, k) { var v = e.getAttribute('data-ddc-' + k); return v === 'x' ? 'x' : +v; }
      on('[data-ddc-drop]', 'onclick', function () { st.drafts.splice(st.drafts.indexOf(x), 1); redraw(st); });
      ['every', 'months', 'total'].forEach(function (k) { on('[data-ddc-' + k + ']', 'onclick', function (e) { set(function () { var v = val(e, k); x[k + 'X'] = v === 'x'; if (v !== 'x') x[k] = v; }); }); });
      on('[data-ddc-num]', 'onchange', function (e) { set(function () { x[e.getAttribute('data-ddc-num')] = +e.value || 0; }); });
      on('[data-ddc-per]', 'onclick', function (e) { set(function () { x.per = +e.getAttribute('data-ddc-per'); x.days = x.per === 6 ? DAYS.map(function (y) { return y[0]; }) : x.per === 2 ? [6, 2] : [6, 1, 3]; x.start = next(plus(x.start, -1), x.days); }); });
      on('[data-ddc-wd]', 'onclick', function (e) { set(function () { var v = +e.getAttribute('data-ddc-wd'), i = x.days.indexOf(v); if (i === -1) x.days.push(v); else x.days.splice(i, 1); }); });
      on('[data-ddc-start]', 'onchange', function (e) { set(function () { x.start = e.value; }); });
      on('[data-ddc-title]', 'oninput', function (e) { x.title = e.value; x.touched = st.touched = true; }); on('[data-ddc-date]', 'onchange', function (e) { set(function () { x.date = e.value; }); });
      on('[data-ddc-off]', 'onclick', function (e) { set(function () { var v = e.getAttribute('data-ddc-off'), i = x.off.indexOf(v); if (v === 'x') x.pick = !x.pick; else if (i === -1) x.off.push(v); else x.off.splice(i, 1); }); });
      on('[data-ddc-extra-add]', 'onclick', function () { var v = c.querySelector('[data-ddc-extra]').value; if (!v || v <= x.date) { toast('المتابعة تكون بعد تاريخ الإجراء', 'error'); return; } set(function () { x.extra.push(v); x.pick = false; }); });
      on('[data-ddc-save]', 'onclick', function (e) { x.touched = true; e.disabled = true; save(st, 'تم حفظ الخطة').then(function () { e.disabled = false; }); });
    });
  }

  // ---------------------------------------------------------------- physiotherapy and laser / cosmetic
  function physioForm(st, x, i) {
    var per = x.per || x.days.length, l = physioDays(x), bad = wrong(st, x);
    return '<div class="calm-card ddc-card" data-ddc-draft="' + i + '">' + (x.repeat_of || x.edit ? '<button type="button" class="calm-btn quiet" data-ddc-drop>→ رجوع</button><h3>خطة الجلسات الجديدة</h3>' : '<h3>خطة الجلسات</h3>') + lbl('عدد الجلسات') + chips('per', [[2, 'مرتان أسبوعيًا'], [3, '3 مرات أسبوعيًا'], [6, 'يوميًا']], per) + lbl('الأيام') + chips('wd', DAYS, x.days) + lbl('لمدة') + chips('months', [[3, '3 أشهر'], [6, '6 أشهر'], ['x', 'مدة أخرى']], x.monthsX ? 'x' : x.months) + (x.monthsX ? number('months', x.months, 24, 'شهرًا') : '') +
      '<label>' + lbl('تبدأ في') + '<input class="calm-input" type="date" min="' + plus(st.c.today, 1) + '" data-ddc-start value="' + esc(x.start) + '"></label><div class="ddc-sum" data-ddc-sum>' + (bad ? esc(bad) : '<b>' + sessions(l.length) + '</b>من ' + txt(l[0]) + ' إلى ' + year(l[l.length - 1])) + '</div><div style="margin-top:8px"><span class="calm-word wait">كل المواعيد تحتاج إلى تأكيد</span></div>' +
      how('قبل نهاية الخطة يظهر لك سؤال التكرار. كل موعد مقترح حتى يؤكده الاستقبال مع المريض. إذا أنهيت الكشف من غير خطة، تُقترح 3 جلسات أسبوعيًا لمدة 4 أسابيع.') + '<div class="ddc-act"><button type="button" class="calm-btn primary" data-ddc-save>حفظ الخطة</button></div></div>';
  }
  function physioPlan(st, p) {
    var past = Math.max(p.total - p.left, 0), end = st.close.some(function (x) { return x.plan === p.id; }) || p.decision === 'end', open_ = p.remind && !end;
    var word = p.status === 'declined' ? '<span class="calm-word no">المريض لا يريد الإكمال</span>' : p.decision === 'repeat' ? '<span class="calm-word ok">كُرّرت الخطة</span>' : end ? '<span class="calm-word">لن تتكرر</span>' : '';
    var text = (past ? 'مرّت ' + past + ' من ' + sessions(p.total) + '، وحضر المريض ' + p.done + ' منها.' : sessions(p.total) + ' من ' + txt(p.from) + ' إلى ' + year(p.to) + '.') + (past && p.to ? '<br>آخر جلسة: ' + full(p.to) : ''), id = esc(p.id);
    if (open_) return '<section class="calm-note wait" data-ddc-physio="' + id + '"><span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/></svg></span><h3>الخطة تنتهي قريبًا <em>' + (p.left ? 'بقيت ' + sessions(p.left) : 'انتهت') + '</em></h3><p>' + text + '<br><b>هل تُكرَّر الخطة؟</b></p><div class="calm-acts"><button type="button" class="calm-go" data-ddc-repeat="' + id + '">نعم، تكرار الخطة</button><button type="button" class="calm-btn quiet" data-ddc-edit="' + id + '">تعديل الخطة</button><button type="button" class="calm-btn quiet" data-ddc-end="' + id + '">لا، إنهاء الخطة</button></div></section>';
    return '<div class="calm-card ddc-card" data-ddc-physio="' + id + '"><div class="ddc-hd"><h3>' + (p.auto ? 'خطة مقترحة تلقائيًا' : 'خطة الجلسات') + '</h3>' + (word || '<span class="calm-word">' + (p.left ? 'بقيت ' + sessions(p.left) : 'انتهت') + '</span>') + '</div><p>' + text + '</p>' +
      (word ? '' : '<div class="ddc-words"><button type="button" class="calm-go" data-ddc-edit="' + id + '">تعديل الخطة</button><button type="button" class="calm-btn quiet" data-ddc-stop="' + id + '">إيقاف الخطة</button></div>') + '</div>';
  }
  function laserHtml(st, x, i, p) {
    var items = p ? p.items.slice() : [], n = p ? (x.touched ? +x.total : p.total) : 0, last = items[items.length - 1], rest = [], k, day;
    if (p && last && p.status === 'active') for (k = last.seq + 1, day = last.date; k <= (p.open_end && !x.touched ? last.seq : n); k++) { day = plus(day, +x.every || 21); rest.push({ seq: k, date: day, state: 'later' }); }
    var STATE = { done: '<span class="calm-word ok">تمت ✓</span>', booked: '<span class="calm-word ok">موعد مؤكد</span>', proposed: NEED, later: NEED, declined: '<span class="calm-word no">رفضها المريض</span>', missed: '<span class="calm-word wait">لم يحضر</span>' };
    return '<div class="calm-card ddc-card" data-ddc-draft="' + i + '"><h3>خطة جلسات الليزر والتجميل</h3>' + lbl('جلسة كل') + chips('every', [[21, '21 يومًا'], ['x', 'مدة أخرى']], x.everyX || +x.every !== 21 ? 'x' : 21) + (x.everyX || +x.every !== 21 ? number('every', x.every, 120, 'يومًا') : '') + lbl('عدد الجلسات') + chips('total', [[3, '3'], [6, '6'], [8, '8'], ['x', 'عدد آخر']], x.totalX || [3, 6, 8].indexOf(+x.total) === -1 ? 'x' : +x.total) + (x.totalX || [3, 6, 8].indexOf(+x.total) === -1 ? number('total', x.total, 24, 'جلسة') : '') +
      (items.length ? '<h3 style="margin-top:16px">المواعيد</h3><div data-ddc-laser-list>' + items.concat(rest).map(function (y) { return '<div class="ddc-l"><i>' + y.seq + '</i><span>' + full(y.date) + (y.missed_on ? '<small>لم يحضر المريض في ' + txt(y.missed_on) + (y.needs_call ? '، ويتصل به الاستقبال' : y.moves ? '، فنُقلت أسبوعًا' : '') + '</small>' : '') + '</span>' + (STATE[y.state] || '') + '</div>'; }).join('') + '</div>' : '') +
      how('بعد كل جلسة تُقترح الجلسة التالية بعد المدة التي اخترتها. إذا لم يحضر المريض، تُنقل الجلسة أسبوعًا، مرتين على الأكثر، ثم يتصل به الاستقبال. كل موعد يحتاج إلى تأكيد من الاستقبال مع المريض.') +
      '<div class="ddc-act"><button type="button" class="calm-btn primary" data-ddc-save>حفظ الخطة</button>' + (p && p.status === 'active' ? '<button type="button" class="calm-btn quiet" data-ddc-stop="' + esc(p.id) + '">إيقاف الخطة</button>' : '') + '</div></div>';
  }
  function planBox(st) {
    var h = st.sh.querySelector('[data-dd-care-plan]'), g = st.c.group; if (!h) return; if (!g) { h.innerHTML = ''; return; }
    var plans = shown(st, [g]), i = st.drafts.findIndex(function (x) { return x.kind === g; }), live = plans.filter(function (p) { return p.status === 'active'; });
    if (g === 'laser') {
      var p = live[live.length - 1] || plans[plans.length - 1] || null;
      if (i === -1) { st.drafts.push(draft(st, 'laser', p ? { every: p.every || 21, total: p.open_end ? 6 : p.total } : {})); i = st.drafts.length - 1; }
      h.innerHTML = laserHtml(st, st.drafts[i], i, p);
    } else {
      if (i === -1 && !live.length) { st.drafts.push(draft(st, 'physio')); i = st.drafts.length - 1; }
      h.innerHTML = plans.map(function (p) { return physioPlan(st, p); }).join('') + (i !== -1 ? physioForm(st, st.drafts[i], i) : '');
    }
    bind(st, h); function on(k, f) { h.querySelectorAll('[data-ddc-' + k + ']').forEach(function (b) { b.onclick = function () { f(plans.filter(function (p) { return p.id === b.getAttribute('data-ddc-' + k); })[0], b); }; }); }
    function form(p, o) { st.drafts = st.drafts.filter(function (x) { return x.kind !== 'physio'; }); var days = p.days && p.days.length ? p.days.slice() : [6, 1, 3], from = o.repeat_of && p.to > st.c.today ? p.to : st.c.today, m = p.weeks ? Math.round(p.weeks / 4.345) : 3; m = m < 1 ? 1 : m; st.drafts.push(draft(st, 'physio', Object.assign({ days: days, per: days.length, months: m, monthsX: m !== 3 && m !== 6, start: next(from, days), touched: !!o.repeat_of }, o))); if (o.repeat_of) st.touched = true; redraw(st); var f = h.querySelector('[data-ddc-draft]'); if (f && f.scrollIntoView) f.scrollIntoView({ block: 'start', behavior: 'smooth' }); }
    on('repeat', function (p) { form(p, { repeat_of: p.id }); }); on('edit', function (p) { form(p, { edit: true }); });
    on('end', function (p, b) { b.disabled = true; st.close.push({ plan: p.id, how: 'end' }); save(st, 'لن تتكرر الخطة'); });
    on('stop', function (p, b) { if (!b.sure) { b.sure = true; b.textContent = 'تأكيد الإيقاف'; return; } b.disabled = true; st.close.push({ plan: p.id, how: 'remove' }); st.drafts = st.drafts.filter(function (x) { return x.kind !== p.kind; }); save(st, 'أُوقفت الخطة'); });
  }

  // ---------------------------------------------------------------- what the doctor asked for
  function requests(st) {
    var h = st.sh.querySelector('[data-dd-care-req]'), l = st.c.requests, i = st.drafts.findIndex(function (x) { return x.kind === 'service'; }), x = st.drafts[i]; if (!h) return;
    h.innerHTML = '<div class="calm-card ddc-card" data-ddc-req><h3>ما طلبته اليوم</h3>' + l.map(function (r) { var out = r.place === 'outside', name = (r.kind === 'lab' ? 'تحاليل: ' : r.kind === 'radiology' ? 'أشعة: ' : '') + esc(r.title) + (r.count > 1 ? ' (' + sessions(+r.count) + ')' : '');
      return '<div class="ddc-rq" data-ddc-rq="' + esc(r.id) + '"><div class="ddc-n"><span>' + name + '</span><span>' + (r.removable ? '<button type="button" class="calm-btn quiet" data-ddc-rm aria-label="حذف ' + esc(r.title) + '">حذف</button>' : '') + (r.fixed ? '<span class="calm-word ok">تابعها الاستقبال</span>' : out ? '<span class="calm-word">لا يُحجز</span>' : '<span class="calm-word wait">يحتاج متابعة</span>') + '</span></div>' +
        '<div class="ddc-chips" role="group" aria-label="مكان الخدمة"><button type="button" class="calm-btn outline" aria-pressed="' + !out + '" data-ddc-place="centre"' + (r.fixed ? ' disabled' : '') + '>في المركز</button><button type="button" class="calm-btn outline" aria-pressed="' + out + '" data-ddc-place="outside"' + (r.fixed ? ' disabled' : '') + '>خارج المركز</button></div></div>'; }).join('') +
      (x ? '<div class="ddc-sub" data-ddc-draft="' + i + '"><div class="ddc-hd"><b>جلسات أو خدمة أخرى</b><button type="button" class="calm-btn quiet" data-ddc-drop>إلغاء</button></div><label>' + lbl('الخدمة') + '<input class="calm-input" maxlength="120" placeholder="مثال: جلسات تغذية علاجية" data-ddc-title value="' + esc(x.title) + '"></label>' + lbl('العدد') + number('total', x.total, 60, 'جلسة') + '<div class="ddc-act"><button type="button" class="calm-btn outline" data-ddc-save>إضافة</button></div></div>' : '<button type="button" class="calm-go" data-ddc-add>إضافة جلسات أو خدمة أخرى</button><br>') +
      how('ما يُجرى في المركز يصل إلى الاستقبال تلقائيًا تحت «يحتاج متابعة»، ويتفق الاستقبال مع المريض على الموعد. طلبات التحاليل والأشعة تظهر هنا بعد حفظها.') + '</div>';
    bind(st, h); var add = h.querySelector('[data-ddc-add]'); if (add) add.onclick = function () { st.drafts.push(draft(st, 'service')); redraw(st); h.querySelector('[data-ddc-title]').focus(); };
    h.querySelectorAll('[data-ddc-rq]').forEach(function (e) { var id = e.getAttribute('data-ddc-rq');
      e.querySelectorAll('[data-ddc-place]').forEach(function (b) { b.onclick = function () { if (b.getAttribute('aria-pressed') === 'true') return; b.disabled = true; send(st, { requests: [{ id: id, place: b.getAttribute('data-ddc-place') }] }).then(function () { b.disabled = false; }); }; });
      var rm = e.querySelector('[data-ddc-rm]'); if (rm) rm.onclick = function () { rm.disabled = true; send(st, { requests: [{ id: id, remove: true }] }, 'حُذف الطلب').then(function () { rm.disabled = false; }); }; });
  }

  // ---------------------------------------------------------------- adherence to the plan (never mixed with the doses of the prescription)
  var STATE = { done: ['ok', 'تم'], missed: ['wait', 'لم يتم'], declined: ['no', 'رفضه المريض'], later: ['', 'لم يحن موعده'], unconfirmed: ['', 'لم يُحدَّد موعده'], past: ['wait', 'مضى موعده دون تأكيد'], outside: ['', 'خارج المركز، بلا نتيجة'] }, KIND = { date: 'متابعة', series: 'زيارة متكررة', surgery: 'إجراء جراحي', after_surgery: 'متابعة بعد الإجراء', consult: 'استشارة', physio: 'جلسة علاج طبيعي', laser: 'جلسة ليزر أو تجميل', lab: 'تحاليل', radiology: 'أشعة' };
  // a day that passed with nobody confirming it is not in the percentage, so it is said beside it (Dr. Dina 2026-12-25)
  function pastText(a) {
    var n = +a.past || 0, s = n === +a.past_sessions, end = ' دون تأكيد'; if (!n) return '';
    return n === 1 ? (s ? 'جلسة واحدة مضى موعدها' : 'بند واحد مضى موعده') + end : n === 2 ? (s ? 'جلستان' : 'بندان') + ' مضى موعدهما' + end : (s ? sessions(n) : num(n, '', '', 'بنود', 'بندًا')) + ' مضى موعدها' + end;
  }
  function adherence(st) {
    var h = st.sh.querySelector('[data-dd-care-adh]'), a = st.c.adherence; if (!h) return; if (!a || !a.all) { h.innerHTML = ''; return; }
    function kv(t, n, q) { return '<div class="ddc-kv' + (q ? ' q' : '') + '"><span>' + t + '</span><b>' + n + '</b></div>'; }
    var G = [['sessions', 'الجلسات'], ['tests', 'التحاليل والأشعة'], ['visits', 'زيارات المتابعة']], warn = pastText(a), left = { later: a.later, undated: a.unconfirmed - (+a.past || 0), outside: a.outside }, out = [['later', 'لم يحن موعدها بعد'], ['undated', 'لم يُحدَّد موعدها بعد'], ['outside', 'خارج المركز، ولا نتيجة مسجلة']].filter(function (x) { return left[x[0]] > 0; });
    warn = warn && ' <span class="calm-word wait" data-ddc-past>' + warn + '</span>';
    h.innerHTML = '<section class="calm-card calm-hero" data-ddc-adh><small>الالتزام بخطة العلاج</small>' + (a.due ? '<b>' + Math.round(a.done / a.due * 100) + '%</b>' + warn + '<p>تم ' + a.done + ' من ' + num(a.due, 'بند واحد', 'بندين', 'بنود', 'بندًا') + ' حان ' + (a.due >= 3 && a.due <= 10 ? 'موعدها' : a.due === 2 ? 'موعدهما' : 'موعده') + '</p>' + G.filter(function (x) { return a.groups[x[0]][1]; }).map(function (x) { var y = a.groups[x[0]]; return kv(x[1], y[0] + ' من ' + y[1]); }).join('') + (a.declined ? '<div class="dd-note">منها ما رفضه المريض: ' + a.declined + '.</div>' : '')
        : (warn ? '<h3>لا توجد نسبة بعد</h3>' + warn + '<p>لم يحن موعد أي بند مؤكد بعد.</p>' : '<h3>لا يزال الوقت مبكرًا</h3><p>لم يحن موعد أي بند بعد.</p>')) +
      (out.length ? out.map(function (x) { return kv(x[1], left[x[0]], true); }).join('') + '<div class="dd-note">هذه البنود لا تخفض النسبة.</div>' : '') +
      how('النسبة = ما تم ÷ ما حان موعده من الجلسات والتحاليل والأشعة وزيارات المتابعة التي طلبتها. ما رفضه المريض أو فاته بعد تأكيده يُحسب «حان ولم يتم». ما مضى موعده دون أن يؤكده الاستقبال لا يدخل في النسبة، ويظهر عدده بجوارها. أدوية المنزل لا تدخل في هذه النسبة.') +
      '<details class="ddc-how ddc-items"><summary>عرض البنود</summary><div>' + a.items.map(function (x) { var past = x.state === 'unconfirmed' && ['lab', 'radiology', 'service'].indexOf(x.kind) === -1, s = STATE[past ? 'past' : x.state] || ['', '']; return '<div class="ddc-kv"><span>' + esc(x.kind === 'service' ? x.title : KIND[x.kind] + (x.title ? ': ' + x.title : '')) + (x.seq > 0 && ['series', 'physio', 'laser', 'service'].indexOf(x.kind) !== -1 ? ' ' + x.seq : '') + (x.state === 'outside' || (x.state === 'unconfirmed' && !past) ? '' : '<small>' + year(x.day) + '</small>') + '</span><span class="calm-word ' + s[0] + '">' + s[1] + '</span></div>'; }).join('') + '</div></details></section>';
  }

  // ---------------------------------------------------------------- saving
  function redraw(st) { if (!st.sh.isConnected) return; planBox(st); requests(st); if (w.SSMPDDoctorFollowUps) w.SSMPDDoctorFollowUps.redraw(st.id); }
  function payload(st) {
    var l = st.drafts.filter(function (x) { return x.touched || x.kind === 'series' || x.kind === 'surgery'; });
    return { ok: l.length || st.close.length || st.off !== st.wasOff, bad: l.map(function (x) { return wrong(st, x); }).filter(Boolean)[0], plans: l, care: Object.assign({ plans: l.map(wire), close: st.close.slice() }, st.off !== st.wasOff ? { no_follow_up: st.off } : {}) };
  }
  function load(st, c, keep) { st.c = c; st.off = st.wasOff = !!(c.auto && c.auto.off); if (!keep) { st.drafts = []; st.close = []; st.touched = false; } }
  function took(st, sent, c) {   // what was sent is saved; anything changed meanwhile is still to be saved
    st.drafts = st.drafts.filter(function (x) { return sent.indexOf(x) === -1 && x.touched; }); st.close = []; load(st, c, true); st.touched = st.drafts.length > 0; adherence(st); redraw(st);
  }
  function send(st, care, msg) {   // a small change of its own: the drafts on the screen stay as they are
    return st.rpc('care', { appointment_id: st.id, care: care, _own: true }).then(function (r) { if (!st.sh.isConnected) return; var off = st.off, was = st.wasOff; load(st, r.care, true); if (off !== was) st.off = off; adherence(st); redraw(st); if (msg) toast(msg); }).catch(function (e) { toast((e && e.message) || 'تعذّر الحفظ. أعد المحاولة.', 'error'); });
  }
  function save(st, msg) {
    var p = payload(st); if (p.bad) { toast(p.bad, 'error'); st.close = []; return Promise.resolve(); }
    return st.rpc('care', { appointment_id: st.id, care: p.care, _own: true }).then(function (r) { took(st, p.plans, r.care); toast(msg); }).catch(function (e) { st.close = []; toast((e && e.message) || 'تعذّر الحفظ. أعد المحاولة.', 'error'); redraw(st); });
  }
  w.SSMPDDoctorCare = {
    attach: function (sh, id, c, rpc) { css(); var st = open[id] = { sh: sh, id: id, rpc: rpc }; load(st, c); adherence(st); redraw(st); },
    inBox: inBox,
    dirty: function (id) { var st = open[id]; return !!(st && st.sh.isConnected && st.touched && payload(st).ok); },
    problem: function (id) { var st = open[id]; return st && st.sh.isConnected && st.touched ? payload(st).bad || '' : ''; },
    sync: function (id) { var st = open[id]; if (st && st.sh.isConnected) return send(st, {}); },   // after a lab / radiology request was saved in the patient's file
    // the sheet's own saves carry what was changed
    extend: function (action, p) {
      if (p && p._own) { p = Object.assign({}, p); delete p._own; return p; }
      var st = p && open[p.appointment_id]; if ((action !== 'note_save' && action !== 'done') || !st || !st.sh.isConnected || !st.touched) return p;
      var x = payload(st); if (!x.ok) return p; if (x.bad) throw new Error(x.bad); st.sent = x.plans; return Object.assign({}, p, { care: x.care });
    },
    saved: function (p, r) { var st = p && p.care && open[p.appointment_id]; if (st && st.sent && r && r.care) { var s = st.sent; st.sent = null; took(st, s, r.care); } }
  };
})(window, document);
