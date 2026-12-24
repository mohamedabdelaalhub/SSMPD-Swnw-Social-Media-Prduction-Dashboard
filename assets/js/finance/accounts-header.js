/* The calm header of the «الحسابات» sections (docs/SWNW-CALM-STYLE.md, rule 10): back on the right, the section's name, the menu of sections;
   under them one period button («الشهر ده»), «إزاي؟» and refresh. Trial: only the sections in SSMPDAccountingShell.calmHead.
   Look and words only. The period form, the refresh and the menu stay the original ones: the buttons here open or press them, so the values
   sent and the checks are the same. finance-cash.js loads this file when such a section opens; if it can't load, the old header stays. */
(function (w, d) {
  'use strict';
  var MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function cairoToday() { var p = {}; new Intl.DateTimeFormat('en', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date()).forEach(function (x) { p[x.type] = x.value; }); return p.year + '-' + p.month + '-' + p.day; }
  /* the words on the period button: «الشهر ده» for this month up to today, the month's name for a whole month, the days otherwise */
  function periodName(from, to, today) {
    var re = /^(\d{4})-(\d{2})-(\d{2})$/, a = re.exec(from || ''), b = re.exec(to || ''); if (!a || !b) return 'الفترة';
    today = today || cairoToday();
    var y = today.slice(0, 4), m1 = MON[+a[2] - 1], m2 = MON[+b[2] - 1], last = new Date(Date.UTC(+b[1], +b[2], 0)).getUTCDate();
    function yr(v) { return v === y ? '' : ' ' + v; }
    if (a[1] === b[1] && a[2] === b[2]) {
      if (a[3] === '01' && from.slice(0, 7) === today.slice(0, 7) && to >= today) return 'الشهر ده';
      if (a[3] === '01' && +b[3] === last) return m1 + yr(a[1]);
      return (a[3] === b[3] ? +a[3] : +a[3] + ' – ' + +b[3]) + ' ' + m1 + yr(a[1]);
    }
    return +a[3] + ' ' + m1 + (a[1] === b[1] ? '' : ' ' + a[1]) + ' – ' + +b[3] + ' ' + m2 + (a[1] === b[1] ? yr(b[1]) : ' ' + b[1]);
  }
  function svg(p) { return '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + p + '"/></svg>'; }
  function parts(host) { return { ws: host && host.querySelector('.fc-workspace'), form: host && host.querySelector('.fc-filters'), head: host && host.querySelector('[data-ach]') }; }
  function off(host) {
    var p = parts(host); if (p.head) p.head.remove();
    if (p.form) { p.form.classList.remove('ach-form', 'is-open', 'ach-msg'); if (p.form.__ach) { p.form.__ach.disconnect(); p.form.__ach = null; } }
  }
  /* «آخر إقفال» lives with the dates; anything else the status line says (an error) must show even while the dates are closed */
  function watchStatus(form, head) {
    var st = form.querySelector('[data-fc-status]'); if (!st) return;
    function paint() { var t = st.textContent.trim(), busy = /^جاري/.test(t); form.classList.toggle('ach-msg', !!t && !busy && !/^آخر إقفال/.test(t)); var r = head.querySelector('[data-ach-reload]'); if (r) r.setAttribute('aria-busy', String(busy)); }
    if (form.__ach) form.__ach.disconnect(); form.__ach = null;
    if (w.MutationObserver) { form.__ach = new w.MutationObserver(paint); form.__ach.observe(st, { childList: true, characterData: true, subtree: true }); }
    paint();
  }
  function apply(host, body, o) {
    var p = parts(host), sh = body && body.querySelector('.fc-section-head'), h = sh && sh.querySelector('[data-fc-heading]');
    if (!p.ws || !p.form || !h) return;
    var focused = d.activeElement === h, howOpen = !!(p.head && p.head.getAttribute('data-ach') === o.tab && p.head.querySelector('[data-ach-how][aria-expanded="true"]'));
    off(host);
    var head = d.createElement('header'); head.className = 'calm calm-one ach'; head.setAttribute('data-ach', o.tab);
    head.innerHTML = '<div class="calm-top"><button type="button" class="calm-icon-btn ach-back" data-acs-back aria-label="رجوع">' + svg('M5 12h14M13 6l6 6-6 6') + '</button><span data-ach-title></span>' +
      '<button type="button" class="calm-btn outline ach-menu" data-ach-menu aria-haspopup="true" aria-label="أقسام الحسابات">' + svg('M4 7h16M4 12h10M4 17h16') + '<span>الأقسام</span></button></div>' +
      '<div class="ach-tools"><button type="button" class="calm-btn outline" data-ach-period aria-expanded="false"><span>' + esc(periodName(o.from, o.to)) + '</span>' + svg('M6 9l6 6 6-6') + '</button>' +
      '<button type="button" class="calm-btn quiet" data-ach-how aria-expanded="false">إزاي؟</button>' +
      '<button type="button" class="calm-icon-btn" data-ach-reload aria-label="تحديث" title="تحديث">' + svg('M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7') + '</button></div><div class="calm-card ach-how" data-ach-panel hidden></div>';
    head.querySelector('[data-ach-title]').replaceWith(h);
    /* every word of the old header and explanation, in full */
    var panel = head.querySelector('[data-ach-panel]'), how = head.querySelector('[data-ach-how]');
    Array.prototype.slice.call(sh.childNodes).forEach(function (n) { panel.appendChild(n); }); sh.remove();
    body.querySelectorAll(':scope>.fst-how,:scope>.cs-explain').forEach(function (n) {
      if (n.matches('.fst-how')) { Array.prototype.slice.call(n.children).forEach(function (c) { if (c.tagName !== 'SUMMARY') panel.appendChild(c); }); n.remove(); } else panel.appendChild(n);
    });
    p.ws.insertBefore(head, p.form); p.form.classList.add('ach-form');
    var per = head.querySelector('[data-ach-period]'), shell = host.closest('.acs');
    function dates(on) { p.form.classList.toggle('is-open', on); per.setAttribute('aria-expanded', String(on)); }
    function explain(on) { panel.hidden = !on; how.setAttribute('aria-expanded', String(on)); }
    per.onclick = function () { var on = per.getAttribute('aria-expanded') !== 'true'; if (on) explain(false); dates(on); };
    how.onclick = function () { var on = panel.hidden; if (on) dates(false); explain(on); };
    head.querySelector('[data-ach-reload]').onclick = function () { var r = p.form.querySelector('[data-fc-reload]'); if (r) r.click(); };
    head.querySelector('[data-ach-menu]').onclick = function () { var b = shell && shell.querySelector('[data-acs-open]'); if (b) b.click(); };
    head.querySelector('[data-acs-back]').onclick = function () { if (w.SSMPDBackNav) w.SSMPDBackNav.back(); };
    explain(howOpen); watchStatus(p.form, head);
    if (focused) h.focus({ preventScroll: true });
    if (w.SSMPDBackNav) w.SSMPDBackNav.repaint();
  }
  w.SSMPDAccountsHeader = { apply: apply, off: off, periodName: periodName };
})(window, document);
