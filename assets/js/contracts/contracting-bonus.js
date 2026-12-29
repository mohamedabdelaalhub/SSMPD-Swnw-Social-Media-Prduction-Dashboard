/* The contracting team's target and bonus (owner and medical director 2026-12-29; the look was approved from pictures). Loaded by contract-navigation.js when it is opened.
   Every rule, right and figure is on the server (20261229900000_contracting_bonus.sql): _state = the entity of the branch I work in and as what (another one is never on this screen; «كل الفروع» → choose a branch first), _my = my own month only, _board = the team of one entity,
   _setup = rates, targets and who follows which entity, _act = changes. No rate is written here, and nothing here approves or pays a bonus: a closed month says «waiting for approval». */
(function (w, d) {
  'use strict';
  var S = null, root = null;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var I = { back: svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), x: svg('<path d="M6 6l12 12M18 6L6 18"/>'), more: svg('<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>'), find: svg('<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>'), clock: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'), bad: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>') };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v) { return w.SSMPDMoney.format(v); }
  function m(v) { return '<bdi dir="ltr">' + n(v) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function pc(v) { return '<bdi dir="ltr">' + w.SSMPDMoney.format(v, { max: 3 }) + '%</bdi>'; }
  function mon(v) { return new Date(v + 'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', year: 'numeric', timeZone: 'UTC' }); }
  function dy(v) { return new Date(v + 'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }); }
  function add(v, k) { var x = new Date(v + 'T12:00:00Z'); x.setUTCMonth(x.getUTCMonth() + k); return x.toISOString().slice(0, 10); }
  function rpc(name, a) {
    return Promise.resolve(w.SSMPDDb.client.rpc('contracting_bonus_' + name, a || {})).then(function (r) {
      if (!r.error) return r.data; var t = r.error.message || '', e = new Error(/[\u0600-\u06ff]/.test(t) ? t : 'انقطع الاتصال أو الخادم لا يستجيب. ما كتبته ما زال موجودًا.'); if (e.message !== t && w.console) w.console.warn('contracting-bonus:', t); throw e;
    });
  }
  /* ---------- pieces ---------- */
  function go(a, t, x) { return '<button type="button" class="calm-go" data-a="' + a + '"' + (x || '') + '>' + t + '</button>'; }
  function btn(a, t, k, x) { return '<button type="button" class="calm-btn ' + (k || 'quiet') + '" data-a="' + a + '"' + (x || '') + '>' + t + '</button>'; }
  function top(t, sub, tools) { return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-a="back" aria-label="رجوع">' + I.back + '</button><div class="tt"><h2>' + t + '</h2><small><b>' + esc(S.org.name) + '</b>' + (sub ? ' · ' + sub : '') + '</small></div>' + (tools ? '<button type="button" class="calm-icon-btn" data-a="more" aria-label="المزيد">' + I.more + '</button>' : '') + '<button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + I.x + '</button></header>'; }
  function hero(t, big, p, rest, why) { return '<section class="calm-card calm-hero"><div class="hd">' + t + (why ? btn('why', 'شرح') : '') + '</div><span class="big">' + big + '</span><p>' + p + '</p>' + (rest || '') + '</section>'; }
  function parts(l) { return '<div class="parts">' + l.map(function (x) { return '<div>' + x[0] + '<b>' + x[1] + '</b></div>'; }).join('') + '</div>'; }
  function bar(p) { return '<div class="bar"><i style="width:' + Math.max(0, Math.min(100, p || 0)) + '%"></i></div>'; }
  function note(k, t, em, p, act, ic) { return '<section class="calm-note ' + k + '"><span class="calm-cir">' + (ic || I.clock) + '</span><h3>' + t + (em ? ' <em>' + em + '</em>' : '') + '</h3><div></div><p>' + p + '</p>' + (act ? '<div class="calm-acts">' + act + '</div>' : '') + '</section>'; }
  function card(t, body, count, tool, cls) { return '<section class="calm-card ' + (cls || '') + '"><div class="calm-lh"><h3>' + t + (count != null ? ' <span class="calm-u">' + count + '</span>' : '') + '</h3>' + (tool || '') + '</div>' + body + '</section>'; }
  function empty(t, p) { return '<div class="calm-card calm-empty"><span class="calm-cir">' + I.clock + '</span><b>' + t + '</b>' + p + '</div>'; }
  function cell(t, v) { return '<div class="c"><small>' + t + '</small><b>' + v + '</b></div>'; }
  function fld(l, name, v, u, x) { return '<label class="fld">' + l + '<span class="val"><input class="calm-input" inputmode="decimal" autocomplete="off" name="' + name + '" value="' + esc(v == null ? '' : v) + '"' + (x || '') + '><i>' + u + '</i></span></label>'; }
  function ck(l, name, on) { return '<label class="ck"><input type="checkbox" name="' + name + '"' + (on ? ' checked' : '') + '>' + l + '</label>'; }
  function sum(l, f) { return (l || []).reduce(function (s, x) { return s + Number(f(x) || 0); }, 0); }
  function word(p) { return p.target == null ? '<span class="calm-word wait">لا يوجد تارجت معتمد</span>' : p.step ? '<span class="calm-word">الشريحة من ' + pc(p.step.from) + '</span>' : '<span class="calm-word wait">أقل من أول شريحة</span>'; }

  /* ---------- the calculation, one line for each step ---------- */
  var CH = { cash: 'نقدي', credit: 'آجل' }, WHY = { off: 'لا يُخصم حسب الإعداد', late: 'بعد مدة الاسترداد، لا يُخصم', open: 'يُحسب بعد إغلاق الشهر', before: 'قبل بداية البونص، لا يُخصم', deducted: '' };
  function eq(p) {
    return '<div class="eq">' + p.lines.map(function (l) {
      if (l.k === 'cash' || l.k === 'credit') return (Number(l.costs) ? '<div><span>' + CH[l.k] + ': ' + n(l.collected) + '، تكلفة تُخصم ' + n(l.costs) + '</span><span>' + m(l.base) + '</span></div>' : '') + '<div data-k="' + l.k + '"><span>' + CH[l.k] + ': ' + n(l.base) + ' × ' + pc(l.rate) + '</span><span>' + m(l.value) + '</span></div>';
      if (l.k === 'clawback') return '<div data-k="clawback"><span>استرداد ' + CH[l.channel] + ' من ' + mon(l.month) + ': ' + n(l.amount) + (WHY[l.state] ? ' (' + WHY[l.state] + ')' : '') + '</span><span>' + m(l.value) + '</span></div>';
      if (l.k === 'activation') return '<div data-k="activation"><span>مكافأة تفعيل عقد: ' + esc(l.entity) + '</span><span>' + m(l.value) + '</span></div>';
      return '<div data-k="carry"><span>متبقٍ من ' + mon(l.month) + '</span><span>' + m(l.value) + '</span></div>';
    }).join('') + (Number(p.carry) ? '<div><span>يُخصم من الشهر التالي</span><span>' + m(p.carry) + '</span></div>' : '') + '</div>';
  }
  function actList(l, all) {
    return card('عقود جديدة', l.map(function (x) {
      var st = x.granted_month ? '<span class="calm-word ok">احتُسبت في ' + mon(x.granted_month) + '</span>' : x.reached ? '<span class="calm-word ok">اكتمل التحصيل</span>' : '<span class="calm-word">حُصِّل ' + n(x.collected) + ' من ' + n(x.need) + '</span>';
      var ch = all && x.reached && !x.granted_month && S.b.version && S.b.version.activation_rule === 'manager' && !S.b.closed_at;
      return '<div class="r two"><div><h4>' + esc(x.entity) + '</h4>' + (all ? '<p>' + (x.admin ? esc(x.admin) : 'بدون موظف') + '</p>' : '') + st + '</div>' + cell('المكافأة', m(x.amount)) + (ch ? '<div class="full acts">' + go('amount', 'تحديد المكافأة', ' data-id="' + x.contract_id + '"') + '</div>' : '') + '</div>';
    }).join(''), l.length);
  }

  /* ---------- the manager's month ---------- */
  function board() {
    var b = S.b, now = b.month === b.this_month;
    if (b.before_start) return top('تارجت التعاقدات', mon(b.month), true) + pend() + empty(b.first_month ? 'لا توجد بيانات قبل البداية' : 'لم يبدأ العمل بالبونص', b.first_month ? 'يبدأ البونص من ' + mon(b.first_month) + '.' : 'أدخل النسب والتارجت من الإعداد، ثم يعتمدها المالك.') + '<div class="foot"><p></p>' + btn('setup', 'الإعداد', 'primary') + '</div>';
    var P = b.people || [], got = sum(P, function (x) { return x.collected; }), tg = sum(P, function (x) { return x.target; }), bon = sum(P, function (x) { return x.target == null ? 0 : x.total; }), cash = sum(P, function (x) { return x.cash; }), un = b.unassigned || { amount: 0, entities: [] }, due = sum(b.open_claims, function (x) { return x.amount; });
    if (!now) return top('بونص الشهر', mon(b.month), true) + pend() + hero(b.closed_at ? 'إجمالي البونص للاعتماد' : 'إجمالي البونص قبل الإغلاق', m(bon), (P.length === 1 ? 'موظف واحد' : P.length === 2 ? 'موظفان' : P.length + (P.length > 10 ? ' موظفًا' : ' موظفين')), parts([['المحصَّل', m(got)], ['التارجت', m(tg)], ['الحالة', b.closed_at ? '<span class="calm-word wait">بانتظار الاعتماد</span>' : 'لم يُغلق']]), true) +
      (P.length ? card('الموظفون', P.map(function (p) { return '<div class="r"><div><h4>' + esc(p.name) + '</h4><p>' + (p.target == null ? 'لا يوجد تارجت معتمد' : pc(p.percent) + ' من التارجت') + '</p></div>' + cell('البونص', m(p.target == null ? 0 : p.total)) + '<div class="full">' + eq(p) + '</div></div>'; }).join(''), P.length, '', 'bn') : empty('لا يوجد موظفون', 'أضف فريق التعاقدات من الإعداد.')) +
      (b.closed_at ? '' : unCard(un)) + (b.activations && b.activations.length ? actList(b.activations, true) : '') +
      '<div class="foot"><p>' + (b.closed_at ? 'لا يُصرف شيء من هذه الشاشة، ولم يُسجَّل أي قيد.' : 'بعد الإغلاق تثبت الأرقام وتنتظر الاعتماد. لا يُسجَّل قيد ولا يُصرف مبلغ.') + '</p>' + (b.closed_at ? (b.last_closed === b.month ? btn('reopen', 'إعادة فتح الشهر', 'outline') : '') : btn('close-month', 'إغلاق الشهر', 'primary', b.enabled ? '' : ' disabled')) + '</div>';
    var prev = add(b.month, -1), ask = b.first_month <= prev && (!b.last_closed || b.last_closed < prev) && b.enabled;
    var nt = pend() || (ask ? note('wait', mon(prev), 'لم يُغلق', 'راجع بونص الشهر ثم أغلقه.', go('month', 'مراجعة الشهر', ' data-id="' + prev + '"')) : due ? note('', 'مطالبات', 'لم تُحصَّل', 'قيمتها ' + n(due) + ' ج.م، ولا تُحتسب قبل تحصيلها.', S.o.follow ? go('follow', 'متابعة التحصيل') : '') : '');
    var h = hero('المحصَّل هذا الشهر', m(got), tg ? pc(Math.floor(got * 10000 / tg) / 100) + ' من تارجت ' + n(tg) + ' ج.م' : 'لا يوجد تارجت معتمد', parts([['نقدي', m(cash)], ['آجل', m(got - cash)], ['البونص المتوقع', m(bon)]]), true);
    var team = P.length ? card('الفريق', P.map(function (p) { return '<div class="r"><div><h4>' + esc(p.name) + '</h4>' + word(p) + '</div>' + cell('المحقق', p.target == null ? '—' : pc(p.percent)) + cell('البونص المتوقع', m(p.target == null ? 0 : p.total)) + '<div class="full acts">' + go('person', 'طريقة الحساب', ' data-id="' + p.admin_id + '"') + '</div></div>'; }).join(''), P.length) : empty('لا يوجد موظفون', 'أضف فريق التعاقدات من الإعداد.');
    var side = nt + unCard(un) + (b.activations && b.activations.length ? actList(b.activations, true) : '');
    return top('تارجت التعاقدات', mon(b.month) + (b.enabled ? '' : ' · غير مُفعَّل'), true) + '<div class="g ' + (side ? 'two' : '') + '"><div>' + h + team + '</div>' + (side ? '<div>' + side + '</div>' : '') + '</div>';
  }
  function unCard(u) { return u && u.entities.length ? card('جهات بدون موظف', u.entities.map(function (x) { return '<div class="r two"><div><h4>' + esc(x.name) + '</h4><span class="calm-word wait">لا تُحتسب لأحد</span></div>' + cell('المحصَّل', m(x.amount)) + '</div>'; }).join('') + '<div class="sec ln">' + go('setup', 'تحديد الموظف') + '</div>', u.entities.length) : ''; }
  function pend() { var p = S.b.pending || {}; return (p.rates || p.targets) ? note('wait', p.rates ? 'نسب البونص' : 'التارجت', 'ينتظر الاعتماد', S.b.approver ? 'راجع التعديل ثم اعتمده أو ارفضه.' : 'لا يُطبَّق أي رقم قبل اعتماد المالك.', go('setup', 'فتح الإعداد')) : ''; }

  /* ---------- the employee's own month ---------- */
  function mine() {
    var b = S.b, p = b.me;
    if (b.before_start || !p) return top('تارجتي', mon(b.month), true) + empty('لا توجد بيانات', b.first_month ? 'يبدأ البونص من ' + mon(b.first_month) + '.' : 'لم يبدأ العمل بالبونص.');
    var nx = p.next, open = b.open_claims || [];
    return top('تارجتي', esc(p.name) + ' · ' + mon(b.month), true) + '<div class="g two"><div>' +
      hero('المحتسب لي', m(p.collected), p.target == null ? 'لا يوجد تارجت معتمد' : pc(p.percent) + ' من تارجت ' + n(p.target) + ' ج.م', (p.target == null ? '' : bar(p.percent)) + parts([['نقدي', m(p.cash)], ['آجل', m(p.credit)], ['الشريحة', p.step ? 'من ' + pc(p.step.from) : '—']]), true) +
      (open.length ? card('لم يُحتسب بعد', open.map(function (x) { return '<div class="r two"><div><h4>' + esc(x.entity) + '</h4><span class="calm-word wait">مطالبة لم تُحصَّل</span></div>' + cell('قيمة المطالبة', m(x.amount)) + '</div>'; }).join('') + (S.o.follow ? '<div class="sec ln">' + go('follow', 'متابعة التحصيل') + '</div>' : ''), open.length) : '') + '</div><div>' +
      card(b.closed_at ? 'بونص الشهر' : 'البونص المتوقع', '<div class="sec">' + eq(p) + '</div><div class="sum"><span>' + (b.closed_at ? 'الإجمالي' : 'المتوقع') + '</span><b>' + m(p.target == null ? 0 : p.total) + '</b></div><div class="sec ln">' + (nx && !b.closed_at ? '<p>يتبقى ' + n(nx.left) + ' ج.م للشريحة التالية: نقدي ' + pc(nx.cash) + '، آجل ' + pc(nx.credit) + '.</p>' : '') + '<p>' + (b.closed_at ? '<span class="calm-word wait">بانتظار الاعتماد</span> ' : '') + 'المبلغ نهائي بعد الاعتماد فقط.</p></div>') +
      (b.activations && b.activations.length ? actList(b.activations, false) : '') + '</div></div>';
  }

  /* ---------- setup ---------- */
  function draft() { var v = S.s.versions[0] || {}; return { starts_on: S.s.last_closed && S.s.last_closed >= S.s.this_month ? add(S.s.last_closed, 1) : v.status === 'pending' ? v.starts_on : S.s.versions.length ? add(S.s.this_month, 1) : S.s.this_month, steps: (v.steps || [{}, {}, {}]).slice(), deduct_fees: v.deduct_fees !== false, deduct_supplies: v.deduct_supplies !== false, clawback: v.clawback !== false, clawback_days: v.clawback_days, activation_min: v.activation_min, activation_max: v.activation_max, activation_after: v.activation_after, activation_rule: v.activation_rule || 'min' }; }
  function vText(v) { return v.steps.map(function (s) { return '<div><span>من ' + pc(s.from) + '</span><span>نقدي ' + pc(s.cash) + ' · آجل ' + pc(s.credit) + '</span></div>'; }).join('') +
    '<div><span>خصم الأتعاب / المستلزمات</span><span>' + (v.deduct_fees ? 'نعم' : 'لا') + ' / ' + (v.deduct_supplies ? 'نعم' : 'لا') + '</span></div><div><span>خصم المبالغ المستردة</span><span>' + (v.clawback ? v.clawback_days ? 'خلال ' + v.clawback_days + ' يومًا' : 'نعم' : 'لا') + '</span></div><div><span>مكافأة العقد الجديد</span><span>' + (v.activation_rule === 'min' ? m(v.activation_min) : n(v.activation_min) + ' إلى ' + m(v.activation_max)) + '</span></div><div><span>بعد تحصيل</span><span>' + m(v.activation_after) + '</span></div>'; }
  var ST = { pending: ['ينتظر الاعتماد', 'wait'], approved: ['معتمدة', 'ok'], rejected: ['مرفوضة', 'no'], replaced: ['استُبدلت', ''] };
  function months(sel, from) { var o = ''; for (var i = 0, x = from; i < 12; i++, x = add(x, 1)) o += '<option value="' + x + '"' + (x === sel ? ' selected' : '') + '>' + mon(x) + '</option>'; return o; }
  function setup() {
    var s = S.s, f = S.f, p = s.versions.filter(function (v) { return v.status === 'pending'; })[0], first = s.last_closed && s.last_closed >= s.this_month ? add(s.last_closed, 1) : s.last_closed ? add(s.last_closed, 1) : add(s.this_month, -1), q = S.q.trim(), ents = s.entities.filter(function (e) { return !q || e.name.indexOf(q) >= 0; }), nameOf = {};
    s.members.forEach(function (x) { nameOf[x.admin_id] = x.name; }); if (f.starts_on < first) f.starts_on = first;
    var head = p ? note('wait', 'نسب جديدة', 'تنتظر الاعتماد', 'لا يُطبَّق أي رقم قبل اعتماد المالك.', s.approver ? go('ok-rates', 'مراجعة واعتماد', ' data-id="' + p.id + '"') : '') : !s.enabled ? note('', 'الشاشة', 'غير مُفعَّلة', s.versions.some(function (v) { return v.status === 'approved'; }) ? 'تظهر للفريق بعد أن يفعّلها المالك.' : 'أدخل النسب، ثم يعتمدها المالك ويفعّل الشاشة.', s.approver ? go('switch', 'تفعيل الشاشة') : '') : '';
    var rates = card('شرائح البونص', '<div class="sec">' + '<label class="fld">تبدأ من شهر<select class="calm-input" name="starts_on" data-ss-off>' + months(f.starts_on, first) + '</select></label>' + f.steps.map(function (x, i) { return '<div class="f3" data-step>' + fld('المحقق من', 'from', x.from, '%') + fld('نقدي', 'cash', x.cash, '%') + fld('آجل', 'credit', x.credit, '%') + '</div>'; }).join('') + '<div class="f2">' + btn('step-add', 'إضافة شريحة', 'outline') + btn('step-del', 'حذف آخر شريحة', 'quiet', f.steps.length < 2 ? ' disabled' : '') + '</div><p>النسبة من المبلغ المحصَّل. أقل من أول شريحة: لا يوجد بونص.</p></div>', null, btn('why', 'شرح'));
    var act = card('مكافأة تفعيل عقد جديد', '<div class="sec"><div class="f2">' + fld('أقل مكافأة', 'activation_min', f.activation_min, 'ج.م') + fld('أعلى مكافأة', 'activation_max', f.activation_max, 'ج.م') + '</div>' + fld('أقل تحصيل من الجهة', 'activation_after', f.activation_after, 'ج.م') + '<label class="fld">تحديد مبلغ المكافأة<select class="calm-input" name="activation_rule" data-ss-off><option value="min"' + (f.activation_rule === 'min' ? ' selected' : '') + '>أقل مكافأة لكل عقد</option><option value="manager"' + (f.activation_rule === 'manager' ? ' selected' : '') + '>يحدده المدير لكل عقد</option></select></label></div>');
    var open = card('بنود لم يُحسم قرارها', '<div class="sec"><p>القيم الحالية هي الأكثر حذرًا. يؤكدها المالك أو يغيّرها قبل الاعتماد.</p>' + ck('خصم أتعاب الأطباء قبل حساب النسبة', 'deduct_fees', f.deduct_fees) + ck('خصم تكلفة المستلزمات قبل حساب النسبة', 'deduct_supplies', f.deduct_supplies) + ck('خصم بونص المبالغ المستردة بعد إغلاق شهرها', 'clawback', f.clawback) + fld('مدة الاسترداد (اتركها فارغة إذا لم توجد مدة)', 'clawback_days', f.clawback_days, 'يومًا') + '<p>تُحتسب الجهة للموظف المسجَّل عليها يوم التحصيل.</p><p>جهة اعتماد الصرف لم تُحدَّد: يتوقف الشهر عند «بانتظار الاعتماد».</p></div>');
    var save = '<div class="calm-card sec" style="padding-top:18px"><p class="err" data-err="rates" role="alert" hidden></p>' + btn('rates', 'إرسال النسب للاعتماد', 'primary') + '</div>';
    var team = card('تارجت كل موظف', s.members.map(function (x) { return '<div class="r two"><div><h4>' + esc(x.name) + '</h4>' + (x.pending ? '<span class="calm-word wait">' + n(x.pending.amount) + ' من ' + mon(x.pending.month) + ' ينتظر الاعتماد</span>' : x.target == null ? '<span class="calm-word wait">لا يوجد تارجت معتمد</span>' : '<p>من ' + mon(x.target_month) + '</p>') + '</div>' + cell('شهريًا', x.target == null ? '—' : m(x.target)) + '<div class="full acts">' + go('target', 'تعديل التارجت', ' data-id="' + x.admin_id + '"') + (x.pending && s.approver ? go('ok-target', 'اعتماد', ' data-id="' + x.pending.id + '"') + btn('no-target', 'رفض', 'quiet', ' data-id="' + x.pending.id + '"') : btn('leave', 'إزالة من الفريق', 'quiet', ' data-id="' + x.admin_id + '"')) + '</div></div>'; }).join('') + '<div class="sec ln">' + (s.members.length ? '<p>المجموع: ' + n(sum(s.members, function (x) { return x.target; })) + ' ج.م</p>' : '<p>أضف موظفي التعاقدات في هذا الكيان.</p>') + btn('join', 'إضافة موظف', 'outline', s.candidates.length ? '' : ' disabled') + (s.candidates.length ? '' : '<p>لا يوجد موظف تعاقدات آخر في هذا الكيان.</p>') + '</div>', s.members.length);
    var who = card('الجهات والموظفون', '<div class="find"><label class="calm-search">' + I.find + '<input data-q placeholder="ابحث باسم الجهة" aria-label="بحث باسم الجهة" value="' + esc(S.q) + '"></label></div>' + (ents.length ? ents.slice(0, S.all || q ? 200 : 6).map(function (x) { return '<div class="r two"><div><h4>' + esc(x.name) + '</h4>' + (x.admin_id ? '<p>' + esc(nameOf[x.admin_id] || '') + ' · من ' + dy(x.from) + '</p>' : '<span class="calm-word wait">بدون موظف</span>') + '</div>' + go('give', x.admin_id ? 'تغيير' : 'تحديد الموظف', ' data-id="' + x.id + '"') + '</div>'; }).join('') : '<div class="sec ln"><p>لا توجد جهة بهذا الاسم.</p></div>') + (!q && !S.all && ents.length > 6 ? '<div class="sec ln">' + btn('all', 'عرض الكل', 'outline') + '</div>' : ''), s.entities.length);
    var old = s.versions.length ? card('سجل النسب', s.versions.map(function (v) { return '<div class="r two"><div><h4>من ' + mon(v.starts_on) + '</h4><span class="calm-word ' + ST[v.status][1] + '">' + ST[v.status][0] + '</span></div><div></div><div class="full eq">' + vText(v) + (v.decision_note ? '<p>' + esc(v.decision_note) + '</p>' : '') + '</div></div>'; }).join(''), s.versions.length) : '';
    return top('إعداد التارجت والبونص', s.enabled ? 'مُفعَّل' : 'غير مُفعَّل', false) + head + '<div class="g half"><div>' + rates + act + open + save + '</div><div>' + team + who + old + (s.enabled && s.approver ? '<div class="calm-card sec" style="padding-top:18px"><p>إيقاف الشاشة يخفيها عن الفريق ويحفظ كل البيانات.</p>' + btn('switch', 'إيقاف الشاشة', 'outline') + '</div>' : '') + '</div></div>';
  }
  function read() { /* the form as typed: kept across a repaint */
    if (S.view !== 'setup' || !S.f || !root.querySelector('[name=starts_on]')) return; var f = S.f, v = function (k) { return root.querySelector('[name=' + k + ']'); };
    ['starts_on', 'activation_min', 'activation_max', 'activation_after', 'activation_rule', 'clawback_days'].forEach(function (k) { f[k] = v(k).value; }); ['deduct_fees', 'deduct_supplies', 'clawback'].forEach(function (k) { f[k] = v(k).checked; });
    f.steps = [].map.call(root.querySelectorAll('[data-step]'), function (r) { var o = {}; ['from', 'cash', 'credit'].forEach(function (k) { o[k] = r.querySelector('[name=' + k + ']').value; }); return o; });
  }

  /* ---------- the window ---------- */
  function win(t, body, foot, on) {
    var g = root.querySelector('dialog'); g.setAttribute('aria-label', t);
    g.innerHTML = '<div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-d="x" aria-label="رجوع">' + I.back + '</button><h3 tabindex="-1" style="outline:none">' + t + '</h3><button type="button" class="calm-icon-btn" data-d="x" aria-label="إغلاق">' + I.x + '</button></div><div class="calm-dlg-b">' + body + '<p class="err" data-derr role="alert" hidden></p></div>' + (foot ? '<div class="calm-dlg-f"><button type="button" class="calm-btn primary" data-d="ok">' + foot + '</button><button type="button" class="calm-btn outline" data-d="x">إلغاء</button></div>' : '');
    g.querySelectorAll('[data-d=x]').forEach(function (b) { b.onclick = function () { g.close(); }; });
    var ok = g.querySelector('[data-d=ok]'); if (ok) ok.onclick = function () { var er = g.querySelector('[data-derr]'); er.hidden = true; ok.disabled = true; Promise.resolve().then(function () { return on(g); }).then(function () { g.close(); return load(); }).catch(function (e) { er.textContent = e.message; er.hidden = false; ok.disabled = false; }); };
    if (!g.open) g.showModal(); g.querySelector('h3').focus(); return g;
  }
  function act(a, p) { return rpc('act', { p_org: S.org.id, p_action: a, p: p }); }
  function why() {
    win('طريقة الحساب', [['ما الذي يُحتسب؟', 'المبالغ التي حُصِّلت فعلًا خلال الشهر: النقدي من مرضى الجهات، والآجل من الجهات نفسها.'], ['ما الذي ينتظر؟', 'المطالبة حتى تُحصَّل، ومكافأة العقد الجديد حتى تبلغ الجهة أقل تحصيل.'], ['كيف يُحسب البونص؟', 'مجموع النقدي والآجل يحدد الشريحة، ثم يُضرب كل منهما في نسبته.'], ['ماذا يحدث عند الاسترداد؟', 'في الشهر نفسه يقل المحصَّل. وبعد إغلاق الشهر يُخصم البونص الذي حُسب على المبلغ، حسب الإعداد.'], ['ماذا يحدث بعد الإغلاق؟', 'تثبت الأرقام وتنتظر الاعتماد. لا يُسجَّل قيد ولا يُصرف مبلغ من هذه الشاشة.']].map(function (x) { return '<div class="x"><h4>' + x[0] + '</h4><p>' + x[1] + '</p></div>'; }).join(''));
  }
  var DO = {
    back: function () { if (S.view === 'setup') { S.view = 'board'; load(); } else if (S.month) { S.month = null; load(); } else S.o.close(); },
    close: function () { S.o.close(); }, why: why, follow: function () { S.o.follow(); }, setup: function () { S.view = 'setup'; S.f = null; load(); }, all: function () { read(); S.all = true; paint(); },
    month: function (id) { S.month = id; load(); },
    more: function () {
      var b = S.b, l = [], x = b.this_month; for (var i = 0; i < 12 && (i === 0 || (b.first_month && x >= b.first_month)); i++, x = add(x, -1)) l.push(x);
      var g = win('المزيد', '<div><h4>الشهر</h4><div class="mn">' + l.map(function (v) { return '<button type="button" data-m="' + v + '" aria-pressed="' + (v === b.month) + '">' + mon(v) + '</button>'; }).join('') + '</div></div>' +
        (S.org.role === 'manager' ? '<div class="mn">' + (S.org.member ? '<button type="button" data-v="' + (S.view === 'my' ? 'board' : 'my') + '">' + (S.view === 'my' ? 'تارجت الفريق' : 'تارجتي') + '</button>' : '') + '<button type="button" data-v="setup">إعداد التارجت والبونص</button></div>' : ''));
      g.querySelectorAll('.mn button').forEach(function (e) { e.onclick = function () { g.close(); if (e.dataset.m) S.month = e.dataset.m === b.this_month ? null : e.dataset.m; else { S.view = e.dataset.v; S.f = null; } load(); }; });
    },
    person: function (id) { var p = S.b.people.filter(function (x) { return x.admin_id === id; })[0]; win(esc(p.name), '<p>' + (p.target == null ? 'لا يوجد تارجت معتمد' : pc(p.percent) + ' من تارجت ' + n(p.target) + ' ج.م') + '</p>' + eq(p) + '<div class="sum" style="padding-inline:0"><span>المتوقع</span><b>' + m(p.target == null ? 0 : p.total) + '</b></div>' + (p.next ? '<p>يتبقى ' + n(p.next.left) + ' ج.م للشريحة التالية.</p>' : '')); },
    amount: function (id) { var x = S.b.activations.filter(function (a) { return a.contract_id === id; })[0], v = S.b.version; win('مكافأة ' + esc(x.entity), '<p>من ' + n(v.activation_min) + ' إلى ' + n(v.activation_max) + ' ج.م</p>' + fld('المكافأة', 'amt', x.amount, 'ج.م'), 'حفظ', function (g) { return act('activation_amount', { contract_id: id, month: S.b.month, amount: g.querySelector('[name=amt]').value }); }); },
    'close-month': function () { var t = sum(S.b.people, function (x) { return x.target == null ? 0 : x.total; }).toFixed(2), un = S.b.unassigned; win('إغلاق ' + mon(S.b.month), '<p>إجمالي البونص ' + m(t) + '. تثبت الأرقام وتنتظر الاعتماد.</p>' + (un && un.entities.length ? '<p class="calm-word wait">تحصيل بقيمة ' + n(un.amount) + ' ج.م من جهات بدون موظف لن يُحتسب لأحد.</p>' : ''), 'تأكيد الإغلاق', function () { return act('close', { month: S.b.month, total: t }); }); },
    reopen: function () { win('إعادة فتح ' + mon(S.b.month), '<p>تُحسب الأرقام من جديد، ويبقى الإغلاق السابق في السجل.</p><label>السبب<textarea class="calm-input" name="reason" maxlength="500"></textarea></label>', 'إعادة الفتح', function (g) { return act('reopen', { month: S.b.month, reason: g.querySelector('[name=reason]').value }); }); },
    'switch': function () { var on = !S.s.enabled; win(on ? 'تفعيل الشاشة' : 'إيقاف الشاشة', '<p>' + (on ? 'تظهر الشاشة لمدير هذا الكيان، ولكل موظف في الفريق تارجته هو فقط.' : 'تختفي الشاشة عن الفريق، وتبقى كل البيانات محفوظة.') + '</p>', 'تأكيد', function () { return act('switch', { on: on }); }); },
    'step-add': function () { read(); if (S.f.steps.length < 8) S.f.steps.push({}); paint(); }, 'step-del': function () { read(); S.f.steps.pop(); paint(); },
    rates: function (id, b) { read(); var er = root.querySelector('[data-err=rates]'); er.hidden = true; b.disabled = true; act('rates_save', S.f).then(function () { S.f = null; return load(); }).catch(function (e) { er.textContent = e.message; er.hidden = false; b.disabled = false; }); },
    'ok-rates': function (id) { var v = S.s.versions.filter(function (x) { return x.id === id; })[0], g = win('نسب من ' + mon(v.starts_on), '<div class="eq">' + vText(v) + '</div><p>تُطبَّق من ' + mon(v.starts_on) + '. الشهور السابقة تحتفظ بنسبها.</p>' + ck('رفض هذه النسب', 'no', false) + '<label>سبب الرفض<textarea class="calm-input" name="reason" maxlength="500"></textarea></label>', 'اعتماد', function (g) { var no = g.querySelector('[name=no]').checked; return act('rates_decide', { id: id, ok: !no, reason: g.querySelector('[name=reason]').value }).then(function () { S.f = null; }); }), no = g.querySelector('[name=no]'), l = g.querySelector('[name=reason]').parentNode; l.hidden = true; l.style.display = 'none'; no.onchange = function () { l.hidden = !no.checked; l.style.display = no.checked ? '' : 'none'; g.querySelector('[data-d=ok]').textContent = no.checked ? 'تأكيد الرفض' : 'اعتماد'; }; },
    target: function (id) { var x = S.s.members.filter(function (a) { return a.admin_id === id; })[0], from = S.s.last_closed ? add(S.s.last_closed, 1) : add(S.s.this_month, -1); win('تارجت ' + esc(x.name), fld('التارجت الشهري', 'amt', x.pending ? x.pending.amount : x.target, 'ج.م') + '<label>يبدأ من شهر<select class="calm-input" name="mo" data-ss-off>' + months(S.s.this_month < from ? from : S.s.this_month, from) + '</select></label><p>يستمر في الشهور التالية حتى يتغير.' + (S.s.approver ? '' : ' لا يُطبَّق قبل اعتماد المالك.') + '</p>' + (x.history.length ? '<div class="eq">' + x.history.slice(0, 6).map(function (h) { return '<div><span>من ' + mon(h.month) + ' · ' + { pending: 'ينتظر الاعتماد', approved: 'معتمد', rejected: 'مرفوض', replaced: 'استُبدل' }[h.status] + '</span><span>' + m(h.amount) + '</span></div>'; }).join('') + '</div>' : ''), 'حفظ', function (g) { return act('target', { admin_id: id, month: g.querySelector('[name=mo]').value, amount: g.querySelector('[name=amt]').value }); }); },
    'ok-target': function (id) { quick('target_decide', { id: id, ok: true }); }, 'no-target': function (id) { quick('target_decide', { id: id, ok: false }); }, leave: function (id) { win('إزالة من الفريق', '<p>لا يظهر للموظف تارجت بعد الإزالة، وتبقى شهوره السابقة محفوظة.</p>', 'تأكيد', function () { return act('member', { admin_id: id, on: false }); }); },
    join: function () { win('إضافة موظف', '<label>الموظف<select class="calm-input" name="who">' + S.s.candidates.map(function (c) { return '<option value="' + c.id + '">' + esc(c.name) + '</option>'; }).join('') + '</select></label>', 'إضافة', function (g) { return act('member', { admin_id: g.querySelector('[name=who]').value }); }); },
    give: function (id) { var x = S.s.entities.filter(function (e) { return e.id === id; })[0]; win(esc(x.name), '<label>الموظف<select class="calm-input" name="who"><option value="">بدون موظف</option>' + S.s.members.map(function (c) { return '<option value="' + c.admin_id + '"' + (c.admin_id === x.admin_id ? ' selected' : '') + '>' + esc(c.name) + '</option>'; }).join('') + '</select></label><label>من يوم<input class="calm-input" type="date" name="day" value="' + S.s.this_month + '"></label><p>ما حُصِّل قبل هذا اليوم يبقى للموظف السابق.</p>', 'حفظ', function (g) { return act('assign', { entity_id: id, admin_id: g.querySelector('[name=who]').value, from_day: g.querySelector('[name=day]').value }); }); }
  };
  function quick(a, p) { act(a, p).then(load).catch(function (e) { win('لم يُحفظ', '<p>' + esc(e.message) + '</p>'); }); }

  /* ---------- run ---------- */
  function paint() {
    root.className = 'calm calm-one cbn' + (S.org.kind === 'hospital' ? ' teal' : ''); var y = w.scrollY, h = root.querySelector('[data-body]');
    h.innerHTML = '<div class="g">' + (S.err ? top(S.view === 'my' ? 'تارجتي' : 'تارجت التعاقدات', '', false) + note('no', 'تعذر فتح', 'التارجت', esc(S.err), go('again', 'إعادة المحاولة'), I.bad) : S.view === 'setup' ? setup() : S.view === 'my' ? mine() : board()) + '</div>';
    h.querySelectorAll('[data-a]').forEach(function (b) { b.onclick = function () { (b.dataset.a === 'again' ? load : DO[b.dataset.a])(b.dataset.id, b); }; });
    var q = h.querySelector('[data-q]'); if (q) q.oninput = function () { read(); S.q = q.value; var at = q.selectionStart; paint(); var z = root.querySelector('[data-q]'); z.focus(); z.setSelectionRange(at, at); };
    w.scrollTo(0, y);
  }
  function load() {
    var k = S.tick = (S.tick || 0) + 1, v = S.view, me = S; read(); root.setAttribute('aria-busy', 'true');
    return rpc(v === 'setup' ? 'setup' : v, v === 'setup' ? { p_org: S.org.id } : { p_org: S.org.id, p_month: S.month || null }).then(function (r) { if (me !== S || k !== S.tick) return; S.err = ''; if (v === 'setup') { S.s = r; S.f = S.f || draft(); } else S.b = r; }, function (e) { if (me !== S || k !== S.tick) return; S.err = e.message; }).then(function () { if (me !== S || k !== S.tick || !root.isConnected) return; root.removeAttribute('aria-busy'); paint(); });
  }
  /* «كل الفروع»: no entity, no figure; the button opens the branch list at the top of the page */
  function choose(o) {
    root.firstChild.innerHTML = '<div class="g"><header class="calm-top"><button type="button" class="calm-icon-btn" data-a="close" aria-label="رجوع">' + I.back + '</button><div class="tt"><h2>التارجت والبونص</h2></div><button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + I.x + '</button></header><div class="calm-card calm-empty" data-pick><span class="calm-cir">' + I.clock + '</span><b>اختر الفرع أولًا</b>لكل فرع فريقه وتارجته.</div><div class="foot"><p></p><button type="button" class="calm-btn primary" data-a="choose">اختيار الفرع</button></div></div>';
    root.querySelectorAll('[data-a=close]').forEach(function (b) { b.onclick = function () { o.close(); }; }); root.querySelector('[data-a=choose]').onclick = function () { var t = d.querySelector('[data-br-top]'); if (t) setTimeout(function () { t.click(); }, 0); };
  }
  /* o: { list: what _state answered, close(), follow()? } */
  function render(host, o) {
    host.innerHTML = '<div class="calm calm-one cbn" dir="rtl"><div data-body><p role="status">جاري التحميل…</p></div><dialog class="calm-dlg"></dialog></div>'; root = host.firstChild;
    if (o.list[0].pick) { S = null; choose(o); return Promise.resolve(); }
    var g = o.list[0]; S = { o: o, org: g, view: g.role === 'manager' ? 'board' : 'my', month: null, q: '', all: false }; return load();
  }
  w.SSMPDContractingBonus = { render: render };
})(window, document);
