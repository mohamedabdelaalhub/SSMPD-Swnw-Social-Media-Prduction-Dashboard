/* «دليل النظام» (owner 2026-12-08: «اعمل شكل دليل النظام» → approved mockup docs/ui-references/mockups/system-guides.html, «موافق»).
   Every role has the tab. The server decides what each employee sees (RLS on system_guides: his roles, or everything for super_admin
   / general_manager — supabase/migrations/20261208300000_system_guides.sql). Pages are images in the private bucket «system-guides»:
   guide_page_urls() checks access and returns paths, the browser asks Storage for short signed URLs. reaching the last page = mark_guide_read() automatically, once («تم الاطلاع على الدليل ✓» — owner 2026-12-08).
   «مين اطّلع على إيه» (guide_reads_matrix) shows only for super_admin / general_manager — the same roles the server allows. */
(function (w) {
  'use strict';
  var BUCKET = 'system-guides';
  var GROUPS = [
    ['reception', 'الاستقبال', ['reception', 'customer_service']],
    ['finance', 'الحسابات', ['accountant', 'financial_manager']],
    ['nursing', 'التمريض', ['nursing', 'head_nursing', 'doctor_assistant']],
    ['doctors', 'الأطباء', ['sono_doctor', 'psychology_specialist']],
    ['social', 'السوشيال', ['page_manager', 'designer', 'approver']],
    ['contracts', 'التعاقدات', ['contract_manager']],
    ['management', 'الإدارة', ['general_manager', 'super_admin']]
  ];
  var IC = {
    book: '<path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"/><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"/>',
    search: '<circle cx="11" cy="11" r="7"/><path d="M21 21l-4.3-4.3"/>',
    x: '<path d="M18 6L6 18M6 6l12 12"/>',
    dl: '<path d="M12 3v12M7 10l5 5 5-5M5 21h14"/>',
    next: '<path d="M15 18l-6-6 6-6"/>', prev: '<path d="M9 18l6-6-6-6"/>',
    check: '<path d="M20 6L9 17l-5-5"/>', list: '<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>',
    users: '<path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.9M16 3.1a4 4 0 0 1 0 7.8"/>'
  };
  var st = { el: null, guides: [], reads: {}, covers: {}, filter: 'all', group: '', q: '', reader: null, sheet: false, view: 'list', tocHidden: false,
             mx: { role: '', q: '', offset: 0, limit: 20, data: null, busy: false }, keyHook: null };

  function e(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function ic(k, size) { return '<svg class="sg-i" viewBox="0 0 24 24" width="' + (size || 18) + '" height="' + (size || 18) + '" aria-hidden="true">' + IC[k] + '</svg>'; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c) return Promise.reject(new Error('تعذّر الاتصال بقاعدة البيانات.'));
    return c.rpc(name, args || {}).then(function (r) { if (r.error) throw r.error; return r.data; });
  }
  function me() { return (w.SSMPDAuth && w.SSMPDAuth.currentAdmin) || {}; }
  function isBoss() { var a = me(); return !!(w.SSMPDRoles && w.SSMPDRoles.hasAnyRole(a, ['super_admin', 'general_manager'])); }
  function toast(t, bad) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(t, bad ? 'error' : 'success'); }
  function msg(err) { var m = String(err && err.message || err || ''); return /[؀-ۿ]/.test(m) ? m : 'تعذّر تنفيذ العملية. حاول مرة تانية.'; }
  function fold(t) { return String(t || '').toLowerCase().replace(/[ً-ْٰـ]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (d) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(d); }).replace(/\s+/g, ' ').trim(); }
  function day(v) { var d = new Date(v); return isNaN(d) ? '—' : d.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', year: 'numeric' }); }
  function isNew(g) { var t = Date.parse(g.updated_at); return !isNaN(t) && Date.now() - t < 7 * 864e5; }
  function isRead(g) { return !!st.reads[g.id + ':' + g.version]; }
  function titles(g) { return Array.isArray(g.page_titles) ? g.page_titles : []; }
  function groupOf(g) { var rs = g.roles || []; for (var i = 0; i < GROUPS.length; i++) for (var j = 0; j < rs.length; j++) if (GROUPS[i][2].indexOf(rs[j]) !== -1) return GROUPS[i]; return ['other', 'أدلة عامة', []]; }
  function myGroupLabel() { var a = me(), rs = w.SSMPDRoles ? w.SSMPDRoles.rolesOf(a) : [a.role]; for (var i = 0; i < GROUPS.length; i++) for (var j = 0; j < rs.length; j++) if (GROUPS[i][2].indexOf(rs[j]) !== -1) return GROUPS[i][1]; return (w.SSMPDRoles && w.SSMPDRoles.ALL[a.role]) || ''; }

  function sign(paths) {
    var c = client(); if (!c || !paths.length) return Promise.resolve({});
    return c.storage.from(BUCKET).createSignedUrls(paths, 600).then(function (r) {
      if (r.error) throw r.error; var out = {}; (r.data || []).forEach(function (x) { if (x && x.signedUrl) out[x.path] = x.signedUrl; }); return out;
    });
  }

  function load() {
    var c = client(); st.el.innerHTML = shell('<div class="calm-card sg-card"><p class="sg-muted" role="status">جاري تحميل الأدلة…</p></div>');
    if (!c) { body('<div class="calm-card sg-card"><p class="sg-err">تعذّر الاتصال بقاعدة البيانات.</p></div>'); return; }
    Promise.all([
      c.from('system_guides').select('id,slug,title,summary,roles,pages,page_titles,pdf_path,pages_prefix,version,sort,updated_at').eq('is_active', true).order('sort').order('title'),
      c.from('guide_reads').select('guide_id,version').eq('admin_id', me().id || '00000000-0000-0000-0000-000000000000')
    ]).then(function (res) {
      if (res[0].error) throw res[0].error;
      st.guides = res[0].data || []; st.reads = {};
      (res[1].data || []).forEach(function (r) { st.reads[r.guide_id + ':' + r.version] = true; });
      paint(); loadCovers();
    }).catch(function (err) {
      var m = String(err && err.message || '');
      body('<div class="calm-card sg-card"><p class="sg-err">' + (/system_guides/.test(m) ? 'دليل النظام لسه ماتفعّلش على السيرفر.' : e(msg(err))) + '</p></div>');
    });
  }
  function loadCovers() {
    st.guides.forEach(function (g) {
      if (!g.pages || st.covers[g.id]) return;
      rpc('guide_page_urls', { p_guide: g.id, p_from: 1, p_to: 1 }).then(function (r) {
        var p = r && r.items && r.items[0] && r.items[0].path; return p ? sign([p]).then(function (m) { return m[p]; }) : null;
      }).then(function (url) {
        if (!url) return; st.covers[g.id] = url;
        var box = st.el.querySelector('[data-sg-cover="' + g.id + '"]'); if (box) box.innerHTML = '<img alt="" src="' + e(url) + '">';
      }).catch(function () { /* the card keeps its title placeholder */ });
    });
  }

  function shell(inner) { return '<div class="calm sg" dir="rtl">' + inner + '</div>'; }
  function body(inner) { var root = st.el.querySelector('.sg'); if (root) root.innerHTML = inner; else st.el.innerHTML = shell(inner);
    // the reader is a full-screen page on phones (owner 2026-12-08 «صفحة كبيرة»); every other view gives the root back
    root = st.el.querySelector('.sg'); if (root) root.classList.toggle('sg-reading', !!st.reader && st.view !== 'reads'); }

  // ── list ──
  function card(g) {
    var th = st.covers[g.id] ? '<img alt="" src="' + e(st.covers[g.id]) + '">' : '<div class="sg-ph"><b>' + e(g.title) + '</b><small>' + e(groupOf(g)[1]) + '</small></div>';
    return '<article class="sg-g">' +
      '<button type="button" class="sg-th" data-sg-open="' + e(g.id) + '" aria-label="افتح ' + e(g.title) + '"><span class="sg-cover" data-sg-cover="' + e(g.id) + '">' + th + '</span>' +
        (isNew(g) ? '<span class="calm-status orange sg-tag">جديد</span>' : '') + '</button>' +
      '<div class="sg-bd"><b>' + e(g.title) + '</b>' + (g.summary ? '<p>' + e(g.summary) + '</p>' : '') +
      '<div class="sg-meta"><span>اتحدّث ' + e(day(g.updated_at)) + '</span><span><bdi dir="ltr">' + (g.pages || 0) + '</bdi> صفحة</span>' +
      (isRead(g) ? '<span class="calm-status sg-pos sg-read">تم الاطلاع ✓</span>' : '<span class="calm-status sg-read">لم يطّلع بعد</span>') + '</div>' +
      '<button type="button" class="calm-btn soft sg-open" data-sg-open="' + e(g.id) + '">' + ic('book') + 'افتح الدليل</button></div></article>';
  }
  function paint() {
    if (st.view === 'reads') return paintReads();
    if (st.reader) return paintReader();
    var boss = isBoss(), all = st.guides, unread = all.filter(function (g) { return !isRead(g); }), fresh = all.filter(isNew);
    var head = '<section class="calm-card sg-card sg-head"><div class="sg-hrow"><span class="calm-halo">' + ic('book') + '</span><div class="sg-grow"><h2>دليل النظام</h2>' +
      '<p>' + (boss ? 'كل الأدلة — اختار الدور أو دوّر' : 'الأدلة الخاصة بدورك: ' + e(myGroupLabel())) + '</p></div>' +
      (boss ? '<button type="button" class="calm-btn outline" data-sg-reads>' + ic('users') + 'مين اطّلع على إيه</button>' : '') + '</div>' +
      '<label class="calm-search sg-search">' + ic('search') + '<input type="search" data-sg-q value="' + e(st.q) + '" placeholder="دوّر في الأدلة وعناوين الصفحات… (مثلاً: الخصم، تقفيل، الحضور)" aria-label="دوّر في الأدلة وعناوين الصفحات">' +
      (st.q ? '<button type="button" class="calm-icon-btn sg-x" data-sg-qx aria-label="امسح البحث">' + ic('x', 16) + '</button>' : '') + '</label>' +
      '<div class="sg-pills" role="group" aria-label="فلترة">' +
      pill('all', 'كل ' + (boss ? 'الأدلة' : 'أدلتك'), all.length) + pill('unread', 'لم يطّلع بعد', unread.length) + pill('new', 'جديد', fresh.length) + '</div>' +
      (boss ? '<div class="sg-pills sg-roles" role="group" aria-label="الدور">' + rolePill('', 'كل الأدوار') +
        GROUPS.filter(function (gr) { return all.some(function (g) { return groupOf(g)[0] === gr[0]; }); }).map(function (gr) { return rolePill(gr[0], gr[1]); }).join('') + '</div>' : '') +
      '</section>';
    if (st.q.trim()) return body(head + searchHtml()), wire();
    var list = all.filter(function (g) { return st.filter === 'unread' ? !isRead(g) : st.filter === 'new' ? isNew(g) : true; })
      .filter(function (g) { return !st.group || groupOf(g)[0] === st.group; });
    var html;
    if (!all.length) html = '<section class="calm-card sg-card sg-empty"><span class="calm-halo grey">' + ic('book') + '</span><b>لسه مفيش أدلة لدورك</b><p>أول ما الإدارة ترفع دليل يخص شغلك هيظهر هنا.</p></section>';
    else if (!list.length) html = '<section class="calm-card sg-card sg-empty"><b>مفيش أدلة بالفلتر ده</b><button type="button" class="calm-btn quiet" data-sg-filter="all">اعرض كل الأدلة</button></section>';
    else if (boss && !st.group) {
      var by = {}; list.forEach(function (g) { var gr = groupOf(g); (by[gr[0]] = by[gr[0]] || { l: gr[1], items: [] }).items.push(g); });
      html = Object.keys(by).map(function (k) { return '<section class="sg-sec"><div class="sg-st"><h3>' + e(by[k].l) + '</h3><span><bdi dir="ltr">' + by[k].items.length + '</bdi> دليل</span></div><div class="sg-grid">' + by[k].items.map(card).join('') + '</div></section>'; }).join('');
    } else html = '<section class="sg-sec"><div class="sg-grid">' + list.map(card).join('') + '</div></section>';
    body(head + html); wire();
  }
  function pill(k, label, n) { return '<button type="button" class="sg-pill' + (st.filter === k ? ' on' : '') + '" data-sg-filter="' + k + '" aria-pressed="' + (st.filter === k) + '">' + e(label) + ' <em><bdi dir="ltr">' + n + '</bdi></em></button>'; }
  function rolePill(k, label) { return '<button type="button" class="sg-pill' + (st.group === k ? ' on' : '') + '" data-sg-group="' + k + '" aria-pressed="' + (st.group === k) + '">' + e(label) + '</button>'; }

  function searchHits() {
    var q = fold(st.q); if (!q) return [];
    var hits = [];
    st.guides.forEach(function (g) {
      if (fold(g.title).indexOf(q) !== -1 || fold(g.summary).indexOf(q) !== -1) hits.push({ g: g, n: 1, t: g.title, whole: true });
      titles(g).forEach(function (t, i) { if (fold(t).indexOf(q) !== -1) hits.push({ g: g, n: i + 1, t: t }); });
    });
    return hits.slice(0, 60);
  }
  function searchHtml() {
    var hits = searchHits();
    if (!hits.length) return '<section class="calm-card sg-card sg-empty"><b>مفيش نتايج لـ«' + e(st.q) + '»</b><p>جرّب كلمة تانية أو امسح البحث.</p></section>';
    return '<section class="calm-card sg-card"><div class="sg-st"><h3>النتايج</h3><span><bdi dir="ltr">' + hits.length + '</bdi> نتيجة</span></div><div class="sg-res">' +
      hits.map(function (h) {
        return '<button type="button" class="sg-hit" data-sg-open="' + e(h.g.id) + '" data-sg-page="' + h.n + '"><span class="sg-tx"><b>' + e(h.t) + '</b><small>' + e(h.g.title) + '</small></span>' +
          '<span class="sg-pg">' + (h.whole ? 'افتح الدليل' : 'صفحة <bdi dir="ltr">' + h.n + '</bdi> ←') + '</span></button>';
      }).join('') + '</div></section>';
  }

  // ── reader ──
  function openGuide(id, page) {
    var g = st.guides.filter(function (x) { return x.id === id; })[0]; if (!g) return;
    st.reader = { g: g, page: Math.max(1, Math.min(page || 1, g.pages || 1)), urls: {}, items: [], pdf: null, busy: true, anim: '', pre: {} };
    paintReader();
    rpc('guide_page_urls', { p_guide: g.id, p_from: 1, p_to: g.pages || null }).then(function (r) {
      st.reader.items = (r && r.items) || [];
      var paths = st.reader.items.map(function (x) { return x.path; });
      return sign(paths).then(function (m) { st.reader.items.forEach(function (x) { st.reader.urls[x.n] = m[x.path] || ''; }); st.reader.pdf = r && r.pdf_path; });
    }).catch(function (err) { toast(msg(err), true); }).then(function () { if (st.reader) { st.reader.busy = false; paintReader(); } });
  }
  function closeReader() { st.reader = null; st.sheet = false; paint(); }
  // how: 'next' / 'prev' → the new page slides in from that side (buttons, keys); 'swipe' → the finger already moved it; '' → jump (TOC, search)
  function go(n, how) {
    var R = st.reader; if (!R) return; var max = R.g.pages || 1, to = Math.max(1, Math.min(max, n));
    R.anim = (how === 'next' || how === 'prev') && to !== R.page ? how : ''; R.page = to; st.sheet = false; paintReader();
    var s = st.el.querySelector('.sg-slide.cur'); if (s && s.scrollIntoView && how !== 'swipe') try { s.scrollIntoView({ block: 'nearest' }); } catch (x) {}
  }
  // the pages around the current one are fetched before the finger gets there (n-1 and n+1 are also in the track, n+2 here)
  function preload(R) {
    [R.page - 1, R.page + 1, R.page + 2].forEach(function (n) {
      var u = R.urls[n]; if (!u || R.pre[n]) return; var im = new Image(); im.decoding = 'async'; im.src = u; R.pre[n] = im;
    });
  }
  function slide(R, n, cls) {
    var t = titles(R.g)[n - 1] || '', url = R.urls[n], cur = cls === 'cur';
    return '<div class="sg-slide ' + cls + (cur && R.anim ? ' in-' + R.anim : '') + '"' + (cur ? '' : ' aria-hidden="true"') + ' data-sg-n="' + n + '">' +
      '<div class="sg-sheet-page">' + (url ? '<img alt="' + (cur ? 'صفحة ' + n + ': ' + e(t) : '') + '" src="' + e(url) + '" draggable="false">' :
        (cur ? '<p class="sg-muted" role="status">' + (R.busy ? 'جاري تحميل الصفحة…' : 'الصفحة دي مش متاحة دلوقتي.') + '</p>' : '')) + '</div></div>';
  }
  function tocHtml(R) {
    var ts = titles(R.g), n = R.g.pages || ts.length;
    var li = []; for (var i = 1; i <= n; i++) li.push('<li><button type="button" class="' + (i === R.page ? 'on' : i < R.page ? 'done' : '') + '" data-sg-go="' + i + '"' + (i === R.page ? ' aria-current="page"' : '') + '><em><bdi dir="ltr">' + i + '</bdi></em><span>' + e(ts[i - 1] || ('صفحة ' + i)) + '</span>' + (i < R.page ? ic('check', 14) : '') + '</button></li>');
    return '<ol class="sg-toc-list">' + li.join('') + '</ol>';
  }
  function paintReader() {
    var R = st.reader, g = R.g, n = g.pages || 1, t = titles(g)[R.page - 1] || '', last = R.page >= n, read = isRead(g);
    var head = '<section class="calm-card sg-card sg-rh"><div class="sg-grow"><h2>' + e(g.title) + '</h2><small>صفحة <bdi dir="ltr">' + R.page + '</bdi> من <bdi dir="ltr">' + n + '</bdi>' + (t ? '<span class="sg-rt"> · ' + e(t) + '</span>' : '') + '<span class="sg-rg"> · ' + e(groupOf(g)[1]) + '</span></small></div>' +
      '<button type="button" class="calm-btn outline sg-only-d" data-sg-tocside aria-pressed="' + !st.tocHidden + '">' + ic('list') + (st.tocHidden ? 'إظهار الفهرس' : 'إخفاء الفهرس') + '</button>' +
      '<button type="button" class="calm-btn outline sg-pdfb" data-sg-pdf' + (R.pdf ? '' : ' disabled') + ' aria-label="تنزيل PDF">' + ic('dl') + '<span class="sg-dl">تنزيل PDF</span></button>' +
      '<button type="button" class="calm-icon-btn" data-sg-close aria-label="قفل الدليل">' + ic('x') + '</button></section>';
    // one big page. The track holds next | current | previous from left to right: in an Arabic book the next page comes from the left,
    // so dragging the finger to the RIGHT brings the next page and to the LEFT goes back (owner 2026-12-08).
    var track = '<div class="sg-track" dir="ltr">' + (R.page < n ? slide(R, R.page + 1, 'nx') : '') + slide(R, R.page, 'cur') + (R.page > 1 ? slide(R, R.page - 1, 'pv') : '') + '</div>';
    var page = '<section class="calm-card sg-card sg-page"><div class="sg-stage" data-sg-stage aria-roledescription="صفحات الدليل — اسحب يمين للصفحة الجاية وشمال للي فاتت">' + track + '</div>' +
      '<div class="sg-nav"><button type="button" class="calm-btn outline" data-sg-prev' + (R.page <= 1 ? ' disabled' : '') + ' aria-label="الصفحة اللي فاتت">' + ic('prev') + '<span>السابقة</span></button>' +
      '<span class="sg-bar" aria-hidden="true"><i style="width:' + Math.round(R.page / n * 100) + '%"></i></span><span class="sg-ct"><bdi dir="ltr">' + R.page + ' / ' + n + '</bdi></span>' +
      '<button type="button" class="calm-btn outline sg-only-m" data-sg-toc aria-label="فهرس الصفحات">' + ic('list') + '<span>الفهرس</span></button>' +
      '<button type="button" class="calm-btn primary" data-sg-next' + (last ? ' disabled' : '') + ' aria-label="الصفحة الجاية"><span>التالية</span>' + ic('next') + '</button></div>' +
      // owner 2026-12-08: «شيل الجملة بتاعت قريته دي خالص، لما يخلص يظهر فقط تم الاطلاع علي الدليل» — no hint, no button: reaching the
      // last page records it by itself; afterwards (and on any page of a guide already seen at this version) only a small line.
      (read ? '<div class="sg-seen" role="status">تم الاطلاع على الدليل ✓</div>' :
        R.markErr ? '<div class="sg-seen sg-fail" role="status"><button type="button" class="calm-btn quiet" data-sg-retry>ماتسجّلش — حاول تاني</button></div>' : '') + '</section>';
    var toc = '<aside class="calm-card sg-card sg-toc"><h3>فهرس الصفحات</h3>' + tocHtml(R) + '</aside>';
    var sheet = st.sheet ? '<div class="sg-scrim" data-sg-sheetx></div><div class="sg-bsheet" role="dialog" aria-modal="true" aria-label="فهرس الصفحات"><span class="sg-handle"></span>' +
      '<div class="sg-bhd"><b>فهرس الصفحات</b><button type="button" class="calm-icon-btn" data-sg-sheetx aria-label="قفل الفهرس">' + ic('x') + '</button></div>' + tocHtml(R) + '</div>' : '';
    body(head + '<div class="sg-reader' + (st.tocHidden ? ' no-toc' : '') + '">' + toc + page + '</div>' + sheet); R.anim = ''; wire(); wireSwipe(); preload(R);
    if (last && !read && !R.marking && !R.markErr) markRead();
    // the soft skeleton behind a page stops as soon as its image is in
    st.el.querySelectorAll('.sg-sheet-page img').forEach(function (img) {
      function ok() { if (img.parentNode) img.parentNode.classList.add('ok'); }
      if (img.complete && img.naturalWidth) ok(); else img.addEventListener('load', ok, { once: true });
    });
  }
  // swipe (owner 2026-12-08 «اسحب الصفحات يمين وشمال»): one finger, mostly sideways, page not zoomed → the track follows the finger;
  // past 20 % of the width (or a quick flick) it slides on, otherwise it snaps back. Two fingers / zoomed page / vertical drag are left
  // alone, so pinch-zoom and scrolling keep working (the stage is touch-action: pan-y pinch-zoom).
  function wireSwipe() {
    var R = st.reader, stage = st.el.querySelector('[data-sg-stage]'), track = stage && stage.querySelector('.sg-track'); if (!R || !track) return;
    var max = R.g.pages || 1, s = null;
    // not zoomed in, and the page itself is not wider than the screen (then a sideways move pans the page, it doesn't turn it)
    function free() { var vv = w.visualViewport, pg = track.querySelector('.sg-slide.cur .sg-sheet-page'); return !(vv && vv.scale > 1.01) && !(pg && pg.getBoundingClientRect().width > stage.clientWidth + 1); }
    function snap(x, done) {
      track.classList.remove('drag'); track.classList.add('snap'); track.style.transform = 'translateX(' + x + 'px)';
      var fin = false; function f() { if (fin) return; fin = true; track.classList.remove('snap'); if (done) done(); }
      track.addEventListener('transitionend', f, { once: true }); setTimeout(f, 320);
    }
    function cancel() { if (s && s.lock === 'x') snap(0); s = null; }
    stage.addEventListener('touchstart', function (ev) {
      if (ev.touches.length !== 1 || !free()) { cancel(); return; }
      var p = ev.touches[0]; s = { x: p.clientX, y: p.clientY, t: Date.now(), dx: 0, lock: null, wd: stage.clientWidth || 1 };
    }, { passive: true });
    stage.addEventListener('touchmove', function (ev) {
      if (!s) return; if (ev.touches.length !== 1 || !free()) { cancel(); return; }
      var p = ev.touches[0], dx = p.clientX - s.x, dy = p.clientY - s.y;
      if (!s.lock) { if (Math.abs(dx) <= 10 && Math.abs(dy) <= 10) return; s.lock = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y'; if (s.lock === 'x') track.classList.add('drag'); }
      if (s.lock !== 'x') return;
      if (ev.cancelable) ev.preventDefault();
      var can = dx > 0 ? R.page < max : R.page > 1; s.dx = can ? dx : dx * 0.25; track.style.transform = 'translateX(' + s.dx + 'px)';
    }, { passive: false });
    stage.addEventListener('touchend', function () {
      if (!s) return; var S = s; s = null; if (S.lock !== 'x') return;
      var dir = S.dx > 0 ? 1 : -1, to = R.page + dir, fast = Math.abs(S.dx) / Math.max(1, Date.now() - S.t) > 0.5;
      if ((Math.abs(S.dx) > S.wd * 0.2 || (fast && Math.abs(S.dx) > 30)) && to >= 1 && to <= max) snap(dir * S.wd, function () { if (st.reader === R) go(to, 'swipe'); });
      else snap(0);
    }, { passive: true });
    stage.addEventListener('touchcancel', cancel, { passive: true });
  }
  function downloadPdf() {
    var R = st.reader; if (!R || !R.pdf) return; var c = client(); if (!c) return;
    c.storage.from(BUCKET).createSignedUrl(R.pdf, 600, { download: (R.g.slug || 'guide') + '.pdf' }).then(function (r) {
      if (r.error) throw r.error; var a = document.createElement('a'); a.href = r.data.signedUrl; a.rel = 'noopener'; a.target = '_blank'; document.body.appendChild(a); a.click(); a.remove();
    }).catch(function (err) { toast(msg(err), true); });
  }
  // called once when the last page is reached (never twice: R.marking while it runs, then the guide is «تم الاطلاع» at this version)
  function markRead() {
    var R = st.reader; if (!R || R.marking || isRead(R.g)) return; R.marking = true; R.markErr = false;
    rpc('mark_guide_read', { p_guide: R.g.id, p_version: R.g.version }).then(function () {
      st.reads[R.g.id + ':' + R.g.version] = true; R.marking = false; if (st.reader === R) paintReader();
    }).catch(function () { R.marking = false; R.markErr = true; if (st.reader === R) paintReader(); });
  }

  // ── «مين اطّلع على إيه» (super_admin / general_manager) ──
  function openReads() { if (!isBoss()) return; st.view = 'reads'; st.mx.offset = 0; loadReads(); }
  function loadReads() {
    var M = st.mx; M.busy = true; paintReads();
    var role = '';
    if (M.role) { var gr = GROUPS.filter(function (x) { return x[0] === M.role; })[0]; role = gr ? gr[2].join(',') : ''; }
    rpc('guide_reads_matrix', { p_role: role || null, p_search: M.q || null, p_limit: M.limit, p_offset: M.offset })
      .then(function (d) { M.data = d; }).catch(function (err) { M.data = null; toast(msg(err), true); })
      .then(function () { M.busy = false; if (st.view === 'reads') paintReads(); });
  }
  function paintReads() {
    var M = st.mx, d = M.data || { rows: [], total: 0 }, rows = d.rows || [];
    var cols = []; rows.forEach(function (r) { (r.guides || []).forEach(function (g) { if (!cols.some(function (c) { return c.guide_id === g.guide_id; })) cols.push({ guide_id: g.guide_id, title: g.title }); }); });
    var done = 0, tot = 0; rows.forEach(function (r) { (r.guides || []).forEach(function (g) { tot++; if (g.read) done++; }); });
    var head = '<section class="calm-card sg-card sg-rh"><div class="sg-grow"><h2>مين اطّلع على إيه</h2><small>كل موظف × أدلة دوره — ✓ تم الاطلاع، أو لم يطّلع بعد</small></div>' +
      '<button type="button" class="calm-icon-btn" data-sg-readsx aria-label="رجوع للأدلة">' + ic('x') + '</button></section>';
    var sum = '<div class="sg-sum"><div class="calm-card sg-card"><b><bdi dir="ltr">' + (d.total || 0) + '</bdi></b><span>موظف</span></div><div class="calm-card sg-card"><b><bdi dir="ltr">' + done + '</bdi></b><span>تم الاطلاع ✓ في الصفحة دي</span></div><div class="calm-card sg-card"><b><bdi dir="ltr">' + (tot - done) + '</bdi></b><span>لم يطّلع بعد</span></div></div>';
    var tools = '<label class="calm-search sg-search">' + ic('search') + '<input type="search" data-sg-mq value="' + e(M.q) + '" placeholder="دوّر باسم الموظف…" aria-label="دوّر باسم الموظف"></label>' +
      '<div class="sg-pills" role="group" aria-label="الدور">' + ['', 'reception', 'finance', 'nursing', 'doctors', 'social'].map(function (k) {
        var gr = GROUPS.filter(function (x) { return x[0] === k; })[0]; return '<button type="button" class="sg-pill' + (M.role === k ? ' on' : '') + '" data-sg-mrole="' + k + '" aria-pressed="' + (M.role === k) + '">' + (gr ? e(gr[1]) : 'كل الأدوار') + '</button>';
      }).join('') + '</div>';
    var table = M.busy && !M.data ? '<p class="sg-muted" role="status">جاري التحميل…</p>' : !rows.length ? '<p class="sg-muted">مفيش موظفين بالفلتر ده.</p>' :
      '<div class="sg-mxw"><table class="sg-mx"><thead><tr><th>الموظف</th>' + cols.map(function (c) { return '<th>' + e(c.title) + '</th>'; }).join('') + '</tr></thead><tbody>' +
      rows.map(function (r) {
        var by = {}; (r.guides || []).forEach(function (g) { by[g.guide_id] = g.read; });
        return '<tr><td><b>' + e(r.name || '—') + '</b><small>' + e((w.SSMPDRoles && w.SSMPDRoles.ALL[r.role]) || r.role || '') + '</small></td>' + cols.map(function (c) {
          return '<td>' + (!(c.guide_id in by) ? '<span class="sg-na">—</span>' : by[c.guide_id] ? '<span class="sg-ok">✓</span>' : '<span class="sg-no">لم يطّلع بعد</span>') + '</td>';
        }).join('') + '</tr>';
      }).join('') + '</tbody></table></div>' +
      '<div class="sg-mcards">' + rows.map(function (r) {
        return '<div class="sg-mcard"><b>' + e(r.name || '—') + '</b><div class="sg-row">' + (r.guides || []).map(function (g) { return '<span class="calm-status' + (g.read ? ' sg-pos' : '') + '">' + e(g.title) + (g.read ? ' · تم الاطلاع ✓' : ' · لم يطّلع بعد') + '</span>'; }).join('') + '</div></div>';
      }).join('') + '</div>';
    var pages = Math.max(1, Math.ceil((d.total || 0) / M.limit)), cur = Math.floor(M.offset / M.limit) + 1;
    var pager = (d.total || 0) > M.limit ? '<div class="sg-pager"><span>عرض <bdi dir="ltr">' + (M.offset + 1) + '–' + Math.min(M.offset + M.limit, d.total) + '</bdi> من <bdi dir="ltr">' + d.total + '</bdi></span>' +
      '<span class="sg-ps"><button type="button" class="calm-btn outline" data-sg-mpage="-1"' + (cur <= 1 ? ' disabled' : '') + '>السابقة</button><bdi dir="ltr">' + cur + ' / ' + pages + '</bdi>' +
      '<button type="button" class="calm-btn outline" data-sg-mpage="1"' + (cur >= pages ? ' disabled' : '') + '>التالية</button></span></div>' : '';
    body(head + sum + '<section class="calm-card sg-card">' + tools + table + pager + '</section>'); wire();
  }

  // ── events ──
  var qTimer = null, mqTimer = null;
  function wire() {
    var root = st.el.querySelector('.sg'); if (!root) return;
    root.onclick = function (ev) {
      var t = ev.target.closest('button,[data-sg-sheetx]'); if (!t || !root.contains(t)) return;
      if (t.hasAttribute('data-sg-open')) openGuide(t.getAttribute('data-sg-open'), +t.getAttribute('data-sg-page') || 1);
      else if (t.hasAttribute('data-sg-filter')) { st.filter = t.getAttribute('data-sg-filter'); paint(); }
      else if (t.hasAttribute('data-sg-group')) { st.group = t.getAttribute('data-sg-group'); paint(); }
      else if (t.hasAttribute('data-sg-qx')) { st.q = ''; paint(); focusQ(); }
      else if (t.hasAttribute('data-sg-close')) closeReader();
      else if (t.hasAttribute('data-sg-prev')) go(st.reader.page - 1, 'prev');
      else if (t.hasAttribute('data-sg-next')) go(st.reader.page + 1, 'next');
      else if (t.hasAttribute('data-sg-tocside')) { st.tocHidden = !st.tocHidden; paintReader(); }
      else if (t.hasAttribute('data-sg-go')) go(+t.getAttribute('data-sg-go'));
      else if (t.hasAttribute('data-sg-toc')) { st.sheet = true; paintReader(); }
      else if (t.hasAttribute('data-sg-sheetx')) { st.sheet = false; paintReader(); }
      else if (t.hasAttribute('data-sg-pdf')) downloadPdf();
      else if (t.hasAttribute('data-sg-retry')) { st.reader.markErr = false; markRead(); }
      else if (t.hasAttribute('data-sg-reads')) openReads();
      else if (t.hasAttribute('data-sg-readsx')) { st.view = 'list'; paint(); }
      else if (t.hasAttribute('data-sg-mrole')) { st.mx.role = t.getAttribute('data-sg-mrole'); st.mx.offset = 0; loadReads(); }
      else if (t.hasAttribute('data-sg-mpage')) { st.mx.offset = Math.max(0, st.mx.offset + (+t.getAttribute('data-sg-mpage')) * st.mx.limit); loadReads(); }
    };
    var q = root.querySelector('[data-sg-q]');
    if (q) q.oninput = function () { clearTimeout(qTimer); var v = q.value; qTimer = setTimeout(function () { st.q = v; paint(); focusQ(); }, 120); };
    var mq = root.querySelector('[data-sg-mq]');
    if (mq) mq.oninput = function () { clearTimeout(mqTimer); var v = mq.value; mqTimer = setTimeout(function () { st.mx.q = v; st.mx.offset = 0; loadReads(); var x = st.el.querySelector('[data-sg-mq]'); if (x) { x.focus(); x.setSelectionRange(x.value.length, x.value.length); } }, 250); };
  }
  function focusQ() { var x = st.el.querySelector('[data-sg-q]'); if (x) { x.focus(); try { x.setSelectionRange(x.value.length, x.value.length); } catch (er) {} } }
  function onKey(ev) {
    if (!st.el || !document.body.contains(st.el)) { document.removeEventListener('keydown', onKey); st.keyHook = null; return; }
    if (ev.key === 'Escape') { if (st.sheet) { st.sheet = false; paintReader(); } else if (st.reader) closeReader(); else if (st.view === 'reads') { st.view = 'list'; paint(); } }
    else if (st.reader && !st.sheet && !/input|textarea|select/i.test((ev.target && ev.target.tagName) || '')) { if (ev.key === 'ArrowLeft') go(st.reader.page + 1, 'next'); else if (ev.key === 'ArrowRight') go(st.reader.page - 1, 'prev'); }
  }

  function render(container) {
    st.el = container; st.reader = null; st.sheet = false; st.view = 'list'; st.q = ''; st.filter = 'all'; st.group = '';
    if (!st.keyHook) { st.keyHook = onKey; document.addEventListener('keydown', onKey); }
    load();
  }
  w.SSMPDSystemGuides = { render: render, _fold: fold };
})(window);
