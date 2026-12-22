// «التزام المريض بالروشتة» (owner 2026-12-22, mockup version 2): what the patient recorded in the portal, for the doctor. Loaded when needed.
//   SSMPDRxAdherence.box(el, patient)   the short box in «عيادتي اليوم» (stays hidden when nothing is followed)
//   SSMPDRxAdherence.open(patient, { rx, onSaved })   the full screen, day by day, from the patient file or the box
// Three different things, never mixed: taken, recorded by the patient as not taken, not recorded. Only doses whose time has come are counted (the server does it).
(function (w) {
  'use strict';
  var d = w.document, T = { taken: ['g', 'أُخذت'], missed: ['r', 'لم تؤخذ'] };
  var HOW = '«لم تُسجَّل» تعني أن المريض لم يسجّل شيئًا، ولا تثبت أنه لم يأخذ الجرعة. الأعداد للجرعات التي حان وقتها فقط، والتمارين حتى أمس. يمكن للمريض أن يسجّل جرعة فاتت حتى نهاية اليوم التالي، فقد تتغير أعداد أمس واليوم.';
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
  function blocked(a) {   // why nothing can be recorded, so an empty record is not read as «did not take it»
    return !a.portal_active ? '<div class="rxf-wn">المريض ليس له حساب مفعَّل في البوابة<small>لا يمكنه تسجيل الجرعات، فاسأله عنها في الزيارة.</small></div>' :
      !a.visible ? '<div class="rxf-wn">' + (a.src === 'visit' ? 'هذه الزيارة' : 'هذه الروشتة') + ' مخفية عن المريض في البوابة<small>لا يمكنه تسجيل الجرعات، فاسأله عنها في الزيارة.</small></div>' : '';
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

  function box(el, patient) {
    function load() {
      return w.SSMPDDb.rxAdherence(patient.id).then(function (a) {
        if (!el.isConnected) return;
        if (!a || !a.id) { el.hidden = true; el.innerHTML = ''; return; }
        el.hidden = false; el.classList.add('rxa');
        el.innerHTML = '<h3>الالتزام بآخر ' + name(a) + '</h3>' + counts(a) + (a.doses.length ? '<button type="button" class="rxf-b" data-rxa-days>عرض الأيام</button>' : '') + how();
        var b = el.querySelector('[data-rxa-days]'); if (b) b.onclick = function () { open(patient, { rx: a.src === 'rx' ? a.id : null, visit: a.src === 'visit' ? a.id : null, onSaved: load }); };
      }).catch(function (e) {
        if (!el.isConnected || noServer(e)) return;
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
        if (!a || !a.id) { body.innerHTML = '<p>لا توجد في هذه الروشتة جرعات تُتابَع.</p>'; return; }
        body.innerHTML = '<p class="rxa-mut">' + name(a) + (a.doctor ? '، ' + esc(a.doctor) : '') + '.' + (a.drugs.due ? ' حتى الآن: ' + doses(a.drugs.due) + ' من ' + a.total + '، ونسبة الالتزام ' + Math.round(a.drugs.taken / a.drugs.due * 100) + '%.' : '') + '</p>' +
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
  w.SSMPDRxAdherence = { box: box, open: open };
})(window);
