/* «سيا» الجني والعصفورة (owner 2026-12-14, approved sample docs/ui-references/mockups/sia-genie-bird.html, help 'sia-genie-bird').
   - الجني الأزرق: بيطلع لأي موظف مرة في اليوم بمهامه المتأخرة هو بس، ويسجّل رده بعد ما يدوس «سجّل» (خلصتها = تتسلّم للمراجعة،
     الموظف ما بيقفلش مهامه). كل حاجة بتتكتب باسمه ومكتوب جنبها إن سيا اللي سجلتها.
   - الجني الأحمر: للموظف نفسه بس، مرة في الأسبوع بالكتير، أو لما المدير يبعته من العصفورة. رده («حاضر» أو العذر) بيوصل لمديره.
   - نسخة المالك (super_admin): اعتماد / ترجيع مهام كتير مرة واحدة، متابعة الناس، والمحتوى المستني اعتماده. ومفيش حاجة بتتنفذ غير بعد «أكّد».
   - العصفورة: للسوبر أدمن والمدير العام (كل الموظفين) ومدير القسم (فريقه بس). بتحكي، وبتوصّل كلام المدير للموظف (من غير اسمه).
   Server: sia_me, sia_genie_log, sia_genie_answer, sia_bird_report, sia_bird_send, sia_bird_seen, sia_owner_overview
   (supabase/migrations/20261214990000_sia_genie_bird.sql) + the existing task_review / task_add_comment / content updates.
   Rule 9: nothing shows until sia_me answers; every button the server would refuse is hidden. */
(function (w) {
  'use strict';
  var d = w.document, DAY = 864e5;
  var S = { me: null, pop: null, card: null, mode: '', i: 0, pick: null, txt: '', back: null, red: null, inbox: [],
    ow: null, otab: 'ap', sel: {}, fsel: {}, ftxt: '', pk: { ap: { by: 'p', open: {}, q: '' }, fu: { by: 'p', open: {}, q: '' } }, bird: null, bq: '', fab: null, bfab: null, timer: 0 };
  var PRI = { low: 'منخفضة', normal: 'عادية', high: 'عالية', urgent: 'عاجلة' };
  var Q = [
    { k: 'done', ic: '✓', l: 'خلصتها', act: 'هسلّمها للمراجعة', st: 'اتسلّمت للمراجعة', def: 'خلصت المهمة' },
    { k: 'wip', ic: '⏳', l: 'لسه شغال', act: 'هسجّل إنك شغال فيها', st: 'قيد التنفيذ', def: 'لسه شغال فيها' },
    { k: 'help', ic: '✋', l: 'محتاج مساعدة', act: 'هسجّل إنها واقفة وأبلّغ مديرها', st: 'واقفة، محتاجة مساعدة', def: 'محتاج مساعدة عشان أكمّل' }];
  var QR = { k: 'reply', ic: '↩', l: 'ابعت ردي', act: 'هبعت ردك على المهمة', st: 'الحالة زي ما هي', def: '' };
  var RQ = [{ k: 'ok', l: 'حاضر، هظبط' }, { k: 'why', l: 'عندي عذر' }, { k: 'see', l: 'شوف التفاصيل' }];
  /* «حط لي انت كمان شوية اوبشنز كده بنفس السياق، حلو ووحش» — the 7 + 7 lines he approved in the sample */
  var BM = [
    ['good', 'مدح', 'خلّي بالك، المدير بيتكلم عنك كويس. ابسط يا عم!'],
    ['good', 'شكر', 'المدير باعتلك شكر مخصوص على شغلك الأسبوع ده.'],
    ['good', 'اسمك اتقال', 'سمعت إن اسمك اتقال في اجتماع الإدارة، والكلام كان كله حلو.'],
    ['good', 'مواعيد مظبوطة', 'المدير لاحظ إنك بقالك أسبوع مظبّط مواعيدك، وده عاجبه جدًا.'],
    ['good', 'مهام في ميعادها', 'خلّصت مهامك في ميعادها، والمدير قال: «ده اللي احنا عايزينه».'],
    ['good', 'كلام المرضى', 'فيه مريض اتكلم عنك بالخير، والكلام وصل للمدير. كمّل كده.'],
    ['good', 'تشجيع', 'المدير شايف إنك تقدر تعمل أحسن، وهو مستني منك.'],
    ['strict', 'تنبيه', 'خلّي بالك، المدير مركّز معاك. التزم شوية.'],
    ['strict', 'تأخير', 'الساعة عندك متأخرة ولا إيه؟ المدير لاحظ، فظبّطها قبل ما الأحمر ييجي.'],
    ['strict', 'غياب', 'الغياب كتر، والمدير بيسأل عليك. خلّي حضورك يتكلم عنك.'],
    ['strict', 'مهام متأخرة', 'عندك مهام مستنياك من أيام، والمدير شايفها. خلّصها قبل ما الكلام يكبر.'],
    ['strict', 'أخطاء', 'الأخطاء اتكررت، والمدير واخد باله. راجع شغلك مرتين قبل ما تسلّمه.'],
    ['strict', 'تطنيش الجني', 'الجني سألك كذا مرة وما ردّيتش، والمدير عرف. ردّ عليه ولو بكلمة.'],
    ['strict', 'البصمة', 'المدير ملاحظ إن البصمة بتتنسي. البصمة مش اختياري يا صاحبي.']];
  var ICON = {
    genie: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 15c3 0 4 2 9 2s7-3 9-5c-2 0-3 1-5 1"/><path d="M8 17c0 2 2 3 4 3s4-1 4-3"/><path d="M12 13V8"/><circle cx="12" cy="5.5" r="2.5"/></svg>',
    bird: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 14c0-4 3-7 7-7 3 0 5 2 6 4l3 1-3 1c-1 4-4 6-8 6H5l2-2c-2-1-3-2-3-3Z"/><path d="M9 12c1 2 3 2 5 1"/><circle cx="15" cy="9.5" r=".6"/></svg>'
  };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? c.rpc(n, a || {}).then(function (r) { if (r.error) throw new Error(r.error.message || 'خطأ'); return r.data; }) : Promise.reject(new Error('مفيش اتصال')); }
  function num(n) { return Number(n || 0).toLocaleString('ar-EG-u-nu-latn'); }
  function days(n) { n = Number(n || 0); return n === 1 ? 'يوم' : n === 2 ? 'يومين' : num(n) + (n <= 10 ? ' أيام' : ' يوم'); }
  function times(n) { n = Number(n || 0); return n === 1 ? 'مرة' : n === 2 ? 'مرتين' : num(n) + (n <= 10 ? ' مرات' : ' مرة'); }
  function dateTxt(v) { try { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function timeTxt(v) { try { return new Date(v).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function today() { try { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); } catch (e) { return new Date().toISOString().slice(0, 10); } }
  function key(k) { var a = admin(); return 'sia_' + k + '_' + (a && a.id || ''); }
  function lsGet(k) { try { return w.localStorage.getItem(key(k)); } catch (e) { return null; } }
  function lsSet(k, v) { try { if (v == null) w.localStorage.removeItem(key(k)); else w.localStorage.setItem(key(k), String(v)); } catch (e) {} }
  function first(n) { return String(n || '').replace(/^(أ\.|د\.|م\.|أستاذ|دكتور)\s*/, '').split(/\s+/)[0] || ''; }
  function myName() { var m = S.me || {}; return first(m.name || m.admin_name); }
  function log(kind, task, note) { return rpc('sia_genie_log', { p_kind: kind, p_task: task || null, p_note: note || null }).catch(function () { return null; }); }
  function SR() { return w.SpeechRecognition || w.webkitSpeechRecognition; }
  function mic() { return SR() ? '<button type="button" class="sia-mic" data-sia-mic aria-label="سجّل بصوتك">🎙</button>' : ''; }

  /* ---------- the floating card ---------- */
  function build() {
    if (S.pop) return;
    var p = d.createElement('div'); p.className = 'sia-pop'; p.setAttribute('data-sia-pop', ''); p.hidden = true;
    p.innerHTML = '<div class="sia-dim" data-sia-dim></div><div class="sia-stage" role="dialog" aria-label="سيا"><div class="sia-art" data-sia-art></div><div class="sia-card" data-sia-card aria-live="polite"></div></div>';
    d.body.appendChild(p); S.pop = p; S.card = p.querySelector('[data-sia-card]');
    p.querySelector('[data-sia-dim]').onclick = close;
    S.card.addEventListener('click', onClick);
    S.card.addEventListener('input', function (e) {
      if (e.target.matches('[data-sia-tx]')) { S.txt = e.target.value; var go = S.card.querySelector('[data-sia-next]'); if (go) go.disabled = !canNext(); }
      if (e.target.matches('[data-sia-ftx]')) S.ftxt = e.target.value;
      if (e.target.matches('[data-sia-pq]')) {
        var pq = e.target.getAttribute('data-sia-pq'), at = e.target.selectionStart;
        S.pk[pq].q = e.target.value; owner();
        var ni = S.card.querySelector('[data-sia-pq]'); if (ni) { ni.focus(); try { ni.setSelectionRange(at, at); } catch (x) {} }
      }
      if (e.target.matches('[data-sia-rnote]')) { var b = S.card.querySelector('[data-sia-odo="ret"]'); if (b) b.disabled = !e.target.value.trim(); }
      if (e.target.matches('[data-sia-bq]')) { S.bq = e.target.value; filterBird(); }
    });
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } });
  }
  function birdKey() { var n = Number(lsGet('bird') || 0); return ['a', 'b', 'c'][n % 3]; }
  function setMode(m) {
    build();
    var art = S.pop.querySelector('[data-sia-art]'), A = w.SSMPDSiaArt || { genie: '', birds: {} };
    if (S.mode !== m || !art.innerHTML) {
      if (m === 'bird') { var n = Number(lsGet('bird') || 0) + 1; lsSet('bird', n); art.innerHTML = A.birds[['a', 'b', 'c'][n % 3]] || ''; } /* the 3 approved designs take turns */
      else if (S.mode === 'bird' || S.mode === '' || !art.querySelector('.sia-gen')) art.innerHTML = A.genie || '';
    }
    S.mode = m;
    S.pop.classList.toggle('sia-red', m === 'red'); S.pop.classList.toggle('sia-tw', m === 'bird');
    S.pop.setAttribute('data-sia-mode', m);
  }
  function show() {
    S.pop.hidden = false; if (w.requestAnimationFrame) w.requestAnimationFrame(function () { S.pop.classList.add('sia-on'); }); else S.pop.classList.add('sia-on');
    var f = S.card.querySelector('button,textarea'); if (f && f.focus) try { f.focus({ preventScroll: true }); } catch (e) {}
  }
  function close() { if (!S.pop) return; S.pop.classList.remove('sia-on'); S.pop.hidden = true; S.back = null; refreshFabs(); }
  function paint(html, back) {
    S.back = back || null;
    S.card.innerHTML = '<div class="sia-head">' + (back ? '<button type="button" class="sia-back" data-sia-back aria-label="رجوع">→</button>' : '<span></span>') +
      '<button type="button" class="sia-x" data-sia-close aria-label="قفل">✕</button></div>' + html;
    if (S.pop.hidden) show();
  }
  function err(e) { return '<div class="sia-err" role="alert">' + esc(e && e.message || e || 'حصلت مشكلة') + '</div>'; }
  function flash(e) { var old = S.card.querySelector('.sia-err'); if (old) old.remove(); var h = S.card.querySelector('.sia-head'); if (h) h.insertAdjacentHTML('afterend', err(e)); }
  function busy(btn, on) { if (btn) { btn.disabled = on; btn.classList.toggle('sia-busy', on); } }
  function doneCard(title, sub, btns) {
    return '<div class="sia-done"><p class="sia-q">' + esc(title) + '</p>' + (sub ? '<div class="sia-hi">' + esc(sub) + '</div>' : '') + (btns || '<button type="button" class="sia-go" data-sia-close>تمام</button>') + '</div>';
  }

  /* ---------- الجني الأزرق ---------- */
  function quick(t) { return t && t.ask ? [QR].concat(Q) : Q; }
  function canNext() { var t = (S.me.tasks || [])[S.i]; return !!S.pick && (S.pick !== 'reply' || !!S.txt.trim()) && !!t; }
  function blue() {
    var m = S.me, list = m.tasks || [], t = list[S.i];
    setMode('blue');
    if (!t) return paint(doneCard('مفيش حاجة متأخرة عندك دلوقتي. برافو عليك!', ''));
    log('shown', t.id);
    var n = list.length, more = Number(m.overdue || 0) > n;
    var news = S.i === 0 && (m.news || [])[0] ? '<div class="sia-news">خبر حلو: «' + esc(m.news[0].title) + '» اتقفلت واتعتمدت.</div>' : '';
    paint('<div class="sia-hi">أهلاً ' + esc(myName()) + (n > 1 ? ' · مهمة ' + num(S.i + 1) + ' من ' + num(n) : '') + (more ? ' · عندك ' + num(m.overdue) + ' متأخرة، دي أقدمهم' : '') + '</div>' + news +
      '<p class="sia-q">' + (t.ask ? 'فيه سؤال مستنيك على المهمة دي، وأنا هنا عشان أساعدك. قولّي ردّك وأنا أبعته مكانك، أو قولّي عملت إيه فيها.' : 'المهمة دي متأخرة عندك، وأنا هنا عشان أساعدك. قولّي عملت إيه فيها وأنا أسجّلها مكانك.') + '</p>' +
      '<div class="sia-task"><b>' + esc(t.title) + '</b><div class="sia-meta">' + (t.project ? '<span>' + esc(t.project) + '</span>' : '') + '<span>كانت مطلوبة ' + esc(dateTxt(t.due_at)) + '</span><span class="sia-late">متأخرة ' + days(t.days_late) + '</span><span>أولوية ' + esc(PRI[t.priority] || t.priority || 'عادية') + '</span></div>' +
      (t.ask ? '<div class="sia-asked">' + esc(t.ask_by || '') + ' كاتب: «' + esc(t.ask) + '»</div>' : '') + '</div>' +
      '<div class="sia-qr' + (t.ask ? ' sia-qr4' : '') + '">' + quick(t).map(function (q) { return '<button type="button" data-sia-q="' + q.k + '" aria-pressed="' + (S.pick === q.k) + '"><i>' + q.ic + '</i>' + esc(q.l) + '</button>'; }).join('') + '</div>' +
      '<div class="sia-say"><textarea data-sia-tx rows="1" maxlength="1000" aria-label="اكتب ردك" placeholder="' + (t.ask ? 'اكتب ردك هنا' : 'اكتب في كلمتين عملت إيه') + '">' + esc(S.txt) + '</textarea>' + mic() + '</div>' +
      '<button type="button" class="sia-go" data-sia-next' + (canNext() ? '' : ' disabled') + '>كمّل</button>' +
      '<div class="sia-later"><button type="button" data-sia-later>فكّرني بعد ساعة</button>' + (w.SSMPDOpenTask ? '<button type="button" data-sia-open="' + esc(t.id) + '">افتح المهمة</button>' : '') + '</div>');
  }
  function confirmBlue() {
    var t = S.me.tasks[S.i], q = quick(t).filter(function (x) { return x.k === S.pick; })[0], body = S.txt.trim() || q.def;
    paint('<div class="sia-hi">' + esc(t.title) + '</div><p class="sia-q">تمام، ' + esc(q.act) + '. ده اللي هيتكتب:</p>' +
      '<div class="sia-prev">«' + esc(body) + '»<small>الحالة: ' + esc(q.st) + ' · باسم ' + esc((S.me.admin_name || S.me.name || '')) + ' · مكتوب جنبه إن سيا سجّلته بطلبك</small></div>' +
      '<div class="sia-row2"><button type="button" class="sia-go" data-sia-save>سجّل</button><button type="button" class="sia-ed" data-sia-edit>عدّل</button></div>', blue);
  }
  function saveBlue(btn) {
    var t = S.me.tasks[S.i], pick = S.pick; busy(btn, true);
    rpc('sia_genie_answer', { p_task: t.id, p_choice: pick, p_note: S.txt.trim() || null }).then(function () {
      S.me.tasks.splice(S.i, 1); S.me.overdue = Math.max(0, Number(S.me.overdue || 0) - (pick === 'reply' ? 0 : 1)); S.pick = null; S.txt = '';
      var more = S.i < S.me.tasks.length;
      paint(doneCard('اتسجّلت، شكرًا يا ' + myName() + '.', pick === 'done' ? 'المهمة عند مدير المشروع للمراجعة، وهو اللي بيقفلها.' : pick === 'help' ? 'مدير المشروع وصله إنك محتاج مساعدة.' : pick === 'reply' ? 'الرد وصل للي سألك.' : 'مدير المشروع شاف التحديث.',
        '<button type="button" class="sia-go" data-sia-' + (more ? 'more' : 'close') + '>' + (more ? 'المهمة اللي بعدها' : 'تمام') + '</button>'));
      refreshFabs();
    }).catch(function (e) { busy(btn, false); flash(e); });
  }

  /* ---------- الجني الأحمر ---------- */
  function notable(s) { return !!s && (s.late_days > 0 || s.absent_days > 0 || s.mistakes > 0 || s.overdue >= 3 || s.ignored >= 2); }
  function redLines(s) {
    var L = [];
    if (s.late_days > 0) L.push(['تأخير', days(s.late_days), 'آخر 7 أيام', 'اتأخرت ' + times(s.late_days) + ' آخر 7 أيام (' + num(s.late_min) + ' دقيقة)']);
    if (s.absent_days > 0) L.push(['غياب', days(s.absent_days), 'آخر 7 أيام', 'غبت ' + days(s.absent_days) + ' من غير إذن']);
    if (s.overdue > 0) L.push(['مهام متأخرة', num(s.overdue), '', 'عندك ' + num(s.overdue) + ' مهام متأخرة']);
    if (s.mistakes > 0) L.push(['أخطاء', num(s.mistakes), 'آخر 30 يوم', 'اتسجل عليك ' + num(s.mistakes) + ' أخطاء']);
    if (s.ignored > 0) L.push(['سألتك وما ردّيتش', times(s.ignored), 'آخر 7 أيام', 'وأنا سألتك ' + times(s.ignored) + ' وما ردّيتش']);
    return L;
  }
  function red() {
    var s = S.me.stern || {}, fromMgr = !!S.me.red, L = redLines(s), nm = myName();
    setMode('red'); log('red_shown'); lsSet('red', Date.now());
    var open = s.late_days > 0 ? 'يا ' + nm + '، الساعة عندك بتتأخر ولا إيه؟ ' : 'يا ' + nm + '، أنا الأحمر، وجاي أكلمك بالأدب. ';
    var msg = (fromMgr ? 'مديرك بعتني ليك. ' : '') + open + (L.length ? L.map(function (x) { return x[3]; }).join('، و') + '. أنا مش بحب أطلع كتير، فظبّطها عشان ما أرجعش.' : 'الأرقام عندي النهارده تمام، فخليها كده عشان ما أرجعش.');
    var tiles = L.slice(0, 3).map(function (x) { return '<div><b>' + esc(x[1]) + '</b>' + esc(x[0]) + (x[2] ? ' · ' + esc(x[2]) : '') + '</div>'; });
    if (s.has_attendance === false && tiles.length < 3) tiles.push('<div class="sia-nd"><b>—</b>الحضور: البصمة مش مربوطة باسمك</div>');
    paint('<div class="sia-hi">' + esc(nm) + ' · رسالة ليك انت بس</div><p class="sia-q">' + esc(msg) + '</p>' + (tiles.length ? '<div class="sia-stats">' + tiles.join('') + '</div>' : '') +
      '<div class="sia-qr">' + RQ.map(function (q) { return '<button type="button" data-sia-rq="' + q.k + '">' + esc(q.l) + '</button>'; }).join('') + '</div>' +
      '<div class="sia-why" data-sia-why hidden><div class="sia-say"><textarea data-sia-why-tx rows="2" maxlength="300" aria-label="عذرك" placeholder="اكتب عذرك، وهيوصل لمديرك"></textarea>' + mic() + '</div><button type="button" class="sia-go" data-sia-sendwhy>ابعت العذر</button></div>' +
      '<div class="sia-detail" data-sia-detail hidden>' + (L.length ? '<ul>' + L.map(function (x) { return '<li>' + esc(x[3]) + '</li>'; }).join('') + '</ul>' : '<p>مفيش حاجة متسجلة عليك الأسبوع ده.</p>') +
      (s.overdue > 0 ? '<button type="button" class="sia-ed" data-sia-mytasks>افتح مهامي</button>' : '') + '</div>' +
      '<div class="sia-fine">الأرقام دي من البصمة والمهام على اللوحة. الجني بينبّه بس، والقرار عند مديرك.</div>');
  }
  function redAck(note, btn) {
    busy(btn, true);
    rpc('sia_genie_log', { p_kind: 'red_ack', p_task: null, p_note: note }).then(function () {
      S.me.red = false; refreshFabs();
      paint(note === 'حاضر، هظبط' ? doneCard('ماشي، هنشوف. أنا متابع.', 'اتسجّل إنك شفت التنبيه، وردّك وصل لمديرك.') : doneCard('العذر وصل لمديرك، وهو اللي هيقرر.', ''));
    }).catch(function (e) { busy(btn, false); flash(e); });
  }

  /* ---------- رسايل العصفورة للموظف ---------- */
  function inbox() {
    var x = S.inbox[0]; setMode('bird');
    if (!x) return paint(doneCard('مفيش رسايل تانية.', ''));
    var good = x.tone === 'good';
    paint('<div class="sia-hi">' + esc(myName()) + ' · رسالة ليك انت بس' + (S.inbox.length > 1 ? ' · ' + num(S.inbox.length) + ' رسايل' : '') + '</div>' +
      '<p class="sia-q">العصفورة جاية لك من عند المدير:</p><div class="sia-prev">«' + esc(x.body) + '»<small>من المدير، والعصفورة بس بتوصّل</small></div>' +
      '<div class="sia-qr sia-qr2"><button type="button" data-sia-bseen="' + (good ? 'شكرًا' : 'حاضر') + '">' + (good ? 'شكرًا' : 'حاضر') + '</button><button type="button" data-sia-bseen="">تمام</button></div>' +
      '<div class="sia-say"><textarea data-sia-breply rows="1" maxlength="300" aria-label="ردّك" placeholder="أو ردّ بكلامك"></textarea>' + mic() + '</div>' +
      '<button type="button" class="sia-go" data-sia-bseen-tx>ابعت ردّي</button>');
  }
  function birdSeen(reply, btn) {
    var x = S.inbox[0]; if (!x) return; busy(btn, true);
    rpc('sia_bird_seen', { p_id: x.id, p_reply: reply || null }).then(function () {
      S.inbox.shift();
      if (S.inbox.length) return inbox();
      paint(doneCard(reply ? 'ردّك وصل.' : 'تمام.', ''));
      refreshFabs();
    }).catch(function (e) { busy(btn, false); flash(e); });
  }

  /* ---------- نسخة المالك ---------- */
  function ownerLoad(auto) {
    return rpc('sia_owner_overview').then(function (o) {
      S.ow = { review: o && o.review || [], follow: o && o.follow || [], content: o && o.content || [] };
      if (auto && !S.ow.review.length && !S.ow.follow.length && !S.ow.content.length) return false;
      S.sel = {}; S.fsel = {}; /* nothing pre-selected: the owner picks with «اختار الكل» or a whole group */
      if (!S.ow.review.length) S.otab = S.ow.follow.length ? 'fu' : (S.ow.content.length ? 'ct' : 'ap');
      owner(); return true;
    });
  }
  function cnt(o) { return Object.keys(o).filter(function (k) { return o[k]; }).length; }
  /* «اختار الكل» + «صنّف حسب» + search, for the owner's long lists (approved sample, Dec 14) */
  var BY = { ap: [['p', 'المشروع'], ['who', 'الموظف']], fu: [['p', 'المشروع'], ['who', 'الموظف'], ['late', 'التأخير']] };
  var LATE = ['متأخرة أكتر من أسبوع', 'متأخرة من 3 لـ 7 أيام', 'متأخرة يوم أو اتنين'];
  function lateG(n) { n = Number(n || 0); return n > 7 ? LATE[0] : n >= 3 ? LATE[1] : LATE[2]; }
  function pkSel(k) { return k === 'fu' ? S.fsel : S.sel; }
  function pkAll(k) { return k === 'fu' ? S.ow.follow : S.ow.review; }
  function pkProj(x) { return x.project || 'من غير مشروع'; }
  function pkWho(x) { return x.who || 'من غير مسؤول'; }
  function pkItems(k) {
    var q = fold(S.pk[k].q.trim());
    return pkAll(k).filter(function (x) { return !q || fold(x.title + ' ' + (x.who || '') + ' ' + (x.project || '')).indexOf(q) >= 0; });
  }
  function pkGroups(k) {
    var by = S.pk[k].by, m = {}, order = [];
    pkItems(k).forEach(function (x) {
      var g = by === 'late' ? lateG(x.days_late) : by === 'who' ? pkWho(x) : pkProj(x);
      if (!m[g]) { m[g] = []; order.push(g); }
      m[g].push(x);
    });
    var G = order.map(function (g) { return [g, m[g]]; });
    if (by === 'late') G.sort(function (a, b) { return LATE.indexOf(a[0]) - LATE.indexOf(b[0]); });
    else G.sort(function (a, b) { return b[1].length - a[1].length; });
    return G;
  }
  function pkOn(list, sel) { return list.filter(function (x) { return sel[x.id]; }).length; }
  function tri(list, sel) { var n = pkOn(list, sel); return n === 0 ? 'none' : n === list.length ? 'all' : 'some'; }
  function pkSet(list, sel) { var on = tri(list, sel) !== 'all'; list.forEach(function (x) { if (on) sel[x.id] = true; else delete sel[x.id]; }); }
  function pickList(k) {
    var sel = pkSel(k), P = S.pk[k], vis = pkItems(k), st = tri(vis, sel), total = pkAll(k).length;
    var h = '<div class="sia-pbar"><label class="sia-pall"><input type="checkbox" data-sia-pall="' + k + '" data-sia-tri="' + st + '"' + (st === 'all' && vis.length ? ' checked' : '') + '><span>اختار الكل' + (P.q ? ' (اللي ظاهرين)' : '') + '</span></label>' +
      '<small class="sia-pcount">' + num(cnt(sel)) + ' من ' + num(total) + ' مختارين</small></div>' +
      '<div class="sia-gby"><span>صنّف حسب</span>' + BY[k].map(function (b) { return '<button type="button" data-sia-gby="' + k + ':' + b[0] + '" aria-pressed="' + (P.by === b[0]) + '">' + esc(b[1]) + '</button>'; }).join('') + '</div>' +
      '<input class="sia-psq" type="search" data-sia-pq="' + k + '" aria-label="دوّر في المهام" placeholder="دوّر بالمهمة أو الاسم" value="' + esc(P.q) + '">' +
      '<div class="sia-ol sia-pk" data-sia-pk>';
    if (!vis.length) h += '<p class="sia-empty">مفيش مهمة بالاسم ده.</p>';
    pkGroups(k).forEach(function (G) {
      var g = G[0], list = G[1], t = tri(list, sel), n = pkOn(list, sel), op = !!P.open[g] || !!P.q;
      h += '<div class="sia-og' + (op ? ' sia-op' : '') + '"><div class="sia-ogh"><input type="checkbox" aria-label="اختار ' + esc(g) + ' كلها" data-sia-pg="' + k + '" data-sia-g="' + esc(g) + '" data-sia-tri="' + t + '"' + (t === 'all' ? ' checked' : '') + '>' +
        '<button type="button" class="sia-ogt" data-sia-pt="' + k + '" data-sia-g="' + esc(g) + '" aria-expanded="' + op + '"><b>' + esc(g) + '</b><span class="sia-ogn">' + (n ? num(n) + ' من ' : '') + num(list.length) + '</span><span class="sia-chev" aria-hidden="true">‹</span></button></div>';
      if (op) h += '<div class="sia-ogb">' + list.map(function (x) {
        return '<label class="sia-oi"><input type="checkbox" data-sia-it="' + k + '" data-sia-id="' + esc(x.id) + '"' + (sel[x.id] ? ' checked' : '') + '><span><b>' + esc(x.title) + '</b><small>' +
          (k === 'fu' ? esc(pkWho(x)) + ' · متأخرة ' + days(x.days_late) + (x.project ? ' · ' + esc(x.project) : '')
            : esc(x.who || '') + ' سلّمها ' + esc(dateTxt(x.sent_at)) + (x.project ? ' · ' + esc(x.project) : '')) + '</small></span></label>';
      }).join('') + '</div>';
      h += '</div>';
    });
    return h + '</div>';
  }
  function pkGroup(k, g) { var f = pkGroups(k).filter(function (G) { return G[0] === g; })[0]; return f ? f[1] : []; }
  function owner() {
    setMode('blue');
    var O = S.ow, tabs = [['ap', 'مهام للاعتماد', O.review.length], ['fu', 'متابعة الناس', O.follow.length]];
    if (S.me.can_content) tabs.push(['ct', 'المحتوى', O.content.length]);
    var h = '<div class="sia-hi">أهلاً ' + esc(myName()) + '</div><p class="sia-q">' + (O.review.length + O.follow.length + O.content.length ? 'فيه حاجات واقفة عليك، وأنا أقدر أخلّصها معاك.' : 'مفيش حاجة واقفة عليك دلوقتي.') + '</p>' +
      '<div class="sia-otabs" role="tablist">' + tabs.map(function (t) { return '<button type="button" role="tab" data-sia-ot="' + t[0] + '" aria-pressed="' + (S.otab === t[0]) + '">' + esc(t[1]) + ' <span>' + num(t[2]) + '</span></button>'; }).join('') + '</div>';
    if (S.otab === 'ap') {
      var n = cnt(S.sel);
      h += O.review.length ? pickList('ap') +
        '<div class="sia-row2"><button type="button" class="sia-go" data-sia-apall' + (n ? '' : ' disabled') + '>اعتمد واقفل المختار (' + num(n) + ')</button><button type="button" class="sia-ed" data-sia-retall' + (n ? '' : ' disabled') + '>رجّعهم للتعديل</button></div>' : '<p class="sia-empty">مفيش مهام مستنية اعتمادك.</p>';
    } else if (S.otab === 'fu') {
      var f = cnt(S.fsel);
      h += O.follow.length ? pickList('fu') +
        '<div class="sia-say"><textarea data-sia-ftx rows="2" maxlength="1000" aria-label="المتابعة" placeholder="قولّي أقولهم إيه، أو سيبها وأنا أكتب متابعة مهذبة">' + esc(S.ftxt) + '</textarea>' + mic() + '</div>' +
        '<button type="button" class="sia-go" data-sia-fu' + (f ? '' : ' disabled') + '>ابعت المتابعة (' + num(f) + ')</button>' : '<p class="sia-empty">مفيش مهام متأخرة عند حد.</p>';
    } else {
      h += O.content.length ? '<div class="sia-ol">' + O.content.map(function (x, j) {
        var fin = x.stage === 'final_approval';
        return '<div class="sia-oi sia-ct"><span><b>' + esc(x.title || 'من غير عنوان') + '</b><small>' + esc(x.brand || '') + ' · ' + (fin ? 'في الاعتماد النهائي' : 'اعتماد أولي') + (fin && !x.has_design ? ' · لسه مفيش تصميم' : '') + ' · ' + esc(dateTxt(x.updated_at)) + '</small></span>' +
          '<div class="sia-cb"><button type="button" data-sia-copen="' + j + '">افتحها</button><button type="button" data-sia-cans="' + j + '">ردّ عليه</button>' + (fin && x.has_design ? '<button type="button" class="sia-pri" data-sia-cap="' + j + '">اعتمدها</button>' : '') + '</div></div>';
      }).join('') + '</div>' : '<p class="sia-empty">مفيش محتوى مستني اعتمادك.</p>';
    }
    h += '<div class="sia-later"><button type="button" data-sia-later>فكّرني بعد ساعة</button></div>';
    var keep = S.card && S.card.querySelector('[data-sia-pk]'), top = keep ? keep.scrollTop : 0, ctop = S.card ? S.card.scrollTop : 0;
    paint(h);
    S.card.querySelectorAll('[data-sia-tri]').forEach(function (c) { c.indeterminate = c.getAttribute('data-sia-tri') === 'some'; });
    var nk = S.card.querySelector('[data-sia-pk]'); if (nk && keep) nk.scrollTop = top;
    if (keep) S.card.scrollTop = ctop;
  }
  function ownerConfirm(kind) {
    var O = S.ow, list = kind === 'fu' ? O.follow.filter(function (x) { return S.fsel[x.id]; }) : O.review.filter(function (x) { return S.sel[x.id]; });
    var msg = kind === 'ap' ? 'هعتمد المهام دي وأقفلها:' : kind === 'ret' ? 'هرجّع المهام دي لأصحابها للتعديل:' : 'هبعت المتابعة دي على المهام دي:';
    var body = kind === 'fu' ? (S.ftxt.trim() || 'المهمة دي متأخرة، إيه الأخبار؟ محتاج تحديث النهارده.') : '';
    var gs = {}, go = []; list.forEach(function (x) { var g = pkProj(x); if (!gs[g]) { gs[g] = 0; go.push(g); } gs[g]++; });
    paint('<p class="sia-q">' + msg.replace(':', '') + ' (' + num(list.length) + '):</p><div class="sia-prev"><div class="sia-psum">' + go.map(function (g) { return '<span>' + esc(g) + ' <b>' + num(gs[g]) + '</b></span>'; }).join('') + '</div>' +
      '<div class="sia-plist">' + list.map(function (x) { return '• ' + esc(x.title) + ' · ' + esc(x.who || ''); }).join('<br>') + '</div>' + (body ? '<br>«' + esc(body) + '»' : '') + '<small>هتتسجل باسمك، ومكتوب إن سيا سجّلتها بطلبك</small></div>' +
      (kind === 'ret' ? '<div class="sia-say"><textarea data-sia-rnote rows="2" maxlength="1000" aria-label="المطلوب تعديله" placeholder="قولّهم يعدّلوا إيه"></textarea>' + mic() + '</div>' : '') +
      '<div class="sia-row2"><button type="button" class="sia-go" data-sia-odo="' + kind + '"' + (kind === 'ret' ? ' disabled' : '') + '>' + (kind === 'fu' ? 'ابعت' : 'أكّد') + '</button><button type="button" class="sia-ed" data-sia-oback>رجوع</button></div>', owner);
  }
  function seq(ids, fn) {
    var ok = [], bad = [];
    return ids.reduce(function (p, id) { return p.then(function () { return fn(id).then(function () { ok.push(id); }, function (e) { bad.push(e && e.message || 'خطأ'); }); }); }, Promise.resolve()).then(function () { return { ok: ok, bad: bad }; });
  }
  function ownerDo(kind, btn) {
    var Db = w.SSMPDDb, O = S.ow;
    var ids = kind === 'fu' ? O.follow.filter(function (x) { return S.fsel[x.id]; }).map(function (x) { return x.id; }) : O.review.filter(function (x) { return S.sel[x.id]; }).map(function (x) { return x.id; });
    var note = kind === 'ret' ? (S.card.querySelector('[data-sia-rnote]') || {}).value || '' : '';
    var body = (S.ftxt.trim() || 'المهمة دي متأخرة، إيه الأخبار؟ محتاج تحديث النهارده.') + '\n(سجّلتها سيا بطلبي)';
    busy(btn, true);
    seq(ids, function (id) {
      if (kind === 'fu') return Db.taskAddComment(id, body, []);
      return Db.taskReview(id, kind === 'ap', kind === 'ret' ? note.trim() + '\n(سجّلتها سيا بطلبي)' : '');
    }).then(function (r) {
      S.pk.ap.q = ''; S.pk.fu.q = '';
      if (kind === 'fu') { r.ok.forEach(function (id) { delete S.fsel[id]; }); S.ftxt = ''; }
      else { O.review = O.review.filter(function (x) { return r.ok.indexOf(x.id) < 0; }); r.ok.forEach(function (id) { delete S.sel[id]; }); }
      var head = r.ok.length ? (kind === 'ap' ? 'اتعتمدوا واتقفلوا' : kind === 'ret' ? 'رجعوا لأصحابهم للتعديل' : 'المتابعة اتبعتت') + ' (' + num(r.ok.length) + ')، وأصحابها وصلهم إشعار.' : 'ما اتنفذش حاجة.';
      paint(doneCard(head, r.bad.length ? num(r.bad.length) + ' ما نفعوش: ' + r.bad[0] : '', '<button type="button" class="sia-go" data-sia-oback>كمّل الباقي</button>'), owner);
    });
  }
  function contentOpen() { close(); if (w.SSMPDApp && w.SSMPDApp.switchTab) w.SSMPDApp.switchTab('review'); else { var b = d.querySelector('[data-tab="review"]'); if (b) b.click(); } }
  function contentApprove(j, btn) {
    var x = S.ow.content[j], me = admin(), Db = w.SSMPDDb; busy(btn, true);
    Db.updateContentItem(x.id, { stage: 'ready_to_publish' }).then(function () {
      Db.logActivity({ content_id: x.id, actor_id: me.id, action: 'اعتماد نهائي', from_stage: 'final_approval', to_stage: 'ready_to_publish' }).catch(function () {});
      S.ow.content.splice(j, 1);
      paint(doneCard('اتعتمدت، وبقت جاهزة للنشر.', '', '<button type="button" class="sia-go" data-sia-oback>كمّل الباقي</button>'), owner);
    }).catch(function (e) { busy(btn, false); flash(e); });
  }
  function contentReply(j, btn) {
    var x = S.ow.content[j], me = admin(), t = ((S.card.querySelector('[data-sia-creply]') || {}).value || '').trim();
    if (!t) return flash('اكتب الرد الأول');
    busy(btn, true);
    w.SSMPDDb.addComment({ content_id: x.id, author_id: me.id, body: t, status: 'pending' }).then(function () {
      paint(doneCard('الرد اتكتب على «' + (x.title || '') + '».', '', '<button type="button" class="sia-go" data-sia-oback>كمّل الباقي</button>'), owner);
    }).catch(function (e) { busy(btn, false); flash(e); });
  }

  /* ---------- العصفورة (للمديرين) ---------- */
  function pLines(p) {
    var L = [];
    if (p.late_today > 0) L.push([num(p.late_today) + ' دقيقة تأخير النهارده', p.first_in_today ? 'بصمة الدخول ' + timeTxt(p.first_in_today) : '']);
    if (p.no_punch_days >= 2) L.push(p.no_punch_days >= 30 ? ['ما بصمش من أكتر من 30 يوم', ''] : ['بقاله ' + days(p.no_punch_days) + ' ما بصمش', p.last_punch ? 'آخر بصمة ' + dateTxt(p.last_punch) + ' ' + timeTxt(p.last_punch) : '']);
    if (p.absent_days > 0) L.push(['غاب ' + days(p.absent_days) + ' آخر 7 أيام', 'من غير إذن']);
    if (p.late_days > 0 && !(p.late_today > 0 && p.late_days === 1)) L.push(['اتأخر ' + times(p.late_days) + ' آخر 7 أيام', '']);
    if (p.mistakes > 0) L.push([num(p.mistakes) + ' أخطاء اتسجلت عليه آخر 30 يوم', 'من شاشة تصحيح الأخطاء في الحسابات']);
    if (p.overdue > 0) L.push(['مطنّش ' + num(p.overdue) + ' مهام متأخرة', p.oldest_days ? 'أقدمهم متأخرة ' + days(p.oldest_days) : '']);
    if (p.ignored > 0) L.push(['الجني سأله ' + times(p.ignored) + ' وما ردّش', p.ignored_at ? 'آخر مرة ' + dateTxt(p.ignored_at) : '']);
    if (p.red_reply) L.push(['ردّ على الأحمر: «' + p.red_reply + '»', p.red_reply_at ? dateTxt(p.red_reply_at) : '']);
    return L;
  }
  function fold(v) { return String(v || '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').toLowerCase(); }
  function filterBird() {
    var q = fold(S.bq.trim()), n = 0;
    S.card.querySelectorAll('[data-sia-gi]').forEach(function (el) { var hit = !q || fold(el.getAttribute('data-sia-gi')).indexOf(q) >= 0; el.hidden = !hit; if (hit) n++; });
    var e = S.card.querySelector('[data-sia-gnone]'); if (e) e.hidden = n > 0;
  }
  function birdLoad() {
    setMode('bird'); paint('<p class="sia-q">العصفورة بتلم الأخبار…</p>');
    return rpc('sia_bird_report').then(function (r) { S.bird = r || { people: [], sent: [] }; bird(); }).catch(function (e) { paint(err(e)); });
  }
  function bird() {
    var B = S.bird, ppl = B.people || [], all = B.scope === 'all', sent = B.sent || [];
    setMode('bird');
    var h = '<div class="sia-hi">' + esc(myName()) + ' · ' + (all ? 'عن كل الموظفين' : 'عن فريقك بس') + ' · محدش غير المديرين يشوف الكلام ده</div>' +
      '<p class="sia-q">' + (ppl.length ? 'بص بقى، أنا مش فتّانة، أنا بس بحب الحق. عندي أخبار عن ' + num(ppl.length) + (ppl.length > 10 ? ' موظف' : ppl.length > 2 ? ' موظفين' : ppl.length === 2 ? '' : ' موظف') + ':' : 'مفيش أخبار وحشة النهارده، الكل ماشي كويس.') + '</p>';
    if (ppl.length > 5) h += '<input class="sia-search" type="search" data-sia-bq aria-label="دوّر على موظف" placeholder="دوّر بالاسم" value="' + esc(S.bq) + '">';
    h += '<div class="sia-gs">' + ppl.map(function (p, j) {
      var L = pLines(p), main = L[0] || ['', ''];
      return '<div class="sia-gi" data-sia-gi="' + esc(p.name) + '"><span class="sia-av">' + esc(String(first(p.name)).charAt(0)) + '</span><span><b>' + esc(p.name) + ': ' + esc(main[0]) + '</b>' + (main[1] ? '<small>' + esc(main[1]) + '</small>' : '') +
        '<span class="sia-more" data-sia-more="' + j + '" hidden>' + L.slice(1).map(function (x) { return '<small>• ' + esc(x[0]) + (x[1] ? ' (' + esc(x[1]) + ')' : '') + '</small>'; }).join('') + '</span>' +
        '<span class="sia-gb">' + (L.length > 1 ? '<button type="button" data-sia-gd="' + j + '">التفاصيل (' + num(L.length - 1) + ')</button>' : '') +
        (p.admin_id ? '<button type="button" class="sia-rd" data-sia-gr="' + j + '">ابعت له الأحمر</button><button type="button" data-sia-gm="' + j + '">ابعت له العصفورة</button>' : '<small class="sia-nd">ماعندوش حساب على اللوحة، فمش هيشوف رسايل</small>') + '</span></span></div>';
    }).join('') + '<p class="sia-empty" data-sia-gnone hidden>مفيش اسم كده.</p></div>';
    if (sent.length) h += '<details class="sia-sent"><summary>اللي بعتّه الأسبوع ده (' + num(sent.length) + ')</summary>' + sent.map(function (x) {
      return '<div class="sia-si"><b>' + esc(x.to || '') + '</b> · ' + (x.tone === 'red' ? 'الجني الأحمر' : '«' + esc(x.body) + '»') + '<small>' + (x.seen_at ? 'شافها ' + esc(dateTxt(x.seen_at)) + (x.reply ? ' وردّ: «' + esc(x.reply) + '»' : '') : 'لسه ما شافهاش') + '</small></div>';
    }).join('') + '</details>';
    h += '<div class="sia-fine">كل سطر من البصمة والمهام والأخطاء على اللوحة. العصفورة بتحكي بس، والقرار عندك.</div>';
    paint(h);
    if (S.bq) filterBird();
  }
  function birdPick(j) {
    var p = S.bird.people[j];
    paint('<p class="sia-q">أقول لـ' + esc(p.name) + ' إيه؟</p>' + [['good', 'كلام حلو', 'g'], ['strict', 'كلام شديد', 'b']].map(function (c) {
      return '<div class="sia-bh sia-' + c[2] + '">' + c[1] + '</div><div class="sia-gs">' + BM.map(function (m, k) { return m[0] !== c[0] ? '' : '<button type="button" class="sia-oi sia-bm" data-sia-bm="' + k + '" data-sia-to="' + j + '"><span><b>' + esc(m[1]) + '</b><small>«' + esc(m[2]) + '»</small></span></button>'; }).join('') + '</div>';
    }).join('') + '<div class="sia-say"><textarea data-sia-btx rows="2" maxlength="500" aria-label="كلامك" placeholder="أو اكتب كلامك انت"></textarea>' + mic() + '</div>' +
      '<button type="button" class="sia-go" data-sia-bm="c" data-sia-to="' + j + '">ابعت كلامي</button>', bird);
  }
  function birdPreview(j, k) {
    var p = S.bird.people[j], custom = k === 'c', t = custom ? ((S.card.querySelector('[data-sia-btx]') || {}).value || '').trim() : BM[+k][2];
    if (custom && t.length < 2) return flash('اكتب الرسالة الأول');
    S.pending = { to: p.admin_id, tone: custom ? 'custom' : BM[+k][0], body: t, name: p.name };
    paint('<p class="sia-q">العصفورة هتطلع لـ' + esc(p.name) + ' أول ما يفتح اللوحة وتقوله:</p><div class="sia-prev">«' + esc(t) + '»<small>من المدير، والعصفورة بس بتوصّل (اسمك مش هيظهر)</small></div>' +
      '<div class="sia-row2"><button type="button" class="sia-go" data-sia-bsend>ابعتها</button><button type="button" class="sia-ed" data-sia-gm="' + j + '">غيّر</button></div>', function () { birdPick(j); });
  }
  function redConfirm(j) {
    var p = S.bird.people[j]; S.pending = { to: p.admin_id, tone: 'red', body: null, name: p.name };
    paint('<p class="sia-q">الجني الأحمر هيطلع لـ' + esc(p.name) + ' أول ما يفتح اللوحة، ويقوله أرقامه بالأدب.</p><div class="sia-prev">هيشوف التأخير والغياب والمهام والأخطاء بتاعته هو بس.<small>ردّه هيوصلك هنا في العصفورة</small></div>' +
      '<div class="sia-row2"><button type="button" class="sia-go sia-redgo" data-sia-bsend>ابعته</button><button type="button" class="sia-ed" data-sia-gback>رجوع</button></div>', bird);
  }
  function birdSend(btn) {
    var x = S.pending; if (!x) return; busy(btn, true);
    rpc('sia_bird_send', { p_to: x.to, p_tone: x.tone, p_body: x.body }).then(function () {
      S.pending = null;
      paint(doneCard(x.tone === 'red' ? 'تمام، الجني الأحمر هيطلع لـ' + x.name + ' أول ما يفتح اللوحة.' : 'العصفورة طارت بالرسالة لـ' + x.name + '.', x.tone === 'red' ? 'وهيوصلك ردّه.' : 'هتعرف لما يشوفها.', '<button type="button" class="sia-go" data-sia-gback>رجوع للعصفورة</button>'));
    }).catch(function (e) { busy(btn, false); flash(e); });
  }

  /* ---------- clicks ---------- */
  function onClick(e) {
    var t = e.target, b = t.closest('button,input');
    if (!b) return;
    var a = function (n) { return b.hasAttribute('data-sia-' + n) ? b.getAttribute('data-sia-' + n) : null; };
    if (a('close') !== null) return close();
    if (a('back') !== null) return S.back && S.back();
    if (a('mic') !== null) return listen(b);
    if (a('q') !== null) { S.pick = a('q'); S.card.querySelectorAll('[data-sia-q]').forEach(function (x) { x.setAttribute('aria-pressed', x === b); }); var go = S.card.querySelector('[data-sia-next]'); if (go) go.disabled = !canNext(); if (S.pick === 'reply') { var tx = S.card.querySelector('[data-sia-tx]'); if (tx) tx.focus(); } return; }
    if (a('next') !== null) return canNext() && confirmBlue();
    if (a('edit') !== null) return blue();
    if (a('save') !== null) return saveBlue(b);
    if (a('more') !== null) { S.pick = null; S.txt = ''; return blue(); }
    if (a('later') !== null) { var tk = S.mode === 'blue' && !S.ow && (S.me.tasks || [])[S.i]; if (tk) log('later', tk.id); else log('later'); snooze(); return close(); }
    if (a('open') !== null) { var id = a('open'); close(); if (w.SSMPDOpenTask) w.SSMPDOpenTask(id); return; }
    if (a('mytasks') !== null) { close(); var nav = d.querySelector('[data-goto="tasks"],[data-tab="tasks"]'); if (nav) nav.click(); return; }
    if (a('rq') !== null) {
      var k = a('rq');
      if (k === 'ok') return redAck('حاضر، هظبط', b);
      if (k === 'why') { S.card.querySelector('[data-sia-why]').hidden = false; S.card.querySelector('[data-sia-why-tx]').focus(); return; }
      var det = S.card.querySelector('[data-sia-detail]'); det.hidden = !det.hidden; return;
    }
    if (a('sendwhy') !== null) { var w2 = S.card.querySelector('[data-sia-why-tx]').value.trim(); if (!w2) return flash('اكتب عذرك الأول'); return redAck(w2, b); }
    if (a('bseen') !== null) return birdSeen(a('bseen'), b);
    if (a('bseen-tx') !== null) { var r = S.card.querySelector('[data-sia-breply]').value.trim(); if (!r) return flash('اكتب ردّك الأول'); return birdSeen(r, b); }
    if (a('ot') !== null) { S.otab = a('ot'); return owner(); }
    if (a('it') !== null) { var ps = pkSel(a('it')); if (b.checked) ps[a('id')] = true; else delete ps[a('id')]; return owner(); }
    if (a('pall') !== null) { pkSet(pkItems(a('pall')), pkSel(a('pall'))); return owner(); }
    if (a('pg') !== null) { pkSet(pkGroup(a('pg'), a('g')), pkSel(a('pg'))); return owner(); }
    if (a('pt') !== null) { var po = S.pk[a('pt')].open; po[a('g')] = !po[a('g')]; return owner(); }
    if (a('gby') !== null) { var gb = a('gby').split(':'); S.pk[gb[0]].by = gb[1]; S.pk[gb[0]].open = {}; return owner(); }
    if (a('apall') !== null) return ownerConfirm('ap');
    if (a('retall') !== null) return ownerConfirm('ret');
    if (a('fu') !== null) return ownerConfirm('fu');
    if (a('oback') !== null) return owner();
    if (a('odo') !== null) return ownerDo(a('odo'), b);
    if (a('copen') !== null) return contentOpen();
    if (a('cap') !== null) { var j = +a('cap'), x = S.ow.content[j]; return paint('<p class="sia-q">أعتمد «' + esc(x.title) + '» اعتماد نهائي؟</p><div class="sia-prev">' + esc(x.brand || '') + ' · في الاعتماد النهائي<small>بعد الاعتماد بتبقى جاهزة للنشر، وبتكمّل في مراحلها العادية</small></div><div class="sia-row2"><button type="button" class="sia-go" data-sia-cdone="' + j + '">اعتمدها</button><button type="button" class="sia-ed" data-sia-oback>رجوع</button></div>', owner); }
    if (a('cdone') !== null) return contentApprove(+a('cdone'), b);
    if (a('cans') !== null) { var c = +a('cans'), y = S.ow.content[c]; return paint('<p class="sia-q">قولّي أرد على «' + esc(y.title) + '» بإيه:</p><div class="sia-say"><textarea data-sia-creply rows="2" maxlength="1000" aria-label="الرد" placeholder="مثلًا: حط السعر القديم مشطوب والجديد بالبرتقالي"></textarea>' + mic() + '</div><div class="sia-row2"><button type="button" class="sia-go" data-sia-csend="' + c + '">ابعت الرد</button><button type="button" class="sia-ed" data-sia-oback>رجوع</button></div>', owner); }
    if (a('csend') !== null) return contentReply(+a('csend'), b);
    if (a('gd') !== null) { var m = S.card.querySelector('[data-sia-more="' + a('gd') + '"]'); if (m) m.hidden = !m.hidden; return; }
    if (a('gr') !== null) return redConfirm(+a('gr'));
    if (a('gm') !== null) return birdPick(+a('gm'));
    if (a('bm') !== null) return birdPreview(+a('to'), a('bm'));
    if (a('bsend') !== null) return birdSend(b);
    if (a('gback') !== null) return birdLoad();
  }
  function listen(btn) {
    var C = SR(), box = btn.parentNode.querySelector('textarea'); if (!C || !box) return;
    try {
      var r = new C(); r.lang = 'ar-EG'; r.interimResults = false; btn.classList.add('sia-on');
      r.onresult = function (ev) { box.value = (box.value ? box.value + ' ' : '') + ev.results[0][0].transcript; box.dispatchEvent(new w.Event('input', { bubbles: true })); };
      r.onend = function () { btn.classList.remove('sia-on'); box.focus(); };
      r.start();
    } catch (e) { btn.classList.remove('sia-on'); }
  }

  /* ---------- when it shows up by itself ---------- */
  function snooze() { lsSet('snooze', Date.now() + 36e5); clearTimeout(S.timer); S.timer = setTimeout(function () { load(true); }, 36e5 + 2000); }
  function dueToday() {
    var sn = Number(lsGet('snooze') || 0);
    if (sn && sn > Date.now()) return false;
    if (sn) { lsSet('snooze', null); return true; }
    return lsGet('day') !== today();
  }
  function redDue() { return !S.me.is_owner && notable(S.me.stern) && Date.now() - Number(lsGet('red') || 0) > 6.5 * DAY; }
  function auto() {
    var m = S.me;
    if (m.red) return red();
    if (S.inbox.length) return inbox();
    if (redDue()) return red();
    if (!dueToday()) return;
    if (m.is_owner) return ownerLoad(true).then(function (shown) { if (shown) lsSet('day', today()); }).catch(function () {});
    if ((m.tasks || []).length) { lsSet('day', today()); S.i = 0; S.pick = null; S.txt = ''; return blue(); }
  }

  /* ---------- buttons on the dock ---------- */
  function refreshFabs() {
    var m = S.me; if (!m) return;
    var has = (m.tasks || []).length > 0 || m.is_owner || S.inbox.length > 0;
    if (has && !S.fab) {
      S.fab = d.createElement('button'); S.fab.type = 'button'; S.fab.className = 'sia-fab'; S.fab.setAttribute('data-sia-fab', '');
      S.fab.setAttribute('aria-label', m.is_owner ? 'سيا — الحاجات الواقفة عليك' : 'سيا — مهامك المتأخرة');
      S.fab.innerHTML = ICON.genie + '<span class="fd-badge sia-badge" hidden></span>';
      S.fab.onclick = openGenie; d.body.appendChild(S.fab);
    }
    if (S.fab) {
      S.fab.hidden = !has;
      var bd = S.fab.querySelector('.sia-badge'), n = Number(m.overdue || 0) + S.inbox.length;
      if (bd) { bd.hidden = !n || m.is_owner; bd.textContent = n > 99 ? '99+' : num(n); }
    }
    if (m.can_bird && !S.bfab) {
      S.bfab = d.createElement('button'); S.bfab.type = 'button'; S.bfab.className = 'sia-bfab'; S.bfab.setAttribute('data-sia-bird-fab', '');
      S.bfab.setAttribute('aria-label', 'العصفورة — مين اتأخر ومين غاب'); S.bfab.innerHTML = ICON.bird;
      S.bfab.onclick = function () { S.ow = null; birdLoad(); }; d.body.appendChild(S.bfab);
    }
  }
  function openGenie() {
    var m = S.me; S.ow = null;
    if (m.red) return red();
    if (S.inbox.length) return inbox();
    if (m.is_owner) return ownerLoad(false).catch(function (e) { setMode('blue'); paint(err(e)); });
    S.i = 0; S.pick = null; S.txt = ''; return blue();
  }
  function load(again) {
    var sternAsk = Date.now() - Number(lsGet('red') || 0) > 6.5 * DAY;
    return rpc('sia_me', { p_stern: sternAsk }).then(function (m) {
      if (!m) return;
      S.me = m; S.inbox = (m.inbox || []).filter(function (x) { return x.tone !== 'red'; }); S.i = 0;
      refreshFabs();
      if (!again || (S.pop && S.pop.hidden) || !S.pop) auto();
    }).catch(function () { /* rule 9: the server refused → nothing shows */ });
  }
  function boot(n) {
    var a = admin();
    if (a && a.id) return load(false);
    if ((n || 0) < 60) setTimeout(function () { boot((n || 0) + 1); }, 1000);
  }
  w.SSMPDSia = { load: load, open: openGenie, bird: birdLoad, close: close, _state: S, BM: BM };
  if (!w.__SSMPDSiaNoBoot) { if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', function () { boot(0); }); else boot(0); }
})(window);
