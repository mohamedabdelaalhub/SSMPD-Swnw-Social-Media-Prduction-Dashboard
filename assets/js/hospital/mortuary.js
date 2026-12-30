/* The mortuary service of a hospital (owner 2026-12-29): receiving and identity, washing and shrouding, belongings and release. No colours on these screens (neutral).
   Data and rules: 20261230125000_hospital_mortuary.sql. How a screen is written: kit.js. */
(function (w, d) {
  'use strict';
  w.SSMPDHospital.service('mortuary', function (K) {
    var esc = K.esc, when = K.when;
    var TAB = { receive: 'الاستلام والهوية', wash: 'التغسيل والتكفين', release: 'التسليم والأمانات' }, SRC = { inner: 'الداخلية', emergency: 'الطوارئ', outside: 'خارجي' }, WHY = { match: 'مطابقة الهوية', legal: 'إجراء قانوني' };
    function B() { return K.S.b; }
    function can() { return [].some.call(arguments, function (x) { return B().duties[x]; }); }
    function work() { return can('mortuary_worker', 'mortuary_supervisor'); }
    function find(id) { return B().cases.find(function (c) { return c.id === id; }); }
    function head(v) { return K.top('مغسلة الموتى') + K.tabs(TAB, v); }
    function code(c) { return 'كود الحالة ' + c.code; }
    function full(v) { return v ? K.date(v) + ' ' + K.hm(v) : '—'; }
    function nid(c) { return { h: c.national ? '<bdi dir="ltr">' + esc(c.national) + '</bdi>' + (can('mortuary_id_viewer') ? ' ' + K.btn('f:see-nid', 'عرض', 'quiet lnk', c.id) : '') : 'غير مسجل' }; }
    function goods(x) { return [x.shroud ? 'كفن ' + x.shroud : '', x.supplies ? 'مستلزمات تطهير ' + x.supplies : ''].filter(Boolean).join(' · ') || 'لا يوجد'; }

    function receive() {
      var l = B().cases, now = l.filter(function (c) { return !c.out_at; }), old = now[0];
      return head('receive') + K.hero('الحالات بالثلاجة الآن', now.length, '', old ? 'أقدم حالة: منذ ' + K.span((K.now() - K.ms(old.in_at)) / 6e4) : 'لا توجد حالات') +
        K.list('cases', 'السجل', l.map(function (c) { return { t: c.name, p: code(c), w: c.out_at ? ['تم التسليم', ''] : ['بالثلاجة', 'ink'], k: [['الرقم القومي', nid(c), 1], ['محوَّل من', SRC[c.source]], ['وقت الوفاة', full(c.died_at)], ['دخول الثلاجة', full(c.in_at)], ['رقم العين', c.drawer]], g: c.out_at || !work() ? '' : K.go('v:wash', 'التغسيل والتكفين'), q: c.out_at ? '' : K.btn('f:see-label', 'طباعة السوار', 'quiet', c.id) }; }), 'لا توجد حالات.') +
        (work() ? K.foot('f:receive', 'تسجيل استلام') : '');
    }
    function wash() {
      return head('wash') + K.list('wash', 'الحالات', B().cases.map(function (c) { var x = c.wash || {}; return { t: c.name, p: code(c), w: x.ended_at ? ['اكتمل', 'ink'] : x.started_at ? ['بدأ', 'ink'] : ['لم يبدأ', ''], k: [['المغسِّل', x.washer], ['البدء', full(x.started_at)], ['الانتهاء', full(x.ended_at)], ['المستلزمات المصروفة', c.wash ? goods(x) : '', 1]], g: c.out_at || !work() ? '' : x.ended_at ? K.go('v:release', 'التسليم والأمانات') : K.go('f:wash', x.started_at ? 'تسجيل الانتهاء' : 'تسجيل البدء', c.id) }; }), 'لا توجد حالات.');
    }
    function state(c) { var r = c.release; return c.out_at ? ['تم التسليم', ''] : r ? ['بانتظار توقيع المشرف', 'ink'] : !c.wash ? ['لم يُسجَّل التغسيل', ''] : !c.wash.ended_at ? ['تحت التغسيل', ''] : ['جاهز للتسليم', 'ink']; }
    function release() {
      return head('release') + K.list('rel', 'الحالات', B().cases.map(function (c) {
        var r = c.release || {}, sign = c.release && !c.out_at && r.approval.steps[0].can;
        return { t: c.name, p: code(c) + (!c.release && c.refused ? ' · أُعيد للتصحيح: ' + c.refused : ''), w: state(c), k: [['الأمانات', c.out_at ? 'سُلِّمت: ' + r.belongings : r.belongings], ['المستلِم', r.receiver], ['صلة القرابة', r.relation], ['صورة البطاقة', { h: c.release ? 'مرفقة' + (can('mortuary_id_viewer') ? ' ' + K.btn('f:see-card', 'عرض', 'quiet lnk', c.id) : ' · للمصرح لهم') : 'لم تُرفق' }], ['تصريح الدفن / شهادة الوفاة', r.paper_no ? 'رقم ' + r.paper_no : '', 1], ['وقت الخروج', full(c.out_at)]],
          g: c.out_at ? '' : sign ? K.go('f:sign', 'توقيع المشرف', c.id) : c.release || !work() ? '' : c.wash && c.wash.ended_at ? K.go('f:release', 'تسجيل التسليم', c.id) : K.go('f:wash', c.wash ? 'تسجيل انتهاء التغسيل' : 'تسجيل التغسيل', c.id), q: c.out_at ? K.btn('f:see-record', 'عرض السجل', 'quiet', c.id) : can('mortuary_supervisor') && !c.release ? K.btn('f:correct', 'تصحيح البيانات', 'quiet', c.id) : '' };
      }), 'لا توجد حالات.');
    }
    var VIEW = { receive: receive, wash: wash, release: release };
    function identity(c, what) { return K.rpc('hospital_mortuary_identity', { p_branch: K.S.branch, p_case: c.id, p_what: what, p_reason: WHY[K.F.reason] }); }
    function reasonForm(title, what, ok) { return { open: function (id) { return { id: id, reason: '' }; }, html: function (F) { var c = find(F.id); K.show(title, K.form(K.auto('الحالة', c.code + ' · ' + c.name), K.choice('سبب الاطلاع', 'reason', WHY)), { ok: ok, a: 'open-' + what, foot: 'للمصرح لهم فقط، ويُسجَّل اسم من اطَّلع ووقته.' }); } }; }
    function look(what, show) { return function () { if (!K.F.reason) return K.fail('اختر سبب الاطلاع'); var c = find(K.F.id); identity(c, what).then(function (r) { show(c, r); }, function (e) { K.fail(K.say(e)); }); }; }
    function bracelet(c) { return K.input('كود السوار', 'bracelet', { x: 'placeholder="' + esc(c ? 'اقرأه من السوار' : '') + '" autocomplete="off"' }); }
    function match(F, c) { return F.bracelet.trim() === c.code ? '' : F.bracelet.trim() ? 'كود السوار لا يطابق هذه الحالة' : 'اكتب كود السوار'; }
    return {
      rpc: 'hospital_mortuary', home: 'receive', neutral: true, view: function () { return VIEW[K.S.view](); }, up: function (v) { return v === 'receive' ? null : 'receive'; },
      how: function () { return '<p>لكل حالة كود واحد على السوار، ويُطابق في كل خطوة.</p><p>الرقم القومي وصورة بطاقة المستلِم لا يظهران في القوائم. يفتحهما المصرح له فقط، ويُسجَّل السبب.</p><p>لا يتم التسليم قبل تسجيل التغسيل حتى انتهائه.</p><p>التسليم يكتمل بتوقيع المستلِم، ثم توقيع المشرف من حسابه.</p>'; },
      acts: {
        'open-number': look('number', function (c, r) { K.show('الرقم القومي', K.kv([['الحالة', c.code + ' · ' + c.name, 1], ['الرقم القومي', { h: '<bdi dir="ltr" data-number>' + esc(r.number) + '</bdi>' }, 1]])); }),
        'open-card': look('card', function (c, r) { K.show('صورة بطاقة المستلِم', '<img class="pic" alt="صورة بطاقة المستلِم" src="data:' + r.mime + ';base64,' + r.b64 + '">'); }),
        print: function (id) {
          var c = find(id), f = d.createElement('iframe'); f.setAttribute('aria-hidden', 'true'); f.setAttribute('data-label-print', c.code); f.style.cssText = 'position:fixed;width:0;height:0;border:0;visibility:hidden';
          f.srcdoc = '<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><style>@page{margin:4mm}body{font:700 14pt sans-serif;text-align:center;margin:0}b{display:block;font-size:30pt;direction:ltr;unicode-bidi:isolate}</style><body><b>' + esc(c.code) + '</b>' + esc(c.name) + '<br>' + esc(full(c.in_at)) + '</body></html>';
          f.onload = function () { f.contentWindow.focus(); f.contentWindow.print(); setTimeout(function () { f.remove(); }, 60000); }; d.body.appendChild(f);
        },
        refuse: function () { var F = K.F; if (F.note.trim().length < 3) return K.fail('اكتب سبب الإعادة'); K.act('sign', { id: F.id, bracelet: F.bracelet, ok: false, note: F.note }, 'أُعيد للتصحيح'); }
      },
      forms: {
        receive: { open: function () { return { bracelet: '', name: '', national_no: '', source: '', died_at: '', in_at: K.field(K.now()), drawer: '' }; },
          html: function () { K.show('تسجيل استلام', K.form(K.auto('كود الحالة', B().next_code, 1), K.input('السوار أو الملصق', 'bracelet', { h: 1, x: 'autocomplete="off"' }), K.input('اسم المتوفى', 'name'), K.input('الرقم القومي', 'national_no', { x: 'inputmode="numeric" autocomplete="off" dir="ltr"' }), K.choice('القسم المحوَّل منه', 'source', { inner: 'داخلي', emergency: 'طوارئ', outside: 'خارجي' }), K.time('وقت الوفاة', 'died_at'), K.time('وقت الدخول', 'in_at'), K.input('رقم عين الثلاجة (إن وُجد)', 'drawer')), { ok: 'حفظ الاستلام', foot: 'يُطابق كود السوار مع السجل قبل الحفظ. الرقم القومي يظهر بعدها بآخر 4 أرقام فقط.' }); },
          save: function (F) { return F.bracelet.trim() !== B().next_code ? 'كود السوار لا يطابق كود الحالة' : F.name.trim().length < 2 ? 'اكتب اسم المتوفى' : !F.source ? 'اختر القسم المحوَّل منه' : !F.died_at ? 'اكتب وقت الوفاة' : !F.in_at ? 'اكتب وقت الدخول' : ['receive', { bracelet: F.bracelet, name: F.name, national_no: F.national_no, source: F.source, died_at: F.died_at, in_at: F.in_at, drawer: F.drawer }, 'تم تسجيل الاستلام']; } },
        'see-nid': reasonForm('عرض الرقم القومي', 'number', 'عرض الرقم'), 'see-card': reasonForm('عرض صورة البطاقة', 'card', 'عرض الصورة'),
        'see-label': { html: function (F) { var c = find(F._id); K.show('طباعة السوار', '<div style="text-align:center"><b style="font-size:28px;display:block">' + esc(c.code) + '</b>' + esc(c.name) + '<br>' + esc(full(c.in_at)) + '</div>', { second: '<button type="button" class="calm-btn primary" data-a="print" data-id="' + c.id + '">طباعة</button>' + K.btn('x', 'رجوع', 'outline') }); } },
        wash: { open: function (id) { var x = find(id).wash || {}; return { id: id, bracelet: '', washer: x.washer || '', started_at: x.started_at ? K.field(x.started_at) : K.field(K.now()), ended_at: x.started_at ? K.field(K.now()) : '', shroud: x.washer ? String(x.shroud) : '', supplies: x.washer ? String(x.supplies) : '' }; },
          html: function (F) { var c = find(F.id); K.show('التغسيل والتكفين', K.form(K.auto('الحالة', c.name), bracelet(c), K.input('اسم المغسِّل أو المغسِّلة', 'washer', { list: B().washers }), K.time('البدء', 'started_at'), K.time('الانتهاء (يُترك فارغًا حتى يكتمل)', 'ended_at'), K.number('كفن', 'shroud', { h: 1, u: 'عدد' }), K.number('مستلزمات تطهير', 'supplies', { h: 1, u: 'عدد' })), { ok: 'حفظ', foot: 'تُسجل المستلزمات هنا. صرفها من المخزن يُسجَّل في المخازن.' }); },
          save: function (F) { return match(F, find(F.id)) || (F.washer.trim().length < 2 ? 'اكتب اسم المغسِّل أو المغسِّلة' : !F.started_at ? 'اكتب وقت البدء' : ['wash', { id: F.id, bracelet: F.bracelet, washer: F.washer, started_at: F.started_at, ended_at: F.ended_at, shroud: F.shroud, supplies: F.supplies }, 'تم الحفظ']); } },
        release: { open: function (id) { return { id: id, bracelet: '', belongings: '', receiver: '', relation: '', paper_no: '', picture: null, sig: '' }; },
          html: function (F) { K.show('تسجيل التسليم', K.form(K.auto('الحالة', find(F.id).name), bracelet(find(F.id)), K.area('جرد الأمانات', 'belongings'), K.input('اسم المستلِم', 'receiver', { h: 1 }), K.input('صلة القرابة', 'relation', { h: 1, list: ['أب', 'أم', 'أخ', 'أخت', 'ابن', 'ابنة', 'زوج', 'زوجة'] }), K.photo('صورة البطاقة', 'picture', 'إرفاق · لا تظهر في القوائم'), K.input('رقم تصريح الدفن / شهادة الوفاة', 'paper_no'), K.sign('المستلِم', 'sig', F.receiver || 'المستلِم'), K.signed('المشرف', '', '')), { ok: 'حفظ وإرسال للمشرف', foot: 'لا يكتمل التسليم دون الرقم والتوقيعين. وقت الخروج يُسجَّل مع توقيع المشرف.' }); },
          save: function (F) { return match(F, find(F.id)) || (F.belongings.trim().length < 2 ? 'اكتب جرد الأمانات، أو «لا توجد»' : F.receiver.trim().length < 2 ? 'اكتب اسم المستلِم' : F.relation.trim().length < 2 ? 'اكتب صلة القرابة' : !F.picture ? 'أرفق صورة البطاقة' : F.paper_no.trim().length < 2 ? 'اكتب رقم تصريح الدفن أو شهادة الوفاة' : F.sig.length < 20 ? 'توقيع المستلِم مطلوب' : ['release', { id: F.id, bracelet: F.bracelet, belongings: F.belongings, receiver: F.receiver, relation: F.relation, picture: F.picture, paper_no: F.paper_no, sig: F.sig }, 'بانتظار توقيع المشرف']); } },
        sign: { open: function (id) { return { id: id, bracelet: '', sig: '', note: '' }; }, html: function (F) { var c = find(F.id), r = c.release; K.show('توقيع المشرف', K.kv([['الحالة', c.name], ['الأمانات', r.belongings], ['المستلِم', r.receiver], ['صلة القرابة', r.relation], ['التصريح / الشهادة', 'رقم ' + r.paper_no], ['سجَّله', r.by]]) + K.form(bracelet(c), K.signed('المستلِم', r.receiver_sig, r.receiver, r.at), K.sign('المشرف', 'sig', B().me.name), K.area('سبب الإعادة (عند الإعادة)', 'note')), { ok: 'إتمام التسليم', second: K.btn('refuse', 'إعادة للتصحيح', 'outline'), foot: 'لا يوقّع من سجَّل التسليم.' }); }, save: function (F) { return match(F, find(F.id)) || (F.sig.length < 20 ? 'توقيع المشرف مطلوب' : ['sign', { id: F.id, bracelet: F.bracelet, ok: true, sig: F.sig }, 'تم التسليم']); } },
        correct: { open: function (id) { var c = find(id); return { id: id, name: c.name, national_no: '', drawer: c.drawer || '', reason: '' }; }, html: function (F) { K.show('تصحيح البيانات', K.form(K.auto('كود الحالة', find(F.id).code), K.input('اسم المتوفى', 'name'), K.input('رقم قومي جديد (يُترك فارغًا إذا كان صحيحًا)', 'national_no', { x: 'inputmode="numeric" autocomplete="off" dir="ltr"' }), K.input('رقم عين الثلاجة', 'drawer'), K.area('سبب التصحيح', 'reason')), { ok: 'حفظ التصحيح', foot: 'يُسجَّل اسم من صحح والبيان السابق.' }); }, save: function (F) { return F.reason.trim().length < 3 ? 'اكتب سبب التصحيح' : ['correct', { id: F.id, name: F.name, national_no: F.national_no, drawer: F.drawer, reason: F.reason }, 'تم التصحيح']; } },
        'see-record': { html: function (F) { var c = find(F._id), r = c.release, x = c.wash; K.show('سجل الحالة ' + esc(c.code), K.kv([['الاسم', c.name, 1], ['وقت الوفاة', full(c.died_at)], ['دخول الثلاجة', full(c.in_at)], ['المغسِّل', x && x.washer], ['انتهاء التغسيل', x && full(x.ended_at)], ['الأمانات', r.belongings, 1], ['المستلِم', r.receiver + ' · ' + r.relation, 1], ['التصريح / الشهادة', 'رقم ' + r.paper_no], ['وقت الخروج', full(c.out_at)]]) + K.form(K.signed('المستلِم', r.receiver_sig, r.receiver, r.at), K.signed('المشرف', r.supervisor_sig, r.approval.steps[0].by, r.done_at))); } }
      }
    };
  });
})(window, document);
