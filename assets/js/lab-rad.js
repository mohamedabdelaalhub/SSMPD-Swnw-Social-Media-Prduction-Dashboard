/* Laboratory and radiology (request 98, approved pictures): the frame. It loads when the tab opens, and each part loads when it is opened (TABS below).
   Every rule and right is on the server (20261230300000_lab_rad_samples.sql and the parts after it). A part registers itself with SSMPDLabRad.part(key, {read, act, paint, on}):
   read = the function that answers with the whole view, act = the one that writes and answers with the new view, on = its buttons (data-a).
   No range, critical limit, unit or report sentence is written in these files: they come from what the lab manager and the report doctor entered. */
(function (w, d) {
  'use strict';
  var S = null, root = null, dlg = null, P = {}, F = {}, win = null, timer = 0;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var I = { back: svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), x: svg('<path d="M6 6l12 12M18 6L6 18"/>'), more: svg('<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>'), bad: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>'), ok: svg('<path d="M5 12.5l4.5 4.5L19 7.5"/>'),
    lab: svg('<path d="M9 3h6M10 3v6l-5 9a2 2 0 001.8 3h10.4a2 2 0 001.8-3l-5-9V3M7.5 15h9"/>'), rad: svg('<rect x="4" y="4" width="16" height="16" rx="3"/><path d="M12 7v10M8.5 9.500h7M8.5 12.500h7M9 15.500h6"/>'), dev: svg('<circle cx="12" cy="12" r="3"/><path d="M12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.600l2.1 2.100M16.3 16.300l2.1 2.100M5.6 18.400l2.1-2.100M16.3 7.700l2.1-2.1"/>'), setup: svg('<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>') };
  /* area · its tabs: [key, words, the switch it needs, its file, only for this right, true = opened from inside, not in the bar] */
  var RAD = ['assets/js/lab-rad-samples.js?v=h-a4db672463fe', 'assets/js/lab-rad-results.js?v=h-12c0753115da', 'assets/js/lab-rad-reports.js?v=h-22702365258f', 'assets/js/lab-rad-radiology.js?v=h-1eeabc76ca57'], OUT = RAD.concat('assets/js/lab-rad-outside.js?v=h-6fa4a09eb7e2');
  var AREAS = [
    { key: 'lab', name: 'المعمل', text: 'العينات', icon: 'lab', tabs: [['samples', 'العينات', 'lab_on', 'assets/js/lab-rad-samples.js?v=h-a4db672463fe'], ['results', 'النتائج', 'lab_on', 'assets/js/lab-rad-results.js?v=h-12c0753115da'], ['reports', 'التقارير', 'lab_on', ['assets/js/lab-rad-results.js?v=h-12c0753115da', 'assets/js/lab-rad-reports.js?v=h-22702365258f']], ['quality', 'الجودة', 'quality_on', 'assets/js/lab-rad-quality.js?v=h-e3b6a6abc7a6'], ['outside', 'المعمل الخارجي', 'lab_on', OUT]] },
    { key: 'rad', name: 'الأشعة', text: 'قائمة العمل', icon: 'rad', tabs: [['exams', 'قائمة العمل', 'radiology_on', RAD], ['templates', 'القوالب', 'radiology_on', RAD, 'report']] },
    { key: 'dev', name: 'الأجهزة والمستلزمات', text: 'صيانة الأجهزة ومكونات الفحوصات', icon: 'dev', tabs: [['devices', 'صيانة الأجهزة', 'devices_on', 'assets/js/lab-rad-quality.js?v=h-e3b6a6abc7a6'], ['supplies', 'الاستهلاك', 'supplies_on', 'assets/js/lab-rad-quality.js?v=h-e3b6a6abc7a6']] },
    { key: 'setup', name: 'إعداد المعمل والأشعة', text: 'الأجزاء المفتوحة والموظفون والفحوصات والأجهزة', icon: 'setup', tabs: [['setup', 'الإعداد', null, 'assets/js/lab-rad-samples.js?v=h-a4db672463fe', 'tests'], ['ranges', 'المؤشرات والمدى المرجعي', 'lab_on', 'assets/js/lab-rad-results.js?v=h-12c0753115da', 'tests', true], ['mode', 'نوع المعمل', 'lab_on', OUT, 'setup', true]] }
  ];
  var KIND = { lab: 'معمل', xray: 'أشعة عادية', sonar: 'سونار', doppler: 'دوبلر', echo: 'إيكو', fridge: 'ثلاجة' }, UNIT = { chemistry: 'كيمياء', hematology: 'أمراض الدم', hormones: 'هرمونات', microbiology: 'ميكروبيولوجي', other: 'أخرى' };
  var SOURCE = { clinics: 'العيادات', inpatient: 'الداخلي', emergency: 'الطوارئ' }, PRIORITY = { normal: 'عادي', inpatient: 'داخلي', emergency: 'طوارئ' }, PAYER = { cash: 'نقدي', insurance: 'تأمين', entity: 'جهة متعاقدة' }, AGE = { day: 'يوم', month: 'شهر', year: 'سنة' }, SEX = { male: 'ذكر', female: 'أنثى' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    return c && c.rpc ? Promise.resolve(c.rpc(n, a)).then(function (r) { if (r.error) { var e = new Error(r.error.message || ''); e.known = /[\u0600-\u06ff]/.test(e.message); throw e; } return r.data; }) : Promise.reject(new Error(''));
  }
  function say(e) { if (!e.known && w.console) w.console.warn('lab-rad:', e.message); return e.known ? e.message : 'انقطع الاتصال أو الخادم لا يستجيب. ما كتبته ما زال موجودًا.'; }

  /* ---------- time: the server's clock, Cairo ---------- */
  function now() { return S.t0 + (Date.now() - S.got); }
  function parts(t) { var o = {}; new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(t)).forEach(function (p) { o[p.type] = p.value; }); return o; }
  function day(t) { var p = parts(t); return p.year + '-' + p.month + '-' + p.day; }
  function hm(t) { var p = parts(t); return p.hour + ':' + p.minute; }
  function date(t) { return new Date(t).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', year: day(t).slice(0, 4) === day(now()).slice(0, 4) ? undefined : 'numeric' }); }
  function when(v) { return !v ? '—' : day(v) === day(now()) ? hm(v) : date(v) + ' ' + hm(v); }
  function field(t) { return day(t) + 'T' + hm(t); }

  /* ---------- pieces ---------- */
  function word(t, c) { return '<span class="calm-word ' + (c || '') + '">' + t + '</span>'; }
  function kv(a) { return '<div class="kv">' + a.filter(Boolean).map(function (x) { return '<div><small>' + x[0] + '</small><b' + (x[2] ? ' class="nw" dir="ltr"' : '') + '>' + esc(x[1]) + '</b></div>'; }).join('') + '</div>'; }
  function btn(a, t, c, id) { return '<button type="button" class="calm-btn ' + c + '" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function go(a, t, id) { return '<button type="button" class="calm-go" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function hero(l, n, u, p, ps, why) { return '<section class="calm-card calm-hero"><div class="hd">' + l + (why ? btn(why, 'شرح', 'quiet') : '') + '</div><span class="big">' + n + (u ? ' <span class="calm-u">' + u + '</span>' : '') + '</span><p>' + (p || '') + '</p>' + (ps.length ? '<div class="parts">' + ps.map(function (x) { return '<div><b>' + x[0] + '</b>' + word(x[1], x[2]) + '</div>'; }).join('') + '</div>' : '') + '</section>'; }
  function note(h, em, p, g, c) { return '<section class="calm-note ' + (c || 'wait') + '"><span class="calm-cir">' + I.bad + '</span><h3>' + h + ' <em>' + em + '</em></h3><p>' + p + '</p><div class="calm-acts">' + g + '</div></section>'; }
  function row(t, p, wd, k, acts, warn) { return '<div class="rw"><div><h4>' + esc(t) + '</h4><p>' + p + '</p></div><div class="st">' + (wd || '') + '</div>' + kv(k) + (warn ? '<p class="warn">' + warn + '</p>' : '') + (acts ? '<div class="ac">' + acts + '</div>' : '') + '</div>'; }
  function list(t, n, rows, side) { return '<section class="calm-card has"><div class="calm-lh"><h3>' + t + ' <span class="calm-u">' + n + '</span></h3>' + (side || '') + '</div>' + rows + '</section>'; }
  function empty(t, p) { return '<section class="calm-card calm-empty"><span class="calm-cir">' + I.ok + '</span><b>' + t + '</b>' + (p || '') + '</section>'; }
  function choice(l, name, o, v, cls) { var many = Array.isArray(v); return '<fieldset class="fl"><legend>' + l + '</legend><div class="ch" data-ch="' + name + '"' + (many ? ' data-many' : '') + '>' + Object.keys(o).map(function (k) { return '<button type="button" class="' + ((cls || {})[k] || '') + '" data-v="' + esc(k) + '" aria-pressed="' + (many ? v.indexOf(k) >= 0 : k === String(v)) + '">' + esc(o[k]) + '</button>'; }).join('') + '</div></fieldset>'; }
  function auto(l, v, c) { return '<div class="fl ' + (c || '') + '">' + l + '<div class="auto"><span>' + esc(v) + '</span><small>تلقائي</small></div></div>'; }
  function input(l, name, o) { o = o || {}; return '<label class="fl ' + (o.c || '') + '">' + l + (o.u ? '<span class="un">' : '') + '<input data-f="' + name + '" value="' + esc(F[name]) + '" maxlength="' + (o.max || 120) + '" ' + (o.x || '') + '>' + (o.u ? '<small>' + esc(o.u) + '</small></span>' : '') + '</label>'; }
  function drop(l, name, opts, c, blank) { return '<label class="fl ' + (c || '') + '">' + l + '<select data-f="' + name + '"><option value="">' + (blank || 'اختر') + '</option>' + opts.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (String(o[0]) === String(F[name]) ? ' selected' : '') + '>' + esc(o[1]) + '</option>'; }).join('') + '</select></label>'; }
  function area(l, name, max) { return '<label class="fl">' + l + '<textarea data-f="' + name + '" maxlength="' + (max || 500) + '">' + esc(F[name]) + '</textarea></label>'; }
  function age(o) { return (o.age_value != null ? o.age_value + ' ' + AGE[o.age_unit] : 'السن غير مسجل') + ' · ' + (SEX[o.sex] || 'النوع غير مسجل'); }

  /* ---------- windows: K.open(fn) — fn answers {t, b, p:[action, words], s:[action, words], foot, off} and is asked again after every choice ---------- */
  function open(fn, form) { F = form || {}; K.F = F; win = fn; draw(true); }
  function draw(first) {
    var v = win(), y = first ? 0 : dlg.scrollTop;
    dlg.innerHTML = '<div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-a="x" aria-label="رجوع">' + I.back + '</button><h3 id="lrd-t">' + v.t + '</h3><button type="button" class="calm-icon-btn" data-a="x" aria-label="إغلاق">' + I.x + '</button></div><div class="calm-dlg-b">' + v.b + (v.foot ? '<p data-foot>' + v.foot + '</p>' : '') + '<p class="err" data-err role="alert" hidden></p></div>' +
      '<div class="calm-dlg-f">' + (v.p ? '<button type="button" class="calm-btn primary" data-a="' + v.p[0] + '"' + (v.off ? ' disabled data-off' : '') + '>' + v.p[1] + '</button>' : '') + btn(v.s ? v.s[0] : 'x', v.s ? v.s[1] : v.p ? 'إلغاء' : 'رجوع', 'outline') + '</div>';
    if (!dlg.open) { dlg.showModal(); var h = dlg.querySelector('h3'); h.tabIndex = -1; h.style.outline = 'none'; h.focus(); } dlg.scrollTop = y;
  }
  function error(m) { var el = dlg.querySelector('[data-err]'); if (el) { el.textContent = m; el.hidden = !m; if (m) el.scrollIntoView({ block: 'nearest' }); } }
  function close() { if (dlg && dlg.open) dlg.close(); win = null; }
  function lock() { var b = dlg.querySelector('.calm-dlg-f .primary'); if (b) b.disabled = S.busy || b.hasAttribute('data-off'); }

  /* ---------- data ---------- */
  function take(v) { S.v = S.base = v; S.t0 = Date.parse(v.now); S.got = Date.now(); S.err = null; if (/^#[0-9a-f]{6}$/i.test(v.branch.color || '')) { root.style.setProperty('--calm-blue', v.branch.color); root.style.setProperty('--calm-blue-hover', v.branch.color); } }
  function part() { return S.tab && P[S.tab]; }
  function call(a, p) { return rpc(part().act, { p_branch: S.branch, p_action: a, p: p }); }
  function load(quiet) {
    var me = S, x = part(), t = S.tab;
    return rpc(x ? x.read : 'lab_rad_home', Object.assign({ p_branch: S.branch }, x && x.args || {})).then(function (v) { if (S !== me || S.tab !== t) return; take(v); if (!quiet || !dlg.open) paint(); }, function (e) { if (S !== me || quiet && S.v) return; S.err = say(e); S.v = null; paint(); });
  }
  /* write, take the new view, close the window; keep = stay in the window (it is drawn again) */
  function act(a, p, done, keep) {
    var me = S; if (S.busy) return Promise.resolve(false); S.busy = true; error(''); lock();
    return call(a, p).then(function (v) { if (S !== me) return false; S.busy = false; take(v); if (keep) draw(); else close(); paint(); if (w.SSMPDToast && done) w.SSMPDToast.success(done); return v; }, function (e) { if (S !== me) return false; S.busy = false; if (dlg.open) error(say(e)); else if (w.SSMPDToast) w.SSMPDToast.error(say(e)); lock(); return false; });
  }

  /* ---------- the frame ---------- */
  /* a branch whose lab works outside has the samples and the outside tab; the inside tabs stay as long as an older order is open (lab_ways, from the server) */
  function way(t) { var x = S.base.lab_ways; return !x || (t[0] === 'outside' ? x.outside : ['results', 'reports', 'quality'].indexOf(t[0]) >= 0 ? x.inside : true); }
  function mine(t) { return way(t) && (!t[2] || S.base.parts[t[2]]) && (!t[4] || S.base.can[t[4]]); }
  function bar(a) { return a.tabs.filter(function (t) { return !t[5]; }); }
  function areas() { return AREAS.map(function (a) { return Object.assign({}, a, { tabs: a.tabs.filter(mine) }); }).filter(function (a) { return a.tabs.length; }); }
  function top(t) { return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-a="back" aria-label="رجوع">' + I.back + '</button><div class="tt"><h2>' + t + '</h2><small><b>' + esc(S.v ? S.v.branch.name : S.name) + '</b>' + (S.v ? ' · الآن ' + hm(now()) : '') + '</small></div>' + (S.base ? '<button type="button" class="calm-icon-btn" data-a="more" aria-label="المزيد">' + I.more + '</button>' : '') + '<button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + I.x + '</button></header>'; }
  function paint() {
    if (!root || !root.isConnected) return stop();
    var b = root.querySelector('[data-body]'), a = S.area && areas().find(function (x) { return x.key === S.area; });
    if (S.err || !S.v) { b.innerHTML = top(a ? a.name : 'المعمل والأشعة') + (S.err ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + I.bad + '</span><h3>لم تفتح <em>الشاشة</em></h3><p>' + esc(S.err) + '</p><div class="calm-acts">' + go('retry', 'المحاولة مرة أخرى') + '</div></section>' : '<p role="status">جاري التحميل…</p>'); return; }
    var line = S.v.setup_mode ? '<section class="calm-card ibd-setup" data-setup-mode>' + I.bad + '<div><b>وضع التجهيز.</b> استخدم مرضى تجريبيين فقط. العمل على مرضى حقيقيين لم يبدأ.</div></section>' : '';
    if (!a) { var l = areas(); b.innerHTML = top('المعمل والأشعة') + line + (l.length ? '<div class="areas">' + l.map(function (x) { return '<button type="button" data-a="area" data-id="' + x.key + '"><span class="calm-cir">' + I[x.icon] + '</span><b>' + x.name + '</b><small>' + (bar(x).length > 1 ? bar(x).map(function (t) { return t[1]; }).join(' · ') : x.text) + '</small></button>'; }).join('') + '</div>' : empty('لا يوجد جزء مفتوح', 'يفتح السوبر أدمن الأجزاء من «إعداد المعمل والأشعة».')); return; }
    b.innerHTML = top(a.name) + line + (bar(a).length > 1 ? '<nav class="tabs" aria-label="أقسام ' + a.name + '">' + bar(a).map(function (t) { return '<button type="button" data-a="tab" data-id="' + t[0] + '" aria-pressed="' + (S.tab === t[0]) + '">' + t[1] + '</button>'; }).join('') + '</nav>' : '') + part().paint(S.v);
  }
  function show(areaKey, tab) {
    var me = S, a = areas().find(function (x) { return x.key === areaKey; }); if (!a) return home();
    var t = a.tabs.find(function (x) { return x[0] === tab; }) || a.tabs[0]; S.area = a.key; S.v = null; S.err = null; S.tab = null; paint();
    return w.SSMPDLazy.script(t[3]).then(function () { if (S !== me || S.area !== a.key) return; S.tab = t[0]; if (part().start) part().start(S); return load(); }, function (e) { if (S === me) { S.err = e.message; paint(); } });
  }
  function home() { S.area = S.tab = null; S.v = null; S.err = null; paint(); return load(); }
  function begin(b) { S = { branch: b.id, name: b.name, o: S.o, list: S.list }; root.querySelector('[data-body]').innerHTML = ''; return home(); }
  function pick() { root.querySelector('[data-body]').innerHTML = '<header class="calm-top"><button type="button" class="calm-icon-btn" data-a="close" aria-label="رجوع">' + I.back + '</button><div class="tt"><h2>المعمل والأشعة</h2></div><button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + I.x + '</button></header><section class="calm-card"><div class="calm-lh"><h3>اختر الفرع</h3></div><div class="bd menu">' + S.list.map(function (b, i) { return '<button type="button" data-a="branch" data-id="' + i + '">' + esc(b.name) + '</button>'; }).join('') + '</div></section>'; }
  function stop() { clearInterval(timer); timer = 0; }
  function log() {
    var rows = null, er = '', N = { ordered: 'تسجيل طلب', request_aside: 'تنحية طلب طبيب', order_closed: 'إلغاء طلب', collected: 'سحب عينة', received: 'استلام عينة', sample_rejected: 'رفض عينة', part: 'فتح أو إغلاق جزء', staff_add: 'إضافة موظف', staff_remove: 'إزالة موظف', test: 'تعديل فحص', device: 'تعديل جهاز' };
    open(function () { return { t: 'سجل التعديلات', b: er ? '<p class="err">' + esc(er) + '</p>' : !rows ? '<p role="status">جاري التحميل…</p>' : rows.length ? rows.map(function (r) { var x = r.after || r.before || {}; return '<div class="old"><b>' + (K.LOG[r.action] || N[r.action] || r.action) + '</b><span>' + esc([x.name || x.patient || x.sample || '', r.reason].filter(Boolean).join(' · ')) + '</span><small>' + esc(r.by) + ' · ' + when(r.at) + '</small></div>'; }).join('') : '<p>لا توجد تعديلات بعد.</p>' }; });
    rpc('lab_rad_log', { p_branch: S.branch }).then(function (r) { rows = r; }, function (e) { er = say(e); }).then(function () { if (dlg.open && win) draw(); });
  }
  var ON = {
    x: close, retry: function () { return S.base ? load() : home(); }, close: function () { stop(); S.o.close(); },
    back: function () { if (!S.area) return ON.close(); if (part() && part().back && part().back()) return paint(); return home(); },
    area: function (id) { return show(id); }, tab: function (id) { return show(S.area, id); }, branch: function (i) { return begin(S.list[+i]); },
    more: function () { open(function () { return { t: 'المزيد', b: '<div class="menu">' + (S.area ? '<button type="button" data-a="refresh">تحديث الشاشة</button>' : '') + '<button type="button" data-a="log">سجل التعديلات</button>' + (S.area !== 'setup' && areas().some(function (a) { return a.key === 'setup'; }) ? '<button type="button" data-a="to-setup">إعداد المعمل والأشعة</button>' : '') + '</div>' }; }); },
    refresh: function () { close(); return load(); }, log: log, 'to-setup': function () { close(); return show('setup'); }
  };
  function click(e) {
    var b = e.target.closest('button'); if (!b || !root.contains(b) || b.disabled) return;
    var c = b.closest('[data-ch]');
    if (c) { var k = c.dataset.ch, v = b.dataset.v; if (c.hasAttribute('data-many')) { var l = F[k]; if (l.indexOf(v) >= 0) l.splice(l.indexOf(v), 1); else l.push(v); } else F[k] = F[k] === v && c.hasAttribute('data-free') ? '' : v; if (F.changed) F.changed(k); return dlg.contains(b) ? draw() : paint(); }
    var a = b.dataset.a, x = part(), f = x && x.on && x.on[a] || ON[a]; if (f) f(b.dataset.id, b);
  }
  function type(e) { var n = e.target.dataset && e.target.dataset.f; if (n) { F[n] = e.target.value; if (F.typed) F.typed(n, e.target); } }

  /* finding a patient of this branch: K.patientBox() in a window, F.patient holds the one picked */
  var findT = 0;
  function patientBox() { return '<div class="fl"><label for="lrd-p">المريض</label><input id="lrd-p" data-f="pq" autocomplete="off" value="' + esc(F.pq) + '"><small>اكتب الاسم أو رقم الملف</small><div data-hits>' + hits() + '</div></div>'; }
  function hits() { if (F.patient || !F.hits) return ''; if (typeof F.hits === 'string') return '<div class="hits"><p>' + esc(F.hits) + '</p></div>'; return '<div class="hits">' + (F.hits.length ? F.hits.map(function (p, i) { return '<button type="button" data-a="pick-patient" data-id="' + i + '"><span>' + esc(p.name) + '</span><small>' + esc(p.file_no) + '</small></button>'; }).join('') : '<p>غير موجود في أرشيف هذا الفرع. يُسجَّل أولًا من «أرشيف المرضى».</p>') + '</div>'; }
  function find() { F.patient = null; clearTimeout(findT); var q = F.pq.trim(), f = F, box = function () { var h = dlg.querySelector('[data-hits]'); if (h && f === F) h.innerHTML = hits(); }; if (q.length < 2) { F.hits = null; return box(); } F.hits = 'جاري البحث…'; box(); findT = setTimeout(function () { rpc('lab_rad_patients', { p_branch: S.branch, p_q: q }).then(function (r) { if (f.pq.trim() === q) f.hits = r; }, function (e) { f.hits = say(e); }).then(box); }, 250); }
  ON['pick-patient'] = function (i) { var p = F.hits[+i]; F.patient = p; F.pq = p.name + ' · ' + p.file_no; F.hits = null; /* another patient = his own age and sex, never the ones of the patient picked before */ if (p.age != null || F.from) { F.age_value = p.age != null ? String(p.age) : ''; F.age_unit = p.age != null ? 'year' : ''; } if (p.sex || F.from) F.sex = p.sex || ''; F.from = p.id; F.age_ok = ''; draw(); };

  /* printing: a plain page of its own with the branch's name; no logo or address is invented */
  function print(title, body, css) {
    var f = d.createElement('iframe'); f.setAttribute('aria-hidden', 'true'); f.style.cssText = 'position:fixed;width:0;height:0;border:0;inset:auto 0 0 auto'; f.dataset.labPrint = ''; d.body.appendChild(f);
    var x = f.contentDocument; x.open(); x.write('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>' + esc(title) + '</title><style>body{font-family:"BigVesta Arabic",Tahoma,sans-serif;color:#16212E;font-size:13px;line-height:1.6;margin:0}h1{font-size:18px;margin:0}h2{font-size:15px;margin:14px 0 4px}table{width:100%;border-collapse:collapse}th,td{border-bottom:1px solid #C9D0D8;padding:6px 4px;text-align:start;vertical-align:top}p{margin:4px 0;white-space:pre-line}.hd{display:flex;justify-content:space-between;border-bottom:2px solid #16212E;padding-bottom:6px;margin-bottom:10px}.mut{color:#4A5261}.b{font-weight:700}' + (css || '@page{size:A4;margin:16mm}') + '</style></head><body>' + body + '</body></html>'); x.close();
    var out = function () { try { f.contentWindow.focus(); f.contentWindow.print(); } catch (e) { } setTimeout(function () { f.remove(); }, 60000); }; setTimeout(out, 150);
  }

  function render(host, o) {
    stop(); host.innerHTML = '<div class="calm calm-one ibd lrd"><div data-body style="display:grid;gap:14px;grid-template-columns:minmax(0,1fr)"></div><dialog class="calm-dlg" aria-labelledby="lrd-t"></dialog></div>'; root = host.firstChild; dlg = root.querySelector('dialog');
    root.addEventListener('click', click); root.addEventListener('input', function (e) { type(e); if (e.target.dataset.f === 'pq') find(); }); root.addEventListener('change', type); dlg.addEventListener('cancel', function (e) { e.preventDefault(); var x = part(); (x && x.on && x.on.x || close)(); });
    S = { o: o, list: o.branches }; timer = setInterval(function () { if (!root.isConnected) return stop(); if (S.v && S.area && !d.hidden && !dlg.open && !(part() && part().busy && part().busy())) load(true); }, 60000);
    return o.branches.length === 1 ? begin(o.branches[0]) : pick();
  }
  var K = { I: I, KIND: KIND, UNIT: UNIT, SOURCE: SOURCE, PRIORITY: PRIORITY, PAYER: PAYER, AGE: AGE, SEX: SEX, LOG: {}, F: F, esc: esc, rpc: function (n, a) { return rpc(n, Object.assign({ p_branch: S.branch }, a)); }, say: say, now: now, hm: hm, day: day, date: date, when: when, field: field, word: word, kv: kv, btn: btn, go: go, hero: hero, note: note, row: row, list: list, empty: empty, choice: choice, auto: auto, input: input, drop: drop, area: area, age: age,
    open: open, draw: draw, error: error, close: close, act: act, load: load, paint: function () { paint(); }, print: print, patientBox: patientBox, show: show, view: function () { return S.v; }, can: function (a) { return !!(S.v && S.v.can[a]); }, on: function (p) { return !!(S.v && S.v.parts[p]); },
    why: function (t, ls) { open(function () { return { t: t, b: ls.map(function (l) { return '<p>' + l + '</p>'; }).join('') }; }); } };
  w.SSMPDLabRad = { render: render, part: function (k, x) { P[k] = x; return x; }, K: K };
})(window, document);
