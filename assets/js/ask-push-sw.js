/* «إشعار على الموبايل» for «كلود بيسألك» (owner 2026-12-26): this service worker shows the notification and opens the question on a tap. NOTHING else:
   no fetch handler and no cache, and its scope is a folder that does not exist (assets/js/ask-push/), so it never stands between the dashboard and the network (tests/ask-push-worker.cjs).
   The words are fixed here. What arrives is a number, the question's id and a flag (d: the owner's «الأسئلة والقرارات»), and the branch
   name (b, 20261229710000), shown as plain text.
   badge: the small white drawing in Android's status bar (an iPhone does not use it). */
'use strict';
var ROOT = new URL('../../', self.location.href).href;
self.addEventListener('install', function () { self.skipWaiting(); });

function words(n) {
  return n === 1 ? ['سؤال جديد من الدعم الفني', 'افتح للمتابعة والرد']
    : [(n === 2 ? 'سؤالين' : n + (n <= 10 ? ' أسئلة' : ' سؤال')) + ' من الدعم الفني', 'افتح للمتابعة والرد'];
}
function target(p) { return p.d === true ? 'decisions' : /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(p.q) ? p.q : 'list'; }

/* asks the open pages one after the other; a dashboard with somebody signed in answers true (assets/js/ask-push.js) */
function ask(client, message) {
  return new Promise(function (done) {
    var c = new MessageChannel(), t = setTimeout(function () { done(false); }, 600);
    c.port1.onmessage = function (e) { clearTimeout(t); done(e.data === true); };
    client.postMessage(message, [c.port2]);
  });
}
function first(message, only) {
  return self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (all) {
    return all.filter(only || Boolean).slice(0, 3).reduce(function (p, c) { return p.then(function (hit) { return hit || ask(c, message).then(function (ok) { return ok ? c : null; }); }); }, Promise.resolve(null));
  });
}
/* Apple takes the permission away when a push shows nothing, so there it is always shown */
var APPLE = /iPhone|iPad|Macintosh/.test(self.navigator.userAgent) && !/Chrome|Firefox/.test(self.navigator.userAgent);

self.addEventListener('push', function (e) {
  var p = {}; try { p = e.data && e.data.json() || {}; } catch (x) { p = {}; }
  var w = words(Math.max(1, Math.min(99, Math.floor(Number(p.n)) || 1))), b = typeof p.b === 'string' ? p.b.replace(/\s+/g, ' ').trim().slice(0, 80) : '';
  if (b) w[1] = 'الفرع: ' + b + '\n' + w[1];
  e.waitUntil((APPLE ? Promise.resolve(null) : first({ ssmpdPush: 'here' }, function (c) { return c.visibilityState === 'visible'; })).catch(function () { return null; }).then(function (open) {
    if (open) return;   // the dashboard is open in front of him on this phone: its own signal is enough
    return self.registration.showNotification(w[0], { body: w[1], tag: 'claude-ask', renotify: true, lang: 'ar', dir: 'rtl', icon: ROOT + 'assets/img/app-icon-192.png', badge: ROOT + 'assets/img/app-badge-96.png', data: { go: target(p) } });
  }));
});
self.addEventListener('notificationclick', function (e) {
  var go = e.notification.data && e.notification.data.go || 'list'; e.notification.close();
  e.waitUntil(first({ ssmpdPush: 'open', go: go }).then(function (c) { return c ? c.focus() : self.clients.openWindow(ROOT + '?ask=' + go); }));
});
