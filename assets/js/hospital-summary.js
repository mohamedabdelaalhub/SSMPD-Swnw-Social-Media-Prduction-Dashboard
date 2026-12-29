/* The one summary of a hospital's support services (request 96, picture approved 2026-12-29): a card for each service that works. Frame: hospital-ops-kit.js.
   The server (20261230240000_hospital_summary.sql) says which cards there are, their figures, and where this person may go in. A service that is missing has no card. */
(function (w) {
  'use strict';
  function pieces(K, n) { return K.num(n, 'قطعة واحدة', 'قطعتان', 'قطع', 'قطعة'); }
  /* each: icon, order when two need attention, the word, the lines, the button and the tab it opens */
  var CARD = {
    waste: function (K, d) { var m = d.must_leave ? (K.ms(d.must_leave) - K.now()) / 6e4 : null, near = m != null && d.alert_hours != null && m <= d.alert_hours * 60; return { i: 'bag', w: m == null ? ['الغرفة خالية', 'ok'] : m < 0 ? ['وجب النقل', 'no'] : near ? ['اقترب موعد النقل', 'wait'] : ['في الموعد', 'ok'], hot: m != null && (m < 0 || near), l: [['المتبقي قبل وجوب النقل', m == null ? '—' : m < 0 ? 'تجاوز بـ ' + K.span(-m) : K.span(m)], ['المخزن الآن', K.n(d.weight) + ' كجم' + (d.unweighed ? ' · منه ' + d.unweighed + ' بلا وزن' : '')], ['آخر إيصال تخلص', d.receipt ? d.receipt + ' · مرفق' : 'لا يوجد']], g: m != null && (m < 0 || near) ? 'تجهيز التسليم' : '', v: 'room' }; },
    security: function (K, d) { return { i: 'shield', w: d.critical ? ['بلاغ حرج', 'no'] : d.open ? ['بلاغات مفتوحة', 'wait'] : ['لا توجد بلاغات', 'ok'], hot: !!d.critical, l: [['البلاغات المفتوحة', String(d.open)], ['منها حرجة', String(d.critical)]], g: d.open ? 'متابعة البلاغ' : '' }; },
    housekeeping: function (K, d) { return { i: 'spark', w: d.deep ? [K.num(d.deep, 'غرفة تحتاج تعقيمًا', 'غرفتان للتعقيم', 'غرف للتعقيم', 'غرفة للتعقيم'), 'no'] : d.ready < d.rooms ? ['غرف تحت التنظيف', 'wait'] : ['كل الغرف جاهزة', 'ok'], l: [['الغرف الجاهزة', d.rooms ? Math.round(d.ready / d.rooms * 100) + '%' : '—'], ['متوسط التنظيف بعد الخروج', d.minutes == null ? 'لا يوجد اليوم' : K.num(+d.minutes, 'دقيقة', 'دقيقتان', 'دقائق', 'دقيقة')]] }; },
    kitchen: function (K, d) { return { i: 'meal', w: d.late > 0 ? ['وجبات متأخرة', 'wait'] : d.doctor ? ['طلب ينتظر الطبيب', 'wait'] : d.times ? ['في الموعد', 'ok'] : ['المواعيد لم تُحدد', ''], hot: d.late > 0, l: [['وجبات متأخرة', d.times ? String(d.late) : '—'], ['هالك اليوم', K.n(d.waste) + ' كجم']], v: d.late > 0 ? 'out' : d.doctor ? 'orders' : '' }; },
    laundry: function (K, d) { return { i: 'wash', w: d.shortage > 0 ? ['به عجز', 'wait'] : ['بلا عجز', 'ok'], l: [['هالك اليوم', pieces(K, +d.condemned)], ['العجز', pieces(K, +d.shortage)]] }; },
    produce: function (K, d) { return { i: 'leaf', w: d.high ? ['ارتفاع سعر', 'wait'] : d.set ? ['ضمن الحد', 'ok'] : ['نسبة التنبيه لم تُحدد', ''], l: [['أصناف أعلى من السعر المرجعي', d.set ? String(d.high) : '—']].concat(d.top ? [[d.top.name, '+' + d.top.over + '%']] : []), v: 'prices' }; },
    supplies: function (K, d) { return { i: 'drop', w: d.low ? ['تحت حد الطلب', 'no'] : ['لا توجد نواقص', 'ok'], hot: !!d.low, l: [['أصناف تحت حد الطلب', String(d.low)]].concat(d.first ? [[d.first.name, 'المتبقي ' + K.n(d.first.left) + ' ' + d.first.unit]] : []), g: d.low ? 'رفع طلب توريد' : '', v: d.low ? 'issue' : '' }; },
    mortuary: function (K, d) { return { i: 'doc', w: d.inside ? ['للمتابعة القانونية', 'ink'] : ['لا توجد حالات', ''], l: [['الحالات بالثلاجة', String(d.inside)], ['أقدم حالة', d.oldest ? 'منذ ' + K.span((K.now() - K.ms(d.oldest)) / 6e4) : '—']] }; }
  };
  var ORDER = ['waste', 'security', 'housekeeping', 'kitchen', 'laundry', 'produce', 'supplies', 'mortuary'], URGENT = ['security', 'waste', 'kitchen', 'supplies'];
  function main(K) {
    var l = K.S.b.cards.map(function (c) { return { c: c, x: c.data.failed || !CARD[c.service] ? { i: 'warn', w: ['تعذر الحساب', 'wait'], l: [] } : CARD[c.service](K, c.data) }; });
    l.sort(function (a, b) { return ORDER.indexOf(a.c.service) - ORDER.indexOf(b.c.service); });
    var hot = URGENT.map(function (s) { return l.find(function (y) { return y.c.service === s && y.x.hot; }); }).filter(Boolean)[0]; if (hot) { l.splice(l.indexOf(hot), 1); l.unshift(hot); }   /* one card carries the colour, and comes first */
    return l.length ? '<div class="cards">' + l.map(function (y) { var c = y.c, x = y.x; return '<section class="calm-card kc' + (y === hot ? ' hot' : '') + '" data-card="' + K.esc(c.service) + '"><div class="t">' + K.cir(x.i) + '<h3>' + K.esc(c.name) + '</h3>' + K.word(x.w[0], x.w[1]) + '</div><div>' + x.l.map(function (z) { return '<div class="ln2"><span>' + K.esc(z[0]) + '</span><b>' + K.esc(z[1]) + '</b></div>'; }).join('') + '</div><div>' + (c.open ? K.go('open', x.g || 'فتح', c.service + '|' + (x.v || '')) : '') + '</div></section>'; }).join('') + '</div>'
      : '<section class="calm-card calm-empty">' + K.cir('ok') + '<b>لا توجد خدمة تعمل بعد</b>تظهر هنا بطاقة لكل خدمة يشغّلها السوبر أدمن.</section>';
  }
  w.SSMPDHospOps.summary = { render: function (host, o) {
    return w.SSMPDHospKit.screen(host, o, { service: 'summary', title: 'تشغيل المستشفى', view: { main: main }, go: { open: function (K, id) { var p = id.split('|'); if (o.open) o.open(p[0], p[1] || undefined); }, how: function (K) { K.info('شرح', ['بطاقة لكل خدمة تعمل، بأرقام اليوم كما سجّلها أصحابها.', '«الغرف الجاهزة» هي الأسرّة وغرف العمليات التي لا يوجد عليها تنظيف مفتوح.', 'الهالك بالوزن وعدد القطع. قيمته بالجنيه لا تظهر لأن تكلفة الهالك غير مسجلة.', '«فتح» يظهر للخدمات التي لك مهمة فيها فقط.']); } }, more: [['how', 'شرح', '']] });
  } };
})(window);
