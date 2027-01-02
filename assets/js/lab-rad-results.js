/* Laboratory and radiology · typed results, the critical notice, the two signatures, and the lab manager's ranges (20261230310000_lab_rad_results.sql).
   The words «مرتفع / منخفض / حرجة» come from the server's own judgement of what the lab manager registered. No number, limit or unit is written here. */
(function (w) {
  'use strict';
  var L = w.SSMPDLabRad, K = L.K, esc = K.esc, unit = '', sec = null;
  var FLAG = { normal: ['ضمن المدى', 'ok'], low: ['منخفض', 'wait'], high: ['مرتفع', 'wait'], critical: ['قيمة حرجة', 'no'], unsure: ['يراجعها مدير المعمل', 'wait'], none: ['لا يوجد مدى مرجعي مسجل', ''], text: ['', ''], skipped: ['لم يُقَس', ''] };
  var ROLE = { doctor: 'الطبيب المعالج', emergency: 'الطوارئ', nursing: 'التمريض' }, METHOD = { phone: 'هاتف', in_person: 'وجهًا لوجه', other: 'أخرى' };
  Object.assign(K.LOG, { result_entered: 'إدخال نتيجة', correction_entered: 'إدخال تصحيح', result_returned: 'إرجاع نتيجة', result_approved: 'اعتماد نتيجة', critical_told: 'تبليغ قيمة حرجة', age_fixed: 'تصحيح السن أو النوع', analyte_added: 'إضافة مؤشر', analyte_stopped: 'إيقاف مؤشر', range_set: 'تسجيل مدى', range_ended: 'إنهاء مدى' });
  function find(id) { return K.view().orders.find(function (o) { return o.id === id; }); }
  function span(v) { return v.low != null && v.high != null ? 'من ' + v.low + ' إلى ' + v.high : v.low != null ? v.low + ' أو أكثر' : v.high != null ? 'حتى ' + v.high : ''; }
  function crit(v) { return [v.crit_low != null ? v.crit_low + ' أو أقل' : '', v.crit_high != null ? v.crit_high + ' أو أكثر' : ''].filter(Boolean).join('، '); }
  function shown(v) { return v.flag === 'skipped' ? 'لم يُقَس' : v.flag === 'text' ? v.words : (v.sign === '<' ? 'أقل من ' : v.sign === '>' ? 'أكثر من ' : '') + v.value + (v.unit ? ' ' + v.unit : ''); }
  function open(o) { return o.result && o.result.values.filter(function (v) { return v.flag === 'critical' && !v.notice; }) || []; }
  function table(r) { return '<table class="tb"><thead><tr><th>المؤشر</th><th>النتيجة</th><th>المدى المرجعي</th><th>الحالة</th></tr></thead><tbody>' + r.values.map(function (v) { var f = FLAG[v.flag]; return '<tr><td>' + esc(v.name) + '</td><td><b>' + esc(shown(v)) + '</b></td><td>' + esc(v.flag === 'none' ? 'لا يوجد مدى مرجعي مسجل' : span(v) || '—') + '</td><td>' + (v.flag === 'none' || v.flag === 'skipped' ? '—' : K.word(f[0], f[1])) + '</td></tr>'; }).join('') + '</tbody></table>'; }
  L.result = { table: table, shown: shown, span: span, FLAG: FLAG, ROLE: ROLE };
  function state(o) { return open(o).length ? ['قيمة حرجة', 'no'] : o.status === 'received' ? [o.returned ? 'أُرجعت للفني' : 'بانتظار النتيجة', 'wait'] : o.status === 'entered' ? [o.result.version > 1 ? 'تصحيح بانتظار الاعتماد' : 'بانتظار الاعتماد', 'ink'] : ['معتمدة', 'ok']; }
  function line(o) {
    var s = state(o), c = open(o), r = o.result, mine = r && r.entered_by_id === K.view().me;
    var a = c.length && K.can('result') ? K.go('tell', 'توثيق التبليغ', o.id) : o.status === 'received' && K.can('result') ? K.go('enter', 'إدخال النتيجة', o.id) : o.status === 'entered' && K.can('sign') && !mine ? K.go('approve', 'مراجعة واعتماد', o.id) : '<span></span>';
    if (o.status !== 'received') a += K.btn('look', 'عرض النتيجة', 'quiet', o.id);
    return K.row(o.test, esc(o.patient) + ' · ' + esc(o.file_no), K.word(s[0], s[1]), [['رقم العينة', o.sample.code, 1], ['الاستلام', K.when(o.sample.received_at)], r ? ['أدخلها', r.entered_by] : o.approved[0] && o.status === 'approved' ? ['اعتمدها', o.approved[0].approved_by] : ['المصدر', K.SOURCE[o.source]], ['الأولوية', K.PRIORITY[o.priority]]], a, o.returned ? 'سبب الإرجاع: ' + esc(o.returned.return_reason) : o.status === 'entered' && mine && K.can('sign') ? 'يعتمدها شخص غير من أدخلها' : '');
  }
  function paint(v) {
    if (!unit) unit = (v.orders[0] || {}).lab_unit || 'chemistry';
    var l = v.orders.filter(function (o) { return o.lab_unit === unit; }), n = function (s) { return l.filter(function (o) { return o.status === s; }).length; };
    var c = v.orders.filter(function (o) { return open(o).length; })[0];
    return '<section class="calm-card"><div class="bd" style="padding-top:14px">' + '<fieldset class="fl"><legend>الوحدة</legend><div class="ch">' + Object.keys(K.UNIT).map(function (k) { return '<button type="button" data-a="unit" data-id="' + k + '" aria-pressed="' + (k === unit) + '">' + K.UNIT[k] + '</button>'; }).join('') + '</div></fieldset></div></section>' +
      '<div class="g ' + (c ? 'two' : '') + '">' + K.hero('بانتظار النتيجة', n('received'), '', 'وحدة ' + K.UNIT[unit], [[n('entered'), 'بانتظار الاعتماد', 'ink'], [n('approved'), 'اعتُمدت اليوم', 'ok']], 'how') +
      (c ? K.note('قيمة حرجة', 'لم يُبلَّغ بها أحد', esc(c.patient) + ' · ' + esc(c.test) + ' · ' + K.when(c.result.entered_at), K.can('result') ? K.go('tell', 'توثيق التبليغ', c.id) : '', 'no') : '') + '</div>' +
      (l.length ? K.list('قائمة العمل', l.length, l.map(line).join('')) : K.empty('لا توجد عينات في هذه الوحدة', 'تظهر العينة هنا بعد استلامها في المعمل.'));
  }
  function head(o) { return K.kv([['المريض', o.patient], ['رقم الملف', o.file_no], ['السن والنوع', K.age(o)], ['رقم العينة', o.sample.code, 1]]); }

  /* ---------- entering ---------- */
  function noAge(o) { return (o.age_value == null || !o.sex) && o.analytes.some(function (a) { return a.kind === 'number' && !a.range && a.other_ranges; }); }
  function enter(id, fix) {
    var o = find(id), dev = K.view().devices, base = fix ? o.approved[0] : o.result || o.returned, f = { id: id, device_id: base ? base.device_id ? String(base.device_id) : 'hand' : '', note: base && !fix ? base.note : '', reason: base && base.version > 1 ? base.reason : '', skip: {} };
    if (!dev.length) f.device_id = 'hand';
    o.analytes.forEach(function (a) { var v = base && base.values.find(function (x) { return x.analyte_id === a.id; }); f['v' + a.id] = v && v.flag !== 'skipped' ? v.flag === 'text' ? v.words : String(v.value) : ''; f['s' + a.id] = v && v.sign || ''; f['k' + a.id] = v && v.flag === 'skipped' ? 'yes' : ''; });
    K.open(function () {
      var F = K.F, d = {}; dev.forEach(function (x) { d[x.id] = x.name; }); d.hand = 'يدوي'; var st = dev.find(function (x) { return String(x.id) === F.device_id; });
      return { t: esc(o.test), p: o.analytes.length ? ['enter-ok', fix ? 'حفظ التصحيح' : 'حفظ النتيجة'] : null, s: o.analytes.length ? null : ['x', 'رجوع'],
        b: head(o) + (o.status === 'approved' ? '' : K.btn('age', 'تصحيح السن أو النوع', 'quiet', id)) + (o.status !== 'approved' && noAge(o) ? '<p class="warn">سن المريض أو نوعه غير مكتوب، والحد الخطر يختلف بهما. اكتبهما أولًا، ولو كان السن تقديريًا.</p>' : '') + (o.returned ? '<p class="warn">أرجعها ' + esc(o.returned.returned_by) + ': ' + esc(o.returned.return_reason) + '</p>' : '') +
          (dev.length ? K.choice('الجهاز', 'device_id', d, F.device_id) + (st && st.stop ? '<p class="warn">' + esc(st.stop) + '</p>' : '') : '') +
          (o.analytes.length ? '' : '<p class="warn">لا توجد مؤشرات مسجلة لهذا الفحص. يضيفها مدير المعمل من «إعداد المعمل والأشعة» ثم «الفحوصات».</p>') +
          o.analytes.map(function (a) { var g = a.range, off = F['k' + a.id] === 'yes';
            return '<div class="val"><h4>' + esc(a.name) + '</h4>' + (a.kind === 'number' ? '<p>' + (g ? (span(g) ? 'المدى المرجعي: ' + esc(span(g)) : 'لا يوجد مدى طبيعي مسجل') + (crit(g) ? ' · الحد الحرج: ' + esc(crit(g)) : ' · لا يوجد حد حرج مسجل') : 'لا يوجد مدى مرجعي مسجل' + (a.other_ranges ? ' لهذا السن أو النوع' : '')) + '</p>' : '') +
              (off ? '' : a.kind === 'number' ? '<div class="pair">' + K.input('النتيجة', 'v' + a.id, { u: a.unit || 'بدون وحدة', x: 'inputmode="decimal" dir="ltr"', max: 20 }) + K.drop('القراءة', 's' + a.id, [['<', 'أقل من'], ['>', 'أكثر من']], '', 'تساوي') + '</div>' : K.area('النتيجة', 'v' + a.id)) + '<button type="button" class="calm-btn quiet" data-a="skip" data-id="' + a.id + '" aria-pressed="' + off + '">' + (off ? 'لم يُقَس · إدخال قيمة' : 'لم يُقَس') + '</button></div>'; }).join('') +
          (fix || base && base.version > 1 ? K.area('سبب التصحيح', 'reason') : '') + K.area('ملاحظة (اختياري)', 'note', 1000), foot: 'يُختار المدى حسب السن والنوع. اختر «أقل من» أو «أكثر من» فقط إذا كان الجهاز لا يقيس أبعد من هذا الرقم.' };
    }, f);
  }
  function told(id) {
    var o = find(id), v = open(o)[0]; if (!v) return K.close();
    K.open(function () { var F = K.F; return { t: 'تبليغ قيمة حرجة', p: ['tell-ok', 'حفظ التبليغ'], b: K.kv([['المريض', o.patient], ['المؤشر', v.name], ['القيمة', shown(v)]]) + K.input('اسم من تم تبليغه', 'told_name') + K.choice('صفته', 'told_role', ROLE, F.told_role) + K.input('وقت التبليغ', 'told_at', { x: 'type="datetime-local"' }) + K.choice('طريقة التبليغ', 'method', METHOD, F.method) + K.choice('أعاد قراءة القيمة للتأكيد', 'read_back', { yes: 'نعم', no: 'لا' }, F.read_back) + K.auto('من قام بالتبليغ', 'صاحب هذا الحساب') + K.area('ملاحظة (اختياري)', 'note'), foot: 'لا تُعتمد النتيجة قبل توثيق التبليغ.' }; },
      { id: id, value_id: v.id, told_name: '', told_role: '', told_at: K.field(K.now()), method: '', read_back: '', note: '' });
  }
  function notices(r) { return r.values.filter(function (v) { return v.notice; }).map(function (v) { var n = v.notice; return '<p>قيمة حرجة: ' + esc(v.name) + '. أُبلغ ' + esc(n.told_name) + ' (' + ROLE[n.told_role] + ') ' + K.when(n.told_at) + '، ' + METHOD[n.method] + '، بلّغه ' + esc(n.told_by) + (n.read_back ? '، وأعاد قراءة القيمة' : '، ولم يُعد قراءة القيمة') + '.</p>'; }).join(''); }
  function signs(r) { return '<div class="f"><div class="h">' + K.auto('1. فني المعمل', r.entered_by + ' · ' + K.when(r.entered_at)) + '</div><div class="h">' + (r.approved_at ? K.auto('2. مدير المعمل أو نائبه', r.approved_by + ' · ' + K.when(r.approved_at)) : '<div class="fl">2. مدير المعمل أو نائبه<div class="auto"><span>لم يُعتمد بعد</span></div></div>') + '</div></div>'; }
  function older(l) { return l.map(function (r) { return '<div class="old"><b>النسخة ' + r.version + ' · اعتُمدت ' + K.when(r.approved_at) + '</b>' + table(r) + notices(r) + '</div>'; }).join(''); }
  L.result.notices = notices; L.result.signs = signs; L.result.older = older;
  function look(id) {
    var o = find(id), r = o.result || o.approved[0];
    K.open(function () { return { t: 'نتيجة ' + esc(o.test), b: head(o) + K.kv([['الجهاز', r.device || 'يدوي'], ['النسخة', r.version]]) + table(r) + notices(r) + (r.reason ? '<p>سبب التصحيح: ' + esc(r.reason) + '</p>' : '') + (r.note ? '<p>ملاحظة: ' + esc(r.note) + '</p>' : '') + signs(r) + older(o.approved.filter(function (x) { return x.id !== r.id; })), s: o.status === 'approved' && K.can('result') ? ['fix', 'تسجيل تصحيح'] : o.status === 'entered' && K.can('result') ? ['again', 'إدخال من جديد'] : null }; }, { id: id });
  }
  function approve(id) {
    var o = find(id), r = o.result, bare = r.values.filter(function (v) { return v.flag === 'none' && o.analytes.some(function (a) { return a.id === v.analyte_id && a.other_ranges; }); }).map(function (v) { return v.name; }).join('، '), must = bare && K.on('range_note_on');   // a value nobody could compare; the note is asked for only where the laboratory chose it
    K.open(function () { return { t: 'اعتماد النتيجة', p: ['approve-ok', 'اعتماد النتيجة'], s: ['back-to-tech', 'إرجاع للفني'], off: open(o).length > 0, b: head(o) + K.kv([['الفحص', o.test], ['الجهاز', r.device || 'يدوي']]) + table(r) + notices(r) + (r.reason ? '<p class="warn">تصحيح للنسخة ' + (r.version - 1) + '. السبب: ' + esc(r.reason) + '</p>' : '') + (r.note ? '<p>ملاحظة الفني: ' + esc(r.note) + '</p>' : '') + signs(r) + (bare ? '<p class="warn">لا يوجد مدى مرجعي لسن المريض أو نوعه: ' + esc(bare) + '. ' + (must ? 'راجع القيمة واكتب ملاحظة قبل الاعتماد.' : 'راجع القيمة قبل الاعتماد.') + '</p>' : '') + K.area(must ? 'ملاحظة على التقرير' : 'ملاحظة على التقرير (اختياري)', 'note', 1000) + older(o.approved), foot: 'بعد الاعتماد لا تُعدَّل النتيجة. أي تصحيح نسخة جديدة بسبب، والنسخة الحالية تبقى ظاهرة.' }; }, { id: id, note: '' });
  }
  L.part('results', { read: 'lab_rad_results', act: 'lab_rad_result_act', paint: paint, on: {
    unit: function (id) { unit = id; K.paint(); },
    how: function () { K.why('النتائج', ['تظهر العينة هنا بعد استلامها. الفني يُدخل القيم، ثم يعتمدها مدير المعمل، أو نائبه المناوب ليلًا. من أدخل لا يعتمد.', 'المدى المرجعي والحد الحرج يسجلهما مدير المعمل لكل مؤشر حسب السن والنوع. إذا لم يُسجَّل مدى، تُحفظ القيمة دون حكم عليها.', 'القيمة الحرجة لا تُعتمد قبل توثيق من تم تبليغه ومتى ومن بلّغه.', 'التصحيح بعد الاعتماد نسخة جديدة لها سبب، وتمر بالاعتماد من جديد.']); },
    enter: function (id) { enter(id); }, look: look, tell: told, approve: approve, fix: function () { enter(K.F.id, true); }, again: function () { enter(K.F.id); },
    skip: function (id) { K.F['k' + id] = K.F['k' + id] === 'yes' ? '' : 'yes'; K.draw(); },
    'enter-ok': function () { var F = K.F, o = find(F.id); if (!F.device_id) return K.error('اختر الجهاز أو «يدوي»'); K.act('enter', { id: F.id, device_id: F.device_id === 'hand' ? null : F.device_id, by_hand: F.device_id === 'hand', note: F.note, reason: F.reason, values: o.analytes.map(function (a) { return { analyte_id: a.id, value: (a.kind === 'number' && F['v' + a.id].trim() ? F['s' + a.id] : '') + F['v' + a.id], skip: F['k' + a.id] === 'yes' }; }) }, 'حُفظت النتيجة').then(function (v) { if (v && open(find(F.id)).length) told(F.id); }); },
    'tell-ok': function () { var F = K.F; if (!F.read_back) return K.error('اختر إذا كان أعاد قراءة القيمة'); K.act('notice', { value_id: F.value_id, told_name: F.told_name, told_role: F.told_role, told_at: F.told_at, method: F.method, read_back: F.read_back === 'yes', note: F.note }, 'سُجّل التبليغ').then(function (v) { if (v && open(find(F.id)).length) told(F.id); }); },
    'approve-ok': function () { K.act('approve', { result_id: find(K.F.id).result.id, note: K.F.note }, 'اعتُمدت النتيجة'); },
    'back-to-tech': function () { var id = K.F.id; K.open(function () { return { t: 'إرجاع للفني', b: K.area('سبب الإرجاع', 'reason'), p: ['return-ok', 'تأكيد الإرجاع'] }; }, { id: id, reason: '' }); },
    'return-ok': function () { K.act('return', { result_id: find(K.F.id).result.id, reason: K.F.reason }, 'أُرجعت النتيجة للفني'); },
    age: function (id) { var o = find(id); K.open(function () { return { t: 'تصحيح السن أو النوع', p: ['age-ok', 'حفظ'], b: '<div class="pair">' + K.input('السن وقت الطلب', 'age_value', { x: 'inputmode="numeric"', max: 4 }) + K.drop('الوحدة', 'age_unit', Object.keys(K.AGE).map(function (k) { return [k, K.AGE[k]]; })) + '</div>' + K.choice('النوع', 'sex', K.SEX, K.F.sex), foot: 'يتغيّر المدى المرجعي تبعًا لذلك.' }; }, { id: id, age_value: o.age_value == null ? '' : String(o.age_value), age_unit: o.age_unit || '', sex: o.sex || '' }); },
    'age-ok': function () { var id = K.F.id; K.act('age', { id: id, age_value: K.F.age_value, age_unit: K.F.age_unit, sex: K.F.sex }, 'تم الحفظ').then(function (v) { if (v) enter(id); }); }
  } });

  /* ---------- the lab manager's indicators and ranges: a page of one test, opened from the setup ---------- */
  function until(g) { var t = function (x) { var p = x.split(' '); return p[0] + ' ' + K.AGE[p[1]]; }; return !g.from && !g.to ? 'كل الأعمار' : (g.from ? 'من ' + t(g.from) : 'من الولادة') + (g.to ? ' إلى أقل من ' + t(g.to) : ' فأكثر'); }
  var SEXES = { any: 'الكل', male: 'ذكر', female: 'أنثى' };
  function ranges(v) {
    sec = v; var on = v.analytes.filter(function (a) { return a.active; }), can = v.can.approve;
    return '<section class="calm-card"><div class="calm-lh"><h3>' + esc(v.test.name) + ' <span class="calm-u">' + esc(v.test.code) + '</span></h3>' + K.btn('how', 'شرح', 'quiet') + '</div></section>' + (v.analytes.length ? v.analytes.map(function (a) {
      var live = a.ranges.filter(function (g) { return !g.ended_at; }), old = a.ranges.length - live.length;
      return K.list(esc(a.name), a.kind === 'text' ? 'نتيجة مكتوبة' : a.unit ? esc(a.unit) : 'بدون وحدة مسجلة', (a.active ? '' : '<div class="bd"><p>المؤشر متوقف. النتائج السابقة باقية.</p></div>') + (a.active && a.kind === 'number' && !live.length ? '<div class="bd"><p class="warn">لا يوجد مدى مرجعي مسجل. النتيجة تُحفظ دون حكم عليها.</p></div>' : '') +
        live.map(function (g) { return K.row(SEXES[g.sex] + ' · ' + until(g), 'سجّله ' + esc(g.added_by) + ' · ' + K.when(g.added_at), '', [['المدى المرجعي', span(g) || 'غير مسجل'], ['الحد الحرج', crit(g) || 'غير مسجل']], can ? K.btn('range', 'تغيير', 'quiet', a.id + ':' + g.id) + K.btn('range-end', 'إنهاء', 'quiet', a.id + ':' + g.id) : ''); }).join('') +
        '<div class="bd"><div class="ac">' + (can && a.active && a.kind === 'number' ? K.go('range', 'تسجيل مدى', a.id + ':') : '<span></span>') + (old ? K.btn('history', 'السجل', 'quiet', a.id) : '') + (can && a.active ? K.btn('stop', 'إيقاف المؤشر', 'quiet', a.id) : '') + '</div></div>'); }).join('') : K.empty('لا توجد مؤشرات لهذا الفحص', 'يضيفها مدير المعمل، ثم يسجل المدى المرجعي لكل مؤشر.')) +
      (can ? '<div class="foot"><p>لا يُعدَّل مدى مسجل: يُنهى ويبدأ مدى جديد، ويبقى السجل.</p>' + K.btn('analyte', 'إضافة مؤشر', 'primary') + '</div>' : '');
  }
  function an(id) { return sec.analytes.find(function (a) { return String(a.id) === String(id); }); }
  var rp = { read: 'lab_rad_ranges', act: 'lab_rad_ranges', args: null, paint: ranges, back: function () { L.setupSec = 'tests'; K.show('setup'); return true; }, on: {
    how: function () { K.why('المؤشرات والمدى المرجعي', ['كل فحص له مؤشر أو أكثر. لكل مؤشر وحدة قياس ومدى مرجعي وحد حرج، يكتبها مدير المعمل كما اعتمدها.', 'يمكن تسجيل أكثر من مدى حسب السن والنوع، دون تداخل. «إلى أقل من» لا تشمل السن المكتوب.', 'القيمة عند الحد الحرج نفسه تُعد حرجة. القيمة عند حد المدى المرجعي تُعد ضمنه.', 'وحدة المؤشر لا تتغيّر. إذا تغيّرت الوحدة أوقف المؤشر وأضف مؤشرًا جديدًا.']); },
    analyte: function () { K.open(function () { return { t: 'إضافة مؤشر', p: ['analyte-ok', 'إضافة المؤشر'], b: K.input('اسم المؤشر', 'name') + K.choice('نوع النتيجة', 'kind', { number: 'رقم', text: 'كلام' }, K.F.kind) + (K.F.kind === 'number' ? K.input('وحدة القياس', 'unit', { max: 40, x: 'dir="ltr"' }) : ''), foot: 'لا تتغيّر الوحدة بعد الحفظ.' }; }, { name: '', kind: '', unit: '' }); },
    'analyte-ok': function () { K.act('analyte', Object.assign({ name: K.F.name, kind: K.F.kind, unit: K.F.unit }, rp.args.p), 'أُضيف المؤشر'); },
    stop: function (id) { K.open(function () { return { t: 'إيقاف مؤشر', p: ['stop-ok', 'تأكيد الإيقاف'], b: K.auto('المؤشر', an(id).name) + K.area('السبب', 'reason') }; }, { id: id, reason: '' }); },
    'stop-ok': function () { K.act('analyte_stop', Object.assign({ analyte_id: K.F.id, reason: K.F.reason }, rp.args.p), 'أُوقف المؤشر'); },
    range: function (ids) { var p = ids.split(':'), a = an(p[0]), g = p[1] && a.ranges.find(function (x) { return String(x.id) === p[1]; }), s = function (v) { return v == null ? '' : String(v); }, sp = function (t) { return (t || ' ').split(' '); }, u = Object.keys(K.AGE).map(function (k) { return [k, K.AGE[k]]; });
      K.open(function () { return { t: (g ? 'تغيير مدى: ' : 'تسجيل مدى: ') + esc(a.name), p: ['range-ok', 'حفظ المدى'], b: K.choice('النوع', 'sex', SEXES, K.F.sex) + '<div class="pair">' + K.input('السن من', 'from', { x: 'inputmode="numeric"', max: 6 }) + K.drop('الوحدة', 'from_unit', u) + '</div><div class="pair">' + K.input('إلى أقل من', 'to', { x: 'inputmode="numeric"', max: 6 }) + K.drop('الوحدة', 'to_unit', u) + '</div><div class="f">' + K.input('أقل الطبيعي', 'low', { c: 'h', max: 20, x: 'inputmode="decimal" dir="ltr"' }) + K.input('أعلى الطبيعي', 'high', { c: 'h', max: 20, x: 'inputmode="decimal" dir="ltr"' }) + K.input('حرج عند أو أقل من', 'crit_low', { c: 'h', max: 20, x: 'inputmode="decimal" dir="ltr"' }) + K.input('حرج عند أو أكثر من', 'crit_high', { c: 'h', max: 20, x: 'inputmode="decimal" dir="ltr"' }) + '</div>' + (g ? K.area('سبب التغيير', 'reason') : ''), foot: 'اترك السن فارغًا إذا كان المدى لكل الأعمار، واترك أي حد لا ينطبق. الوحدة: ' + esc(a.unit || 'غير مسجلة') + '.' }; },
        { analyte_id: p[0], range_id: p[1] || null, sex: g ? g.sex : '', from: g ? sp(g.from)[0] : '', from_unit: g ? sp(g.from)[1] : '', to: g ? sp(g.to)[0] : '', to_unit: g ? sp(g.to)[1] : '', low: g ? s(g.low) : '', high: g ? s(g.high) : '', crit_low: g ? s(g.crit_low) : '', crit_high: g ? s(g.crit_high) : '', reason: '' }); },
    'range-ok': function () { var F = K.F, p = {}; ['analyte_id', 'range_id', 'sex', 'from', 'from_unit', 'to', 'to_unit', 'low', 'high', 'crit_low', 'crit_high', 'reason'].forEach(function (k) { p[k] = F[k]; }); if (!F.sex) return K.error('اختر النوع'); K.act('range', Object.assign(p, rp.args.p), 'حُفظ المدى'); },
    'range-end': function (ids) { var p = ids.split(':'); K.open(function () { return { t: 'إنهاء مدى', p: ['range-end-ok', 'تأكيد الإنهاء'], b: K.auto('المؤشر', an(p[0]).name) + K.area('السبب', 'reason'), foot: 'النتائج السابقة تحتفظ بالمدى الذي حُكم عليها به.' }; }, { a: p[0], r: p[1], reason: '' }); },
    'range-end-ok': function () { K.act('range_end', Object.assign({ analyte_id: K.F.a, range_id: K.F.r, reason: K.F.reason }, rp.args.p), 'انتهى المدى'); },
    history: function (id) { var a = an(id); K.open(function () { return { t: 'سجل المدى: ' + esc(a.name), b: a.ranges.filter(function (g) { return g.ended_at; }).map(function (g) { return '<div class="old"><b>' + SEXES[g.sex] + ' · ' + until(g) + '</b><span>المدى: ' + esc(span(g) || 'غير مسجل') + ' · الحرج: ' + esc(crit(g) || 'غير مسجل') + '</span><small>من ' + K.when(g.added_at) + ' (' + esc(g.added_by) + ') إلى ' + K.when(g.ended_at) + ' (' + esc(g.ended_by) + ')</small><small>السبب: ' + esc(g.end_reason) + '</small></div>'; }).join('') }; }); }
  } };
  L.part('ranges', rp);
  L.openRanges = function (id) { rp.args = { p_action: 'view', p: { test_id: Number(id) } }; return K.show('setup', 'ranges'); };
})(window);
