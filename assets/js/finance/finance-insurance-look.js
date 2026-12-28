/* «التأمين» in the calm look (owner 2026-12-29 «نفذ كل اللي وافقت عليه دينا», approved mockup). Display only: it re-arranges what the section
   already drew — the cells are read from the drawn tables, the real buttons (with their handlers and server-following conditions) are MOVED, and
   the linked bookings section moves as it is. No figure is computed differently: the head totals are the ones the cards head showed before. */
(function (w, d) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', re: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>', doc: '<path d="M7 3h7l4 4v14H7zM14 3v4h4"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function el(html) { var t = d.createElement('template'); t.innerHTML = html.trim(); return t.content.firstChild; }
  function u(t) { return '<span class="calm-u">' + t + '</span>'; }
  /* a money cell: the section's own text + the unit */
  function m(html) { return '<span class="n">' + html + '</span> ' + u('ج.م'); }
  function word(t, c) { return t && t !== '—' ? ' <span class="calm-word' + (c ? ' ' + c : '') + '">' + t + '</span>' : ''; }
  function has(t) { return t && t !== '—'; }
  /* a drawn table → rows of {column name: cell} */
  function read(body, key) {
    var found = null;
    body.querySelectorAll('.fc-table table').forEach(function (t) {
      if (found || t.closest('.rx-shared-records')) return;
      var hs = Array.prototype.map.call(t.querySelectorAll('th'), function (x) { return x.textContent.trim(); });
      if (hs.indexOf(key) < 0) return;
      found = Array.prototype.map.call(t.querySelectorAll('tbody tr'), function (tr) {
        var r = {}; Array.prototype.forEach.call(tr.children, function (td, i) { r[hs[i]] = { h: td.innerHTML, t: td.textContent.trim(), btn: td.querySelector('[data-fin-action]') }; });
        return r;
      });
    });
    return found || [];
  }
  function date(t) { return /^\d{4}-\d{2}-\d{2}$/.test(t) ? '<span class="n">' + t.split('-').reverse().join('/') + '</span>' : esc(t || '—'); }
  function style(b, cls) { if (b) b.className = cls; return b; }
  function empty(title, text) { return '<div class="calm-empty"><span class="calm-cir">' + svg('doc') + '</span><b>' + title + '</b>' + text + '</div>'; }
  function card(title, count, inner) { return '<section class="calm-card"><div class="calm-lh"><h3>' + title + (count ? ' ' + u(count) : '') + '</h3></div>' + inner + '</section>'; }
  /* cols: [label, main?, money?]; rows: [name html, cell…] */
  function table(cls, first, cols, rows, act) {
    return '<div class="tb ' + cls + ' hd"><span>' + first + '</span>' + cols.map(function (c) { return '<span>' + c[0] + '</span>'; }).join('') + (act ? '<span></span>' : '') + '</div>' +
      rows.map(function (r) {
        return '<div class="tb ' + cls + '" data-ins-f><div class="fcl-nm">' + r[0] + '</div>' + cols.map(function (c, i) {
          var v = c[2] ? m(r[i + 1]) : r[i + 1];
          return c[1] ? '<div class="c pr">' + v + '<small>' + c[0] + '</small></div>' : '<div class="c" data-l="' + c[0] + '">' + (c[2] ? '<b>' + v + '</b>' : v) + '</div>';
        }).join('') + (act ? '<div class="ac"></div>' : '') + '</div>';
      }).join('');
  }
  function norm(v) { return String(v || '').replace(/[ً-ٰٟـ]/g, '').replace(/[أإآٱ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه').toLowerCase().trim(); }

  var tab = 'cl';
  function dress(body, data, h) {
    if (!body || body.querySelector('[data-ins]')) return;
    var claims = read(body, 'المستحق الإجمالي'), acts = read(body, 'التصنيف'), aging = read(body, 'عدد المطالبات'), track = read(body, 'المتابعة القادمة');
    var due = 0, allow = 0, late = 0, pend = 0;
    (data.insurance_claims || []).forEach(function (c) { due += num(c.due); allow += num(c.allowance); });
    (data.claim_tracking || []).forEach(function (c) { if (num(c.days_late) > 0) late++; });
    (data.insurance_actions || []).forEach(function (a) { if (a.status === 'pending') pend++; });
    var notes = [];
    body.querySelectorAll('.fst-how>p, :scope>p:not([class]):not([role])').forEach(function (p) { if (!p.querySelector('button,a,input,select')) notes.push(p.textContent.trim()); });
    var shared = body.querySelector(':scope>.rx-shared-records');
    function step(k, n, label) { return '<button type="button" data-ins-tab="' + k + '" aria-pressed="' + (tab === k) + '" class="' + (n === 0 ? 'zero' : '') + '"><b data-ins-n="' + k + '">' + n + '</b>' + label + '</button>'; }
    var root = el('<div class="calm calm-one fcl" dir="rtl" data-fcl data-ins>' +
      '<header class="calm-top"><button type="button" class="calm-icon-btn" data-ins-back aria-label="رجوع">' + svg('back') + '</button>' +
      '<div class="fcl-tt"><h2 tabindex="-1" data-fc-heading>التأمين</h2><small><span class="fst-path">الحسابات › المراجعة والتسويات</span> · ' + esc(h.closed) + '</small></div>' +
      '<div class="fcl-hx" data-ins-hx><button type="button" class="calm-btn quiet" data-ins-period>' + esc(h.period) + '</button>' +
      '<button type="button" class="calm-icon-btn" data-ins-reload aria-label="تحديث">' + svg('re') + '</button>' +
      '<button type="button" class="calm-btn quiet" data-ins-how>شرح</button></div></header>' +
      '<section class="calm-card calm-hero"><small>إجمالي المستحق على الشركات</small><b>' + m(h.money(due)) + '</b>' +
      '<p>' + (late ? '<em>' + late + ' متأخرة</em> · ' : '') + (pend ? '<em>' + pend + ' معالجة قيد المراجعة</em> · ' : '') + 'مخصص التعثر <b><span class="n">' + h.money(allow) + '</span> ج.م</b></p>' +
      '<div class="calm-steps f4">' + step('cl', claims.length, 'المطالبات') + step('ac', acts.length, 'طلبات المعالجة') + step('ag', track.length, 'أعمار المطالبات المفتوحة') + (shared ? step('li', '…', 'الحجوزات والخدمات المرتبطة') : '') + '</div></section>' +
      '<div class="fcl-bt" data-ins-bt></div>' +
      '<label class="calm-search">' + svg('find') + '<input type="search" data-ins-q data-ac-search placeholder="ابحث في الصفوف…" aria-label="بحث في الصفوف" autocomplete="off"></label>' +
      '<div class="fcl-sec" data-ins-s="cl">' + card('المطالبات', claims.length, claims.length ? table('cl', 'المطالبة', [['الأصل', 0, 1], ['مخصص التعثر', 0, 1], ['صافي القيمة', 0, 1], ['المستحق', 1, 1]], claims.map(function (r) {
        return [r['المطالبة'].h + word(r['حالة التصحيح'].h, r['حالة التصحيح'].t === 'تعثر تحصيل' ? 'wait' : '') + '<small>' + r['شركة التأمين'].h + ' · فاتورة ' + r['الفاتورة'].h + '</small>', r['الأصل'].h, r['مخصص التعثر'].h, r['صافي القيمة'].h, r['المستحق الإجمالي'].h];
      })) : empty('لا توجد مطالبات في هذه الفترة', 'يمكن تسجيل مطالبة أو تغيير الفترة من أعلى الشاشة.')) + '</div>' +
      '<div class="fcl-sec" data-ins-s="ac">' + card('طلبات المعالجة', acts.length, acts.length ? acts.map(function (r) {
        var st = r['الحالة'].t;
        return '<div class="calm-row" data-ins-f><h4>' + r['المطالبة'].h + word(r['الحالة'].h, st === 'قيد المراجعة' ? 'wait' : st === 'معتمد' ? 'ok' : 'no') + '</h4><div class="calm-amt">' + m(r['المبلغ'].h) + '</div>' +
          '<p>' + r['التصنيف'].h + ' · مرجع ' + r['المرجع'].h + '<br>السبب: ' + r['السبب'].h + (has(r['قرار المراجع'].t) ? ' · قرار المراجع: «' + r['قرار المراجع'].h + '»' : '') + '</p><div class="calm-acts"></div></div>';
      }).join('') : empty('لا توجد طلبات معالجة في هذه الفترة', 'كل معالجة تحتاج اعتماد شخص آخر.')) + '</div>' +
      '<div class="fcl-sec" data-ins-s="ag">' + (aging.length || track.length ?
        card('أعمار المطالبات المفتوحة', 0, table('ag', 'شركة التأمين', [['التأخر بالأيام'], ['عدد المطالبات'], ['المستحق', 1, 1]], aging.map(function (r) {
          return [r['شركة التأمين'].h, '<span class="n">' + r['التأخر بالأيام'].h + '</span>', r['عدد المطالبات'].h, r['المستحق'].h];
        }))) +
        card('متابعة المطالبات', track.length, table('tr', 'المطالبة', [['المستحق', 1, 1], ['الاستحقاق'], ['التأخر'], ['المتابعة القادمة']], track.map(function (r) {
          var days = num(r['التأخر'].t), batch = r['المجموعة'].t, note = r['آخر متابعة'].t;
          return [r['المطالبة'].h + (days > 0 ? word('متأخرة', 'wait') : '') + '<small>' + r['الشركة'].h + (has(batch) ? ' · مجموعة ' + r['المجموعة'].h : '') + (has(note) ? ' · «' + r['آخر متابعة'].h + '»' : '') + '</small>',
            r['المستحق'].h, date(r['الاستحقاق'].t), days > 0 ? days + ' يوم' : r['التأخر'].h, date(r['المتابعة القادمة'].t)];
        }), true)) : card('أعمار المطالبات المفتوحة', 0, empty('لا توجد مطالبات مفتوحة', 'يظهر هنا عمر كل مطالبة ومتابعتها بعد تسجيلها.'))) + '</div>' +
      '<div class="fcl-sec fcl-li" data-ins-s="li"></div>' +
      '<dialog class="calm-dlg" data-ins-dlg aria-label="شرح"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-ins-x aria-label="رجوع">' + svg('back') + '</button><h3>شرح</h3><button type="button" class="calm-icon-btn" data-ins-x aria-label="إغلاق">' + svg('x') + '</button></div>' +
      '<div class="calm-dlg-b"><p>المطالبات ومعالجاتها وأعمار الديون والمتابعة.</p>' + notes.map(function (t) { return '<p>' + esc(t) + '</p>'; }).join('') + '</div></dialog></div>');

    /* the real buttons, moved with their handlers */
    function btn(action, id) { return body.querySelector('[data-fin-action="' + action + '"]' + (id ? '[data-id="' + id + '"]' : '')); }
    var add = style(btn('insurance-claim'), 'calm-btn primary'), bt = root.querySelector('[data-ins-bt]');
    if (add) root.querySelector('[data-ins-hx]').appendChild(add);
    ['insurance-action', 'entity-claims'].forEach(function (a) { var b = style(btn(a), 'calm-btn outline'); if (b) bt.appendChild(b); });
    if (!bt.children.length) bt.remove();
    function place(rows, slots) { rows.forEach(function (r, i) { var b = r['الإجراء'] && r['الإجراء'].btn; if (b && slots[i]) slots[i].appendChild(style(b, 'calm-go')); }); }
    place(acts, root.querySelectorAll('[data-ins-s="ac"] .calm-acts'));
    place(track, root.querySelectorAll('[data-ins-s="ag"] .tb.tr:not(.hd) .ac'));
    root.querySelectorAll('[data-ins-s="ac"] .calm-acts:empty').forEach(function (x) { x.remove(); });

    /* what the new head and lists replace goes; anything else the section drew stays under the screen, and so do the pages' buttons */
    body.querySelectorAll(':scope>:is(.fc-section-head,.fst-how,.fc-table,.fc-empty,.fst-count,h4,p:not([class]):not([role]),.fc-actions:not(.fst-pager))').forEach(function (x) { if (!x.matches('.fc-actions') || !x.querySelector('button')) x.remove(); });
    body.insertBefore(root, body.firstChild);

    var q = root.querySelector('[data-ins-q]');
    function find() { var s = norm(q.value); root.querySelectorAll('[data-ins-f]').forEach(function (x) { x.hidden = !!s && norm(x.textContent).indexOf(s) < 0; }); }
    /* the linked bookings keep their own loading; only the labels for the phone and the count are added */
    if (shared) {
      var box = root.querySelector('[data-ins-s="li"]'); box.appendChild(shared);
      var label = function () {
        var n = 0, loaded = false;
        shared.querySelectorAll('table').forEach(function (t) { var hs = Array.prototype.map.call(t.querySelectorAll('th'), function (x) { return x.textContent; }); t.querySelectorAll('tbody tr').forEach(function (tr) { n++; tr.setAttribute('data-ins-f', ''); Array.prototype.forEach.call(tr.children, function (td, i) { td.setAttribute('data-l', hs[i] || ''); }); }); });
        loaded = !!shared.querySelector('[data-shared-refresh]');
        var c = root.querySelector('[data-ins-n="li"]'); if (loaded && c) { c.textContent = n; c.parentNode.classList.toggle('zero', !n); }
        find();
      };
      if (w.MutationObserver) new w.MutationObserver(label).observe(shared, { childList: true });
      label();
    }
    function show(k) {
      tab = k;
      root.querySelectorAll('[data-ins-s]').forEach(function (x) { x.hidden = x.getAttribute('data-ins-s') !== k; });
      root.querySelectorAll('[data-ins-tab]').forEach(function (x) { x.setAttribute('aria-pressed', String(x.getAttribute('data-ins-tab') === k)); });
    }
    q.oninput = find;
    root.querySelectorAll('[data-ins-tab]').forEach(function (b) { b.onclick = function () { show(b.getAttribute('data-ins-tab')); }; });
    show(root.querySelector('[data-ins-tab="' + tab + '"]') ? tab : 'cl');
    var dlg = root.querySelector('[data-ins-dlg]');
    root.querySelector('[data-ins-how]').onclick = function () { if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); };
    root.querySelectorAll('[data-ins-x]').forEach(function (b) { b.onclick = function () { if (dlg.close) dlg.close(); else dlg.removeAttribute('open'); }; });
    root.querySelector('[data-ins-back]').onclick = function () { if (w.SSMPDBackNav) w.SSMPDBackNav.back(); else w.history.back(); };
    root.querySelector('[data-ins-reload]').onclick = h.reload;
    root.querySelector('[data-ins-period]').onclick = h.openPeriod;
  }
  w.SSMPDInsuranceLook = { dress: dress };
})(window, document);
