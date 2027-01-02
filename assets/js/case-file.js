/* The case file and its open account in a hospital (owner 2026-12-30): the list of files, one file (summary, lines, payments), the morning review, the cash duty's list, and the setup.
   Loaded by inpatient-services.js when a file is opened, after hospital/kit.js, which is the engine (K). Two services of the kit: «case_file» and «case_setup».
   Every rule, sum and right is on the server (20261231100000_case_file_base.sql, 20261231110000_case_file_account.sql, 20270102100000_case_file_answers.sql): case_file reads the list, case_file_one one file, case_file_act writes and
   answers with the list and the file, case_file_setup / case_file_setup_act the setup. Payments here are a record only: nothing is posted anywhere. */
(function (w) {
  'use strict';
  var H = w.SSMPDHospital, K = H.K, esc = K.esc, one = null, cur = null, seen = null, stay = null, q = '', tried = null, host = null, opts = null;
  var GRP = { stay: 'الإقامة', medical: 'الرعاية الطبية', supplies: 'المستلزمات الطبية', drugs: 'الأدوية', lab: 'المعمل', radiology: 'الأشعة', theatre: 'غرفة العمليات', doctors: 'أتعاب الأطباء', companion: 'المرافق والوجبات', room: 'مستلزمات الغرفة', other: 'بنود أخرى' };
  var FROM = { day: 'تلقائي بالوقت', companion: 'تلقائي بالوقت', kitchen: 'من المطبخ', supplies: 'من مستلزمات الغرف', lab: 'من المعمل', radiology: 'من الأشعة', operation: 'من العمليات', manual: 'بند يدوي' };
  var PAYER = { cash: 'نقدي', insurance: 'تأمين', entity: 'جهة متعاقدة' }, SOURCE = { doctor: 'طبيب محوِّل', entity: 'جهة', sales: 'موظف مبيعات', direct: 'دخول مباشر' }, BEARER = { coverage: 'حسب التغطية', patient: 'المريض بالكامل', payer: 'الجهة بالكامل' };
  var TOLD = { patient: 'المريض', companion: 'المرافق', entity: 'الجهة' }, METHOD = { cash: 'نقدي', card: 'بطاقة', transfer: 'تحويل' }, REVIEW = { ok: 'لا يحتاج إجراء', extend: 'طلب تمديد الموافقة', payment: 'طلب دفعة', doctor: 'مراجعة الطبيب المعالج' };

  function fmt(v) { return w.SSMPDMoney.format(v); }
  function unit(v) { return { h: v == null ? 'لم يُحدد' : fmt(v) + ' ' + K.u('ج.م') }; }
  function egp(v) { return fmt(v) + ' ج.م'; }
  function cash(f) { return f.payer_kind === 'cash'; }
  function lineCount(n) { return K.num(n, 'بند واحد', 'بندان', 'بنود', 'بندًا'); }
  /* a day case: a share of the stay price, or a price of its own. A server without the setting yet = its own price */
  function shared(b) { return b.rules.day_case === 'share'; }
  function shareText(n) { return n === 50 ? 'نصف سعر يوم الإقامة' : n + '% من سعر يوم الإقامة'; }
  /* tests and images that were ordered and not carried out yet: seen, not counted */
  var TODO = { waiting: ['لم تُسحب العينة', 'لم يبدأ الفحص'], rejected: ['تُسحب العينة مرة أخرى', ''], started: ['', 'الفحص جارٍ'] };
  function todo(f) {
    var l = f.orders_waiting || []; if (!l.length) return '';
    return K.list('todo', 'معمل وأشعة لم تُنفَّذ بعد', l.map(function (o) { return { t: o.name, p: [o.kind === 'lab' ? 'المعمل' : 'الأشعة', 'طُلب ' + K.when(o.at), o.by].filter(Boolean).join(' · '), w: [(TODO[o.status] || [])[o.kind === 'lab' ? 0 : 1] || 'لم يُنفَّذ بعد', 'wait'] }; }), '', K.btn('how-todo', 'شرح', 'quiet'));
  }
  function dayName(v) { return K.date(v + 'T12:00:00Z'); }
  function stayDay(f) { return Math.round((Date.parse(K.S.b.today) - Date.parse(K.day(f.started_at))) / 864e5) + 1; }
  function where(f) { return (f.place || '—') + (f.ended_at ? ' · خرج ' + K.when(f.ended_at) : f.kind === 'day_case' ? ' · حالة نهارية' : ' · اليوم ' + stayDay(f)); }
  /* left, and something is still open on the account: the file stays in the list until it is closed */
  function owes(f) { var s = f.sums; return !!f.ended_at && (s.left > 0 || s.waiting > 0 || s.unpriced > 0 || s.unsplit > 0); }
  /* the one word of a file: what needs attention first */
  function state(f) {
    var s = f.sums; if (owes(f) && s.left > 0) return ['خرج وعليه مبلغ', 'no']; if (f.over) return ['تجاوزت مدة الحالة النهارية', 'wait']; if (s.alert) return [s.used + '% من ' + (cash(f) ? 'المدفوع' : 'الموافقة'), 'wait']; if (s.waiting) return ['بند ينتظر الاعتماد', 'wait']; if (!cash(f) && s.share == null) return ['نسبة الجهة لم تُحدد', 'wait'];
    if (s.unpriced) return [lineCount(s.unpriced) + ' بلا سعر', 'wait']; return s.total > 0 && s.left <= 0 ? ['مغطى', 'ok'] : null;
  }
  function money(f) { return (owes(f) && f.sums.left > 0 ? [['المتبقي عليه', unit(f.sums.left)]] : []).concat([['الحساب الآن', unit(f.sums.total)], cash(f) ? ['المدفوع', unit(f.sums.paid)] : ['على الجهة', f.sums.unsplit ? { h: 'لم يُحدد' } : unit(f.sums.payer)], ['على المريض', f.sums.unsplit ? { h: 'لم يُحدد' } : unit(f.sums.patient)]]); }
  function bar(p) { return p == null ? '' : '<div class="cf-bar" role="img" aria-label="المستهلك ' + p + '%"><i style="width:' + Math.min(100, Math.max(0, p)) + '%"' + (K.S.b.rules.alert_percent <= p ? ' class="hi"' : '') + '></i></div>'; }

  /* ---------- the lists ---------- */
  function tabs(b, v) { var t = {}; if (b.can.accounts) { t.files = 'الملفات المفتوحة'; t.daily = 'المراجعة اليومية'; } if (b.can.cash) t.cash = 'الخزنة'; return Object.keys(t).length > 1 ? K.tabs(t, v) : ''; }
  function fileList(b) {
    var t = q.trim(), l = b.files.filter(function (f) { return !t || (f.patient + ' ' + f.file_no + ' ' + (f.place || '')).indexOf(t) >= 0; });
    return K.list(t ? 'found' : 'files', t ? 'نتيجة البحث' : 'الملفات', l.map(function (f) { return { t: f.patient, p: where(f), w: state(f), k: money(f), g: K.go('open', 'فتح الملف', f.id) }; }), t ? 'لا توجد نتيجة.' : 'لا يوجد مريض على سرير الآن.');
  }
  function files(b) {
    var l = b.files, n = function (g) { return l.filter(function (f) { return !f.ended_at && g(f); }).length; }, out = l.filter(owes).length;
    return K.top('ملفات الحالات') + tabs(b, 'files') + K.hero('ملفات مفتوحة الآن', n(Boolean), '', 'لكل مريض حساب واحد منذ دخوله', [[n(function (f) { return f.sums.alert; }), 'بلغ حد التنبيه', 'wait'], [n(function (f) { return f.sums.waiting; }), 'بند ينتظر', 'wait'], [n(function (f) { return f.sums.unpriced; }), 'به بنود بلا سعر', '']].concat(out ? [[out, 'خرجوا والحساب مفتوح', 'no']] : [])) +
      (l.length ? '<label class="calm-search cf-find"><input data-g="find" placeholder="اسم المريض أو رقم الملف أو السرير" aria-label="بحث في الملفات" value="' + esc(q) + '"></label>' : '') + '<div data-files class="g">' + fileList(b) + '</div>' +
      (b.can.setup ? '<section class="calm-card"><button type="button" class="task" style="border:0" data-a="setup"><span class="calm-cir">' + K.I.set + '</span><span><h4>إعدادات الحساب</h4><small>درجات الغرف وأسعارها، وحساب الأيام، ومن يفعل ماذا</small></span><span></span></button></section>' : '');
  }
  function usedLine(f) {
    var s = f.sums; if (cash(f)) return [['المستهلك', unit(s.patient)], ['المدفوع', unit(s.paid)], ['المتبقي', unit(s.paid - s.patient)]];
    return [['المستهلك', s.unsplit ? { h: 'لم يُحدد' } : unit(s.payer)], ['حد الموافقة', { h: [s.limit_amount == null ? '' : fmt(s.limit_amount) + ' ' + K.u('ج.م'), s.limit_days == null ? '' : dayCount(s.limit_days)].filter(Boolean).join('، ') || 'لم يُحدد' }], s.limit_amount == null ? ['الأيام المحسوبة', dayCount(s.days)] : ['المتبقي', unit(s.limit_amount - s.payer)]];
  }
  function dayCount(n) { return n ? K.num(n, 'يوم', 'يومان', 'أيام', 'يومًا') : 'لا يوجد'; }
  function daily(b) {
    var l = b.files.filter(function (f) { return !f.ended_at; }), done = l.filter(function (f) { return f.review; }), left = l.filter(function (f) { return !f.review; }), hot = left.filter(function (f) { return f.over || f.sums.alert || f.sums.waiting; });
    left.sort(function (x, y) { return !!y.over - !!x.over || (y.sums.used || 0) - (x.sums.used || 0); });
    function r(f) { var v = f.review, s = state(f); return { t: f.patient, p: PAYER[f.payer_kind] + ' · ' + (f.place || ''), w: v ? ['تمت المراجعة', 'ok'] : s, k: usedLine(f).concat(v ? [[REVIEW[v.action], (v.told ? 'أُبلغ ' + TOLD[v.told] + ' ' + K.when(v.told_at) + ' · ' : '') + v.by + ' ' + K.when(v.at), 1]] : []), g: v ? K.go('open', 'فتح الملف', f.id) : K.go('f:review', 'تسجيل إجراء', f.id), q: v ? '' : K.btn('open', 'فتح الملف', 'quiet', f.id) }; }
    return K.top('المراجعة اليومية') + tabs(b, 'daily') + K.hero('ملفات للمراجعة اليوم', l.length, '', 'مطابقة الحساب مع الموافقة أو الدفعة كل صباح', [[done.length, 'تمت', 'ok'], [left.length, 'لم تُراجع', left.length ? 'wait' : ''], [hot.length, 'تحتاج إجراء', hot.length ? 'wait' : '']]) +
      (l.length ? (left.length ? K.list('left', 'لم تُراجع', left.map(r)) : '') + (done.length ? K.list('done', 'تمت اليوم', done.map(r)) : '') : K.empty('لا توجد ملفات للمراجعة', 'لا يوجد مريض على سرير الآن.'));
  }
  function money2(p) { return p.received == null || p.received === p.amount ? [['المبلغ', unit(p.received == null ? p.amount : p.received)]] : [['المطلوب', unit(p.amount)], ['المستلم', unit(p.received)]]; }
  function cashView(b) {
    var wait = b.cash.filter(function (p) { return p.state === 'waiting'; }), got = b.cash.filter(function (p) { return p.state !== 'waiting'; });
    return K.top('دفعات تحت الحساب') + tabs(b, 'cash') + K.hero('دفعات مطلوبة', wait.length, '', 'تطلبها حسابات المرضى') +
      K.list('ask', 'تنتظر التحصيل', wait.map(function (p) { return { t: p.patient, p: 'ملف ' + p.file_no, w: ['تنتظر الخزنة', 'wait'], k: [['المبلغ', unit(p.amount)], ['أُبلغ', TOLD[p.told]], ['طلبها', p.asked_by + ' ' + K.when(p.asked_at)]].concat(p.note ? [['ملاحظة', p.note, 1]] : []), g: K.go('f:receive', 'تسجيل الإيصال', p.id) }; }), 'لا توجد دفعة مطلوبة.') +
      (got.length ? K.list('got', 'إيصالات آخر 7 أيام', got.map(function (p) { return { t: p.patient, p: 'إيصال ' + p.receipt, w: p.state === 'paid' ? ['محصّلة', 'ok'] : ['ملغاة', 'no'], k: money2(p).concat([['الطريقة', METHOD[p.method]], ['حصّلها', p.received_by + ' ' + K.when(p.received_at)]], p.state === 'cancelled' ? [['سبب الإلغاء', p.cancel_reason, 1]] : []), q: p.state === 'paid' ? K.btn('f:void', 'إلغاء الإيصال', 'quiet', p.id) : '' }; })) : '');
  }

  /* ---------- one file ---------- */
  function fetchOne() {
    var id = cur, me = K.S; tried = null;
    K.rpc('case_file_one', { p_branch: me.branch, p_account: id }).then(function (r) { if (cur !== id || K.S !== me) return; one = r; redraw(); }, function (e) { if (cur !== id || K.S !== me) return; if (one && one.id === id) return; tried = K.say(e); K.paint(); });
  }
  function redraw() { var x = document.querySelector('.hsp dialog[open]'); if (x) K.S.dirty = true; else K.paint(); }
  function headOf(f) { return '<div class="cf-who"><h3>' + esc(f.patient) + (f.is_test ? ' ' + K.word('تجربة', 'wait') : '') + '</h3><p>ملف ' + esc(f.file_no) + ' · ' + esc(where(f)) + '</p></div>'; }
  function summary(f) {
    var s = f.sums, c = cash(f), wait = (f.orders_waiting || []).length, h;
    h = K.hero('الحساب حتى الآن', fmt(s.total), 'ج.م', (s.unpriced ? lineCount(s.unpriced) + ' بلا سعر، لا تدخل في المجموع.' : 'الحساب مفتوح. تُضاف البنود تلقائيًا.') + (wait ? ' ' + K.num(wait, 'طلب معمل أو أشعة لم يُنفَّذ بعد.', 'طلبان من المعمل والأشعة لم يُنفَّذا بعد.', 'طلبات معمل وأشعة لم تُنفَّذ بعد.', 'طلب معمل وأشعة لم يُنفَّذ بعد.') : ''), c ? [[fmt(s.patient), 'على المريض', ''], [fmt(s.paid), 'مدفوع', 'ok'], [fmt(s.left), 'المتبقي', s.left > 0 ? 'wait' : '']] : [[s.unsplit ? '—' : fmt(s.payer), 'على الجهة', ''], [s.unsplit ? '—' : fmt(s.patient), 'على المريض', ''], [fmt(s.paid), 'دفعه المريض', 'ok']]);
    var lim = c ? '' : s.alert ? K.note('wait', 'clock', 'الموافقة', 'استُهلك منها ' + s.used + '%', s.limit_amount == null || s.unsplit ? 'الأيام المحسوبة ' + s.days + ' من ' + s.limit_days : 'المتبقي ' + egp(s.limit_amount - s.payer) + ' من ' + egp(s.limit_amount), K.go('f:review', 'تسجيل إجراء', f.id) + K.btn('f:terms', 'تعديل الموافقة', 'quiet', f.id)) :
      K.card('الموافقة', (s.share == null ? '<p class="cf-warn">نسبة الجهة لم تُحدد، لذلك لا يظهر تقسيم الحساب بعد.</p>' : '') + bar(s.used) + K.kv([['نسبة الجهة', s.share == null ? 'لم تُحدد' : s.share + '%'], ['مبلغ الموافقة', unit(s.limit_amount)], ['أيام الموافقة', s.limit_days == null ? 'لم تُحدد' : dayCount(s.limit_days)], ['المستهلك', s.used == null ? '—' : s.used + '%']]), K.btn('f:terms', 'تعديل', 'quiet', f.id));
    var pat = K.card('المريض', '<table class="cf-t two"><tbody>' + [['على المريض', s.unsplit ? 'لم يُحدد' : fmt(s.patient)], ['مدفوع تحت الحساب', fmt(s.paid)]].map(function (r) { return '<tr><th scope="row">' + r[0] + '</th><td>' + r[1] + '</td></tr>'; }).join('') + '</tbody><tfoot><tr><th scope="row">' + (s.left < 0 ? 'زيادة مدفوعة' : 'المتبقي على المريض الآن') + '</th><td>' + (s.unsplit ? 'لم يُحدد' : fmt(Math.abs(s.left))) + '</td></tr></tfoot></table>', K.u('ج.م'));
    var days = f.kind === 'day_case' ? '' : K.list('days', 'أيام الإقامة المحسوبة', f.day_list.map(function (d) { return { t: dayName(d.day), p: d.why, w: d.counted ? ['محسوب', 'ok'] : ['غير محسوب', ''] }; }), '', K.btn('how-days', 'شرح', 'quiet')).replace(/<span class="calm-u">\d+<\/span>/, K.u(s.days));
    var comp = K.list('comp', 'المرافق', f.companions.map(function (m) { return { t: m.name, p: 'من ' + K.when(m.from) + (m.to ? ' إلى ' + K.when(m.to) : ''), w: m.to ? ['انتهى', ''] : ['موجود', 'ok'], k: [['على حساب', m.bearer === 'payer' ? 'الجهة' : 'المريض']].concat(compSum(f, m), [['سجّله', m.by]]), g: m.to ? '' : K.go('f:compEnd', 'تسجيل خروج المرافق', m.id) }; }), 'لا يوجد مرافق على الحساب.', f.ended_at ? '' : K.btn('f:companion', 'إضافة مرافق', 'quiet', f.id));
    var data = K.card('بيانات الإقامة', K.kv([['الدخول', K.when(f.started_at)], f.ended_at ? ['الخروج', K.when(f.ended_at)] : ['الخروج المتوقع', K.when(f.expected_end)], ['نوع الدفع', PAYER[f.payer_kind]], ['الطبيب المعالج', f.doctor], ['مصدر الحالة', SOURCE[f.source] + (f.source_name ? ': ' + f.source_name : '')], ['نوع الحالة', f.kind === 'day_case' ? 'حالة نهارية' : 'إقامة'], ['درجة الغرفة', f['class'] || 'لم تُحدد'], f.procedure ? ['الإجراء', f.procedure] : null]));
    var over = f.over ? K.note('wait', 'clock', 'حالة نهارية', 'تجاوزت مدتها', 'محسوبة الآن بسعر الحالة النهارية.' + (f.may_stay ? ' التحويل إلى إقامة يحسب أيامها من وقت الدخول.' : ''), f.may_stay ? K.go('f:toStay', 'تحويل إلى إقامة', f.id) : '') : '';
    return over + K.two(h, lim || pat) + (lim ? K.two(pat, data) : data) + days + comp + (f.reviews.length ? K.list('reviews', 'المراجعة اليومية', f.reviews.map(function (r) { return { t: dayName(r.day), p: r.by + ' ' + K.when(r.at), k: [['الإجراء', REVIEW[r.action], 1], ['أُبلغ', r.told ? TOLD[r.told] + ' ' + K.when(r.told_at) : '—']].concat(r.note ? [['ملاحظة', r.note, 1]] : []) }; })) : '') + log(f);
  }
  /* his own days and their amount. A line from before each companion had his own belongs to no name: then nothing is said */
  function compSum(f, m) {
    var on = f.lines.filter(function (l) { return l.source === 'companion' && !l.reversed && !l.reverses; }), l = on.filter(function (x) { return x.companion === m.id; });
    if (on.some(function (x) { return !x.companion; })) return [];
    return [['الأيام المحسوبة', dayCount(l.length)], ['المبلغ', l.some(function (x) { return x.amount == null; }) ? 'بلا سعر' : unit(l.reduce(function (a, x) { return a + Math.round(x.amount * 100); }, 0) / 100)]];
  }
  var ACT = { to_stay: 'تحويل حالة نهارية إلى إقامة', terms: 'نسبة الجهة والموافقة', companion: 'إضافة مرافق', companion_end: 'خروج المرافق', manual: 'إضافة بند يدوي', correct: 'تصحيح بند', bearer: 'تغيير من يتحمل البند', approved: 'اعتماد بند', refused: 'رفض بند', withdrawn: 'إلغاء بند من مصدره', priced: 'سعر جديد لبند', ask: 'طلب دفعة', ask_cancel: 'إلغاء طلب دفعة', receive: 'تسجيل إيصال', 'void': 'إلغاء إيصال', review: 'مراجعة يومية' };
  function words(l) {
    var a = l.after || {}, b = l.before || {}, t = [];
    if (l.action === 'terms') { [['share', 'نسبة الجهة', '%'], ['amount', 'المبلغ', ' ج.م'], ['days', 'الأيام', '']].forEach(function (x) { if (a[x[0]] !== b[x[0]]) t.push(x[1] + ': ' + (b[x[0]] == null ? 'بدون' : fmt(b[x[0]]) + x[2]) + ' ← ' + (a[x[0]] == null ? 'بدون' : fmt(a[x[0]]) + x[2])); }); }
    else if (l.action === 'bearer') t.push(a.name + ': ' + BEARER[b.bearer] + ' ← ' + BEARER[a.bearer]); else if (l.action === 'correct') t.push(a.name + ': ' + (b.amount == null ? 'بلا سعر' : egp(b.amount)) + ' ← ' + egp(a.amount));
    else if (l.action === 'review') t.push(REVIEW[a.action]); else { if (a.name) t.push(a.name); if ((a.amount != null ? a.amount : b.amount) != null) t.push(egp(a.amount != null ? a.amount : b.amount)); if (a.receipt || b.receipt) t.push('إيصال ' + (a.receipt || b.receipt)); }
    if (l.reason) t.push(l.reason); return t.join(' · ');
  }
  function log(f) { return K.list('log', 'سجل التعديلات', f.log.map(function (l) { return { t: ACT[l.action] || l.action, p: [words(l), l.by || 'تلقائي', K.when(l.at)].filter(Boolean).join(' · ') }; }), 'لا توجد تعديلات.'); }

  function amount(l, v) { return l.state === 'waiting' ? '…' : l.state === 'refused' ? '—' : l.amount == null ? (v === 'amount' ? '<span class="calm-word wait">بلا سعر</span>' : '—') : l[v] == null ? '—' : num(l[v]); }
  function num(v) { return +v ? '<bdi>' + fmt(v) + '</bdi>' : '<span class="z">0</span>'; }
  function table(first, body, foot, c) { return '<table class="cf-t' + (c ? ' cash' : '') + '"><thead><tr><th scope="col">' + first + '</th><th scope="col">الإجمالي</th>' + (c ? '' : '<th scope="col">الجهة</th><th scope="col">المريض</th>') + '</tr></thead><tbody>' + body + '</tbody>' + (foot || '') + '</table>'; }
  function sub(l) { var a = [l.reverses ? 'إلغاء بند' : FROM[l.source]]; var who = l.companion && one.companions.find(function (m) { return m.id === l.companion; }); if (who) a.push(who.name); a.push(l.ref ? dayName(l.ref) : K.when(l.at)); if (l.qty !== 1 && l.qty !== -1) a.push('العدد ' + l.qty); if (l.by && l.source !== 'companion') a.push(l.by); return a.join(' · '); }
  function lineRow(l, c) { return '<tr' + (l.reversed || l.reverses || l.state === 'refused' ? ' class="off"' : '') + '><th scope="row"><button type="button" data-a="f:item" data-id="' + l.id + '"><b>' + esc(l.name) + '</b><small>' + esc(sub(l)) + (l.state === 'waiting' ? ' · ينتظر الاعتماد' : l.state === 'refused' ? ' · مرفوض' : l.reversed ? ' · أُلغي' : '') + '</small></button></th><td>' + amount(l, 'amount') + '</td>' + (c ? '' : '<td>' + amount(l, 'payer') + '</td><td>' + amount(l, 'patient') + '</td>') + '</tr>'; }
  function lines(f) {
    var c = cash(f), s = f.sums, wait = f.lines.filter(function (l) { return l.state === 'waiting'; }), gs = Object.keys(GRP).map(function (g) { return f.groups.find(function (x) { return x.grp === g; }); }).filter(Boolean);
    if (!f.lines.length) return todo(f) + K.empty('لا توجد بنود بعد', 'تُضاف البنود تلقائيًا من مصادرها.') + K.foot('f:manual', 'إضافة بند يدوي', 'للاستثناءات فقط.');
    return (wait.length ? K.list('wait', 'بنود تنتظر الاعتماد', wait.map(function (l) { return { t: l.name, p: 'سجّله ' + l.by + ' ' + K.when(l.at), w: l.mine ? ['يعتمده شخص آخر', ''] : ['ينتظر', 'wait'], k: [[l.corrects ? 'الفرق' : 'المبلغ', unit(l.amount)], ['المجموعة', GRP[l.grp]], ['السبب', l.reason, 1]], g: l.mine ? '' : K.go('f:decide', 'مراجعة', l.id) }; })) : '') +
      K.card('البنود ' + K.u(K.num(gs.length, 'مجموعة واحدة', 'مجموعتان', 'مجموعات', 'مجموعة')), (s.unpriced ? '<p class="cf-warn">' + lineCount(s.unpriced) + ' بلا سعر، لا تدخل في المجموع.</p>' : '') + table('المجموعة', gs.map(function (g) {
        var un = f.lines.some(function (l) { return l.grp === g.grp && l.state === 'on' && l.amount == null && !l.reversed && !l.reverses && !f.lines.some(function (k) { return k.corrects === l.id && k.state === 'on'; }); });
        return '<tr><th scope="row"><button type="button" data-a="grp" data-id="' + g.grp + '" aria-expanded="' + !!K.S.all['g-' + g.grp] + '"><b>' + GRP[g.grp] + '</b>' + (un ? '<small class="calm-word wait">بها بند بلا سعر</small>' : '') + '</button></th><td>' + (g.total == null ? '—' : num(g.total)) + '</td>' + (c ? '' : '<td>' + (g.total == null || g.unsplit ? '—' : num(g.payer)) + '</td><td>' + (g.total == null || g.unsplit ? '—' : num(g.patient)) + '</td>') + '</tr>';
      }).join(''), '<tfoot><tr><th scope="row">الإجمالي</th><td>' + fmt(s.total) + '</td>' + (c ? '' : '<td>' + (s.unsplit ? '—' : fmt(s.payer)) + '</td><td>' + (s.unsplit ? '—' : fmt(s.patient)) + '</td>') + '</tr></tfoot>', c) + '<p>اضغط على المجموعة لعرض بنودها.</p>', K.btn('how', 'شرح', 'quiet')) +
      gs.filter(function (g) { return K.S.all['g-' + g.grp]; }).map(function (g) { var l = f.lines.filter(function (x) { return x.grp === g.grp; }); return '<div data-grp="' + g.grp + '">' + K.card(GRP[g.grp] + ' ' + K.u(l.length), table('البند ومصدره', l.map(function (x) { return lineRow(x, c); }).join(''), '', c), K.btn('grp', 'إغلاق', 'quiet', g.grp)) + '</div>'; }).join('') + todo(f) +
      K.foot('f:manual', 'إضافة بند يدوي', 'للاستثناءات فقط. باقي البنود تصل تلقائيًا.');
  }
  function payments(f) {
    var s = f.sums, wait = f.payments.filter(function (p) { return p.state === 'waiting'; }), rest = f.payments.filter(function (p) { return p.state !== 'waiting'; }), last = rest.filter(function (p) { return p.state === 'paid'; })[0];
    return K.hero('مدفوع تحت الحساب', fmt(s.paid), 'ج.م', last ? 'آخر إيصال ' + K.when(last.received_at) : 'لا توجد دفعة محصّلة', [[s.unsplit ? '—' : fmt(s.patient), 'على المريض', ''], [s.unsplit ? '—' : fmt(Math.abs(s.left)), s.left < 0 ? 'زيادة مدفوعة' : 'المتبقي الآن', s.left > 0 ? 'wait' : '']]) +
      (wait.length ? K.list('pw', 'دفعات مطلوبة', wait.map(function (p) { return { t: 'دفعة تحت الحساب', p: 'طلبها ' + p.asked_by + ' ' + K.when(p.asked_at), w: ['تنتظر الخزنة', 'wait'], k: [['المبلغ', unit(p.amount)], ['أُبلغ', TOLD[p.told]]].concat(p.note ? [['ملاحظة', p.note, 1]] : []), g: K.S.b.can.cash ? K.go('f:receive', 'تسجيل الإيصال', p.id) : '', q: K.btn('f:askCancel', 'إلغاء الطلب', 'quiet', p.id) }; })) : '') +
      K.list('pd', 'الدفعات', rest.map(function (p) { return { t: p.receipt ? 'إيصال ' + p.receipt : 'طلب ملغى', p: p.receipt ? 'سجّله ' + p.received_by + ' ' + K.when(p.received_at) : 'ألغاه ' + p.cancelled_by + ' ' + K.when(p.cancelled_at), w: p.state === 'paid' ? ['محصّلة', 'ok'] : ['ملغاة', 'no'], k: money2(p).concat(p.method ? [['الطريقة', METHOD[p.method]]] : [], p.state === 'cancelled' ? [['سبب الإلغاء', p.cancel_reason, 1]] : []) }; }), 'لا توجد دفعات بعد.') +
      (wait.length ? '' : K.foot('f:ask', 'طلب دفعة', 'حسابات المرضى تحدد المبلغ، والخزنة تسجل رقم الإيصال.'));
  }
  function file(b, v) {
    if (b.file) { if (b.file.id === cur) one = b.file; seen = b; } else if (seen !== b || !one || one.id !== cur) { seen = b; if (!tried) fetchOne(); }
    var t = K.top('ملف الحالة');
    if (!one || one.id !== cur) return t + (tried ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + K.I.warn + '</span><h3>لم يفتح <em>الملف</em></h3><p>' + esc(tried) + '</p><div class="calm-acts">' + K.go('again', 'المحاولة مرة أخرى') + '</div></section>' : '<p role="status">جاري التحميل…</p>');
    return t + headOf(one) + K.tabs({ f1: 'الملخص', f2: 'البنود', f3: 'الدفعات' }, v) + (v === 'f1' ? summary(one) : v === 'f2' ? lines(one) : payments(one));
  }

  /* ---------- the service ---------- */
  /* the amount that was received is not the one that was asked: confirmed by one press */
  function differs(F) { return +F.received === +F.p.amount ? '' : K.choice('المطلوب ' + egp(F.p.amount) + '، والمكتوب ' + egp(+F.received || 0), 'differs', { yes: 'المبلغ المكتوب هو الصحيح' }); }
  function fileBy(id) { return one && one.id === id ? one : K.S.b.files.find(function (f) { return f.id === id; }); }
  function lineBy(id) { return one.lines.find(function (l) { return l.id === +id; }); }
  function payBy(id) { return (K.S.b.cash || []).concat(one ? one.payments : []).find(function (p) { return p.id === id; }); }
  function detail(l) {
    return K.kv([['المبلغ', l.amount == null ? 'بلا سعر' : unit(l.amount)]].concat(cash(one) ? [] : [['على الجهة', l.payer == null ? '—' : unit(l.payer)], ['على المريض', l.patient == null ? '—' : unit(l.patient)]], [['المصدر', FROM[l.source]], ['العدد', l.qty], ['سعر الوحدة', l.unit_price == null ? '—' : unit(l.unit_price)], ['سجّله', l.by || 'تلقائي'], ['الوقت', K.when(l.at)], l['class'] ? ['الدرجة', l['class']] : null, l.detail ? ['التفاصيل', l.detail, 1] : null, l.reason ? ['السبب', l.reason, 1] : null, l.decided_by ? [l.state === 'refused' ? 'رفضه' : 'اعتمده', l.decided_by + ' ' + K.when(l.decided_at)] : null, l.decide_note ? ['ملاحظة الاعتماد', l.decide_note, 1] : null]));
  }
  var TODOWHY = '<p><b>المعمل والأشعة:</b> يُضاف التحليل بعد سحب العينة، وتُضاف الأشعة بعد انتهاء الفحص. ما طُلب ولم يُنفَّذ يظهر في قائمة وحده، ولا يدخل في المجموع.</p>';
  H.service('case_file', function () {
    return {
      rpc: 'case_file', noDay: true, home: 'files',
      up: function (v) { return /^f\d$/.test(v) ? K.S.from || 'files' : v !== 'files' && K.S.b.can.accounts ? 'files' : null; },
      how: function (v) {
        if (v === 'f3' || v === 'cash') return '<p>حسابات المرضى تطلب المبلغ، ومسؤول خزنة المستشفى يحصّله ويكتب رقم الإيصال.</p><p><b>هذه الشاشة للتسجيل فقط:</b> لا تُرحَّل الدفعة إلى أي خزنة أو وردية أو قيد محاسبي، ولا علاقة لها بخزائن العيادات.</p><p>الإيصال الخطأ لا يُحذف: يُلغى بسبب، ويبقى في السجل.</p>';
        if (v === 'daily') return '<p>كل صباح تُراجع حسابات المرضى كل ملف: ما استُهلك مقابل موافقة الجهة، أو مقابل ما دفعه المريض النقدي.</p><p>يظهر التنبيه عند ' + K.S.b.rules.alert_percent + '% من مبلغ الموافقة أو أيامها أو الدفعات. سجّل الإجراء ومن أُبلغ والوقت.</p>';
        if (v === 'f2') return '<p>البنود تصل تلقائيًا: أيام الإقامة، والمرافق، والمطبخ، ومستلزمات الغرف، والعمليات بعد إنهائها.</p>' + TODOWHY + '<p><b>بلا سعر:</b> البند ظاهر ولا يدخل في المجموع حتى يُحدد سعره.</p><p><b>البند اليدوي:</b> تسجله حسابات المرضى بسبب، ولا يدخل في الحساب قبل أن يعتمده شخص ثانٍ من حسابات المرضى.</p><p><b>المرافق:</b> لكل مرافق مبلغ عن كل يوم محسوب. مرافقان في يوم واحد لهما مبلغان.</p><p>لا يُحذف أي بند. التصحيح بند جديد بالفرق، وما يُلغى من مصدره يقابله بند بالسالب.</p>';
        return '<p>يُفتح لكل مريض حساب واحد منذ دخوله، وتُضاف إليه البنود من مصادرها.</p><p><b>على الجهة:</b> نسبة الجهة التي تكتبها حسابات المرضى للإقامة. المريض النقدي يتحمل حسابه كله.</p><p>بعد الخروج يبقى الملف في القائمة 30 يومًا. الفاتورة النهائية وإذن الخروج في شاشة «الخروج والفاتورة»، وتظهر بعد تفعيلها للمستشفى.</p>';
      },
      view: function (b) {
        var v = K.S.view; if (!b.can.accounts) return cashView(b);
        if (stay) { var f = b.files.find(function (x) { return x.stay_id === stay; }); stay = null; if (f) { cur = f.id; one = null; v = K.S.view = 'f1'; } }
        return v === 'daily' ? daily(b) : v === 'cash' && b.can.cash ? cashView(b) : /^f\d$/.test(v) && cur ? file(b, v) : files(b);
      },
      type: function (n, v) { q = v; var x = document.querySelector('.hsp [data-files]'); if (x) x.innerHTML = fileList(K.S.b); },
      acts: {
        open: function (id) { K.S.from = K.S.view === 'daily' ? 'daily' : 'files'; cur = id; tried = null; if (!one || one.id !== id) one = null; K.view('f1'); }, again: function () { tried = null; seen = null; K.paint(); },
        grp: function (g) { var k = 'g-' + g; K.S.all[k] = !K.S.all[k]; K.paint(); if (K.S.all[k]) { var x = document.querySelector('.hsp [data-grp="' + g + '"]'); if (x) x.scrollIntoView({ block: 'nearest' }); } },
        'how-todo': function () { K.show('معمل وأشعة لم تُنفَّذ بعد', TODOWHY + '<p>إذا رُفضت العينة أو أُلغي الطلب بعد إضافته، يقابله بند بالسالب.</p>'); },
        'how-days': function () { var r = K.S.b.rules; K.show('حساب الأيام', '<p>يوم المستشفى يبدأ الساعة ' + r.day_start + '.</p><p>يوم الخروج يُحسب إذا مرّت ' + r.leave_hours + ' ساعة على الدخول.</p><p>' + (r.short_stay === 'one' ? 'الإقامة الأقصر من ذلك تُحسب يومًا واحدًا.' : 'الإقامة الأقصر من ذلك لا تُحسب يومًا.') + '</p><p>' + (r.before_start === 'join' ? 'من دخل قبل ' + r.day_start + ' يبدأ يومه الأول من وقت دخوله، ولا يُحسب ما قبلها يومًا منفصلًا.' : 'من دخل قبل ' + r.day_start + ' يُحسب له ما قبلها يومًا منفصلًا.') + '</p><p>هذه القيم إعدادات يغيّرها السوبر أدمن.</p>'); },
        setup: function () { H.start(host, { code: 'case_setup', branch: opts.branch, name: opts.name, title: 'إعدادات الحساب', close: opts.close, back: function () { start(); } }); }
      },
      forms: {
        terms: { open: function (id) { var s = fileBy(id).sums; return { account: id, share: s.share == null ? '' : s.share, amount: s.limit_amount == null ? '' : s.limit_amount, days: s.limit_days == null ? '' : s.limit_days, reason: '', had: s.share != null || s.limit_amount != null || s.limit_days != null }; },
          html: function (F) { K.show('نسبة الجهة والموافقة', K.form(K.auto('المريض', fileBy(F.account).patient), K.number('نسبة ما تتحمله الجهة', 'share', { u: '%' }), K.number('مبلغ الموافقة', 'amount', { u: 'ج.م', h: 1 }), K.number('أيام الموافقة', 'days', { u: 'يوم', h: 1 }), F.had ? K.area('سبب التغيير', 'reason') : ''), { ok: 'حفظ', foot: 'اترك الخانة فارغة إذا لم تحددها الجهة.' }); },
          save: function (F) { return ['terms', { account: F.account, share: String(F.share).trim(), amount: String(F.amount).trim(), days: String(F.days).trim(), reason: F.reason }, 'تم الحفظ']; } },
        companion: { open: function (id) { return { account: id, name: '', from: K.field(K.now()), bearer: 'patient' }; },
          html: function (F) { var f = fileBy(F.account); K.show('حساب المرافق', K.form(K.auto('المريض', f.patient + ' · ' + (f.place || '')), K.input('اسم المرافق', 'name'), K.auto('درجة الغرفة', f['class'] || 'لم تُحدد'), K.time('من', 'from'), K.auto('يشمل', 'الإقامة والوجبات الأساسية'), cash(f) ? '' : K.choice('على حساب', 'bearer', { patient: 'المريض', payer: 'الجهة إذا وافقت' })), { ok: 'حفظ', foot: 'مبلغ ثابت لكل مرافق عن كل يوم حسب درجة الغرفة. الطلبات الإضافية تُحسب وحدها بسعرها.' }); },
          save: function (F) { return F.name.trim().length < 2 ? 'اكتب اسم المرافق' : !F.from ? 'اختر وقت البداية' : ['companion', { account: F.account, name: F.name, from: F.from, bearer: F.bearer }, 'تم الحفظ']; } },
        toStay: { open: function () { return { account: one.id, reason: '' }; }, html: function () { K.show('تحويل إلى إقامة', K.kv([['المريض', one.patient], ['الدخول', K.when(one.started_at)], ['الحساب الآن', unit(one.sums.total)]]) + K.form(K.area('السبب', 'reason')), { ok: 'تحويل إلى إقامة', foot: 'يُلغى بند الحالة النهارية، وتُحسب أيام الإقامة من وقت الدخول بسعر درجة الغرفة. لا يمكن الرجوع عن التحويل.' }); }, save: function (F) { return F.reason.trim().length < 3 ? 'اكتب السبب' : ['to_stay', { account: F.account, reason: F.reason }, 'تم التحويل إلى إقامة']; } },
        compEnd: { open: function (id) { var m = one.companions.find(function (x) { return x.id === id; }); return { account: one.id, m: m, to: K.field(K.now()) }; }, html: function (F) { K.show('خروج المرافق', K.form(K.auto('المرافق', F.m.name), K.auto('من', K.when(F.m.from)), K.time('وقت الخروج', 'to')), { ok: 'حفظ', foot: 'لا تُحسب لهذا المرافق أيام بعد هذا الوقت.' }); }, save: function (F) { return F.to ? ['companion_end', { account: F.account, companion: F.m.id, to: F.to }, 'تم الحفظ'] : 'اختر الوقت'; } },
        manual: { open: function () { return { account: one.id, name: '', grp: '', qty: '1', price: '', bearer: 'coverage', reason: '' }; },
          html: function (F) { var c = cash(one); K.show('إضافة بند يدوي', K.form(K.input('الخدمة أو الصنف', 'name', { x: 'maxlength="200"' }), K.drop('المجموعة', 'grp', Object.keys(GRP).map(function (g) { return [g, GRP[g]]; })), K.number('العدد', 'qty', { h: 1 }), K.number('سعر الوحدة', 'price', { h: 1, u: 'ج.م' }), c ? '' : K.choice('من يتحمله', 'bearer', BEARER), K.area('سبب الإضافة اليدوية', 'reason'), K.auto('سجّله', K.S.b.me.name)), { ok: 'إرسال للاعتماد', foot: 'لا يدخل البند في الحساب قبل اعتماد شخص ثانٍ من حسابات المرضى. خدمة بلا سعر لا تُسجَّل.' }); },
          save: function (F) { return F.name.trim().length < 2 ? 'اكتب اسم الخدمة أو الصنف' : !F.grp ? 'اختر المجموعة' : !String(F.price).trim() ? 'اكتب السعر. خدمة بلا سعر لا تُسجَّل' : F.reason.trim().length < 3 ? 'اكتب سبب الإضافة' : ['manual', { account: F.account, name: F.name, grp: F.grp, qty: F.qty, price: F.price, bearer: F.bearer, reason: F.reason }, 'أُرسل البند للاعتماد']; } },
        item: { open: function (id) { var l = lineBy(id); return { account: one.id, l: l, bearer: l.bearer, reason: '', fix: !l.reversed && !l.reverses && !l.corrects && l.state === 'on' }; },
          html: function (F) { var l = F.l, can = F.fix && !cash(one); K.show(esc(l.name), detail(l) + (can ? K.form(K.choice('من يتحمله', 'bearer', BEARER), K.area('سبب التغيير', 'reason')) : ''), { ok: can ? 'حفظ' : '', second: F.fix ? K.btn('f:correct', l.amount == null ? 'تحديد المبلغ' : 'تصحيح المبلغ', 'outline', l.id) : null, foot: 'لا يُحذف أي بند. كل تغيير يُسجَّل باسم من أجراه ووقته.' }); },
          save: function (F) { return F.bearer === F.l.bearer ? 'لم يتغيّر من يتحمله' : F.reason.trim().length < 3 ? 'اكتب سبب التغيير' : ['bearer', { account: F.account, line: F.l.id, bearer: F.bearer, reason: F.reason }, 'تم الحفظ']; } },
        correct: { open: function (id) { var l = lineBy(id), net = one.lines.filter(function (k) { return k.corrects === l.id && k.state === 'on'; }).reduce(function (a, k) { return a + Math.round(k.amount * 100); }, Math.round((l.amount || 0) * 100)) / 100; return { account: one.id, l: l, net: net, none: l.amount == null && !net, amount: '', reason: '' }; },
          html: function (F) { K.show(F.none ? 'تحديد المبلغ' : 'تصحيح المبلغ', K.form(K.auto('البند', F.l.name), K.auto('المبلغ الحالي', F.none ? 'بلا سعر' : egp(F.net), 1), K.number('المبلغ الصحيح', 'amount', { h: 1, u: 'ج.م' }), K.area('السبب', 'reason')), { ok: 'إرسال للاعتماد', foot: 'يبقى البند كما هو، ويُضاف بند جديد بالفرق بعد اعتماد شخص ثانٍ من حسابات المرضى.' }); },
          save: function (F) { return !String(F.amount).trim() ? 'اكتب المبلغ الصحيح' : F.reason.trim().length < 3 ? 'اكتب السبب' : ['correct', { account: F.account, line: F.l.id, amount: F.amount, reason: F.reason }, 'أُرسل التصحيح للاعتماد']; } },
        decide: { open: function (id) { return { account: one.id, l: lineBy(id), ok: '', note: '' }; },
          html: function (F) { K.show('اعتماد بند', '<h4>' + esc(F.l.name) + '</h4>' + detail(F.l) + K.form(K.choice('القرار', 'ok', { yes: 'اعتماد', no: 'رفض' }, { yes: 'ok', no: 'no' }), K.area('ملاحظة، أو سبب الرفض', 'note')), { ok: 'حفظ القرار' }); },
          save: function (F) { return !F.ok ? 'اختر الاعتماد أو الرفض' : F.ok === 'no' && F.note.trim().length < 3 ? 'اكتب سبب الرفض' : ['decide', { account: F.account, line: F.l.id, ok: F.ok === 'yes', note: F.note }, F.ok === 'yes' ? 'تم الاعتماد' : 'تم الرفض']; } },
        ask: { open: function () { return { account: one.id, amount: one.sums.left > 0 && !one.sums.unsplit ? one.sums.left : '', told: '', note: '' }; },
          html: function (F) { K.show('طلب دفعة', K.form(K.auto('المريض', one.patient), K.number('المبلغ المطلوب', 'amount', { u: 'ج.م' }), K.choice('من أُبلغ', 'told', cash(one) ? { patient: 'المريض', companion: 'المرافق' } : TOLD), K.area('ملاحظة (اختياري)', 'note')), { ok: 'إرسال إلى الخزنة', foot: 'يظهر الطلب لمسؤول خزنة المستشفى ليحصّله ويسجل رقم الإيصال.' }); },
          save: function (F) { return !String(F.amount).trim() ? 'اكتب المبلغ المطلوب' : !F.told ? 'اختر من أُبلغ' : ['ask', { account: F.account, amount: String(F.amount), told: F.told, note: F.note }, 'أُرسل الطلب']; } },
        askCancel: { open: function (id) { return { id: id, account: one.id, reason: '' }; }, html: function (F) { K.show('إلغاء طلب الدفعة', K.kv([['المبلغ', unit(payBy(F.id).amount)]]) + K.form(K.area('السبب', 'reason')), { ok: 'إلغاء الطلب', no: 'رجوع' }); }, save: function (F) { return F.reason.trim().length < 3 ? 'اكتب السبب' : ['ask_cancel', { account: F.account, payment: F.id, reason: F.reason }, 'أُلغي الطلب']; } },
        receive: { open: function (id) { var p = payBy(id); return { id: id, p: p, account: p.account, received: p.amount, method: '', receipt: '', differs: '' }; }, typed: function (F, n, dlg) { var e = n === 'received' && dlg.querySelector('[data-differs]'); if (e) e.innerHTML = differs(F); },
          html: function (F) { K.show('تسجيل إيصال الدفعة', K.form(K.auto('المريض', F.p.patient || one.patient), K.auto('المطلوب', egp(F.p.amount)), K.number('المبلغ المستلم', 'received', { u: 'ج.م' }), K.choice('طريقة الدفع', 'method', METHOD), K.input('رقم الإيصال', 'receipt', { x: 'maxlength="60" autocomplete="off"' })) + '<div data-differs>' + differs(F) + '</div>', { ok: 'تأكيد التحصيل', foot: 'للتسجيل فقط: لا تُرحَّل الدفعة إلى أي خزنة أو وردية.' }); },
          save: function (F) { return !F.method ? 'اختر طريقة الدفع' : !F.receipt.trim() ? 'اكتب رقم الإيصال' : +F.received !== +F.p.amount && F.differs !== 'yes' ? 'المبلغ المستلم غير المطلوب. راجع الرقم أو أكّده' : ['receive', { account: F.account, payment: F.id, received: String(F.received), differs: +F.received !== +F.p.amount, method: F.method, receipt: F.receipt }, 'سُجِّل الإيصال']; } },
        'void': { open: function (id) { var p = payBy(id); return { id: id, p: p, account: p.account, reason: '' }; }, html: function (F) { K.show('إلغاء الإيصال', K.kv([['المريض', F.p.patient], ['الإيصال', F.p.receipt], ['المبلغ', unit(F.p.received)]]) + K.form(K.area('سبب الإلغاء', 'reason')), { ok: 'تأكيد الإلغاء', no: 'رجوع', foot: 'يبقى الإيصال في السجل، ولا يدخل في المدفوع.' }); }, save: function (F) { return F.reason.trim().length < 3 ? 'اكتب سبب الإلغاء' : ['void', { account: F.account, payment: F.id, reason: F.reason }, 'أُلغي الإيصال']; } },
        review: { open: function (id) { var f = fileBy(id); return { account: id, f: f, action: '', told: '', told_at: K.hm(K.now()), note: '' }; }, again: ['action'],
          html: function (F) { var f = F.f, o = {}; Object.keys(REVIEW).forEach(function (k) { if (k !== 'extend' || !cash(f)) o[k] = REVIEW[k]; }); K.show('إجراء · ' + esc(f.patient), K.kv(usedLine(f)) + bar(f.sums.used) + K.form(K.choice('الإجراء', 'action', o), F.action && F.action !== 'ok' ? K.choice('من أُبلغ', 'told', cash(f) ? { patient: 'المريض', companion: 'المرافق' } : TOLD) + K.input('وقت الإبلاغ', 'told_at', { h: 1, x: 'type="time"' }) + K.auto('الموظف', K.S.b.me.name, 1) : '', K.area('ملاحظة (اختياري)', 'note')), { ok: 'حفظ الإجراء', foot: F.action === 'payment' ? 'اكتب المبلغ بعد الحفظ من «الدفعات» داخل الملف.' : '' }); },
          save: function (F) { return !F.action ? 'اختر الإجراء' : (F.action === 'extend' || F.action === 'payment') && !F.told ? 'اختر من أُبلغ' : ['review', { account: F.account, action: F.action, told: F.action === 'ok' ? '' : F.told, told_at: F.told_at, note: F.note }, 'تم الحفظ']; } }
      }
    };
  });

  /* ---------- the setup: super admin only ---------- */
  H.service('case_setup', function () {
    var V = { classes: 'الدرجات', places: 'الغرف', people: 'من يفعل ماذا', rules: 'الأيام والتنبيه' }, SHORT = { one: 'تُحسب يومًا واحدًا', none: 'لا تُحسب يومًا' }, EARLY = { join: 'ضمن اليوم الأول', own: 'يوم منفصل' };
    function cls(b, id) { return (b.classes.find(function (c) { return c.id === id; }) || {}).name; }
    var PRICE = { stay: 'الإقامة في اليوم', companion: 'المرافق في اليوم', day_case: 'الحالة النهارية' }, RULE = { day_start: 'بداية اليوم', leave_hours: 'ساعات يوم الخروج', short_stay: 'الإقامة القصيرة', before_start: 'ما قبل بداية اليوم', alert_percent: 'نسبة التنبيه' };
    var HALF = { share: 'نسبة من سعر يوم الإقامة', own: 'سعر خاص لكل درجة' };
    function ruleText(k, v) { return k === 'short_stay' ? SHORT[v] : k === 'before_start' ? EARLY[v] : v; }
    function logText(l) {
      var a = l.after || {}, b = l.before || {}, n = { rules: RULE, 'class': { name: 'الاسم', active: 'الحالة', stay: PRICE.stay, companion: PRICE.companion, day_case: PRICE.day_case } }[l.what];
      if (n) return (l.what === 'class' ? a.name + ' · ' : '') + Object.keys(n).filter(function (k) { return a[k] !== b[k] && (l.before || a[k] != null && k !== 'active' && k !== 'name'); }).map(function (k) { var f = function (v) { return v == null ? 'بدون' : k === 'active' ? (v ? 'تعمل' : 'متوقفة') : l.what === 'rules' ? ruleText(k, v) : v; }; return n[k] + ': ' + (l.before ? f(b[k]) + ' ← ' : '') + f(a[k]); }).join('، ') + (l.before ? '' : ' (إضافة)');
      if (l.what === 'day_case') return 'حساب الحالة النهارية: ' + [b, a].map(function (x) { return x.day_case === 'share' ? shareText(x.share) : HALF.own; }).join(' ← ');
      if (l.what === 'place') return a.place + ': ' + (b['class'] || 'بدون') + ' ← ' + (a['class'] || 'بدون'); return l.what === 'assign' ? a.duty + ': إضافة ' + a.person : b.duty + ': حذف ' + b.person;
    }
    return {
      rpc: 'case_file_setup', noDay: true, home: 'classes',
      how: function (v) { return v === 'classes' ? '<p>كل درجة لها سعر إقامة وسعر مرافق في اليوم.</p><p><b>الحالة النهارية:</b> ' + (shared(K.S.b) ? 'تُحسب من سعر الإقامة لدرجة الغرفة التي دخلها المريض، بالنسبة المكتوبة. الكسر يبقى بالقروش ولا يُقرَّب.' : 'لها سعر خاص لكل درجة.') + ' الحالة المسجلة بمبلغها لا تتغير.</p><p>الدرجة التي بلا سعر تعطي بنودًا بلا سعر، لا تدخل في الحساب. عند تحديد السعر تأخذه البنود التي بلا سعر.</p><p>السعر الجديد على الأيام التالية فقط. الأيام المسجلة تبقى بسعرها.</p>' : v === 'places' ? '<p>اختر درجة لكل وحدة. إذا اختلف سرير عن وحدته فاختر له درجة خاصة.</p>' : v === 'people' ? '<p>حسابات المرضى: الملفات والبنود وطلب الدفعات. يلزم شخصان على الأقل، لأن البند اليدوي يعتمده شخص آخر.</p><p>خزنة المستشفى: تسجيل رقم الإيصال فقط، ولا ترى بنود الحساب.</p><p>إلى أن تختارهم يرى هذه الشاشات السوبر أدمن فقط.</p>' : '<p>يوم المستشفى يبدأ في الساعة المكتوبة. يوم الخروج يُحسب إذا مرّ على الدخول عدد الساعات المكتوب.</p><p>إذا تغيّرت القاعدة أُعيد حساب الأيام في الملفات المفتوحة، ويظهر الفرق ببنود جديدة.</p>'; },
      view: function (b) {
        var S = K.S, h = K.top('إعدادات الحساب') + K.tabs(V, S.view), x = K.btn('how', 'شرح', 'quiet');
        if (S.view === 'classes') return h + K.list('classes', 'درجات الغرف', b.classes.map(function (c) { return { t: c.name, w: !c.active ? ['متوقفة', ''] : c.stay == null || c.companion == null ? ['ينقصها سعر', 'wait'] : null, k: Object.keys(PRICE).map(function (k) { return [PRICE[k], unit(k === 'day_case' && shared(b) ? c.day_case_now : c[k])]; }), g: K.go('f:cls', 'تعديل', c.id) }; }), 'لا توجد درجات بعد.', x) + (b.rules.day_case ? K.card('حساب الحالة النهارية', K.kv([['الطريقة', shared(b) ? shareText(b.rules.day_case_share) : HALF.own, 1]]) + '<div class="calm-acts">' + K.go('f:dayCase', 'تعديل') + '</div>') : '') + K.foot('f:cls', 'إضافة درجة', 'الخانة الفارغة لا تُحسب.');
        if (S.view === 'places') return h + '<div class="g">' + b.units.map(function (u) { var own = u.beds.filter(function (d) { return d.class_id != null; }); return K.list('u-' + u.id, esc(u.name), [{ t: 'كل الوحدة', p: K.num(u.beds.length, 'سرير واحد', 'سريران', 'أسرّة', 'سريرًا'), w: u.class_id == null ? ['لم تُحدد الدرجة', 'wait'] : null, k: [['الدرجة', cls(b, u.class_id) || 'لم تُحدد']], g: K.go('f:unit', 'اختيار الدرجة', u.id) }].concat(own.map(function (d) { return { t: d.name, p: 'درجة خاصة', k: [['الدرجة', cls(b, d.class_id)]], g: K.go('f:bed', 'تغيير', d.id) }; })), '', u.beds.length ? K.btn('f:bed', 'درجة لسرير', 'quiet', 'u' + u.id) : '').replace(/<span class="calm-u">\d+<\/span>/, ''); }).join('') + '</div>';
        if (S.view === 'people') return h + '<section class="calm-card"><div class="calm-lh"><h3>المهام</h3>' + x + '</div>' + b.duties.map(function (y) { return '<div class="rw"><div><h4>' + esc(y.name) + '</h4></div><div class="st">' + (y.people.length ? '' : K.word('لم يُحدد', 'wait')) + '</div><div class="kv" style="display:block"><div class="chips">' + y.people.map(function (p) { return '<span>' + esc(p.name) + K.icon('drop', 'x', 'حذف ' + esc(p.name)).replace('data-a', 'data-id="' + p.id + '" data-a') + '</span>'; }).join('') + '</div></div><div class="ac">' + K.go('f:person', 'إضافة شخص', y.code) + '</div></div>'; }).join('') + '</section>';
        var r = b.rules; return h + K.card('حساب الأيام والتنبيه', K.kv([[RULE.day_start, r.day_start], ['يوم الخروج يُحسب بعد', r.leave_hours + ' ساعة'], ['إقامة أقصر من ذلك', SHORT[r.short_stay]], ['من دخل قبل بداية اليوم', EARLY[r.before_start]], ['تنبيه الاستهلاك', r.alert_percent + '%']]) + '<div class="calm-acts">' + K.go('f:rules', 'تعديل') + '</div>', x) +
          K.list('log', 'سجل التعديلات', b.log.map(function (l) { return { t: logText(l), p: K.when(l.at) + ' · ' + l.by }; }), 'لا توجد تعديلات.');
      },
      acts: { drop: function (id) { var p; K.S.b.duties.forEach(function (x) { x.people.forEach(function (y) { if (y.id === +id) p = [x.name, y.name]; }); }); K.open('unassign', id + '|' + p.join('|')); } },
      forms: {
        cls: { open: function (id) { var c = id && K.S.b.classes.find(function (x) { return x.id === +id; }); return c ? { id: c.id, name: c.name, stay: c.stay == null ? '' : c.stay, companion: c.companion == null ? '' : c.companion, day_case: c.day_case == null ? '' : c.day_case, active: c.active ? 'yes' : 'no' } : { name: '', stay: '', companion: '', day_case: '', active: 'yes' }; },
          html: function (F) { K.show(F.id ? 'تعديل الدرجة' : 'إضافة درجة', K.form(K.input('اسم الدرجة', 'name', { x: 'maxlength="60"' }), K.number(PRICE.stay, 'stay', { u: 'ج.م' }), K.number(PRICE.companion, 'companion', { u: 'ج.م' }), shared(K.S.b) ? K.auto(PRICE.day_case, shareText(K.S.b.rules.day_case_share)) : K.number(PRICE.day_case, 'day_case', { u: 'ج.م' }), F.id ? K.choice('الحالة', 'active', { yes: 'تعمل', no: 'متوقفة' }, { yes: 'ok' }) : ''), { ok: 'حفظ', foot: 'مبلغ المرافق يشمل الإقامة والوجبات الأساسية. الخانة الفارغة تعني بلا سعر.' }); },
          save: function (F) { return F.name.trim().length < 2 ? 'اكتب اسم الدرجة' : ['class', Object.assign({ id: F.id ? String(F.id) : '', name: F.name, stay: String(F.stay), companion: String(F.companion), active: F.active === 'yes' }, shared(K.S.b) ? {} : { day_case: String(F.day_case) }), 'تم الحفظ']; } },
        dayCase: { open: function () { var r = K.S.b.rules; return { day_case: r.day_case, share: String(r.day_case_share) }; }, again: ['day_case'],
          html: function (F) { K.show('حساب الحالة النهارية', K.form(K.choice('طريقة حساب الحالة النهارية', 'day_case', HALF), F.day_case === 'share' ? K.number('النسبة من سعر يوم الإقامة', 'share', { u: '%' }) : ''), { ok: 'حفظ', foot: F.day_case === 'share' ? 'تُحسب بدرجة الغرفة التي دخلها المريض. الحالات المسجلة بمبلغها لا تتغير.' : 'اكتب سعر الحالة النهارية داخل كل درجة. الدرجة التي بلا سعر لا تُحسب.' }); },
          save: function (F) { return F.day_case === 'share' && !/^\s*\d+\s*$/.test(F.share) ? 'اكتب النسبة من 1 إلى 100' : ['day_case', { day_case: F.day_case, share: String(F.share).trim() }, 'تم الحفظ']; } },
        unit: { open: function (id) { var u = K.S.b.units.find(function (x) { return x.id === +id; }); return { unit_id: u.id, name: u.name, class_id: u.class_id == null ? '' : u.class_id }; }, html: function (F) { K.show('درجة الوحدة', K.form(K.auto('الوحدة', F.name), pick()), { ok: 'حفظ' }); }, save: function (F) { return ['place', { unit_id: String(F.unit_id), class_id: String(F.class_id) }, 'تم الحفظ']; } },
        bed: { open: function (id) { var u, d; K.S.b.units.forEach(function (x) { if ('u' + x.id === String(id)) u = x; x.beds.forEach(function (y) { if (y.id === +id) { u = x; d = y; } }); }); return { u: u, fixed: d, bed_id: d ? d.id : '', class_id: d ? d.class_id : '' }; }, html: function (F) { K.show('درجة لسرير', K.form(K.auto('الوحدة', F.u.name), F.fixed ? K.auto('السرير', F.fixed.name) : K.drop('السرير', 'bed_id', F.u.beds.map(function (d) { return [d.id, d.name]; })), pick()), { ok: 'حفظ', foot: 'اترك الدرجة فارغة ليعود السرير إلى درجة وحدته.' }); }, save: function (F) { return !F.bed_id ? 'اختر السرير' : ['place', { bed_id: String(F.bed_id), class_id: String(F.class_id == null ? '' : F.class_id) }, 'تم الحفظ']; } },
        person: { open: function (c) { return { duty: c, admin_id: '' }; }, html: function (F) { var x = K.S.b.duties.find(function (y) { return y.code === F.duty; }); K.show('إضافة شخص', K.form(K.auto('المهمة', x.name), K.drop('الشخص', 'admin_id', K.S.b.people.filter(function (p) { return !x.people.some(function (y) { return y.admin_id === p.id; }); }).map(function (p) { return [p.id, p.name]; }))), { ok: 'إضافة', foot: 'تظهر حسابات هذا الفرع فقط.' }); }, save: function (F) { return F.admin_id ? ['assign', { duty: F.duty, admin_id: F.admin_id }, 'تمت الإضافة'] : 'اختر الشخص'; } },
        unassign: { open: function (id) { var p = id.split('|'); return { id: p[0], duty: p[1], who: p[2] }; }, html: function (F) { K.show('حذف من المهمة', K.kv([['المهمة', F.duty], ['الشخص', F.who]]), { ok: 'حذف' }); }, save: function (F) { return ['unassign', { id: F.id }, 'تم الحذف']; } },
        rules: { open: function () { var r = K.S.b.rules; return { day_start: r.day_start, leave_hours: r.leave_hours, short_stay: r.short_stay, before_start: r.before_start, alert_percent: r.alert_percent }; },
          html: function () { K.show('حساب الأيام والتنبيه', K.form(K.input('بداية يوم المستشفى', 'day_start', { h: 1, x: 'type="time"' }), K.number('يوم الخروج يُحسب بعد', 'leave_hours', { h: 1, u: 'ساعة' }), K.choice('إقامة أقصر من ذلك', 'short_stay', SHORT), K.choice('من دخل قبل بداية اليوم: الساعات قبلها', 'before_start', EARLY), K.number('تنبيه الاستهلاك عند', 'alert_percent', { u: '%' })), { ok: 'حفظ', foot: 'يُعاد حساب الأيام في الملفات المفتوحة، ويظهر الفرق ببنود جديدة.' }); },
          save: function (F) { return ['rules', { day_start: F.day_start, leave_hours: String(F.leave_hours), short_stay: F.short_stay, before_start: F.before_start, alert_percent: String(F.alert_percent) }, 'تم الحفظ']; } }
      }
    };
    function pick() { return K.drop('الدرجة', 'class_id', K.S.b.classes.filter(function (c) { return c.active; }).map(function (c) { return [c.id, c.name]; })); }
  });

  function start() { return H.start(host, { code: 'case_file', branch: opts.branch, name: opts.name, title: 'ملفات الحالات', back: opts.back || opts.close, close: opts.close }); }
  /* h: where to draw · o.branch, o.name · o.stay: open this stay's file at once · o.back: the bed board · o.close: ✕ */
  w.SSMPDCaseFile = { render: function (h, o) { host = h; opts = o; one = cur = seen = tried = null; q = ''; stay = o.stay || null; return start(); } };
})(window);
