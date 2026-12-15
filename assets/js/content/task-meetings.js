/* «الاجتماعات»: ملخص جيميناي → تشيك ليست بالترتيب + مهام لكل واحد (owner 2026-12-15 «ابدأ التنفيذ», help 'meetings-gemini-checklist').
   - المدير (السوبر أدمن / المدير العام) يحط لينك ملخص جيميناي (أو يلصق نصه) → «الخطوات التالية» تبقى خطوات بالترتيب، و«القرارات»
     تبقى «اتفقنا على» و«محتاجة نقاش تاني».
   - كل خطوة عليها اسم ([Zina]) بتتربط بحساب على اللوحة، والمدير يقدر يغيّره، والاسم ده بيتفتكر للاجتماع الجاي.
   - «ابعت المهام» بيعمل مهمة لكل واحد في «المهام» بنفس الطريقة المعتادة (بيوصله إشعار، والمتابعة في المهام).
   - الخطوة بتتقفل لما مهمتها تخلص، أو لما المدير يعلّم عليها (الخطوات اللي مش على حد بعينه). لما كله يخلص:
     «الاجتماع ده كل تفاصيله اكتملت ✓».
   Server: meeting_* RPCs (supabase/migrations/20261215300000_meetings_notes_checklist.sql) + edge function meeting-notes (read the doc).
   Rule 9: nothing shows unless the server answers; employees never see this screen (their tasks are in «المهام»). */
(function (w) {
  'use strict';
  var d = w.document, DAY = 864e5;
  var S = { pop: null, view: 'list', list: [], q: '', g: null, cur: null, people: [], busy: false, err: '', note: '', pick: null, sure: '', due: '', confirm: false, link: '', text: '' };
  var X = {}; /* part 2 (task-meetings-plan.js): upcoming meetings, schedule form, follow-up */
  var ST = { todo: 'لسه ما بدأتش', in_progress: 'شغالة', review: 'مستنية مراجعة', revision: 'راجعة للتعديل', done: 'خلصت', blocked: 'واقفة', cancelled: 'اتلغت' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function isMgr() { var a = admin(), R = w.SSMPDRoles; return !!(a && R && R.hasAnyRole && R.hasAnyRole(a, ['general_manager', 'super_admin'])); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? c.rpc(n, a || {}).then(function (r) { if (r.error) throw new Error(r.error.message || 'خطأ'); return r.data; }) : Promise.reject(new Error('مفيش اتصال')); }
  function fn(body) {
    var c = client(); if (!c || !c.functions) return Promise.reject(new Error('مفيش اتصال'));
    return c.functions.invoke('meeting-notes', { body: body }).then(function (r) {
      if (r.error) { var b = r.error.context; return Promise.resolve(b && b.json ? b.json().catch(function () { return null; }) : null).then(function (j) { var e = new Error(j && j.error || 'السيرفر ما ردّش'); e.need_link = !!(j && j.need_link); throw e; }); }
      if (r.data && r.data.error) throw new Error(r.data.error);
      return r.data;
    });
  }
  function num(n) { return Number(n || 0).toLocaleString('ar-EG-u-nu-latn'); }
  function dateTxt(v) { try { return new Date(v).toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }
  function dayISO(t) { try { return new Date(t).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); } catch (e) { return new Date(t).toISOString().slice(0, 10); } }
  function toast(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m); }

  /* ---------- the Gemini notes → {title, held_at, summary, steps, agreed, pending} (pure; tests/meetings-parse.cjs) ---------- */
  var HEAD = {
    summary: ['ملخّص', 'ملخص', 'الملخص', 'summary'],
    decisions: ['القرارات', 'قرارات', 'decisions'],
    pending: ['تتطلب مناقشة إضافية', 'تحتاج مناقشة إضافية', 'محتاجة نقاش تاني', 'needs further discussion', 'requires further discussion', 'open questions'],
    agreed: ['تم التوافق', 'تم الاتفاق', 'اتفقنا على', 'aligned', 'agreed', 'agreed upon'],
    steps: ['الخطوات التالية', 'الخطوات التالية المقترحة', 'الخطوات المقترحة التالية', 'الخطوات المقترحة', 'next steps', 'suggested next steps', 'action items'],
    details: ['التفاصيل', 'details']
  };
  var END = /^(يجب مراجعة الملاحظات|يُرجى|يرجى تقديم|you should review gemini|please provide feedback|review gemini'?s notes)/i;
  var MONTHS = { 'يناير': 1, 'فبراير': 2, 'مارس': 3, 'أبريل': 4, 'ابريل': 4, 'إبريل': 4, 'مايو': 5, 'يونيو': 6, 'يوليو': 7, 'أغسطس': 8, 'اغسطس': 8, 'سبتمبر': 9,
    'أكتوبر': 10, 'اكتوبر': 10, 'نوفمبر': 11, 'ديسمبر': 12, jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
  function latin(s) { return String(s || '').replace(/[٠-٩]/g, function (c) { return String(c.charCodeAt(0) - 0x660); }).replace(/[۰-۹]/g, function (c) { return String(c.charCodeAt(0) - 0x6F0); }); }
  function clean(s) { return latin(String(s || '').replace(/[‎‏‪-‮⁦-⁩﻿]/g, '')).replace(/\s+/g, ' ').trim(); }
  function headOf(line) {
    var l = clean(line).replace(/[:：]$/, '').trim().toLowerCase();
    if (!l || l.length > 40) return '';
    for (var k in HEAD) if (HEAD[k].indexOf(l) >= 0) return k;
    return '';
  }
  var BUL = /^(?:[*\-•●▪◦☐□▢✓✔]|\[ ?\]|\d{1,2}[.)-])\s*/;
  function split(t) {
    var i = t.search(/[:：]/);
    if (i > 1 && i <= 140) return { title: t.slice(0, i).trim(), detail: t.slice(i + 1).trim() };
    if (t.length <= 180) return { title: t, detail: '' };
    var cut = t.lastIndexOf(' ', 170); if (cut < 60) cut = 170;
    return { title: t.slice(0, cut).trim() + '…', detail: t };
  }
  function when(txt) {
    var t = clean(txt).toLowerCase(), day = 0, mon = 0, yr = 0, hh = 0, mm = 0, tz = null, m;
    var mk = Object.keys(MONTHS).sort(function (a, b) { return b.length - a.length; }).join('|');
    if ((m = t.match(new RegExp('(\\d{1,2})\\s+(' + mk + ')[a-z]*\\.?,?\\s+(\\d{4})')))) { day = +m[1]; mon = MONTHS[m[2]]; yr = +m[3]; }
    else if ((m = t.match(new RegExp('(' + mk + ')[a-z]*\\.?\\s+(\\d{1,2}),?\\s+(\\d{4})')))) { mon = MONTHS[m[1]]; day = +m[2]; yr = +m[3]; }
    else if ((m = t.match(/(\d{4})[\/-](\d{1,2})[\/-](\d{1,2})/))) { yr = +m[1]; mon = +m[2]; day = +m[3]; }
    if (!yr || !mon || !day || mon > 12 || day > 31) return null;
    if ((m = t.match(/(\d{1,2}):(\d{2})\s*(utc|gmt|eet|cairo)?\s*([+-]\d{1,2}(?::?\d{2})?)?/))) {
      hh = +m[1]; mm = +m[2];
      if (m[3] === 'utc' || m[3] === 'gmt') tz = m[4] ? m[4] : '+00:00';
    }
    var off = tz || '+02:00';
    if (/^[+-]\d{1,2}$/.test(off)) off = off[0] + ('0' + off.slice(1)).slice(-2) + ':00';
    else if (/^[+-]\d{3,4}$/.test(off)) { var r = ('0' + off.slice(1)).slice(-4); off = off[0] + r.slice(0, 2) + ':' + r.slice(2); }
    function p2(n) { return ('0' + n).slice(-2); }
    var iso = yr + '-' + p2(mon) + '-' + p2(day) + 'T' + p2(hh) + ':' + p2(mm) + ':00' + off;
    return isNaN(Date.parse(iso)) ? null : new Date(iso).toISOString();
  }
  function docTitle(name) {
    return clean(name).replace(/\s*[-–—]\s*(ملاحظات بواسطة gemini|notes by gemini|ملاحظات من gemini)\s*$/i, '')
      .replace(/\s*[-–—]\s*\d{4}\/\d{1,2}\/\d{1,2}\s+\d{1,2}:\d{2}.*$/, '').trim();
  }
  function parse(text, opt) {
    opt = opt || {};
    var lines = String(text || '').replace(/^﻿/, '').replace(/\r\n?/g, '\n').split('\n');
    var out = { title: '', held_at: null, summary: '', steps: [], agreed: [], pending: [] };
    var sec = '', sub = '', sum = [], last = null, head = [];
    for (var i = 0; i < lines.length; i++) {
      var raw = lines[i], line = clean(raw);
      if (!line) { last = null; continue; }
      if (/^_{4,}$/.test(line)) { last = null; continue; }
      if (END.test(line)) break;
      var h = headOf(line);
      if (h) {
        if (h === 'pending' || h === 'agreed') { if (sec !== 'decisions') sec = 'decisions'; sub = h; }
        else { sec = h; sub = ''; }
        last = null; continue;
      }
      if (!sec) { if (head.length < 4) head.push(line); continue; }
      var isBul = BUL.test(line), body = line.replace(BUL, '').trim();
      if (sec === 'summary') { sum.push(line); continue; }
      if (sec === 'steps') {
        if (!isBul && last) { last.detail = (last.detail ? last.detail + ' ' : '') + line; continue; }
        var owner = '', m = body.match(/^\[([^\]]{1,80})\]\s*/);
        if (m) { owner = m[1].trim(); body = body.slice(m[0].length).trim(); }
        if (body.length < 2) continue;
        var sp = split(body); last = { title: sp.title, detail: sp.detail, owner: owner }; out.steps.push(last); continue;
      }
      if (sec === 'decisions') {
        if (!isBul && last) { last.detail = (last.detail ? last.detail + ' ' : '') + line; continue; }
        if (body.length < 2) continue;
        var dp = split(body); last = { title: dp.title, detail: dp.detail };
        (sub === 'pending' ? out.pending : out.agreed).push(last); continue;
      }
    }
    out.summary = sum.join('\n').slice(0, 8000);
    var hl = head.filter(function (l) { return /^(اجتماع|meeting)/i.test(l); })[0] || '';
    out.title = docTitle(opt.title || '') || hl || '';
    out.held_at = when(hl) || when(head.join(' ')) || (opt.created ? new Date(opt.created).toISOString() : null);
    if (out.title.length > 200) out.title = out.title.slice(0, 197) + '…';
    return out;
  }

  /* ---------- the panel ---------- */
  function build() {
    if (S.pop) return;
    var p = d.createElement('div'); p.className = 'mtg-pop'; p.hidden = true; p.setAttribute('data-mtg-pop', '');
    p.innerHTML = '<div class="mtg-dim" data-mtg-dim></div><section class="mtg-panel" role="dialog" aria-modal="true" aria-label="الاجتماعات" dir="rtl" data-mtg-panel></section>';
    d.body.appendChild(p); S.pop = p;
    p.querySelector('[data-mtg-dim]').onclick = close;
    var panel = p.querySelector('[data-mtg-panel]');
    panel.addEventListener('click', onClick);
    panel.addEventListener('input', function (e) {
      var t = e.target;
      if (t.matches('[data-mtg-q]')) { S.q = t.value; filter(); }
      if (t.matches('[data-mtg-link]')) S.link = t.value;
      if (t.matches('[data-mtg-text]')) S.text = t.value;
      if (X.input) X.input(t);
    });
    panel.addEventListener('change', function (e) {
      var t = e.target;
      if (t.matches('[data-mtg-due]')) S.due = t.value;
      if (t.matches('[data-mtg-who]')) assign(t.getAttribute('data-mtg-who'), t.value || null);
      if (t.matches('[data-mtg-tick]')) tick(t.getAttribute('data-mtg-tick'), t.checked);
      if (X.change) X.change(t);
    });
    p.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } });
  }
  function panel() { return S.pop.querySelector('[data-mtg-panel]'); }
  function close() { if (!S.pop) return; S.pop.hidden = true; d.documentElement.classList.remove('mtg-open'); }
  function top(title, back) {
    return '<header class="mtg-top">' + (back ? '<button type="button" class="mtg-icon" data-mtg-back aria-label="رجوع">→</button>' : '') +
      '<h2>' + esc(title) + '</h2><button type="button" class="mtg-icon" data-mtg-close aria-label="اقفل">✕</button></header>';
  }
  function msg() { return (S.err ? '<p class="mtg-err" role="alert">' + esc(S.err) + '</p>' : '') + (S.note ? '<p class="mtg-note" role="status">' + esc(S.note) + '</p>' : ''); }
  function paint(html) {
    var pn = panel(), f = d.activeElement && d.activeElement.getAttribute && d.activeElement.getAttribute('data-mtg-q') != null;
    pn.innerHTML = html;
    if (f) { var q = pn.querySelector('[data-mtg-q]'); if (q) { q.focus(); try { q.setSelectionRange(q.value.length, q.value.length); } catch (e) {} } }
  }
  function draw() {
    if (!S.pop || S.pop.hidden) return;
    if (S.view === 'add') return paint(addHtml());
    if (X.view) { var xh = X.view(S.view); if (xh) return paint(xh); }
    if (S.view === 'detail' && S.cur) return paint(S.confirm ? confirmHtml() : detailHtml());
    paint(listHtml());
  }

  function googleLine() {
    var g = S.g; if (!g) return '';
    if (g.linked) return '<p class="mtg-g ok">✓ حساب جوجل مربوط' + (g.email ? ': <bdi>' + esc(g.email) + '</bdi>' : '') + (g.can_link ? ' <button type="button" class="mtg-link-btn" data-mtg-act="unlink">افصل</button>' : '') + '</p>';
    if (g.can_link) return '<p class="mtg-g">عشان اللوحة تقرا لينك جيميناي لوحدها، اربط مرة واحدة حساب جوجل اللي بيتعمل منه الاجتماع (زي حساب الاستقبال). <button type="button" class="btn btn-quiet" data-mtg-act="google">اربط حساب جوجل</button></p>';
    return '<p class="mtg-g">لحد ما المالك يربط حساب جوجل، الصق نص الملخص بدل اللينك.</p>';
  }
  function listHtml() {
    var rows = S.list.map(function (m) {
      var pct = m.steps ? Math.round(100 * m.closed / m.steps) : 0, done = !!m.completed_at;
      return '<button type="button" class="mtg-row' + (done ? ' is-done' : '') + '" data-mtg-open="' + esc(m.id) + '" data-mtg-name="' + esc(m.title) + '">' +
        '<span class="mtg-row-t"><b>' + esc(m.title) + '</b><small>' + esc(dateTxt(m.held_at || m.created_at)) + (m.tasks ? ' · ' + num(m.tasks) + ' مهمة اتبعتت' : '') + '</small></span>' +
        '<span class="mtg-row-p">' + (done ? '<em class="mtg-badge ok">اكتمل ✓</em>' : '<em class="mtg-badge">' + num(m.closed) + ' من ' + num(m.steps) + '</em>') +
        '<i class="mtg-bar"><i style="width:' + pct + '%"></i></i></span></button>';
    }).join('');
    return top('📋 الاجتماعات') + '<div class="mtg-body">' + msg() +
      '<p class="mtg-lead">حط لينك ملخص جيميناي بعد الاجتماع، والخطوات تتحول لتشيك ليست بالترتيب، وكل واحد توصله مهمته.</p>' +
      (X.listTop ? X.listTop() : '') + (X.listTop ? '<h3>ملخصات الاجتماعات</h3>' : '') +
      '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="add">+ ضيف ملخص اجتماع</button>' + googleLine() +
      (S.list.length > 6 ? '<input type="search" class="mtg-input" data-mtg-q placeholder="دوّر باسم الاجتماع" aria-label="دوّر باسم الاجتماع" value="' + esc(S.q) + '">' : '') +
      (S.list.length ? '<div class="mtg-list" data-mtg-list>' + rows + '</div><p class="mtg-empty" data-mtg-none hidden>مفيش اجتماع بالاسم ده</p>' : '<p class="mtg-empty">مفيش اجتماعات لسه.</p>') + '</div>';
  }
  function filter() {
    var q = clean(S.q).toLowerCase(), pn = panel(), n = 0;
    Array.prototype.forEach.call(pn.querySelectorAll('[data-mtg-open]'), function (b) { var hit = !q || clean(b.getAttribute('data-mtg-name')).toLowerCase().indexOf(q) >= 0; b.hidden = !hit; if (hit) n++; });
    var none = pn.querySelector('[data-mtg-none]'); if (none) none.hidden = n > 0;
  }
  function addHtml() {
    var canLink = S.g && S.g.linked;
    return top('ضيف ملخص اجتماع', true) + '<div class="mtg-body">' + msg() +
      '<label class="mtg-lbl" for="mtg-link">لينك ملخص جيميناي</label>' +
      '<input id="mtg-link" type="url" dir="ltr" class="mtg-input" data-mtg-link placeholder="https://docs.google.com/document/d/…" value="' + esc(S.link) + '">' +
      '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="read"' + (S.busy ? ' disabled' : '') + '>' + (S.busy === 'read' ? 'بقرا الملخص…' : 'اقرا الملخص') + '</button>' +
      (canLink ? '' : '<p class="mtg-hint">اللينك بيتقري بعد ما المالك يربط حساب جوجل مرة واحدة. لحد ده الصق النص تحت.</p>') +
      '<div class="mtg-or"><span>أو</span></div>' +
      '<label class="mtg-lbl" for="mtg-text">الصق نص الملخص</label>' +
      '<textarea id="mtg-text" class="mtg-input" rows="7" data-mtg-text placeholder="افتح الملخص، اختار الكل وانسخه، والصقه هنا">' + esc(S.text) + '</textarea>' +
      '<button type="button" class="btn btn-quiet mtg-wide" data-mtg-act="paste"' + (S.busy ? ' disabled' : '') + '>' + (S.busy === 'paste' ? 'بحوّله…' : 'حوّله لتشيك ليست') + '</button></div>';
  }
  function steps() { return (S.cur.items || []).filter(function (i) { return i.kind === 'step'; }); }
  function pending() { return steps().filter(function (s) { return s.assignee_id && !s.task_id && !s.done; }); }
  function whoSelect(s) {
    var o = '<option value="">' + (s.generic ? 'مش على حد بعينه (هعلّم عليها بنفسي)' : 'اختار الموظف') + '</option>' + S.people.map(function (p) {
      return '<option value="' + esc(p.id) + '"' + (p.id === s.assignee_id ? ' selected' : '') + '>' + esc(p.name) + '</option>';
    }).join('');
    return '<select class="mtg-who" data-mtg-who="' + esc(s.id) + '" aria-label="مين المسؤول عن «' + esc(s.title) + '»">' + o + '</select>';
  }
  function stepHtml(s, n, next) {
    var hasTask = !!s.task_id, cls = 'mtg-step' + (s.closed ? ' is-closed' : '') + (next ? ' is-next' : '');
    var box = hasTask ? '<span class="mtg-num" aria-hidden="true">' + (s.closed ? '✓' : num(n)) + '</span>'
      : '<label class="mtg-tick"><input type="checkbox" data-mtg-tick="' + esc(s.id) + '"' + (s.done ? ' checked' : '') + ' aria-label="خلصت «' + esc(s.title) + '»"><span>' + num(n) + '</span></label>';
    var owner = s.owner_label ? '<small class="mtg-own">في الملخص: <bdi>' + esc(s.owner_label) + '</bdi></small>' : '';
    var who = hasTask ? '<span class="mtg-assigned">👤 ' + esc(s.assignee_name || '') + '</span><button type="button" class="mtg-chip st-' + esc(s.task_status || 'todo') + '" data-mtg-task="' + esc(s.task_id) + '">' + esc(ST[s.task_status] || 'افتح المهمة') + ' ←</button>'
      : whoSelect(s) + (S.sure === s.id ? '<button type="button" class="mtg-link-btn danger" data-mtg-rm="' + esc(s.id) + '">أكيد؟ شيلها</button>' : '<button type="button" class="mtg-link-btn" data-mtg-rm="' + esc(s.id) + '">شيل الخطوة</button>');
    return '<li class="' + cls + '">' + box + '<div class="mtg-step-b">' + (next ? '<em class="mtg-now">الخطوة الجاية</em>' : '') + '<b>' + esc(s.title) + '</b>' +
      (s.detail ? '<p>' + esc(s.detail) + '</p>' : '') + owner + '<div class="mtg-step-a">' + who + '</div></div></li>';
  }
  function detailHtml() {
    var m = S.cur, st = steps(), closed = st.filter(function (s) { return s.closed; }).length, nextId = (st.filter(function (s) { return !s.closed; })[0] || {}).id;
    var ag = m.items.filter(function (i) { return i.kind === 'agreed'; }), pe = m.items.filter(function (i) { return i.kind === 'pending'; });
    var waiting = pending().length, noOne = st.filter(function (s) { return !s.assignee_id && !s.task_id && !s.generic; }).length;
    var pct = st.length ? Math.round(100 * closed / st.length) : 0;
    var h = top(m.title, true) + '<div class="mtg-body">' + msg() +
      '<p class="mtg-sub">' + esc(dateTxt(m.held_at || m.created_at)) + (m.created_by_name ? ' · ضافه ' + esc(m.created_by_name) : '') +
      (m.notes_url ? ' · <a href="' + esc(m.notes_url) + '" target="_blank" rel="noopener">افتح ملخص جيميناي</a>' : '') + '</p>' +
      (m.completed_at ? '<div class="mtg-complete" role="status">🎉 الاجتماع ده كل تفاصيله اكتملت ✓</div>' : '') +
      '<div class="mtg-progress"><span>' + num(closed) + ' من ' + num(st.length) + ' خطوات خلصت</span><i class="mtg-bar"><i style="width:' + pct + '%"></i></i></div>';
    if (X.detailExtra) h += X.detailExtra(m);
    if (st.length) h += '<h3>الخطوات بالترتيب</h3><ol class="mtg-steps">' + st.map(function (s, i) { return stepHtml(s, i + 1, s.id === nextId); }).join('') + '</ol>';
    else h += '<p class="mtg-empty">الملخص ده مفيهوش خطوات، فيه قرارات بس.</p>';
    if (waiting) h += '<div class="mtg-send"><label class="mtg-lbl" for="mtg-due">آخر ميعاد للمهام</label><input id="mtg-due" type="date" class="mtg-input" dir="ltr" data-mtg-due value="' + esc(S.due) + '">' +
      '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="send">ابعت المهام (' + num(waiting) + ')</button>' +
      (noOne ? '<p class="mtg-hint">' + num(noOne) + ' خطوة لسه من غير مسؤول، مش هتتبعت لحد ما تختار.</p>' : '') + '</div>';
    if (ag.length) h += '<h3>اتفقنا على</h3><ul class="mtg-dec ok">' + ag.map(function (x) { return '<li><b>' + esc(x.title) + '</b>' + (x.detail ? '<p>' + esc(x.detail) + '</p>' : '') + '</li>'; }).join('') + '</ul>';
    if (pe.length) h += '<h3>محتاجة نقاش تاني</h3><ul class="mtg-dec">' + pe.map(function (x) { return '<li><b>' + esc(x.title) + '</b>' + (x.detail ? '<p>' + esc(x.detail) + '</p>' : '') + '</li>'; }).join('') + '</ul>';
    if (m.summary) h += '<details class="mtg-sum"><summary>الملخص</summary><p>' + esc(m.summary).replace(/\n/g, '<br>') + '</p></details>';
    h += '<div class="mtg-foot">' + (S.sure === 'meeting' ? '<button type="button" class="mtg-link-btn danger" data-mtg-act="remove">أكيد؟ امسح الاجتماع (المهام اللي اتبعتت هتفضل)</button>'
      : '<button type="button" class="mtg-link-btn" data-mtg-act="remove">امسح الاجتماع</button>') + '</div></div>';
    return h;
  }
  function confirmHtml() {
    var list = pending(), byWho = {};
    list.forEach(function (s) { (byWho[s.assignee_name || ''] = byWho[s.assignee_name || ''] || []).push(s.title); });
    var due = S.due ? dateTxt(S.due + 'T12:00:00+02:00') : 'من غير ميعاد';
    return top('ابعت المهام؟', true) + '<div class="mtg-body">' + msg() +
      '<p>هتتعمل ' + num(list.length) + ' مهمة في «المهام» تحت مشروع «اجتماع: ' + esc(S.cur.title) + '»، وكل واحد هيوصله إشعار. آخر ميعاد: ' + esc(due) + '.</p>' +
      '<ul class="mtg-who-list">' + Object.keys(byWho).map(function (k) { return '<li><b>' + esc(k) + '</b><span>' + byWho[k].map(esc).join('، ') + '</span></li>'; }).join('') + '</ul>' +
      '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="send-go"' + (S.busy ? ' disabled' : '') + '>' + (S.busy ? 'ببعت…' : 'ابعت') + '</button>' +
      '<button type="button" class="btn btn-quiet mtg-wide" data-mtg-back>رجوع</button></div>';
  }

  /* ---------- actions ---------- */
  function fail(e) { S.busy = false; S.err = (e && e.message) || 'حصلت مشكلة'; draw(); }
  function loadList() {
    return Promise.all([rpc('meeting_list'), rpc('meeting_google_status').catch(function () { return null; }), X.load ? X.load() : null]).then(function (v) { S.list = v[0] || []; S.g = v[1]; draw(); });
  }
  function openMeeting(id) {
    S.err = ''; S.sure = ''; S.confirm = false;
    return Promise.all([rpc('meeting_detail', { p_id: id }), S.people.length ? S.people : (w.SSMPDDb.taskPeople ? w.SSMPDDb.taskPeople() : rpc('task_people'))]).then(function (v) {
      S.cur = v[0]; S.people = v[1] || []; S.view = 'detail';
      if (!S.due) S.due = dayISO(Date.now() + 3 * DAY);
      if (S.cur.completed_at) rpc('meeting_seen', { p_meeting: id }).catch(function () {});
      draw();
    }).catch(fail);
  }
  function save(notes, extra) {
    var p = Object.assign({}, notes, extra || {});
    if (!p.steps.length && !p.agreed.length && !p.pending.length) throw new Error('مالقيتش «الخطوات التالية» ولا «القرارات» في الملخص ده. اتأكد إنه ملخص جيميناي كامل.');
    return rpc('meeting_import', { p: p }).then(function (r) {
      S.link = ''; S.text = ''; S.busy = false;
      S.note = r.existing ? 'الاجتماع ده متضاف قبل كده، وده هو.' : 'اتحوّل لتشيك ليست. راجع مين المسؤول عن كل خطوة، وبعدين ابعت المهام.';
      return Promise.resolve(X.imported ? X.imported(r.id) : null).then(loadList).then(function () { return openMeeting(r.id); });
    });
  }
  function read() {
    var link = S.link.trim(); S.err = ''; S.note = '';
    if (!link) { S.err = 'حط لينك الملخص الأول'; return draw(); }
    S.busy = 'read'; draw();
    fn({ action: 'read', url: link }).then(function (r) {
      var notes = parse(r.text, { title: r.title, created: r.created });
      return save(notes, { notes_url: link, doc_id: r.doc_id });
    }).catch(fail);
  }
  function paste() {
    S.err = ''; S.note = '';
    if (S.text.trim().length < 20) { S.err = 'الصق نص الملخص كامل الأول'; return draw(); }
    S.busy = 'paste'; draw();
    Promise.resolve().then(function () { return save(parse(S.text), S.link.trim() ? { notes_url: S.link.trim() } : {}); }).catch(fail);
  }
  function assign(item, who) {
    S.err = '';
    rpc('meeting_assign', { p_item: item, p_admin: who }).then(function (r) {
      steps().forEach(function (s) { if (s.id === item) { s.assignee_id = r.assignee_id; s.assignee_name = r.assignee_name; } }); draw();
    }).catch(fail);
  }
  function tick(item, on) {
    S.err = '';
    rpc('meeting_check', { p_item: item, p_done: !!on }).then(function (r) {
      steps().forEach(function (s) { if (s.id === item) { s.done = r.done; s.closed = r.done; } });
      S.cur.completed_at = r.complete ? (S.cur.completed_at || new Date().toISOString()) : null;
      if (r.complete) { toast('الاجتماع ده كل تفاصيله اكتملت ✓'); rpc('meeting_seen', { p_meeting: S.cur.id }).catch(function () {}); }
      draw();
    }).catch(function (e) { fail(e); openMeeting(S.cur.id); });
  }
  function send() {
    S.busy = true; S.err = ''; draw();
    var due = S.due ? new Date(S.due + 'T21:00:00+02:00').toISOString() : null;
    rpc('meeting_send_tasks', { p_meeting: S.cur.id, p_due_at: due }).then(function (r) {
      S.busy = false; S.confirm = false; S.note = 'اتبعت ' + num(r.sent) + ' مهمة. متابعتها هنا وفي «المهام».';
      return openMeeting(S.cur.id);
    }).catch(function (e) { S.confirm = false; fail(e); });
  }
  function onClick(e) {
    var t = e.target.closest('button,a'); if (!t) return;
    if (t.hasAttribute('data-mtg-close')) return close();
    if (X.click && X.click(t)) return;
    if (t.hasAttribute('data-mtg-back')) {
      S.err = ''; S.sure = '';
      if (S.view === 'detail' && S.confirm) { S.confirm = false; return draw(); }
      S.note = ''; S.view = 'list'; S.cur = null; return loadList().catch(fail);
    }
    if (t.hasAttribute('data-mtg-open')) { S.note = ''; return openMeeting(t.getAttribute('data-mtg-open')); }
    if (t.hasAttribute('data-mtg-task')) { var tid = t.getAttribute('data-mtg-task'); close(); if (w.SSMPDOpenTask) w.SSMPDOpenTask(tid); return; }
    if (t.hasAttribute('data-mtg-rm')) {
      var id = t.getAttribute('data-mtg-rm');
      if (S.sure !== id) { S.sure = id; return draw(); }
      S.sure = ''; return rpc('meeting_item_remove', { p_item: id }).then(function () { return openMeeting(S.cur.id); }).catch(fail);
    }
    var a = t.getAttribute('data-mtg-act'); if (!a) return;
    if (a === 'add') { S.view = 'add'; S.err = ''; S.note = ''; return draw(); }
    if (a === 'read') return read();
    if (a === 'paste') return paste();
    if (a === 'send') { S.err = ''; S.confirm = true; return draw(); }
    if (a === 'send-go') return send();
    if (a === 'remove') {
      if (S.sure !== 'meeting') { S.sure = 'meeting'; return draw(); }
      S.sure = ''; return rpc('meeting_remove', { p_meeting: S.cur.id }).then(function (r) {
        S.view = 'list'; S.cur = null; S.note = 'الاجتماع اتمسح' + (r.tasks_kept ? '، و' + num(r.tasks_kept) + ' مهمة فاضلين في «المهام».' : '.'); return loadList();
      }).catch(fail);
    }
    if (a === 'google') return fn({ action: 'auth_url' }).then(function (r) { if (r && r.url) (w.SSMPDNavigate || function (u) { w.location.assign(u); })(r.url); }).catch(fail);
    if (a === 'unlink') return rpc('meeting_google_unlink').then(function () { S.note = 'حساب جوجل اتفصل.'; return loadList(); }).catch(fail);
  }

  function open(id) {
    if (!isMgr()) return Promise.resolve(false);
    build(); S.pop.hidden = false; d.documentElement.classList.add('mtg-open');
    S.view = 'list'; S.err = ''; S.sure = ''; S.confirm = false; S.busy = false;
    paint(top('📋 الاجتماعات') + '<div class="mtg-body"><p class="mtg-empty">بفتح…</p></div>');
    var go = loadList().then(function () { if (id) return openMeeting(id); }).then(function () {
      var c = panel().querySelector('[data-mtg-close]'); if (c && c.focus) try { c.focus({ preventScroll: true }); } catch (e) {}
      return true;
    });
    return go.catch(function (e) { close(); toast(e.message || 'مقدرتش أفتح الاجتماعات'); return false; });
  }

  /* «الاجتماع ده كل تفاصيله اكتملت ✓» once, for the manager who added it */
  function doneNotices() {
    return rpc('meeting_done_unseen').then(function (list) {
      (list || []).slice(0, 3).forEach(function (m) {
        var n = d.createElement('div'); n.className = 'mtg-done'; n.setAttribute('role', 'status'); n.dir = 'rtl';
        n.innerHTML = '<span>🎉 الاجتماع «' + esc(m.title) + '» كل تفاصيله اكتملت ✓</span><button type="button" class="btn btn-quiet" data-open>افتحه</button><button type="button" class="mtg-icon" data-x aria-label="اقفل">✕</button>';
        d.body.appendChild(n);
        function seen() { n.remove(); rpc('meeting_seen', { p_meeting: m.id }).catch(function () {}); }
        n.querySelector('[data-x]').onclick = seen;
        n.querySelector('[data-open]').onclick = function () { seen(); open(m.id); };
      });
    }).catch(function () {});
  }
  function fromGoogle() {
    var h = String(w.location.hash || ''), m = h.match(/meetings-google=(ok|error)&msg=([^&]*)/);
    if (!m) return false;
    try { w.history.replaceState(null, '', w.location.pathname + w.location.search); } catch (e) { w.location.hash = ''; }
    var text = ''; try { text = decodeURIComponent(m[2]); } catch (e) {}
    open().then(function () { if (m[1] === 'ok') S.note = text || 'حساب جوجل اتربط'; else S.err = text || 'الربط ما تمّش'; draw(); });
    return true;
  }
  function boot(n) {
    var a = admin();
    if (a && a.id) { if (!isMgr()) return; if (!fromGoogle()) doneNotices(); return; }
    if ((n || 0) < 60) setTimeout(function () { boot((n || 0) + 1); }, 1000);
  }
  w.SSMPDMeetings = { open: open, close: close, parse: parse, when: when, can: isMgr, notices: doneNotices, _state: S, ext: X,
    _h: { S: S, esc: esc, rpc: rpc, fn: fn, top: top, msg: msg, draw: draw, panel: panel, num: num, toast: toast, admin: admin, isMgr: isMgr,
      openMeeting: openMeeting, loadList: loadList, fail: fail, close: close, clean: clean, dayISO: dayISO } };
  if (!w.__SSMPDMeetingsNoBoot) { if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', function () { boot(0); }); else boot(0); }
})(window);
