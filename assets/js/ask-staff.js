/* «كلود بيسألك» (owner approved the picture 2026-12-24; help 'claude-asks'): a short question from Claude to one employee, answered here.
   - Loaded only when the person has something to see (modification-request.js asks the server and then loads this file).
   - The card: under the tabs on the first screen the person lands on (and on «الرئيسية»), only while a question waits.
   - The window: ready answers, details, a photo (made small on the phone first), «ابعت الرد»; a ready answer is chosen, said clearly
     («هيتبعت: …») and sent with ONE press. The answer can be corrected until the question is closed.
   - The owner's list: everybody's questions, the answers and since when each waits. Read only.
   Server: claude_questions / _seen / _answer / _all (20261224290000). An answer runs nothing anywhere. */
(function (w, d) {
  'use strict';
  if (w.SSMPDAsk) return;
  var BUCKET = 'modification-requests', MAX = 2 * 1024 * 1024;
  var S = { data: null, all: null, view: 'mine', hist: [], pop: null, drafts: {}, busy: '', err: '', errId: '', done: {}, edit: '', landing: null, extra: null, from: null }, card = null, obs = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? Promise.resolve(c.rpc(n, a || {})).then(function (r) { if (r.error) throw new Error(r.error.message || 'حصل خطأ'); return r.data; }) : Promise.reject(new Error('مفيش اتصال بالسيرفر')); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function ago(v) {
    var m = Math.max(0, Math.floor((Date.now() - Date.parse(v)) / 60000)), h = Math.floor(m / 60), day = Math.floor(h / 24);
    function n(x, one, two, few, many) { return x === 1 ? one : x === 2 ? two : x + ' ' + (x <= 10 ? few : many); }
    return m < 1 ? 'دلوقتي' : 'من ' + (h < 1 ? n(m, 'دقيقة', 'دقيقتين', 'دقايق', 'دقيقة') : day < 1 ? n(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : n(day, 'يوم', 'يومين', 'أيام', 'يوم'));
  }
  function open_() { return S.data && S.data.open || []; }
  function title(n) { return n === 1 ? 'سؤال' : n === 2 ? 'سؤالين' : n + (n <= 10 ? ' أسئلة' : ' سؤال'); }
  function find(id) { return open_().concat(S.data && S.data.answered || []).filter(function (q) { return q.id === id; })[0]; }
  function draft(q) { return S.drafts[q.id] || (S.drafts[q.id] = { choice: q.answer_choice || '', text: q.answer_text || '', path: q.photo_path || '', file: null, more: false }); }

  /* ---------- the card on the first screen ---------- */
  function tabNow() { var b = d.querySelector('#tabs-bar .tab-btn.active'); return b ? b.getAttribute('data-tab') : ''; }
  function paintCard() {
    var host = d.getElementById('view-container'), n = open_().length, t = tabNow();
    if (S.landing === null && t) S.landing = t;
    if (!n) S.extra = null;
    if (!host || !n || (t && t !== S.landing && t !== 'home' && t !== S.extra)) { if (card) { card.remove(); card = null; } return; }
    if (!card || !card.isConnected) {
      card = d.createElement('section'); card.className = 'ask-card'; card.setAttribute('data-ask-card', ''); card.setAttribute('aria-label', 'كلود بيسألك');
      card.innerHTML = '<div><b data-ask-n></b><span>الإجابة بضغطة، ومن غير تليفون</span></div><button type="button" class="btn btn-primary" data-ask-open>افتح الأسئلة</button>';
      card.querySelector('[data-ask-open]').onclick = function () { openWindow('mine'); };
      host.parentNode.insertBefore(card, host);
    }
    var b = card.querySelector('[data-ask-n]'), txt = 'كلود بيسألك — ' + title(n); if (b.textContent !== txt) b.textContent = txt;
  }
  function watch() {
    var bar = d.getElementById('tabs-bar'); if (!bar || !w.MutationObserver || bar.__ask) return;
    bar.__ask = true; if (obs) obs.disconnect(); obs = new w.MutationObserver(paintCard); obs.observe(bar, { attributes: true, attributeFilter: ['class'], subtree: true, childList: true });
  }

  /* ---------- the window ---------- */
  function ensure() {
    if (S.pop && S.pop.isConnected) return S.pop;
    var p = S.pop = d.createElement('div'); p.className = 'mr-pop ask-pop'; p.hidden = true;
    p.innerHTML = '<div class="mr-panel" role="dialog" aria-modal="true" aria-label="كلود بيسألك" tabindex="-1" data-ask-panel></div>';
    p.addEventListener('click', function (e) { if (e.target === p) close(); });
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } else if ((e.key === 'Enter' || e.key === ' ') && e.target.matches('.ask-file')) { e.preventDefault(); e.target.querySelector('input').click(); } });
    var x = p.firstChild; x.addEventListener('click', onClick);
    x.addEventListener('input', function (e) { if (e.target.hasAttribute('data-ask-text')) { var q = find(e.target.getAttribute('data-ask-text')); if (q) { draft(q).text = e.target.value.slice(0, 1000); sendState(q); } } });
    x.addEventListener('change', function (e) { var t = e.target; if (t.hasAttribute('data-ask-file')) { var q = find(t.getAttribute('data-ask-file')); if (q && t.files && t.files[0]) pick(q, t.files[0]); } });
    d.body.appendChild(p); return p;
  }
  function panel() { return ensure().firstChild; }
  function close() { if (!S.pop || S.pop.hidden) return; S.pop.hidden = true; S.hist = []; if (S.from && S.from.isConnected && S.from.focus) S.from.focus(); }
  function openWindow(v) {
    S.view = v || 'mine'; S.hist = []; S.err = ''; S.done = {}; S.edit = ''; S.from = d.activeElement; ensure().hidden = false; paint(); panel().focus();
    return load();
  }
  function load() {
    var go = S.view === 'all' ? rpc('claude_questions_all').then(function (r) { S.all = r; }) : rpc('claude_questions').then(function (r) { S.data = r; if (w.SSMPDModRequest && w.SSMPDModRequest.askSet) w.SSMPDModRequest.askSet(r); if (open_().length) rpc('claude_questions_seen').catch(function () {}); });
    return go.then(function () { S.err = ''; }, function (e) { S.err = e.message; S.errId = ''; }).then(function () { paint(); paintCard(); });
  }
  function head() {
    var own = S.view === 'all' || S.data && S.data.is_owner;
    return '<div class="mr-head">' + (S.hist.length ? '<button type="button" class="mr-x" data-ask-back aria-label="رجوع" title="رجوع">→</button>' : '') + '<h3>' + (S.view === 'all' ? 'أسئلة كلود' : 'كلود بيسألك') + '</h3><button type="button" class="mr-x" data-ask-close aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      (own ? '<div class="mr-tabs"><button type="button" class="mr-tab' + (S.view === 'all' ? ' on' : '') + '" data-ask-go="all">كل الأسئلة</button><button type="button" class="mr-tab' + (S.view === 'mine' ? ' on' : '') + '" data-ask-go="mine">أسئلة ليا</button></div>' : '') +
      (S.err && !S.errId ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '');
  }
  function answerText(q) { return [q.answer_choice, q.answer_text].filter(Boolean).join(' — ') || (q.photo_path ? 'صورة' : ''); }
  /* the question with its answer form; big: details and photo are shown at once, otherwise behind «اكتب تفاصيل» */
  function form(q, big) {
    var x = draft(q), id = esc(q.id), busy = S.busy === q.id, more = big || x.more || !q.choices.length || x.text || x.file || x.path;
    var h = '<article class="ask-q" data-ask-q="' + id + '"><span class="ask-pill wait">' + (q.status === 'new' ? 'مستني ردك' : 'بتعدّل ردك') + '</span><p class="ask-t">' + esc(q.body) + '</p>' + (q.why ? '<p class="ask-s">' + esc(q.why) + '</p>' : '');
    if (q.choices.length) h += '<div class="ask-ch" role="group" aria-label="ردود جاهزة">' + q.choices.map(function (c, i) { var on = x.choice === c; return '<button type="button" class="ask-c' + (on ? ' on' : '') + '" data-ask-choice="' + i + '" data-id="' + id + '" aria-pressed="' + on + '"' + (busy ? ' disabled' : '') + '>' + (on ? '✓ ' : '') + esc(c) + '</button>'; }).join('') + '</div>';
    if (more) h += '<textarea class="ask-in" data-ask-text="' + id + '" rows="3" maxlength="1000" aria-label="اكتب تفاصيل لو تحب…" placeholder="' + (q.choices.length ? 'اكتب تفاصيل لو تحب…' : 'اكتب ردك هنا…') + '"' + (busy ? ' disabled' : '') + '>' + esc(x.text) + '</textarea>';
    else h += '<button type="button" class="mr-link" data-ask-more data-id="' + id + '">' + (q.allow_photo ? 'اكتب تفاصيل أو ضيف صورة' : 'اكتب تفاصيل') + '</button>';
    if (more && q.allow_photo && (x.file || x.path)) h += '<div class="mr-chip">📎 ' + (x.file ? 'الصورة جاهزة' : 'صورتك المتسجّلة') + ' <button type="button" class="mr-link" data-ask-nofile data-id="' + id + '">شيل الصورة</button></div>';
    h += '<p class="ask-sure" data-ask-sure role="status"></p>' + (S.err && S.errId === q.id ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '') + '<div class="ask-do">' +
      (more && q.allow_photo && !x.file && !x.path ? '<label class="btn ghost ask-file" tabindex="0" role="button">صوّر / اختار ملف<input type="file" accept="image/*" data-ask-file="' + id + '" aria-label="صوّر / اختار ملف"' + (busy ? ' disabled' : '') + '></label>' : '') +
      '<button type="button" class="btn btn-primary" data-ask-send data-id="' + id + '">' + (busy ? 'بيتبعت…' : 'ابعت الرد') + '</button>' + (q.status !== 'new' ? '<button type="button" class="btn ghost" data-ask-cancel data-id="' + id + '">رجوع</button>' : '') + '</div></article>';
    return h;
  }
  function ready(q) { var x = draft(q); return !!(x.choice || x.text.trim() || x.file || x.path); }
  function sendState(q) {
    var el = panel().querySelector('[data-ask-q="' + q.id + '"]'); if (!el) return;
    var b = el.querySelector('[data-ask-send]'), s = el.querySelector('[data-ask-sure]'), x = draft(q), ok = ready(q);
    b.disabled = !ok || !!S.busy; b.hidden = !ok && !el.querySelector('textarea');
    s.textContent = !ok ? '' : 'هيتبعت: ' + [x.choice ? '«' + x.choice + '»' : '', x.text.trim() ? 'كلامك' : '', x.file || x.path ? 'الصورة' : ''].filter(Boolean).join(' + ');
  }
  function mine() {
    var qs = open_(), done = S.data && S.data.answered || [];
    if (!S.data) return S.err ? '' : '<p class="mr-hint">بيحمّل…</p>';
    var h = qs.length ? qs.map(function (q, i) { return form(q, i === 0); }).join('') : '<p class="mr-empty">مفيش أسئلة مستنياك دلوقتي ✓</p>';
    if (done.length) h += '<h4 class="ask-h">ردودك الأخيرة</h4>' + done.map(function (q) {
      if (S.edit === q.id && q.status === 'answered') return form(q, true);
      return '<article class="ask-q" data-ask-done="' + esc(q.id) + '"><span class="ask-pill ok">' + (q.status === 'closed' ? 'اتقفل' : S.done[q.id] ? 'وصل، شكرًا ✓' : 'اترد') + '</span><p class="ask-t">' + esc(q.body) + '</p><p class="ask-s">ردك: ' + esc(answerText(q)) + (q.photo_path && answerText(q) !== 'صورة' ? ' + صورة' : '') + ' — ' + esc(when(q.answered_at)) + '</p>' +
        (q.status === 'answered' ? '<button type="button" class="mr-link" data-ask-edit data-id="' + esc(q.id) + '">عدّل الرد</button>' : '') + '</article>';
    }).join('');
    return h;
  }
  function everyone() {
    if (!S.all) return S.err ? '' : '<p class="mr-hint">بيحمّل…</p>';
    var note = '<article class="ask-q"><p class="ask-t">القرارات والفلوس بكلمتك أنت بس</p><p class="ask-s">ردودهم معلومات، ومفيش حاجة بتتنفذ منها من غير موافقتك.</p></article>', it = S.all.items || [];
    return (it.length ? it.map(function (q) {
      var a = q.answered_at;
      return '<article class="ask-q" data-ask-row="' + esc(q.id) + '"><span class="ask-pill ' + (a || q.status === 'closed' ? 'ok">' + (a ? 'اترد' : 'اتقفل') : 'wait">مستني ' + esc(ago(q.created_at))) + '</span><p class="ask-t">' + esc(q.name) + ': ' + esc(q.body) + '</p>' +
        (a ? '<p class="ask-s">الرد: ' + esc(answerText(q)) + ' — ' + esc(when(a)) + '</p>' : q.status === 'closed' ? '<p class="ask-s">اتقفل من غير رد</p>' : '<p class="ask-s">' + (q.seen_at ? 'السؤال اتشاف' : 'السؤال لسه ما اتفتحش') + (q.reminders ? ' · اتبعت تذكير مرة' : '') + '</p>') +
        (q.photo_path ? '<button type="button" class="mr-link" data-ask-photo="' + esc(q.photo_path) + '">شوف الصورة</button>' : '') + '</article>';
    }).join('') : '<p class="mr-empty">كلود لسه ما سألش حد.</p>') + note;
  }
  function paint() {
    if (!S.pop || S.pop.hidden) return;
    var P = panel(), y = S.pop.scrollTop; P.innerHTML = head() + (S.view === 'all' ? everyone() : mine());
    P.querySelectorAll('[data-ask-q]').forEach(function (el) { var q = find(el.getAttribute('data-ask-q')); if (q) sendState(q); }); S.pop.scrollTop = y;
  }

  /* ---------- the photo: any phone photo → a JPG of 1600 at most, under the bucket's 2 MB ---------- */
  function fail(q, m) { S.err = m; S.errId = q ? q.id : ''; paint(); }
  function shrink(f) {
    return new Promise(function (ok, no) {
      var u = w.URL.createObjectURL(f), i = new w.Image();
      i.onload = function () {
        var k = Math.min(1, 1600 / Math.max(i.naturalWidth, i.naturalHeight)), c = d.createElement('canvas'); c.width = Math.max(1, Math.round(i.naturalWidth * k)); c.height = Math.max(1, Math.round(i.naturalHeight * k));
        var g = c.getContext('2d'); g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); g.drawImage(i, 0, 0, c.width, c.height); w.URL.revokeObjectURL(u);
        c.toBlob(function (b) { if (b && b.size <= MAX) ok(b); else no(new Error('big')); }, 'image/jpeg', 0.82);
      };
      i.onerror = function () { w.URL.revokeObjectURL(u); no(new Error('type')); }; i.src = u;
    });
  }
  function pick(q, f) { return shrink(f).then(function (b) { var x = draft(q); x.file = b; x.path = ''; S.err = ''; S.errId = ''; paint(); }, function () { fail(q, 'الصورة مش مفهومة — صوّرها تاني أو اختار صورة تانية'); }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function send(q) {
    if (S.busy || !ready(q)) return Promise.resolve();
    var x = draft(q), c = client(), up = Promise.resolve(); S.busy = q.id; S.err = ''; S.errId = ''; paint();
    if (x.file) { var path = 'ask/' + S.data.me + '/' + uuid() + '.jpg'; up = c.storage.from(BUCKET).upload(path, x.file, { upsert: false, contentType: 'image/jpeg' }).then(function (r) { if (r.error) throw new Error('الصورة ما اترفعتش — جرّب تاني'); x.path = path; x.file = null; }); }
    return up.then(function () { return rpc('claude_question_answer', { p_id: q.id, p_choice: x.choice || null, p_text: x.text.trim(), p_photo: x.path || null }); })
      .then(function () { S.busy = ''; S.edit = ''; delete S.drafts[q.id]; S.done[q.id] = true; return load(); }, function (e) { S.busy = ''; fail(q, e.message || 'الرد ما اتبعتش — جرّب تاني'); });
  }
  function photo(path) {
    var win = null; try { win = w.open('', '_blank'); } catch (e) {}
    client().storage.from(BUCKET).createSignedUrl(path, 300).then(function (r) { if (r.error || !r.data) throw new Error(); if (win) win.location.href = r.data.signedUrl; else w.open(r.data.signedUrl, '_blank'); })
      .catch(function () { if (win) try { win.close(); } catch (_) {} fail(null, 'مقدرتش أفتح الصورة'); });
  }
  function onClick(e) {
    var t = e.target.closest('button'); if (!t) return;
    if (t.hasAttribute('data-ask-close')) return close();
    if (t.hasAttribute('data-ask-back')) { S.view = S.hist.pop() || 'mine'; paint(); return load(); }
    var v = t.getAttribute('data-ask-go'); if (v) { if (v !== S.view) { S.hist.push(S.view); S.view = v; S.err = ''; paint(); load(); } return; }
    if (t.hasAttribute('data-ask-photo')) return photo(t.getAttribute('data-ask-photo'));
    var q = find(t.getAttribute('data-id')); if (!q || S.busy) return; var x = draft(q);
    if (t.hasAttribute('data-ask-choice')) { var c = q.choices[+t.getAttribute('data-ask-choice')]; x.choice = x.choice === c ? '' : c; }
    else if (t.hasAttribute('data-ask-more')) x.more = true;
    else if (t.hasAttribute('data-ask-nofile')) { x.file = null; x.path = ''; }
    else if (t.hasAttribute('data-ask-edit')) { delete S.drafts[q.id]; S.edit = q.id; }
    else if (t.hasAttribute('data-ask-cancel')) { delete S.drafts[q.id]; S.edit = ''; }
    else if (t.hasAttribute('data-ask-send')) return send(q);
    S.err = ''; S.errId = ''; paint();
    var el = panel().querySelector('[data-ask-q="' + q.id + '"]'), f = el && (t.hasAttribute('data-ask-choice') ? el.querySelector('[data-ask-choice="' + t.getAttribute('data-ask-choice') + '"]') : t.hasAttribute('data-ask-more') ? el.querySelector('textarea') : null); if (f) f.focus();
  }
  /* called with the server's answer: changed = it was read just now; fresh = a question arrived while the page is open → the card shows on this screen too */
  function show(data, changed, fresh) {
    S.data = data; if (fresh) S.extra = tabNow(); watch(); paintCard();
    if (changed && S.pop && !S.pop.hidden && S.view === 'all') { rpc('claude_questions_all').then(function (r) { S.all = r; paint(); }, function () {}); return; }
    if (S.pop && !S.pop.hidden && !S.busy && S.view === 'mine' && !(d.activeElement && d.activeElement.tagName === 'TEXTAREA')) paint(); }
  w.SSMPDAsk = { show: show, open: openWindow, close: close, _state: S };
})(window, document);
