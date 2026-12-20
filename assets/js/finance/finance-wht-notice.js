/* «إشعار خصم وتحصيل تحت حساب الضريبة» — the printed withholding-tax notice of a supplier payment (owner 2026-12-20 «موافق ابنيها»).
   Loaded lazily by finance-supplier-pay.js. Server: clinic_finance_supplier_pay('notice', {id}) — the number WHT-YYYY-NNNNNN is issued
   when the payment request is approved, so a draft / pending request has no notice. Built with SSMPDPrint on the official letterhead
   (docs/ui-references/PRINT-DOCUMENTS.md): no centre name in the title, فصحى, English digits. */
(function (w) {
  'use strict';
  var KIND = { supplies: 'توريدات', services: 'خدمات' };
  function html(P, v) {
    var lines = v.lines || [], rate = Number(v.rate) || 0, tb = 0, ta = 0;
    var rows = lines.map(function (l, k) {
      tb += Math.round(Number(l.base) * 100); ta += Math.round(Number(l.amount) * 100);
      return '<tr><td>' + (k + 1) + '</td><td style="text-align:right"><span class="ltr">' + P.esc(l.reference || '—') + '</span></td><td><span class="ltr">' + P.day(l.day) +
        '</span></td><td>' + P.esc(KIND[v.kind] || v.kind) + '</td><td>' + P.money(l.base) + '</td><td><span class="ltr">' + rate + '%</span></td><td>' + P.money(l.amount) + '</td></tr>';
    });
    var total = '<tr><td colspan="4" style="text-align:left"><b>الإجمالي</b></td><td><b>' + P.money(tb / 100) + '</b></td><td></td><td><b>' + P.money(ta / 100) + '</b></td></tr>';
    var payer = v.payer || {}, sup = v.supplier || {};
    var meta = [['الجهة الخاصمة', payer.name], ['رقمها الضريبي', payer.tax_no, 1], ['تاريخ الإشعار', P.day(v.issued_at), 1],
      ['المورد', sup.name], ['رقمه الضريبي', sup.tax_no, 1], ['الربع الضريبي', 'Q' + v.quarter + ' / ' + v.year, 1], ['رقم طلب السداد', v.request_no || '—', 1]];
    var tile = function (label, value, cls) { return '<div class="box"><h4>' + label + '</h4>' + P.kv('', P.money(value) + ' ج.م', cls || 'big') + '</div>'; };
    return P.documentHtml('إشعار خصم ' + v.notice_no, P.page(
      P.title('إشعار خصم وتحصيل تحت حساب الضريبة', 'رقم الإشعار', v.notice_no) + P.meta(meta) +
      P.table(['م', 'الفاتورة', 'التاريخ', 'نوع التعامل', 'المبلغ الخاضع للخصم', 'النسبة', 'قيمة الخصم'], rows, total) +
      '<div class="box" style="margin-top:10px">' + P.kv('قيمة الخصم بالحروف', P.esc(P.words(v.amount))) + '</div>' +
      '<div class="sum" style="margin-top:12px;grid-template-columns:repeat(3,minmax(0,1fr))">' +
        tile('المبلغ الخاضع للخصم', v.base) + tile('المبلغ المخصوم <span class="ltr">' + rate + '%</span>', v.amount) + tile('الصافي المدفوع للمورد', v.net) + '</div>' +
      P.sig([['المحاسب', 'الاسم والتوقيع'], ['المدير المالي', 'الاسم والتوقيع'], ['ختم المركز', '']]) +
      '<div class="note">خُصم المبلغ المبيّن أعلاه من مستحقات المورد وفقًا لنظام الخصم والتحصيل تحت حساب الضريبة، ويُورَّد إلى مصلحة الضرائب المصرية ضمن نموذج الربع الضريبي المذكور. ' +
      'يحتفظ المورد بهذا الإشعار لخصمه من الضريبة المستحقة عليه. طُبع من لوحة التحكم بتاريخ <span class="ltr">' + P.esc(P.stamp(new Date().toISOString())) + '</span>.</div>'));
  }
  function print(rpc, id, win) {
    var P = w.SSMPDPrint;
    if (!win) { try { win = P.blank(); } catch (e) { alert(e.message); return Promise.resolve(false); } }
    return rpc('notice', { id: id }).then(function (v) { P.open(html(P, v), win); return true; }).catch(function (e) {
      try { win.document.body.innerHTML = '<p dir="rtl" style="font-family:Tahoma;padding:24px">' + P.esc(e.message) + '</p>'; } catch (x) { /* window closed */ }
      return false;
    });
  }
  w.SSMPDWhtNotice = { html: html, print: print };
})(window);
