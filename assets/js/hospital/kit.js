/* The pieces and the engine of the hospital support screens (owner 2026-12-29): security, housekeeping, laundry, mortuary and the ones that follow.
   Loaded by shell.js when the tab «الخدمات المساندة» opens. The look is docs/SWNW-CALM-STYLE.md; the styles are inpatient-beds.css (.ibd) + hospital-support.css (.hsp).
   A service is one file: SSMPDHospital.service('code', function (K) { return {
     rpc: 'hospital_x',            the board: hospital_x(p_branch, p_day); a write: hospital_x_act(p_branch, p_action, p) → the new board
     args: function () → more arguments of the board call (with noDay: true), e.g. the open record,
     home: 'view', view: function (b) → html,   b = the board; K.S.view = the open tab or page
     how: function (view) → html,  acts: { name: function (id) }, neutral: true = no colours (mortuary)
     forms: { name: { open: function (id) → the first values, html: function (F) → K.dlg(…), save: function (F) → 'what is missing' or [action, payload, 'message'], again: ['choice that redraws'] } } }; });
   data-a on a button: «v:x» opens view x · «f:x» opens form x · «save» saves the open form · anything else = acts[x]. Every rule is on the server. */
(function (w, d) {
  'use strict';
  var DEFS = {}, S = null, root = null, dlg = null, F = null, timer = 0, pad = null;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var I = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', more: '<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>', clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>', ok: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
    man: '<circle cx="12" cy="8" r="3.5"/><path d="M5 20c0-4 3-6 7-6s7 2 7 6"/>', warn: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', bed: '<path d="M3 18V7M3 15h18v3M21 15v-2a3 3 0 00-3-3h-7v5"/><circle cx="7" cy="11.5" r="1.8"/>', box: '<path d="M5 9h14v11H5zM8 9V5h8v4M10 5h4"/>',
    cal: '<rect x="4" y="5" width="16" height="15" rx="3"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/>', cam: '<rect x="3" y="7" width="18" height="13" rx="3"/><circle cx="12" cy="13.5" r="3.5"/><path d="M8.5 7l1.5-3h4l1.5 3"/>', shield: '<path d="M12 3l7 3v6c0 5-3 7.5-7 9-4-1.5-7-4-7-9V6z"/>',
    spark: '<path d="M12 4v5M12 15v5M4 12h5M15 12h5"/><circle cx="12" cy="12" r="1.5"/>', wash: '<rect x="4" y="3" width="16" height="18" rx="3"/><circle cx="12" cy="13" r="4.5"/><path d="M8 6.5h.01"/>', drop: '<path d="M12 4c4 5 6 7.5 6 10.5A6 6 0 016 14.5C6 11.5 8 9 12 4z"/>', doc: '<path d="M7 3h7l4 4v14H7zM14 3v4h4M10 12h5M10 16h5"/>',
    meal: '<path d="M4 16h16M6 16a6 6 0 0112 0M12 10V8M3 19h18"/>', leaf: '<path d="M5 19c0-9 5-14 14-14 0 9-5 14-14 14zM5 19l7-7"/>', bag: '<path d="M9 4h6l-1 4c4 2 5 5 5 8 0 3-2 4-7 4s-7-1-7-4c0-3 1-6 5-8z"/>', set: '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>', dn: '<path d="M6 9l6 6 6-6"/>' };
  Object.keys(I).forEach(function (k) { I[k] = svg(I[k]); });
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    return c && c.rpc ? Promise.resolve(c.rpc(n, a)).then(function (r) { if (r.error) { var e = new Error(r.error.message || ''); e.known = /[\u0600-\u06ff]/.test(e.message); throw e; } return r.data; }) : Promise.reject(new Error(''));
  }
  function say(e) { if (!e.known && w.console) w.console.warn('hospital:', e.message); return e.known ? e.message : 'انقطع الاتصال أو الخادم لا يستجيب. ما كتبته ما زال موجودًا.'; }

  /* ---------- time: the server's clock, Cairo ---------- */
  function now() { return S.t0 + (Date.now() - S.got); }
  function ms(v) { return new Date(v).getTime(); }
  function parts(t) { var o = {}; new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(t)).forEach(function (p) { o[p.type] = p.value; }); return o; }
  function day(t) { var p = parts(t); return p.year + '-' + p.month + '-' + p.day; }
  function hm(v) { var p = parts(v); return p.hour + ':' + p.minute; }
  function date(v) { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long' }); }
  function when(v) { return v ? day(v) === S.b.day ? hm(v) : date(v) + ' ' + hm(v) : '—'; }
  function field(v) { return day(v) + 'T' + hm(v); }
  function num(n, one, two, few, many) { return n === 1 ? one : n === 2 ? two : n + ' ' + (n % 100 >= 3 && n % 100 <= 10 ? few : many); }
  function span(m) { m = Math.max(0, Math.round(m)); var h = Math.floor(m / 60), r = m % 60, D = Math.floor(h / 24); if (D) return num(D, 'يوم', 'يومين', 'أيام', 'يومًا'); var a = h ? num(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : '', b = r ? num(r, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') : ''; return a && b ? a + ' و' + b : a || b || 'أقل من دقيقة'; }

  /* ---------- pieces ---------- */
  function past() { return !!(S.b && S.b.day !== S.b.today); }
  function word(t, c) { return '<span class="calm-word ' + (c || '') + '">' + t + '</span>'; }
  function off(a) { return /^f:/.test(a) && !/^f:(see|id)/.test(a) && past(); }                    /* a past day is read only */
  function btn(a, t, c, id) { return off(a) ? '' : '<button type="button" class="calm-btn ' + c + '" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function go(a, t, id) { return off(a) ? '' : '<button type="button" class="calm-go" data-a="' + a + '"' + (id != null ? ' data-id="' + esc(id) + '"' : '') + '>' + t + '</button>'; }
  function icon(a, i, l) { return '<button type="button" class="calm-icon-btn" data-a="' + a + '" aria-label="' + l + '">' + I[i] + '</button>'; }
  function u(t) { return '<span class="calm-u">' + t + '</span>'; }
  /* [label, value, wide] — a value is text; { h: html } is ready html */
  function kv(a) { return '<div class="kv">' + a.filter(Boolean).map(function (x) { return '<div' + (x[2] ? ' class="w"' : '') + '><small>' + x[0] + '</small><b>' + (x[1] && x[1].h != null ? x[1].h : esc(x[1] == null || x[1] === '' ? '—' : x[1])) + '</b></div>'; }).join('') + '</div>'; }
  /* p = '' → no line. l = the number's line, n, unit, small line, parts [[n, word, colour]] */
  function hero(l, n, un, p, ps) { return '<section class="calm-card calm-hero"><div class="hd">' + l + btn('how', 'شرح', 'quiet') + '</div><span class="big">' + n + (un ? ' ' + u(un) : '') + '</span><p>' + (p || '') + '</p>' + (ps ? '<div class="parts">' + ps.map(function (x) { return '<div><b>' + x[0] + '</b>' + word(x[1], x[2]) + '</div>'; }).join('') + '</div>' : '') + '</section>'; }
  function note(k, i, h, em, p, g) { return '<section class="calm-note ' + k + '"><span class="calm-cir">' + I[i] + '</span><h3>' + h + ' <em>' + em + '</em></h3><p>' + p + '</p>' + (g ? '<div class="calm-acts">' + g + '</div>' : '') + '</section>'; }
  /* r = { t, p, w: [word, colour], k: kv, g: html on the right, q: html on the left } */
  function row(r) { return '<div class="rw"><div><h4>' + esc(r.t) + '</h4>' + (r.p ? '<p>' + esc(r.p) + '</p>' : '') + '</div><div class="st">' + (r.w ? word(r.w[0], r.w[1]) : '') + '</div>' + (r.k ? kv(r.k) : '') + (r.g || r.q ? '<div class="ac">' + (r.g || '<span></span>') + (r.q || '') + '</div>' : '') + '</div>'; }
  function list(key, title, rows, none, x) {
    var all = S.all[key] || rows.length <= 8, l = all ? rows : rows.slice(0, 8);
    return '<section class="calm-card' + (rows.some(function (r) { return r.g || r.q; }) ? ' has' : '') + '" data-list="' + key + '"><div class="calm-lh"><h3>' + title + ' ' + u(rows.length) + '</h3>' + (x || '') + (all ? '' : btn('all', 'عرض الكل', 'quiet', key)) + '</div>' + (rows.length ? l.map(row).join('') : '<div class="calm-empty">' + (none || 'لا يوجد شيء اليوم.') + '</div>') + '</section>';
  }
  function card(h, b, x) { return '<section class="calm-card"><div class="calm-lh"><h3>' + h + '</h3>' + (x || '') + '</div><div class="bd">' + b + '</div></section>'; }
  function empty(t, p) { return '<section class="calm-card calm-empty"><span class="calm-cir">' + I.ok + '</span><b>' + t + '</b>' + p + '</section>'; }
  function foot(a, t, p, o) { return past() && /^f:|^save/.test(a) ? '' : '<div class="foot"><p>' + (p || '') + '</p>' + (t ? '<button type="button" class="calm-btn primary" data-a="' + a + '"' + (o && o.off ? ' disabled data-off' : '') + '>' + t + '</button>' : '') + '</div>'; }
  function two(a, b) { return a && b ? '<div class="g two">' + a + b + '</div>' : a || b; }
  function task(a, i, n, p, wd) { return '<button type="button" class="task" data-a="' + a + '"><span class="calm-cir">' + I[i] + '</span><span><h4>' + n + '</h4><small>' + p + '</small></span>' + (wd ? word(wd[0], wd[1]) : '<span></span>') + '</button>'; }
  function tabs(o, cur) { return '<nav class="tabs" aria-label="أقسام الشاشة">' + Object.keys(o).map(function (k) { return '<button type="button" data-a="v:' + k + '" aria-pressed="' + (k === cur) + '">' + o[k] + '</button>'; }).join('') + '</nav>'; }
  /* one line with choices: o = [[value, text, colour]] */
  function check(n, x, name, id, o, v) { return '<div class="ck"><div><h4>' + esc(n) + '</h4>' + (x || '') + '</div><div class="ch" data-ck="' + name + '" data-id="' + esc(id) + '">' + o.map(function (y) { return '<button type="button" class="' + (y[2] || '') + '" data-v="' + y[0] + '" aria-pressed="' + (v === y[0]) + '"' + (past() ? ' disabled' : '') + '>' + y[1] + '</button>'; }).join('') + '</div></div>'; }
  function top(t, sub) {
    return '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<div class="tt"><h2>' + t + '</h2><small><b>' + esc(S.b ? S.b.branch.name : S.name) + '</b>' + (S.b ? ' · ' + (past() ? 'يوم ' + date(S.b.day + 'T12:00:00Z') : 'الآن ' + hm(now())) : '') + (sub ? ' · ' + sub : '') + '</small></div>' +
      (S.b && !S.def.noDay ? '<label class="calm-icon-btn day" title="يوم آخر">' + I.cal + '<input type="date" data-day value="' + S.b.day + '" max="' + S.b.today + '" aria-label="عرض يوم آخر"></label>' : '') + icon('close', 'x', 'إغلاق') + '</header>' +
      (S.b && S.b.setup_mode ? '<section class="calm-card ibd-setup" data-setup-mode>' + I.warn + '<div><b>وضع التجهيز.</b> استخدم أسماء تجريبية فقط.</div></section>' : '') + (S.b ? (S.b.notices || []).map(function (n) { return '<section class="calm-note ' + (n.urgent ? 'no' : '') + '" data-notice="' + n.id + '"><span class="calm-cir">' + I.warn + '</span><h3>' + esc(n.title) + '</h3>' + icon('seen', 'x', 'إغلاق الإشعار').replace('data-a', 'data-id="' + n.id + '" data-a') + '<p>' + esc(n.body) + ' · ' + when(n.at) + '</p></section>'; }).join('') : '');
  }

  /* ---------- windows and their fields: the values live in F ---------- */
  function form() { return '<div class="f">' + [].slice.call(arguments).join('') + '</div>'; }
  function fl(l, h, b) { return '<div class="fl' + (h ? ' h' : '') + '">' + l + b + '</div>'; }
  function auto(l, v, h) { return fl(l, h, '<div class="auto"><span>' + esc(v) + '</span><small>تلقائي</small></div>'); }
  /* o = { h: half width, u: unit, x: attributes, list: [names to choose from or type] } */
  function input(l, name, o) { o = o || {}; var id = o.list ? 'hsp-l-' + name : ''; return '<label class="fl' + (o.h ? ' h' : '') + '">' + l + (o.u ? '<span class="un">' : '') + '<input data-f="' + name + '" value="' + esc(F[name]) + '" maxlength="120"' + (id ? ' list="' + id + '"' : '') + ' ' + (o.x || '') + '>' + (o.u ? '<small>' + o.u + '</small></span>' : '') + (id ? '<datalist id="' + id + '">' + o.list.map(function (n) { return '<option value="' + esc(n) + '">'; }).join('') + '</datalist>' : '') + '</label>'; }
  function number(l, name, o) { o = o || {}; o.x = 'inputmode="decimal" autocomplete="off"'; return input(l, name, o); }
  function time(l, name, o) { o = o || {}; o.x = 'type="datetime-local"'; return input(l, name, o); }
  function area(l, name) { return '<label class="fl">' + l + '<textarea data-f="' + name + '" maxlength="500">' + esc(F[name]) + '</textarea></label>'; }
  function drop(l, name, o, h) { return '<label class="fl' + (h ? ' h' : '') + '">' + l + '<select data-f="' + name + '"><option value="">اختر</option>' + o.map(function (x) { return '<option value="' + esc(x[0]) + '"' + (String(x[0]) === String(F[name]) ? ' selected' : '') + '>' + esc(x[1]) + '</option>'; }).join('') + '</select></label>'; }
  /* o = { value: text }, cls = { value: 'ok' | 'wait' | 'no' }; many = several may be chosen (F[name] is a list) */
  function choice(l, name, o, cls, many) { return '<fieldset class="fl"><legend>' + l + '</legend><div class="ch" data-ch="' + name + '"' + (many ? ' data-many' : '') + '>' + Object.keys(o).map(function (k) { return '<button type="button" class="' + ((cls || {})[k] || '') + '" data-v="' + esc(k) + '" aria-pressed="' + (many ? F[name].indexOf(k) >= 0 : F[name] === k) + '">' + esc(o[k]) + '</button>'; }).join('') + '</div></fieldset>'; }
  function photo(l, name, t) { return '<label class="fl">' + l + '<span class="auto ph">' + I.cam + '<span data-ph="' + name + '">' + (F[name] ? 'صورة واحدة مرفقة' : t || 'التقاط صورة أو إرفاقها') + '</span></span><input class="file" type="file" data-fdp-skip accept="image/*" data-file="' + name + '"></label>'; }
  function ink(p) { return '<svg class="ink" viewBox="0 0 300 120" aria-hidden="true"><path d="' + esc(p) + '"/></svg>'; }
  /* a signature box: a tap opens the pad under the boxes */
  function sign(l, name, who) { return fl(l, true, '<button type="button" class="sg" data-a="pad" data-id="' + name + '" aria-label="' + l + ': التوقيع">' + (F[name] ? ink(F[name]) : 'اضغط للتوقيع') + '<small>' + esc(who) + '</small></button>') + (F._pad === name ? '<div class="pad"><svg data-pad viewBox="0 0 300 120" aria-label="مساحة التوقيع"><path d="' + esc(F[name]) + '"/></svg><div class="calm-acts">' + btn('pad-clear', 'مسح', 'quiet', name) + btn('pad-done', 'تم التوقيع', 'outline', name) + '</div></div>' : ''); }
  function signed(l, p, who, at) { return fl(l, true, '<div class="sg">' + (p ? ink(p) : at ? 'وقّع' : 'بانتظار التوقيع') + '<small>' + esc(who || '') + (at ? ' · ' + when(at) : '') + '</small></div>'); }
  /* o = { ok: text of the filled button ('' = none), a: its action, foot: small line, no: text of the second, second: html instead of it } */
  function show(t, b, o) {
    o = o || {}; var y = dlg.open ? dlg.scrollTop : 0;
    dlg.innerHTML = '<div class="calm-dlg-h">' + icon('x', 'back', 'رجوع') + '<h3 id="hsp-t">' + t + '</h3>' + icon('x', 'x', 'إغلاق') + '</div><div class="calm-dlg-b">' + b + (o.foot ? '<p data-foot>' + o.foot + '</p>' : '') + '<p class="err" data-err role="alert" hidden></p></div><div class="calm-dlg-f">' + (o.ok ? '<button type="button" class="calm-btn primary" data-a="' + (o.a || 'save') + '">' + o.ok + '</button>' : '') + (o.second != null ? o.second : btn('x', o.no || (o.ok ? 'إلغاء' : 'رجوع'), 'outline')) + '</div>';
    if (!dlg.open) { dlg.showModal(); var h = dlg.querySelector('h3'); h.tabIndex = -1; h.style.outline = 'none'; h.focus(); } dlg.scrollTop = y;
  }
  function fail(m) { var e = dlg.open ? dlg.querySelector('[data-err]') : null; if (!e) { if (w.SSMPDToast) w.SSMPDToast.error(m); return; } e.textContent = m; e.hidden = false; e.scrollIntoView({ block: 'nearest' }); }
  function open(name, id) { var f = S.def.forms[name]; if (!f) return; if (dlg.open) { S.keep = true; dlg.close(); } F = K.F = f.open ? f.open(id) || {} : {}; if (F._stop) { F = K.F = null; return; } F._n = name; F._id = id; f.html(F); }
  function shut() { S.keep = false; F = K.F = null; if (dlg.open) dlg.close(); }
  function again() { var f = F && S.def.forms[F._n]; if (f) f.html(F); }
  /* a picture as the server takes it: at most 1600 px, jpeg */
  function shrink(file) {
    return new Promise(function (ok, no) {
      var url = URL.createObjectURL(file), m = new Image();
      m.onload = function () { var k = Math.min(1, 1600 / Math.max(m.naturalWidth, m.naturalHeight)), c = d.createElement('canvas'); c.width = Math.max(1, Math.round(m.naturalWidth * k)); c.height = Math.max(1, Math.round(m.naturalHeight * k)); var x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(m, 0, 0, c.width, c.height); URL.revokeObjectURL(url); ok({ mime: 'image/jpeg', b64: c.toDataURL('image/jpeg', .8).split(',')[1] }); };
      m.onerror = function () { URL.revokeObjectURL(url); no(new Error('الملف ليس صورة')); }; m.src = url;
    });
  }
  /* shows a stored picture. An identity asks for a reason first; the server writes down who opened it and when */
  var REASON = { match: 'مطابقة الهوية', incident: 'بلاغ أو حادث', legal: 'إجراء قانوني' };
  function seeFile(id, title, reason) { return rpc('hospital_file', { p_branch: S.branch, p_file: id, p_reason: reason || null }).then(function (r) { show(title, '<img class="pic" alt="' + title + '" src="data:' + r.mime + ';base64,' + r.b64 + '">'); }, function (e) { fail(say(e)); }); }
  var ID_FORM = { open: function (id) { var p = String(id).split('|'); return { file: p[0], l: p[1], who: p[2], reason: '' }; }, html: function (f) { show('عرض صورة البطاقة', form(auto(esc(f.l), f.who), choice('سبب الاطلاع', 'reason', REASON)), { ok: 'عرض الصورة', a: 'id-open', foot: 'للمصرح لهم فقط، ويُسجَّل اسم من اطَّلع ووقته.' }); } };
  /* the words in a list: «مرفقة · عرض» for someone allowed, «مرفقة» for the rest */
  function idCell(file, label, who) { return { h: file ? 'مرفقة' + (S.b.duties.id_viewer ? ' ' + btn('f:id', 'عرض', 'quiet lnk', file + '|' + label + '|' + who) : ' · للمصرح لهم') : 'لم تُرفق' }; }
  function picCell(file) { return { h: file ? 'مرفقة ' + btn('pic', 'عرض', 'quiet lnk', file) : 'لا توجد' }; }

  /* ---------- data ---------- */
  function take(b) { S.b = b; S.t0 = ms(b.now); S.got = Date.now(); S.err = null; if (!b.day) b.day = b.today; if (/^#[0-9a-f]{6}$/i.test(b.branch.color || '')) { root.style.setProperty('--calm-blue', b.branch.color); root.style.setProperty('--calm-blue-hover', 'color-mix(in srgb,' + b.branch.color + ' 82%,#000)'); } }
  function load(quiet) {
    var me = S; me.loading = true; var a = { p_branch: S.branch }; if (!S.def.noDay) a.p_day = S.day; if (S.def.args) Object.assign(a, S.def.args());
    return rpc(S.def.rpc, a).then(function (b) { if (S !== me) return; me.loading = false; take(b); if (!quiet || !dlg.open) paint(); else S.dirty = true; }, function (e) { if (S !== me) return; me.loading = false; if (quiet && S.b) return; S.err = say(e); paint(); });
  }
  function act(a, p, done, stay) {
    var me = S; S.busy = true; lock();
    return rpc(S.def.rpc + '_act', { p_branch: S.branch, p_action: a, p: p }).then(function (b) { if (S !== me) return; S.busy = false; S.day = null; take(b); if (dlg.open && !stay) { F = K.F = null; dlg.close(); } S.dirty = false; paint(); if (w.SSMPDToast && done) w.SSMPDToast.success(done); return b; }, function (e) { if (S !== me) return; S.busy = false; lock(); fail(say(e)); if (e.known) load(true); });
  }
  function lock() { root.querySelectorAll('.calm-btn.primary').forEach(function (b) { b.disabled = S.busy || b.hasAttribute('data-off'); }); }
  function paint() {
    if (!root || !root.isConnected) return stop();
    root.querySelector('[data-body]').innerHTML = !S.b ? top(esc(S.title)) + (S.err ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + I.warn + '</span><h3>لم تفتح <em>الشاشة</em></h3><p>' + esc(S.err) + '</p><div class="calm-acts">' + go('retry', 'المحاولة مرة أخرى') + '</div></section>' : '<p role="status">جاري التحميل…</p>') : S.def.view(S.b);
  }
  function view(v) { S.view = v; paint(); w.scrollTo(0, 0); }

  /* ---------- what a tap does ---------- */
  var GO = {
    back: function () { if (S.b && S.def.up && S.def.up(S.view)) return view(S.def.up(S.view)); S.back(); }, close: function () { S.close(); }, x: function () { F = K.F = null; dlg.close(); }, retry: function () { S.err = null; paint(); load(); },
    all: function (id) { S.all[id] = true; paint(); }, how: function () { show('شرح', S.def.how ? S.def.how(S.view) : ''); }, pic: function (id) { seeFile(id, 'الصورة'); },
    seen: function (id) { rpc('hospital_notice_seen', { p_branch: S.branch, p_id: +id }).then(function () { S.b.notices = S.b.notices.filter(function (n) { return n.id !== +id; }); paint(); }, function (e) { fail(say(e)); }); },
    'id-open': function () { if (!F.reason) return fail('اختر سبب الاطلاع'); seeFile(F.file, 'صورة البطاقة', REASON[F.reason]); },
    save: function () { var f = S.def.forms[F && F._n]; if (!f) return; F._pad = ''; var r = f.save(F); if (typeof r === 'string') return fail(r); if (r) act(r[0], r[1], r[2]); },
    pad: function (n) { F._pad = F._pad === n ? '' : n; again(); }, 'pad-clear': function (n) { F[n] = ''; again(); }, 'pad-done': function (n) { if ((F[n] || '').length < 20) return fail('التوقيع قصير جدًا'); F._pad = ''; again(); }
  };
  function click(e) {
    var c = e.target.closest('[data-ch] button'), k = e.target.closest('[data-ck] button'), a;
    if (c && F) {
      var box = c.parentNode, n = box.dataset.ch, v = c.dataset.v;
      if (box.hasAttribute('data-many')) { var i = F[n].indexOf(v); if (i < 0) F[n].push(v); else F[n].splice(i, 1); c.setAttribute('aria-pressed', i < 0); } else { F[n] = v; box.querySelectorAll('button').forEach(function (b) { b.setAttribute('aria-pressed', b === c); }); }
      var er = dlg.querySelector('[data-err]'); if (er) er.hidden = true;
      if (((S.def.forms[F._n] || {}).again || []).indexOf(n) >= 0) { again(); var z = [].find.call(dlg.querySelectorAll('[data-ch="' + n + '"] button'), function (b) { return b.dataset.v === v; }); if (z) z.focus({ preventScroll: true }); } return;
    }
    if (k) { if (!S.busy && !k.disabled) S.def.check(k.parentNode.dataset.ck, k.parentNode.dataset.id, k.dataset.v, k); return; }
    a = e.target.closest('[data-a]'); if (!a || a.disabled || S.busy) return; var x = a.dataset.a, id = a.dataset.id;
    if (/^v:/.test(x)) return view(x.slice(2)); if (/^f:/.test(x)) return open(x.slice(2), id); if (GO[x]) return GO[x](id); if (S.def.acts && S.def.acts[x]) S.def.acts[x](id);
  }
  function type(e) {
    var t = e.target; if (t.hasAttribute('data-day')) return; if (t.dataset.g) { S.def.type && S.def.type(t.dataset.g, t.value); return; }
    if (!t.dataset.f || !F) return; F[t.dataset.f] = t.value; var er = dlg.querySelector('[data-err]'); if (er) er.hidden = true; var f = S.def.forms[F._n]; if (f && f.typed) f.typed(F, t.dataset.f, dlg);
  }
  function change(e) {
    var t = e.target, n = t.dataset.file;
    if (t.hasAttribute('data-day')) { S.day = t.value && t.value < S.b.today ? t.value : null; load(); return; }
    if (t.dataset.f && F && ((S.def.forms[F._n] || {}).again || []).indexOf(t.dataset.f) >= 0) again();
    if (!n || !t.files[0]) return; var s = root.querySelector('[data-ph="' + n + '"]'), me = F || S.draft; s.textContent = 'جاري التجهيز…'; shrink(t.files[0]).then(function (p) { me[n] = p; s.textContent = 'صورة واحدة مرفقة'; var er = dlg.querySelector('[data-err]'); if (er) er.hidden = true; }, function (x) { me[n] = null; s.textContent = x.message; });
  }
  /* the pad */
  function at(e) { var b = pad.getBoundingClientRect(); return Math.max(0, Math.min(300, Math.round((e.clientX - b.left) / b.width * 300))) + ' ' + Math.max(0, Math.min(120, Math.round((e.clientY - b.top) / b.height * 120))); }
  function down(e) { var p = e.target.closest('[data-pad]'); if (!p || !F) return; e.preventDefault(); pad = p; try { p.setPointerCapture(e.pointerId); } catch (x) {} F[F._pad] = (F[F._pad] || '') + 'M' + at(e); }
  function move(e) { if (!pad || !F || (F[F._pad] || '').length > 19000) return; F[F._pad] += 'L' + at(e); pad.firstChild.setAttribute('d', F[F._pad]); }
  function up() { pad = null; }

  function tick() { if (!root || !root.isConnected) return stop(); if (d.hidden || dlg.open || S.busy || S.loading || !S.b || S.day || S.draft) return; load(true); }
  function stop() { clearInterval(timer); timer = 0; }
  /* host · o.branch, o.name, o.title · o.code: the service · o.back: the list of services · o.close: ✕ */
  function start(host, o) {
    stop(); var def = DEFS[o.code]; S = K.S = { def: def, branch: o.branch, name: o.name, title: o.title, back: o.back, close: o.close, view: o.view || def.home, b: null, day: null, all: {}, busy: false, err: null, draft: null }; F = K.F = null;
    if (!def.forms) def.forms = {}; def.forms.id = ID_FORM;
    host.innerHTML = '<div class="calm calm-one ibd hsp' + (def.neutral ? ' neu' : '') + '" dir="rtl" data-hospital="' + o.code + '"><div data-body class="g"></div><dialog class="calm-dlg" aria-labelledby="hsp-t"></dialog></div>';
    root = host.firstChild; dlg = root.querySelector('dialog'); root.addEventListener('click', click); root.addEventListener('input', type); root.addEventListener('change', change); root.addEventListener('pointerdown', down); root.addEventListener('pointermove', move); root.addEventListener('pointerup', up); root.addEventListener('pointercancel', up);
    dlg.addEventListener('cancel', function (e) { if (S.busy) e.preventDefault(); }); dlg.addEventListener('close', function () { if (S.keep) { S.keep = false; return; } F = K.F = null; if (S.dirty) { S.dirty = false; paint(); } });
    paint(); timer = setInterval(tick, 60000); return load();
  }
  /* names the hospital added (setup screen), and the units: for a field one may also type in */
  function names(kind) { return S.b.places.filter(function (p) { return p.kind === kind; }).map(function (p) { return p.name; }); }
  function depts() { return names('department').concat(S.b.units); }
  var K = { S: null, F: null, I: I, esc: esc, rpc: rpc, say: say, now: now, ms: ms, day: day, hm: hm, date: date, when: when, field: field, num: num, span: span, past: past, word: word, btn: btn, go: go, icon: icon, u: u, kv: kv, hero: hero, note: note, row: row, list: list, card: card, empty: empty, foot: foot, two: two, task: task, tabs: tabs, check: check, top: top,
    form: form, fl: fl, auto: auto, input: input, number: number, time: time, area: area, drop: drop, choice: choice, photo: photo, sign: sign, signed: signed, ink: ink, show: show, fail: fail, open: open, shut: shut, again: again, act: act, load: load, paint: paint, view: view, idCell: idCell, picCell: picCell, seeFile: seeFile, names: names, depts: depts };
  w.SSMPDHospital = { K: K, start: start, service: function (code, make) { DEFS[code] = make(K); }, has: function (code) { return !!DEFS[code]; } };
})(window, document);
