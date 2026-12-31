/* «إشعار على الموبايل» for «كلود بيسألك» (owner approved the sample 2026-12-26; help 'ask-push'): switching it on and off on THIS phone.
   - Loaded by modification-request.js only for an account the server allows (claude_push_state), so for everybody else nothing changes.
   - The card: once per person on the phone, on the first screen and «الرئيسية». The row: «إعداداتي» (personal-home.js). Phones only.
   - iPhone: notifications exist only for a dashboard opened from its icon on the home screen (iOS 16.4+); the card says how. The web manifest is added
     to the page here, for iPhones only.
   - One subscription per phone. It is removed when he switches it off or signs out, and when another person signs in on the same phone.
   - While the dashboard is seen and a question waits in it, the server is told (claude_push_here): no notification is needed.
   The worker: ask-push-sw.js. Server: 20261227120000. The words of the question never travel. */
(function (w, d) {
  'use strict';
  if (w.SSMPDPush) return;
  var MARK = 'ssmpd.push', n = w.navigator, ua = n.userAgent || '';
  var S = { id: '', st: null, on: false, busy: false, err: '', view: '', done: false, open: 0, landing: null, row: null, steps: false, timer: 0, told: 0 }, card = null, obs = null;
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var BELL = svg('<path d="M6 16V11a6 6 0 1 1 12 0v5l2 2H4zM10 21h4"/>'), OK = svg('<path d="M5 12.5l4.5 4.5L19 7.5"/>'), BAD = svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>'),
    X = svg('<path d="M6 6l12 12M18 6L6 18"/>'), SHARE = svg('<path d="M12 15V3M8 7l4-4 4 4M7 11H5v10h14V11h-2"/>');
  function rpc(name, a) { return Promise.resolve(w.SSMPDDb.client.rpc(name, a || {})).then(function (r) { if (r.error) throw new Error(r.error.message || 'حصل خطأ'); return r.data; }); }
  function get(k) { try { return w.localStorage.getItem(k) || ''; } catch (e) { return ''; } }
  function put(k, v) { try { if (v) w.localStorage.setItem(k, v); else w.localStorage.removeItem(k); } catch (e) { /* private window */ } }
  function seenKey() { return MARK + '.card.' + S.id; }

  /* ---------- which phone is this ---------- */
  function ios() { return /iPhone|iPad|iPod/.test(ua) || /Macintosh/.test(ua) && n.maxTouchPoints > 1; }
  function phone() { return ios() || /Android/.test(ua); }
  function icon() { return n.standalone === true || !!(w.matchMedia && w.matchMedia('(display-mode: standalone)').matches); }
  function old() { var m = /OS (\d+)_(\d+)/.exec(ua); return !!m && (+m[1] < 16 || +m[1] === 16 && +m[2] < 4); }
  function can() { return 'serviceWorker' in n && 'PushManager' in w && 'Notification' in w; }
  /* ask = the button · ios = the icon first · old / none = this phone can not · blocked = the steps */
  function state() { return ios() && old() ? 'old' : ios() && !icon() ? 'ios' : !can() ? 'none' : w.Notification.permission === 'denied' ? 'blocked' : 'ask'; }

  /* ---------- the subscription of this phone ---------- */
  function worker() {
    return n.serviceWorker.register('assets/js/ask-push-sw.js?v=h-9558800e1db6', { scope: 'assets/js/ask-push/' }).then(function (r) {
      if (r.active) return r;
      return new Promise(function (ok, no) { var x = r.installing || r.waiting; if (!x) return ok(r); x.addEventListener('statechange', function () { if (x.state === 'activated') ok(r); else if (x.state === 'redundant') no(new Error('worker')); }); });
    });
  }
  function current() { return can() ? n.serviceWorker.getRegistration('assets/js/ask-push/').then(function (r) { return r && r.pushManager ? r.pushManager.getSubscription() : null; }).catch(function () { return null; }) : Promise.resolve(null); }
  function bytes(k) { var s = w.atob(k.replace(/-/g, '+').replace(/_/g, '/')), a = new Uint8Array(s.length); for (var i = 0; i < s.length; i++) a[i] = s.charCodeAt(i); return a; }
  function text(b) { return w.btoa(String.fromCharCode.apply(null, new Uint8Array(b || []))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
  function mine(sub) { return !!sub && text(sub.options && sub.options.applicationServerKey) === text(bytes(S.st.key)); }
  function end(sub) { return !sub ? Promise.resolve() : rpc('claude_push_remove', { p_address: sub.endpoint }).catch(function () {}).then(function () { return sub.unsubscribe(); }); }
  function subscribe() {
    return worker().then(function (r) {
      return r.pushManager.getSubscription().then(function (sub) { return mine(sub) ? sub : end(sub).then(function () { return r.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes(S.st.key) }); }); });
    }).then(function (sub) {
      return rpc('claude_push_save', { p_address: sub.endpoint, p_p256dh: text(sub.getKey('p256dh')), p_auth: text(sub.getKey('auth')) }).catch(function (e) { return Promise.resolve(sub.unsubscribe()).catch(function () {}).then(function () { throw e; }); });
    }).then(function () { put(MARK, S.id); S.on = true; S.st.phones = Math.max(1, S.st.phones || 0); });
  }
  /* server first (the row is his only while he is signed in), then the phone itself; when the server is not reached, the push service answers «gone» at the next send */
  function leave() {
    put(MARK, ''); S.on = false;
    return current().then(end).catch(function () {});
  }
  function drop() { put(MARK, ''); return current().then(function (sub) { return sub && sub.unsubscribe(); }).catch(function () {}); }   // another person's: the row is not ours to touch

  function enable() {
    if (S.busy) return Promise.resolve(); S.busy = true; S.err = ''; paint();
    // the phone's own question first, inside the press
    return Promise.resolve(w.Notification.requestPermission()).then(function (p) {
      if (p === 'denied') { S.view = 'blocked'; S.steps = true; return; }
      if (p !== 'granted') { S.err = 'الموبايل لسه مستني تدوس «سماح».'; return; }
      return subscribe().then(function () { S.view = ''; S.steps = false; if (card) S.done = true; put(seenKey(), '1'); });
    }).catch(function (e) { if (w.console) w.console.warn('ask-push', e); S.err = /[\u0600-\u06ff]/.test(e && e.message || '') ? e.message : 'ما قدرناش نفعّل الإشعارات. اتأكد إن النت شغال وجرّب تاني.'; }).then(function () { S.busy = false; paint(); });
  }
  function disable() { if (S.busy) return Promise.resolve(); S.busy = true; paint(); return leave().then(function () { S.busy = false; S.done = false; put(seenKey(), '1'); paint(); }); }
  function again() { S.view = ''; if (state() === 'blocked') { S.view = 'blocked'; S.err = 'الإشعارات لسه مقفولة في الموبايل.'; return paint(); } return enable(); }

  /* ---------- the steps ---------- */
  function steps(v) {
    var l = v === 'ios' ? ['دوس زرار المشاركة ' + SHARE + ' في المتصفح.', 'اختار <b>إضافة إلى الشاشة الرئيسية</b>.', 'افتح الداشبورد من الأيقونة الجديدة، وسجّل الدخول مرة واحدة.', 'دوس <b>فعّل الإشعارات</b>.']
      : ios() ? ['افتح <b>الإعدادات</b> في الآيفون.', 'ادخل على <b>الإشعارات</b>، وبعدها <b>سونو</b>.', 'شغّل <b>السماح بالإشعارات</b> وارجع هنا.']
        : ['دوس على العلامة اللي جنب عنوان الموقع فوق.', 'افتح <b>الأذونات</b>، وبعدها <b>الإشعارات</b>.', 'اختار <b>سماح</b> وارجع هنا.'];
    return '<ol class="ask-push-steps">' + l.map(function (x) { return '<li><span>' + x + '</span></li>'; }).join('') + '</ol>';
  }
  function err() { return S.err ? '<p class="ask-push-err" role="alert">' + S.err.replace(/[&<>]/g, '') + '</p>' : ''; }

  /* ---------- the card, once ---------- */
  function tabNow() { var b = d.querySelector('#tabs-bar .tab-btn.active'); return b ? b.getAttribute('data-tab') : ''; }
  function note(cls, ic, h, body) { return '<section class="calm-note ' + cls + '" aria-label="' + h + '"><span class="calm-cir">' + ic + '</span><h3>' + h + '</h3><button type="button" class="calm-icon-btn" data-push="later" aria-label="قفل" title="قفل">' + X + '</button><div class="ask-push-in">' + body + '</div></section>'; }
  function cardHtml() {
    var v = S.view || state();
    if (S.done) return note('ok', OK, 'الإشعارات شغالة على الموبايل ده', '<p>تقفلها أو تفتحها بعد كده من «إعداداتي».</p>');
    if (v === 'ios') return note('', BELL, 'أسئلة الدعم الفني توصلك على الآيفون', steps(v) + '<button type="button" class="calm-btn quiet" data-push="later">بعدين</button>');
    if (v === 'blocked') return note('no', BAD, (ios() ? 'الآيفون' : 'الموبايل') + ' مانع إشعارات الداشبورد', steps(v) + err() + '<button type="button" class="calm-btn outline" data-push="again"' + (S.busy ? ' disabled' : '') + '>جرّب تاني</button>');
    return note('', BELL, 'أسئلة الدعم الفني توصلك على الموبايل', '<p>لما الدعم الفني يسألك، يجيلك إشعار حتى والداشبورد مقفول.</p>' + err() + '<button type="button" class="calm-btn primary" data-push="on"' + (S.busy ? ' disabled' : '') + '>' + (S.busy ? 'لحظة…' : 'فعّل الإشعارات') + '</button><button type="button" class="calm-btn quiet" data-push="later">بعدين</button>');
  }
  function press(e) {
    var b = e.target.closest('[data-push]'), k = b && b.getAttribute('data-push'); if (!k) return;
    if (k === 'on') return enable(); if (k === 'again') return again();
    if (k === 'later') { put(seenKey(), '1'); S.done = false; S.view = ''; S.err = ''; return paint(); }
    if (k === 'row') { if (S.on) return disable(); var v = state(); S.err = ''; if (v === 'ask') return enable(); S.steps = !S.steps; return paint(); }
  }
  function paint() {
    var host = d.getElementById('view-container'), t = tabNow(), v = state(); if (S.landing === null && t) S.landing = t;
    var want = !!S.id && !!host && phone() && S.st.allowed && (S.done || !S.on && !get(seenKey()) && v !== 'old' && v !== 'none') && (!t || t === 'home' || t === S.landing);
    if (!want) { if (card) { card.remove(); card = null; } }
    else {
      if (!card || !card.isConnected) { card = d.createElement('div'); card.className = 'calm calm-one ask-push-card'; card.setAttribute('data-push-card', ''); card.addEventListener('click', press); host.parentNode.insertBefore(card, host); }
      var h = cardHtml(); if (card.__h !== h) { card.__h = h; card.innerHTML = h; }
    }
    paintRow();
  }
  function watch() { var bar = d.getElementById('tabs-bar'); if (!bar || bar.__push || !w.MutationObserver) return; bar.__push = true; if (obs) obs.disconnect(); obs = new w.MutationObserver(paint); obs.observe(bar, { attributes: true, attributeFilter: ['class'], subtree: true, childList: true }); }

  /* ---------- the row in «إعداداتي» ---------- */
  function paintRow() {
    var r = S.row; if (!r || !r.isConnected) return; var v = S.view || state(), show = !!S.id && phone() && S.st.allowed; r.hidden = !show; if (!show) return;
    var say = S.on ? 'شغالة على الموبايل ده.' : v === 'old' ? 'الآيفون لازم يكون نظامه 16.4 أو أحدث.' : v === 'none' ? 'المتصفح ده مش بيدعمها. افتح الداشبورد من Chrome.' : 'مقفولة. الأسئلة هتلاقيها في الداشبورد بس.';
    r.innerHTML = '<div class="ph-preference-row"><div><h3>إشعارات الموبايل</h3><p>' + say + '</p></div>' + (v === 'old' || v === 'none' ? '' : '<button type="button" class="preferences-toggle" role="switch" data-push="row" aria-label="إشعارات الموبايل" aria-checked="' + S.on + '"' + (S.busy ? ' disabled' : '') + '></button>') + '</div>' +
      (!S.on && S.steps && (v === 'ios' || v === 'blocked') ? '<div class="ask-push-more"><b>' + (v === 'ios' ? 'ضيف الداشبورد للشاشة الرئيسية الأول' : (ios() ? 'الآيفون' : 'الموبايل') + ' مانع إشعارات الداشبورد') + '</b>' + steps(v) + '</div>' : '') + err() +
      '<details class="ask-push-how"><summary>إزاي؟</summary><p>لما الدعم الفني يسألك، يجيلك إشعار من غير نص السؤال، ولما تدوس عليه السؤال بيفتح. إشعارات الفريق في المواعيد اللي المالك محددها. لو سجّلت خروج، بتقف على الموبايل ده.</p></details>';
  }
  function mountControl(host) { if (!host) return; if (S.row !== host) { S.row = host; host.setAttribute('data-fx-silent', ''); host.addEventListener('click', press); } S.err = ''; S.steps = false; paint(); }

  /* ---------- the page and the server / the worker ---------- */
  function here() { if (!S.id || d.hidden || !S.open || !S.st || !S.st.phones || Date.now() - S.told < 3000) return; S.told = Date.now(); rpc('claude_push_here').catch(function () {}); }
  function waiting(k) { S.open = k; here(); }
  function heard(e) {
    var m = e.data || {}, port = e.ports && e.ports[0]; if (!m.ssmpdPush || !port || !S.id || !w.SSMPDAuth.currentAdmin) return;
    if (m.ssmpdPush === 'here') { if (!d.hidden) port.postMessage(true); return; }
    if (m.ssmpdPush === 'open' && /^(list|decisions|[0-9a-f-]{36})$/.test(m.go)) { port.postMessage(true); w.SSMPDModRequest.askGo(m.go); }
  }
  function forIphone() {
    if (!ios() || d.querySelector('link[rel="manifest"]')) return;
    [['link', { rel: 'manifest', href: 'assets/data/app-manifest.json', crossorigin: 'use-credentials' }], ['link', { rel: 'apple-touch-icon', href: 'assets/img/app-icon-180.png' }], ['meta', { name: 'apple-mobile-web-app-title', content: 'سونو' }]].forEach(function (x) { var el = d.createElement(x[0]); Object.keys(x[1]).forEach(function (k) { el.setAttribute(k, x[1][k]); }); d.head.appendChild(el); });
  }
  /* st = the server's answer for this person: { allowed, key, on, phones } */
  function start(id, st) {
    var was = get(MARK), first = !S.id; S.id = id; S.st = st; S.on = false; S.done = false; S.view = ''; S.err = '';
    if (first) {
      if (can()) { n.serviceWorker.addEventListener('message', heard); if (n.serviceWorker.startMessages) n.serviceWorker.startMessages(); }
      d.addEventListener('visibilitychange', function () { here(); if (!d.hidden && S.view === 'blocked' && state() !== 'blocked') { S.view = ''; S.err = ''; paint(); } }); w.setInterval(function () { here(); }, 55000);
    }
    var go = was && was !== id ? drop() : was && !st.allowed ? leave() : Promise.resolve();
    return go.then(function () {
      if (S.id !== id || !st.allowed) return; if (phone()) forIphone();
      if (was !== id || !can() || w.Notification.permission !== 'granted') { if (was === id) return leave(); return; }
      // on already: the server still has this very subscription, or it is made again (the push service may have ended the old one)
      return current().then(function (sub) { return mine(sub) ? rpc('claude_push_state', { p_address: sub.endpoint }).then(function (x) { if (x && x.on) { S.on = true; return; } return Promise.resolve(sub.unsubscribe()).then(subscribe); }) : subscribe(); }).catch(function (e) { S.on = true; if (w.console) w.console.warn('ask-push', e); });
    }).then(function () { if (S.id !== id) return; watch(); paint(); here(); });
  }
  /* signing out: off on this phone, and the card may come again at his next sign-in */
  function signOut() { put(seenKey(), ''); return leave().then(function () { S.id = ''; paint(); }); }
  w.SSMPDPush = { start: start, signOut: signOut, waiting: waiting, mountControl: mountControl, _state: S };
})(window, document);
