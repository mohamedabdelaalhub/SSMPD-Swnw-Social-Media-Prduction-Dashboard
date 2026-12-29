/* Medical and other waste of a hospital (request 95, pictures approved 2026-12-29): collecting with one label code for each bag, the storage room with its time limit, the handover with
   the official receipt. Frame: hospital-ops-kit.js. Every rule is on the server (20261230210000_hospital_waste.sql). */
(function (w) {
  'use strict';
  var KIND = { black: ['أكياس سوداء', 'غير طبية', 'bag', '#16212E'], red: ['أكياس حمراء', 'طبية خطرة أو معدية', 'bag', '#D0402A'], sharps: ['صناديق أمان', 'آلات حادة وإبر', 'box'], other: ['أخرى', 'دوائية أو كيميائية', 'flask'] };
  var ORDER = ['black', 'red', 'sharps', 'other'], SHORT = { black: 'سوداء', red: 'حمراء', sharps: 'أمان', other: 'أخرى' };
  function ic(K, k) { return K.cir(KIND[k][2], KIND[k][3]); }
  function kg(K, v) { return v == null ? '—' : K.n(v) + ' كجم'; }
  function count(K, k, n) { return k === 'sharps' ? K.num(n, 'صندوق واحد', 'صندوقان', 'صناديق', 'صندوقًا') : K.num(n, 'كيس واحد', 'كيسان', 'أكياس', 'كيسًا'); }
  function left(K, t) { var m = (K.ms(t) - K.now()) / 6e4, a = K.S.b.settings.waste_alert_hours; return m < 0 ? ['تجاوز المدة بـ ' + K.span(-m), 'no'] : ['متبقٍ ' + K.span(m), a != null && m <= a * 60 ? 'wait' : '']; }
  function same(a, b) { return String(a).replace(/^ن-/, '') === String(b).trim().replace(/^ن-/, ''); }

  function collect(K) {
    var b = K.S.b, t = b.today_kinds, sum = 0, n = 0, u = 0; ORDER.forEach(function (k) { if (t[k]) { sum += +t[k].weight; n += t[k].bags; u += t[k].unweighed; } }); var l = K.more('col', b.collections);
    return K.hero({ l: 'جُمع اليوم', n: K.n(sum), u: 'كجم', how: 'how', p: K.esc(K.num(n, 'كيس أو صندوق واحد', 'كيسان أو صندوقان', 'أكياس وصناديق', 'كيسًا وصندوقًا') + (u ? ' · ' + u + ' بانتظار الوزن' : '')) }) +
      K.list('حسب النوع', 4, ORDER.map(function (k) { return { i: ic(K, k), t: KIND[k][0], p: KIND[k][1], w: [kg(K, t[k] ? t[k].weight : 0), k === 'red' ? 'no' : 'ink'] }; })) +
      K.list('آخر التجميعات', b.collections.length, l.rows.map(function (c) { var wait = c.weight == null; return { t: c.place, p: KIND[c.kind][0] + ' · ' + K.when(c.at), w: wait ? ['بانتظار الوزن', 'wait'] : ['وُزِن', 'ok'], k: [['العدد', count(K, c.kind, c.bags)], ['الوزن', kg(K, c.weight)], ['العامل', c.by], [c.bags > 1 ? 'الأكواد' : 'الكود', c.codes.join(' · '), 1]], g: wait && K.can('work') ? K.go('weigh', 'تسجيل الوزن', c.id) : '', q: K.btn('labels', 'الملصقات', 'quiet', c.id) }; }), l.x) +
      (K.can('work') ? K.foot('collect', 'تسجيل تجميع') : '');
  }
  function room(K) {
    var b = K.S.b, t = b.total, x = b.temperature, max = b.settings.waste_temperature_max, hot = x && max != null && +x.degrees > max, L = t && left(K, t.must_leave), h = b.settings.waste_limit_hours;
    return K.two(t && K.note(L[1] === 'no' ? 'no' : L[1] === 'wait' ? 'wait' : '', 'clock', L[0], L[1] === 'no' ? 'وجب النقل' : 'قبل وجوب النقل', 'أقدم دخول: ' + K.date(K.ms(t.oldest)) + ' ' + K.hm(K.ms(t.oldest)), K.can('manage') ? K.go('dispose', 'تجهيز التسليم') : ''),
      K.hero({ l: 'المخزن الآن', n: K.n(t ? t.weight : 0), u: 'كجم', how: 'how', p: t && t.unweighed ? K.word(count(K, 'red', t.unweighed) + ' بلا وزن', 'wait') : '', parts: b.room.length ? b.room.map(function (r) { return [K.n(r.weight), SHORT[r.kind], r.kind === 'red' ? 'no' : '']; }) : null })) +
      K.list('داخل الغرفة', b.room.length, b.room.map(function (r) { return { i: ic(K, r.kind), t: KIND[r.kind][0], p: 'دخول ' + K.date(K.ms(r.oldest)) + ' ' + K.hm(K.ms(r.oldest)), w: left(K, r.must_leave), k: [['الوزن', kg(K, r.weight)], ['العدد', count(K, r.kind, r.bags)]] }; }), t ? K.btn('inside', 'الأكواد') : '', 'الغرفة خالية.') +
      K.card('حرارة الغرفة اليوم', x ? K.kv([['القراءة', K.n(x.degrees) + '°'], ['الوقت', K.hm(K.ms(x.at))], ['سجَّلها', x.by]]) + (hot ? K.word('أعلى من الحد: ' + max + '°', 'no') : '') : K.word('لم تُسجَّل اليوم', 'wait')) +
      K.card('إعدادات', K.kv([['أقصى مدة للتخزين', h + ' ساعة' + (h % 24 ? '' : ' · ' + K.num(h / 24, 'يوم', 'يومان', 'أيام', 'يومًا'))], ['التنبيه قبل انتهاء المدة', b.settings.waste_alert_hours == null ? 'لم يُحدد' : K.span(b.settings.waste_alert_hours * 60)], ['أعلى حرارة للغرفة', max == null ? 'لم تُحدد' : max + '°']]) + '<p>يغيّرها السوبر أدمن من «الإعداد».</p>') +
      (K.can('work') ? K.foot('store', 'تسجيل دخول أو حرارة') : '');
  }
  function diff(K, x) { var v = Math.round((x.stored - x.actual) * 1000) / 1000; return { v: v, w: v > 0 ? ['به نقص', 'wait'] : v < 0 ? ['أعلى من المخزن', 'wait'] : ['مطابق', 'ok'] }; }
  function out(K) {
    var b = K.S.b, f = b.disposals[0], d = f && diff(K, f), l = K.more('out', b.disposals);
    return K.two(f && d.v && !f.review ? K.note('wait', 'warn', (d.v > 0 ? 'نقص ' : 'زيادة ') + kg(K, Math.abs(d.v)), 'في آخر تسليم', 'المخزن ' + kg(K, f.stored) + ' · الفعلي ' + kg(K, f.actual), K.go('see-out', 'مراجعة الفرق', f.id)) : '', f ? K.hero({ l: 'آخر تسليم', n: K.n(f.actual), u: 'كجم', how: 'how', p: K.esc(K.date(K.ms(f.at)) + ' · إيصال رقم ' + f.receipt) }) : '') +
      K.list('التسليمات', b.disposals.length, l.rows.map(function (x) { var y = diff(K, x); return { t: x.company, p: K.date(K.ms(x.at)) + ' · إيصال ' + x.receipt, w: y.v && x.review ? ['تمت المراجعة', ''] : y.w, k: [['السائق', x.driver], ['السيارة', x.car], ['المخزن', kg(K, x.stored)], ['الفعلي', kg(K, x.actual)], ['صورة الإيصال', K.see(x.file), 'html']], g: y.v && !x.review ? K.go('see-out', 'مراجعة', x.id) : '', q: !y.v || x.review ? K.btn('see-out', 'التفاصيل', 'quiet', x.id) : '' }; }), l.x, 'لا توجد تسليمات بعد.') +
      (K.can('manage') ? K.foot('dispose', 'تسجيل تسليم') : '');
  }

  /* a label a scanner reads: Code 39 of the digits, and the code in words under it */
  var BARS = { 0: 'nnnwwnwnn', 1: 'wnnwnnnnw', 2: 'nnwwnnnnw', 3: 'wnwwnnnnn', 4: 'nnnwwnnnw', 5: 'wnnwwnnnn', 6: 'nnwwwnnnn', 7: 'nnnwnnwnw', 8: 'wnnwnnwnn', 9: 'nnwwnnwnn', '*': 'nwnnwnwnn' };
  function bars(code) { var t = String(code).replace(/^ن-/, ''); if (!/^\d+$/.test(t)) return ''; var x = 0, r = ''; ('*' + t + '*').split('').forEach(function (c) { BARS[c].split('').forEach(function (b, i) { var W = b === 'w' ? 3 : 1; if (i % 2 === 0) r += '<rect x="' + x + '" y="0" width="' + W + '" height="40"/>'; x += W; }); x += 1; }); return '<svg viewBox="0 0 ' + (x - 1) + ' 40" preserveAspectRatio="none" aria-hidden="true">' + r + '</svg>'; }
  function col(K, id) { return K.S.b.collections.find(function (c) { return c.id === id; }); }

  var W = {
    collect: function (K, F) {
      var n = Math.min(50, K.val(F.bags) || 0), codes = ''; for (var i = 0; i < n; i++) codes += K.input('كود الكيس ' + (i + 1), 'c' + i, { x: 'maxlength="40" placeholder="امسح الملصق (فارغ = تلقائي)"' });
      return { t: 'تسجيل تجميع', b: K.form(K.select('القسم', 'place', K.S.b.issue_places.map(function (x) { return [x, x]; })), K.choice('نوع النفاية', 'kind', ORDER.map(function (k) { return [k, KIND[k][0]]; }), { red: 'no' }), K.input('العدد', 'bags', { h: 1, num: 1, u: F.kind === 'sharps' ? 'صناديق' : 'أكياس' }), K.input('الوزن عند الميزان', 'weight', { h: 1, num: 1, u: 'كجم' })) + '<div class="f" data-codes>' + codes + '</div>' + K.form(K.auto('اسم العامل', K.S.b.me.name), K.auto('التوقيت', K.hm(K.now()))), ok: 'حفظ التجميع', a: 'collect-save', p: 'كود لكل كيس: العدد 3 يعني 3 أكواد.' };
    },
    weigh: function (K, F) { var c = col(K, F.id); return { t: 'تسجيل الوزن', b: K.form(K.auto('التجميع', c.place + ' · ' + KIND[c.kind][0] + ' · ' + count(K, c.kind, c.bags)), K.input('الوزن عند الميزان', 'weight', { num: 1, u: 'كجم' })), ok: 'حفظ الوزن', a: 'weigh-save' }; },
    labels: function (K, F) { var c = col(K, F.id); return { t: 'ملصقات ' + c.place, b: '<div class="lbls g">' + c.codes.map(function (x, i) { return '<div class="lbl"><b dir="rtl">' + K.esc(x) + '</b><div><span>' + K.esc(KIND[c.kind][0]) + '</span><span>' + (i + 1) + ' من ' + c.bags + '</span></div><div><span>' + K.esc(c.place) + '</span><span dir="ltr">' + K.day(K.ms(c.at)) + ' ' + K.hm(K.ms(c.at)) + '</span></div>' + bars(x) + '</div>'; }).join('') + '</div>' + (K.can('manage') && !c.moved ? K.btn('cancel', 'إلغاء تجميع خطأ', 'quiet', c.id) : ''), ok: 'طباعة الملصقات', a: 'print', no: 'رجوع' }; },
    cancel: function (K, F) { var c = col(K, F.id); return { t: 'إلغاء تجميع', b: K.form(K.auto('التجميع', c.place + ' · ' + c.codes.join(' · ')), K.area('سبب الإلغاء', 'reason')), ok: 'تأكيد الإلغاء', a: 'cancel-save' }; },
    store: function (K, F) {
      var x = F.code ? K.S.b.outside.find(function (o) { return same(o.code, F.code); }) : null, rest = x ? K.S.b.outside.filter(function (o) { return o.collection === x.collection; }).length : 0, wt = x ? x.weight == null ? 'بلا وزن' : kg(K, x.weight) + (x.bags > 1 ? ' للمجموعة' : '') : '—', info = x ? K.esc(KIND[x.kind][0] + ' · ' + x.place) : '';
      return { t: 'تسجيل دخول أو حرارة', b: '<h4>دخول الغرفة</h4>' + K.form(K.input('كود الكيس', 'code', { x: 'maxlength="40" placeholder="امسح الملصق أو اكتب الكود"' }), K.auto('الوزن', wt, 1, 'wt'), K.auto('وقت الدخول', K.hm(K.now()), 1)) + '<div class="res" data-out="info">' + info + '</div>' + K.choice('ما دخل الغرفة', 'all', [['true', 'كل أكياس المجموعة'], ['false', 'هذا الكيس فقط']]) +
        '<h4>حرارة الغرفة</h4>' + K.form(K.input('الدرجة', 'degrees', { h: 1, num: 1, u: '°' }), K.auto('وقت القراءة', K.hm(K.now()), 1)), out: { wt: K.esc(wt), info: info + (rest > 1 ? ' · باقٍ منها ' + rest : '') }, ok: 'حفظ', a: 'store-save', p: 'تُسجَّل الحرارة مرة كل يوم. يمكن حفظ قسم واحد فقط.' };
    },
    inside: function (K) { return { t: 'داخل الغرفة', b: '<div>' + K.S.b.room_bags.map(function (x) { return K.row({ t: x.code, p: KIND[x.kind][0] + ' · ' + x.place, w: [K.when(x.at), ''] }); }).join('') + '</div>' }; },
    dispose: function (K, F) {
      var b = K.S.b, r = F.kind ? b.room.find(function (x) { return x.kind === F.kind; }) : b.total, st = r ? +r.weight : 0, a = K.val(F.actual), v = Math.round((st - a) * 1000) / 1000, d = isNaN(a) ? '—' : v === 0 ? '0 كجم · مطابق' : kg(K, Math.abs(v)) + (v > 0 ? ' · نقص' : ' · زيادة');
      return { t: 'تسليم للتخلص', b: K.form(K.input('الشركة أو الجهة المتعاقد معها', 'company', { list: b.companies }), K.input('اسم السائق', 'driver', { h: 1 }), K.input('رقم السيارة', 'car', { h: 1, x: 'maxlength="40"' }), b.room.length > 1 ? K.choice('ما سيُسلَّم', 'kind', [['', 'كل ما في الغرفة']].concat(b.room.map(function (x) { return [x.kind, KIND[x.kind][0]]; }))) : '', K.auto('الوزن المخزن', kg(K, st), 1), K.input('الوزن الفعلي', 'actual', { h: 1, num: 1, u: 'كجم' }), K.auto('الفرق', d, 0, 'diff'), K.input('رقم إيصال التخلص الرسمي', 'receipt', { x: 'maxlength="60"' }), K.file('صورة الإيصال موقعًا ومختومًا', 'picture')), out: { diff: K.esc(d) }, ok: 'إتمام التسليم', a: 'dispose-save', off: !r, p: r ? 'لا يكتمل التسليم دون رقم الإيصال وصورته.' : 'لا توجد نفايات في الغرفة للتسليم.' };
    },
    out: function (K, F) { var x = K.S.b.disposals.find(function (y) { return y.id === F.id; }), y = diff(K, x), ask = y.v && K.can('manage') && !x.review; return { t: 'إيصال ' + x.receipt, b: K.kv([['الشركة', x.company], ['المخزن', kg(K, x.stored)], ['الفعلي', kg(K, x.actual)], ['الفرق', y.v ? kg(K, Math.abs(y.v)) + (y.v > 0 ? ' نقص' : ' زيادة') : 'مطابق'], ['العدد', String(x.codes.length)], ['صورة الإيصال', K.see(x.file), 'html']]) + (x.unweighed ? K.word('منها ' + x.unweighed + ' بلا وزن وقت التسليم', 'wait') : '') + '<p>الأكواد: ' + K.esc(x.codes.join(' · ')) + '</p>' + (x.review ? '<div><h4>نتيجة المراجعة</h4><p>' + K.esc(x.review + ' · ' + x.reviewed_by) + '</p></div>' : '') + (ask ? K.form(K.area('نتيجة المراجعة', 'note')) : ''), ok: ask ? 'حفظ المراجعة' : '', a: 'review-save' }; }
  };
  function need(K, F, l) { for (var i = 0; i < l.length; i++) if (!String(F[l[i][0]] == null ? '' : F[l[i][0]]).trim()) return K.fail(l[i][1]); return true; }
  function open(name, f) { return function (K, id) { K.win(Object.assign({ id: id }, f && f(K)), W[name]); }; }
  var GO = {
    collect: open('collect', function () { return { bags: '1', kind: '' }; }), weigh: open('weigh'), labels: open('labels'), cancel: open('cancel'), store: open('store', function () { return { all: 'true' }; }), inside: open('inside'), dispose: open('dispose', function () { return { kind: '' }; }), 'see-out': open('out'),
    'collect-save': function (K, id, F) {
      if (!need(K, F, [['place', 'اختر القسم'], ['kind', 'اختر نوع النفاية']])) return; var n = K.val(F.bags), wt = String(F.weight || '').trim(); if (!(n >= 1 && n <= 50 && n % 1 === 0)) return K.fail('اكتب عدد الأكياس من 1 إلى 50'); if (wt && !(K.val(wt) > 0)) return K.fail('اكتب الوزن بالأرقام');
      var c = []; for (var i = 0; i < n; i++) c.push(String(F['c' + i] || '').trim()); var typed = c.filter(Boolean); if (typed.some(function (x, i) { return typed.some(function (y, j) { return j > i && same(x, y); }); })) return K.fail('لكل كيس كود مختلف');
      K.act('collect', { place: F.place, kind: F.kind, bags: String(n), weight: wt ? String(K.val(wt)) : '', codes: c }, 'تم تسجيل التجميع', function (b) { K.win({ id: b.collections[0].id }, W.labels); });
    },
    'weigh-save': function (K, id, F) { var v = K.val(F.weight); if (!(v > 0)) return K.fail('اكتب الوزن عند الميزان'); K.act('weigh', { id: F.id, weight: String(v) }, 'تم تسجيل الوزن'); },
    print: function (K) { document.body.classList.add('hso-print'); try { w.print(); } finally { document.body.classList.remove('hso-print'); } },
    'cancel-save': function (K, id, F) { if (String(F.reason || '').trim().length < 3) return K.fail('اكتب سبب الإلغاء'); K.act('cancel', { id: F.id, reason: F.reason }, 'تم الإلغاء'); },
    'store-save': function (K, id, F) { var c = String(F.code || '').trim(), t = String(F.degrees || '').trim(); if (!c && !t) return K.fail('اكتب كود الكيس أو درجة الحرارة'); if (t) { var minus = /^[-−]/.test(t), v = K.val(t.replace(/^[-−]/, '')); if (isNaN(v)) return K.fail('اكتب الدرجة بالأرقام'); t = (minus ? '-' : '') + v; } K.act('store', { code: c, all: F.all, degrees: t }, 'تم الحفظ'); },
    'dispose-save': function (K, id, F) { if (!need(K, F, [['company', 'اكتب اسم الشركة أو الجهة'], ['driver', 'اكتب اسم السائق'], ['car', 'اكتب رقم السيارة']])) return; if (!(K.val(F.actual) > 0)) return K.fail('اكتب الوزن الفعلي'); if (!need(K, F, [['receipt', 'اكتب رقم إيصال التخلص الرسمي']])) return; if (!F.picture) return K.fail('أرفق صورة الإيصال موقعًا ومختومًا'); K.act('dispose', { company: F.company, driver: F.driver, car: F.car, kind: F.kind, actual: String(K.val(F.actual)), receipt: F.receipt, picture: F.picture, seen: K.S.b.now }, 'تم تسجيل التسليم'); },
    'review-save': function (K, id, F) { if (String(F.note || '').trim().length < 3) return K.fail('اكتب نتيجة المراجعة'); K.act('review', { id: F.id, note: F.note }, 'تم حفظ المراجعة'); },
    how: function (K) { var h = K.S.b.settings.waste_limit_hours; K.info('شرح', ['لكل كيس أو صندوق كود على ملصق. الكود الفارغ يأخذ رقمًا تلقائيًا، ثم تُطبع الملصقات.', 'الوزن واحد للمجموعة كلها. إذا دخل الغرفة جزء منها، يُحسب نصيبه من الوزن.', 'أقصى مدة للتخزين ' + h + ' ساعة من دخول الغرفة.', 'التسليم لا يكتمل دون رقم الإيصال الرسمي وصورته، ويُقارن الوزن الفعلي بالمخزن.']); }
  };
  w.SSMPDHospOps.waste = { render: function (host, o) {
    return w.SSMPDHospKit.screen(host, o, { service: 'waste', title: 'النفايات', tabs: [['collect', 'التجميع والفرز'], ['room', 'التخزين المؤقت'], ['out', 'التسليم للتخلص']], view: { collect: collect, room: room, out: out }, go: GO,
      live: function (K, k, F) { return k === 'bags' && document.querySelectorAll('.hso [data-codes] input').length !== Math.min(50, K.val(F.bags) || 0); } });
  } };
})(window);
