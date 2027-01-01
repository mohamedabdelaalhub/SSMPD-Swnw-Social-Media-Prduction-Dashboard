/* «رصيد افتتاحي للمخزون» (the owner approved the picture 2026-12-26): the goods that were in the stores before the dashboard enter the books once.
   Lazy (?v=1): «الحسابات ← الأرصدة والتصحيحات» opens it, and so does «افتح وراجع» in the reviewer inbox.
   Server: clinic_finance_stock_opening (20261226160000): it works the amount out, one person asks and another approves. No amount is typed or sent here. */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function n(v, most) { return Number(v || 0).toLocaleString('en-US', { maximumFractionDigits: most == null ? 2 : most }); }
  function amt(v) { return '<bdi dir="ltr">' + n(v) + '</bdi> <span class="calm-u">ج.م</span>'; }
  function day(v) { var t = new Date(v); return isNaN(t) ? '' : t.toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }); }
  function moves(v) { v = Number(v) || 0; var r = v % 100; return v === 1 ? 'حركة واحدة' : v === 2 ? 'حركتين' : n(v) + (r >= 3 && r <= 10 ? ' حركات' : ' حركة'); }
  function uuid() { if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID(); return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function plain(s) { return String(s || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي'); }
  function rpc(action, p, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc('clinic_finance_stock_opening', { p_action: action, p: p || {}, p_token: token || null })).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + p + '"/></svg>'; }
  function kv(rows) { return '<div class="sop-kv">' + rows.map(function (r) { return '<p><span>' + r[0] + '</span><b>' + r[1] + '</b></p>'; }).join('') + '</div>'; }
  function card(title, body) { return '<section class="calm-card sop-card"><h3>' + title + '</h3>' + body + '</section>'; }
  function hero(label, value, word) { return '<section class="calm-card calm-hero"><small>' + label + '</small><b>' + amt(value) + '</b><p>' + word + '</p></section>'; }
  function word(kind, t) { return '<span class="calm-word ' + kind + '">' + t + '</span>'; }

  function from(s) {
    var first = Number(s.moves) - Number(s.file_moves), rows = [];
    if (first > 0) rows.push(['أصناف اتسجلت أول مرة', moves(first) + ' · ' + amt(Number(s.amount) - Number(s.file_amount))]);
    if (Number(s.file_moves) > 0) rows.push(['ملف اترفع', moves(s.file_moves) + ' · ' + amt(s.file_amount)]);
    return card('الرقم ده جه منين', kv(rows) + (Number(s.no_cost) > 0 ? '<p class="sop-m" data-sop-nocost>منهم ' + moves(s.no_cost) + ' من غير تكلفة، فقيمتها صفر. لو ليها سعر، راجعوه مع المخزن قبل التسجيل.</p>' : '') +
      '<div class="calm-acts"><button type="button" class="calm-go" data-sop-moves="">شوف الحركات</button></div>');
  }
  var effect = card('هيتسجل إزاي', kv([['يزيد', 'مخزون المستلزمات والأدوية'], ['قصاده', 'أرصدة أول المدة'], ['تاريخه', 'يوم الموافقة']]) +
    '<p class="sop-m">البضاعة دي اتشرت قبل الداشبورد. التسجيل مش بيغيّر الربح ولا الخزنة ولا كميات المخازن.</p>');
  function compare(s) {
    var goods = Number(s.stores) + Number(s.moving), gap = Math.round((goods - Number(s.ledger)) * 100) / 100;
    return card('المخازن والحسابات', kv([['قيمة البضاعة في المخازن', amt(s.stores)]].concat(Number(s.moving) > 0 ? [['في الطريق بين مخزنين', amt(s.moving)]] : [],
      [['المخزون في الحسابات', amt(s.ledger)], ['الفرق', gap ? word('wait', amt(Math.abs(gap))) : word('ok', 'مفيش')]])));
  }
  function done(x) {
    return card('التسجيل', kv([['المبلغ', amt(x.amount)], ['طلبه', esc(x.by)], ['وافق عليه', esc(x.approved_by)], ['اتسجل يوم', day(x.at)], ['عدد الحركات', n(x.moves)]]) +
      '<div class="calm-acts sop-acts"><button type="button" class="calm-go" data-sop-entry="' + esc(x.id) + '" aria-expanded="false">افتح القيد</button><button type="button" class="calm-btn quiet" data-sop-moves="' + esc(x.id) + '">شوف الحركات</button></div>' +
      '<div data-sop-lines="' + esc(x.id) + '" hidden>' + kv([['رقم القيد', n(x.entry_no, 0)], ['مدين: مخزون المستلزمات والأدوية', amt(x.amount)], ['دائن: أرصدة أول المدة', amt(x.amount)]]) + '</div>');
  }
  function body(s) {
    var p = s.pending, old = s.done || [], h = '', total = old.reduce(function (a, x) { return a + Number(x.amount); }, 0);
    if (p) {
      var ask = p.mine || !s.can_review;
      h = hero('المبلغ المطلوب تسجيله', p.amount, word('wait', p.changed ? 'الحركات اتغيّرت بعد الطلب' : ask ? 'مستني موافقة شخص تاني' : 'مستني موافقتك')) +
        card('الطلب', kv([['طلبه', esc(p.by)], ['يوم', day(p.at)], ['عدد الحركات', n(p.moves)]]) +
          '<p class="sop-m">' + (p.changed ? 'المبلغ دلوقتي بقى مختلف، فالطلب ده لازم يترفض ويتعمل واحد جديد.' : 'السيستم حسب المبلغ تاني دلوقتي، ولسه زي ما هو.') + '</p>' +
          (p.changed ? '' : '<div class="calm-acts"><button type="button" class="calm-go" data-sop-moves="">شوف الحركات</button></div>')) + effect;
      if (!ask) h += '<label class="sop-note" data-sop-note hidden>سبب الرفض<input class="calm-input" name="sop_note" maxlength="300" autocomplete="off"></label>' +
        '<div class="sop-f">' + (p.changed ? '' : '<button type="button" class="calm-btn primary" data-sop-ok>وافق وسجّل</button>') + '<button type="button" class="calm-btn outline" data-sop-no>ارفض</button></div><p class="sop-m sop-c">اللي طلب ما يقدرش يوافق على طلبه.</p>';
    } else if (Number(s.amount) > 0) {
      h = hero(old.length ? 'بضاعة جديدة مش متسجلة في الحسابات' : 'بضاعة موجودة ومش متسجلة في الحسابات', s.amount, word('wait', 'لسه ما اتسجلش')) + from(s) + effect;
      if (s.elsewhere) h += '<p class="calm-word no sop-c" data-sop-elsewhere>المخزون داخل في القيد الافتتاحي العام، ومينفعش يتسجل مرتين.</p>';
      else if (s.can_request) h += '<div class="sop-f"><button type="button" class="calm-btn primary" data-sop-ask>اطلب التسجيل</button></div><p class="sop-m sop-c">الطلب بيروح لشخص تاني يوافق عليه.</p>';
      else h += '<p class="sop-m sop-c">الطلب بييجي من المحاسب أو المدير المالي.</p>';
    } else if (old.length) h = hero('رصيد أول المدة للمخزون', total, word('ok', 'اتسجل قبل كده'));
    else h = '<section class="calm-card calm-empty"><b>مفيش رصيد افتتاحي مستني</b><p>مفيش أصناف اتسجلت كرصيد أول مدة بقيمة.</p></section>';
    return h + old.map(done).join('') + (old.length || !(Number(s.amount) > 0) ? compare(s) : '') + (!p && !(Number(s.amount) > 0) && old.length ? '<p class="sop-m sop-c">مفيش حاجة تانية تتسجل. كل حركة بتدخل مرة واحدة بس.</p>' : '');
  }

  function open(o) {
    o = o || {};
    var root = d.createElement('div'), before = d.activeElement, state = null, token = uuid(), busy = false, view = 'main', seq = 0;
    root.className = 'calm calm-one sop'; root.setAttribute('dir', 'rtl'); root.setAttribute('data-sop', '');
    root.innerHTML = '<dialog class="sop-page" aria-labelledby="sop-t"><div class="sop-in"><header class="calm-top"><button type="button" class="calm-icon-btn" data-sop-back aria-label="رجوع">' + svg('M5 12h14M13 6l6 6-6 6') + '</button><h2 id="sop-t">رصيد افتتاحي للمخزون</h2>' +
      '<button type="button" class="calm-icon-btn" data-sop-x aria-label="إغلاق">' + svg('M6 6l12 12M18 6L6 18') + '</button></header><div class="sop-b" data-sop-body></div><p class="calm-word no sop-c" data-sop-err role="alert" hidden></p></div></dialog>';
    d.body.appendChild(root);
    var dlg = root.querySelector('dialog'), box = root.querySelector('[data-sop-body]'), title = root.querySelector('h2');
    function err(m) { var e = root.querySelector('[data-sop-err]'); e.hidden = !m; e.textContent = m || ''; }
    function close() { if (busy) return; seq++; root.remove(); if (before && before.focus) before.focus(); }
    function back() { if (busy) return; if (view === 'moves') { err(''); paint(); } else close(); }
    function lock(on) { busy = on; root.querySelectorAll('button').forEach(function (b) { b.disabled = on; }); }
    function load() {
      var my = ++seq; view = 'main'; box.innerHTML = '<p class="sop-m sop-c" role="status">لحظة، السيستم بيحسب…</p>';
      return rpc('state').then(function (s) { if (my !== seq) return; state = s; paint(); }, function (e) { if (my !== seq) return; box.innerHTML = '<section class="calm-card calm-empty"><b>الشاشة ما فتحتش</b><p>' + esc(e.message) + '</p><button type="button" class="calm-btn outline" data-sop-again>جرّب تاني</button></section>'; box.querySelector('[data-sop-again]').onclick = load; });
    }
    /* one press at a time; a figure that changed meanwhile reloads the screen under the server's words */
    function send(action, p, tok, ok) {
      if (busy) return; err(''); lock(true);
      rpc(action, p, tok).then(function (r) { lock(false); ok(r); }, function (e) { lock(false); if (e.hint === 'stale') { token = uuid(); load().then(function () { err(e.message); }); if (o.onStale) o.onStale(); } else err(e.message); });
    }
    function said(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, 'success'); }
    function paint() {
      view = 'main'; title.textContent = 'رصيد افتتاحي للمخزون'; box.innerHTML = body(state);
      var q = function (s) { return box.querySelector(s); }, ask = q('[data-sop-ask]'), ok = q('[data-sop-ok]'), no = q('[data-sop-no]'), note = q('[data-sop-note]');
      box.querySelectorAll('[data-sop-moves]').forEach(function (b) { b.onclick = function () { list(b.getAttribute('data-sop-moves')); }; });
      box.querySelectorAll('[data-sop-entry]').forEach(function (b) { b.onclick = function () { var l = q('[data-sop-lines="' + b.getAttribute('data-sop-entry') + '"]'); l.hidden = !l.hidden; b.setAttribute('aria-expanded', String(!l.hidden)); }; });
      if (ask) ask.onclick = function () { send('request', { mark: state.mark }, token, function () { token = uuid(); said('الطلب اتبعت. مستني موافقة شخص تاني.'); load(); }); };
      if (ok) ok.onclick = function () { send('review', { id: state.pending.id, approve: true }, null, function () { said('اتسجل في الحسابات.'); if (o.onDone) o.onDone(true); load(); }); };
      if (no) no.onclick = function () {
        if (note.hidden) { note.hidden = false; no.textContent = 'أكّد الرفض'; note.querySelector('input').focus(); return; }
        var v = note.querySelector('input').value.trim(); if (v.length < 3) { err('اكتب سبب الرفض (3 حروف على الأقل)'); note.querySelector('input').focus(); return; }
        send('review', { id: state.pending.id, approve: false, note: v }, null, function () { said('الطلب اترفض.'); if (o.onDone) o.onDone(false); load(); });
      };
    }
    function list(id) {
      var my = ++seq; err(''); view = 'moves'; title.textContent = 'حركات رصيد أول المدة'; box.innerHTML = '<p class="sop-m sop-c" role="status">لحظة…</p>';
      rpc('moves', id ? { id: id } : {}).then(function (rows) {
        if (my !== seq || view !== 'moves') return; rows = rows || [];
        box.innerHTML = '<label class="calm-search"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg><input type="search" placeholder="ابحث باسم الصنف أو المخزن" aria-label="ابحث باسم الصنف أو المخزن"></label><section class="calm-card" data-sop-list></section>';
        var host = box.querySelector('[data-sop-list]'), input = box.querySelector('input');
        function draw() {
          var t = plain(input.value.trim()), got = rows.filter(function (r) { return !t || plain(r.item + ' ' + r.store).indexOf(t) >= 0; });
          host.innerHTML = '<div class="calm-lh"><h3>الحركات <span class="calm-u">' + n(got.length) + '</span></h3><b class="calm-amt">' + amt(got.reduce(function (a, r) { return a + Number(r.value); }, 0)) + '</b></div>' +
            (got.length ? got.map(function (r) { return '<div class="sop-row"><h4>' + esc(r.item) + '</h4><b class="calm-amt">' + amt(r.value) + '</b><p>' + n(r.quantity, 3) + ' ' + esc(r.unit) + ' × ' + n(r.cost) + ' ج.م · ' + esc(r.store) + '</p></div>'; }).join('') : '<p class="sop-m sop-c sop-none">مفيش حركات بالاسم ده</p>');
        }
        input.oninput = draw; draw();
      }, function (e) { if (my !== seq) return; paint(); err(e.message); });
    }
    root.querySelector('[data-sop-x]').onclick = close; root.querySelector('[data-sop-back]').onclick = back;
    dlg.addEventListener('cancel', function (e) { e.preventDefault(); back(); });
    if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', '');
    load(); return root;
  }
  w.SSMPDStockOpening = { open: open };
})(window, document);
