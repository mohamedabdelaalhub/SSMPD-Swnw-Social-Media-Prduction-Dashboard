/* «اسأل المساعد» — floating staff assistant + request cards + owner «طلبات الموظفين».
   Server contract (stub names agreed with main chat): list_my_requests, create_request, list_all_requests, decide_request,
   set_request_status + Edge Function assistant-answer. The assistant only explains and opens requests: it never edits data or moves money.
   Hidden until list_my_requests succeeds (rule 9: no button the server would refuse). */
(function (w) {
  'use strict';
  var d = w.document, S = { ok: false, panel: null, btn: null, reqs: [], msgs: [], redact: true, ctx: true, shot: null, owner: null };
  var ST = { 'new': 'مستني المالك', approved: 'اتوافق', in_progress: 'بيتنفذ', shipped: 'نزل', rejected: 'اترفض', need_info: 'محتاج توضيح' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function isSuper() { var a = admin(); return !!(a && (a.roles || [a.role]).indexOf('super_admin') >= 0); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) { var c = client(); return c && c.rpc ? c.rpc(n, a || {}).then(function (r) { if (r.error) throw new Error(r.error.message || 'خطأ'); return r.data; }) : Promise.reject(new Error('no db')); }
  /* Adapter (the only place that knows server names) */
  var A = {
    mine: function () { return rpc('staff_assistant_my_requests'); },
    create: function (p) { return rpc('staff_assistant_request_create', p); },
    seen: function (id) { return rpc('staff_assistant_request_seen', { p_id: id }); },
    reply: function (id, text) { return rpc('staff_assistant_request_reply', { p_id: id, p_text: text }); },
    all: function () { return rpc('staff_assistant_all_requests', { p_day: null }); },
    decide: function (id, decision, note) { return rpc('staff_assistant_decide', { p_id: id, p_decision: decision, p_note: note || null }); },
    status: function (id, st) { return rpc('staff_assistant_set_status', { p_id: id, p_status: st, p_note: null }); },
    upload: function (file) {
      var c = client(), a = admin(); if (!c || !c.storage || !a || !a.id) return Promise.reject(new Error('مفيش رفع')); if (file.size > 5 * 1024 * 1024) return Promise.reject(new Error('الصورة أكبر من 5 ميجا'));
      var ext = ({ 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' })[file.type]; if (!ext) return Promise.reject(new Error('الصورة لازم png أو jpg أو webp'));
      var path = a.id + '/' + (w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now())) + '.' + ext;
      return c.storage.from('assistant-shots').upload(path, file, { contentType: file.type }).then(function (r) { if (r.error) throw new Error(r.error.message || 'فشل الرفع'); return path; });
    },
    ask: function (q, screen, ctx) {
      var c = client(); if (!c || !c.functions) return Promise.reject(new Error('no fn'));
      return c.functions.invoke('assistant-answer', { body: { question: q, screen: screen, context: ctx } }).then(function (r) { if (r.error) throw new Error(r.error.message || 'خطأ'); return r.data; });
    }
  };
  /* Redaction: patient names/phones never leave the screen (file number only). */
  function redact(t) { if (!S.redact) return String(t || ''); return String(t || '').replace(/(?:\+?\d[\d\s-]{8,}\d)/g, '[رقم تليفون]').replace(/٠-٩/g, ''); }
  function screenContext() {
    var tab = ''; try { tab = w.sessionStorage.getItem('ssmpd_active_tab') || ''; } catch (e) {}
    var title = (w.SSMPDUITitles && w.SSMPDUITitles.tabs && w.SSMPDUITitles.tabs[tab]) || tab;
    var heads = Array.prototype.slice.call(d.querySelectorAll('#view-container h1,#view-container h2,#view-container .tab-btn.active,#view-container button')).slice(0, 25)
      .map(function (n) { return (n.textContent || '').replace(/\s+/g, ' ').trim(); }).filter(Boolean);
    var txt = heads.join(' | ');
    return { tab: tab, title: title, labels: S.redact ? redact(txt) : txt };
  }
  function toast(m, k) { if (w.SSMPDToast) w.SSMPDToast.show(m, k || 'info'); }
  function statusChip(s) { return '<span class="sa-chip sa-' + esc(s) + '">' + esc(ST[s] || s) + '</span>'; }
  function reqCard(r) {
    var order = ['new', 'approved', 'in_progress', 'shipped'];
    return '<div class="sa-req" data-sa-req="' + esc(r.id) + '"><div class="sa-rh"><b>طلب ' + esc(r.number || r.id) + '</b>' + statusChip(r.status) + '</div><small>' + esc(r.text || '') + '</small>' + (r.decision_note ? '<small>رد المالك: ' + esc(r.decision_note) + '</small>' : '') + (r.status === 'need_info' ? '<div class="sa-row"><input data-sa-rtext maxlength="2000" placeholder="اكتب التوضيح…" aria-label="التوضيح"><button type="button" class="btn sa-pri" data-sa-reply="' + esc(r.id) + '">إرسال التوضيح</button></div>' : '') + (r.screen ? '<small>الشاشة: ' + esc(r.screen) + '</small>' : '') +
      '<div class="sa-tl">' + order.map(function (k) { return '<i' + (k === r.status ? ' class="on"' : '') + '>' + esc(k === 'new' ? 'اتفتح' : ST[k]) + '</i>'; }).join('') + '</div></div>';
  }
  function msgHtml(m) {
    if (m.kind === 'me') return '<div class="sa-m sa-me">' + (m.ctx ? '<span class="sa-ctx">📍 ' + esc(m.ctx) + '</span><br>' : '') + (m.shot ? '<div class="sa-shot">📷 صورة الشاشة اتحفظت مع الطلب</div>' : '') + esc(m.text) + '</div>';
    /* «ودّيني هناك» (main chat 7 review): one line «مكانها: «…»» and the button — no «الخطوات» title, no number */
    if (m.kind === 'place') return '<div class="sa-m sa-bot sa-place"><p>مكانها: «' + esc(m.label) + '»' + (m.path ? ' — ' + esc(m.path) : '') + '</p><div class="sa-row"><button type="button" class="btn sa-pri" data-sa-go="' + esc(m.go) + '">ودّيني هناك ←</button></div></div>';
    if (m.kind === 'steps') {
      return '<div class="sa-m sa-bot"><b>الخطوات:</b><ol class="sa-steps">' + m.steps.map(function (s) { return '<li>' + esc(s) + '</li>'; }).join('') + '</ol><div class="sa-row">' +
        (m.go ? '<button type="button" class="btn sa-pri" data-sa-go="' + esc(m.go) + '">ودّيني هناك ←</button>' : '') +
        (m.open && !m.go ? '<button type="button" class="btn sa-pri" data-sa-open="' + esc(m.open) + '" data-sa-art="' + esc(m.article || '') + '">ودّيني هناك ←</button>' : '') +
        (m.article ? '<button type="button" class="btn" data-sa-article="' + esc(m.article) + '">افتح الشرح</button>' : '') +
        (m.suggest ? '<button type="button" class="btn" data-sa-newreq="' + esc(m.q) + '">ده محتاج تعديل؟ افتح طلب</button>' : '') +
        '</div>' + (m.article ? '<div class="sa-src">المصدر: دليل الشرح' + (m.title ? ' — ' + esc(m.title) : '') + '</div>' : '') + (m.note ? '<div class="sa-src">' + esc(m.note) + '</div>' : '') + '<div class="sa-safe">أنا بشرح بس. مش بعدّل بيانات ومش بحرّك فلوس.</div></div>';
    }
    if (m.kind === 'req') return '<div class="sa-m sa-bot">ده محتاج تعديل من الإدارة، فتحت لك <b>طلب رقم ' + esc(m.req.number || m.req.id) + '</b>.' + reqCard(m.req) + '</div>';
    if (m.kind === 'done') return '<div class="sa-m sa-bot sa-done"><b>✓ طلب ' + esc(m.req.number || m.req.id) + ' اتعمل</b><br>الحاجة اللي طلبتها اتعملت — ' + esc(m.req.how_to || 'اعملها كده: افتح الشاشة وجرّب.') + (m.req.open ? '<div class="sa-row"><button type="button" class="btn" data-sa-open="' + esc(m.req.open) + '">ودّيني هناك ←</button></div>' : '') + '</div>';
    return '<div class="sa-m sa-bot">' + esc(m.text) + '</div>';
  }
  function draw() {
    if (!S.panel) return;
    var box = S.panel.querySelector('[data-sa-msgs]'); if (!box) return;
    var list = S.msgs.length ? S.msgs : [{ kind: 'bot', text: 'اسألني «أعمل إزاي؟» أو قولي إيه اللي مش ظاهر أو غلط، وأنا أفتحلك طلب.' }];
    box.innerHTML = list.map(msgHtml).join('') + (S.reqs.length && !S.msgs.length ? '<div class="sa-m sa-bot"><b>طلباتي:</b>' + S.reqs.slice(0, 5).map(reqCard).join('') + '</div>' : '');
    box.scrollTop = box.scrollHeight;
  }
  /* owner 2026-12-08 «لما يسأل سؤال عايز اروح الحتة الفلانية، يطلع له زرار وديني هناك»: «عايز أروح / ودّيني / افتح / فين …» is matched on
     the device against the SAME catalogue as the top search (SSMPDSearchDestinations: every tab this member can see + the accounting /
     reception sub-screens), role-checked there. No model call. */
  var NAV_WORDS = /(^| )(اروح|روح|وديني|ودني|ودديني|افتح|افتحلي|اوصل|فين|مكان)( |$)/;
  var NAV_STOP = { 'عايز': 1, 'عاوز': 1, 'عايزه': 1, 'عاوزه': 1, 'محتاج': 1, 'اروح': 1, 'روح': 1, 'وديني': 1, 'ودني': 1, 'ودديني': 1, 'افتح': 1, 'افتحلي': 1, 'اوصل': 1, 'فين': 1, 'مكان': 1,
    'شاشه': 1, 'صفحه': 1, 'تاب': 1, 'قسم': 1, 'على': 1, 'علي': 1, 'الى': 1, 'في': 1, 'هو': 1, 'هي': 1, 'لو': 1, 'سمحت': 1, 'فضلك': 1, 'من': 1, 'انا': 1, 'هناك': 1, 'بتاع': 1, 'بتاعه': 1 };
  function fold(v) { return String(v || '').toLowerCase().replace(/[\u064b-\u065f\u0670\u0640]/g, '').replace(/[أإآٱ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[؟?!.,،«»]/g, ' ').replace(/\s+/g, ' ').trim(); }
  function navTarget(q) {
    var Sd = w.SSMPDSearchDestinations, T = w.SSMPDUITitles, a = admin(), t = fold(q);
    if (!Sd || !Sd.find || !T || !NAV_WORDS.test(t)) return null;
    var words = t.split(' ').filter(function (x) { return x && !NAV_STOP[x]; }).map(function (x) { return /^لل\S{2,}/.test(x) ? x.slice(2) : x; });
    if (!words.length) return null;
    // the screen whose NAME has the word wins over one that only lists it as a search word (خزنة → «خزينة الاستقبال…», not «التقارير»)
    var tabs = Object.keys(T.tabs || {}), sk = function (x) { return fold(x).replace(/(^| )ال/g, '$1').replace(/[اوي]/g, ''); };
    var best = function (list, ws) { var k = ws.map(sk), q = k.join(' '); return list.map(function (r, i) { var l = sk(r.label); return { r: r, s: (l === q ? 0 : k.every(function (x) { return l.indexOf(x) >= 0; }) ? 1 : 2) * 100 + i }; }).sort(function (x, y) { return x.s - y.s; }).map(function (x) { return x.r; })[0]; };
    // «لإدارة المحتوى» / «لجهات التعاقد»: try the words without the «ل» of «لـ» first, then as written
    var bare = words.map(function (x) { return x.length >= 4 && /^ل/.test(x) ? x.slice(1) : x; }), hit = null;
    [bare, words].forEach(function (ws) { if (!hit) hit = best(Sd.find(ws.join(' '), a, tabs), ws); });
    for (var i = 0; !hit && i < words.length; i++) {
      var wd = words.slice().sort(function (x, y) { return y.length - x.length; })[i];
      hit = best(Sd.find(wd, a, tabs), [wd]) || (wd.length > 3 && /^ل/.test(wd) ? best(Sd.find(wd.slice(1), a, tabs), [wd.slice(1)]) : null);
    }
    return hit ? { id: hit.id, label: hit.label, path: hit.path } : null;
  }
  function goTo(id) {
    var Sd = w.SSMPDSearchDestinations, T = w.SSMPDUITitles; close();
    if (Sd && Sd.open && Sd.open(id, admin(), Object.keys((T && T.tabs) || {}), openScreen)) return;
    if (/^tab-/.test(id)) openScreen(id.slice(4));
  }
  function send() {
    var inp = S.panel.querySelector('[data-sa-input]'), q = inp.value.trim(); if (!q) return;
    var c = S.ctx ? screenContext() : null; inp.value = '';
    S.msgs.push({ kind: 'me', text: redact(q), ctx: c && c.title ? 'الشاشة: ' + c.title : '', shot: !!S.shot }); draw();
    /* owner 2026-12-08 «لما يطلب منه احجز، المفروض على طول يشتغل المساعد»: an order (احجز / ألغي / أجّل / حصّل / رجّعت فلوس / في غلطة /
       ألغي الخدمة) goes straight to «✦ مساعد الاستقبال» with the same sentence when this member may do it there; else the explanation stays */
    var RA = w.SSMPDReceptionAssistant, act = RA && RA.intentOf ? RA.intentOf(q) : null;
    if (act && RA.handoff) {
      Promise.resolve(RA.handoff(q, act)).catch(function () { return false; }).then(function (ok) {
        if (ok) { S.msgs.push({ kind: 'bot', text: 'فتحتلك «✦ مساعد الاستقبال» وبعتله طلبك — كمّل معاه هناك.' }); close(); return; }
        ask(q, c, act);
      });
      return;
    }
    var nav = navTarget(q);
    if (nav) { S.msgs.push({ kind: 'place', label: nav.label, path: nav.path && nav.path !== 'فتح القسم' ? nav.path : '', go: nav.id }); draw(); return; }
    ask(q, c, null);
  }
  var ACT_AR = { book: 'الحجز', cancel: 'إلغاء الحجز', reschedule: 'تغيير الميعاد', collect: 'التحصيل', refund: 'تسجيل الاسترداد', report: 'بلاغ الغلطة', 'void': 'إلغاء الخدمة' };
  function ask(q, c, act) {
    A.ask(redact(q), c ? c.title : null, c ? { tab: c.tab, labels: c.labels } : null).then(function (r) {
      if (!r || r.ok === false) { var reason = r && r.reason; S.msgs.push({ kind: 'bot', text: reason === 'cap' || reason === 'off' ? 'المساعد واقف النهارده — ابعت طلب للإدارة لو الحاجة مستعجلة' : ((r && r.message) || 'مقدرتش أجاوب دلوقتي.') }); S.msgs.push({ kind: 'steps', q: q, steps: [], suggest: true }); draw(); return; }
      var tab = r.open && r.open.tab, a = admin(), can = tab && w.SSMPDRoles && w.SSMPDRoles.canSeeTab(a, tab);
      if (act) {   // an order this member can't do through «✦ مساعد الاستقبال»: the explanation, never «مالقيتش … افتح طلب»
        var steps = (r.steps && r.steps.length) ? r.steps : ['حسابك مالوش صلاحية ' + ACT_AR[act] + ' من «✦ مساعد الاستقبال» — اطلبه من موظف الاستقبال أو من الشاشة بتاعته لو ظاهرة عندك.'];
        S.msgs.push({ kind: 'steps', q: q, steps: steps, article: r.help_article_id, title: r.help_title, open: can ? tab : '', suggest: false }); draw(); return;
      }
      S.msgs.push({ kind: 'steps', q: q, steps: r.steps || [], article: r.help_article_id, title: r.help_title, note: r.note, open: can ? tab : '', suggest: !!r.suggest_request }); draw();
    }).catch(function () { S.msgs.push({ kind: 'bot', text: 'مقدرتش أجاوب دلوقتي. تقدر تفتح طلب للإدارة.' }); S.msgs.push({ kind: 'steps', q: q, steps: [], suggest: true }); draw(); });
  }
  function newReq(q) {
    var c = S.ctx ? screenContext() : null;
    A.create({ p_screen: (c && c.title) || 'غير محدد', p_text: redact(q), p_image_path: S.shot || null, p_context: c ? { tab: c.tab, labels: c.labels } : null }).then(function (r) {
      var req = r || {}; req.text = redact(q); req.screen = c && c.title; req.status = req.status || 'new'; S.shot = null;
      S.reqs.unshift(req); S.msgs.push({ kind: 'req', req: req }); draw();
    }).catch(function (e) { toast('مقدرتش أفتح الطلب: ' + e.message, 'error'); });
  }
  function openScreen(id) { close(); if (w.SSMPDApp && w.SSMPDApp.switchTab) w.SSMPDApp.switchTab(id); else { var b = d.querySelector('[data-tab="' + id + '"],[data-goto="' + id + '"]'); if (b) b.click(); } }
  /* «ودّيني هناك» (owner 2026-11-29: it opened «تشغيل اليوم» instead of the credit form): when the answer's help article links to a
     destination of the top search (e.g. rx-credit → «استخدام رصيد سابق للمريض»), open THAT destination through the same
     SSMPDSearchDestinations.open the search uses (role-checked there); otherwise the tab as before. */
  function openAnswer(tab, article) {
    var Sd = w.SSMPDSearchDestinations, H = w.SSMPDDashboardHelp, a = admin();
    if (!article || !Sd || !Sd.open || !H || !H.loadData) { openScreen(tab); return Promise.resolve(false); }
    close();
    return Promise.resolve(H.loadData()).then(function () {
      var arts = (w.SSMPDHelpData && w.SSMPDHelpData.articles) || [], art = arts.filter(function (x) { return x.id === article; })[0];
      var links = ((art && art.links) || []).filter(function (l) { return !/^tab-/.test(l); }), tabs = Object.keys((w.SSMPDUITitles && w.SSMPDUITitles.tabs) || {});
      for (var i = 0; i < links.length; i++) if (Sd.open(links[i], a, tabs, openScreen)) return true;
      openScreen(tab); return false;
    }, function () { openScreen(tab); return false; });
  }
  function close() { if (S.panel) { S.panel.remove(); S.panel = null; d.removeEventListener('keydown', key, true); } }
  function key(e) { if (e.key === 'Escape' && S.panel) { e.stopPropagation(); close(); } }
  function open() {
    if (S.panel) return;
    var p = d.createElement('section'); p.className = 'sa-panel'; p.setAttribute('role', 'dialog'); p.setAttribute('aria-label', 'اسأل المساعد'); p.dir = 'rtl';
    p.innerHTML = '<div class="sa-ph"><button type="button" class="sa-x" data-sa-close aria-label="إغلاق">✕</button><h3>اسأل المساعد<small>بيشرحلك ويفتحلك طلب لو الحاجة محتاجة تعديل</small></h3></div><div class="sa-msgs" data-sa-msgs></div>' +
      '<div class="sa-comp"><div class="sa-opts"><label><input type="checkbox" data-sa-ctx checked> الشاشة اللي أنا فيها تتبعت كسياق</label><label><input type="checkbox" data-sa-red checked> إخفاء أسماء المرضى وتليفوناتهم (رقم الملف بس)</label></div>' +
      '<div class="sa-row"><label class="sa-tool" title="إرفاق صورة شاشة">إرفاق صورة<input type="file" accept="image/*" data-sa-file hidden></label><input data-sa-input maxlength="500" placeholder="اكتب سؤالك أو الصق صورة الشاشة…" aria-label="سؤالك"><button type="button" class="btn sa-pri" data-sa-send>إرسال</button></div>' +
      (isSuper() ? '<button type="button" class="btn sa-owner" data-sa-owner>طلبات الموظفين</button>' : '') + '</div>';
    d.body.appendChild(p); S.panel = p; d.addEventListener('keydown', key, true);
    p.onclick = function (e) {
      var t = e.target.closest('button,label'); if (!t) return;
      if (t.hasAttribute('data-sa-close')) close(); else if (t.hasAttribute('data-sa-send')) send();
      else if (t.hasAttribute('data-sa-go')) goTo(t.getAttribute('data-sa-go'));
      else if (t.hasAttribute('data-sa-open')) openAnswer(t.getAttribute('data-sa-open'), t.getAttribute('data-sa-art'));
      else if (t.hasAttribute('data-sa-article')) { if (w.SSMPDDashboardHelp) w.SSMPDDashboardHelp.open(t.getAttribute('data-sa-article')); }
      else if (t.hasAttribute('data-sa-reply')) { var id = t.getAttribute('data-sa-reply'), v = t.parentNode.querySelector('[data-sa-rtext]').value.trim(); if (v.length < 1) return; A.reply(id, v).then(function () { toast('اتبعت التوضيح', 'success'); return A.mine(); }).then(function (rows) { S.reqs = rows || S.reqs; S.msgs.push({ kind: 'bot', text: 'اتبعت التوضيح للمالك.' }); draw(); }).catch(function (er) { toast(er.message, 'error'); }); }
      else if (t.hasAttribute('data-sa-newreq')) newReq(t.getAttribute('data-sa-newreq'));
      else if (t.hasAttribute('data-sa-owner')) openOwner();
    };
    p.querySelector('[data-sa-ctx]').onchange = function (e) { S.ctx = e.target.checked; };
    p.querySelector('[data-sa-red]').onchange = function (e) { S.redact = e.target.checked; };
    p.querySelector('[data-sa-input]').onkeydown = function (e) { if (e.key === 'Enter') send(); };
    p.querySelector('[data-sa-file]').onchange = function (e) { var f = e.target.files && e.target.files[0]; if (f) A.upload(f).then(function (path) { S.shot = path; toast('الصورة هتتحفظ مع الطلب بس', 'info'); }).catch(function (er) { toast(er.message, 'error'); }); };
    p.querySelector('[data-sa-input]').onpaste = function (e) { var it = (e.clipboardData && e.clipboardData.files) || []; if (it[0]) A.upload(it[0]).then(function (path) { S.shot = path; toast('الصورة هتتحفظ مع الطلب بس', 'info'); }).catch(function (er) { toast(er.message, 'error'); }); };
    draw();
  }
  /* Owner screen */
  function openOwner() {
    var o = d.createElement('div'); o.className = 'sa-owner-pop'; o.setAttribute('role', 'dialog'); o.dir = 'rtl'; S.owner = o;
    o.innerHTML = '<div class="sa-ow"><div class="sa-ph"><button type="button" class="sa-x" data-sa-oback aria-label="رجوع">→</button><h3>طلبات الموظفين<small>للمالك بس</small></h3><button type="button" class="sa-x" data-sa-oclose aria-label="إغلاق">✕</button></div><div class="sa-obody" data-sa-obody>جاري التحميل…</div></div>';
    d.body.appendChild(o);
    function shut() { o.remove(); S.owner = null; }
    o.onclick = function (e) {
      var b = e.target.closest('button'); if (!b) return;
      if (b.hasAttribute('data-sa-oclose') || b.hasAttribute('data-sa-oback')) shut();
      else if (b.hasAttribute('data-sa-ask')) { var box = b.closest('.sa-rq').querySelector('[data-sa-notebox]'); box.hidden = false; box.setAttribute('data-kind', b.getAttribute('data-sa-ask')); box.querySelector('input').focus(); }
      else if (b.hasAttribute('data-sa-send-dec')) { var bx = b.closest('[data-sa-notebox]'), nv = bx.querySelector('input').value.trim(); if (nv.length < 2) { toast('اكتب السبب أو السؤال', 'error'); return; } A.decide(b.getAttribute('data-id'), bx.getAttribute('data-kind'), nv).then(load).catch(function (er) { toast(er.message, 'error'); }); }
      else if (b.hasAttribute('data-sa-dec')) A.decide(b.getAttribute('data-id'), b.getAttribute('data-sa-dec'), null).then(load).catch(function (er) { toast(er.message, 'error'); });
      else if (b.hasAttribute('data-sa-st')) A.status(b.getAttribute('data-id'), b.getAttribute('data-sa-st')).then(load).catch(function (er) { toast(er.message, 'error'); });
    };
    function load() {
      A.all().then(function (res) {
        var rows = (res && res.requests) || [], sm = (res && res.summary) || {};
        o.querySelector('[data-sa-obody]').innerHTML = '<div class="sa-sum"><div class="sa-tile"><small>مستنية قرارك</small><b>' + (sm.waiting || 0) + '</b></div><div class="sa-tile"><small>بيتنفذ</small><b>' + (sm.in_progress || 0) + '</b></div><div class="sa-tile"><small>نزلت</small><b>' + (sm.shipped || 0) + '</b></div></div>' +
          (rows.length ? rows.map(function (r) {
            var wait = r.status === 'new' || r.status === 'need_info', id = esc(r.id);
            return '<section class="sa-rq"><div class="sa-rh"><b>طلب ' + esc(r.number || r.id) + '</b>' + statusChip(r.status) + (r.staff_name ? '<span class="sa-chip sa-gy">' + esc(r.staff_name) + '</span>' : '') + (r.screen ? '<span class="sa-chip">' + esc(r.screen) + '</span>' : '') + '</div><p>' + esc(r.text || '') + '</p>' +
              (r.proposal ? '<div class="sa-sug"><b>اقتراح الحل:</b> ' + esc(r.proposal) + (r.impact ? '<br><small>هيأثّر على: ' + esc(r.impact) + '</small>' : '') + '<br><small>' + (r.touches_money ? 'بيمس فلوس' : 'لا يغيّر فلوس') + '</small></div>' : '') +
              (wait ? '<div class="sa-row"><button class="btn sa-pri" data-sa-dec="approve" data-id="' + id + '">موافق</button><button class="btn" data-sa-ask="reject" data-id="' + id + '">لأ</button><button class="btn" data-sa-ask="need_info" data-id="' + id + '">محتاج توضيح</button></div><div class="sa-row" data-sa-notebox hidden><input data-sa-note maxlength="500" placeholder="اكتب السبب أو السؤال…" aria-label="ملاحظة المالك على الطلب"><button class="btn sa-pri" data-sa-send-dec data-id="' + id + '">تأكيد</button></div>' : '') +
              (r.status === 'approved' ? '<div class="sa-row"><button class="btn" data-sa-st="in_progress" data-id="' + id + '">بدأ التنفيذ</button></div>' : '') +
              (r.status === 'in_progress' ? '<div class="sa-row"><button class="btn sa-pri" data-sa-st="shipped" data-id="' + id + '">نزل</button></div>' : '') + '</section>';
          }).join('') : '<p>مفيش طلبات دلوقتي.</p>');
      }).catch(function (e) { o.querySelector('[data-sa-obody]').textContent = 'مقدرتش أحمّل الطلبات: ' + e.message; });
    }
    load();
  }
  /* «اتعملت» notification: shipped requests the employee hasn't been told about */
  function notifyShipped(rows) {
    var seen = {}; try { seen = JSON.parse(w.localStorage.getItem('sa_seen') || '{}'); } catch (e) {}
    rows.filter(function (r) { return r.status === 'shipped' && r.unseen && !seen[r.id]; }).forEach(function (r) { S.msgs.push({ kind: 'done', req: r }); seen[r.id] = 1; A.seen(r.id).catch(function () {}); });
    try { w.localStorage.setItem('sa_seen', JSON.stringify(seen)); } catch (e) {}
  }
  function mount() {
    if (S.btn || !admin()) return Promise.resolve(false);
    return A.mine().then(function (rows) {
      S.ok = true; S.reqs = rows || []; notifyShipped(S.reqs);
      var b = d.createElement('button'); b.type = 'button'; b.className = 'sa-fab'; b.setAttribute('data-sa-fab', ''); b.textContent = '✦ اسأل المساعد'; b.onclick = open; d.body.appendChild(b); S.btn = b;
      if (S.msgs.some(function (m) { return m.kind === 'done'; })) b.classList.add('sa-dot');
      return true;
    }).catch(function () { return false; });
  }
  function dispose() { close(); if (S.owner) { S.owner.remove(); S.owner = null; } if (S.btn) { S.btn.remove(); S.btn = null; } S.ok = false; S.msgs = []; S.reqs = []; }
  w.SSMPDStaffAssistant = { mount: mount, open: open, close: close, dispose: dispose, redact: redact, _adapter: A, _navTarget: navTarget };
  function boot() { var t = 0, iv = setInterval(function () { if (admin()) { clearInterval(iv); mount(); } else if (++t > 60) clearInterval(iv); }, 1000); }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', boot); else boot();
})(window);
