/* Orthodontic installment plan (owner 2026-12-16, mig 20261216570000).
 *  - execute(r,c,o): soft guard — executing a plan visit with nothing (or not enough) prepaid needs a ticked confirmation;
 *    the unpaid part stays on the patient (package AR) and the next payment settles the oldest first.
 *  - finish(c,id): «التقويم خلص بدري» — the confirming doctor + reason; the remaining visits merge into the next one.
 *  - labLine(c,p): «تكلفة التقويم (المعمل)» and how much of it the doctor's share has absorbed so far. */
(function () {
  'use strict';
  function n(x) { return Number(x) || 0; }
  function prepaidLeft(p) { return Math.round((n(p.paid) + n(p.due) - n(p.recognized)) * 100) / 100; }
  function shortfall(c, o) {
    var d = c.data; if (!o || !o.entitlement_id) return null;
    var p = (d.packages || []).find(function (x) { return (x.lines || []).some(function (l) { return l.id === o.entitlement_id; }); });
    if (!p || !p.payment_schedule) return null;
    var line = p.lines.find(function (l) { return l.id === o.entitlement_id; });
    var value = n(line.allocated_value) - n(line.recognized), left = Math.max(0, prepaidLeft(p));
    return value > left ? { pkg: p, value: value, left: left, owed: Math.round((value - left) * 100) / 100 } : null;
  }
  function execute(r, c, o) {
    var gap = shortfall(c, o); if (!gap || !r) return;
    var box = document.createElement('fieldset'); box.dataset.rxOrthoUnfunded = '1';
    box.innerHTML = '<legend>⚠ الزيارة دي مش مدفوعة بالكامل</legend><p>قيمة الزيارة ' + c.money(gap.value) + ' والمدفوع المتاح في الخطة ' + c.money(gap.left) +
      ' — هيتسجل على المريض ' + c.money(gap.owed) + ' ويتخصم من أول دفعة جاية.</p><label><input type="checkbox" required name="ortho_unfunded_ok"> فهّمت المريض إن الباقي هيتسجل عليه</label>';
    var anchor = r.querySelector('form') || r;
    var first = anchor.querySelector('label,fieldset');
    if (first) first.parentNode.insertBefore(box, first); else anchor.appendChild(box);
  }
  function finish(c, id) {
    var d = c.data, p = (d.packages || []).find(function (x) { return x.id === id; });
    if (!p || !d.ortho_finish_enabled || !d.can_manage) return false;
    var open = (p.lines || []).filter(function (l) { return !n(l.used) && !n(l.recognized); }).sort(function (a, b) { return a.visit_no - b.visit_no; });
    if (open.length < 2) return false;
    var rest = open.reduce(function (a, l) { return a + n(l.allocated_value); }, 0);
    var docs = (d.providers || []).filter(function (x) { return x.active !== false && (!('doctor_key' in x) || !!x.doctor_key); }).map(function (x) { return [x.id, x.name]; });
    c.modal('التقويم خلص بدري',
      '<p>الزيارات المتبقية (' + open.length + ') هتتجمع في زيارة ' + open[0].visit_no + ' بقيمة ' + c.money(rest) +
      '. لما تتنفذ، الإيراد ونصيب الدكتور بيتسجلوا عادي، والفلوس اللي متدفعتش بتفضل على المريض: تتحصّل، أو تتشال بموافقة الإدارة (إشعار دائن بمراجعة شخصين). السعر مش بيتغيّر.</p>' +
      c.select('provider_id', 'الدكتور اللي أكّد إن التقويم خلص', docs) + c.field('reason', 'السبب', 'text', '', 'required minlength="5"'),
      function (v, k) { return c.command('ortho_finish_early', { package_id: id, provider_id: v.provider_id, reason: v.reason }, k); });
    return true;
  }
  function labLine(c, p) {
    if (!p || !p.payment_schedule || !(n(p.lab_cost) > 0)) return '';
    var taken = n(((c.data || {}).ortho_lab_taken || {})[p.id]);
    return '<p data-rx-ortho-lab>تكلفة التقويم (المعمل) ' + c.money(p.lab_cost) + ' · اتخصمت من نصيب الدكتور ' + c.money(taken) +
      (taken < n(p.lab_cost) ? ' · باقي ' + c.money(n(p.lab_cost) - taken) + ' تتخصم من الزيارات الجاية' : '') + '</p>';
  }
  window.SSMPDOrthoPlan = { execute: execute, finish: finish, labLine: labLine, shortfall: shortfall };
})();
