/* The laundry service of a hospital (owner 2026-12-29): soiled linen received, washing cycles, clean delivery with the shortage and the condemned pieces, custody per department.
   Data and rules: 20261230120000_hospital_laundry.sql. How a screen is written: kit.js. */
(function (w) {
  'use strict';
  w.SSMPDHospital.service('laundry', function (K) {
    var esc = K.esc, when = K.when, hm = K.hm;
    var TAB = { soiled: 'استلام المتسخ', wash: 'التشغيل', clean: 'التسليم والفاقد' }, DEPT = { inner: 'الإقامة الداخلية', theatre: 'العمليات', emergency: 'الطوارئ', intensive: 'الرعاية المركزة' }, SHORT = { inner: 'داخلي', theatre: 'عمليات', emergency: 'طوارئ', intensive: 'عناية' };
    var CLASS = { normal: ['عادي', ''], soiled: ['ملوث', 'wait'], infectious: ['معدي', 'no'] }, CAUSE = { damaged: 'تالف', torn: 'ممزق', stained: 'بقع غير قابلة للإزالة' };
    function B() { return K.S.b; }
    function can() { return [].some.call(arguments, function (d) { return B().duties[d]; }); }
    function work() { return can('laundry_worker', 'laundry_supervisor'); }
    function sum(l, k) { return +l.reduce(function (a, x) { return a + (+x[k] || 0); }, 0).toFixed(2); }
    function pcs(n) { return K.num(n, 'قطعة واحدة', 'قطعتان', 'قطع', 'قطعة'); }
    function where(x) { return DEPT[x.dept] + ' · ' + x.place; }
    function head(v) { return K.top('المغسلة') + K.tabs(TAB, v); }
    function waiting() { return B().receipts.filter(function (r) { return !r.cycle; }); }
    function ready() { return B().receipts.filter(function (r) { return r.washed && !r.delivered; }); }
    function machines() { return B().places.filter(function (p) { return p.kind === 'machine'; }); }

    function soiled() {
      var b = B(), l = waiting(), kg = function (c) { return sum(l.filter(function (r) { return r.class === c; }), 'kg'); };
      return head('soiled') + K.hero('متسخ بانتظار الغسيل', sum(l, 'kg'), 'كجم', l.length ? pcs(sum(l, 'qty')) : 'لا يوجد متسخ بانتظار الغسيل', [[kg('normal'), 'عادي'], [kg('soiled'), 'ملوث', 'wait'], [kg('infectious'), 'معدي', 'no']]) +
        K.list('rec', 'المستلم', b.receipts.map(function (r) { return { t: where(r), p: 'استلام ' + when(r.at) + ' · ' + r.by, w: CLASS[r.class], k: [['العدد', pcs(r.qty)], ['الوزن', r.kg + ' كجم'], ['الحالة', r.delivered ? 'سُلِّم نظيفًا' : r.washed ? 'انتهى الغسيل' : r.cycle ? 'في الدورة ' + r.cycle : 'بانتظار الغسيل']], g: !r.cycle && work() ? K.go('f:wash', 'بدء الغسيل', r.id) : r.washed && !r.delivered && work() ? K.go('f:deliver', 'تسليم نظيف', r.id) : '' }; }), 'لا يوجد استلام اليوم.') + (work() ? K.foot('f:receive', 'تسجيل استلام') : '');
    }
    function wash() {
      var b = B(), ms = machines(), now = b.cycles.filter(function (c) { return !c.ended_at; });
      return head('wash') + K.hero('ماكينات تعمل الآن', now.length, 'من ' + ms.length, ms.length ? '' : 'تُضاف الماكينات من «الإعداد» ← «الأسماء»', [[b.cycles.length, 'دورات اليوم'], [b.cycles.length - now.length, 'انتهت', 'ok'], [now.length, 'الآن', 'now']]) +
        K.list('cyc', 'دورات الغسيل', b.cycles.map(function (c) { return { t: c.machine, p: 'دورة رقم ' + c.no + (c.infectious ? ' · معدي' : ''), w: c.ended_at ? ['انتهت', 'ok'] : ['تعمل الآن', 'now'], k: [['البرنامج', c.program], ['الحرارة', c.temp + '°'], ['الكمية', c.kg + ' كجم'], ['العامل', c.worker], ['البدء', when(c.started_at)], ['الانتهاء', when(c.ended_at)], ['المصدر', c.from.map(where).join(' · '), 1]], g: !c.ended_at && work() && !K.past() ? K.go('end', 'إنهاء الدورة', c.id) : '' }; }), 'لا توجد دورات اليوم.') + (work() ? K.foot('f:wash', 'بدء دورة غسيل') : '');
    }
    function gap(v) { return 'أُرسل ' + v.received + '، والمسلَّم ' + v.delivered + (v.condemned ? '، والهالك ' + v.condemned : '') + '.'; }
    function clean() {
      var b = B(), open = b.deliveries.filter(function (v) { return v.shortage > 0 && !v.reviewed_at; }), day = b.deliveries.filter(function (v) { return K.day(v.at) === b.day; }), f = open[0], sup = can('laundry_supervisor');
      return head('clean') + K.two(f ? K.note('wait', 'wash', esc(where(f)), 'عجز ' + pcs(f.shortage), gap(f), sup ? K.go('f:review', 'مراجعة العجز', f.id) : '') : '', K.hero('سُلِّم اليوم', sum(day, 'delivered'), 'قطعة', '', [[sum(day, 'shortage'), 'عجز', 'wait'], [sum(day, 'condemned'), 'هالك', 'no']])) +
        K.list('del', 'التسليمات', b.deliveries.map(function (v) { return { t: where(v), p: 'تسليم ' + when(v.at) + ' · ' + v.by, w: !v.shortage ? ['مكتمل', 'ok'] : v.reviewed_at ? ['رُوجع العجز', ''] : ['به عجز', 'wait'], k: [['المسلَّم', String(v.delivered)], ['العجز', String(v.shortage)], ['الهالك', v.condemned ? v.condemned + ' · ' + CAUSE[v.cause] : '0'], v.reviewed_at ? ['نتيجة المراجعة', 'وُجد ' + v.found + ' من ' + v.shortage + ' · ' + v.note, 1] : null], g: v.shortage && !v.reviewed_at && sup ? K.go('f:review', 'مراجعة', v.id) : '' }; }), 'لا توجد تسليمات اليوم.') +
        K.list('req', 'طلبات التعويض', b.requests.map(function (q) { return { t: DEPT[q.dept], p: 'هالك ' + CAUSE[q.cause] + ' · ' + when(q.at), w: q.done_at ? ['تم التعويض', 'ok'] : ['مفتوح', 'wait'], k: [['العدد', pcs(q.qty)], q.done_at ? ['استلمه', q.done_by] : null], g: !q.done_at && sup && !K.past() ? K.go('f:replaced', 'تسجيل التعويض', q.id) : '' }; }), 'لا توجد طلبات مفتوحة.') +
        (K.past() ? '' : K.list('cus', 'عهدة الأقسام', b.custody.map(function (c) { return { t: DEPT[c.dept], p: c.counted_at ? 'آخر جرد ' + when(c.counted_at) : 'لم تُجرد بعد', w: c.qty == null ? ['غير معروفة', ''] : [pcs(c.qty), 'ink'], g: sup ? K.go('f:count', 'تسجيل جرد', c.dept) : '' }; }))) +
        (work() ? K.foot('f:deliver', 'تسليم نظيف', 'الهالك يُخصم من العهدة ويُرفع به طلب تعويض.') : '');
    }
    var VIEW = { soiled: soiled, wash: wash, clean: clean };
    function short(F) { var r = B().receipts.find(function (x) { return x.id === F.receipt_id; }), n = r ? r.qty - (+F.delivered || 0) - (+F.condemned || 0) : null; return r && F.delivered !== '' ? n < 0 ? 'أكثر من المستلم (' + r.qty + ')' : String(n) : '—'; }
    return {
      rpc: 'hospital_laundry', home: 'soiled', view: function () { return VIEW[K.S.view](); }, up: function (v) { return v === 'soiled' ? null : 'soiled'; },
      how: function (v) { return v === 'clean' ? '<p>العجز = المستلم من القسم ناقص المسلَّم والهالك. يُحسب وحده، ويراجعه المشرف غير من سجَّل التسليم.</p><p>الهالك يُخصم من عهدة القسم ويُفتح به طلب تعويض. العهدة تبدأ من أول جرد.</p>' : v === 'wash' ? '<p>لكل ماكينة دورة واحدة في الوقت نفسه. رقم الدورة تلقائي، والبرنامج والحرارة يكتبهما العامل.</p>' : '<p>كل استلام مرتبط بالقسم وبالغرفة أو السرير حتى التسليم.</p><p>المعدي يُغسل في دورة منفصلة.</p>'; },
      acts: { end: function (id) { K.act('wash_end', { id: id }, 'انتهت الدورة'); } },
      forms: {
        receive: { open: function () { return { dept: '', 'class': '', place: '', qty: '', kg: '' }; }, html: function () { K.show('تسجيل استلام متسخ', K.form(K.choice('القسم المرسل', 'dept', SHORT), K.choice('التصنيف', 'class', { normal: 'عادي', soiled: 'ملوث', infectious: 'معدي' }, { soiled: 'wait', infectious: 'no' }), K.input('الغرفة أو السرير', 'place'), K.number('العدد', 'qty', { h: 1, u: 'قطعة' }), K.number('الوزن', 'kg', { h: 1, u: 'كجم' }), K.auto('توقيت الاستلام', hm(K.now()))), { ok: 'حفظ الاستلام', foot: 'المعدي يُغسل في دورة منفصلة.' }); },
          save: function (F) { return !F.dept ? 'اختر القسم المرسل' : !F.class ? 'اختر التصنيف' : !F.place.trim() ? 'اكتب الغرفة أو السرير' : !(+F.qty >= 1) ? 'اكتب العدد' : !(+F.kg > 0) ? 'اكتب الوزن' : ['receive', { dept: F.dept, 'class': F.class, place: F.place, qty: F.qty, kg: F.kg }, 'تم تسجيل الاستلام']; } },
        wash: { again: ['receipts'], open: function (id) { var free = machines().filter(function (m) { return B().busy.indexOf(m.id) < 0; }); return { receipts: id ? [id] : [], machine_id: free.length === 1 ? String(free[0].id) : '', program: '', temp: '', kg: '' }; }, typed: function (F, n) { if (n === 'kg') F.own = true; },
          html: function (F) {
            var l = waiting(), o = {}, c = {}, m = {}; l.forEach(function (r) { o[r.id] = where(r) + ' · ' + CLASS[r.class][0]; c[r.id] = CLASS[r.class][1]; }); machines().forEach(function (x) { if (B().busy.indexOf(x.id) < 0) m[x.id] = x.name; });
            if (!l.length) return K.show('بدء دورة غسيل', '<p>لا يوجد متسخ بانتظار الغسيل.</p>'); if (!Object.keys(m).length) return K.show('بدء دورة غسيل', '<p>' + (machines().length ? 'كل الماكينات تعمل الآن.' : 'لم تُسجل ماكينات بعد. تُضاف من «الإعداد» ← «الأسماء».') + '</p>');
            if (!F.own) F.kg = F.receipts.length ? String(sum(l.filter(function (r) { return F.receipts.indexOf(r.id) >= 0; }), 'kg')) : '';
            K.show('بدء دورة غسيل', K.form(K.choice('المصدر', 'receipts', o, c, true), K.choice('رقم الماكينة', 'machine_id', m), K.auto('رقم دورة الغسيل', B().next_no, 1), K.number('الكمية', 'kg', { h: 1, u: 'كجم' }), K.input('نوع البرنامج', 'program', { h: 1, list: B().programs }), K.number('الحرارة', 'temp', { h: 1, u: 'مئوية' }), K.auto('اسم العامل', B().me.name)), { ok: 'بدء الدورة', foot: 'المعدي يُغسل في دورة منفصلة.' });
          },
          save: function (F) { return !F.receipts.length ? 'اختر المصدر' : !F.machine_id ? 'اختر الماكينة' : !(+F.kg > 0) ? 'اكتب الكمية' : !F.program.trim() ? 'اكتب البرنامج' : !(+F.temp >= 1) ? 'اكتب الحرارة' : ['wash', { receipts: F.receipts, machine_id: F.machine_id, kg: F.kg, program: F.program, temp: F.temp }, 'بدأت الدورة']; } },
        deliver: { open: function (id) { return { receipt_id: id || '', delivered: '', condemned: '', cause: '' }; }, typed: function (F, n, d) { var e = d.querySelector('[data-short] span'); if (e) e.textContent = short(F); },
          html: function (F) { var l = ready(); if (!l.length) return K.show('تسليم نظيف', '<p>لا يوجد غسيل انتهى وبانتظار التسليم.</p>'); K.show('تسليم نظيف', K.form(K.drop('القسم المستلم والغرفة', 'receipt_id', l.map(function (r) { return [r.id, where(r) + ' · ' + pcs(r.qty)]; })), K.number('العدد المسلَّم', 'delivered', { h: 1, u: 'قطعة' }), K.auto('فرق العجز', short(F), 1).replace('class="auto"', 'class="auto" data-short'), K.number('الهالك', 'condemned', { u: 'قطعة' }), K.choice('سبب الهالك', 'cause', CAUSE)), { ok: 'حفظ التسليم', foot: 'يُخصم الهالك من العهدة، ويُرفع طلب تعويض تلقائيًا.' }); },
          save: function (F) { return !F.receipt_id ? 'اختر القسم المستلم' : F.delivered.trim() === '' ? 'اكتب العدد المسلَّم' : +F.condemned > 0 && !F.cause ? 'اختر سبب الهالك' : ['deliver', { receipt_id: F.receipt_id, delivered: F.delivered, condemned: F.condemned, cause: F.cause }, 'تم التسليم']; } },
        review: { open: function (id) { return { id: id, found: '0', note: '' }; }, html: function (F) { var v = B().deliveries.find(function (x) { return x.id === F.id; }); K.show('مراجعة العجز', K.kv([['القسم', where(v), 1], ['المستلم', v.received], ['المسلَّم', String(v.delivered)], ['الهالك', String(v.condemned)], ['العجز', v.shortage], ['سجَّله', v.by]]) + K.form(K.number('ما وُجد منه', 'found', { u: 'من ' + v.shortage }), K.area('نتيجة المراجعة', 'note')), { ok: 'إغلاق المراجعة', foot: 'ما لم يوجد يُخصم من عهدة القسم.' }); }, save: function (F) { return F.note.trim().length < 2 ? 'اكتب نتيجة المراجعة' : ['review', { id: F.id, found: F.found, note: F.note }, 'تمت المراجعة']; } },
        count: { open: function (d) { return { dept: d, qty: '', note: '' }; }, html: function (F) { var c = B().custody.find(function (x) { return x.dept === F.dept; }); K.show('جرد العهدة', K.form(K.auto('القسم', DEPT[F.dept]), K.auto('المسجل الآن', c.qty == null ? 'لم تُجرد بعد' : pcs(c.qty)), K.number('العدد الفعلي', 'qty', { u: 'قطعة' }), K.area('ملاحظة (اختياري)', 'note')), { ok: 'حفظ الجرد', foot: 'العدد الجديد يحل محل المسجل، ويبقى القديم في السجل.' }); }, save: function (F) { return F.qty.trim() === '' ? 'اكتب العدد' : ['count', { dept: F.dept, qty: F.qty, note: F.note }, 'تم حفظ الجرد']; } },
        replaced: { open: function (id) { return { id: id }; }, html: function (F) { var q = B().requests.find(function (x) { return x.id === F.id; }); K.show('تسجيل التعويض', K.kv([['القسم', DEPT[q.dept]], ['العدد', pcs(q.qty)], ['السبب', CAUSE[q.cause]]]), { ok: 'تم استلام البديل', foot: 'يُضاف العدد إلى عهدة القسم. الصرف من المخازن يُسجَّل هناك.' }); }, save: function (F) { return ['request_done', { id: F.id }, 'تم تسجيل التعويض']; } }
      }
    };
  });
})(window);
