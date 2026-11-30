/* SSMPD — «الدرجة العلمية للأطباء» (owner 2026-11-29: «خانة الدرجة العلمية لكل طبيب … وتظهر وقت الحجز، بنفس تقسيم النقابة»).
   open(workspace): one row per active reception doctor with the syndicate grade, saved per row (RPC clinic_reception_set_doctor_grade);
   read-only for roles that cannot set it. decorate(form, workspace): in «حجز موعد» / «تعديل الحجز», shows the chosen doctor's grade
   under the doctor field. Server: supabase/migrations/20261129210000_doctor_academic_grade.sql. */
(function (w) {
  'use strict';
  var GRADES = [['consultant', 'أستاذ / استشاري'], ['assistant_professor', 'أستاذ مساعد'], ['specialist', 'مدرس / أخصائي']];
  var LABEL = {}; GRADES.forEach(function (g) { LABEL[g[0]] = g[1]; });
  // Owner + Dr. Dina 2026-11-30: the picker offers only استشاري / أخصائي. «أستاذ مساعد» is hidden from the choice (not deleted): a doctor
  // who already has it keeps it, it still shows everywhere, and its own row lists it (marked) so a re-save never drops it silently.
  var HIDDEN = { assistant_professor: true };
  function options(cur) {
    return GRADES.filter(function (g) { return !HIDDEN[g[0]] || g[0] === cur; }).map(function (g) {
      return '<option value="' + g[0] + '"' + (cur === g[0] ? ' selected' : '') + '>' + g[1] + (HIDDEN[g[0]] ? ' (قديمة — مش في الاختيار)' : '') + '</option>';
    }).join('');
  }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw r.error; return r && r.data; });
  }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k); }
  var cache = {};
  function load(ws, fresh) {
    if (!fresh && cache[ws] && Date.now() - cache[ws].at < 60000) return Promise.resolve(cache[ws].data);
    return rpc('clinic_reception_doctor_grades', { p_workspace: ws }).then(function (d) { cache[ws] = { at: Date.now(), data: d || { doctors: [] } }; return cache[ws].data; });
  }

  function open(ws) {
    var bd = document.createElement('div'); bd.className = 'modal-backdrop'; bd.setAttribute('data-doctor-grades', '');
    bd.innerHTML = '<div class="modal" style="max-width:760px;"><div class="modal-head"><h3>الدرجة العلمية للأطباء</h3><button type="button" class="modal-close" aria-label="قفل">×</button></div><div data-body>جاري التحميل…</div></div>';
    document.body.appendChild(bd);
    function close() { bd.remove(); }
    bd.querySelector('.modal-close').onclick = close;
    bd.onclick = function (e) { if (e.target === bd) close(); };
    bd.addEventListener('keydown', function (e) { if (e.key === 'Escape') close(); });
    var body = bd.querySelector('[data-body]');
    function render(d) {
      var can = !!d.can_edit, list = d.doctors || [];
      var missing = list.filter(function (x) { return !x.grade; }).length;
      body.innerHTML = '<p style="margin-top:0">بنفس تقسيم نقابة الأطباء. الدرجة بتظهر للاستقبال جنب اسم الطبيب وقت الحجز، وهتتستخدم في أسعار كشف النقابة.</p>' +
        (missing ? '<p class="status-pill revision" style="display:inline-block" data-dg-missing>فيه ' + missing + ' طبيب من غير درجة</p>' : '') +
        '<div class="field" style="margin:8px 0"><label>بحث</label><input data-dg-q placeholder="اكتب اسم الطبيب أو القسم"></div>' +
        '<div style="overflow:auto"><table><thead><tr><th>الطبيب</th><th>القسم</th><th>الدرجة العلمية</th>' + (can ? '<th></th>' : '') + '</tr></thead><tbody>' +
        list.map(function (x) {
          return '<tr data-dg-row="' + esc(x.provider_id) + '" data-dg-text="' + esc((x.name || '') + ' ' + (x.department || '')) + '"><td>' + esc(x.name) + '</td><td>' + esc(x.department || '') + '</td><td>' +
            (can ? '<select data-dg-grade aria-label="الدرجة العلمية"><option value="">— مش متسجّلة —</option>' + options(x.grade) + '</select>'
                 : esc(LABEL[x.grade] || '— مش متسجّلة —')) +
            '</td>' + (can ? '<td><button type="button" class="btn sm" data-dg-save>حفظ</button></td>' : '') + '</tr>';
        }).join('') + '</tbody></table></div>';
      var q = body.querySelector('[data-dg-q]');
      q.oninput = function () {
        var t = q.value.trim(); body.querySelectorAll('[data-dg-row]').forEach(function (tr) { tr.hidden = !!t && tr.getAttribute('data-dg-text').indexOf(t) < 0; });
      };
      body.querySelectorAll('[data-dg-save]').forEach(function (b) {
        b.onclick = function () {
          var tr = b.closest('[data-dg-row]'), id = tr.getAttribute('data-dg-row'), g = tr.querySelector('[data-dg-grade]').value;
          b.disabled = true;
          rpc('clinic_reception_set_doctor_grade', { p_workspace: ws, p_provider: id, p_grade: g || null })
            .then(function () { toast(g ? 'اتسجّلت الدرجة: ' + LABEL[g] : 'اتشالت الدرجة'); return load(ws, true); })
            .then(render)
            .catch(function (e) { b.disabled = false; toast('خطأ: ' + e.message, 'error'); });
        };
      });
    }
    load(ws, true).then(render).catch(function (e) { body.innerHTML = '<p>' + esc(e.message) + '</p>'; });
    return bd;
  }

  function decorate(form, ws) {
    var sel = form && form.elements && form.elements.provider_id; if (!sel || !ws || form.querySelector('[data-dg-hint]')) return;
    var hint = document.createElement('small'); hint.setAttribute('data-dg-hint', ''); hint.className = 'rbd-note'; hint.hidden = true;
    (sel.closest('label') || sel).after(hint);
    var grades = {};
    function show() {
      var g = grades[sel.value];
      if (!sel.value) { hint.hidden = true; return; }
      hint.hidden = false; hint.textContent = g ? 'الدرجة العلمية: ' + LABEL[g] : 'الدرجة العلمية: مش متسجّلة';
    }
    load(ws).then(function (d) { (d.doctors || []).forEach(function (x) { if (x.grade) grades[x.provider_id] = x.grade; }); show(); }).catch(function () {});
    sel.addEventListener('change', show);
    new MutationObserver(show).observe(sel, { childList: true });
  }

  w.SSMPDDoctorGrades = { open: open, decorate: decorate, GRADES: GRADES, HIDDEN: HIDDEN };
})(window);
