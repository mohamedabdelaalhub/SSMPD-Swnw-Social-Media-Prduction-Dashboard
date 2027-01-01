/* The finance of a hospital in two parts (owner 2027-01-01, agreed by the financial manager): «الحسابات العامة» = the accounting sections as they are, put under safes, suppliers, expenses, payroll, entries and reports;
   «حسابات المرضى» = the case file, the payments, the bill, the approvals, the claims and the review of leaving. Only the grouping: each screen stays its own module with its own door on the server.
   Loaded by render-accounting.js and inpatient-services.js, and only where the server says the split is on (hospital_finance_home, 20270103610000_hospital_finance_parts.sql). */
(function (w) {
  'use strict';
  var ITEMS = { files: ['ملف الحالة والحساب المفتوح', 'حساب كل مريض وبنوده'], pay: ['الدفعات', 'ما يُطلب من المريض وما حُصِّل'], bill: ['الفاتورة', 'حالات الخروج والفاتورة النهائية'], approvals: ['الموافقات', 'ما وافقت عليه الجهة لكل مريض'], claims: ['المطالبات', 'مطالبة الجهة بعد خروج المريض'], leave: ['مراجعة الخروج', 'أذون الخروج عند البوابة ومن خرجوا'] };
  var KIND = { files: 'files', pay: 'bills', bill: 'bills', leave: 'bills', approvals: 'claims', claims: 'claims' }, VIEW = { pay: 'pay', bill: 'today', leave: 'done', approvals: 'ap', claims: 'cl' };
  /* every section that exists keeps its place in one of the groups; one that a later file adds falls under «أقسام أخرى», so it is never lost */
  var PARTS = [['home', '', ['overview']], ['cash', 'الخزائن', ['shifts', 'invoices', 'payments', 'advances', 'bank', 'drawer-float', 'intermediate', 'platform-custody', 'cases', 'shift-expenses', 'settings', 'instapay-accounts']], ['suppliers', 'الموردون', ['suppliers']],
    ['expenses', 'المصروفات', ['requests', 'drawer-requests', 'expenses-claims', 'month-end', 'recurring']], ['payroll', 'المرتبات', ['payroll', 'staff-insurance', 'staff-tax', 'staff-settlement', 'doctor-accounts', 'doctors']], ['entries', 'القيود', ['ledger', 'manual', 'chart', 'assets', 'partners', 'taxes', 'corrections']], ['reports', 'التقارير', ['reports', 'audit', 'instapay-report', 'masa-payments', 'masa-net']]];
  var COLOUR = { home: ['#026A71', '#E6F6F7'], cash: ['#026A71', '#E6F6F7'], suppliers: ['#4D7C0F', '#EAEFE2'], expenses: ['#D4087F', '#FBE6F2'], payroll: ['#A87B00', '#F5EFE0'], entries: ['#6600FF', '#EFE5FF'], reports: ['var(--c-positive)', 'var(--c-positive-tint)'], other: ['#475569', '#EEF1F5'] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function groups(G) {
    var all = {}, out, left = []; G.forEach(function (g) { g.items.forEach(function (i) { all[i[0]] = i; }); });
    out = PARTS.map(function (p) { return { id: p[0], name: p[1], c: COLOUR[p[0]][0], t: COLOUR[p[0]][1], items: p[2].map(function (k) { var i = all[k]; delete all[k]; return i; }).filter(Boolean) }; });
    G.forEach(function (g) { if (g.id === 'pricing' || g.id === 'inventory') return; g.items.forEach(function (i) { if (all[i[0]]) { left.push(i); delete all[i[0]]; } }); });
    return out.concat(G.filter(function (g) { return g.id === 'pricing' || g.id === 'inventory'; }), left.length ? [{ id: 'other', name: 'أقسام أخرى', c: COLOUR.other[0], t: COLOUR.other[1], items: left }] : []);
  }
  var X = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>', BACK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>';
  function shell(body, top) { return '<div class="calm calm-one ibd hsp" dir="rtl" data-hospital-finance' + (top ? ' style="padding-bottom:10px;min-height:0"' : '') + '><div class="g">' + body + '</div></div>'; }
  /* «حسابات المرضى»: one line for each screen this person may open. o = { b: { id, name, items }, close, back } */
  function patients(host, o) {
    var again = function () { patients(host, o); }, S = w.SSMPDInpatientServices;
    host.innerHTML = shell('<header class="calm-top">' + (o.back ? '<button type="button" class="calm-icon-btn" data-hf="back" aria-label="رجوع">' + BACK + '</button>' : '') + '<div class="tt"><h2>حسابات المرضى</h2><small><b>' + esc(o.b.name) + '</b></small></div><button type="button" class="calm-icon-btn" data-hf="close" aria-label="إغلاق">' + X + '</button></header><section class="calm-card">' +
      o.b.items.map(function (k) { return '<button type="button" class="task" style="grid-template-columns:minmax(0,1fr) auto" data-hf-item="' + k + '"><span><h4>' + ITEMS[k][0] + '</h4><small>' + ITEMS[k][1] + '</small></span><span class="calm-word" aria-hidden="true">←</span></button>'; }).join('') + '</section>');
    host.querySelector('[data-hf=close]').onclick = o.close; if (o.back) host.querySelector('[data-hf=back]').onclick = o.back;
    host.querySelectorAll('[data-hf-item]').forEach(function (x) { x.onclick = function () { var k = x.dataset.hfItem; S.open(KIND[k], host, { id: o.b.id, name: o.b.name }, VIEW[k], again); }; });
  }
  /* the accounting tab: the two parts above, and under them the chosen one. o = { b, general: function (host), close } */
  function render(container, o) {
    var both = o.b.items.length > 0, part = both && w.SSMPDNavState && w.SSMPDNavState.get && (w.SSMPDNavState.get('hospital_finance') || {}).part === 'patients' ? 'patients' : 'general';
    container.innerHTML = (both ? shell('<nav class="tabs" aria-label="أجزاء الحسابات"><button type="button" data-part="general">الحسابات العامة</button><button type="button" data-part="patients">حسابات المرضى</button></nav>', 1) : '') + '<div data-part-host></div>';
    var host = container.querySelector('[data-part-host]');
    function show(p) {
      part = p; container.querySelectorAll('[data-part]').forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.part === p); }); if (w.SSMPDNavState && w.SSMPDNavState.set) w.SSMPDNavState.set('hospital_finance', { part: p });
      host.innerHTML = ''; if (p === 'general') o.general(host); else patients(host, { b: o.b, close: o.close });
    }
    container.querySelectorAll('[data-part]').forEach(function (b) { b.onclick = function () { if (b.dataset.part !== part) show(b.dataset.part); }; }); show(part);
  }
  w.SSMPDHospitalFinance = { groups: groups, patients: patients, render: render, ITEMS: ITEMS };
})(window);
