/* «حركة المخازن»، «الهالك»، «صلاحية الأدوية» for the head nurse (staff request 63, look and content approved 2026-12-27; docs/SWNW-CALM-STYLE.md).
   Without any price: every figure comes from public.nursing_stores (20261227190000), which also refuses everyone but head nursing, the general manager and the
   super admin. The one thing written here is the review of what a nurse recorded, in «الهالك»: public.nurse_waste (20270103100000), for head nursing. What «لسه ما سجلوش» counts is written there and, for the reader, behind «إزاي؟».
   Opened from «تشغيل اليوم — التمريض» (nursing-day-ops.js), loaded on the first press: SSMPDNursingStores.mount(el, 'moves' | 'waste' | 'expiry', { back: fn }). */
(function (w, d) {
  'use strict';
  if (w.SSMPDNursingStores) return;
  var TITLE = { moves: 'حركة المخازن', waste: 'الهالك', expiry: 'صلاحية الأدوية' };
  var SEC = { general: 'تمريض عام', dental: 'أسنان', physio: 'علاج طبيعي', beauty: 'تجميل' }, SHORT = { general: 'تمريض', dental: 'أسنان', physio: 'طبيعي', beauty: 'تجميل' }, KEYS = ['general', 'dental', 'physio', 'beauty'];
  var STATE = { expired: 'انتهت', soon: 'خلال 3 شهور', later: 'بعد كده', none: 'من غير تاريخ' }, STATES = ['expired', 'soon', 'later', 'none'];
  var KIND = { issue: ['', 'صرف'], waste: ['wait', 'هالك'], expired: ['wait', 'هالك'], transfer: ['', 'نقل'], back: ['', 'رجع'] };
  var REVIEW = { 'new': ['wait', 'قيد المراجعة'], seen: ['ok', 'تمت المراجعة'], wrong: ['no', 'غير صحيح'] };
  var ZONE = 'Africa/Cairo', OVER = 'الصلاحية انتهت';

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function norm(v) { return String(v || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).trim(); }
  // a date with no hour is written as it is; a moment is written in Cairo time
  function day(iso, year) { var p = String(iso).split('-'); return p[2] + '/' + p[1] + (year ? '/' + p[0] : ''); }
  function dayOf(at) { return new Intl.DateTimeFormat('en-CA', { timeZone: ZONE, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(at)); }
  function clock(at) { return new Date(at).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: ZONE, hour: 'numeric', minute: '2-digit' }); }
  function move(iso, n) { return new Date(Date.parse(iso + 'T12:00:00Z') + n * 864e5).toISOString().slice(0, 10); }
  function sum(list, f) { return list.reduce(function (t, x) { return t + f(x); }, 0); }
  function dot(list) { return list.filter(Boolean).join(' · '); }
  function times(n) { return n === 1 ? 'مرة واحدة' : n === 2 ? 'مرتين' : num(n) + (n >= 3 && n <= 10 ? ' مرات' : ' مرة'); }
  function left(n) { return n === 0 ? 'آخر يوم النهارده' : 'فاضل ' + (n === 1 ? 'يوم' : n === 2 ? 'يومين' : num(n) + (n <= 10 ? ' أيام' : ' يوم')); }
  function batches(n) { return n === 1 ? 'تشغيلة واحدة' : n === 2 ? 'تشغيلتين' : num(n) + (n >= 3 && n <= 10 ? ' تشغيلات' : ' تشغيلة'); }
  function services(n) { return n === 1 ? 'خدمة واحدة' : n === 2 ? 'خدمتين' : num(n) + (n <= 10 ? ' خدمات' : ' خدمة'); }

  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>', filter: '<path d="M4 7h16M7 12h10M10 17h4"/>',
    clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', bin: '<path d="M5 7h14M9.5 7V4.5h5V7M7 7l1 13h8l1-13"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function circle(k) { return '<span class="calm-cir">' + svg(k) + '</span>'; }
  function icon(act, k, label) { return '<button type="button" class="calm-icon-btn" data-ns="' + act + '" aria-label="' + label + '">' + svg(k) + '</button>'; }
  function quiet(act, text) { return '<button type="button" class="calm-btn quiet" data-ns="' + act + '">' + text + '</button>'; }
  function go(act, text, v) { return '<button type="button" class="calm-go" data-ns="' + act + '"' + (v != null ? ' data-v="' + esc(v) + '"' : '') + '>' + text + '</button>'; }
  function word(c, t) { return t ? ' <span class="calm-word ' + c + '">' + esc(t) + '</span>' : ''; }
  function row(title, amount, lines, act) { return '<div class="ns-r"><h4>' + title + '</h4><span class="q">' + amount + '</span><p>' + lines.filter(Boolean).join('<br>') + '</p>' + (act ? '<div class="acts">' + act + '</div>' : '') + '</div>'; }
  function card(id, title, count, body, side) { return '<section class="calm-card" data-box="' + id + '"><div class="calm-lh"><h3>' + title + (count != null ? ' <span class="calm-u">' + num(count) + '</span>' : '') + '</h3>' + (side || '') + '</div>' + body + '</section>'; }
  function line(t) { return '<p class="ns-line">' + t + '</p>'; }
  function empty(k, title, text) { return '<div class="calm-card calm-empty" data-empty>' + circle(k) + '<b>' + title + '</b>' + text + '</div>'; }
  function hero(small, big, text, steps, on) {
    return '<section class="calm-card calm-hero"><small>' + small + '</small><b>' + big + '</b><p>' + text + '</p><div class="calm-steps">' + steps.map(function (s) {
      return '<button type="button" data-ns="step" data-v="' + s[0] + '" aria-pressed="' + (s[0] === on) + '"' + (s[1] ? '' : ' class="zero"') + '><b>' + num(s[1]) + '</b>' + s[2] + '</button>'; }).join('') + '</div></section>';
  }

  function mount(el, kind, o) {
    o = o || {};
    var rev = null;   // what nurses recorded and its review: { can_review, waiting, rows }, or null when it could not be read
    var st = { data: null, error: '', step: 'all', q: '', f: { store: '', type: '' }, from: '', to: '', more: {}, turn: 0 }, root, dlg = null;

    function today() { return (st.data && st.data.today) || dayOf(Date.now()); }
    function load() {
      var turn = ++st.turn, c = w.SSMPDDb && w.SSMPDDb.client, p = {};
      if (kind !== 'expiry') { if (!st.from) { st.to = today(); st.from = kind === 'waste' ? st.to.slice(0, 8) + '01' : st.to; } p = { from: st.from, to: st.to }; }
      st.data = null; st.error = ''; st.more = {}; rev = null; paint();
      var also = kind === 'waste' ? review(p) : null;
      return Promise.resolve(c ? c.rpc('nursing_stores', { p_action: kind, p: p }) : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }).then(function (v) { return Promise.resolve(also).then(function (r) { if (turn === st.turn) { st.data = v; rev = r; } }); }, function (e) {
        if (turn !== st.turn) return;
        if (w.console) w.console.warn('nursing_stores', e);
        st.error = /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : 'النت اتقطع أو السيرفر ما ردش. مفيش حاجة اتغيّرت.';
      }).then(function () { if (turn === st.turn) paint(); });
    }

    // the list still opens when the review can't be read: it then shows what it showed before, without the words
    function ask(action, p) { return Promise.resolve(w.SSMPDDb.client.rpc('nurse_waste', { p_action: action, p: p })).then(function (r) { if (r.error) throw r.error; return r.data; }); }
    function review(p) { return Promise.resolve().then(function () { return ask('list', p); }).catch(function (e) { if (w.console) w.console.warn('nurse_waste', e); return null; }); }
    // one save has one moment, and its rows of the store list carry the same moment
    function entry(r) { return rev && rev.rows.filter(function (x) { return x.at === r.at && x.item === r.item && x.store === r.store; })[0]; }

    function period() {
      var t = today(); if (st.from === st.to) return st.to === t ? 'النهارده' : st.to === move(t, -1) ? 'امبارح' : day(st.to);
      if (st.to === t && st.from === t.slice(0, 8) + '01') return new Date(t + 'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', { month: 'long', timeZone: 'UTC' });
      return 'من ' + day(st.from) + ' لـ ' + day(st.to);
    }
    function when(at) { return st.from === st.to ? clock(at) : day(dayOf(at)) + ' ' + clock(at); }
    function mine(x) { return st.step === 'all' || x.section === st.step; }
    // the first rows, and one word that opens the next ones
    function some(id, rows, first, text, next) { var n = st.more[id] || first; return rows.slice(0, n).join('') + (rows.length > n ? '<div class="ns-more">' + go('more', text.replace('#', num(rows.length - n)), id + '|' + (n + (next || 50))) + '</div>' : ''); }

    /* ---- حركة المخازن */
    function moves(v) {
      var secs = v.sections, one = secs.filter(function (s) { return st.step === 'all' || s.key === st.step; }), total = sum(one, function (s) { return s.services; }), done = sum(one, function (s) { return s.recorded; });
      var late = v.people.filter(function (p) { return mine(p) && p.recorded < p.total; }), full = v.people.filter(function (p) { return mine(p) && p.recorded >= p.total; }), list = v.moves.filter(mine);
      var all = function (k) { return sum(secs, function (s) { return s[k]; }); };
      var out = hero('خدمات اتسجلت مستلزماتها', total ? num(done) + ' من ' + num(total) : '0',
        !total ? 'مفيش خدمات تمريض خلصت في الفترة دي' : done < total ? '<em>' + services(total - done) + '</em> لسه ما اتسجلتش' : 'كل الخدمات متسجلة',
        [['all', all('services'), 'الكل']].concat(secs.map(function (s) { return [s.key, s.services, SHORT[s.key]]; })), st.step);
      if (!all('services') && !v.moves_total && !v.people.length) return out + empty('box', 'مفيش تسجيل لحد دلوقتي', 'أول ما ممرضة تنفذ خدمة وتسجل مستلزماتها هتظهر هنا. التسجيل من «تنفيذ وتسجيل المستلزمات».') + '<div class="ns-solo">' + quiet('how', 'إزاي؟') + '</div>';
      var cell = function (total_, rec) { return !total_ ? '—' : rec >= total_ ? '<span class="calm-word ok">كامل</span>' : '<span class="calm-word wait">' + num(total_ - rec) + '</span>'; };
      var table = '<table class="ns-t"><thead><tr><th>القسم</th><th>اتصرف</th><th>هالك</th><th>اتسجل</th><th>ناقص</th></tr></thead><tbody>' + secs.map(function (s) {
        return '<tr data-sec="' + s.key + '"><td>' + SEC[s.key] + '</td><td>' + num(s.issued) + '</td><td>' + num(s.wasted) + '</td><td>' + num(s.recorded) + '</td><td>' + cell(s.services, s.recorded) + '</td></tr>'; }).join('') +
        '</tbody><tfoot><tr><td>الإجمالي</td><td>' + num(all('issued')) + '</td><td>' + num(all('wasted')) + '</td><td>' + num(all('recorded')) + '</td><td>' + num(all('services') - all('recorded')) + '</td></tr></tfoot></table>';
      var person = function (p) {
        var lack = p.total - p.recorded, name = p.id ? esc(p.name) : 'من غير اسم ممرضة';
        return row(name + (lack ? word('wait', 'ناقص ' + num(lack)) : p.total ? word('ok', 'كامل') : ''), p.total ? num(p.recorded) + ' من ' + num(p.total) : times(p.saves),
          [dot([SEC[p.section], p.last_at && 'آخر تسجيل ' + when(p.last_at), !p.total && 'من غير خدمات على الاسم'])], lack ? go('services', 'شوف الخدمات', (p.id || '') + '|' + p.section) : '');
      };
      var steps = list.map(function (m) {
        var k = KIND[m.kind];
        return row(esc(m.item) + word(k[0], k[1]), '× ' + num(m.quantity), [dot([when(m.at), m.kind === 'transfer' ? 'من ' + esc(m.store) + (m.to_store ? ' لـ ' + esc(m.to_store) : '') : SEC[m.section], esc(m.who), (m.kind === 'waste' || m.kind === 'expired') && esc(m.reason || (m.kind === 'expired' ? OVER : ''))])]);
      });
      var hidden = v.moves_total > v.moves.length ? line('ظاهر آخر ' + num(v.moves.length) + ' من ' + num(v.moves_total) + '. اختار فترة أقصر لو عايز الأقدم.') : '';
      return out + '<div class="ns-two"><div class="ns-a">' + card('sections', 'كل قسم', null, table, quiet('how', 'إزاي؟')) +
        card('moves', 'آخر الحركات', null, steps.length ? some('moves', steps, 4, 'كل الحركات (#)') + hidden : line('مفيش حركة في الفترة دي.')) + '</div><div>' +
        card('late', 'لسه ما سجلوش', late.length, late.length ? late.map(person).join('') : line(total ? 'كله متسجل.' : 'مفيش خدمات مستنية تسجيل.')) +
        card('full', 'سجلوا كله', full.length, full.length ? some('full', full.map(person), 8, 'شوف الباقي (#)') : line('لسه محدش.')) + '</div></div>';
    }

    /* ---- الهالك */
    function reason(r) { return r.reason || (r.kind === 'expired' ? OVER : 'مش مكتوب'); }
    function tools(ph) { var n = ['store', 'type'].filter(function (k) { return st.f[k]; }).length; return '<div class="ns-tools"><label class="calm-search">' + svg('find') + '<input type="search" data-ns-q placeholder="' + ph + '" aria-label="' + ph + '" value="' + esc(st.q) + '"></label><button type="button" class="calm-btn outline" data-ns="filter">' + svg('filter') + 'فلترة' + (n ? ' (' + n + ')' : '') + '</button></div>'; }
    function waste(v) {
      var base = v.rows.filter(function (r) { return !st.f.store || r.store === st.f.store; }), rows = base.filter(mine), why = {}, top = '';
      rows.forEach(function (r) { var k = r.kind === 'expired' ? OVER : r.reason; if (k) { why[k] = (why[k] || 0) + 1; if (!top || why[k] > why[top]) top = k; } });
      var count = function (k) { return base.filter(function (r) { return r.section === k; }).length; };
      var out = hero('هالك ' + period(), times(rows.length), top ? 'أكتر سبب: ' + esc(top) + ' (' + times(why[top]) + ')' : 'مفيش هالك متسجل', [['all', base.length, 'الكل']].concat(KEYS.map(function (k) { return [k, count(k), SHORT[k]]; })), st.step);
      if (rev && rev.waiting.length) {
        var n = rev.waiting.length, last = rev.waiting[0], mark = rev.can_review ? 'مراجعتك' : 'مراجعة رئيس التمريض';
        out = '<section class="calm-note wait" data-note>' + circle('bin') + '<h3>' + num(n) + ' هالك <em>قيد ' + mark + '</em></h3><p>آخر تسجيل: ' + esc(last.who) + '، ' + (dayOf(last.at) === today() ? '' : day(dayOf(last.at)) + ' ') + clock(last.at) + '</p><div class="calm-acts">' + go('review', rev.can_review ? 'مراجعة' : 'عرض') + '</div></section>' + out;
      }
      if (!v.rows.length) return out + empty('bin', 'مفيش هالك متسجل', (v.last_at ? 'آخر هالك اتسجل ' + day(dayOf(v.last_at), true) + '. ' : 'لسه ما اتسجلش هالك ولا مرة. ') + 'لو حاجة اتلفت أو انتهت، يسجله التمريض من «تسجيل هالك القسم» أو مسؤول المخزن من «تسجيل هالك»، علشان الرصيد يفضل زي اللي على الرف.') + '<div class="ns-solo">' + quiet('how', 'إزاي؟') + '</div>';
      return out + tools('اسم الصنف أو الممرضة') + card('rows', 'التفاصيل', null, '<div data-ns-list>' + wasteRows(rows) + '</div>' + (v.total > v.rows.length ? line('ظاهر آخر ' + num(v.rows.length) + ' من ' + num(v.total) + '. اختار فترة أقصر.') : ''), quiet('how', 'إزاي؟'));
    }
    function wasteRows(rows) {
      var q = norm(st.q), list = rows.filter(function (r) { return !q || norm([r.item, r.who, r.reason, r.store].join(' ')).indexOf(q) >= 0; });
      return list.length ? some('rows', list.map(function (r) { var x = entry(r); return row(esc(r.item) + (x ? word(REVIEW[x.status][0], REVIEW[x.status][1]) : ''), num(r.quantity) + ' ' + esc(r.unit), ['السبب: ' + esc(reason(r)), x && x.status === 'wrong' && back(x), dot([esc(r.who), SEC[r.section], day(dayOf(r.at)) + ' ' + clock(r.at)]), esc(r.store)],
        x && x.status === 'new' && rev.can_review ? go('review', 'مراجعة', x.id) : ''); }), 20, 'هات الأقدم') : line('مفيش نتيجة. غيّر البحث أو الفلترة.');
    }

    function back(x) { return 'أُعيد إلى المخزن ' + num(x.returned) + ' ' + esc(x.unit) + ' · الرد: ' + esc(x.review_note); }

    /* the review: «تمت المراجعة» changes no stock; «غير صحيح» brings the quantity back with a reason, and deletes nothing */
    function reviewing(id) {
      var list = rev.waiting.filter(function (x) { return !id || x.id === id; }); if (!list.length) return;
      win(rev.can_review ? 'مراجعة الهالك' : 'هالك قيد المراجعة', '<p>' + (rev.can_review ? 'خُصمت الكمية من المخزن عند التسجيل. اختيار «غير صحيح» يعيدها.' : 'خُصمت الكمية من المخزن عند التسجيل. المراجعة لرئيس التمريض.') + '</p><p class="ns-err" role="alert" data-ns-err></p><div class="ns-in">' + list.map(function (x) {
        return row(esc(x.item), num(x.quantity) + ' ' + esc(x.unit), ['السبب: ' + esc(x.reason), dot([esc(x.who), day(dayOf(x.at)) + ' ' + clock(x.at)]), dot([esc(x.store), x.lot && 'تشغيلة <bdi dir="ltr">' + esc(x.lot) + '</bdi>'])],
          rev.can_review ? go('seen', 'تمت المراجعة', x.id) + '<button type="button" class="calm-btn quiet" data-ns="wrong" data-v="' + esc(x.id) + '">غير صحيح</button>' : '').replace('class="acts"', 'class="acts two"'); }).join('') + '</div>');
    }
    function wrong(id) {
      var x = rev.waiting.filter(function (r) { return r.id === id; })[0], g = win('هالك غير صحيح', '<p>' + esc(x.item) + '، ' + num(x.quantity) + ' ' + esc(x.unit) + ' من ' + esc(x.who) + '. تُعاد الكمية إلى ' + esc(x.store) + '، ويبقى التسجيل الأصلي ظاهرًا.</p>' +
        '<label>السبب<input class="calm-input" name="why" maxlength="250" autocomplete="off"></label><label>الكمية المرتجعة<input class="calm-input" name="back" inputmode="decimal" autocomplete="off" value="' + num(x.quantity).replace(/,/g, '') + '"></label><p class="ns-err" role="alert" data-ns-err></p>',
        '<button type="submit" class="calm-btn primary">إعادة إلى المخزن</button><button type="button" class="calm-btn outline" data-ns="review">إلغاء</button>');
      g.querySelector('form').onsubmit = function (e) {
        e.preventDefault(); var f = e.target.elements, why = f.why.value.trim(), q = Number(norm(f.back.value)), bad = why.length < 3 ? 'يرجى كتابة السبب' : !(q > 0) ? 'يجب أن تكون الكمية أكبر من صفر' : q > x.quantity ? 'الكمية المسجلة ' + num(x.quantity) + ' ' + x.unit + ' فقط' : '';
        if (bad) { g.querySelector('[data-ns-err]').textContent = bad; return; }
        decide('wrong', { id: id, reason: why, quantity: q });
      };
    }
    function decide(action, p) {
      var me = dlg; if (me.dataset.busy) return; me.dataset.busy = '1'; me.querySelectorAll('.acts button,[type="submit"]').forEach(function (b) { b.disabled = true; });
      ask(action, p).then(function () { return review({ from: st.from, to: st.to }); }).then(function (r) {
        if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(action === 'wrong' ? 'تمت الإعادة إلى المخزن' : 'تمت المراجعة', 'success');
        if (!root.isConnected) return; if (!r) { shut(); return load(); }
        rev = r; shut(); paint(); if (rev.waiting.length) reviewing();
      }, function (e) {
        if (w.console) w.console.warn('nurse_waste', e); if (!me.isConnected) return; delete me.dataset.busy; me.querySelectorAll('button').forEach(function (b) { b.disabled = false; });
        me.querySelector('[data-ns-err]').textContent = /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : 'انقطع الاتصال. يرجى إعادة المحاولة، ولن يتكرر التسجيل.';
      });
    }

    /* ---- صلاحية الأدوية */
    function chosen(v) { return v.rows.filter(function (r) { return (!st.f.store || r.store === st.f.store) && (!st.f.type || r.medicine === (st.f.type === 'medicine')); }); }
    function expiry(v) {
      var rows = chosen(v), by = {}; STATES.forEach(function (s) { by[s] = rows.filter(function (r) { return r.state === s; }); });
      if (!v.rows.length) return empty('box', 'مفيش رصيد في المخازن', 'أول ما بضاعة تدخل مخزن بتاريخ صلاحية هتظهر هنا.');
      var note = '', near = by.soon[0];
      if (st.step === 'all') {
        if (near) note = ['soon', batches(by.soon.length) + ' <em>هتنتهي خلال 3 شهور</em>', 'أقربهم ' + esc(near.item) + '، ' + left(near.days)];
        else if (by.expired.length) note = ['expired', batches(by.expired.length) + ' <em>انتهت صلاحيتها</em>', 'لسه ليها رصيد، وما تتصرفش'];
        else if (by.none.length) note = ['none', batches(by.none.length) + ' <em>من غير تاريخ صلاحية</em>', 'مش هنعرف هتنتهي امتى غير لما التاريخ يتكتب'];
        if (note) note = '<section class="calm-note wait" data-note>' + circle('clock') + '<h3>' + note[1] + '</h3><p>' + note[2] + '</p><div class="calm-acts">' + go('step', 'شوفهم', note[0]) + '</div></section>';
      }
      return note + hero('تشغيلات ليها رصيد', batches(rows.length), by.none.length ? '<em>' + num(by.none.length) + '</em> من غير تاريخ صلاحية' : 'كلها ليها تاريخ صلاحية',
        [['all', rows.length, 'الكل'], ['expired', by.expired.length, 'انتهت'], ['soon', by.soon.length, '3 شهور'], ['later', by.later.length, 'بعد كده'], ['none', by.none.length, 'بلا تاريخ']], st.step) +
        tools('اكتب اسم الصنف') + '<div class="ns-list" data-ns-list>' + expiryRows(by) + '</div>';
    }
    function expiryRows(by) {
      var q = norm(st.q), how = quiet('how', 'إزاي؟'), out = '';
      STATES.forEach(function (s) {
        if (st.step !== 'all' && st.step !== s) return;
        var list = by[s].filter(function (r) { return !q || norm(r.item + ' ' + (r.lot || '')).indexOf(q) >= 0; }); if (!list.length) return;
        var say = s === 'expired' ? line('ما تتصرفش. مسؤول المخزن يسجلها «هالك».') : s === 'none' ? line('اكتبوا الصنف والتاريخ اللي على العلبة، وابعتوهم للإدارة تضيفهم.') : '';
        out += card(s, STATE[s], list.length, say + some(s, list.map(function (r) {
          return row(esc(r.item) + (s === 'expired' ? word('no', 'ما يتصرفش') : s === 'soon' ? word('wait', left(r.days)) : ''), num(r.quantity) + ' ' + esc(r.unit),
            [dot([r.expiry && (s === 'expired' ? 'انتهى ' : 'ينتهي ') + day(r.expiry, true), esc(r.store), r.lot ? 'تشغيلة <bdi dir="ltr">' + esc(r.lot) + '</bdi>' : 'من غير رقم تشغيلة'])]);
        }), st.step === 'all' && !q ? { expired: 20, soon: 20, later: 3, none: 5 }[s] : 50, 'شوف الباقي (#)'), out ? '' : how);
      });
      return out || '<section class="calm-card">' + line('مفيش نتيجة. غيّر البحث أو الفلترة.') + '</section>';
    }

    /* ---- the frame */
    function paint() {
      var v = st.data, body = st.error ? '<section class="calm-note no" role="alert">' + circle('bad') + '<h3>ما قدرناش نفتح <em>' + TITLE[kind] + '</em></h3><p>' + esc(st.error) + '</p><div class="calm-acts">' + go('retry', 'جرّب تاني') + '</div></section>'
        : !v ? '<div class="calm-card calm-empty" role="status">بنحمّل…</div>' : { moves: moves, waste: waste, expiry: expiry }[kind](v);
      root.innerHTML = '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<h2 tabindex="-1">' + TITLE[kind] + '</h2>' + (kind === 'expiry' ? '' : quiet('filter', period())) + icon('close', 'x', 'قفل') + '</header>' + body;
    }
    // typing repaints the list only, so the keyboard stays open
    function relist() { var box = root.querySelector('[data-ns-list]'); if (!box) return; if (kind === 'waste') box.innerHTML = wasteRows(st.data.rows.filter(function (r) { return mine(r) && (!st.f.store || r.store === st.f.store); })); else { var by = {}; STATES.forEach(function (s) { by[s] = chosen(st.data).filter(function (r) { return r.state === s; }); }); box.innerHTML = expiryRows(by); } }

    function win(title, body, foot) {
      if (dlg) dlg.remove();
      dlg = d.createElement('dialog'); dlg.className = 'calm-dlg'; dlg.setAttribute('aria-label', title);
      dlg.innerHTML = '<form novalidate><div class="calm-dlg-h">' + icon('shut', 'back', 'رجوع') + '<h3>' + title + '</h3>' + icon('shut', 'x', 'قفل') + '</div><div class="calm-dlg-b">' + body + '</div>' + (foot ? '<div class="calm-dlg-f">' + foot + '</div>' : '') + '</form>';
      var me = dlg; me.addEventListener('close', function () { me.remove(); if (dlg === me) dlg = null; }); me.addEventListener('click', function (e) { if (e.target === me) me.close(); });
      root.appendChild(me); if (me.showModal) me.showModal(); else me.setAttribute('open', '');
      return me;
    }
    function shut() { if (!dlg) return; if (dlg.close) dlg.close(); else { dlg.remove(); dlg = null; } }
    function list(items) { return '<ul class="ns-how">' + items.map(function (x) { return '<li>' + x + '</li>'; }).join('') + '</ul>'; }
    var HOW = {
      moves: ['«اتسجلت»: الخدمة خلصت، ومستلزماتها اتصرفت عليها أو اتكتب «مفيش مستلزمات». الخدمة اللي ليها مكونات في قايمة الأسعار بتتخصم لوحدها.',
        '«لسه ما سجلوش»: ممرضة خلصت خدمة في الفترة دي ومفيش أي مستلزم متسجل عليها. الاسم من «مين نفّذ الخدمة؟»، ولو فاضي يبقى الممرضة اللي داست «تنفيذ».',
        'مش محسوب: الكشف والاستشارة، والخدمة اللي لسه ما خلصتش، وخدمة خلصها الاستقبال من غير اسم ممرضة. الحضور بالبصمة مش داخل في الحساب.',
        '«اتصرف» و«هالك» عدد مرات التسجيل، مش عدد القطع. النقل بين المخازن مش محسوب فيهم.',
        'القسم من قسم الخدمة. لو مفيش خدمة: من نوع الصنف، وبعده اسم المخزن، وبعده قسم الممرضة.',
        'اليوم من 12 بالليل لـ 12 بالليل.'],
      waste: ['كل مرة اتسجل فيها هالك أو صنف انتهت صلاحيته: الصنف والكمية والسبب ومين سجله وامتى ومن أنهي مخزن.', 'يسجل التمريض من «تسجيل هالك القسم»، ومسؤول المخزن من «تسجيل هالك». تُخصم الكمية فورًا في الحالتين.', 'القسم من نوع الصنف، وبعده اسم المخزن، وبعده قسم اللي سجل.', 'المراجعة لما يسجله التمريض من «تسجيل هالك القسم»: «تمت المراجعة» تعني اطلاع رئيس التمريض، و«غير صحيح» تعيد الكمية إلى المخزن بحركة جديدة مع السبب، ويُعكس قيد الهالك في الحسابات. لا يُحذف التسجيل الأصلي، ويبقى محسوبًا في عدد المرات.'],
      expiry: ['كل تشغيلة لسه ليها رصيد في أي مخزن. نفس الصنف ممكن يظهر أكتر من مرة لو تواريخه مختلفة.', 'التنبيه بيبدأ قبل الانتهاء بـ 3 شهور، واللي انتهى فوق.', 'يوم الصلاحية نفسه لسه ينفع. بعده بيوم يبقى «انتهت».', '«من غير تاريخ»: دخلت المخزن من غير تاريخ. لسه مفيش زرار يكتب التاريخ على تشغيلة قديمة، فالإدارة هي اللي تضيفه.']
    };
    function select(name, label, all, items, on) { return '<label>' + label + '<select class="calm-input" name="' + name + '"><option value="">' + all + '</option>' + items.map(function (x) { return '<option value="' + esc(x[0]) + '"' + (x[0] === on ? ' selected' : '') + '>' + esc(x[1]) + '</option>'; }).join('') + '</select></label>'; }
    function filter() {
      var t = today(), body = '', stores = {}, dates = kind !== 'expiry';
      if (dates) body += '<div class="ns-ch" role="group" aria-label="الفترة">' + [['النهارده', t, t], ['امبارح', move(t, -1), move(t, -1)], ['آخر 7 أيام', move(t, -6), t], ['الشهر ده', t.slice(0, 8) + '01', t]].map(function (x) {
        return '<button type="button" data-ns="range" data-v="' + x[1] + '|' + x[2] + '" aria-pressed="' + (x[1] === st.from && x[2] === st.to) + '">' + x[0] + '</button>'; }).join('') + '</div>' +
        '<div class="ns-dates"><label>من يوم<input class="calm-input" type="date" name="from" value="' + st.from + '" max="' + t + '"></label><label>لحد يوم<input class="calm-input" type="date" name="to" value="' + st.to + '" max="' + t + '"></label></div>';
      if (kind === 'expiry') body += select('type', 'نوع الصنف', 'أدوية ومستلزمات', [['medicine', 'أدوية بس'], ['supply', 'مستلزمات بس']], st.f.type);
      if (kind === 'waste') body += select('section', 'قسم الهالك', 'كل الأقسام', KEYS.map(function (k) { return [k, SEC[k]]; }), st.step);
      if (kind !== 'moves') { ((st.data && st.data.rows) || []).forEach(function (r) { stores[r.store] = 1; }); if (st.f.store) stores[st.f.store] = 1; body += select('store', 'مخزن الصنف', 'كل المخازن', Object.keys(stores).sort().map(function (s) { return [s, s]; }), st.f.store); }
      var g = win(kind === 'moves' ? 'الفترة' : 'فلترة', body + '<p class="ns-err" role="alert" data-ns-err></p>', '<button type="submit" class="calm-btn primary">اعرض</button><button type="button" class="calm-btn outline" data-ns="clear">امسح</button>');
      g.querySelector('form').onsubmit = function (e) {
        e.preventDefault(); var f = e.target, a = dates && f.elements.from.value, b = dates && f.elements.to.value, bad = !dates ? '' : !a || !b ? 'اختار التاريخين' : a > b ? 'تاريخ البداية بعد النهاية' : (Date.parse(b) - Date.parse(a)) / 864e5 > 92 ? 'اختار فترة 3 شهور بالكتير' : '';
        if (bad) { g.querySelector('[data-ns-err]').textContent = bad; return; }
        if (f.elements.store) st.f.store = f.elements.store.value; if (f.elements.type) st.f.type = f.elements.type.value; if (f.elements.section) st.step = f.elements.section.value || 'all';
        shut(); if (dates && (a !== st.from || b !== st.to)) { st.from = a; st.to = b; load(); } else { st.more = {}; paint(); }
      };
    }
    function lacking(v) {
      var p = v.split('|'), rows = st.data.missing.filter(function (x) { return (x.nurse || '') === p[0] && x.section === p[1]; }), who = st.data.people.filter(function (x) { return (x.id || '') === p[0] && x.section === p[1]; })[0], hidden = who.total - who.recorded - rows.length;
      win(who.id ? esc(who.name) : 'من غير اسم ممرضة', '<p>خدمات خلصت ومفيش مستلزمات متسجلة عليها. الاستقبال يقدر يسجل اللي ناقص من «استهلاك أمس»، لحد 14 يوم.</p><div class="ns-in">' + rows.map(function (x) { return row(esc(x.service), when(x.at), [x.file_no ? 'ملف <bdi dir="ltr">' + esc(x.file_no) + '</bdi>' : '']); }).join('') + (hidden > 0 ? line('و' + num(hidden) + ' أقدم. اختار فترة أقصر.') : '') + '</div>');
    }

    function leave() { shut(); if (o.back) o.back(); }
    root = d.createElement('div'); root.className = 'calm calm-one ns'; root.dir = 'rtl'; root.setAttribute('data-ns-screen', kind);
    el.innerHTML = ''; el.classList.add('ns-host'); el.appendChild(root);
    root.addEventListener('click', function (e) {
      var b = e.target.closest('[data-ns]'); if (!b) return; var k = b.dataset.ns, v = b.dataset.v;
      if (k === 'back' || k === 'close') leave();
      else if (k === 'shut') shut();
      else if (k === 'retry') load();
      else if (k === 'step') { st.step = v; st.more = {}; paint(); }
      else if (k === 'more') { var p = v.split('|'); st.more[p[0]] = Number(p[1]); if (root.querySelector('[data-ns-list]')) relist(); else paint(); }
      else if (k === 'how') win('إزاي؟', list(HOW[kind]));
      else if (k === 'services') lacking(v);
      else if (k === 'review') reviewing(v);
      else if (k === 'seen') decide('seen', { id: v });
      else if (k === 'wrong') wrong(v);
      else if (k === 'filter') filter();
      else if (k === 'clear') { st.f = { store: '', type: '' }; if (kind !== 'moves') st.step = 'all'; shut(); if (kind === 'expiry') paint(); else { st.from = ''; load(); } }
      else if (k === 'range') { var f = b.form.elements, r = v.split('|'); f.from.value = r[0]; f.to.value = r[1]; b.parentNode.querySelectorAll('button').forEach(function (x) { x.setAttribute('aria-pressed', String(x === b)); }); }
    });
    root.addEventListener('input', function (e) { if (e.target.matches('[data-ns-q]')) { st.q = e.target.value; st.more = {}; relist(); } });
    return load();
  }
  w.SSMPDNursingStores = { mount: mount };
})(window, document);
