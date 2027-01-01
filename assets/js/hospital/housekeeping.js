/* The housekeeping service of a hospital (owner 2026-12-29): the live map, the cleaning requests with their response time, the daily round.
   Data and rules: 20261230115000_hospital_housekeeping.sql. How a screen is written: kit.js. */
(function (w) {
  'use strict';
  w.SSMPDHospital.service('housekeeping', function (K) {
    var esc = K.esc, when = K.when, hm = K.hm;
    var TAB = { rooms: 'الغرف', jobs: 'الطلبات', round: 'المرور اليومي' };
    var ST = { ready: ['نظيفة وجاهزة', 'ok', 'ok'], normal: ['تنظيف عادي', 'wait', 'drop'], deep: ['تنظيف عميق وتعقيم', 'no', 'warn'], now: ['تحت التنظيف الآن', 'now', 'clock'] };
    var KIND = { after_exit: 'تعقيم بعد خروج', after_case: 'تعقيم بعد حالة', normal: 'تنظيف عادي', urgent: 'نظافة طارئة', spill: 'انسكاب سوائل', theatre_prep: 'تجهيز غرفة عمليات' };
    var ITEM = [['baths', 'الحمامات'], ['halls', 'الممرات'], ['reception', 'الاستقبال'], ['rooms', 'الغرف']], SCORE = { good: 'جيد', fair: 'مقبول', bad: 'غير مقبول' }, SC = { good: 'ok', fair: 'wait', bad: 'no' };
    function B() { return K.S.b; }
    function can() { return [].some.call(arguments, function (d) { return B().duties[d]; }); }
    function by(l, k) { return l.filter(k).length; }
    function job(id) { return B().jobs.find(function (x) { return x.id === id; }); }
    function deep(j) { return j.kind === 'after_exit' || j.kind === 'after_case'; }
    function clean(j) { return deep(j) ? 'التعقيم' : 'التنظيف'; }
    function mins(n) { return n == null ? '' : n < 1 ? 'أقل من دقيقة' : K.span(n); }
    function head(v) { return K.top('النظافة') + K.tabs(TAB, v); }

    function rooms() {
      var b = B(), l = b.rooms, n = function (s) { return by(l, function (r) { return r.state === s; }); }, u = K.S.unit, d = l.filter(function (r) { return r.state === 'deep'; })[0], show = u ? l.filter(function (r) { return r.unit === u; }) : l;
      if (!l.length) return head('rooms') + K.empty('لا توجد غرف بعد', 'تظهر من «لوحة الأسرّة»، والمناطق العامة من «الإعداد».');
      return head('rooms') + K.two(K.hero('جاهزة الآن', n('ready'), 'من ' + l.length, '<bdi dir="ltr">' + Math.round(n('ready') / l.length * 100) + '%</bdi> من الغرف والمناطق', [[n('ready'), 'جاهزة', 'ok'], [n('normal'), 'عادي', 'wait'], [n('deep'), 'عميق', 'no'], [n('now'), 'الآن', 'now']]),
        d ? K.note('no', 'spark', esc(d.name) + ' · ' + esc(d.unit), 'تحتاج تعقيمًا', (d.auto ? 'فُتح الطلب تلقائيًا ' + (d.kind === 'after_exit' ? 'بعد خروج المريض ' : 'بعد الحالة ') : 'طُلب ') + when(d.since), can('cleaner', 'cleaning_supervisor') ? K.go('start', 'بدء التعقيم', d.job) : '') : '') +
        '<section class="calm-card"><div class="calm-lh"><h3>خريطة الغرف ' + K.u(show.length) + '</h3>' + K.btn('f:see-unit', u ? esc(u) : 'القسم', 'quiet') + '</div><div class="rooms">' + show.map(function (r) { var s = ST[r.state]; return '<button type="button" data-a="f:see-room" data-id="' + r.key + '"><b>' + esc(r.name) + '</b><span class="calm-word sti ' + s[1] + '">' + K.I[s[2]] + '<span>' + s[0] + '</span></span><small>' + (u ? '' : esc(r.unit) + (r.since ? ' · ' : '')) + (!r.since ? '' : r.state === 'ready' ? 'منذ ' + when(r.since) : r.state === 'now' ? 'بدأ ' + when(r.since) : (r.auto ? r.kind === 'after_exit' ? 'تلقائي · بعد خروج ' : 'تلقائي · بعد حالة ' : 'منذ ') + when(r.since)) + '</small></button>'; }).join('') + '</div></section>';
    }
    function jobGo(j) {
      if (j.done_at) return ''; if (!j.started_at) return can('cleaner', 'cleaning_supervisor') ? K.go('start', 'بدء ' + clean(j), j.id) : '';
      if (j.bed || deep(j)) return K.go('f:job', j.bed && !can('cleaner') ? 'تأكيد الجاهزية' : 'متابعة ' + clean(j), j.id); return can('cleaner', 'cleaning_supervisor') ? K.go('done', 'إنهاء التنظيف', j.id) : '';
    }
    function jobs() {
      var b = B(), l = b.jobs, wait = by(l, function (j) { return !j.started_at; }), now = by(l, function (j) { return j.started_at && !j.done_at; });
      return head('jobs') + K.hero('متوسط زمن الاستجابة', b.average == null ? '—' : b.average, b.average == null ? '' : 'دقيقة', 'من وقت الطلب إلى وقت البدء، تلقائيًا', [[wait, 'بانتظار البدء', 'wait'], [now, 'الآن', 'now'], [by(l, function (j) { return j.done_at; }), 'انتهى', 'ok']]) +
        K.list('jobs', 'الطلبات', l.map(function (j) { return { t: KIND[j.kind], p: j.place + ' · ' + (j.auto ? 'طلب تلقائي' : 'طلب ' + j.dept), w: j.done_at ? ['انتهى', 'ok'] : j.started_at ? ['تحت التنظيف الآن', 'now'] : ['بانتظار البدء', 'wait'], k: [['الطلب', when(j.asked_at)], ['البدء', when(j.started_at)], ['الانتهاء', when(j.done_at)], ['الاستجابة', mins(j.minutes)], j.worker ? ['العامل', j.worker] : null], g: K.past() ? '' : jobGo(j) }; }), 'لا توجد طلبات.') +
        (can('cleaning_requester', 'ward_nurse', 'cleaning_supervisor') ? K.foot('f:ask', 'طلب تنظيف') : '');
    }
    function draft() { return K.S.draft || { floor: '', s: {} }; }
    function round() {
      var b = B(), names = K.names('floor'), sup = can('cleaning_supervisor') && !K.past(), dr = draft(), h = head('round');
      if (sup) h += K.card('بيانات المرور', '<div class="f"><label class="fl">الدور<input data-g="floor" maxlength="60" list="hsp-floor" value="' + esc(dr.floor) + '"><datalist id="hsp-floor">' + names.map(function (n) { return '<option value="' + esc(n) + '">'; }).join('') + '</datalist></label>' + K.auto('المشرف', b.me.name) + '</div>') +
        '<section class="calm-card"><div class="calm-lh"><h3>تقييم النظافة ' + K.u(by(ITEM, function (i) { return dr.s[i[0]]; }) + ' من 4') + '</h3></div>' + ITEM.map(function (i) { var x = dr.s[i[0]] || {}; return K.check(i[1], (x.note ? '<p>' + esc(x.note) + (x.kind === 'fault' ? ' · عطل صيانة' : '') + (x.picture ? ' · صورة مرفقة' : '') + '</p>' : '') + (x.score && x.score !== 'bad' ? K.btn('f:score', x.note ? 'تعديل الملاحظة' : 'إضافة ملاحظة', 'quiet lnk', i[0] + '|' + x.score) : ''), 'score', i[0], [['good', 'جيد', 'ok'], ['fair', 'مقبول', 'wait'], ['bad', 'غير مقبول', 'no']], x.score || ''); }).join('') + '</section>' + K.foot('round-save', 'حفظ المرور', 'عطل الصيانة يُحوَّل تلقائيًا إلى قسم الصيانة.');
      return h + K.list('faults', 'أعطال الصيانة', b.faults.map(function (f) { return { t: ITEM.find(function (i) { return i[0] === f.item; })[1] + ' · ' + f.floor, p: f.note, w: f.fixed_at ? ['تم الإصلاح', 'ok'] : ['مفتوح', 'wait'], k: [['المشرف', f.by], ['الوقت', when(f.at)], ['الصورة', K.picCell(f.file)], f.fixed_at ? ['ما تم', f.fix_note + ' · ' + f.fixed_by, 1] : null], g: !f.fixed_at && can('maintenance') ? K.go('f:fixed', 'تسجيل الإصلاح', f.id) : '' }; }), 'لا توجد أعطال مفتوحة.') +
        K.list('rounds', 'المرور المسجل', b.rounds.map(function (r) { return { t: r.floor, p: hm(r.at) + ' · ' + r.by, k: ITEM.map(function (i) { var x = r.scores[i[0]]; return [i[1], { h: K.word(SCORE[x.score], SC[x.score]) }]; }), q: ITEM.some(function (i) { return r.scores[i[0]].note; }) ? K.btn('f:see-round', 'الملاحظات', 'quiet', r.id) : '' }; }), 'لم يُسجَّل مرور اليوم.');
    }
    var VIEW = { rooms: rooms, jobs: jobs, round: round };
    return {
      rpc: 'hospital_housekeeping', home: 'rooms', view: function () { return VIEW[K.S.view](); },
      how: function (v) { var b = B(), m = b.clean_minutes, t = b.settings.theatre_minutes; return v === 'jobs' ? '<p>زمن الاستجابة: من وقت الطلب إلى وقت البدء. يُحسب وحده.</p><p>العامل يسجل البدء والانتهاء بزر واحد.</p>' : '<p><b>تنظيف عميق وتعقيم:</b> يُفتح وحده بعد خروج المريض أو نقله من السرير.</p><p>السرير لا يصبح فارغًا في «لوحة الأسرّة» قبل تأكيد التمريض وتأكيد مشرف النظافة، وهما غير العامل الذي قام بالتنظيف.</p>' + (m ? '<p>المدة المتوقعة للسرير ' + K.span(m) + '.</p>' : '') + '<p>المدة المتوقعة لغرفة العمليات: ' + (t ? K.span(t) : 'لم تُحدد بعد') + '. بعد العمليات يعمل الطلب التلقائي مع خطوة العمليات.</p>'; },
      up: function (v) { return v === 'rooms' ? null : 'rooms'; },
      check: function (n, id, v) {
        if (n === 'step') { var p = id.split('|'); return K.act('step', { id: p[0], step: p.slice(1).join('|'), ok: v === 'on' && !job(p[0]).steps.some(function (s) { return s.step === p.slice(1).join('|'); }) }, '', true).then(function (b) { if (b) K.open('job', p[0]); }); }
        if (v === 'bad') return K.open('score', id + '|bad'); var d = K.S.draft = draft(), old = d.s[id] || {}; d.s[id] = { score: v, note: old.score === 'bad' ? '' : old.note || '', kind: old.kind, picture: old.score === 'bad' ? null : old.picture }; K.paint();
      },
      type: function (n, v) { var d = K.S.draft = draft(); d[n] = v; },
      acts: {
        start: function (id) { var j = job(id); K.act('start', { id: id }, 'بدأ ' + clean(j)); }, done: function (id) { K.act('done', { id: id }, 'انتهى التنظيف'); }, unit: function (u) { K.S.unit = u; K.shut(); K.paint(); },
        nurse: function (id) { K.act('confirm', { id: id, side: 'nurse' }, 'تم تأكيد التمريض'); }, supervisor: function (id) { K.act('confirm', { id: id, side: 'supervisor' }, 'تم تأكيد الإشراف'); },
        'round-save': function () { var d = draft(), miss = ITEM.find(function (i) { return !d.s[i[0]]; }); if (!d.floor.trim()) return K.fail('اكتب الدور'); if (miss) return K.fail('اختر تقييم: ' + miss[1]); K.act('round', { floor: d.floor, scores: d.s }, 'تم حفظ المرور').then(function (b) { if (b) { K.S.draft = null; K.paint(); } }); }
      },
      forms: {
        'see-unit': { html: function () { var u = {}; B().rooms.forEach(function (x) { u[x.unit] = 1; }); K.show('القسم', '<div class="menu">' + [''].concat(Object.keys(u)).map(function (x) { return '<button type="button" data-a="unit" data-id="' + esc(x) + '">' + (x ? esc(x) : 'كل الأقسام') + '</button>'; }).join('') + '</div>'); } },
        'see-room': { html: function (F) {
          var r = B().rooms.find(function (x) { return x.key === F._id; }), j = r.job && job(r.job), s = ST[r.state]; if (j && j.started_at && (j.bed || deep(j))) return K.open('job', j.id);
          var act = !j || K.past() || !can('cleaner', 'cleaning_supervisor') ? '' : j.started_at ? ['done', 'إنهاء التنظيف'] : ['start', 'بدء ' + clean(j)], ask = !K.past() && can('cleaning_requester', 'ward_nurse', 'cleaning_supervisor');
          K.show(esc(r.name), '<div>' + K.word(s[0], s[1]) + '</div>' + K.kv([['القسم', r.unit], j ? ['الطلب', KIND[j.kind]] : null, r.since ? [r.state === 'ready' ? 'آخر تنظيف' : 'الوقت', when(r.since)] : null]), { second: (act ? '<button type="button" class="calm-btn primary" data-a="' + act[0] + '" data-id="' + esc(j.id) + '">' + act[1] + '</button>' : '') + (ask ? K.btn('f:ask', 'طلب تنظيف', 'outline', r.key) : '') + (act || ask ? '' : K.btn('x', 'رجوع', 'outline')) });
        } },
        job: { open: function (id) { return { id: id }; }, html: function (F) {
          var j = job(F.id), b = B(), steps = deep(j) ? b.settings.deep_steps || [] : [], done = function (s) { return j.steps.some(function (x) { return x.step === s; }); }, work = can('cleaner', 'cleaning_supervisor'), left = steps.some(function (s) { return !done(s); });
          function side(l, name, at, k, d) { return at ? K.fl(l, 0, '<div class="auto"><span>' + esc(name) + '</span><small>أكّد ' + when(at) + '</small></div>') : can(d) && !j.mine && !left && j.worker !== b.me.name ? K.fl(l, 0, K.btn(k, 'تأكيد الجاهزية باسم ' + esc(b.me.name), 'outline', j.id)) : K.auto(l, 'بانتظار التأكيد').replace('<small>تلقائي</small>', ''); }
          K.show(clean(j) + ' · ' + esc(j.place), K.kv([['السبب', KIND[j.kind]], [j.auto ? 'فُتح تلقائيًا' : 'الطلب', when(j.asked_at)], ['بدأ', when(j.started_at)], ['العامل', j.worker]]) + (steps.length ? '<div>' + steps.map(function (s) { return '<div class="ck"><h4>' + esc(s) + '</h4><div class="ch" data-ck="step" data-id="' + esc(j.id + '|' + s) + '"><button type="button" class="ok" data-v="on" aria-pressed="' + done(s) + '"' + (work ? '' : ' disabled') + '>' + (done(s) ? '✓ ' : '') + 'تم</button></div></div>'; }).join('') + '</div>' : deep(j) ? '<p>خطوات التعقيم لم تُحدد بعد. يضيفها السوبر أدمن من «الإعداد».</p>' : '') +
            (j.bed ? K.form(side('تأكيد التمريض', j.nurse, j.nurse_at, 'nurse', 'ward_nurse'), side('تأكيد الإشراف', j.supervisor, j.supervisor_at, 'supervisor', 'cleaning_supervisor')) : ''), { second: j.bed || !work ? K.btn('x', 'رجوع', 'outline') : '<button type="button" class="calm-btn primary" data-a="done" data-id="' + esc(j.id) + '">إنهاء ' + clean(j) + '</button>' + K.btn('x', 'رجوع', 'outline'), foot: j.bed ? 'بعد التأكيدين تصبح الغرفة «فارغة» في لوحة الأسرّة. لا يؤكد من قام بالتنظيف.' : '' });
        } },
        ask: { open: function (k) { return { place_key: k || '', kind: '', dept: '' }; }, html: function () { K.show('طلب تنظيف', K.form(K.input('القسم الطالب', 'dept', { list: K.depts() }), K.choice('نوع الطلب', 'kind', { urgent: KIND.urgent, spill: KIND.spill, theatre_prep: KIND.theatre_prep, normal: KIND.normal }), K.drop('المكان', 'place_key', B().rooms.map(function (r) { return [r.key, r.name + ' · ' + r.unit]; })), K.auto('وقت الطلب', hm(K.now()))), { ok: 'إرسال الطلب', foot: 'البدء والانتهاء يسجلهما العامل بزر واحد، ويُحسب زمن الاستجابة تلقائيًا.' }); },
          save: function (F) { return !F.dept.trim() ? 'اكتب القسم الطالب' : !F.kind ? 'اختر نوع الطلب' : !F.place_key ? 'اختر المكان' : ['ask', { place_key: F.place_key, kind: F.kind, dept: F.dept }, 'أُرسل الطلب']; } },
        score: { open: function (id) { var p = id.split('|'), x = draft().s[p[0]] || {}; return { k: p[0], score: p[1], note: x.note || '', kind: x.kind || '', picture: x.picture || null }; }, html: function (F) { K.show('الملاحظة: ' + ITEM.find(function (i) { return i[0] === F.k; })[1], K.form(K.area('الملاحظة', 'note'), K.photo('صورة الملاحظة', 'picture'), K.choice('نوع الملاحظة', 'kind', { cleaning: 'نظافة', fault: 'عطل صيانة' })), { ok: 'حفظ الملاحظة', foot: 'عطل الصيانة يُحوَّل تلقائيًا إلى قسم الصيانة عند حفظ المرور.' }); },
          save: function (F) { if (F.note.trim().length < 2) return 'اكتب الملاحظة'; if (!F.kind) return 'اختر نوع الملاحظة'; var d = K.S.draft = draft(); d.s[F.k] = { score: F.score, note: F.note.trim(), kind: F.kind, picture: F.picture }; K.shut(); K.paint(); } },
        fixed: { open: function (id) { return { id: id, note: '' }; }, html: function (F) { var f = B().faults.find(function (x) { return x.id === +F.id; }); K.show('تسجيل الإصلاح', K.kv([['المكان', ITEM.find(function (i) { return i[0] === f.item; })[1] + ' · ' + f.floor], ['العطل', f.note, 1]]) + K.form(K.area('ما تم', 'note')), { ok: 'حفظ' }); }, save: function (F) { return F.note.trim().length < 2 ? 'اكتب ما تم' : ['fixed', { id: F.id, note: F.note }, 'تم تسجيل الإصلاح']; } },
        'see-round': { html: function (F) { var r = B().rounds.find(function (x) { return x.id === F._id; }); K.show('المرور: ' + esc(r.floor), ITEM.filter(function (i) { return r.scores[i[0]].note; }).map(function (i) { var x = r.scores[i[0]]; return '<div><h4>' + i[1] + '</h4><p style="font-size:13px;color:var(--calm-mut)">' + esc(x.note) + (x.kind === 'fault' ? ' · عطل صيانة' : '') + '</p>' + (x.file ? K.btn('pic', 'عرض الصورة', 'quiet lnk', x.file) : '') + '</div>'; }).join('')); } }
      }
    };
  });
})(window);
