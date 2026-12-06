/* HR «حضور بالموبايل» — check-in / check-out from the employee's own phone, verified by location + the center's network
   (owner 2026-12-06 «نفّذ بالموقع وواي فاي المركز»; mockup docs/ui-references/mockups/hr-phone-attendance.html «موافق، 100 متر كفاية
   ومن غير سيلفي» + «ايوة ضيف ربط الموبايل»). «ستايل سونو الهادي» (class «calm»).
   Server: public.hr_phone_attendance (20261206600000) — status / punch for the employee; admin / set_person / unbind / settings_set /
   network_add / network_remove for HR. The server re-checks everything (network IP, distance, accuracy, bound phone); this file
   only shows the checks and sends the coordinates. Nothing here writes except through that RPC. */
(function (w, d) {
  'use strict';
  var KEY = 'swnw-phone-att-key', memKey = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k); }
  function call(action, payload) {
    return w.SSMPDDb.client.rpc('hr_phone_attendance', { p_action: action, p_payload: payload || {} }).then(function (r) {
      if (r.error) throw Error(r.error.message || 'تعذر التنفيذ'); return r.data;
    });
  }
  function time(s) { try { return new Date(s).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function dateTime(s) { try { return new Date(s).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function fold(s) { return String(s || '').replace(/[ً-ٟ]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).toLowerCase(); }
  // the phone's own random key (first accepted punch binds it on the server, stored hashed)
  function deviceKey() {
    try { var k = w.localStorage.getItem(KEY); if (k && k.length >= 16) return k; } catch (e) {}
    var n = (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() + '-' + w.crypto.randomUUID() : String(Math.random()).slice(2) + Date.now() + String(Math.random()).slice(2);
    try { w.localStorage.setItem(KEY, n); } catch (e) { memKey = memKey || n; return memKey; }
    return n;
  }
  function distance(a, b, c, e) {
    var r = Math.PI / 180, dl = (c - a) * r, dg = (e - b) * r, x = Math.sin(dl / 2) * Math.sin(dl / 2) + Math.cos(a * r) * Math.cos(c * r) * Math.sin(dg / 2) * Math.sin(dg / 2);
    return 2 * 6371000 * Math.asin(Math.sqrt(x));
  }
  function locate() {
    return new Promise(function (ok, no) {
      if (!w.navigator.geolocation) { no(Error('الموبايل ده مش بيدعم الموقع')); return; }
      w.navigator.geolocation.getCurrentPosition(function (p) { ok({ lat: p.coords.latitude, lng: p.coords.longitude, accuracy: p.coords.accuracy }); },
        function (e) { no(Error(e && e.code === 1 ? 'اسمح للمتصفح يعرف موقعك (من إعدادات الموبايل) وجرّب تاني' : 'الموقع مش واصل — افتح الموقع (GPS) وجرّب تاني')); },
        { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 });
    });
  }
  var OK = '<span class="calm-halo green"><svg viewBox="0 0 24 24" style="stroke-width:2.4"><path d="m5 12 5 5L20 7"/></svg></span>';
  var WARN = '<span class="calm-halo orange"><svg viewBox="0 0 24 24"><path d="M12 9v4M12 17h.01"/><path d="M10.3 3.9 2.4 18a2 2 0 0 0 1.7 3h15.8a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/></svg></span>';
  var WAIT = '<span class="calm-halo grey"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg></span>';
  function chk(icon, title, sub, key) { return '<div class="pa-chk" data-pa-chk="' + key + '">' + icon + '<div class="pa-t"><b>' + esc(title) + '</b><span>' + esc(sub) + '</span></div></div>'; }

  /* ---------- the employee's card on the personal home ---------- */
  function mountHome(root) {
    var slot = root && root.querySelector('[data-phone-att]'); if (!slot) return;
    var st = null, pos = null, posErr = null, busy = false, result = null;
    function lastKind() { var t = (st && st.today) || []; return t.length ? t[t.length - 1].kind : null; }
    function locState() {
      if (posErr) return { ok: false, html: chk(WARN, 'الموقع مش واصل', posErr, 'loc') };
      if (!pos) return { ok: false, html: chk(WAIT, 'بنشوف موقعك…', 'ثواني', 'loc') };
      if (!st.center_set) return { ok: false, html: chk(WARN, 'مكان المركز لسه ما اتحددش', 'كلّم الموارد البشرية', 'loc') };
      var dist = Math.round(distance(Number(st.center_lat), Number(st.center_lng), pos.lat, pos.lng)), acc = Math.round(pos.accuracy);
      if (!(acc > 0)) return { ok: false, html: chk(WARN, 'الموقع مش طبيعي', 'اقفل أي برنامج بيغيّر الموقع وجرّب تاني', 'loc') };
      if (acc > st.max_accuracy_m) return { ok: false, html: chk(WARN, 'الموقع مش دقيق كفاية', 'الدقة ' + acc + ' متر — قرّب من شباك واستنى ثواني', 'loc') };
      if (dist > st.radius_m) return { ok: false, html: chk(WARN, 'إنت مش جوه المركز', 'على بعد ' + dist + ' متر — لازم تكون جوه المركز', 'loc') };
      return { ok: true, html: chk(OK, 'إنت جوه المركز', 'على بعد ' + dist + ' متر · الدقة ' + acc + ' متر', 'loc') };
    }
    function draw() {
      if (!st || !st.enabled) { slot.hidden = true; slot.innerHTML = ''; return; }
      slot.hidden = false;
      var next = lastKind() === 'in' ? 'out' : 'in', today = (st.today || []).map(function (x) { return (x.kind === 'in' ? 'حضور ' : 'انصراف ') + time(x.at); }).join(' · ');
      if (result) {
        var good = result.ok;
        slot.innerHTML = '<section class="calm pa-card calm-card" data-pa-card><div class="pa-res">' + (good ? OK : WARN) + '<h4>' +
          (good ? (result.kind === 'in' ? 'اتسجل حضورك' : 'اتسجل انصرافك') : 'ما اتسجلش') + '</h4><p>' +
          (good ? esc(time(result.at)) + ' · جوه المركز · واي فاي المركز<br>بيتحسب زي البصمة بالظبط في الحضور والمرتب.' + (result.bound_now ? '<br>الموبايل ده اتربط بحسابك.' : '') : esc(result.reason || '')) +
          '</p></div><button type="button" class="calm-btn ' + (good ? 'outline' : 'primary') + ' pa-big" data-pa-again>' + (good ? 'تمام' : 'جرّب تاني') + '</button></section>';
        slot.querySelector('[data-pa-again]').onclick = function () { result = null; refresh(); };
        return;
      }
      var loc = locState(), net = st.network_ok ? { ok: true, html: chk(OK, 'متوصل بواي فاي المركز', st.network_label ? 'شبكة «' + st.network_label + '»' : 'شبكة المركز', 'net') }
        : { ok: false, html: chk(WARN, 'إنت مش على واي فاي المركز', 'اقفل بيانات الموبايل واتوصل بشبكة المركز، وبعدين «جرّب تاني»', 'net') };
      var ready = loc.ok && net.ok && !busy;
      slot.innerHTML = '<section class="calm pa-card calm-card" data-pa-card><div class="pa-h"><b>سجّل ' + (next === 'in' ? 'حضورك' : 'انصرافك') + '</b>' +
        '<span class="calm-status blue">حضور بالموبايل</span></div><div class="pa-checks">' + loc.html + net.html + '</div>' +
        '<button type="button" class="calm-btn ' + (next === 'in' ? 'primary' : 'dark') + ' pa-big" data-pa-punch="' + next + '"' + (ready ? '' : ' disabled') + '>' +
          (busy ? 'بيسجّل…' : next === 'in' ? 'سجّل حضور' : 'سجّل انصراف') + '</button>' +
        (loc.ok && net.ok ? '' : '<button type="button" class="calm-btn outline pa-big" data-pa-retry>جرّب تاني</button>') +
        '<p class="pa-today">النهارده: ' + (today ? esc(today) : 'لسه ما سجلتش حضور') + '</p></section>';
      var b = slot.querySelector('[data-pa-punch]'); if (b) b.onclick = function () { punch(next); };
      var r = slot.querySelector('[data-pa-retry]'); if (r) r.onclick = refresh;
    }
    function punch(kind) {
      if (busy) return; busy = true; draw();
      locate().then(function (p) { pos = p; return call('punch', { kind: kind, lat: p.lat, lng: p.lng, accuracy: p.accuracy, device_key: deviceKey() }); })
        .then(function (r) { busy = false; result = r; if (r && r.ok) toast(kind === 'in' ? 'اتسجل حضورك' : 'اتسجل انصرافك', 'success'); return call('status', {}).then(function (s) { st = s; draw(); }); })
        .catch(function (e) { busy = false; result = { ok: false, reason: (e && e.message) || 'تعذر التسجيل' }; draw(); });
    }
    function refresh() {
      pos = null; posErr = null;
      call('status', {}).then(function (s) {
        st = s; draw(); if (!s || !s.enabled) return;
        locate().then(function (p) { pos = p; draw(); }).catch(function (e) { posErr = e.message; draw(); });
      }).catch(function () { st = null; draw(); });
    }
    refresh();
  }

  /* ---------- HR: «حضور بالموبايل» settings ---------- */
  function overlay(cls, label, inner) {
    var origin = d.activeElement, box = d.createElement('div');
    box.className = 'calm pa-overlay ' + cls; box.setAttribute('data-pa-overlay', cls);
    box.innerHTML = '<section class="pa-window calm-card" role="dialog" aria-modal="true" aria-label="' + esc(label) + '">' + inner + '</section>';
    d.body.append(box);
    function close() { box.remove(); if (origin && origin.isConnected) origin.focus(); }
    box.addEventListener('click', function (e) { if (e.target === box || e.target.closest('[data-pa-close]')) close(); });
    box.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); } });
    var first = box.querySelector('input,textarea,button'); if (first) first.focus();
    return { box: box, close: close };
  }
  var X = '<button type="button" class="calm-icon-btn pa-x" aria-label="قفل" data-pa-close>✕</button>';
  // a small window asking for one text (reason / label)
  function ask(title, label, okText, danger, run) {
    var o = overlay('pa-ask', title, '<header class="pa-head"><b>' + esc(title) + '</b>' + X + '</header><form class="pa-fields" novalidate>' +
      '<label>' + esc(label) + '<input class="calm-input" name="v" maxlength="300" required></label><p class="pa-err" role="alert"></p>' +
      '<div class="pa-foot"><span class="pa-grow"></span><button type="button" class="calm-btn outline" data-pa-close>إلغاء</button><button type="submit" class="calm-btn ' + (danger ? 'danger' : 'primary') + '" data-pa-ok>' + esc(okText) + '</button></div></form>');
    var f = o.box.querySelector('form'), err = o.box.querySelector('.pa-err');
    f.onsubmit = function (e) {
      e.preventDefault(); var v = f.elements.v.value.trim(); if (v.length < 2) { err.textContent = 'اكتب ' + label; return; }
      var b = f.querySelector('[data-pa-ok]'); b.disabled = true;
      Promise.resolve(run(v)).then(function () { o.close(); }).catch(function (x) { b.disabled = false; err.textContent = (x && x.message) || 'تعذر الحفظ'; });
    };
    return o;
  }
  var panelBox = null, adm = null;
  function panel() {
    var o = overlay('pa-panel', 'حضور بالموبايل', '<header class="pa-head"><b>حضور بالموبايل</b>' + X + '</header><div data-pa-body aria-busy="true"><p class="pa-hint">بيحمّل…</p></div>');
    panelBox = o.box;
    o.box.addEventListener('click', onPanelClick);
    load();
    return o;
  }
  function load() {
    return call('admin', {}).then(function (r) { adm = r; drawPanel(); }).catch(function (e) {
      if (panelBox) { panelBox.querySelector('[data-pa-body]').innerHTML = '<p class="pa-err" role="alert">' + esc((e && e.message) || 'تعذر التحميل') + '</p>'; }
    });
  }
  function drawPanel() {
    if (!panelBox || !panelBox.isConnected || !adm) return;
    var s = adm.settings || {}, q = panelBox.querySelector('[data-pa-search]'), qv = q ? q.value : '';
    var people = (adm.people || []).map(function (p) {
      return '<div class="pa-row" data-pa-person="' + esc(p.person_id) + '" data-pa-q="' + esc(fold(p.name + ' ' + p.code + ' ' + (p.department || ''))) + '"><div class="pa-t"><b>' + esc(p.name) + ' · ' + esc(p.department || '') + '</b><span>' +
        (p.enabled ? 'متفعّل' + (p.set_at ? ' ' + esc(dateTime(p.set_at)) : '') + (p.reason ? ' · ' + esc(p.reason) : '') + (p.bound ? ' · الموبايل مربوط' : ' · لسه ما سجلش من موبايل') : (p.mapped ? 'البصمة شغالة' : 'مش مربوط بكود جهاز البصمة')) + '</span></div>' +
        (p.enabled && p.bound ? '<button type="button" class="calm-btn quiet" data-pa-act="unbind" data-id="' + esc(p.person_id) + '">فك ربط الموبايل</button>' : '') +
        '<button type="button" class="calm-btn ' + (p.enabled ? 'outline' : 'soft') + '" data-pa-act="' + (p.enabled ? 'off' : 'on') + '" data-id="' + esc(p.person_id) + '"' + (!p.enabled && !p.mapped ? ' disabled title="اربطه بكود جهاز البصمة الأول"' : '') + '>' + (p.enabled ? 'وقّف' : 'فعّل') + '</button></div>';
    }).join('');
    var nets = (adm.networks || []).map(function (n) {
      return '<div class="pa-row"><span class="calm-halo"><svg viewBox="0 0 24 24"><path d="M5 12.5a10 10 0 0 1 14 0M8.5 16a5 5 0 0 1 7 0M12 19.5h.01"/></svg></span><div class="pa-t"><b>' + esc(n.label) + '</b><span>اتسجلت ' + esc(dateTime(n.created_at)) + (n.by ? ' · ' + esc(n.by) : '') + '</span></div>' +
        '<button type="button" class="calm-btn quiet" data-pa-act="net-remove" data-id="' + esc(n.id) + '">شيل</button></div>';
    }).join('') || '<p class="pa-hint">لسه مفيش شبكة متسجلة — من جهاز متوصل بواي فاي المركز دوس «سجّل شبكة المركز من هنا».</p>';
    var refused = (adm.refused || []).slice(0, 10).map(function (r) { return '<li>' + esc(dateTime(r.at)) + ' · ' + esc(r.name || '') + ' · ' + esc(r.reason || '') + '</li>'; }).join('');
    panelBox.querySelector('[data-pa-body]').innerHTML =
      '<h3>الموظفين المسموح لهم</h3><div class="calm-search pa-search"><span aria-hidden="true">⌕</span><input type="search" data-pa-search placeholder="دوّر بالاسم أو الكود أو القسم" aria-label="بحث في الموظفين بالاسم أو الكود أو القسم"></div>' +
      '<div class="pa-list" data-pa-people>' + people + '</div><p class="pa-hint">التفعيل والإيقاف بسبب، وبيتسجل مين عمله وامتى. الموظف بيسجّل لنفسه بس، من موبايله المربوط.</p>' +
      '<h3>مكان المركز وشبكته</h3><div class="pa-kv"><span>المكان</span><b data-pa-center>' + (s.lat != null ? 'متحدد' : 'لسه ما اتحددش') + '</b><span>المسافة المسموحة</span><b>' + esc(s.radius_m) + ' متر</b><span>أقل دقة مقبولة</span><b>' + esc(s.max_accuracy_m) + ' متر</b>' +
      '<span>الجهاز ده</span><b>' + (adm.my_network_ok ? 'على شبكة متسجلة' : 'مش على شبكة متسجلة') + '</b></div>' +
      '<div class="pa-list">' + nets + '</div>' +
      '<div class="pa-acts"><button type="button" class="calm-btn soft" data-pa-act="net-add"' + (adm.my_network_ok ? ' disabled' : '') + '>سجّل شبكة المركز من هنا</button>' +
      '<button type="button" class="calm-btn outline" data-pa-act="center">مكاني دلوقتي = مكان المركز</button></div>' +
      '<p class="pa-hint">«سجّل شبكة المركز من هنا» من أي جهاز متوصل بواي فاي المركز، والسيرفر بيحفظ عنوان الشبكة. «مكاني دلوقتي» وإنت جوه المركز.</p>' +
      (refused ? '<h3>محاولات اترفضت (آخر 10)</h3><ul class="pa-refused">' + refused + '</ul>' : '');
    panelBox.querySelector('[data-pa-body]').removeAttribute('aria-busy');
    var si = panelBox.querySelector('[data-pa-search]'); si.value = qv; si.oninput = filter; filter();
  }
  function filter() {
    if (!panelBox) return; var q = fold((panelBox.querySelector('[data-pa-search]') || {}).value || '');
    panelBox.querySelectorAll('[data-pa-person]').forEach(function (n) { n.hidden = !!q && n.dataset.paQ.indexOf(fold(q)) < 0; });
  }
  function onPanelClick(e) {
    var b = e.target.closest('[data-pa-act]'); if (!b || b.disabled) return;
    var a = b.dataset.paAct, id = b.dataset.id, p = (adm.people || []).find(function (x) { return x.person_id === id; });
    var done = function (m) { toast(m, 'success'); return load(); };
    if (a === 'on' || a === 'off') ask(a === 'on' ? 'تفعيل الحضور بالموبايل — ' + p.name : 'إيقاف الحضور بالموبايل — ' + p.name, 'السبب', a === 'on' ? 'فعّل' : 'وقّف', a === 'off',
      function (v) { return call('set_person', { person_id: id, enabled: a === 'on', reason: v }).then(function () { return done(a === 'on' ? 'اتفعّل' : 'اتوقّف'); }); });
    else if (a === 'unbind') ask('فك ربط الموبايل — ' + p.name, 'السبب', 'فك الربط', true,
      function (v) { return call('unbind', { person_id: id, reason: v }).then(function () { return done('اتفك ربط الموبايل — أول تسجيل جاي هيربط الموبايل الجديد'); }); });
    else if (a === 'net-add') ask('سجّل شبكة المركز من هنا', 'اسم الشبكة', 'سجّل', false,
      function (v) { return call('network_add', { label: v }).then(function () { return done('اتسجلت شبكة المركز'); }); });
    else if (a === 'net-remove') call('network_remove', { id: id }).then(function () { return done('اتشالت الشبكة'); }).catch(function (x) { toast((x && x.message) || 'تعذر التنفيذ'); });
    else if (a === 'center') { b.disabled = true; locate().then(function (pp) {
        if (pp.accuracy > 100) throw Error('الموقع مش دقيق كفاية (' + Math.round(pp.accuracy) + ' متر) — قرّب من شباك وجرّب تاني');
        return call('settings_set', { lat: pp.lat, lng: pp.lng });
      }).then(function () { return done('اتحدد مكان المركز'); }).catch(function (x) { b.disabled = false; toast((x && x.message) || 'تعذر التنفيذ'); }); }
  }
  // entry for HR (the server refuses 'admin' to anyone else — the button only shows when it answers)
  function mount(host) {
    if (!host || host.querySelector('[data-pa-entry]')) return;
    var c = d.createElement('div'); c.className = 'wp-actions pa-entry'; c.dataset.paEntry = ''; c.hidden = true;
    c.innerHTML = '<button type="button" class="btn ghost" data-pa-open>حضور بالموبايل</button>';
    c.querySelector('[data-pa-open]').onclick = panel;
    host.append(c);
    call('admin', {}).then(function (r) { adm = r; c.hidden = !(r && r.can_manage); }).catch(function () { c.hidden = true; });
  }
  w.SSMPDPhoneAttendance = { mountHome: mountHome, mount: mount, panel: panel };
})(window, document);
