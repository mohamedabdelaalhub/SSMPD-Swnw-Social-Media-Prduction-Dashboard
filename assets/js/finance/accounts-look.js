/* The calm look for the accounts and stores screens that still had the old one (docs/SWNW-CALM-STYLE.md). Display only.
   The shell (accounting-shell.js) calls dress() after a section draws. It re-arranges the section's own head: the title, the path, the section's
   main button and the long explanation are MOVED (never rebuilt), the period form opens from the head as a sheet, and «تحديث» presses the section's
   own button. Every figure, table, button, handler and right stays the section's own. Colours and spaces: assets/css/accounts-look.css.
   ON lists the screens that took the look; a screen that is not in it stays as it is. */
(function (w, d) {
  'use strict';
  /* 'head' = the screen head + the look; 'body' = the look only (the screen draws a head of its own) */
  var ON = {
    overview: 'body',
    shifts: 'head', invoices: 'head', payments: 'head', advances: 'head',
    'month-end': 'head', 'expenses-claims': 'head', payroll: 'head', 'staff-insurance': 'head', 'staff-tax': 'head', 'staff-settlement': 'head', recurring: 'head',
    'doctor-accounts': 'body', doctors: 'body', suppliers: 'body',
    bank: 'head', 'approval-cases': 'body', 'drawer-float': 'head', intermediate: 'head', corrections: 'head', cases: 'head', 'shift-expenses': 'head',
    ledger: 'head', manual: 'head', chart: 'head', assets: 'head', partners: 'head', taxes: 'head',
    reports: 'head', 'masa-payments': 'head', 'masa-net': 'head', audit: 'head', 'instapay-report': 'head', settings: 'head', 'instapay-accounts': 'head',
    services: 'head', packages: 'head',
    'inv:stock': 'head', 'inv:operations': 'head', 'inv:stocktakes': 'head', 'inv:reporting': 'head'
  };
  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', re: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function el(html) { var t = d.createElement('template'); t.innerHTML = html.trim(); return t.content.firstChild; }
  function setText(n, t) { if (n && n.textContent !== t) n.textContent = t; }
  function busy() { return !!d.querySelector('.fc-modal'); }
  function kids(n, sel) { return Array.prototype.filter.call(n.children, function (x) { return x.matches(sel); }); }

  /* one screen head: back · title and path · period · refresh · «شرح» · the section's main button */
  function head(old, o) {
    var h = old.querySelector('h4'), had = d.activeElement === h; if (!h) return null;
    var box = el('<div class="calm calm-one fcl ak-hd" data-ak-head><header class="calm-top"><button type="button" class="calm-icon-btn" data-ak-back aria-label="رجوع">' + svg('back') + '</button><div class="fcl-tt"><small></small></div><div class="fcl-hx" data-ak-hx></div></header></div>');
    var tt = box.querySelector('.fcl-tt'), sm = tt.querySelector('small'), hx = box.querySelector('[data-ak-hx]'), path = old.querySelector('.fst-path'), hint = old.querySelector('.fc-section-hint');
    tt.insertBefore(h, sm);
    if (path) sm.appendChild(path); else if (o.path) sm.appendChild(el('<span class="fst-path"></span>')).textContent = o.path;
    if (o.status) sm.appendChild(el('<span data-ak-status></span>'));
    if (o.period) { var p = el('<button type="button" class="calm-btn quiet" data-ak-period></button>'); p.onclick = function () { if (!busy()) w.SSMPDPeriodSheet(); }; hx.appendChild(p); }
    if (o.reload) { var r = el('<button type="button" class="calm-icon-btn" data-ak-reload aria-label="تحديث">' + svg('re') + '</button>'); r.onclick = function () { o.reload.click(); }; hx.appendChild(r); }
    var how = o.how || (hint ? el('<div class="fst-how ak-hint"></div>') : null);
    if (how) {
      if (hint) { var at = how.querySelector('summary'); if (at) at.after(hint); else how.appendChild(hint); }
      how.classList.add('ak-how');
      var b = el('<button type="button" class="calm-btn quiet" data-ak-how aria-expanded="false">شرح</button>');
      how.hidden = true; if ('open' in how) how.open = true;
      b.onclick = function () { how.hidden = !how.hidden; b.setAttribute('aria-expanded', String(!how.hidden)); };
      hx.appendChild(b);
    }
    (o.main || []).forEach(function (x) { hx.appendChild(x); });
    box.querySelector('[data-ak-back]').onclick = function () { if (w.SSMPDBackNav) w.SSMPDBackNav.back(); else w.history.back(); };
    old.replaceWith(box); if (how) box.after(how);
    if (had) h.focus({ preventScroll: true });
    return box;
  }

  function cash(view, id) {
    var ws = view.querySelector('.fc-workspace.fc-v2'), body = ws && ws.querySelector(':scope>[data-fc-body]'); if (!body) return;
    var mode = ON[id]; ws.classList.toggle('ak', !!mode); if (!mode) return;
    var form = ws.querySelector(':scope>.fc-filters'), st = form && form.querySelector('[data-fc-status]'), old = body.querySelector(':scope>.fc-section-head');
    if (mode === 'head' && old && w.SSMPDPeriodSheet) {
      var sub = form && form.querySelector('button[type="submit"]'), acts = old.nextElementSibling, how = kids(body, '.fst-how')[0] || null, main = [];
      if (how && acts === how) acts = how.nextElementSibling;
      if (acts && acts.matches('.fc-actions')) { main = kids(acts, '.btn-primary').slice(0, 1); }
      head(old, { how: how, main: main, status: !!st, reload: form && form.querySelector('[data-fc-reload]'), period: !!(sub && !sub.hidden) && !body.querySelector('[data-mn-switch],.fr-look') });
      if (acts && acts.matches('.fc-actions') && !acts.children.length) acts.hidden = true;
    }
    /* a box another file put above the head (the tax box) goes under it */
    var hd = body.querySelector(':scope>[data-ak-head]'); if (hd && body.firstElementChild !== hd) body.insertBefore(hd, body.firstElementChild);
    var n = body.querySelector('[data-ak-status]'); if (n && st) setText(n, ' · ' + st.textContent);
    var p = body.querySelector('[data-ak-period]'); if (p && w.SSMPDPeriodName) setText(p, w.SSMPDPeriodName());
  }

  /* «الخدمات» and «الباكجز» (render-accounting.js) */
  function pricing(view, id) {
    var old = view.querySelector(':scope>.fc-section-head'); view.classList.toggle('ak', !!ON[id] && !!view.querySelector(':scope>[data-acc-detail]'));
    if (!ON[id] || !old || !old.querySelector('[data-acc-heading]')) return;
    var add = view.querySelector('#acc-add-' + id.slice(0, -1));
    head(old, { path: 'الحسابات › التسعير', main: add ? [add] : [] });
  }

  /* the stores (render-inventory.js): one head for the section, its tabs under it; Excel and print stay beside the place */
  function stores(view, id) {
    var sh = view.querySelector('.inv-shell'), old = sh && sh.querySelector('.fc-section-head'); if (!sh) return;
    var on = !!ON[id] && !sh.querySelector('.ova'); sh.classList.toggle('ak', on);
    if (!on || !old || !old.querySelector('[data-inv-heading]')) return;
    head(old, { path: 'الحسابات › المخازن' });
  }

  function dress(view, id) {
    if (!view || !id) return;
    var P = w.SSMPDAccountingShell.pricing;
    if (P.indexOf(id) < 0) view.classList.toggle('ak', id === 'overview' && !!ON[id]);
    if (id === 'overview') return;
    if (id.indexOf('inv:') === 0) stores(view, id); else if (P.indexOf(id) >= 0) pricing(view, id); else cash(view, id);
  }
  w.SSMPDAccountsLook = { dress: dress, on: ON };
})(window, document);
