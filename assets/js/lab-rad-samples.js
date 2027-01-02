/* Laboratory and radiology · samples, orders and the setup (20261230300000_lab_rad_samples.sql). Loaded by lab-rad.js when «العينات» or the setup opens.
   The payment column shows only when the payment draft answers (order.pay.asked); until then no screen says that a test is paid. */
(function (w) {
  'use strict';
  var K = w.SSMPDLabRad.K, esc = K.esc;
  var REASON = { hemolyzed: 'تكسّر الدم', insufficient: 'كمية غير كافية', label: 'ملصق غير مطابق', other: 'سبب آخر' };
  var STATE = { waiting: ['قيد الانتظار', 'wait'], collected: ['تم السحب', 'ink'], rejected: ['مرفوضة', 'no'], received: ['مستلمة بالمعمل', 'ok'], entered: ['مستلمة بالمعمل', 'ok'], approved: ['مستلمة بالمعمل', 'ok'] };
  function find(id) { return K.view().orders.find(function (o) { return o.id === id; }); }
  function pay(o) { return o.pay && o.pay.asked ? ['السداد', o.pay.words || (o.pay.ok ? 'تم السداد' : 'لم يُسدَّد')] : null; }

  /* ---------- ordering, by hand or from the doctor's request: used by radiology too ---------- */
  function choices(v, kinds) { return v.tests.filter(function (t) { return kinds.indexOf(t.kind) >= 0; }); }
  /* the age or the sex that is typed is not the one in the patient's file: more than a year away, or the other sex (the server asks the same) */
  function odd(F) {
    var p = F.request || F.patient, a = +F.age_value, y = { day: a / 365.25, month: a / 12, year: a }[F.age_unit]; if (!p) return false;
    return !!(F.age_value !== '' && p.age != null && y != null && Math.abs(y - p.age) > 1 || p.sex && F.sex && F.sex !== p.sex);
  }
  function orderForm(v, kinds, r) {
    var L = choices(v, kinds), pre = [], rest = [];
    if (r) (r.labels || []).forEach(function (x) { var t = L.find(function (y) { return y.request_names.indexOf(String(x).trim()) >= 0; }); if (t) pre.push(String(t.id)); else rest.push(x); });
    K.open(function () {
      var F = K.F, o = {}, i = F.patient && F.patient.inside; L.forEach(function (t) { o[t.id] = t.name; });
      /* a patient on a bed: the order goes to his hospital account, with the payer of his stay (the server does the same) */
      if (i) { if (F.source !== 'emergency') F.source = 'inpatient'; F.payer = i.payer; F.fromBed = true; } else if (F.fromBed) { F.source = F.payer = ''; F.fromBed = false; }
      return { t: r ? 'طلب الطبيب' : 'تسجيل طلب فحص', p: ['save-order', 'حفظ الطلب'], b: (r ? K.kv([['المريض', r.patient], ['رقم الملف', r.file_no], ['الطبيب', r.doctor || '—'], ['التشخيص', r.diagnosis || '—'], ['وقت الطلب', K.when(r.at)]]) + '<div class="fl">المطلوب في الطلب<div class="auto"><span>' + esc((r.labels || []).concat(r.others ? [r.others] : []).join('، ') || '—') + '</span></div></div>' : K.patientBox()) +
        (L.length ? K.choice('الفحوصات', 'tests', o, F.tests) : '<p class="warn">لا توجد فحوصات مسجلة. تُضاف من «إعداد المعمل والأشعة».</p>') +
        (r && (rest.length || r.others) ? K.area('ما لن يُنفَّذ هنا من الطلب', 'not_done') : '') + (i ? K.kv([['المريض الآن على', i.place], ['نوع الدفع', K.PAYER[i.payer]]]) + K.choice('المصدر', 'source', { inpatient: K.SOURCE.inpatient, emergency: K.SOURCE.emergency }, F.source) : K.choice('المصدر', 'source', K.SOURCE, F.source) + K.choice('نوع الدفع', 'payer', K.PAYER, F.payer)) +
        '<div class="pair">' + K.input('السن وقت الطلب', 'age_value', { x: 'inputmode="numeric"', max: 4 }) + K.drop('الوحدة', 'age_unit', Object.keys(K.AGE).map(function (k) { return [k, K.AGE[k]]; })) + '</div>' + K.choice('النوع', 'sex', K.SEX, F.sex) + (F.ask && odd(F) ? K.choice('المسجل في ملف المريض: ' + K.age({ age_value: (F.request || F.patient).age, age_unit: 'year', sex: (F.request || F.patient).sex }), 'age_ok', { yes: 'المكتوب هنا هو الصحيح' }, F.age_ok) : '') +
        (r ? '' : K.input('الطبيب', 'doctor')) + K.area('ملاحظة (اختياري)', 'note'), foot: 'السن والنوع يحددان المدى المرجعي للنتيجة. لحديث الولادة اكتب السن بالأيام.' };
    }, { tests: pre, source: '', payer: '', pq: '', patient: null, request: r || null, doctor: r ? r.doctor : '', not_done: rest.concat(r && r.others ? [r.others] : []).join('، '), note: '', age_value: r && r.age != null ? String(r.age) : '', age_unit: r && r.age != null ? 'year' : '', sex: r && r.sex || '', ask: false, age_ok: '' });
  }
  function saveOrder() {
    var F = K.F, r = F.request; if (!r && !F.patient) return K.error('اختر المريض'); if (!F.tests.length) return K.error('اختر الفحص'); if (!F.source) return K.error('اختر المصدر'); if (!F.payer) return K.error('اختر نوع الدفع');
    if (odd(F) && !F.age_ok) { F.ask = true; K.draw(); return K.error('السن أو النوع المكتوب غير المسجل في ملف المريض. راجع المريض، أو أكّد أن المكتوب هو الصحيح'); }
    K.act('order', { patient_id: r ? r.patient_id : F.patient.id, request_id: r ? r.id : null, test_ids: F.tests.map(Number), source: F.source, payer: F.payer, age_value: F.age_value, age_unit: F.age_unit, sex: F.sex, age_ok: odd(F) && F.age_ok === 'yes', doctor: F.doctor, note: F.note, not_done: F.not_done }, 'تم حفظ الطلب');
  }
  function requests(v) {
    return v.requests.length ? K.list('طلبات الأطباء', v.requests.length, v.requests.map(function (r) { return K.row(r.patient, esc(r.file_no) + ' · ' + K.when(r.at), K.word('لم يُسجَّل بعد', 'wait'), [['المطلوب', (r.labels || []).concat(r.others ? [r.others] : []).join('، ') || '—'], ['الطبيب', r.doctor || '—']], K.can('order') ? K.go('take', 'تسجيل الطلب', r.id) + K.btn('aside', 'لن يُنفَّذ هنا', 'quiet', r.id) : ''); }).join('')) : '';
  }
  var orderOn = {
    'save-order': saveOrder,
    take: function (id) { var v = K.view(); orderForm(v, w.SSMPDLabRad.orderKinds, v.requests.find(function (r) { return r.id === id; })); },
    order: function () { orderForm(K.view(), w.SSMPDLabRad.orderKinds); },
    aside: function (id) { K.open(function () { return { t: 'طلب لن يُنفَّذ هنا', b: K.area('السبب', 'reason'), p: ['aside-ok', 'تأكيد'], foot: 'يخرج الطلب من القائمة، ويبقى في ملف المريض كما هو.' }; }, { reason: '', id: id }); },
    'aside-ok': function () { K.act('aside', { request_id: K.F.id, reason: K.F.reason }, 'خرج الطلب من القائمة'); },
    'close-order': function (id) { var o = find(id); K.open(function () { return { t: 'إلغاء طلب', b: K.auto('الطلب', o.patient + ' · ' + o.test) + K.area('سبب الإلغاء', 'reason'), p: ['close-ok', 'تأكيد الإلغاء'] }; }, { reason: '', id: id }); },
    'close-ok': function () { K.act('close', { id: K.F.id, reason: K.F.reason }, 'أُلغي الطلب'); }
  };
  w.SSMPDLabRad.orders = { on: orderOn, requests: requests, pay: pay };

  /* ---------- samples ---------- */
  function line(o) {
    var s = o.sample, st = STATE[o.status], can = K.can('sample'), wait = o.status === 'waiting' || o.status === 'rejected';
    return K.row(o.patient, esc(o.file_no) + ' · ' + K.SOURCE[o.source], K.word(st[0], st[1]), [['الفحص', o.test], ['الأنبوبة', o.tube || '—'], o.status === 'rejected' ? ['سبب الرفض', s.reject_reason === 'other' ? s.reject_note : REASON[s.reject_reason]] : s ? ['رقم العينة', s.code, 1] : pay(o), s ? ['السحب', K.when(s.collected_at)] : ['الطلب', K.when(o.at)]],
      !can ? '' : wait ? K.go('collect', o.status === 'rejected' ? 'إعادة السحب' : 'تم السحب', o.id) + K.btn('close-order', 'إلغاء الطلب', 'quiet', o.id) : o.status === 'collected' && o.route === 'outside' ? K.go('to-outside', 'إرسال للمعمل الخارجي', o.id) + K.btn('reject', 'رفض العينة', 'quiet', o.id) + K.btn('label', 'الملصق', 'quiet', o.id) : o.status === 'collected' ? K.go('receive', 'استلام بالمعمل', o.id) + K.btn('reject', 'رفض العينة', 'quiet', o.id) + K.btn('label', 'الملصق', 'quiet', o.id) : o.status === 'received' ? '<span></span>' + K.btn('reject', 'رفض العينة', 'quiet', o.id) : '', o.priority === 'emergency' && wait ? 'طوارئ' : '');
  }
  function paint(v) {
    w.SSMPDLabRad.orderKinds = ['lab'];
    var c = function (s) { return v.orders.filter(function (o) { return s.indexOf(o.status) >= 0; }).length; }, n = c(['waiting', 'rejected']);
    return K.hero('بانتظار السحب', n, '', '', [[c(['collected']), 'تم السحب', 'ink'], [c(['received', 'entered', 'approved']), 'مستلمة اليوم', 'ok'], [v.today.rejected, 'مرفوضة اليوم', 'no']], 'how') + requests(v) +
      (v.orders.length ? K.list('قائمة السحب', v.orders.length, v.orders.map(line).join('')) : K.empty('لا توجد عينات الآن', 'سجّل طلب فحص أو انتظر طلب الطبيب.')) + (K.can('order') ? '<div class="foot"><p></p>' + K.btn('order', 'تسجيل طلب فحص', 'primary') + '</div>' : '');
  }
  function label(id) {
    K.open(function () {
      var o = find(id), s = o.sample; return { t: 'ملصق العينة', p: ['print-label', 'طباعة الملصق'], s: ['x', 'إغلاق'], b: '<div class="label"><b>' + esc(o.patient) + '</b><div><span>' + esc(o.file_no) + '</span><span>' + esc(o.code) + '</span></div><div><span>' + esc(o.tube || o.test) + '</span><span>السحب ' + K.hm(s.collected_at) + '</span></div><span class="no">' + esc(s.code) + '</span></div>', foot: 'سُجّل وقت السحب واسم من سحب العينة تلقائيًا. ضع الملصق على الأنبوبة أمام المريض.' };
    }, { id: id });
  }
  var on = Object.assign({}, orderOn, {
    how: function () { K.why('العينات', ['كل فحص مطلوب يظهر هنا حتى تُسحب عينته وتُستلم في المعمل.', 'عند السحب يُعطى للعينة رقم جديد يُطبع على الملصق. عند الاستلام يُكتب الرقم من الملصق، ولا يُقبل رقم مختلف.', 'العينة المرفوضة لها سبب دائمًا، وإعادة السحب تأخذ رقمًا جديدًا.']); },
    collect: function (id) { var o = find(id); K.open(function () { return { t: 'سحب عينة', b: K.kv([['المريض', o.patient], ['رقم الملف', o.file_no], ['السن والنوع', K.age(o)], ['الفحص', o.test], ['الأنبوبة', o.tube || '—']]), p: ['collect-ok', 'تم السحب'], foot: 'تأكد من اسم المريض ورقم ملفه قبل السحب.' }; }, { id: id }); },
    'collect-ok': function () { var id = K.F.id; K.act('collect', { id: id }).then(function (v) { if (v) label(id); }); },
    label: label, 'to-outside': function () { K.show('lab', 'outside'); },
    'print-label': function () { var o = find(K.F.id), s = o.sample; K.print('ملصق ' + s.code, '<div class="l"><b>' + esc(o.patient) + '</b><div><span>' + esc(o.file_no) + '</span><span>' + esc(o.code) + '</span></div><div><span>' + esc(o.tube || o.test) + '</span><span>' + K.when(s.collected_at) + '</span></div><strong dir="ltr">' + esc(s.code) + '</strong></div>', '@page{margin:2mm}.l{font-size:10px;line-height:1.35;max-width:60mm}.l div{display:flex;justify-content:space-between}.l strong{display:block;text-align:center;font-size:14px}'); },
    receive: function (id) { var o = find(id); K.open(function () { return { t: 'استلام عينة', b: K.auto('العينة', o.patient + ' · ' + o.test) + K.input('رقم العينة من الملصق', 'code', { x: 'dir="ltr" autocomplete="off"', max: 30 }), p: ['receive-ok', 'تأكيد الاستلام'] }; }, { id: id, code: '' }); },
    'receive-ok': function () { K.act('receive', { id: K.F.id, code: K.F.code.trim().toUpperCase() }, 'استُلمت العينة'); },
    reject: function (id) { var o = find(id); K.open(function () { return { t: 'رفض العينة', b: K.auto('العينة', o.patient + ' · ' + o.test) + K.choice('سبب الرفض', 'reason', REASON, K.F.reason) + (K.F.reason === 'other' ? K.area('اكتب السبب', 'note') : '') + K.choice('طلب إعادة السحب', 'redo', { yes: 'نعم', no: 'لا' }, K.F.redo), p: ['reject-ok', 'تأكيد الرفض'], foot: K.F.redo === 'no' ? 'يُغلق الطلب ولا يعود إلى قائمة السحب.' : 'تعود الحالة إلى قائمة السحب، وتُحتسب في معدل الإعادة.' }; }, { id: id, reason: '', note: '', redo: '' }); },
    'reject-ok': function () { var F = K.F; if (!F.reason) return K.error('اختر سبب الرفض'); if (!F.redo) return K.error('اختر إذا كان مطلوبًا إعادة السحب'); K.act('reject', { id: F.id, reason: F.reason, note: F.note, redo: F.redo === 'yes' }, 'رُفضت العينة'); }
  });
  w.SSMPDLabRad.part('samples', { read: 'lab_rad_samples', act: 'lab_rad_sample_act', paint: paint, on: on });

  /* ---------- the setup ---------- */
  var PART = { lab_on: 'المعمل: العينات والنتائج والتقارير', radiology_on: 'الأشعة', quality_on: 'جودة المعمل وثلاجة الكواشف', devices_on: 'صيانة الأجهزة ومعايرتها', supplies_on: 'مكونات الفحوصات والاستهلاك' };
  var DUTY = { lab_tech: 'فني المعمل', lab_manager: 'مدير المعمل', lab_deputy: 'نائب مدير المعمل (مناوبة الليل)', rad_tech: 'فني الأشعة', rad_doctor: 'طبيب التقارير', device_officer: 'مسؤول الأجهزة', storekeeper: 'أمين المخزن' };
  var sec = '';
  function setup(v) {
    var own = v.can.setup;
    if (sec === 'tests') return K.list('الفحوصات', v.tests.length, v.tests.map(function (t) { return K.row(t.name, esc(t.code) + ' · ' + K.KIND[t.kind] + (t.lab_unit ? ' · ' + K.UNIT[t.lab_unit] : ''), t.active ? K.word('يعمل', 'ok') : K.word('متوقف', 'no'), [t.kind === 'lab' ? ['الأنبوبة', t.tube || '—'] : null, ['الاسم في نموذج الطبيب', t.request_names.join('، ') || 'غير مسجل']], (t.kind === 'lab' && v.parts.lab_on ? K.go('ranges', 'المؤشرات والمدى', t.id) : '<span></span>') + (v.can.tests ? K.btn('test', 'تعديل', 'quiet', t.id) : '')); }).join('')) + '<div class="foot"><p>الكود يظهر على الملصق.</p>' + K.btn('test', 'إضافة فحص', 'primary') + '</div>';
    if (sec === 'devices') return K.list('الأجهزة والثلاجات', v.devices.length, v.devices.map(function (t) { return K.row(t.name, K.KIND[t.area] + (t.lab_unit ? ' · ' + K.UNIT[t.lab_unit] : ''), t.active ? K.word('يعمل', 'ok') : K.word('متوقف', 'no'), [], '<span></span>' + K.btn('device', 'تعديل', 'quiet', t.id)); }).join('')) + '<div class="foot"><p></p>' + K.btn('device', 'إضافة جهاز', 'primary') + '</div>';
    return (own ? '<section class="calm-card"><div class="calm-lh"><h3>الأجزاء المفتوحة في هذا الفرع</h3>' + K.btn('how', 'شرح', 'quiet') + '</div><div class="bd">' + Object.keys(PART).map(function (k) { return '<button type="button" class="sw" data-a="part" data-id="' + k + '" role="switch" aria-checked="' + v.parts[k] + '"><span>' + PART[k] + '</span>' + (v.parts[k] ? K.word('مفتوح', 'ok') : K.word('مغلق')) + '</button>'; }).join('') + '</div></section>' +
      K.list('الموظفون', v.staff.length, v.staff.map(function (s, i) { return K.row(s.name, DUTY[s.duty], s.active ? '' : K.word('حساب متوقف', 'no'), [], '<span></span>' + K.btn('staff-off', 'إزالة', 'quiet', i)); }).join(''), K.btn('staff', 'إضافة موظف', 'quiet')) : '') +
      '<section class="calm-card"><div class="calm-lh"><h3>القوائم</h3></div><div class="bd menu"><button type="button" data-a="sec" data-id="tests">الفحوصات · ' + v.tests.length + '</button><button type="button" data-a="sec" data-id="devices">الأجهزة والثلاجات · ' + v.devices.length + '</button>' + (own && v.parts.lab_on ? '<button type="button" data-a="lab-mode">نوع المعمل · ' + (v.lab_mode === 'outside' ? 'خارجي' : v.lab_mode ? 'داخلي' : 'لم يُحدَّد بعد') + '</button>' : '') + '</div></section>';
  }
  function opts(o) { return Object.keys(o).map(function (k) { return [k, o[k]]; }); }
  var KINDS = { lab: 'معمل', xray: 'أشعة عادية', sonar: 'سونار', doppler: 'دوبلر', echo: 'إيكو' };
  w.SSMPDLabRad.part('setup', { read: 'lab_rad_setup', act: 'lab_rad_setup', paint: setup, start: function () { sec = w.SSMPDLabRad.setupSec || ''; w.SSMPDLabRad.setupSec = ''; }, back: function () { if (!sec) return false; sec = ''; return true; }, on: {
    how: function () { K.why('الأجزاء', ['كل جزء مغلق حتى يُفتح هنا، ويُفتح لهذا الفرع وحده.', 'الموظف يرى ما يخص دوره فقط. من أدخل النتيجة لا يعتمدها، حتى لو كان له دوران.', 'السوبر أدمن يفتح ويوزّع الأدوار، ولا يسحب عينة أو يعتمد نتيجة إلا إذا أُضيف له دور.']); },
    sec: function (id) { sec = id; K.paint(); }, 'lab-mode': function () { K.show('setup', 'mode'); },
    ranges: function (id) { w.SSMPDLazy.script('assets/js/lab-rad-results.js?v=h-12c0753115da').then(function () { w.SSMPDLabRad.openRanges(id); }); },
    part: function (id) { var v = K.view(), on = !v.parts[id]; K.open(function () { return { t: on ? 'فتح جزء' : 'إغلاق جزء', b: '<p class="who">' + PART[id] + '</p>', p: ['part-ok', on ? 'فتح' : 'إغلاق'], foot: on ? 'يظهر للموظفين المضافين في هذا الفرع.' : 'يختفي من الشاشات، ولا يُحذف شيء مما سُجّل.' }; }, { part: id, on: on }); },
    'part-ok': function () { K.act('part', { part: K.F.part, on: K.F.on }, 'تم الحفظ'); },
    staff: function () { K.open(function () { return { t: 'إضافة موظف', b: K.drop('الموظف', 'admin_id', K.view().people.map(function (p) { return [p.id, p.name]; })) + K.choice('الدور', 'duty', DUTY, K.F.duty), p: ['staff-ok', 'إضافة الموظف'], foot: 'تظهر الحسابات التي لها هذا الفرع.' }; }, { admin_id: '', duty: '' }); },
    'staff-ok': function () { K.act('staff_add', { admin_id: K.F.admin_id, duty: K.F.duty }, 'أُضيف الموظف'); },
    'staff-off': function (i) { var s = K.view().staff[+i]; K.open(function () { return { t: 'إزالة موظف', b: K.kv([['الموظف', s.name], ['الدور', DUTY[s.duty]]]), p: ['staff-off-ok', 'تأكيد الإزالة'], foot: 'ما سجّله يبقى باسمه.' }; }, s); },
    'staff-off-ok': function () { K.act('staff_remove', { admin_id: K.F.admin_id, duty: K.F.duty }, 'أُزيل الموظف'); },
    test: function (id) { var t = K.view().tests.find(function (x) { return String(x.id) === id; }); K.open(function () { var F = K.F; return { t: t ? 'تعديل فحص' : 'إضافة فحص', b: (t ? K.auto('النوع', KINDS[t.kind]) : K.choice('النوع', 'kind', KINDS, F.kind)) + K.input('اسم الفحص', 'name') + '<div class="f">' + K.input('الكود', 'code', { c: 'h', max: 30 }) + (F.kind === 'lab' ? K.input('الأنبوبة', 'tube', { c: 'h', max: 60 }) : '') + '</div>' + (F.kind === 'lab' ? K.drop('وحدة المعمل', 'lab_unit', opts(K.UNIT)) : '') + K.area('الاسم في نموذج طلب الطبيب، كل اسم في سطر', 'request_names', 2000) + (t ? K.choice('الحالة', 'active', { true: 'يعمل', false: 'متوقف' }, String(F.active)) : ''), p: ['test-ok', 'حفظ الفحص'] }; }, t ? Object.assign({}, t, { request_names: t.request_names.join('\n') }) : { kind: '', name: '', code: '', tube: '', lab_unit: '', request_names: '', active: true }); },
    'test-ok': function () { var F = K.F; K.act('test', { id: F.id || null, kind: F.kind, name: F.name, code: F.code, tube: F.tube, lab_unit: F.lab_unit, request_names: F.request_names, active: String(F.active) !== 'false' }, 'حُفظ الفحص'); },
    device: function (id) { var t = K.view().devices.find(function (x) { return String(x.id) === id; }); K.open(function () { var F = K.F; return { t: t ? 'تعديل جهاز' : 'إضافة جهاز', b: (t ? K.auto('النوع', K.KIND[t.area]) : K.choice('النوع', 'area', K.KIND, F.area)) + K.input('الاسم', 'name') + (F.area === 'lab' ? K.drop('وحدة المعمل', 'lab_unit', opts(K.UNIT)) : '') + (t ? K.choice('الحالة', 'active', { true: 'يعمل', false: 'متوقف' }, String(F.active)) : ''), p: ['device-ok', 'حفظ الجهاز'] }; }, t ? Object.assign({}, t) : { area: '', name: '', lab_unit: '', active: true }); },
    'device-ok': function () { var F = K.F; K.act('device', { id: F.id || null, area: F.area, name: F.name, lab_unit: F.lab_unit, active: String(F.active) !== 'false' }, 'حُفظ الجهاز'); }
  } });
})(window);
