/* «الأسئلة والقرارات» (the owner's sample, 2026-12-26; help 'questions-decisions'): every question Claude asked, and the owner's word on each answer. Loaded with its tab.
   - The tab is shown to ONE account (admin.questions_decider, asked at sign-in); the server refuses anyone else in every call (migration 20261226120000).
   - Top: what waits (his answer · his approval · the team · being done), then what our side has not looked at yet, then the archive by day, each day read when it is opened.
     Search and filters run on the server.
   - Approve / refuse / ask again send the answer and the fingerprint of what THIS window shows: if either changed meanwhile the server refuses and the new text is shown.
   - A comment decides nothing. Approving means prepare and try; a release is not reachable from here. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDecisions) return;
  var S = null, root = null, dlg = null, from = null, timer = 0, dockT = 0;
  function fresh() { return { board: null, err: '', step: '', q: '', who: '', st: '', res: null, days: [], more: false, open: {}, cur: null, mode: '', busy: false, derr: '', text: '', pick: '', com: '', key: '', sig: '', seq: 0, dseq: 0 }; }
  var STEP = { me: ['مستنيين ردك', 'ردك'], ok: ['مستنيين اعتمادك', 'اعتمادك'], team: ['عند الفريق', 'عند الفريق'], run: ['الدعم الفني بينفّذهم', 'بتتنفّذ'] }, ORDER = ['me', 'ok', 'team', 'run'];
  var STATE = { wait: 'لسه ماخلصش', done: 'اتنفّذ', no: 'مرفوض', info: 'للعلم' };
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + p + '</svg>'; }
  var I = { back: svg('<path d="M5 12h14M13 6l6 6-6 6"/>'), x: svg('<path d="M6 6l12 12M18 6L6 18"/>'), find: svg('<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>'), filter: svg('<path d="M4 7h16M7 12h10M10 17h4"/>'), clock: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'),
    ok: svg('<path d="M5 12.5l4.5 4.5L19 7.5"/>'), bad: svg('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>'), file: svg('<path d="M7 3h7l4 4v14H7zM14 3v4h4"/>') };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(n, a) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    return c && c.rpc ? Promise.resolve(c.rpc(n, a || {})).then(function (r) { if (r.error) { var e = new Error(r.error.message || ''); e.hint = r.error.hint; e.known = /[\u0600-\u06ff]/.test(e.message); throw e; } return r.data; }) : Promise.reject(new Error(''));
  }
  function say(e) { if (!e.known && w.console) w.console.warn('questions-decisions:', e.message); return e.known ? e.message : 'النت اتقطع أو السيرفر مش بيرد. اللي كتبته لسه موجود.'; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function keyFor(sig) { if (S.sig !== sig) { S.sig = sig; S.key = uuid(); } return S.key; }   /* the same text sent again keeps its key */

  /* ---------- words ---------- */
  function count(n, one, two, few, many) { return n === 1 ? one : n === 2 ? two : n + ' ' + (n <= 10 ? few : many || few); }
  function dayKey(v) { return new Date(v).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function dayName(k) {   /* k = 2026-12-26 */
    if (k === dayKey(Date.now())) return 'النهارده'; if (k === dayKey(Date.now() - 864e5)) return 'امبارح';
    var t = new Date(k + 'T12:00:00Z'), o = { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }; if (k.slice(0, 4) !== dayKey(Date.now()).slice(0, 4)) o.year = 'numeric';
    return t.toLocaleDateString('ar-EG-u-nu-latn', o);
  }
  function at(v) { return v ? dayName(dayKey(v)) + ' ' + new Date(v).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }) : ''; }
  function ago(v) {
    var m = Math.max(0, Math.floor((Date.now() - Date.parse(v)) / 6e4)), h = Math.floor(m / 60), a = Math.floor(h / 24);
    return m < 1 ? 'دلوقتي' : 'من ' + (h < 1 ? count(m, 'دقيقة', 'دقيقتين', 'دقايق', 'دقيقة') : a < 1 ? count(h, 'ساعة', 'ساعتين', 'ساعات', 'ساعة') : count(a, 'يوم', 'يومين', 'أيام', 'يوم'));
  }
  function word(i) {
    var s = i.state, a = s === 'me' ? ['wait', 'مستني ردك'] : s === 'ok' ? ['wait', i.why_changed ? 'الرد اتغيّر' : 'مستني اعتمادك'] : s === 'team' ? ['', 'مستني ' + i.who.name] : s === 'review' ? ['', 'لسه بيتراجع'] : s === 'run' ? ['', 'بيتنفّذ'] : s === 'done' ? ['ok', 'اتنفّذ'] : s === 'no' ? ['no', 'مرفوض'] :
      s === 'closed' ? ['', 'اتقفل من غير رد'] : s === 'ref' ? ['', 'قرار قديم'] : ['', i.fresh ? 'جديد للعلم' : 'للعلم'];
    return '<span class="calm-word ' + a[0] + '">' + esc(a[1]) + '</span>';
  }
  /* the searched words are underlined; the text is compared as the server does (أإآ / ة / ى / diacritics / tatweel) */
  function norm1(c) { return /[\u0610-\u061a\u0640\u064b-\u065f\u0670\u200b-\u200f\u202a-\u202e\u2066-\u2069]/.test(c) ? '' : c.replace(/[أإآٱ]/, 'ا').replace('ة', 'ه').replace('ى', 'ي').replace(/[٠-٩]/, function (x) { return String(x.charCodeAt(0) - 1632); }).toLowerCase(); }
  function hit(t) {
    t = String(t == null ? '' : t); var ws = S.q.split('').map(norm1).join('').split(/\s+/).filter(Boolean); if (!ws.length) return esc(t);
    var flat = '', pos = [], on = []; t.split('').forEach(function (c, i) { var x = norm1(c); for (var k = 0; k < x.length; k++) { flat += x[k]; pos.push(i); } });
    ws.forEach(function (x) { var p = flat.indexOf(x); if (p >= 0) for (var k = pos[p]; k <= pos[p + x.length - 1]; k++) on[k] = true; });
    var h = '', open = false; t.split('').forEach(function (c, i) { if (!!on[i] !== open) { h += open ? '</mark>' : '<mark>'; open = !open; } h += esc(c); }); return h + (open ? '</mark>' : '');
  }

  /* ---------- lists ---------- */
  function goOk(i) { return '<button type="button" class="calm-go qd-ok" data-o="' + esc(i.id) + '">راجع واعتمد</button>'; }
  function heard(i) {   /* the second line: the answer; without one, the last message */
    var l = i.last; if (l && (l.after || !i.answer)) return (l.by === 'claude' ? 'الدعم الفني رد' : l.kind === 'ask' ? 'سأل الدعم الفني' : l.kind === 'again' ? 'سألته تاني' : 'آخر تعليق') + ': «' + esc(l.text) + '»';
    return i.answer ? '«' + esc(i.answer) + '»' : esc(i.why);
  }
  function row(i) {
    var me = i.who.me, s = i.state, note = i.why_changed && (s === 'ok' || s === 'review') ? (i.why_changed === 'asked_again' ? '' : i.why_changed === 'action' ? 'اللي هيتعمل اتغيّر' : 'الرد اتغيّر') : s === 'team' && i.answer && i.open && !(i.last && i.last.after) ? 'لسه بيكتب' : s === 'run' ? (i.started_at ? 'بدأ' : 'لسه ما بدأش') : '';
    return '<div class="calm-row qd-row"><div class="qd-meta"><span>' + (me ? 'سؤال ليك' : (i.answer && s !== 'team' ? 'رد ' : 'سؤال لـ') + esc(i.who.name)) + ' · ' + esc(s === 'run' && i.decided_at ? 'اعتمدته ' + ago(i.decided_at) : ago(i.turn_at)) + (i.branch ? ' · ' + esc(i.branch) : '') + (i.messages ? ' · ' + count(i.messages, 'رسالة', 'رسالتين', 'رسايل', 'رسالة') : '') + '</span>' + (note ? '<span class="calm-word wait">' + note + '</span>' : '') + '</div>' +
      '<h4>' + esc(i.body) + '</h4><p class="qd-two">' + heard(i) + '</p><div class="calm-acts">' + (s === 'ok' ? goOk(i) : '<button type="button" class="calm-go" data-o="' + esc(i.id) + '">' + (s === 'me' ? 'رد دلوقتي' : 'التفاصيل') + '</button>') + '</div></div>';
  }
  function line(i, found) {
    var h = found && i.hit, second = h && h['in'] !== 'answer' ? { action: 'الدعم الفني هيعمل: ', note: 'سبب الرفض: ', result: 'النتيجة: ', message: 'من المحادثة: ' }[h['in']] + '' : '', t = h ? h.text : i.answer;
    return '<button type="button" class="qd-ln" data-o="' + esc(i.id) + '"><span class="qd-meta"><span>' + (i.who.me ? 'سؤال ليك' : esc(i.who.name)) + (i.branch ? ' · ' + esc(i.branch) : '') + (found ? ' · ' + esc(dayName(dayKey(i.when))) : '') + '</span>' + word(i) + '</span><b>' + (found ? hit(i.body) : esc(i.body)) + '</b>' + (t ? '<span class="qd-two">' + second + (found ? hit(t) : esc(t)) + '</span>' : '') + '</button>';
  }
  function empty(icon, b, p) { return '<div class="calm-empty"><span class="calm-cir">' + icon + '</span><b>' + b + '</b>' + p + '</div>'; }
  function trouble(m, act) { return '<section class="calm-note no" role="alert"><span class="calm-cir">' + I.bad + '</span><h3>ما قدرناش نفتح <em>الأسئلة</em></h3><p>' + esc(m) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-a="' + act + '">جرّب تاني</button></div></section>'; }
  function results() {
    var r = S.res, t = [S.who && nameOf(S.who), S.st && STATE[S.st]].filter(Boolean).join(' · ');
    if (r && r.err) return trouble(r.err, 'again');
    return '<section class="calm-card" aria-live="polite"><div class="calm-lh"><h3>' + (!r ? 'بيدوّر…' : r.items.length ? 'لقينا ' + r.items.length + (r.more ? ' وأكتر' : '') : 'مفيش نتايج') + (t ? ' <span class="calm-u">' + esc(t) + '</span>' : '') + '</h3><button type="button" class="calm-btn quiet" data-a="clear">امسح</button></div>' +
      (r ? r.items.length ? r.items.map(function (i) { return line(i, true); }).join('') + (r.more ? '<button type="button" class="qd-more" data-a="more">اعرض كمان</button>' : '') : empty(I.find, 'مفيش سؤال بالكلام ده', 'جرّب كلمة تانية من السؤال أو من الرد.') : '') + '</section>';
  }
  function nameOf(id) { var p = (S.board && S.board.people || []).filter(function (x) { return x.id === id; })[0]; return p ? p.me ? 'إنت' : p.name : ''; }
  function days() {
    if (!S.days.length) return '';
    return '<section class="calm-card" data-arch><div class="calm-lh"><h3>الأرشيف باليوم</h3></div>' + S.days.map(function (x) {
      var o = S.open[x.day];
      return '<details class="qd-day" data-day="' + x.day + '"' + (o ? ' open' : '') + '><summary>' + dayName(x.day) + ' <span class="calm-u">' + x.n + '</span></summary>' + (!o ? '' : o.err ? '<p class="qd-hint">' + esc(o.err) + ' <button type="button" class="qd-link" data-a="day" data-k="' + x.day + '">جرّب تاني</button></p>' : (o.items || []).map(function (i) { return line(i); }).join('') +
        (o.wait ? '<p class="qd-hint">بيحمّل…</p>' : o.more ? '<button type="button" class="qd-more" data-a="day" data-k="' + x.day + '">كمّل اليوم ده</button>' : '')) + '</details>';
    }).join('') + (S.more ? '<button type="button" class="qd-more" data-a="days">أيام أقدم</button>' : '') + '</section>';
  }
  function searching() { return !!(S.q.trim() || S.who || S.st); }
  function body() {
    if (searching()) return results();
    var b = S.board; if (!b) return S.err ? trouble(S.err, 'load') : '<section class="calm-card"><p class="qd-hint">بيحمّل…</p></section>';
    function L(k) { return b.lists[k] || []; } function N(k) { return b.counts[k] || 0; }
    var mine = N('me') + N('ok'), step = S.step || ORDER.filter(N)[0] || 'ok', top = L('me')[0] || L('ok')[0], rev = L('review');
    return (S.err ? trouble(S.err, 'load') : '') +
      '<section class="calm-card calm-hero"><small>مستنيك إنت</small><b>' + mine + ' <span class="calm-u">' + (mine > 2 && mine < 11 ? 'أسئلة' : 'سؤال') + '</span></b><p>' + (b.fresh ? '<button type="button" data-a="info">وفيه ' + count(b.fresh, 'رد جديد', 'ردّين جداد', 'ردود جديدة', 'رد جديد') + ' للعلم ←</button>' : 'ومفيش ردود جديدة للعلم.') + '</p>' +
      '<div class="calm-steps">' + ORDER.map(function (k) { return '<button type="button" data-s="' + k + '" aria-pressed="' + (step === k) + '"' + (N(k) ? '' : ' class="zero"') + '><b>' + N(k) + '</b>' + STEP[k][1] + '</button>'; }).join('') + '</div></section>' +
      (S.err ? '' : top ? '<section class="calm-note wait qd-top"><span class="calm-cir">' + I.clock + '</span><h3>' + (top.state === 'me' ? 'سؤال مستني ردك' : 'رد مستني اعتمادك') + ' <em>' + esc(ago(top.turn_at)) + '</em></h3><p class="qd-two">' + esc(top.body) + '</p><div class="calm-acts">' + (top.state === 'me' ? '<button type="button" class="calm-go" data-o="' + esc(top.id) + '">رد دلوقتي</button>' : goOk(top)) + '</div></section>'
        : '<section class="calm-note ok qd-top"><span class="calm-cir">' + I.ok + '</span><h3>مفيش حاجة <em>مستنياك</em></h3><p>أول ما ييجي جديد هتلاقيه هنا.</p></section>') +
      '<section class="calm-card" data-list><div class="calm-lh"><h3>' + STEP[step][0] + ' <span class="calm-u">' + N(step) + '</span></h3></div>' + (L(step).length ? L(step).map(row).join('') + (N(step) > L(step).length ? '<p class="qd-hint">دول أقدم ' + L(step).length + '. الباقي هيظهر لما يخلصوا، أو دوّر عليه فوق.</p>' : '') : empty(I.ok, 'مفيش حاجة هنا', 'أول ما يبقى فيه جديد هيظهر.')) + '</section>' +
      (rev.length ? '<section class="calm-card" data-review><div class="calm-lh"><h3>ردود لسه بتتراجع <span class="calm-u">' + N('review') + '</span></h3></div><p class="qd-hint">الرد وصل، والدعم الفني لسه ما كتبش هيعمل بيه إيه.</p>' + rev.map(row).join('') + '</section>' : '') + days();
  }
  function paint() { var b = root && root.querySelector('[data-body]'); if (b) b.innerHTML = body(); }

  /* ---------- reading ---------- */
  function load() {
    var n = ++S.seq, me = S;
    return rpc('claude_decisions_board').then(function (r) {
      if (S !== me || n !== S.seq) return; var old = S.days, a = r.archive || { days: [], more: false }; S.board = r; S.err = '';
      /* days that were opened further back stay */
      var last = a.days.length ? a.days[a.days.length - 1].day : ''; S.days = a.days.concat(a.more ? old.filter(function (x) { return x.day < last; }) : []); if (S.days.length === a.days.length) S.more = !!a.more;
      if (!Object.keys(S.open).length && S.days[0]) day(S.days[0].day); else Object.keys(S.open).forEach(function (k) { if (S.open[k]) day(k, true); });
      paint();
    }, function (e) { if (S === me && n === S.seq) { S.err = say(e); paint(); } });
  }
  function day(k, again) {
    var o = S.open[k], skip = o && o.items && !again ? o.items.length : 0, me = S; o = S.open[k] = { items: o && o.items || [], more: false, wait: true };
    return rpc('claude_decisions_day', { p_day: k, p_skip: skip }).then(function (r) { if (S !== me || S.open[k] !== o) return; o.items = (skip ? o.items : []).concat(r.items); o.more = r.more; o.wait = false; }, function (e) { o.wait = false; o.err = say(e); }).then(function () { if (S === me && !searching()) paint(); });
  }
  function older() { var l = S.days[S.days.length - 1], me = S; return l && rpc('claude_decisions_days', { p_before: l.day }).then(function (r) { if (S !== me) return; S.days = S.days.concat(r.days); S.more = r.more; paint(); }, function (e) { S.err = say(e); paint(); }); }
  function search(more) {
    clearTimeout(timer); if (!searching()) { S.res = null; paint(); return; }
    var n = ++S.dseq, me = S, had = more && S.res ? S.res.items : [];
    return rpc('claude_decisions_search', { p_q: S.q.trim(), p_who: S.who || null, p_state: S.st, p_skip: had.length }).then(function (r) { if (S === me && n === S.dseq) { S.res = { items: had.concat(r.items), more: r.more }; paint(); } }, function (e) { if (S === me && n === S.dseq) { S.res = { items: [], err: say(e) }; paint(); } });
  }

  /* ---------- the window ---------- */
  function shell(title, b, f) {
    var y = dlg.scrollTop, same = dlg.open;
    dlg.innerHTML = '<div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-x aria-label="رجوع">' + I.back + '</button><h3 id="qd-t">' + title + '</h3><button type="button" class="calm-icon-btn" data-x aria-label="قفل">' + I.x + '</button></div><div class="calm-dlg-b">' + b + '</div>' + (f ? '<div class="calm-dlg-f">' + f + '</div>' : '');
    if (!dlg.open) { from = d.activeElement; dlg.showModal(); } dlg.scrollTop = same ? y : 0;
  }
  function files(l) { return (l || []).map(function (f) { return '<button type="button" class="qd-att" data-rf-open="' + esc(f.path) + '" data-rf-name="' + esc(f.name) + '">' + I.file + '<span><bdi>' + esc(f.name) + '</bdi><span class="rf-st" role="alert"></span></span></button>'; }).join(''); }
  function photo(p, t) { return '<button type="button" class="qd-link" data-p="' + esc(p) + '">' + t + '</button>'; }
  /* only the answers: this is what an approval is about */
  function answers(q) {
    var own = q.who.me, before = q.old && (q.state === 'ok' || q.state === 'review') ? (q.old.answers || []).map(function (a) { return a.id; }) : null;
    return '<div data-answers>' + q.answers.map(function (a) {
      var was = a.old, isNew = before && !was && before.indexOf(a.id) < 0;
      return '<div class="qd-say"><small><b>' + (own ? 'ردك' : 'رد ' + esc(q.who.name)) + '</b> · ' + esc(at(a.at)) + (a.via === 'chat' ? ' · في الشات' : '') + (was ? ' · الرد القديم' : isNew ? ' · <span class="calm-word wait">الرد الجديد</span>' : a.late ? ' · بعد ما التنفيذ بدأ' : '') + '</small><p' + (was ? ' class="qd-was"' : '') + '>' + esc(a.text || (a.photo_path ? 'صورة' : '')) + '</p>' + (a.photo_path ? photo(a.photo_path, 'شوف الصورة') : '') + files(a.files) + '</div>';
    }).join('') + (q.answers.length ? '' : '<p class="qd-lab">لسه مفيش رد.</p>') + '</div>';
  }
  function plan(q, t) {
    if (!q.action) return ''; var old = q.old && q.state === 'ok' && q.old.action && q.old.action !== q.action ? q.old.action : '';
    if (q.state === 'review') return '<div class="qd-do"><b>الدعم الفني كان كاتب، قبل الرد الجديد</b><p class="qd-was">' + esc(q.action) + '</p></div>';
    return '<div class="qd-do"><b>' + t + '</b>' + (old ? '<p class="qd-was">' + esc(old) + '</p>' : '') + '<p>' + esc(q.action) + '</p>' + (q.not ? '<p class="qd-lab">' + esc(q.not) + '</p>' : '') + '</div>';
  }
  function talk(q, box) {
    var own = q.who.me, l = q.talk;
    return l.length || box ? '<section class="qd-talk"><h4>المحادثة' + (l.length ? ' <span class="calm-u">' + l.length + '</span>' : '') + '</h4>' + (l.length ? '<ul>' + l.map(function (m) {
      return '<li><small><b>' + (m.by === 'claude' ? 'الدعم الفني' : m.by === 'owner' || m.by === 'me' && own ? 'إنت' : esc(m.by === 'me' ? q.who.name : m.name)) + '</b>' + (m.kind === 'ask' ? ' · سؤال للدعم الفني' : m.kind === 'again' ? ' · سؤال تاني' : m.kind === 'comment' ? ' · تعليق' : '') + ' · ' + esc(at(m.at)) + '</small><p>' + esc(m.text) + '</p></li>';
    }).join('') + '</ul>' : '') + (box ? '<div class="qd-cf"><textarea class="qd-c" rows="1" data-com aria-label="تعليق" placeholder="اكتب تعليق…">' + esc(S.com) + '</textarea><button type="button" class="calm-btn outline" data-a="com" disabled>علّق</button></div>' : '') + '</section>' : '';
  }
  function path(q) {
    var n = { me: 1, team: 1, review: 2, ok: 2, run: 3, done: 4, no: 3 }[q.state]; if (!n) return '';
    var l = ['السؤال', 'الرد', q.state === 'no' ? 'مرفوض' : q.who.me ? 'قرارك' : 'اعتمادك', 'التنفيذ'], cur = q.state === 'no' ? 9 : n;
    return '<div class="qd-path">' + l.map(function (t, k) { return '<div class="' + (k < n ? 'd' : k === cur ? 'n' : '') + '">' + t + '</div>'; }).join('') + '</div>';
  }
  var LOG = { asked: 'اتسأل', planned: 'الدعم الفني كتب هيعمل إيه', approved: 'اعتمدته من حسابك', rejected: 'رفضته من حسابك', asked_again: 'سألت تاني', begun: 'بدأ التنفيذ', finished: 'اتنفّذ' };
  function log(q) {
    return '<details class="qd-log"><summary>كل اللي حصل</summary><ul>' + q.log.map(function (e) {
      var t = LOG[e.kind] || (e.kind === 'answered' ? (q.who.me ? 'رديت' : 'رد ' + q.who.name) + (e.via === 'chat' ? ' (في الشات)' : '') : e.kind === 'invalidated' ? (e.why === 'action' ? 'اللي هيتعمل اتغيّر، والقرار وقف' : 'الرد اتغيّر، والقرار وقف') : e.kind === 'undone' ? 'رجعت في قرارك' : e.kind === 'reopened_as' ? 'اتفتح سؤال تابع رقم ' + e.number : e.kind === 'person_added' ? 'ضفت شخص' : e.kind === 'person_removed' ? 'شيلت شخص' : '');
      return '<li>' + esc(t) + '<span>' + esc(at(e.at)) + '</span></li>';
    }).join('') + '</ul></details>';
  }
  function err() { return S.derr ? '<p class="qd-err" role="alert">' + esc(S.derr) + '</p>' : ''; }
  function show() {
    var q = S.cur; if (!q) return;
    var own = q.who.me, s = q.state, b = '<div><p class="qd-lab">' + (own ? 'الدعم الفني بيسألك' : 'الدعم الفني سأل ' + esc(q.who.name)) + (q.branch ? ' · ' + esc(q.branch) : '') + ' · ' + esc(at(q.created_at)) + (q.source_note ? ' · ' + esc(q.source_note) : '') + '</p><p class="qd-q">' + esc(q.body) + '</p>' + (q.why ? '<p class="qd-lab">' + esc(q.why) + '</p>' : '') +
      (q.pictures || []).map(function (p, i) { return photo(p, 'صورة ' + (i + 1)) + ' '; }).join('') + files(q.docs) + (q.about ? '<button type="button" class="qd-link" data-o="' + esc(q.about.id) + '">بخصوص سؤال ' + q.about.number + '</button>' : '') + '</div>', f = '', busy = S.busy ? ' disabled' : '';
    if (S.mode) {
      b += answers(q) + '<textarea data-text aria-label="' + (S.mode === 'ask' ? 'سؤالك' : 'السبب') + '" placeholder="' + (S.mode === 'ask' ? 'عايز تسأل عن إيه؟' : 'السبب، لو تحب') + '">' + esc(S.text) + '</textarea>';
      f = err() + '<button type="button" class="calm-btn primary" data-a="' + (S.mode === 'ask' ? 'ask' : 'reject') + '"' + busy + '>' + (S.mode === 'ask' ? 'ابعته لـ' + esc(q.who.name) : 'أكّد الرفض') + '</button><button type="button" class="calm-btn outline" data-a="cancel"' + busy + '>إلغاء</button>';
    } else if (s === 'me') {
      b += (q.answers.length ? answers(q) : '') + talk(q) + (q.choices.length ? '<div class="qd-opt" role="radiogroup" aria-label="ردود جاهزة">' + q.choices.map(function (c) { return '<label><input type="radio" name="qd-c" value="' + esc(c) + '"' + (S.pick === c ? ' checked' : '') + '>' + esc(c) + '</label>'; }).join('') + '</div>' : '') +
        '<textarea data-text aria-label="ردك" placeholder="' + (q.choices.length ? 'أو اكتب ردك…' : 'اكتب ردك…') + '">' + esc(S.text) + '</textarea>' + (q.allow_photo ? '<button type="button" class="qd-link" data-a="window">عايز تضيف صورة أو ملف؟</button>' : '') + '<p class="qd-lab">ردك إنت قرار. «اسأل الدعم الفني» لو محتاج توضيح: هيرد هنا، وممكن يتأخر شوية.</p>';
      f = err() + '<button type="button" class="calm-btn primary" data-a="reply" disabled>ابعت ردك</button><button type="button" class="calm-btn outline" data-a="clarify" disabled>اسأل الدعم الفني</button><button type="button" class="calm-btn quiet" data-a="later"' + busy + '>فكّرني بكرة</button>';
    } else if (s === 'ok') {
      var why = q.why_changed;
      b += (why && why !== 'asked_again' ? '<p><b>' + (why === 'action' ? 'اللي هيتعمل اتغيّر' : 'الرد اتغيّر') + ' بعد ' + (q.old.was === 'rejected' ? 'ما رفضته' : 'ما اعتمدته') + '.</b> الدعم الفني وقف، ومستني تشوف الجديد.</p>' : '') + answers(q) + plan(q, 'لو اعتمدت، الدعم الفني هيعمل ده') + talk(q, true);
      f = err() + '<button type="button" class="calm-btn primary" data-a="approve"' + busy + '>اعتماد</button>' + (own ? '' : '<button type="button" class="calm-btn outline" data-a="m-ask"' + busy + '>اسأل تاني</button>') + '<button type="button" class="calm-btn quiet" data-a="m-no"' + busy + '>رفض</button><p>الاعتماد يخلّي الدعم الفني يجهّز ويجرّب بس. النزول لسه محتاج كلمتك المكتوبة في الشات. والتعليق مش اعتماد.</p>';
    } else {
      b += path(q) + answers(q) + (s === 'review' ? '<p class="qd-lab">' + (q.why_changed === 'answer' ? 'الرد اتغيّر بعد قرارك، فالقرار وقف. ' : '') + (q.last && q.why_changed === 'asked_again' && !q.open ? 'رد على سؤالك التاني. ' : '') + 'الدعم الفني لسه بيراجع الرد، وهيكتب هنا هيعمل إيه.</p>' : '') + plan(q, s === 'no' ? 'اللي كان هيتعمل' : s === 'done' ? 'اللي اتعمل' : q.started_at ? 'الدعم الفني بيعمل دلوقتي' : 'الدعم الفني هيعمل') +
        (q.note ? '<div class="qd-say"><small>سبب الرفض</small><p>' + esc(q.note) + '</p></div>' : '') + (q.result ? '<div class="qd-say"><small>النتيجة</small><p>' + esc(q.result) + '</p></div>' : '') + (s === 'info' ? '<p class="qd-lab">رد للعلم: مش محتاج اعتماد.</p>' : '') +
        q.next.map(function (x) { return '<button type="button" class="qd-link" data-o="' + esc(x.id) + '">سؤال تابع رقم ' + x.number + '</button>'; }).join('') + (s === 'ref' ? '' : talk(q, true)) + log(q);
      f = err();
      if (s === 'run' && !q.started_at || s === 'no' || s === 'review' && own) f += '<button type="button" class="calm-btn outline" data-a="undo"' + busy + '>' + (s === 'no' ? 'ارجع في الرفض' : own && !q.decision ? 'غيّر ردك' : 'ارجع في الاعتماد') + '</button><p>متاح لحد ما الدعم الفني يبدأ التنفيذ.</p>';
      else if (!own && (s === 'info' || s === 'review')) f += '<button type="button" class="calm-btn outline" data-a="m-ask"' + busy + '>اسأل تاني</button>';
    }
    if (!S.mode && s !== 'ref' && q.people) b += '<div data-itk="question:' + esc(q.id) + '"></div>';
    shell('سؤال ' + q.number, b, f); buttons(); if (q.people) people(q);
  }
  /* «ضيف شخص» on this question (item-talk.js); a server without 20261226130000 sends no people and shows nothing */
  function people(q) {
    if (!w.SSMPDTalk) { Promise.all([w.SSMPDLazy.css('assets/css/item-talk.css?v=h-9589fde08275'), w.SSMPDLazy.script('assets/js/item-talk.js?v=h-be50a5ad5794')]).then(function () { if (S.cur === q) people(q); }, function () {}); return; }
    var x = {}; x['question:' + q.id] = { people: q.people, decider: true }; w.SSMPDTalk.fill(dlg, x, function () { return get(q.id, true); }, { only: 'people' });
  }
  function on(a, yes) { var b = dlg.querySelector('[data-a="' + a + '"]'); if (b) b.disabled = !yes || S.busy; }
  function buttons() { var t = !!S.text.trim(); on('reply', t || S.pick); on('clarify', t); on('com', S.com.trim()); if (S.mode === 'ask') on('ask', S.text.trim().length > 2); }
  function get(id, keep) {
    var me = S; if (!keep) { S.mode = ''; S.text = ''; S.pick = ''; S.com = ''; S.derr = ''; S.busy = false; dock(); if (!dlg.open) shell('سؤال', '<p class="qd-lab">بيحمّل…</p>'); }
    return rpc('claude_decision_get', { p_id: id }).then(function (q) { if (S !== me || !dlg.open) return; S.cur = q; show(); if (q.fresh) rpc('claude_decision_seen', { p_id: id }).then(load, function () {}); },
      function (e) { if (S === me && dlg.open) { if (keep && S.cur) { S.derr = say(e); show(); } else shell('سؤال', '<p class="qd-err" role="alert">' + esc(say(e)) + '</p>', '<button type="button" class="calm-btn outline" data-o="' + esc(id) + '">جرّب تاني</button>'); } });
  }
  /* one call at a time; a refusal keeps what was written; «changed» reads the question again and shows the new text with the server's words */
  function act(n, a, done) {
    if (S.busy) return; var me = S; S.busy = true; S.derr = ''; show();
    return rpc(n, a).then(function (r) { if (S !== me) return; S.busy = false; S.sig = ''; done(r); load(); if (searching()) search(); }, function (e) {
      if (S !== me) return; S.busy = false; S.derr = say(e); if (e.hint === 'changed') { S.mode = ''; load(); return get(S.cur.id, true).then(function () { dlg.scrollTop = 0; }); } show();
    });
  }
  function decide(k, done) { var q = S.cur; return act('claude_decision_set', { p_id: q.id, p_act: k, p_answer: q.answer_id, p_hash: q.hash, p_text: S.text.trim() }, done); }
  function dock(h, p, btn, bad) {
    var b = root.querySelector('[data-dock]'); clearTimeout(dockT); if (!h) { b.innerHTML = ''; return; }
    b.innerHTML = '<section class="calm-note ' + (bad ? 'no' : 'ok') + '" role="status"><span class="calm-cir">' + (bad ? I.bad : I.ok) + '</span><h3>' + h + '</h3><button type="button" class="calm-icon-btn" data-a="dock" aria-label="قفل">' + I.x + '</button><p>' + esc(p) + '</p>' + (btn || '') + '</section>'; dockT = setTimeout(function () { if (b.isConnected) b.innerHTML = ''; }, 8000);
  }
  function undoBtn(id, t) { return '<div class="calm-acts"><button type="button" class="calm-go" data-undo="' + esc(id) + '">' + t + '</button></div>'; }
  function filter() {
    function r(g, v, t, now) { return '<label><input type="radio" name="' + g + '" value="' + esc(v) + '"' + (now === v ? ' checked' : '') + '>' + esc(t) + '</label>'; }
    var p = S.board && S.board.people || []; S.cur = null;
    shell('فلترة', '<div><p class="qd-lab">اتسأل لمين</p>' + (p.length > 8 ? '<select class="calm-input" name="qd-who" aria-label="اتسأل لمين"><option value="">الكل</option>' + p.map(function (x) { return '<option value="' + esc(x.id) + '"' + (S.who === x.id ? ' selected' : '') + '>' + esc(x.me ? 'إنت' : x.name) + '</option>'; }).join('') + '</select>'
      : '<div class="qd-opt">' + r('qd-who', '', 'الكل', S.who) + p.map(function (x) { return r('qd-who', x.id, x.me ? 'إنت' : x.name, S.who); }).join('') + '</div>') + '</div><div><p class="qd-lab">الحالة</p><div class="qd-opt">' + r('qd-st', '', 'الكل', S.st) + Object.keys(STATE).map(function (k) { return r('qd-st', k, STATE[k], S.st); }).join('') + '</div></div>',
      '<button type="button" class="calm-btn primary" data-a="apply">اعرض</button><button type="button" class="calm-btn outline" data-a="clear">امسح</button>');
  }
  function how() {
    S.cur = null;
    shell('إزاي؟', '<div class="qd-how">' + [['اللي بيستنى اعتمادك', 'أي رد هيغيّر فلوس أو أسعار أو صلاحيات أو السيستم. الباقي بيوصلك «للعلم».'], ['اعتماد', 'الدعم الفني يجهّز ويجرّب بس. مفيش حاجة بتنزل على الداشبورد غير بكلمتك المكتوبة في الشات.'], ['لو الرد اتغيّر بعد اعتمادك', 'قبل ما التنفيذ يبدأ: القرار يقف ويرجعلك بالقديم والجديد. بعد ما يبدأ: يتفتح سؤال تابع، ومفيش حاجة بترجع لوحدها.'],
      ['مين بيشوف إيه', 'إنت بتشوف الكل. كل واحد تاني بيشوف أسئلته بس، وكلمة واحدة عن قرارك: مش بيشوف سبب الرفض ولا الدعم الفني هيعمل إيه.'], ['المحادثة', 'تعليق أو سؤال للدعم الفني تحت السؤال. مش رد ومش اعتماد.'], ['الأرشيف', 'مفيش حاجة بتتمسح. افتح اليوم اللي عايزه، أو دوّر بكلمة من السؤال أو الرد أو القرار.']].map(function (x) { return '<p><b>' + x[0] + '</b>' + x[1] + '</p>'; }).join('') + '</div>');
  }
  function picture(p) {
    var win = null; try { win = w.open('', '_blank'); } catch (e) {}
    Promise.resolve().then(function () { return w.SSMPDDb.client.storage.from('modification-requests').createSignedUrl(p, 300); }).then(function (r) { if (r.error || !r.data) throw new Error(); if (win) win.location.href = r.data.signedUrl; else w.open(r.data.signedUrl, '_blank'); })
      .catch(function () { if (win) try { win.close(); } catch (_) {} S.derr = 'الصورة ما اتفتحتش. دوس عليها تاني.'; show(); });
  }
  function openFile(b) { w.SSMPDLazy.script('assets/js/request-files.js?v=h-7bc0286cc8b2').then(function () { w.SSMPDFiles.open(b); }, function () { b.querySelector('.rf-st').textContent = ' · ما اتفتحش. دوس عليه تاني'; }); }
  function clear() { S.q = ''; S.who = ''; S.st = ''; S.res = null; root.querySelector('[data-q]').value = ''; if (dlg.open) dlg.close(); paint(); }

  var A = {
    load: function () { S.err = ''; load(); paint(); }, again: function () { S.res = null; paint(); search(); }, more: function () { search(true); }, day: function (b) { day(b.getAttribute('data-k')); }, days: older, clear: clear, filter: filter, how: how, dock: function () { dock(); },
    info: function () { S.st = 'info'; S.res = null; paint(); search(); },
    apply: function () { var v = dlg.querySelector('select[name="qd-who"],input[name="qd-who"]:checked'), s = dlg.querySelector('input[name="qd-st"]:checked'); S.who = v ? v.value : ''; S.st = s ? s.value : ''; S.res = null; dlg.close(); paint(); search(); },
    back: function () { if (!(w.SSMPDBackNav && w.SSMPDBackNav.back()) && w.SSMPDGotoTab) w.SSMPDGotoTab('home'); },
    'm-ask': function () { S.mode = 'ask'; S.text = ''; S.derr = ''; show(); dlg.querySelector('[data-text]').focus(); }, 'm-no': function () { S.mode = 'no'; S.text = ''; S.derr = ''; show(); dlg.querySelector('[data-text]').focus(); }, cancel: function () { S.mode = ''; S.text = ''; S.derr = ''; show(); },
    approve: function () { decide('approve', function (q) { dlg.close(); dock('وصل للدعم الفني <em>اعتمادك</em>', q.action, undoBtn(q.id, 'ارجع في الاعتماد')); }); },
    reject: function () { decide('reject', function (q) { dlg.close(); dock('اترفض <em>ومش هيتنفّذ</em>', 'محفوظ في أرشيف النهارده.', undoBtn(q.id, 'ارجع في الرفض')); }); },
    ask: function () { decide('ask', function (q) { dlg.close(); dock('اتبعت <em>لـ' + esc(q.who.name) + '</em>', 'تحت نفس السؤال. أول ما يوصل رد، هيرجعلك هنا.'); }); },
    reply: function () { var t = S.text.trim(), c = S.pick; act('claude_decision_reply', { p_id: S.cur.id, p_key: keyFor('r' + S.cur.id + c + '|' + t), p_choice: c || null, p_text: t }, function (q) { dlg.close(); dock('وصل للدعم الفني <em>ردك</em>', [c, t].filter(Boolean).join('، '), undoBtn(q.id, 'غيّر ردك')); }); },
    clarify: function () { var t = S.text.trim(); act('claude_question_message', { p_id: S.cur.id, p_key: keyFor('a' + S.cur.id + t), p_kind: 'ask', p_text: t }, function () { S.text = ''; get(S.cur.id, true); dock('سؤالك وصل <em>للدعم الفني</em>', 'هيرد هنا تحت نفس السؤال، وممكن يتأخر شوية.'); }); },
    com: function () { var t = S.com.trim(); act('claude_question_message', { p_id: S.cur.id, p_key: keyFor('c' + S.cur.id + t), p_kind: 'comment', p_text: t }, function () { S.com = ''; get(S.cur.id, true); }); },
    undo: function () { act('claude_decision_undo', { p_id: S.cur.id }, function (q) { S.cur = q; show(); }); },
    /* today's line in the bell is read; tomorrow's comes by itself while the question waits */
    later: function () { rpc('personal_home_read', { p_keys: ['claude_decisions:' + dayKey(Date.now())] }).catch(function () {}); dlg.close(); dock('هنفكّرك <em>بكرة الصبح</em>', 'والسؤال فاضل فوق لحد ما ترد.'); },
    window: function () { dlg.close(); if (w.SSMPDModRequest) w.SSMPDModRequest.ask('mine'); }
  };
  function click(e) {
    if (e.target === dlg) { dlg.close(); return; }
    var b = e.target.closest('button'); if (!b || b.disabled) return; var g = function (k) { return b.getAttribute(k); };
    if (b.hasAttribute('data-x')) { if (S.mode && !S.busy) { A.cancel(); return; } dlg.close(); }
    else if (g('data-o')) get(g('data-o'));
    else if (g('data-undo')) { var id = g('data-undo'); dock(); rpc('claude_decision_undo', { p_id: id }).then(function () { load(); if (searching()) search(); }, function (x) { dock('القرار <em>ما رجعش</em>', say(x), '', true); load(); }); }
    else if (g('data-s')) { S.step = g('data-s'); paint(); root.querySelector('[data-s="' + S.step + '"]').focus({ preventScroll: true }); }
    else if (g('data-p')) picture(g('data-p'));
    else if (g('data-rf-open')) openFile(b);
    else if (A[g('data-a')]) A[g('data-a')](b);
  }
  function input(e) {
    var t = e.target;
    if (t.hasAttribute('data-q')) { S.q = t.value; S.res = null; paint(); clearTimeout(timer); timer = setTimeout(search, 300); return; }
    if (t.hasAttribute('data-text')) S.text = t.value; else if (t.hasAttribute('data-com')) { S.com = t.value; t.style.height = 'auto'; t.style.height = t.scrollHeight + 2 + 'px'; } else if (t.name === 'qd-c') S.pick = t.value; else return;
    if (S.cur) buttons();
  }
  function render(host) {
    S = fresh(); if (w.SSMPDLazy) w.SSMPDLazy.css('assets/css/questions-decisions.css?v=h-687d8f58db50').catch(function () {});
    host.innerHTML = '<div class="calm calm-one qd"><header class="calm-top"><button type="button" class="calm-icon-btn" data-a="back" aria-label="رجوع" title="رجوع">' + I.back + '</button><h2>الأسئلة والقرارات</h2><button type="button" class="calm-btn quiet" data-a="how">إزاي؟</button></header>' +
      '<div class="qd-find"><label class="calm-search">' + I.find + '<input type="search" data-q placeholder="بحث في الأسئلة" aria-label="بحث في الأسئلة والردود والقرارات"></label><button type="button" class="calm-btn outline" data-a="filter">' + I.filter + 'فلترة</button></div><div class="qd-body" data-body></div><dialog class="calm-dlg" aria-labelledby="qd-t"></dialog><div class="qd-dock" data-dock aria-live="polite"></div></div>';
    root = host.firstChild; dlg = root.querySelector('dialog'); paint();
    root.addEventListener('click', click); root.addEventListener('input', input);
    dlg.addEventListener('close', function () { S.cur = null; S.mode = ''; var a = from && from.getAttribute && from.getAttribute('data-o'), b = a && !from.isConnected ? root.querySelector('[data-body] [data-o="' + a + '"]') : from; if (b && b.isConnected && b.focus) b.focus({ preventScroll: true }); });
    root.addEventListener('toggle', function (e) { var k = e.target.getAttribute && e.target.getAttribute('data-day'); if (!k) return; if (!e.target.open) S.open[k] = null; else if (!S.open[k]) day(k).then(function () {}); }, true);
    var p = load(), id = w.SSMPDDecisions.pending; w.SSMPDDecisions.pending = ''; if (id) get(id); return p;
  }
  /* something new on the server (the same signal as «كلود بيسألك»): the lists always; the window only when nothing is being written in it */
  function changed() { if (!root || !root.isConnected) return; load(); if (searching()) search(); if (dlg.open && S.cur && !S.busy && !S.mode && !S.text && !S.com && !S.pick && !(w.SSMPDTalk && w.SSMPDTalk.writing())) get(S.cur.id, true); }
  w.SSMPDDecisions = { render: render, changed: changed, open: function (id) { if (root && root.isConnected) get(id); else w.SSMPDDecisions.pending = id; }, pending: '' };
})(window, document);
