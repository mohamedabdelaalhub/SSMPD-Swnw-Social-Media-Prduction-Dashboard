// «التزام المريض بالروشتة» (owner 2026-12-22, mockup version 2): what the patient recorded in the portal, for the doctor. Loaded when needed.
//   SSMPDRxAdherence.box(el, patient)   the short box in «عيادتي اليوم»: his own latest prescription, its medicines and one percentage
//   SSMPDRxAdherence.open(patient, { rx, row, onSaved })   the full screen, day by day, from the patient file or the box (row = also list what was written)
// Three different things, never mixed: taken, recorded by the patient as not taken, not recorded. Only doses whose time has come are counted (the server does it).
(function (w) {
  'use strict';
  var d = w.document, T = { taken: ['g', 'أُخذت'], missed: ['r', 'لم تؤخذ'] };
  var HOW = 'النسبة = الجرعات التي أُخذت ÷ الجرعات التي حان وقتها في الروشتة كلها. «لم تُسجَّل» تعني أن المريض لم يسجّل شيئًا، ولا تثبت أنه لم يأخذ الجرعة، لكنها تخفض النسبة. التمارين لا تدخل في النسبة، وتُحسب حتى أمس. يمكن للمريض أن يسجّل جرعة فاتت حتى نهاية اليوم التالي، فقد تتغير أعداد أمس واليوم.';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function dmy(v) { var p = String(v || '').slice(0, 10).split('-'); return p.length === 3 ? p[2] + '/' + p[1] + '/' + p[0] : ''; }
  function clock(t) { var h = +t.slice(0, 2); return (h % 12 || 12) + ':' + t.slice(3, 5) + ' ' + (h >= 12 ? 'مساءً' : 'صباحًا'); }
  function weekday(v) { return ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'][new Date(v + 'T00:00:00Z').getUTCDay()]; }
  function doses(n) { var r = n % 100; return n === 1 ? 'جرعة واحدة حان وقتها' : n === 2 ? 'جرعتان حان وقتهما' : (r >= 3 && r <= 10 ? n + ' جرعات' : n + ' جرعة') + ' حان وقتها'; }
  function how() { return '<details class="rxf-how"><summary>كيف؟</summary><div class="rxf-note">' + HOW + '</div></details>'; }
  function noServer(e) { return !!e && (e.code === 'PGRST202' || e.code === '42883' || /rx_adherence/.test(e.message || '') && /find|exist/.test(e.message)); }
  function name(a) { return a.src === 'visit' ? 'أدوية زيارة ' + dmy(a.date) : 'روشتة ' + dmy(a.date); }
  function three(x) {
    return '<div class="rxa-three"><div class="g"><b>' + x.taken + '</b>أُخذت</div><div class="r"><b>' + x.missed + '</b>سجّل المريض أنها لم تؤخذ</div><div class="u"><b>' + x.unrecorded + '</b>لم تُسجَّل</div></div>';
  }
  function blocked(a, lead) {   // why nothing can be recorded, so an empty record is not read as «did not take it»
    return !a.portal_active ? '<div class="rxf-wn">' + (lead || '') + 'المريض ليس له حساب مفعَّل في البوابة<small>لا يمكنه تسجيل الجرعات، فاسأله عنها في الزيارة.</small></div>' :
      !a.visible ? '<div class="rxf-wn">' + (lead || '') + (a.src === 'visit' ? 'هذه الزيارة' : 'هذه الروشتة') + ' مخفية عن المريض في البوابة<small>لا يمكنه تسجيل الجرعات، فاسأله عنها في الزيارة.</small></div>' : '';
  }
  function counts(a) {
    var recorded = a.drugs.taken + a.drugs.missed + a.exercises.done, b = blocked(a);
    if (b && !recorded) return b;
    return b + (a.drugs.due ? three(a.drugs) : a.total ? '<p>لم يحن موعد أي جرعة بعد.</p>' : '') +
      (a.exercises.due ? '<p>التمارين: تم ' + a.exercises.done + ' من ' + a.exercises.due + '.</p>' : '');
  }
  function days(a) {
    var by = {}, order = [];
    a.doses.forEach(function (x) { if (!by[x.day]) { by[x.day] = []; order.push(x.day); } by[x.day].push(x); });
    return order.map(function (day, i) {
      var un = by[day].filter(function (x) { return !x.status; }).length;
      return '<details class="rxa-day"' + (i < 2 ? ' open' : '') + '><summary>' + weekday(day) + ' ' + dmy(day).slice(0, 5) + '<small>' + (un ? un + ' لم تُسجَّل' : '') + '</small></summary>' + by[day].map(function (x) {
        var ex = x.kind === 'exercise', t = ex ? (x.status === 'taken' ? ['g', 'تم'] : x.status ? ['r', 'لم يتم'] : ['u', 'لم يُسجَّل']) : T[x.status] || ['u', 'لم تُسجَّل'];
        return '<div><span>' + (ex ? 'تمرين' : clock(x.time)) + '</span><bdi>' + esc(x.name) + (ex && x.of > 1 ? ' (' + x.occ + ')' : '') + '</bdi><span class="rxa-pill ' + t[0] + '">' + t[1] + '</span></div>';
      }).join('') + '</details>';
    }).join('');
  }

  // ------------------------------------------------------------------ what was written (owner 2026-12-23: «الأدوية اللي كتبها ونسبة التزام المريض بالوصفة»)
  // the same words as the prescription form (patient-rx-form.js); tests/rx-followup-box-ui.cjs compares the two
  var FREQ = { d1: 'مرة يوميًا', d2: 'مرتان يوميًا', d3: '3 مرات يوميًا', h12: 'كل 12 ساعة', h8: 'كل 8 ساعات', h6: 'كل 6 ساعات', prn: 'عند اللزوم' };
  function daysWord(n) { return n === 1 ? 'لمدة يوم واحد' : n === 2 ? 'لمدة يومين' : n <= 10 ? 'لمدة ' + n + ' أيام' : 'لمدة ' + n + ' يومًا'; }
  function use(l) { return [l.dose, l.how, FREQ[l.freq], +l.days > 0 && daysWord(+l.days), l.note].filter(Boolean).join('، '); }
  function item(name, sub, off) { return '<li' + (off ? ' class="off"' : '') + '><div><b><bdi>' + esc(name) + '</bdi></b>' + (sub ? '<small>' + esc(sub) + '</small>' : '') + '</div>' + (off ? '<i>' + off + '</i>' : '') + '</li>'; }
  function meds(rx) {   // an old free-text prescription is shown as it was written
    var l = rx.lines || [], free = l.length || rx.rx_free_text != null ? rx.rx_free_text : rx.rx_text;
    return (l.length ? '<ul class="rxa-meds">' + l.map(function (x) { return item(x.name, use(x), x.stopped ? 'أُوقف' + (x.stopped_at ? ' ' + dmy(x.stopped_at) : '') : ''); }).join('') + '</ul>' : '') + (free ? '<div class="rxa-txt" dir="auto">' + esc(free) + '</div>' : '');
  }
  function doctor(n) { n = String(n || '').trim(); return !n ? '' : /^(د\s*[.\/]|دكتور|أ\s*\.\s*د)/.test(n) ? n : 'د. ' + n; }
  function percent(a) { return Math.round(a.drugs.taken / a.drugs.due * 100) + '%'; }
  function score(a) {   // the percentage, or why there is none
    if (!a.id) return '<p class="rxa-mut">لا توجد في هذه الروشتة جرعات تُتابَع.</p>';
    var x = a.drugs, b = blocked(a, 'لا توجد نسبة التزام: '), chips = x.taken + x.missed > 0 || !b;
    return (b || (x.due ? '<div class="rxa-pct"><b>' + percent(a) + '</b><span>نسبة الالتزام ' + (a.src === 'visit' ? 'بأدوية الزيارة' : 'بالروشتة') + '</span><small>أُخذت ' + x.taken + ' من ' + x.due + ' جرعة حان وقتها</small></div>' : a.total ? '<p>لم يحن موعد أي جرعة بعد.</p>' : '')) +
      (x.due && chips ? '<div class="rxa-chips"><span class="g">أُخذت ' + x.taken + '</span><span class="r">سجّل أنها لم تؤخذ ' + x.missed + '</span><span class="u">لم تُسجَّل ' + x.unrecorded + '</span></div>' : '') +
      (a.exercises.due && (a.exercises.done || !b) ? '<p>التمارين: تم ' + a.exercises.done + ' من ' + a.exercises.due + '.</p>' : '');
  }
  function newer(x, y) { var a = String(x.report_date).slice(0, 10), b = String(y.report_date).slice(0, 10); return a === b ? String(x.created_at || '') > String(y.created_at || '') : a > b; }
  function isDue(a) { return !!(a && a.id && (a.drugs.due || a.exercises.due)); }

  // His own latest prescription first; with none of his own, the server's choice (another doctor's prescription, or an old visit's medicines). View only.
  function pick(patient) {
    var me = (w.SSMPDAuth && w.SSMPDAuth.currentAdmin || {}).id;
    return w.SSMPDDb.listPrescriptions(patient.id).then(function (all) {
      all = (all || []).slice().sort(function (x, y) { return newer(x, y) ? -1 : 1; });
      var own = all.filter(function (x) { return me && x.created_by === me; }), last = own[0];
      if (!last) return w.SSMPDDb.rxAdherence(patient.id).then(function (a) { return a && a.id ? { a: a, rx: a.src === 'rx' ? all.filter(function (x) { return x.id === a.id; })[0] : null } : null; });
      var other = all.filter(function (x) { return x.created_by !== me && newer(x, last); })[0];
      return w.SSMPDDb.rxAdherence(patient.id, last.id).then(function (a) {
        // written today for the coming days: nothing in it is due yet, so the one before it is what he asks about
        if (isDue(a) || !own[1]) return { a: a || {}, rx: last, own: true, other: other };
        return w.SSMPDDb.rxAdherence(patient.id, own[1].id).then(function (b) { return isDue(b) ? { a: b, rx: own[1], own: true, other: other, later: last } : { a: a || {}, rx: last, own: true, other: other }; });
      });
    });
  }

  function box(el, patient) {
    function html(v) {
      var a = v.a, rx = v.rx, visit = a.src === 'visit', names = [];
      if (visit) a.doses.forEach(function (x) { if (names.indexOf(x.name) === -1) names.push(x.name); });
      var by = doctor(v.own ? '' : a.doctor), o = v.other, od = o && doctor(o.doctor_name);
      return (o ? '<div class="rxa-newer"><div><b>توجد روشتة أحدث' + (o.created_by && od && od !== doctor(rx.doctor_name) ? ' لطبيب آخر' : '') + '</b>' + esc([od, dmy(o.report_date)].filter(Boolean).join('، ')) + '</div><button type="button" class="rxf-b" data-rxa-other>فتحها</button></div>' : '') +
        '<div class="rxa-top"><h3>' + (visit ? 'أدوية زيارة سابقة' : v.later ? 'روشتتك السابقة' : v.own ? 'آخر روشتة كتبتَها' : 'آخر روشتة') + '</h3><small>' + dmy(rx ? rx.report_date : a.date) + '</small></div>' +
        (by ? '<p class="rxa-mut">' + (visit ? 'طبيب الزيارة: ' : 'الطبيب: ') + esc(by) + '</p>' : '') +
        (v.later ? '<p class="rxa-mut">لك روشتة أحدث بتاريخ ' + dmy(v.later.report_date) + '، وليست فيها جرعات حان وقتها.</p>' : '') +
        score(a) + (rx ? meds(rx) : names.length ? '<ul class="rxa-meds">' + names.map(function (n) { return item(n); }).join('') + '</ul>' : visit ? '<p class="rxa-mut">أسماء الأدوية تظهر هنا لجرعات آخر 30 يومًا فقط.</p>' : '') +
        (a.id ? '<div class="rxa-foot">' + (a.doses.length ? '<button type="button" class="rxf-b" data-rxa-days>عرض الأيام</button>' : '') + how() + '</div>' : '');
    }
    function load() {
      return pick(patient).then(function (v) {
        if (!el.isConnected) return;
        if (!v) { el.hidden = true; el.innerHTML = ''; return; }
        el.hidden = false; el.classList.add('rxa'); el.innerHTML = html(v);
        var a = v.a, b = el.querySelector('[data-rxa-days]'), o = el.querySelector('[data-rxa-other]');
        if (b) b.onclick = function () { open(patient, { rx: a.src === 'rx' ? a.id : null, visit: a.src === 'visit' ? a.id : null, onSaved: load }); };
        if (o) o.onclick = function () { open(patient, { rx: v.other.id, row: v.other, onSaved: load }); };
      }).catch(function (e) {
        if (!el.isConnected) return;
        if (noServer(e)) { el.hidden = true; el.innerHTML = ''; return; }
        el.hidden = false; el.classList.add('rxa'); el.innerHTML = '<h3>الالتزام بآخر روشتة</h3><p role="alert">تعذّر تحميل الالتزام.</p><button type="button" class="rxf-b" data-rxa-again>إعادة المحاولة</button>';
        el.querySelector('[data-rxa-again]').onclick = load;
      });
    }
    return load();
  }

  function open(patient, o) {
    var b = d.createElement('div'); b.className = 'modal-backdrop rxf-back';
    b.innerHTML = '<div class="rxf rxa" role="dialog" aria-modal="true" aria-label="التزام المريض بالروشتة"><div class="rxf-hd"><h3>التزام المريض بالروشتة</h3><button type="button" data-rxa-x aria-label="إغلاق">✕</button></div><div class="rxf-body"></div></div>';
    d.body.appendChild(b);
    var body = b.querySelector('.rxf-body');
    function close() { d.removeEventListener('keydown', key, true); b.remove(); }
    function key(e) { var m = d.querySelectorAll('.modal-backdrop'); if (e.key === 'Escape' && m[m.length - 1] === b) { e.preventDefault(); e.stopPropagation(); close(); } }
    d.addEventListener('keydown', key, true); b.querySelector('[data-rxa-x]').onclick = close; b.addEventListener('click', function (e) { if (e.target === b) close(); });
    function load() {
      body.innerHTML = '<p>جارٍ التحميل…</p>';
      return w.SSMPDDb.rxAdherence(patient.id, o.rx, o.visit).then(function (a) {
        if (!b.isConnected) return;
        if (!a || !a.id) { body.innerHTML = (o.row ? '<p class="rxa-mut">روشتة ' + dmy(o.row.report_date) + (o.row.doctor_name ? '، ' + esc(doctor(o.row.doctor_name)) : '') + '</p>' + meds(o.row) : '') + '<p>لا توجد في هذه الروشتة جرعات تُتابَع.</p>'; return; }
        body.innerHTML = '<p class="rxa-mut">' + name(a) + (a.doctor ? '، ' + esc(a.doctor) : '') + '.' + (a.drugs.due ? ' حتى الآن: ' + doses(a.drugs.due) + ' من ' + a.total + (blocked(a) ? '.' : '، ونسبة الالتزام ' + percent(a) + '.') : '') + '</p>' + (o.row ? meds(o.row) : '') +
          counts(a) + (a.nutrition ? '<p>الوجبات: في «خطة التغذية» في ملف المريض.</p>' : '') + (a.doses.length ? '<h4>باليوم</h4>' + (a.older ? '<p class="rxa-mut">آخر 30 يومًا. الأعداد في الأعلى للمدة كلها.</p>' : '') + days(a) : '') + how() +
          (a.can_edit ? '<button type="button" class="rxf-b" data-rxa-edit>تعديل الروشتة أو إيقاف دواء</button>' : '');
        var ed = body.querySelector('[data-rxa-edit]'); if (ed) ed.onclick = function () { edit(a.id, ed); };
      }).catch(function (e) {
        if (!b.isConnected) return;
        body.innerHTML = '<p role="alert">' + (e && e.code === '42501' ? esc(e.message) : noServer(e) ? 'الالتزام غير متاح الآن.' : 'تعذّر تحميل الالتزام.') + '</p><button type="button" class="rxf-b" data-rxa-again>إعادة المحاولة</button>';
        body.querySelector('[data-rxa-again]').onclick = load;
      });
    }
    function edit(id, btn) {
      btn.disabled = true;
      w.SSMPDDb.listPrescriptions(patient.id).then(function (all) {
        var rx = (all || []).filter(function (x) { return x.id === id; })[0]; if (!rx) throw new Error('الروشتة غير موجودة');
        w.SSMPDRenderPatients.clinicalForms.prescription(patient, rx, function () { if (b.isConnected) load(); if (o.onSaved) o.onSaved(); });
      }).catch(function (e) { if (w.SSMPDToast) w.SSMPDToast.show(e && e.message || 'تعذّر فتح الروشتة', 'error'); }).then(function () { btn.disabled = false; });
    }
    return load();
  }
  w.SSMPDRxAdherence = { box: box, open: open, use: use };
})(window);
