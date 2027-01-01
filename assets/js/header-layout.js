/* Top header — one tidy row (owner 2026-12-20 «ابني الهيدر», approved mockup docs/ui-references/mockups/2026-12-20-header/header-*.png).
   Right: back + logo + the full page title (the centre name is hidden, the logo is enough). Centre: a wide search
   «ابحث عن مريض أو شاشة…» («/» or Ctrl+K opens it). Left: «للاعتماد N» (the approvals count, approvals-banner.js), «تسليمات N»
   (only when there are some, finance-handover-inbox.js), رسائل الفريق, the bell with ONE count, the branch, then the avatar menu.
   The avatar menu now also holds «ادخل وضع التجربة» (practice-mode.js), «طلب تعديل» (the pencil, modification-request.js),
   «مساعدة الداشبورد» (the «?»), ابعت شكر لزميل, اللغة and «تشخيص النظام» (the orange «!» circle, system-diagnostics-launcher.js).
   Owner, live on his phone (2026-12-20): the big orange approvals banner is the signal, so the small «للاعتماد» button is hidden; the
   avatar is a ☰ «القائمة» button (no photo in the header); «تشخيص النظام» lives in the menu, with a coloured dot on ☰ when orange/red.
   Nothing is removed (rule 11): every original control stays in the page, hidden only by header-layout.css, and each new entry just
   clicks the original, so its own module keeps doing the work. Phones (≤860px): row 1 = back, logo, title, avatar; row 2 = labelled
   icons. Every icon has a tooltip (title). Esc or a click outside closes the menu. */
(function (w, d) {
  'use strict';
  var timer = 0;
  var ICON = {
    check: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="4" width="16" height="16" rx="4"></rect><path d="m8.5 12.5 2.5 2.5 5-5.5"></path></svg>',
    hand: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 8h12l-3-3M20 16H8l3 3"></path></svg>',
    flask: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 3h6M10 3v6l-5 9a2 2 0 0 0 2 3h10a2 2 0 0 0 2-3l-5-9V3"></path><path d="M7.5 15h9"></path></svg>',
    menu: '<svg class="hx-burger" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16"></path></svg>',
    pin: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 21s-6.5-5.6-6.5-11a6.5 6.5 0 0 1 13 0c0 5.4-6.5 11-6.5 11z"></path><circle cx="12" cy="10" r="2.4"></circle></svg>',
    lock: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="5" y="10.5" width="14" height="10" rx="2.5"></rect><path d="M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5"></path></svg>',
    ask: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 5h16v11H9l-5 4z"></path><path d="M9.8 8.8a2.2 2.2 0 1 1 3 2c-.6.3-.8.6-.8 1.2M12 13.9v.1"></path></svg>',
    pen: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16z"></path><path d="M13.5 6.5l4 4"></path></svg>'
  };
  function q(s, r) { return (r || d).querySelector(s); }
  function setAttr(el, k, v) { if (el && el.getAttribute(k) !== v) el.setAttribute(k, v); }
  function setText(el, v) { if (el && el.textContent !== v) el.textContent = v; }

  /* a header entry that clicks an original control (kept in the page, only hidden) */
  function proxyButton(tools, cls, html) {
    var b = q('.' + cls, tools);
    if (!b) { b = d.createElement('button'); b.type = 'button'; b.className = cls; b.innerHTML = html; tools.appendChild(b); }
    return b;
  }
  function count(tools, cls, src, icon, word, label) {
    var orig = src && src.isConnected ? src : null, n = orig ? (orig.textContent || '').trim() : '';
    var b = q('.' + cls, tools);
    if (!n || n === '0') { if (b && !b.hidden) b.hidden = true; return; }
    b = proxyButton(tools, cls, icon + '<span class="hx-word">' + word + '</span><b class="hx-n"></b>');
    if (b.hidden) b.hidden = false; setText(q('.hx-n', b), n);
    var t = (orig.getAttribute('title') || label) + ' (' + n + ')';
    setAttr(b, 'title', t); setAttr(b, 'aria-label', t + ' — افتح'); setAttr(b, 'data-hx-label', word);
    if (b.__src !== orig) { b.__src = orig; b.onclick = function (e) { e.stopPropagation(); if (b.__src && b.__src.isConnected) b.__src.click(); }; }
  }
  function menuRow(extra, cls, icon, text, note, orig, first) {
    var r = q('.' + cls, extra);
    if (!orig || !orig.isConnected) { if (r && !r.hidden) r.hidden = true; return; }
    if (!r) {
      r = d.createElement('button'); r.type = 'button'; r.className = 'hdr-extra-row ' + cls;
      r.innerHTML = icon + '<span class="hx-row-t"></span><em class="hx-note"></em>';
      if (first && extra.firstChild) extra.insertBefore(r, extra.firstChild); else extra.appendChild(r);
    }
    if (r.hidden) r.hidden = false; setText(q('.hx-row-t', r), text); setText(q('.hx-note', r), note);
    setAttr(r, 'title', orig.getAttribute('title') || text);
    if (r.__src !== orig) { r.__src = orig; r.onclick = function () { var m = d.getElementById('user-dropdown'); if (m) m.classList.remove('open'); d.body.classList.remove('nav-menu-open'); if (r.__src && r.__src.isConnected) r.__src.click(); }; }
  }

  var menuWasOpen = false;
  function tidy() {
    timer = 0;
    var bar = q('.app-shell .topbar'), tools = bar && q('.topbar-tools', bar); if (!tools) return;
    if (!bar.classList.contains('hx')) bar.classList.add('hx');
    var dd = d.getElementById('user-dropdown'); if (dd && !dd.classList.contains('hx-menu')) dd.classList.add('hx-menu');
    /* the menu scrolls as one (owner 2026-12-20 «صلّح القايمة»): navigation-ui.js's ✕ leaves the profile row so it can stay pinned
       while everything else scrolls — the same button and handler, only moved */
    var mx = dd && q('.nav-menu-head > button', dd);
    if (mx) { mx.classList.add('hx-menu-x'); setAttr(mx, 'title', 'إغلاق القائمة'); dd.insertBefore(mx, dd.firstChild); }
    mx = dd && q('.hx-menu-x', dd);
    var ddOpen = !!(dd && dd.classList.contains('open'));
    if (ddOpen && !menuWasOpen) {
      dd.scrollTop = 0;   /* opens at the top, profile first */
      if (mx && w.matchMedia && !w.matchMedia('(pointer:fine)').matches && d.activeElement !== mx) mx.focus({ preventScroll: true });
    }
    menuWasOpen = ddOpen;
    var bell = d.getElementById('notif-bell-btn'), bellWrap = bell && bell.parentNode !== tools ? bell.parentNode : null;
    if (bellWrap && !bellWrap.classList.contains('hx-bell')) bellWrap.classList.add('hx-bell');

    /* the counts: one number per button, the bell keeps only its own */
    count(tools, 'hx-appr', q('.apb-bell', bellWrap || tools), ICON.check, 'للاعتماد', 'طلبات مستنية موافقتك');
    count(tools, 'hx-hand', q('.hib-bell', bellWrap || tools), ICON.hand, 'تسليمات', 'تسليمات بانتظار استلامك');

    /* search: the wide field in the middle */
    var gs = d.getElementById('global-search-toggle'), lab = gs && q('.gs-label', gs);
    /* who cannot see patients is not promised one (app.js setupGlobalSearch says which) */
    var pt = d.documentElement.getAttribute('data-gs-patients') !== '0', gt = pt ? 'ابحث عن مريض أو شاشة' : 'ابحث عن شاشة';
    setText(lab, pt && w.innerWidth < 1200 ? 'ابحث عن مريض…' : gt + '…');
    if (gs) { setAttr(gs, 'title', gt + ' ( / )'); setAttr(gs, 'aria-label', gt); }

    /* tooltips + the phone labels (row 2) */
    var labels = [[q('.global-search', tools), 'بحث'], [bellWrap, 'الإشعارات'], [d.getElementById('sc-msg-btn'), 'الرسائل'], [d.getElementById('br-top'), 'الفرع']];
    labels.forEach(function (p) { if (p[0]) setAttr(p[0], 'data-hx-label', p[1]); });
    var n = d.getElementById('notif-badge'), nb = n && !n.hidden ? (n.textContent || '').trim() : '';
    if (bell) setAttr(bell, 'title', nb && nb !== '0' ? 'الإشعارات (' + nb + ' جديدة)' : 'الإشعارات');
    var br = q('#br-top [data-br-top], #br-top [data-br-top-lock]', tools);
    if (br) {
      var full = ((q('span:nth-child(2)', br) || {}).textContent || '').trim(), short = full.split(' - ').pop().trim();
      setAttr(br, 'title', full ? 'الفرع: ' + full : 'الفرع');
      if (short && short !== full) setAttr(br, 'data-hx-short', short); else if (br.hasAttribute('data-hx-short')) br.removeAttribute('data-hx-short');
      /* the same outline icon as the others instead of the 📍 / 🔒 emoji (owner 2026-12-20) — branch-selector.js redraws it, so it is redone here */
      var ic = q('span:first-child', br), want = br.hasAttribute('data-br-top-lock') ? 'lock' : 'pin';
      if (ic && ic.getAttribute('data-hx-icon') !== want) { ic.setAttribute('data-hx-icon', want); ic.classList.add('hx-br-ic'); ic.innerHTML = ICON[want]; }
    }
    /* the menu button: ☰ «القائمة», no photo in the header (owner 2026-12-20 «كفاية صورتي اللي في المربع الأزرق»); a coloured dot on it
       when «تشخيص النظام» (super admin) has an orange / red status — the row itself is inside the menu */
    var um = d.getElementById('user-menu-btn');
    if (um) {
      if (!q('.hx-burger', um)) um.insertAdjacentHTML('afterbegin', ICON.menu);
      var lvl = um.getAttribute('data-health'), hc = q('.hcount', um), nAlerts = hc ? (hc.textContent || '').trim() : '';
      /* the plain «القائمة» title / aria-label come from app.js and i18n.js re-applies them from data-i18n-*, so the alert text is
         written there too (else the next language pass puts «القائمة» back and the count disappears from the tooltip) */
      var tip = lvl === 'orange' || lvl === 'red' ? 'القائمة — تشخيص النظام: ' + (nAlerts || '1') + ' تنبيه' : 'القائمة';
      if (tip !== 'القائمة' || /تشخيص النظام/.test(um.getAttribute('title') || '')) ['title', 'aria-label'].forEach(function (k) {
        setAttr(um, 'data-i18n-' + k, encodeURIComponent(tip)); setAttr(um, k, tip);
      });
      setAttr(um, 'aria-haspopup', 'menu'); setAttr(um, 'aria-expanded', dd && dd.classList.contains('open') ? 'true' : 'false');
    }

    /* the avatar menu: the controls that left the row */
    var extra = dd && q('.hdr-extra', dd);
    if (extra) {
      var aq = d.getElementById('askq-btn');   /* «كلود بيسألك» / the owner's «أسئلة كلود»: only when there is something (modification-request.js) */
      menuRow(extra, 'hx-row-ask', ICON.ask, (aq && aq.title) || 'أسئلة الدعم الفني', (aq && aq.getAttribute('data-note')) || '', aq, true);
      menuRow(extra, 'hx-row-modreq', ICON.pen, 'طلب تعديل', '', d.getElementById('modreq-btn'), true);
      var pr = q('[data-practice-toggle]', tools);
      /* practice-mode.js hides its button while you are inside the practice space (the banner there has the exit) — so does the row */
      menuRow(extra, 'hx-row-practice', ICON.flask, (pr && pr.textContent.trim()) || 'ادخل وضع التجربة', 'للتدريب دون احتساب', pr && !d.body.classList.contains('practice-on') ? pr : null, true);
    }
  }
  function schedule() { if (!timer) timer = w.setTimeout(tidy, 30); }

  function key(e) {
    var t = e.target, typing = t && (t.isContentEditable || /^(input|textarea|select)$/i.test(t.tagName || ''));
    if (e.key === 'Escape') {
      var dd = d.getElementById('user-dropdown');
      if (dd && dd.classList.contains('open')) { dd.classList.remove('open'); var um = d.getElementById('user-menu-btn'); if (um) um.focus(); }
      return;
    }
    if (e.key === '/' && !typing && !e.ctrlKey && !e.metaKey && !e.altKey) {
      var gs = d.getElementById('global-search-toggle'), p = d.getElementById('global-search-panel');
      if (gs && gs.isConnected && (!p || p.hidden)) { e.preventDefault(); gs.click(); }
    }
  }
  function start() {
    tidy();
    var root = d.getElementById('app-root') || d.body;
    new w.MutationObserver(schedule).observe(root, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['hidden', 'class', 'data-health'] });
    d.addEventListener('keydown', key);
    w.addEventListener('resize', schedule);
  }
  w.SSMPDHeaderLayout = { refresh: tidy };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
