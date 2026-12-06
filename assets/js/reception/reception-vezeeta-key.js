/* SSMPD — «مفاتيح الأجهزة» → «مفتاح موبايل فيزيتا» (owner 2026-12-06 «اعمل كارت مفتاح فيزيتا»).
   In «المستخدمون والصلاحيات», for an ACTIVE SUPER ADMIN (base role) only. The phone app «SMS to URL Forwarder» needs the key of
   «رسايل فيزيتا»; the owner gets it here instead of a chat:
     «اعرض المفتاح» → a window asks to confirm («أنا هحطه على موبايل المركز دلوقتي» + «اعرض» / «رجوع» / ✕) → the edge function
     vezeeta-sms-key (super admin only, 3 a day, every reveal logged + a 🔔 notice to every super admin) → for 60 seconds:
       the ready Headers line + «انسخ», the Webhook URL + «انسخ», and a QR of the Headers line drawn IN the browser
       (qrcodejs from cdnjs, as «تشغيل اليوم» already does; nothing is sent out) → then it hides by itself; ✕ / Esc hide it at once.
   The key is never kept in the page after it hides. */
(function (w, d) {
  'use strict';
  var SECS = 60, state = { timer: null, until: 0 };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function isSuper() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return !!(a && a.role === 'super_admin' && a.active !== false); }
  function css() {
    if (d.getElementById('device-keys-css')) return;
    var s = d.createElement('style'); s.id = 'device-keys-css';
    s.textContent = '.dk-card{background:#fff;border:1px solid var(--c-border,#E3E8F2);border-radius:16px;padding:14px 16px;margin-bottom:16px;display:grid;gap:8px}' +
      '.dk-card h3{margin:0;font-size:16px}.dk-row{display:flex;align-items:center;gap:12px;flex-wrap:wrap}.dk-row .dk-t{flex:1;min-width:200px}.dk-row small{color:#5B6676}' +
      '.dk-back{position:fixed;inset:0;z-index:100002;background:rgba(22,33,46,.45);display:grid;place-items:center;padding:16px}' +
      '.dk-pop{background:#fff;border-radius:20px;width:min(520px,100%);max-height:90vh;overflow:auto;box-shadow:0 20px 50px rgba(22,33,46,.25)}' +
      '.dk-pop>header{display:flex;align-items:center;gap:8px;padding:14px 16px;border-bottom:1px solid #ECEEF1}.dk-pop h3{margin:0;font-size:17px;flex:1}' +
      '.dk-x{border:0;background:#F1F2F4;border-radius:10px;width:34px;height:34px;font-size:16px;cursor:pointer}' +
      '.dk-body{padding:14px 16px;display:grid;gap:12px}.dk-warn{margin:0;border:2px solid #F15A22;background:#FFF4EE;border-radius:12px;padding:10px 12px;line-height:1.9}' +
      '.dk-val{direction:ltr;text-align:left;font-family:ui-monospace,Menlo,Consolas,monospace;font-size:13px;background:#F7F8F9;border:1px solid #ECEEF1;border-radius:10px;padding:10px;word-break:break-all;user-select:all}' +
      '.dk-lbl{font-weight:700;font-size:13.5px}.dk-line{display:grid;gap:6px}.dk-acts{display:flex;gap:8px;flex-wrap:wrap}.dk-acts .btn{flex:1;min-width:130px}' +
      '.dk-qr{display:grid;place-items:center;padding:8px}.dk-left{color:#5B6676;font-size:13px}.dk-err{margin:0;color:#D0402A}';
    d.head.appendChild(s);
  }
  function loadQr() {
    return new Promise(function (ok, bad) {
      if (w.QRCode) { ok(); return; }
      var s = d.createElement('script'); s.src = 'https://cdnjs.cloudflare.com/ajax/libs/qrcodejs/1.0.0/qrcode.min.js';
      s.onload = function () { ok(); }; s.onerror = function () { bad(Error('تعذر تحميل مولد QR')); }; d.head.appendChild(s);
    });
  }
  function close() { if (state.timer) { w.clearInterval(state.timer); state.timer = null; } var b = d.querySelector('[data-dk-pop]'); if (b) b.remove(); d.removeEventListener('keydown', onKey, true); }
  function onKey(e) { if (e.key === 'Escape') { e.preventDefault(); close(); } }
  function pop(title, body) {
    close(); css();
    var b = d.createElement('div'); b.className = 'dk-back'; b.setAttribute('data-dk-pop', '');
    b.innerHTML = '<div class="dk-pop" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><header><h3>' + esc(title) + '</h3><button type="button" class="dk-x" data-dk-x aria-label="قفل">✕</button></header><div class="dk-body">' + body + '</div></div>';
    d.body.appendChild(b);
    b.querySelector('[data-dk-x]').onclick = close;
    b.addEventListener('click', function (e) { if (e.target === b) close(); });
    d.addEventListener('keydown', onKey, true);
    return b;
  }
  function copy(text, btn) {
    var done = function () { btn.textContent = 'اتنسخ ✓'; w.setTimeout(function () { if (btn.isConnected) btn.textContent = 'انسخ'; }, 2000); };
    try { if (w.navigator.clipboard && w.navigator.clipboard.writeText) { w.navigator.clipboard.writeText(text).then(done, function () { btn.textContent = 'انسخه يدوي'; }); return; } } catch (e) { /* fall through */ }
    btn.textContent = 'انسخه يدوي';
  }
  function confirmReveal() {
    var b = pop('عرض مفتاح موبايل فيزيتا',
      '<p class="dk-warn">المفتاح ده بيخلّي موبايل المركز يبعت رسايل فيزيتا للداشبورد. اعرضه بس وانت ماسك موبايل المركز. هيظهر دقيقة واحدة وبعدين هيستخبى لوحده. كل عرض بيتسجّل باسمك ووقته، وبيوصل إشعار لكل السوبر أدمن (3 مرات في اليوم بالكتير).</p>' +
      '<label style="display:flex;gap:8px;align-items:center"><input type="checkbox" data-dk-sure> أنا هحطه على موبايل المركز دلوقتي</label>' +
      '<p class="dk-err" data-dk-err hidden></p>' +
      '<div class="dk-acts"><button type="button" class="btn" data-dk-cancel>رجوع</button><button type="button" class="btn btn-primary" data-dk-go disabled>اعرض</button></div>');
    var sure = b.querySelector('[data-dk-sure]'), go = b.querySelector('[data-dk-go]');
    sure.onchange = function () { go.disabled = !sure.checked; };
    b.querySelector('[data-dk-cancel]').onclick = close;
    go.onclick = function () {
      go.disabled = true; go.textContent = 'بيجيب المفتاح…';
      var c = w.SSMPDDb && w.SSMPDDb.client;
      Promise.resolve(c && c.functions ? c.functions.invoke('vezeeta-sms-key', { body: {} }) : Promise.reject(Error('مفيش اتصال')))
        .then(function (r) {
          if (r && r.data && r.data.ok) { show(r.data); return; }
          var msg = (r && r.data && r.data.error) || '';
          if (!msg && r && r.error && r.error.context && typeof r.error.context.json === 'function') {
            return r.error.context.json().then(function (j) { throw Error((j && j.error) || 'ما قدرتش أجيب المفتاح'); }, function () { throw Error('ما قدرتش أجيب المفتاح'); });
          }
          throw Error(msg || 'ما قدرتش أجيب المفتاح');
        })
        .catch(function (e) { var er = b.querySelector('[data-dk-err]'); if (er) { er.hidden = false; er.textContent = (e && e.message) || 'ما قدرتش أجيب المفتاح'; } go.textContent = 'اعرض'; go.disabled = !sure.checked; });
    };
  }
  function show(k) {
    var b = pop('مفتاح موبايل فيزيتا',
      '<div class="dk-line"><span class="dk-lbl">Headers — الصقه في خانة Headers في البرنامج</span><div class="dk-val" data-dk-headers>' + esc(k.headers_line) + '</div>' +
      '<div class="dk-acts"><button type="button" class="btn btn-primary" data-dk-copy="headers">انسخ</button></div></div>' +
      '<div class="dk-line"><span class="dk-lbl">Webhook URL</span><div class="dk-val" data-dk-url>' + esc(k.webhook_url) + '</div>' +
      '<div class="dk-acts"><button type="button" class="btn" data-dk-copy="url">انسخ</button></div></div>' +
      '<div class="dk-qr" data-dk-qr aria-label="QR لسطر Headers"></div>' +
      '<p class="dk-left" data-dk-left></p>');
    b.querySelector('[data-dk-copy="headers"]').onclick = function () { copy(k.headers_line, this); };
    b.querySelector('[data-dk-copy="url"]').onclick = function () { copy(k.webhook_url, this); };
    loadQr().then(function () { var q = b.querySelector('[data-dk-qr]'); if (q && w.QRCode) new w.QRCode(q, { text: k.headers_line, width: 200, height: 200, correctLevel: w.QRCode.CorrectLevel.M }); })
      .catch(function (e) { var q = b.querySelector('[data-dk-qr]'); if (q) q.textContent = e.message; });
    state.until = Date.now() + (k.seconds || SECS) * 1000;
    var tick = function () {
      var s = Math.max(0, Math.ceil((state.until - Date.now()) / 1000)), el = b.querySelector('[data-dk-left]');
      if (s <= 0) { close(); return; }
      if (el) el.textContent = 'هيستخبى بعد ' + s + ' ثانية' + (k.left_today != null ? ' · فاضل لك النهارده ' + k.left_today + ' عرض' : '');
    };
    tick(); state.timer = w.setInterval(tick, 1000);
  }
  function card() {
    css();
    var el = d.createElement('div'); el.className = 'dk-card'; el.id = 'admin-device-keys';
    el.innerHTML = '<h3>مفاتيح الأجهزة</h3><div class="dk-row"><span class="dk-t"><b>مفتاح موبايل فيزيتا</b><br><small>للبرنامج اللي على موبايل المركز وبيبعت رسايل فيزيتا للداشبورد. بيتعرض دقيقة واحدة، وكل عرض بيتسجّل.</small></span>' +
      '<button type="button" class="btn" data-dk-open>اعرض المفتاح</button></div>';
    el.querySelector('[data-dk-open]').onclick = confirmReveal;
    return el;
  }
  function mount(container) {
    if (!isSuper() || !container || container.querySelector('#admin-device-keys')) return false;
    var anchor = container.querySelector('#admin-claude-controls') || container.querySelector('#admin-add-user');
    if (!anchor) return false;
    anchor.insertAdjacentElement(anchor.id === 'admin-add-user' ? 'beforebegin' : 'afterend', card());
    return true;
  }
  function hook() {
    var A = w.SSMPDRenderAdmin; if (!A || A.__deviceKeys || typeof A.render !== 'function') return !!(A && A.__deviceKeys);
    var orig = A.render;
    A.render = function (container) {
      var r = orig.apply(this, arguments), n = 0;
      (function look() { if (mount(container) || ++n > 60) return; w.setTimeout(look, 150); })();
      return r;
    };
    A.__deviceKeys = true; return true;
  }
  if (!hook()) d.addEventListener('DOMContentLoaded', hook);
  w.SSMPDDeviceKeys = { mount: mount, confirmReveal: confirmReveal, show: show, close: close, hook: hook };
})(window, document);
