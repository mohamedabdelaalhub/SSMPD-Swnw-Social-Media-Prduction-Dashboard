/* SSMPD — «حركات الوردية بالتفصيل» (owner 2026-11-15).
   Cashier: own open shift(s). Financial manager / GM / super admin: any shift, period ≤ 31 days, employee filter.
   Filters by method/kind, totals, Excel export (SheetJS when loaded, CSV otherwise) and PDF via the print dialog. */
(function(){'use strict';
var M={cash:'نقدي',pos:'فيزا',bank:'تحويل بنكي',instapay:'إنستا باي',wallet:'محفظة'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function num(v){return window.SSMPDMoney.format(v);}
function money(v){return num(v)+' ج.م';}
function time(v){return v?new Date(v).toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'}):'';}
function day(v){return v?new Date(v).toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',weekday:'long',day:'numeric',month:'long'}):'';}
function cairoDay(){if(window.SSMPDBusinessDay)return window.SSMPDBusinessDay.today();/* «يوم العمل» 20261127340000 */return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
var WK={vodafone:'فودافون كاش',valu:'فاليو',other:'محفظة تانية'};
/* 20261125030000: a wallet receipt carries which wallet («محفظة — فودافون كاش»); unknown kind stays «محفظة» */
function wk(r){return r&&r.method==='wallet'&&WK[r.wallet_kind]?' — '+WK[r.wallet_kind]:'';}
function methodLabel(m){if(m&&m.indexOf('>')>0){var p=m.split('>');return (M[p[0]]||p[0])+' ← '+(M[p[1]]||p[1]);}return M[m]||m||'';}
function kindLabel(r){return r.direction==='fix'?'تصحيح طريقة دفع':r.direction==='out'?'خارج من الخزينة':r.kind==='insurance'?'تأمين — نصيب المريض':'خاص — المريض بيدفع كامل';}
function cls(r){return r.direction==='fix'?'fix':r.direction==='out'?'out':r.kind==='insurance'?'ins':'';}
var FILTERS={all:function(){return true;},cash:function(r){return r.method==='cash';},pos:function(r){return r.method==='pos'||/>pos$/.test(r.method||'');},instapay:function(r){return r.method==='instapay';},ins:function(r){return r.kind==='insurance';},out:function(r){return r.direction==='out';}};
var FILTER_LABELS=[['all','الكل'],['cash','نقدي'],['pos','فيزا'],['instapay','إنستا باي'],['ins','تأمين'],['out','صرف ومرتجع']];
function rowHtml(r,multi){var ins=r.insurance;var amount=Number(r.amount);
 return '<article class="mv-row '+cls(r)+'"><div class="mv-time">'+esc(time(r.at))+'</div><div class="mv-who"><strong>'+esc(r.title)+'</strong>'+(multi?'<span class="mv-emp">الموظف: '+esc(r.cashier_name)+'</span>':'')+'<small>'+esc(r.detail||'')+'</small>'+(r.doctor_names?'<small class="mv-doc">الطبيب: '+esc(r.doctor_names)+'</small>':'')+(window.SSMPDMultiPay?window.SSMPDMultiPay.block(r.mp_visits,r.mp_note,r.mp_cross):'')+'</div>'+
  '<div class="mv-kind"><span class="mv-tag '+cls(r)+'">'+esc(kindLabel(r))+'</span>'+(ins?'<small>'+esc(ins.payer)+(ins.cover!=null?' بتتحمل '+esc(ins.cover)+'٪':'')+' · مطالبة على الجهة '+esc(money(ins.claim))+' · إجمالي الخدمة '+esc(money(ins.total))+'</small>':'')+(payerOf(r)?'<small class="mv-payer">جهة التعاقد: <b>'+esc(payerOf(r))+'</b></small>':'')+'</div>'+
  '<div class="mv-method">'+esc((methodLabel(r.method)+wk(r)))+(r.receipt_no?'<small class="mv-rc">إيصال '+esc(r.receipt_no)+'</small>':'')+'<small>'+esc(r.reference||'')+'</small></div>'+
  '<div class="mv-amt"><bdi dir="ltr">'+(amount>0&&r.direction!=='fix'?'+':'')+num(amount)+'</bdi> ج.م</div></article>';}
function totals(rows){var sum=function(f){return rows.filter(f).reduce(function(n,r){return n+Number(r.amount||0);},0);};
 return {cashIn:sum(function(r){return r.direction==='in'&&r.method==='cash';}),cashOut:-sum(function(r){return r.direction==='out'&&r.method==='cash';}),
  card:sum(function(r){return r.direction==='in'&&r.method==='pos';}),instapay:sum(function(r){return r.direction==='in'&&r.method==='instapay';}),
  ins:sum(function(r){return r.direction==='in'&&r.kind==='insurance';}),claims:rows.reduce(function(n,r){return n+(r.insurance?Number(r.insurance.claim||0):0);},0)};}
/* owner 2026-12-04: «اسم المريض» / «القسم» / «الطبيب» in their own columns (server keys from mig 20261204100000; before it, a receipt's
   title is its patient). Blank for lines that are not about a patient (expenses, handover). «المريض / البيان» stays for the text. */
function patientOf(r){return r.patient_name||(r.direction==='in'&&r.title!=='تحصيل الخزينة'?r.title||'':'');}
/* Dr. Dina via the owner 2026-12-04 «يبقي موجود جهة التعاقد او انه سونو»: the contracting entity of the receipt (mig 20261205010000
   'payer_names': insurance / company / union / club; before it, the insurance claim's entity), else «سونو» = the patient pays the centre.
   Only for rows about a patient (blank for expenses, handover, doctor payouts). */
var SONU='سونو';
function payerOf(r){if(!patientOf(r))return '';return r.payer_names||(r.insurance&&r.insurance.payer)||SONU;}
function exportRows(rows){return rows.map(function(r){var i=r.insurance||{};return [day(r.at),time(r.at),r.cashier_name,r.register_name,patientOf(r),r.department_names||'',r.doctor_names||'',payerOf(r),r.title,r.detail||'',kindLabel(r),i.payer||'',i.cover!=null?i.cover+'%':'',i.claim!=null?Number(i.claim):'',(methodLabel(r.method)+wk(r)),r.receipt_no||'',r.reference||'',r.direction==='out'?'خارج':r.direction==='fix'?'تصحيح':'داخل',Number(r.amount),Number(r.mp_visits)>1?r.mp_note||'':'',Number(r.mp_visits)>1?Number(r.mp_visits):''];});}
var HEAD=['اليوم','الوقت','الموظف','الخزينة','اسم المريض','القسم','الطبيب','جهة التعاقد','المريض / البيان','الخدمة والملف','النوع','جهة التأمين','نسبة الجهة','مطالبة على الجهة','طريقة التحصيل','رقم الإيصال','المرجع','داخل / خارج','المبلغ','ملاحظة الدفعة','عدد الزيارات'];
function exportExcel(rows,title){/* item 17: Excel library on demand — wait for it once; if it can't load, the CSV below is used as before */if(!(window.XLSX&&window.XLSX.utils)&&window.SSMPDXlsx&&!exportExcel.__wait){exportExcel.__wait=1;var __go=function(){exportExcel(rows,title);exportExcel.__wait=0;};window.SSMPDXlsx.ready().then(__go,__go);return 'xlsx';}var name=String(title||'حركات الخزينة').replace(/[\\/:*?"<>|]/g,'-');
 if(window.XLSX&&window.XLSX.utils){var ws=window.XLSX.utils.aoa_to_sheet([HEAD].concat(exportRows(rows)));ws['!cols']=[16,7,14,16,22,16,22,20,22,30,22,18,10,14,14,16,14,10,12,36,10].map(function(w){return {wch:w};});var wb=window.XLSX.utils.book_new();wb.Workbook={Views:[{RTL:true}]};window.XLSX.utils.book_append_sheet(wb,ws,'الحركات');window.XLSX.writeFile(wb,name+'.xlsx');return 'xlsx';}
 var csv='﻿'+[HEAD].concat(exportRows(rows)).map(function(r){return r.map(function(v){return '"'+String(v).replace(/"/g,'""')+'"';}).join(',');}).join('\r\n');
 var a=document.createElement('a');a.href=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));a.download=name+'.csv';document.body.appendChild(a);a.click();a.remove();setTimeout(function(){URL.revokeObjectURL(a.href);},1000);return 'csv';}
function P_day(v){return window.SSMPDPrint?window.SSMPDPrint.day(v):String(v||'');}
function printSection(section){var root=document.documentElement;section.classList.add('mv-print-target');root.classList.add('mv-printing');
 var done=function(){root.classList.remove('mv-printing');section.classList.remove('mv-print-target');window.removeEventListener('afterprint',done);};window.addEventListener('afterprint',done);
 try{window.print();}finally{setTimeout(done,1500);}}
/* owner 2026-11-24 «ليه تقرير ال pdf بيطلع بالشكل دا، ليه مش متقسم جدول واضح وسهل»: the PDF is a real table on the official
   letterhead (swnw-print.js, CLAUDE.md rule 7): date + time on every row, one section per day with its subtotal, grand total, no
   centre name in the title, formal Arabic, Latin digits. */
var PM={cash:'نقدي',pos:'بطاقة',bank:'تحويل بنكي',instapay:'إنستا باي',wallet:'محفظة إلكترونية'};
function pdfMethod(m){if(m&&m.indexOf('>')>0){var p=m.split('>');return (PM[p[0]]||p[0])+' ← '+(PM[p[1]]||p[1]);}return PM[m]||m||'—';}
function pdfKind(r){return r.direction==='fix'?'تصحيح طريقة الدفع':r.direction==='out'?'صرف من الخزينة':r.kind==='insurance'?'تأمين — حصة المريض':'خاص';}
function splitDetail(r){var parts=String(r.detail||'').split(' · ').map(function(x){return x.trim();}).filter(Boolean),file='',rest=[];
 parts.forEach(function(x){if(/^ملف\s+/.test(x)&&!file)file=x.replace(/^ملف\s+/,'');else rest.push(x);});return {service:rest.join(' · '),file:file};}
function cairoKey(v){return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(v));}
function dayName(v){return new Date(v).toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',weekday:'long'});}
function dmy(v){var x=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit',year:'numeric'}).formatToParts(new Date(v)).reduce(function(o,p){o[p.type]=p.value;return o;},{});return x.day+'-'+x.month+'-'+x.year;}
function countWord(n){return n===1?'حركة واحدة':n===2?'حركتان':n<=10?n+' حركات':n+' حركة';}
function pdfHtml(rows,o){var P=window.SSMPDPrint,e=P.esc,mo=P.money;o=o||{};rows=rows.slice().sort(function(a,b){return new Date(a.at)-new Date(b.at);});
 var head=['التاريخ والوقت','المريض / البيان','الخدمة','رقم الملف','الموظف','طريقة الدفع','نوع السداد','رقم الإيصال / رقم العملية','المبلغ (ج.م)'];
 var widths=[11,14,14,11,10,8,9,14,9];
 var sums=function(list){var i=0,out=0;list.forEach(function(r){var a=Number(r.amount||0);if(r.direction==='fix')return;if(a>=0)i+=a;else out+=a;});return {in:i,out:out,net:i+out};};
 var days=[],by={};rows.forEach(function(r){var k=cairoKey(r.at);if(!by[k]){by[k]=[];days.push(k);}by[k].push(r);});
 var line=function(r){var d=splitDetail(r),a=Number(r.amount||0);return '<tr><td><bdi class="ltr">'+e(dmy(r.at))+'</bdi><br><span class="tm">'+e(P.time(r.at))+'</span></td><td class="n">'+e(r.title||'—')+'</td><td class="n">'+e(d.service||'—')+'</td><td><bdi class="ltr">'+e(d.file||'—')+'</bdi></td><td class="n">'+e(r.cashier_name||'—')+'</td><td>'+e((pdfMethod(r.method)+wk(r)))+'</td><td>'+e(pdfKind(r))+'</td><td>'+(r.receipt_no?'<bdi class="ltr"><b>'+e(r.receipt_no)+'</b></bdi>'+(r.reference&&r.reference!==r.receipt_no?'<br><span class="tm"><bdi class="ltr">'+e(r.reference)+'</bdi></span>':''):'<bdi class="ltr">'+e(r.reference||'—')+'</bdi>')+'</td><td class="amt'+(a<0?' neg':'')+'"><bdi class="ltr">'+(a<0?'−':'')+mo(Math.abs(a))+'</bdi></td></tr>';};
 var body='';days.forEach(function(k){var list=by[k],t=sums(list);
  body+='<tr class="dh"><td colspan="9">'+e(dayName(list[0].at))+' — <bdi class="ltr">'+e(dmy(list[0].at))+'</bdi> — '+e(countWord(list.length))+'</td></tr>'+list.map(line).join('')+
   '<tr class="sub"><td colspan="8">إجمالي يوم <bdi class="ltr">'+e(dmy(list[0].at))+'</bdi> — المقبوضات <bdi class="ltr">'+mo(t.in)+'</bdi> · المدفوعات <bdi class="ltr">'+mo(Math.abs(t.out))+'</bdi></td><td class="amt"><bdi class="ltr">'+mo(t.net)+'</bdi></td></tr>';});
 var g=sums(rows),meth={},order=[];rows.forEach(function(r){if(r.direction!=='in')return;var m=(pdfMethod(r.method)+wk(r));if(!(m in meth)){meth[m]=0;order.push(m);}meth[m]+=Number(r.amount||0);});
 var grand='<tr class="gt"><td colspan="8">الإجمالي العام للفترة — المقبوضات <bdi class="ltr">'+mo(g.in)+'</bdi> · المدفوعات <bdi class="ltr">'+mo(Math.abs(g.out))+'</bdi> · الصافي</td><td class="amt"><bdi class="ltr">'+mo(g.net)+'</bdi></td></tr>';
 var methods=order.length?'<div class="mvp-sum"><h4>المقبوضات حسب طريقة الدفع</h4>'+P.table(['طريقة الدفع','المبلغ (ج.م)'],order.map(function(m){return '<tr><td>'+e(m)+'</td><td class="amt"><bdi class="ltr">'+mo(meth[m])+'</bdi></td></tr>';}),'<tr class="tot"><td>إجمالي المقبوضات</td><td class="amt"><bdi class="ltr">'+mo(g.in)+'</bdi></td></tr>')+'</div>':'';
 var css='<style>.mvp table.mv{width:100%;border-collapse:collapse;table-layout:fixed;font-size:9px;margin-bottom:8px}.mvp table.mv th,.mvp table.mv td{border:1px solid #c7d0e6;padding:3px 4px;text-align:center;vertical-align:middle;word-wrap:break-word}.mvp table.mv th{background:#0F369D;color:#fff;font-weight:700}.mvp table.mv thead{display:table-header-group}.mvp table.mv td.n{text-align:right}.mvp td.amt{font-weight:700;white-space:nowrap}.mvp td.neg{color:#D0402A}.mvp .tm{color:#5B6676}.mvp bdi.ltr{white-space:nowrap}.mvp table.mv td{overflow:hidden}.mvp tr{break-inside:avoid}.mvp tr.dh td{background:#EEF2FB;color:#0F369D;font-weight:700;text-align:right;font-size:10px}.mvp tr.sub td{background:#F7F9FD;font-weight:700;text-align:right}.mvp tr.sub td.amt,.mvp tr.gt td.amt{text-align:center}.mvp tr.gt td{background:#0F369D;color:#fff;font-weight:700;text-align:right;font-size:10px}.mvp-sum{break-inside:avoid;width:60%}.mvp h4{margin:10px 0 4px;color:#0F369D;font-size:12px}</style>';
 var table='<table class="mv"><colgroup>'+widths.map(function(x){return '<col style="width:'+x+'%">';}).join('')+'</colgroup><thead><tr>'+head.map(function(h){return '<th>'+e(h)+'</th>';}).join('')+'</tr></thead><tbody>'+body+grand+'</tbody></table>';
 var bd=function(x){return '<bdi class="ltr">'+e(x)+'</bdi>';},period=o.from&&o.to?'من '+bd(dmy(o.from+'T12:00:00Z'))+' إلى '+bd(dmy(o.to+'T12:00:00Z')):e(o.period||'—');
 var mrow=function(k,v){return '<div><span class="k">'+e(k)+':</span> '+v+'</div>';};
 var meta='<div class="meta">'+mrow('الفترة',period)+mrow('الموظف',e(o.who||'جميع الموظفين'))+mrow('عدد الحركات',bd(String(rows.length)))+mrow('تاريخ الطباعة',bd(dmy(new Date()))+' '+e(P.time(new Date())))+(o.filter?mrow('التصفية',e(o.filter)):'')+'</div>';
 var inner=css+'<div class="mvp">'+P.title(o.heading||'كشف حركات الخزائن')+meta+table+methods+'</div>';
 return P.documentHtml(o.heading||'كشف حركات الخزائن',P.flow(inner));}
/* «الوارد والمنصرف» (owner 2026-12-04, like the IHospital «Treasury Movement Report»): the official paper (swnw-print.js, rule 7 — no
   centre name in the title), «من / إلى» on top, RIGHT block «الوارد» (receipts) and LEFT block «المنصرف» (money out), a total under each
   block, totals per payment method, «صافي النقدية» at the end; every page shows «صفحة x من y», who printed it and when. Same rows as
   the screen (period / employee / shift and the chip filter); method corrections are not new money → counted on one line only. */
function centerBranch(){var c=(window.SSMPD_CONFIG||{}).centerName||'',m=/فرع\s+(.+)$/.exec(c);return m?m[1].trim():'';}
function outLabel(r){var t=String(r.title||''),dt=String(r.detail||'');if(r.doctor_names&&/أتعاب|طبيب|دكتور/.test(t+' '+dt))return 'أتعاب د / '+String(r.doctor_names).replace(/(^|، )د\.?\s*/g,'$1')+(dt&&dt!==t?' — '+dt:'');
 if(r.patient_name)return 'مرتجع / استرداد — '+r.patient_name+(dt?' — '+dt:'');return t+(dt&&dt!==t?' — '+dt:'');}
function cssText(s){return String(s==null?'':s).replace(/[\\"]/g,'\\$&').replace(/[\r\n]+/g,' ');}
/* one model for the print and the Excel (owner 2026-12-04 «نسخة الوارد والمنصرف ب اكسل»): same rows, columns, totals and filters */
var IO_IN_HEAD=['م','الفرع','رقم الإيصال','المريض','رقم الملف','التاريخ','الخدمة','الطبيب','جهة التعاقد','البيان','القيمة','الملاحظات'];
var IO_OUT_HEAD=['م','الفرع','التاريخ','رقم الإيصال / السند','البيان','القيمة','الملاحظات'];
function ioModel(rows,o){var mo=window.SSMPDPrint?window.SSMPDPrint.money:num;o=o||{};rows=rows.slice().sort(function(a,b){return new Date(a.at)-new Date(b.at);});
 var ins=rows.filter(function(r){return r.direction==='in';}),outs=rows.filter(function(r){return r.direction==='out';}),fixes=rows.filter(function(r){return r.direction==='fix';});
 var br=centerBranch(),sum=function(list){return list.reduce(function(t,r){return t+Math.abs(Number(r.amount||0));},0);},tin=sum(ins),tout=sum(outs);
 var inRows=ins.map(function(r,i){var d=splitDetail(r),q=r.insurance,notes=[];if(q)notes.push('تأمين: '+q.payer+' — مطالبة '+mo(q.claim));if(r.receipt_no&&r.reference&&r.reference!==r.receipt_no)notes.push('مرجع '+r.reference);if(Number(r.mp_visits)>1&&r.mp_note)notes.push(r.mp_note);
  return {r:r,no:i+1,branch:r.branch||br||'—',receipt:r.receipt_no||r.reference||'—',patient:patientOf(r)||'—',file:d.file||'—',service:d.service||'—',doctor:r.doctor_names||'—',payer:payerOf(r)||SONU,text:'تحصيل — '+methodLabel(r.method)+wk(r),amount:Math.abs(Number(r.amount||0)),notes:notes.join(' · ')};});
 var outRows=outs.map(function(r,i){var notes=[];if(r.method&&r.method!=='cash')notes.push(methodLabel(r.method)+wk(r));if(r.receipt_no&&r.reference&&r.reference!==r.receipt_no)notes.push('مرجع '+r.reference);
  return {r:r,no:i+1,branch:r.branch||br||'—',receipt:r.receipt_no||r.reference||'—',text:outLabel(r)||'—',amount:Math.abs(Number(r.amount||0)),notes:notes.join(' · ')};});
 var meth={},order=[];rows.forEach(function(r){if(r.direction==='fix')return;var k=methodLabel(r.method)+wk(r);if(!(k in meth)){meth[k]={i:0,o:0};order.push(k);}if(r.direction==='in')meth[k].i+=Math.abs(Number(r.amount||0));else meth[k].o+=Math.abs(Number(r.amount||0));});
 var cashIn=ins.filter(function(r){return r.method==='cash';}),cashOut=outs.filter(function(r){return r.method==='cash';});
 var keys=rows.map(function(r){return cairoKey(r.at);}).sort();
 return {inRows:inRows,outRows:outRows,tin:tin,tout:tout,methods:order.map(function(k){return {name:k,i:meth[k].i,o:meth[k].o,net:meth[k].i-meth[k].o};}),net:sum(cashIn)-sum(cashOut),fixes:fixes.length,
  from:o.from||keys[0],to:o.to||keys[keys.length-1]};}
function ioHtml(rows,o){var P=window.SSMPDPrint,e=P.esc,mo=P.money;o=o||{};var m=ioModel(rows,o),tin=m.tin,tout=m.tout;
 var bd=function(x){return '<bdi class="ltr">'+e(x)+'</bdi>';},
  /* a reference like «CC-0-04-12-2026-002228» is one unbreakable LTR piece on its own line (it used to wrap over 4 lines) */
  noteHtml=function(t){return String(t||'').split(' · ').map(function(p){return e(p).replace(/[A-Za-z]{1,6}-[\w-]{4,}/g,function(m){return '<bdi class="ltr">'+m+'</bdi>';});}).join('<br>');},when=function(r){return bd(dmy(r.at))+'<br><span class="tm">'+e(P.time(r.at))+'</span>';};
 var inRows=m.inRows.map(function(x){return '<tr><td class="nw">'+x.no+'</td><td>'+e(x.branch)+'</td><td class="nw">'+bd(x.receipt)+'</td><td class="n">'+e(x.patient)+'</td><td class="nw">'+bd(x.file)+'</td><td class="dt nw">'+when(x.r)+'</td><td class="n">'+e(x.service)+'</td><td class="n">'+e(x.doctor)+'</td><td class="n">'+e(x.payer)+'</td><td class="n">'+e(x.text)+'</td><td class="amt">'+bd(mo(x.amount))+'</td><td class="n">'+noteHtml(x.notes)+'</td></tr>';});
 var outRows=m.outRows.map(function(x){return '<tr><td class="nw">'+x.no+'</td><td>'+e(x.branch)+'</td><td class="dt nw">'+when(x.r)+'</td><td class="nw">'+bd(x.receipt)+'</td><td class="n">'+e(x.text)+'</td><td class="amt">'+bd(mo(x.amount))+'</td><td class="n">'+noteHtml(x.notes)+'</td></tr>';});
 /* owner 2026-12-04 «خلي الوارد بالعرض كله والمنصرف تحته بالعرض كله برضه علشان الداتا تبقي واخدة مساحتها»: two full-width blocks, one under
    the other (was side by side), and no Arabic word ever breaks — short columns stay on one line, long ones wrap only at spaces */
 var block=function(cls,title,head,widths,body,total,empty){return '<section class="io-blk '+cls+'"><h3>'+e(title)+'</h3><table class="io-t"><colgroup>'+widths.map(function(x){return '<col style="width:'+x+'%">';}).join('')+'</colgroup><thead><tr>'+head.map(function(h){return '<th>'+e(h)+'</th>';}).join('')+'</tr></thead><tbody>'+(body.join('')||'<tr><td colspan="'+head.length+'">'+e(empty)+'</td></tr>')+'<tr class="gt"><td colspan="'+(head.length-2)+'">إجمالي '+e(title)+'</td><td class="amt">'+bd(mo(total))+'</td><td></td></tr></tbody></table></section>';};
 var right=block('io-in','الوارد',IO_IN_HEAD,[3,5,12,9,10,7,9,8,8,7,8,14],inRows,tin,'لا يوجد وارد في الفترة');
 var left=block('io-out','المنصرف',IO_OUT_HEAD,[4,8,10,16,34,12,16],outRows,tout,'لا يوجد منصرف في الفترة');
 var net=m.net,fixes={length:m.fixes};
 var methods='<div class="io-sum"><h4>الإجمالي حسب طريقة الدفع</h4>'+P.table(['طريقة الدفع','الوارد','المنصرف','الصافي'],m.methods.map(function(k){return '<tr><td>'+e(k.name)+'</td><td class="amt">'+bd(mo(k.i))+'</td><td class="amt">'+bd(mo(k.o))+'</td><td class="amt">'+bd(mo(k.net))+'</td></tr>';}),'<tr class="tot"><td>الإجمالي</td><td class="amt">'+bd(mo(tin))+'</td><td class="amt">'+bd(mo(tout))+'</td><td class="amt">'+bd(mo(tin-tout))+'</td></tr>')+
  '<div class="io-net"><span>صافي النقدية (نقدي وارد − نقدي منصرف)</span><b>'+bd(mo(net))+'</b></div>'+(fixes.length?'<p class="io-fix">تصحيحات طريقة دفع في الفترة: '+bd(String(fixes.length))+' — مش فلوس جديدة، ومش محسوبة في الوارد أو المنصرف.</p>':'')+'</div>';
 var from=m.from,to=m.to;
 var who=o.printedBy||'—',at=new Date(),stamp=dmy(at)+' '+P.time(at);
 var mrow=function(k,v){return '<div><span class="k">'+e(k)+':</span> '+v+'</div>';};
 var meta='<div class="meta">'+mrow('من',from?bd(dmy(from+'T12:00:00Z')):'—')+mrow('إلى',to?bd(dmy(to+'T12:00:00Z')):'—')+mrow('الموظف',e(o.who||'جميع الموظفين'))+(o.period?mrow('الوردية',e(o.period)):'')+(o.filter?mrow('التصفية',e(o.filter)):'')+mrow('طُبع بواسطة',e(who))+mrow('وقت الطباعة',bd(dmy(at))+' '+e(P.time(at)))+'</div>';
 var css='<style>@page{size:A4;margin:0 0 9mm 0;@bottom-left{content:"صفحة " counter(page) " من " counter(pages);font:9px Tahoma,sans-serif;color:#5B6676}@bottom-right{content:"طُبع بواسطة: '+cssText(who)+' — '+cssText(stamp)+'";font:9px Tahoma,sans-serif;color:#5B6676}}'+
  '.bgf{height:288mm}.iop .io-blk{width:100%;margin:0 0 10px}'+
  '.iop h3{margin:0 0 3px;color:#fff;background:#0F369D;text-align:center;font-size:12px;padding:3px;border-radius:4px 4px 0 0}.iop .io-out h3{background:#F15A22}'+
  '.iop table.io-t{width:100%;border-collapse:collapse;table-layout:fixed;font-size:8px}.iop .io-t th,.iop .io-t td{border:1px solid #c7d0e6;padding:2px 3px;text-align:center;vertical-align:middle;white-space:normal;word-break:normal;overflow-wrap:normal;hyphens:none}.iop .io-t th,.iop .io-t td.nw{white-space:nowrap}.iop .io-t th{background:#EEF2FB;color:#0F369D;font-weight:700}'+
  '.iop .io-t thead{display:table-header-group}.iop .io-t tr{break-inside:avoid}.iop .io-t td.n{text-align:right}.iop td.amt{font-weight:700;white-space:nowrap}.iop .tm{color:#5B6676}.iop bdi.ltr{white-space:nowrap}.iop .io-t td.n bdi.ltr{white-space:nowrap;font-size:7px}.iop .io-t td.dt{font-size:7px}'+
  '.iop tr.gt td{background:#0F369D;color:#fff;font-weight:700;font-size:8.5px}.iop .io-out tr.gt td{background:#F15A22}.iop .io-sum{break-inside:avoid;width:70%;margin-top:10px}.iop h4{margin:6px 0 4px;color:#0F369D;font-size:12px}'+
  '.iop .io-net{display:flex;justify-content:space-between;border:2px solid #0F369D;border-radius:6px;padding:6px 10px;font-size:13px;font-weight:700;color:#0F369D}.iop .io-fix{font-size:10px;color:#5B6676}</style>';
 var inner=css+'<div class="iop">'+P.title('الوارد والمنصرف')+meta+right+left+methods+'</div>';
 return P.documentHtml('الوارد والمنصرف',P.flow(inner));}
/* «⬇ تصدير الوارد والمنصرف Excel»: the same report as the print, one RTL sheet — header (من / إلى / الموظف / الوردية / التصفية / طُبع
   بواسطة / وقت الطباعة), «الوارد» with its total, «المنصرف» with its total, «الإجمالي حسب طريقة الدفع», «صافي النقدية». Amounts are
   numbers, dates dd-mm-yyyy and times with Latin digits (rule 8). SheetJS when loaded, CSV otherwise. */
function ioSheet(rows,o){o=o||{};var m=ioModel(rows,o),at=new Date(),P=window.SSMPDPrint,t=function(v){return P&&P.time?P.time(v):time(v);},d=function(k){return k?dmy(k+'T12:00:00Z'):'—';};
 var out=[['الوارد والمنصرف'],['من',d(m.from),'إلى',d(m.to)],['الموظف',o.who||'جميع الموظفين']];
 if(o.period)out.push(['الوردية',o.period]);if(o.filter)out.push(['التصفية',o.filter]);
 out.push(['طُبع بواسطة',o.printedBy||'—','وقت الطباعة',dmy(at)+' '+t(at)],[],['الوارد'],IO_IN_HEAD.slice());
 m.inRows.forEach(function(x){out.push([x.no,x.branch,x.receipt,x.patient,x.file,dmy(x.r.at)+' '+t(x.r.at),x.service,x.doctor,x.payer,x.text,x.amount,x.notes]);});
 if(!m.inRows.length)out.push(['لا يوجد وارد في الفترة']);
 out.push(['إجمالي الوارد','','','','','','','','','',m.tin,''],[],['المنصرف'],IO_OUT_HEAD.slice());
 m.outRows.forEach(function(x){out.push([x.no,x.branch,dmy(x.r.at)+' '+t(x.r.at),x.receipt,x.text,x.amount,x.notes]);});
 if(!m.outRows.length)out.push(['لا يوجد منصرف في الفترة']);
 out.push(['إجمالي المنصرف','','','','',m.tout,''],[],['الإجمالي حسب طريقة الدفع'],['طريقة الدفع','الوارد','المنصرف','الصافي']);
 m.methods.forEach(function(k){out.push([k.name,k.i,k.o,k.net]);});
 out.push(['الإجمالي',m.tin,m.tout,m.tin-m.tout],[],['صافي النقدية (نقدي وارد − نقدي منصرف)',m.net]);
 if(m.fixes)out.push(['تصحيحات طريقة دفع في الفترة: '+m.fixes+' — مش فلوس جديدة، ومش محسوبة في الوارد أو المنصرف.']);
 return {aoa:out,name:'الوارد والمنصرف — من '+d(m.from)+' إلى '+d(m.to)};}
function exportIOExcel(rows,o){/* item 17: Excel library on demand — wait for it once; if it can't load, the CSV below is used as before */if(!(window.XLSX&&window.XLSX.utils)&&window.SSMPDXlsx&&!exportIOExcel.__wait){exportIOExcel.__wait=1;var __go=function(){exportIOExcel(rows,o);exportIOExcel.__wait=0;};window.SSMPDXlsx.ready().then(__go,__go);return 'xlsx';}var sh=ioSheet(rows,o),name=sh.name.replace(/[\\/:*?"<>|]/g,'-');
 if(window.XLSX&&window.XLSX.utils){var ws=window.XLSX.utils.aoa_to_sheet(sh.aoa);ws['!cols']=[6,14,16,22,12,18,22,18,18,22,14,30].map(function(w){return {wch:w};});var wb=window.XLSX.utils.book_new();wb.Workbook={Views:[{RTL:true}]};window.XLSX.utils.book_append_sheet(wb,ws,'الوارد والمنصرف');window.XLSX.writeFile(wb,name+'.xlsx');return 'xlsx';}
 var csv='\ufeff'+sh.aoa.map(function(r){return r.map(function(v){return '"'+String(v).replace(/"/g,'""')+'"';}).join(',');}).join('\r\n');
 var a=document.createElement('a');a.href=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));a.download=name+'.csv';document.body.appendChild(a);a.click();a.remove();setTimeout(function(){URL.revokeObjectURL(a.href);},1000);return 'csv';}
/* «⬇ تصدير الوارد والمنصرف PDF» (owner 2026-12-04 «وعايز اوبشن pdf كمان»): a real .pdf file of the SAME «الوارد والمنصرف» document
   (ioHtml: official paper, rule 7 — no centre name in the title; same columns, totals, filters). The document is laid out in a hidden
   frame (A4 width), drawn with html2canvas and cut into A4 pages between rows (never through a row); every page gets the letterhead,
   the «الوارد» / «المنصرف» headings + column heads again when a table continues, and «صفحة x من y» + who printed it and when at the
   bottom (as the print). Libraries: html2canvas 1.4.1 + jsPDF 2.5.1 from cdnjs (their globals; the html2pdf bundle hides them). If they cannot load, the print window
   opens instead (Save as PDF there) and a message says so. */
var PDF_LIBS=[['https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js',function(){return typeof window.html2canvas==='function';}],
 ['https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js',function(){return !!(window.jspdf&&window.jspdf.jsPDF);}]];
function loadScript(src,ok){return new Promise(function(res,rej){if(ok())return res();var s=document.createElement('script');s.src=src;s.onload=function(){ok()?res():rej(Error('library-load'));};s.onerror=function(){rej(Error('library-load'));};document.head.appendChild(s);});}
function loadPdfLib(){return Promise.all(PDF_LIBS.map(function(l){return loadScript(l[0],l[1]);}));}
/* cut points: the lowest y ≤ limit that is not inside a row / block; falls back to the limit when one row is taller than a page */
function pdfCut(start,limit,boxes){var y=limit;for(var guard=0;guard<500;guard++){var hit=null;for(var i=0;i<boxes.length;i++){var b=boxes[i];if(b[0]<y-1.5&&b[1]>y+1.5&&b[0]>start+0.5&&(!hit||b[0]<hit[0]))hit=b;}if(!hit)return y;y=hit[0];}return limit;}
/* pages of the laid-out document (fd = the frame document). The two blocks «الوارد» / «المنصرف» sit side by side, so before a cut that falls
   in the tables every block gets an empty spacer row that pushes its crossing row to the next page (like the print does): no row is ever cut. */
function pdfLayout(fd,cap){var fb=fd.querySelector('.fb'),top0=function(){return fb.getBoundingClientRect().top;},rel=function(el){var r=el.getBoundingClientRect(),t=top0();return [r.top-t,r.bottom-t];};
 var blocks=Array.prototype.slice.call(fd.querySelectorAll('td.io-in, td.io-out')),io=fd.querySelector('table.io');
 var heads=function(){return blocks.map(function(td){var t=td.getBoundingClientRect(),f=fb.getBoundingClientRect(),h=td.querySelector('thead');return {x:t.left-f.left,w:t.width,top:t.top-f.top,bottom:h?h.getBoundingClientRect().bottom-f.top:t.top-f.top,end:(td.querySelector('.io-t')||td).getBoundingClientRect().bottom-f.top};});};
 var headH=heads().reduce(function(n,h){return Math.max(n,h.bottom-h.top);},0)+2;
 var boxes=function(){return Array.prototype.map.call(fd.querySelectorAll('.fb .io-t tr, .fb .io-sum, .fb .io-sum tr, .fb h2, .fb h3, .fb h4, .fb .meta > div, .fb .io-net, .fb .io-fix'),rel);};
 var inBody=function(y){if(!io)return false;var t=rel(io),h=heads();return y>Math.max.apply(null,h.map(function(x){return x.bottom;}))+0.5&&y<t[1]-0.5;};
 var align=function(limit){blocks.forEach(function(td){var rows=td.querySelectorAll('.io-t > tbody > tr');for(var i=0;i<rows.length;i++){var r=rel(rows[i]);if(r[0]<limit-0.5&&r[1]>limit+0.5){
   var sp=fd.createElement('tr');sp.className='pdf-sp';sp.innerHTML='<td colspan="'+rows[i].children.length+'" style="height:'+(limit-r[0]).toFixed(2)+'px;padding:0;border:0;border-left:1px solid #c7d0e6;border-right:1px solid #c7d0e6"></td>';rows[i].parentNode.insertBefore(sp,rows[i]);
   for(var j=0;j<3;j++){var off=rel(rows[i])[0]-limit;if(Math.abs(off)<0.3)break;var cell=sp.firstChild,hNow=parseFloat(cell.style.height)||0;cell.style.height=Math.max(0,hNow-off).toFixed(2)+'px';}break;}}});};
 var pages=[],y=0;for(var guard=0;guard<400;guard++){var total=fb.scrollHeight;if(y>=total-0.5)break;var c=pages.length&&inBody(y)?cap-headH:cap,limit=y+c;
  if(limit>=total){pages.push([y,total,pages.length>0&&inBody(y)]);break;}
  if(inBody(limit))align(limit);var end=pdfCut(y,limit,boxes());if(end<=y+1)end=limit;pages.push([y,end,pages.length>0&&inBody(y)]);y=end;}
 return {pages:pages.length?pages:[[0,0,false]],heads:heads(),headH:headH};}
function exportIOPdf(rows,o){o=o||{};var P=window.SSMPDPrint;if(!P)throw Error('ملف الطباعة غير محمّل');
 var html=ioHtml(rows,o),m=ioModel(rows,o),d=function(k){return k?dmy(k+'T12:00:00Z'):'—';},name=('الوارد والمنصرف — من '+d(m.from)+' إلى '+d(m.to)).replace(/[\\/:*?"<>|]/g,'-')+'.pdf';
 var who=o.printedBy||'—',at=new Date(),stamp=dmy(at)+' '+P.time(at);
 var fr=document.createElement('iframe');fr.setAttribute('aria-hidden','true');fr.style.cssText='position:fixed;left:-10000px;top:0;width:794px;height:1123px;border:0;visibility:hidden';document.body.appendChild(fr);
 var done=function(){if(fr.parentNode)fr.parentNode.removeChild(fr);};
 var fd=fr.contentDocument;fd.open();fd.write(html);fd.close();
 var fonts=fd.fonts&&fd.fonts.ready?fd.fonts.ready:Promise.resolve(),imgs=Array.prototype.slice.call(fd.images||[]);
 var images=Promise.all(imgs.map(function(i){return i.complete?null:new Promise(function(r){i.onload=i.onerror=r;setTimeout(r,8000);});}));
 return Promise.all([loadPdfLib(),fonts,images]).then(function(){
  var fb=fd.querySelector('.fb'),bg=fd.querySelector('img.bgf');if(!fb)throw Error('no-content');
  var mm=fb.offsetWidth/210,L=pdfLayout(fd,192*mm);
  return window.html2canvas(fb,{scale:2,backgroundColor:null,useCORS:true,logging:false,windowWidth:794}).then(function(cv){
   var k=cv.width/fb.offsetWidth,pdf=new window.jspdf.jsPDF({unit:'mm',format:'a4',orientation:'portrait',compress:true}),bgData=null;
   try{if(bg&&bg.naturalWidth){var bc=document.createElement('canvas');bc.width=bg.naturalWidth;bc.height=bg.naturalHeight;var bx=bc.getContext('2d');bx.fillStyle='#fff';bx.fillRect(0,0,bc.width,bc.height);bx.drawImage(bg,0,0);bgData=bc.toDataURL('image/jpeg',0.85);}}catch(_){bgData=null;}
   L.pages.forEach(function(seg,i){if(i)pdf.addPage('a4','portrait');if(bgData)pdf.addImage(bgData,'JPEG',0,0,210,288,undefined,'FAST');
    var hh=seg[2]?L.headH:0,h=seg[1]-seg[0],pc=document.createElement('canvas');pc.width=cv.width;pc.height=Math.max(1,Math.ceil((h+hh)*k));var g=pc.getContext('2d');
    if(hh)L.heads.forEach(function(x){if(seg[0]<x.end-2)g.drawImage(cv,x.x*k,x.top*k,x.w*k,(x.bottom-x.top)*k,x.x*k,0,x.w*k,(x.bottom-x.top)*k);});
    if(h>0)g.drawImage(cv,0,seg[0]*k,cv.width,h*k,0,hh*k,cv.width,h*k);
    pdf.addImage(pc.toDataURL('image/png'),'PNG',0,44,210,(h+hh)/mm,undefined,'FAST');
    var fc=document.createElement('canvas');fc.width=2100;fc.height=60;var f=fc.getContext('2d');f.fillStyle='#5B6676';f.font='26px Tahoma, sans-serif';f.textBaseline='middle';f.direction='rtl';
    f.textAlign='right';f.fillText('طُبع بواسطة: '+who+' — '+stamp,2100-60,30);f.textAlign='left';f.fillText('صفحة '+(i+1)+' من '+L.pages.length,60,30);
    pdf.addImage(fc.toDataURL('image/png'),'PNG',0,289,210,6,undefined,'FAST');});
   var blob=pdf.output('blob'),a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(function(){URL.revokeObjectURL(a.href);},1500);
   done();return {pages:L.pages.length,name:name};});
 }).catch(function(e){done();throw e;});}
function toast(msg){if(window.SSMPDToast&&window.SSMPDToast.show)window.SSMPDToast.show(msg);else window.alert(msg);}
/* the PDF button: busy while the file is made; if the PDF library cannot load, the print window opens instead (Save as PDF there) */
function pdfClick(btn,rows,o){if(btn.disabled)return;var label=btn.textContent;btn.disabled=true;btn.setAttribute('aria-busy','true');btn.textContent='جاري تجهيز PDF…';
 var end=function(){btn.disabled=false;btn.removeAttribute('aria-busy');btn.textContent=label;};
 Promise.resolve().then(function(){return exportIOPdf(rows,o);}).then(end,function(e){end();
  if(e&&e.message==='library-load'){toast('تعذر تحميل ملف PDF — هتتفتح نافذة الطباعة، اختار فيها «حفظ كـ PDF».');try{printIO(rows,o);}catch(er){toast((er&&er.message)||'تعذر فتح نافذة الطباعة');}}
  else toast('تعذر تجهيز ملف PDF'+(e&&e.message?' — '+e.message:''));});}
function printIO(rows,o){var P=window.SSMPDPrint;if(!P)throw Error('ملف الطباعة غير محمّل');var win=P.blank();P.open(ioHtml(rows,o),win);return win;}
function printPdf(rows,o){var P=window.SSMPDPrint;if(!P)throw Error('ملف الطباعة غير محمّل');var win=P.blank();P.open(pdfHtml(rows,o),win);return win;}
/* host: element to fill. opts: {rpc, manager, shifts:[{cashier_id,cashier_name}], shift (optional id)} */
function mount(host,opts){opts=opts||{};var state={filter:'all',from:cairoDay(),to:cairoDay(),cashier:'',shift:opts.shift||null,data:null,error:null,loading:false};
 var rpc=opts.rpc||function(name,args){return window.SSMPDDb.client.rpc(name,args).then(function(r){if(r.error)throw r.error;return r.data;});};
 function title(){if(!state.data)return '';if(!opts.manager)return 'حركات الوردية — '+((state.data.shifts||[])[0]?state.data.shifts[0].register_name+' — '+state.data.shifts[0].cashier_name:'');
  var who=state.cashier?((opts.staff||[]).find(function(s){return s.id===state.cashier;})||{}).name||'':'كل الموظفين';return state.shift?'حركات الوردية — '+(((state.data.shifts||[])[0]||{}).register_name||'')+' — '+(((state.data.shifts||[])[0]||{}).cashier_name||''):'حركات الخزن — من '+state.from+' إلى '+state.to+' — '+who;}
 function load(){state.loading=true;paint();var args=state.shift?{p_shift:state.shift}:opts.manager?{p_from:state.from,p_to:state.to,p_cashier:state.cashier||null}:{};
  Promise.resolve(rpc('clinic_finance_shift_movements',args)).then(function(d){state.loading=false;state.error=null;state.data=d||{movements:[]};paint();notes(state.data);}).catch(function(e){state.loading=false;state.error=(e&&e.message)||'تعذر تحميل الحركات';paint();});}
 /* owner 2026-11-23 «طبقه» (20261122390000): a payment that covered more than one visit shows «دفعة واحدة لـN زيارات» + its note */
 function notes(data){var MP=window.SSMPDMultiPay,rows=(data&&data.movements)||[],ids=rows.filter(function(r){return r.direction==='in'&&r.source_id;}).map(function(r){return r.source_id;});
  if(!MP||!ids.length)return;MP.load({ids:ids.slice(0,3000)}).then(function(sum){if(!sum||!sum.rows||!sum.rows.length||state.data!==data)return;var by={};sum.rows.forEach(function(x){by[x.id]=x;});
   rows.forEach(function(r){var x=r.direction==='in'&&by[r.source_id];if(x){r.mp_visits=x.visits;r.mp_note=x.note;r.mp_cross=x.cross_patient;}});paint();});}
 function paint(){if(!host.isConnected&&host.parentNode===null)return;var all=(state.data&&state.data.movements)||[],rows=all.filter(FILTERS[state.filter]),multi=!!opts.manager,t=totals(all);
  var filters=opts.manager?'<div class="mv-mgr-filters">'+(state.shift?'<button type="button" class="btn ghost sm" data-mv-all>رجوع لكل الحركات</button>':'<label>من<input type="date" data-mv-from value="'+esc(state.from)+'"></label><label>إلى<input type="date" data-mv-to value="'+esc(state.to)+'"></label><label>الموظف<select data-mv-cashier><option value="">كل الموظفين</option>'+(opts.staff||[]).map(function(s){return '<option value="'+esc(s.id)+'"'+(s.id===state.cashier?' selected':'')+'>'+esc(s.name)+'</option>';}).join('')+'</select></label>')+'</div>':'';
  host.innerHTML='<section class="mv-section" aria-label="حركات الخزينة"><div class="mv-print-head"><h2>'+esc(title())+'</h2><p>مركز عيادات سونو التخصصية — اتطبع '+esc(new Date().toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo'}))+' · '+rows.length+' حركة</p></div>'+
   '<h5>'+(opts.manager&&!state.shift?'كل الحركات بالتفصيل':'حركات الوردية بالتفصيل')+'</h5><p class="mv-sub">'+(opts.manager?'كل حركة في الخزن حسب الفلتر، بالترتيب.':'كل حركة دخلت أو خرجت من خزينتك في الوردية دي، بالترتيب.')+' الألوان: أزرق خاص (المريض بيدفع كامل)، بنفسجي تأمين، أحمر خارج، برتقالي تصحيح.</p>'+filters+
   '<div class="mv-filters" role="group" aria-label="فلتر الحركات">'+FILTER_LABELS.map(function(f){return '<button type="button" data-mv-filter="'+f[0]+'" aria-pressed="'+(state.filter===f[0])+'">'+f[1]+'</button>';}).join('')+'</div>'+
   '<div class="mv-tools"><button type="button" class="btn ghost sm" data-mv-export="xlsx"'+(rows.length?'':' disabled')+'>⬇ تصدير Excel</button><button type="button" class="btn ghost sm" data-mv-export="pdf"'+(rows.length?'':' disabled')+'>⬇ تصدير PDF</button><button type="button" class="btn ghost sm" data-mv-export="io"'+(rows.length?'':' disabled')+' title="تقرير الوارد والمنصرف على ورق المركز">⬇ طباعة الوارد والمنصرف</button><button type="button" class="btn ghost sm" data-mv-export="ioxlsx"'+(rows.length?'':' disabled')+' title="نفس تقرير الوارد والمنصرف كملف Excel">⬇ تصدير الوارد والمنصرف Excel</button><button type="button" class="btn ghost sm" data-mv-export="iopdf"'+(rows.length?'':' disabled')+' title="نفس تقرير الوارد والمنصرف كملف PDF على ورق المركز">⬇ تصدير الوارد والمنصرف PDF</button></div>'+
   (state.loading?'<p class="mv-empty" role="status">جاري تحميل الحركات…</p>':state.error?'<p class="mv-empty mv-error" role="alert">'+esc(state.error)+'</p>':'<div class="mv-list">'+(rows.map(function(r){return rowHtml(r,multi);}).join('')||'<p class="mv-empty">مفيش حركات هنا.</p>')+'</div>')+
   (state.data&&state.data.capped?'<p class="mv-empty">ظاهر أول ٣٠٠٠ حركة بس؛ ضيّق الفترة.</p>':'')+
   '<div class="mv-foot"><span>نقدي داخل: <b>'+money(t.cashIn)+'</b></span><span>نقدي خارج: <b class="neg">'+money(t.cashOut)+'</b></span><span>فيزا: <b>'+money(t.card)+'</b></span><span>إنستا باي: <b>'+money(t.instapay)+'</b></span><span>نصيب مرضى التأمين: <b>'+money(t.ins)+'</b></span><span>مطالبات على جهات التأمين (مش في الخزينة): <b class="ins">'+money(t.claims)+'</b></span></div></section>';}
 host.addEventListener('click',function(e){var f=e.target.closest('[data-mv-filter]');if(f){state.filter=f.dataset.mvFilter;paint();return;}
  var x=e.target.closest('[data-mv-export]');if(x){var rows=((state.data&&state.data.movements)||[]).filter(FILTERS[state.filter]);if(!rows.length)return;var kind=x.dataset.mvExport;if(kind==='pdf'||kind==='io'||kind==='ioxlsx'||kind==='iopdf'){var one=state.shift||!opts.manager,sh=one&&((state.data&&state.data.shifts)||[])[0];try{var eo={printedBy:((window.SSMPDAuth||{}).currentAdmin||{}).name||'',heading:one?'كشف حركات الوردية':'كشف حركات الخزائن',period:one?(sh?'وردية '+(sh.register_name||'')+(sh.opened_at?' — بدأت '+P_day(sh.opened_at):''):''):'',from:one?null:state.from,to:one?null:state.to,who:one?(sh&&sh.cashier_name):(opts.manager?(state.cashier?((opts.staff||[]).find(function(z){return z.id===state.cashier;})||{}).name:'جميع الموظفين'):((state.data.shifts||[])[0]||{}).cashier_name),filter:state.filter==='all'?'':(FILTER_LABELS.find(function(f){return f[0]===state.filter;})||[])[1]};if(kind==='iopdf')pdfClick(x,rows,eo);else (kind==='ioxlsx'?exportIOExcel:kind==='io'?printIO:printPdf)(rows,eo);}catch(er){toast((er&&er.message)||(kind==='ioxlsx'?'تعذر تجهيز ملف Excel':'تعذر فتح نافذة الطباعة'));}}else exportExcel(rows,title());return;}
  if(e.target.closest('[data-mv-all]')){state.shift=null;load();}});
 host.addEventListener('change',function(e){var t=e.target;if(t.matches('[data-mv-cashier]')){state.cashier=t.value;load();}
  else if(t.matches('[data-mv-from],[data-mv-to]')){var from=host.querySelector('[data-mv-from]').value,to=host.querySelector('[data-mv-to]').value;if(t.matches('[data-mv-from]')&&from&&(!to||to<from))to=from;if(t.matches('[data-mv-to]')&&to&&(!from||from>to))from=to;if(from&&to){state.from=from;state.to=to;load();}}});
 load();return {showShift:function(id){state.shift=id;state.filter='all';load();host.scrollIntoView&&host.scrollIntoView({behavior:'smooth',block:'start'});},reload:load,state:state};}
window.SSMPDShiftMovements={mount:mount,exportExcel:exportExcel,pdfHtml:pdfHtml,printPdf:printPdf,ioHtml:ioHtml,printIO:printIO,ioSheet:ioSheet,exportIOExcel:exportIOExcel,exportIOPdf:exportIOPdf,pdfLayout:pdfLayout,helpers:{totals:totals,exportRows:exportRows,methodLabel:methodLabel,patientOf:patientOf,payerOf:payerOf}};
})();
