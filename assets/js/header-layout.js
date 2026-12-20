/* Top header — one tidy row (owner 2026-12-20 «ابني الهيدر», approved mockup docs/ui-references/mockups/2026-12-20-header/header-*.png).
   Right: back + logo + the full page title (the centre name is hidden, the logo is enough). Centre: a wide search
   «ابحث عن مريض أو شاشة…» («/» or Ctrl+K opens it). Left: «للاعتماد N» (the approvals count, approvals-banner.js), «تسليمات N»
   (only when there are some, finance-handover-inbox.js), رسائل الفريق, the bell with ONE count, the branch, then the avatar menu.
   The avatar menu now also holds «ادخل وضع التجربة» (practice-mode.js), «طلب تعديل» (the pencil, modification-request.js),
   «مساعدة الداشبورد» (the «?»), ابعت شكر لزميل, اللغة and «تشخيص النظام» (the orange «!» circle, system-diagnostics-launcher.js —
   its colour and count stay as a dot on the avatar).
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

  function tidy() {
    timer = 0;
    var bar = q('.app-shell .topbar'), tools = bar && q('.topbar-tools', bar); if (!tools) return;
    if (!bar.classList.contains('hx')) bar.classList.add('hx');
    var dd = d.getElementById('user-dropdown'); if (dd && !dd.classList.contains('hx-menu')) dd.classList.add('hx-menu');
    var bell = d.getElementById('notif-bell-btn'), bellWrap = bell && bell.parentNode !== tools ? bell.parentNode : null;
    if (bellWrap && !bellWrap.classList.contains('hx-bell')) bellWrap.classList.add('hx-bell');

    /* the counts: one number per button, the bell keeps only its own */
    count(tools, 'hx-appr', q('.apb-bell', bellWrap || tools), ICON.check, 'للاعتماد', 'طلبات مستنية موافقتك');
    count(tools, 'hx-hand', q('.hib-bell', bellWrap || tools), ICON.hand, 'تسليمات', 'تسليمات بانتظار استلامك');

    /* search: the wide field in the middle */
    var gs = d.getElementById('global-search-toggle'), lab = gs && q('.gs-label', gs);
    setText(lab, w.innerWidth >= 1200 ? 'ابحث عن مريض أو شاشة…' : 'ابحث عن مريض…');
    if (gs) { setAttr(gs, 'title', 'ابحث عن مريض أو شاشة ( / )'); setAttr(gs, 'aria-label', 'ابحث عن مريض أو شاشة'); }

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
    }
    var um = d.getElementById('user-menu-btn');
    if (um) { setAttr(um, 'title', 'حسابي والقائمة'); setAttr(um, 'aria-haspopup', 'menu'); setAttr(um, 'aria-expanded', dd && dd.classList.contains('open') ? 'true' : 'false'); }

    /* the avatar menu: the controls that left the row */
    var extra = dd && q('.hdr-extra', dd);
    if (extra) {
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
    new w.MutationObserver(schedule).observe(root, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['hidden', 'class'] });
    d.addEventListener('keydown', key);
    w.addEventListener('resize', schedule);
  }
  w.SSMPDHeaderLayout = { refresh: tidy };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
