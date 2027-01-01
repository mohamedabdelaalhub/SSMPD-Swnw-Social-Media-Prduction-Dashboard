/* «طلب النواقص»: the window of the head nurse (staff request 63; docs/SWNW-CALM-STYLE.md). Items and quantities only: no supplier, no price. The store's manager approves it
   in «للمراجعة النهاردة» or in «طلب مستلزمات». Everything goes through public.inventory_missing (20261228130000), which decides who may ask and from which stores.
   Opened from inventory-supplies.js, loaded on the first press: SSMPDMissingItems.open({ done: fn }). */
(function (w, d) {
  'use strict';
  if (w.SSMPDMissingItems) return;
  var NEEDED = [['today', 'اليوم'], ['week', 'خلال أسبوع'], ['normal', 'عادي']], MANY = 20, MAX = 30;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function latin(v) { return String(v || '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).replace(/٫/g, '.').trim(); }
  function norm(v) { return latin(v).toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
  function token() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return Math.floor(Math.random() * 16).toString(16); }); }
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function icon(act, k, label, v) { return '<button type="button" class="calm-icon-btn" data-mi="' + act + '"' + (v != null ? ' data-v="' + esc(v) + '"' : '') + ' aria-label="' + esc(label) + '">' + svg(k) + '</button>'; }

  function open(o) {
    o = o || {};
    var host = d.createElement('div'), dlg = d.createElement('dialog'), stores = null, f = { token: token(), store: '', lines: [], needed: 'normal', note: '', q: '', adding: false, busy: false, err: '' }, broken = '';
    host.className = 'calm calm-one mi'; host.dir = 'rtl'; dlg.className = 'calm-dlg'; dlg.setAttribute('aria-label', 'طلب النواقص'); host.appendChild(dlg); d.body.appendChild(host);
    function call(action, p) { var c = w.SSMPDDb && w.SSMPDDb.client; return Promise.resolve(c ? c.rpc('inventory_missing', { p_action: action, p: p || {} }) : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }); }
    function say(e, plain) { if (w.console) w.console.warn('inventory_missing', e); return /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : plain; }
    function close() { if (dlg.open && dlg.close) dlg.close(); else host.remove(); }
    function store() { return stores.filter(function (s) { return s.id === f.store; })[0]; }
    function item(id) { return store().items.filter(function (i) { return i.id === id; })[0]; }
    function left(i) { return (Number(i.left) > 0 ? 'المتبقي ' + num(i.left) + ' ' + esc(i.unit) : '<em>نفد</em>') + (Number(i.minimum) > 0 ? ' · الحد الأدنى ' + num(i.minimum) : ''); }
    function options() {
      var q = norm(f.q), list = store().items.filter(function (i) { return !f.lines.some(function (l) { return l.item === i.id; }) && (!q || norm(i.name).indexOf(q) >= 0); });
      return list.length ? list.slice(0, MANY).map(function (i) { return '<button type="button" data-mi="pick" data-v="' + esc(i.id) + '"><b>' + esc(i.name) + '</b><span>' + left(i) + '</span></button>'; }).join('') + (list.length > MANY ? '<p>و' + num(list.length - MANY) + ' أصناف أخرى. اكتب جزءًا من الاسم.</p>' : '') : '<p>لا يوجد صنف بهذا الاسم.</p>';
    }
    function form() {
      return (stores.length > 1 ? '<label>المخزن<select class="calm-input" name="store">' + stores.map(function (s) { return '<option value="' + esc(s.id) + '"' + (s.id === f.store ? ' selected' : '') + '>' + esc(s.name) + '</option>'; }).join('') + '</select></label>' : '<p>' + esc(store().name) + '</p>') +
        (f.lines.length ? '<div>' + f.lines.map(function (l, n) { var i = item(l.item); return '<div class="mi-r"><div><h4>' + esc(i.name) + '</h4><p>' + left(i) + '</p></div><span class="mi-st"><button type="button" data-mi="less" data-v="' + n + '" aria-label="تقليل">−</button><input data-mi-qty="' + n + '" inputmode="decimal" autocomplete="off" aria-label="كمية ' + esc(i.name) + '" value="' + esc(l.quantity) + '"><button type="button" data-mi="plus" data-v="' + n + '" aria-label="زيادة">+</button></span>' + icon('drop', 'x', 'حذف ' + i.name, n) + '</div>'; }).join('') + '</div>' : '') +
        (f.adding || !f.lines.length ? '<div><label class="calm-search">' + svg('find') + '<input name="q" type="search" autocomplete="off" placeholder="اسم الصنف الناقص" aria-label="اسم الصنف الناقص" value="' + esc(f.q) + '"></label><div class="mi-opts" data-mi-opts>' + options() + '</div></div>' : f.lines.length < MAX ? '<button type="button" class="mi-add" data-mi="add">+ إضافة صنف</button>' : '') +
        '<div class="mi-when" role="group" aria-label="موعد الاحتياج"><span>موعد الاحتياج</span><div>' + NEEDED.map(function (x) { return '<button type="button" data-mi="when" data-v="' + x[0] + '" aria-pressed="' + (x[0] === f.needed) + '">' + x[1] + '</button>'; }).join('') + '</div></div>' +
        '<label>ملاحظة (اختياري)<input class="calm-input" name="note" maxlength="500" autocomplete="off" value="' + esc(f.note) + '"></label><p>يُرسل الطلب إلى مدير المخزن للموافقة. تحدد الحسابات المورد والسعر.</p><p class="mi-err" role="alert" data-mi-err>' + esc(f.err) + '</p>';
    }
    function paint() {
      var ok = stores && stores.length, body = broken ? '<p role="alert">' + esc(broken) + '</p>' : !stores ? '<p role="status">جارٍ التحميل…</p>' : !ok ? '<p>لا يوجد مخزن متاح لطلباتك. يحدده السوبر أدمن من «طلب المستلزمات» في صلاحيات حسابك.</p>' : form();
      dlg.innerHTML = '<form novalidate><div class="calm-dlg-h">' + icon('close', 'back', 'رجوع') + '<h3>طلب النواقص</h3>' + icon('close', 'x', 'قفل') + '</div><div class="calm-dlg-b">' + body + '</div><div class="calm-dlg-f">' +
        (broken ? '<button type="button" class="calm-btn primary" data-mi="retry">إعادة المحاولة</button>' : ok ? '<button type="submit" class="calm-btn primary"' + (f.busy ? ' disabled' : '') + '>' + (f.busy ? 'جارٍ الإرسال…' : 'إرسال الطلب') + '</button>' : '') + '<button type="button" class="calm-btn outline" data-mi="close">إلغاء</button></div></form>';
    }
    function fail(t) { f.err = t; var x = dlg.querySelector('[data-mi-err]'); if (x) x.textContent = t; }
    function step(n, by) { var l = f.lines[n], v = (Number(latin(l.quantity)) || 0) + by; if (v <= 0) return; l.quantity = String(Math.round(v * 1000) / 1000); dlg.querySelector('[data-mi-qty="' + n + '"]').value = l.quantity; fail(''); }
    function load() { broken = ''; stores = null; paint(); return call('context').then(function (v) { stores = v.stores; f.store = stores.length ? stores[0].id : ''; }, function (e) { broken = say(e, 'تعذر الاتصال بالخادم. لم يتم إرسال أي طلب.'); }).then(paint); }
    function send() {
      var bad = !f.lines.length ? 'يرجى إضافة صنف واحد على الأقل' : ''; f.lines.forEach(function (l) { var q = Number(latin(l.quantity)); if (!bad && (!(q > 0) || q > 1000000 || Math.abs(q * 1000 - Math.round(q * 1000)) > 1e-6)) bad = 'يرجى مراجعة كمية ' + item(l.item).name; });
      if (bad || f.busy) { if (bad) fail(bad); return; }
      f.busy = true; f.err = ''; paint();
      // the token stays the same until it is sent: pressing again after a cut connection never makes a second request
      call('create', { token: f.token, store: f.store, needed: f.needed, note: f.note.trim(), lines: f.lines.map(function (l) { return { item: l.item, quantity: Number(latin(l.quantity)) }; }) }).then(function () {
        if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show('تم إرسال الطلب إلى مدير المخزن', 'success'); close(); if (o.done) o.done();
      }, function (e) { f.busy = false; f.err = say(e, 'انقطع الاتصال. البيانات محفوظة في الشاشة. اضغط «إرسال الطلب» مرة أخرى.'); paint(); });
    }
    dlg.addEventListener('close', function () { host.remove(); });
    dlg.addEventListener('click', function (e) {
      if (e.target === dlg) { close(); return; }
      var b = e.target.closest('[data-mi]'); if (!b) return; var k = b.dataset.mi, v = b.dataset.v;
      if (k === 'close') close(); else if (k === 'retry') load(); else if (f.busy) return;
      else if (k === 'pick') { f.lines.push({ item: v, quantity: '1' }); f.adding = false; f.q = ''; f.err = ''; paint(); }
      else if (k === 'add') { f.adding = true; paint(); dlg.querySelector('[name="q"]').focus(); }
      else if (k === 'drop') { f.lines.splice(Number(v), 1); f.err = ''; paint(); }
      else if (k === 'less') step(Number(v), -1); else if (k === 'plus') step(Number(v), 1);
      else if (k === 'when') { f.needed = v; b.parentNode.querySelectorAll('button').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); }); }
    });
    dlg.addEventListener('input', function (e) { var t = e.target; if (t.name === 'q') { f.q = t.value; dlg.querySelector('[data-mi-opts]').innerHTML = options(); } else if (t.name === 'note') f.note = t.value; else if (t.dataset.miQty) { if (/[٠-٩٫]/.test(t.value)) t.value = latin(t.value); f.lines[Number(t.dataset.miQty)].quantity = t.value; fail(''); } });
    // the same items exist in every store; what is left there does not, so the rows are written again
    dlg.addEventListener('change', function (e) { if (e.target.name === 'store') { f.store = e.target.value; paint(); } });
    dlg.addEventListener('submit', function (e) { e.preventDefault(); send(); });
    paint(); if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', '');
    return load();
  }
  w.SSMPDMissingItems = { open: open };
})(window, document);
