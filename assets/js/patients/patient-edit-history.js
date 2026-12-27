/* «سجل التعديلات» of a patient file (owner 2026-12-27; docs/SWNW-CALM-STYLE.md): who, when, the old value, the new value, and the reason of a removed record.
   Loaded from the file's «⋯» menu. Reads public.medical_file_history only (20261227170000) and writes nothing; the server decides who reads and which parts. */
(function (w, d) {
  'use strict';
  if (w.SSMPDPatientEditHistory) return;
  var KIND = { patient_medical_profile: 'التاريخ الصحي', patient_visits: 'زيارة', patient_visit_medications: 'دواء في زيارة', patient_medical_reports: 'تقرير طبي', patient_echo_reports: 'تقرير إيكو', patient_dental_reports: 'تقرير أسنان',
    patient_physio_reports: 'تقرير علاج طبيعي', patient_prescriptions: 'روشتة', patient_lab_requests: 'طلب تحاليل', patient_radiology_requests: 'طلب أشعة', patient_nutrition_visits: 'زيارة تغذية', patient_speech_profiles: 'تقييم تخاطب',
    patient_speech_sessions: 'جلسة تخاطب', patient_psychology_profiles: 'تقييم نفسي', patient_psychology_sessions: 'جلسة نفسية', patient_development_assessments: 'استمارة سلوك أو مهارات', patient_files: 'مستند', patient_allergy_records: 'حساسية أدوية' };
  var FIELD = { chronic_conditions: 'الأمراض المزمنة', surgeries: 'العمليات', family_history: 'أمراض العيلة', blood_pressure: 'الضغط', blood_sugar: 'السكر', weight: 'الوزن', height: 'الطول', pulse: 'النبض', oxygen_percent: 'الأكسجين', treating_doctor: 'الطبيب المعالج',
    specialty: 'التخصص', doctor_name: 'الطبيب', visit_date: 'تاريخ الزيارة', visit_time: 'وقت الزيارة', visit_number: 'رقم الزيارة', visit_reason: 'سبب الزيارة', encounter_type: 'نوع الزيارة', report_date: 'التاريخ', complaint: 'الشكوى', chief_complaint: 'الشكوى', medications: 'الأدوية', xrays: 'الأشعة', labs: 'التحاليل',
    other_recommendations: 'توصيات', follow_up_date: 'تاريخ المتابعة', follow_up_time: 'وقت المتابعة', follow_up_reschedule_reason: 'سبب التأجيل', follow_up_reschedule_note: 'ملاحظة التأجيل', follow_up_patient_message: 'رسالة المتابعة', diagnosis: 'التشخيص', diagnosis_icd_code: 'كود التشخيص',
    rx_text: 'نص الروشتة', rx_free_text: 'كلام إضافي', lines: 'سطور الروشتة', tests: 'التحاليل المطلوبة', items: 'الأشعة المطلوبة', others_text: 'طلبات تانية', body_text: 'نص التقرير', body_text_en: 'نص التقرير الإنجليزي', summary_text: 'الملخص', conclusion_text: 'النتيجة', dimensions: 'القياسات', status: 'الحالة',
    treatment_plan: 'خطة العلاج', previous_treatment: 'علاج سابق', sessions: 'الجلسات', session_number: 'رقم الجلسة', session_at: 'موعد الجلسة', session_goal: 'هدف الجلسة', session_type: 'نوع الجلسة', duration_minutes: 'المدة بالدقيقة', specialist_notes: 'ملاحظات الأخصائي', next_session_plan: 'الخطة الجاية',
    improvement_level: 'التحسن', attendance_status: 'الحضور', interventions: 'التدخلات', presenting_complaint: 'الشكوى', current_symptoms: 'الأعراض', main_issues: 'المشكلة الأساسية', treatment_goal: 'هدف العلاج', psychiatric_medications: 'أدوية نفسية', goals: 'الأهداف', training_done: 'التدريب', homework: 'واجب البيت',
    medicine_name: 'الدواء', strength: 'التركيز', dosage: 'الجرعة', frequency_hours: 'كل كام ساعة', duration_days: 'عدد الأيام', start_date: 'من يوم', start_time: 'من الساعة', instructions: 'تعليمات', file_name: 'اسم المستند', category: 'النوع', other_description: 'الوصف', issued_at: 'تاريخ الإصدار',
    review_status: 'المراجعة', reviewed_at: 'وقت المراجعة', review_notes: 'ملاحظة المراجعة', approved_at: 'وقت الاعتماد', notes: 'ملاحظات', meals: 'الوجبات', details: 'بيانات الاستمارة', assessment_date: 'تاريخ التقييم', drug: 'الدواء', state: 'الحالة', tooth_marks: 'علامات الأسنان', pain_points: 'أماكن الألم', vitals: 'القياسات' };
  var WORD = { smoking: 'التدخين', blood_pressure: 'الضغط', diabetes: 'السكر', thyroid: 'الغدة الدرقية', kidney_disease: 'أمراض الكلى', tumors: 'أورام', drug_allergies: 'حساسية من الأدوية', pending: 'في الانتظار', approved: 'معتمد', rejected: 'مرفوض', attended: 'حضر', absent: 'غاب', excused: 'اعتذر',
    lab_result: 'تحاليل', radiology: 'أشعة', prescription: 'روشتة', id_document: 'بطاقة', insurance: 'تأمين', medical_report: 'تقرير طبي', other: 'أخرى', drug: 'دواء', exercise: 'تمرين', current: 'مدخن', quit: 'بطّل', never: 'مش مدخن' };
  var OP = { add: ['اتضاف', ''], change: ['اتعدّل', ''], remove: ['اتلغى', 'wait'] };
  function say(usual, formal) { var R = w.SSMPDRoles; return R && R.say ? R.say(usual, formal) : usual; }   // one switch by account type (roles.js)
  // the words of the lists above that differ for a doctor's account
  var FORMAL = { family_history: 'أمراض العائلة', others_text: 'طلبات أخرى', rx_free_text: 'نص إضافي', next_session_plan: 'الخطة القادمة', homework: 'الواجب المنزلي', frequency_hours: 'عدد الساعات بين الجرعات', start_date: 'تاريخ البدء', start_time: 'وقت البدء', quit: 'أقلع عن التدخين', never: 'غير مدخن', add: 'أُضيف', change: 'عُدِّل', remove: 'أُلغي' };
  function two(map, k) { var u = Array.isArray(map[k]) ? map[k][0] : map[k]; return FORMAL[k] ? say(u, FORMAL[k]) : u; }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function when(v) { var t = new Date(v); return isNaN(t) ? '' : t.toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', year: 'numeric' }) + ' · ' + t.toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); }
  function word(v) { return Object.prototype.hasOwnProperty.call(WORD, v) ? two(WORD, v) : String(v); }
  function text(v) {   // any stored value as plain words
    if (v == null || v === '' || (Array.isArray(v) && !v.length)) return say('فاضي', 'فارغ');
    if (v === true) return 'نعم'; if (v === false) return 'لا';
    if (typeof v !== 'object') return /^\d{4}-\d\d-\d\dT/.test(String(v)) ? when(v) : word(v);
    if (v.too_big) return 'نص كبير (' + Math.round(v.too_big / 1024) + ' ' + say('ك.ب)، مش متخزن هنا', 'ك.ب)، غير محفوظ هنا');
    if (Array.isArray(v)) { var on = v.filter(function (x) { return !(x && typeof x === 'object' && x.has === false && !x.status); }); return on.length ? on.map(text).join('، ') : say('فاضي', 'فارغ'); }
    var head = v.name || v.disease || v.label || v.title || v.kind, rest = Object.keys(v).filter(function (k) { return ['name', 'disease', 'label', 'title', 'has', 'id', 'line_id', 'recorded_by', 'recorded_at', 'recorded_by_name'].indexOf(k) < 0 && !(k === 'kind' && head === v.kind) && v[k] != null && v[k] !== '' && typeof v[k] !== 'object'; });
    var more = rest.map(function (k) { return text(v[k]); }).join(' · ');
    return head ? word(head) + (more ? ' (' + more + ')' : '') : more || 'بيانات';
  }
  function label(k) { return FIELD[k] ? two(FIELD, k) : say('بيان تاني', 'بيان آخر'); }
  function lines(r) {
    if (r.op === 'add') return '';
    var b = r.before || {}, a = r.after || {}, keys = Object.keys(r.op === 'change' ? a : b).filter(function (k) { return r.op === 'change' || text(b[k]) !== say('فاضي', 'فارغ'); });
    if (!keys.length) return '<p>' + say('التفاصيل مش متاحة.', 'التفاصيل غير متاحة.') + '</p>';
    return '<dl class="peh-dl">' + keys.map(function (k) {
      return '<dt>' + esc(label(k)) + '</dt>' + (r.op === 'change' ? '<dd><small>' + say('كان', 'قبل') + '</small><span>' + esc(text(b[k])) + '</span></dd><dd><small>' + say('بقى', 'بعد') + '</small><span>' + esc(text(a[k])) + '</span></dd>' : '<dd><span>' + esc(text(b[k])) + '</span></dd>');
    }).join('') + '</dl>';
  }
  function row(r) {
    var op = OP[r.op] || ['', ''], detail = lines(r);
    return '<div class="calm-row peh-row" data-peh-row="' + esc(r.id) + '"><h4>' + esc(KIND[r.kind] || 'سجل') + ' <span class="calm-word ' + op[1] + '">' + two(OP, r.op) + '</span></h4>' +
      '<p>' + esc(r.by || 'النظام') + ' · <bdi>' + esc(when(r.at)) + '</bdi></p>' + (r.op === 'remove' ? '<p>السبب: ' + esc(r.reason || say('من غير سبب', 'دون سبب')) + '</p>' : '') +
      (detail ? '<div class="calm-acts"><button type="button" class="calm-btn quiet" data-peh-more aria-expanded="false">' + (r.op === 'remove' ? say('اللي كان مكتوب', 'ما كان مكتوبًا') : say('كان إيه وبقى إيه', 'قبل التعديل وبعده')) + '</button></div><div class="peh-more" hidden>' + detail + '</div>' : '') + '</div>';
  }
  function css() {
    if (d.getElementById('peh-style')) return;
    var s = d.createElement('style'); s.id = 'peh-style';
    s.textContent = '.calm-one.peh{display:contents}.peh .calm-dlg:not([open]){display:none}.peh .calm-dlg-b{padding:4px 0 18px;gap:0}.peh .peh-row{grid-template-columns:minmax(0,1fr)}.peh .peh-row>*{grid-column:1;grid-row:auto}.peh .peh-row .calm-acts{grid-column:1;grid-row:auto;margin-inline-start:-10px}' +
      '.peh .peh-dl{margin:0 0 8px;display:grid;gap:4px;padding:12px;border-radius:14px;background:var(--calm-sunk)}.peh dt{font-weight:700;margin-top:6px}.peh dt:first-child{margin-top:0}.peh dd{margin:0;display:flex;gap:8px;overflow-wrap:anywhere;white-space:pre-wrap}.peh dd span{min-width:0}.peh dd small{flex:none;width:30px;font-size:13px;color:var(--calm-mut)}' +
      '.peh .peh-note{padding:0 20px 10px;font-size:13px;color:var(--calm-mut)}.peh .peh-older{margin:12px 20px 0}';
    d.head.appendChild(s);
  }
  function open(patient) {
    css();
    var host = d.createElement('div'), prev = d.activeElement, last = null; host.className = 'calm calm-one peh';
    host.innerHTML = '<dialog class="calm-dlg" aria-labelledby="peh-t" data-peh><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-peh-back aria-label="رجوع"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg></button><h3 id="peh-t">سجل التعديلات</h3>' +
      '<button type="button" class="calm-btn quiet" data-peh-how aria-expanded="false">' + say('إزاي؟', 'كيف؟') + '</button><button type="button" class="calm-icon-btn" data-peh-x aria-label="' + say('قفل', 'إغلاق') + '"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button></div>' +
      '<div class="calm-dlg-b"><p class="peh-note" data-peh-help hidden>' + say('كل إضافة أو تعديل أو إلغاء في الملف الطبي من يوم تشغيل السجل: مين، وإمتى، وكان إيه وبقى إيه. اللي اتعمل قبل كده مش مسجل هنا. ملاحظات الدكتور في الزيارة والفحص قبل الكشف ليهم سجل لوحدهم.', 'كل إضافة أو تعديل أو إلغاء في الملف الطبي منذ بدء تشغيل السجل: من قام به، ومتى، وما ' + say('كان', 'قبل') + ' مكتوبًا قبل التعديل وبعده. ما سبق ذلك غير مسجَّل هنا. لملاحظات الطبيب في الزيارة وللفحص قبل الكشف سجل مستقل.') + '</p>' +
      '<p class="peh-note" data-peh-psy hidden></p><div data-peh-list role="status"></div></div></dialog>';
    d.body.appendChild(host);
    var dlg = host.querySelector('dialog'), list = host.querySelector('[data-peh-list]'), how = host.querySelector('[data-peh-how]'), help = host.querySelector('[data-peh-help]');
    function close() { if (dlg.open && dlg.close) dlg.close(); host.remove(); if (prev && prev.isConnected && prev.focus) prev.focus(); }
    host.querySelector('[data-peh-back]').onclick = close; host.querySelector('[data-peh-x]').onclick = close;
    dlg.addEventListener('cancel', function (e) { e.preventDefault(); close(); }); dlg.addEventListener('click', function (e) { if (e.target === dlg) close(); });
    how.onclick = function () { help.hidden = !help.hidden; how.setAttribute('aria-expanded', String(!help.hidden)); };
    list.addEventListener('click', function (e) {
      var b = e.target.closest('[data-peh-more]'); if (!b) return;
      var box = b.closest('[data-peh-row]').querySelector('.peh-more'); box.hidden = !box.hidden; b.setAttribute('aria-expanded', String(!box.hidden));
    });
    function load() {
      var old = list.querySelector('[data-peh-older]'); if (old) old.disabled = true; else list.innerHTML = '<div class="calm-empty">' + say('بيحمّل…', 'جارٍ التحميل…') + '</div>';
      return Promise.resolve().then(function () { return w.SSMPDDb.medicalFileHistory(patient.id, last); }).then(function (r) {
        if (!host.isConnected) return;
        r = r || {}; var rows = r.rows || []; var note = host.querySelector('[data-peh-psy]'), off = [[r.psychology, 'الجلسات النفسية'], [r.speech, 'جلسات التخاطب'], [r.behavior, 'استمارات تعديل السلوك']].filter(function (x) { return x[0] === false; }).map(function (x) { return x[1]; });
        note.hidden = !off.length; note.textContent = off.length ? say('حسابك مالوش صلاحية يشوف تعديلات ', 'لا يملك حسابك صلاحية الاطلاع على تعديلات ') + off.join(' و') + '.' : '';
        if (old) old.remove(); else list.innerHTML = '';
        if (!rows.length && !last) { list.innerHTML = '<div class="calm-empty"><b>' + say('لسه مفيش تعديلات', 'لا توجد تعديلات بعد') + '</b>' + say('أي تعديل من هنا ورايح هيظهر باسم صاحبه ووقته.', 'كل تعديل قادم سيظهر باسم صاحبه ووقته.') + '</div>'; return; }
        list.insertAdjacentHTML('beforeend', rows.map(row).join('') + (r.more ? '<button type="button" class="calm-btn outline peh-older" data-peh-older>الأقدم</button>' : ''));
        if (rows.length) last = rows[rows.length - 1].id;
        var b = list.querySelector('[data-peh-older]'); if (b) b.onclick = load;
      }).catch(function (e) {
        if (!host.isConnected) return;
        if (w.console) w.console.warn('medical_file_history', e);
        var no = e && e.code === '42501', off = e && (e.code === 'PGRST202' || /could not find the function/i.test(String(e.message || '')));
        list.innerHTML = '<section class="calm-note no" role="alert" style="margin:0 16px"><span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/></svg></span><h3>' +
          (no ? say('حسابك مالوش صلاحية يشوف', 'لا يملك حسابك صلاحية الاطلاع على') + ' <em>سجل التعديلات</em>' : off ? say('سجل التعديلات <em>لسه ما اشتغلش</em>', 'سجل التعديلات <em>لم يبدأ تشغيله بعد</em>') : say('ما قدرناش نفتح', 'تعذّر فتح') + ' <em>سجل التعديلات</em>') + '</h3><p>' + (no ? say('ده مش معناه إن مفيش تعديلات.', 'هذا لا يعني أنه لا توجد تعديلات.') : off ? say('هيظهر هنا بعد التحديث الجاي.', 'سيظهر هنا بعد التحديث القادم.') : say('اتأكد إن النت شغال.', 'تأكد من الاتصال بالإنترنت.')) + '</p>' +
          (no || off ? '' : '<div class="calm-acts"><button type="button" class="calm-go" data-peh-again>' + say('جرّب تاني', 'حاول مرة أخرى') + '</button></div>') + '</section>';
        var a = list.querySelector('[data-peh-again]'); if (a) a.onclick = function () { last = null; list.innerHTML = ''; load(); };
      });
    }
    if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', '');
    return load();
  }
  w.SSMPDPatientEditHistory = { open: open, _text: text };
})(window, document);
