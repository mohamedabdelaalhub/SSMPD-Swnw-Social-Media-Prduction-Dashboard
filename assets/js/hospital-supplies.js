/* Cleaning supplies of a hospital (request 94, pictures approved 2026-12-29): receiving · issue · rooms · use. Frame: hospital-ops-kit.js. Every rule, right and price is on the
   server (20261230200000_hospital_cleaning_supplies.sql): a person without the accounts duty receives no price at all. */
(function (w) {
  'use strict';
  var PAY = { bill: 'على المريض', service: 'ضمن الخدمة' };
  function item(K, id) { return K.S.b.items.find(function (i) { return String(i.id) === String(id); }); }
  function q(K, v, u) { return K.n(v) + ' ' + u; }
  function my(v) { return v ? v.slice(5, 7) + '/' + v.slice(0, 4) : '—'; }
  function names(l) { return l.map(function (x) { return [x.id, x.name]; }); }
  function cert(K, i) { return !i.needs_certificate ? ['شهادة الأمان', 'غير مطلوبة'] : ['شهادة الأمان', K.see(i.certificate, 'مرفقة'), 'html']; }
  function monthName(m) { return new Date(m + '-15T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', year: 'numeric' }); }
  function low(K) { return K.S.b.items.filter(function (i) { return i.low; }); }
  function ask(K, i) { return i.request ? '' : K.can('issue') ? K.go('request', 'رفع طلب توريد', i.id) : ''; }
  function none(K) { return !K.S.b.items.length ? '<section class="calm-card calm-empty">' + K.cir('drop') + '<b>لا توجد أصناف بعد</b>' + (K.can('setup') ? 'أضف الأصناف من «المزيد» ثم «الأصناف».' : 'يضيفها مسؤول المخزن.') + '</section>' : ''; }

  function stock(K) {
    var b = K.S.b, need = b.items.filter(function (i) { return i.needs_certificate && !i.certificate; }), miss = need.filter(function (i) { return i.received; })[0], l = K.more('in', b.receipts), soon = b.items.filter(function (i) { return i.soon; }).length;
    return none(K) || K.two(miss && K.note('wait', 'flask', miss.name, 'بلا شهادة أمان', 'شهادة الأمان الكيميائي مطلوبة عند أول توريد.', K.can('receive') ? K.go('certificate', 'إرفاق الشهادة', miss.id) : ''),
      K.hero({ l: 'أصناف بالمخزن', n: b.items.length, how: 'how-in', parts: [[soon, b.settings.supplies_expiry_days == null ? 'منتهي الصلاحية' : 'قرب انتهاء الصلاحية', 'wait'], [low(K).length, 'تحت حد الطلب', 'no']] })) +
      K.list('آخر التوريدات', b.receipts.length, l.rows.map(function (r) { var i = item(K, r.item) || {}, no = i.needs_certificate && !i.certificate;
        return { t: r.name, p: r.supplier + ' · ' + K.when(r.at), w: no ? ['الشهادة ناقصة', 'wait'] : ['مكتمل', 'ok'], k: [['الكمية', q(K, r.qty, r.unit)], ['التشغيلة', r.batch || '—'], ['الصلاحية', my(r.expiry)], cert(K, i)], g: no && K.can('receive') ? K.go('certificate', 'إرفاق الشهادة', r.item) : '' }; }), l.x) +
      (K.can('receive') ? K.foot('receive', 'استلام توريد', 'يُسجَّل الاستلام هنا، ثم يدخله أمين المخزن في مخزن النظافة.') : '');
  }
  function issue(K) {
    var b = K.S.b, f = low(K)[0], l = K.more('out', b.issues);
    return none(K) || K.two(f && K.note('no', 'warn', f.name, 'تحت حد الطلب', 'المتبقي ' + q(K, f.left, f.unit) + ' · الحد الأدنى ' + q(K, f.minimum, f.unit) + (f.request ? ' · رُفع طلب توريد' : ''), ask(K, f)), K.hero({ l: 'صُرف اليوم', n: b.issues.length, u: 'مرات', how: 'how-out' })) +
      K.list('الصرف اليوم', b.issues.length, l.rows.map(function (r) { var i = item(K, r.item) || {}; return { t: r.name, p: r.place + ' · ' + K.when(r.at), w: i.low ? ['تحت حد الطلب', 'no'] : ['تم الصرف', 'ok'], k: [['الكمية', q(K, r.qty, r.unit)], ['العامل المستلم', r.worker], ['المتبقي', K.n(i.left)]], g: i.low ? ask(K, i) : '' }; }), l.x, 'لم يُصرف شيء اليوم.') +
      (K.can('issue') ? K.foot('issue', 'صرف لقسم') : '');
  }
  function rooms(K) {
    var b = K.S.b, seen = {}; b.rooms.forEach(function (r) { seen[r.stay] = 1; });
    return K.hero({ l: 'غرف استلمت اليوم', n: Object.keys(seen).length, u: 'من ' + b.stays.length, p: 'العدد من المرضى الموجودين الآن', how: 'how-room' }) +
      K.list('مستلزمات الغرفة', b.rooms.length, b.rooms.map(function (r) { return { t: r.place, p: (r.patient ? r.patient + ' · ' : '') + K.when(r.at), w: ['تم الصرف', 'ok'], k: [['الأصناف', r.lines.map(function (x) { return x.name + ' ' + K.n(x.qty); }).join(' · '), 1], ['العامل', r.worker]], g: K.can('fix') && K.S.b.room_lines.some(function (m) { return m.visit === r.visit; }) ? K.go('fixes', 'تصحيح الصرف', r.visit) : '', q: K.can('accounts') ? K.btn('bill', 'بنود الفاتورة', 'quiet', r.stay) : '' }; }), '', 'لم يُصرف لأي غرفة اليوم.') +
      (K.can('room') ? K.foot('room', 'صرف لغرفة', 'تُخصم الأصناف من مخزن النظافة.') : '');
  }
  function use(K) {
    var b = K.S.b, i = item(K, b.use.item); if (!i) return none(K);
    function over(r) { return r.standard > 0 && r.used > r.standard ? Math.round((r.used / r.standard - 1) * 100) : r.standard === 0 && r.used > 0 ? 100 : 0; }
    var worst = b.use.rows.filter(function (r) { return r.standard != null && over(r) > 0; }).sort(function (x, y) { return over(y) - over(x); })[0];
    var months = [], t = K.now(); for (var n = 0; n < 6; n++) { var m = K.day(t).slice(0, 7), y = +m.slice(0, 4), z = +m.slice(5) - 1 - n; months.push(new Date(Date.UTC(y, z, 15)).toISOString().slice(0, 7)); }
    function pick(l, name, o, v) { return '<label class="fl h">' + l + '<select data-f="' + name + '">' + o.map(function (x) { return '<option value="' + K.esc(x[0]) + '"' + (String(x[0]) === String(v) ? ' selected' : '') + '>' + K.esc(x[1]) + '</option>'; }).join('') + '</select></label>'; }
    return K.two(worst && K.note('wait', 'drop', worst.place, 'أعلى من المعياري بنسبة ' + over(worst) + '%', i.name + ' · ' + monthName(b.use.month), K.go('tab', 'مراجعة الصرف', 'issue')),
      K.card('طريقة المقارنة', '<div class="f">' + pick('الصنف', 'use_item', b.items.map(function (x) { return [x.id, x.name]; }), i.id) + pick('الشهر', 'use_month', months.map(function (x) { return [x, monthName(x)]; }), b.use.month) + '</div><p>الكمية المعيارية لكل دور إعداد قابل للتعديل.</p>')) +
      K.list('الفعلي مقابل المعياري', i.unit, b.use.rows.map(function (r) { var o = over(r); return { t: r.place, w: r.standard == null ? ['بلا كمية معيارية', ''] : o ? ['أعلى +' + o + '%', 'wait'] : ['ضمن المعياري', 'ok'], k: [['الفعلي', K.n(r.used)], ['المعياري', K.n(r.standard)]] }; }), K.can('setup') ? K.btn('standard', 'الكمية المعيارية') : K.btn('how-use', 'شرح'), 'لم يُصرف هذا الصنف في الشهر المختار، ولا كمية معيارية له.');
  }
  /* accounts: who pays, per item */
  function payer(K) {
    var l = K.S.b.items.filter(function (i) { return i.for_room; }), e = K.S.edit = K.S.edit || {};
    return '<section class="calm-card"><div class="calm-lh"><h3>الأصناف ' + K.u(l.length) + '</h3>' + K.btn('how-pay', 'شرح') + '</div>' + (l.length ? l.map(function (i) {
      var v = e[i.id] || (e[i.id] = { payer: i.payer || '', price: i.price == null ? '' : String(i.price) });
      return '<div class="ck"><div><h4>' + K.esc(i.name) + '</h4><p>صُرف اليوم ' + K.n(i.today) + '</p><label class="fl">سعر البيع<span class="un"><input data-f="price:' + i.id + '" inputmode="decimal" value="' + K.esc(v.price) + '" placeholder="لم يُحدد"><small>ج.م</small></span></label></div><div class="ch" data-ch="payer:' + i.id + '">' +
        ['bill', 'service'].map(function (k) { return '<button type="button" data-v="' + k + '" aria-pressed="' + (v.payer === k) + '">' + PAY[k] + '</button>'; }).join('') + '</div></div>';
    }).join('') : '<div class="calm-empty">لا توجد أصناف للغرف. يحددها مسؤول المخزن من «الأصناف».</div>') + '</section><p class="err" data-pay-err role="alert" hidden></p>' + (l.length ? K.foot('payer-save', 'حفظ الاختيار', 'يُطبَّق على ما يُصرف بعد الحفظ.') : '');
  }

  var W = {
    receive: function (K, F) { var i = item(K, F.item) || {}; return { t: 'استلام توريد', b: K.form(K.input('المورد', 'supplier', { list: K.S.b.suppliers }), K.drop('الصنف', 'item', names(K.S.b.items)), K.input('الكمية', 'qty', { h: 1, num: 1 }), K.auto('الوحدة', i.unit || '—', 1), K.input('رقم التشغيلة' + (i.needs_batch ? '' : ' (إن وُجد)'), 'batch', { h: 1, x: 'maxlength="60"' }), K.input('تاريخ الصلاحية', 'expiry', { h: 1, x: 'type="month"' }), i.needs_certificate && !i.certificate ? K.file('شهادة الأمان الكيميائي', 'certificate', 'مطلوبة لأول توريد فقط') : ''), ok: 'حفظ الاستلام', a: 'receive-save' }; },
    certificate: function (K, F) { return { t: 'شهادة الأمان الكيميائي', b: K.form(K.auto('الصنف', item(K, F.item).name), K.file('الشهادة', 'certificate')), ok: 'حفظ الشهادة', a: 'certificate-save' }; },
    request: function (K, F) { var i = item(K, F.item); return { t: 'رفع طلب توريد', b: K.form(K.auto('الصنف', i.name), K.auto('المتبقي', q(K, i.left, i.unit), 1), K.input('الكمية المطلوبة', 'qty', { h: 1, num: 1, u: i.unit })), ok: 'رفع الطلب', a: 'request-save', p: 'يُغلق الطلب وحده عند استلام الصنف.' }; },
    issue: function (K, F) { var i = item(K, F.item), v = K.val(F.qty), left = i ? K.n(Math.round((i.left - (v || 0)) * 1000) / 1000) : '—'; return { t: 'صرف لقسم', b: K.form(K.drop('القسم أو الدور المستلم', 'place', K.S.b.issue_places.map(function (x) { return [x, x]; })), K.drop('الصنف', 'item', names(K.S.b.items)), K.input('الكمية', 'qty', { h: 1, num: 1, u: i ? i.unit : '' }), K.auto('المتبقي بعد الصرف', left, 1, 'left'), K.input('اسم العامل المستلم', 'worker', { list: K.S.b.workers })), out: { left: left }, ok: 'تأكيد الصرف', a: 'issue-save', p: 'يُخصم من مخزن النظافة.' }; },
    room: function (K, F) { var l = K.S.b.items.filter(function (i) { return i.for_room; }); return { t: 'صرف لغرفة', b: K.form(K.drop('الغرفة', 'stay', K.S.b.stays.map(function (s) { return [s.id, s.place + (s.patient ? ' · ' + s.patient : '')]; }))) + '<div>' + (l.length ? l.map(function (i) { return K.count(i.name, 'n' + i.id, 'المتبقي ' + q(K, i.left, i.unit)); }).join('') : '<p>لا توجد أصناف للغرف بعد.</p>') + '</div>' + K.form(K.input('العامل', 'worker', { list: K.S.b.workers })), ok: 'حفظ الصرف', a: 'room-save', off: !l.length }; },
    bill: function (K, F) {
      var l = K.S.b.charges.filter(function (c) { return c.stay === F.stay; }), first = l[0] || {}, sum = l.reduce(function (s, c) { return s + (c.payer === 'bill' && c.price != null ? c.price * c.qty : 0); }, 0);
      return { t: 'فاتورة ' + (first.place || ''), b: '<div>' + (l.map(function (c) { return K.row({ t: c.name, p: K.n(c.qty) + ' × ' + K.money(c.price), w: c.payer ? [PAY[c.payer], c.payer === 'bill' ? 'ink' : ''] : ['لم تحدده الحسابات', 'wait'], k: [['يضاف إلى الفاتورة', c.payer === 'service' ? K.money(0) : c.payer ? K.money(c.price == null ? null : c.price * c.qty) : '—']] }); }).join('') || '<p>لا توجد بنود.</p>') + '</div>' + (l.length ? kvSum(K, sum) : ''), ok: 'إضافة إلى الفاتورة', a: 'none', off: 1, no: 'رجوع', p: 'الخطوة القادمة: تُضاف البنود عند بناء فاتورة الإقامة. حتى ذلك الوقت تبقى محفوظة هنا دون أي قيد.' };
    },
    items: function (K) { return { t: 'الأصناف', b: '<div>' + (K.S.b.items.map(function (i) { return K.row({ t: i.name, p: i.unit + (i.for_room ? ' · للغرف' : ''), w: i.low ? ['تحت حد الطلب', 'no'] : ['المتبقي ' + K.n(i.left), ''], k: [['الحد الأدنى', K.n(i.minimum)], ['في المخازن', i.linked ? 'مربوط' : 'غير مربوط']], q: K.btn('item', 'تعديل', 'quiet', i.id) }); }).join('') || '<p>لا توجد أصناف بعد.</p>') + '</div>', ok: 'إضافة صنف', a: 'item', no: 'رجوع' }; },
    item: function (K, F) { var yn = [['true', 'نعم'], ['false', 'لا']]; return { t: F.id ? 'تعديل صنف' : 'إضافة صنف', b: K.form(K.input('اسم الصنف', 'name'), K.input('الوحدة', 'unit', { h: 1, x: 'maxlength="30"' }), K.input('الحد الأدنى', 'minimum', { h: 1, num: 1 }), K.choice('شهادة الأمان الكيميائي مطلوبة', 'needs_certificate', yn), K.choice('التشغيلة والصلاحية مطلوبتان', 'needs_batch', yn), K.choice('يُصرف لغرف المرضى', 'for_room', yn), K.S.b.stock_items.length ? K.drop('نفس الصنف في المخازن (اختياري)', 'stock_item', names(K.S.b.stock_items)) : ''), ok: 'حفظ الصنف', a: 'item-save', na: 'items', no: 'رجوع' }; },
    store: function (K) { return { t: 'مخزن النظافة', b: K.form(K.drop('المخزن', 'store', names(K.S.b.stores))), ok: 'حفظ', a: 'store-save', p: 'مخازن هذا المستشفى فقط. لا يتغير المخزن بعد تسجيل أول حركة فيه.' }; },
    standard: function (K, F) { var r = K.S.b.use.rows.find(function (x) { return x.place === F.place; }); return { t: 'الكمية المعيارية في الشهر', b: K.form(K.auto('الصنف', item(K, K.S.b.use.item).name), K.drop('القسم أو الدور', 'place', K.S.b.issue_places.map(function (x) { return [x, x]; })), K.input('الكمية المعيارية', 'qty', { num: 1, u: item(K, K.S.b.use.item).unit })), ok: 'حفظ', a: 'standard-save', p: r && r.standard != null ? 'الحالية: ' + K.n(r.standard) : 'خانة فارغة = بلا كمية معيارية.' }; },
    waiting: function (K) { var T = { receipt: 'استلام', issue: 'صرف لقسم', room: 'صرف لغرفة' }; return { t: 'حركات تنتظر المخازن', b: '<p>كل استلام أو صرف هنا يحتاج حركة في «المخازن». بعد إدخالها هناك اضغط «سُجِّلت»، حتى لا تُحسب مرتين.</p><div>' + (K.S.b.waiting.map(function (m) { return K.row({ t: m.name + ' · ' + q(K, m.qty, m.unit), p: T[m.kind] + ' · ' + (m.place || m.supplier) + ' · ' + K.when(m.at), w: m.linked ? ['تنتظر', 'wait'] : ['الصنف غير مربوط', ''], g: m.linked ? K.go('stored', 'سُجِّلت', m.id) : '', q: K.can('setup') && m.kind !== 'room' ? K.btn('cancel', 'إلغاء الحركة', 'quiet', m.id) : '' }); }).join('') || '<p>لا توجد حركات منتظرة.</p>') + '</div>' }; },
    fixes: function (K, F) { var l = K.S.b.room_lines.filter(function (m) { return !F.visit || m.visit === F.visit; }); return { t: 'تصحيح صرف الغرف', b: '<div>' + (l.map(function (m) { return K.row({ t: m.name + ' · ' + q(K, m.qty, m.unit), p: m.place + (m.patient ? ' · ' + m.patient : '') + ' · ' + K.when(m.at), k: [['العامل', m.worker]], g: K.go('fix', 'تصحيح', m.id) }); }).join('') || '<p>لا توجد بنود يمكن تصحيحها.</p>') + '</div>' }; },
    fix: function (K, F) { var m = K.S.b.room_lines.find(function (x) { return x.id === F.id; }), l = K.S.b.stays.map(function (s) { return [s.id, s.place + (s.patient ? ' · ' + s.patient : '')]; }); if (!l.some(function (s) { return s[0] === m.stay; })) l.unshift([m.stay, m.place + ' · ' + (m.patient || '')]);
      return { t: 'تصحيح بند', b: K.form(K.auto('المسجل', m.name + ' · ' + q(K, m.qty, m.unit) + ' · ' + m.place), K.drop('الغرفة الصحيحة', 'stay', l), K.input('الكمية الصحيحة', 'qty', { num: 1, u: m.unit }), K.area('سبب التصحيح', 'reason')), ok: 'حفظ التصحيح', a: 'fix-save', na: 'fixes', no: 'رجوع', p: 'اكتب 0 إذا لم يُصرف شيء. البند الخطأ يُلغى ويبقى في السجل باسم من صححه.' }; },
    cancel: function (K, F) { var m = K.S.b.waiting.find(function (x) { return x.id === F.id; }); return { t: 'إلغاء حركة', b: K.form(K.auto('الحركة', m.name + ' · ' + q(K, m.qty, m.unit)), K.area('سبب الإلغاء', 'reason')), ok: 'تأكيد الإلغاء', a: 'cancel-save', no: 'رجوع', na: 'waiting' }; }
  };
  function kvSum(K, v) { return K.kv([['الإجمالي على المريض', K.money(v), 1]]); }
  function need(K, F, l) { for (var i = 0; i < l.length; i++) if (!String(F[l[i][0]] == null ? '' : F[l[i][0]]).trim()) return K.fail(l[i][1]); return true; }
  function qty(K, F, t) { var v = K.val(F.qty); return v > 0 ? String(v) : (K.fail(t || 'اكتب الكمية'), 0); }
  function opt(K, v, t) { if (!String(v || '').trim()) return ''; var x = K.val(v); return isNaN(x) ? (K.fail(t), null) : String(x); }

  var GO = {
    receive: function (K) { K.win({}, W.receive); }, certificate: function (K, id) { K.win({ item: id }, W.certificate); }, request: function (K, id) { K.win({ item: id }, W.request); }, issue: function (K) { K.win({}, W.issue); }, room: function (K) { K.win({}, W.room); }, bill: function (K, id) { K.win({ stay: id }, W.bill); }, none: function () {},
    'receive-save': function (K, id, F) { var i = item(K, F.item), v; if (!need(K, F, [['supplier', 'اكتب اسم المورد'], ['item', 'اختر الصنف']]) || !(v = qty(K, F))) return; if (i.needs_batch && !need(K, F, [['batch', 'اكتب رقم التشغيلة'], ['expiry', 'اكتب تاريخ الصلاحية']])) return; K.act('receive', { supplier: F.supplier, item: F.item, qty: v, batch: F.batch, expiry: F.expiry, certificate: F.certificate }, 'تم تسجيل الاستلام'); },
    'certificate-save': function (K, id, F) { if (!F.certificate) return K.fail('أرفق الشهادة'); K.act('certificate', { item: F.item, certificate: F.certificate }, 'تم إرفاق الشهادة'); },
    'request-save': function (K, id, F) { var v = qty(K, F); if (v) K.act('request', { item: F.item, qty: v }, 'رُفع طلب التوريد'); },
    'issue-save': function (K, id, F) { var v; if (!need(K, F, [['place', 'اختر القسم أو الدور'], ['item', 'اختر الصنف']]) || !(v = qty(K, F)) || !need(K, F, [['worker', 'اكتب اسم العامل المستلم']])) return; K.act('issue', { place: F.place, item: F.item, qty: v, worker: F.worker }, 'تم الصرف'); },
    'room-save': function (K, id, F) { var l = K.S.b.items.filter(function (i) { return F['n' + i.id] > 0; }).map(function (i) { return { item: i.id, qty: String(F['n' + i.id]) }; }); if (!need(K, F, [['stay', 'اختر الغرفة']])) return; if (!l.length) return K.fail('اختر صنفًا واحدًا على الأقل'); if (!need(K, F, [['worker', 'اكتب اسم العامل']])) return; K.act('room', { stay: F.stay, worker: F.worker, lines: l }, 'تم الصرف'); },
    payer: function (K) { K.dlg.close(); K.S.edit = null; K.S.title = 'مستلزمات الغرفة: على من؟'; K.show('payer'); },
    back: function (K) { if (K.S.view === 'payer') { K.S.edit = null; K.S.title = ''; K.show('rooms'); } else K.leave(); },
    'payer-save': function (K) {
      var bad = '', l = Object.keys(K.S.edit).map(function (id) { var e = K.S.edit[id], v = String(e.price).trim() ? K.val(e.price) : ''; if (v !== '' && isNaN(v)) bad = item(K, id).name; return { item: id, payer: e.payer, price: String(v) }; }), x = K.root.querySelector('[data-pay-err]');
      if (bad) { x.textContent = 'اكتب السعر بالأرقام: ' + bad; x.hidden = false; return; } K.act('payer', { items: l }, 'تم حفظ الاختيار', function () { K.S.edit = null; K.paint(); });
    },
    items: function (K) { K.win({}, W.items); }, item: function (K, id) { var i = id && item(K, id), F = i ? { id: i.id, name: i.name, unit: i.unit, minimum: i.minimum == null ? '' : i.minimum, stock_item: i.stock_item || '' } : { name: '', unit: '', minimum: '', stock_item: '' }; ['needs_certificate', 'needs_batch', 'for_room'].forEach(function (k) { F[k] = String(!!(i && i[k])); }); K.win(F, W.item); },
    'item-save': function (K, id, F) { if (!need(K, F, [['name', 'اكتب اسم الصنف'], ['unit', 'اكتب الوحدة']])) return; var m = opt(K, F.minimum, 'اكتب الحد الأدنى بالأرقام'); if (m == null) return; K.act('item', { id: F.id, name: F.name, unit: F.unit, minimum: m, needs_certificate: F.needs_certificate, needs_batch: F.needs_batch, for_room: F.for_room, stock_item: F.stock_item }, 'تم حفظ الصنف'); },
    store: function (K) { K.win({ store: K.S.b.store || '' }, W.store); }, 'store-save': function (K, id, F) { if (need(K, F, [['store', 'اختر المخزن']])) K.act('store', { store: F.store }, 'تم حفظ المخزن'); },
    standard: function (K) { K.win({}, W.standard); }, 'standard-save': function (K, id, F) { if (!need(K, F, [['place', 'اختر القسم أو الدور']])) return; var v = opt(K, F.qty, 'اكتب الكمية المعيارية بالأرقام'); if (v == null) return; K.act('standard', { item: K.S.b.use.item, place: F.place, qty: v }, 'تم الحفظ'); },
    fixes: function (K, id) { K.win({ visit: id || '' }, W.fixes); }, fix: function (K, id) { var m = K.S.b.room_lines.find(function (x) { return x.id === id; }); K.win({ id: id, stay: m.stay, qty: String(m.qty), reason: '' }, W.fix); },
    'fix-save': function (K, id, F) { var v = K.val(F.qty); if (!F.stay) return K.fail('اختر الغرفة الصحيحة'); if (isNaN(v)) return K.fail('اكتب الكمية الصحيحة'); if (String(F.reason || '').trim().length < 3) return K.fail('اكتب سبب التصحيح'); K.act('room_fix', { id: F.id, stay: F.stay, qty: String(v), reason: F.reason }, 'تم التصحيح'); },
    waiting: function (K) { K.win({}, W.waiting); }, stored: function (K, id) { K.act('stored', { id: id }, 'تم'); }, cancel: function (K, id) { K.win({ id: id }, W.cancel); }, 'cancel-save': function (K, id, F) { if (String(F.reason || '').trim().length < 3) return K.fail('اكتب سبب الإلغاء'); K.act('cancel', { id: F.id, reason: F.reason }, 'تم الإلغاء'); },
    'how-in': function (K) { K.info('شرح', ['«المتبقي» = رصيد مخزن النظافة في المخازن + ما سُجِّل هنا ولم يدخل المخازن بعد.', 'شهادة الأمان الكيميائي تُرفق مرة واحدة عند أول توريد للصنف الذي يحتاجها.', 'الصنف تحت حد الطلب عندما يصل المتبقي إلى الحد الأدنى. الصنف بلا حد أدنى لا ينبّه.']); },
    'how-out': function (K) { K.info('شرح', ['يُسجَّل القسم أو الدور، والصنف، والكمية، واسم العامل المستلم.', 'لا تُصرف كمية أكبر من المتبقي.']); },
    'how-room': function (K) { K.info('شرح', ['ما يُصرف لغرفة يُسجَّل على المريض الموجود فيها الآن.', 'الحسابات تحدد لكل صنف: على المريض أو ضمن الخدمة. العامل لا يرى أي سعر.', 'الصرف الخطأ يصححه رئيس التمريض بسبب مكتوب، قبل تسجيل الحركة في المخازن.']); },
    'how-use': function (K) { K.info('شرح', ['مقارنة ما صُرف لكل قسم أو دور في الشهر بالكمية المعيارية. ما يُصرف لغرف المرضى لا يدخل في المقارنة.']); },
    'how-pay': function (K) { K.info('شرح', ['«على المريض»: يُضاف البند إلى فاتورته. «ضمن الخدمة»: يظهر البند دون مبلغ.', 'الاختيار يُطبَّق على ما يُصرف بعد الحفظ. بند صُرف قبل أول اختيار يأخذ أول اختيار.', 'لا يُضاف أي مبلغ إلى فاتورة أو حساب قبل بناء فاتورة الإقامة.']); }
  };
  w.SSMPDHospOps.supplies = { render: function (host, o) {
    return w.SSMPDHospKit.screen(host, o, { service: 'supplies', title: 'مستلزمات النظافة', tabs: [['stock', 'التوريد'], ['issue', 'الصرف'], ['rooms', 'الغرف'], ['use', 'الاستهلاك']], sub: { payer: 1 },
      view: { stock: stock, issue: issue, rooms: rooms, use: use, payer: payer }, go: GO, query: function (K) { return { use_item: K.S.use_item, use_month: K.S.use_month }; },
      change: function (K, k, v) { K.S[k] = v; K.load(); }, type: function (K, k, v) { if (/^price:/.test(k)) { K.S.edit[k.slice(6)].price = v; K.root.querySelector('[data-pay-err]').hidden = true; } }, pick: function (K, k, v) { if (/^payer:/.test(k)) { K.S.edit[k.slice(6)].payer = v; K.root.querySelectorAll('[data-ch="' + k + '"] button').forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.v === v); }); } },
      more: [['payer', 'مستلزمات الغرفة: على من؟', 'accounts'], ['items', 'الأصناف', 'setup'], ['fixes', 'تصحيح صرف الغرف', 'fix'], ['waiting', 'حركات تنتظر المخازن', 'stock'], ['store', 'مخزن النظافة', 'setup']] });
  } };
})(window);
