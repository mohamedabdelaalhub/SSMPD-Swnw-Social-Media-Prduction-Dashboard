/* «طلب تعديل» — زرار في الشريط العلوي لأي موظف مسجّل (owner approved building it 2026-12-15, help 'modification-request').
   - النموذج: وصف المشكلة / التعديل المطلوب + سكرين شوت اختياري (png / jpeg، 2 ميجا بالكتير) + تنبيه واضح: ممنوع بيانات مرضى.
   - السياق بيتسجّل لوحده: اسم الموظف والوقت والفرع بيسجّلهم السيرفر؛ الصفحة بتبعت اسم الشاشة المفتوحة بس.
   - الطلب بيتحفظ الأول (رقم + حالة «جديد»)، وبعدين edge function modification-request-notify بتبعت إيميل لـ Muse فيه الرقم والملخص بس
     (من غير الصورة). لو الإيميل فشل الطلب بيفضل محفوظ، والإدارة تدوس «أعد الإرسال».
   - الموظف بيشوف طلباته هو بس («طلباتي»)؛ المالك والإدارة (سوبر أدمن / مدير عام) بيشوفوا «كل الطلبات» ويغيّروا الحالة ويعيدوا الإرسال.
   «مشكلتك اتحلت؟» (owner 2026-12-22): 10 minutes after «اتعمل» the sender is asked on the same request; a small number on the button.
   Branches (20261229710000): the lists and numbers follow the branch picked in the top bar, by the server; «كل الفروع» → each row says its branch;
   what waits in another branch is one line without its words (elseHtml), and a press switches the branch. An unsent draft stays.
   Files (owner 2026-12-24): up to 3 (PDF / Excel / Word / picture) with the request and with «لسه فيه مشكلة» — request-files.js, mig 20261224430000. With a comment: item-talk.js, mig 20261229830000.
   Server: modification_request_* RPCs (supabase/migrations/20261215400000_modification_requests.sql), bucket 'modification-requests'.
   Rule 9: the managers' tab shows only when the server says is_manager; every refusal shows the server's words. */
(function (w) {
  'use strict';
  if (w.SSMPDModRequest) return;
  var d = w.document, BUCKET = 'modification-requests', MAX_BYTES = 2 * 1024 * 1024, MAX_CHARS = 2000, MIN_CHARS = 10;
  var TYPES = { 'image/png': 'png', 'image/jpeg': 'jpg' };
  var ST = { new: 'جديد', in_progress: 'قيد التنفيذ', done: 'اتعمل', rejected: 'مرفوض' };
  var MAIL = { pending: 'الإيميل لسه ما اتبعتش', sending: 'الإيميل بيتبعت…', sent: 'الإيميل اتبعت ✓', failed: 'الإيميل ما اتبعتش' };
  var S = { pop: null, view: 'form', hist: [], me: null, all: null, filter: '', q: '', busy: false, err: '', note: '', ctx: null, file: null, text: '', last: null, fu: {}, fc: null, ff: '', ask: null, askText: '',
    att: null /* files the server knows */, files: null, askFiles: null /* chosen now: form / «لسه فيه مشكلة» */ };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? late(c.rpc(n, a || {}), READS.test(n) ? 20000 : 0).then(function (r) { if (r.error) throw new Error(r.error.message || 'حصل خطأ'); return r.data; }) : Promise.reject(new Error('مفيش اتصال بالسيرفر')); }
  /* a server that never answers (2026-12-29): a READ is given up after 20 seconds, so a window never waits for ever without its boxes. Sending a new request has no key, so it is not cut. */
  var READS = /^(claude_questions(_pulse)?|modification_request_(mine|list|followups|talks))$/;
  function late(p, ms) { return !ms ? Promise.resolve(p) : new Promise(function (ok, no) { var t = w.setTimeout(function () { no(new Error('تعذّر الاتصال بالخادم. أعد المحاولة.')); }, ms); Promise.resolve(p).then(function (v) { w.clearTimeout(t); ok(v); }, function (e) { w.clearTimeout(t); no(e); }); }); }
  /* drawing a window again never takes the box from under the person's hands (2026-12-29: the letters after it went nowhere): the same box gets the cursor back, and the window its place */
  var BOX = ['data-ask-text', 'data-ask-note-text', 'data-i-com', 'data-i-q', 'data-mr-body', 'data-mr-still', 'data-mr-q', 'data-mr-note'];
  function mark(el) { var k = el.closest('[data-itk]'); return (k ? k.getAttribute('data-itk') : '') + BOX.map(function (n) { return el.hasAttribute(n) ? n + '=' + el.getAttribute(n) : ''; }).join('|'); }
  /* a phone keyboard holds the word in the box until it is finished; a box drawn again inside that word gets the letters twice. The drawing waits for the end of the word (or for a press elsewhere). */
  var word = null, wait = [], timer = 0;
  function midWord() { return !!word && word.isConnected && word === d.activeElement; }
  function later() { w.clearTimeout(timer); timer = w.setTimeout(function () { if (midWord()) return; word = null; var l = wait; wait = []; l.forEach(function (x) { if (x.P.isConnected) hold(x.P, x.draw); }); }, 400); }   /* not under a press that has begun */
  d.addEventListener('compositionstart', function (e) { word = e.target; }, true);
  ['compositionend', 'focusout', 'click'].forEach(function (n) { d.addEventListener(n, function () { if (!word) return; word = null; later(); }, true); });
  function hold(P, draw) {
    if (word && !midWord()) { word = null; later(); }
    if (midWord() && P.contains(word)) { if (!wait.some(function (x) { return x.P === P && x.draw === draw; })) wait.push({ P: P, draw: draw }); return; }
    var a = d.activeElement, on = a && P.contains(a) && /^(TEXTAREA|INPUT)$/.test(a.tagName) && BOX.some(function (n) { return a.hasAttribute(n); }), k = on && mark(a), at = on && [a.selectionStart, a.selectionEnd], v = on && a.value, O = P.parentNode, y = P.scrollTop, z = O.scrollTop;
    draw();
    if (on && !P.contains(d.activeElement)) {
      var n = [].filter.call(P.querySelectorAll(a.tagName), function (x) { return mark(x) === k; })[0];
      if (n && !n.disabled) { if (n.hasAttribute('data-mr-note')) n.value = v; n.focus({ preventScroll: true }); try { n.setSelectionRange(at[0], at[1]); } catch (e) { /* a box without a selection */ } }
    }
    if (P.scrollTop !== y) P.scrollTop = y; if (O.scrollTop !== z) O.scrollTop = z;
  }
  function notify(id) {
    var c = client(); if (!c || !c.functions) return Promise.resolve({ status: 'failed' });
    return c.functions.invoke('modification-request-notify', { body: { id: id } }).then(function (r) {
      if (r.error) return { status: 'failed' };
      return r.data || { status: 'failed' };
    }, function () { return { status: 'failed' }; });
  }
  function num(n) { return Number(n || 0).toLocaleString('ar-EG-u-nu-latn'); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function toast(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m); }
  function uuid() {
    if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID();
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); });
  }

  /* ---------- the screen the employee is on (label only; name / branch / time are recorded by the server) ---------- */
  function context() {
    var a = admin() || {}, btn = d.querySelector('#tabs-bar .tab-btn.active') || d.querySelector('.tab-btn.active'), key = '', label = '';
    if (btn) { key = btn.getAttribute('data-tab') || ''; label = (btn.textContent || '').trim(); }
    if (!key) { try { key = w.sessionStorage.getItem('ssmpd_active_tab') || ''; } catch (e) {} }
    var sec = d.querySelector('#brand-section-name .brand-section');
    if (sec && sec.textContent.trim()) label = sec.textContent.trim();
    var branch = '';
    try { var B = w.SSMPDBranches && w.SSMPDBranches.context && w.SSMPDBranches.context(); if (B && B.branches) { var b = B.branches.filter(function (x) { return x.id === B.active_branch_id; })[0]; branch = b ? b.name_ar : ''; } } catch (e) {}
    return { screen: /^[A-Za-z0-9_:.-]{0,60}$/.test(key) ? key : '', label: label.replace(/\s+/g, ' ').slice(0, 120), name: a.name || a.email || '', branch: branch, at: new Date() };
  }

  /* ---------- shell ---------- */
  function ensurePop() {
    if (S.pop && d.body.contains(S.pop)) return S.pop;
    var p = d.createElement('div'); p.className = 'mr-pop'; p.setAttribute('data-mr-pop', ''); p.hidden = true;
    p.innerHTML = '<div class="mr-panel" data-mr-panel role="dialog" aria-modal="true" aria-label="طلب تعديل" tabindex="-1"></div>';
    p.addEventListener('click', function (e) { if (e.target === p) close(); });
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } });
    p.querySelector('[data-mr-panel]').addEventListener('click', onClick);
    p.querySelector('[data-mr-panel]').addEventListener('input', onInput);
    p.querySelector('[data-mr-panel]').addEventListener('change', onChange);
    p.querySelector('[data-mr-panel]').addEventListener('fdp-other', function (e) { takeMixed(e.detail); });
    d.body.appendChild(p); S.pop = p; return p;
  }
  function panel() { return ensurePop().querySelector('[data-mr-panel]'); }
  function close() { if (S.pop) S.pop.hidden = true; S.busy = false; }
  function go(v) { if (S.view !== v) S.hist.push(S.view); S.view = v; S.err = ''; S.note = ''; load(); }
  function back() { S.view = S.hist.pop() || 'form'; S.err = ''; S.note = ''; load(); }

  function open(view) {
    if (!admin()) return Promise.resolve(false);
    S.ctx = context(); S.view = view || 'form'; S.ff = ''; S.ask = null; S.askText = ''; S.hist = []; S.err = ''; S.note = ''; S.last = null; S.q = '';
    var p = ensurePop(); if (d.body.lastElementChild !== p) d.body.appendChild(p);   /* above «أسئلة الدعم الفني» when that one is open */
    p.hidden = false;
    return load().then(function () { var P = panel(); if (!P.contains(d.activeElement)) try { P.focus(); } catch (e) {} return true; });   /* a box pressed while the rest was loading keeps the cursor */
  }
  var turn = 0;   /* another branch was picked: an answer that was asked for before it is not shown */
  function load() {
    paint(); var my = turn;
    var p = rpc('modification_request_mine').then(function (m) { if (my === turn) S.me = m; }, function (e) { S.err = e.message; });
    if (S.view === 'all') p = p.then(function () {
      if (!S.me || !S.me.is_manager) { S.view = 'form'; return; }
      return rpc('modification_request_list', { p_status: S.filter || null }).then(function (r) { if (my === turn) S.all = r; }, function (e) { S.all = null; S.err = e.message; });
    });
    /* the list first; the rest beside each other, so one slow answer does not hold the others */
    /* what this list shows is not new any more */
    p.then(function () { if (my === turn && S.view !== 'form' && S.me && S.me.at) rpc('support_replies_seen', { p_kind: 'request', p_at: S.me.at }).catch(function () {}); });
    return p.then(function () { if (S.view !== 'form') paint(); return Promise.all([followups(), files(), talks()]); }).then(paint).then(toAt);
  }

  /* ---------- «مشكلتك اتحلت؟» (due is computed by the server; a server without the RPC just shows nothing) ---------- */
  function followups() {
    var all = S.view === 'all', my = turn;
    return rpc('modification_request_followups', { p_all: all }).then(function (r) {
      if (my !== turn) return; if (!all) S.away = r && r.elsewhere || [];
      var m = {}; (r && r.items || []).forEach(function (i) { m[i.id] = i; });
      S.fu = m; S.fc = r && r.counts || null;
      if (!all) dot_(S.fc && S.fc.due);
    }, function () { S.fu = {}; S.fc = null; });
  }
  /* ---------- the conversation of each request (item-talk.js; a server without 20261226130000 → nothing is shown) ---------- */
  function talks() {
    var all = S.view === 'all', my = turn; if (S.view !== 'mine' && !all) return;
    return rpc('modification_request_talks', { p_all: all }).then(function (r) {
      if (!r || !r.items || (S.view === 'all') !== all || my !== turn) return; var m = {}; r.items.forEach(function (i) { m[i.id] = i; }); S.talk = { m: m, decider: r.decider, can: r.can_write, all: all }; S.talkErr = false;
      return w.SSMPDTalk || Promise.all([w.SSMPDLazy.css('assets/css/item-talk.css?v=h-9589fde08275'), w.SSMPDLazy.script('assets/js/item-talk.js?v=h-be50a5ad5794')]);
    }).catch(function (e) { if (S.talk && S.talk.all === all && w.SSMPDTalk) return; S.talk = null; S.talkErr = !/could not find the function|function not found/i.test(e && e.message); });
  }
  /* the typing sign (support-typing.js); its file loads with the first list that is drawn */
  function typing(P) { if (w.SSMPDTyping) return w.SSMPDTyping.put(P); if (!w.SSMPDLazy || typing.on) return; typing.on = true; Promise.all([w.SSMPDLazy.css('assets/css/support-typing.css?v=h-ddf4d23c1027'), w.SSMPDLazy.script('assets/js/support-typing.js?v=h-636f92c17950')]).then(function () { if (w.SSMPDTyping) w.SSMPDTyping.put(P); }).catch(function () { typing.on = false; }); }
  /* every word of the typing sign and of «it arrived», in one place (support-typing.js, ask-staff.js and item-talk.js read them here). The bell always gets the reply; a phone only when it is switched on. */
  var WORDS = { typing: 'الدعم الفني يكتب الآن', review: 'تتم مراجعة رسالتك', told: 'وصلت رسالتك. يمكنك إغلاق الشاشة، وسيظهر الرد في الإشعارات.' };
  /* ---------- branches: a small word on the row, and one quiet line for what waits in another branch ---------- */
  function brTag(name, many) { return many && name ? '<span class="mr-br">' + esc(name) + '</span>' : ''; }
  function count(n, w) { return n === 1 ? w[0] : n === 2 ? w[1] : num(n) + ' ' + (n <= 10 ? w[2] : w[3]); }
  var REPLY = ['رد جديد واحد', 'ردّان جديدان', 'ردود جديدة', 'ردًا جديدًا'], AWAY = { question: { w: ['سؤال مفتوح واحد', 'سؤالان مفتوحان', 'أسئلة مفتوحة', 'سؤالًا مفتوحًا'], end: '' }, request: { w: ['طلب واحد', 'طلبان', 'طلبات', 'طلبًا'], end: ' بانتظار تأكيدك' } };
  function elseHtml(list, kind) {
    var K = AWAY[kind]; return (list || []).map(function (x) {
      return '<button type="button" class="br-else" data-br-else="' + esc(x.branch_id || '') + '" data-br-go="' + (Number(x.n) ? '' : esc(x.go || '')) + '"><span>لديك ' + [Number(x.n) && count(Number(x.n), K.w) + K.end, Number(x.replies) && count(Number(x.replies), REPLY)].filter(Boolean).join(' و') + ' في ' + esc(x.name) + '</span><b>' + (x.branch_id ? 'الانتقال إلى الفرع' : 'عرض كل الفروع') + '</b></button>';
    }).join('');
  }
  function elseGo(b) { var B = w.SSMPDBranches; if (!B || !B.pick || b.disabled) return Promise.resolve(false); b.disabled = true; var go = b.getAttribute('data-br-go'); /* nothing but new replies there: the window that shows them opens */ return B.pick(b.getAttribute('data-br-else')).then(function () { if (go === 'request' && !(S.pop && !S.pop.hidden)) open('mine'); else if (go === 'question') askOpen('mine'); return true; }, function (e) { b.disabled = false; toast(e.message || 'تعذّر تغيير الفرع'); return false; }); }
  function talkBox(id) { return S.talk && w.SSMPDTalk ? '<div data-itk="request:' + esc(id) + '"></div>' : ''; }
  function fillTalks(P) {
    if (!S.talk || !w.SSMPDTalk) return; var x = {};
    [].forEach.call(P.querySelectorAll('[data-itk]'), function (el) { var k = el.getAttribute('data-itk'), i = S.talk.m[k.slice(8)] || {}; x[k] = { talk: i.talk, people: i.people, decider: S.talk.decider, can: S.talk.can, files: canAdd() && !!S.att.comments }; });
    w.SSMPDTalk.fill(P, x, talks);
  }
  /* opened from the bell: that request, in «طلباتي» or in the managers' list */
  function toAt() { var id = S.at, el = id && S.pop && S.pop.querySelector('[data-itk="request:' + id + '"]'); if (!id) return; if (!el && S.view === 'mine' && S.me && S.me.is_manager) { S.view = 'all'; return load(); } S.at = ''; if (el) el.closest('li').scrollIntoView({ block: 'center' }); }
  function openAt(id) { S.at = String(id || ''); S.filter = ''; return open('mine'); }
  function talkHeard() { if (S.pop && !S.pop.hidden && (S.view === 'mine' || S.view === 'all') && !S.busy && !S.ask && S.talk) { var f = d.activeElement; if (f && S.pop.contains(f) && /^(TEXTAREA|INPUT|SELECT)$/.test(f.tagName) && (f.value || f.tagName !== 'TEXTAREA')) return;   /* an empty box keeps its cursor through a redraw */ Promise.resolve(talks()).then(function () { hold(panel(), function () { fillTalks(panel()); }); }); } }
  /* ---------- files (request-files.js loads with the window; without it or without the server's list there is no button) ---------- */
  function files() {
    var all = S.view === 'all';
    return Promise.resolve().then(function () { return w.SSMPDFiles || w.SSMPDLazy.script('assets/js/request-files.js?v=h-7bc0286cc8b2'); }).then(function () { var F = w.SSMPDFiles; S.files = S.files || F.list(); S.askFiles = S.askFiles || F.list(); return F.read(all); })
      .then(function (r) { if ((S.view === 'all') === all) S.att = r; }, function () { S.att = null; });
  }
  function canAdd() { return !!(w.SSMPDFiles && S.att && S.att.can_add); }
  function hasFiles(L) { return !!(L && L.items.length); }
  function sentFiles(id, round) { return S.att ? w.SSMPDFiles.sent(S.att.items.filter(function (f) { return f.request_id === id && (f.round || '') === (round || ''); })) : ''; }
  function dot_(n) {
    var b = d.getElementById('modreq-btn'); S.due = Number(n || 0); if (!b) return;
    var dot = b.querySelector('.mr-dot');
    if (!S.due) { if (dot) dot.remove(); b.title = 'طلب تعديل'; return; }
    if (!dot) { dot = d.createElement('span'); dot.className = 'mr-dot'; b.appendChild(dot); }
    dot.textContent = num(S.due); b.title = 'طلب تعديل — فيه رد مستني تأكيدك';
  }
  var seen = 0, seenFor = '';
  function peek() {
    var a = admin(); if (!a || !client()) return;
    if (seenFor === a.id && Date.now() - seen < 300000) return dot_(S.due);
    seenFor = a.id; seen = Date.now(); var my = turn;
    rpc('modification_request_followups', { p_all: false }).then(function (r) { if (my === turn) dot_(r && r.counts && r.counts.due); }, function () {});
  }
  function thread(f, mine) {
    var rounds = f && f.rounds || [];
    if (!rounds.length) return '';
    return '<div class="mr-thread">' + rounds.map(function (x) {
      return (x.answer === 'still' && x.reply ? '<p><b>رد الإدارة وقتها:</b> ' + esc(x.reply) + '</p>' : '') +
        '<p class="mr-me"><b>' + (mine ? 'أنت' : 'الموظف') + ':</b> ' + esc(x.answer === 'still' ? x.text : 'اتحلت') + ' <span>(' + esc(when(x.at)) + ')</span></p>' + sentFiles(f.id, x.at);
    }).join('') + '</div>';
  }
  function askHtml(r) {
    var f = S.fu[r.id]; if (!f) return '';
    var h = thread(f, true);
    if (f.state === 'still') h = '<span class="mr-tag mr-tag-still">رجّعت الطلب #' + esc(r.number) + ' — لسه فيه مشكلة</span>' + h;
    if (f.state === 'solved') h += '<span class="mr-tag mr-tag-solved">✓ قلت إنها اتحلت</span>';
    if (f.state !== 'ask') return h;
    var id = esc(r.id);
    return h + '<div class="mr-ask"><b>مشكلتك اتحلت؟</b><div class="mr-two"><button type="button" class="btn btn-primary" data-mr-act="solved" data-id="' + id + '"' + (S.busy ? ' disabled' : '') + '>أيوه، اتحلت</button>' +
      '<button type="button" class="btn ghost" data-mr-act="still" data-id="' + id + '">لسه فيه مشكلة</button></div>' +
      (S.ask === r.id ? '<label class="mr-lbl" for="mr-still">إيه اللي لسه بيحصل؟</label><textarea id="mr-still" data-mr-still rows="3" maxlength="20000"></textarea><p class="mr-hint">ممنوع بيانات مرضى.</p>' + (canAdd() ? w.SSMPDFiles.html(S.askFiles, 'still', w.SSMPDFiles.COUNT, { busy: S.busy }) : '') +
        '<div class="mr-two"><button type="button" class="btn btn-primary" data-mr-act="send-still" data-id="' + id + '"' + (S.busy ? ' disabled' : '') + '>ابعت على نفس الطلب</button><button type="button" class="btn ghost" data-mr-act="cancel-still">رجوع</button></div>' : '') + '</div>';
  }
  function answer(id, v) {
    var f = S.fu[id], txt = v === 'still' ? S.askText.trim() : '', L = v === 'still' && hasFiles(S.askFiles) ? S.askFiles : null;
    if (!f || S.busy || v === 'still' && S.askFiles && S.askFiles.wait) return Promise.resolve();
    if (v === 'still' && txt.length < 3) { S.err = 'اكتب إيه اللي لسه بيحصل (3 حروف على الأقل)'; paint(); return Promise.resolve(); }
    S.busy = true; S.err = ''; S.note = ''; paint();
    return (L ? w.SSMPDFiles.send(L, admin().id, panel()).then(function (p) { return rpc('modification_request_still_files', { p_id: id, p_text: txt, p_round: f.round, p_files: p }); })
      : rpc('modification_request_followup_answer', { p_id: id, p_answer: v, p_text: txt, p_round: f.round })).then(function (r) {
      S.busy = false; S.ask = null; S.askText = ''; if (S.askFiles) S.askFiles = w.SSMPDFiles.list();
      S.note = v === 'still' ? 'رجّعنا الطلب #' + r.number + ' للإدارة.' : 'شكرًا — اتسجّل إن الطلب #' + r.number + ' اتحل.';
      return load();
    }, function (e) { S.busy = false; S.err = e.shown ? '' : e.message; paint(); });
  }

  function head(title) {
    return '<div class="mr-head">' + (S.hist.length ? '<button type="button" class="mr-x" data-mr-back aria-label="رجوع" title="رجوع">→</button>' : '') +
      '<h3>' + esc(title) + '</h3><button type="button" class="mr-x" data-mr-close aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      '<div class="mr-tabs">' + tab('form', 'طلب جديد') + tab('mine', 'طلباتي') + (S.me && S.me.is_manager ? tab('all', 'كل الطلبات') : '') + '</div>' +
      (S.err ? '<p class="mr-err" role="alert">' + esc(S.err) + '</p>' : '') + (S.talkErr && (S.view === 'mine' || S.view === 'all') ? '<p class="mr-err" role="alert" data-mr-talk-err>تعذّر تحميل خانة التعليقات. <button type="button" class="mr-link" data-mr-act="talks">إعادة المحاولة</button></p>' : '') + (S.note ? '<p class="mr-ok" role="status">' + esc(S.note) + '</p>' : '');
  }
  function tab(v, t) { return '<button type="button" class="mr-tab' + (S.view === v || (v === 'form' && S.view === 'sent') ? ' on' : '') + '" data-mr-go="' + v + '">' + t + '</button>'; }
  function paint() { hold(panel(), draw); }
  function draw() {
    var P = panel(), h;
    if (S.view === 'sent') h = head('طلب تعديل') + sentHtml();
    else if (S.view === 'mine') h = head('طلباتي') + mineHtml();
    else if (S.view === 'all') h = head('كل طلبات التعديل') + allHtml();
    else h = head('طلب تعديل') + formHtml();
    P.innerHTML = h;
    var t = P.querySelector('[data-mr-body]'); if (t) t.value = S.text;
    var s = P.querySelector('[data-mr-still]'); if (s) s.value = S.askText;
    applyFilter(); fillTalks(P); if (P.querySelector('[data-itk]')) typing(P);
  }

  /* ---------- form ---------- */
  function most() { return Number(S.me && S.me.max_chars) || MAX_CHARS; }   // a person whose limits were opened: no daily count and a very long text
  function letters() { return num(S.text.length) + (most() > MAX_CHARS ? '' : ' / ' + num(MAX_CHARS)); }
  function left() { return S.me && S.me.daily_limit !== null ? Math.max(0, Number(S.me.daily_limit || 0) - Number(S.me.used_today || 0)) : null; }
  function formHtml() {
    var c = S.ctx || context(), l = left(), full = l === 0;
    return '<div class="mr-warn" role="note"><b>ممنوع بيانات مرضى.</b> ماتكتبش ولا ترفق أسماء مرضى أو أرقام تليفونات أو أرقام قومية أو تقارير أو صور فيها بيانات مريض. اوصف المشكلة في الشاشة بس.</div>' +
      '<dl class="mr-ctx"><div><dt>الموظف</dt><dd>' + esc(c.name || '—') + '</dd></div><div><dt>الشاشة</dt><dd>' + esc(c.label || '—') + '</dd></div>' +
      '<div><dt>الفرع</dt><dd>' + esc(c.branch && c.branch !== 'كل الفروع' ? c.branch : S.me && S.me.branch || 'بيتسجّل من السيرفر') + '</dd></div><div><dt>الوقت</dt><dd>' + esc(when(c.at)) + '</dd></div></dl>' +
      (full ? '<p class="mr-err" role="note" data-mr-full>وصلت إلى الحد اليومي للطلبات الجديدة (' + num(S.me.daily_limit) + ')، لذلك خانة الكتابة متوقفة حتى الغد. للإضافة على طلب سابق، اكتب تعليقًا تحته. <button type="button" class="mr-link" data-mr-go="mine">فتح طلباتي</button></p>' : '') +
      '<label class="mr-lbl" for="mr-body">إيه المشكلة أو التعديل المطلوب؟</label>' +
      '<textarea id="mr-body" data-mr-body rows="5" maxlength="' + most() + '" placeholder="مثلاً: زرار «احفظ» في الشاشة دي مش بيعمل حاجة لما أدوس عليه"' + (full ? ' disabled' : '') + '></textarea>' +
      '<div class="mr-count" data-mr-count>' + letters() + '</div>' +
      '<div class="mr-file"><label class="mr-lbl" for="mr-file">سكرين شوت (اختياري — PNG أو JPG، 2 ميجا بالكتير)</label>' +
      (S.file ? '<div class="mr-chip">' + esc(S.file.name) + ' — ' + num(Math.ceil(S.file.size / 1024)) + ' KB <button type="button" class="mr-link" data-mr-act="clear-img">شيل الصورة</button></div>'
        : '<input id="mr-file" type="file" accept="image/png,image/jpeg" data-fdp-image data-mr-file' + (canAdd() ? ' data-fdp-other' : '') + (full ? ' disabled' : '') + '>') + '</div>' +
      (canAdd() ? w.SSMPDFiles.html(S.files, 'form', w.SSMPDFiles.COUNT, { busy: S.busy, off: full }) : '') +
      (l == null ? '' : '<p class="mr-hint">' + (full ? 'وصلت لحد طلبات النهارده — ابعت الباقي بكرة.' : 'فاضل لك ' + num(l) + ' من ' + num(S.me.daily_limit) + ' طلبات النهارده.') + '</p>') +
      '<div class="mr-actions"><button type="button" class="btn btn-primary" data-mr-act="submit"' + (S.busy || full ? ' disabled' : '') + '>' + (S.busy ? 'بيتبعت…' : 'ابعت الطلب') + '</button>' +
      '<button type="button" class="btn ghost" data-mr-close>إلغاء</button></div>';
  }
  function sentHtml() {
    var r = S.last || {};
    return '<div class="mr-done"><p class="mr-big">طلبك اتسجّل — رقم <b>#' + esc(r.number) + '</b></p>' +
      '<p data-mr-mail>' + esc(r.mail === 'sent' ? 'واتبعت إشعار للمراجعة ✓' : r.mail === 'failed' ? 'الطلب محفوظ، بس الإشعار ما اتبعتش دلوقتي — الإدارة هتعيد إرساله.' : 'بيتبعت إشعار للمراجعة…') + '</p>' +
      '<p class="mr-hint">تقدر تتابع حالته من «طلباتي».</p><p class="mr-hint" data-sup-told>' + WORDS.told + '</p>' +
      '<div class="mr-actions"><button type="button" class="btn btn-primary" data-mr-go="mine">طلباتي</button><button type="button" class="btn ghost" data-mr-act="new">طلب تاني</button>' +
      '<button type="button" class="btn ghost" data-mr-close>قفل</button></div></div>';
  }
  /* an Excel / PDF / Word given to the picture box goes to the files list */
  function takeMixed(files) { var x = w.SSMPDFiles.split(files); if (x.pic) pickFile(x.pic); if (x.rest.length) return w.SSMPDFiles.pick(S.files, x.rest, w.SSMPDFiles.COUNT, paint); }
  function pickFile(f) {
    if (f && canAdd() && !/^image\//.test(f.type)) return takeMixed([f]);
    S.err = '';
    if (!f) { S.file = null; return paint(); }
    if (!TYPES[f.type]) { S.file = null; S.err = 'الصورة لازم تكون PNG أو JPG'; return paint(); }
    if (f.size > MAX_BYTES) { S.file = null; S.err = 'الصورة أكبر من 2 ميجا — صغّرها أو قصّ الجزء المهم'; return paint(); }
    S.file = f; paint();
  }
  function submit() {
    var a = admin(), txt = S.text.trim();
    if (S.busy || !a || S.files && S.files.wait) return Promise.resolve();
    if (txt.length < MIN_CHARS) { S.err = 'اكتب المشكلة أو التعديل المطلوب (10 حروف على الأقل)'; paint(); return Promise.resolve(); }
    S.busy = true; S.err = ''; paint();
    var c = S.ctx || context(), path = null, up = Promise.resolve();
    if (S.file) {
      var cl = client();
      path = a.id + '/' + uuid() + '.' + TYPES[S.file.type];
      up = cl && cl.storage ? cl.storage.from(BUCKET).upload(path, S.file, { upsert: false, contentType: S.file.type }).then(function (r) { if (r.error) throw new Error('الصورة ما اترفعتش — ' + (r.error.message || 'جرّب تاني')); })
        : Promise.reject(new Error('مفيش اتصال بالسيرفر'));
    }
    return up.then(function () { return hasFiles(S.files) ? w.SSMPDFiles.send(S.files, a.id, panel()) : null; })
      .then(function (fs) {
        var p = { body: txt, screen: c.screen, screen_label: c.label, image_path: path };
        return fs ? rpc('modification_request_submit_files', { p: p, p_files: fs }) : rpc('modification_request_submit', { p: p });
      })
      .then(function (r) {
        S.busy = false; S.text = ''; S.file = null; if (S.files) S.files = w.SSMPDFiles.list(); S.last = { id: r.id, number: r.number, mail: 'pending' };
        if (S.me) { S.me.used_today = r.used_today; S.me.daily_limit = r.daily_limit; S.me.max_chars = r.max_chars; }
        S.hist = []; S.view = 'sent'; paint();
        return notify(r.id).then(function (x) { S.last.mail = x && (x.status === 'sent' || x.status === 'already_sent') ? 'sent' : 'failed'; if (S.view === 'sent') paint(); });
      }, function (e) { S.busy = false; S.err = e.shown ? '' : e.message || 'الطلب ما اتسجّلش'; paint(); });   /* shown: written next to the files */
  }

  /* ---------- the employee's own ---------- */
  function badge(s) { return '<span class="mr-st mr-st-' + esc(s) + '">' + esc(ST[s] || s) + '</span>'; }
  function mineHtml() {
    var items = S.me && S.me.items || [];
    if (!S.me || !S.me.items) return '<p class="mr-hint">بيحمّل…</p>';
    var away = elseHtml(S.away, 'request');
    if (!items.length) return away + '<p class="mr-empty">' + (away ? 'لا توجد طلبات منك في هذا الفرع.' : 'مفيش طلبات منك لسه.') + '</p>';
    return away + '<ul class="mr-list">' + items.map(function (r) {
      return '<li class="mr-item"><div class="mr-row"><b>#' + esc(r.number) + '</b>' + badge(r.status) + brTag(r.branch_name, S.me.many) + '<span class="mr-when">' + esc(when(r.created_at)) + '</span></div>' +
        '<div class="mr-meta">' + esc(r.screen_label || r.screen || '—') + '</div><p class="mr-text">' + esc(r.body) + '</p>' + sentFiles(r.id) +
        (r.status_note ? '<p class="mr-reply"><b>رد الإدارة:</b> ' + esc(r.status_note) + '</p>' : '') + askHtml(r) + talkBox(r.id) + '</li>';
    }).join('') + '</ul><details class="mr-how"><summary>إزاي؟</summary>بعد رد الإدارة بـ10 دقايق هيظهر لك سؤال على نفس الطلب. «أيوه، اتحلت» بيقفل المتابعة. «لسه فيه مشكلة» بيرجّع نفس الطلب (نفس الرقم) للإدارة ومعاه كلامك. ولو ما رديتش، الطلب بيفضل «من غير تأكيد» ومش بيتحسب محلول.</details>';
  }

  /* ---------- the managers' screen ---------- */
  function allHtml() {
    var A = S.all; if (!A) return S.err ? '' : '<p class="mr-hint">بيحمّل…</p>';
    var c = A.counts || {}, items = A.items || [];
    var f = '<div class="mr-filters">' + [['', 'الكل', c.all], ['new', 'جديد', c.new], ['in_progress', 'قيد التنفيذ', c.in_progress], ['done', 'اتعمل', c.done], ['rejected', 'مرفوض', c.rejected]].map(function (x) {
      return '<button type="button" class="mr-f' + (S.filter === x[0] ? ' on' : '') + '" data-mr-filter="' + x[0] + '">' + x[1] + ' <em>' + num(x[2]) + '</em></button>';
    }).join('') + '</div>' + (c.mail_failed ? '<p class="mr-err">' + num(c.mail_failed) + ' طلب الإيميل بتاعه ما اتبعتش — دوس «أعد الإرسال» جنبه.</p>' : '');
    if (S.fc) f += '<p class="mr-lbl">بعد الرد: رأي الموظف</p><div class="mr-counts">' + Object.keys(FU).map(function (k) {
      return '<button type="button" class="mr-fc mr-fc-' + k + (S.ff === k ? ' on' : '') + '" data-mr-ff="' + k + '" aria-pressed="' + (S.ff === k) + '"><strong>' + num(S.fc[k]) + '</strong><span>' + FU[k] + '</span></button>';
    }).join('') + '</div>';
    if (S.ff) items = items.filter(function (r) { return fkey(S.fu[r.id]) === S.ff; });
    var q = items.length > 9 ? '<input type="search" class="mr-q" data-mr-q placeholder="دوّر بالرقم أو الاسم أو الشاشة أو الكلام…" aria-label="بحث في طلبات التعديل" value="' + esc(S.q) + '">' : '';
    if (!items.length) return f + '<p class="mr-empty">مفيش طلبات هنا.</p>';
    return f + q + '<p class="mr-empty" data-mr-none hidden>مفيش طلب بالكلام ده.</p><ul class="mr-list">' + items.map(function (r) {
      var hay = ['#' + r.number, r.number, r.created_by_name, r.created_by_title, r.screen_label, r.screen, r.branch_name, r.body].join(' ');
      return '<li class="mr-item" data-mr-item data-hay="' + esc(norm(hay)) + '"><div class="mr-row"><b>#' + esc(r.number) + '</b>' + badge(r.status) + brTag(r.branch_name, A.many) +
        '<span class="mr-when">' + esc(when(r.created_at)) + '</span>' + (fkey(S.fu[r.id]) ? '<span class="mr-tag mr-tag-' + fkey(S.fu[r.id]) + '">' + FU[fkey(S.fu[r.id])] + '</span>' : '') + '</div>' +
        '<div class="mr-who">طلب من: <b>' + esc(r.created_by_name || '—') + '</b>' + (r.created_by_title ? ' <span>— ' + esc(r.created_by_title) + '</span>' : '') + '</div>' +
        '<div class="mr-meta">' + esc(r.screen_label || r.screen || '—') + (r.branch_name && !A.many ? ' · ' + esc(r.branch_name) : '') + '</div>' +
        '<p class="mr-text">' + esc(r.body) + '</p>' + sentFiles(r.id) + thread(S.fu[r.id], false) +
        (r.image_path ? '<button type="button" class="mr-link" data-mr-act="img" data-id="' + esc(r.id) + '">شوف السكرين شوت</button>' : '') +
        '<div class="mr-edit"><select data-mr-status="' + esc(r.id) + '" aria-label="حالة الطلب">' + Object.keys(ST).map(function (k) { return '<option value="' + k + '"' + (k === r.status ? ' selected' : '') + '>' + ST[k] + '</option>'; }).join('') + '</select>' +
        '<input type="text" maxlength="500" data-mr-note="' + esc(r.id) + '" placeholder="ملاحظة للموظف (إجباري مع الرفض)" aria-label="ملاحظة" value="' + esc(r.status_note) + '">' +
        '<button type="button" class="btn sm btn-primary" data-mr-act="save" data-id="' + esc(r.id) + '">احفظ الحالة</button></div>' +
        '<div class="mr-mail mr-mail-' + esc(r.mail_status) + '">' + esc(MAIL[r.mail_status] || r.mail_status) + (r.mail_status === 'failed' && r.mail_error ? ' (' + esc(r.mail_error) + ')' : '') +
        (r.mail_status !== 'sent' && r.mail_status !== 'sending' ? ' <button type="button" class="btn sm ghost" data-mr-act="resend" data-id="' + esc(r.id) + '">أعد الإرسال</button>' : '') + '</div>' + talkBox(r.id) + '</li>';
    }).join('') + '</ul>';
  }
  var FU = { solved: 'اتحلت', still: 'لسه فيها مشكلة', unconfirmed: 'من غير تأكيد' };
  function fkey(f) { var s = f && f.state; return s === 'ask' || s === 'wait' ? 'unconfirmed' : s === 'solved' || s === 'still' ? s : ''; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, '').replace(/[٠-٩]/g, function (x) { return String('٠١٢٣٤٥٦٧٨٩'.indexOf(x)); }); }
  function applyFilter() {
    var P = S.pop && S.pop.querySelector('[data-mr-panel]'); if (!P) return;
    var items = P.querySelectorAll('[data-mr-item]'), q = norm(S.q.trim()), shown = 0;
    if (!P.querySelector('[data-mr-q]')) q = '';
    items.forEach(function (li) { var ok = !q || li.getAttribute('data-hay').indexOf(q) !== -1; li.hidden = !ok; if (ok) shown++; });
    var none = P.querySelector('[data-mr-none]'); if (none) none.hidden = !(items.length && !shown);
  }
  function find(id) { return (S.all && S.all.items || []).filter(function (r) { return r.id === id; })[0]; }
  function save(id) {
    var P = panel(), st = P.querySelector('[data-mr-status="' + id + '"]'), nt = P.querySelector('[data-mr-note="' + id + '"]');
    if (!st || S.busy) return Promise.resolve();
    S.busy = true;
    return rpc('modification_request_set_status', { p_id: id, p_status: st.value, p_note: nt ? nt.value : '' })
      .then(function (r) { S.busy = false; S.note = 'اتحفظت حالة الطلب #' + r.number + ': ' + (ST[r.status] || r.status); return reloadAll(); },
        function (e) { S.busy = false; S.err = e.message; paint(); });
  }
  function resend(id) {
    if (S.busy) return Promise.resolve();
    S.busy = true;
    return rpc('modification_request_requeue', { p_id: id }).then(function (r) {
      return notify(id).then(function (x) { S.busy = false; S.note = x && x.status === 'sent' ? 'الإيميل بتاع الطلب #' + r.number + ' اتبعت ✓' : 'الإيميل بتاع الطلب #' + r.number + ' ما اتبعتش لسه — الطلب محفوظ.'; return reloadAll(); });
    }, function (e) { S.busy = false; S.err = e.message; paint(); });
  }
  function reloadAll() {
    var my = turn; return rpc('modification_request_list', { p_status: S.filter || null }).then(function (r) { if (my === turn) S.all = r; return followups().then(files).then(talks).then(paint); }, function (e) { S.err = e.message; paint(); });
  }
  function image(id) {
    var r = find(id), c = client();
    if (!r || !r.image_path || !c || !c.storage) return Promise.resolve();
    var win = null; try { win = w.open('', '_blank'); } catch (e) {}
    return c.storage.from(BUCKET).createSignedUrl(r.image_path, 300).then(function (x) {
      if (x.error || !x.data) throw new Error('مقدرتش أفتح الصورة');
      if (win) win.location.href = x.data.signedUrl; else w.open(x.data.signedUrl, '_blank');
    }).catch(function (e) { if (win) try { win.close(); } catch (_) {} S.err = e.message; paint(); });
  }

  /* ---------- events ---------- */
  function onClick(e) {
    var t = e.target.closest('button'); if (!t) return;
    if (t.hasAttribute('data-mr-close')) return close();
    if (t.hasAttribute('data-mr-back')) return back();
    if (t.hasAttribute('data-br-else')) return elseGo(t);
    var v = t.getAttribute('data-mr-go'); if (v) return go(v);
    if (t.hasAttribute('data-mr-filter')) { S.filter = t.getAttribute('data-mr-filter'); S.q = ''; return reloadAll(); }
    if (t.hasAttribute('data-mr-ff')) { var k = t.getAttribute('data-mr-ff'); S.ff = S.ff === k ? '' : k; S.filter = ''; S.q = ''; return reloadAll(); }
    if (t.hasAttribute('data-rf-open')) return w.SSMPDFiles.open(t);
    if (t.hasAttribute('data-rf-retry')) return t.getAttribute('data-rf-retry') === 'still' ? answer(S.ask, 'still') : submit();
    if (t.hasAttribute('data-rf-x')) { var L = t.getAttribute('data-rf-key') === 'still' ? S.askFiles : S.files; L.items.splice(+t.getAttribute('data-rf-x'), 1); L.err = ''; return paint(); }
    var act = t.getAttribute('data-mr-act'), id = t.getAttribute('data-id');
    if (act === 'solved') return answer(id, 'solved');
    if (act === 'still') { if (S.ask !== id && S.askFiles) S.askFiles = w.SSMPDFiles.list(); S.ask = id; S.err = ''; paint(); var x = panel().querySelector('[data-mr-still]'); if (x) x.focus(); return; }
    if (act === 'cancel-still') { S.ask = null; S.askText = ''; if (S.askFiles) S.askFiles = w.SSMPDFiles.list(); S.err = ''; return paint(); }
    if (act === 'send-still') return answer(id, 'still');
    if (act === 'submit') return submit();
    if (act === 'clear-img') { S.file = null; return paint(); }
    if (act === 'new') { S.last = null; S.hist = []; S.view = 'form'; S.ctx = context(); return paint(); }
    if (act === 'save') return save(id);
    if (act === 'resend') return resend(id);
    if (act === 'img') return image(id);
    if (act === 'talks') { S.talkErr = false; paint(); return Promise.resolve(talks()).then(paint); }
  }
  function onInput(e) {
    var t = e.target;
    if (t.hasAttribute('data-mr-body')) { S.text = t.value.slice(0, most()); var c = panel().querySelector('[data-mr-count]'); if (c) c.textContent = letters(); }
    if (t.hasAttribute('data-mr-still')) S.askText = t.value.slice(0, 20000);
    if (t.hasAttribute('data-mr-q')) { S.q = t.value; applyFilter(); }
  }
  function onChange(e) { var t = e.target; if (t.hasAttribute('data-mr-file')) pickFile(t.files && t.files[0]); if (t.hasAttribute('data-rf-file')) w.SSMPDFiles.pick(t.getAttribute('data-rf-file') === 'still' ? S.askFiles : S.files, t.files, w.SSMPDFiles.COUNT, paint); }

  /* ---------- the top-bar button (re-added whenever the shell is redrawn) ---------- */
  var ICON = '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16z"></path><path d="M13.5 6.5l4 4"></path></svg>';
  function place() {
    var tools = d.querySelector('.topbar .topbar-tools'); if (!admin()) askWire();
    if (!tools || !admin()) return;
    askPeek(); pushWire(); askArrived();
    if (tools.querySelector('#modreq-btn')) return peek();
    var b = d.createElement('button'); b.type = 'button'; b.id = 'modreq-btn'; b.className = 'btn ghost sm header-icon';
    b.title = 'طلب تعديل'; b.setAttribute('aria-label', 'طلب تعديل'); b.innerHTML = ICON;
    b.addEventListener('click', function () { open(S.due ? 'mine' : 'form'); });
    tools.insertBefore(b, tools.firstChild);
    peek();
  }
  /* ---------- «كلود بيسألك» (ask-staff.js, owner 2026-12-24): one small read; its files load only when there is something to show.
     The hidden button is the one the menu row clicks (header-layout.js). ---------- */
  var askAt = 0, askFor = '', askTimer = 0;
  function askLoad() { return w.SSMPDAsk ? Promise.resolve(w.SSMPDAsk) : Promise.all([w.SSMPDLazy.css('assets/css/ask-staff.css?v=h-9c382da8d191'), w.SSMPDLazy.script('assets/js/ask-staff.js?v=h-17f4abc5acdb')]).then(function () { return w.SSMPDAsk; }); }
  function askOpen(view, id) { return askLoad().then(function (A) { if (askData) A.show(askData); return A.open(view, id); }, function (e) { toast(e.message); }); }
  function askButton(data) {
    var tools = d.querySelector('.topbar .topbar-tools'), b = d.getElementById('askq-btn'), n = data.open.length;
    if (!tools || !(n || (data.elsewhere || []).length || data.answered.length || data.is_owner || (data.shared || []).length)) { if (b) b.remove(); return; }
    if (!b) { b = d.createElement('button'); b.type = 'button'; b.id = 'askq-btn'; b.style.display = 'none'; tools.appendChild(b); }
    b.title = 'أسئلة الدعم الفني'; b.setAttribute('data-note', n ? num(n) + ' مستني ردك' : '');
    b.onclick = function () { askOpen(data.is_owner && !n ? 'all' : 'mine'); };
  }
  var askData = null, askMsg = null, askMax = null, askN = null, askBusy = false, askAgain = false, askCh = null, askChFor = '', askLive = false;
  function askSet(r) { askData = r; askButton(r); if (r.pulse != null) askN = Number(r.pulse); r.open.forEach(function (q) { askMax = Math.max(askMax || 0, Number(q.number) || 0); }); if (askMax === null) askMax = 0; if (w.SSMPDPush) w.SSMPDPush.waiting(r.open.length); }
  /* the latest message of somebody else (Claude, the owner) under my questions */
  function askLastMsg(r) { var n = 0; r.open.concat(r.answered, r.shared || []).forEach(function (q) { (q.talk || []).forEach(function (m) { if (m.by !== 'me') n = Math.max(n, Number(m.id)); }); }); return n; }
  function askPeek(force) {
    var a = admin(); if (!a || !client() || !w.SSMPDLazy) return;
    askWire();
    if (!force && askFor === a.id && Date.now() - askAt < 300000) { if (askData) { askButton(askData); if (w.SSMPDAsk) w.SSMPDAsk.show(askData); } return; }
    if (askFor !== a.id) { askData = null; askMax = null; askN = null; askMsg = null; }
    if (askBusy === a.id) { askAgain = true; return; }
    askFor = a.id; askAt = Date.now(); askBusy = a.id; var my = turn;
    rpc('claude_questions').then(function (r) {
      if (!r || !r.open || !r.answered || askFor !== a.id || my !== turn) return;
      var before = askMax, fresh = before !== null && r.open.some(function (q) { return Number(q.number) > before; });
      var msg = askLastMsg(r), told = askMsg !== null && msg > askMsg; askMsg = msg;
      askSet(r); if (w.SSMPDDecisions) w.SSMPDDecisions.changed(); if (before !== null) talkHeard();
      if (!askTimer) askTimer = w.setInterval(askTick, 60000);
      if (fresh) toast('سؤال جديد من الدعم الفني'); else if (told) toast('فيه كلام جديد تحت سؤالك في «أسئلة الدعم الفني»');   /* never the words themselves */
      if (r.open.length || (r.elsewhere || []).length || w.SSMPDAsk) return askLoad().then(function (A) { A.show(r, true, fresh); });
    }).catch(function () { if ((askData || turn) && askFor === a.id) { askAt = 0; askN = -1; } /* it worked before: the next minute tries again */ }).then(function () { if (askBusy === a.id) askBusy = false; if (askAgain) { askAgain = false; askPeek(true); } });
  }
  /* near-instant (owner 2026-12-24, mig 20261224310000): a row with only my id and a counter arrives by realtime → read my list again. When realtime is
     down: the counter alone (one number) each minute while the page is seen, and at once on returning to it. */
  function askHear(n) { if (d.hidden || (n != null && askN !== null && Number(n) === askN)) return; askPeek(true); }
  function askPulse() { var a = admin(); if (!a || askFor !== a.id || askN === null) return; rpc('claude_questions_pulse').then(function (n) { if (askFor === a.id && n != null) askHear(n); }, function () {}); }
  function askTick() { askWire(); if (d.hidden || !admin()) return; if (Date.now() - askAt >= 300000) askPeek(true); else if (!askLive) askPulse(); }
  function askWire() {
    var a = admin(), id = a && a.id || '', c = client(); if (id === askChFor || (id && (!c || typeof c.channel !== 'function'))) return;
    if (askCh) { try { if (w.SSMPDDb.unsubscribe) w.SSMPDDb.unsubscribe(askCh); else askCh.unsubscribe(); } catch (e) {} }
    askCh = null; askLive = false; askChFor = id; if (!id) return;
    try {
      askCh = c.channel('claude-ask-' + id).on('postgres_changes', { event: '*', schema: 'public', table: 'claude_ask_signals', filter: 'recipient_admin_id=eq.' + id }, function (p) { askHear(p && p['new'] && p['new'].n); })
        .subscribe(function (st) { if (askChFor !== id) return; askLive = st === 'SUBSCRIBED'; if (askLive) askPulse(); });   /* what came while it was off */
    } catch (e) { askLive = false; }
  }
  /* ---------- «إشعار على الموبايل» (ask-push.js, 20261227120000): loaded only for an account the server allows. A server without it → nothing. ---------- */
  var pushFor = '';
  function pushMark() { try { return w.localStorage.getItem('ssmpd.push') || ''; } catch (e) { return ''; } }
  function pushLoad() { return w.SSMPDPush ? Promise.resolve(w.SSMPDPush) : Promise.all([w.SSMPDLazy.css('assets/css/ask-push.css?v=h-7575efe87766'), w.SSMPDLazy.script('assets/js/ask-push.js?v=h-23a494dda3e7')]).then(function () { return w.SSMPDPush; }); }
  function pushWire() {
    var a = admin(); if (!a || pushFor === a.id || !client() || !w.SSMPDLazy) return; pushFor = a.id;
    Promise.resolve().then(function () { return rpc('claude_push_state'); }).then(function (s) { if (pushFor !== a.id || !s || !(s.allowed || pushMark())) return; return pushLoad().then(function (P) { return P.start(a.id, s); }).then(function () { if (askData) w.SSMPDPush.waiting(askData.open.length); }); }).catch(function () {});
  }
  /* auth.js, before the session ends: this phone stops. Never holds the sign-out for more than 3 seconds. */
  function signingOut() { return admin() && pushMark() && w.SSMPDLazy ? Promise.race([pushLoad().then(function (P) { return P.signOut(); }), new Promise(function (ok) { setTimeout(ok, 3000); })]).catch(function () {}) : Promise.resolve(); }
  /* a press on the notification: ?ask=<question> | list | decisions — kept through the sign-in screen, opened once */
  (function () { var m = /[?&]ask=([0-9a-f]{8}-[0-9a-f-]{27}|list|decisions)(?=&|$)/.exec(w.location.search); if (!m) return; try { w.sessionStorage.setItem('ssmpd.ask.go', m[1]); var u = new URL(w.location.href); u.searchParams.delete('ask'); w.history.replaceState(w.history.state, '', u.pathname + u.search + u.hash); } catch (e) { /* stays in the address */ } })();
  function askArrived() { var v = ''; try { v = w.sessionStorage.getItem('ssmpd.ask.go') || ''; if (v) w.sessionStorage.removeItem('ssmpd.ask.go'); } catch (e) {} if (v) askGo(v); }
  function askGo(v) { var b = v === 'decisions' && d.querySelector('[data-tab="questions_decisions"]'); if (b) return b.click(); return askOpen('mine', /^[0-9a-f-]{36}$/.test(v) ? v : ''); }
  function mount() {
    place();
    var root = d.getElementById('app-root');
    if (root && w.MutationObserver && !root.__mrObs) { var o = new w.MutationObserver(place); o.__noThrottle = true; o.observe(root, { childList: true }); root.__mrObs = o; }
  }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', mount); else mount();

  /* another branch was picked: the server is asked again. What was being written stays: in S here, per question in ask-staff.js. A new number is not «a new question». */
  w.addEventListener('ssmpd:branch-change', function (e) {
    if (e && e.detail && e.detail.scope || !admin()) return;
    turn++; seen = 0; askData = null; askMax = null; askMsg = null; S.all = null; S.me = S.me && Object.assign({}, S.me, { items: null }); S.away = []; S.fu = {}; S.fc = null; S.talk = null;
    peek(); askPeek(true); if (w.SSMPDAsk) w.SSMPDAsk.moved();
    if (S.pop && !S.pop.hidden && !S.busy) { var was = S.ctx || {}, now = context(); S.ctx = { screen: was.screen, label: was.label, name: now.name, branch: now.branch, at: was.at || now.at }; S.err = ''; S.note = ''; load(); }
  });
  d.addEventListener('visibilitychange', function () { if (!d.hidden) { peek(); askPeek(); askPulse(); } });
  w.SSMPDModRequest = { open: open, close: close, mount: mount, place: place, ask: askOpen, askGo: askGo, askSet: askSet, branchTag: brTag, elseHtml: elseHtml, elseGo: elseGo, signingOut: signingOut, openAt: openAt, hold: hold, typing: typing, WORDS: WORDS, heard: function () { askPeek(true); }, _state: S };
})(window);
