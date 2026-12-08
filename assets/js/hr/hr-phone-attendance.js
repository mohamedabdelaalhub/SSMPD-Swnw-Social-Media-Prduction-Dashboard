/* HR «حضور بالموبايل» — check-in / check-out from the employee's own phone, verified by location + the center's network
   (owner 2026-12-06 «نفّذ بالموقع وواي فاي المركز»; mockup docs/ui-references/mockups/hr-phone-attendance.html «موافق، 100 متر كفاية
   ومن غير سيلفي» + «ايوة ضيف ربط الموبايل»). «ستايل سونو الهادي» (class «calm»).
   Server: public.hr_phone_attendance (20261206600000) — status / punch for the employee; admin / set_person / unbind / settings_set /
   network_add / network_remove for HR. The server re-checks everything (network IP, distance, accuracy, bound phone); this file
   only shows the checks and sends the coordinates. Nothing here writes except through that RPC.
   Selfie + archive (owner 2026-12-07, migration 20261207450000): every punch needs a front-camera selfie taken in the page (no
   second approval). The photo is shrunk to 640px JPEG (~0.7) and uploaded to the employee's OWN folder of the private bucket
   «hr-phone-selfies» (<person_id>/<yyyy-mm-dd>/<uuid>.jpg), then 'punch' is sent with selfie_path; the server checks the photo.
   Camera refused → the punch is refused (the server logs the attempt) with «لازم صورة سيلفي». ✕ on the camera window cancels
   (nothing sent). «أرشيف الحضور بالموبايل» (HR / GM / super admin, 'archive') and «سجلي» (the employee, 'my_archive') list the
   attempts with the photos, read through 120-second signed URLs only. */
(function (w, d) {
  'use strict';
  var KEY = 'swnw-phone-att-key', memKey = null, BUCKET = 'hr-phone-selfies', SIGN_S = 120;
  var CAM_MSG = 'لازم صورة سيلفي وقت التسجيل — اسمح للمتصفح يستخدم الكاميرا وجرّب تاني';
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
  function cairoDay(d) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d || new Date()); }
  function addDays(day, n) { var t = new Date(day + 'T12:00:00Z'); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); }
  function uuid() {
    if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID();
    var b = new Uint8Array(16); if (w.crypto && w.crypto.getRandomValues) w.crypto.getRandomValues(b); else for (var i = 0; i < 16; i++) b[i] = Math.floor(Math.random() * 256);
    b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
    var h = Array.prototype.map.call(b, function (x) { return (x + 256).toString(16).slice(1); }).join('');
    return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' + h.slice(16, 20) + '-' + h.slice(20);
  }
  function bucket() { return w.SSMPDDb.client.storage.from(BUCKET); }
  // a short signed URL for one photo (the bucket is private; the server returns paths only)
  function signed(path) {
    return bucket().createSignedUrl(path, SIGN_S).then(function (r) { if (r.error || !r.data) throw Error('الصورة مش متاحة'); return r.data.signedUrl || r.data.signedURL; });
  }
  // the video frame → JPEG ≤ 640px, quality 0.7 (0.5 if still big)
  function shrink(v) {
    return new Promise(function (ok, no) {
      var vw = v.videoWidth, vh = v.videoHeight;
      if (!vw || !vh) { no(Error('الكاميرا لسه بتفتح — استنى ثانية وجرّب تاني')); return; }
      var k = Math.min(1, 640 / Math.max(vw, vh)), c = d.createElement('canvas'); c.width = Math.round(vw * k); c.height = Math.round(vh * k);
      var g = c.getContext('2d'); if (!g) { no(Error('تعذر أخذ الصورة — جرّب تاني')); return; }
      g.drawImage(v, 0, 0, c.width, c.height);
      c.toBlob(function (b) {
        if (!b) { no(Error('تعذر أخذ الصورة — جرّب تاني')); return; }
        if (b.size <= 580000) { ok(b); return; }
        c.toBlob(function (b2) { if (b2) ok(b2); else no(Error('تعذر أخذ الصورة — جرّب تاني')); }, 'image/jpeg', 0.5);
      }, 'image/jpeg', 0.7);
    });
  }
  // front-camera window: resolves the photo; rejects {denied} when the camera is refused / missing, {cancel} on ✕ / إلغاء
  function camera(kind) {
    return new Promise(function (ok, no) {
      var md = w.navigator.mediaDevices;
      function denied() { var e = Error(CAM_MSG); e.denied = true; no(e); }
      if (!md || !md.getUserMedia) { denied(); return; }
      md.getUserMedia({ video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 640 } }, audio: false }).then(function (stream) {
        var done = false;
        var o = overlay('pa-cam', 'صورة سيلفي', '<header class="pa-head"><b>صورة سيلفي ل' + (kind === 'in' ? 'تسجيل الحضور' : 'تسجيل الانصراف') + '</b>' + X + '</header>' +
          '<div class="pa-cam-view"><video data-pa-video autoplay playsinline muted></video></div>' +
          '<p class="pa-hint">بصّ للكاميرا ووشّك باين كويس. الصورة بتتحفظ مع التسجيل، وبتشوفها إنت والموارد البشرية بس.</p><p class="pa-err" role="alert"></p>' +
          '<div class="pa-foot"><span class="pa-grow"></span><button type="button" class="calm-btn outline" data-pa-close>إلغاء</button>' +
          '<button type="button" class="calm-btn primary" data-pa-shot>صوّر وسجّل ' + (kind === 'in' ? 'حضور' : 'انصراف') + '</button></div>', function () {
            stream.getTracks().forEach(function (t) { t.stop(); });
            if (!done) { var e = Error('cancel'); e.cancel = true; no(e); }
          });
        var v = o.box.querySelector('[data-pa-video]'), err = o.box.querySelector('.pa-err');
        try { v.srcObject = stream; var pl = v.play && v.play(); if (pl && pl.catch) pl.catch(function () {}); } catch (e) {}
        o.box.querySelector('[data-pa-shot]').onclick = function () {
          var b = this; b.disabled = true;
          shrink(v).then(function (blob) { done = true; o.close(); ok(blob); }).catch(function (e) { b.disabled = false; err.textContent = e.message; });
        };
      }, denied);
    });
  }
  function upload(personId, blob) {
    var path = personId + '/' + cairoDay() + '/' + uuid() + '.jpg';
    return bucket().upload(path, blob, { contentType: 'image/jpeg', upsert: false, cacheControl: '3600' }).then(function (r) {
      if (r && r.error) throw Error('صورة السيلفي ما اترفعتش — اتأكد من النت وجرّب تاني'); return path;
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
          '</p>' + (result.selfie_ok ? '<span class="calm-status blue">بصورة سيلفي</span>' : '') + '</div><button type="button" class="calm-btn ' + (good ? 'outline' : 'primary') + ' pa-big" data-pa-again>' + (good ? 'تمام' : 'جرّب تاني') + '</button></section>';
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
        '<p class="pa-today">النهارده: ' + (today ? esc(today) : 'لسه ما سجلتش حضور') + '</p>' +
        '<div class="pa-under"><span>التسجيل بصورة سيلفي من الكاميرا الأمامية</span><button type="button" class="calm-btn quiet" data-pa-mine>سجلي</button></div></section>';
      var b = slot.querySelector('[data-pa-punch]'); if (b) b.onclick = function () { punch(next); };
      slot.querySelector('[data-pa-mine]').onclick = function () { archive('mine'); };
      var r = slot.querySelector('[data-pa-retry]'); if (r) r.onclick = refresh;
    }
    function punch(kind) {
      if (busy) return;
      function send(extra) {
        return locate().catch(function (e) { if (extra.selfie_path) throw e; return pos || {}; }).then(function (p) {
          pos = p.lat == null ? pos : p;
          return call('punch', Object.assign({ kind: kind, lat: p.lat, lng: p.lng, accuracy: p.accuracy, device_key: deviceKey() }, extra));
        });
      }
      camera(kind).then(function (blob) {
        busy = true; draw();
        return upload(st.person_id, blob).then(function (path) { return send({ selfie_path: path }); });
      }, function (e) {
        if (e && e.cancel) return null;            // ✕ / إلغاء on the camera window: nothing sent
        busy = true; draw();                       // camera refused: the server refuses and logs the attempt
        return send({}).catch(function () { return { ok: false, reason: CAM_MSG, kind: kind }; });
      }).then(function (r) {
        if (!r) return;
        busy = false; result = r; if (r.ok) toast(kind === 'in' ? 'اتسجل حضورك' : 'اتسجل انصرافك', 'success');
        return call('status', {}).then(function (s) { st = s; draw(); });
      }).catch(function (e) { busy = false; result = { ok: false, reason: (e && e.message) || 'تعذر التسجيل' }; draw(); });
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
  function overlay(cls, label, inner, onClose) {
    var origin = d.activeElement, box = d.createElement('div');
    box.className = 'calm pa-overlay ' + cls; box.setAttribute('data-pa-overlay', cls);
    box.innerHTML = '<section class="pa-window calm-card" role="dialog" aria-modal="true" aria-label="' + esc(label) + '">' + inner + '</section>';
    d.body.append(box);
    function close() { if (!box.isConnected) return; box.remove(); if (onClose) onClose(); if (origin && origin.isConnected) origin.focus(); }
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
    var o = overlay('pa-panel', 'حضور بالموبايل', '<header class="pa-head"><b>حضور بالموبايل</b>' + X + '</header><p class="pa-msg" role="alert" aria-live="assertive" data-pa-msg></p><div data-pa-body aria-busy="true"><p class="pa-hint">بيحمّل…</p></div>');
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
    var done = function (m) { say(m, true); toast(m, 'success'); return load(); };
    var fail = function (x) { var m = (x && x.message) || 'تعذر التنفيذ'; say(m, false); toast(m, 'error'); };
    if (a === 'on' || a === 'off') ask(a === 'on' ? 'تفعيل الحضور بالموبايل — ' + p.name : 'إيقاف الحضور بالموبايل — ' + p.name, 'السبب', a === 'on' ? 'فعّل' : 'وقّف', a === 'off',
      function (v) { return call('set_person', { person_id: id, enabled: a === 'on', reason: v }).then(function () { return done(a === 'on' ? 'اتفعّل' : 'اتوقّف'); }); });
    else if (a === 'unbind') ask('فك ربط الموبايل — ' + p.name, 'السبب', 'فك الربط', true,
      function (v) { return call('unbind', { person_id: id, reason: v }).then(function () { return done('اتفك ربط الموبايل — أول تسجيل جاي هيربط الموبايل الجديد'); }); });
    else if (a === 'net-add') ask('سجّل شبكة المركز من هنا', 'اسم الشبكة', 'سجّل', false,
      function (v) { return call('network_add', { label: v }).then(function () { return done('اتسجلت شبكة المركز'); }); });
    else if (a === 'net-remove') call('network_remove', { id: id }).then(function () { return done('اتشالت الشبكة'); }).catch(fail);
    else if (a === 'center') {
      var label = b.textContent, maxAcc = (adm.settings && adm.settings.max_accuracy_m) || 100;
      b.disabled = true; b.textContent = 'بيحدد مكانك…'; b.setAttribute('aria-busy', 'true'); say('بيحدد مكانك… (ممكن ياخد لحد 15 ثانية)', null);
      var back = function () { b.disabled = false; b.textContent = label; b.removeAttribute('aria-busy'); };
      locate().then(function (pp) {
        if (pp.accuracy > maxAcc) throw Error('الموقع مش دقيق كفاية (' + Math.round(pp.accuracy) + ' متر) — قرّب من شباك وجرّب تاني');
        return call('settings_set', { lat: pp.lat, lng: pp.lng });
      }).then(function () { back(); return done('اتحدد مكان المركز'); }).catch(function (x) { back(); fail(x); }); }
  }
  /* the panel's own message line (above its body, survives the redraw) — the toast alone can be missed on a phone */
  function say(m, ok) {
    var n = panelBox && panelBox.querySelector('[data-pa-msg]'); if (!n) return;
    n.textContent = m || ''; n.className = 'pa-msg' + (ok === true ? ' is-ok' : ok === false ? ' is-bad' : '');
  }
  /* ---------- archive with the photos: HR / GM / super admin ('archive') and the employee's own («سجلي», 'my_archive') ---------- */
  function photo(path, title) {
    var o = overlay('pa-photo', 'الصورة', '<header class="pa-head"><b>' + esc(title) + '</b>' + X + '</header><div class="pa-photo-view" aria-busy="true"><p class="pa-hint">بيحمّل…</p></div>');
    signed(path).then(function (u) {
      var v = o.box.querySelector('.pa-photo-view'); v.removeAttribute('aria-busy');
      v.innerHTML = '<img data-pa-big alt="' + esc('صورة سيلفي — ' + title) + '">'; v.querySelector('img').src = u;
    }).catch(function (e) { o.box.querySelector('.pa-photo-view').innerHTML = '<p class="pa-err" role="alert">' + esc(e.message) + '</p>'; });
    return o;
  }
  function archive(mode) {
    var mine = mode === 'mine', to = cairoDay(), from = addDays(to, -6), rows = [], total = 0, offset = 0, people = null, timer = null, seq = 0;
    var o = overlay('pa-archive', mine ? 'سجلي' : 'أرشيف الحضور بالموبايل', '<header class="pa-head"><b>' + (mine ? 'سجلي — الحضور بالموبايل' : 'أرشيف الحضور بالموبايل') + '</b>' + X + '</header>' +
      '<div class="pa-filters">' +
      (mine ? '' : '<div class="calm-search pa-search pa-wide"><span aria-hidden="true">⌕</span><input type="search" data-pa-aq placeholder="دوّر باسم الموظف أو كوده" aria-label="بحث في الأرشيف باسم الموظف أو كوده"></div>' +
        '<label>الموظف<select class="calm-input" data-pa-aperson data-searchable aria-label="الموظف في الأرشيف"><option value="">كل الموظفين</option></select></label>') +
      '<label>من<input type="date" class="calm-input" data-pa-afrom value="' + from + '"></label><label>إلى<input type="date" class="calm-input" data-pa-ato value="' + to + '"></label>' +
      (mine ? '' : '<label>النتيجة<select class="calm-input" data-pa-ares aria-label="نتيجة المحاولة"><option value="all">الكل</option><option value="ok">اتسجلت</option><option value="refused">اترفضت</option></select></label>') +
      '</div><p class="pa-hint" data-pa-acount aria-live="polite">بيحمّل…</p><p class="pa-err" role="alert" data-pa-aerr></p><div class="pa-list" data-pa-arows></div>' +
      '<button type="button" class="calm-btn outline pa-more" data-pa-amore hidden>عرض أكتر</button>' +
      '<p class="pa-hint">' + (mine ? 'دي محاولاتك إنت بس، اللي اتسجلت واللي اترفضت، بصورها.' : 'كل محاولة من الموبايل — اللي اتسجلت واللي اترفضت — بصورتها. دوس على الصورة تكبر.') + '</p>');
    var box = o.box, q = function (s) { return box.querySelector(s); };
    function val(s) { var n = q(s); return n ? n.value : ''; }
    function rowHtml(r) {
      var t = (r.kind === 'in' ? 'حضور' : 'انصراف') + ' · ' + dateTime(r.at) + (r.distance_m != null ? ' · على بعد ' + Math.round(r.distance_m) + ' متر' : '');
      var who = mine ? (r.kind === 'in' ? 'حضور' : 'انصراف') : (r.name || '—') + (r.code ? ' · ' + r.code : '');
      return '<div class="pa-row pa-arow" data-pa-arow="' + esc(r.id) + '">' +
        (r.selfie_path ? '<button type="button" class="pa-thumb" data-pa-photo="' + esc(r.selfie_path) + '" data-title="' + esc(who + ' · ' + dateTime(r.at)) + '" aria-label="كبّر الصورة"><img alt="صورة سيلفي" data-pa-img="' + esc(r.selfie_path) + '"></button>'
          : '<span class="pa-thumb pa-nophoto">بدون صورة</span>') +
        '<div class="pa-t"><b>' + (mine ? esc(who) : esc(r.name || '—') + (r.code ? ' <bdi class="pa-code">' + esc(r.code) + '</bdi>' : '')) + '</b><span>' + esc(mine ? dateTime(r.at) + (r.distance_m != null ? ' · على بعد ' + Math.round(r.distance_m) + ' متر' : '') : t) + '</span>' +
        (r.ok ? '' : '<span class="pa-why">' + esc(r.reason || '') + '</span>') + '</div>' +
        '<span class="calm-status ' + (r.ok ? 'green' : 'red') + '">' + (r.ok ? 'اتسجلت' : 'اترفضت') + '</span></div>';
    }
    function draw() {
      q('[data-pa-arows]').innerHTML = rows.map(rowHtml).join('') || '<p class="pa-hint">مفيش محاولات في الفترة دي.</p>';
      q('[data-pa-acount]').textContent = total ? 'ظاهر ' + rows.length + ' من ' + total : '';
      q('[data-pa-amore]').hidden = rows.length >= total;
      box.querySelectorAll('img[data-pa-img]').forEach(function (img) {
        if (img.src) return;
        signed(img.dataset.paImg).then(function (u) { img.src = u; }).catch(function () { img.closest('.pa-thumb').classList.add('pa-nophoto'); });
      });
    }
    function load(more) {
      var my = ++seq, payload = { from: val('[data-pa-afrom]'), to: val('[data-pa-ato]'), limit: 50, offset: more ? rows.length : 0 };
      if (!mine) { payload.q = val('[data-pa-aq]').trim(); payload.person_id = val('[data-pa-aperson]') || null; payload.result = val('[data-pa-ares]') || 'all'; }
      q('[data-pa-aerr]').textContent = ''; q('[data-pa-amore]').disabled = true;
      return call(mine ? 'my_archive' : 'archive', payload).then(function (r) {
        if (my !== seq || !box.isConnected) return;
        rows = (more ? rows : []).concat(r.rows || []); total = r.total || 0; q('[data-pa-amore]').disabled = false;
        if (!mine && !people) {
          people = r.people || [];
          var sel = q('[data-pa-aperson]');
          people.forEach(function (p) { var op = d.createElement('option'); op.value = p.person_id; op.textContent = p.name + (p.code ? ' · ' + p.code : ''); op.dataset.code = p.code || ''; sel.append(op); });
        }
        draw();
      }).catch(function (e) { if (my !== seq) return; q('[data-pa-amore]').disabled = false; q('[data-pa-acount]').textContent = ''; q('[data-pa-aerr]').textContent = (e && e.message) || 'تعذر التحميل'; });
    }
    box.addEventListener('input', function (e) { if (e.target.matches('[data-pa-aq]')) { clearTimeout(timer); timer = setTimeout(function () { load(false); }, 300); } });
    box.addEventListener('change', function (e) { if (e.target.matches('[data-pa-aperson],[data-pa-afrom],[data-pa-ato],[data-pa-ares]')) load(false); });
    box.addEventListener('click', function (e) {
      var ph = e.target.closest('[data-pa-photo]'); if (ph) { photo(ph.dataset.paPhoto, ph.dataset.title || ''); return; }
      if (e.target.closest('[data-pa-amore]')) load(true);
    });
    load(false);
    return o;
  }
  // entry for HR (the server refuses 'admin' to anyone else — the button only shows when it answers)
  function mount(host) {
    if (!host || host.querySelector('[data-pa-entry]')) return;
    var c = d.createElement('div'); c.className = 'wp-actions pa-entry'; c.dataset.paEntry = ''; c.hidden = true;
    c.innerHTML = '<button type="button" class="btn ghost" data-pa-open>حضور بالموبايل</button><button type="button" class="btn ghost" data-pa-archive>أرشيف الحضور بالموبايل</button>';
    c.querySelector('[data-pa-open]').onclick = panel;
    c.querySelector('[data-pa-archive]').onclick = function () { archive('all'); };
    host.append(c);
    call('admin', {}).then(function (r) { adm = r; c.hidden = !(r && r.can_manage); }).catch(function () { c.hidden = true; });
  }
  /* ---------- «الحضور اللحظي» (owner 2026-12-08 «خلي الأرشيف يظهر في الحضور اللحظي»): the archive button in the hub's header for
     the same people the server lets read it ('archive' = clinic_people.manage(): HR / GM / super admin) — shown only when today's
     'archive' answers — and, next to each person in «الآن (مباشر)», a small thumb of today's last accepted phone selfie (tap → big).
     The «الإعدادات» entry (mount) stays as it is. Read only: nothing is written. */
  function mountPresence(hub) {
    if (!hub || hub.querySelector('[data-pa-presence]')) return;
    var host = hub.querySelector('[data-att]') ? hub.querySelector('[data-att]').parentNode : hub;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'hbtn'; b.dataset.paPresence = ''; b.hidden = true;
    b.textContent = 'أرشيف الحضور بالموبايل (بالصور)';
    b.onclick = function () { archive('all'); };
    host.insertBefore(b, host.firstChild);
    var last = {}, urls = {}, busy = false, obs = null, timer = null;
    function url(path) {
      var c = urls[path]; if (c && Date.now() - c.t < (SIGN_S - 30) * 1000) return c.p;
      var pr = signed(path); urls[path] = { p: pr, t: Date.now() }; pr.catch(function () { delete urls[path]; }); return pr;
    }
    function decorate() {
      hub.querySelectorAll('[data-presence-person][data-pp]').forEach(function (li) {
        var path = last[li.dataset.pp], nm = li.querySelector('.nm'), old = li.querySelector('[data-pa-pthumb]');
        if (!nm || (old && old.dataset.paPhoto === path)) return;
        if (old) old.remove();
        if (!path) { nm.classList.remove('pa-has'); return; }
        var name = (li.querySelector('.nm .t') || {}).textContent || '';
        var t = d.createElement('button'); t.type = 'button'; t.className = 'pa-pthumb'; t.dataset.paPthumb = ''; t.dataset.paPhoto = path;
        t.setAttribute('aria-label', 'صورة سيلفي آخر تسجيل بالموبايل النهارده — ' + name);
        t.title = 'آخر تسجيل بالموبايل النهارده';
        t.innerHTML = '<img alt="">';
        t.onclick = function (e) { e.stopPropagation(); photo(path, name + ' · آخر تسجيل بالموبايل النهارده'); };
        t.onkeydown = function (e) { e.stopPropagation(); };
        nm.classList.add('pa-has'); nm.append(t);
        url(path).then(function (u) { var i = t.querySelector('img'); if (i) i.src = u; }).catch(function () { t.remove(); nm.classList.remove('pa-has'); });
      });
    }
    function probe() {
      if (busy) return; busy = true; var day = cairoDay();
      call('archive', { from: day, to: day, result: 'ok', limit: 200, offset: 0 }).then(function (r) {
        busy = false; b.hidden = false; last = {};
        (r.rows || []).forEach(function (x) { if (x.person_id && x.selfie_path && !last[x.person_id]) last[x.person_id] = x.selfie_path; });
        decorate();
        if (!obs && w.MutationObserver) { obs = new MutationObserver(function () { if (!hub.isConnected) { obs.disconnect(); clearInterval(timer); return; } decorate(); }); obs.observe(hub, { childList: true, subtree: true }); }
      }).catch(function () { busy = false; b.hidden = true; last = {}; decorate(); });
    }
    probe();
    timer = setInterval(function () { if (!hub.isConnected) { clearInterval(timer); if (obs) obs.disconnect(); return; } if (!d.hidden) probe(); }, 120000);
  }
  w.SSMPDPhoneAttendance = { mountHome: mountHome, mount: mount, panel: panel, archive: archive, mountPresence: mountPresence };
})(window, document);
