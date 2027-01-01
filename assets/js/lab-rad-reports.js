/* Laboratory and radiology · the reports that are out: look, print, and who received each one (20261230315000_lab_rad_reports.sql).
   Sending by WhatsApp and the patient's portal are not connected; nothing here says they are. */
(function (w) {
  'use strict';
  var L = w.SSMPDLabRad, K = L.K, esc = K.esc, q = '', typing = 0;
  var TO = { patient: 'المريض', relative: 'من ينوب عنه', doctor: 'الطبيب' };
  K.LOG.report_given = 'تسليم تقرير';
  function find(id) { return K.view().orders.find(function (o) { return o.id === id; }); }
  function gave(o, v) { return o.deliveries.find(function (d) { return d.version === v; }); }
  /* {word, class, warning} for a report whose newest version is v: shared with radiology */
  function handed(o, v) { var now = gave(o, v), old = o.deliveries.find(function (d) { return d.version < v; }); return now ? { w: 'سُلّم', c: 'ok', t: TO[now.given_to] + ' · ' + K.when(now.at) } : { w: 'لم يُسلَّم', c: 'wait', t: '—', warn: old ? 'النسخة ' + old.version + ' سُلّمت إلى ' + esc(old.name) + ' ' + K.when(old.at) + '. أبلغه بالنسخة المصحَّحة وسلّمها.' : '' }; }
  function log(o) { return o.deliveries.length ? '<div class="old"><b>التسليم</b>' + o.deliveries.map(function (d) { return '<span>النسخة ' + d.version + ' · ' + esc(d.name) + ' (' + TO[d.given_to] + ') · ' + K.when(d.at) + ' · سلّمها ' + esc(d.by) + '</span>'; }).join('') + '</div>' : ''; }
  function give(id, version, act) { K.open(function () { return { t: 'تسليم التقرير', p: [act, 'حفظ التسليم'], b: K.choice('المستلم', 'given_to', TO, K.F.given_to) + K.input('اسم المستلم', 'name'), foot: 'يُسجَّل الوقت واسم من سلّم التقرير تلقائيًا، ولا يُعدَّل بعد الحفظ.' }; }, { id: id, version: version, given_to: '', name: '' }); }
  L.report = { handed: handed, log: log, give: give, TO: TO, head: function (o, title, at) {
    return '<div class="hd"><h1>' + esc(K.view().branch.name) + '</h1><div>' + title + '</div></div>' + (o.is_test ? '<p class="b">تجربة أثناء التجهيز. ليس تقريرًا طبيًا.</p>' : '') + '<table><tbody><tr><td><span class="mut">المريض</span><br>' + esc(o.patient) + '</td><td><span class="mut">رقم الملف</span><br><span dir="ltr">' + esc(o.file_no) + '</span></td><td><span class="mut">السن والنوع</span><br>' + K.age(o) + '</td><td><span class="mut">تاريخ الاعتماد</span><br>' + K.date(at) + ' ' + K.hm(at) + '</td></tr></tbody></table>'; } };
  function line(o) {
    var r = o.approved[0], h = handed(o, r.version);
    return K.row(o.patient, esc(o.test) + ' · ' + K.when(r.approved_at), o.fixing ? K.word('قيد التصحيح', 'no') : K.word(h.w, h.c), [['رقم الملف', o.file_no], ['النسخة', r.version], ['المستلم', h.t]], K.go('look', 'عرض التقرير', o.id) + (K.can('result') && !o.fixing ? K.btn('give', 'تسجيل التسليم', 'quiet', o.id) : ''), o.fixing ? 'لا تُسلَّم هذه النسخة. التصحيح بانتظار الاعتماد.' : h.warn);
  }
  function paint(v) {
    var wait = v.orders.filter(function (o) { return !gave(o, o.approved[0].version); }), again = wait.filter(function (o) { return o.deliveries.length; }), f = again.filter(function (o) { return !o.fixing; })[0];
    return '<div class="g ' + (f ? 'two' : '') + '">' + K.hero('تقارير اعتُمدت اليوم', v.today, '', 'القائمة لآخر 7 أيام. ابحث باسم المريض للأقدم', [[v.orders.length - wait.length, 'سُلّم', 'ok'], [wait.length, 'لم يُسلَّم', 'wait']], 'how') +
      (f ? K.note(esc(f.patient), 'سُلّمت له نسخة قديمة', esc(f.test) + ' · صدرت النسخة ' + f.approved[0].version, K.go('look', 'عرض التقرير', f.id)) : '') + '</div>' +
      '<section class="calm-card"><div class="bd" style="padding-top:14px"><label class="fl">بحث باسم المريض أو رقم الملف<input data-q-report value="' + esc(q) + '" maxlength="80"></label></div></section>' +
      (v.orders.length ? K.list('التقارير', v.orders.length, v.orders.map(line).join('')) : K.empty(q ? 'لا توجد نتيجة' : 'لا توجد تقارير معتمدة', q ? 'راجع الاسم أو رقم الملف.' : 'يظهر التقرير هنا فور اعتماد النتيجة.'));
  }
  function body(o) { var r = o.approved[0]; return L.result.table(r) + (r.approve_note ? '<p>ملاحظة: ' + esc(r.approve_note) + '</p>' : '') + (r.reason ? '<p class="warn">نسخة مصحَّحة. السبب: ' + esc(r.reason) + '</p>' : ''); }
  var tab = L.part('reports', { read: 'lab_rad_reports', act: 'lab_rad_report_act', args: { p_q: '' }, paint: paint, start: function () { q = ''; tab.args.p_q = ''; }, on: {
    how: function () { K.why('التقارير', ['التقرير هو النتيجة بعد اعتماد مدير المعمل أو نائبه. لا يظهر هنا ما لم يُعتمد.', 'سجّل من استلم التقرير. إذا صدرت نسخة مصحَّحة بعد التسليم يظهر تنبيه باسم من استلم النسخة السابقة.', 'الإرسال بواتساب والظهور في بوابة المريض غير متصلين بهذه الشاشة بعد.']); },
    look: function (id) { var o = find(id), r = o.approved[0]; K.open(function () { return { t: 'تقرير المعمل', p: o.fixing ? null : ['print', 'طباعة'], s: o.fixing ? null : ['x', 'إغلاق'], b: (o.fixing ? '<p class="warn">هذه النسخة قيد التصحيح. لا تُسلَّم.</p>' : '') + K.kv([['المريض', o.patient], ['رقم الملف', o.file_no], ['السن والنوع', K.age(o)], ['الفحص', o.test], ['رقم العينة', o.sample.code, 1], ['النسخة', r.version]]) + body(o) + L.result.notices(r) + L.result.signs(r) + log(o) + L.result.older(o.approved.slice(1)) }; }, { id: id }); },
    print: function () { var o = find(K.F.id), r = o.approved[0], f = function (x) { return L.result.table(x).replace(/ class="[^"]*"/g, ''); };
      K.print('تقرير معمل ' + o.file_no, L.report.head(o, 'تقرير معمل', r.approved_at) + '<h2>' + esc(o.test) + ' <span class="mut">(عينة <span dir="ltr">' + esc(o.sample.code) + '</span>)</span></h2>' + f(r) + (r.approve_note ? '<p>ملاحظة: ' + esc(r.approve_note) + '</p>' : '') + '<p>فني المعمل: ' + esc(r.entered_by) + '<br>اعتمده مدير المعمل: ' + esc(r.approved_by) + '</p>' +
        (r.version > 1 ? '<p class="b">نسخة مصحَّحة رقم ' + r.version + '. السبب: ' + esc(r.reason) + '</p>' + o.approved.slice(1).map(function (x) { return '<h2>النسخة السابقة رقم ' + x.version + ' (' + K.date(x.approved_at) + ')</h2>' + f(x); }).join('') : '')); },
    give: function (id) { give(id, find(id).approved[0].version, 'give-ok'); },
    'give-ok': function () { var F = K.F; K.act('give', { id: F.id, version: F.version, given_to: F.given_to, name: F.name, q: q }, 'سُجّل التسليم'); }
  } });
  document.addEventListener('input', function (e) { if (!e.target.hasAttribute || !e.target.hasAttribute('data-q-report')) return; q = e.target.value; clearTimeout(typing); typing = setTimeout(function () { tab.args.p_q = q; K.load(true).then(function () { var i = document.querySelector('[data-q-report]'); if (i) { i.focus(); i.setSelectionRange(q.length, q.length); } }); }, 350); });
})(window);
