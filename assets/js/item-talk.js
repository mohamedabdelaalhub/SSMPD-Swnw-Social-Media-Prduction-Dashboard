/* The conversation of ONE question or ONE «طلب تعديل», and the people the owner added to it (owner 2026-12-26; help 'item-comments'). Loaded by the windows that need it.
   - A comment is neither an answer nor an approval and changes no state. It cannot be edited or erased after it is sent.
   - «ضيف شخص» / «شيل» are drawn for the deciding account only; the server refuses anybody else (migration 20261226130000).
   - Use: put <div data-itk="request:<id>"></div> in the page, then SSMPDTalk.fill(root, { 'request:<id>': { talk, people, decider, can } }, after). opts.only = 'people' draws no comments.
     What is being written stays through a redraw, per item. after() = read again.
   - files: true = a comment under a request may carry pictures and files (request-files.js, migration 20261229830000): the button beside the box, or drop / paste on the box.
     A comment sent already brings its own files (talk[].files); they are drawn under its words. */
(function (w, d) {
  'use strict';
  if (w.SSMPDTalk) return;
  var M = {}, names = null;   /* M: item → { com, key, sig, pick, q, err, busy, files, draw, item }; names: whom the owner may add */
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) { var c = w.SSMPDDb && w.SSMPDDb.client; return c && c.rpc ? late(c.rpc(n, a || {})).then(function (r) { if (r.error) throw new Error(/[\u0600-\u06ff]/.test(r.error.message) ? r.error.message : ''); return r.data; }) : Promise.reject(new Error('')); }
  /* no answer in 20 seconds: the box works again with its words; the same words keep their key, so the server takes them once */
  function late(p, ms) { return new Promise(function (ok, no) { var t = w.setTimeout(function () { no(new Error('')); }, ms || 20000); Promise.resolve(p).then(function (v) { w.clearTimeout(t); ok(v); }, function (e) { w.clearTimeout(t); no(e); }); }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآٱ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064b-\u0652\u0640]/g, ''); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function who(m, me) { return m.by === 'claude' ? 'الدعم الفني' : m.by === 'me' ? 'إنت' : m.by === 'owner' ? (me ? 'إنت' : 'المدير') : m.name; }
  function mem(k) { return M[k] || (M[k] = { com: '', key: '', sig: '', pick: false, q: '', err: '', busy: false }); }
  /* the files chosen for the next comment */
  function chosen(x) { return x.files || (x.files = w.SSMPDFiles ? w.SSMPDFiles.list() : null); }
  function count(x) { return x.files ? x.files.items.length : 0; }
  function ready(x) { return !x.busy && !(x.files && x.files.wait) && !!(x.com.trim() || count(x)); }
  function listed(x) { var L = x.files; return !!(L && (L.items.length || L.bad.length || L.err || L.wait)); }
  var CLIP = '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 11.5l-8.2 8.2a5 5 0 0 1-7.1-7.1l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7l-8.5 8.5a1.7 1.7 0 0 1-2.4-2.4l7.8-7.8"></path></svg>';
  function picks(x, i) {
    if (!names) return '<p class="itk-p">بيحمّل…</p>'; var q = norm(x.q.trim()), had = (i.people || []).map(function (p) { return p.id; });
    var l = names.filter(function (p) { return had.indexOf(p.id) < 0 && (!q || norm(p.name).indexOf(q) >= 0); });
    return l.length ? '<ul>' + l.slice(0, 8).map(function (p) { return '<li><button type="button" data-i-add="' + esc(p.id) + '"' + (x.busy ? ' disabled' : '') + '>' + esc(p.name) + '</button></li>'; }).join('') + '</ul>' + (l.length > 8 ? '<p class="itk-p">وفيه ' + (l.length - 8) + ' كمان. اكتب الاسم.</p>' : '') : '<p class="itk-p">مفيش حد بالاسم ده.</p>';
  }
  function html(k, i, o) {
    var x = mem(k), t = i.talk || [], p = i.people || [], only = o.only === 'people', what = k.indexOf('request:') === 0 ? 'الطلب' : 'السؤال';
    var h = '<div class="itk-h"><b>' + (only ? 'مين كمان شايف السؤال' : 'التعليقات' + (t.length ? ' <small>' + t.length + '</small>' : '')) + '</b>' + (i.decider && !x.pick ? '<button type="button" class="itk-q" data-i-pick>ضيف شخص</button>' : '') + '</div>';
    if (i.decider && x.pick) h += '<div class="itk-o"><p class="itk-p">هيشوف ' + what + ' ده ومحادثته ومرفقاته بس، ويقدر يعلّق. مش هيشوف قرارك.</p><input type="search" data-i-q aria-label="اسم الشخص" placeholder="اكتب اسم الشخص" value="' + esc(x.q) + '"><div data-i-l>' + picks(x, i) + '</div><button type="button" class="itk-q" data-i-pick>إلغاء</button></div>';
    if (p.length) h += '<p class="itk-p">' + (i.decider ? 'إنت ضفت' : 'مضاف للتعليق') + ': ' + p.map(function (a) { return '<span>' + esc(a.name) + (i.decider ? ' <button type="button" class="itk-q" data-i-rm="' + esc(a.id) + '" aria-label="شيل ' + esc(a.name) + '"' + (x.busy ? ' disabled' : '') + '>شيل</button>' : '') + '</span>'; }).join('، ') + '</p>';
    if (!only && t.length) h += '<ul class="itk-m">' + t.map(function (m) { return '<li><small><b>' + esc(who(m, i.decider)) + '</b> · ' + esc(when(m.at)) + '</small><p>' + esc(m.text) + '</p>' + (m.files && w.SSMPDFiles ? w.SSMPDFiles.sent(m.files) : '') + '</li>'; }).join('') + '</ul>';
    if (!only && x.told && t.length && t[t.length - 1].by === 'me' && w.SSMPDModRequest && w.SSMPDModRequest.WORDS) h += '<p class="sup-told" data-sup-told role="status">' + w.SSMPDModRequest.WORDS.told + '</p>';
    var add = !!(i.files && w.SSMPDFiles), L = x.files;
    if (!only && i.can) h += '<div class="itk-f" data-fdp-skip>' + (add && !listed(x) ? '<button type="button" class="itk-a" data-i-clip aria-label="إرفاق صورة أو ملف" title="إرفاق صورة أو ملف"' + (x.busy ? ' disabled' : '') + '>' + CLIP + '</button><input type="file" multiple hidden data-i-file accept=".pdf,.xlsx,.xls,.csv,.docx,.doc,.png,.jpg,.jpeg" aria-label="إرفاق صورة أو ملف">' : '') + '<textarea rows="1" data-i-com aria-label="تعليق" placeholder="اكتب تعليق…"' + (x.busy ? ' disabled' : '') + '>' + esc(x.com) + '</textarea><button type="button" class="itk-s" data-i-send' + (ready(x) ? '' : ' disabled') + '>علّق</button></div>' + (listed(x) ? '<div data-fdp-skip>' + w.SSMPDFiles.html(L, k, add ? w.SSMPDFiles.COUNT : 0, { busy: x.busy }) + '</div>' : '');
    else if (!only && i.can === false) h += '<p class="itk-p" data-i-ro>هذا الحساب للاطلاع فقط، ولا يمكن التعليق منه.</p>';
    return h + (x.err ? '<p class="itk-e" role="alert">' + esc(x.err) + '</p>' : '');
  }
  function mount(el, k, i, o, after) {
    var x = mem(k), kind = k.split(':')[0], id = k.slice(kind.length + 1);
    function draw() { el.innerHTML = html(k, i, o); var t = x.com && el.querySelector('[data-i-com]'); if (t && t.scrollHeight) t.style.height = t.scrollHeight + 2 + 'px'; if (w.SSMPDTyping) w.SSMPDTyping.put(el); }   /* as tall as its words */
    /* sending files takes time, and the window may be drawn again meanwhile: what is on the screen NOW is told, not only the place the press came from */
    function show() { draw(); if (x.draw !== draw) x.draw(); }
    function call(job, done) { if (x.busy) return; x.busy = true; x.err = ''; draw(); return job().then(function (r) { x.busy = false; done(r, x.item); show(); if (after) return after(); }, function (e) { x.busy = false; x.err = e.shown ? '' : e.message || 'النت اتقطع. اللي كتبته لسه موجود، جرّب تاني.'; show(); }); }
    x.draw = draw; x.item = i; el.className = 'itk'; draw();
    /* a chosen file redraws the box: the words and the cursor stay */
    function paint() { var H = w.SSMPDModRequest && w.SSMPDModRequest.hold; if (H && el.isConnected) H(el, draw); else draw(); if (x.draw !== draw) x.draw(); }
    function take(files) { if (!x.busy && i.can && i.files && w.SSMPDFiles && files.length) w.SSMPDFiles.pick(chosen(x), files, w.SSMPDFiles.COUNT, paint); }
    /* the bar of the upload moves in the box that is on the screen */
    function seen() { return [].filter.call(d.querySelectorAll('[data-itk]'), function (n) { return n.getAttribute('data-itk') === k; }).pop() || el; }
    var live = { querySelector: function (s) { return seen().querySelector(s); }, querySelectorAll: function (s) { return seen().querySelectorAll(s); } };
    function send() {
      if (!ready(x)) return; var t = x.com.trim(), F = w.SSMPDFiles, items = count(x) ? x.files.items : [], sig = [t].concat(items.map(function (f) { return f.id || (f.id = uuid()); })).join('|');
      if (x.sig !== sig) { x.sig = sig; x.key = uuid(); }   /* the same words and files tried again keep their key: the server takes them once */
      var a = kind === 'request' ? { p_id: id, p_key: x.key, p_text: t } : { p_id: id, p_key: x.key, p_kind: 'comment', p_text: t };
      return call(function () {
        if (!items.length) return rpc(kind === 'request' ? 'modification_request_comment' : 'claude_question_message', a);
        return late(F.send(x.files, w.SSMPDAuth.currentAdmin.id, live), 300000).then(function (p) { a.p_files = p; return rpc('modification_request_comment_files', a); });
      }, function (m, now) {
        var c = { id: m, kind: 'comment', by: 'me', at: new Date().toISOString(), text: t || 'ملف مرفق' }; if (items.length) c.files = items.map(function (f) { return { path: f.path, name: f.name, size: f.file.size }; });
        if (!(now.talk || []).some(function (y) { return y.id === m; })) now.talk = (now.talk || []).concat(c);   /* the list may have come back first */
        x.com = ''; x.sig = ''; x.files = null; x.told = true;
      });
    }
    el.onclick = function (e) {
      var b = e.target.closest('button'); if (!b || b.disabled) return; e.stopPropagation();
      if (b.hasAttribute('data-i-pick')) { x.pick = !x.pick; x.q = ''; x.err = ''; draw(); var f = el.querySelector(x.pick ? '[data-i-q]' : '[data-i-pick]'); if (f) f.focus(); if (x.pick) rpc('claude_people_options').then(function (r) { names = r || []; if (x.pick) { var l = el.querySelector('[data-i-l]'); if (l) l.innerHTML = picks(x, i); } }, function (z) { x.pick = false; x.err = z.message || 'الأسماء ما اتحمّلتش. جرّب تاني.'; draw(); }); }
      else if (b.hasAttribute('data-i-add') || b.hasAttribute('data-i-rm')) { var on = b.hasAttribute('data-i-add'); var set = { p_kind: kind, p_id: id, p_admin: b.getAttribute(on ? 'data-i-add' : 'data-i-rm'), p_on: on }; call(function () { return rpc('claude_person_set', set); }, function (r, now) { now.people = r; x.pick = false; }); }
      else if (b.hasAttribute('data-i-send') || b.hasAttribute('data-rf-retry')) send();
      else if (b.hasAttribute('data-i-clip')) el.querySelector('[data-i-file]').click();
      else if (b.hasAttribute('data-rf-again')) el.querySelector('[data-rf-file]').click();
      else if (b.hasAttribute('data-rf-x')) { x.files.items.splice(+b.getAttribute('data-rf-x'), 1); x.files.err = ''; draw(); }
      else if (b.hasAttribute('data-rf-open')) w.SSMPDFiles.open(b);
    };
    el.onchange = function (e) { var t = e.target; if (t.type !== 'file') return; e.stopPropagation(); take([].slice.call(t.files || [])); };
    el.onpaste = function (e) { var f = e.clipboardData && e.clipboardData.files; if (!f || !f.length || !i.files || !e.target.closest('.itk-f')) return; e.preventDefault(); e.stopPropagation(); take([].slice.call(f)); };
    el.ondragover = function (e) { if (i.can && i.files && e.dataTransfer && [].indexOf.call(e.dataTransfer.types || [], 'Files') >= 0) e.preventDefault(); };
    el.ondrop = function (e) { var f = e.dataTransfer && e.dataTransfer.files; if (!i.can || !i.files || !f || !f.length) return; e.preventDefault(); e.stopPropagation(); take([].slice.call(f)); };
    el.oninput = function (e) {
      var t = e.target; e.stopPropagation();
      if (t.hasAttribute('data-i-com')) { x.com = t.value; t.style.height = 'auto'; t.style.height = t.scrollHeight + 2 + 'px'; el.querySelector('[data-i-send]').disabled = !ready(x); }
      if (t.hasAttribute('data-i-q')) { x.q = t.value; el.querySelector('[data-i-l]').innerHTML = picks(x, i); }
    };
  }
  function fill(root, data, after, opts) { [].forEach.call(root.querySelectorAll('[data-itk]'), function (el) { var k = el.getAttribute('data-itk'); if (data[k]) mount(el, k, data[k], opts || {}, after); }); }
  /* something is being written or chosen in this window: do not redraw it under his hands */
  function writing() { var a = d.activeElement; return !!(a && a.closest && a.closest('.itk') && /^(TEXTAREA|INPUT)$/.test(a.tagName)); }
  w.SSMPDTalk = { fill: fill, writing: writing, css: function () { return w.SSMPDLazy.css('assets/css/item-talk.css?v=h-9589fde08275'); } };
})(window, document);
