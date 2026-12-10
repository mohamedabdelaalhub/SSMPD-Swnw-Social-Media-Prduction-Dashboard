/* «تفاصيل» الحجز في «تشغيل اليوم» (owner 2026-12-10, main chat): every appointment card gets a «تفاصيل» button that opens ONE window
   (✕ + «إغلاق») with all the booking details, before and after collection:
     الحجز (time, doctor, status, where it came from, who booked it and when, arrival, referring doctor, package, discount kind)
     المريض (name, file no, phone — the same fields the board shows)
     الخدمات والتحصيل (price, discount, due; collected, remaining and every receipt with its method — money roles only)
     التوزيع (doctor % + amount, centre % + amount — super admin / GM / financial manager / accountant only; «تقديري» before execution)
   Every number comes from public.clinic_reception_booking_details (mig 20261210700000); the browser only formats it. What a role must
   not see is not sent by the server at all (money_hidden / shares_hidden). Read-only. */
(function(){
'use strict';
if(window.SSMPDTodayBookingDetails)return;
var SRC={unknown:'مباشر (مش متسجل المصدر)',walk_in:'حضور مباشر',phone:'تليفون',whatsapp:'واتساب',messenger:'ماسنجر',facebook:'فيسبوك',instagram:'إنستجرام',
 website:'الموقع',portal:'بوابة المرضى',patient_portal:'بوابة المرضى',meta_form:'فورم ميتا',referral:'ترشيح',doctor_referral:'تحويل من دكتور',
 own_patient:'مريض الدكتور نفسه',tiktok:'تيك توك',google:'جوجل',vezeeta:'فيزيتا',masa:'ماسا',lead:'الليدز'};
var STATUS={booked:'محجوز',arrived:'وصل',completed:'خلص',cancelled:'ملغي',no_show:'لم يحضر'};
var SV={booked:'محجوزة (لسه موصلش)',ordered:'لسه متنفذتش',completed:'اتنفذت',cancelled:'اتلغت'};
var METHOD={cash:'نقدي',pos:'فيزا',bank:'تحويل بنكي',instapay:'إنستا باي',wallet:'محفظة'};
var ALLOC={package:'من رصيد الباكج',credit:'من رصيد المريض'};
var KIND={staff:'خصم العاملين بالمركز',vezeeta:'فيزيتا',family:'كارت العيلة',syndicate:'نقابة / جهة',special:'خاص'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function n(v){return Number(v||0);}
function money(v){return n(v).toLocaleString('en-US',{maximumFractionDigits:2})+' ج.م';}
function pct(v){return v==null?'—':n(v).toLocaleString('en-US',{maximumFractionDigits:2})+'%';}
function when(v){if(!v)return '';var d=new Date(v);return d.toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short'})+' · '+d.toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'});}
function row(k,v){return v==null||v===''?'':'<div class="bd-kv"><span>'+esc(k)+'</span><b>'+v+'</b></div>';}
function css(){if(document.getElementById('swnw-booking-details-style'))return;var s=document.createElement('style');s.id='swnw-booking-details-style';s.textContent=
 '.bd-win{display:grid;gap:12px;min-width:0}.bd-sec{background:#fff;border:1px solid #E3E8F2;border-radius:14px;padding:10px 12px;display:grid;gap:6px;min-width:0}'+
 '.bd-sec h4{margin:0 0 2px;font-size:14px;color:#0F369D}.bd-kv{display:flex;justify-content:space-between;gap:12px;font-size:13px;line-height:1.7;min-width:0}'+
 '.bd-kv span{color:#5b6577}.bd-kv b{color:#16212E;font-weight:700;text-align:end;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}'+
 '.bd-svc{border-top:1px dashed #E3E8F2;padding-top:6px;display:grid;gap:4px}.bd-svc:first-of-type{border-top:0;padding-top:0}'+
 '.bd-svc-h{display:flex;justify-content:space-between;gap:8px;font-weight:700;font-size:13.5px;color:#16212E}.bd-svc-h small{font-weight:400;color:#5b6577}'+
 '.bd-rc{list-style:none;margin:2px 0 0;padding:0;display:grid;gap:4px}.bd-rc li{display:flex;flex-wrap:wrap;justify-content:space-between;gap:4px 10px;background:#F6F8FD;border-radius:10px;padding:5px 9px;font-size:12.5px}'+
 '.bd-rc li b{font-variant-numeric:tabular-nums}.bd-tag{display:inline-block;border-radius:99px;padding:1px 8px;font-size:11.5px;font-weight:700;background:#FFF3E9;color:#8A3A12}'+
 '.bd-ok{color:var(--c-positive)}.bd-due{color:#F15A22}.bd-note{font-size:12.5px;color:#5b6577;margin:0}.bd-tot{border-top:1px solid #E3E8F2;padding-top:6px}'+
 '.bd-split{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}.bd-split>div{border-radius:12px;padding:8px 10px;background:#F6F8FD;display:grid;gap:2px;min-width:0}'+
 '.bd-split small{color:#5b6577;font-size:12px}.bd-split b{font-size:15px;color:#0F369D;font-variant-numeric:tabular-nums}.bd-split .bd-c b{color:#16212E}';
 document.head.appendChild(s);}
function bookingSec(d){var b=d.booking||{},r=b.referrer,src=SRC[String(b.source||'unknown')]||b.source||'—';
 if(b.attribution&&b.attribution.channel_name)src+=' · '+esc(b.attribution.channel_name);
 return '<section class="bd-sec" data-bd-sec="booking"><h4>الحجز</h4>'+row('الميعاد',esc(when(b.starts_at)))+row('الدكتور',esc(b.provider||''))+row('الحالة',esc(STATUS[b.status]||b.status||''))+
  row('الحجز جه منين',esc(src))+row('سجّله',esc(b.booked_by||'')+(b.booked_at?' · '+esc(when(b.booked_at)):''))+(b.arrived_at?row('وصل',esc(when(b.arrived_at))):'')+
  (r?row('الطبيب المحوِّل',esc(r.name||'')+(r.kind==='internal'?' (من جوه المركز)':' (من بره المركز)')+(r.specialty?' · '+esc(r.specialty):'')):'')+
  (b.package?row('باكج','أيوه — الزيارة من باكج'):'')+(b.discount_kind?row('نوع الخصم',esc(KIND[b.discount_kind]||b.discount_kind)):'')+(b.cancel_reason?row('سبب الإلغاء',esc(b.cancel_reason)):'')+
  (d.visit_no!=null?row('رقم الزيارة',esc(d.visit_no)):'')+'</section>';}
function patientSec(d){var p=d.patient||{};return '<section class="bd-sec" data-bd-sec="patient"><h4>المريض</h4>'+row('الاسم',esc(p.name||''))+row('رقم الملف',esc(p.file_no||''))+(p.phone?row('التليفون','<bdi dir="ltr">'+esc(p.phone)+'</bdi>'):'')+'</section>';}
function receipts(s){var l=s.receipts||[];if(!l.length)return n(s.collected)>0?'':'<p class="bd-note">لسه متحصّلش حاجة.</p>';
 return '<ul class="bd-rc">'+l.map(function(r){var how=r.source&&r.source!=='payment'?ALLOC[r.source]||r.source:(METHOD[r.method]||r.method||'');
  return '<li data-bd-receipt><span>'+esc(how)+(r.receipt_no?' · إيصال <bdi dir="ltr">'+esc(r.receipt_no)+'</bdi>':'')+'</span><b>'+money(r.amount)+'</b><span>'+esc(when(r.at))+(r.by?' · '+esc(r.by):'')+'</span></li>';}).join('')+'</ul>';}
function servicesSec(d){var l=d.services||[],t=d.totals;
 var h='<section class="bd-sec" data-bd-sec="services"><h4>الخدمات والتحصيل</h4>'+(l.length?l.map(function(s){
  return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+(n(s.quantity)>1?' × '+esc(n(s.quantity)):'')+'</span><small>'+esc(SV[s.status]||s.status||'')+'</small></div>'+
   row('السعر',money(s.gross))+(n(s.discount)>0?row('الخصم',pct(s.discount_percent)+' · <bdi dir="ltr">−'+esc(n(s.discount).toLocaleString('en-US',{maximumFractionDigits:2}))+'</bdi> ج.م'):'')+row('المطلوب',money(s.due))+
   (d.money_hidden?'':row('اتحصّل','<span class="bd-ok">'+money(s.collected)+'</span>')+(s.remaining!=null?row('الباقي','<span class="'+(n(s.remaining)>0?'bd-due':'bd-ok')+'">'+money(s.remaining)+'</span>'):'')+receipts(s))+'</div>';}).join(''):'<p class="bd-note">مفيش خدمات على الحجز ده.</p>');
 if(t)h+='<div class="bd-tot">'+row('إجمالي المطلوب',money(t.due))+row('إجمالي المتحصّل','<span class="bd-ok">'+money(t.collected)+'</span>')+row('الباقي على المريض','<span class="'+(n(t.remaining)>0?'bd-due':'bd-ok')+'">'+money(t.remaining)+'</span>')+'</div>';
 if(d.money_hidden)h+='<p class="bd-note" data-bd-money-hidden>المبالغ المتحصّلة مش ظاهرة لصلاحيتك.</p>';
 return h+'</section>';}
function sharesSec(d){if(d.shares_hidden)return '';var l=(d.services||[]).filter(function(s){return s.status!=='cancelled';}),t=d.share_totals||{};
 return '<section class="bd-sec" data-bd-sec="shares"><h4>التوزيع بين الدكتور والمركز'+(t.estimated?' <span class="bd-tag">تقديري — بيتثبت بعد تنفيذ الخدمة</span>':'')+'</h4>'+
  l.map(function(s){if(s.no_agreement)return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+'</span></div><p class="bd-note">مفيش اتفاق نشط للدكتور على الخدمة دي.</p></div>';
   return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+'</span>'+(s.estimated?'<small>تقديري</small>':'<small>متسجّل</small>')+'</div>'+
    '<div class="bd-split"><div class="bd-d"><small>نصيب الدكتور · '+pct(s.doctor_percent)+'</small><b>'+money(s.doctor_amount)+'</b></div><div class="bd-c"><small>نصيب المركز · '+pct(s.center_percent)+'</small><b>'+money(s.center_amount)+'</b></div></div></div>';}).join('')+
  (l.length>1?'<div class="bd-tot">'+row('إجمالي نصيب الدكتور',money(t.doctor_amount))+row('إجمالي نصيب المركز',money(t.center_amount))+'</div>':'')+'</section>';}
function html(d){return '<div class="bd-win" data-bd-win data-wide>'+bookingSec(d)+patientSec(d)+servicesSec(d)+sharesSec(d)+'</div>';}
function open(c,id,a){
 if(!c||!c.workspace||!id)return null;css();
 var m=c.modal('تفاصيل الحجز'+(a&&a.patient_name?' — '+a.patient_name:''),'<div class="bd-win" data-bd-win data-wide><p class="journey-loading" data-bd-loading>جاري تحميل التفاصيل…</p></div>',function(){return Promise.resolve();});
 if(!m)return null;var sub=m.querySelector('[type="submit"]');if(sub)sub.hidden=true;var cancel=m.querySelector('[data-rx-cancel]');if(cancel)cancel.textContent='إغلاق';
 m.dataset.bdModal=id;
 window.SSMPDDb.client.rpc('clinic_reception_booking_details',{p_workspace:c.workspace,p_appointment:id}).then(function(r){if(r.error)throw r.error;
  var box=m.querySelector('[data-bd-win]');if(box&&m.isConnected)box.outerHTML=html(r.data||{});
 }).catch(function(e){var box=m.querySelector('[data-bd-win]');var msg=String((e&&e.message)||'');if(box&&m.isConnected)box.innerHTML='<p class="bd-note" data-bd-error>'+esc(/[؀-ۿ]/.test(msg)?msg:'تعذر تحميل التفاصيل، حاول تاني')+'</p>';});
 return m;}
window.SSMPDTodayBookingDetails={open:open,html:html};
})();
