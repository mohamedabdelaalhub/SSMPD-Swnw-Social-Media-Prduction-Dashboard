/* «تقرير خصم رأس السنة» (owner 2026-12-19, mockup docs/ui-references/mockups/new-year-derm-discount p6): one read —
   public.clinic_reception_report_campaign_discounts(code) (super admin / general manager / financial manager; the server refuses anyone else).
   Totals, by department (an offer line re-priced to the base = «بدل عرض النبضات»), by cashier (count, average %, how many at the cap).
   Lazy-loaded from «إجراءات سريعة» (reception-drawer.js). Window with ✕ (rule 10); Esc / outside are extras. English digits (rule 8). */
(function(w,d){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):String(n);}
function amt(n){return w.SSMPDMoney?w.SSMPDMoney.format(n):String(n);}
function num(n){return new Intl.NumberFormat('en-US',{maximumFractionDigits:1}).format(+n||0);}
function dayAr(v){var x=new Date(String(v)+'T12:00:00Z');return isNaN(x)?String(v||''):new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'UTC',day:'numeric',month:'long',year:'numeric'}).format(x);}
function rpc(code){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc('clinic_reception_report_campaign_discounts',{p_code:code||'new_year_2027'})).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function html(r){var deps=(r.by_department||[]),cas=(r.by_cashier||[]);
 return '<div class="nyr-meta">'+esc(dayAr(r.valid_from))+' ← '+esc(dayAr(r.valid_to))+' · '+(r.workspace==='sono'?'سونو':esc(r.workspace||''))+'</div>'+
  '<div class="nyr-tiles"><div class="nyr-tile nyr-hot" data-nyr-total><span>إجمالي الخصم ج.م</span><b>'+amt(r.total_discount)+'</b></div><div class="nyr-tile" data-nyr-count><span>عدد الزيارات</span><b>'+num(r.count)+'</b></div><div class="nyr-tile" data-nyr-avg><span>متوسط النسبة</span><b dir="ltr">'+num(r.avg_percent)+'%</b></div></div>'+
  (+r.count?'':'<p class="rbd-note" data-nyr-empty>لسه مفيش خصم رأس السنة متسجّل.</p>')+
  (deps.length?'<table class="nyr-t" data-nyr-dept><thead><tr><th>القسم</th><th>العدد</th><th>الخصم ج.م</th></tr></thead><tbody>'+deps.map(function(x){return '<tr><td>'+esc(x.department||'—')+(x.replaced?' (بدل عرض النبضات)':'')+'</td><td>'+num(x.n)+'</td><td>'+amt(x.amount)+'</td></tr>';}).join('')+'</tbody></table>':'')+
  (cas.length?'<table class="nyr-t" data-nyr-cashier><thead><tr><th>الكاشير</th><th>العدد</th><th>متوسط ٪</th><th dir="ltr">'+num(r.max)+'%</th></tr></thead><tbody>'+cas.map(function(x){return '<tr><td>'+esc(x.cashier)+'</td><td>'+num(x.n)+'</td><td>'+num(x.avg_percent)+'</td><td>'+num(x.at_max)+'</td></tr>';}).join('')+'</tbody></table>':'')+
  (+r.replaced_offer?'<p class="rbd-note">منهم '+num(r.replaced_offer)+' سطر ليزر كانديلا اتحسب على السعر الأساسي بدل سعر عرض النبضات.</p>':'');}
function open(code){var old=d.querySelector('[data-nyr]');if(old)old.remove();
 var m=d.createElement('div');m.className='modal-backdrop nyr';m.setAttribute('data-nyr','');
 m.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-labelledby="nyr-title"><header class="modal-head"><h3 id="nyr-title">تقرير خصم رأس السنة</h3><button type="button" class="modal-close" data-nyr-close aria-label="إغلاق">×</button></header><div class="nyr-body" data-nyr-body><p class="rbd-note">جاري التحميل…</p></div></section>';
 d.body.appendChild(m);var close=function(){m.remove();};m.querySelector('[data-nyr-close]').onclick=close;
 m.addEventListener('click',function(e){if(e.target===m)close();});m.addEventListener('keydown',function(e){if(e.key==='Escape'){e.preventDefault();close();}});m.querySelector('[data-nyr-close]').focus();
 return rpc(code).then(function(r){m.querySelector('[data-nyr-body]').innerHTML=r?html(r):'<p class="rbd-warn">مفيش بيانات</p>';return true;})
  .catch(function(e){m.querySelector('[data-nyr-body]').innerHTML='<p class="rbd-warn" data-nyr-err>'+esc((e&&e.message)||'تعذر تحميل التقرير')+'</p>';return true;});}
w.SSMPDNewYearReport={open:open,html:html};
})(window,document);
