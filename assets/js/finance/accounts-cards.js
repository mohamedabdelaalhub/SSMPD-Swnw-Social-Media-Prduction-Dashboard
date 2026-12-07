/* Accounts screens as cards (help 375): summary tiles, search + filter chips, a card per table row, coloured statuses, back arrow.
   A decorator over the EXISTING tables: the original table stays in the DOM (hidden), the real buttons (with their handlers) are MOVED into the cards,
   so every action and RPC is unchanged. Config per tab; add a tab = add an entry. */
(function (w) {
  'use strict';
  var d = w.document;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function norm(v) { return String(v || '').replace(/[ً-ٰٟـ]/g, '').replace(/[أإآٱ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه').replace(/[٠-٩]/g, function (x) { return String(x.charCodeAt(0) - 1632); }).toLowerCase(); }
  function num(t) { var m = String(t || '').replace(/[٠-٩]/g, function (x) { return String(x.charCodeAt(0) - 1632); }).replace(/,/g, '').match(/-?\d+(\.\d+)?/); return m ? parseFloat(m[0]) : 0; }
  function fmt(n) { return (Math.round(n * 100) / 100).toLocaleString('en-US', { maximumFractionDigits: 2 }); }
  function heads(t) { var h = t.querySelectorAll('thead th'); if (!h.length) { var r0 = t.querySelector('tr'); h = r0 ? r0.querySelectorAll('th') : []; } return Array.prototype.map.call(h, function (x) { return x.textContent.trim(); }); }
  function rows(t) { return Array.prototype.slice.call(t.querySelectorAll('tbody tr, tr')).filter(function (r, i, a) { return a.indexOf(r) === i && r.querySelector('td'); }); }
  function colIdx(hs, name) { return hs.indexOf(name); }
  function cellText(tr, i) { var c = tr.children[i]; return c ? c.textContent.replace(/\s+/g, ' ').trim() : ''; }
  var GOOD = /approved|اتسدد|معتمد|اتوافق|مسدد|اتصرف|تم|مفعل|مغلق|موقع|نشط/, WAIT = /قيد|مستني|بانتظار|معلق|pending|مفتوح/, BAD = /rejected|رفض|اترفض|اتلغى|ملغي|ملغاة|مرفوض|موقوف/;
  function tone(t) { return BAD.test(t) ? 'bad' : WAIT.test(t) ? 'wait' : GOOD.test(t) ? 'ok' : 'info'; }
  var CFG = {
    payments: { title: 'سندات التحصيل', amount: 'المبلغ', chip: 'الطريقة', filter: 'الطريقة', titleCol: 'مرجع التحصيل',
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), a = colIdx(hs, 'المبلغ'), m = colIdx(hs, 'الطريقة'), by = {}, tot = 0; rows(t).forEach(function (r) { var v = num(cellText(r, a)); tot += v; var k = cellText(r, m) || '—'; by[k] = (by[k] || 0) + v; });
        var out = [['إجمالي التحصيل', fmt(tot), 'blue']], cols = ['green', 'purple', 'orange']; Object.keys(by).slice(0, 3).forEach(function (k, i) { out.push([k, fmt(by[k]), cols[i]]); }); return out; } },
    suppliers: { titleCols: ['المورد', 'المورد', 'النوع'], amountCols: ['المستحق / رصيد لنا بالسالب', 'قيمة المستلم', 'المبلغ'], filterTable: 0,
      tiles: function (ts) { var t0 = ts[0], t1 = ts[1], t2 = ts[2], out = [];
        if (t0) { var hs = heads(t0), b = colIdx(hs, 'المستحق / رصيد لنا بالسالب'), s = 0; rows(t0).forEach(function (r) { s += num(cellText(r, b)); }); out.push(['إجمالي المستحق للموردين', fmt(s), 'blue']); }
        out.push(['فواتير توريد الموردين', t1 ? rows(t1).length : 0, 'purple']);
        var pend = 0, ret = 0; if (t2) { var h2 = heads(t2), st = colIdx(h2, 'الحالة'), k = colIdx(h2, 'النوع'); rows(t2).forEach(function (r) { if (/قيد المراجعة/.test(cellText(r, st))) pend++; if (/مرتجع/.test(cellText(r, k))) ret++; }); }
        out.push(['طلبات قيد المراجعة', pend, 'orange']); out.push(['مرتجعات', ret, 'green']); return out; } },
    'staff-insurance': { titleCols: ['الموظف', 'المرجع'], amountCols: ['', 'المبلغ'], filter: 'النوع', noTiles: true, tiles: function () { return []; } },
    'staff-tax': { titleCols: ['الموظف', 'المرجع'], amountCols: ['الضريبة المستقطعة', 'المبلغ'], noTiles: true, tiles: function () { return []; } },
    'staff-settlement': { titleCols: ['الموظف'], amountCols: ['الصافي'], chip: '', filter: 'الحالة',
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), st = colIdx(hs, 'الحالة'), c = { prep: 0, wait: 0, sign: 0, done: 0 };
        rows(t).forEach(function (r) { var s = cellText(r, st); if (/قيد إعداد/.test(s)) c.prep++; else if (/بانتظار الاعتماد/.test(s)) c.wait++; else if (/بانتظار الملف/.test(s)) c.sign++; else if (/مغلقة|موقعة/.test(s)) c.done++; });
        return [['قيد إعداد الكشف', c.prep, 'orange'], ['بانتظار الاعتماد', c.wait, 'blue'], ['معتمدة — بانتظار الملف الموقع', c.sign, 'purple'], ['مغلقة / موقعة', c.done, 'green']]; } },
    bank: { titleAny: ['مرجع الكشف', 'المرجع', 'البيان'], amountAny: ['صافي البنك', 'القيمة', 'آخر الكشف'],
      tiles: function (ts) { var st = 0, wait = 0, un = 0, pos = 0;
        ts.forEach(function (t) { var hs = heads(t), si = colIdx(hs, 'الحالة');
          if (hs.indexOf('مرجع الكشف') >= 0) rows(t).forEach(function (r) { st++; if (/قيد المطابقة/.test(cellText(r, si))) wait++; });
          else if (hs.indexOf('البيان') >= 0 && hs.indexOf('القيمة') >= 0) un += rows(t).length;
          else if (hs.indexOf('صافي البنك') >= 0) rows(t).forEach(function (r) { if (/pending|قيد/.test(cellText(r, si))) pos++; }); });
        return [['كشوف الحساب', st, 'blue'], ['قيد المطابقة', wait, 'orange'], ['حركات دفترية غير مطابقة', un, 'red'], ['تسويات بطاقات تنتظر المراجعة', pos, 'purple']]; } },
    insurance: { titleAny: ['المطالبة', 'شركة التأمين', 'المرجع'], amountAny: ['صافي القيمة', 'المبلغ', 'المستحق'],
      tiles: function (ts) { var due = 0, late = 0, pend = 0, allow = 0;
        ts.forEach(function (t) { var hs = heads(t), si = colIdx(hs, 'الحالة');
          if (hs.indexOf('المستحق الإجمالي') >= 0) rows(t).forEach(function (r) { due += num(cellText(r, colIdx(hs, 'المستحق الإجمالي'))); allow += num(cellText(r, colIdx(hs, 'مخصص التعثر'))); });
          if (hs.indexOf('التأخر') >= 0) rows(t).forEach(function (r) { if (num(cellText(r, colIdx(hs, 'التأخر'))) > 0) late++; });
          if (hs.indexOf('التصنيف') >= 0) rows(t).forEach(function (r) { if (/قيد المراجعة/.test(cellText(r, si))) pend++; }); });
        return [['إجمالي المستحق على الشركات', fmt(due), 'blue'], ['مطالبات متأخرة', late, 'orange'], ['طلبات معالجة قيد المراجعة', pend, 'purple'], ['مخصص التعثر', fmt(allow), 'red']]; } },
    ledger: { light: true, anchor: '.le-trial-card', items: '.le-entry,.le-trial tbody tr',
      tiles: function (root) { var f = root.querySelector('.le-trial tfoot tr'), g = function (l) { var c = f && f.querySelector('td[data-label="' + l + '"]'); return c ? c.textContent.trim() : '—'; }, bal = root.querySelector('[data-le-balance]');
        return [['إجمالي المدين', g('مدين'), 'blue'], ['إجمالي الدائن', g('دائن'), 'blue'], ['الميزان', bal ? bal.textContent.trim() : '—', bal && bal.classList.contains('is-bad') ? 'red' : 'green'], ['عدد القيود', root.querySelectorAll('.le-entry').length, 'purple']]; } },
    chart: { light: true, anchor: '.le-tree', items: '.le-account',
      tiles: function (root) { var a = root.querySelectorAll('.le-account'), off = 0, del = 0, add = 0; a.forEach(function (x) { var s = (x.querySelector('small') || {}).textContent || ''; if (/موقوف/.test(s)) off++; else if (/محذوف/.test(s)) del++; if (/مضاف/.test(s)) add++; });
        return [['عدد الحسابات', a.length, 'blue'], ['موقوفة', off, 'orange'], ['محذوفة', del, 'red'], ['حسابات مضافة', add, 'green']]; } },
    manual: { titleAny: ['المرجع', 'القيد الأصلي'], amountAny: [],
      tiles: function (ts) { var dr = 0, sub = 0, cor = 0, pend = 0; ts.forEach(function (t) { var hs = heads(t), si = colIdx(hs, 'الحالة');
          if (hs.indexOf('المرجع') >= 0 && hs.indexOf('النوع') >= 0) rows(t).forEach(function (r) { dr++; if (/مراجعة|مرسل/.test(cellText(r, si))) sub++; });
          if (hs.indexOf('القيد الأصلي') >= 0) rows(t).forEach(function (r) { cor++; if (/قيد|مستني|pending/.test(cellText(r, si))) pend++; }); });
        return [['مسوداتي', dr, 'blue'], ['مرسلة للمراجعة', sub, 'orange'], ['طلبات تصحيح بعكس وبديل', cor, 'purple'], ['تصحيحات قيد المراجعة', pend, 'red']]; } },
    assets: { titleAny: ['الأصل', 'الأصل القديم'], amountAny: ['التكلفة'],
      tiles: function (ts) { var cost = 0, book = 0, n = 0, leg = 0; ts.forEach(function (t) { var hs = heads(t);
          if (hs.indexOf('التكلفة') >= 0) rows(t).forEach(function (r) { n++; cost += num(cellText(r, colIdx(hs, 'التكلفة'))); book += num(cellText(r, colIdx(hs, 'القيمة الدفترية'))); });
          if (hs.indexOf('الأصل القديم') >= 0) rows(t).forEach(function (r) { if (/pending|قيد|مستني/.test(cellText(r, colIdx(hs, 'الحالة')))) leg++; }); });
        return [['إجمالي التكلفة', fmt(cost), 'blue'], ['القيمة الدفترية', fmt(book), 'green'], ['عدد الأصول', n, 'purple'], ['استيراد أصول مستني مراجعة', leg, 'orange']]; } },
    audit: { light: true, anchor: '.fc-aud', items: '.fc-aud li', placeholder: 'ابحث باسم الموظف أو نوع العملية أو التفاصيل…',
      chips: [['الكل', ''], ['الورديات', 'وردية|ورديه|خزينة'], ['التحصيل', 'تحصيل|فاتورة'], ['الصرف', 'صرف|سلفة|مورد'], ['القيود', 'قيد'], ['الاعتمادات', 'اعتماد|رفض']],
      tiles: function (root) { var li = root.querySelectorAll('.fc-aud li'), who = {}, ap = 0, bad = 0; li.forEach(function (x) { var w2 = (x.querySelector('.fc-aud-who') || {}).textContent || ''; if (w2.trim() && w2.trim() !== '—') who[w2.trim()] = 1; var t = x.textContent; if (/اعتماد/.test(t)) ap++; if (/رفض|إلغاء|الغاء|ألغ/.test(t)) bad++; });
        return [['عمليات في الفترة', li.length, 'blue'], ['اعتمادات', ap, 'green'], ['رفض وإلغاء', bad, 'red'], ['موظفين نفّذوا عمليات', Object.keys(who).length, 'purple']]; } },
    'pricing-services': { titleAny: ['الخدمة'], amountAny: ['السعر النهائي'],
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), mi = colIdx(hs, 'هامش الربح'), n = 0, sum = 0, low = 0, unc = 0; rows(t).forEach(function (r) { n++; var m = num(cellText(r, mi)); sum += m; if (m < 10) low++; if (/بدون قسم/.test(cellText(r, 0))) unc++; });
        return [['عدد الخدمات', n, 'blue'], ['متوسط هامش الربح', n ? fmt(sum / n) + '%' : '—', 'green'], ['هامش أقل من 10%', low, 'red'], ['بدون قسم', unc, 'orange']]; } },
    'pricing-supplies': { titleAny: ['الاسم'], amountAny: ['سعر العبوة'],
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), ui = colIdx(hs, 'نوع الوحدة'), ci = colIdx(hs, 'استهلاك افتراضي/مريض'), n = 0, types = {}, cons = 0; rows(t).forEach(function (r) { n++; types[cellText(r, ui)] = 1; if (num(cellText(r, ci)) > 0) cons++; });
        return [['عدد المستلزمات', n, 'blue'], ['أنواع الوحدات', Object.keys(types).length, 'purple'], ['ليها استهلاك افتراضي', cons, 'green']]; } },
    'pricing-packages': { titleAny: ['الباكج'], amountAny: ['الإجمالي النهائي'], filter: 'طريقة السعر',
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), pi = colIdx(hs, 'طريقة السعر'), si = colIdx(hs, 'عدد الخدمات'), n = 0, fx = 0, sv = 0; rows(t).forEach(function (r) { n++; if (/ثابت/.test(cellText(r, pi))) fx++; sv += num(cellText(r, si)); });
        return [['عدد الباكجز', n, 'blue'], ['بسعر ثابت', fx, 'purple'], ['محسوب', n - fx, 'green'], ['إجمالي الخدمات المضمومة', sv, 'orange']]; } },
    'inv-overview': { titleAny: ['الصنف'], amountAny: ['سعر البيع'], noTiles: true, tiles: function () { return []; } },
    'inv-items': { titleAny: ['اسم الصنف'], amountAny: ['سعر البيع'],
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), bi = colIdx(hs, 'الرصيد'), n = 0, low = 0, out = 0, exp = 0;
        rows(t).forEach(function (r) { n++; var s = r.children[bi] ? r.children[bi].textContent : ''; if (/منخفض/.test(s)) low++; if (num(s) <= 0) out++; if (/انتهاء|ينتهي|منتهي|صلاحية/.test(r.textContent)) exp++; });
        return [['عدد الأصناف في الصفحة', n, 'blue'], ['عند الحد الأدنى', low, 'orange'], ['قرب الانتهاء / منتهي', exp, 'red'], ['نفد', out, 'red']]; } },
    'inv-requests': { titleAny: ['المورد'], amountAny: ['قيمة المستلم'],
      tiles: function (ts) { var req = 0, wait = 0, inv = 0; ts.forEach(function (t) { var hs = heads(t), si = colIdx(hs, 'الحالة'); if (hs.indexOf('مقدم الطلب') >= 0) rows(t).forEach(function (r) { req++; if (/معلق|بانتظار|قيد/.test(cellText(r, si))) wait++; }); if (hs.indexOf('رقم الفاتورة') >= 0) inv += rows(t).length; });
        return [['طلبات التوريد والصرف', req, 'blue'], ['معلقة', wait, 'orange'], ['فواتير توريد مسجلة', inv, 'purple']]; } },
    'inv-counts': { titleAny: ['الجرد', 'الخطة'], amountAny: [],
      tiles: function (ts) { var all = 0, open = 0, sub2 = 0, plans = 0; ts.forEach(function (t) { var hs = heads(t), si = colIdx(hs, 'الحالة'); if (hs.indexOf('الجرد') >= 0) rows(t).forEach(function (r) { all++; var s = cellText(r, si); if (/مفتوح|open/.test(s)) open++; if (/مراجعة|مرسل|submitted/.test(s)) sub2++; }); if (hs.indexOf('الخطة') >= 0) plans += rows(t).length; });
        return [['جلسات الجرد', all, 'blue'], ['مفتوحة', open, 'orange'], ['مستنية اعتماد التسوية', sub2, 'purple'], ['خطط جرد دورية', plans, 'green']]; } },
    'inv-reports': { titleAny: ['الصنف'], amountAny: ['إجمالي الاستهلاك'], noTiles: true, tiles: function () { return []; } },
    'leads-reception': { titleAny: ['العميل'], chip: 'المصدر', filter: 'الحالة',
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), si = colIdx(hs, 'الحالة'), c = { all: 0, nw: 0, ip: 0, bk: 0 }; rows(t).forEach(function (r) { c.all++; var s = cellText(r, si); if (/^جديد/.test(s)) c.nw++; else if (/قيد المتابعة/.test(s)) c.ip++; else if (/تم الحجز/.test(s)) c.bk++; });
        return [['آخر الليدز المُضافة', c.all, 'blue'], ['جديد', c.nw, 'blue'], ['قيد المتابعة', c.ip, 'orange'], ['تم الحجز', c.bk, 'green']]; } },
    'leads-cs': { titleAny: ['العميل'], chip: 'المصدر', noTools: true,
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), si = colIdx(hs, 'الحالة'), fi = colIdx(hs, 'معاد متابعة'), c = { all: 0, nw: 0, ip: 0, fu: 0 }; rows(t).forEach(function (r) { c.all++; var s = cellText(r, si); if (/^جديد/.test(s)) c.nw++; if (/قيد المتابعة/.test(s)) c.ip++; var f2 = cellText(r, fi); if (f2 && f2 !== '—') c.fu++; });
        return [['ليدز في الصفحة', c.all, 'blue'], ['جديد', c.nw, 'blue'], ['قيد المتابعة', c.ip, 'orange'], ['ليها معاد متابعة', c.fu, 'purple']]; } },
    'leads-ratings': { titleAny: ['المريض'], amountAny: ['متوسط التقييم'], noTiles: true, noTools: true, tiles: function () { return []; } },
    'leads-dashboard': { titleAny: ['الحالة', 'الموظف', 'القسم'], amountAny: ['العدد', 'إجمالي الدخل', 'الدخل'], noTiles: true, noTools: true, tiles: function () { return []; } },
    'leads-booked': { titleAny: ['العميل'], amountAny: [], noTools: true,
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), ei = colIdx(hs, 'أنهى الحجز'), n = 0, who = {}; rows(t).forEach(function (r) { n++; var w2 = cellText(r, ei); if (w2) who[w2] = 1; });
        return [['حجوزات في الصفحة', n, 'green'], ['موظفين أنهوا الحجز', Object.keys(who).length, 'purple']]; } },
    'leads-archive': { titleAny: ['العميل'], chip: 'المصدر', noTools: true,
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), si = colIdx(hs, 'الحالة'), c = { n: 0, bk: 0, nr: 0, bad: 0 }; rows(t).forEach(function (r) { c.n++; var s = cellText(r, si); if (/تم الحجز|تم إجراء/.test(s)) c.bk++; else if (/لا يوجد رد/.test(s)) c.nr++; else if (/مرفوض|غير صحيح/.test(s)) c.bad++; });
        return [['ليدز في الصفحة', c.n, 'blue'], ['تم الحجز', c.bk, 'green'], ['لا يوجد رد', c.nr, 'orange'], ['مرفوض / رقم غير صحيح', c.bad, 'red']]; } },
    'leads-referrals': { titleAny: ['العميل'], noTools: true,
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), si = colIdx(hs, 'الحالة'), c = { n: 0, ip: 0, bk: 0, bad: 0 }; rows(t).forEach(function (r) { c.n++; var s = cellText(r, si); if (/قيد المتابعة|^جديد/.test(s)) c.ip++; else if (/تم الحجز|تم إجراء/.test(s)) c.bk++; else if (/مرفوض|غير صحيح/.test(s)) c.bad++; });
        return [['تحويلات في الصفحة', c.n, 'blue'], ['قيد المتابعة / جديد', c.ip, 'orange'], ['تم الحجز', c.bk, 'green'], ['مرفوض', c.bad, 'red']]; } },
    'leads-missing': { titleAny: ['الاسم'], noTiles: true, tiles: function () { return []; } },
    'leads-bulk-result': { titleAny: ['الصف'], amountAny: [], noTiles: true, noTools: true, tiles: function () { return []; } },
    'patients-dashboard': { titleAny: ['الاسم', 'الملف'], amountAny: [], noTiles: true, noTools: true, tiles: function () { return []; } },
    'patients-browse': { titleAny: ['الاسم'], amountAny: [], noTiles: true, noTools: true, tiles: function () { return []; } },
    'chatbot-contracts': { titleAny: ['الجهة'], amountAny: ['الخصم'], noTiles: true, noTools: true, tiles: function () { return []; } },
    'org-legal': { light: true, anchor: '.ol-alerts, .ci-card', items: '.ol-doc', placeholder: 'ابحث في المستندات…',
      tiles: function (root) { var docs = root.querySelectorAll('.ol-doc'), c = { ok: 0, soon: 0, exp: 0 }; docs.forEach(function (x) { var t = x.textContent; if (/منتهي/.test(t)) c.exp++; else if (/قرّب ينتهي/.test(t)) c.soon++; else if (/ساري/.test(t)) c.ok++; });
        return [['مستندات سارية', c.ok, 'green'], ['قرّب ينتهي', c.soon, 'orange'], ['منتهي', c.exp, 'red'], ['إجمالي المستندات', docs.length, 'blue']]; } },
    'month-end': { titleCols: ['الجهة', 'الجهة', 'الفترة'], amountCols: ['المتبقي', 'المبلغ', ''], filterTable: 0,
      tiles: function (ts) { var t = ts[0]; if (!t) return []; var hs = heads(t), ix = ['المستحق', 'اتسدد', 'مستني اعتماد', 'المتبقي'].map(function (n) { return colIdx(hs, n); }), sums = [0, 0, 0, 0];
        rows(t).forEach(function (r) { ix.forEach(function (i, j) { if (i >= 0) sums[j] += num(cellText(r, i)); }); });
        return [['المستحق', fmt(sums[0]), 'blue'], ['اتسدد', fmt(sums[1]), 'green'], ['مستني اعتماد', fmt(sums[2]), 'orange'], ['المتبقي', fmt(sums[3]), 'red']]; } }
  };
  /* a second decorate() (e.g. «حسابات آخر الشهر» after the audits load) first puts every moved button back in its table cell — otherwise the
     rebuilt cards come from a table that lost its buttons and show none (owner bug 2026-12-07, rule 9/11) */
  function clean(root) { root.querySelectorAll('[data-ac-layer] [data-ac-act] > *').forEach(function (n) { if (n.__acHome && n.__acHome.isConnected) n.__acHome.appendChild(n); }); root.querySelectorAll('[data-ac-layer]').forEach(function (n) { n.remove(); }); root.querySelectorAll('[data-ac-lh]').forEach(function (n) { n.hidden = false; n.removeAttribute('data-ac-lh'); }); root.querySelectorAll('[data-ac-hid]').forEach(function (n) { n.hidden = false; n.removeAttribute('data-ac-hid'); }); }
  function cardFor(tr, hs, o, ti) {
    function pick(names) { for (var k = 0; k < (names || []).length; k++) { var j = hs.indexOf(names[k]); if (j >= 0) return j; } return -1; }
    var cells = Array.prototype.slice.call(tr.children), tIdx = o.titleAny ? Math.max(0, pick(o.titleAny)) : Math.max(0, hs.indexOf((o.titleCols && o.titleCols[ti]) || o.titleCol || hs[0])), aName = (o.amountCols && o.amountCols[ti]) || o.amount, aIdx = o.amountAny ? pick(o.amountAny) : (aName ? hs.indexOf(aName) : -1);
    var chipI = o.chip ? hs.indexOf(o.chip) : -1, stI = hs.indexOf('الحالة');
    var el = d.createElement('article'); el.className = 'ac-card'; el.setAttribute('data-ac-card', '');
    var tone0 = stI >= 0 ? tone(cellText(tr, stI)) : 'info'; el.setAttribute('data-tone', tone0);
    var title = cellText(tr, tIdx), sub = '', tc = cells[tIdx], sm = tc && tc.querySelector('small');
    var tb = tc && tc.querySelectorAll('.inv-badge'); if (!sm && tb && tb.length) { var cl0 = tc.cloneNode(true); cl0.querySelectorAll('.inv-badge').forEach(function (x) { x.remove(); }); title = cl0.textContent.replace(/\s+/g, ' ').trim() || title; }
    if (sm) { var cl = tc.cloneNode(true); cl.querySelectorAll('small,.inv-badge').forEach(function (x) { x.remove(); }); title = cl.textContent.replace(/\s+/g, ' ').trim() || title; sub = sm.textContent.replace(/\s+/g, ' ').trim(); }
    var h = '<div class="ac-top"><span class="ac-av">' + esc(title.charAt(0) || '؟') + '</span><div class="ac-nm"><b>' + esc(title) + '</b>' + (sub ? '<small>' + esc(sub) + '</small>' : '') + '</div>' + (aIdx >= 0 ? '<div class="ac-amt" dir="ltr">' + esc(cellText(tr, aIdx)) + '</div>' : '') + '</div>';
    var kv = '', chips = '', acts = [];
    cells.forEach(function (c, i) {
      if (i === tIdx || i === aIdx) return;
      if (c.querySelector('button,a,input,select')) { acts.push(c); return; }
      var t = c.textContent.replace(/\s+/g, ' ').trim(); if (!t || t === '—' && !hs[i]) return;
      if (i === chipI || i === stI) { chips += '<span class="ac-chip t-' + (i === stI ? tone(t) : 'info') + '">' + esc(t) + '</span>'; return; }
      var c2 = c.cloneNode(true), bd = c2.querySelectorAll('.inv-badge'); bd.forEach(function (x) { chips += '<span class="ac-chip t-' + (/منخفض|ينتهي|منتهي|نفد/.test(x.textContent) ? 'wait' : 'info') + '">' + esc(x.textContent.trim()) + '</span>'; x.remove(); });
      kv += '<div><small>' + esc(hs[i] || '') + '</small><b>' + c2.innerHTML + '</b></div>';
    });
    el.innerHTML = h + (chips ? '<div class="ac-chips">' + chips + '</div>' : '') + (kv ? '<div class="ac-kv">' + kv + '</div>' : '') + '<div class="ac-act" data-ac-act></div>';
    var box = el.querySelector('[data-ac-act]'); acts.forEach(function (c) { Array.prototype.slice.call(c.childNodes).forEach(function (n) { if (n.nodeType === 1 && (n.matches('button,a') || n.querySelector('button,a'))) { n.__acHome = c; box.appendChild(n); } }); });
    if (!box.children.length) box.remove();
    el.setAttribute('data-ac-q', cells.map(function (c) { return c.textContent; }).join(' ')); var fI = o.filter ? hs.indexOf(o.filter) : -1; el.setAttribute('data-ac-f', fI >= 0 ? cellText(tr, fI) : '');
    return el;
  }
  /* light mode: screens that were already redesigned (ledger trial/entries, chart tree) — add tiles + search only, change nothing else */
  function light(root, o) {
    var anchor = root.querySelector(o.anchor); if (!anchor) return;
    var colors = { blue: 't-blue', green: 't-green', orange: 't-orange', red: 't-red', purple: 't-purple' }, tl = o.tiles(root);
    var tilesEl = d.createElement('div'); tilesEl.className = 'ac-sum'; tilesEl.setAttribute('data-ac-layer', '');
    tilesEl.innerHTML = tl.map(function (x) { return '<div class="ac-tile"><span class="ac-dot ' + colors[x[2]] + '"></span><small>' + esc(x[0]) + '</small><b dir="ltr">' + esc(x[1]) + '</b></div>'; }).join('');
    var tools = d.createElement('div'); tools.className = 'ac-tools'; tools.setAttribute('data-ac-layer', '');
    tools.innerHTML = (w.SSMPDBackNav ? '<button type="button" class="btn ac-back" data-ac-back aria-label="رجوع">→</button>' : '') + '<input type="search" data-ac-search placeholder="' + esc(o.placeholder || 'ابحث بكود الحساب أو الاسم أو البيان…') + '" aria-label="بحث في الصفوف" autocomplete="off">' +
      (o.chips ? '<span class="ac-fs">' + o.chips.map(function (c, i) { return '<button type="button" class="btn' + (i ? '' : ' on') + '" data-ac-lc="' + i + '">' + esc(c[0]) + '</button>'; }).join('') + '</span>' : '');
    anchor.parentNode.insertBefore(tilesEl, anchor); anchor.parentNode.insertBefore(tools, anchor);
    function lapply() { var q = norm(tools.querySelector('[data-ac-search]').value).trim(), cb = tools.querySelector('[data-ac-lc].on'), re = cb && o.chips[+cb.getAttribute('data-ac-lc')][1] ? new RegExp(o.chips[+cb.getAttribute('data-ac-lc')][1]) : null;
      root.querySelectorAll(o.items).forEach(function (el) { var hide = (!!q && norm(el.textContent).indexOf(q) < 0) || (!!re && !re.test(el.textContent)); el.hidden = hide; if (hide) el.setAttribute('data-ac-lh', ''); else el.removeAttribute('data-ac-lh'); }); }
    tools.querySelector('[data-ac-search]').oninput = lapply;
    tools.querySelectorAll('[data-ac-lc]').forEach(function (b) { b.onclick = function () { tools.querySelectorAll('[data-ac-lc]').forEach(function (x) { x.classList.remove('on'); }); b.classList.add('on'); lapply(); }; });
    var bk = tools.querySelector('[data-ac-back]'); if (bk) bk.onclick = function () { if (w.SSMPDBackNav) w.SSMPDBackNav.back(); };
  }
  function decorate(root, tab) {
    var o = CFG[tab]; if (!root || !o) return; clean(root);
    if (o.light) return light(root, o);
    var tables = Array.prototype.slice.call(root.querySelectorAll('table')).filter(function (t) { return rows(t).length && !t.closest('[data-ac-skip],#ce-price-host,.rx-modal,.fc-modal'); });
    if (!tables.length) return;
    var tl = o.tiles(tables), first = tables[0];
    var anchor = first.closest('.fc-table,.table-wrap,.inv-scroll') || first; if (anchor.previousElementSibling && anchor.previousElementSibling.classList.contains('inv-scroll-hint')) anchor = anchor.previousElementSibling;
    var tilesEl = d.createElement('div'); tilesEl.className = 'ac-sum'; tilesEl.setAttribute('data-ac-layer', ''); var colors = { blue: 't-blue', green: 't-green', orange: 't-orange', red: 't-red', purple: 't-purple' };
    tilesEl.innerHTML = tl.map(function (x) { return '<div class="ac-tile"><span class="ac-dot ' + colors[x[2]] + '"></span><small>' + esc(x[0]) + '</small><b dir="ltr">' + esc(x[1]) + '</b></div>'; }).join('');
    var filters = {}; tables.forEach(function (t, i) { if (o.filter && i === 0) { var hs = heads(t), ci = hs.indexOf(o.filter); rows(t).forEach(function (r) { var v = cellText(r, ci); if (v) filters[v] = 1; }); } });
    var tools = d.createElement('div'); tools.className = 'ac-tools'; tools.setAttribute('data-ac-layer', '');
    tools.innerHTML = (w.SSMPDBackNav ? '<button type="button" class="btn ac-back" data-ac-back aria-label="رجوع">→</button>' : '') + '<input type="search" data-ac-search placeholder="ابحث في الصفوف…" aria-label="بحث في الصفوف" autocomplete="off">' +
      (Object.keys(filters).length ? '<span class="ac-fs"><button type="button" class="btn on" data-ac-f="">الكل</button>' + Object.keys(filters).map(function (k) { return '<button type="button" class="btn" data-ac-f="' + esc(k) + '">' + esc(k) + '</button>'; }).join('') + '</span>' : '');
    if (!o.noTools) anchor.parentNode.insertBefore(tools, anchor); if (!o.noTiles) anchor.parentNode.insertBefore(tilesEl, o.noTools ? anchor : tools);
    tables.forEach(function (t, ti) {
      var hs = heads(t), box = d.createElement('div'); box.className = 'ac-cards'; box.setAttribute('data-ac-layer', '');
      rows(t).forEach(function (tr) { box.appendChild(cardFor(tr, hs, o, ti)); });
      var host = t.closest('.fc-table,.table-wrap,.inv-scroll') || t; host.parentNode.insertBefore(box, host); host.hidden = true; host.setAttribute('data-ac-hid', ''); var hint = host.previousElementSibling; if (hint && hint.classList.contains('inv-scroll-hint')) { hint.hidden = true; hint.setAttribute('data-ac-hid', ''); }
    });
    function apply() { var q = norm(tools.querySelector('[data-ac-search]').value).trim(), fb = tools.querySelector('[data-ac-f].on'), f = fb ? fb.getAttribute('data-ac-f') : '';
      root.querySelectorAll('[data-ac-card]').forEach(function (c) { var okF = !f || c.getAttribute('data-ac-f') === f || c.getAttribute('data-ac-f') === ''; var okQ = !q || norm(c.getAttribute('data-ac-q')).indexOf(q) >= 0; c.hidden = !(okF && okQ); }); }
    tools.querySelector('[data-ac-search]').oninput = apply;
    tools.querySelectorAll('[data-ac-f]').forEach(function (b) { b.onclick = function () { tools.querySelectorAll('[data-ac-f]').forEach(function (x) { x.classList.remove('on'); }); b.classList.add('on'); apply(); }; });
    var bk = tools.querySelector('[data-ac-back]'); if (bk) bk.onclick = function () { if (w.SSMPDBackNav) w.SSMPDBackNav.back(); };
  }
  w.SSMPDAccountsCards = { decorate: decorate, config: CFG, _num: num };
})(window);
