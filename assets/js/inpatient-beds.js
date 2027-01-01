/* A hospital's bed board, bookings, day cases, units and beds (owner 2026-12-29 «أبدأ بناء لوحة سراير زمزم والحجز»; the approved rules of the same day).
   Loaded by inpatient-services.js when the tab opens. Every rule and right is on the server (20261229100000_zamzam_bed_board.sql):
   inpatient_board reads, inpatient_act writes and answers with the new board, inpatient_patients searches the archive of the same branch, inpatient_log lists the changes.
   The branch, its name and its colour come from the server too: nothing here knows a branch. inpatient_setup gives a new hospital its first units and beds.
   Time comes from the server («now» in the board), shown in Cairo time. No amount and no phone number is on this screen. */
(function (w, d) {
  'use strict';
  var S = null, root = null, dlg = null, timer = 0, findT = 0;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var I = { back: svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), x: svg('<path d="M6 6l12 12M18 6L6 18"/>'), more: svg('<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>'), find: svg('<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>'), clock: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'),
    ok: svg('<path d="M5 12.5l4.5 4.5L19 7.5"/>'), man: svg('<circle cx="12" cy="8" r="3.5"/><path d="M5 20c0-4 3-6 7-6s7 2 7 6"/>'), drop: svg('<path d="M12 4c3 4 5 6.5 5 9.500a5 5 0 01-10 0C7 10.500 9 8 12 4z"/>'), stop: svg('<circle cx="12" cy="12" r="8.5"/><path d="M6.500 6.500l11 11"/>'), bad: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>') };
  var STATE = { free: ['فارغ', 'ok', 'ok'], occupied: ['مشغول', 'ink', 'man'], reserved: ['محجوز', 'rsv', 'clock'], cleaning: ['تحت التنظيف', 'wait', 'drop'], stopped: ['متوقف', '', 'stop'], later: ['الخطوة القادمة', '', 'clock'] };
  var SOURCE = { doctor: 'طبيب محوِّل', entity: 'جهة', sales: 'موظف مبيعات', direct: 'دخول مباشر' }, SRC_NAME = { doctor: 'الطبيب المحوِّل', entity: 'اسم الجهة', sales: 'اسم موظف المبيعات' };
  var PAYER = { cash: 'نقدي', insurance: 'تأمين', entity: 'جهة متعاقدة' }, CANCEL = { patient: 'اعتذر المريض', postponed: 'تأجيل الموعد', other_bed: 'تغيير السرير', other: 'سبب آخر' };
  var STOP = { maintenance: 'صيانة', infection: 'مكافحة عدوى', other: 'سبب آخر' }, KIND = { normal: 'عادية', capsule: 'كبسولة', operating_room: 'غرفة عمليات', recovery: 'إفاقة' };
  var LIMIT = { cleaning_minutes: ['تنظيف السرير بعد الخروج', 'دقيقة'], lapse_minutes: ['إلغاء الحجز: الداخلية فقط', 'دقيقة'], reserve_minutes: ['يتحول إلى محجوز قبل الوصول', 'دقيقة'], alert_minutes: ['التنبيه قبل الإلغاء', 'دقيقة · مثال'], day_case_minutes: ['أقصى إقامة نهارية', 'ساعات'] };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    return c && c.rpc ? Promise.resolve(c.rpc(n, a)).then(function (r) {
      if (r.error) { var e = new Error(r.error.message || ''); e.missing = r.error.code === 'PGRST202' || /could not find the function/i.test(e.message); e.known = /[\u0600-\u06ff]/.test(e.message); throw e; } return r.data;
    }) : Promise.reject(new Error(''));
  }
  function say(e) { if (!e.known && w.console) w.console.warn('inpatient-beds:', e.message); return e.known ? e.message : 'انقطع الاتصال أو الخادم لا يستجيب. ما كتبته ما زال موجودًا.'; }

  /* ---------- time: the server's clock, Cairo ---------- */
  function now() { return S.t0 + (Date.now() - S.got); }
  function ms(v) { return new Date(v).getTime(); }
  function parts(t) { var o = {}; new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(t)).forEach(function (p) { o[p.type] = p.value; }); return o; }
  function day(t) { var p = parts(t); return p.year + '-' + p.month + '-' + p.day; }
  function hm(t) { var p = parts(t); return p.hour + ':' + p.minute; }
  function date(t) { return new Date(t).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long' }); }
  function when(v) { var t = ms(v); return day(t) === day(now()) ? hm(t) : date(t) + ' ' + hm(t); }
  function field(t) { return day(t) + 'T' + hm(t); }
  function wall(v) {   /* what the person typed is Cairo wall time */
    var m = /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)$/.exec(v || ''); if (!m) return NaN;
    var u = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]), t = u;
    for (var i = 0; i < 2; i++) { var p = parts(t); t += u - Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute); } return t;
  }
  function num(n, one, two, few, many) { return n === 1 ? one : n === 2 ? two : n + ' ' + (n % 100 >= 3 && n % 100 <= 10 ? few : many); }
  function span(m) { m = Math.max(0, Math.round(m)); var h = Math.floor(m / 60), r = m % 60, D = Math.floor(h / 24); if (D) return num(D, 'يوم', 'يومين', 'أيام', 'يومًا'); var a = h ? num(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : '', b = r ? num(r, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') : ''; return a && b ? a + ' و' + b : a || b || 'أقل من دقيقة'; }
  function by(m) { var t = span(m); return (/^\d/.test(t) ? 'بـ' : 'ب') + t; }
  function stayDay(y) { return Math.round((Date.parse(day(now())) - Date.parse(day(ms(y.started_at)))) / 864e5) + 1; }

  /* ---------- the board's data ---------- */
  function take(b) { S.b = b; S.t0 = ms(b.now); S.got = Date.now(); S.err = null; S.beds = {}; b.units.forEach(function (u) { u.beds.forEach(function (x) { x.unit = u; S.beds[x.id] = x; }); }); if (!S.unit || !unit(S.unit)) S.unit = (counted()[0] || b.units[0] || {}).id; if (/^#[0-9a-f]{6}$/i.test(b.branch.color || '')) { root.style.setProperty('--calm-blue', b.branch.color); root.style.setProperty('--calm-blue-hover', 'color-mix(in srgb,' + b.branch.color + ' 82%,#000)'); } }
  function unit(id) { return S.b.units.find(function (u) { return u.id === +id; }); }
  function counted() { return S.b.units.filter(function (u) { return u.counted; }); }
  function tally(list) { var n = { free: 0, occupied: 0, reserved: 0, cleaning: 0, stopped: 0, later: 0 }; list.forEach(function (x) { n[x.state]++; }); n.all = list.length - n.stopped; return n; }
  function all() { return counted().reduce(function (a, u) { return a.concat(u.beds); }, []); }
  function place(id) { var x = S.beds[id]; return x ? x.unit.name + ' · ' + x.name : ''; }
  function can(a) { return !!S.b.can[a]; }
  function booking(id) { return S.b.bookings.find(function (k) { return k.id === id; }); }
  function load(quiet) {
    var me = S; me.loading = true;
    return rpc('inpatient_board', { p_branch: S.branch }).then(function (b) { if (S !== me) return; me.loading = false; if (!b || !Array.isArray(b.units)) { if (me.fallback && !S.b) { stop(); me.fallback(); } return; } take(b); if (!quiet || !dlg.open) paint(); else S.dirty = true; }, function (e) {
      if (S !== me) return; me.loading = false; if (e.missing && me.fallback) { stop(); return me.fallback(); } if (quiet && S.b) return; S.err = say(e); paint(); });
  }
  function act(a, p, done) {
    var me = S; S.busy = true; S.derr = ''; lock();
    return rpc('inpatient_act', { p_branch: S.branch, p_action: a, p: p }).then(function (b) { if (S !== me) return; S.busy = false; take(b); if (dlg.open) dlg.close(); paint(); if (w.SSMPDToast && done) w.SSMPDToast.success(done); }, function (e) {
      if (S !== me) return; S.busy = false; S.derr = say(e); var el = dlg.querySelector('[data-err]'); if (el) { el.textContent = S.derr; el.hidden = false; el.scrollIntoView({ block: 'nearest' }); } lock(); if (e.known) load(true); });
  }
  function lock() { var b = dlg.querySelector('.calm-dlg-f .primary'); if (b) { b.disabled = S.busy || b.hasAttribute('data-off'); } }

  /* ---------- pieces ---------- */
  function word(t, c) { return '<span class="calm-word ' + (c || '') + '">' + t + '</span>'; }
  function kv(a) { return '<div class="kv">' + a.filter(Boolean).map(function (x) { return '<div><small>' + x[0] + '</small><b>' + esc(x[1]) + '</b></div>'; }).join('') + '</div>'; }
  function btn(a, t, c, id) { return '<button type="button" class="calm-btn ' + c + '" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function go(a, t, id) { return '<button type="button" class="calm-go" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function hero(l, n, u, p, ps, why) { return '<section class="calm-card calm-hero"><div class="hd">' + l + btn(why, 'شرح', 'quiet') + '</div><span class="big">' + n + (u ? ' <span class="calm-u">' + u + '</span>' : '') + '</span><p>' + p + '</p><div class="parts">' + ps.map(function (x) { return '<div><b>' + x[0] + '</b>' + word(x[1], x[2]) + '</div>'; }).join('') + '</div></section>'; }
  function note(h, em, p, g) { return '<section class="calm-note wait"><span class="calm-cir">' + I.clock + '</span><h3>' + h + ' <em>' + em + '</em></h3><p>' + p + '</p><div class="calm-acts">' + g + '</div></section>'; }
  function row(t, p, wd, k, acts) { return '<div class="rw"><div><h4>' + esc(t) + '</h4><p>' + p + '</p></div><div class="st">' + (wd || '') + '</div>' + kv(k) + (acts ? '<div class="ac">' + acts + '</div>' : '') + '</div>'; }
  function empty(t, p) { return '<section class="calm-card calm-empty"><span class="calm-cir">' + I.ok + '</span><b>' + t + '</b>' + p + '</section>'; }
  function top(t, sub) { return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-a="back" aria-label="رجوع">' + I.back + '</button><div class="tt"><h2>' + t + '</h2><small><b>' + esc(S.b ? S.b.branch.name : S.name) + '</b>' + (sub ? ' · ' + sub : '') + '</small></div>' + (S.b && S.view !== 'setup' ? '<button type="button" class="calm-icon-btn" data-a="more" aria-label="المزيد">' + I.more + '</button>' : '') + '<button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + I.x + '</button></header>'; }
  function setupLine() { return S.b.setup_mode ? '<section class="calm-card ibd-setup" data-setup-mode>' + I.bad + '<div><b>وضع التجهيز.</b> استخدم مرضى تجريبيين فقط. دخول المرضى الحقيقيين لم يبدأ.</div></section>' : ''; }

  /* ---------- the three tabs ---------- */
  function small(x) {
    var y = x.stay, n = x.next;
    if (x.state === 'occupied') return esc(y.patient) + ' · ' + (ms(y.expected_end) < now() ? 'تجاوز الموعد' : y.kind === 'day_case' ? 'نهارية' : 'اليوم ' + stayDay(y));
    if (x.state === 'cleaning') { var a = !x.cleaning.nursing_at, b = !x.cleaning.supervision_at; return ms(x.cleaning.due_at) < now() ? 'ينتظر ' + (a && b ? 'التأكيدين' : a ? 'تأكيد التمريض' : 'تأكيد الإشراف') : 'حتى ' + when(x.cleaning.due_at); }
    if (x.state === 'reserved') { var k = booking(n.id); return 'وصول ' + when(n.arrive_at) + (k && k.lapses_at ? ' · ينتهي ' + when(k.lapses_at) : k && k.state === 'late' ? ' · تأخر' : ''); }
    if (x.state === 'stopped') return STOP[x.stop_reason] || '';
    return n ? 'محجوز من ' + when(n.reserved_from) + ' · وصول ' + when(n.arrive_at) : 'متاح';
  }
  function beds(list) { return '<div class="rooms">' + list.map(function (x) { var v = STATE[x.state]; return '<button type="button" data-a="bed" data-id="' + x.id + '"><b>' + esc(x.name) + '</b><span class="calm-word sti ' + v[1] + '">' + I[v[2]] + '<span>' + v[0] + '</span></span><small>' + small(x) + '</small></button>'; }).join('') + '</div>'; }
  function size(u) { var n = tally(u.beds), c = u.beds.filter(function (x) { return x.kind === 'capsule' && x.active; }).length; return u.counted ? c ? n.all + '، منها ' + c + ' كبسولة' : n.all ? num(n.all, 'سرير واحد', 'سريران', 'أسرّة', 'سريرًا') : 'لا توجد أسرّة' : 'خارج العدد'; }
  function urgent() { var b = S.b.bookings; return b.filter(function (k) { return k.state === 'soon'; }).sort(function (a, c) { return ms(a.lapses_at) - ms(c.lapses_at); })[0] || b.filter(function (k) { return k.state === 'late'; })[0]; }
  function boardTab() {
    var n = tally(all()), k = urgent(), u = unit(S.unit), th = S.b.units.filter(function (x) { return !x.counted; }), q = S.q.trim();
    var list = q ? all().filter(function (x) { return (x.name + ' ' + x.unit.name + ' ' + (x.room || '') + ' ' + (x.stay ? x.stay.patient + ' ' + x.stay.file_no : '') + ' ' + S.b.bookings.filter(function (b) { return b.bed_id === x.id; }).map(function (b) { return b.patient + ' ' + b.file_no; }).join(' ')).indexOf(q) >= 0; }) : u.beds;
    var h = hero('أسرّة فارغة الآن', n.free, 'من ' + n.all, 'الطوارئ والحضانات ضمن العدد', [[n.occupied, 'مشغول', 'ink'], [n.reserved, 'محجوز', 'rsv'], [n.cleaning, 'تنظيف', 'wait']], 'how');
    var nt = !k ? '' : k.state === 'soon' ? note('حجز ينتهي', 'بعد ' + span((ms(k.lapses_at) - now()) / 6e4), esc(place(k.bed_id)) + ' · ' + esc(k.patient), go('show', 'متابعة الحجز', k.id)) : note('تأخر الوصول', span((now() - ms(k.arrive_at)) / 6e4), esc(place(k.bed_id)) + ' · ' + esc(k.patient), go('show', 'متابعة الحجز', k.id));
    return '<div class="g ' + (nt ? 'two' : '') + '">' + h + nt + '</div>' + (S.files ? '<section class="calm-card" style="overflow:hidden"><button type="button" class="unit two" style="border-top:0" data-a="files"><span><h4>ملفات الحالات والحساب المفتوح</h4><small>حساب كل مريض، وبنوده ودفعاته</small></span><span class="calm-word" aria-hidden="true">←</span></button></section>' : '') +
      (S.bills ? '<section class="calm-card" style="overflow:hidden"><button type="button" class="unit two" style="border-top:0" data-a="bills"><span><h4>الخروج والفاتورة</h4><small>أمر الخروج، والفاتورة النهائية، وإذن الخروج</small></span><span class="calm-word" aria-hidden="true">←</span></button></section>' : '') +
      (S.claims ? '<section class="calm-card" style="overflow:hidden"><button type="button" class="unit two" style="border-top:0" data-a="claims"><span><h4>الموافقات والمطالبات</h4><small>موافقة الجهة على كل مريض، والمطالبة بعد خروجه</small></span><span class="calm-word" aria-hidden="true">←</span></button></section>' : '') + '<div class="bd2"><div class="g"><section class="calm-card"><div class="calm-lh"><h3>الأقسام <span class="calm-u">' + counted().length + '</span></h3>' + btn('how', 'شرح', 'quiet') + '</div>' +
      counted().map(function (x) { var c = tally(x.beds); return '<button type="button" class="unit" data-a="unit" data-id="' + x.id + '" aria-pressed="' + (!q && x.id === u.id) + '"><span><h4>' + esc(x.name) + '</h4><small>' + size(x) + '</small></span>' + [['فارغ', c.free, 'fr'], ['مشغول', c.occupied, ''], ['محجوز', c.reserved, ''], ['تنظيف', c.cleaning, '']].map(function (z) { return '<span class="n ' + z[2] + (z[1] ? '' : ' z') + '"><b>' + z[1] + '</b>' + z[0] + '</span>'; }).join('') + '</button>'; }).join('') + '</section>' +
      th.map(function (x) { return '<section class="calm-card"><div class="calm-lh"><h3>' + esc(x.name) + '</h3></div><div class="bd">' + kv(x.beds.map(function (b) { return [esc(b.name), STATE[b.state][0]]; })) + (S.operations ? '<p>لا تدخل في عدد الأسرّة. حالتها في شاشة العمليات.</p>' + go('operations', 'فتح العمليات') : '<p>لا تدخل في عدد الأسرّة. حالتها تظهر مع خطوة العمليات.</p>') + '</div></section>'; }).join('') + '</div>' +
      '<section class="calm-card" data-beds><div class="calm-lh"><h3>' + (q ? 'نتيجة البحث' : esc(u.name)) + ' <span class="calm-u">' + list.length + '</span></h3><button type="button" class="calm-icon-btn" data-a="find" aria-label="بحث عن مريض أو سرير" aria-expanded="' + S.find + '">' + I.find + '</button></div>' +
      (S.find ? '<div class="find"><label class="calm-search">' + I.find + '<input data-q placeholder="اسم المريض أو رقم الملف أو السرير" aria-label="بحث" value="' + esc(S.q) + '"></label></div>' : '') + (list.length ? beds(list) : '<div class="calm-empty">' + (q ? 'لا توجد نتيجة.' : 'لا توجد أسرّة في هذا القسم.') + '</div>') + '</section></div>';
  }
  function kWord(k) { return k.state === 'soon' ? word('متبقٍ ' + span((ms(k.lapses_at) - now()) / 6e4), 'no') : k.state === 'late' ? word(k.lapses_at ? 'متبقٍ ' + span((ms(k.lapses_at) - now()) / 6e4) : 'تأخر ' + span((now() - ms(k.arrive_at)) / 6e4), 'wait') : word('لم يحن الموعد'); }
  function kEnd(k) { return k.lapses_at ? when(k.lapses_at) : 'لا ينتهي تلقائيًا'; }
  function bookTab() {
    var b = S.b.bookings, c = function (s) { return b.filter(function (k) { return k.state === s; }).length; };
    return hero('حجوزات قائمة', b.length, '', 'الإلغاء بعد ' + span(S.b.settings.lapse_minutes) + ' للإقامة الداخلية فقط', [[c('soon'), 'ينتهي قريبًا', 'no'], [c('late'), 'تأخر الوصول', 'wait'], [c('waiting'), 'لم يحن الموعد', '']], 'how') +
      (b.length ? '<section class="calm-card has"><div class="calm-lh"><h3>بترتيب الموعد <span class="calm-u">' + b.length + '</span></h3></div>' + b.map(function (k) {
        return row(k.patient, esc(place(k.bed_id)) + (k.kind === 'day_case' ? ' · نهارية' : ''), kWord(k), [['الوصول المتوقع', when(k.arrive_at)], ['ينتهي الحجز', kEnd(k)], ['الطبيب المعالج', k.doctor]], (can('arrive') ? go('arrive', 'تأكيد الوصول', k.id) : '<span></span>') + (can('cancel') ? btn('cancel', 'إلغاء الحجز', 'quiet', k.id) : ''));
      }).join('') + '</section>' : empty('لا توجد حجوزات', 'اختر سريرًا فارغًا من «الأسرّة» للحجز.')) +
      (S.b.lapsed.length ? '<section class="calm-card"><div class="calm-lh"><h3>انتهت تلقائيًا خلال 24 ساعة <span class="calm-u">' + S.b.lapsed.length + '</span></h3></div>' + S.b.lapsed.map(function (k) { return row(k.patient, esc(place(k.bed_id)), word('انتهى'), [['الوصول المتوقع', when(k.arrive_at)], ['انتهى', when(k.lapsed_at)]]); }).join('') + '</section>' : '');
  }
  function cases() { return all().filter(function (x) { return x.stay && x.stay.kind === 'day_case'; }).sort(function (a, b) { return ms(a.stay.max_end) - ms(b.stay.max_end); }); }
  function near(y) { return ms(y.max_end) - now() <= 36e5; }
  function yWord(y) { var m = (ms(y.max_end) - now()) / 6e4; return m < 0 ? word('تجاوز الحد', 'no') : near(y) ? word('متبقٍ ' + span(m), 'wait') : ms(y.expected_end) < now() ? word('تجاوز الموعد', 'wait') : word('في الموعد', 'ok'); }
  function dayTab() {
    var l = cases(), nr = l.filter(function (x) { return near(x.stay); }), late = l.filter(function (x) { return !near(x.stay) && ms(x.stay.expected_end) < now(); }), f = nr[0];
    var h = hero('حالات نهارية الآن', l.length, '', 'أقصى مدة ' + span(S.b.settings.day_case_minutes) + ' على أي سرير', [[nr.length, 'اقترب الحد', 'wait'], [late.length, 'تجاوز الموعد', 'wait'], [l.length - nr.length - late.length, 'في الموعد', 'ok']], 'how-day');
    return '<div class="g ' + (f ? 'two' : '') + '">' + h + (f ? note(esc(f.stay.patient), ms(f.stay.max_end) < now() ? 'تجاوز الحد' : 'متبقٍ ' + span((ms(f.stay.max_end) - now()) / 6e4), esc(place(f.id)) + ' · الحد ' + when(f.stay.max_end), go('bed', 'فتح السرير', f.id)) : '') + '</div>' +
      (l.length ? '<section class="calm-card has"><div class="calm-lh"><h3>الحالات <span class="calm-u">' + l.length + '</span></h3></div>' + l.map(function (x) { var y = x.stay; return row(y.patient, esc(place(x.id)), yWord(y), [['الدخول', when(y.started_at)], ['الخروج المتوقع', when(y.expected_end)], ['أقصى وقت', when(y.max_end)]], go('bed', 'فتح السرير', x.id)); }).join('') + '</section>' : empty('لا توجد حالات نهارية الآن', 'ابدأ من «دخول حالة نهارية».')) +
      (can('day_case') ? '<div class="foot"><p></p>' + btn('day', 'دخول حالة نهارية', 'primary') + '</div>' : '');
  }

  /* ---------- units and beds ---------- */
  function limits() {
    var v = S.lim || S.b.settings, edit = can('limits');
    var f = Object.keys(LIMIT).map(function (k) { var x = LIMIT[k], val = S.lim ? S.lim[k] : k === 'day_case_minutes' ? v[k] / 60 : v[k]; return '<label class="fl h">' + x[0] + '<span class="un"><input data-lim="' + k + '" inputmode="decimal" value="' + esc(val) + '"' + (edit ? '' : ' disabled') + '><small>' + x[1] + '</small></span></label>'; }).join('');
    return '<section class="calm-card"><div class="calm-lh"><h3>المدد الزمنية</h3></div><div class="bd"><div class="f limits">' + f + '</div>' + choice('السرير يكون نظيفًا قبل الحجز التالي', 'ready_before', { reserved: 'قبل أن يتحول إلى محجوز', arrival: 'قبل موعد الوصول' }, v.ready_before) +
      '<p class="err" data-lim-err role="alert" hidden></p><div data-lim-save' + (S.lim ? '' : ' hidden') + '>' + btn('limits', 'حفظ المدد', 'outline') + '</div><p>' + (S.b.setup_mode ? 'وضع التجهيز يعمل. يتوقف مع خطوة الخروج والحساب.' : '') + '</p></div></section>';
  }
  function setup() {
    var u = unit(S.sunit) || counted()[0], l = S.full ? u.beds : u.beds.slice(0, 4);
    return top('إعداد الوحدات والأسرّة') + setupLine() + limits() + '<div class="bd2"><section class="calm-card"><div class="calm-lh"><h3>الوحدات <span class="calm-u">' + S.b.units.length + '</span></h3>' + (can('beds') ? btn('unit-add', 'إضافة وحدة', 'quiet') : '') + '</div>' +
      S.b.units.map(function (x) { return '<button type="button" class="unit two" data-a="sunit" data-id="' + x.id + '" aria-pressed="' + (x.id === u.id) + '"><h4>' + esc(x.name) + '</h4><small>' + size(x) + '</small></button>'; }).join('') + '</section>' +
      '<section class="calm-card"><div class="calm-lh"><h3>' + esc(u.name) + ' <span class="calm-u">' + u.beds.length + '</span></h3>' + (u.beds.length > 4 ? btn('full', S.full ? 'عرض أقل' : 'عرض الكل', 'quiet') : '') + '</div>' +
      (l.length ? l.map(function (x) { return row(x.name, x.room ? esc(x.room) : '', x.active ? word('يعمل', 'ok') : word('متوقف', 'no'), [u.incubators || !u.counted ? ['النوع', KIND[x.kind]] : null, x.active ? ['الحالة الآن', STATE[x.state][0]] : ['سبب الإيقاف', x.stop_reason === 'other' ? x.stop_note : STOP[x.stop_reason]]], can('beds') ? '<span></span>' + btn('bed-edit', 'تعديل', 'quiet', x.id) : ''); }).join('') : '<div class="calm-empty">لا توجد أسرّة في هذه الوحدة.</div>') + '</section></div>' +
      (can('beds') ? '<div class="foot"><p>إضافة سرير أو إيقافه: مكتب الدخول. يُسجَّل اسم من أجرى التعديل.</p>' + btn('bed-add', 'إضافة سرير', 'primary') + '</div>' : '');
  }

  function paint() {
    if (!root || !root.isConnected) return stop();
    var body = root.querySelector('[data-body]'), f = d.activeElement, q = f && f.hasAttribute && f.hasAttribute('data-q') ? f.selectionStart : -1;
    if (!S.b) body.innerHTML = top('لوحة الأسرّة') + (S.err ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + I.bad + '</span><h3>لم تفتح <em>لوحة الأسرّة</em></h3><p>' + esc(S.err) + '</p><div class="calm-acts">' + go('retry', 'المحاولة مرة أخرى') + btn('parts', 'الخطوات القادمة', 'quiet') + '</div></section>' : '<p role="status">جاري التحميل…</p>');
    else if (!S.b.units.length) body.innerHTML = top('لوحة الأسرّة') + setupLine() + empty('لا توجد وحدات أو أسرّة بعد', can('setup') ? 'ابدأ بالوحدات والأسرّة الأولى، ثم عدّل الأسماء والأعداد من «المزيد».' : 'يبدأها السوبر أدمن.') + '<p class="err" data-first-err role="alert" hidden></p>' + (can('setup') ? '<div class="foot"><p></p>' + btn('first', 'إنشاء الوحدات والأسرّة', 'primary') + '</div>' : '');
    else if (S.view === 'setup') body.innerHTML = setup();
    else { var t = { beds: 'لوحة الأسرّة', book: 'الحجوزات', day: 'الحالات النهارية' };
      body.innerHTML = top(t[S.view], 'الآن ' + hm(now())) + setupLine() + '<nav class="tabs" aria-label="أقسام اللوحة">' + [['beds', 'الأسرّة'], ['book', 'الحجوزات'], ['day', 'النهارية']].map(function (x) { return '<button type="button" data-a="tab" data-id="' + x[0] + '" aria-pressed="' + (S.view === x[0]) + '">' + x[1] + '</button>'; }).join('') + '</nav>' + (S.view === 'beds' ? boardTab() : S.view === 'book' ? bookTab() : dayTab()); }
    if (q >= 0) { var i = body.querySelector('[data-q]'); if (i) { i.focus(); i.setSelectionRange(q, q); } }
  }

  /* ---------- windows ---------- */
  function shell(t, b, prim, second, foot) {
    var y = dlg.open ? dlg.scrollTop : 0;
    dlg.innerHTML = '<div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-a="x" aria-label="رجوع">' + I.back + '</button><h3 id="ibd-t">' + t + '</h3><button type="button" class="calm-icon-btn" data-a="x" aria-label="إغلاق">' + I.x + '</button></div><div class="calm-dlg-b">' + b + (foot ? '<p data-foot>' + foot + '</p>' : '') + '<p class="err" data-err role="alert" hidden></p></div><div class="calm-dlg-f">' + (prim || '') + (second || btn('x', 'إلغاء', 'outline')) + '</div>';
    if (!dlg.open) { S.derr = ''; dlg.showModal(); var h = dlg.querySelector('h3'); h.tabIndex = -1; h.style.outline = 'none'; h.focus(); } dlg.scrollTop = y;
  }
  function choice(l, name, o, v, cls) { return '<fieldset class="fl"><legend>' + l + '</legend><div class="ch" data-ch="' + name + '">' + Object.keys(o).map(function (k) { return '<button type="button" class="' + ((cls || {})[k] || '') + '" data-v="' + k + '" aria-pressed="' + (k === v) + '">' + o[k] + '</button>'; }).join('') + '</div></fieldset>'; }
  function auto(l, v, c) { return '<div class="fl ' + (c || '') + '">' + l + '<div class="auto"><span>' + esc(v) + '</span><small>تلقائي</small></div></div>'; }
  function input(l, name, v, o) { o = o || {}; return '<label class="fl ' + (o.c || '') + '">' + l + (o.u ? '<span class="un">' : '') + '<input data-f="' + name + '" value="' + esc(v) + '" ' + (o.x || '') + '>' + (o.u ? '<small>' + o.u + '</small></span>' : '') + '</label>'; }
  function drop(l, name, opts, v) { return '<label class="fl">' + l + '<select data-f="' + name + '">' + opts.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (String(o[0]) === String(v) ? ' selected' : '') + '>' + esc(o[1]) + '</option>'; }).join('') + '</select></label>'; }
  function area(l, name, v) { return '<label class="fl">' + l + '<textarea data-f="' + name + '" maxlength="500">' + esc(v) + '</textarea></label>'; }
  function doctors() { return '<datalist id="ibd-doc">' + S.b.doctors.map(function (n) { return '<option value="' + esc(n) + '">'; }).join('') + '</datalist>'; }
  function testLine() { return S.b.setup_mode ? word('وضع التجهيز: مريض تجريبي فقط', 'wait') : ''; }
  var F = {};
  function patientBox() { return '<div class="fl"><label for="ibd-p">المريض</label><input id="ibd-p" data-patient autocomplete="off" placeholder="الاسم أو رقم الملف" value="' + esc(F.pq) + '"><div data-hits>' + hits() + '</div></div>'; }
  function hits() {
    if (F.patient || !F.hits) return ''; if (F.hits === 'wait') return '<div class="hits"><p>جاري البحث…</p></div>'; if (typeof F.hits === 'string') return '<div class="hits"><p>' + esc(F.hits) + '</p></div>';
    return '<div class="hits">' + (F.hits.length ? F.hits.map(function (p) { return '<button type="button" data-a="pick" data-id="' + esc(p.id) + '"' + (p.inside ? ' disabled' : '') + '><span>' + esc(p.name) + '</span><small>' + esc(p.file_no) + (p.inside ? ' · على سرير الآن' : '') + '</small></button>'; }).join('') : '<p>غير موجود في أرشيف المستشفى. يُسجَّل أولًا من «أرشيف المرضى» وفرع ' + esc(S.b.branch.name) + ' مختار.</p>') + '</div>';
  }
  function who() { return choice('مصدر الحالة', 'source', SOURCE, F.source) + (SRC_NAME[F.source] ? input(SRC_NAME[F.source], 'source_name', F.source_name, { x: 'maxlength="120"' + (F.source === 'doctor' ? ' list="ibd-doc"' : '') }) : '') + choice('نوع الدفع', 'payer', PAYER, F.payer) + doctors(); }
  function fresh(x) { F = { bed: x ? x.id : 0, pq: '', patient: null, hits: null, nights: 1, arrive: '', leave: '', doctor: '', source: '', source_name: '', payer: '', procedure: '', order: '', w: '' }; }
  function round5(t) { return Math.ceil(t / 3e5) * 3e5; }

  function bookLine() {
    var x = S.beds[F.bed], s = S.b.settings, a = wall(F.arrive), n = +F.nights, out = [];
    if (a) out.push(a - s.reserve_minutes * 6e4 <= now() ? 'يتحول السرير إلى «محجوز» الآن' : 'يتحول السرير إلى «محجوز» ' + (day(a) === day(now()) ? 'الساعة ' : '') + when(a - s.reserve_minutes * 6e4));
    if (a) out.push(x.unit.auto_lapse ? 'وينتهي الحجز ' + when(a + s.lapse_minutes * 6e4) + ' إذا لم يصل المريض.' : 'ولا ينتهي الحجز تلقائيًا في هذا القسم.');
    var line = out.join('، '); if (x.next && a && n && x.last_out && a < ms(x.next.arrive_at) && a + n * 864e5 > ms(x.last_out)) line += ' السرير عليه حجز تالٍ، وآخر موعد للخروج ' + when(x.last_out) + '.';
    return line;
  }
  function openBook(x) {
    if (!dlg.open || F.w !== 'book') { fresh(x); F.w = 'book'; F.arrive = field(round5(now())); }
    x = S.beds[F.bed];
    shell('حجز ' + esc(x.name), testLine() + '<div class="f">' + auto('القسم', x.unit.name) + patientBox() + input('الوصول المتوقع', 'arrive', F.arrive, { x: 'type="datetime-local"' }) + input('المدة المتوقعة', 'nights', F.nights, { u: 'ليالٍ', x: 'inputmode="numeric" maxlength="2"' }) + input('الطبيب المعالج', 'doctor', F.doctor, { x: 'list="ibd-doc" maxlength="120"' }) + who() + '</div>', btn('book-save', 'تأكيد الحجز', 'primary'), btn('day', 'حالة نهارية', 'quiet', x.id) + btn('x', 'إلغاء', 'outline'), esc(bookLine()));
  }
  function common() { return { bed_id: +F.bed, patient_id: F.patient && F.patient.id, doctor: F.doctor, source: F.source, source_name: F.source_name, payer: F.payer }; }
  function stopWith(m) { var e = dlg.querySelector('[data-err]'); e.textContent = m; e.hidden = false; e.scrollIntoView({ block: 'nearest' }); return false; }
  function filled() { if (!F.patient) return stopWith('اختر المريض من النتائج'); if (F.doctor.trim().length < 2) return stopWith('اكتب الطبيب المعالج'); if (!F.source) return stopWith('اختر مصدر الحالة'); if (F.source !== 'direct' && F.source_name.trim().length < 2) return stopWith('اكتب ' + SRC_NAME[F.source]); if (!F.payer) return stopWith('اختر نوع الدفع'); return true; }

  /* day case: does the bed come back clean before the next booking? (the server decides; this shows the same sum before saving) */
  function fit() {
    var x = S.beds[F.bed], s = S.b.settings, a = wall(F.arrive), b = wall(F.leave), n = x && x.next; if (!x || !(b > a)) return null;
    var clean = b + s.cleaning_minutes * 6e4, r = n && ms(n.arrive_at) > a ? (s.ready_before === 'reserved' ? ms(n.reserved_from) : ms(n.arrive_at)) : 0;
    return { a: a, b: b, clean: clean, by: r, next: r ? n : null, over: b - a > s.day_case_minutes * 6e4, ok: b - a <= s.day_case_minutes * 6e4 && (!r || clean <= r) };
  }
  function dayLine() {
    var z = fit(), s = S.b.settings; if (!z) return word('اختر وقت خروج بعد الدخول', 'wait');
    var from = z.a, end = Math.max(z.clean, z.next ? ms(z.next.arrive_at) : 0) + 36e5, seg = [[z.a, z.b, 'o'], [z.b, z.clean, 'c']], T = end - from;
    if (z.next) { if (z.by > z.clean) seg.push([z.clean, z.by, '']); seg.push([Math.max(z.by, z.clean), end, 'r']); } else seg.push([z.clean, end, '']);
    var res = z.over ? word('أقصى مدة للحالة النهارية ' + span(s.day_case_minutes), 'no') : !z.next ? word('يمكن الدخول: لا يوجد حجز بعده', 'ok') : z.ok ? word('يمكن الدخول: السرير جاهز قبل الحجز التالي' + (z.by - z.clean >= 6e4 ? ' ' + by((z.by - z.clean) / 6e4) : ''), 'ok') : word('لن يكون السرير جاهزًا: يتأخر ' + span((z.clean - z.by) / 6e4), 'no');
    return '<h4>يوم السرير</h4><div class="tl"><div class="bar">' + seg.map(function (g) { return '<i class="' + g[2] + '" style="width:' + (g[1] - g[0]) / T * 100 + '%"></i>'; }).join('') + '</div><div class="ax">' + [0, 1, 2, 3].map(function (i) { return '<span>' + hm(from + T * i / 3) + '</span>'; }).join('') + '</div>' +
      [['o', 'الحالة النهارية', 'من ' + when(z.a) + ' إلى ' + when(z.b)], ['c', 'التنظيف', 'من ' + when(z.b) + ' إلى ' + when(z.clean)]].concat(z.next ? [['r', s.ready_before === 'reserved' ? 'يتحول إلى محجوز' : 'موعد وصول الحجز', 'من ' + when(z.by)]] : []).map(function (g) { return '<div class="lg"><span><i class="' + g[0] + '"></i>' + g[1] + '</span><b>' + g[2] + '</b></div>'; }).join('') + '</div><div class="res">' + res + '</div>' + (z.next ? '<p>آخر موعد للخروج ' + when(z.by - s.cleaning_minutes * 6e4) + (s.ready_before === 'reserved' ? '، حتى يكون السرير نظيفًا قبل أن يتحول إلى محجوز.' : '، حتى يكون السرير نظيفًا قبل موعد الوصول.') + '</p>' : '');
  }
  function dayPaint() {
    var z = fit(), el = dlg.querySelector('[data-day]'), p = dlg.querySelector('.calm-dlg-f .primary'), later = z && z.a > now() + 6e5; if (el) el.innerHTML = dayLine();
    var b = !z || z.ok ? ['day-save', later ? 'تأكيد الحجز' : 'تأكيد الدخول'] : ['day-other', 'اختيار سرير آخر']; p.dataset.a = b[0]; p.textContent = b[1];
    var o = dlg.querySelector('[data-order]'); if (o) o.hidden = !!later;
  }
  function openDay(x) {
    var free = all().filter(function (b) { return b.state === 'free'; });
    if (!free.length) return shell('حالة نهارية', '<p>لا يوجد سرير فارغ الآن.</p>', '', btn('x', 'رجوع', 'outline'));
    if (!dlg.open || F.w !== 'day') { var keep = dlg.open && F.w === 'book' ? F : null; fresh(x && x.state === 'free' ? x : free[0]); if (keep) ['pq', 'patient', 'doctor', 'source', 'source_name', 'payer'].forEach(function (k) { F[k] = keep[k]; }); F.w = 'day'; F.arrive = field(now()); F.leave = field(round5(now()) + 4 * 36e5); }
    shell('حالة نهارية', testLine() + '<div class="f">' + drop('السرير', 'bed', free.map(function (b) { return [b.id, place(b.id) + (b.next ? ' · محجوز من ' + when(b.next.reserved_from) : '')]; }), F.bed) + patientBox() + input('الإجراء', 'procedure', F.procedure, { x: 'maxlength="200"' }) + input('الدخول', 'arrive', F.arrive, { x: 'type="datetime-local"' }) + input('الخروج المتوقع', 'leave', F.leave, { x: 'type="datetime-local"' }) + '</div><div data-day style="display:grid;gap:10px"></div><div class="f">' + input('الطبيب المعالج', 'doctor', F.doctor, { x: 'list="ibd-doc" maxlength="120"' }) + who() + '<div data-order>' + orderBox() + '</div></div>', btn('day-save', 'تأكيد الدخول', 'primary'));
    dayPaint();
  }
  function orderBox() { return choice('أمر الدخول', 'order', { yes: 'تمت مراجعته', no: 'غير موجود' }, F.order, { yes: 'ok', no: 'no' }); }

  function openReserved(k) {
    shell(esc(S.beds[k.bed_id].name) + ' · محجوز', '<div><h4 class="who">' + esc(k.patient) + '</h4><p>ملف ' + esc(k.file_no) + ' · ' + esc(S.beds[k.bed_id].unit.name) + '</p></div>' + kWord(k) + kv([['الوصول المتوقع', when(k.arrive_at)], ['ينتهي الحجز', kEnd(k)], ['الخروج المتوقع', when(k.until_at)], ['الطبيب المعالج', k.doctor], ['مصدر الحالة', SOURCE[k.source] + (k.source_name ? ' · ' + k.source_name : '')], ['نوع الدفع', PAYER[k.payer]], k.procedure ? ['الإجراء', k.procedure] : null]), can('arrive') ? btn('arrive', 'تأكيد الوصول', 'primary', k.id) : '', can('cancel') ? btn('cancel', 'إلغاء الحجز', 'outline', k.id) : btn('x', 'رجوع', 'outline'));
  }
  function openArrive(k) {
    if (!dlg.open || F.w !== 'arrive' || F.id !== k.id) { fresh(); F.w = 'arrive'; F.id = k.id; F.doctor = k.doctor; }
    shell('تأكيد الوصول', testLine() + kv([['المريض', k.patient], ['السرير', place(k.bed_id)], ['وقت الوصول', hm(now())]]) + '<div class="f">' + orderBox() + input('الطبيب المعالج', 'doctor', F.doctor, { x: 'list="ibd-doc" maxlength="120"' }) + auto('مصدر الحالة', SOURCE[k.source] + (k.source_name ? ' · ' + k.source_name : '')) + auto('نوع الدفع', PAYER[k.payer]) + doctors() + '</div>', btn('arrive-save', 'تأكيد الدخول', 'primary'), '', 'إذا كان أمر الدخول غير موجود يُسجَّل ذلك ويظهر على السرير. صورة إثبات الشخصية: الخطوة القادمة.');
  }
  function openCancel(k) {
    if (!dlg.open || F.w !== 'cancel' || F.id !== k.id) { fresh(); F.w = 'cancel'; F.id = k.id; F.reason = ''; F.note = ''; F.agreed = ''; }
    shell('إلغاء الحجز', kv([['المريض', k.patient], ['السرير', place(k.bed_id)], ['ينتهي الحجز', kEnd(k)]]) + '<div class="f">' + choice('سبب الإلغاء', 'reason', CANCEL, F.reason) + area(F.reason === 'other' ? 'اكتب السبب' : 'ملاحظة (اختياري)', 'note', F.note) + choice('تم الاتفاق مع حسابات المرضى', 'agreed', { yes: 'نعم', no: 'لا' }, F.agreed) + '</div>', btn('cancel-save', 'تأكيد الإلغاء', 'primary'), btn('x', 'رجوع', 'outline'), 'لمكتب الدخول واستقبال الداخلي فقط.');
  }
  function openStay(x) {
    var y = x.stay;
    shell(esc(x.name) + ' · مشغول', '<div><h4 class="who">' + esc(y.patient) + '</h4><p>ملف ' + esc(y.file_no) + ' · ' + esc(x.unit.name) + '</p></div>' + (y.order_reviewed ? '' : word('أمر الدخول غير موجود', 'no')) + (y.kind === 'day_case' ? yWord(y) : ms(y.expected_end) < now() ? word('تجاوز موعد الخروج', 'wait') : '') +
      kv([['منذ', date(ms(y.started_at)) + ' ' + hm(ms(y.started_at))], y.kind === 'day_case' ? ['أقصى وقت', when(y.max_end)] : ['مدة الإقامة', 'اليوم ' + stayDay(y)], ['الخروج المتوقع', y.kind === 'day_case' ? when(y.expected_end) : date(ms(y.expected_end))], ['الطبيب المعالج', y.doctor], ['مصدر الحالة', SOURCE[y.source] + (y.source_name ? ' · ' + y.source_name : '')], ['نوع الدفع', PAYER[y.payer]], y.procedure ? ['الإجراء', y.procedure] : null]) +
      (S.files || S.bills || S.claims && y.payer !== 'cash' ? '<div class="calm-acts">' + (S.files ? go('files', 'فتح ملف الحالة', x.id) : '') + (S.bills ? go('bills', 'الخروج والفاتورة', x.id) : '') + (S.claims && y.payer !== 'cash' ? go('claims', 'موافقة الجهة', x.id) : '') + '</div>' : '') +
      (x.next ? '<p>عليه حجز تالٍ: وصول ' + when(x.next.arrive_at) + (x.last_out ? '، وآخر موعد للخروج ' + when(x.last_out) : '') + '.</p>' : ''),
      can('move') ? btn('move', 'نقل إلى سرير آخر', 'primary', x.id) : '', '<button type="button" class="calm-btn outline" disabled data-next-step>بدء الخروج</button>', '«بدء الخروج»: الخطوة القادمة.');
  }
  function openMove(x) {
    var y = x.stay, units = counted().filter(function (u) { return u.beds.some(function (b) { return b.state === 'free'; }); });
    if (!dlg.open || F.w !== 'move') { fresh(); F.w = 'move'; F.from = x.id; F.reason = ''; F.unit = (units.find(function (u) { return u.id !== x.unit.id; }) || units[0] || {}).id; F.to = ''; }
    var u = units.find(function (v) { return v.id === +F.unit; }) || units[0], o = {}, b = {}; units.forEach(function (v) { o[v.id] = esc(v.name); }); (u ? u.beds : []).forEach(function (v) { if (v.state === 'free') b[v.id] = esc(v.name); });
    var t = S.beds[F.to], tight = t && t.last_out && ms(t.last_out) < ms(y.expected_end);
    shell('نقل ' + esc(y.patient), '<div class="f">' + auto('من', place(x.id)) + (units.length ? choice('إلى قسم', 'unit', o, String(u.id)) + choice('السرير الفارغ', 'to', b, String(F.to)) : '<p>لا يوجد سرير فارغ الآن.</p>') + (tight ? '<div>' + word('عليه حجز تالٍ، وآخر موعد للخروج ' + when(t.last_out), 'wait') + '</div>' : '') + auto('وقت النقل', date(now()) + ' ' + hm(now())) + area('سبب النقل', 'reason', F.reason) + '</div>', units.length ? btn('move-save', 'تأكيد النقل', 'primary') : '', '', 'يُسجَّل وقت النقل وسببه، ويتحول ' + esc(x.name) + ' إلى «تحت التنظيف».');
  }
  function openClean(x) {
    var c = x.cleaning; if (!dlg.open || F.w !== 'clean') { fresh(); F.w = 'clean'; F.id = c.id; F.nursing = ''; F.supervision = ''; }
    function side(l, name, done, at, ok) { return done ? '<div class="fl">' + l + '<div class="auto"><span>' + esc(done) + '</span><small>أكّد ' + when(at) + '</small></div></div>' : ok ? input(l, name, F[name], { x: 'maxlength="120" placeholder="الاسم"' }) : auto(l, 'لم يؤكَّد بعد'); }
    shell(esc(x.name) + ' · تحت التنظيف', kv([['القسم', x.unit.name], ['بدأ التنظيف', when(c.started_at)], ['الجاهزية المتوقعة', when(c.due_at)]]) + '<div class="f">' + side('أكّد من التمريض', 'nursing', c.nursing_name, c.nursing_at, can('clean_nursing')) + side('أكّد من الإشراف الداخلي', 'supervision', c.supervision_name, c.supervision_at, can('clean_supervision')) + '</div>', btn('clean-save', 'حفظ التأكيد', 'primary'), '', 'لا يصبح السرير فارغًا قبل التأكيدين، من شخصين مختلفين.');
  }
  function openEdit(x) {
    if (!dlg.open || F.w !== 'edit') { fresh(); F.w = 'edit'; F.bed = x ? x.id : 0; F.unit = x ? x.unit.id : (unit(S.sunit) || counted()[0]).id; F.name = x ? x.name : ''; F.room = x ? x.room || '' : ''; F.kind = x ? x.kind : ''; F.active = x && !x.active ? 'no' : 'yes'; F.stop_reason = x && x.stop_reason || ''; F.stop_note = x && x.stop_note || ''; }
    var u = unit(F.unit), kinds = u.incubators ? { normal: KIND.normal, capsule: KIND.capsule } : !u.counted ? { operating_room: KIND.operating_room, recovery: KIND.recovery } : null;
    if (kinds && !kinds[F.kind]) F.kind = Object.keys(kinds)[0]; if (!kinds) F.kind = 'normal';
    shell(x ? 'تعديل ' + esc(x.name) : 'إضافة سرير', '<div class="f">' + (x ? '' : drop('الوحدة', 'unit', S.b.units.map(function (v) { return [v.id, v.name]; }), F.unit)) + input('اسم السرير', 'name', F.name, { x: 'maxlength="60"' }) + input('الغرفة (اختياري)', 'room', F.room, { x: 'maxlength="60"' }) + (kinds ? choice('النوع', 'kind', kinds, F.kind) : '') +
      (x ? choice('حالة السرير', 'active', { yes: 'يعمل', no: 'متوقف' }, F.active, { yes: 'ok', no: 'no' }) + (F.active === 'no' ? choice('سبب الإيقاف', 'stop_reason', STOP, F.stop_reason) + (F.stop_reason === 'other' ? area('اكتب السبب', 'stop_note', F.stop_note) : '') : '') : '') + '</div>', btn('edit-save', x ? 'حفظ التعديل' : 'إضافة السرير', 'primary'), '', x ? 'لا يُوقف سرير مشغول أو محجوز أو تحت التنظيف. السرير المتوقف لا يدخل في العدد.' : '');
  }
  function how(day) {
    var s = S.b.settings;
    shell('شرح', day ? '<p>الحالة النهارية على أي سرير، وأقصى مدة ' + span(s.day_case_minutes) + '.</p><p>إذا كان على السرير حجز بعدها، لازم يكون السرير نظيفًا ' + (s.ready_before === 'reserved' ? 'قبل أن يتحول إلى «محجوز»، أي قبل موعد الوصول ' + by(s.reserve_minutes) : 'قبل موعد الوصول') + '.</p><p>دخول في وقت لاحق اليوم يُحفظ كحجز، ويظهر في «الحجوزات».</p>' :
      '<p><b>فارغ:</b> يمكن الحجز عليه الآن.</p><p><b>محجوز:</b> يتحول السرير قبل موعد الوصول ' + by(s.reserve_minutes) + '.</p><p><b>مشغول:</b> عليه مريض.</p><p><b>تحت التنظيف:</b> ' + span(s.cleaning_minutes) + ' متوقعة بعد خروج المريض أو نقله، ولا يصبح فارغًا قبل تأكيد التمريض وتأكيد الإشراف الداخلي.</p><p>في الإقامة الداخلية ينتهي الحجز وحده بعد ' + span(s.lapse_minutes) + ' من موعد الوصول، ويظهر تنبيه قبلها ' + by(s.alert_minutes) + '. في باقي الأقسام يبقى الحجز حتى يُلغى، ويظهر التأخير.</p><p>غرف العمليات والإفاقة والأسرّة المتوقفة خارج العدد.</p>', '', btn('x', 'رجوع', 'outline'));
  }
  var ACTION = { booked: 'حجز', booking_lapsed: 'انتهى الحجز تلقائيًا', booking_cancelled: 'إلغاء حجز', arrived: 'تأكيد وصول', moved: 'نقل مريض', left: 'خروج', clean_nursing: 'تأكيد التمريض', clean_supervision: 'تأكيد الإشراف', bed_ready: 'السرير جاهز', bed_added: 'إضافة سرير', bed_edited: 'تعديل سرير', unit_added: 'إضافة وحدة', limits: 'تعديل المدد', branch_setup: 'إنشاء الوحدات والأسرّة' };
  function change(l) {
    var a = l.after || {}, b = l.before || {};
    if (l.action === 'limits') return Object.keys(a).filter(function (k) { return a[k] !== b[k]; }).map(function (k) { return LIMIT[k] ? LIMIT[k][0] + ': ' + b[k] + ' ← ' + a[k] + ' دقيقة' : 'السرير يكون نظيفًا قبل الحجز التالي: ' + (a[k] === 'arrival' ? 'قبل موعد الوصول' : 'قبل أن يتحول إلى محجوز'); }).join('، ');
    if (l.action === 'bed_edited') return [b.name !== a.name ? 'الاسم: ' + b.name + ' ← ' + a.name : '', b.active !== a.active ? a.active ? 'عاد للعمل' : 'توقف: ' + STOP[a.stop_reason] : '', b.room !== a.room ? 'الغرفة: ' + (a.room || 'بدون') : '', b.kind !== a.kind ? 'النوع: ' + KIND[a.kind] : ''].filter(Boolean).concat(l.reason || []).join('، ');
    if (l.action === 'booking_cancelled') return CANCEL[a.reason] + (l.reason ? ' · ' + l.reason : ''); if (l.action === 'moved') return 'من ' + place(b.bed_id) + ' · ' + l.reason; return a.name || l.reason || '';
  }
  function openLog() {
    var me = S; shell('سجل التعديلات', '<p role="status">جاري التحميل…</p>', '', btn('x', 'رجوع', 'outline'));
    rpc('inpatient_log', { p_branch: S.branch }).then(function (l) { if (S !== me || !dlg.open) return; dlg.querySelector('.calm-dlg-b').innerHTML = l.length ? l.map(function (x) { return '<div><h4>' + ACTION[x.action] + (x.bed ? ' · ' + esc(x.unit) + ' · ' + esc(x.bed) : '') + '</h4><p style="font-size:13px;color:var(--calm-mut)">' + esc([when(x.at), x.by || 'تلقائي', change(x)].filter(Boolean).join(' · ')) + '</p></div>'; }).join('') : '<p>لا توجد تعديلات.</p>'; },
      function (e) { if (S === me && dlg.open) dlg.querySelector('.calm-dlg-b').innerHTML = '<p class="err" role="alert">' + esc(say(e)) + '</p>'; });
  }

  /* ---------- what a tap does ---------- */
  function tapBed(x) { if (x.state === 'free') return can('book') ? openBook(x) : null; if (x.state === 'reserved') { var k = booking(x.next.id); return k ? openReserved(k) : load(); } if (x.state === 'occupied') return openStay(x); if (x.state === 'cleaning') return openClean(x);
    shell(esc(x.name) + ' · متوقف', kv([['القسم', x.unit.name], ['سبب الإيقاف', x.stop_reason === 'other' ? x.stop_note : STOP[x.stop_reason]]]), can('beds') ? btn('bed-edit', 'تعديل السرير', 'primary', x.id) : '', btn('x', 'رجوع', 'outline')); }
  var GO = {
    back: function () { if (S.view !== 'beds' && S.b) { S.view = 'beds'; S.lim = null; paint(); w.scrollTo(0, 0); } else S.close(); }, close: function () { S.close(); }, x: function () { dlg.close(); }, retry: function () { S.err = null; paint(); load(); }, parts: function () { stop(); S.text(); },
    tab: function (id) { S.view = id; paint(); }, unit: function (id) { S.unit = +id; S.q = ''; S.find = false; paint(); if (w.innerWidth < 1000) root.querySelector('[data-beds]').scrollIntoView({ block: 'start' }); }, find: function () { S.find = !S.find; S.q = ''; paint(); if (S.find) root.querySelector('[data-q]').focus(); },
    files: function (id) { var f = S.files, y = id && S.beds[id].stay; if (!f) return; stop(); f(y ? y.id : null); },
    claims: function (id) { var f = S.claims, y = id && S.beds[id].stay; if (!f) return; stop(); f(y ? y.id : null); },
    bills: function (id) { var f = S.bills, y = id && S.beds[id].stay; if (!f) return; stop(); f(y ? y.id : null); },
    operations: function () { if (dlg.open) dlg.close(); stop(); S.operations(); },
    more: function () { shell('المزيد', '<div class="menu">' + (S.operations ? '<button type="button" data-a="operations">العمليات</button>' : '') + '<button type="button" data-a="setup">إعداد الوحدات والأسرّة</button>' + (can('beds') ? '<button type="button" data-a="log">سجل التعديلات</button>' : '') + '<button type="button" data-a="parts">الخطوات القادمة</button></div>', '', btn('x', 'رجوع', 'outline')); },
    setup: function () { dlg.close(); S.view = 'setup'; S.lim = null; paint(); w.scrollTo(0, 0); }, log: openLog, how: function () { how(false); }, 'how-day': function () { how(true); },
    bed: function (id) { tapBed(S.beds[id]); }, show: function (id) { var k = booking(id); if (k) openReserved(k); }, arrive: function (id) { var k = booking(id); if (k) openArrive(k); }, cancel: function (id) { var k = booking(id); if (k) openCancel(k); }, move: function (id) { openMove(S.beds[id]); }, day: function (id) { openDay(S.beds[id]); },
    pick: function (id) { F.patient = F.hits.find(function (p) { return p.id === id; }); F.pq = F.patient.name + ' · ' + F.patient.file_no; F.hits = null; var i = dlg.querySelector('[data-patient]'); i.value = F.pq; dlg.querySelector('[data-hits]').innerHTML = ''; i.focus(); },
    'book-save': function () { if (!filled()) return; var p = common(); p.arrive = F.arrive; p.nights = String(F.nights).trim(); act('book', p, 'تم الحجز'); },
    'day-save': function () { var z = fit(), later = z && z.a > now() + 6e5; if (!z) return stopWith('اختر وقت خروج بعد الدخول'); if (F.procedure.trim().length < 2) return stopWith('اكتب الإجراء'); if (!filled()) return; if (!later && !F.order) return stopWith('اختر حالة أمر الدخول'); var p = common(); p.procedure = F.procedure; p.arrive = later ? F.arrive : field(now()); p.leave = F.leave; p.order_reviewed = F.order === 'yes'; act('day_case', p, later ? 'تم الحجز' : 'تم تسجيل الدخول'); },
    'day-other': function () { var s = dlg.querySelector('[data-f="bed"]'); s.scrollIntoView({ block: 'center' }); s.focus(); },
    'arrive-save': function () { if (!F.order) return stopWith('اختر حالة أمر الدخول'); if (F.doctor.trim().length < 2) return stopWith('اكتب الطبيب المعالج'); act('arrive', { id: F.id, order_reviewed: F.order === 'yes', doctor: F.doctor }, 'تم تسجيل الدخول'); },
    'cancel-save': function () { if (!F.reason) return stopWith('اختر سبب الإلغاء'); if (F.reason === 'other' && F.note.trim().length < 3) return stopWith('اكتب سبب الإلغاء'); if (!F.agreed) return stopWith('اختر: تم الاتفاق مع حسابات المرضى أم لا'); act('cancel', { id: F.id, reason: F.reason, note: F.note, accounts_agreed: F.agreed === 'yes' }, 'تم إلغاء الحجز'); },
    'move-save': function () { if (!F.to) return stopWith('اختر السرير'); if (F.reason.trim().length < 3) return stopWith('اكتب سبب النقل'); act('move', { stay_id: S.beds[F.from].stay.id, bed_id: +F.to, reason: F.reason }, 'تم النقل'); },
    'clean-save': function () { if (!F.nursing.trim() && !F.supervision.trim()) return stopWith('اكتب اسم من أكّد'); act('clean', { id: F.id, nursing: F.nursing, supervision: F.supervision }, 'تم حفظ التأكيد'); },
    sunit: function (id) { S.sunit = +id; S.full = false; paint(); }, full: function () { S.full = !S.full; paint(); }, 'bed-add': function () { openEdit(null); }, 'bed-edit': function (id) { F.w = ''; openEdit(S.beds[id]); },
    'edit-save': function () { if (!F.name.trim()) return stopWith('اكتب اسم السرير'); if (!F.bed) return act('bed_add', { unit_id: +F.unit, name: F.name, room: F.room, kind: F.kind }, 'تمت إضافة السرير'); if (F.active === 'no' && !F.stop_reason) return stopWith('اختر سبب الإيقاف'); act('bed_edit', { bed_id: +F.bed, name: F.name, room: F.room, kind: F.kind, active: F.active === 'yes', stop_reason: F.stop_reason, stop_note: F.stop_note }, 'تم حفظ التعديل'); },
    'unit-add': function () { fresh(); F.w = 'unit'; F.name = ''; shell('إضافة وحدة', '<div class="f">' + input('اسم الوحدة', 'name', '', { x: 'maxlength="60"' }) + '</div>', btn('unit-save', 'إضافة الوحدة', 'primary'), '', 'الوحدة الجديدة تدخل في العدد بعد إضافة أسرّتها. الحجز عليها لا ينتهي تلقائيًا.'); }, 'unit-save': function () { if (F.name.trim().length < 2) return stopWith('اكتب اسم الوحدة'); act('unit_add', { name: F.name }, 'تمت إضافة الوحدة'); },
    first: function () { var me = S; S.busy = true; rpc('inpatient_setup', { p_branch: S.branch }).then(function (b) { if (S !== me) return; S.busy = false; take(b); paint(); }, function (e) { if (S !== me) return; S.busy = false; var x = root.querySelector('[data-first-err]'); if (x) { x.textContent = say(e); x.hidden = false; } }); },
    limits: function () {
      var p = {}, e = root.querySelector('[data-lim-err]'), me = S; Object.keys(LIMIT).forEach(function (k) { p[k] = String(k === 'day_case_minutes' ? Math.round(+S.lim[k] * 60) : S.lim[k]).trim(); }); p.ready_before = S.lim.ready_before; e.hidden = true;
      rpc('inpatient_act', { p_branch: S.branch, p_action: 'limits', p: p }).then(function (b) { if (S !== me) return; S.lim = null; take(b); paint(); if (w.SSMPDToast) w.SSMPDToast.success('تم حفظ المدد'); }, function (x) { e.textContent = say(x); e.hidden = false; });
    }
  };
  var AGAIN = { source: 1, reason: 1, unit: 1, to: 1, active: 1, stop_reason: 1 };   /* a choice that changes the rest of its window */
  function again() { if (F.w === 'book') openBook(); else if (F.w === 'day') openDay(); else if (F.w === 'cancel') openCancel(booking(F.id)); else if (F.w === 'move') openMove(S.beds[F.from]); else if (F.w === 'edit') openEdit(F.bed ? S.beds[F.bed] : null); }
  function limDraft() { if (!S.lim) { S.lim = { ready_before: S.b.settings.ready_before }; root.querySelectorAll('[data-lim]').forEach(function (i) { S.lim[i.dataset.lim] = i.value; }); root.querySelector('[data-lim-save]').hidden = false; } return S.lim; }
  function click(e) {
    var c = e.target.closest('[data-ch] button'), a;
    if (c) { var n = c.parentNode.dataset.ch, v = c.dataset.v; c.parentNode.querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', b === c); });
      if (n === 'ready_before') { if (can('limits')) limDraft().ready_before = v; return; } F[n] = v; var er = dlg.querySelector('[data-err]'); if (er) er.hidden = true; if (n === 'unit') F.to = ''; if (AGAIN[n]) { again(); var f = dlg.querySelector('[data-ch="' + n + '"] [data-v="' + v + '"]'); if (f) f.focus({ preventScroll: true }); } return; }
    a = e.target.closest('[data-a]'); if (!a || a.disabled || S.busy) return; var g = GO[a.dataset.a]; if (g) g(a.dataset.id);
  }
  function type(e) {
    var t = e.target;
    if (t.hasAttribute('data-q')) { S.q = t.value; paint(); return; }
    if (t.dataset.lim) { limDraft()[t.dataset.lim] = t.value; return; }
    if (t.hasAttribute('data-patient')) { F.pq = t.value; F.patient = null; clearTimeout(findT); var q = t.value.trim(), box = dlg.querySelector('[data-hits]'), me = F; if (q.length < 2) { F.hits = null; box.innerHTML = ''; return; } F.hits = 'wait'; box.innerHTML = hits();
      findT = setTimeout(function () { rpc('inpatient_patients', { p_branch: S.branch, p_q: q }).then(function (r) { return r; }, say).then(function (r) { if (F !== me || F.patient || F.pq.trim() !== q) return; F.hits = r; box = dlg.querySelector('[data-hits]'); if (box) box.innerHTML = hits(); }); }, 250); return; }
    if (!t.dataset.f) return; F[t.dataset.f] = t.value; var er = dlg.querySelector('[data-err]'); if (er) er.hidden = true;
    if (F.w === 'book' && /^(arrive|nights)$/.test(t.dataset.f)) dlg.querySelector('[data-foot]').textContent = bookLine(); if (F.w === 'day' && /^(bed|arrive|leave)$/.test(t.dataset.f)) dayPaint(); if (F.w === 'edit' && t.dataset.f === 'unit') openEdit(null);
  }
  function tick() { if (!root || !root.isConnected) return stop(); if (d.hidden || dlg.open || S.lim || S.busy || S.loading || !S.b) return; load(true); }
  function stop() { clearInterval(timer); timer = 0; }

  /* host: where to draw · o.branch, o.name: the branch · o.close: ✕ · o.text: the coming steps · o.files: opens the case files, null = this person has none · o.bills: opens the leaving and the bill, o.claims: the approvals and claims, the same way · o.fallback: the server does not have the functions yet · o.operations: asks for the door of «العمليات» (null = this account has none) */
  function render(host, o) {
    stop(); S = { branch: o.branch, name: o.name, close: o.close, text: o.text, files: o.files || null, bills: o.bills || null, claims: o.claims || null, fallback: o.fallback, view: 'beds', b: null, unit: 0, sunit: 0, q: '', find: false, full: false, lim: null, busy: false, err: null };
    host.innerHTML = '<div class="calm calm-one ibd" dir="rtl" data-inpatient-beds><div data-body class="g"></div><dialog class="calm-dlg" aria-labelledby="ibd-t"></dialog></div>';
    root = host.firstChild; dlg = root.querySelector('dialog'); root.addEventListener('click', click); root.addEventListener('input', type); dlg.addEventListener('cancel', function (e) { if (S.busy) e.preventDefault(); }); dlg.addEventListener('close', function () { F = {}; if (S.dirty) { S.dirty = false; paint(); } });
    paint(); timer = setInterval(tick, 60000); var me = S; if (o.operations) o.operations().then(function (f) { if (S === me && f) { S.operations = f; if (S.b && !dlg.open) paint(); } }, function () {}); return load();
  }
  w.SSMPDInpatientBeds = { render: render };
})(window, document);
