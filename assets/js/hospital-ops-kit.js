/* The common frame of the hospital's working screens (owner 2026-12-29): header, tabs, lists, windows, pictures, the server's clock. No rule and no right is here:
   every screen reads hospital_<service> and writes hospital_<service>_act, which answers with the new board. Nothing here knows a branch: name and colour come with the board.
   SSMPDHospKit.screen(host, { branch, name, close, back }, def) → def: { service, title, tabs: [[key, label]], view: { key: fn(K) → html }, go: { action: fn(K, id, value) }, more: [[action, label, right]] }
   def.live(K, field, F) → true when a typed field changes the window's fields (the number of bags).
   A window: K.win(name, fn) — fn(K, F) returns { t, b, ok, a, p, no, off }. A choice draws it again from F, so nothing typed is lost. */
(function (w, d) {
  'use strict';
  if (w.SSMPDHospKit) return;
  function svg(p, c) { return '<svg viewBox="0 0 24 24" aria-hidden="true"' + (c ? ' style="color:' + c + '"' : '') + '>' + p + '</svg>'; }
  var P = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', more: '<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>', ok: '<path d="M5 12.5l4.500 4.500L19 7.500"/>', clock: '<circle cx="12" cy="12" r="8.500"/><path d="M12 7.500V12l3 2"/>', warn: '<circle cx="12" cy="12" r="8.500"/><path d="M12 7.500v5M12 16h.01"/>',
    cam: '<rect x="3" y="7" width="18" height="13" rx="3"/><circle cx="12" cy="13.500" r="3.500"/><path d="M8.500 7l1.500-3h4l1.500 3"/>', doc: '<path d="M7 3h7l4 4v14H7zM14 3v4h4M10 12h5M10 16h5"/>', bag: '<path d="M9 4h6l-1 4c4 2 5 5 5 8 0 3-2 4-7 4s-7-1-7-4c0-3 1-6 5-8z"/>', box: '<path d="M5 9h14v11H5zM8 9V5h8v4M10 5h4"/>', drop: '<path d="M12 4c4 5 6 7.500 6 10.500A6 6 0 016 14.500C6 11.500 8 9 12 4z"/>',
    flask: '<path d="M10 3h4M11 3v6l-5 9c-.6 1.500 0 3 2 3h8c2 0 2.600-1.500 2-3l-5-9V3"/>', shield: '<path d="M12 3l7 3v6c0 5-3 7.500-7 9-4-1.500-7-4-7-9V6z"/>', spark: '<path d="M12 4v5M12 15v5M4 12h5M15 12h5"/><circle cx="12" cy="12" r="1.500"/>', wash: '<rect x="4" y="3" width="16" height="18" rx="3"/><circle cx="12" cy="13" r="4.500"/><path d="M8 6.500h.01"/>', meal: '<path d="M4 16h16M6 16a6 6 0 0112 0M12 10V8M3 19h18"/>', leaf: '<path d="M5 19c0-9 5-14 14-14 0 9-5 14-14 14zM5 19l7-7"/>' };
    function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) {
    var c = client();
    return c && c.rpc ? Promise.resolve(c.rpc(n, a)).then(function (r) {
      if (r.error) { var e = new Error(r.error.message || ''); e.missing = r.error.code === 'PGRST202' || /could not find the function/i.test(e.message); e.known = /[\u0600-\u06ff]/.test(e.message); throw e; } return r.data;
    }) : Promise.reject(new Error(''));
  }
  function say(e) { if (!e.known && w.console) w.console.warn('hospital:', e.message); return e.known ? e.message : 'انقطع الاتصال أو الخادم لا يستجيب. ما كتبته ما زال موجودًا.'; }
  /* ---------- numbers and time (Cairo) ---------- */
  function ms(v) { return new Date(v).getTime(); }
  function parts(t) { var o = {}; new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(t)).forEach(function (p) { o[p.type] = p.value; }); return o; }
  function day(t) { var p = parts(t); return p.year + '-' + p.month + '-' + p.day; }
  function hm(t) { var p = parts(t); return p.hour + ':' + p.minute; }
  function date(t) { return new Date(t).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long' }); }
  function num(n, one, two, few, many) { return n === 1 ? one : n === 2 ? two : n + ' ' + (n % 100 >= 3 && n % 100 <= 10 ? few : many); }
  function span(m) { m = Math.max(0, Math.round(m)); var h = Math.floor(m / 60), r = m % 60, D = Math.floor(h / 24); if (D > 3) return num(D, 'يوم', 'يومين', 'أيام', 'يومًا'); var a = h ? num(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : '', b = r ? num(r, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') : ''; return h >= 3 ? a : a && b ? a + ' و' + b : a || b || 'أقل من دقيقة'; }
  function n(v) { return v == null || v === '' ? '—' : String(+(+v).toFixed(3)); }
  function money(v) { if (v == null) return 'بدون سعر'; var M = w.SSMPDMoney; return (M && M.format ? M.format(v) : n(v)).replace(/\s*(ج\.م\.?|جنيه)\s*$/, '') + ' ج.م'; }
  function val(v) { v = String(v == null ? '' : v).trim().replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).replace(/[٫,]/g, '.'); return /^\d+(\.\d+)?$/.test(v) ? +v : NaN; }

  /* a picture is made smaller on the device: at most 1600 px, JPEG, under the server's limit */
  function picture(file) {
    return new Promise(function (ok, no) {
      if (!/^image\/(jpeg|png|webp)$/.test(file.type)) return no(new Error('type')); var url = w.URL.createObjectURL(file), im = new w.Image();
      im.onerror = function () { w.URL.revokeObjectURL(url); no(new Error('read')); };
      im.onload = function () { w.URL.revokeObjectURL(url); var side = 1600, out;
        for (var i = 0; i < 4; i++, side = Math.round(side * 0.7)) { var r = Math.min(1, side / Math.max(im.width, im.height)), c = d.createElement('canvas'); c.width = Math.max(1, Math.round(im.width * r)); c.height = Math.max(1, Math.round(im.height * r)); var g = c.getContext('2d'); g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); g.drawImage(im, 0, 0, c.width, c.height); out = c.toDataURL('image/jpeg', 0.82).split(',')[1]; if (out.length < 1900000) break; }
        ok({ mime: 'image/jpeg', b64: out, name: file.name }); }; im.src = url;
    });
  }

  /* ---------- pieces ---------- */
  function ico(k, c) { return svg(P[k], c); }
  function cir(k, c) { return '<span class="calm-cir">' + ico(k, c) + '</span>'; }
  function u(t) { return '<span class="calm-u">' + t + '</span>'; }
  function word(t, c) { return '<span class="calm-word ' + (c || '') + '">' + esc(t) + '</span>'; }
  function btn(a, t, c, id) { return '<button type="button" class="calm-btn ' + (c || 'quiet') + '" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + esc(t) + '</button>'; }
  function go(a, t, id) { return '<button type="button" class="calm-go" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + esc(t) + '</button>'; }
  function kv(a) { return '<div class="kv">' + a.filter(Boolean).map(function (x) { return '<div' + (x[2] === 1 || x[3] ? ' class="w"' : '') + '><small>' + esc(x[0]) + '</small><b>' + (x[2] === 'html' ? x[1] : esc(x[1])) + '</b></div>'; }).join('') + '</div>'; }
  function hero(o) { return '<section class="calm-card calm-hero"><div class="hd">' + esc(o.l) + (o.how ? btn(o.how, 'شرح') : '') + '</div><span class="big">' + esc(o.n) + (o.u ? ' ' + u(esc(o.u)) : '') + '</span><p>' + (o.p || '') + '</p>' + (o.parts ? '<div class="parts">' + o.parts.map(function (x) { return '<div><b>' + esc(x[0]) + '</b>' + word(x[1], x[2]) + '</div>'; }).join('') + '</div>' : '') + '</section>'; }
  function note(k, ic, h, em, p, g) { return '<section class="calm-note ' + k + '">' + cir(ic) + '<h3>' + esc(h) + ' <em>' + esc(em) + '</em></h3><p>' + esc(p) + '</p>' + (g ? '<div class="calm-acts">' + g + '</div>' : '') + '</section>'; }
  /* r: { i icon html, t title, p second line, w [word, colour], k [[label, value, 1 = wide | 'html']], g go html, q quiet html } */
  function row(r) { return '<div class="rw' + (r.i ? ' ic' : '') + '">' + (r.i || '') + '<div><h4>' + esc(r.t) + '</h4>' + (r.p ? '<p>' + esc(r.p) + '</p>' : '') + '</div><div class="st">' + (r.w ? word(r.w[0], r.w[1]) : '') + '</div>' + (r.k ? kv(r.k) : '') + (r.g || r.q ? '<div class="ac">' + (r.g || '<span></span>') + (r.q || '') + '</div>' : '') + '</div>'; }
  function list(h, count, rows, x, empty) { return '<section class="calm-card' + (rows.some(function (r) { return r.g || r.q; }) ? ' has' : '') + '"><div class="calm-lh"><h3>' + esc(h) + ' ' + (count === '' ? '' : u(esc(count))) + '</h3>' + (x || '') + '</div>' + (rows.length ? rows.map(row).join('') : '<div class="calm-empty">' + esc(empty || 'لا توجد سجلات بعد.') + '</div>') + '</section>'; }
  function card(h, b, x) { return '<section class="calm-card"><div class="calm-lh"><h3>' + esc(h) + '</h3>' + (x || '') + '</div><div class="bd">' + b + '</div></section>'; }
  function foot(a, t, p) { return '<div class="foot"><p>' + esc(p || '') + '</p>' + btn(a, t, 'primary') + '</div>'; }
  function two(a, b) { return a && b ? '<div class="g two">' + a + b + '</div>' : (a || '') + (b || ''); }

  function screen(host, o, def) {
    if (w.SSMPDLazy) w.SSMPDLazy.css('assets/css/hospital-ops-kit.css?v=h-bca762d73704').catch(function () {});
    var S = { branch: o.branch, name: o.name, view: o.view || def.tabs && def.tabs[0][0] || 'main', b: null, busy: false, err: '', all: {}, q: {} }, F = {}, W = null, root, dlg, timer = 0, dirty = false;
    host.innerHTML = '<div class="calm calm-one hso" dir="rtl" data-hospital="' + esc(def.service) + '"><div data-body class="g"></div><dialog class="calm-dlg" aria-labelledby="hso-t"></dialog></div>';
    root = host.firstChild; dlg = root.querySelector('dialog');
    var K = { S: S, esc: esc, word: word, btn: btn, go: go, kv: kv, hero: hero, note: note, row: row, list: list, card: card, foot: foot, two: two, cir: cir, u: u, ico: ico, num: num, span: span, n: n, money: money, val: val, day: day, hm: hm, date: date, ms: ms, rpc: rpc, say: say,
      root: root, dlg: dlg, now: function () { return S.t0 + (Date.now() - S.got); }, when: function (v) { if (!v) return '—'; var t = ms(v); return day(t) === day(K.now()) ? hm(t) : date(t) + ' ' + hm(t); }, can: function (a) { return !!(S.b && S.b.can && S.b.can[a]); }, F: function () { return F; } };
    /* ---------- fields of a window: all read and write F ---------- */
    function un(t) { return t ? '<small>' + esc(t) + '</small>' : ''; }
    K.input = function (l, name, x) { x = x || {}; return '<label class="fl ' + (x.h ? 'h' : '') + '">' + esc(l) + '<span class="un"><input data-f="' + name + '" value="' + esc(F[name] == null ? '' : F[name]) + '" autocomplete="off" ' + (x.num ? 'inputmode="decimal" dir="ltr" style="text-align:right" ' : '') + (x.x || 'maxlength="120"') + (x.list ? ' list="hso-' + name + '"' : '') + '>' + un(x.u) + '</span>' + (x.list ? '<datalist id="hso-' + name + '">' + x.list.map(function (v) { return '<option value="' + esc(v) + '">'; }).join('') + '</datalist>' : '') + '</label>'; };
    K.auto = function (l, v, h, name) { return '<div class="fl ' + (h ? 'h' : '') + '">' + esc(l) + '<div class="auto"><span' + (name ? ' data-out="' + name + '"' : '') + '>' + esc(v) + '</span><small>تلقائي</small></div></div>'; };
    K.drop = function (l, name, opts, h) { return '<label class="fl ' + (h ? 'h' : '') + '">' + esc(l) + '<select data-f="' + name + '"' + (opts.length ? '' : ' disabled') + '><option value="">' + (opts.length ? 'اختر' : 'لا توجد اختيارات') + '</option>' + opts.map(function (v) { return '<option value="' + esc(v[0]) + '"' + (String(v[0]) === String(F[name]) ? ' selected' : '') + '>' + esc(v[1]) + '</option>'; }).join('') + '</select></label>'; };
    K.area = function (l, name) { return '<label class="fl">' + esc(l) + '<textarea data-f="' + name + '" maxlength="500">' + esc(F[name]) + '</textarea></label>'; };
    K.choice = function (l, name, opts, cls) { return '<fieldset class="fl"><legend>' + esc(l) + '</legend><div class="ch" data-ch="' + name + '">' + opts.map(function (v) { return '<button type="button" class="' + ((cls || {})[v[0]] || '') + '" data-v="' + esc(v[0]) + '" aria-pressed="' + (String(v[0]) === String(F[name])) + '">' + esc(v[1]) + '</button>'; }).join('') + '</div></fieldset>'; };
    K.count = function (h, name, p) { return '<div class="ck"><div><h4>' + esc(h) + '</h4>' + (p ? '<p>' + esc(p) + '</p>' : '') + '</div><div class="cnt"><button type="button" data-n="-1" data-name="' + name + '" aria-label="أقل: ' + esc(h) + '">−</button><b data-cnt="' + name + '">' + (F[name] || 0) + '</b><button type="button" data-n="1" data-name="' + name + '" aria-label="أكثر: ' + esc(h) + '">+</button></div></div>'; };
    K.file = function (l, name, ph) { var x = F[name]; return '<div class="fl">' + esc(l) + '<label class="hso-pic' + (x ? ' has' : '') + '">' + ico('cam') + '<span>' + esc(x ? x.name : ph || 'التقاط صورة أو إرفاقها') + '</span><input type="file" data-fdp-skip accept="image/jpeg,image/png,image/webp" data-file="' + name + '" aria-label="' + esc(l) + '"></label></div>'; };
    K.form = function () { return '<div class="f">' + [].slice.call(arguments).join('') + '</div>'; };
    /* a kept picture: asked from the server when it is opened */
    K.see = function (id, t) { return id ? '<button type="button" data-a="see" data-id="' + esc(id) + '">' + esc(t || 'مرفقة') + '</button>' : esc('لم تُرفق'); };

    function top() {
      return '<header class="calm-top"><button type="button" class="calm-icon-btn" data-a="back" aria-label="رجوع">' + ico('back') + '</button><div class="tt"><h2>' + esc(S.title || def.title) + '</h2><small><b>' + esc(S.b ? S.b.branch.name : S.name) + '</b>' + (S.b ? ' · ' + esc(date(K.now()) + ' ' + hm(K.now())) : '') + '</small></div>' +
        (S.b && menu().length ? '<button type="button" class="calm-icon-btn" data-a="more" aria-label="المزيد">' + ico('more') + '</button>' : '') + '<button type="button" class="calm-icon-btn" data-a="close" aria-label="إغلاق">' + ico('x') + '</button></header>';
    }
    /* «+30%» keeps its sign on the left inside Arabic text */
    function pct(h) { return h.replace(/>([^<]*[+]\d[^<]*)(?=<)/g, function (z, t) { return '>' + t.replace(/[+]\d[\d.]*%/g, '<bdi dir="ltr">$&</bdi>'); }); }
    function menu() { return (def.more || []).filter(function (m) { return !m[2] || K.can(m[2]); }); }
    function paint() {
      if (!root.isConnected) return stop(); var body = root.querySelector('[data-body]');
      if (!S.b) { body.innerHTML = top() + (S.err ? '<section class="calm-note no" role="alert">' + cir('warn') + '<h3>لم تفتح <em>' + esc(def.title) + '</em></h3><p>' + esc(S.err) + '</p><div class="calm-acts">' + go('retry', 'المحاولة مرة أخرى') + '</div></section>' : '<p role="status">جاري التحميل…</p>'); return; }
      var sub = def.sub && def.sub[S.view];
      body.innerHTML = top() + (S.b.setup_mode ? '<section class="calm-card hso-setup" data-setup-mode>' + ico('warn') + '<div><b>وضع التجهيز.</b> استخدم بيانات تجريبية فقط.</div></section>' : '') +
        (def.tabs && !sub ? '<nav class="tabs" aria-label="أقسام الشاشة">' + def.tabs.map(function (x) { return '<button type="button" data-a="tab" data-id="' + x[0] + '" aria-pressed="' + (S.view === x[0]) + '">' + esc(x[1]) + '</button>'; }).join('') + '</nav>' : '') + pct(def.view[S.view](K));
    }
    K.paint = paint;
    function take(b) { S.b = b; S.t0 = ms(b.now); S.got = Date.now(); S.err = ''; var c = b.branch.color; if (/^#[0-9a-f]{6}$/i.test(c || '')) { root.style.setProperty('--calm-blue', c); root.style.setProperty('--calm-blue-hover', 'color-mix(in srgb,' + c + ' 82%,#000)'); } }
    K.query = function () { return def.query ? def.query(K) : {}; };
    K.load = function (quiet) {
      return rpc('hospital_' + def.service, { p_branch: S.branch, p: K.query() }).then(function (b) { if (!root.isConnected) return; take(b); if (quiet && dlg.open) dirty = true; else paint(); }, function (e) { if (!root.isConnected || quiet && S.b) return; if (S.b) return say2(say(e)); S.err = e.missing ? 'هذه الشاشة غير متاحة على الخادم بعد.' : say(e); paint(); });
    };
    function say2(t) { if (w.SSMPDToast) w.SSMPDToast.error(t); }
    /* ---------- a window ---------- */
    function draw() {
      var x = W(K, F), y = dlg.open ? dlg.scrollTop : 0;
      dlg.innerHTML = '<div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-a="x" aria-label="رجوع">' + ico('back') + '</button><h3 id="hso-t">' + esc(x.t) + '</h3><button type="button" class="calm-icon-btn" data-a="x" aria-label="إغلاق">' + ico('x') + '</button></div><div class="calm-dlg-b">' + x.b + (x.p ? '<p data-foot>' + esc(x.p) + '</p>' : '') + '<p class="err" data-err role="alert" hidden></p></div><div class="calm-dlg-f">' + (x.ok ? '<button type="button" class="calm-btn primary" data-a="' + x.a + '"' + (x.off ? ' disabled data-off' : '') + '>' + esc(x.ok) + '</button>' : '') + btn(x.na || 'x', x.no || (x.ok ? 'إلغاء' : 'رجوع'), 'outline') + '</div>';
      if (!dlg.open) { dlg.showModal(); var h = dlg.querySelector('h3'); h.tabIndex = -1; h.style.outline = 'none'; h.focus(); } dlg.scrollTop = y;
    }
    K.draw = draw;
    K.win = function (f, fn) { F = f || {}; W = fn; if (dlg.open) dlg.scrollTop = 0; draw(); };
    K.info = function (t, ps) { K.win({}, function () { return { t: t, b: ps.map(function (p) { return '<p>' + p + '</p>'; }).join('') }; }); };
    K.fail = function (t) { var e = dlg.querySelector('[data-err]'); if (dlg.open && e) { e.textContent = t; e.hidden = false; e.scrollIntoView({ block: 'nearest' }); } else say2(t); return false; };
    function lock() { root.querySelectorAll('.calm-btn.primary,.calm-go').forEach(function (b) { b.disabled = S.busy || b.hasAttribute('data-off'); }); }
    K.act = function (a, p, done, then) {
      if (S.busy) return; S.busy = true; lock();
      return rpc('hospital_' + def.service + '_act', { p_branch: S.branch, p_action: a, p: Object.assign({}, K.query(), p) }).then(function (b) { S.busy = false; if (!root.isConnected) return; take(b); if (dlg.open) dlg.close(); paint(); if (w.SSMPDToast && done) w.SSMPDToast.success(done); if (then) then(b); }, function (e) { S.busy = false; if (!root.isConnected) return; K.fail(say(e)); lock(); });
    };
    K.leave = function () { stop(); (o.back || o.close)(); };
    K.show = function (v) { S.view = v; paint(); w.scrollTo(0, 0); };
    var GO = {
      back: function () { K.leave(); }, close: function () { o.close(); }, x: function () { dlg.close(); }, retry: function () { S.err = ''; paint(); K.load(); }, tab: function (id) { S.view = id; paint(); },
      more: function () { K.win({}, function () { return { t: 'المزيد', b: '<div class="menu">' + menu().map(function (m) { return '<button type="button" data-a="' + m[0] + '">' + esc(m[1]) + '</button>'; }).join('') + '</div>' }; }); },
      all: function (id) { S.all[id] = !S.all[id]; paint(); },
      see: function (id) { rpc('hospital_file', { p_branch: S.branch, p_file: id, p_reason: null }).then(function (f) { K.win({}, function () { return { t: 'الصورة المرفقة', b: '<img alt="الصورة المرفقة" src="data:' + (/^image\/(jpeg|png|webp)$/.test(f.mime) ? f.mime : 'image/jpeg') + ';base64,' + f.b64.replace(/[^A-Za-z0-9+/=]/g, '') + '">' }; }); }, function (e) { K.fail(say(e)); }); }
    };
    K.more = function (key, l, n0) { n0 = n0 || 6; return { rows: S.all[key] ? l : l.slice(0, n0), x: l.length > n0 ? btn('all', S.all[key] ? 'عرض أقل' : 'عرض الكل', 'quiet', key) : '' }; };
    function outs() { var x = W && dlg.open ? W(K, F) : null; if (x && x.out) dlg.querySelectorAll('[data-out]').forEach(function (e) { e.innerHTML = x.out[e.dataset.out]; }); }
    function clear() { var e = dlg.querySelector('[data-err]'); if (e) e.hidden = true; }
    root.addEventListener('click', function (e) {
      var c = e.target.closest('[data-ch] button'), m = e.target.closest('[data-n]'), a;
      if (c) { var name = c.parentNode.dataset.ch, v = c.dataset.v; if (dlg.contains(c)) { F[name] = v; draw(); var f = dlg.querySelector('[data-ch="' + name + '"] [data-v="' + v + '"]'); if (f) f.focus({ preventScroll: true }); } else if (def.pick) def.pick(K, name, v); return; }
      if (m) { var k = m.dataset.name; F[k] = Math.max(0, (F[k] || 0) + +m.dataset.n); dlg.querySelector('[data-cnt="' + k + '"]').textContent = F[k]; clear(); return; }
      a = e.target.closest('[data-a]'); if (!a || a.disabled || S.busy) return; var g = def.go[a.dataset.a] || GO[a.dataset.a]; if (g) g(def.go[a.dataset.a] ? K : a.dataset.id, a.dataset.id, F);
    });
    root.addEventListener('input', function (e) { var t = e.target, k = t.dataset.f; if (!k) return; if (dlg.contains(t)) { F[k] = t.value; clear(); if (def.live && def.live(K, k, F)) { var at = t.selectionStart; draw(); var g = dlg.querySelector('[data-f="' + k + '"]'); g.focus({ preventScroll: true }); try { g.setSelectionRange(at, at); } catch (x) {} } else if (t.tagName !== 'SELECT') outs(); } else if (def.type) def.type(K, k, t.value); });
    root.addEventListener('change', function (e) {
      var t = e.target, k = t.dataset.file; if (t.tagName === 'SELECT' && dlg.contains(t)) { draw(); var s = dlg.querySelector('[data-f="' + t.dataset.f + '"]'); if (s) s.focus({ preventScroll: true }); return; } if (t.dataset.f && t.tagName === 'SELECT' && def.change) return def.change(K, t.dataset.f, t.value);
      if (!k || !t.files || !t.files[0]) return; var file = t.files[0], mine = F; clear();
      picture(file).then(function (p) { if (mine !== F) return; F[k] = p; draw(); }, function () { if (mine === F) K.fail('الصورة غير مقبولة. اختر صورة JPG أو PNG.'); });
    });
    dlg.addEventListener('cancel', function (e) { if (S.busy) e.preventDefault(); }); dlg.addEventListener('close', function () { if (dlg.open) return; W = null; F = {}; if (dirty) { dirty = false; paint(); } });
    function stop() { clearInterval(timer); timer = 0; }
    timer = setInterval(function () { if (!root.isConnected) return stop(); if (d.hidden || dlg.open || S.busy || !S.b || S.edit) return; K.load(true); }, 60000);
    paint(); K.load(); return K;
  }
  w.SSMPDHospOps = w.SSMPDHospOps || {};
  w.SSMPDHospKit = { screen: screen, rpc: rpc, say: say, esc: esc, pieces: { cir: cir, word: word, go: go, btn: btn, n: n, money: money, span: span, ico: ico } };
})(window, document);
