/* «كلود بيسألك» (owner approved the picture 2026-12-24; help 'claude-asks'): a short question from Claude to one employee, answered here.
   - Loaded only when the person has something to see (modification-request.js asks the server and then loads this file).
   - The card: under the tabs on the first screen the person lands on (and on «الرئيسية»), only while a question waits.
   - The window: ready answers, comments, a photo (made small on the phone first), files. SEVERAL comments on one question (20261226070000, picture approved
     2026-12-26): each is sent on its own, shown with its time and never edited or overwritten; the question stays open until «خلصت». A ready answer is chosen,
     said clearly («سيُرسل: …») and sent like a comment. No length limit (owner 2026-12-26): the box grows; no counter; nothing is cut.
     Unsent words and the chosen answer stay after a refresh (sessionStorage, this tab only; a picture or file has to be chosen again).
   - The owner's list: everybody's questions, the answers and since when each waits. Read only.
   - Pictures we send with a question (up to 3, 20261224370000): under its text, as wide as the window; a press opens them full screen with zoom.
     A question may follow an earlier one: «بخصوص ردك على سؤال …».
   - Files with the answer (owner 2026-12-24, 20261224430000): up to 3 for a question that accepts a picture — request-files.js.
   - 20261226120000 (owner 2026-12-26): what is sent with «إرسال الرد» is an ANSWER (the server calls the row 'comment'). «اسأل كلود» and a comment under a finished question are
     messages (claude_question_message): never an answer; Claude and the owner write in the same thread. Each finished question says in one word what became of the answer.
   - Branches (20261229710000): only the picked branch's questions, by the server. «كل الفروع» → each says its branch. Questions of mine that wait in another branch: one quiet line
     (on the first screen and here) with how many and where, never the words; a press switches the branch. Drafts are kept per question, so they are there again on coming back.
   Server: claude_questions / _seen / _all (20261224290000), _comment / _done (20261226070000), _message (20261226120000). An answer runs nothing anywhere. */
(function (w, d) {
  'use strict';
  if (w.SSMPDAsk) return;
  var BUCKET = 'modification-requests', MAX = 2 * 1024 * 1024;
  var S = { data: null, all: null, view: 'mine', hist: [], pop: null, drafts: {}, busy: '', err: '', errId: '', done: {}, landing: null, extra: null, from: null, note: null /* a comment being written under a finished question */ }, card = null, obs = null;
  var P = {} /* our pictures: path → { url, wait, bad } */, V = { el: null, list: [], i: 0, z: 1, by: null } /* the full screen */, eye = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? late(c.rpc(n, a || {}), 20000).then(function (r) { if (r.error) throw new Error(r.error.message || 'حصل خطأ'); return r.data; }) : Promise.reject(new Error('لا يوجد اتصال بالخادم')); }
  /* a server that never answers (2026-12-29: one lost send left every button and box of this window dead until the page was refreshed). Everything sent here has a key, so sending it again is taken once. */
  function late(p, ms) { return new Promise(function (ok, no) { var t = w.setTimeout(function () { no(new Error('لم يصل رد من الخادم. ما كتبته محفوظ، حاول مرة أخرى.')); }, ms); Promise.resolve(p).then(function (v) { w.clearTimeout(t); ok(v); }, function (e) { w.clearTimeout(t); no(e); }); }); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function ago(v) {
    var m = Math.max(0, Math.floor((Date.now() - Date.parse(v)) / 60000)), h = Math.floor(m / 60), day = Math.floor(h / 24);
    function n(x, one, two, few, many) { return x === 1 ? one : x === 2 ? two : x + ' ' + (x <= 10 ? few : many); }
    return m < 1 ? 'الآن' : 'من ' + (h < 1 ? n(m, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') : day < 1 ? n(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : n(day, 'يوم', 'يومين', 'أيام', 'يوم'));
  }
  var att = null;   /* the files the server knows; null = this server has none of it */
  function files() {
    var all = S.view === 'all';
    return Promise.resolve().then(function () { return w.SSMPDFiles || w.SSMPDLazy.script('assets/js/request-files.js?v=h-7bc0286cc8b2'); }).then(function () { return late(w.SSMPDFiles.read(all), 20000); }).then(function (r) { if ((S.view === 'all') === all) att = r; }, function () { att = null; });
  }
  var docs = [];   /* files we sent with a question (20261226080000); an older server: none */
  S.notes = {};   /* comments begun under finished questions: opening another one keeps the words */
  function ourDocs() { var all = S.view === 'all'; return rpc('claude_question_docs', { p_all: all }).then(function (r) { if ((S.view === 'all') === all) docs = r && r.items || []; }, function () { docs = []; }); }
  function kb(n) { return n >= 1048576 ? (n / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(n / 1024)) + ' KB'; }
  function docRows(q) {
    var f = docs.filter(function (x) { return x.question_id === q.id; });
    if (!f.length || !w.SSMPDFiles) return '';   // the download needs request-files.js
    return '<div class="ask-docs">' + f.map(function (x) {
      return '<button type="button" class="ask-doc" data-rf-open="' + esc(x.path) + '" data-rf-name="' + esc(x.name) + '"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8zM14 3v5h5"/></svg><span><b dir="auto">' + esc(x.name) + '</b><small><span dir="ltr">' + kb(Number(x.size) || 0) + '</span><span class="rf-st bad" role="alert"></span></small></span><em>تنزيل الملف</em></button>';
    }).join('') + '</div>';
  }
  function had(q) { return att ? att.items.filter(function (f) { return f.question_id === q.id; }) : []; }
  function sentFiles(list) { return att && list.length ? w.SSMPDFiles.sent(list) : ''; }
  function chosen(q) { var x = draft(q); return x.files || (x.files = w.SSMPDFiles.list()); }
  function adding(q) { return !!(att && att.can_add && q.allow_photo); }
  function count(x) { return x.files ? x.files.items.length : 0; }
  function open_() { return S.data && S.data.open || []; }
  function title(n) { return n === 1 ? 'سؤال' : n === 2 ? 'سؤالين' : n + (n <= 10 ? ' أسئلة' : ' سؤال'); }
  function find(id) { return open_().concat(S.data && S.data.answered || []).filter(function (q) { return q.id === id; })[0]; }
  /* what was written and not sent yet, per person and question */
  function kept(q) { return 'ssmpd.ask.' + (S.data && S.data.me || '') + '.' + q.id; }
  function keep(q) { var x = S.drafts[q.id]; try { if (x && (x.text || x.choice)) w.sessionStorage.setItem(kept(q), JSON.stringify([x.choice, x.text])); else w.sessionStorage.removeItem(kept(q)); } catch (e) { /* full or blocked: the words stay in memory */ } }
  function draft(q) {
    if (S.drafts[q.id]) return S.drafts[q.id];
    var v = []; try { v = JSON.parse(w.sessionStorage.getItem(kept(q))) || []; } catch (e) { v = []; }
    return (S.drafts[q.id] = { choice: (q.choices || []).indexOf(v[0]) >= 0 ? v[0] : '', text: typeof v[1] === 'string' ? v[1] : '', path: '', file: null, more: false });
  }
  function forget(q) { delete S.drafts[q.id]; keep(q); }

  /* ---------- branches ---------- */
  function R() { return w.SSMPDModRequest || {}; }
  function away() { return S.data && S.data.elsewhere || []; }
  function awayHtml() { return away().length && R().elseHtml ? R().elseHtml(away(), 'question') : ''; }
  function tag(q, many) { return R().branchTag ? R().branchTag(q.branch, many) : ''; }
  function moved() { epoch++; S.all = null; if (S.data) S.data = { me: S.data.me, is_owner: S.data.is_owner, open: [], answered: [], wait: true }; S.err = ''; S.errId = ''; paintCard(); if (S.pop && !S.pop.hidden) { paint(); load(); } }
  var epoch = 0 /* another branch was picked: an answer asked for before it is not shown */, want = '';   /* want: the question the phone notification asked for, when it is in another branch */
  /* ---------- the card on the first screen ---------- */
  function tabNow() { var b = d.querySelector('#tabs-bar .tab-btn.active'); return b ? b.getAttribute('data-tab') : ''; }
  function paintCard() {
    var host = d.getElementById('view-container'), n = open_().length, t = tabNow();
    if (S.landing === null && t) S.landing = t;
    if (!n) S.extra = null; var line = n ? '' : awayHtml();
    if (!host || !(n || line) || (t && t !== S.landing && t !== 'home' && t !== S.extra)) { if (card) { card.remove(); card = null; } return; }
    if (!card || !card.isConnected) {
      card = d.createElement('section'); card.className = 'ask-card'; card.setAttribute('data-ask-card', ''); card.setAttribute('aria-label', 'أسئلة الدعم الفني');
      card.innerHTML = '<div><b data-ask-n></b><span>الإجابة بضغطة واحدة، دون مكالمة</span></div><button type="button" class="btn btn-primary" data-ask-open>عرض الأسئلة</button>';
      card.querySelector('[data-ask-open]').onclick = function () { openWindow('mine'); };
      card.addEventListener('click', function (e) { var g = e.target.closest('[data-br-else]'); if (g) R().elseGo(g); });
      host.parentNode.insertBefore(card, host);
    }
    var quiet = card.querySelector('.ask-else'); if (!quiet) { quiet = d.createElement('div'); quiet.className = 'ask-else'; card.appendChild(quiet); }
    line = awayHtml(); if (quiet.__h !== line) { quiet.innerHTML = line; quiet.__h = line; } card.classList.toggle('quiet', !n);
    var b = card.querySelector('[data-ask-n]'), txt = 'أسئلة الدعم الفني — ' + title(n); if (b.textContent !== txt) b.textContent = txt;
  }
  function watch() {
    var bar = d.getElementById('tabs-bar'); if (!bar || !w.MutationObserver || bar.__ask) return;
    bar.__ask = true; if (obs) obs.disconnect(); obs = new w.MutationObserver(paintCard); obs.observe(bar, { attributes: true, attributeFilter: ['class'], subtree: true, childList: true });
  }

  /* ---------- the window ---------- */
  function ensure() {
    if (S.pop && S.pop.isConnected) return S.pop;
    var p = S.pop = d.createElement('div'); p.className = 'mr-pop ask-pop'; p.hidden = true;
    p.innerHTML = '<div class="mr-panel" role="dialog" aria-modal="true" aria-label="أسئلة الدعم الفني" tabindex="-1" data-ask-panel></div>';
    p.addEventListener('click', function (e) { if (e.target === p) close(); });
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } else if ((e.key === 'Enter' || e.key === ' ') && e.target.matches('.ask-file')) { e.preventDefault(); e.target.querySelector('input').click(); } });
    var x = p.firstChild; x.addEventListener('click', onClick);
    x.addEventListener('input', function (e) { if (e.target.hasAttribute('data-ask-note-text')) { S.note.text = e.target.value; panel().querySelector('[data-ask-remark]').disabled = !S.note.text.trim(); return; } if (e.target.hasAttribute('data-ask-text')) { var q = find(e.target.getAttribute('data-ask-text')); if (q) { draft(q).text = e.target.value; delete S.done[q.id]; keep(q); sendState(q); } } });
    x.addEventListener('change', function (e) { var t = e.target; if (t.hasAttribute('data-ask-file')) { var q = find(t.getAttribute('data-ask-file')); if (q && t.files && t.files[0]) take(q, [].slice.call(t.files)); } if (t.hasAttribute('data-rf-file')) { var k = find(t.getAttribute('data-rf-file')); if (k) w.SSMPDFiles.pick(chosen(k), t.files, w.SSMPDFiles.COUNT - had(k).length, paint); } });
    x.addEventListener('fdp-other', function (e) { var q = find(e.target.getAttribute('data-ask-file')); if (q) take(q, e.detail); });
    d.body.appendChild(p); return p;
  }
  /* the picture button: a picture is the answer's photo; an Excel / PDF / Word goes to the files list when the question has one */
  function take(q, files) {
    if (!adding(q)) return pick(q, files[0]);
    var x = draft(q), y = w.SSMPDFiles.split(files), rest = y.rest;
    if (y.pic) { if (x.file || x.path) rest = [y.pic].concat(rest); else pick(q, y.pic); }
    if (rest.length) return w.SSMPDFiles.pick(chosen(q), rest, w.SSMPDFiles.COUNT - had(q).length, paint);
  }
  function panel() { return ensure().firstChild; }
  function close() { if (!S.pop || S.pop.hidden) return; if (V.el) V.el.hidden = true; S.pop.hidden = true; S.hist = []; want = ''; if (S.from && S.from.isConnected && S.from.focus) S.from.focus(); }
  function openWindow(v, id) {
    S.view = v || 'mine'; S.hist = []; S.err = ''; S.told = ''; S.done = {}; S.from = d.activeElement; var p = ensure(); if (d.body.lastElementChild !== p) d.body.appendChild(p); /* above «طلب تعديل» when that one is open */ p.hidden = false; paint(); panel().focus();
    want = id || ''; return load().then(function () { if (id) toQuestion(id); });
  }
  /* opened from the phone notification: that question, wherever it is in the list */
  function toQuestion(id) { var el = [].filter.call(panel().querySelectorAll('[data-ask-q],[data-ask-done]'), function (x) { return (x.getAttribute('data-ask-q') || x.getAttribute('data-ask-done')) === id; })[0]; if (el && el.previousElementSibling && !el.previousElementSibling.matches('.mr-head,.mr-tabs')) el.scrollIntoView({ block: 'start' }); }
  function load() {
    var my = epoch, go = S.view === 'all' ? rpc('claude_questions_all').then(function (r) { if (my === epoch) S.all = r; }) : rpc('claude_questions').then(function (r) { if (my !== epoch) return; S.data = r; if (w.SSMPDModRequest && w.SSMPDModRequest.askSet) w.SSMPDModRequest.askSet(r); if (open_().length) rpc('claude_questions_seen').catch(function () {}); if (r.at) rpc('support_replies_seen', { p_kind: 'question', p_at: r.at }).catch(function () {}); });
    return Promise.all([go.then(function () { if (my === epoch) paint(); }), files(), ourDocs()]).then(function () { return S.view === 'mine' && S.data && S.data.shared && S.data.shared.length && !w.SSMPDTalk ? Promise.all([w.SSMPDLazy.css('assets/css/item-talk.css?v=h-f790b94a7b64'), w.SSMPDLazy.script('assets/js/item-talk.js?v=h-394525723a76')]) : null; }).then(function () { S.err = ''; }, function (e) { S.err = e.message; S.errId = ''; }).then(function () { if (my !== epoch) return; paint(); paintCard(); if (want && find(want)) { toQuestion(want); want = ''; } });
  }
  function head() {
    var own = S.view === 'all' || S.data && S.data.is_owner;
    return '<div class="mr-head">' + (S.hist.length ? '<button type="button" class="mr-x" data-ask-back aria-label="رجوع" title="رجوع">→</button>' : '') + '<h3>أسئلة الدعم الفني</h3><button type="button" class="mr-x" data-ask-close aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      (own ? '<div class="mr-tabs"><button type="button" class="mr-tab' + (S.view === 'all' ? ' on' : '') + '" data-ask-go="all">كل الأسئلة</button><button type="button" class="mr-tab' + (S.view === 'mine' ? ' on' : '') + '" data-ask-go="mine">أسئلتي</button></div>' : '') +
      (S.err && !S.errId ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '');
  }
  function answerText(q) { return [q.answer_choice, q.answer_text].filter(Boolean).join(' — ') || (q.photo_path ? 'صورة' : ''); }
  /* the comments of a question; a server answer without the list (nothing to show it from) → the one answer */
  function comments(q) { return q.comments || (q.answered_at ? [{ id: 0, at: q.answered_at, choice: q.answer_choice, text: q.answer_text, photo_path: q.photo_path }] : []); }
  function stamp(v) {
    try {
      var day = function (t) { return new Date(t).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); };
      return day(v) === day(Date.now()) ? 'اليوم ' + new Date(v).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }) : when(v);
    } catch (e) { return when(v); }
  }
  /* each comment with its time, its photo and its files; files that belong to no comment (sent before comments) come after them */
  function thread(q) {
    var list = comments(q).map(function (c) { return { at: c.at, c: c }; }).concat((q.talk || []).map(function (m) { return { at: m.at, m: m }; })), mine = had(q), used = {}, all = S.view === 'all', who = all ? esc(q.name) : '';
    list.sort(function (a, b) { return Date.parse(a.at) - Date.parse(b.at); });
    var h = list.map(function (x) {
      if (x.m) return '<div class="ask-cm ask-msg" data-ask-msg="' + esc(x.m.kind) + '"><small><b>' + (x.m.by === 'claude' ? 'الدعم الفني' : x.m.by === 'me' ? (x.m.kind === 'ask' ? (all ? 'سؤال ' + who : 'سؤالك للدعم الفني') : all ? 'تعليق ' + who : 'تعليقك') : x.m.by === 'owner' ? (all ? 'أنت' : 'المدير') : esc(x.m.name)) + '</b>' + (x.m.kind === 'again' ? ' · سؤال آخر' : '') + ' · ' + esc(stamp(x.m.at)) + '</small><p>' + esc(x.m.text) + '</p></div>';
      var c = x.c;
      var f = mine.filter(function (x) { return c.id && x.answer_id === c.id; }); f.forEach(function (x) { used[x.path] = true; });
      return '<div class="ask-cm" data-ask-comment><small>' + (q.talk ? '<b>' + (all ? 'رد ' + who : 'ردك') + '</b> · ' : '') + esc(stamp(c.at)) + '</small><p>' + esc([c.choice, c.text].filter(Boolean).join(' — ') || 'صورة') + '</p>' +
        (c.photo_path ? '<button type="button" class="mr-link" data-ask-photo="' + esc(c.photo_path) + '">عرض الصورة</button>' : '') + sentFiles(f) + '</div>';
    }).join('');
    h += sentFiles(mine.filter(function (x) { return !used[x.path]; }));
    return h ? '<div class="ask-thread">' + h + '</div>' : '';
  }
  /* what a question carries: the earlier one it follows, its words, why, and our pictures (small: only little ones, for what is answered already) */
  function about(q, own) { var b = q.about; return b ? '<p class="ask-about" data-ask-about>' + (own ? 'بخصوص الرد على سؤال' : 'بخصوص ردك على سؤال') + ' «' + esc(b.body) + '»' + (b.answer ? '<span>' + (own ? 'الرد كان: ' : 'ردك كان: ') + esc(b.answer) + '</span>' : '') + '</p>' : ''; }
  function pics(q, small) {
    var a = q.pictures || []; if (!a.length) return '';
    return '<div class="ask-pics' + (small ? ' small' : '') + '">' + a.map(function (path, i) {
      var g = P[path] || {}, n = a.length > 1 ? ' ' + (i + 1) + ' من ' + a.length : '';
      return '<button type="button" class="ask-pic" data-ask-pic="' + esc(path) + '" data-ask-pics="' + esc(a.join('|')) + '" aria-label="' + (g.bad ? 'إعادة تحميل الصورة' : 'تكبير الصورة' + n) + '">' + picIn(g) + '</button>';
    }).join('') + '</div>';
  }
  function picIn(g) { return g.url ? '<img alt="صورة مع السؤال" src="' + esc(g.url) + '">' : '<span>' + (g.bad ? 'تعذّر عرض الصورة — اضغط للمحاولة مرة أخرى' : 'جارٍ تحميل الصورة…') + '</span>'; }
  /* a picture is read once, when it comes near the eye, with the person's own sign-in; it stays in this page only */
  function fetchPic(path) {
    var g = P[path] || (P[path] = {}), c = client(); if (g.url || g.wait) return; g.wait = true; g.bad = false; put(path);
    Promise.resolve().then(function () { return c.storage.from(BUCKET).download(path); }).then(function (r) { if (r.error || !r.data) throw new Error(); g.url = w.URL.createObjectURL(r.data); }).catch(function () { g.bad = true; }).then(function () { g.wait = false; put(path); });
  }
  function put(path) { if (S.pop) S.pop.querySelectorAll('[data-ask-pic]').forEach(function (b) { if (b.getAttribute('data-ask-pic') !== path) return; var g = P[path]; b.innerHTML = picIn(g); if (g.bad) b.setAttribute('aria-label', 'إعادة تحميل الصورة'); }); if (V.el && !V.el.hidden && V.list[V.i] === path) look(); }
  function nearPics() {
    if (eye) eye.disconnect(); eye = null; var all = panel().querySelectorAll('[data-ask-pic]'); if (!all.length) return;
    if (w.IntersectionObserver) eye = new w.IntersectionObserver(function (es) { es.forEach(function (e) { if (e.isIntersecting) { eye && eye.unobserve(e.target); once(e.target); } }); }, { rootMargin: '300px' });
    all.forEach(function (b) { if (eye) eye.observe(b); else once(b); });
  }
  function once(b) { var x = b.getAttribute('data-ask-pic'); if (!P[x] || !P[x].bad) fetchPic(x); }

  /* ---------- full screen: ✕, − / +, two fingers, two quick presses, moving with the finger; ‹ › between the pictures of one question ---------- */
  function viewer() {
    if (V.el && V.el.isConnected) return V.el;
    var v = V.el = d.createElement('div'); v.className = 'ask-view'; v.hidden = true; v.setAttribute('role', 'group') /* not a dialog: a picture has no form to explain («شرح النموذج») */; v.setAttribute('aria-label', 'الصورة'); v.tabIndex = -1;
    v.innerHTML = '<div class="ask-bar"><button type="button" data-v="x" aria-label="إغلاق" title="إغلاق">✕</button><b data-v-n></b><button type="button" data-v="prev" aria-label="الصورة السابقة" title="الصورة السابقة">→</button><button type="button" data-v="next" aria-label="الصورة التالية" title="الصورة التالية">←</button><button type="button" data-v="out" aria-label="صغّر" title="صغّر">−</button><button type="button" data-v="in" aria-label="كبّر" title="كبّر">+</button></div><div class="ask-room" dir="ltr"><div class="ask-hold"></div></div>';
    var room = v.querySelector('.ask-room'), two = 0, from = 1;
    v.addEventListener('click', function (e) { e.stopPropagation(); var b = e.target.closest('[data-v]'), k = b && b.getAttribute('data-v'); if (k === 'x') shut(); else if (k === 'in') zoom(V.z * 1.5); else if (k === 'out') zoom(V.z / 1.5); else if (k === 'next' || k === 'prev') turn(k === 'next' ? 1 : -1); });
    room.addEventListener('dblclick', function (e) { zoom(V.z > 1 ? 1 : 2.5, e.clientX, e.clientY); });
    room.addEventListener('wheel', function (e) { if (e.ctrlKey) { e.preventDefault(); zoom(V.z * (e.deltaY < 0 ? 1.15 : 1 / 1.15), e.clientX, e.clientY); } }, { passive: false });
    function gap(t) { return Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY) || 1; }
    room.addEventListener('touchstart', function (e) { if (e.touches.length === 2) { two = gap(e.touches); from = V.z; } }, { passive: true });
    room.addEventListener('touchmove', function (e) { var t = e.touches; if (t.length === 2 && two) { e.preventDefault(); zoom(from * gap(t) / two, (t[0].clientX + t[1].clientX) / 2, (t[0].clientY + t[1].clientY) / 2); } }, { passive: false });
    room.addEventListener('touchend', function (e) { if (e.touches.length < 2) two = 0; });
    d.addEventListener('keydown', function (e) {   /* the whole page: a pressed button that turns off loses the focus */
      if (v.hidden) return; var k = e.key; e.stopPropagation(); if (k === 'Escape') shut(); else if (k === '+' || k === '=') zoom(V.z * 1.5); else if (k === '-') zoom(V.z / 1.5);
      else if (k === 'Tab') { var b = [].filter.call(v.querySelectorAll('button'), function (x) { return !x.hidden && !x.disabled; }), i = b.indexOf(d.activeElement); e.preventDefault(); b[(i + (e.shiftKey ? b.length - (i < 0 ? 0 : 1) : 1)) % b.length].focus(); }
    }, true);
    w.addEventListener('resize', function () { if (!v.hidden) zoom(V.z); });
    d.body.appendChild(v); return v;
  }
  function openPic(list, path, by) { V.list = list; V.i = Math.max(0, list.indexOf(path)); V.by = [by.closest('article'), path]; viewer().hidden = false; V.z = 1; look(); V.el.querySelector('[data-v="x"]').focus(); }
  function look() {
    var g = P[V.list[V.i]] || {}, hold = V.el.querySelector('.ask-hold'), many = V.list.length > 1; hold.innerHTML = picIn(g); V.el.querySelector('[data-v-n]').textContent = many ? (V.i + 1) + ' من ' + V.list.length : '';
    V.el.querySelector('[data-v="prev"]').hidden = V.el.querySelector('[data-v="next"]').hidden = !many; V.el.querySelector('[data-v="prev"]').disabled = V.i === 0; V.el.querySelector('[data-v="next"]').disabled = V.i === V.list.length - 1;
    var im = hold.querySelector('img'); if (im) { im.draggable = false; if (im.complete && im.naturalWidth) zoom(V.z); else im.onload = function () { zoom(V.z); }; } else if (!g.bad) fetchPic(V.list[V.i]);
  }
  function turn(n) { var i = V.i + n; if (i < 0 || i >= V.list.length) return; V.i = i; V.z = 1; if ((P[V.list[i]] || {}).bad) P[V.list[i]].bad = false; look(); }
  /* z = 1: the whole picture fits; up to 6 times. The point under the fingers stays where it is. */
  function zoom(z, x, y) {
    var room = V.el.querySelector('.ask-room'), im = room.querySelector('img'); if (!im || !im.naturalWidth) return;
    var r = room.getBoundingClientRect(), b = im.getBoundingClientRect(), fit = Math.min(r.width / im.naturalWidth, r.height / im.naturalHeight); if (x == null) { x = r.left + r.width / 2; y = r.top + r.height / 2; }
    var fx = b.width ? (x - b.left) / b.width : .5, fy = b.height ? (y - b.top) / b.height : .5; V.z = Math.max(1, Math.min(6, z));
    im.style.width = Math.floor(im.naturalWidth * fit * V.z) + 'px'; im.style.height = Math.floor(im.naturalHeight * fit * V.z) + 'px'; b = im.getBoundingClientRect();
    room.scrollLeft += b.left + fx * b.width - x; room.scrollTop += b.top + fy * b.height - y; V.el.querySelector('[data-v="out"]').disabled = V.z <= 1; V.el.querySelector('[data-v="in"]').disabled = V.z >= 6;
  }
  function shut() { if (!V.el || V.el.hidden) return; V.el.hidden = true; var b = V.by && V.by[0].isConnected && [].filter.call(V.by[0].querySelectorAll('[data-ask-pic]'), function (x) { return x.getAttribute('data-ask-pic') === V.by[1]; })[0]; (b || panel()).focus(); }

  /* «تم استلام ردك» (2026-12-28: the same ready answer was sent 3–4 times because the question stayed as it was). The answer arrived, nothing newer was written by anybody and
     nothing waits in the box: the card says so and shows the one next step, «خلصت». Everything else is one press away («إضافة رد»). */
  function say(usual, formal) { var R = w.SSMPDRoles, me = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return R && R.say ? R.say(usual, formal) : me && me.role === 'sono_doctor' ? formal : usual; }
  function arrived(q) {
    var x = draft(q), cs = comments(q); if (!cs.length || x.reopen || drafted(x)) return false;
    var last = Math.max.apply(null, cs.map(function (c) { return Date.parse(c.at); }));
    return !(q.talk || []).some(function (m) { return Date.parse(m.at) > last; });
  }
  /* after sending: it arrived, and he may leave */
  function told(q) { var m = (q.talk || []).slice(-1)[0], over = m && m.by !== 'me' && !comments(q).some(function (c) { return Date.parse(c.at) > Date.parse(m.at); }); /* the reply is here */ return S.told === q.id && !over && w.SSMPDModRequest && w.SSMPDModRequest.WORDS ? '<p class="sup-told" data-sup-told role="status">' + w.SSMPDModRequest.WORDS.told + '</p>' : ''; }
  function received(q) {
    var id = esc(q.id), busy = S.busy === q.id;
    return '<div class="ask-sent" data-ask-sent role="status"><b>✓ ' + say('تم استلام ردك', 'وصل ردّك') + '</b><p>' + say('إن لم تكن لديك إضافة، اضغط «إغلاق السؤال».', 'إن لم تكن لديك إضافة، اضغط «إغلاق السؤال».') + '</p>' + told(q) + '</div>' +
      (S.err && S.errId === q.id ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '') +
      '<div class="ask-do"><button type="button" class="btn btn-primary" data-ask-finish data-id="' + id + '"' + (busy ? ' disabled' : '') + '>' + (busy ? 'جارٍ الإغلاق…' : 'إغلاق السؤال') + '</button>' +
      '<button type="button" class="mr-link ask-more" data-ask-reopen data-id="' + id + '"' + (busy ? ' disabled' : '') + '>' + say('إضافة رد', 'إضافة رد') + '</button></div></article>';
  }
  /* the open question with the box of the next comment; big: the box and photo are shown at once, otherwise behind «اكتب تفاصيل» */
  function form(q, big) {
    var x = draft(q), id = esc(q.id), busy = S.busy === q.id, cs = comments(q), more = big || x.more || !q.choices.length || cs.length || (q.talk || []).length || x.text || x.file || x.path || count(x);
    var photo_ = adding(q) ? 'إضافة صورة أو ملف' : 'إضافة صورة', hint = cs.length ? 'اكتب إضافتك…' : q.choices.length ? 'اكتب التفاصيل (اختياري)…' : 'اكتب ردك هنا…';
    var h = '<article class="ask-q ask-live" data-ask-q="' + id + '">' + tag(q, S.data.many) + '<span class="ask-pill wait">بانتظار ردك</span>' + about(q) + '<p class="ask-t">' + esc(q.body) + '</p>' + (q.why ? '<p class="ask-s">' + esc(q.why) + '</p>' : '') + pics(q) + docRows(q) + thread(q) + (q.people && q.people.length ? '<p class="ask-s">مضاف للتعليق: ' + q.people.map(function (p) { return esc(p.name); }).join('، ') + '</p>' : '');
    if (arrived(q)) return h.replace('<span class="ask-pill wait">بانتظار ردك</span>', '') + received(q);
    h += told(q);
    if (q.choices.length) h += '<div class="ask-ch" role="group" aria-label="ردود جاهزة">' + q.choices.map(function (c, i) { var on = x.choice === c; return '<button type="button" class="ask-c' + (on ? ' on' : '') + '" data-ask-choice="' + i + '" data-id="' + id + '" aria-pressed="' + on + '"' + (busy ? ' disabled' : '') + '>' + (on ? '✓ ' : '') + esc(c) + '</button>'; }).join('') + '</div>';
    if (more) h += '<textarea class="ask-in" data-ask-text="' + id + '" rows="3" aria-label="' + hint + '" placeholder="' + hint + '"' + (busy ? ' disabled' : '') + '>' + esc(x.text) + '</textarea><div class="ask-cnt" data-ask-cnt></div>';
    else h += '<button type="button" class="mr-link" data-ask-more data-id="' + id + '">' + (q.allow_photo ? 'كتابة تفاصيل أو إضافة صورة' : 'كتابة تفاصيل') + '</button>';
    if (more && q.allow_photo && (x.file || x.path)) h += '<div class="mr-chip">📎 ' + (x.file ? 'الصورة جاهزة' : 'صورتك المسجّلة') + ' <button type="button" class="mr-link" data-ask-nofile data-id="' + id + '">حذف الصورة</button></div>';
    if (more && adding(q)) h += w.SSMPDFiles.html(chosen(q), q.id, w.SSMPDFiles.COUNT - had(q).length, { busy: busy });
    h += '<p class="ask-sure" data-ask-sure role="status"></p>' + (S.err && S.errId === q.id ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '') + '<div class="ask-do">' +
      (more && q.allow_photo && (adding(q) || !x.file && !x.path) ? '<label class="ask-file" tabindex="0" role="button">' + photo_ + '<input type="file" accept="image/*' + (adding(q) ? ',.pdf,.xlsx,.xls,.csv,.docx,.doc" multiple data-fdp-other' : '"') + ' data-ask-file="' + id + '" aria-label="' + photo_ + '"' + (busy ? ' disabled' : '') + '></label>' : '') +
      '<button type="button" class="btn btn-primary" data-ask-send data-id="' + id + '">' + (busy ? 'جارٍ الإرسال…' : 'إرسال الرد') + '</button>' + (q.talk && more ? '<button type="button" class="btn ghost" data-ask-clarify data-id="' + id + '">اسأل الدعم الفني</button><p class="ask-note">«اسأل الدعم الفني» لطلب توضيح، ولا يُحتسب ردًا. يصلك الجواب هنا، وقد يتأخر قليلًا.</p>' : '') +
      (cs.length && !again(q) ? '<button type="button" class="btn ghost" data-ask-finish data-id="' + id + '"' + (busy ? ' disabled' : '') + '>إغلاق السؤال</button><p class="ask-note" data-ask-note>بعد «إغلاق السؤال» تبقى ردودك ظاهرة.</p>' : '') + '</div></article>';
    return h;
  }
  /* the owner asked again and no answer came since: «خلصت» waits for it (the server refuses it too) */
  function again(q) { var a = (q.talk || []).filter(function (m) { return m.kind === 'again'; }).pop(); return !!a && !comments(q).some(function (c) { return Date.parse(c.at) > Date.parse(a.at); }); }
  /* something written or chosen that was not sent yet */
  function drafted(x) { return !!(x.choice || x.text.trim() || x.file || x.path || count(x)); }
  function ready(q) { var x = draft(q); return !(x.files && x.files.wait) && drafted(x); }
  /* the box is as tall as its words; the window keeps its place */
  function grow(t) {
    if (!t || !t.scrollHeight) return;
    var p = t.closest('.mr-panel'), at = p ? p.scrollTop : 0;
    t.style.height = 'auto'; t.style.height = (t.scrollHeight + 2) + 'px';
    if (p) p.scrollTop = at;
  }
  function sendState(q) {
    var el = panel().querySelector('[data-ask-q="' + q.id + '"]'); if (!el) return;
    var b = el.querySelector('[data-ask-send]'), s = el.querySelector('[data-ask-sure]'), x = draft(q), ok = ready(q), has = drafted(x), cs = comments(q).length;
    if (!b) return;   // «تم استلام ردك»: nothing to send from here
    b.disabled = !ok || !!S.busy; b.hidden = cs ? !has && !S.busy : !ok && !el.querySelector('textarea');
    var done = el.querySelector('[data-ask-finish]');
    if (done) { done.className = 'btn ' + (has || S.busy ? 'ghost' : 'btn-primary'); el.querySelector('[data-ask-note]').hidden = has; }
    var c = el.querySelector('[data-ask-cnt]');
    if (c) c.textContent = x.text.trim() && cs ? 'يمكنك إرسال أكثر من رد' : '';
    if (done && S.busy) done.disabled = true;
    var ask = el.querySelector('[data-ask-clarify]'); if (ask) ask.disabled = !x.text.trim() || !!(x.choice || x.file || x.path || count(x)) || !!S.busy;
    grow(el.querySelector('textarea'));
    s.textContent = has && S.busy && S.busy !== q.id ? 'جارٍ إرسال رد آخر. يمكنك متابعة الكتابة.' : !ok || !(x.choice || x.file || x.path || count(x)) ? '' : 'سيُرسل: ' + [x.choice ? '«' + x.choice + '»' : '', x.text.trim() ? 'نص الرد' : '', x.file || x.path ? 'الصورة' : '', count(x) === 1 ? 'ملف' : count(x) === 2 ? 'ملفين' : count(x) ? '3 ملفات' : ''].filter(Boolean).join(' + ');
  }
  /* what became of the answer: one word (the server sends no plan and no reason) */
  function fate(q) {
    var o = { wait: ['', 'بانتظار الاعتماد'], approved: ['ok', 'تم الاعتماد'], done: ['ok', 'تم التنفيذ'], no: ['no', 'لم يُعتمد'], got: ['ok', 'تم الاستلام، شكرًا'] }[q.outcome];
    return o && !(S.done[q.id] && q.outcome === 'got') ? '<span class="ask-fate ' + o[0] + '" data-ask-fate="' + esc(q.outcome) + '">' + o[1] + '</span>' : '<span class="ask-pill ok">' + (q.status === 'closed' ? 'مغلق' : S.done[q.id] ? 'تم الاستلام، شكرًا ✓' : 'إغلاق السؤال') + '</span>';
  }
  /* a comment under a question that is finished: not an answer */
  function remark(q) {
    if (!q.talk) return ''; var id = esc(q.id), v = S.note && S.note.id === q.id ? S.note : null;
    return v ? '<textarea class="ask-in" data-ask-note-text="' + id + '" rows="2" aria-label="تعليق" placeholder="اكتب تعليق…"' + (v.busy ? ' disabled' : '') + '>' + esc(v.text) + '</textarea>' + (v.err ? '<p class="mr-err" role="alert">' + esc(v.err) + '</p>' : '') + '<div class="ask-do"><button type="button" class="btn ghost" data-ask-remark data-id="' + id + '"' + (v.text.trim() && !v.busy ? '' : ' disabled') + '>إضافة تعليق</button></div><p class="ask-note">التعليق لا يُحتسب ردًا ولا يغيّر ردك.</p>'
      : '<button type="button" class="mr-link" data-ask-remark-open data-id="' + id + '">كتابة تعليق</button>';
  }
  function mine() {
    var qs = open_(), done = S.data && S.data.answered || [];
    if (!S.data || S.data.wait) return S.err ? '' : '<p class="mr-hint">جارٍ التحميل…</p>';
    var h = qs.length ? qs.map(function (q, i) { return form(q, i === 0); }).join('') : '<p class="mr-empty">' + (away().length ? 'لا توجد أسئلة بانتظارك في هذا الفرع.' : 'لا توجد أسئلة بانتظارك ✓') + '</p>';
    h = awayHtml() + h + shared();
    if (done.length) h += '<h4 class="ask-h">ردودك الأخيرة</h4>' + done.map(function (q) {
      return '<article class="ask-q" data-ask-done="' + esc(q.id) + '">' + fate(q) + tag(q, S.data.many) + about(q) + '<p class="ask-t">' + esc(q.body) + '</p>' + pics(q, true) + docRows(q) + thread(q) + (q.people && q.people.length ? '<p class="ask-s">مضاف للتعليق: ' + q.people.map(function (p) { return esc(p.name); }).join('، ') + '</p>' : '') + told(q) + remark(q) + '</article>';
    }).join('');
    /* no box to write in here: say where */
    if (done.length >= 10) h += '<p class="ask-note" data-ask-older>تظهر هنا آخر 10 ردود. للإضافة على سؤال أقدم، أرسلها في «طلب تعديل».</p>';
    if (!qs.length) h += '<p class="ask-note" data-ask-where>' + (done.length ? 'للإضافة على سؤال مغلق اضغط «كتابة تعليق» أسفله. ' : '') + 'للكتابة إلى الدعم الفني في موضوع جديد: <button type="button" class="mr-link" data-ask-request>طلب تعديل</button></p>';
    return h;
  }
  /* one question or request the owner added me to: what it says, its answers, its attachments, its conversation. Reading and commenting only. */
  function shared() {
    var l = S.data && S.data.shared || []; if (!l.length) return '';
    return '<section class="ask-shared"><h4 class="ask-h">أضافك المدير للتعليق</h4>' + l.map(function (i) {
      return '<article class="ask-q" data-ask-shared="' + esc(i.id) + '">' + tag(i, S.data.many) + '<p class="ask-s">' + (i.type === 'request' ? 'طلب تعديل ' + esc(i.number) + ' من ' : 'سؤال ' + esc(i.number) + ' لـ') + esc(i.who) + ' · ' + esc(stamp(i.at)) + '</p><p class="ask-t">' + esc(i.body) + '</p>' + (i.why ? '<p class="ask-s">' + esc(i.why) + '</p>' : '') + pics({ pictures: i.pictures }, true) +
        (i.image_path ? '<button type="button" class="mr-link" data-ask-photo="' + esc(i.image_path) + '">عرض صورة الشاشة</button>' : '') + (w.SSMPDFiles ? w.SSMPDFiles.sent((i.docs || []).concat(i.files || [])) : '') +
        ((i.answers || []).length ? '<div class="ask-thread">' + i.answers.map(function (a) { return '<div class="ask-cm"><small><b>رد ' + esc(i.who) + '</b> · ' + esc(stamp(a.at)) + '</small><p>' + esc(a.text || 'صورة') + '</p>' + (a.photo_path ? '<button type="button" class="mr-link" data-ask-photo="' + esc(a.photo_path) + '">عرض الصورة</button>' : '') + '</div>'; }).join('') + '</div>' : '') +
        '<div data-itk="' + (i.type === 'request' ? 'request' : 'question') + ':' + esc(i.id) + '"></div></article>';
    }).join('') + '</section>';
  }
  function fillShared(P) { if (!w.SSMPDTalk || !S.data) return; var x = {}; (S.data.shared || []).forEach(function (i) { x[(i.type === 'request' ? 'request' : 'question') + ':' + i.id] = { talk: i.talk, people: i.people, can: i.can !== false, files: i.type === 'request' && !!(att && att.can_add && att.comments) }; }); w.SSMPDTalk.fill(P, x, load); }
  function everyone() {
    if (!S.all) return S.err ? '' : '<p class="mr-hint">جارٍ التحميل…</p>';
    var note = '<article class="ask-q"><p class="ask-t">القرارات والأمور المالية بموافقتك وحدك</p><p class="ask-s">ردودهم للعلم، ولا يُنفَّذ منها شيء دون موافقتك.</p></article>', it = S.all.items || [];
    return (it.length ? it.map(function (q) {
      var a = q.answered_at, open = q.status === 'new', said = comments(q).length;
      return '<article class="ask-q" data-ask-row="' + esc(q.id) + '"><span class="ask-pill ' + (!open ? 'ok">' + (a ? 'تم الرد' : 'مغلق') : 'wait">' + (said ? 'جارٍ الرد' : 'بانتظار ' + esc(ago(q.created_at)))) + '</span>' + tag(q, S.all.many) + about(q, true) + '<p class="ask-t">' + esc(q.name) + ': ' + esc(q.body) + '</p>' + pics(q) + docRows(q) +
        (said ? thread(q) : q.status === 'closed' ? '<p class="ask-s">أُغلق دون رد</p>' : '<p class="ask-s">' + (q.seen_at ? 'تم الاطلاع على السؤال' : 'لم يُفتح السؤال بعد') + (q.reminders ? ' · أُرسل تذكير مرة' : '') + '</p>') + (said ? '' : sentFiles(had(q))) + '</article>';
    }).join('') : '<p class="mr-empty">لا توجد أسئلة مرسلة حتى الآن.</p>') + note;
  }
  function paint() { if (!S.pop || S.pop.hidden) return; var R = w.SSMPDModRequest; if (R && R.hold) R.hold(panel(), draw); else draw(); }
  function draw() {
    var P = panel(), y = S.pop.scrollTop; P.innerHTML = head() + (S.view === 'all' ? everyone() : mine());
    P.querySelectorAll('[data-ask-q]').forEach(function (el) { var q = find(el.getAttribute('data-ask-q')); if (q) sendState(q); }); S.pop.scrollTop = y; nearPics(); if (S.view === 'mine') fillShared(P); if (S.view === 'mine' && S.data && w.SSMPDModRequest && w.SSMPDModRequest.typing) w.SSMPDModRequest.typing(P);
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
  function pick(q, f) { return shrink(f).then(function (b) { var x = draft(q); x.file = b; x.path = ''; S.err = ''; S.errId = ''; paint(); }, function () { fail(q, 'تعذّرت قراءة الصورة — أعد تصويرها أو اختر صورة أخرى'); }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  /* the same comment tried again keeps its key, so the server takes it once; anything changed → a new one */
  function keyOf(x) {
    var sig = JSON.stringify([x.choice, x.text.trim(), x.path, x.file && x.file.size, x.files ? x.files.items.map(function (f) { return [f.name, f.file.size]; }) : []]);   /* no list yet = an empty list: the key stays */
    if (x.sig !== sig) { x.sig = sig; x.key = uuid(); }
    return x.key;
  }
  /* the question as it is drawn now: another one may be opened or written while this one's files go up */
  function live(q) { function el() { return panel().querySelector('[data-ask-q="' + q.id + '"]') || panel(); } return { querySelector: function (s) { return el().querySelector(s); }, querySelectorAll: function (s) { return el().querySelectorAll(s); } }; }
  function send(q) {
    if (S.busy || !ready(q)) return Promise.resolve(false);
    var x = draft(q), c = client(), up = Promise.resolve(), key = keyOf(x); S.busy = q.id; S.err = ''; S.errId = ''; paint();
    if (x.file) { var path = 'ask/' + S.data.me + '/' + uuid() + '.jpg'; up = late(c.storage.from(BUCKET).upload(path, x.file, { upsert: false, contentType: 'image/jpeg' }), 60000).then(function (r) { if (r.error) throw new Error('لم يتم رفع الصورة — حاول مرة أخرى'); x.path = path; x.file = null; x.sig = ''; keyOf(x); x.key = key; }); }
    return up.then(function () { return count(x) ? late(w.SSMPDFiles.send(x.files, S.data.me, live(q)), 300000) : []; })
      .then(function (fs) { return rpc('claude_question_comment', { p_id: q.id, p_key: key, p_choice: x.choice || null, p_text: x.text.trim(), p_photo: x.path || null, p_files: fs }); })
      .then(function () { S.busy = ''; S.told = q.id; forget(q); S.done[q.id] = true; return load().then(function () { var el = panel().querySelector('[data-ask-q="' + q.id + '"] [data-ask-sent]'); if (el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest' }); return true; }); }, function (e) { S.busy = ''; fail(q, e.shown ? '' : e.message || 'لم يُرسل الرد — حاول مرة أخرى'); return false; });
  }
  /* «اسأل كلود» / a comment: the same key when it is tried again, so the server takes it once */
  function message(q, kind, x, text) {
    if (x.msig !== kind + text) { x.msig = kind + text; x.mkey = uuid(); }
    return rpc('claude_question_message', { p_id: q.id, p_key: x.mkey, p_kind: kind, p_text: text });
  }
  function clarify(q) {
    var x = draft(q), t = x.text.trim(); if (S.busy || !t) return; S.busy = q.id; S.err = ''; S.errId = ''; paint();
    return message(q, 'ask', x, t).then(function () { S.busy = ''; S.told = q.id; forget(q); return load(); }, function (e) { S.busy = ''; fail(q, e.message || 'لم يُرسل سؤالك. حاول مرة أخرى.'); });
  }
  function sendRemark(q) {
    var v = S.note, t = v && v.text.trim(), id = v && v.id; if (!t || v.busy) return; v.busy = true; v.err = ''; paint();
    return message(q, 'comment', v, t).then(function () { delete S.notes[id]; if (S.note === v) S.note = null; S.told = id; return load(); }, function (e) { v.busy = false; v.err = e.message || 'لم يُرسل التعليق. حاول مرة أخرى.'; paint(); });
  }
  /* «خلصت»: what is still in the box is sent first */
  function finish(q) {
    if (S.busy) return Promise.resolve();
    var x = draft(q);
    return (drafted(x) ? send(q) : Promise.resolve(true)).then(function (ok) {
      if (!ok) return;
      S.busy = q.id; S.err = ''; S.errId = ''; paint();
      return rpc('claude_question_done', { p_id: q.id }).then(function () { S.busy = ''; forget(q); S.done[q.id] = true; return load(); }, function (e) { S.busy = ''; fail(q, e.message || 'لم يتم التسجيل — حاول مرة أخرى'); });
    });
  }
  function photo(path) {
    var win = null; try { win = w.open('', '_blank'); } catch (e) {}
    client().storage.from(BUCKET).createSignedUrl(path, 300).then(function (r) { if (r.error || !r.data) throw new Error(); if (win) win.location.href = r.data.signedUrl; else w.open(r.data.signedUrl, '_blank'); })
      .catch(function () { if (win) try { win.close(); } catch (_) {} fail(null, 'تعذّر فتح الصورة'); });
  }
  function onClick(e) {
    var t = e.target.closest('button'); if (!t) return;
    if (t.hasAttribute('data-ask-close')) return close();
    if (t.hasAttribute('data-br-else')) return R().elseGo(t);
    if (t.hasAttribute('data-ask-back')) { S.view = S.hist.pop() || 'mine'; paint(); return load(); }
    var v = t.getAttribute('data-ask-go'); if (v) { if (v !== S.view) { S.hist.push(S.view); S.view = v; S.err = ''; paint(); load(); } return; }
    if (t.hasAttribute('data-rf-open')) return w.SSMPDFiles.open(t);
    if (t.hasAttribute('data-rf-retry')) { var again = find(t.getAttribute('data-rf-retry')); return again && send(again); }
    if (t.hasAttribute('data-rf-x')) { var k = find(t.getAttribute('data-rf-key')); if (k && !S.busy) { chosen(k).items.splice(+t.getAttribute('data-rf-x'), 1); chosen(k).err = ''; paint(); } return; }
    if (t.hasAttribute('data-ask-request')) { close(); return w.SSMPDModRequest && w.SSMPDModRequest.open('form'); }
    if (t.hasAttribute('data-ask-photo')) return photo(t.getAttribute('data-ask-photo'));
    if (t.hasAttribute('data-ask-pic')) { var g = t.getAttribute('data-ask-pic'); if ((P[g] || {}).url) openPic(t.getAttribute('data-ask-pics').split('|'), g, t); else fetchPic(g); return; }
    var q = find(t.getAttribute('data-id')); if (!q || S.busy === q.id) return; var x = draft(q);   /* sending one does not stop the others */
    if (t.hasAttribute('data-ask-choice')) { var c = q.choices[+t.getAttribute('data-ask-choice')]; x.choice = x.choice === c ? '' : c; delete S.done[q.id]; keep(q); }
    else if (t.hasAttribute('data-ask-more')) x.more = true;
    else if (t.hasAttribute('data-ask-nofile')) { x.file = null; x.path = ''; }
    else if (t.hasAttribute('data-ask-reopen')) { x.reopen = true; x.more = true; }
    else if (t.hasAttribute('data-ask-send')) return send(q);
    else if (t.hasAttribute('data-ask-finish')) return finish(q);
    else if (t.hasAttribute('data-ask-clarify')) return clarify(q);
    else if (t.hasAttribute('data-ask-remark')) return sendRemark(q);
    else if (t.hasAttribute('data-ask-remark-open')) { S.note = S.notes[q.id] || (S.notes[q.id] = { id: q.id, text: '' }); paint(); panel().querySelector('[data-ask-note-text]').focus(); return; }
    S.err = ''; S.errId = ''; paint();
    var el = panel().querySelector('[data-ask-q="' + q.id + '"]'), f = el && (t.hasAttribute('data-ask-reopen') ? el.querySelector('textarea') : t.hasAttribute('data-ask-choice') ? el.querySelector('[data-ask-choice="' + t.getAttribute('data-ask-choice') + '"]') : t.hasAttribute('data-ask-more') ? el.querySelector('textarea') : null); if (f) f.focus();
  }
  /* called with the server's answer: changed = it was read just now; fresh = a question arrived while the page is open → the card shows on this screen too */
  function show(data, changed, fresh) {
    S.data = data; if (fresh) S.extra = tabNow(); watch(); paintCard();
    if (changed && S.pop && !S.pop.hidden && S.view === 'all') { var my = epoch; rpc('claude_questions_all').then(function (r) { if (my !== epoch) return; S.all = r; paint(); }, function () {}); return; }
    if (S.pop && !S.pop.hidden && !S.busy && S.view === 'mine' && !(d.activeElement && d.activeElement.tagName === 'TEXTAREA' && d.activeElement.value)) paint(); }
  w.SSMPDAsk = { show: show, open: openWindow, close: close, moved: moved, _state: S };
})(window, document);
